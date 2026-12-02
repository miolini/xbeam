-module(otp_ct_runner).
-export([run_suite/1, run_cases/2, run_all/0, run_one_proc/3]).

%% Entry point invoked by `make test-otp-suites`:
%%   build/host/xbeam --smp 4 --numa 2 -pa build/tests/otp_suites \
%%       -pa $OTP_STDLIB_EBIN -pa $OTP_KERNEL_EBIN -s otp_ct_runner run_all
%%
%% Runs 41 unmodified official Erlang/OTP 28 BEAM emulator testcases across
%% 10 suites from reference/otp/erts/emulator/test/*_SUITE.erl.
run_all() ->
    Suites = [
        {nested_SUITE, [
            case_in_case, case_in_after, catch_in_catch, bif_in_bif
        ]},
        {beam_literals_SUITE, [
            matching_smalls, matching_smalls_jt, matching_bigs,
            matching_more_bigs, matching_bigs_and_smalls, badmatch,
            put_list, fconv, increment
        ]},
        {tuple_SUITE, [
            build_and_match, t_size, t_tuple_size, t_element,
            tuple_with_case, tuple_in_guard, record_update, bad_tuple_match
        ]},
        {map_SUITE, [
            t_build_and_match_literals, t_update_literals,
            t_match_and_update_literals, t_update_assoc,
            t_guard_bifs, t_guard_sequence
        ]},
        {list_bif_SUITE, [
            hd_test, tl_test, t_length
        ]},
        {after_SUITE, [
            receive_var_zero, receive_zero, multi_timeout
        ]},
        {op_SUITE, [
            unsafe_fusing, is_in_range, range_cache
        ]},
        {guard_SUITE, [
            bad_arith, bad_tuple
        ]},
        {exception_SUITE, [
            badmatch, per
        ]},
        {fun_SUITE, [
            bad_arglist
        ]},
        {monitor_SUITE, [
            case_1, case_1a, case_2, case_2a, demon_1, demon_2
        ]},
        {bs_match_int_SUITE, [
            mml, unit, signed_integer
        ]}
    ],
    {P, F} = run_suites(Suites, 0, 0),
    io:format("OTP_SUITES_SUMMARY suites=12 pass=~p fail=~p~n", [P, F]),
    {ok, P, F}.

run_suite(Mod) ->
    Cases = expand_cases(Mod, Mod:all()),
    run_cases(Mod, Cases).

expand_cases(_Mod, []) -> [];
expand_cases(Mod, [{group, G} | Rest]) ->
    Groups = Mod:groups(),
    GroupCases = case lists:keyfind(G, 1, Groups) of
        {G, _Opts, Cs} -> expand_cases(Mod, Cs);
        false -> []
    end,
    GroupCases ++ expand_cases(Mod, Rest);
expand_cases(Mod, [Case | Rest]) when is_atom(Case) ->
    [Case | expand_cases(Mod, Rest)].

run_suites([], P, F) -> {P, F};
run_suites([{Mod, Cases} | Rest], P0, F0) ->
    {P1, F1} = run_cases_acc(Mod, Cases, P0, F0),
    run_suites(Rest, P1, F1).

run_cases(Mod, Cases) ->
    {P, F} = run_cases_acc(Mod, Cases, 0, 0),
    io:format("SUITE ~p pass=~p fail=~p~n", [Mod, P, F]),
    {P, F}.

run_cases_acc(_Mod, [], P, F) -> {P, F};
run_cases_acc(Mod, [Case | Rest], P, F) ->
    Self = self(),
    {Pid, Ref} = spawn_monitor(?MODULE, run_one_proc, [Self, Mod, Case]),
    Res = receive
        {case_ok, Pid} ->
            demonitor(Ref, [flush]),
            ok;
        {case_fail, Pid, Class, Reason} ->
            demonitor(Ref, [flush]),
            {fail, Class, Reason};
        {'DOWN', Ref, process, Pid, normal} ->
            receive
                {case_ok, Pid} -> ok;
                {case_fail, Pid, Class, Reason} -> {fail, Class, Reason}
            after 100 ->
                {fail, exit, normal}
            end;
        {'DOWN', Ref, process, Pid, Reason} ->
            {fail, exit, Reason}
    after 5000 ->
        demonitor(Ref, [flush]),
        exit(Pid, kill),
        {fail, timeout, 5000}
    end,
    case Res of
        ok ->
            io:format("PASS ~p:~p~n", [Mod, Case]),
            run_cases_acc(Mod, Rest, P + 1, F);
        {fail, C, R} ->
            io:format("FAIL ~p:~p -> {~p,~p}~n", [Mod, Case, C, R]),
            run_cases_acc(Mod, Rest, P, F + 1)
    end.

run_one_proc(Parent, Mod, Case) ->
    try
        _ = Mod:Case([]),
        Parent ! {case_ok, self()}
    catch
        Class:Reason ->
            Parent ! {case_fail, self(), Class, Reason}
    end.
