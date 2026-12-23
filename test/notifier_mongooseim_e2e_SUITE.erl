%% SPDX-License-Identifier: Apache-2.0
%%
%% Opt-in end-to-end Common Test suite against the unmodified stock
%% mongooseim/mongooseim:5.1.0 Docker image.
%%
%% Gated by MONGOOSEIM_E2E=true so normal `rebar3 ct' / `make test' runs
%% stay fast and skip this suite cleanly.
-module(notifier_mongooseim_e2e_SUITE).

-include_lib("common_test/include/ct.hrl").
-include_lib("stdlib/include/assert.hrl").

-compile([export_all, nowarn_export_all]).

-define(MIM_IMAGE, "mongooseim/mongooseim:5.1.0").
-define(PG_IMAGE, "postgres:17").
-define(RMQ_IMAGE, "rabbitmq:4-management").

-define(XMPP_DOMAIN, <<"e2e.localhost">>).
-define(NOTIFIER_PORT, 18082).
-define(MIM_HTTP_C2S_PORT, 15222).
-define(MIM_RMQ_C2S_PORT, 15223).
-define(PG_PORT, 15432).
-define(RMQ_PORT, 15673).
-define(API_KEY, "e2e-test-api-key").

all() ->
    [{group, http}, {group, rabbitmq}].

groups() ->
    [
        {http, [sequence], [
            http_push_offline_message_delivers_fcm,
            http_push_fcm_unregistered_returns_410_and_stops_subsequent_pushes,
            http_push_apns_unsupported_preserves_subscription
        ]},
        {rabbitmq, [sequence], [
            rabbitmq_chat_message_delivers_fcm_and_skips_missing_token,
            rabbitmq_fcm_unregistered_deletes_postgres_token
        ]}
    ].

init_per_suite(Config) ->
    case os:getenv("MONGOOSEIM_E2E") of
        "true" ->
            case os:find_executable("docker") of
                false ->
                    ct:fail(docker_not_found);
                _ ->
                    case sh("docker info >/dev/null 2>&1") of
                        {0, _} -> ok;
                        {Status, Out} -> ct:fail({docker_unavailable, Status, Out})
                    end,
                    RunId = integer_to_list(erlang:unique_integer([positive])),
                    Net = "notifier-e2e-net-" ++ RunId,
                    TmpDir = "/tmp/notifier-e2e-" ++ RunId,
                    ok = filelib:ensure_dir(filename:join(TmpDir, "keep")),
                    SaPath = write_test_service_account(TmpDir),
                    {0, _} = sh("docker network create " ++ Net),
                    [{run_id, RunId}, {docker_net, Net}, {tmp_dir, TmpDir}, {fcm_sa_path, SaPath} | Config]
            end;
        _ ->
            {skip, mongooseim_e2e_disabled}
    end.

end_per_suite(Config) ->
    _ = application:stop(erlang_notifier),
    try
        meck:unload()
    catch
        _:_ -> ok
    end,
    RunId = ?config(run_id, Config),
    Net = ?config(docker_net, Config),
    TmpDir = ?config(tmp_dir, Config),
    remove_containers(RunId),
    case RunId of
        undefined ->
            ok;
        _ ->
            _ = sh("docker volume rm -f notifier-e2e-rmq-vol-" ++ RunId ++ " >/dev/null 2>&1 || true")
    end,
    case Net of
        undefined -> ok;
        _ -> _ = sh("docker network rm " ++ Net ++ " >/dev/null 2>&1 || true")
    end,
    case TmpDir of
        undefined -> ok;
        _ -> _ = sh("rm -rf " ++ TmpDir)
    end,
    ok.

init_per_group(http, Config) ->
    RunId = ?config(run_id, Config),
    TmpDir = ?config(tmp_dir, Config),
    MimName = "notifier-e2e-mim-http-" ++ RunId,
    TomlPath = filename:join(TmpDir, "mongooseim-http.toml"),
    ok = file:write_file(TomlPath, mim_http_toml()),
    SaPath = ?config(fcm_sa_path, Config),
    try
        {ok, _} = application:ensure_all_started(inets),
        boot_notifier([
            {"API_ENABLED", "true"},
            {"HTTP_PORT", integer_to_list(?NOTIFIER_PORT)},
            {"API_KEY", ""},
            {"TOKEN_STORE", "none"},
            {"AMQP_ENABLED", "false"},
            {"FCM_SERVICE_ACCOUNT_JSON", SaPath},
            {"FCM_PROJECT_ID", ""},
            {"MONGOOSEIM_HTTP_ROUTE", "/v3/notification/:device_id"}
        ]),
        Cmd = lists:flatten(
            io_lib:format(
                "docker run -d --name ~s --platform linux/amd64 -e JOIN_CLUSTER=false "
                "--add-host=host.docker.internal:host-gateway "
                "-p 127.0.0.1:~p:5222 "
                "-v ~s:/member/mongooseim.toml:ro ~s",
                [MimName, ?MIM_HTTP_C2S_PORT, TomlPath, ?MIM_IMAGE]
            )
        ),
        {0, _} = sh(Cmd),
        ok = wait_for_mongooseim(MimName, ?MIM_HTTP_C2S_PORT),
        ok = register_xmpp_user(MimName, "alice", "alicepass"),
        ok = register_xmpp_user(MimName, "bob", "bobpass"),
        %% One recipient per HTTP test: push subscriptions persist per user,
        %% so sharing Bob would leak subscriptions between tests.
        ok = register_xmpp_user(MimName, "bobdead", "bobdeadpass"),
        ok = register_xmpp_user(MimName, "bobios", "bobiospass"),
        [{mim_container, MimName}, {c2s_port, ?MIM_HTTP_C2S_PORT} | Config]
    catch
        Class:Reason:Stack ->
            capture_container_diagnostics(MimName, "mongooseim-http", fun() ->
                probe_mim_diag(MimName, ?MIM_HTTP_C2S_PORT)
            end),
            cleanup_http_group(MimName),
            ct:fail({group_init_failed, http, Class, sanitize_term(Reason), sanitize_term(Stack)})
    end;
