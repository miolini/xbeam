-module(t09_bug_hunt_v2).
-export([main/0]).

main() ->
    %% 1. SHA-1 & MD5 NIST/RFC test vectors + block boundaries (0, 3, 55, 56, 63, 64, 65, 128 B)
    <<16#da,16#39,16#a3,16#ee,16#5e,16#6b,16#4b,16#0d,16#32,16#55,
      16#bf,16#ef,16#95,16#60,16#18,16#90,16#af,16#d8,16#07,16#09>> = crypto:hash(sha, <<>>),
    <<16#a9,16#99,16#3e,16#36,16#47,16#06,16#81,16#6a,16#ba,16#3e,
      16#25,16#71,16#78,16#50,16#c2,16#6c,16#9c,16#d0,16#d8,16#9d>> = crypto:hash(sha, <<"abc">>),
    %% SHA-1 at 55, 56, 63, 64, 65, 128 bytes of $a
    <<16#c1,16#c8,16#bb,16#dc,16#22,16#79,16#6e,16#28,16#c0,16#e1,
      16#51,16#63,16#d2,16#08,16#99,16#b6,16#56,16#21,16#d6,16#5a>> = crypto:hash(sha, rep_bin(55, $a)),
    <<16#c2,16#db,16#33,16#0f,16#60,16#83,16#85,16#4c,16#99,16#d4,
      16#b5,16#bf,16#b6,16#e8,16#f2,16#9f,16#20,16#1b,16#e6,16#99>> = crypto:hash(sha, rep_bin(56, $a)),
    <<16#03,16#f0,16#9f,16#5b,16#15,16#8a,16#7a,16#8c,16#da,16#d9,
      16#20,16#bd,16#dc,16#29,16#b8,16#1c,16#18,16#a5,16#51,16#f5>> = crypto:hash(sha, rep_bin(63, $a)),
    <<16#00,16#98,16#ba,16#82,16#4b,16#5c,16#16,16#42,16#7b,16#d7,
      16#a1,16#12,16#2a,16#5a,16#44,16#2a,16#25,16#ec,16#64,16#4d>> = crypto:hash(sha, rep_bin(64, $a)),
    <<16#11,16#65,16#53,16#26,16#c7,16#08,16#d7,16#03,16#19,16#be,
      16#26,16#10,16#e8,16#a5,16#7d,16#9a,16#5b,16#95,16#9d,16#3b>> = crypto:hash(sha, rep_bin(65, $a)),
    <<16#ad,16#5b,16#3f,16#db,16#cb,16#52,16#67,16#78,16#c2,16#83,
      16#9d,16#2f,16#15,16#1e,16#a7,16#53,16#99,16#5e,16#26,16#a0>> = crypto:hash(sha, rep_bin(128, $a)),

    %% MD5 NIST/RFC 1321 vectors + exact block boundaries (55, 56, 63, 64, 65, 128 B)
    <<16#d4,16#1d,16#8c,16#d9,16#8f,16#00,16#b2,16#04,
      16#e9,16#80,16#09,16#98,16#ec,16#f8,16#42,16#7e>> = erlang:md5(<<>>),
    <<16#90,16#01,16#50,16#98,16#3c,16#d2,16#4f,16#b0,
      16#d6,16#96,16#3f,16#7d,16#28,16#e1,16#7f,16#72>> = erlang:md5(<<"abc">>),
    <<16#ef,16#17,16#72,16#b6,16#df,16#f9,16#a1,16#22,
      16#35,16#85,16#52,16#95,16#4a,16#d0,16#df,16#65>> = erlang:md5(rep_bin(55, $a)),
    <<16#3b,16#0c,16#8a,16#c7,16#03,16#f8,16#28,16#b0,
      16#4c,16#6c,16#19,16#70,16#06,16#d1,16#72,16#18>> = erlang:md5(rep_bin(56, $a)),
    <<16#b0,16#65,16#21,16#f3,16#91,16#53,16#d6,16#18,
      16#55,16#06,16#06,16#be,16#29,16#74,16#66,16#d5>> = erlang:md5(rep_bin(63, $a)),
    <<16#01,16#48,16#42,16#d4,16#80,16#b5,16#71,16#49,
      16#5a,16#4a,16#03,16#63,16#79,16#3f,16#73,16#67>> = erlang:md5(rep_bin(64, $a)),
    <<16#c7,16#43,16#a4,16#5e,16#0d,16#2e,16#6a,16#95,
      16#cb,16#85,16#9a,16#da,16#e0,16#24,16#84,16#35>> = erlang:md5(rep_bin(65, $a)),
    <<16#e5,16#10,16#68,16#3b,16#3f,16#5f,16#fe,16#40,
      16#93,16#d0,16#21,16#80,16#8b,16#c6,16#ff,16#70>> = erlang:md5(rep_bin(128, $a)),

    %% 2. Base64 encode/decode roundtrip across lengths 0, 1, 2, 3, 4, 17, 100
    ok = check_b64_lens([0, 1, 2, 3, 4, 17, 100]),
    <<"">> = base64:encode(<<>>),
    <<"Zg==">> = base64:encode(<<"f">>),
    <<"Zm8=">> = base64:encode(<<"fo">>),
    <<"Zm9v">> = base64:encode(<<"foo">>),
    badarg = try _ = base64:decode(<<"!!!!">>), no_error catch error:_ -> badarg end,

    %% 3. ETF (term_to_binary / binary_to_term) roundtrip + malformed input safety
    Terms = [
        0, 1, -1, 127, 128, -128, 255, 256, -32768, 32767,
        16#7FFFFFFF, -16#80000000,
        (1 bsl 50) + 12345, -((1 bsl 50) + 12345),
        true, false, ok, some_atom,
        [], [1, 2, 3, {a, <<"hi">>}],
        {}, {1}, {a, b, c},
        #{}, #{a => 1, <<"k">> => [2, 3]},
        <<>>, rep_bin(4096, $z)
    ],
    ok = check_etf_roundtrip(Terms),
    %% Malformed / truncated ETF must raise badarg (never crash!)
    badarg = catch_etf(<<>>),
    badarg = catch_etf(<<131>>),
    badarg = catch_etf(<<131, 109, 0, 0, 1, 0, 1, 2>>),
    badarg = catch_etf(<<131, 255>>),

    %% 4. zlib:compress on empty, 100B, 10KB
    Z0 = zlib:compress(<<>>),
    true = (byte_size(Z0) >= 6),
    Z1 = zlib:compress(rep_bin(100, $x)),
    true = (byte_size(Z1) >= 6),
    Z2 = zlib:compress(rep_bin(10240, $y)),
    true = (byte_size(Z2) >= 6),

    %% 5. Bitstrings: signed/unsigned little-endian & big-endian 8/16/32-bit
    B1 = <<(-32768):16/signed-little, 32767:16/signed-little,
           (-1):16/signed-little, 0:16/signed-little,
           16#DEADBEEF:32/unsigned-little, 16#DEADBEEF:32/unsigned-big,
           (-1):8/signed, 255:8/unsigned>>,
    <<S1:16/signed-little, S2:16/signed-little,
      S3:16/signed-little, S4:16/signed-little,
      U1:32/unsigned-little, U2:32/unsigned-big,
      B8S:8/signed, B8U:8/unsigned>> = B1,
    -32768 = S1,
    32767  = S2,
    -1     = S3,
    0      = S4,
    16#DEADBEEF = U1,
    16#DEADBEEF = U2,
    -1     = B8S,
    255    = B8U,

    %% 6. code:load_binary/3 on malformed .beam must return error (never crash!)
    {error, _} = code:load_binary(bad_mod_1, "bad1.beam", <<"not a beam">>),
    {error, _} = code:load_binary(bad_mod_2, "bad2.beam", <<"FOR1", 0, 0, 0, 4, "BEAM">>),

    %% 7. file:* edge cases: enoent, write+pread+EOF+delete
    {error, enoent} = file:read_file("/tmp/xbeam_definitely_missing_999999.bin"),
    Path = "/tmp/xbeam_t09_test_file.bin",
    _ = file:delete(Path),
    ok = file:write_file(Path, <<"0123456789">>),
    {ok, <<"0123456789">>} = file:read_file(Path),
    {ok, Fd} = file:open(Path, [read, binary, raw]),
    {ok, <<"456">>} = file:pread(Fd, 4, 3),
    eof = file:pread(Fd, 100, 10),
    ok = file:close(Fd),
    ok = file:delete(Path),
    {error, enoent} = file:read_file(Path),

    Res = {ok, sha_md5_ok, b64_ok, etf_ok, zlib_ok, bits_ok, load_err_ok, file_ok},
    io:format("~p~n", [Res]),
    Res.

rep_bin(N, Byte) ->
    list_to_binary(rep_list(N, Byte, [])).

rep_list(0, _Byte, Acc) -> Acc;
rep_list(N, Byte, Acc) -> rep_list(N - 1, Byte, [Byte | Acc]).

check_b64_lens([]) -> ok;
check_b64_lens([Len | Rest]) ->
    Bin = rep_bin(Len, $A + (Len rem 26)),
    Enc = base64:encode(Bin),
    Dec = base64:decode(Enc),
    Bin = Dec,
    check_b64_lens(Rest).

check_etf_roundtrip([]) -> ok;
check_etf_roundtrip([T | Rest]) ->
    Bin = erlang:term_to_binary(T),
    T2 = erlang:binary_to_term(Bin),
    true = (T =:= T2),
    check_etf_roundtrip(Rest).

catch_etf(Bin) ->
    try
        _ = erlang:binary_to_term(Bin),
        no_error
    catch
        error:Reason -> Reason
    end.
