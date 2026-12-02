-module(cowboy_ws_frame).

-export([
    accept_key/1,
    base64_encode/1,
    decode/1,
    encode/2,
    encode_text/1,
    encode_binary/1,
    encode_pong/1,
    encode_close/0
]).

-define(WS_GUID, <<"258EAFA5-E914-47DA-95CA-C5AB0DC85B11">>).

%% ---------------------------------------------------------------------------
%% RFC 6455 Sec-WebSocket-Accept = Base64(SHA-1(Key <> GUID))
%% ---------------------------------------------------------------------------

accept_key(ClientKey) ->
    Digest = crypto:hash(sha, erlang:iolist_to_binary([ClientKey, ?WS_GUID])),
    base64_encode(Digest).

%% Pure-Erlang Base64 encoder (RFC 4648)
base64_encode(Bin) ->
    erlang:list_to_binary(b64_bytes(erlang:binary_to_list(Bin))).

b64_bytes([]) ->
    [];
b64_bytes([A]) ->
    C0 = b64_char(A bsr 2),
    C1 = b64_char((A band 3) bsl 4),
    [C0, C1, $=, $=];
b64_bytes([A, B]) ->
    C0 = b64_char(A bsr 2),
    C1 = b64_char(((A band 3) bsl 4) bor (B bsr 4)),
    C2 = b64_char((B band 15) bsl 2),
    [C0, C1, C2, $=];
b64_bytes([A, B, C | Rest]) ->
    C0 = b64_char(A bsr 2),
    C1 = b64_char(((A band 3) bsl 4) bor (B bsr 4)),
    C2 = b64_char(((B band 15) bsl 2) bor (C bsr 6)),
    C3 = b64_char(C band 63),
    [C0, C1, C2, C3 | b64_bytes(Rest)].

b64_char(N) when N < 26 -> $A + N;
b64_char(N) when N < 52 -> $a + (N - 26);
b64_char(N) when N < 62 -> $0 + (N - 52);
b64_char(62) -> $+;
b64_char(63) -> $/.

%% ---------------------------------------------------------------------------
%% RFC 6455 Frame Decoder (handles 7/16/64-bit length & 4-byte XOR masking)
%% ---------------------------------------------------------------------------

decode(Bin) when byte_size(Bin) < 2 ->
    incomplete;
decode(Bin) ->
    [B0, B1] = erlang:binary_to_list(binary:part(Bin, 0, 2)),
    Fin = (B0 bsr 7) band 1,
    Opcode = B0 band 15,
    Masked = (B1 bsr 7) band 1,
    Len7 = B1 band 127,
    case parse_len(Bin, Len7) of
        incomplete ->
            incomplete;
        {ok, PayLen, Off} ->
            MaskBytes = case Masked of 1 -> 4; 0 -> 0 end,
            TotalLen = Off + MaskBytes + PayLen,
            case byte_size(Bin) >= TotalLen of
                false ->
                    incomplete;
                true ->
                    Payload = case Masked of
                        1 ->
                            [M0, M1, M2, M3] = erlang:binary_to_list(binary:part(Bin, Off, 4)),
                            RawPay = binary:part(Bin, Off + 4, PayLen),
                            unmask(RawPay, M0, M1, M2, M3);
                        0 ->
                            binary:part(Bin, Off, PayLen)
                    end,
                    Rest = binary:part(Bin, TotalLen, byte_size(Bin) - TotalLen),
                    {ok, {ws_frame, Fin, Opcode, Payload}, Rest}
            end
    end.

parse_len(_Bin, Len7) when Len7 < 126 ->
    {ok, Len7, 2};
parse_len(Bin, 126) when byte_size(Bin) >= 4 ->
    [L1, L0] = erlang:binary_to_list(binary:part(Bin, 2, 2)),
    {ok, (L1 bsl 8) bor L0, 4};
parse_len(Bin, 127) when byte_size(Bin) >= 10 ->
    [L7, L6, L5, L4, L3, L2, L1, L0] = erlang:binary_to_list(binary:part(Bin, 2, 8)),
    Len =
        (L7 bsl 56) bor (L6 bsl 48) bor (L5 bsl 40) bor (L4 bsl 32) bor
        (L3 bsl 24) bor (L2 bsl 16) bor (L1 bsl 8) bor L0,
    {ok, Len, 10};
parse_len(_, _) ->
    incomplete.

unmask(Bin, M0, M1, M2, M3) ->
    erlang:list_to_binary(unmask_bytes(erlang:binary_to_list(Bin), M0, M1, M2, M3, 0)).

unmask_bytes([], _M0, _M1, _M2, _M3, _I) ->
    [];
unmask_bytes([B | Rest], M0, M1, M2, M3, 0) ->
    [B bxor M0 | unmask_bytes(Rest, M0, M1, M2, M3, 1)];
unmask_bytes([B | Rest], M0, M1, M2, M3, 1) ->
    [B bxor M1 | unmask_bytes(Rest, M0, M1, M2, M3, 2)];
unmask_bytes([B | Rest], M0, M1, M2, M3, 2) ->
    [B bxor M2 | unmask_bytes(Rest, M0, M1, M2, M3, 3)];
unmask_bytes([B | Rest], M0, M1, M2, M3, 3) ->
    [B bxor M3 | unmask_bytes(Rest, M0, M1, M2, M3, 0)].

%% ---------------------------------------------------------------------------
%% RFC 6455 Server Frame Encoder (unmasked, FIN=1)
%% ---------------------------------------------------------------------------

encode_text(Payload) -> encode(1, Payload).
encode_binary(Payload) -> encode(2, Payload).
encode_close() -> encode(8, <<>>).
encode_pong(Payload) -> encode(10, Payload).

encode(Opcode, Payload) ->
    PayBin = erlang:iolist_to_binary(Payload),
    Len = byte_size(PayBin),
    B0 = 16#80 bor (Opcode band 15),
    LenBytes = encode_len(Len),
    erlang:iolist_to_binary([B0, LenBytes, PayBin]).

encode_len(Len) when Len < 126 ->
    [Len];
encode_len(Len) when Len < 65536 ->
    [126, (Len bsr 8) band 255, Len band 255];
encode_len(Len) ->
    [
        127,
        (Len bsr 56) band 255, (Len bsr 48) band 255,
        (Len bsr 40) band 255, (Len bsr 32) band 255,
        (Len bsr 24) band 255, (Len bsr 16) band 255,
        (Len bsr 8) band 255, Len band 255
    ].
