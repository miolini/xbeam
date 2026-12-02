-module(tls13_cert).

-export([generate/0]).

%% Generates a valid DER-encoded X.509 v3 self-signed Ed25519 certificate
%% (OID 1.3.101.112, CN=localhost, SAN=localhost/127.0.0.1, validity 2020-2035).
generate() ->
    {PubKey, PrivKey} = crypto:generate_key(eddsa, ed25519),

    %% Ed25519 AlgorithmIdentifier (RFC 8410): SEQUENCE { OID 1.3.101.112 } (no parameters)
    Ed25519Alg = der_seq(<<16#06, 16#03, 16#2B, 16#65, 16#70>>),

    %% Version v3: [0] EXPLICIT INTEGER 2
    Version = <<16#A0, 16#03, 16#02, 16#01, 16#02>>,

    %% Serial Number: INTEGER 1
    Serial = <<16#02, 16#01, 16#01>>,

    %% Name: CN=localhost (OID 2.5.4.3 = 06 03 55 04 03)
    CnAttr = der_seq([<<16#06, 16#03, 16#55, 16#04, 16#03>>, der_tlv(16#0C, <<"localhost">>)]),
    Name = der_seq(der_tlv(16#31, CnAttr)),

    %% Validity: 2020-01-01 to 2035-01-01 (UTCTime)
    Validity = der_seq([
        der_tlv(16#17, <<"200101000000Z">>),
        der_tlv(16#17, <<"350101000000Z">>)
    ]),

    %% SubjectPublicKeyInfo
    Spki = der_seq([Ed25519Alg, der_bitstring(PubKey)]),

    %% Extensions: BasicConstraints (CA=true) + SubjectAltName (DNS:localhost, IP:127.0.0.1)
    BcVal = der_seq(<<16#01, 16#01, 16#FF>>),
    BcExt = der_seq([
        <<16#06, 16#03, 16#55, 16#1D, 16#13>>, %% OID 2.5.29.19
        <<16#01, 16#01, 16#FF>>,               %% critical = TRUE
        der_tlv(16#04, BcVal)
    ]),
    SanVal = der_seq([
        der_tlv(16#82, <<"localhost">>),       %% dNSName [2]
        der_tlv(16#87, <<127, 0, 0, 1>>)       %% iPAddress [7]
    ]),
    SanExt = der_seq([
        <<16#06, 16#03, 16#55, 16#1D, 16#11>>, %% OID 2.5.29.17
        der_tlv(16#04, SanVal)
    ]),
    Exts = der_tlv(16#A3, der_seq([BcExt, SanExt])),

    TBSCert = der_seq([Version, Serial, Ed25519Alg, Name, Validity, Name, Spki, Exts]),
    Sig = crypto:sign(eddsa, none, TBSCert, [PrivKey, ed25519]),
    CertDER = der_seq([TBSCert, Ed25519Alg, der_bitstring(Sig)]),

    {CertDER, PubKey, PrivKey}.

der_seq(Content) ->
    der_tlv(16#30, Content).

der_bitstring(Bin) ->
    der_tlv(16#03, [0, Bin]).

der_tlv(Tag, Content) ->
    Body = erlang:iolist_to_binary(Content),
    Len = byte_size(Body),
    erlang:iolist_to_binary([Tag, der_len(Len), Body]).

der_len(Len) when Len < 128 ->
    [Len];
der_len(Len) when Len < 256 ->
    [16#81, Len];
der_len(Len) ->
    [16#82, (Len bsr 8) band 255, Len band 255].
