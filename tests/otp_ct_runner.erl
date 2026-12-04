-module(otp_ct_runner).
-export([run_suite/1, run_cases/2, run_all/0, run_one_proc/3]).

%% Entry point invoked by `make test-otp-suites`:
%%   build/host/xbeam --smp 4 --numa 2 -pa build/tests/otp_suites \
%%       -pa $OTP_STDLIB_EBIN -pa $OTP_KERNEL_EBIN -s otp_ct_runner run_all
%%
%% Runs 133 unmodified official Erlang/OTP 28 BEAM emulator testcases across
%% 31 suites from reference/otp/erts/emulator/test/*_SUITE.erl.
run_all() ->
    Suites = [
        {nested_SUITE, [
            case_in_case, case_in_after, catch_in_catch, bif_in_bif
        ]},
        {beam_literals_SUITE, [
            matching_smalls, matching_smalls_jt, matching_bigs,
            matching_more_bigs, matching_bigs_and_smalls, badmatch,
            case_clause, receiving, put_list, fconv, increment
        ]},
        {tuple_SUITE, [
            build_and_match, t_size, t_tuple_size,
            t_list_to_upper_boundry_tuple, t_tuple_to_list,
            t_element, t_setelement, tuple_with_case,
            tuple_in_guard, record_update, bad_tuple_match
        ]},
        {map_SUITE, [
            t_build_and_match_literals, t_build_and_match_literals_large,
            t_update_literals, t_update_literals_large,
            t_match_and_update_literals, t_match_and_update_literals_large,
            t_update_map_expressions, t_update_assoc, t_update_assoc_large,
            t_guard_bifs, t_guard_sequence, t_guard_sequence_large,
            t_guard_update, t_guard_update_large, t_guard_receive,
            t_list_comprehension, t_map_equal, t_bif_map_get,
            t_bif_map_new, t_bif_map_take_large, t_bif_map_to_list,
            t_has_map_fields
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
            bad_fun_call, bad_arglist, t_is_function2
        ]},
        {monitor_SUITE, [
            case_1, case_1a, case_2, case_2a, demon_1, demon_2, large_exit
        ]},
        {bs_match_int_SUITE, [
            mml, unit, signed_integer
        ]},
        {bs_match_misc_SUITE, [
            bound_var, bound_tail, kenneth, encode_binary, happi, wiger,
            writable_binary_matched, otp_7198, unordered_bindings
        ]},
        {binary_SUITE, [
            t_iolist_size_huge_list, t_iolist_size_huge_bad_arg_list,
            t_iolist_size_shallow_trapping, t_iolist_size_shallow_short_lists,
            t_iolist_size_shallow_tiny_lists
        ]},
        {big_SUITE, [
            t_div, bxor_2pow, band_2pow, powmod
        ]},
        {float_SUITE, [
            denormalized, match, write, t_mul_add_ops
        ]},
        {bs_match_bin_SUITE, [
            bs_match_string_edge_case, empty_binary, known_position
        ]},
        {bs_bit_binaries_SUITE, [
            horrid_match, test_bit_size, send_and_receive, send_and_receive_alot
        ]},
        {num_bif_SUITE, [
            t_abs, t_string_to_float_risky
        ]},
        {bs_match_tail_SUITE, [
            zero_tail, huge_tail
        ]},
        {bs_utf_SUITE, [
            utf16_roundtrip, utf32_roundtrip
        ]},
        {small_SUITE, [
            range_optimization, confused_squaring
        ]},
        {gc_SUITE, [
            trapping_bif_live_hf_end
        ]},
        {atomics_SUITE, [
            signed, unsigned
        ]},
        {bs_bincomp_SUITE, [
            byte_aligned, extended_byte_aligned, mixed
        ]},
        {hash_SUITE, [
            test_phash2_4GB_plus_bin, test_iovblockhash
        ]},
        {timer_bif_SUITE, [
            cancel_timer_1, start_timer_big, send_after_big
        ]},
        {persistent_term_SUITE, [
            whole_message, non_message_signal, gc_binary_orig
        ]},
        {process_SUITE, [
            garbage_collect, process_info_lock_reschedule2,
            processes_large_tab, processes_default_tab, processes_this_tab
        ]},
        {time_SUITE, [
            univ_to_local, local_to_univ
        ]},
        {signal_SUITE, [
            monitor_order
        ]}
    ],
    {P, F} = run_suites(Suites, 0, 0),
    io:format("OTP_SUITES_SUMMARY suites=~p pass=~p fail=~p~n", [length(Suites), P, F]),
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
    after 15000 ->
        demonitor(Ref, [flush]),
        exit(Pid, kill),
        {fail, timeout, 15000}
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
