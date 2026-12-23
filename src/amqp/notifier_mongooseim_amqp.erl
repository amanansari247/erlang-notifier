%%%----------------------------------------------------------------------
%%% File    : notifier_mongooseim_amqp.erl
%%% Author  : Engineer-Gemini
%%% Purpose : MongooseIM 5.1.0 mod_event_pusher_rabbit AMQP consumer
%%%
%%% Copyright 2026 Wingtrill
%%% SPDX-License-Identifier: Apache-2.0
%%%----------------------------------------------------------------------

%%% @doc
%%% Native MongooseIM 5.1.0 `mod_event_pusher_rabbit' AMQP consumer.
%%%
%%% Reuses the shared {@link notifier_amqp_conn} connection, opens its
%%% own channel, declares the configured durable queue
%%% (`MONGOOSEIM_AMQP_QUEUE'), declares the configured topic exchanges
%%% (`chat_msg', `groupchat_msg') and binds the configured routing keys
%%% (`#.chat_msg_recv', `#.groupchat_msg_recv' by default).
%%%
%%% Started by {@link notifier_amqp_sup} only when `AMQP_ENABLED=true'
%%% and `MONGOOSEIM_AMQP_QUEUE' is non-empty.
%%% @end
-module(notifier_mongooseim_amqp).
-behaviour(gen_server).

-include("notifier.hrl").
-include_lib("amqp_client/include/amqp_client.hrl").

-export([start_link/1, handle_message/2, bare_jid/1]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2, terminate/2]).

-define(RETRY_MS, 1000).

-spec start_link(map()) -> gen_server:start_ret().
start_link(Cfg) ->
    gen_server:start_link({local, ?MODULE}, ?MODULE, [Cfg], []).

%% @doc Process one MongooseIM RabbitMQ message body and routing key; exported for tests.
-spec handle_message(binary(), binary()) -> ack | reject.
handle_message(RoutingKey, Body) ->
    try jsx:decode(Body, [return_maps]) of
        Json when is_map(Json) ->
            process_payload(RoutingKey, Json);
        _ ->
            ?LOG_WARNING(#{what => mongooseim_amqp_invalid_payload, bytes => byte_size(Body)}),
            reject
    catch
        _:_ ->
            ?LOG_WARNING(#{what => mongooseim_amqp_invalid_json, bytes => byte_size(Body)}),
            reject
    end.

%% @doc Normalize a JID binary to lowercase bare `user@domain'.
-spec bare_jid(binary()) -> {ok, binary()} | error.
bare_jid(Jid) when is_binary(Jid) ->
    Bare =
        case binary:split(Jid, <<"/">>) of
            [B | _] -> B;
            _ -> Jid
        end,
    Lower = string:lowercase(string:trim(Bare)),
    case binary:split(Lower, <<"@">>) of
        [User, Domain] when User =/= <<>>, Domain =/= <<>> ->
            {ok, <<User/binary, "@", Domain/binary>>};
        _ ->
            error
    end;
bare_jid(_) ->
    error.

%% -------------------------------------------------------------------
%% gen_server callbacks
%% -------------------------------------------------------------------

init([Cfg]) ->
    process_flag(trap_exit, true),
    self() ! connect,
    {ok, #{cfg => Cfg, conn => undefined, channel => undefined, conn_ref => undefined}}.

handle_call(_Req, _From, S) -> {reply, {error, unknown_call}, S}.

handle_cast(_Msg, S) -> {noreply, S}.

handle_info(connect, #{cfg := Cfg, channel := undefined} = S) ->
    case notifier_amqp_conn:get_connection() of
        {ok, Conn} ->
            case subscribe(Conn, Cfg) of
                {ok, Channel} ->
                    ?LOG_INFO(#{
                        what => mongooseim_amqp_consumer_started,
                        queue => maps:get(queue, Cfg)
                    }),
                    Ref = erlang:monitor(process, Conn),
                    {noreply, S#{conn := Conn, channel := Channel, conn_ref := Ref}};
                {error, Reason} ->
                    ?LOG_WARNING(#{what => mongooseim_amqp_subscribe_failed, reason => Reason}),
                    retry(S)
            end;
        {error, not_connected} ->
            retry(S)
    end;
handle_info(#'basic.consume_ok'{}, S) ->
    {noreply, S};
handle_info(#'basic.cancel'{}, S) ->
    ?LOG_WARNING(#{what => mongooseim_amqp_consumer_cancelled}),
    retry(close_channel(S));
handle_info(
    {#'basic.deliver'{delivery_tag = Tag, routing_key = RoutingKey}, #amqp_msg{payload = Body}},
    #{channel := Ch} = S
) ->
    case handle_message(RoutingKey, Body) of
        ack -> amqp_channel:cast(Ch, #'basic.ack'{delivery_tag = Tag});
        reject -> amqp_channel:cast(Ch, #'basic.reject'{delivery_tag = Tag, requeue = false})
    end,
    {noreply, S};
handle_info({'DOWN', Ref, process, _, Reason}, #{conn_ref := Ref} = S) ->
    ?LOG_WARNING(#{what => mongooseim_amqp_conn_down, reason => Reason}),
    retry(close_channel(S));
handle_info({'EXIT', Ch, Reason}, #{channel := Ch} = S) ->
    ?LOG_WARNING(#{what => mongooseim_amqp_channel_down, reason => Reason}),
    retry(close_channel(S#{channel := undefined}));
handle_info(_Info, S) ->
    {noreply, S}.

terminate(_Reason, S) ->
    _ = close_channel(S),
    ok.

%% -------------------------------------------------------------------
%% Internal payload processing
%% -------------------------------------------------------------------

process_payload(_RoutingKey, #{<<"user_id">> := _, <<"present">> := _}) ->
    %% Presence events are explicitly ignored for push notifications.
    ack;
process_payload(RoutingKey, #{<<"to_user_id">> := RawTo, <<"from_user_id">> := RawFrom, <<"message">> := Msg}) when
    is_binary(RawTo), is_binary(RawFrom), is_binary(Msg)
->
    case is_sent_routing_key(RoutingKey) of
        true ->
            %% Avoid duplicate processing of sender-side events.
            ack;
        false ->
            dispatch_chat(RawFrom, RawTo, Msg)
    end;
process_payload(_RoutingKey, _Other) ->
    ?LOG_WARNING(#{what => mongooseim_amqp_unsupported_event}),
    reject.

dispatch_chat(_RawFrom, _RawTo, <<>>) ->
    %% Empty message body (e.g. chat state / marker) does not trigger a visible push.
    ack;
dispatch_chat(RawFrom, RawTo, Msg) ->
    case {bare_jid(RawFrom), bare_jid(RawTo)} of
        {{ok, From}, {ok, To}} when From =:= To ->
            %% Do not notify sender for their own message.
            ack;
        {{ok, From}, {ok, To}} ->
            EventMap = #{
                <<"type">> => <<"notification">>,
                <<"user_id">> => To,
                <<"providers">> => [<<"fcm">>],
                <<"notification">> => #{<<"title">> => From, <<"body">> => Msg},
                <<"data">> => #{<<"from_user_id">> => From, <<"to_user_id">> => To}
            },
            case notifier_event:parse(EventMap) of
                {ok, Event} ->
                    case notifier_dispatch:submit(Event) of
                        {ok, _} ->
                            ack;
                        {error, no_targets} ->
                            ack;
                        {error, token_store_disabled} ->
                            ?LOG_ERROR(#{what => mongooseim_amqp_token_store_disabled}),
                            reject
                    end;
                {error, Reason} ->
                    ?LOG_WARNING(#{what => mongooseim_amqp_event_invalid, reason => Reason}),
                    reject
            end;
        _ ->
            ?LOG_WARNING(#{what => mongooseim_amqp_invalid_jid}),
            reject
    end.

is_sent_routing_key(RoutingKey) when is_binary(RoutingKey) ->
    Size = byte_size(RoutingKey),
    Size >= 5 andalso binary:part(RoutingKey, Size - 5, 5) =:= <<"_sent">>;
is_sent_routing_key(_) ->
    false.

%% -------------------------------------------------------------------
%% AMQP setup & channel lifecycle
%% -------------------------------------------------------------------

subscribe(Conn, #{queue := Queue} = Cfg) ->
    try
        {ok, Ch} = amqp_connection:open_channel(Conn),
        link(Ch),
        #'basic.qos_ok'{} = amqp_channel:call(Ch, #'basic.qos'{
            prefetch_count = notifier_config:get(amqp_prefetch)
        }),
        case notifier_config:get(amqp_declare) of
            true -> declare(Ch, Cfg);
            false -> ok
        end,
        #'basic.consume_ok'{} = amqp_channel:subscribe(
            Ch, #'basic.consume'{queue = Queue, no_ack = false}, self()
        ),
        {ok, Ch}
    catch
        Class:Reason -> {error, {Class, Reason}}
    end.

declare(Ch, #{queue := Queue, exchanges := Exchanges, exchange_type := ExType, routing_keys := Keys}) ->
    #'queue.declare_ok'{} = amqp_channel:call(Ch, #'queue.declare'{queue = Queue, durable = true}),
    lists:foreach(
        fun(Exchange) ->
            #'exchange.declare_ok'{} = amqp_channel:call(Ch, #'exchange.declare'{
                exchange = Exchange, type = ExType, durable = false
            }),
            lists:foreach(
                fun(Key) ->
                    #'queue.bind_ok'{} = amqp_channel:call(Ch, #'queue.bind'{
                        queue = Queue, exchange = Exchange, routing_key = Key
                    })
                end,
                Keys
            )
        end,
        Exchanges
    ).

close_channel(#{channel := Ch, conn_ref := Ref} = S) ->
    case Ref of
        undefined -> ok;
        _ -> erlang:demonitor(Ref, [flush])
    end,
    case Ch of
        undefined ->
            ok;
        _ ->
            unlink(Ch),
            try
                amqp_channel:close(Ch)
            catch
                _:_ -> ok
            end
    end,
    S#{channel := undefined, conn := undefined, conn_ref := undefined}.

retry(S) ->
    erlang:send_after(?RETRY_MS, self(), connect),
    {noreply, S}.
