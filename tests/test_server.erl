-module(test_server).
-export([fail/0, fail/1, comment/1, timetrap/1, timetrap_cancel/1,
         lookup_config/2, do_times/2, do_times/3, minutes/1, seconds/1, sleep/1]).

fail() ->
    exit(test_server_fail).

fail(Reason) ->
    exit({test_server_fail, Reason}).

comment(_Str) -> ok.

timetrap(_T) -> make_ref().
timetrap_cancel(_Ref) -> ok.

lookup_config(Key, Config) ->
    case lists:keyfind(Key, 1, Config) of
        {Key, Val} -> Val;
        false -> undefined
    end.

do_times(0, _Fun) -> ok;
do_times(N, Fun) when N > 0 ->
    Fun(),
    do_times(N - 1, Fun).

do_times(0, _M, _F) -> ok;
do_times(N, M, F) when N > 0 ->
    M:F(),
    do_times(N - 1, M, F).

minutes(N) -> N * 60000.
seconds(N) -> N * 1000.
sleep(Ms) when is_integer(Ms), Ms >= 0 ->
    receive after Ms -> ok end;
sleep(_) -> ok.