init_per_group(rabbitmq, Config) ->
    RunId = ?config(run_id, Config),
    Net = ?config(docker_net, Config),
    TmpDir = ?config(tmp_dir, Config),
    PgName = "notifier-e2e-pg-" ++ RunId,
    RmqName = "notifier-e2e-rmq-" ++ RunId,
    RmqVol = "notifier-e2e-rmq-vol-" ++ RunId,
    MimName = "notifier-e2e-mim-rmq-" ++ RunId,
    Queue = "mongooseim.e2e.events." ++ RunId,
    try
        {0, _} = sh("docker volume create " ++ RmqVol),
        %% Start isolated Postgres
        PgCmd = lists:flatten(
            io_lib:format(
                "docker run -d --name ~s --network ~s --network-alias postgres "
                "-e POSTGRES_USER=notifier_e2e -e POSTGRES_PASSWORD=notifier_e2e_pass "
                "-e POSTGRES_DB=notifier_e2e -p 127.0.0.1:~p:5432 ~s",
                [PgName, Net, ?PG_PORT, ?PG_IMAGE]
            )
        ),
        {0, _} = sh(PgCmd),
        %% Start isolated RabbitMQ with fresh volume storage and explicit test-only cookie
        RmqCmd = lists:flatten(
            io_lib:format(
                "docker run -d --name ~s --network ~s --network-alias rabbitmq "
                "-e RABBITMQ_ERLANG_COOKIE=e2e-test-rmq-cookie "
                "-v ~s:/var/lib/rabbitmq "
                "-p 127.0.0.1:~p:5672 ~s",
                [RmqName, Net, RmqVol, ?RMQ_PORT, ?RMQ_IMAGE]
            )
        ),
        {0, _} = sh(RmqCmd),
        ok = wait_for_postgres(PgName),
        ok = wait_for_rabbitmq(RmqName),
        {0, _} = sh(
            "docker exec --user rabbitmq " ++ RmqName ++ " rabbitmqctl add_user mim_e2e mim_e2e_pass"
        ),
        {0, _} = sh(
            "docker exec --user rabbitmq " ++ RmqName ++
                " rabbitmqctl set_permissions -p / mim_e2e '.*' '.*' '.*'"
        ),
        %% Write MongooseIM RabbitMQ config & start container
        TomlPath = filename:join(TmpDir, "mongooseim-rmq.toml"),
        ok = file:write_file(TomlPath, mim_rabbitmq_toml()),
        SaPath = ?config(fcm_sa_path, Config),
        {ok, _} = application:ensure_all_started(inets),
        boot_notifier([
            {"API_ENABLED", "true"},
            {"HTTP_PORT", integer_to_list(?NOTIFIER_PORT)},
            {"API_KEY", ?API_KEY},
            {"TOKEN_STORE", "postgres"},
            {"POSTGRES_HOST", "127.0.0.1"},
            {"POSTGRES_PORT", integer_to_list(?PG_PORT)},
            {"POSTGRES_USER", "notifier_e2e"},
            {"POSTGRES_PASSWORD", "notifier_e2e_pass"},
            {"POSTGRES_DATABASE", "notifier_e2e"},
            {"POSTGRES_SSL", "false"},
            {"AMQP_ENABLED", "true"},
            {"AMQP_HOST", "127.0.0.1"},
            {"AMQP_PORT", integer_to_list(?RMQ_PORT)},
            {"AMQP_USER", "mim_e2e"},
            {"AMQP_PASSWORD", "mim_e2e_pass"},
            {"AMQP_VHOST", "/"},
            {"AMQP_DECLARE", "true"},
            {"FCM_SERVICE_ACCOUNT_JSON", SaPath},
            {"FCM_PROJECT_ID", ""},
            {"MONGOOSEIM_AMQP_QUEUE", Queue},
            {"MONGOOSEIM_AMQP_EXCHANGES", "chat_msg,groupchat_msg"},
            {"MONGOOSEIM_AMQP_EXCHANGE_TYPE", "topic"},
            {"MONGOOSEIM_AMQP_ROUTING_KEYS", "#.chat_msg_recv,#.groupchat_msg_recv"}
        ]),
        MimCmd = lists:flatten(
            io_lib:format(
                "docker run -d --name ~s --network ~s --platform linux/amd64 -e JOIN_CLUSTER=false "
                "-p 127.0.0.1:~p:5222 "
                "-v ~s:/member/mongooseim.toml:ro ~s",
                [MimName, Net, ?MIM_RMQ_C2S_PORT, TomlPath, ?MIM_IMAGE]
            )
        ),
        {0, _} = sh(MimCmd),
        ok = wait_for_mongooseim(MimName, ?MIM_RMQ_C2S_PORT),
        ok = register_xmpp_user(MimName, "alice", "alicepass"),
        ok = register_xmpp_user(MimName, "bob", "bobpass"),
        ok = register_xmpp_user(MimName, "carol", "carolpass"),
        ok = wait_for_amqp_consumer(RmqName, Queue),
        [
            {mim_container, MimName},
            {pg_container, PgName},
            {rmq_container, RmqName},
            {rmq_volume, RmqVol},
            {c2s_port, ?MIM_RMQ_C2S_PORT}
            | Config
        ]
    catch
        Class:Reason:Stack ->
            capture_container_diagnostics(PgName, "postgres", fun() ->
                sh("docker exec " ++ PgName ++ " pg_isready -U notifier_e2e 2>&1")
            end),
            capture_container_diagnostics(RmqName, "rabbitmq", fun() ->
                Running = sh(
                    "docker exec --user rabbitmq " ++ RmqName ++
                        " rabbitmq-diagnostics -q check_running 2>&1"
                ),
                PortConn = sh(
                    "docker exec --user rabbitmq " ++ RmqName ++
                        " rabbitmq-diagnostics -q check_port_connectivity 2>&1"
                ),
                {Running, PortConn}
            end),
            capture_container_diagnostics(MimName, "mongooseim-rmq", fun() ->
                probe_mim_diag(MimName, ?MIM_RMQ_C2S_PORT)
            end),
            cleanup_rabbitmq_group([MimName, RmqName, PgName], RmqVol),
            ct:fail({group_init_failed, rabbitmq, Class, sanitize_term(Reason), sanitize_term(Stack)})
    end.

