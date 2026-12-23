%% SPDX-License-Identifier: Apache-2.0
%%
%% Lightweight XMPP C2S test client for MongooseIM E2E Common Test suites.
%% Supports STARTTLS, SASL PLAIN, resource binding, XEP-0357 push
%% registration, chat messaging, and clean stream teardown.
-module(notifier_xmpp_c2s_helper).

-export([
    connect/6,
    probe_stream/3,
    probe_stream/4,
    enable_push/6,
    send_message/4,
    disconnect/1
]).

-record(client, {
    socket :: ssl:sslsocket(),
    domain :: binary(),
    jid :: binary()
}).

-opaque client() :: #client{}.
-export_type([client/0]).

-define(TIMEOUT_MS, 10000).

%% @doc Connect to an XMPP C2S server, upgrade via STARTTLS, authenticate
%% with SASL PLAIN, bind a resource, and send initial presence.
-spec connect(
    inet:ip_address() | inet:hostname(), inet:port_number(), binary(), binary(), binary(), binary()
) ->
    {ok, client()} | {error, term()}.
connect(Host, Port, Domain, User, Password, Resource) ->
    case gen_tcp:connect(Host, Port, [binary, {active, false}, {packet, raw}], ?TIMEOUT_MS) of
        {ok, TcpSock} ->
            case negotiate_starttls(TcpSock, Domain) of
                {ok, SslSock} ->
                    case authenticate_and_bind(SslSock, Domain, User, Password, Resource) of
                        {ok, FullJid} ->
                            {ok, #client{socket = SslSock, domain = Domain, jid = FullJid}};
                        {error, _} = Err ->
                            ssl:close(SslSock),
                            Err
                    end;
                {error, _} = Err ->
                    gen_tcp:close(TcpSock),
                    Err
            end;
        {error, _} = Err ->
            Err
    end.

%% @doc Probe XMPP C2S stream readiness by opening a stream and waiting for stream:features.
-spec probe_stream(inet:ip_address() | inet:hostname(), inet:port_number(), binary()) ->
    ok | {error, term()}.
probe_stream(Host, Port, Domain) ->
    probe_stream(Host, Port, Domain, 2000).

-spec probe_stream(
    inet:ip_address() | inet:hostname(), inet:port_number(), binary(), pos_integer()
) ->
    ok | {error, term()}.
probe_stream(Host, Port, Domain, TimeoutMs) ->
    case gen_tcp:connect(Host, Port, [binary, {active, false}, {packet, raw}], TimeoutMs) of
        {ok, TcpSock} ->
            try
                case gen_tcp:send(TcpSock, stream_header(Domain)) of
                    ok ->
                        case recv_until(gen_tcp, TcpSock, <<"</stream:features>">>, <<>>, TimeoutMs) of
                            {ok, Features, _Rest} ->
                                case binary:match(Features, <<"<stream:features>">>) of
                                    nomatch -> {error, missing_stream_features};
                                    _ -> ok
                                end;
                            {error, _} = Err ->
                                Err
                        end;
                    {error, _} = Err ->
                        Err
                end
            after
                _ = gen_tcp:send(TcpSock, <<"</stream:stream>">>),
                _ = gen_tcp:close(TcpSock)
            end;
        {error, _} = Err ->
            Err
    end.

%% @doc Register a push target via XEP-0357 (urn:xmpp:push:0).
-spec enable_push(client(), binary(), binary(), binary(), binary(), boolean()) -> ok | {error, term()}.
enable_push(#client{socket = Sock}, PubsubJid, Node, Service, DeviceId, Silent) ->
    Id = <<"push-enable-", (integer_to_binary(erlang:unique_integer([positive])))/binary>>,
    SilentBin =
        case Silent of
            true -> <<"true">>;
            false -> <<"false">>
        end,
    Stanza = [
        <<"<iq type='set' id='">>,
        xml_escape(Id),
        <<"'>">>,
        <<"<enable xmlns='urn:xmpp:push:0' jid='">>,
        xml_escape(PubsubJid),
        <<"' node='">>,
        xml_escape(Node),
        <<"'>">>,
        <<"<x xmlns='jabber:x:data' type='submit'>">>,
        form_field(<<"FORM_TYPE">>, <<"http://jabber.org/protocol/pubsub#publish-options">>),
        form_field(<<"service">>, Service),
        form_field(<<"device_id">>, DeviceId),
        form_field(<<"silent">>, SilentBin),
        <<"</x></enable></iq>">>
    ],
    ok = ssl:send(Sock, Stanza),
    wait_iq_result(ssl, Sock, Id, <<>>).

%% @doc Send a 1:1 chat message stanza.
-spec send_message(client(), binary(), binary(), binary()) -> ok | {error, term()}.
send_message(#client{socket = Sock}, ToJid, MsgId, Body) ->
    Stanza = [
        <<"<message to='">>,
        xml_escape(ToJid),
        <<"' type='chat' id='">>,
        xml_escape(MsgId),
        <<"'>">>,
        <<"<body>">>,
        xml_escape(Body),
        <<"</body>">>,
        <<"</message>">>
    ],
    ssl:send(Sock, Stanza).

%% @doc Close the XMPP stream and underlying TLS socket.
-spec disconnect(client()) -> ok.
disconnect(#client{socket = Sock}) ->
    _ = ssl:send(Sock, <<"</stream:stream>">>),
    _ = ssl:close(Sock),
    ok.

%% -------------------------------------------------------------------
%% Internal helpers
%% -------------------------------------------------------------------

negotiate_starttls(TcpSock, Domain) ->
    ok = gen_tcp:send(TcpSock, stream_header(Domain)),
    case recv_until(gen_tcp, TcpSock, <<"</stream:features>">>, <<>>) of
        {ok, Features, _Rest} ->
            case binary:match(Features, <<"urn:ietf:params:xml:ns:xmpp-tls">>) of
                nomatch ->
                    {error, starttls_not_advertised};
                _ ->
                    ok = gen_tcp:send(TcpSock, <<"<starttls xmlns='urn:ietf:params:xml:ns:xmpp-tls'/>">>),
                    case recv_until(gen_tcp, TcpSock, <<"<proceed">>, <<>>) of
                        {ok, _, _} ->
                            ssl:connect(TcpSock, [{verify, verify_none}], ?TIMEOUT_MS);
                        {error, _} = Err ->
                            Err
                    end
            end;
        {error, _} = Err ->
            Err
    end.

authenticate_and_bind(SslSock, Domain, User, Password, Resource) ->
    ok = ssl:send(SslSock, stream_header(Domain)),
    case recv_until(ssl, SslSock, <<"</stream:features>">>, <<>>) of
        {ok, _Features, _} ->
            AuthB64 = base64:encode(<<0, User/binary, 0, Password/binary>>),
            AuthStanza = [
                <<"<auth xmlns='urn:ietf:params:xml:ns:xmpp-sasl' mechanism='PLAIN'>">>,
                AuthB64,
                <<"</auth>">>
            ],
            ok = ssl:send(SslSock, AuthStanza),
            case recv_until(ssl, SslSock, <<"<success">>, <<>>) of
                {ok, _, _} ->
                    ok = ssl:send(SslSock, stream_header(Domain)),
                    case recv_until(ssl, SslSock, <<"</stream:features>">>, <<>>) of
                        {ok, _, _} ->
                            BindId = <<"bind-1">>,
                            BindStanza = [
                                <<"<iq type='set' id='">>,
                                BindId,
                                <<"'>">>,
                                <<"<bind xmlns='urn:ietf:params:xml:ns:xmpp-bind'>">>,
                                <<"<resource>">>,
                                xml_escape(Resource),
                                <<"</resource>">>,
                                <<"</bind></iq>">>
                            ],
                            ok = ssl:send(SslSock, BindStanza),
                            case wait_iq_result(ssl, SslSock, BindId, <<>>) of
                                ok ->
                                    %% MongooseIM 5.1.0 (ejabberd_c2s) stays in
                                    %% wait_for_session_or_sm until a session IQ
                                    %% arrives; other stanzas get a 503.
                                    SessionId = <<"session-1">>,
                                    SessionStanza = [
                                        <<"<iq type='set' id='">>,
                                        SessionId,
                                        <<"'><session xmlns='urn:ietf:params:xml:ns:xmpp-session'/></iq>">>
                                    ],
                                    ok = ssl:send(SslSock, SessionStanza),
                                    case wait_iq_result(ssl, SslSock, SessionId, <<>>) of
                                        ok ->
                                            ok = ssl:send(SslSock, <<"<presence/>">>),
                                            {ok, <<User/binary, "@", Domain/binary, "/", Resource/binary>>};
                                        {error, _} = SessErr ->
                                            SessErr
                                    end;
                                {error, _} = Err ->
                                    Err
                            end;
                        {error, _} = Err ->
                            Err
                    end;
                {error, _} = Err ->
                    Err
            end;
        {error, _} = Err ->
            Err
    end.

%% Wait for the IQ with the given id. An empty result is serialized by
%% MongooseIM as a self-closing `<iq .../>` (no `</iq>`), so both forms
%% are accepted. The receive buffer is kept between stanzas.
wait_iq_result(Mod, Sock, Id, Buf) ->
    case take_iq(Buf, Id, 0) of
        {ok, Open, Iq} ->
            case iq_is_result(Open) of
                true -> ok;
                false -> {error, {iq_error, Iq}}
            end;
        more ->
            case Mod:recv(Sock, 0, ?TIMEOUT_MS) of
                {ok, Data} ->
                    wait_iq_result(Mod, Sock, Id, <<Buf/binary, Data/binary>>);
                {error, _} = Err ->
                    Err
            end
    end.

take_iq(Buf, Id, From) ->
    case binary:match(Buf, <<"<iq ">>, [{scope, {From, byte_size(Buf) - From}}]) of
        nomatch ->
            more;
        {Pos, _} ->
            case iq_end(Buf, Pos) of
                incomplete ->
                    more;
                {ok, Gt, End} ->
                    Open = binary:part(Buf, Pos, Gt - Pos + 1),
                    case iq_has_id(Open, Id) of
                        true -> {ok, Open, binary:part(Buf, Pos, End - Pos)};
                        false -> take_iq(Buf, Id, End)
                    end
            end
    end.

%% Returns the position of the opening tag's `>` and the end of the element.
iq_end(Buf, Pos) ->
    case binary:match(Buf, <<">">>, [{scope, {Pos, byte_size(Buf) - Pos}}]) of
        nomatch ->
            incomplete;
        {Gt, _} ->
            case binary:at(Buf, Gt - 1) of
                $/ ->
                    {ok, Gt, Gt + 1};
                _ ->
                    case binary:match(Buf, <<"</iq>">>, [{scope, {Gt, byte_size(Buf) - Gt}}]) of
                        nomatch -> incomplete;
                        {E, L} -> {ok, Gt, E + L}
                    end
            end
    end.

iq_has_id(Open, Id) ->
    binary:match(Open, <<"id='", Id/binary, "'">>) =/= nomatch orelse
        binary:match(Open, <<"id=\"", Id/binary, "\"">>) =/= nomatch.

iq_is_result(Open) ->
    binary:match(Open, <<"type='result'">>) =/= nomatch orelse
        binary:match(Open, <<"type=\"result\"">>) =/= nomatch.

recv_until(Mod, Sock, Marker, Acc) ->
    recv_until(Mod, Sock, Marker, Acc, ?TIMEOUT_MS).

recv_until(Mod, Sock, Marker, Acc, TimeoutMs) ->
    case binary:match(Acc, Marker) of
        {Pos, Len} ->
            End = Pos + Len,
            <<Before:End/binary, Rest/binary>> = Acc,
            {ok, Before, Rest};
        nomatch ->
            case Mod:recv(Sock, 0, TimeoutMs) of
                {ok, Data} ->
                    recv_until(Mod, Sock, Marker, <<Acc/binary, Data/binary>>, TimeoutMs);
                {error, _} = Err ->
                    Err
            end
    end.

stream_header(Domain) ->
    [
        <<"<?xml version='1.0'?><stream:stream to='">>,
        xml_escape(Domain),
        <<"' xmlns='jabber:client' xmlns:stream='http://etherx.jabber.org/streams' version='1.0'>">>
    ].

form_field(Var, Val) ->
    [
        <<"<field var='">>,
        xml_escape(Var),
        <<"'><value>">>,
        xml_escape(Val),
        <<"</value></field>">>
    ].

xml_escape(Bin) ->
    B1 = binary:replace(Bin, <<"&">>, <<"&amp;">>, [global]),
    B2 = binary:replace(B1, <<"<">>, <<"&lt;">>, [global]),
    B3 = binary:replace(B2, <<">">>, <<"&gt;">>, [global]),
    B4 = binary:replace(B3, <<"'">>, <<"&apos;">>, [global]),
    binary:replace(B4, <<"\"">>, <<"&quot;">>, [global]).
