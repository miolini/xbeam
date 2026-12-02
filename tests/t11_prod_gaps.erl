-module(t11_prod_gaps).
-export([main/0, atomic_worker/3]).

main() ->
    %% 1. UDP Sockets (gen_udp:open/send/recv/close)
    {ok, S1} = gen_udp:open(19876, [binary, {active, false}]),
    {ok, S2} = gen_udp:open(19877, [binary, {active, false}]),
    ok = gen_udp:send(S2, {127, 0, 0, 1}, 19876, <<"udp_hello_xbeam">>),
    {ok, {_Ip, _Port, <<"udp_hello_xbeam">>}} = gen_udp:recv(S1, 0, 2000),
    ok = gen_udp:close(S1),
    ok = gen_udp:close(S2),

    %% 2. OS Ports & os:cmd/1
    "hello_xbeam_port\n" = os:cmd("echo hello_xbeam_port"),

    %% 3. CSPRNG (crypto:strong_rand_bytes/1)
    R1 = crypto:strong_rand_bytes(32),
    R2 = crypto:strong_rand_bytes(32),
    32 = byte_size(R1),
    32 = byte_size(R2),
    true = (R1 =/= R2),

    %% 4. TLS 1.3 Crypto: AES-128-GCM, ChaCha20-Poly1305, X25519, Ed25519
    Key16 = <<1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16>>,
    Key32 = <<1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,
              17,18,19,20,21,22,23,24,25,26,27,28,29,30,31,32>>,
    Nonce12 = <<10,11,12,13,14,15,16,17,18,19,20,21>>,
    AAD = <<"xbeam-tls13-aad">>,
    Plain = <<"Top secret TLS 1.3 payload on pure LLVM IR BEAM!">>,

    %% AES-128-GCM
    {GcmCt, GcmTag} = crypto:crypto_one_time_aead(aes_128_gcm, Key16, Nonce12, Plain, AAD, true),
    16 = byte_size(GcmTag),
    Plain = crypto:crypto_one_time_aead(aes_128_gcm, Key16, Nonce12, GcmCt, AAD, GcmTag, false),
    BadTag = <<0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0>>,
    error = crypto:crypto_one_time_aead(aes_128_gcm, Key16, Nonce12, GcmCt, AAD, BadTag, false),

    %% ChaCha20-Poly1305
    {ChaCt, ChaTag} = crypto:crypto_one_time_aead(chacha20_poly1305, Key32, Nonce12, Plain, AAD, true),
    16 = byte_size(ChaTag),
    Plain = crypto:crypto_one_time_aead(chacha20_poly1305, Key32, Nonce12, ChaCt, AAD, ChaTag, false),
    error = crypto:crypto_one_time_aead(chacha20_poly1305, Key32, Nonce12, ChaCt, AAD, BadTag, false),

    %% X25519 ECDH
    {AlicePub, AlicePriv} = crypto:generate_key(ecdh, x25519),
    {BobPub, BobPriv} = crypto:generate_key(ecdh, x25519),
    32 = byte_size(AlicePub),
    32 = byte_size(BobPub),
    SharedA = crypto:compute_key(ecdh, BobPub, AlicePriv, x25519),
    SharedB = crypto:compute_key(ecdh, AlicePub, BobPriv, x25519),
    32 = byte_size(SharedA),
    SharedA = SharedB,

    %% Ed25519 Sign & Verify
    {EdPub, EdPriv} = crypto:generate_key(eddsa, ed25519),
    32 = byte_size(EdPub),
    Sig = crypto:sign(eddsa, none, Plain, [EdPriv, ed25519]),
    64 = byte_size(Sig),
    true = crypto:verify(eddsa, none, Plain, Sig, [EdPub, ed25519]),
    false = crypto:verify(eddsa, none, <<"tampered">>, Sig, [EdPub, ed25519]),

    %% 5. Lock-free atomics & counters under 8-worker SMP contention
    ARef = atomics:new(2, [{signed, true}]),
    ok = atomics:put(ARef, 1, 0),
    Self = self(),
    spawn_atomic_workers(8, ARef, Self),
    ok = wait_acks(8),
    4000 = atomics:get(ARef, 1),
    ok = atomics:compare_exchange(ARef, 1, 4000, 4242),
    4242 = atomics:get(ARef, 1),

    CRef = counters:new(2, []),
    ok = counters:add(CRef, 1, 100),
    ok = counters:sub(CRef, 1, 25),
    75 = counters:get(CRef, 1),

    %% 6. Float formatting & parsing
    F1 = binary_to_float(<<"3.14">>),
    true = (F1 > 3.13 andalso F1 < 3.15),
    F2 = list_to_float("-2.5"),
    true = (F2 == -2.5),
    FBin = float_to_binary(1.25, [{decimals, 2}]),
    <<"1.25">> = FBin,
    <<"1.5">> = float_to_binary(1.5, [{decimals, 2}, compact]),

    %% 7. Multi-byte UTF-8 unicode
    Utf8List = [104, 233, 108, 108, 111, 32, 128640],
    Utf8Bin = unicode:characters_to_binary(Utf8List),
    Utf8List = unicode:characters_to_list(Utf8Bin),

    Res = {ok, udp_ok, port_ok, rand_ok, tls13_ok, atomics_4242, counters_75, float_utf8_ok},
    io:format("~p~n", [Res]),
    Res.

spawn_atomic_workers(0, _ARef, _Parent) -> ok;
spawn_atomic_workers(I, ARef, Parent) ->
    spawn(?MODULE, atomic_worker, [ARef, 500, Parent]),
    spawn_atomic_workers(I - 1, ARef, Parent).

atomic_worker(_ARef, 0, Parent) ->
    Parent ! ack;
atomic_worker(ARef, N, Parent) ->
    _ = atomics:add_get(ARef, 1, 1),
    atomic_worker(ARef, N - 1, Parent).

wait_acks(0) -> ok;
wait_acks(N) ->
    receive
        ack -> wait_acks(N - 1)
    after 5000 ->
        timeout
    end.
