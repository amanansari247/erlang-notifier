%%%----------------------------------------------------------------------
%%% File    : notifier_mongooseim_tests.erl
%%% Author  : Engineer-Gemini
%%% Purpose : Unit tests for native MongooseIM 5.1.0 HTTP & AMQP support
%%%----------------------------------------------------------------------
-module(notifier_mongooseim_tests).

-include_lib("eunit/include/eunit.hrl").

%% -------------------------------------------------------------------
%% Config validation tests
%% -------------------------------------------------------------------

config_http_route_test_() ->
    {
        setup,
        fun() -> application:get_env(erlang_notifier, mongooseim_http_route) end,
        fun
            (undefined) -> application:unset_env(erlang_notifier, mongooseim_http_route);
            ({ok, V}) -> application:set_env(erlang_notifier, mongooseim_http_route, V)
        end,
        [
            fun() ->
                application:unset_env(erlang_notifier, mongooseim_http_route),
                ?assertEqual({ok, "/v3/notification/:device_id"}, notifier_config:mongooseim_http_route()),
                ?assertEqual(
                    {ok, "/v3/notification", "/v3/notification/:device_id"},
                    notifier_config:notification_http_routes()
                )
            end,
            fun() ->
                application:set_env(erlang_notifier, mongooseim_http_route, "/push/v3/:device_id"),
                ?assertEqual({ok, "/push/v3/:device_id"}, notifier_config:mongooseim_http_route()),
                ?assertEqual(
                    {ok, "/push/v3", "/push/v3/:device_id"},
                    notifier_config:notification_http_routes()
                )
            end,
            fun() ->
                application:set_env(erlang_notifier, mongooseim_http_route, "v3/notification/:device_id"),
                ?assertEqual({error, mongooseim_http_route_invalid}, notifier_config:mongooseim_http_route())
            end,
            fun() ->
                application:set_env(erlang_notifier, mongooseim_http_route, "/v3/notification/"),
                ?assertEqual(
                    {error, mongooseim_http_route_missing_device_id}, notifier_config:mongooseim_http_route()
                )
            end,
            fun() ->
                application:set_env(erlang_notifier, mongooseim_http_route, "/v1/events"),
                ?assertEqual(
                    {error, mongooseim_http_route_missing_device_id}, notifier_config:mongooseim_http_route()
                )
            end,
            fun() ->
                application:set_env(erlang_notifier, mongooseim_http_route, "/v1/events/:device_id"),
                ?assertEqual(
                    {error, mongooseim_http_route_conflict}, notifier_config:notification_http_routes()
                )
            end,
            fun() ->
                application:set_env(erlang_notifier, mongooseim_http_route, "/v3/:device_id/push"),
                ?assertEqual(
                    {error, mongooseim_http_route_invalid}, notifier_config:notification_http_routes()
                )
            end,
            fun() ->
                application:set_env(
                    erlang_notifier, mongooseim_http_route, "/v3/notification/:device_id?a=1"
                ),
                ?assertEqual(
                    {error, mongooseim_http_route_invalid}, notifier_config:notification_http_routes()
                )
            end,
            fun() ->
                BadRoutes = [
                    "/v3/:tenant/:device_id",
                    "/v3/*/:device_id",
                    "/v3/[...]/:device_id",
                    "/v3/{a}/:device_id",
                    "/v3//push/:device_id",
                    "/v3/../:device_id",
                    "/v3/./:device_id",
                    123
                ],
                lists:foreach(
                    fun(R) ->
                        application:set_env(erlang_notifier, mongooseim_http_route, R),
                        ?assertEqual(
                            {error, mongooseim_http_route_invalid},
                            notifier_config:notification_http_routes()
                        )
                    end,
                    BadRoutes
                )
            end,
            fun() ->
                ReservedRoutes = [
                    "/health/:device_id",
                    "/health/sub/:device_id",
                    "/metrics/:device_id",
                    "/v1/tokens/:device_id",
                    "/api-docs/foo/:device_id"
                ],
                lists:foreach(
                    fun(R) ->
                        application:set_env(erlang_notifier, mongooseim_http_route, R),
                        ?assertEqual(
                            {error, mongooseim_http_route_conflict},
                            notifier_config:notification_http_routes()
                        )
                    end,
                    ReservedRoutes
                )
            end
        ]
    }.

