-module(tls13_hkdf).

-export([
    extract/2,
    expand/3,
    expand_label/4,
    derive_secret/3,
    early_secret/0,
    handshake_secret/2,
    master_secret/1,
    traffic_keys/1,
    finished_verify_data/2,
    make_nonce/2
]).

%% RFC 5869 HKDF-Extract(Salt, IKM) using HMAC-SHA256
extract(<<>>, IKM) ->
    extract(zero_bytes(32), IKM);
extract(Salt, IKM) ->
    crypto:mac(hmac, sha256, Salt, IKM).

%% RFC 5869 HKDF-Expand(PRK, Info, Len) using HMAC-SHA256
expand(PRK, Info, Len) ->
    expand_loop(PRK, Info, Len, 1, <<>>, <<>>).

expand_loop(_PRK, _Info, Len, _Counter, _PrevT, Acc) when byte_size(Acc) >= Len ->
    binary:part(Acc, 0, Len);
expand_loop(PRK, Info, Len, Counter, PrevT, Acc) ->
    Input = erlang:iolist_to_binary([PrevT, Info, Counter]),
    T = crypto:mac(hmac, sha256, PRK, Input),
    expand_loop(PRK, Info, Len, Counter + 1, T, erlang:iolist_to_binary([Acc, T])).

%% RFC 8446 §7.1 HKDF-Expand-Label
expand_label(Secret, Label, Context, Length) ->
    FullLabel = erlang:iolist_to_binary([<<"tls13 ">>, Label]),
    HkdfLabel = erlang:iolist_to_binary([
        (Length bsr 8) band 255, Length band 255,
        byte_size(FullLabel) band 255, FullLabel,
        byte_size(Context) band 255, Context
    ]),
    expand(Secret, HkdfLabel, Length).

%% RFC 8446 §7.1 Derive-Secret
derive_secret(Secret, Label, Transcript) ->
    Hash = crypto:hash(sha256, Transcript),
    expand_label(Secret, Label, Hash, 32).

%% TLS 1.3 Key Schedule (SHA-256)
early_secret() ->
    Z = zero_bytes(32),
    extract(Z, Z).

handshake_secret(EarlySecret, SharedSecret) ->
    Derived = derive_secret(EarlySecret, <<"derived">>, <<>>),
    extract(Derived, SharedSecret).

master_secret(HandshakeSecret) ->
    Derived = derive_secret(HandshakeSecret, <<"derived">>, <<>>),
    extract(Derived, zero_bytes(32)).

%% TLS_AES_128_GCM_SHA256 traffic key (16 B) and IV (12 B)
traffic_keys(TrafficSecret) ->
    Key = expand_label(TrafficSecret, <<"key">>, <<>>, 16),
    IV = expand_label(TrafficSecret, <<"iv">>, <<>>, 12),
    {Key, IV}.

%% RFC 8446 §4.4.4 Finished verify_data
finished_verify_data(BaseKey, Transcript) ->
    FinishedKey = expand_label(BaseKey, <<"finished">>, <<>>, 32),
    crypto:mac(hmac, sha256, FinishedKey, crypto:hash(sha256, Transcript)).

%% RFC 8446 §5.3 Per-record nonce: IV XOR padded 64-bit sequence number
make_nonce(IV12, SeqNum) ->
    Seq12 = [
        0, 0, 0, 0,
        (SeqNum bsr 56) band 255, (SeqNum bsr 48) band 255,
        (SeqNum bsr 40) band 255, (SeqNum bsr 32) band 255,
        (SeqNum bsr 24) band 255, (SeqNum bsr 16) band 255,
        (SeqNum bsr 8) band 255, SeqNum band 255
    ],
    IVList = erlang:binary_to_list(IV12),
    erlang:list_to_binary(xor_lists(IVList, Seq12)).

xor_lists([], []) -> [];
xor_lists([A | RA], [B | RB]) -> [A bxor B | xor_lists(RA, RB)].

zero_bytes(N) ->
    erlang:list_to_binary(lists:duplicate(N, 0)).
