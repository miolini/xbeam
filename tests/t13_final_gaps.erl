-module(t13_final_gaps).
-export([main/0, hibernate_worker/2, wake_entry/2,
         nif_add/2, nif_bin_sum/1, nif_res_new/1, nif_res_get/1]).

%% Stubs replaced by live C-ABI NIF loaded via erlang:load_nif/2
nif_add(_A, _B) -> erlang:nif_error(nif_not_loaded).
nif_bin_sum(_Bin) -> erlang:nif_error(nif_not_loaded).
nif_res_new(_Val) -> erlang:nif_error(nif_not_loaded).
nif_res_get(_Res) -> erlang:nif_error(nif_not_loaded).

main() ->
    try
        run()
    catch
        C:R ->
            io:format("FINAL_GAPS_ERROR ~p:~p~n", [C, R]),
            error({C, R})
    end.

run() ->
    %% 1. Dynamic C-ABI NIF loading & execution
    ok = erlang:load_nif("/tmp/xbeam_test_nif", 42),
    %% nif_add(10, 20) adds priv_data (42) -> 72
    72 = ?MODULE:nif_add(10, 20),
    %% nif_bin_sum(<<1, 2, 3, 4, 5>>) -> {5, 15}
    {5, 15} = ?MODULE:nif_bin_sum(<<1, 2, 3, 4, 5>>),
    %% Resource lifecycle: open_resource_type, alloc_resource, make_resource, get_resource
    Res = ?MODULE:nif_res_new(987654321),
    987654321 = ?MODULE:nif_res_get(Res),
    %% Badarg propagation from enif_make_badarg
    badarg_ok = try ?MODULE:nif_add(not_an_int, 1) of
        _ -> unexpected
    catch
        error:badarg -> badarg_ok
    end,
    io:format("PASS [NIF] load_nif + enif_get/make_int64 + enif_inspect_binary + enif_make_tuple2 + resources + badarg~n"),

    %% 2. file:list_dir/1, prim_file:list_dir/1, file:read_file_info/1
    {ok, Files1} = file:list_dir("tests"),
    true = lists:member("t13_final_gaps.erl", Files1),
    {ok, Files2} = prim_file:list_dir("tests"),
    true = lists:member("t13_final_gaps.erl", Files2),
    {ok, FileInfo} = file:read_file_info("tests/t13_final_gaps.erl"),
    file_info = element(1, FileInfo),
    true = element(2, FileInfo) > 100,
    regular = element(3, FileInfo),
    {ok, DirInfo} = file:read_file_info("tests"),
    file_info = element(1, DirInfo),
    directory = element(3, DirInfo),
    {error, enoent} = file:read_file_info("/nonexistent_xbeam_final_gaps_xyz"),
    io:format("PASS [FILE] file:list_dir + prim_file:list_dir + file:read_file_info (regular/directory/enoent)~n"),

    %% 3. erlang:hibernate/3
    Self = self(),
    Worker = spawn(?MODULE, hibernate_worker, [Self, 100]),
    receive
        {hibernating, Worker} -> ok
    after 2000 ->
        exit(hibernate_start_timeout)
    end,
    Worker ! {add, 23},
    receive
        {woke, 123} -> ok
    after 2000 ->
        exit(hibernate_wake_timeout)
    end,
    io:format("PASS [HIBERNATE] erlang:hibernate/3 sleep + wake into Mod:Fun(Args)~n"),

    %% 4. Observability: erlang:memory/0,1, erlang:statistics/1, erlang:system_monitor/0,1,2
    MemAll = erlang:memory(),
    true = is_list(MemAll),
    {total, TotalMem} = lists:keyfind(total, 1, MemAll),
    true = is_integer(TotalMem) andalso TotalMem > 0,
    true = lists:keymember(processes, 1, MemAll),
    true = lists:keymember(system, 1, MemAll),
    true = lists:keymember(atom, 1, MemAll),
    true = lists:keymember(binary, 1, MemAll),
    true = lists:keymember(code, 1, MemAll),
    true = lists:keymember(ets, 1, MemAll),
    TotalMem1 = erlang:memory(total),
    true = is_integer(TotalMem1) andalso TotalMem1 > 0,
    MemSub = erlang:memory([total, processes]),
    2 = length(MemSub),

    {RT1, RT2} = erlang:statistics(runtime),
    true = is_integer(RT1) andalso is_integer(RT2) andalso RT1 >= 0,
    {WC1, WC2} = erlang:statistics(wall_clock),
    true = is_integer(WC1) andalso is_integer(WC2) andalso WC1 >= 0,
    {Reds1, Reds2} = erlang:statistics(reductions),
    true = is_integer(Reds1) andalso is_integer(Reds2) andalso Reds1 >= 0,
    {NumGCs, Reclaimed, 0} = erlang:statistics(garbage_collection),
    true = is_integer(NumGCs) andalso is_integer(Reclaimed),
    RQ = erlang:statistics(run_queue),
    true = is_integer(RQ) andalso RQ >= 0,
    SWT = erlang:statistics(scheduler_wall_time),
    true = (SWT =:= undefined) orelse is_list(SWT),

    OldMon1 = erlang:system_monitor(Self, [{long_gc, 100}]),
    undefined = OldMon1,
    {Self, [{long_gc, 100}]} = erlang:system_monitor(),
    {Self, [{long_gc, 100}]} = erlang:system_monitor(undefined),
    undefined = erlang:system_monitor(),
    io:format("PASS [OBS] erlang:memory/0,1 + erlang:statistics/1 + erlang:system_monitor/0,1,2~n"),

    io:format("FINAL_GAPS_PASS~n"),
    ok.

hibernate_worker(Parent, Base) ->
    Parent ! {hibernating, self()},
    erlang:hibernate(?MODULE, wake_entry, [Parent, Base]).

wake_entry(Parent, Base) ->
    receive
        {add, N} ->
            Parent ! {woke, Base + N}
    end.
