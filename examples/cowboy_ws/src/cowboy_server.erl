-module(cowboy_server).

-export([start/0, start/1, handle_conn/1]).

-define(DEFAULT_PORT, 8088).

start() ->
    start(?DEFAULT_PORT).

start(Port) when is_integer(Port) ->
    {ok, SupPid} = cowboy_sup:start_link(),
    Scheds = erlang:system_info(schedulers),
    Numa = erlang:system_info(numa_nodes),
    {ok, ListenSock} = gen_tcp:listen(Port, [binary, {active, false}, {reuseaddr, true}]),
    io:format("Cowboy/Bandit HTTP/1.1 + RFC 6455 WebSocket Server (sup=~p) listening on http://0.0.0.0:~p (schedulers=~p, numa_nodes=~p)~n",
              [SupPid, Port, Scheds, Numa]),
    accept_loop(ListenSock).

accept_loop(ListenSock) ->
    case gen_tcp:accept(ListenSock, 0) of
        {ok, ClientSock} ->
            erlang:spawn(?MODULE, handle_conn, [ClientSock]),
            accept_loop(ListenSock);
        {error, timeout} ->
            receive after 1 -> ok end,
            accept_loop(ListenSock);
        {error, _Reason} ->
            ok
    end.

handle_conn(Socket) ->
    try
        case read_http_request(Socket, <<>>) of
            {ok, Method, Path, Headers, RestBuf} ->
                handle_http_or_ws(Socket, Method, Path, Headers, RestBuf);
            {error, _} ->
                gen_tcp:close(Socket)
        end
    catch
        Class:Reason ->
            io:format("Cowboy conn error ~p:~p~n", [Class, Reason]),
            gen_tcp:close(Socket)
    end.

handle_http_or_ws(Socket, <<"GET">>, Path, Headers, RestBuf) ->
    case find_header(Headers, "sec-websocket-key") of
        {ok, WsKey} ->
            upgrade_websocket(Socket, split_path(Path), WsKey, RestBuf);
        not_found ->
            ets:update_counter(cowboy_stats, http_requests, 1),
            Resp = route_http(split_path(Path)),
            gen_tcp:send(Socket, Resp),
            gen_tcp:close(Socket)
    end;
handle_http_or_ws(Socket, _Method, _Path, _Headers, _RestBuf) ->
    gen_tcp:send(Socket, http_resp(405, <<"text/plain">>, <<"Method Not Allowed">>)),
    gen_tcp:close(Socket).

route_http([]) ->
    Body = <<"<!DOCTYPE html><html><head><title>Cowboy WS on xbeam</title></head>"
             "<body><h1>Cowboy HTTP/1.1 + RFC 6455 WebSockets on xbeam!</h1></body></html>\n">>,
    http_resp(200, <<"text/html; charset=utf-8">>, Body);
route_http([<<"health">>]) ->
    http_resp(200, <<"text/plain">>, <<"ok">>);
route_http([<<"stats">>]) ->
    Json = erlang:iolist_to_binary([
        <<"{\"vm\":\"xbeam\",\"http_requests\":">>, erlang:integer_to_binary(read_stat(http_requests)),
        <<",\"ws_upgrades\":">>, erlang:integer_to_binary(read_stat(ws_upgrades)),
        <<",\"ws_frames\":">>, erlang:integer_to_binary(read_stat(ws_frames)),
        <<",\"schedulers\":">>, erlang:integer_to_binary(erlang:system_info(schedulers)),
        <<",\"numa_nodes\":">>, erlang:integer_to_binary(erlang:system_info(numa_nodes)),
        <<"}">>
    ]),
    http_resp(200, <<"application/json">>, Json);
route_http(_) ->
    http_resp(404, <<"text/plain">>, <<"Not Found">>).

%% ---------------------------------------------------------------------------
%% RFC 6455 WebSocket Upgrade & Frame Loop
%% ---------------------------------------------------------------------------

upgrade_websocket(Socket, Segments, WsKey, RestBuf) ->
    Mode = case Segments of
        [<<"ws">>] -> echo;
        [<<"ws">>, Room] -> {room, Room};
        _ -> echo
    end,
    ets:update_counter(cowboy_stats, ws_upgrades, 1),
    Accept = cowboy_ws_frame:accept_key(WsKey),
    case Mode of
        {room, RName} -> ok = cowboy_room:join(RName, erlang:self());
        echo -> ok
    end,
    Handshake = erlang:iolist_to_binary([
        <<"HTTP/1.1 101 Switching Protocols\r\n">>,
        <<"Upgrade: websocket\r\n">>,
        <<"Connection: Upgrade\r\n">>,
        <<"Sec-WebSocket-Accept: ">>, Accept, <<"\r\n">>,
        <<"Server: Cowboy/xbeam\r\n">>,
        <<"\r\n">>
    ]),
    gen_tcp:send(Socket, Handshake),
    State = #{socket => Socket, mode => Mode, buf => RestBuf},
    case process_ws_buf(State) of
        {continue, State2} -> ws_loop(State2);
        close -> ws_cleanup(State)
    end.