notification_trails_constraints_test() ->
    [CollectionTrail, DeviceTrail] = notifier_notification_handler:trails(),
    ?assertEqual("/v3/notification", trails:path_match(CollectionTrail)),
    ?assertEqual("/v3/notification/:device_id", trails:path_match(DeviceTrail)),
    #{post := CollectionPost} = trails:metadata(CollectionTrail),
    #{post := DevicePost} = trails:metadata(DeviceTrail),
    #{'application/json' := #{schema := CollectionSchema}} = maps:get(
        content, maps:get(requestBody, CollectionPost)
    ),
    #{'application/json' := #{schema := DeviceSchema}} = maps:get(
        content, maps:get(requestBody, DevicePost)
    ),
    CollectionProps = maps:get(properties, CollectionSchema),
    DeviceProps = maps:get(properties, DeviceSchema),
    ?assertNot(maps:is_key(required, CollectionSchema)),
    ?assert(maps:is_key(tokens, CollectionProps)),
    ?assert(maps:is_key(user_ids, CollectionProps)),
    ?assertEqual([service], maps:get(required, DeviceSchema)),
    ?assertNot(maps:is_key(tokens, DeviceProps)),
    ?assertNot(maps:is_key(user_id, DeviceProps)),
    ?assertNot(maps:is_key(user_ids, DeviceProps)),
    ?assertNot(maps:is_key(exclude_device_ids, DeviceProps)),
    [#{name := device_id, schema := DeviceIdSchema}] = maps:get(parameters, DevicePost),
    ?assertEqual(#{type => string, minLength => 1, maxLength => 4096}, DeviceIdSchema).

config_amqp_test_() ->
    {
        setup,
        fun() ->
            {
                application:get_env(erlang_notifier, mongooseim_amqp_queue),
                application:get_env(erlang_notifier, mongooseim_amqp_exchange_type)
            }
        end,
        fun({Q, T}) ->
            restore_env(mongooseim_amqp_queue, Q),
            restore_env(mongooseim_amqp_exchange_type, T)
        end,
        [
            fun() ->
                application:unset_env(erlang_notifier, mongooseim_amqp_queue),
                ?assertEqual({ok, disabled}, notifier_config:mongooseim_amqp_config())
            end,
            fun() ->
                application:set_env(erlang_notifier, mongooseim_amqp_queue, <<"notifier.events">>),
                ?assertEqual(
                    {error, mongooseim_amqp_queue_conflict}, notifier_config:mongooseim_amqp_config()
                )
            end,
            fun() ->
                application:set_env(erlang_notifier, mongooseim_amqp_queue, <<"mim.push">>),
                application:set_env(erlang_notifier, mongooseim_amqp_exchange_type, <<"">>),
                ?assertEqual(
                    {error, mongooseim_amqp_exchange_type_invalid}, notifier_config:mongooseim_amqp_config()
                )
            end,
            fun() ->
                application:set_env(erlang_notifier, mongooseim_amqp_queue, <<"mim.push">>),
                application:set_env(erlang_notifier, mongooseim_amqp_exchange_type, <<"topic">>),
                {ok, Cfg} = notifier_config:mongooseim_amqp_config(),
                ?assertEqual(<<"mim.push">>, maps:get(queue, Cfg)),
                ?assertEqual([<<"chat_msg">>, <<"groupchat_msg">>], maps:get(exchanges, Cfg))
            end
        ]
    }.

%% -------------------------------------------------------------------
%% HTTP request parsing & outcome mapping tests
%% -------------------------------------------------------------------

http_parse_fcm_alert_test() ->
    Payload = #{
        <<"service">> => <<"fcm">>,
        <<"mode">> => <<"prod">>,
        <<"priority">> => <<"high">>,
        <<"time_to_live">> => 300,
        <<"alert">> => #{
            <<"title">> => <<"alice@example.com">>,
            <<"body">> => <<"hello">>,
            <<"sound">> => <<"default">>,
            <<"badge">> => 2,
            <<"tag">> => <<"chat-1">>,
            <<"click_action">> => <<"OPEN_CHAT">>
        }
    },
    {ok, Event} = notifier_notification_handler:parse_request(<<"fcm-tok-1">>, Payload),
    ?assertEqual(notification, maps:get(type, Event)),
    ?assertEqual(high, maps:get(priority, Event)),
    ?assertEqual(300, maps:get(ttl, Event)),
    ?assertEqual(
        [#{token => <<"fcm-tok-1">>, provider => fcm, platform => <<"unknown">>, device_id => undefined}],
        maps:get(tokens, Event)
    ),
    ?assertEqual(
        #{title => <<"alice@example.com">>, body => <<"hello">>, sound => <<"default">>, badge => 2},
        maps:get(notification, Event)
    ),
    ?assertEqual(#{<<"tag">> => <<"chat-1">>, <<"click_action">> => <<"OPEN_CHAT">>}, maps:get(data, Event)).

http_parse_fcm_data_test() ->
    Payload = #{
        <<"service">> => <<"fcm">>,
        <<"priority">> => <<"normal">>,
        <<"data">> => #{
            <<"message-count">> => 3,
            <<"sender">> => <<"alice@example.com">>
        }
    },
    {ok, Event} = notifier_notification_handler:parse_request(<<"fcm-tok-2">>, Payload),
    ?assertEqual(data, maps:get(type, Event)),
    ?assertEqual(normal, maps:get(priority, Event)),
    ?assertEqual(#{<<"message-count">> => 3, <<"sender">> => <<"alice@example.com">>}, maps:get(data, Event)).

http_parse_rejections_test() ->
    ?assertMatch(
        {error, unsupported_apns, _},
        notifier_notification_handler:parse_request(<<"t">>, #{
            <<"service">> => <<"apns">>, <<"alert">> => #{<<"body">> => <<"hi">>}
        })
    ),
    ?assertMatch(
        {error, invalid_device_id, _},
        notifier_notification_handler:parse_request(<<>>, #{<<"service">> => <<"fcm">>, <<"data">> => #{}})
    ),
    ?assertMatch(
        {error, invalid_service, _},
        notifier_notification_handler:parse_request(<<"t">>, #{<<"service">> => <<"wns">>, <<"data">> => #{}})
    ),
    ?assertMatch(
        {error, invalid_payload, _},
        notifier_notification_handler:parse_request(<<"t">>, #{<<"service">> => <<"fcm">>})
    ),
    ?assertMatch(
        {ok, #{type := notification, notification := #{body := <<"a">>}, data := #{<<"k">> := <<"v">>}}},
        notifier_notification_handler:parse_request(<<"t">>, #{
            <<"service">> => <<"fcm">>,
            <<"alert">> => #{<<"body">> => <<"a">>},
            <<"data">> => #{<<"k">> => <<"v">>}
        })
    ),
    ?assertMatch(
        {error, invalid_payload, _},
        notifier_notification_handler:parse_request(<<"t">>, #{
            <<"service">> => <<"fcm">>, <<"alert">> => #{<<"sound">> => <<"default">>}
        })
    ),
    ?assertMatch(
        {error, invalid_payload, _},
        notifier_notification_handler:parse_request(<<"t">>, #{
            <<"service">> => <<"fcm">>, <<"priority">> => <<"urgent">>, <<"data">> => #{}
        })
    ),
    ?assertMatch(
        {error, invalid_payload, _},
        notifier_notification_handler:parse_request(<<"t">>, #{
            <<"service">> => <<"fcm">>, <<"time_to_live">> => -1, <<"data">> => #{}
        })
    ).

