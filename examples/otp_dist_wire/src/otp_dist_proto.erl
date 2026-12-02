-module(otp_dist_proto).

-export([connect/5, rpc_call/4, close/1]).

%% Official Erlang/OTP 28 Distribution v6 flags (hidden node, PASS_THROUGH mode - no atom cache)
-define(OTP28_DFLAGS,
    (16#04 bor          %% DFLAG_EXTENDED_REFERENCES
     16#10 bor          %% DFLAG_FUN_TAGS
     16#80 bor          %% DFLAG_NEW_FUN_TAGS
     16#100 bor         %% DFLAG_EXTENDED_PIDS_PORTS
     16#200 bor         %% DFLAG_EXPORT_PTR_TAG
     16#400 bor         %% DFLAG_BIT_BINARIES
     16#800 bor         %% DFLAG_NEW_FLOATS
     16#4000 bor        %% DFLAG_SMALL_ATOM_TAGS
     16#10000 bor       %% DFLAG_UTF8_ATOMS
     16#20000 bor       %% DFLAG_MAP_TAG
     16#40000 bor       %% DFLAG_BIG_CREATION
     16#01000000 bor    %% DFLAG_HANDSHAKE_23
     16#02000000 bor    %% DFLAG_UNLINK_ID
     16#04000000 bor    %% DFLAG_MANDATORY_25_DIGEST
     (16#04 bsl 32))    %% DFLAG_V4_NC
).

%% ---------------------------------------------------------------------------
%% Official OTP Distribution v6 TCP Handshake
%% ---------------------------------------------------------------------------

connect(Host, Port, OurNodeBin, Creation, CookieStr) ->
    case gen_tcp:connect(Host, Port, [binary, {active, false}]) of
        {ok, Sock} ->
            %% 1. send_name ('N' + Flags:64 + Creation:32 + NameLen:16 + Name)
            SendName = erlang:iolist_to_binary([
                $N,
                u64(?OTP28_DFLAGS),
                u32(Creation),
                u16(byte_size(OurNodeBin)),
                OurNodeBin
            ]),
            ok = send_pkt2(Sock, SendName),

            %% 2. recv send_status ('s' + "ok" / "ok_simultaneous")
            case recv_pkt2(Sock, <<>>, 500) of
                {ok, StatusPay, Buf1} ->
                    case parse_status(StatusPay) of
                        ok ->
                            %% 3. recv send_challenge ('N' + Flags:64 + Challenge:32 + Creation:32 + NameLen:16 + Name)
                            case recv_pkt2(Sock, Buf1, 500) of
                                {ok, ChalPay, Buf2} ->
                                    {ok, PeerChallenge, PeerName} = parse_challenge(ChalPay),
                                    %% 4. send_challenge_reply ('r' + OurChallenge:32 + MD5(Cookie ++ ChallengeStr))
                                    OurChallenge = 123456789,
                                    Digest = md5_digest(CookieStr, PeerChallenge),
                                    Reply = erlang:iolist_to_binary([$r, u32(OurChallenge), Digest]),
                                    ok = send_pkt2(Sock, Reply),
                                    %% 5. recv send_challenge_ack ('a' + PeerDigest:16)
                                    case recv_pkt2(Sock, Buf2, 500) of
                                        {ok, AckPay, Buf3} ->
                                            ExpectedAck = md5_digest(CookieStr, OurChallenge),
                                            case verify_ack(AckPay, ExpectedAck) of
                                                ok ->
                                                    {ok, #{
                                                        socket => Sock,
                                                        buf => Buf3,
                                                        our_node => OurNodeBin,
                                                        peer_node => PeerName,
                                                        creation => Creation
                                                    }};
                                                Err ->
                                                    gen_tcp:close(Sock),
                                                    Err
                                            end;
                                        Err ->
                                            gen_tcp:close(Sock),
                                            Err
                                    end;
                                Err ->
                                    gen_tcp:close(Sock),
                                    Err
                            end;
                        Err ->
                            gen_tcp:close(Sock),
                            Err
                    end;
                Err ->
                    gen_tcp:close(Sock),
                    Err
            end;
        {error, Reason} ->
            {error, Reason}
    end.

close(#{socket := Sock}) ->
    gen_tcp:close(Sock).

%% ---------------------------------------------------------------------------
%% Live RPC over PASS_THROUGH (112) + REG_SEND (6) to stock OTP `rex`
%% ---------------------------------------------------------------------------

rpc_call(#{socket := Sock, buf := Buf0, our_node := OurNodeBin, creation := Creation} = Conn, Mod, Fun, Args) ->
    PidEtf = encode_new_pid(OurNodeBin, 1, 0, Creation),
    RefEtf = encode_newer_ref(OurNodeBin, Creation, 1, 2, 3),

    %% Control = {6 (REG_SEND), FromPid, '', rex}
    ControlEtf = erlang:iolist_to_binary([
        131,
        104, 4,
        97, 6,
        PidEtf,
        encode_atom(<<>>),
        encode_atom(<<"rex">>)
    ]),

    %% Msg = {'$gen_call', {FromPid, Ref}, {call, Mod, Fun, Args, user}}
    CallTupleBin = strip_etf_version(erlang:term_to_binary({call, Mod, Fun, Args, user})),
    MsgEtf = erlang:iolist_to_binary([
        131,
        104, 3,
        encode_atom(<<"$gen_call">>),
        104, 2, PidEtf, RefEtf,
        CallTupleBin
    ]),

    FrameBody = erlang:iolist_to_binary([112, ControlEtf, MsgEtf]),
    ok = send_pkt4(Sock, FrameBody),
    recv_rpc_reply(Sock, Buf0, Conn).

recv_rpc_reply(Sock, Buf0, Conn) ->
    case recv_pkt4(Sock, Buf0, 1000) of
        {ok, <<>>, Buf1} ->
            %% Tick (0-length keepalive)
            recv_rpc_reply(Sock, Buf1, Conn);
        {ok, Payload, Buf1} ->
            [Tag] = erlang:binary_to_list(binary:part(Payload, 0, 1)),
            case Tag of
                112 ->
                    %% PASS_THROUGH: 112, ControlETF (starts with 131), MsgETF (starts with 131)
                    After112 = binary:part(Payload, 1, byte_size(Payload) - 1),
                    {ok, _CtrlEnd, MsgEtf} = skip_etf_with_version(After112),
                    %% MsgEtf is {Ref, Result} -> 131, 104, 2, <RefTerm>, <ResultTerm>
                    Result = decode_reply_tuple_val(MsgEtf),
                    {ok, Result, Conn#{buf => Buf1}};
                _ ->
                    recv_rpc_reply(Sock, Buf1, Conn)
            end;
        Err ->
            Err
    end.

%% ---------------------------------------------------------------------------
%% ETF Builders & Minimal Skipper for NEW_PID_EXT (88) / NEWER_REFERENCE_EXT (90)
%% ---------------------------------------------------------------------------

encode_atom(Bin) ->
    %% SMALL_ATOM_UTF8_EXT (119)
    [119, byte_size(Bin) band 255, Bin].

encode_new_pid(NodeBin, Id, Serial, Creation) ->
    %% NEW_PID_EXT (88): NodeAtom, Id:32, Serial:32, Creation:32
    [88, encode_atom(NodeBin), u32(Id), u32(Serial), u32(Creation)].

encode_newer_ref(NodeBin, Creation, Id0, Id1, Id2) ->
    %% NEWER_REFERENCE_EXT (90): Len=3:16, NodeAtom, Creation:32, Id0:32, Id1:32, Id2:32
    [90, u16(3), encode_atom(NodeBin), u32(Creation), u32(Id0), u32(Id1), u32(Id2)].

strip_etf_version(Bin) ->
    binary:part(Bin, 1, byte_size(Bin) - 1).

decode_reply_tuple_val(MsgEtf) ->
    %% MsgEtf starts with <<131, 104, 2, Ref..., Val...>>
    AfterHdr = binary:part(MsgEtf, 3, byte_size(MsgEtf) - 3),
    ValRaw = skip_etf_term(AfterHdr),
    erlang:binary_to_term(erlang:iolist_to_binary([131, ValRaw])).

skip_etf_with_version(Bin) ->
    %% Expects leading 131
    Body = binary:part(Bin, 1, byte_size(Bin) - 1),
    Rest = skip_etf_term(Body),
    {ok, byte_size(Bin) - byte_size(Rest), Rest}.

skip_etf_term(Bin) ->
    [Tag] = erlang:binary_to_list(binary:part(Bin, 0, 1)),
    Rest = binary:part(Bin, 1, byte_size(Bin) - 1),
    skip_tag(Tag, Rest).

skip_tag(97, Bin) ->
    %% SMALL_INTEGER_EXT: 1 byte
    drop(Bin, 1);
skip_tag(98, Bin) ->
    %% INTEGER_EXT: 4 bytes
    drop(Bin, 4);
skip_tag(106, Bin) ->
    %% NIL_EXT
    Bin;
skip_tag(100, Bin) ->
    %% ATOM_EXT: Len:16 + bytes
    {Len, R} = read_u16(Bin),
    drop(R, Len);
skip_tag(118, Bin) ->
    %% ATOM_UTF8_EXT: Len:16 + bytes
    {Len, R} = read_u16(Bin),
    drop(R, Len);
skip_tag(119, Bin) ->
    %% SMALL_ATOM_UTF8_EXT: Len:8 + bytes
    {Len, R} = read_u8(Bin),
    drop(R, Len);
skip_tag(115, Bin) ->
    %% SMALL_ATOM_EXT: Len:8 + bytes
    {Len, R} = read_u8(Bin),
    drop(R, Len);
skip_tag(104, Bin) ->
    %% SMALL_TUPLE_EXT: Arity:8 + Arity terms
    {Arity, R} = read_u8(Bin),
    skip_n_terms(Arity, R);
skip_tag(105, Bin) ->
    %% LARGE_TUPLE_EXT: Arity:32 + Arity terms
    {Arity, R} = read_u32(Bin),
    skip_n_terms(Arity, R);
skip_tag(88, Bin) ->
    %% NEW_PID_EXT: NodeAtom + Id:32 + Serial:32 + Creation:32
    R1 = skip_etf_term(Bin),
    drop(R1, 12);
skip_tag(103, Bin) ->
    %% PID_EXT: NodeAtom + Id:32 + Serial:32 + Creation:8
    R1 = skip_etf_term(Bin),
    drop(R1, 9);
skip_tag(90, Bin) ->
    %% NEWER_REFERENCE_EXT: Len:16 + NodeAtom + Creation:32 + Len*4 bytes
    {Len, R1} = read_u16(Bin),
    R2 = skip_etf_term(R1),
    drop(R2, 4 + Len * 4);
skip_tag(114, Bin) ->
    %% NEW_REFERENCE_EXT: Len:16 + NodeAtom + Creation:8 + Len*4 bytes
    {Len, R1} = read_u16(Bin),
    R2 = skip_etf_term(R1),
    drop(R2, 1 + Len * 4);
skip_tag(109, Bin) ->
    %% BINARY_EXT: Len:32 + bytes
    {Len, R} = read_u32(Bin),
    drop(R, Len);
skip_tag(107, Bin) ->
    %% STRING_EXT: Len:16 + bytes
    {Len, R} = read_u16(Bin),
    drop(R, Len);
skip_tag(108, Bin) ->
    %% LIST_EXT: Len:32 + Len terms + tail term
    {Len, R} = read_u32(Bin),
    skip_n_terms(Len + 1, R);
skip_tag(_Other, Bin) ->
    Bin.

skip_n_terms(0, Bin) ->
    Bin;
skip_n_terms(N, Bin) ->
    skip_n_terms(N - 1, skip_etf_term(Bin)).

%% ---------------------------------------------------------------------------
%% Handshake Parsing & Framing Helpers
%% ---------------------------------------------------------------------------

parse_status(Pay) when byte_size(Pay) >= 3 ->
    Bytes = erlang:binary_to_list(binary:part(Pay, 0, 3)),
    case Bytes of
        [$s, $o, $k] -> ok;
        _ -> {error, {bad_status, Pay}}
    end;
parse_status(Pay) ->
    {error, {bad_status, Pay}}.

parse_challenge(Pay) ->
    %% 'N':8, Flags:64, Challenge:32, Creation:32, NameLen:16, PeerName
    R1 = drop(Pay, 1 + 8),
    {Challenge, R2} = read_u32(R1),
    R3 = drop(R2, 4),
    {NameLen, R4} = read_u16(R3),
    PeerName = binary:part(R4, 0, NameLen),
    {ok, Challenge, PeerName}.

verify_ack(Pay, ExpectedDigest) when byte_size(Pay) >= 17 ->
    [Tag] = erlang:binary_to_list(binary:part(Pay, 0, 1)),
    Digest = binary:part(Pay, 1, 16),
    case Tag =:= $a andalso Digest =:= ExpectedDigest of
        true -> ok;
        false -> {error, bad_ack}
    end;
verify_ack(_, _) ->
    {error, bad_ack}.

md5_digest(CookieStr, Challenge) ->
    ChallengeStr = erlang:integer_to_list(Challenge),
    erlang:md5(erlang:list_to_binary(CookieStr ++ ChallengeStr)).

send_pkt2(Sock, Pay) ->
    gen_tcp:send(Sock, erlang:iolist_to_binary([u16(byte_size(Pay)), Pay])).

send_pkt4(Sock, Pay) ->
    gen_tcp:send(Sock, erlang:iolist_to_binary([u32(byte_size(Pay)), Pay])).

recv_pkt2(Sock, Buf, Tries) ->
    case recv_exact(Sock, 2, Buf, Tries) of
        {ok, LenBin, Rest} ->
            {Len, _} = read_u16(LenBin),
            recv_exact(Sock, Len, Rest, Tries);
        Err ->
            Err
    end.

recv_pkt4(Sock, Buf, Tries) ->
    case recv_exact(Sock, 4, Buf, Tries) of
        {ok, LenBin, Rest} ->
            {Len, _} = read_u32(LenBin),
            recv_exact(Sock, Len, Rest, Tries);
        Err ->
            Err
    end.

recv_exact(_Sock, N, Buf, _Tries) when byte_size(Buf) >= N ->
    {ok, binary:part(Buf, 0, N), binary:part(Buf, N, byte_size(Buf) - N)};
recv_exact(_Sock, _N, _Buf, 0) ->
    {error, timeout};
recv_exact(Sock, N, Buf, Tries) ->
    case gen_tcp:recv(Sock, 0, 0) of
        {ok, Chunk} ->
            recv_exact(Sock, N, erlang:iolist_to_binary([Buf, Chunk]), Tries);
        {error, timeout} ->
            receive after 2 -> ok end,
            recv_exact(Sock, N, Buf, Tries - 1);
        {error, Reason} ->
            {error, Reason}
    end.

drop(Bin, N) ->
    binary:part(Bin, N, byte_size(Bin) - N).

read_u8(Bin) ->
    [B] = erlang:binary_to_list(binary:part(Bin, 0, 1)),
    {B, drop(Bin, 1)}.

read_u16(Bin) ->
    [B1, B0] = erlang:binary_to_list(binary:part(Bin, 0, 2)),
    {(B1 bsl 8) bor B0, drop(Bin, 2)}.

read_u32(Bin) ->
    [B3, B2, B1, B0] = erlang:binary_to_list(binary:part(Bin, 0, 4)),
    {(B3 bsl 24) bor (B2 bsl 16) bor (B1 bsl 8) bor B0, drop(Bin, 4)}.

u16(N) ->
    [(N bsr 8) band 255, N band 255].

u32(N) ->
    [(N bsr 24) band 255, (N bsr 16) band 255, (N bsr 8) band 255, N band 255].

u64(N) ->
    [
        (N bsr 56) band 255, (N bsr 48) band 255,
        (N bsr 40) band 255, (N bsr 32) band 255,
        (N bsr 24) band 255, (N bsr 16) band 255,
        (N bsr 8) band 255, N band 255
    ].
