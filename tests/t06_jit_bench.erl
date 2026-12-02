-module(t06_jit_bench).
-export([main/0, fib/1, loop_sum/2]).

%% CPU-intensive benchmark to verify identical results and measurable speedup
%% between JIT-enabled execution and interpreter-only (--no-jit).
main() ->
    F = fib(26),
    121393 = F,
    S = loop_sum(5000000, 0),
    12500002500000 = S,
    Res = {ok, F, S},
    io:format("~p~n", [Res]),
    Res.

fib(0) -> 0;
fib(1) -> 1;
fib(N) -> fib(N - 1) + fib(N - 2).

loop_sum(0, Acc) -> Acc;
loop_sum(N, Acc) -> loop_sum(N - 1, Acc + N).
