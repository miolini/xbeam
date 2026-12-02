-module(rabbit_server).

-export([
    start/0,
    start/2,
    amqp_acceptor/1,
    http_acceptor/1,
    handle_amqp_conn/1,
    handle_http_conn/1
]).

-define(AMQP_PORT, 5672).
-define(HTTP_PORT, 15672).

start() ->
    start(?AMQP_PORT, ?HTTP_PORT).

start(AmqpPort, HttpPort) ->
    {ok, SupPid} = rabbit_sup:start_link(),
    Scheds = erlang:system_info(schedulers),
    Numa = erlang:system_info(numa_nodes),
    {ok, AmqpListen} = gen_tcp:listen(AmqpPort, [binary, {active, false}, {reuseaddr, true}]),
    {ok, HttpListen} = gen_tcp:listen(HttpPort, [binary, {active, false}, {reuseaddr, true}]),
    io:format("RabbitMQ (sup=~p, AMQP 0-9-1 port=~p, Management HTTP port=~p, schedulers=~p, numa_nodes=~p)~n",
              [SupPid, AmqpPort, HttpPort, Scheds, Numa]),
    erlang:spawn(?MODULE, http_acceptor, [HttpListen]),
    amqp_acceptor(AmqpListen).

%% ---------------------------------------------------------------------------
%% Non-blocking TCP Acceptors (yields scheduler so 4 SMP cores serve 100+ conns)
%% ---------------------------------------------------------------------------

amqp_acceptor(ListenSock) ->
    case gen_tcp:accept(ListenSock, 0) of
        {ok, ClientSock} ->
            erlang:spawn(?MODULE, handle_amqp_conn, [ClientSock]),
            amqp_acceptor(ListenSock);
        {error, timeout} ->
            receive after 1 -> ok end,
            amqp_acceptor(ListenSock);
        {error, _Reason} ->
            ok
    end.

http_acceptor(ListenSock) ->
    case gen_tcp:accept(ListenSock, 0) of
        {ok, ClientSock} ->
            erlang:spawn(?MODULE, handle_http_conn, [ClientSock]),
            http_acceptor(ListenSock);
        {error, timeout} ->
            receive after 1 -> ok end,
            http_acceptor(ListenSock);
        {error, _Reason} ->
            ok
    end.

%% ---------------------------------------------------------------------------
%% AMQP 0-9-1 Connection Process
%% ---------------------------------------------------------------------------

handle_amqp_conn(Socket) ->
    State = #{
        socket => Socket,
        buf => <<>>,
        phase => handshake,
        pending_pub => none,
        deliveries => #{},
        tag_seq => 1
    },
    try
        amqp_loop(State)
    catch
        _Class:_Reason ->
            rabbit_queue_mgr:cancel_all_for_conn(erlang:self()),
            gen_tcp:close(Socket)
    end.

