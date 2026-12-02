-module(unikernel_test).
-export([main/0, worker/2]).

%% Self-contained test suite embedded into ARM64 HVF and x86_64 QEMU unikernels.
%% Exercises arithmetic, recursion, tail recursion, tuples, lists, concurrency
%% across SMP schedulers / NUMA nodes.
main() ->
    %% 1. Arithmetic & recursion
    F16 = fib(16),
    987 = F16,
    Fac10 = fact(10),
    3628800 = Fac10,

    %% 2. Tail recursion (100k iterations, fast even under QEMU x86_64 TCG)
    Sum = sum_tail(100000, 0),
    5000050000 = Sum,

    %% 3. Lists & tuples
    L = [10, 20, 30, 40],
    100 = sum_list(L, 0),
    T = {xbeam, F16, Fac10},
    3 = tuple_size(T),
    xbeam = element(1, T),

    %% 4. Multi-core SMP / NUMA concurrency (64 worker processes)
    Self = self(),
    spawn_workers(64, Self),
    WorkerSum = collect_workers(64, 0),
    %% Each worker computes fib(12) = 144; 64 * 144 = 9216
    9216 = WorkerSum,

    {ok, F16, Fac10, Sum, WorkerSum}.

fib(0) -> 0;
fib(1) -> 1;
fib(N) -> fib(N - 1) + fib(N - 2).

fact(0) -> 1;
fact(N) -> N * fact(N - 1).

sum_tail(0, Acc) -> Acc;
sum_tail(N, Acc) -> sum_tail(N - 1, Acc + N).

sum_list([], Acc) -> Acc;
sum_list([H | T], Acc) -> sum_list(T, Acc + H).

spawn_workers(0, _Parent) -> ok;
spawn_workers(I, Parent) ->
    spawn(?MODULE, worker, [Parent, 12]),
    spawn_workers(I - 1, Parent).

worker(Parent, N) ->
    Parent ! {res, fib(N)}.

collect_workers(0, Acc) -> Acc;
collect_workers(N, Acc) ->
    receive
        {res, Val} -> collect_workers(N - 1, Acc + Val)
    end.
