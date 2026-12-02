-module(bench_1m_procs).
-export([main/0, group_worker/2, leaf/0]).

%% 1,000,000 Concurrent Live Erlang Processes Benchmark
%% - Spawns 1,000 group workers in parallel across all SMP/NUMA schedulers;
%%   each worker spawns 1,000 leaf processes (= 1,000,000 live leaf processes).
%% - Barrier: waits until all 1,000,000 leaf processes are alive simultaneously.
%% - Roundtrip: sends {ping, Worker} to all 1,000,000 leaves and collects
%%   all 1,000,000 {pong, 1} replies (2,000,000 messages total).
%% - Zero external stdlib dependencies: runs identically on xbeam and OTP 28 erl.
main() ->
    Groups = 1000,
    PerGroup = 1000,
    TotalProcs = Groups * PerGroup,
    Self = self(),
    T0 = erlang:monotonic_time(millisecond),

    %% Phase 1: Parallel fan-out spawn of 1,000,000 live processes
    spawn_groups(Groups, PerGroup, Self),
    WorkerPids = collect_ready(Groups, []),
    T1 = erlang:monotonic_time(millisecond),

    %% Phase 2: 1,000,000 ping/pong roundtrips (2,000,000 messages)
    broadcast_go(WorkerPids),
    Sum = collect_done(Groups, 0),
    T2 = erlang:monotonic_time(millisecond),

    TotalProcs = Sum,
    SpawnMs = max_one(T1 - T0),
    MsgMs = max_one(T2 - T1),
    TotalMs = max_one(T2 - T0),
    ProcsPerSec = (TotalProcs * 1000) div SpawnMs,
    MsgsPerSec = (TotalProcs * 2 * 1000) div MsgMs,

    io:format("BENCH_1M procs=~p spawn_ms=~p procs_per_sec=~p pingpong_ms=~p msgs_per_sec=~p total_ms=~p~n",
              [TotalProcs, SpawnMs, ProcsPerSec, MsgMs, MsgsPerSec, TotalMs]),
    Res = {ok, Sum},
    io:format("~p~n", [Res]),
    Res.

max_one(N) when N < 1 -> 1;
max_one(N) -> N.

spawn_groups(0, _PerGroup, _Parent) -> ok;
spawn_groups(I, PerGroup, Parent) ->
    spawn(?MODULE, group_worker, [Parent, PerGroup]),
    spawn_groups(I - 1, PerGroup, Parent).

group_worker(Parent, N) ->
    Leaves = spawn_leaves(N, []),
    Parent ! {ready, self()},
    receive
        go ->
            Self = self(),
            send_pings(Leaves, Self),
            Sum = collect_pongs(N, 0),
            Parent ! {done, Sum}
    end.

spawn_leaves(0, Acc) -> Acc;
spawn_leaves(I, Acc) ->
    Pid = spawn(?MODULE, leaf, []),
    spawn_leaves(I - 1, [Pid | Acc]).

leaf() ->
    receive
        {ping, From} ->
            From ! {pong, 1}
    end.

collect_ready(0, Acc) -> Acc;
collect_ready(I, Acc) ->
    receive
        {ready, WPid} ->
            collect_ready(I - 1, [WPid | Acc])
    end.

broadcast_go([]) -> ok;
broadcast_go([WPid | Rest]) ->
    WPid ! go,
    broadcast_go(Rest).

send_pings([], _From) -> ok;
send_pings([Pid | Rest], From) ->
    Pid ! {ping, From},
    send_pings(Rest, From).

collect_pongs(0, Acc) -> Acc;
collect_pongs(I, Acc) ->
    receive
        {pong, V} ->
            collect_pongs(I - 1, Acc + V)
    end.

collect_done(0, Acc) -> Acc;
collect_done(I, Acc) ->
    receive
        {done, S} ->
            collect_done(I - 1, Acc + S)
    end.
