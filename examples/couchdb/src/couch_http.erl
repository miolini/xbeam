-module(couch_http).

-export([
    start/0,
    start/1,
    start/2,
    handle_connection/1,
    json_decode/1,
    json_encode/1
]).

-ifndef(COUCH_DEFAULT_PORT).
-define(COUCH_DEFAULT_PORT, 5984).
-endif.

-ifndef(COUCH_DEFAULT_DATA_DIR).
-define(COUCH_DEFAULT_DATA_DIR, "/tmp/xbeam_couchdb").
-endif.

start() ->
    DataDir = resolve_data_dir(),
    start(?COUCH_DEFAULT_PORT, DataDir).

start(Port) when is_integer(Port) ->
    start(Port, resolve_data_dir()).

start(Port, DataDir) when is_integer(Port) ->
    {ok, SupPid} = couch_sup:start_link(DataDir),
    Scheds = erlang:system_info(schedulers),
    Numa = try erlang:system_info(numa_nodes) catch _:_ -> 1 end,
    case gen_tcp:listen(Port, [binary, {active, false}, {reuseaddr, true}]) of
        {ok, ListenSock} ->
            io:format("CouchDB (sup=~p, data_dir=~s) listening on http://0.0.0.0:~p (schedulers=~p, numa_nodes=~p)~n",
                      [SupPid, DataDir, Port, Scheds, Numa]),
            accept_loop(ListenSock);
        {error, Reason} ->
            io:format("CouchDB failed to listen on port ~p: ~p~n", [Port, Reason]),
            {error, Reason}
    end.

resolve_data_dir() ->
    try
        case os:getenv("COUCH_DATA_DIR") of
            false -> ?COUCH_DEFAULT_DATA_DIR;
            "" -> ?COUCH_DEFAULT_DATA_DIR;
            Dir -> Dir
        end
    catch
        _:_ -> ?COUCH_DEFAULT_DATA_DIR
    end.

%% ---------------------------------------------------------------------------
%% Non-blocking TCP Accept Loop
%% ---------------------------------------------------------------------------

accept_loop(ListenSock) ->
    case gen_tcp:accept(ListenSock, 0) of
        {ok, ClientSock} ->
            erlang:spawn(?MODULE, handle_connection, [ClientSock]),
            accept_loop(ListenSock);
        {error, timeout} ->
            receive after 1 -> ok end,
            accept_loop(ListenSock);
        {error, _Reason} ->
            ok
    end.

