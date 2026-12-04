-module(t14_otp_boot).
-export([main/0]).

main() ->
    %% 1. erlang:unique_integer/0,1
    U1 = erlang:unique_integer(),
    U2 = erlang:unique_integer(),
    true = is_integer(U1) andalso is_integer(U2) andalso (U1 =/= U2),
    P1 = erlang:unique_integer([positive, monotonic]),
    P2 = erlang:unique_integer([positive, monotonic]),
    true = is_integer(P1) andalso is_integer(P2) andalso (P1 > 0) andalso (P2 > P1),

    %% 2. erlang:system_time/0,1 & erlang:time_offset/0,1
    ST0 = erlang:system_time(),
    STs = erlang:system_time(second),
    STms = erlang:system_time(millisecond),
    STus = erlang:system_time(microsecond),
    STns = erlang:system_time(nanosecond),
    true = is_integer(ST0) andalso is_integer(STs) andalso STs > 1700000000,
    true = is_integer(STms) andalso is_integer(STus) andalso is_integer(STns),
    TO0 = erlang:time_offset(),
    TOms = erlang:time_offset(millisecond),
    true = is_integer(TO0) andalso is_integer(TOms),

    %% 3. erlang:convert_time_unit/3
    1000 = erlang:convert_time_unit(1, second, millisecond),
    1000000 = erlang:convert_time_unit(1, second, microsecond),
    1000000000 = erlang:convert_time_unit(1, second, nanosecond),
    5 = erlang:convert_time_unit(5000, millisecond, second),
    500 = erlang:convert_time_unit(5, second, 100),

    %% 4. erlang:timestamp/0
    {Mega, Sec, Micro} = erlang:timestamp(),
    true = is_integer(Mega) andalso Mega >= 1700,
    true = is_integer(Sec) andalso Sec >= 0 andalso Sec < 1000000,
    true = is_integer(Micro) andalso Micro >= 0 andalso Micro < 1000000,

    %% 5. erlang:iolist_to_iovec/1
    Iov = erlang:iolist_to_iovec(["hello", <<" ">>, [119, 111, 114, 108, 100]]),
    <<"hello world">> = iolist_to_binary(Iov),

    %% 6. init:get_status/0, get_plain_arguments/0, get_argument/1
    {InitSt, started} = init:get_status(),
    true = (InitSt =:= started) orelse (InitSt =:= starting),
    true = is_list(init:get_plain_arguments()),
    error = init:get_argument(nonexistent_xbeam_flag_xyz),

    %% 7. code:root_dir/0, get_path/0, is_sticky/1, which/1
    RootDir = code:root_dir(),
    true = is_list(RootDir) andalso length(RootDir) > 0,
    true = is_list(code:get_path()),
    false = code:is_sticky(nonexistent_xbeam_mod_xyz),
    non_existing = code:which(nonexistent_xbeam_mod_xyz),

    %% 8. erts_internal:time_unit/0, is_process_executing_dirty/1, garbage_collect/1
    TU = erts_internal:time_unit(),
    true = is_integer(TU) andalso TU > 0,
    false = erts_internal:is_process_executing_dirty(self()),
    true = is_boolean(erts_internal:garbage_collect(major)),

    Res = {ok, unique_ok, time_ok, convert_ok, ts_ok, iovec_ok, init_ok, code_ok, erts_ok},
    io:format("~p~n", [Res]),
    Res.
