-module(selfhost_demo).

-export([start/0, compile_source/1]).

start() ->
    Scheds = erlang:system_info(schedulers),
    Numa = try erlang:system_info(numa_nodes) catch _:_ -> 1 end,
    io:format("Self-Hosting Erlang Compiler Demo starting (schedulers=~p, numa_nodes=~p)~n",
              [Scheds, Numa]),

    SrcV1 =
        "-module(dyn_math).\n"
        "-export([ver/0, fib/1, sum/1]).\n"
        "ver() -> 1.\n"
        "fib(0) -> 0;\n"
        "fib(1) -> 1;\n"
        "fib(N) -> fib(N - 1) + fib(N - 2).\n"
        "sum(L) -> sum(L, 0).\n"
        "sum([], Acc) -> Acc;\n"
        "sum([H | T], Acc) -> sum(T, Acc + H).\n",

    io:format("Step 1: Compiling dyn_math v1 via OTP 28 erl_scan + erl_parse + compile:forms/2...~n", []),
    {ok, dyn_math, BinV1} = compile_source(SrcV1),
    SizeV1 = byte_size(BinV1),
    io:format("Step 1: Compiled dyn_math v1 BEAM binary (~p bytes)~n", [SizeV1]),

    ok = file:write_file("/tmp/xbeam_selfhost_dyn_math.beam", BinV1),
    {module, dyn_math} = code:load_binary(dyn_math, "dyn_math.beam", BinV1),
    V1 = dyn_math:ver(),
    Fib12 = dyn_math:fib(12),
    Sum5 = dyn_math:sum([1, 2, 3, 4, 5]),
    1 = V1,
    144 = Fib12,
    15 = Sum5,
    io:format("Step 2: Hot-loaded dyn_math v1 -> ver=~p, fib(12)=~p, sum([1..5])=~p~n",
              [V1, Fib12, Sum5]),

    SrcV2 =
        "-module(dyn_math).\n"
        "-export([ver/0, fib/1, mul/2]).\n"
        "ver() -> 2.\n"
        "fib(0) -> 0;\n"
        "fib(1) -> 1;\n"
        "fib(N) -> fib(N - 1) + fib(N - 2).\n"
        "mul(A, B) -> A * B.\n",

    io:format("Step 3: Compiling dyn_math v2 via OTP 28 compile:forms/2...~n", []),
    {ok, dyn_math, BinV2} = compile_source(SrcV2),
    SizeV2 = byte_size(BinV2),
    io:format("Step 3: Compiled dyn_math v2 BEAM binary (~p bytes)~n", [SizeV2]),

    {module, dyn_math} = code:load_binary(dyn_math, "dyn_math.beam", BinV2),
    V2 = dyn_math:ver(),
    Mul42 = dyn_math:mul(6, 7),
    2 = V2,
    42 = Mul42,
    io:format("Step 4: Live hot-reloaded dyn_math v2 -> ver=~p, mul(6,7)=~p~n",
              [V2, Mul42]),

    Result = {ok, selfhost_verified, V1, Fib12, Sum5, V2, Mul42, SizeV1, SizeV2},
    io:format("~p~n", [Result]),
    Result.

compile_source(Source) ->
    {ok, Tokens, _EndLine} = erl_scan:string(Source),
    TokenGroups = split_forms(Tokens, [], []),
    Forms = parse_all_forms(TokenGroups, []),
    compile:forms(Forms, [binary, return_errors]).

split_forms([], [], Acc) ->
    lists:reverse(Acc);
split_forms([], Cur, Acc) ->
    lists:reverse([lists:reverse(Cur) | Acc]);
split_forms([{dot, _} = Dot | Rest], Cur, Acc) ->
    FormToks = lists:reverse([Dot | Cur]),
    split_forms(Rest, [], [FormToks | Acc]);
split_forms([Tok | Rest], Cur, Acc) ->
    split_forms(Rest, [Tok | Cur], Acc).

parse_all_forms([], Acc) ->
    lists:reverse(Acc);
parse_all_forms([Toks | Rest], Acc) ->
    {ok, Form} = erl_parse:parse_form(Toks),
    parse_all_forms(Rest, [Form | Acc]).
