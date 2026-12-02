-module(tls13_server).

-export([start/0, start/1, handle_client/2]).

-define(DEFAULT_PORT, 8448).
-define(REC_CCS,   20).
-define(REC_ALERT, 21).
-define(REC_HS,    22).
-define(REC_APP,   23).

start() ->
    start(?DEFAULT_PORT).

start(Port) when is_integer(Port) ->
    CertInfo = tls13_cert:generate(),
    Scheds = erlang:system_info(schedulers),
    Numa = erlang:system_info(numa_nodes),
    {ok, ListenSock} = gen_tcp:listen(Port, [binary, {active, false}, {reuseaddr, true}]),
    io:format("xbeam TLS 1.3 HTTPS Server (X25519 + Ed25519 + AES-128-GCM) listening on https://127.0.0.1:~p (schedulers=~p, numa_nodes=~p)~n",
              [Port, Scheds, Numa]),
    accept_loop(ListenSock, CertInfo).

accept_loop(ListenSock, CertInfo) ->
    case gen_tcp:accept(ListenSock, 0) of
        {ok, ClientSock} ->
            erlang:spawn(?MODULE, handle_client, [ClientSock, CertInfo]),
            accept_loop(ListenSock, CertInfo);
        {error, timeout} ->
            receive after 1 -> ok end,
            accept_loop(ListenSock, CertInfo);
        {error, _Reason} ->
            ok
    end.

handle_client(Sock, {CertDER, _PubKey, PrivKey}) ->
    try
        %% 1. Receive ClientHello TLS record
        {ok, ?REC_HS, ClientHelloRec, Buf1} = recv_tls_record(Sock, <<>>),
        {ok, ClientSessionId, ClientX25519Pub} = parse_client_hello(ClientHelloRec),

        %% 2. Ephemeral X25519 key exchange
        {ServerX25519Pub, ServerX25519Priv} = crypto:generate_key(ecdh, x25519),
        SharedSecret = crypto:compute_key(ecdh, ClientX25519Pub, ServerX25519Priv, x25519),

        %% 3. Build ServerHello
        ServerHelloMsg = build_server_hello(ClientSessionId, ServerX25519Pub),
        T2 = erlang:iolist_to_binary([ClientHelloRec, ServerHelloMsg]),

        %% 4. Handshake key schedule
        ES = tls13_hkdf:early_secret(),
        HS = tls13_hkdf:handshake_secret(ES, SharedSecret),
        SHTS = tls13_hkdf:derive_secret(HS, <<"s hs traffic">>, T2),
        CHTS = tls13_hkdf:derive_secret(HS, <<"c hs traffic">>, T2),
        {SHandKey, SHandIV} = tls13_hkdf:traffic_keys(SHTS),
        {CHandKey, CHandIV} = tls13_hkdf:traffic_keys(CHTS),

        %% 5. Build EncryptedExtensions + Certificate + CertificateVerify + Finished
        EE = <<8, 0, 0, 2, 0, 0>>,
        CertMsg = build_certificate_msg(CertDER),
        T3 = erlang:iolist_to_binary([T2, EE, CertMsg]),
        CertVerify = build_cert_verify_msg(T3, PrivKey),
        T4 = erlang:iolist_to_binary([T3, CertVerify]),
        ServerFinData = tls13_hkdf:finished_verify_data(SHTS, T4),
        ServerFin = erlang:iolist_to_binary([20, 0, 0, 32, ServerFinData]),
        T5 = erlang:iolist_to_binary([T4, ServerFin]),

        %% 6. Application traffic key schedule
        MS = tls13_hkdf:master_secret(HS),
        SATS = tls13_hkdf:derive_secret(MS, <<"s ap traffic">>, T5),
        CATS = tls13_hkdf:derive_secret(MS, <<"c ap traffic">>, T5),
        {SAppKey, SAppIV} = tls13_hkdf:traffic_keys(SATS),
        {CAppKey, CAppIV} = tls13_hkdf:traffic_keys(CATS),

        %% 7. Send ServerHello + CCS + Encrypted Handshake Flight
        SHRec = wrap_tls_record(?REC_HS, ServerHelloMsg),
        CCSRec = <<?REC_CCS, 3, 3, 0, 1, 1>>,
        HsFlight = erlang:iolist_to_binary([EE, CertMsg, CertVerify, ServerFin]),
        EncHsRec = encrypt_record(SHandKey, SHandIV, 0, ?REC_HS, HsFlight),
        ok = gen_tcp:send(Sock, erlang:iolist_to_binary([SHRec, CCSRec, EncHsRec])),

        %% 8. Receive & verify Client Finished (skipping optional client CCS)
        {ok, ?REC_APP, ClientFinRec, Buf2} = recv_non_ccs_record(Sock, Buf1),
        {ok, ?REC_HS, ClientFinPlain} = decrypt_record(CHandKey, CHandIV, 0, ClientFinRec),
        ExpectedClientFin = tls13_hkdf:finished_verify_data(CHTS, T5),
        ok = verify_client_finished(ClientFinPlain, ExpectedClientFin),

        %% 9. Receive & decrypt HTTP/1.1 request
        {ok, ?REC_APP, AppReqRec, _Buf3} = recv_non_ccs_record(Sock, Buf2),
        {ok, ?REC_APP, _HttpReq} = decrypt_record(CAppKey, CAppIV, 0, AppReqRec),

        %% 10. Send encrypted HTTP/1.1 200 OK JSON response + close_notify alert
        JsonBody = <<"{\"tls\":\"1.3\",\"cipher\":\"TLS_AES_128_GCM_SHA256\",\"kex\":\"x25519\",\"sig\":\"ed25519\",\"vm\":\"xbeam\"}">>,
        HttpResp = erlang:iolist_to_binary([
            <<"HTTP/1.1 200 OK\r\n">>,
            <<"Content-Type: application/json\r\n">>,
            <<"Content-Length: ">>, erlang:integer_to_binary(byte_size(JsonBody)), <<"\r\n">>,
            <<"Connection: close\r\n">>,
            <<"Server: xbeam-tls13/1.3\r\n">>,
            <<"\r\n">>,
            JsonBody
        ]),
        EncHttpRec = encrypt_record(SAppKey, SAppIV, 0, ?REC_APP, HttpResp),
        EncCloseRec = encrypt_record(SAppKey, SAppIV, 1, ?REC_ALERT, <<1, 0>>),
        ok = gen_tcp:send(Sock, erlang:iolist_to_binary([EncHttpRec, EncCloseRec])),
        gen_tcp:close(Sock)
    catch
        Class:Reason ->
            io:format("TLS 1.3 conn error ~p:~p~n", [Class, Reason]),
            gen_tcp:close(Sock)
    end.