handle_connection(Socket) ->
    try
        case read_http_request(Socket) of
            {ok, Method, Path, QueryParams, Headers, Body} ->
                Response = route(Method, split_path(Path), QueryParams, Headers, Body),
                gen_tcp:send(Socket, Response),
                gen_tcp:close(Socket);
            {error, _Reason} ->
                gen_tcp:close(Socket)
        end
    catch
        Class:Reason ->
            io:format("CouchDB HTTP error ~p:~p~n", [Class, Reason]),
            ErrJson = json_encode(#{<<"error">> => <<"internal_error">>, <<"reason">> => <<"server error">>}),
            gen_tcp:send(Socket, build_response(500, ErrJson)),
            gen_tcp:close(Socket)
    end.

%% ---------------------------------------------------------------------------
%% CouchDB HTTP/1.1 REST Routing
%% ---------------------------------------------------------------------------

route(<<"GET">>, [], _Query, _Headers, _Body) ->
    Scheds = erlang:system_info(schedulers),
    Numa = try erlang:system_info(numa_nodes) catch _:_ -> 1 end,
    Json = erlang:iolist_to_binary([
        <<"{\"couchdb\":\"Welcome\",\"version\":\"xbeam-1.0\",\"vm\":\"xbeam\",\"schedulers\":">>,
        erlang:integer_to_binary(Scheds),
        <<",\"numa_nodes\":">>,
        erlang:integer_to_binary(Numa),
        <<"}">>
    ]),
    build_response(200, Json);

route(<<"PUT">>, [Db], _Query, _Headers, _Body) ->
    case couch_db:create_db(Db) of
        ok ->
            build_response(201, <<"{\"ok\":true}">>);
        {error, file_exists} ->
            build_response(412, <<"{\"error\":\"file_exists\",\"reason\":\"The database could not be created, the file already exists.\"}">>);
        {error, _Reason} ->
            build_response(500, <<"{\"error\":\"io_error\",\"reason\":\"Failed to create database\"}">>)
    end;

route(<<"GET">>, [Db], _Query, _Headers, _Body) ->
    case couch_db:db_info(Db) of
        {ok, #{db_name := Name, doc_count := Count}} ->
            Json = json_encode(#{<<"db_name">> => Name, <<"doc_count">> => Count}),
            build_response(200, Json);
        {error, db_not_found} ->
            build_response(404, <<"{\"error\":\"not_found\",\"reason\":\"Database does not exist.\"}">>)
    end;

route(<<"GET">>, [Db, <<"_all_docs">>], _Query, _Headers, _Body) ->
    case couch_db:all_docs(Db) of
        {ok, Rows} ->
            JsonRows = [
                #{
                    <<"id">> => Id,
                    <<"key">> => Id,
                    <<"value">> => #{<<"rev">> => Rev},
                    <<"doc">> => Doc
                }
                || #{id := Id, rev := Rev, doc := Doc} <- Rows
            ],
            Json = json_encode(#{
                <<"total_rows">> => length(Rows),
                <<"offset">> => 0,
                <<"rows">> => JsonRows
            }),
            build_response(200, Json);
        {error, db_not_found} ->
            build_response(404, <<"{\"error\":\"not_found\",\"reason\":\"Database does not exist.\"}">>)
    end;

route(<<"POST">>, [Db, <<"_view">>], _Query, _Headers, Body) ->
    Spec = case Body of
        <<>> -> #{};
        _ ->
            case json_decode(Body) of
                {ok, Map} when is_map(Map) -> Map;
                _ -> #{}
            end
    end,
    case couch_db:run_view(Db, Spec) of
        {ok, ResultRows} ->
            Json = json_encode(#{
                <<"total_rows">> => length(ResultRows),
                <<"rows">> => ResultRows
            }),
            build_response(200, Json);
        {error, db_not_found} ->
            build_response(404, <<"{\"error\":\"not_found\",\"reason\":\"Database does not exist.\"}">>)
    end;

