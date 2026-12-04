-module(otp_ct_runner).
-export([run_suite/1, run_cases/2, run_all/0,
         run_batch1/0, run_batch2/0, run_batch3/0, run_batch4/0,
         run_batch5/0, run_batch6/0, run_batch7/0,
         run_one_proc/3]).

%% Entry points invoked by `make test-otp-suites`:
%%   run_batch1/0 + run_batch2/0 across 50 unmodified official Erlang/OTP 28
%%   BEAM emulator suites from reference/otp/erts/emulator/test/*_SUITE.erl.
batch1_suites() ->
    [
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
            t_element, t_setelement, t_make_upper_boundry_tuple_2,
            t_append_element, t_append_element_upper_boundry,
            t_insert_element, t_delete_element, tuple_with_case,
            tuple_in_guard, record_update, bad_tuple_match
        ]},
        {map_SUITE, [
            t_build_and_match_literals, t_build_and_match_literals_large,
            t_update_literals, t_update_literals_large,
            t_match_and_update_literals, t_match_and_update_literals_large,
            t_update_map_expressions, t_update_assoc, t_update_assoc_large,
            t_guard_bifs, t_guard_sequence, t_guard_sequence_large,
            t_guard_update, t_guard_update_large, t_guard_receive,
            t_guard_receive_large, t_list_comprehension, t_map_equal,
            t_bif_map_get, t_bif_map_new, t_bif_map_take_large,
            t_bif_map_to_list, t_has_map_fields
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
            bad_fun_call, bad_arglist, md5, t_is_function2
        ]},
        {monitor_SUITE, [
            case_1, case_1a, case_2, case_2a, demon_1, demon_2, large_exit,
            named_down, unexpected_alias_at_demonitor_gh5310
        ]},
        {bs_match_int_SUITE, [
            mml, unit, signed_integer
        ]},
        {bs_match_misc_SUITE, [
            bound_var, bound_tail, kenneth, encode_binary, happi, wiger,
            writable_binary_matched, otp_7198, unordered_bindings
        ]},
        {binary_SUITE, [
            bad_split, t_iolist_size_huge_list,
            t_iolist_size_huge_bad_arg_list, t_iolist_size_shallow_trapping,
            t_iolist_size_shallow_short_lists, t_iolist_size_shallow_tiny_lists,
            t_iolist_size_deep_trapping, t_iolist_size_deep_short_lists,
            t_iolist_size_deep_tiny_lists, bad_size, big_binary_to_term,
            sub_bin_copy, unsorted_map_in_map, otp_5484, otp_5933, otp_6817
        ]},
        {big_SUITE, [
            t_div, bxor_2pow, band_2pow, powmod, otp_6692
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
        ]}
    ].

batch2_suites() ->
    [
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
    ].

batch3_suites() ->
    [
        {beam_SUITE, [
            apply_last_bif, big_lists, fconv, swap_temp_apply,
            put_list_dealloc
        ]},
        {distribution_SUITE, [
            local_send_small, local_send_big, local_send_legal,
            trap_bif_3, hopeful_export_fun_bug
        ]},
        {evil_SUITE, [
            heap_frag, encode_decode_ext, decode_integer_ext,
            decode_small_big_ext, decode_large_big_ext_neg, decode_too_small
        ]},
        {statistics_SUITE, [
            wall_clock_zero_diff, runtime_zero_diff, runtime_diff, badarg
        ]},
        {system_info_SUITE, [
            system_version, procs_bug
        ]},
        {receive_SUITE, [
            receive_in_between, receive_opt_exception, receive_opt_recursion
        ]},
        {a_SUITE, [
            leaked_processes, used_thread_specific_events
        ]},
        {bs_construct_SUITE, [
            many_segments
        ]},
        {efile_SUITE, [
            proc_zero_sized_files
        ]}
    ].

batch4_suites() ->
    [
        {iovec_SUITE, [
            integer_lists, binary_lists, empty_lists, empty_binary_lists,
            mixed_lists, sub_binary_lists, illegal_lists, improper_lists,
            cons_bomb, iolist_to_iovec_idempotence,
            iolist_to_iovec_correctness, unaligned_sub_binaries,
            direct_binary_arg
        ]},
        {lttng_SUITE, [
            t_lttng_list
        ]},
        {nif_SUITE, [
            consume_timeslice
        ]},
        {prim_eval_SUITE, [
            'ERL-365'
        ]},
        {trace_session_SUITE, [
            end_of_list
        ]},
        {crypto_SUITE, [
            error
        ]}
    ].

batch5_suites() ->
    [
        {andor_SUITE, [
            t_case, t_and_or, overlap, combined, slow_compilation
        ]},
        {beam_block_SUITE, [
            get_map_elements, otp_7345, move_opt_across_gc_bif, erl_202,
            repro, second_block_pass, coverage
        ]},
        {beam_except_SUITE, [
            multiple_allocs, binary_construction_allocation, unfold_literals
        ]},
        {beam_jump_SUITE, [
            undefined_label, ambiguous_catch_try_state,
            unsafe_move_elimination, coverage, call_sharing
        ]},
        {beam_reorder_SUITE, [
            alloc, confused_beam_validator
        ]},
        {beam_type_SUITE, [
            numbers, booleans, setelement, cons, tuple, record_float,
            float_compare, arity_checks, elixir_binaries, find_best,
            test_size, list_append, lists_mapfold, bad_binary_unit,
            none_argument, success_type_oscillation, container_subtraction,
            is_list_opt, connected_tuple_elements, switch_fail_inference,
            failures, min_max_mixed_types, not_equal, infer_relops,
            binary_unit, premature_concretization, will_succeed,
            float_confusion
        ]},
        {beam_utils_SUITE, [
            apply_fun, apply_mf, bs_save, is_not_killed, is_not_used_at,
            select, y_catch, otp_8949_b, liveopt, coverage, y_registers,
            user_predef, scan_f, read_size_file_version, not_used,
            is_used_fr, unsafe_is_function
        ]},
        {core_alias_SUITE, [
            coverage
        ]},
        {core_fold_SUITE, [
            t_element, t_length, t_apply, bifs, guard_try_catch,
            unused_multiple_values, multiple_aliases,
            redundant_boolean_clauses, mixed_matching_clauses, no_no_file,
            configuration, supplies, redundant_stack_frame,
            export_from_case, empty_values, cover_letrec_effect,
            receive_effect, map_effect
        ]},
        {match_SUITE, [
            pmatch, mixed, aliases, non_matching_aliases, match_in_call,
            untuplify, shortcut_boolean, letify_guard, selectify,
            deselectify, underscore, match_map, map_vars_used, coverage,
            grab_bag, literal_binary, unary_op, eq_types,
            match_after_return, match_right_tuple, tuple_size_in_try,
            match_boolean_list, heisen_variables, mutable_variables
        ]},
        {maybe_SUITE, [
            nested
        ]},
        {misc_SUITE, [
            tobias, empty_string, confused_literals
        ]},
        {trycatch_SUITE, [
            try_of, catch_oops, nested_horrid, bool, andalso_orelse,
            get_in_try, handle_info, catch_in_catch,
            no_return_in_try_block, throw_opt_crash, throw_opt_funs
        ]}
    ].

batch6_suites() ->
    [
        {apply_SUITE, [
            mfa, fun_apply, involved
        ]},
        {beam_validator_SUITE, [
            stupid_but_valid, failing_gc_guard_bif, val_dsetel,
            aliased_types, type_conflict, infer_on_eq, infer_dead_value,
            infer_on_ne, missing_return_type, will_succeed,
            parent_container, container_performance, infer_relops,
            not_equal_inference, inert_update_type
        ]},
        {bs_match_SUITE, [
            verify_highest_opcode, null_fields, wiger, shared_sub_bins,
            dec_subidentifiers, skip_optional_tag, wfbm, degenerated_match,
            multiple_uses, zero_label, followed_by_catch,
            matching_and_andalso, otp_7188, otp_7233, otp_7240, otp_7498,
            zero_width, haystack, cover_beam_bool, no_partition,
            binary_in_map, match_string_opt, select_on_integer,
            map_and_binary, unsafe_branch_caching, constant_propagation,
            get_payload, escape, num_slots_different, beam_bsm, guard,
            non_opt_eq, expression_before_match, erl_689, restore_on_call,
            big_positions, matching_meets_apply, bs_start_match2_defs
        ]},
        {compilation_SUITE, [
            beam_compiler_7, redundant_case, otp_8949_a, split_cases
        ]},
        {mc_SUITE, [
            duplicate_keys, shadow
        ]},
        {overridden_bif_SUITE, [
            overridden_bif
        ]},
        {record_SUITE, [
            errors, record_test_2, guard_opt, eval_once, foobar,
            missing_test_heap, nested_access, coverage, grab_bag,
            slow_compilation, record_updates, duplicate_update_record
        ]}
    ].

%% Batch 7 runs against build/tests/otp_compiler_suites (lib/compiler/test
%% suites whose names also exist in erts/emulator/test).
batch7_suites() ->
    [
        {bif_SUITE, [
            beam_validator, unsafe_get_list, cover_safe_and_pure_bifs,
            cover_trim, head_tail, min_max
        ]},
        {bs_bincomp_SUITE, [
            verify_highest_opcode, zero_pattern
        ]},
        {bs_bit_binaries_SUITE, [
            horrid_match, test_bit_size, send_and_receive,
            send_and_receive_alot
        ]},
        {bs_utf_SUITE, [
            verify_highest_opcode, unused_utf_char
        ]},
        {float_SUITE, [
            subtract_number_type, float_followed_by_guard
        ]},
        {map_SUITE, [
            t_build_and_match_literals, t_build_and_match_literals_large,
            t_update_literals, t_update_literals_large,
            t_match_and_update_literals, t_match_and_update_literals_large,
            t_update_map_expressions, t_update_assoc, t_update_assoc_large,
            t_guard_sequence, t_guard_sequence_large, t_guard_update,
            t_guard_update_large, t_guard_receive, t_list_comprehension,
            t_map_get, t_is_map, t_build_and_match_variables,
            t_update_assoc_variables, t_nested_pattern_expressions,
            t_guard_update_variables, t_guard_sequence_variables,
            t_guard_sequence_mixed, t_warn_useless_build,
            t_build_and_match_over_alloc, t_build_and_match_empty_val,
            t_build_and_match_val, t_build_and_match_nil,
            t_build_and_match_structure, t_update_values,
            t_expand_map_update, t_export, t_register_corruption,
            t_bad_update, t_reused_key_variable, t_mixed_clause,
            cover_beam_trim, t_duplicate_keys, t_key_expressions
        ]},
        {receive_SUITE, [
            recv, otp_7980, export, recv_in_try, double_recv,
            receive_var_zero, match_built_terms, elusive_common_exit,
            return_before_receive, trapping, after_expression, in_after,
            type_optimized_markers, bs_get_tail
        ]}
    ].

run_batch1() ->
    Suites = batch1_suites(),
    {P, F} = run_suites(Suites, 0, 0),
    io:format("OTP_BATCH_SUMMARY batch=1 suites=~p pass=~p fail=~p~n", [length(Suites), P, F]),
    {ok, P, F}.

run_batch2() ->
    Suites = batch2_suites(),
    {P, F} = run_suites(Suites, 0, 0),
    io:format("OTP_BATCH_SUMMARY batch=2 suites=~p pass=~p fail=~p~n", [length(Suites), P, F]),
    {ok, P, F}.

run_batch3() ->
    Suites = batch3_suites(),
    {P, F} = run_suites(Suites, 0, 0),
    io:format("OTP_BATCH_SUMMARY batch=3 suites=~p pass=~p fail=~p~n", [length(Suites), P, F]),
    {ok, P, F}.

run_batch4() ->
    Suites = batch4_suites(),
    {P, F} = run_suites(Suites, 0, 0),
    io:format("OTP_BATCH_SUMMARY batch=4 suites=~p pass=~p fail=~p~n", [length(Suites), P, F]),
    {ok, P, F}.

run_batch5() ->
    Suites = batch5_suites(),
    {P, F} = run_suites(Suites, 0, 0),
    io:format("OTP_BATCH_SUMMARY batch=5 suites=~p pass=~p fail=~p~n", [length(Suites), P, F]),
    {ok, P, F}.

run_batch6() ->
    Suites = batch6_suites(),
    {P, F} = run_suites(Suites, 0, 0),
    io:format("OTP_BATCH_SUMMARY batch=6 suites=~p pass=~p fail=~p~n", [length(Suites), P, F]),
    {ok, P, F}.

run_batch7() ->
    Suites = batch7_suites(),
    {P, F} = run_suites(Suites, 0, 0),
    io:format("OTP_BATCH_SUMMARY batch=7 suites=~p pass=~p fail=~p~n", [length(Suites), P, F]),
    {ok, P, F}.

run_all() ->
    Suites = batch1_suites() ++ batch2_suites() ++ batch3_suites() ++ batch4_suites() ++ batch5_suites() ++ batch6_suites(),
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
        _ = Mod:Case([{priv_dir, "/tmp/"}, {test_group, default}]),
        Parent ! {case_ok, self()}
    catch
        Class:Reason ->
            Parent ! {case_fail, self(), Class, Reason}
    end.
