-module(openriak_http).

-export([start/0, start/1, handle_connection/1]).

-define(DEFAULT_PORT, 8098).

start() ->
    start(?DEFAULT_PORT).

start(Port) when is_integer(Port) ->
    {ok, SupPid} = openriak_sup:start_link(),
    Scheds = erlang:system_info(schedulers),
    Numa = erlang:system_info(numa_nodes),
    case gen_tcp:listen(Port, [binary, {active, false}, {reuseaddr, true}]) of
        {ok, ListenSock} ->
            io:format("OpenRiak KV (sup=~p, ring=16, N=3/R=2/W=2) listening on http://0.0.0.0:~p (schedulers=~p, numa_nodes=~p)~n",
                      [SupPid, Port, Scheds, Numa]),
            accept_loop(ListenSock);
        {error, Reason} ->
            io:format("OpenRiak failed to listen on port ~p: ~p~n", [Port, Reason]),
            {error, Reason}
    end.

accept_loop(ListenSock) ->
    case gen_tcp:accept(ListenSock) of
        {ok, ClientSock} ->
            erlang:spawn(?MODULE, handle_connection, [ClientSock]),
            accept_loop(ListenSock);
        {error, _Reason} ->
            ok
    end.

handle_connection(Socket) ->
    try
        case read_http_request(Socket) of
            {ok, Method, Path, Body} ->
                Response = route(Method, split_path(Path), Body),
                gen_tcp:send(Socket, Response),
                gen_tcp:close(Socket);
            {error, _Reason} ->
                gen_tcp:close(Socket)
        end
    catch
        Class:Reason ->
            io:format("OpenRiak HTTP error ~p:~p~n", [Class, Reason]),
            gen_tcp:send(Socket, build_response(500, <<"text/plain">>, [], <<"internal error">>)),
            gen_tcp:close(Socket)
    end.

%% ---------------------------------------------------------------------------
%% Routing (Classic Riak HTTP REST API)
%% ---------------------------------------------------------------------------

route(<<"GET">>, [<<"ping">>], _Body) ->
    build_response(200, <<"text/plain">>, [], <<"OK">>);

route(<<"GET">>, [<<"stats">>], _Body) ->
    Stats = openriak_coord:stats(),
    Json = encode_json_object(Stats),
    build_response(200, <<"application/json">>, [], Json);

route(<<"PUT">>, [<<"buckets">>, Bucket, <<"keys">>, Key], Body) ->
    {ok, VClock} = openriak_coord:put(Bucket, Key, Body),
    VCBin = openriak_vclock:encode(VClock),
    build_response(204, <<"text/plain">>, [{<<"X-Riak-Vclock">>, VCBin}], <<>>);

route(<<"GET">>, [<<"buckets">>, Bucket, <<"keys">>, Key], _Body) ->
    case openriak_coord:get(Bucket, Key) of
        {ok, Val, VClock} ->
            VCBin = openriak_vclock:encode(VClock),
            CT = detect_content_type(Val),
            build_response(200, CT, [{<<"X-Riak-Vclock">>, VCBin}], Val);
        not_found ->
            build_response(404, <<"text/plain">>, [], <<"not found">>)
    end;

route(<<"DELETE">>, [<<"buckets">>, Bucket, <<"keys">>, Key], _Body) ->
    ok = openriak_coord:delete(Bucket, Key),
    build_response(204, <<"text/plain">>, [], <<>>);

route(<<"GET">>, [<<"buckets">>, Bucket, <<"keys">>], _Body) ->
    Keys = openriak_coord:list_keys(Bucket),
    Json = erlang:iolist_to_binary([<<"{\"keys\":">>, encode_json_string_list(Keys), <<"}">>]),
    build_response(200, <<"application/json">>, [], Json);

route(_Method, _Path, _Body) ->
    build_response(404, <<"text/plain">>, [], <<"not found">>).

%% ---------------------------------------------------------------------------
%% HTTP/1.1 Request Reader (handles split header/body TCP packets & Content-Length)
%% ---------------------------------------------------------------------------

read_http_request(Socket) ->
    read_headers(Socket, <<>>).

read_headers(Socket, Acc) ->
    case binary:split(Acc, <<"\r\n\r\n">>) of
        [HeaderPart, BodyPart] ->
            {Method, Target, HeaderLines} = parse_header_part(HeaderPart),
            Path = strip_query(Target),
            ContentLen = find_content_length(HeaderLines),
            case has_expect_continue(HeaderLines) of
                true -> gen_tcp:send(Socket, <<"HTTP/1.1 100 Continue\r\n\r\n">>);
                false -> ok
            end,
            case read_body(Socket, BodyPart, ContentLen) of
                {ok, Body} -> {ok, Method, Path, Body};
                {error, Reason} -> {error, Reason}
            end;
        [_Incomplete] ->
            case gen_tcp:recv(Socket, 0) of
                {ok, Chunk} ->
                    read_headers(Socket, erlang:iolist_to_binary([Acc, Chunk]));
                {error, Reason} ->
                    {error, Reason}
            end
    end.

read_body(_Socket, BodyAcc, ContentLen) when byte_size(BodyAcc) >= ContentLen ->
    {ok, binary:part(BodyAcc, 0, ContentLen)};
read_body(Socket, BodyAcc, ContentLen) ->
    case gen_tcp:recv(Socket, 0) of
        {ok, Chunk} ->
            read_body(Socket, erlang:iolist_to_binary([BodyAcc, Chunk]), ContentLen);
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

strip_query(Target) ->
    case binary:split(Target, <<"?">>) of
        [Path, _Qs] -> Path;
        [Path] -> Path
    end.