end_per_group(http, Config) ->
    cleanup_http_group(?config(mim_container, Config)),
    ok;
end_per_group(rabbitmq, Config) ->
    Names = [
        proplists:get_value(Key, Config)
     || Key <- [mim_container, rmq_container, pg_container]
    ],
    RmqVol = proplists:get_value(rmq_volume, Config),
    cleanup_rabbitmq_group(Names, RmqVol),
    ok.

init_per_testcase(_Case, Config) ->
    case notifier_config:token_store_enabled() of
        true -> {updated, _} = rdbms:sql_query("DELETE FROM device_tokens");
        false -> ok
    end,
    ets:new(e2e_sent, [named_table, public, duplicate_bag]),
    meck:new(notifier_httpc, [passthrough]),
    mock_fcm_response(fun(_) -> {ok, {200, [], <<"{\"name\":\"projects/e2e-project/messages/1\"}">>}} end),
    Config.

end_per_testcase(_Case, _Config) ->
    try
        meck:unload()
    catch
        _:_ -> ok
    end,
    case ets:whereis(e2e_sent) of
        undefined -> ok;
        _ -> ets:delete(e2e_sent)
    end,
    ok.

%% -------------------------------------------------------------------
%% HTTP E2E test cases (mod_push_service_mongoosepush)
%% -------------------------------------------------------------------

http_push_offline_message_delivers_fcm(Config) ->
    Port = ?config(c2s_port, Config),
    Token = <<"e2e-fcm-token-http-1">>,
    BodyText = <<"Hello via MongooseIM HTTP">>,
    {ok, Bob} = notifier_xmpp_c2s_helper:connect(
        "127.0.0.1", Port, ?XMPP_DOMAIN, <<"bob">>, <<"bobpass">>, <<"mobile">>
    ),
    ok = notifier_xmpp_c2s_helper:enable_push(
        Bob, <<"pubsub.e2e.localhost">>, <<"bob-android">>, <<"fcm">>, Token, false
    ),
    ok = notifier_xmpp_c2s_helper:disconnect(Bob),
    %% Give MongooseIM a moment to mark Bob offline before Alice sends.
    timer:sleep(300),
    {ok, Alice} = notifier_xmpp_c2s_helper:connect(
        "127.0.0.1", Port, ?XMPP_DOMAIN, <<"alice">>, <<"alicepass">>, <<"desktop">>
    ),
    ok = notifier_xmpp_c2s_helper:send_message(Alice, <<"bob@e2e.localhost">>, <<"msg-http-1">>, BodyText),
    Sent = wait_for_sent(1, 10000),
    ok = notifier_xmpp_c2s_helper:disconnect(Alice),
    ?assertEqual(1, length(Sent)),
    [{fcm, Payload}] = Sent,
    Msg = maps:get(<<"message">>, Payload),
    ?assertEqual(Token, maps:get(<<"token">>, Msg)),
    Notif = maps:get(<<"notification">>, Msg),
    ?assertEqual(BodyText, maps:get(<<"body">>, Notif)).

