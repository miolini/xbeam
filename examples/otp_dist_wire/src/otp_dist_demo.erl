-module(otp_dist_demo).

-export([start/0]).

-define(COOKIE, "xbeam_wire_cookie").

start() ->
    try
        %% 1. Register xbeam node with EPMD on 127.0.0.1:4369
        {ok, EpmdSock, Creation} = otp_epmd:alive2(<<"xbeam_client">>, 9199),

        %% 2. Discover real stock Erlang/OTP 28 node's distribution port via EPMD
        {ok, StockPort} = wait_epmd_port(<<"stock_otp">>, 30),

        %% 3. Official OTP Distribution v6 handshake (send_name -> status -> challenge -> MD5 reply -> ack)
        {ok, Conn} = otp_dist_proto:connect("127.0.0.1", StockPort, <<"xbeam_client@localhost">>, Creation, ?COOKIE),

        %% 4. Live RPC over official PASS_THROUGH + REG_SEND to stock OTP 28 `rex`!
        {ok, Sum, Conn2} = otp_dist_proto:rpc_call(Conn, lists, sum, [[10, 20, 30]]),
        60 = Sum,

        otp_dist_proto:close(Conn2),
        gen_tcp:close(EpmdSock),

        io:format("~p~n", [{ok, otp_wire_verified, stock_otp, Sum}]),
        ok
    catch
        Class:Reason ->
            io:format("OTP_WIRE_ERR ~p:~p~n", [Class, Reason]),
            {error, Reason}
    end.

wait_epmd_port(_Name, 0) ->
    {error, epmd_not_found};
wait_epmd_port(Name, Tries) ->
    case otp_epmd:port_please2(Name) of
        {ok, Port} ->
            {ok, Port};
        _ ->
            receive after 100 -> ok end,
            wait_epmd_port(Name, Tries - 1)
    end.
