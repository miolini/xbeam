-module(xbeam_shell).

-export([start/0, eval_script/0, eval_lines/1, eval_line/2]).

%% Interactive Erlang shell using real OTP 28 erl_scan + erl_parse + erl_eval
start() ->
    io:format("xbeam Erlang/OTP 28 Shell (type expressions ending in '.', or 'q().' to quit)~n", []),
    repl_loop(erl_eval:new_bindings()).

repl_loop(Bindings) ->
    case io:get_line("xbeam> ") of
        eof ->
            ok;
        {error, _} ->
            ok;
        Line ->
            case trim_nl(Line) of
                "q()." ->
                    ok;
                "" ->
                    repl_loop(Bindings);
                ExprStr ->
                    case eval_line(ExprStr, Bindings) of
                        {ok, Val, Bindings2} ->
                            io:format("~p~n", [Val]),
                            repl_loop(Bindings2);
                        {error, Reason} ->
                            io:format("** error: ~p~n", [Reason]),
                            repl_loop(Bindings)
                    end
            end
    end.

%% Scripted multi-expression REPL + OTP application env verification
eval_script() ->
    try
        Lines = [
            "A = 21.",
            "B = A * 2.",
            "lists:sum(lists:seq(1, 5)).",
            "C = B + 8, C."
        ],
        {ok, [V1, V2, V3, V4], _FinalBindings} = eval_lines(Lines),
        21 = V1,
        42 = V2,
        15 = V3,
        50 = V4,

        ok = application:set_env(xbeam_repl, greeting, <<"hello_xbeam">>),
        {ok, Greeting} = application:get_env(xbeam_repl, greeting),
        <<"hello_xbeam">> = Greeting,

        io:format("~p~n", [{ok, repl_verified, V1, V2, V3, V4, Greeting}]),
        ok
    catch
        Class:Reason ->
            io:format("REPL_ERR ~p:~p~n", [Class, Reason]),
            {error, Reason}
    end.

eval_lines(Lines) ->
    eval_lines(Lines, erl_eval:new_bindings(), []).

eval_lines([], Bindings, Acc) ->
    {ok, lists:reverse(Acc), Bindings};
eval_lines([Line | Rest], Bindings, Acc) ->
    case eval_line(Line, Bindings) of
        {ok, Val, Bindings2} ->
            eval_lines(Rest, Bindings2, [Val | Acc]);
        {error, Reason} ->
            {error, Reason}
    end.

eval_line(Str, Bindings) ->
    case erl_scan:string(Str) of
        {ok, Tokens, _EndLine} ->
            case erl_parse:parse_exprs(Tokens) of
                {ok, Exprs} ->
                    {value, Val, Bindings2} = erl_eval:exprs(Exprs, Bindings),
                    {ok, Val, Bindings2};
                {error, Reason} ->
                    {error, {parse_error, Reason}}
            end;
        {error, Reason, _Line} ->
            {error, {scan_error, Reason}}
    end.

trim_nl([]) -> [];
trim_nl([$\n | R]) -> trim_nl(R);
trim_nl([$\r | R]) -> trim_nl(R);
trim_nl([C | R]) -> [C | trim_nl(R)].