http_push_fcm_unregistered_returns_410_and_stops_subsequent_pushes(Config) ->
    Port = ?config(c2s_port, Config),
    Token = <<"e2e-fcm-token-dead-1">>,
    mock_fcm_response(fun(_) ->
        {ok, {404, [], <<"{\"error\":{\"code\":404,\"status\":\"NOT_FOUND\"}}">>}}
    end),
    {ok, Bob} = notifier_xmpp_c2s_helper:connect(
        "127.0.0.1", Port, ?XMPP_DOMAIN, <<"bobdead">>, <<"bobdeadpass">>, <<"mobile">>
    ),
    ok = notifier_xmpp_c2s_helper:enable_push(
        Bob, <<"pubsub.e2e.localhost">>, <<"bob-dead">>, <<"fcm">>, Token, false
    ),
    ok = notifier_xmpp_c2s_helper:disconnect(Bob),
    timer:sleep(300),
    {ok, Alice} = notifier_xmpp_c2s_helper:connect(
        "127.0.0.1", Port, ?XMPP_DOMAIN, <<"alice">>, <<"alicepass">>, <<"desktop">>
    ),
    ok = notifier_xmpp_c2s_helper:send_message(
        Alice, <<"bobdead@e2e.localhost">>, <<"msg-http-dead-1">>, <<"First attempt">>
    ),
    FirstSent = wait_for_sent(1, 10000),
    ?assertEqual(1, length(FirstSent)),
    %% Allow MongooseIM to process HTTP 410 and delete the push subscription.
    timer:sleep(500),
    ets:delete_all_objects(e2e_sent),
    mock_fcm_response(fun(_) -> {ok, {200, [], <<"{\"name\":\"projects/e2e-project/messages/2\"}">>}} end),
    ok = notifier_xmpp_c2s_helper:send_message(
        Alice, <<"bobdead@e2e.localhost">>, <<"msg-http-dead-2">>, <<"Second attempt">>
    ),
    timer:sleep(1000),
    ok = notifier_xmpp_c2s_helper:disconnect(Alice),
    ?assertEqual([], ets:tab2list(e2e_sent)).

http_push_apns_unsupported_preserves_subscription(Config) ->
    Port = ?config(c2s_port, Config),
    {ok, Bob} = notifier_xmpp_c2s_helper:connect(
        "127.0.0.1", Port, ?XMPP_DOMAIN, <<"bobios">>, <<"bobiospass">>, <<"ios">>
    ),
    ok = notifier_xmpp_c2s_helper:enable_push(
        Bob, <<"pubsub.e2e.localhost">>, <<"bob-ios">>, <<"apns">>, <<"e2e-apns-token-1">>, false
    ),
    ok = notifier_xmpp_c2s_helper:disconnect(Bob),
    timer:sleep(300),
    {ok, Alice} = notifier_xmpp_c2s_helper:connect(
        "127.0.0.1", Port, ?XMPP_DOMAIN, <<"alice">>, <<"alicepass">>, <<"desktop">>
    ),
    ok = notifier_xmpp_c2s_helper:send_message(
        Alice, <<"bobios@e2e.localhost">>, <<"msg-http-apns-1">>, <<"APNs unsupported">>
    ),
    timer:sleep(1000),
    ok = notifier_xmpp_c2s_helper:disconnect(Alice),
    %% Standard APNs returns HTTP 501 (unsupported_provider) and dispatches 0 FCM calls.
    ?assertEqual([], ets:tab2list(e2e_sent)).

%% -------------------------------------------------------------------
%% RabbitMQ E2E test cases (mod_event_pusher_rabbit)
%% -------------------------------------------------------------------

rabbitmq_chat_message_delivers_fcm_and_skips_missing_token(Config) ->
    Port = ?config(c2s_port, Config),
    Token = <<"e2e-fcm-token-rmq-1">>,
    BodyText = <<"Hello via MongooseIM RabbitMQ">>,
    ok = register_pg_token(<<"bob@e2e.localhost">>, Token),
    {ok, Alice} = notifier_xmpp_c2s_helper:connect(
        "127.0.0.1", Port, ?XMPP_DOMAIN, <<"alice">>, <<"alicepass">>, <<"desktop">>
    ),
    {ok, Bob} = notifier_xmpp_c2s_helper:connect(
        "127.0.0.1", Port, ?XMPP_DOMAIN, <<"bob">>, <<"bobpass">>, <<"mobile">>
    ),
    ok = notifier_xmpp_c2s_helper:send_message(Alice, <<"bob@e2e.localhost">>, <<"msg-rmq-1">>, BodyText),
    Sent = wait_for_sent(1, 10000),
    ?assertEqual(1, length(Sent)),
    [{fcm, Payload}] = Sent,
    Msg = maps:get(<<"message">>, Payload),
    ?assertEqual(Token, maps:get(<<"token">>, Msg)),
    Notif = maps:get(<<"notification">>, Msg),
    ?assertEqual(BodyText, maps:get(<<"body">>, Notif)),
    %% Message to user without registered token produces 0 additional dispatches.
    ets:delete_all_objects(e2e_sent),
    ok = notifier_xmpp_c2s_helper:send_message(
        Alice, <<"carol@e2e.localhost">>, <<"msg-rmq-2">>, <<"No token">>
    ),
    timer:sleep(1000),
    ok = notifier_xmpp_c2s_helper:disconnect(Bob),
    ok = notifier_xmpp_c2s_helper:disconnect(Alice),
    ?assertEqual([], ets:tab2list(e2e_sent)).