amqp_loop(#{socket := Socket} = State0) ->
    State1 = drain_deliveries(State0),
    case gen_tcp:recv(Socket, 0, 0) of
        {ok, Chunk} ->
            #{buf := Buf} = State1,
            Buf2 = erlang:iolist_to_binary([Buf, Chunk]),
            case process_amqp_buffer(State1#{buf => Buf2}) of
                {continue, State2} ->
                    amqp_loop(State2);
                close ->
                    rabbit_queue_mgr:cancel_all_for_conn(erlang:self()),
                    gen_tcp:close(Socket)
            end;
        {error, timeout} ->
            receive
                {amqp_deliver, Chan, CTag, DTag, Msg, QPid} ->
                    State2 = send_deliver_msg(Chan, CTag, DTag, Msg, QPid, State1),
                    amqp_loop(State2)
            after 1 ->
                amqp_loop(State1)
            end;
        {error, _Reason} ->
            rabbit_queue_mgr:cancel_all_for_conn(erlang:self()),
            gen_tcp:close(Socket)
    end.

drain_deliveries(State) ->
    receive
        {amqp_deliver, Chan, CTag, DTag, Msg, QPid} ->
            State2 = send_deliver_msg(Chan, CTag, DTag, Msg, QPid, State),
            drain_deliveries(State2)
    after 0 ->
        State
    end.

send_deliver_msg(Chan, CTag, DTag, Msg, QPid, #{socket := Socket, deliveries := Dels} = State) ->
    #{exchange := Ex, routing_key := RK, body := Body, redelivered := Redel} = Msg,
    F1 = rabbit_amqp:encode_basic_deliver(Chan, CTag, DTag, Redel, Ex, RK),
    F2 = rabbit_amqp:encode_content_header(Chan, 60, byte_size(Body)),
    F3 = case byte_size(Body) > 0 of
        true -> rabbit_amqp:encode_content_body(Chan, Body);
        false -> <<>>
    end,
    gen_tcp:send(Socket, erlang:iolist_to_binary([F1, F2, F3])),
    Dels2 = maps:put({Chan, DTag}, QPid, Dels),
    State#{deliveries => Dels2}.

process_amqp_buffer(#{phase := handshake, buf := Buf, socket := Socket} = State) ->
    case rabbit_amqp:is_protocol_header(Buf) of
        incomplete ->
            {continue, State};
        {ok, Rest} ->
            gen_tcp:send(Socket, rabbit_amqp:encode_connection_start()),
            process_amqp_buffer(State#{phase => running, buf => Rest});
        invalid ->
            close
    end;
process_amqp_buffer(#{phase := running, buf := Buf} = State) ->
    case rabbit_amqp:decode_frame(Buf) of
        incomplete ->
            {continue, State};
        {ok, Frame, Rest} ->
            case handle_frame(Frame, State#{buf => Rest}) of
                {continue, State2} ->
                    process_amqp_buffer(State2);
                close ->
                    close
            end
    end.

handle_frame({frame, 1, Channel, Payload}, State) ->
    Method = rabbit_amqp:decode_method(Payload),
    handle_method(Channel, Method, State);

handle_frame({frame, 2, Channel, Payload}, #{pending_pub := {publish, Channel, Ex, RK}} = State) ->
    {ok, _ClassId, BodySize} = rabbit_amqp:decode_content_header(Payload),
    case BodySize of
        0 ->
            do_publish(Ex, RK, <<>>),
            {continue, State#{pending_pub => none}};
        _ ->
            {continue, State#{pending_pub => {body, Channel, Ex, RK, BodySize, <<>>}}}
    end;

handle_frame({frame, 3, Channel, Payload}, #{pending_pub := {body, Channel, Ex, RK, BodySize, Acc}} = State) ->
    Acc2 = erlang:iolist_to_binary([Acc, Payload]),
    case byte_size(Acc2) >= BodySize of
        true ->
            Body = binary:part(Acc2, 0, BodySize),
            do_publish(Ex, RK, Body),
            {continue, State#{pending_pub => none}};
        false ->
            {continue, State#{pending_pub => {body, Channel, Ex, RK, BodySize, Acc2}}}
    end;

handle_frame({frame, 8, _Channel, _Payload}, State) ->
    %% Heartbeat
    {continue, State};

handle_frame(_Frame, State) ->
    {continue, State}.

%% Connection methods
handle_method(0, {connection_start_ok}, #{socket := Socket} = State) ->
    gen_tcp:send(Socket, rabbit_amqp:encode_connection_tune()),
    {continue, State};
handle_method(0, {connection_tune_ok}, State) ->
    {continue, State};
handle_method(0, {connection_open, _VHost}, #{socket := Socket} = State) ->
    gen_tcp:send(Socket, rabbit_amqp:encode_connection_open_ok()),
    {continue, State};
handle_method(0, {connection_close}, #{socket := Socket}) ->
    gen_tcp:send(Socket, rabbit_amqp:encode_connection_close_ok()),
    close;
handle_method(0, {connection_close_ok}, _State) ->
    close;

%% Channel methods
handle_method(Channel, {channel_open}, #{socket := Socket} = State) ->
    gen_tcp:send(Socket, rabbit_amqp:encode_channel_open_ok(Channel)),
    {continue, State};
handle_method(Channel, {channel_close}, #{socket := Socket} = State) ->
    gen_tcp:send(Socket, rabbit_amqp:encode_channel_close_ok(Channel)),
    {continue, State};
handle_method(_Channel, {channel_close_ok}, State) ->
    {continue, State};

%% Exchange methods
handle_method(Channel, {exchange_declare, Name, Type, NoWait}, #{socket := Socket} = State) ->
    ok = rabbit_exchange:declare(Name, Type),
    case NoWait of
        true -> ok;
        false -> gen_tcp:send(Socket, rabbit_amqp:encode_exchange_declare_ok(Channel))
    end,
    {continue, State};

%% Queue methods
handle_method(Channel, {queue_declare, Name, NoWait}, #{socket := Socket} = State) ->
    {ok, ActualName, QPid} = rabbit_queue_mgr:declare(Name),
    case NoWait of
        true ->
            ok;
        false ->
            #{messages_ready := MsgCount, consumers := ConsCount} = rabbit_queue:info(QPid),
            gen_tcp:send(Socket, rabbit_amqp:encode_queue_declare_ok(Channel, ActualName, MsgCount, ConsCount))
    end,
    {continue, State};

handle_method(Channel, {queue_bind, Queue, Exchange, RoutingKey, NoWait}, #{socket := Socket} = State) ->
    ok = rabbit_exchange:bind(Exchange, Queue, RoutingKey),
    case NoWait of
        true -> ok;
        false -> gen_tcp:send(Socket, rabbit_amqp:encode_queue_bind_ok(Channel))
    end,
    {continue, State};

handle_method(Channel, {queue_purge, Queue, NoWait}, #{socket := Socket} = State) ->
    Count = case rabbit_queue_mgr:lookup(Queue) of
        {ok, QPid} -> rabbit_queue:purge(QPid);
        not_found -> 0
    end,
    case NoWait of
        true -> ok;
        false -> gen_tcp:send(Socket, rabbit_amqp:encode_queue_purge_ok(Channel, Count))
    end,
    {continue, State};

handle_method(Channel, {queue_delete, Queue, NoWait}, #{socket := Socket} = State) ->
    {ok, Count} = rabbit_queue_mgr:delete(Queue),
    case NoWait of
        true -> ok;
        false -> gen_tcp:send(Socket, rabbit_amqp:encode_queue_delete_ok(Channel, Count))
    end,
    {continue, State};

%% Basic methods
handle_method(Channel, {basic_publish, Exchange, RoutingKey}, State) ->
    {continue, State#{pending_pub => {publish, Channel, Exchange, RoutingKey}}};

handle_method(Channel, {basic_consume, Queue, CTagIn, NoAck, NoWait}, #{socket := Socket, tag_seq := Seq} = State) ->
    {CTag, Seq2} = case CTagIn of
        <<>> ->
            {erlang:iolist_to_binary([<<"ctag-">>, erlang:integer_to_binary(Seq)]), Seq + 1};
        _ ->
            {CTagIn, Seq}
    end,
    {ok, _QName, QPid} = rabbit_queue_mgr:declare(Queue),
    %% Send Consume-Ok BEFORE flushing queued deliveries so client sees Consume-Ok first
    case NoWait of
        true -> ok;
        false -> gen_tcp:send(Socket, rabbit_amqp:encode_basic_consume_ok(Channel, CTag))
    end,
    ok = rabbit_queue:basic_consume(QPid, CTag, Channel, erlang:self(), NoAck),
    {continue, State#{tag_seq => Seq2}};

handle_method(Channel, {basic_get, Queue, NoAck}, #{socket := Socket, deliveries := Dels} = State) ->
    case rabbit_queue_mgr:lookup(Queue) of
        {ok, QPid} ->
            case rabbit_queue:basic_get(QPid, NoAck) of
                empty ->
                    gen_tcp:send(Socket, rabbit_amqp:encode_basic_get_empty(Channel)),
                    {continue, State};
                {ok, DTag, Msg, RemCount} ->
                    #{exchange := Ex, routing_key := RK, body := Body, redelivered := Redel} = Msg,
                    F1 = rabbit_amqp:encode_basic_get_ok(Channel, DTag, Redel, Ex, RK, RemCount),
                    F2 = rabbit_amqp:encode_content_header(Channel, 60, byte_size(Body)),
                    F3 = case byte_size(Body) > 0 of
                        true -> rabbit_amqp:encode_content_body(Channel, Body);
                        false -> <<>>
                    end,
                    gen_tcp:send(Socket, erlang:iolist_to_binary([F1, F2, F3])),
                    Dels2 = maps:put({Channel, DTag}, QPid, Dels),
                    {continue, State#{deliveries => Dels2}}
            end;
        not_found ->
            gen_tcp:send(Socket, rabbit_amqp:encode_basic_get_empty(Channel)),
            {continue, State}
    end;

handle_method(Channel, {basic_ack, DTag, Multiple}, #{deliveries := Dels} = State) ->
    case maps:find({Channel, DTag}, Dels) of
        {ok, QPid} ->
            ok = rabbit_queue:ack(QPid, DTag, Multiple),
            {continue, State#{deliveries => maps:remove({Channel, DTag}, Dels)}};
        error ->
            {continue, State}
    end;

handle_method(Channel, {basic_nack, DTag, Multiple, Requeue}, #{deliveries := Dels} = State) ->
    case maps:find({Channel, DTag}, Dels) of
        {ok, QPid} ->
            ok = rabbit_queue:nack(QPid, DTag, Multiple, Requeue),
            {continue, State#{deliveries => maps:remove({Channel, DTag}, Dels)}};
        error ->
            {continue, State}
    end;

handle_method(_Channel, _Unknown, State) ->
    {continue, State}.

do_publish(Exchange, RoutingKey, Body) ->
    Msg = #{
        exchange => Exchange,
        routing_key => RoutingKey,
        body => Body,
        redelivered => false
    },
    Queues = rabbit_exchange:route(Exchange, RoutingKey),
    publish_to_queues(Queues, Msg).

publish_to_queues([], _Msg) ->
    ok;
publish_to_queues([QName | Rest], Msg) ->
    case rabbit_queue_mgr:lookup(QName) of
        {ok, QPid} -> rabbit_queue:publish(QPid, Msg);
        not_found -> ok
    end,
    publish_to_queues(Rest, Msg).

%% ---------------------------------------------------------------------------
%% Management HTTP/1.1 API on port 15672
%% ---------------------------------------------------------------------------

handle_http_conn(Socket) ->
    try
        case read_http_req(Socket, <<>>) of
            {ok, Method, Path, Query, Headers, Body} ->
                Resp = http_route(Method, split_path(Path), Query, Headers, Body),
                gen_tcp:send(Socket, Resp),
                gen_tcp:close(Socket);
            {error, _} ->
                gen_tcp:close(Socket)
        end
    catch
        Class:Reason ->
            io:format("RabbitMQ HTTP error ~p:~p~n", [Class, Reason]),
            gen_tcp:send(Socket, http_resp(500, <<"text/plain">>, <<"internal error">>)),
            gen_tcp:close(Socket)
    end.

http_route(<<"GET">>, [<<"api">>, <<"overview">>], _Q, _H, _Body) ->
    Exchanges = rabbit_exchange:list_exchanges(),
    Queues = rabbit_queue_mgr:list_queues(),
    Json = encode_json_obj([
        {<<"node">>, <<"rabbit@xbeam">>},
        {<<"vm">>, <<"xbeam">>},
        {<<"protocol">>, <<"AMQP 0-9-1">>},
        {<<"exchanges">>, length(Exchanges)},
        {<<"queues">>, length(Queues)},
        {<<"published">>, read_stat(published)},
        {<<"delivered">>, read_stat(delivered)},
        {<<"acked">>, read_stat(acked)},
        {<<"schedulers">>, erlang:system_info(schedulers)},
        {<<"numa_nodes">>, erlang:system_info(numa_nodes)}
    ]),
    http_resp(200, <<"application/json">>, Json);

http_route(<<"GET">>, [<<"api">>, <<"exchanges">>], _Q, _H, _Body) ->
    Exchanges = rabbit_exchange:list_exchanges(),
    Items = encode_exchanges(Exchanges),
    Json = erlang:iolist_to_binary([<<"[">>, join_comma(Items), <<"]">>]),
    http_resp(200, <<"application/json">>, Json);

http_route(<<"GET">>, [<<"api">>, <<"queues">>], _Q, _H, _Body) ->
    Queues = rabbit_queue_mgr:list_queues(),
    Items = encode_queues(Queues),
    Json = erlang:iolist_to_binary([<<"[">>, join_comma(Items), <<"]">>]),
    http_resp(200, <<"application/json">>, Json);

http_route(<<"POST">>, [<<"api">>, <<"exchanges">>, ExName0, <<"publish">>], Query, Headers, Body) ->
    ExName = case ExName0 of
        <<"default">> -> <<>>;
        _ -> ExName0
    end,
    RK = extract_routing_key(Headers, Query),
    do_publish(ExName, RK, Body),
    http_resp(200, <<"application/json">>, <<"{\"routed\":true}">>);

http_route(<<"POST">>, [<<"api">>, <<"queues">>, QName, <<"get">>], _Q, _H, _Body) ->
    case rabbit_queue_mgr:lookup(QName) of
        {ok, QPid} ->
            case rabbit_queue:basic_get(QPid, true) of
                {ok, _DTag, #{body := MsgBody}, _Rem} ->
                    http_resp(200, <<"application/octet-stream">>, MsgBody);
                empty ->
                    http_resp(404, <<"application/json">>, <<"{\"error\":\"empty\"}">>)
            end;
        not_found ->
            http_resp(404, <<"application/json">>, <<"{\"error\":\"not_found\"}">>)
    end;

http_route(_Method, _Path, _Q, _H, _Body) ->
    http_resp(404, <<"text/plain">>, <<"not found">>).

%% ---------------------------------------------------------------------------
%% HTTP Helpers (non-blocking recv loop)
%% ---------------------------------------------------------------------------

read_http_req(Socket, Acc) ->
    case binary:split(Acc, <<"\r\n\r\n">>) of
        [HdrPart, BodyPart] ->
            {Method, Target, HeaderLines} = parse_http_headers(HdrPart),
            {Path, Query} = split_query(Target),
            ContentLen = find_content_length(HeaderLines),
            case read_http_body(Socket, BodyPart, ContentLen) of
                {ok, Body} -> {ok, Method, Path, Query, HeaderLines, Body};
                {error, R} -> {error, R}
            end;
        [_] ->
            case gen_tcp:recv(Socket, 0, 0) of
                {ok, Chunk} ->
                    read_http_req(Socket, erlang:iolist_to_binary([Acc, Chunk]));
                {error, timeout} ->
                    receive after 1 -> ok end,
                    read_http_req(Socket, Acc);
                {error, Reason} ->
                    {error, Reason}
            end
    end.

read_http_body(_Socket, BodyAcc, ContentLen) when byte_size(BodyAcc) >= ContentLen ->
    {ok, binary:part(BodyAcc, 0, ContentLen)};
read_http_body(Socket, BodyAcc, ContentLen) ->
    case gen_tcp:recv(Socket, 0, 0) of
        {ok, Chunk} ->
            read_http_body(Socket, erlang:iolist_to_binary([BodyAcc, Chunk]), ContentLen);
        {error, timeout} ->
            receive after 1 -> ok end,
            read_http_body(Socket, BodyAcc, ContentLen);
        {error, Reason} ->
            {error, Reason}
    end.

parse_http_headers(HdrPart) ->
    Lines = split_all(HdrPart, <<"\r\n">>),
    case Lines of
        [ReqLine | Rest] ->
            {Method, Target} = parse_req_line(ReqLine),
            {Method, Target, Rest};
        [] ->
            {<<"GET">>, <<"/">>, []}
    end.

parse_req_line(Line) ->
    case binary:split(Line, <<" ">>) of
        [Method, Rest] ->
            case binary:split(Rest, <<" ">>) of
                [Target, _Ver] -> {Method, Target};
                [Target] -> {Method, Target}
            end;
        _ ->
            {<<"GET">>, <<"/">>}
    end.

split_query(Target) ->
    case binary:split(Target, <<"?">>) of
        [Path, Qs] -> {Path, Qs};
        [Path] -> {Path, <<>>}
    end.

find_content_length([]) ->
    0;
find_content_length([Line | Rest]) ->
    case binary:split(Line, <<":">>) of
        [Name, Val] ->
            case ascii_lower(erlang:binary_to_list(Name)) =:= "content-length" of
                true -> parse_digits(erlang:binary_to_list(Val), 0);
                false -> find_content_length(Rest)
            end;
        _ ->
            find_content_length(Rest)
    end.

extract_routing_key(Headers, Query) ->
    case find_header(Headers, "x-routing-key") of
        {ok, Val} -> Val;
        not_found -> find_query_param(Query, <<"routing_key">>)
    end.

find_header([], _KeyLower) ->
    not_found;
find_header([Line | Rest], KeyLower) ->
    case binary:split(Line, <<":">>) of
        [Name, Val] ->
            case ascii_lower(erlang:binary_to_list(Name)) =:= KeyLower of
                true -> {ok, trim_bin(Val)};
                false -> find_header(Rest, KeyLower)
            end;
        _ ->
            find_header(Rest, KeyLower)
    end.

find_query_param(<<>>, _Key) ->
    <<>>;
find_query_param(Query, Key) ->
    Parts = split_all(Query, <<"&">>),
    find_q_loop(Parts, Key).

find_q_loop([], _Key) ->
    <<>>;
find_q_loop([Pair | Rest], Key) ->
    case binary:split(Pair, <<"=">>) of
        [Key, Val] -> Val;
        _ -> find_q_loop(Rest, Key)
    end.

trim_bin(Bin) ->
    erlang:list_to_binary(trim_lead(erlang:binary_to_list(Bin))).

trim_lead([32 | Rest]) -> trim_lead(Rest);
trim_lead([9 | Rest]) -> trim_lead(Rest);
trim_lead(L) -> L.

ascii_lower([]) -> [];
ascii_lower([C | Rest]) when C >= $A, C =< $Z -> [C + 32 | ascii_lower(Rest)];
ascii_lower([C | Rest]) -> [C | ascii_lower(Rest)].

parse_digits([], Acc) -> Acc;
parse_digits([C | Rest], Acc) when C >= $0, C =< $9 -> parse_digits(Rest, Acc * 10 + (C - $0));
parse_digits([_ | Rest], Acc) -> parse_digits(Rest, Acc).

split_path(Path) ->
    drop_empty(split_all(Path, <<"/">>)).

split_all(Bin, Sep) ->
    case binary:split(Bin, Sep) of
        [H, T] -> [H | split_all(T, Sep)];
        [Only] -> [Only]
    end.

drop_empty([]) -> [];
drop_empty([<<>> | Rest]) -> drop_empty(Rest);
drop_empty([S | Rest]) -> [S | drop_empty(Rest)].

http_resp(Status, CT, Body) ->
    erlang:iolist_to_binary([
        <<"HTTP/1.1 ">>, erlang:integer_to_binary(Status), <<" ">>, reason_phrase(Status), <<"\r\n">>,
        <<"Content-Type: ">>, CT, <<"\r\n">>,
        <<"Content-Length: ">>, erlang:integer_to_binary(byte_size(Body)), <<"\r\n">>,
        <<"Connection: close\r\n">>,
        <<"Server: RabbitMQ/xbeam\r\n">>,
        <<"\r\n">>,
        Body
    ]).

reason_phrase(200) -> <<"OK">>;
reason_phrase(404) -> <<"Not Found">>;
reason_phrase(500) -> <<"Internal Server Error">>;
reason_phrase(_)   -> <<"OK">>.

read_stat(Key) ->
    case ets:lookup(rabbit_stats, Key) of
        [{Key, V}] -> V;
        _ -> 0
    end.

%% ---------------------------------------------------------------------------
%% Minimal JSON Encoding Helpers
%% ---------------------------------------------------------------------------

encode_exchanges([]) ->
    [];
encode_exchanges([{Name, Type} | Rest]) ->
    Obj = encode_json_obj([{<<"name">>, Name}, {<<"type">>, Type}]),
    [Obj | encode_exchanges(Rest)].

encode_queues([]) ->
    [];
encode_queues([#{name := Name, messages_ready := Ready, messages_unacked := Unacked, consumers := Cons} | Rest]) ->
    Obj = encode_json_obj([
        {<<"name">>, Name},
        {<<"messages_ready">>, Ready},
        {<<"messages_unacked">>, Unacked},
        {<<"consumers">>, Cons}
    ]),
    [Obj | encode_queues(Rest)].

join_comma([]) -> [];
join_comma([X]) -> [X];
join_comma([X | Rest]) -> [X, <<",">> | join_comma(Rest)].

encode_json_obj(Pairs) ->
    erlang:iolist_to_binary([<<"{">>, encode_pairs(Pairs), <<"}">>]).

encode_pairs([]) -> [];
encode_pairs([{K, V}]) -> [json_str(K), <<":">>, json_val(V)];
encode_pairs([{K, V} | Rest]) -> [json_str(K), <<":">>, json_val(V), <<",">> | encode_pairs(Rest)].

json_val(V) when is_integer(V) -> erlang:integer_to_binary(V);
json_val(V) when is_binary(V) -> json_str(V);
json_val(true) -> <<"true">>;
json_val(false) -> <<"false">>.

json_str(Bin) ->
    [<<"\"">>, escape_json(erlang:binary_to_list(Bin)), <<"\"">>].

escape_json([]) -> [];
escape_json([$" | R]) -> [$\\, $" | escape_json(R)];
escape_json([$\\ | R]) -> [$\\, $\\ | escape_json(R)];
escape_json([$\n | R]) -> [$\\, $n | escape_json(R)];
escape_json([$\r | R]) -> [$\\, $r | escape_json(R)];
escape_json([C | R]) -> [C | escape_json(R)].
