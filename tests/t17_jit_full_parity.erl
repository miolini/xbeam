-module(t17_jit_full_parity).
-export([main/0, dyn_add/2, dyn_tail/2]).

-record(point, {x = 0, y = 0, label = origin}).

main() ->
    %% 1. update_record (181) + badrecord (180)
    P0 = #point{x = 10, y = 20, label = p0},
    P1 = P0#point{x = 42, label = p1},
    42 = P1#point.x,
    20 = P1#point.y,
    p1 = P1#point.label,
    BadRec = try
        bad_record_update({not_a_point, 1, 2})
    catch
        error:{badrecord, point} -> badrecord_ok;
        error:{badrecord, _} -> badrecord_ok
    end,

    %% 2. build_stacktrace (160) + raw_raise (161)
    StRes = try
        try
            error(boom_inner)
        catch
            C:R:Stack ->
                true = is_list(Stack),
                erlang:raise(C, R, Stack)
        end
    catch
        error:boom_inner:Stack2 ->
            true = is_list(Stack2),
            reraise_ok
    end,

    %% 3. apply (112) + apply_last (113)
    Mod = ?MODULE,
    FunAdd = dyn_add,
    FunTail = dyn_tail,
    57 = Mod:FunAdd(25, 32),
    100 = call_tail_apply(Mod, FunTail, 40, 60),

    %% 4. gc_bif3 (152): binary_part/3, setelement/3
    <<"ell">> = binary_part(<<"hello">>, 1, 3),
    {a, 99, c} = setelement(2, {a, 2, c}, 99),

    %% 5. Binary construction (bs_create_bin 177) + matching (bs_start_match3/4, bs_match 182,
    %%    bs_get_tail 165, bs_get_position 167, bs_set_position 168)
    Bin = build_packet(16#CAFE, <<"xbeam">>, 7),
    {16#CAFE, <<"xbeam">>, 7, <<1, 2, 3>>} = parse_packet(<<Bin/binary, 1, 2, 3>>),
    nomatch = parse_packet(<<"short">>),

    %% 6. Process alias send inside JITted module
    Alias = alias(),
    Alias ! {via_alias, 123},
    123 = receive {via_alias, V} -> V after 1000 -> timeout end,
    true = unalias(Alias),

    %% 7. Export fun call inside JITted module
    ExtFun = fun ?MODULE:dyn_add/2,
    77 = ExtFun(33, 44),

    io:format("~p~n", [{ok, BadRec, StRes, 57, 100, 77}]).

bad_record_update(R) ->
    R#point{x = 1}.

dyn_add(A, B) ->
    A + B.

dyn_tail(A, B) ->
    A + B.

call_tail_apply(M, F, A, B) ->
    M:F(A, B).

build_packet(Tag, Payload, Flags) ->
    Len = byte_size(Payload),
    <<Tag:16/big, Len:8, Payload/binary, Flags:8>>.

parse_packet(<<Tag:16/big, Len:8, Payload:Len/binary, Flags:8, Rest/binary>>) ->
    {Tag, Payload, Flags, Rest};
parse_packet(_) ->
    nomatch.