find_content_length([]) ->
    0;
find_content_length([Line | Rest]) ->
    case binary:split(Line, <<":">>) of
        [Name, Val] ->
            case is_content_length_name(Name) of
                true -> parse_int_trimmed(Val);
                false -> find_content_length(Rest)
            end;
        _ ->
            find_content_length(Rest)
    end.

is_content_length_name(Name) ->
    ascii_lower(erlang:binary_to_list(Name)) =:= "content-length".

has_expect_continue([]) ->
    false;
has_expect_continue([Line | Rest]) ->
    case binary:split(Line, <<":">>) of
        [Name, Val] ->
            case ascii_lower(erlang:binary_to_list(Name)) =:= "expect" of
                true ->
                    case binary:match(Val, <<"100-continue">>) of
                        nomatch -> has_expect_continue(Rest);
                        _ -> true
                    end;
                false ->
                    has_expect_continue(Rest)
            end;
        _ ->
            has_expect_continue(Rest)
    end.

ascii_lower([]) -> [];
ascii_lower([C | Rest]) when C >= $A, C =< $Z -> [C + 32 | ascii_lower(Rest)];
ascii_lower([C | Rest]) -> [C | ascii_lower(Rest)].

parse_int_trimmed(Bin) ->
    parse_digits(erlang:binary_to_list(Bin), 0).

parse_digits([], Acc) ->
    Acc;
parse_digits([C | Rest], Acc) when C >= $0, C =< $9 ->
    parse_digits(Rest, Acc * 10 + (C - $0));
parse_digits([_ | Rest], Acc) ->
    parse_digits(Rest, Acc).

%% ---------------------------------------------------------------------------
%% Path & Response Formatting Helpers
%% ---------------------------------------------------------------------------

split_path(Path) ->
    drop_empty(split_all(Path, <<"/">>)).

split_all(Bin, Sep) ->
    case binary:split(Bin, Sep) of
        [Head, Tail] -> [Head | split_all(Tail, Sep)];
        [Only] -> [Only]
    end.

drop_empty([]) -> [];
drop_empty([<<>> | Rest]) -> drop_empty(Rest);
drop_empty([Seg | Rest]) -> [Seg | drop_empty(Rest)].

detect_content_type(<<"{", _/binary>>) -> <<"application/json">>;
detect_content_type(<<"[", _/binary>>) -> <<"application/json">>;
detect_content_type(_) -> <<"application/octet-stream">>.

build_response(Status, ContentType, ExtraHeaders, Body) ->
    CodeBin = erlang:integer_to_binary(Status),
    LenBin = erlang:integer_to_binary(byte_size(Body)),
    ExtraLines = format_extra_headers(ExtraHeaders),
    erlang:iolist_to_binary([
        <<"HTTP/1.1 ">>, CodeBin, <<" ">>, reason_phrase(Status), <<"\r\n">>,
        <<"Content-Type: ">>, ContentType, <<"\r\n">>,
        <<"Content-Length: ">>, LenBin, <<"\r\n">>,
        <<"Connection: close\r\n">>,
        <<"Server: OpenRiak/xbeam\r\n">>,
        ExtraLines,
        <<"\r\n">>,
        Body
    ]).

format_extra_headers([]) ->
    [];
format_extra_headers([{K, V} | Rest]) ->
    [[K, <<": ">>, V, <<"\r\n">>] | format_extra_headers(Rest)].

reason_phrase(200) -> <<"OK">>;
reason_phrase(204) -> <<"No Content">>;
reason_phrase(400) -> <<"Bad Request">>;
reason_phrase(404) -> <<"Not Found">>;
reason_phrase(500) -> <<"Internal Server Error">>;
reason_phrase(_)   -> <<"OK">>.

%% ---------------------------------------------------------------------------
%% Minimal JSON Encoder
%% ---------------------------------------------------------------------------

encode_json_object(Pairs) ->
    erlang:iolist_to_binary([<<"{">>, encode_pairs(Pairs), <<"}">>]).

encode_pairs([]) ->
    [];
encode_pairs([{K, V}]) ->
    [encode_json_str(K), <<":">>, encode_json_val(V)];
encode_pairs([{K, V} | Rest]) ->
    [encode_json_str(K), <<":">>, encode_json_val(V), <<",">> | encode_pairs(Rest)].

encode_json_val(V) when is_integer(V) -> erlang:integer_to_binary(V);
encode_json_val(V) when is_binary(V) -> encode_json_str(V);
encode_json_val(true) -> <<"true">>;
encode_json_val(false) -> <<"false">>.

encode_json_str(Bin) ->
    [<<"\"">>, escape_json(erlang:binary_to_list(Bin)), <<"\"">>].

encode_json_string_list(List) ->
    [<<"[">>, encode_str_items(List), <<"]">>].

encode_str_items([]) -> [];
encode_str_items([S]) -> [encode_json_str(S)];
encode_str_items([S | Rest]) -> [encode_json_str(S), <<",">> | encode_str_items(Rest)].

escape_json([]) -> [];
escape_json([$" | Rest]) -> [$\\, $" | escape_json(Rest)];
escape_json([$\\ | Rest]) -> [$\\, $\\ | escape_json(Rest)];
escape_json([$\n | Rest]) -> [$\\, $n | escape_json(Rest)];
escape_json([$\r | Rest]) -> [$\\, $r | escape_json(Rest)];
escape_json([$\t | Rest]) -> [$\\, $t | escape_json(Rest)];
escape_json([C | Rest]) -> [C | escape_json(Rest)].