http_outcome_mapping_test() ->
    ?assertMatch({200, ok, _}, notifier_notification_handler:outcome_to_status(ok)),
    ?assertMatch(
        {410, device_not_registered, _},
        notifier_notification_handler:outcome_to_status({dead, unregistered, <<>>})
    ),
    ?assertMatch(
        {410, device_not_registered, _},
        notifier_notification_handler:outcome_to_status({dead, invalid_token, <<>>})
    ),
    ?assertMatch(
        {400, invalid_payload, _},
        notifier_notification_handler:outcome_to_status({failed, invalid_payload, <<>>})
    ),
    ?assertMatch(
        {503, provider_not_configured, _},
        notifier_notification_handler:outcome_to_status({failed, not_configured, <<>>})
    ),
    ?assertMatch(
        {502, provider_auth_error, _},
        notifier_notification_handler:outcome_to_status({failed, auth_error, <<>>})
    ),
    ?assertMatch(
        {429, rate_limited, _}, notifier_notification_handler:outcome_to_status({failed, rate_limited, <<>>})
    ),
    ?assertMatch(
        {504, delivery_timeout, _}, notifier_notification_handler:outcome_to_status({failed, timeout, <<>>})
    ),
    ?assertMatch(
        {502, delivery_failed, _}, notifier_notification_handler:outcome_to_status({failed, fcm_500, <<>>})
    ).

