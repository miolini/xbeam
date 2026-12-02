-module(t12_final_tier).
-export([main/0, tcp_client/1]).

main() ->
    %% 1. kqueue event-driven {active, once} and {active, true} TCP sockets
    {ok, LSock} = gen_tcp:listen(19890, [binary, {active, false}, {reuseaddr, true}]),
    spawn(?MODULE, tcp_client, [19890]),
    {ok, CSock} = gen_tcp:accept(LSock),
    ok = inet:setopts(CSock, [{active, once}]),
    <<"hello_kq_1">> = receive
        {tcp, CSock, D1} -> D1
    after 3000 ->
        timeout_kq1
    end,
    ok = inet:setopts(CSock, [{active, true}]),
    <<"hello_kq_2">> = receive
        {tcp, CSock, D2} -> D2
    after 3000 ->
        timeout_kq2
    end,
    ok = receive
        {tcp_closed, CSock} -> ok
    after 3000 ->
        timeout_closed
    end,
    ok = gen_tcp:close(CSock),
    ok = gen_tcp:close(LSock),

    %% 2. Pure-IR Regex engine (re:compile, re:run, re:replace, re:split)
    {ok, MP} = re:compile(<<"^([a-z]+)-([0-9]+)$">>),
    {match, [<<"xbeam-28">>, <<"xbeam">>, <<"28">>]} =
        re:run(<<"xbeam-28">>, MP, [{capture, all, binary}]),
    {match, [<<"xbeam">>, <<"28">>]} =
        re:run(<<"xbeam-28">>, MP, [{capture, all_but_first, binary}]),
    nomatch = re:run(<<"NOPE">>, MP),
    {match, [<<"HeLLo">>]} =
        re:run(<<"say HeLLo world">>, <<"hello">>, [caseless, {capture, first, binary}]),
    {match, [<<"bar">>]} =
        re:run(<<"baz bar qux">>, <<"(foo|bar)">>, [{capture, first, binary}]),
    <<"a_b_c">> = re:replace(<<"a-b-c">>, <<"-">>, <<"_">>, [global, {return, binary}]),
    [<<"one">>, <<"two">>, <<"three">>] =
        re:split(<<"one,two,three">>, <<",">>, [{return, binary}]),

    %% 3. ets:ordered_set binary-search sorted index (100 scrambled keys)
    Tab = ets:new(t12_oset, [ordered_set, public]),
    insert_scrambled(Tab, 100),
    true = ets:member(Tab, 42),
    [{42, 84}] = ets:lookup(Tab, 42),
    true = ets:delete(Tab, 42),
    false = ets:member(Tab, 42),
    SortedKeys = walk_ordered(Tab, ets:first(Tab), []),
    99 = length(SortedKeys),
    true = is_strictly_sorted(SortedKeys),
    1 = hd(SortedKeys),
    true = ets:delete(Tab),

    %% 4. erlang:load_nif/2 error path + prim_net:gethostname/0
    {error, {load_failed, _}} = erlang:load_nif("/tmp/xbeam_no_such_nif_999", 0),
    {ok, Host} = prim_net:gethostname(),
    true = is_list(Host),

    Res = {ok, kqueue_ok, re_ok, ordered_set_ok, nif_boot_ok},
    io:format("~p~n", [Res]),
    Res.

tcp_client(Port) ->
    receive after 20 -> ok end,
    {ok, S} = gen_tcp:connect("127.0.0.1", Port, [binary, {active, false}]),
    ok = gen_tcp:send(S, <<"hello_kq_1">>),
    receive after 50 -> ok end,
    ok = gen_tcp:send(S, <<"hello_kq_2">>),
    receive after 50 -> ok end,
    ok = gen_tcp:close(S).

insert_scrambled(_Tab, 0) -> ok;
insert_scrambled(Tab, I) ->
    K = ((I * 37) rem 100) + 1,
    true = ets:insert(Tab, {K, K * 2}),
    insert_scrambled(Tab, I - 1).

walk_ordered(_Tab, '$end_of_table', Acc) ->
    lists:reverse(Acc);
walk_ordered(Tab, Key, Acc) ->
    walk_ordered(Tab, ets:next(Tab, Key), [Key | Acc]).

is_strictly_sorted([]) -> true;
is_strictly_sorted([_]) -> true;
is_strictly_sorted([A, B | Rest]) when A < B -> is_strictly_sorted([B | Rest]);
is_strictly_sorted(_) -> false.
