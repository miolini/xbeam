-module(t05_concurrency).
-export([main/0, worker/2, ring_node/2, pmap_worker/3]).

%% Tests:
%% 1. Spawning 1024 processes, each computing a value and replying to parent
%% 2. Ring message-passing benchmark (100 processes x 50 rounds = 5000 hops)
%% 3. Parallel map across multiple processes / SMP cores
main() ->
    %% Test 1: 1024 concurrent processes
    N = 1024,
    Self = self(),
    spawn_workers(N, Self),
    SumWorkers = collect_sum(N, 0),
    %% sum(1..1024) = 1024 * 1025 / 2 = 524800
    524800 = SumWorkers,

    %% Test 2: Ring benchmark (100 nodes, 50 rounds)
    RingNodes = 100,
    Rounds = 50,
    FirstPid = build_ring(RingNodes, Self),
    RingResult = ring_driver(FirstPid, Rounds, 0),
    FirstPid ! stop,
    receive stop -> ok end,
    %% 100 nodes * 50 rounds = 5000 hops
    5000 = RingResult,

    %% Test 3: Parallel map (16 heavy fib(18) tasks spread across cores)
    Inputs = [18, 18, 18, 18, 18, 18, 18, 18,
              18, 18, 18, 18, 18, 18, 18, 18],
    Results = pmap(Inputs),
    PmapSum = sum_list(Results, 0),
    %% fib(18) = 2584, 16 * 2584 = 41344
    41344 = PmapSum,

    Res = {ok, SumWorkers, RingResult, PmapSum},
    io:format("~p~n", [Res]),
    Res.

%% --- Test 1 helpers ---
spawn_workers(0, _Parent) -> ok;
spawn_workers(I, Parent) ->
    spawn(?MODULE, worker, [Parent, I]),
    spawn_workers(I - 1, Parent).

worker(Parent, I) ->
    Parent ! {worker_res, I}.

collect_sum(0, Acc) -> Acc;
collect_sum(N, Acc) ->
    receive
        {worker_res, Val} -> collect_sum(N - 1, Acc + Val)
    end.

%% --- Test 2 helpers (ring) ---
build_ring(0, Next) -> Next;
build_ring(I, Next) ->
    Pid = spawn(?MODULE, ring_node, [Next, relay]),
    build_ring(I - 1, Pid).

ring_driver(_FirstPid, 0, Hops) -> Hops;
ring_driver(FirstPid, Rounds, Hops) ->
    FirstPid ! {token, Hops},
    receive
        {token, NewHops} ->
            ring_driver(FirstPid, Rounds - 1, NewHops)
    end.

ring_node(Next, relay) ->
    receive
        {token, Hops} ->
            Next ! {token, Hops + 1},
            ring_node(Next, relay);
        stop ->
            Next ! stop,
            ok
    end.

%% --- Test 3 helpers (pmap) ---
pmap(List) ->
    Self = self(),
    Pids = pmap_spawn(List, Self),
    pmap_collect(Pids).

pmap_spawn([], _Parent) -> [];
pmap_spawn([H | T], Parent) ->
    Pid = spawn(?MODULE, pmap_worker, [Parent, H, 0]),
    [Pid | pmap_spawn(T, Parent)].

pmap_worker(Parent, N, _Unused) ->
    Res = fib(N),
    Parent ! {pmap_res, self(), Res}.

pmap_collect([]) -> [];
pmap_collect([Pid | Rest]) ->
    receive
        {pmap_res, Pid, Res} -> [Res | pmap_collect(Rest)]
    end.

fib(0) -> 0;
fib(1) -> 1;
fib(N) -> fib(N - 1) + fib(N - 2).

sum_list([], Acc) -> Acc;
sum_list([H | T], Acc) -> sum_list(T, Acc + H).
