-module(ct).
-export([pal/1, pal/2, log/1, log/2, comment/1, comment/2, fail/1, fail/2, timetrap/1]).

pal(_Fmt) -> ok.
pal(_Fmt, _Args) -> ok.

log(_Fmt) -> ok.
log(_Fmt, _Args) -> ok.

comment(_Fmt) -> ok.
comment(_Fmt, _Args) -> ok.

fail(Reason) ->
    exit({ct_fail, Reason}).

fail(Fmt, Args) ->
    exit({ct_fail, Fmt, Args}).

timetrap(_T) -> ok.
