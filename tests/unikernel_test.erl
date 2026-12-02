-module(unikernel_test).
-export([main/0, worker/2]).

%% Self-contained test suite embedded into ARM64 HVF and x86_64 QEMU unikernels
%% alongside unikernel_math (testing multi-module XBMB bundling, native ARM64/x86_64
%% JIT execution, and 4-CPU / 2-NUMA concurrent scheduling).
main() ->
    %% 1. Arithmetic & recursion (JIT-compiled in unikernel_math)
    F16 = unikernel_math:fib(16),
    987 = F16,
    Fac10 = unikernel_math:fact(10),
    3628800 = Fac10,

    %% 2. Tail recursion (100k iterations, JIT-compiled)
    Sum = unikernel_math:sum_tail(100000, 0),
    5000050000 = Sum,

    %% 3. Lists & tuples
    L = [10, 20, 30, 40],
    100 = unikernel_math:sum_list(L, 0),
    T = {xbeam, F16, Fac10},
    3 = tuple_size(T),
    xbeam = element(1, T),

    %% 4. Multi-core SMP / NUMA concurrency (64 worker processes)
    Self = self(),
    spawn_workers(64, Self),
    WorkerSum = collect_workers(64, 0),
    %% Each worker computes fib(16) = 987; 64 * 987 = 63168
    63168 = WorkerSum,

    Res = {ok, F16, Fac10, Sum, WorkerSum},
    io:format("~p~n", [Res]),
    Res.

spawn_workers(0, _Parent) -> ok;
spawn_workers(I, Parent) ->
    spawn(?MODULE, worker, [Parent, 16]),
    spawn_workers(I - 1, Parent).

worker(Parent, N) ->
    Parent ! {res, unikernel_math:fib(N)}.

collect_workers(0, Acc) -> Acc;
collect_workers(N, Acc) ->
    receive
        {res, Val} -> collect_workers(N - 1, Acc + Val)
    end.