ws_cleanup(#{socket := Socket, mode := Mode}) ->
    case Mode of
        {room, Room} -> cowboy_room:leave(Room, erlang:self());
        echo -> ok
    end,
    gen_tcp:close(Socket).

ws_loop(#{socket := Socket} = State0) ->
    State1 = drain_ws_sends(State0),
    case gen_tcp:recv(Socket, 0, 0) of
        {ok, Chunk} ->
            #{buf := Buf} = State1,
            Buf2 = erlang:iolist_to_binary([Buf, Chunk]),
            case process_ws_buf(State1#{buf => Buf2}) of
                {continue, State2} -> ws_loop(State2);
                close -> ws_cleanup(State1)
            end;
        {error, timeout} ->
            receive
                {ws_send, Opcode, Payload} ->
                    gen_tcp:send(Socket, cowboy_ws_frame:encode(Opcode, Payload)),
                    ws_loop(State1)
            after 1 ->
                ws_loop(State1)
            end;
        {error, _Reason} ->
            ws_cleanup(State1)
    end.

drain_ws_sends(#{socket := Socket} = State) ->
    receive
        {ws_send, Opcode, Payload} ->
            gen_tcp:send(Socket, cowboy_ws_frame:encode(Opcode, Payload)),
            drain_ws_sends(State)
    after 0 ->
        State
    end.

process_ws_buf(#{buf := Buf} = State) ->
    case cowboy_ws_frame:decode(Buf) of
        incomplete ->
            {continue, State};
        {ok, Frame, Rest} ->
            case handle_ws_frame(Frame, State#{buf => Rest}) of
                {continue, State2} -> process_ws_buf(State2);
                close -> close
            end
    end.

handle_ws_frame({ws_frame, _Fin, Opcode, Payload}, #{socket := Socket, mode := Mode} = State)
  when Opcode =:= 1; Opcode =:= 2 ->
    ets:update_counter(cowboy_stats, ws_frames, 1),
    case Mode of
        echo ->
            gen_tcp:send(Socket, cowboy_ws_frame:encode(Opcode, Payload));
        {room, Room} ->
            ok = cowboy_room:broadcast(Room, Opcode, Payload)
    end,
    {continue, State};

handle_ws_frame({ws_frame, _Fin, 9, Payload}, #{socket := Socket} = State) ->
    %% Ping -> Pong with identical payload
    gen_tcp:send(Socket, cowboy_ws_frame:encode_pong(Payload)),
    {continue, State};

handle_ws_frame({ws_frame, _Fin, 10, _Payload}, State) ->
    %% Pong
    {continue, State};

handle_ws_frame({ws_frame, _Fin, 8, _Payload}, #{socket := Socket}) ->
    %% Close
    gen_tcp:send(Socket, cowboy_ws_frame:encode_close()),
    close;

handle_ws_frame(_Other, State) ->
    {continue, State}.

%% ---------------------------------------------------------------------------
%% HTTP Helpers
%% ---------------------------------------------------------------------------

read_http_request(Socket, Acc) ->
    case binary:split(Acc, <<"\r\n\r\n">>) of
        [HdrPart, RestBuf] ->
            Lines = split_all(HdrPart, <<"\r\n">>),
            case Lines of
                [ReqLine | HeaderLines] ->
                    {Method, Target} = parse_req_line(ReqLine),
                    Path = strip_query(Target),
                    {ok, Method, Path, HeaderLines, RestBuf};
                [] ->
                    {error, empty}
            end;
        [_] ->
            case gen_tcp:recv(Socket, 0, 0) of
                {ok, Chunk} ->
                    read_http_request(Socket, erlang:iolist_to_binary([Acc, Chunk]));
                {error, timeout} ->
                    receive after 1 -> ok end,
                    read_http_request(Socket, Acc);
                {error, Reason} ->
                    {error, Reason}
            end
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

strip_query(Target) ->
    case binary:split(Target, <<"?">>) of
        [Path, _] -> Path;
        [Path] -> Path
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

trim_bin(Bin) ->
    erlang:list_to_binary(trim_lead(erlang:binary_to_list(Bin))).

trim_lead([32 | R]) -> trim_lead(R);
trim_lead([9 | R]) -> trim_lead(R);
trim_lead(L) -> L.

ascii_lower([]) -> [];
ascii_lower([C | R]) when C >= $A, C =< $Z -> [C + 32 | ascii_lower(R)];
ascii_lower([C | R]) -> [C | ascii_lower(R)].

split_path(Path) ->
    drop_empty(split_all(Path, <<"/">>)).

split_all(Bin, Sep) ->
    case binary:split(Bin, Sep) of
        [H, T] -> [H | split_all(T, Sep)];
        [Only] -> [Only]
    end.

drop_empty([]) -> [];
drop_empty([<<>> | R]) -> drop_empty(R);
drop_empty([S | R]) -> [S | drop_empty(R)].

http_resp(Status, CT, Body) ->
    erlang:iolist_to_binary([
        <<"HTTP/1.1 ">>, erlang:integer_to_binary(Status), <<" ">>, reason_phrase(Status), <<"\r\n">>,
        <<"Content-Type: ">>, CT, <<"\r\n">>,
        <<"Content-Length: ">>, erlang:integer_to_binary(byte_size(Body)), <<"\r\n">>,
        <<"Connection: close\r\n">>,
        <<"Server: Cowboy/xbeam\r\n">>,
        <<"\r\n">>,
        Body
    ]).

reason_phrase(200) -> <<"OK">>;
reason_phrase(404) -> <<"Not Found">>;
reason_phrase(405) -> <<"Method Not Allowed">>;
reason_phrase(_)   -> <<"OK">>.

read_stat(Key) ->
    case ets:lookup(cowboy_stats, Key) of
        [{Key, V}] -> V;
        _ -> 0
    end.
