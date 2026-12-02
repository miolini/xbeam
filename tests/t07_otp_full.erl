-module(t07_otp_full).
-export([main/0, monitored_worker/1, linked_worker/0]).

main() ->
    %% 1. Real OTP 28 stdlib modules: lists, maps, proplists, queue
    [1, 2, 3, 4, 5] = lists:sort([3, 1, 5, 2, 4]),
    [1, 2, 3] = lists:usort([3, 1, 2, 1, 3, 2]),
    [{a, 1}, {b, 2}] = lists:zip([a, b], [1, 2]),
    [1, 2, 3, 4] = lists:flatten([1, [2, [3]], 4]),

    MapSum = maps:fold(fun(_K, V, Acc) -> V + Acc end, 0, #{a => 10, b => 20, c => 30}),
    60 = MapSum,
    Filtered = maps:filter(fun(_K, V) -> V > 15 end, #{a => 10, b => 20, c => 30}),
    2 = maps:size(Filtered),

    42 = proplists:get_value(answer, [{x, 1}, {answer, 42}, {y, 2}], 0),
    99 = proplists:get_value(missing, [{x, 1}], 99),

    Q0 = queue:new(),
    Q1 = queue:in(a, Q0),
    Q2 = queue:in(b, Q1),
    Q3 = queue:in(c, Q2),
    {{value, a}, Q4} = queue:out(Q3),
    [b, c] = queue:to_list(Q4),

    %% 2. ETS & persistent_term
    Tab = ets:new(t07_ets, [set, public]),
    true = ets:insert(Tab, {k1, 10}),
    true = ets:insert(Tab, {cnt, 0}),
    [{k1, 10}] = ets:lookup(Tab, k1),
    5 = ets:update_counter(Tab, cnt, 5),
    8 = ets:update_counter(Tab, cnt, 3),
    true = ets:delete(Tab, k1),
    [{cnt, 8}] = ets:tab2list(Tab),

    ok = persistent_term:put(t07_pt_key, {hello, otp28}),
    {hello, otp28} = persistent_term:get(t07_pt_key),
    true = persistent_term:erase(t07_pt_key),
    default_val = persistent_term:get(t07_pt_key, default_val),

    %% 3. Process dictionary, make_ref, monitor/demonitor, link + trap_exit
    undefined = put(my_key, 123),
    123 = get(my_key),
    123 = erase(my_key),
    undefined = get(my_key),

    R1 = make_ref(),
    R2 = make_ref(),
    true = (R1 =/= R2),
    true = is_reference(R1),

    %% Monitor -> receive 'DOWN'
    {MonPid, MonRef} = spawn_monitor(?MODULE, monitored_worker, [normal_bye]),
    MonPid ! go,
    DownReason = receive
        {'DOWN', MonRef, process, MonPid, Reason} -> Reason
    after 2000 ->
        timeout_down
    end,
    normal_bye = DownReason,

    %% Demonitor
    MonPid2 = spawn(?MODULE, monitored_worker, [stay_briefly]),
    MonRef2 = monitor(process, MonPid2),
    true = demonitor(MonRef2, [flush]),

    %% Link + trap_exit -> receive 'EXIT'
    OldTrap = process_flag(trap_exit, true),
    LinkPid = spawn_link(?MODULE, linked_worker, []),
    LinkPid ! go,
    ExitReason = receive
        {'EXIT', LinkPid, LReason} -> LReason
    after 2000 ->
        timeout_exit
    end,
    crash_test = ExitReason,
    _ = process_flag(trap_exit, OldTrap),

    %% 4. Real OTP 28 gen_server (start_link, call, cast, stop)
    {ok, GsPid} = t07_counter_gs:start_link(10),
    10 = t07_counter_gs:get_val(GsPid),
    ok = t07_counter_gs:inc(GsPid),
    ok = t07_counter_gs:add(GsPid, 5),
    16 = t07_counter_gs:get_val(GsPid),
    ok = t07_counter_gs:stop(GsPid),

    %% 5. Real OTP 28 supervisor (one_for_one restart on child kill)
    {ok, SupPid} = t07_sup:start_link(),
    100 = t07_counter_gs:get_val(t07_sup_counter),
    ok = t07_counter_gs:add(t07_sup_counter, 25),
    125 = t07_counter_gs:get_val(t07_sup_counter),
    ChildPid1 = whereis(t07_sup_counter),
    true = is_pid(ChildPid1),
    exit(ChildPid1, kill),
    ChildPid2 = wait_for_restart(ChildPid1, 50),
    true = is_pid(ChildPid2),
    true = (ChildPid1 =/= ChildPid2),
    %% Restarted child starts fresh at 100
    100 = t07_counter_gs:get_val(t07_sup_counter),
    ok = t07_counter_gs:inc(t07_sup_counter),
    101 = t07_counter_gs:get_val(t07_sup_counter),
    exit(SupPid, shutdown),

    Res = {ok, MapSum, 8, DownReason, ExitReason, 16, 101},
    io:format("~p~n", [Res]),
    Res.

monitored_worker(stay_briefly) ->
    receive after 50 -> ok end;
monitored_worker(Reason) ->
    receive go -> exit(Reason) end.

linked_worker() ->
    receive go -> exit(crash_test) end.

wait_for_restart(_OldPid, 0) ->
    timeout_restart;
wait_for_restart(OldPid, Retries) ->
    case whereis(t07_sup_counter) of
        undefined ->
            receive after 20 -> wait_for_restart(OldPid, Retries - 1) end;
        OldPid ->
            receive after 20 -> wait_for_restart(OldPid, Retries - 1) end;
        NewPid ->
            NewPid
    end.
