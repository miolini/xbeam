-module(emqx_packet).

-export([
    decode/1,
    encode_connack/2,
    encode_publish/4,
    encode_puback/1,
    encode_suback/2,
    encode_unsuback/1,
    encode_pingresp/0
]).

%% MQTT 3.1.1 Packet Types
-define(CONNECT,     1).
-define(CONNACK,     2).
-define(PUBLISH,     3).
-define(PUBACK,      4).
-define(SUBSCRIBE,   8).
-define(SUBACK,      9).
-define(UNSUBSCRIBE, 10).
-define(UNSUBACK,    11).
-define(PINGREQ,     12).
-define(PINGRESP,    13).
-define(DISCONNECT,  14).

%% ---------------------------------------------------------------------------
%% MQTT 3.1.1 Frame Decoder
%% ---------------------------------------------------------------------------

decode(Bin) when byte_size(Bin) < 2 ->
    incomplete;
decode(Bin) ->
    [Byte0] = erlang:binary_to_list(binary:part(Bin, 0, 1)),
    Type = Byte0 bsr 4,
    Flags = Byte0 band 15,
    case decode_rem_len(Bin, 1, 0, 1) of
        incomplete ->
            incomplete;
        {error, Reason} ->
            {error, Reason};
        {ok, RemLen, HeaderLen} ->
            TotalLen = HeaderLen + RemLen,
            case byte_size(Bin) >= TotalLen of
                false ->
                    incomplete;
                true ->
                    Payload = binary:part(Bin, HeaderLen, RemLen),
                    Rest = binary:part(Bin, TotalLen, byte_size(Bin) - TotalLen),
                    Packet = decode_body(Type, Flags, Payload),
                    {ok, Packet, Rest}
            end
    end.

decode_rem_len(Bin, Pos, _Acc, _Mult) when Pos >= byte_size(Bin) ->
    incomplete;
decode_rem_len(_Bin, Pos, _Acc, _Mult) when Pos > 4 ->
    {error, malformed_remaining_length};
decode_rem_len(Bin, Pos, Acc, Mult) ->
    [B] = erlang:binary_to_list(binary:part(Bin, Pos, 1)),
    Acc2 = Acc + (B band 127) * Mult,
    case (B band 128) =:= 0 of
        true ->
            {ok, Acc2, Pos + 1};
        false ->
            decode_rem_len(Bin, Pos + 1, Acc2, Mult * 128)
    end.

decode_body(?CONNECT, _Flags, Payload) ->
    {ProtoName, R1} = read_utf8(Payload),
    {ProtoLevel, R2} = read_u8(R1),
    {ConnFlags, R3} = read_u8(R2),
    {KeepAlive, R4} = read_u16(R3),
    {ClientId, _R5} = read_utf8(R4),
    CleanSession = (ConnFlags band 2) =/= 0,
    {connect, ProtoName, ProtoLevel, CleanSession, KeepAlive, ClientId};

decode_body(?PUBLISH, Flags, Payload) ->
    Dup = (Flags band 8) =/= 0,
    QoS = (Flags bsr 1) band 3,
    Retain = (Flags band 1) =/= 0,
    {Topic, R1} = read_utf8(Payload),
    case QoS of
        0 ->
            {publish, Topic, 0, Retain, Dup, 0, R1};
        _ ->
            {PacketId, Body} = read_u16(R1),
            {publish, Topic, QoS, Retain, Dup, PacketId, Body}
    end;

decode_body(?PUBACK, _Flags, Payload) ->
    {PacketId, _} = read_u16(Payload),
    {puback, PacketId};

decode_body(?SUBSCRIBE, _Flags, Payload) ->
    {PacketId, R1} = read_u16(Payload),
    Topics = read_sub_topics(R1, []),
    {subscribe, PacketId, Topics};

decode_body(?UNSUBSCRIBE, _Flags, Payload) ->
    {PacketId, R1} = read_u16(Payload),
    Topics = read_unsub_topics(R1, []),
    {unsubscribe, PacketId, Topics};

decode_body(?PINGREQ, _Flags, _Payload) ->
    pingreq;

decode_body(?DISCONNECT, _Flags, _Payload) ->
    disconnect;

