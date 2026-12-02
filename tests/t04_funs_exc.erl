-module(t04_funs_exc).
-export([main/0]).

main() ->
    %% Closures with captured free variables
    Offset = 100,
    AddOffset = fun(X) -> X + Offset end,
    142 = AddOffset(42),

    Factor = 3,
    Combine = fun(X, Y) -> (X + Y) * Factor + Offset end,
    130 = Combine(4, 6),

    %% Higher-order functions
    Mapped = my_map(fun(X) -> X * X end, [1, 2, 3, 4, 5]),
    [1, 4, 9, 16, 25] = Mapped,
    Folded = my_foldl(fun(X, Acc) -> X + Acc end, 0, Mapped),
    55 = Folded,

    %% Exceptions: try/catch throw
    R1 = try
        throw(my_thrown_val)
    catch
        throw:my_thrown_val -> caught_throw
    end,
    caught_throw = R1,

    %% Exceptions: try/catch error (badarith / explicit error)
    R2 = try
        erlang:error(boom)
    catch
        error:boom -> caught_error
    end,
    caught_error = R2,

    %% Exceptions: try/catch exit
    R3 = try
        erlang:exit(bye)
    catch
        exit:bye -> caught_exit
    end,
    caught_exit = R3,

    %% Normal path through try/catch
    R4 = try
        21 * 2
    catch
        _:_ -> wrong
    end,
    42 = R4,

    Res = {ok, Folded, R1, R2, R3, R4},
    io:format("~p~n", [Res]),
    Res.

my_map(_, []) -> [];
my_map(F, [H | T]) -> [F(H) | my_map(F, T)].

my_foldl(_, Acc, []) -> Acc;
my_foldl(F, Acc, [H | T]) -> my_foldl(F, F(H, Acc), T).
