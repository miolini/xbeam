-module(t10_roadmap).
-export([main/0, big_fact/1]).

main() ->
    %% 1. Arbitrary-precision signed bignums
    F50 = big_fact(50),
    30414093201713378043612608166064768844377641568960512000000000000 = F50,
    B100 = 1 bsl 100,
    B128 = 1 bsl 128,
    B64  = 1 bsl 64,
    0 = (-B100) + B100,
    B64 = B128 div B64,
    Rem97 = B100 rem 97,
    16 = Rem97,
    true = (B128 > B100) andalso (B100 > 0) andalso ((-B100) < 0),
    BAnd = (B100 + 255) band 255,
    255 = BAnd,
    "1267650600228229401496703205376" = integer_to_list(B100),

    %% 2. Crypto (SHA-256, SHA-512, HMAC-SHA256, AES-128-CTR) & Math
    <<16#ba,16#78,16#16,16#bf,16#8f,16#01,16#cf,16#ea,
      16#41,16#41,16#40,16#de,16#5d,16#ae,16#22,16#23,
      16#b0,16#03,16#61,16#a3,16#96,16#17,16#7a,16#9c,
      16#b4,16#10,16#ff,16#61,16#f2,16#00,16#15,16#ad>> = crypto:hash(sha256, <<"abc">>),
    64 = byte_size(crypto:hash(sha512, <<"abc">>)),
    <<16#f7,16#bc,16#83,16#f4,16#30,16#53,16#84,16#24,
      16#b1,16#32,16#98,16#e6,16#aa,16#6f,16#b1,16#43,
      16#ef,16#4d,16#59,16#a1,16#49,16#46,16#17,16#59,
      16#97,16#47,16#9d,16#bc,16#2d,16#1a,16#3c,16#d8>> =
        crypto:mac(hmac, sha256, <<"key">>, <<"The quick brown fox jumps over the lazy dog">>),
    Key16 = <<0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15>>,
    IV16  = <<15,14,13,12,11,10,9,8,7,6,5,4,3,2,1,0>>,
    Plain = <<"Hello xbeam pure LLVM IR AES-128-CTR!">>,
    Cipher = crypto:crypto_one_time(aes_128_ctr, Key16, IV16, Plain, true),
    true = (Cipher =/= Plain),
    Plain = crypto:crypto_one_time(aes_128_ctr, Key16, IV16, Cipher, false),

    true = (math:sqrt(9.0) == 3.0),
    true = (math:pow(2.0, 10.0) == 1024.0),
    true = (math:cos(0.0) == 1.0),

    %% 3. ETS match & select (match-specs)
    Tab = ets:new(t10_ms, [set, public]),
    true = ets:insert(Tab, {alice, 10}),
    true = ets:insert(Tab, {bob, 20}),
    true = ets:insert(Tab, {carol, 30}),
    [{bob, 20}] = ets:match_object(Tab, {'_', 20}),
    Sel = ets:select(Tab, [{{'$1', '$2'}, [{'>', '$2', 15}], ['$1']}]),
    2 = length(Sel),
    true = ets:delete(Tab),

    %% 4. Unaligned bitstrings (3/5/7/9-bit packing & unpacking)
    Packed = <<5:3, 21:5, 99:7, 341:9>>,
    3 = byte_size(Packed),
    <<U1:3, U2:5, U3:7, U4:9>> = Packed,
    5 = U1,
    21 = U2,
    99 = U3,
    341 = U4,

    %% 5. Reclaiming GC stress (20,000 temporary allocations)
    20000 = gc_churn(20000, 0),

    %% 6. Stacktrace capture
    StOk = try
        erlang:error(boom)
    catch
        error:boom:ST -> is_list(ST)
    end,
    true = StOk,

    %% 7. Dirty scheduler info
    true = (erlang:system_info(dirty_cpu_schedulers) >= 1),
    true = (erlang:system_info(dirty_io_schedulers) >= 1),

    Res = {ok, bignum_ok, crypto_math_ok, ets_ms_ok, unaligned_bits_ok, gc_ok, st_ok, dirty_ok},
    io:format("~p~n", [Res]),
    Res.

big_fact(0) -> 1;
big_fact(N) -> N * big_fact(N - 1).

gc_churn(0, Acc) -> Acc;
gc_churn(N, Acc) ->
    _Tmp = {N, [N, N + 1, N + 2], <<N:32>>},
    gc_churn(N - 1, Acc + 1).