rabbitmq_fcm_unregistered_deletes_postgres_token(Config) ->
    Port = ?config(c2s_port, Config),
    Token = <<"e2e-fcm-token-rmq-dead">>,
    ok = register_pg_token(<<"bob@e2e.localhost">>, Token),
    mock_fcm_response(fun(_) ->
        {ok, {404, [], <<"{\"error\":{\"code\":404,\"status\":\"NOT_FOUND\"}}">>}}
    end),
    {ok, Alice} = notifier_xmpp_c2s_helper:connect(
        "127.0.0.1", Port, ?XMPP_DOMAIN, <<"alice">>, <<"alicepass">>, <<"desktop">>
    ),
    ok = notifier_xmpp_c2s_helper:send_message(
        Alice, <<"bob@e2e.localhost">>, <<"msg-rmq-dead-1">>, <<"Dead token">>
    ),
    FirstSent = wait_for_sent(1, 10000),
    ?assertEqual(1, length(FirstSent)),
    ok = wait_for_pg_token_deleted(<<"bob@e2e.localhost">>, 10000),
    ets:delete_all_objects(e2e_sent),
    mock_fcm_response(fun(_) -> {ok, {200, [], <<"{\"name\":\"projects/e2e-project/messages/3\"}">>}} end),
    ok = notifier_xmpp_c2s_helper:send_message(
        Alice, <<"bob@e2e.localhost">>, <<"msg-rmq-dead-2">>, <<"After delete">>
    ),
    timer:sleep(1000),
    ok = notifier_xmpp_c2s_helper:disconnect(Alice),
    ?assertEqual([], ets:tab2list(e2e_sent)).

%% -------------------------------------------------------------------
%% Helpers
%% -------------------------------------------------------------------

boot_notifier(Env) ->
    _ = application:stop(erlang_notifier),
    _ = application:unload(erlang_notifier),
    [os:putenv(K, V) || {K, V} <- Env],
    {ok, _} = application:ensure_all_started(erlang_notifier),
    ok.

write_test_service_account(Dir) ->
    SaPath = filename:join(Dir, "service-account.json"),
    RsaKey = public_key:generate_key({rsa, 2048, 65537}),
    RsaPem = public_key:pem_encode([public_key:pem_entry_encode('RSAPrivateKey', RsaKey)]),
    ok = file:write_file(
        SaPath,
        jsx:encode(#{
            <<"type">> => <<"service_account">>,
            <<"project_id">> => <<"e2e-project">>,
            <<"client_email">> => <<"notifier@e2e-project.iam.gserviceaccount.com">>,
            <<"private_key">> => RsaPem
        })
    ),
    SaPath.