decode_body(Type, Flags, _Payload) ->
    {unknown, Type, Flags}.

read_sub_topics(<<>>, Acc) ->
    lists:reverse(Acc);
read_sub_topics(Bin, Acc) ->
    {Filter, R1} = read_utf8(Bin),
    {QoS, R2} = read_u8(R1),
    read_sub_topics(R2, [{Filter, QoS band 3} | Acc]).

read_unsub_topics(<<>>, Acc) ->
    lists:reverse(Acc);
read_unsub_topics(Bin, Acc) ->
    {Filter, R1} = read_utf8(Bin),
    read_unsub_topics(R1, [Filter | Acc]).

%% ---------------------------------------------------------------------------
%% MQTT 3.1.1 Frame Encoders
%% ---------------------------------------------------------------------------

encode_connack(SessionPresent, ReturnCode) ->
    SP = case SessionPresent of true -> 1; false -> 0 end,
    erlang:iolist_to_binary([(?CONNACK bsl 4), 2, SP, ReturnCode]).

encode_publish(Topic, Payload, QoS, Retain) ->
    encode_publish(Topic, Payload, QoS, Retain, 0).

encode_publish(Topic, Payload, QoS, Retain, PacketId) ->
    RetBit = case Retain of true -> 1; false -> 0 end,
    HdrByte = (?PUBLISH bsl 4) bor ((QoS band 3) bsl 1) bor RetBit,
    VarAndPay = case QoS of
        0 -> [utf8(Topic), Payload];
        _ -> [utf8(Topic), u16(PacketId), Payload]
    end,
    BodyBin = erlang:iolist_to_binary(VarAndPay),
    erlang:iolist_to_binary([HdrByte, encode_rem_len(byte_size(BodyBin)), BodyBin]).

encode_puback(PacketId) ->
    erlang:iolist_to_binary([(?PUBACK bsl 4), 2, u16(PacketId)]).

encode_suback(PacketId, GrantedQoSs) ->
    BodyBin = erlang:iolist_to_binary([u16(PacketId), GrantedQoSs]),
    erlang:iolist_to_binary([(?SUBACK bsl 4), encode_rem_len(byte_size(BodyBin)), BodyBin]).

encode_unsuback(PacketId) ->
    erlang:iolist_to_binary([(?UNSUBACK bsl 4), 2, u16(PacketId)]).

encode_pingresp() ->
    erlang:iolist_to_binary([(?PINGRESP bsl 4), 0]).

%% ---------------------------------------------------------------------------
%% Binary Primitives
%% ---------------------------------------------------------------------------

encode_rem_len(0) ->
    [0];
encode_rem_len(N) ->
    encode_rem_len_loop(N).

encode_rem_len_loop(N) ->
    Byte = N rem 128,
    Next = N div 128,
    case Next > 0 of
        true -> [Byte bor 128 | encode_rem_len_loop(Next)];
        false -> [Byte]
    end.

u16(N) ->
    [(N bsr 8) band 255, N band 255].

utf8(Bin) ->
    [u16(byte_size(Bin)), Bin].

read_u8(Bin) when byte_size(Bin) >= 1 ->
    [B] = erlang:binary_to_list(binary:part(Bin, 0, 1)),
    {B, binary:part(Bin, 1, byte_size(Bin) - 1)};
read_u8(Bin) ->
    {0, Bin}.

read_u16(Bin) when byte_size(Bin) >= 2 ->
    [B1, B0] = erlang:binary_to_list(binary:part(Bin, 0, 2)),
    {(B1 bsl 8) bor B0, binary:part(Bin, 2, byte_size(Bin) - 2)};
read_u16(Bin) ->
    {0, Bin}.

read_utf8(Bin) when byte_size(Bin) >= 2 ->
    {Len, R1} = read_u16(Bin),
    case byte_size(R1) >= Len of
        true ->
            Str = binary:part(R1, 0, Len),
            Rest = binary:part(R1, Len, byte_size(R1) - Len),
            {Str, Rest};
        false ->
            {<<>>, <<>>}
    end;
read_utf8(_) ->
    {<<>>, <<>>}.
