-module(otp_epmd).

-export([port_please2/1, alive2/2]).

-define(EPMD_HOST, "127.0.0.1").
-define(EPMD_PORT, 4369).

%% EPMD PORT_PLEASE2_REQ (122) -> PORT2_RESP (119)
port_please2(NameBin) when is_binary(NameBin) ->
    case gen_tcp:connect(?EPMD_HOST, ?EPMD_PORT, [binary, {active, false}]) of
        {ok, Sock} ->
            Len = 1 + byte_size(NameBin),
            Req = erlang:iolist_to_binary([u16(Len), 122, NameBin]),
            ok = gen_tcp:send(Sock, Req),
            Res = case recv_bytes(Sock, 2, <<>>, 200) of
                {ok, <<119, 0>>, Rest0} ->
                    case recv_bytes(Sock, 2, Rest0, 200) of
                        {ok, PortBytes, _} ->
                            [P1, P0] = erlang:binary_to_list(PortBytes),
                            {ok, (P1 bsl 8) bor P0};
                        Err ->
                            Err
                    end;
                {ok, <<119, Code>>, _} ->
                    {error, {epmd_status, Code}};
                Err ->
                    Err
            end,
            gen_tcp:close(Sock),
            Res;
        {error, Reason} ->
            {error, Reason}
    end.

%% EPMD ALIVE2_REQ (120) -> ALIVE2_RESP (121) / ALIVE2_X_RESP (118)
alive2(NameBin, ListenPort) when is_binary(NameBin), is_integer(ListenPort) ->
    case gen_tcp:connect(?EPMD_HOST, ?EPMD_PORT, [binary, {active, false}]) of
        {ok, Sock} ->
            %% NodeType=72 (hidden), Proto=0 (tcp/ip), High=6, Low=6, Extra=<<>>
            Body = erlang:iolist_to_binary([
                120,
                u16(ListenPort),
                72,
                0,
                u16(6),
                u16(6),
                u16(byte_size(NameBin)),
                NameBin,
                u16(0)
            ]),
            Req = erlang:iolist_to_binary([u16(byte_size(Body)), Body]),
            ok = gen_tcp:send(Sock, Req),
            case recv_bytes(Sock, 4, <<>>, 200) of
                {ok, Resp4, Rest} ->
                    case erlang:binary_to_list(Resp4) of
                        [121, 0, C1, C0] ->
                            {ok, Sock, (C1 bsl 8) bor C0};
                        [118, 0, C3, C2] ->
                            case recv_bytes(Sock, 2, Rest, 200) of
                                {ok, Tail2, _} ->
                                    [C1, C0] = erlang:binary_to_list(Tail2),
                                    Creation = (C3 bsl 24) bor (C2 bsl 16) bor (C1 bsl 8) bor C0,
                                    {ok, Sock, Creation};
                                Err ->
                                    gen_tcp:close(Sock),
                                    Err
                            end;
                        Other ->
                            gen_tcp:close(Sock),
                            {error, {alive2_failed, Other}}
                    end;
                Err ->
                    gen_tcp:close(Sock),
                    Err
            end;
        {error, Reason} ->
            {error, Reason}
    end.

recv_bytes(_Sock, N, Buf, _Tries) when byte_size(Buf) >= N ->
    {ok, binary:part(Buf, 0, N), binary:part(Buf, N, byte_size(Buf) - N)};
recv_bytes(_Sock, _N, _Buf, 0) ->
    {error, timeout};
recv_bytes(Sock, N, Buf, Tries) ->
    case gen_tcp:recv(Sock, 0, 0) of
        {ok, Chunk} ->
            recv_bytes(Sock, N, erlang:iolist_to_binary([Buf, Chunk]), Tries);
        {error, timeout} ->
            receive after 2 -> ok end,
            recv_bytes(Sock, N, Buf, Tries - 1);
        {error, Reason} ->
            {error, Reason}
    end.

u16(N) ->
    [(N bsr 8) band 255, N band 255].