%% ---------------------------------------------------------------------------
%% Handshake Message Builders & Parsers
%% ---------------------------------------------------------------------------

parse_client_hello(Bin) ->
    %% HandshakeType(1)=1, Length(3), LegacyVersion(2), Random(32) = 38 bytes
    R0 = drop(Bin, 38),
    {SessLen, R1} = read_u8(R0),
    SessId = binary:part(R1, 0, SessLen),
    R2 = drop(R1, SessLen),
    {CSLen, R3} = read_u16(R2),
    R4 = drop(R3, CSLen),
    {CompLen, R5} = read_u8(R4),
    R6 = drop(R5, CompLen),
    {ExtTotalLen, R7} = read_u16(R6),
    ExtBin = binary:part(R7, 0, ExtTotalLen),
    {ok, X25519Pub} = find_x25519_key_share(ExtBin),
    {ok, SessId, X25519Pub}.

find_x25519_key_share(Bin) when byte_size(Bin) < 4 ->
    {error, no_x25519_key_share};
find_x25519_key_share(Bin) ->
    {ExtType, R1} = read_u16(Bin),
    {ExtLen, R2} = read_u16(R1),
    ExtData = binary:part(R2, 0, ExtLen),
    Rest = drop(R2, ExtLen),
    case ExtType of
        16#0033 ->
            %% key_share extension: client_shares_len:16 + entries
            {_ListLen, Entries} = read_u16(ExtData),
            find_x25519_entry(Entries);
        _ ->
            find_x25519_key_share(Rest)
    end.

find_x25519_entry(Bin) when byte_size(Bin) < 4 ->
    {error, no_x25519_entry};
find_x25519_entry(Bin) ->
    {Group, R1} = read_u16(Bin),
    {KeyLen, R2} = read_u16(R1),
    Key = binary:part(R2, 0, KeyLen),
    Rest = drop(R2, KeyLen),
    case Group =:= 16#001D andalso KeyLen =:= 32 of
        true -> {ok, Key};
        false -> find_x25519_entry(Rest)
    end.