route(<<"PUT">>, [Db, DocId], _Query, _Headers, Body) ->
    case json_decode(Body) of
        {ok, DocMap} when is_map(DocMap) ->
            case couch_db:put_doc(Db, DocId, DocMap) of
                {ok, Rev} ->
                    Json = json_encode(#{<<"ok">> => true, <<"id">> => DocId, <<"rev">> => Rev}),
                    build_response(201, Json);
                {error, conflict} ->
                    build_response(409, <<"{\"error\":\"conflict\",\"reason\":\"Document update conflict.\"}">>);
                {error, db_not_found} ->
                    build_response(404, <<"{\"error\":\"not_found\",\"reason\":\"Database does not exist.\"}">>)
            end;
        _ ->
            build_response(400, <<"{\"error\":\"bad_request\",\"reason\":\"invalid JSON object\"}">>)
    end;

route(<<"GET">>, [Db, DocId], _Query, _Headers, _Body) ->
    case couch_db:get_doc(Db, DocId) of
        {ok, DocMap} ->
            build_response(200, json_encode(DocMap));
        {error, not_found} ->
            build_response(404, <<"{\"error\":\"not_found\",\"reason\":\"missing\"}">>);
        {error, db_not_found} ->
            build_response(404, <<"{\"error\":\"not_found\",\"reason\":\"Database does not exist.\"}">>)
    end;

route(<<"DELETE">>, [Db, DocId], Query, Headers, _Body) ->
    Rev = case maps:get(<<"rev">>, Query, undefined) of
        undefined -> strip_quotes(find_header(Headers, <<"if-match">>));
        R -> R
    end,
    case couch_db:delete_doc(Db, DocId, Rev) of
        {ok, NewRev} ->
            Json = json_encode(#{<<"ok">> => true, <<"id">> => DocId, <<"rev">> => NewRev}),
            build_response(200, Json);
        {error, conflict} ->
            build_response(409, <<"{\"error\":\"conflict\",\"reason\":\"Document update conflict.\"}">>);
        {error, not_found} ->
            build_response(404, <<"{\"error\":\"not_found\",\"reason\":\"missing\"}">>);
        {error, db_not_found} ->
            build_response(404, <<"{\"error\":\"not_found\",\"reason\":\"Database does not exist.\"}">>)
    end;

route(_Method, _Path, _Query, _Headers, _Body) ->
    build_response(404, <<"{\"error\":\"not_found\",\"reason\":\"unknown endpoint\"}">>).

%% ---------------------------------------------------------------------------
%% Non-blocking HTTP/1.1 Request Reader
%% ---------------------------------------------------------------------------

read_http_request(Socket) ->
    read_headers(Socket, <<>>, 5000).

read_headers(_Socket, _Acc, 0) ->
    {error, timeout};
read_headers(Socket, Acc, Ticks) ->
    case binary:split(Acc, <<"\r\n\r\n">>) of
        [HeaderPart, BodyPart] ->
            {Method, Target, HeaderLines} = parse_header_part(HeaderPart),
            {Path, QueryParams} = parse_target(Target),
            Headers = parse_headers(HeaderLines, #{}),
            ContentLen = parse_content_length(Headers),
            case maps:get(<<"expect">>, Headers, undefined) of
                <<"100-continue">> -> gen_tcp:send(Socket, <<"HTTP/1.1 100 Continue\r\n\r\n">>);
                <<"100-Continue">> -> gen_tcp:send(Socket, <<"HTTP/1.1 100 Continue\r\n\r\n">>);
                _ -> ok
            end,
            case read_body(Socket, BodyPart, ContentLen, 5000) of
                {ok, Body} -> {ok, Method, Path, QueryParams, Headers, Body};
                {error, Reason} -> {error, Reason}
            end;
        [_Incomplete] ->
            case gen_tcp:recv(Socket, 0, 0) of
                {ok, Chunk} ->
                    read_headers(Socket, erlang:iolist_to_binary([Acc, Chunk]), 5000);
                {error, timeout} ->
                    receive after 1 -> ok end,
                    read_headers(Socket, Acc, Ticks - 1);
                {error, Reason} ->
                    {error, Reason}
            end
    end.

read_body(_Socket, BodyAcc, ContentLen, _Ticks) when byte_size(BodyAcc) >= ContentLen ->
    {ok, binary:part(BodyAcc, 0, ContentLen)};
read_body(_Socket, _BodyAcc, _ContentLen, 0) ->
    {error, timeout};
read_body(Socket, BodyAcc, ContentLen, Ticks) ->
    case gen_tcp:recv(Socket, 0, 0) of
        {ok, Chunk} ->
            read_body(Socket, erlang:iolist_to_binary([BodyAcc, Chunk]), ContentLen, 5000);
        {error, timeout} ->
            receive after 1 -> ok end,
            read_body(Socket, BodyAcc, ContentLen, Ticks - 1);
        {error, Reason} ->
            {error, Reason}
    end.

parse_header_part(HeaderPart) ->
    Lines = split_all(HeaderPart, <<"\r\n">>),
    case Lines of
        [ReqLine | HeaderLines] ->
            {Method, Target} = parse_req_line(ReqLine),
            {Method, Target, HeaderLines};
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

parse_target(Target) ->
    case binary:split(Target, <<"?">>) of
        [Path, Qs] -> {Path, parse_query(Qs)};
        [Path] -> {Path, #{}}
    end.

parse_query(<<>>) ->
    #{};
parse_query(Qs) ->
    Pairs = split_all(Qs, <<"&">>),
    lists:foldl(
        fun(Pair, Acc) ->
            case binary:split(Pair, <<"=">>) of
                [K, V] -> Acc#{K => V};
                [K] -> Acc#{K => <<"true">>}
            end
        end,
        #{},
        Pairs
    ).

parse_headers([], Acc) ->
    Acc;
parse_headers([Line | Rest], Acc) ->
    case binary:split(Line, <<":">>) of
        [Name, Val] ->
            LName = to_lower_bin(trim_ws(Name)),
            TVal = trim_ws(Val),
            parse_headers(Rest, Acc#{LName => TVal});
        _ ->
            parse_headers(Rest, Acc)
    end.

parse_content_length(Headers) ->
    case maps:get(<<"content-length">>, Headers, undefined) of
        undefined -> 0;
        Bin ->
            try erlang:binary_to_integer(Bin)
            catch _:_ -> 0
            end
    end.

find_header(Headers, Key) ->
    maps:get(Key, Headers, undefined).

strip_quotes(undefined) ->
    undefined;
strip_quotes(Bin) ->
    L = erlang:binary_to_list(Bin),
    L1 = case L of
        [$" | Rest] -> Rest;
        _ -> L
    end,
    L2 = case lists:reverse(L1) of
        [$" | RevRest] -> lists:reverse(RevRest);
        _ -> L1
    end,
    erlang:list_to_binary(L2).

split_path(Path) ->
    Parts = split_all(Path, <<"/">>),
    [P || P <- Parts, P =/= <<>>].

split_all(Bin, Sep) ->
    split_all(Bin, Sep, []).

split_all(Bin, Sep, Acc) ->
    case binary:split(Bin, Sep) of
        [Left, Right] -> split_all(Right, Sep, [Left | Acc]);
        [Only] -> lists:reverse([Only | Acc])
    end.

trim_ws(Bin) ->
    L = trim_ws_list(erlang:binary_to_list(Bin)),
    erlang:list_to_binary(lists:reverse(trim_ws_list(lists:reverse(L)))).

trim_ws_list([$\s | Rest]) -> trim_ws_list(Rest);
trim_ws_list([$\t | Rest]) -> trim_ws_list(Rest);
trim_ws_list(L) -> L.

to_lower_bin(Bin) ->
    erlang:list_to_binary(ascii_lower(erlang:binary_to_list(Bin))).

ascii_lower([]) -> [];
ascii_lower([B | Rest]) when B >= $A, B =< $Z -> [B + 32 | ascii_lower(Rest)];
ascii_lower([B | Rest]) -> [B | ascii_lower(Rest)].

build_response(Status, Body) ->
    StatusLine = status_line(Status),
    LenBin = erlang:integer_to_binary(byte_size(Body)),
    erlang:iolist_to_binary([
        StatusLine,
        <<"\r\nContent-Type: application/json\r\nContent-Length: ">>,
        LenBin,
        <<"\r\nConnection: close\r\n\r\n">>,
        Body
    ]).

status_line(200) -> <<"HTTP/1.1 200 OK">>;
status_line(201) -> <<"HTTP/1.1 201 Created">>;
status_line(400) -> <<"HTTP/1.1 400 Bad Request">>;
status_line(404) -> <<"HTTP/1.1 404 Not Found">>;
status_line(409) -> <<"HTTP/1.1 409 Conflict">>;
status_line(412) -> <<"HTTP/1.1 412 Precondition Failed">>;
status_line(_) -> <<"HTTP/1.1 500 Internal Server Error">>.

%% ---------------------------------------------------------------------------
%% Minimal Self-Contained Pure-Erlang JSON Codec
%% ---------------------------------------------------------------------------

json_encode(Val) ->
    erlang:iolist_to_binary(encode_val(Val)).

encode_val(true) -> <<"true">>;
encode_val(false) -> <<"false">>;
encode_val(null) -> <<"null">>;
encode_val(undefined) -> <<"null">>;
encode_val(N) when is_integer(N) -> erlang:integer_to_binary(N);
encode_val(F) when is_float(F) -> erlang:float_to_binary(F, [{decimals, 4}, compact]);
encode_val(B) when is_binary(B) -> [<<"\"">>, escape_json_str(B), <<"\"">>];
encode_val(A) when is_atom(A) -> encode_val(erlang:atom_to_binary(A, utf8));
encode_val(L) when is_list(L) ->
    [<<"[">>, join_comma([encode_val(E) || E <- L]), <<"]">>];
encode_val(M) when is_map(M) ->
    Pairs = lists:sort(maps:to_list(M)),
    Items = [[encode_val(K), <<":">>, encode_val(V)] || {K, V} <- Pairs],
    [<<"{">>, join_comma(Items), <<"}">>].

join_comma([]) -> [];
join_comma([X]) -> [X];
join_comma([X | Rest]) -> [X, <<",">> | join_comma(Rest)].

escape_json_str(Bin) ->
    escape_json_list(erlang:binary_to_list(Bin), []).

escape_json_list([], Acc) ->
    erlang:iolist_to_binary(lists:reverse(Acc));
escape_json_list([$" | Rest], Acc) -> escape_json_list(Rest, [<<"\\\"">> | Acc]);
escape_json_list([$\\ | Rest], Acc) -> escape_json_list(Rest, [<<"\\\\">> | Acc]);
escape_json_list([$\n | Rest], Acc) -> escape_json_list(Rest, [<<"\\n">> | Acc]);
escape_json_list([$\r | Rest], Acc) -> escape_json_list(Rest, [<<"\\r">> | Acc]);
escape_json_list([$\t | Rest], Acc) -> escape_json_list(Rest, [<<"\\t">> | Acc]);
escape_json_list([C | Rest], Acc) -> escape_json_list(Rest, [C | Acc]).

json_decode(Bin) when is_binary(Bin) ->
    try
        {Val, Rest} = decode_val(skip_ws(erlang:binary_to_list(Bin))),
        case skip_ws(Rest) of
            [] -> {ok, Val};
            _ -> {error, trailing_data}
        end
    catch
        _:_ -> {error, invalid_json}
    end.

skip_ws([$\s | Rest]) -> skip_ws(Rest);
skip_ws([$\t | Rest]) -> skip_ws(Rest);
skip_ws([$\r | Rest]) -> skip_ws(Rest);
skip_ws([$\n | Rest]) -> skip_ws(Rest);
skip_ws(L) -> L.

decode_val([${ | Rest]) ->
    decode_object(skip_ws(Rest), #{});
decode_val([$[ | Rest]) ->
    decode_array(skip_ws(Rest), []);
decode_val([$" | Rest]) ->
    decode_string(Rest, []);
decode_val([$t, $r, $u, $e | Rest]) ->
    {true, Rest};
decode_val([$f, $a, $l, $s, $e | Rest]) ->
    {false, Rest};
decode_val([$n, $u, $l, $l | Rest]) ->
    {null, Rest};
decode_val(L) ->
    decode_number(L).

decode_object([$} | Rest], Acc) ->
    {Acc, Rest};
decode_object(L, Acc) ->
    {Key, Rest1} = decode_val(L),
    true = is_binary(Key),
    [$: | Rest2] = skip_ws(Rest1),
    {Val, Rest3} = decode_val(skip_ws(Rest2)),
    Acc1 = Acc#{Key => Val},
    case skip_ws(Rest3) of
        [$, | Rest4] -> decode_object(skip_ws(Rest4), Acc1);
        [$} | Rest4] -> {Acc1, Rest4}
    end.

decode_array([$] | Rest], Acc) ->
    {lists:reverse(Acc), Rest};
decode_array(L, Acc) ->
    {Val, Rest1} = decode_val(L),
    Acc1 = [Val | Acc],
    case skip_ws(Rest1) of
        [$, | Rest2] -> decode_array(skip_ws(Rest2), Acc1);
        [$] | Rest2] -> {lists:reverse(Acc1), Rest2}
    end.

decode_string([$" | Rest], Acc) ->
    {erlang:list_to_binary(lists:reverse(Acc)), Rest};
decode_string([$\\, $" | Rest], Acc) ->
    decode_string(Rest, [$" | Acc]);
decode_string([$\\, $\\ | Rest], Acc) ->
    decode_string(Rest, [$\\ | Acc]);
decode_string([$\\, $n | Rest], Acc) ->
    decode_string(Rest, [$\n | Acc]);
decode_string([$\\, $r | Rest], Acc) ->
    decode_string(Rest, [$\r | Acc]);
decode_string([$\\, $t | Rest], Acc) ->
    decode_string(Rest, [$\t | Acc]);
decode_string([$\\, $/ | Rest], Acc) ->
    decode_string(Rest, [$/ | Acc]);
decode_string([C | Rest], Acc) ->
    decode_string(Rest, [C | Acc]).

decode_number(L) ->
    {Chars, Rest} = take_num_chars(L, []),
    true = length(Chars) > 0,
    NumBin = erlang:list_to_binary(Chars),
    IsFloat = lists:any(fun(C) -> C == $. orelse C == $e orelse C == $E end, Chars),
    Num = case IsFloat of
        false -> erlang:binary_to_integer(NumBin);
        true -> erlang:binary_to_float(NumBin)
    end,
    {Num, Rest}.

take_num_chars([C | Rest], Acc)
  when (C >= $0 andalso C =< $9) orelse C == $- orelse C == $+ orelse
       C == $. orelse C == $e orelse C == $E ->
    take_num_chars(Rest, [C | Acc]);
take_num_chars(Rest, Acc) ->
    {lists:reverse(Acc), Rest}.
