-module(unikernel_math).
-export([fib/1, fact/1, sum_tail/2, sum_list/2]).

%% Pure compute module compiled to native ARM64 / x86_64 machine code by the
%% pure LLVM IR JIT and bundled alongside unikernel_test in an XBMB bundle.
fib(0) -> 0;
fib(1) -> 1;
fib(N) -> fib(N - 1) + fib(N - 2).

fact(0) -> 1;
fact(N) -> N * fact(N - 1).

sum_tail(0, Acc) -> Acc;
sum_tail(N, Acc) -> sum_tail(N - 1, Acc + N).

sum_list([], Acc) -> Acc;
sum_list([H | T], Acc) -> sum_list(T, Acc + H).