build_server_hello(ClientSessionId, ServerX25519Pub) ->
    ServerRandom = crypto:strong_rand_bytes(32),
    ExtSupVer = erlang:iolist_to_binary([u16(16#002B), u16(2), 3, 4]),
    ExtKeyShare = erlang:iolist_to_binary([
        u16(16#0033), u16(36),
        u16(16#001D), u16(32), ServerX25519Pub
    ]),
    Exts = erlang:iolist_to_binary([ExtSupVer, ExtKeyShare]),
    Body = erlang:iolist_to_binary([
        3, 3,
        ServerRandom,
        byte_size(ClientSessionId) band 255, ClientSessionId,
        16#13, 16#01, %% TLS_AES_128_GCM_SHA256
        0,            %% legacy_compression_method
        u16(byte_size(Exts)), Exts
    ]),
    erlang:iolist_to_binary([2, u24(byte_size(Body)), Body]).

build_certificate_msg(CertDER) ->
    Entry = erlang:iolist_to_binary([u24(byte_size(CertDER)), CertDER, u16(0)]),
    Body = erlang:iolist_to_binary([0, u24(byte_size(Entry)), Entry]),
    erlang:iolist_to_binary([11, u24(byte_size(Body)), Body]).

build_cert_verify_msg(Transcript, PrivKey) ->
    Prefix = erlang:list_to_binary(lists:duplicate(64, 32)),
    Context = <<"TLS 1.3, server CertificateVerify", 0>>,
    Hash = crypto:hash(sha256, Transcript),
    ToSign = erlang:iolist_to_binary([Prefix, Context, Hash]),
    Sig = crypto:sign(eddsa, none, ToSign, [PrivKey, ed25519]),
    %% SignatureScheme ed25519 = 0x0807
    Body = erlang:iolist_to_binary([u16(16#0807), u16(byte_size(Sig)), Sig]),
    erlang:iolist_to_binary([15, u24(byte_size(Body)), Body]).

verify_client_finished(Plain, Expected) when byte_size(Plain) >= 36 ->
    [HsType] = erlang:binary_to_list(binary:part(Plain, 0, 1)),
    Mac = binary:part(Plain, 4, 32),
    case HsType =:= 20 andalso Mac =:= Expected of
        true -> ok;
        false -> {error, bad_client_finished}
    end;
verify_client_finished(_, _) ->
    {error, bad_client_finished}.

%% ---------------------------------------------------------------------------
%% TLS 1.3 Record Framing & AEAD Encryption/Decryption (AES-128-GCM)
%% ---------------------------------------------------------------------------

wrap_tls_record(Type, Payload) ->
    erlang:iolist_to_binary([Type, 3, 3, u16(byte_size(Payload)), Payload]).

encrypt_record(Key, IV, Seq, InnerType, Plaintext) ->
    Inner = erlang:iolist_to_binary([Plaintext, InnerType]),
    OutLen = byte_size(Inner) + 16,
    AAD = erlang:iolist_to_binary([?REC_APP, 3, 3, u16(OutLen)]),
    Nonce = tls13_hkdf:make_nonce(IV, Seq),
    {Ciphertext, Tag} = crypto:crypto_one_time_aead(aes_128_gcm, Key, Nonce, Inner, AAD, true),
    erlang:iolist_to_binary([AAD, Ciphertext, Tag]).

decrypt_record(Key, IV, Seq, CipherAndTag) ->
    TotalLen = byte_size(CipherAndTag),
    AAD = erlang:iolist_to_binary([?REC_APP, 3, 3, u16(TotalLen)]),
    CTLen = TotalLen - 16,
    CT = binary:part(CipherAndTag, 0, CTLen),
    Tag = binary:part(CipherAndTag, CTLen, 16),
    Nonce = tls13_hkdf:make_nonce(IV, Seq),
    PlainInner = crypto:crypto_one_time_aead(aes_128_gcm, Key, Nonce, CT, AAD, Tag, false),
    strip_inner_type(PlainInner).

strip_inner_type(Bin) ->
    N = byte_size(Bin),
    strip_zeros(Bin, N - 1).

strip_zeros(Bin, Idx) when Idx >= 0 ->
    [B] = erlang:binary_to_list(binary:part(Bin, Idx, 1)),
    case B of
        0 -> strip_zeros(Bin, Idx - 1);
        InnerType -> {ok, InnerType, binary:part(Bin, 0, Idx)}
    end;
strip_zeros(_, _) ->
    {error, empty_inner_plaintext}.

recv_non_ccs_record(Sock, Buf0) ->
    case recv_tls_record(Sock, Buf0) of
        {ok, ?REC_CCS, _Pay, Buf1} ->
            recv_non_ccs_record(Sock, Buf1);
        Other ->
            Other
    end.

recv_tls_record(Sock, Buf0) ->
    case recv_exact(Sock, 5, Buf0, 1000) of
        {ok, Hdr, Buf1} ->
            [Type, _V1, _V2, L1, L0] = erlang:binary_to_list(Hdr),
            Len = (L1 bsl 8) bor L0,
            case recv_exact(Sock, Len, Buf1, 1000) of
                {ok, Payload, Buf2} ->
                    {ok, Type, Payload, Buf2};
                Err ->
                    Err
            end;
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

u16(N) ->
    [(N bsr 8) band 255, N band 255].

u24(N) ->
    [(N bsr 16) band 255, (N bsr 8) band 255, N band 255].
