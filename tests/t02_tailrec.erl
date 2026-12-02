-module(t02_tailrec).
-export([main/0, sum_tail/2, countdown/1]).

%% Tests tail-call optimization (constant stack) and reduction counting
%% across millions of iterations.
main() ->
    S = sum_tail(1000000, 0),
    500000500000 = S,
    ok = countdown(2000000),
    Res = {ok, S},
    io:format("~p~n", [Res]),
    Res.

sum_tail(0, Acc) -> Acc;
sum_tail(N, Acc) -> sum_tail(N - 1, Acc + N).

countdown(0) -> ok;
countdown(N) -> countdown(N - 1).