%% -------------------------------------------------------------------
%% RabbitMQ JID normalization & event processing tests
%% -------------------------------------------------------------------

bare_jid_test() ->
    ?assertEqual(
        {ok, <<"alice@example.com">>}, notifier_mongooseim_amqp:bare_jid(<<"Alice@Example.COM/mobile">>)
    ),
    ?assertEqual({ok, <<"bob@chat.local">>}, notifier_mongooseim_amqp:bare_jid(<<"bob@chat.local">>)),
    ?assertEqual(error, notifier_mongooseim_amqp:bare_jid(<<"alice">>)),
    ?assertEqual(error, notifier_mongooseim_amqp:bare_jid(<<"@example.com">>)),
    ?assertEqual(error, notifier_mongooseim_amqp:bare_jid(<<"alice@">>)),
    ?assertEqual(error, notifier_mongooseim_amqp:bare_jid(123)).

amqp_handle_message_test_() ->
    {
        setup,
        fun() ->
            ets:new(mim_dispatch_calls, [named_table, public, bag]),
            meck:new(notifier_dispatch, [passthrough]),
            meck:expect(notifier_dispatch, submit, fun(Event) ->
                ets:insert(mim_dispatch_calls, {submit, Event}),
                {ok, #{id => maps:get(id, Event), targets => 1}}
            end)
        end,
        fun(_) ->
            meck:unload(notifier_dispatch),
            ets:delete(mim_dispatch_calls)
        end,
        [
            fun() ->
                %% Presence is ignored and acked
                Body = jsx:encode(#{<<"user_id">> => <<"alice@example.com">>, <<"present">> => true}),
                ?assertEqual(
                    ack, notifier_mongooseim_amqp:handle_message(<<"alice@example.com.presence">>, Body)
                ),
                ?assertEqual([], ets:lookup(mim_dispatch_calls, submit))
            end,
            fun() ->
                %% Outgoing _sent event is acked without dispatch
                Body = jsx:encode(#{
                    <<"from_user_id">> => <<"alice@example.com">>,
                    <<"to_user_id">> => <<"bob@example.com">>,
                    <<"message">> => <<"hi">>
                }),
                ?assertEqual(
                    ack, notifier_mongooseim_amqp:handle_message(<<"alice@example.com.chat_msg_sent">>, Body)
                ),
                ?assertEqual([], ets:lookup(mim_dispatch_calls, submit))
            end,
            fun() ->
                %% Self-message is acked without dispatch
                Body = jsx:encode(#{
                    <<"from_user_id">> => <<"alice@example.com/a">>,
                    <<"to_user_id">> => <<"alice@example.com/b">>,
                    <<"message">> => <<"note">>
                }),
                ?assertEqual(
                    ack, notifier_mongooseim_amqp:handle_message(<<"alice@example.com.chat_msg_recv">>, Body)
                ),
                ?assertEqual([], ets:lookup(mim_dispatch_calls, submit))
            end,
            fun() ->
                %% Empty message body is acked without dispatch
                Body = jsx:encode(#{
                    <<"from_user_id">> => <<"alice@example.com">>,
                    <<"to_user_id">> => <<"bob@example.com">>,
                    <<"message">> => <<>>
                }),
                ?assertEqual(
                    ack, notifier_mongooseim_amqp:handle_message(<<"bob@example.com.chat_msg_recv">>, Body)
                ),
                ?assertEqual([], ets:lookup(mim_dispatch_calls, submit))
            end,
            fun() ->
                %% Incoming chat_msg_recv dispatches to normalized bare JID
                Body = jsx:encode(#{
                    <<"from_user_id">> => <<"Alice@Example.COM/res">>,
                    <<"to_user_id">> => <<"Bob@Example.COM/phone">>,
                    <<"message">> => <<"Hello Bob">>
                }),
                ?assertEqual(
                    ack, notifier_mongooseim_amqp:handle_message(<<"bob@example.com.chat_msg_recv">>, Body)
                ),
                [{submit, Ev}] = ets:lookup(mim_dispatch_calls, submit),
                ?assertEqual([<<"bob@example.com">>], maps:get(user_ids, Ev)),
                ?assertEqual([fcm], maps:get(providers, Ev)),
                ?assertEqual(
                    #{title => <<"alice@example.com">>, body => <<"Hello Bob">>}, maps:get(notification, Ev)
                )
            end,
            fun() ->
                %% Malformed JSON and unsupported object are rejected (no requeue loop)
                ?assertEqual(reject, notifier_mongooseim_amqp:handle_message(<<"k">>, <<"{bad json">>)),
                ?assertEqual(reject, notifier_mongooseim_amqp:handle_message(<<"k">>, <<"{\"foo\":1}">>))
            end,
            fun() ->
                %% no_targets is acked (user has no registered FCM token)
                meck:expect(notifier_dispatch, submit, fun(_Event) -> {error, no_targets} end),
                Body = jsx:encode(#{
                    <<"from_user_id">> => <<"alice@example.com">>,
                    <<"to_user_id">> => <<"bob@example.com">>,
                    <<"message">> => <<"hi">>
                }),
                ?assertEqual(
                    ack, notifier_mongooseim_amqp:handle_message(<<"bob@example.com.chat_msg_recv">>, Body)
                )
            end,
            fun() ->
                %% token_store_disabled is rejected so events are not silently dropped
                meck:expect(notifier_dispatch, submit, fun(_Event) -> {error, token_store_disabled} end),
                Body = jsx:encode(#{
                    <<"from_user_id">> => <<"alice@example.com">>,
                    <<"to_user_id">> => <<"bob@example.com">>,
                    <<"message">> => <<"hi">>
                }),
                ?assertEqual(
                    reject, notifier_mongooseim_amqp:handle_message(<<"bob@example.com.chat_msg_recv">>, Body)
                )
            end
        ]
    }.

restore_env(Key, undefined) -> application:unset_env(erlang_notifier, Key);
restore_env(Key, {ok, V}) -> application:set_env(erlang_notifier, Key, V).