mock_fcm_response(RespFun) ->
    meck:expect(notifier_httpc, post, fun(Url, _Headers, _ContentType, Body) ->
        case lists:prefix("https://oauth2.googleapis.com/", Url) of
            true ->
                {ok,
                    {200, [],
                        jsx:encode(#{<<"access_token">> => <<"e2e-access-token">>, <<"expires_in">> => 3600})}};
            false ->
                Payload = jsx:decode(Body, [return_maps]),
                ets:insert(e2e_sent, {fcm, Payload}),
                RespFun(Payload)
        end
    end).

register_pg_token(UserId, Token) ->
    Url = lists:flatten(io_lib:format("http://127.0.0.1:~p/v1/tokens", [?NOTIFIER_PORT])),
    Headers = [{"authorization", "Bearer " ++ ?API_KEY}],
    Body = jsx:encode(#{
        <<"user_id">> => UserId,
        <<"provider">> => <<"fcm">>,
        <<"platform">> => <<"android">>,
        <<"token">> => Token
    }),
    {ok, {{_, 204, _}, _, _}} = httpc:request(post, {Url, Headers, "application/json", Body}, [], []),
    ok.

wait_for_sent(ExpectedCount, TimeoutMs) ->
    Deadline = erlang:monotonic_time(millisecond) + TimeoutMs,
    wait_for_sent_loop(ExpectedCount, Deadline).

wait_for_sent_loop(ExpectedCount, Deadline) ->
    Items = ets:tab2list(e2e_sent),
    case length(Items) >= ExpectedCount of
        true ->
            Items;
        false ->
            case erlang:monotonic_time(millisecond) >= Deadline of
                true ->
                    Items;
                false ->
                    timer:sleep(100),
                    wait_for_sent_loop(ExpectedCount, Deadline)
            end
    end.

wait_for_pg_token_deleted(UserId, TimeoutMs) ->
    Deadline = erlang:monotonic_time(millisecond) + TimeoutMs,
    wait_for_pg_token_deleted_loop(UserId, Deadline).

wait_for_pg_token_deleted_loop(UserId, Deadline) ->
    {selected, Rows} = rdbms:sql_query("SELECT token FROM device_tokens WHERE user_id = $1", [UserId]),
    case Rows of
        [] ->
            ok;
        _ ->
            case erlang:monotonic_time(millisecond) >= Deadline of
                true ->
                    {error, {token_still_present, Rows}};
                false ->
                    timer:sleep(100),
                    wait_for_pg_token_deleted_loop(UserId, Deadline)
            end
    end.

register_xmpp_user(MimName, User, Pass) ->
    Cmd = lists:flatten(
        io_lib:format(
            "docker exec ~s /usr/lib/mongooseim/bin/mongooseimctl register_identified ~s ~s ~s",
            [
                shell_quote(MimName),
                shell_quote(User),
                shell_quote(binary_to_list(?XMPP_DOMAIN)),
                shell_quote(Pass)
            ]
        )
    ),
    case sh(Cmd) of
        {0, _} ->
            ok;
        {Status, Out} ->
            error({register_xmpp_user_failed, User, Status, sanitize_diagnostics(Out)})
    end.

wait_for_mongooseim(MimName, C2sPort) ->
    wait_until_container(
        MimName,
        fun() ->
            notifier_xmpp_c2s_helper:probe_stream("127.0.0.1", C2sPort, ?XMPP_DOMAIN, 2000) =:= ok
        end,
        60000,
        mongooseim_start_timeout
    ).

wait_for_postgres(PgName) ->
    wait_until_container(
        PgName,
        fun() ->
            case sh("docker exec " ++ PgName ++ " pg_isready -U notifier_e2e >/dev/null 2>&1") of
                {0, _} -> tcp_reachable("127.0.0.1", ?PG_PORT);
                _ -> false
            end
        end,
        45000,
        postgres_start_timeout
    ).

wait_for_rabbitmq(RmqName) ->
    wait_until_container(
        RmqName,
        fun() ->
            RmqPrefix = "docker exec --user rabbitmq " ++ RmqName,
            case sh(RmqPrefix ++ " rabbitmq-diagnostics -q check_running >/dev/null 2>&1") of
                {0, _} ->
                    case
                        sh(
                            RmqPrefix ++
                                " rabbitmq-diagnostics -q check_port_connectivity >/dev/null 2>&1"
                        )
                    of
                        {0, _} -> tcp_reachable("127.0.0.1", ?RMQ_PORT);
                        _ -> false
                    end;
                _ ->
                    false
            end
        end,
        45000,
        rabbitmq_start_timeout
    ).

wait_for_amqp_consumer(RmqName, Queue) ->
    Cmd = lists:flatten(
        io_lib:format(
            "docker exec --user rabbitmq ~s rabbitmqctl list_queues -p / name consumers 2>/dev/null | grep -q '^~s[[:space:]]\\+1$'",
            [RmqName, Queue]
        )
    ),
    wait_until_container(RmqName, fun() -> element(1, sh(Cmd)) =:= 0 end, 30000, amqp_consumer_timeout).

wait_until_container(ContainerName, Fun, TimeoutMs, ErrTag) ->
    Deadline = erlang:monotonic_time(millisecond) + TimeoutMs,
    wait_until_container_loop(ContainerName, Fun, Deadline, ErrTag).

wait_until_container_loop(ContainerName, Fun, Deadline, ErrTag) ->
    case container_state(ContainerName) of
        {running, _} ->
            case Fun() of
                true ->
                    ok;
                false ->
                    case erlang:monotonic_time(millisecond) >= Deadline of
                        true ->
                            {error, ErrTag};
                        false ->
                            timer:sleep(500),
                            wait_until_container_loop(ContainerName, Fun, Deadline, ErrTag)
                    end
            end;
        {exited, StateInfo} ->
            {error, {container_exited, ErrTag, StateInfo}};
        {missing, StateInfo} ->
            {error, {container_missing, ErrTag, StateInfo}}
    end.

container_state(Name) ->
    Fmt =
        "{{.State.Status}}|{{.State.ExitCode}}|{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}|{{.State.Error}}",
    case sh("docker inspect --format '" ++ Fmt ++ "' " ++ shell_quote(Name) ++ " 2>&1") of
        {0, Out} ->
            Trimmed = string:trim(Out),
            case string:split(Trimmed, "|", all) of
                ["running" | _] -> {running, Trimmed};
                ["created" | _] -> {running, Trimmed};
                _ -> {exited, Trimmed}
            end;
        {_, Out} ->
            {missing, string:trim(Out)}
    end.

capture_container_diagnostics(Name, Label, ReadinessFun) ->
    Fmt =
        "status={{.State.Status}} exit_code={{.State.ExitCode}} oom_killed={{.State.OOMKilled}} health={{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}} error={{.State.Error}}",
    {InspectExit, InspectOut} = sh(
        "docker inspect --format '" ++ Fmt ++ "' " ++ shell_quote(Name) ++ " 2>&1"
    ),
    {LogsExit, LogsOut} = sh("docker logs --tail 80 " ++ shell_quote(Name) ++ " 2>&1"),
    %% MongooseIM application logs (mongooseim.log, crash.log, erlang.log.*);
    %% entrypoint output alone hides Erlang crash reports.
    {AppLogsExit, AppLogsOut} = capture_app_logs(Name),
    ReadinessDiag =
        case ReadinessFun of
            undefined ->
                "n/a";
            _ ->
                try
                    ReadinessFun()
                catch
                    C:R -> io_lib:format("~p:~p", [C, R])
                end
        end,
    ct:pal(
        "=== Container diagnostics (~s / ~s) ===~n"
        "inspect (~p): ~s~n"
        "readiness: ~s~n"
        "logs (~p):~n~s~n"
        "app logs (~p):~n~s",
        [
            Label,
            Name,
            InspectExit,
            sanitize_diagnostics(InspectOut),
            sanitize_term(ReadinessDiag),
            LogsExit,
            sanitize_diagnostics(LogsOut),
            AppLogsExit,
            sanitize_diagnostics(AppLogsOut)
        ]
    ),
    ok.

%% Copies /var/log/mongooseim out of the container (docker cp also works on an exited
%% container) and keeps the real exit codes of docker cp and tail, not of a pipe's last stage.
capture_app_logs(Name) ->
    case sh("mktemp -d") of
        {0, TmpOut} ->
            Dir = string:trim(TmpOut),
            {CpExit, CpOut} = sh(
                "docker cp " ++ shell_quote(Name) ++ ":/var/log/mongooseim " ++
                    shell_quote(Dir) ++ " 2>&1"
            ),
            {TailExit, TailOut} = sh("tail -n 100 " ++ shell_quote(Dir) ++ "/mongooseim/* 2>&1"),
            _ = sh("rm -rf " ++ shell_quote(Dir)),
            {{docker_cp, CpExit, tail, TailExit}, CpOut ++ last_lines(TailOut, 400)};
        {Exit, Out} ->
            {{mktemp, Exit}, Out}
    end.

last_lines(Text, Max) ->
    Lines = string:split(Text, "\n", all),
    Keep = lists:nthtail(max(0, length(Lines) - Max), Lines),
    lists:flatten(lists:join("\n", Keep)).

probe_mim_diag(MimName, C2sPort) ->
    StreamProbe = notifier_xmpp_c2s_helper:probe_stream("127.0.0.1", C2sPort, ?XMPP_DOMAIN, 2000),
    CtlStatus = sh(
        "docker exec " ++ shell_quote(MimName) ++ " /usr/lib/mongooseim/bin/mongooseimctl status 2>&1"
    ),
    {StreamProbe, CtlStatus}.

sanitize_diagnostics(Text) ->
    Bin = iolist_to_binary(Text),
    ByValue = lists:foldl(
        fun(Secret, Acc) -> binary:replace(Acc, Secret, <<"***">>, [global]) end,
        Bin,
        diagnostic_secret_variants()
    ),
    Redacted = lists:foldl(
        fun({Pattern, Replacement, Opts}, Acc) ->
            re:replace(Acc, Pattern, Replacement, [global, {return, binary} | Opts])
        end,
        ByValue,
        diagnostic_redaction_patterns()
    ),
    binary_to_list(Redacted).

%% Any term (readiness results, crash reasons, stack traces) goes through the same redaction.
sanitize_term(Term) ->
    sanitize_diagnostics(io_lib:format("~p", [Term])).

diagnostic_secret_variants() ->
    Secrets = [
        <<"e2e-test-rmq-cookie">>,
        <<"notifier_e2e_pass">>,
        <<"mim_e2e_pass">>,
        <<?API_KEY>>,
        <<"alicepass">>,
        <<"bobpass">>,
        <<"carolpass">>
    ],
    Variants = [V || S <- Secrets, V <- secret_variants(S), V =/= <<>>],
    %% Longest first, so a secret inside a longer variant is redacted whole.
    lists:sort(fun(A, B) -> byte_size(A) >= byte_size(B) end, lists:usort(Variants)).

%% Raw, percent-encoded, base64 and hex (both cases) copies of each secret.
secret_variants(Secret) ->
    Hex = iolist_to_binary([io_lib:format("~2.16.0b", [C]) || <<C>> <= Secret]),
    [Secret, percent_encode(Secret), base64:encode(Secret), Hex, string:uppercase(Hex)].

percent_encode(Bin) ->
    iolist_to_binary([percent_char(C) || <<C>> <= Bin]).

percent_char(C) when
    C >= $a, C =< $z;
    C >= $A, C =< $Z;
    C >= $0, C =< $9;
    C =:= $-;
    C =:= $.;
    C =:= $_;
    C =:= $~
->
    C;
percent_char(C) ->
    io_lib:format("%~2.16.0B", [C]).

%% Pattern-based redaction for credentials we do not know by value.
diagnostic_redaction_patterns() ->
    [
        {"(?i)(passw(?:or)?d|secret|api[_-]?key|cookie)([\"']?\\s*[:=]\\s*[\"']?)[^\\s,\"'}&]+", "\\1\\2***",
            []},
        {"(?i)(authorization:\\s*(?:bearer|basic)\\s+)\\S+", "\\1***", []},
        {"(<auth[^>]*>)[^<]+(</auth>)", "\\1***\\2", []},
        {"-----BEGIN [A-Z ]*PRIVATE KEY-----.*?-----END [A-Z ]*PRIVATE KEY-----", "***", [dotall]}
    ].

cleanup_http_group(MimName) ->
    _ = application:stop(erlang_notifier),
    case MimName of
        undefined -> ok;
        _ -> _ = sh("docker rm -f " ++ shell_quote(MimName) ++ " >/dev/null 2>&1 || true")
    end,
    ok.

cleanup_rabbitmq_group(Names, RmqVol) ->
    _ = application:stop(erlang_notifier),
    lists:foreach(
        fun
            (undefined) -> ok;
            (Name) -> _ = sh("docker rm -f " ++ shell_quote(Name) ++ " >/dev/null 2>&1 || true")
        end,
        Names
    ),
    case RmqVol of
        undefined -> ok;
        _ -> _ = sh("docker volume rm -f " ++ shell_quote(RmqVol) ++ " >/dev/null 2>&1 || true")
    end,
    ok.

tcp_reachable(Host, Port) ->
    case gen_tcp:connect(Host, Port, [], 1000) of
        {ok, S} ->
            gen_tcp:close(S),
            true;
        {error, _} ->
            false
    end.

remove_containers(undefined) ->
    ok;
remove_containers(RunId) ->
    Names = [
        "notifier-e2e-mim-http-" ++ RunId,
        "notifier-e2e-mim-rmq-" ++ RunId,
        "notifier-e2e-rmq-" ++ RunId,
        "notifier-e2e-pg-" ++ RunId
    ],
    lists:foreach(
        fun(Name) -> _ = sh("docker rm -f " ++ Name ++ " >/dev/null 2>&1 || true") end,
        Names
    ).

sh(Cmd) ->
    Port = open_port({spawn, "/bin/sh -c " ++ shell_quote(Cmd)}, [exit_status, stderr_to_stdout, binary]),
    collect_port(Port, []).

collect_port(Port, Acc) ->
    receive
        {Port, {data, Data}} ->
            collect_port(Port, [Data | Acc]);
        {Port, {exit_status, Status}} ->
            Out = binary_to_list(iolist_to_binary(lists:reverse(Acc))),
            {Status, Out}
    end.

shell_quote(Str) ->
    "'" ++
        lists:flatten([
            case C of
                $' -> "'\"'\"'";
                _ -> [C]
            end
         || C <- Str
        ]) ++ "'".

mim_http_toml() ->
    [
        "[general]\n",
        "  loglevel = \"info\"\n",
        "  hosts = [\"e2e.localhost\"]\n",
        "  registration_timeout = \"infinity\"\n",
        "  default_server_domain = \"e2e.localhost\"\n"
        "\n",
        "[listen]\n",
        "  [[listen.c2s]]\n",
        "    port = 5222\n",
        "    access = \"c2s\"\n",
        "    shaper = \"c2s_shaper\"\n",
        "    max_stanza_size = 262144\n",
        "    tls.mode = \"starttls\"\n",
        "    tls.certfile = \"priv/ssl/fake_server.pem\"\n",
        "    tls.dhfile = \"priv/ssl/fake_dh_server.pem\"\n"
        "\n",
        "[auth]\n",
        "  methods = [\"internal\"]\n",
        "  sasl_mechanisms = [\"plain\"]\n",
        "  [auth.internal]\n"
        "\n",
        "[outgoing_pools.http.mongoose_push_http]\n",
        "  scope = \"global\"\n",
        "  workers = 10\n",
        "  [outgoing_pools.http.mongoose_push_http.connection]\n",
        io_lib:format("    host = \"http://host.docker.internal:~p\"\n", [?NOTIFIER_PORT]),
        "    path_prefix = \"/\"\n",
        "    request_timeout = 10000\n"
        "\n",
        "[modules.mod_pubsub]\n",
        "  plugins = [\"push\"]\n"
        "\n",
        "[modules.mod_event_pusher]\n",
        "  [modules.mod_event_pusher.push]\n",
        "    backend = \"mnesia\"\n",
        "    wpool.workers = 10\n",
        "    virtual_pubsub_hosts = [\"pubsub.@HOST@\"]\n"
        "\n",
        "[modules.mod_push_service_mongoosepush]\n",
        "  pool_name = \"mongoose_push_http\"\n",
        "  api_version = \"v3\"\n",
        "  max_http_connections = 10\n"
        "\n",
        "[modules.mod_offline]\n",
        "  backend = \"mnesia\"\n"
        "\n",
        "[shaper.normal]\n",
        "  max_rate = 1000\n"
        "\n",
        "[acl]\n",
        "  local = [{}]\n"
        "\n",
        "[access]\n",
        "  c2s = [{acl = \"all\", value = \"allow\"}]\n",
        "  c2s_shaper = [{acl = \"all\", value = \"normal\"}]\n"
    ].

mim_rabbitmq_toml() ->
    [
        "[general]\n",
        "  loglevel = \"info\"\n",
        "  hosts = [\"e2e.localhost\"]\n",
        "  registration_timeout = \"infinity\"\n",
        "  default_server_domain = \"e2e.localhost\"\n"
        "\n",
        "[listen]\n",
        "  [[listen.c2s]]\n",
        "    port = 5222\n",
        "    access = \"c2s\"\n",
        "    shaper = \"c2s_shaper\"\n",
        "    max_stanza_size = 262144\n",
        "    tls.mode = \"starttls\"\n",
        "    tls.certfile = \"priv/ssl/fake_server.pem\"\n",
        "    tls.dhfile = \"priv/ssl/fake_dh_server.pem\"\n"
        "\n",
        "[auth]\n",
        "  methods = [\"internal\"]\n",
        "  sasl_mechanisms = [\"plain\"]\n",
        "  [auth.internal]\n"
        "\n",
        "[outgoing_pools.rabbit.event_pusher]\n",
        "  workers = 5\n",
        "  [outgoing_pools.rabbit.event_pusher.connection]\n",
        "    host = \"rabbitmq\"\n",
        "    port = 5672\n",
        "    username = \"mim_e2e\"\n",
        "    password = \"mim_e2e_pass\"\n",
        "    confirms_enabled = false\n"
        "\n",
        "[modules.mod_event_pusher]\n",
        "  [modules.mod_event_pusher.rabbit]\n",
        "    presence_exchange.name = \"presence\"\n",
        "    chat_msg_exchange.name = \"chat_msg\"\n",
        "    chat_msg_exchange.sent_topic = \"chat_msg_sent\"\n",
        "    chat_msg_exchange.recv_topic = \"chat_msg_recv\"\n",
        "    groupchat_msg_exchange.name = \"groupchat_msg\"\n",
        "    groupchat_msg_exchange.sent_topic = \"groupchat_msg_sent\"\n",
        "    groupchat_msg_exchange.recv_topic = \"groupchat_msg_recv\"\n"
        "\n",
        "[shaper.normal]\n",
        "  max_rate = 1000\n"
        "\n",
        "[acl]\n",
        "  local = [{}]\n"
        "\n",
        "[access]\n",
        "  c2s = [{acl = \"all\", value = \"allow\"}]\n",
        "  c2s_shaper = [{acl = \"all\", value = \"normal\"}]\n"
    ].
