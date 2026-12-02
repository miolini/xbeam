-module(t08_bug_hunt).
-export([main/0, fast_exit/0, ets_worker/3, sel_sender/3, reg_worker/2,
         spin_forever/0, wait_forever/0]).

main() ->
    %% 1. Arithmetic edge cases: div/0, rem/0, negative div/rem, shifts, 60-bit bounds
    badarith = catch_err(fun() -> id(1) div id(0) end),
    badarith = catch_err(fun() -> id(1) rem id(0) end),
    -3 = id(-7) div id(2),
    -1 = id(-7) rem id(2),
    -3 = id(7) div id(-2),
    1  = id(7) rem id(-2),
    3  = id(-7) div id(-2),
    -1 = id(-7) rem id(-2),
    1  = id(1) bsl id(0),
    128 = id(1024) bsl id(-3),
    1024 = id(128) bsr id(-3),
    -1 = id(-1) bsr id(1),
    Max58 = (id(1) bsl 58) - 1,
    Min58 = -(id(1) bsl 58),
    0  = Max58 - Max58,
    -1 = Min58 + Max58,

    %% 2. Maps edge cases: put_map_exact missing key, maps:get/2 missing key
    M0 = id(#{a => 1, b => 2}),
    MapExactErr = try
        _ = M0#{missing := 99},
        no_error
    catch
        error:{badkey, missing} -> badkey_ok;
        error:badkey -> badkey_ok;
        error:_ -> badkey_other
    end,
    badkey_ok = MapExactErr,

    MapGetErr = try
        _ = maps:get(missing, M0),
        no_error
    catch
        error:{badkey, missing} -> badkey_ok;
        error:badkey -> badkey_ok;
        error:_ -> badkey_other
    end,
    badkey_ok = MapGetErr,
    fallback = maps:get(missing, M0, fallback),

    %% 3. Nested try/catch inside tail-recursive loop
    500 = nested_try_loop(500, 0),

    %% 4. Heavy SMP race: 200 immediate-exit spawn_monitor calls (must never hang!)
    200 = fast_mon_loop(200, 0),

    %% 5. Concurrent ETS torture: 16 workers x 100 update_counter + insert/lookup/delete
    Tab = ets:new(t08_hunt_ets, [set, public]),
    true = ets:insert(Tab, {total, 0}),
    Self = self(),
    spawn_ets_workers(16, Tab, Self),
    ok = wait_acks(16),
    [{total, 1600}] = ets:lookup(Tab, total),
    true = ets:delete(Tab),

    %% 6. Selective receive with out-of-order messages + timeouts under SMP load
    spawn_sel_senders(8, Self),
    36 = recv_ordered(1, 8, 0),
    timeout_zero = receive never_sent -> bad after 0 -> timeout_zero end,
    timeout_5ms  = receive never_sent -> bad after 5 -> timeout_5ms end,

    %% 7. Rapid register/unregister/whereis contention (8 workers x 20 cycles)
    spawn_reg_workers(8, Self),
    ok = wait_acks(8),

    %% 8. exit(Pid, kill) on running (spinning) and waiting processes
    {SpinPid, SpinRef} = spawn_monitor(?MODULE, spin_forever, []),
    receive after 2 -> ok end,
    exit(SpinPid, kill),
    killed = receive {'DOWN', SpinRef, process, SpinPid, R1} -> R1 after 2000 -> timeout_spin end,

    {WaitPid, WaitRef} = spawn_monitor(?MODULE, wait_forever, []),
    receive after 2 -> ok end,
    exit(WaitPid, kill),
    killed = receive {'DOWN', WaitRef, process, WaitPid, R2} -> R2 after 2000 -> timeout_wait end,

    Res = {ok, MapExactErr, MapGetErr, 500, 200, 1600, 36, killed},
    io:format("~p~n", [Res]),
    Res.

id(X) -> X.

catch_err(F) ->
    try F() of
        V -> {unexpected, V}
    catch
        error:Reason -> Reason
    end.

nested_try_loop(0, Acc) -> Acc;
nested_try_loop(N, Acc) ->
    V = try
        try
            case N rem 3 of
                0 -> throw(hit_throw);
                1 -> erlang:error(hit_err);
                2 -> 1
            end
        catch
            throw:hit_throw -> 1
        end
    catch
        error:hit_err -> 1
    end,
    nested_try_loop(N - 1, Acc + V).

fast_mon_loop(0, Acc) -> Acc;
fast_mon_loop(N, Acc) ->
    {Pid, Ref} = spawn_monitor(?MODULE, fast_exit, []),
    Got = receive
        {'DOWN', Ref, process, Pid, bye} -> 1;
        {'DOWN', Ref, process, Pid, noproc} -> 1
    after 2000 ->
        0
    end,
    fast_mon_loop(N - 1, Acc + Got).

fast_exit() ->
    exit(bye).

spawn_ets_workers(0, _Tab, _Parent) -> ok;
spawn_ets_workers(I, Tab, Parent) ->
    spawn(?MODULE, ets_worker, [Tab, I, Parent]),
    spawn_ets_workers(I - 1, Tab, Parent).

ets_worker(Tab, Id, Parent) ->
    ets_ops(100, Tab, Id),
    Parent ! done_ack.

ets_ops(0, _Tab, _Id) -> ok;
ets_ops(N, Tab, Id) ->
    _ = ets:update_counter(Tab, total, 1),
    Key = {worker, Id, N},
    true = ets:insert(Tab, {Key, N}),
    [{Key, N}] = ets:lookup(Tab, Key),
    true = ets:delete(Tab, Key),
    ets_ops(N - 1, Tab, Id).

spawn_sel_senders(0, _Parent) -> ok;
spawn_sel_senders(I, Parent) ->
    spawn(?MODULE, sel_sender, [Parent, I, I]),
    spawn_sel_senders(I - 1, Parent).

sel_sender(Parent, Tag, Val) ->
    Parent ! {sel, Tag, Val}.

recv_ordered(Cur, Max, Acc) when Cur > Max -> Acc;
recv_ordered(Cur, Max, Acc) ->
    receive
        {sel, Cur, Val} ->
            recv_ordered(Cur + 1, Max, Acc + Val)
    after 2000 ->
        -1
    end.

spawn_reg_workers(0, _Parent) -> ok;
spawn_reg_workers(I, Parent) ->
    spawn(?MODULE, reg_worker, [I, Parent]),
    spawn_reg_workers(I - 1, Parent).

reg_worker(Id, Parent) ->
    Name = reg_name(Id),
    reg_loop(20, Name),
    Parent ! done_ack.

reg_name(1) -> t08_r1;
reg_name(2) -> t08_r2;
reg_name(3) -> t08_r3;
reg_name(4) -> t08_r4;
reg_name(5) -> t08_r5;
reg_name(6) -> t08_r6;
reg_name(7) -> t08_r7;
reg_name(8) -> t08_r8.

reg_loop(0, _Name) -> ok;
reg_loop(N, Name) ->
    Self = self(),
    true = register(Name, Self),
    Self = whereis(Name),
    true = unregister(Name),
    undefined = whereis(Name),
    reg_loop(N - 1, Name).

wait_acks(0) -> ok;
wait_acks(N) ->
    receive
        done_ack -> wait_acks(N - 1)
    after 5000 ->
        timeout_acks
    end.

spin_forever() ->
    spin_forever().

wait_forever() ->
    receive
        never -> ok
    end.
