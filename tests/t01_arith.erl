-module(t01_arith).
-export([main/0, fib/1, fact/1]).

main() ->
    %% Basic integer arithmetic
    A = 10 + 32,
    B = A * 3 - 26,
    C = B div 5,
    D = B rem 7,
    %% Negative numbers
    Neg = -15 + 7,
    NegMul = Neg * -4,
    %% Bitwise operations
    Band = 255 band 170,
    Bor  = 170 bor 85,
    Bxor = 255 bxor 15,
    Bsl  = 1 bsl 10,
    Bsr  = 1024 bsr 3,
    %% Comparisons
    Cmp1 = (10 < 20) andalso (20 =< 20) andalso (30 > 20) andalso (20 >= 20),
    Cmp2 = (42 =:= 42) andalso (42 =/= 43) andalso (42 == 42) andalso (42 /= 43),
    %% Recursion
    F15 = fib(15),
    Fac12 = fact(12),
    %% Verify all expected values
    42 = A,
    100 = B,
    20 = C,
    2 = D,
    -8 = Neg,
    32 = NegMul,
    170 = Band,
    255 = Bor,
    240 = Bxor,
    1024 = Bsl,
    128 = Bsr,
    true = Cmp1,
    true = Cmp2,
    610 = F15,
    479001600 = Fac12,
    Res = {ok, F15, Fac12},
    io:format("~p~n", [Res]),
    Res.

fib(0) -> 0;
fib(1) -> 1;
fib(N) -> fib(N - 1) + fib(N - 2).

fact(0) -> 1;
fact(N) -> N * fact(N - 1).
