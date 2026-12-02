-module(t03_data).
-export([main/0]).

main() ->
    %% Lists
    L1 = [1, 2, 3, 4, 5],
    1 = hd(L1),
    [2, 3, 4, 5] = tl(L1),
    5 = length(L1),
    R1 = my_reverse(L1, []),
    [5, 4, 3, 2, 1] = R1,
    Sum = sum_list(L1, 0),
    15 = Sum,

    %% Tuples
    T1 = {alpha, 10, 20, 30},
    4 = tuple_size(T1),
    alpha = element(1, T1),
    30 = element(4, T1),
    T2 = setelement(2, T1, 99),
    {alpha, 99, 20, 30} = T2,

    %% Pattern matching
    ok = match_test({pair, 7, 8}),
    15 = match_sum({pair, 7, 8}),

    %% Maps
    M1 = #{a => 1, b => 2},
    M2 = M1#{c => 3, a := 10},
    #{a := Va, b := Vb, c := Vc} = M2,
    10 = Va,
    2 = Vb,
    3 = Vc,

    %% Binaries
    Bin = <<1, 2, 3, 4, 5, 6, 7, 8>>,
    8 = byte_size(Bin),
    <<B1:8, B2:8, _Rest/binary>> = Bin,
    1 = B1,
    2 = B2,

    Res = {ok, Sum, Va + Vb + Vc, B1 + B2},
    io:format("~p~n", [Res]),
    Res.

my_reverse([], Acc) -> Acc;
my_reverse([H | T], Acc) -> my_reverse(T, [H | Acc]).

sum_list([], Acc) -> Acc;
sum_list([H | T], Acc) -> sum_list(T, Acc + H).

match_test({pair, X, Y}) when X < Y -> ok;
match_test(_) -> fail.

match_sum({pair, X, Y}) -> X + Y.
