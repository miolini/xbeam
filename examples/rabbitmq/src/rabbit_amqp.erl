-module(rabbit_amqp).

-export([
    is_protocol_header/1,
    decode_frame/1,
    decode_method/1,
    decode_content_header/1,
    encode_frame/3,
    encode_method/3,
    encode_content_header/3,
    encode_content_body/2,
    encode_connection_start/0,
    encode_connection_tune/0,
    encode_connection_open_ok/0,
    encode_connection_close_ok/0,
    encode_channel_open_ok/1,
    encode_channel_close_ok/1,
    encode_exchange_declare_ok/1,
    encode_queue_declare_ok/4,
    encode_queue_bind_ok/1,
    encode_queue_purge_ok/2,
    encode_queue_delete_ok/2,
    encode_basic_consume_ok/2,
    encode_basic_deliver/6,
    encode_basic_get_ok/6,
    encode_basic_get_empty/1
]).

%% AMQP 0-9-1 Frame Types
-define(FRAME_METHOD,    1).
-define(FRAME_HEADER,    2).
-define(FRAME_BODY,      3).
-define(FRAME_HEARTBEAT, 8).
-define(FRAME_END,       16#CE).

%% ---------------------------------------------------------------------------
%% Protocol Header Check ("AMQP\0\0\9\1")
%% ---------------------------------------------------------------------------

is_protocol_header(Bin) when byte_size(Bin) >= 8 ->
    Prefix = erlang:binary_to_list(binary:part(Bin, 0, 8)),
    case Prefix of
        [$A, $M, $Q, $P, 0, 0, 9, 1] ->
            Rest = binary:part(Bin, 8, byte_size(Bin) - 8),
            {ok, Rest};
        _ ->
            invalid
    end;
is_protocol_header(_) ->
    incomplete.

%% ---------------------------------------------------------------------------
%% Frame Decoder: <<Type:8, Channel:16, Size:32, Payload:Size/binary, 0xCE:8>>
%% ---------------------------------------------------------------------------

decode_frame(Bin) when byte_size(Bin) < 8 ->
    incomplete;
decode_frame(Bin) ->
    HdrBytes = erlang:binary_to_list(binary:part(Bin, 0, 7)),
    [Type, C1, C0, S3, S2, S1, S0] = HdrBytes,
    Channel = (C1 bsl 8) bor C0,
    Size = (S3 bsl 24) bor (S2 bsl 16) bor (S1 bsl 8) bor S0,
    TotalNeeded = 7 + Size + 1,
    case byte_size(Bin) >= TotalNeeded of
        false ->
            incomplete;
        true ->
            Payload = binary:part(Bin, 7, Size),
            Rest = binary:part(Bin, TotalNeeded, byte_size(Bin) - TotalNeeded),
            {ok, {frame, Type, Channel, Payload}, Rest}
    end.

%% ---------------------------------------------------------------------------
%% Content Header Decoder: <<ClassId:16, Weight:16, BodySize:64, ...>>
%% ---------------------------------------------------------------------------

decode_content_header(Payload) when byte_size(Payload) >= 12 ->
    Bytes = erlang:binary_to_list(binary:part(Payload, 0, 12)),
    [Cl1, Cl0, _W1, _W0, B7, B6, B5, B4, B3, B2, B1, B0] = Bytes,
    ClassId = (Cl1 bsl 8) bor Cl0,
    BodySize =
        (B7 bsl 56) bor (B6 bsl 48) bor (B5 bsl 40) bor (B4 bsl 32) bor
        (B3 bsl 24) bor (B2 bsl 16) bor (B1 bsl 8) bor B0,
    {ok, ClassId, BodySize};
decode_content_header(_) ->
    {error, bad_content_header}.

%% ---------------------------------------------------------------------------
%% Method Frame Payload Decoder
%% ---------------------------------------------------------------------------

decode_method(Payload) when byte_size(Payload) >= 4 ->
    [C1, C0, M1, M0] = erlang:binary_to_list(binary:part(Payload, 0, 4)),
    ClassId = (C1 bsl 8) bor C0,
    MethodId = (M1 bsl 8) bor M0,
    Args = binary:part(Payload, 4, byte_size(Payload) - 4),
    decode_method_args(ClassId, MethodId, Args);
decode_method(_) ->
    {unknown, 0, 0}.

%% Connection (class 10)
decode_method_args(10, 11, _Args) ->
    {connection_start_ok};
decode_method_args(10, 31, _Args) ->
    {connection_tune_ok};
decode_method_args(10, 40, Args) ->
    {VHost, _Rest} = read_shortstr(Args),
    {connection_open, VHost};
decode_method_args(10, 50, _Args) ->
    {connection_close};
decode_method_args(10, 51, _Args) ->
    {connection_close_ok};

%% Channel (class 20)
decode_method_args(20, 10, _Args) ->
    {channel_open};
decode_method_args(20, 40, _Args) ->
    {channel_close};
decode_method_args(20, 41, _Args) ->
    {channel_close_ok};

%% Exchange (class 40)
decode_method_args(40, 10, Args) ->
    {_Res1, R1} = read_u16(Args),
    {Exchange, R2} = read_shortstr(R1),
    {Type, R3} = read_shortstr(R2),
    {Flags, _R4} = read_u8(R3),
    NoWait = (Flags band 16) =/= 0,
    {exchange_declare, Exchange, Type, NoWait};

%% Queue (class 50)
decode_method_args(50, 10, Args) ->
    {_Res1, R1} = read_u16(Args),
    {Queue, R2} = read_shortstr(R1),
    {Flags, _R3} = read_u8(R2),
    NoWait = (Flags band 16) =/= 0,
    {queue_declare, Queue, NoWait};
decode_method_args(50, 20, Args) ->
    {_Res1, R1} = read_u16(Args),
    {Queue, R2} = read_shortstr(R1),
    {Exchange, R3} = read_shortstr(R2),
    {RoutingKey, R4} = read_shortstr(R3),
    {Flags, _R5} = read_u8(R4),
    NoWait = (Flags band 1) =/= 0,
    {queue_bind, Queue, Exchange, RoutingKey, NoWait};
decode_method_args(50, 30, Args) ->
    {_Res1, R1} = read_u16(Args),
    {Queue, R2} = read_shortstr(R1),
    {Flags, _R3} = read_u8(R2),
    NoWait = (Flags band 1) =/= 0,
    {queue_purge, Queue, NoWait};
decode_method_args(50, 40, Args) ->
    {_Res1, R1} = read_u16(Args),
    {Queue, R2} = read_shortstr(R1),
    {Flags, _R3} = read_u8(R2),
    NoWait = (Flags band 4) =/= 0,
    {queue_delete, Queue, NoWait};

%% Basic (class 60)
decode_method_args(60, 20, Args) ->
    {_Res1, R1} = read_u16(Args),
    {Queue, R2} = read_shortstr(R1),
    {ConsumerTag, R3} = read_shortstr(R2),
    {Flags, _R4} = read_u8(R3),
    NoAck = (Flags band 2) =/= 0,
    NoWait = (Flags band 8) =/= 0,
    {basic_consume, Queue, ConsumerTag, NoAck, NoWait};
decode_method_args(60, 40, Args) ->
    {_Res1, R1} = read_u16(Args),
    {Exchange, R2} = read_shortstr(R1),
    {RoutingKey, _R3} = read_shortstr(R2),
    {basic_publish, Exchange, RoutingKey};
decode_method_args(60, 70, Args) ->
    {_Res1, R1} = read_u16(Args),
    {Queue, R2} = read_shortstr(R1),
    {Flags, _R3} = read_u8(R2),
    NoAck = (Flags band 1) =/= 0,
    {basic_get, Queue, NoAck};
decode_method_args(60, 80, Args) ->
    {DeliveryTag, R1} = read_u64(Args),
    {Flags, _R2} = read_u8(R1),
    Multiple = (Flags band 1) =/= 0,
    {basic_ack, DeliveryTag, Multiple};
decode_method_args(60, 120, Args) ->
    {DeliveryTag, R1} = read_u64(Args),
    {Flags, _R2} = read_u8(R1),
    Multiple = (Flags band 1) =/= 0,
    Requeue = (Flags band 2) =/= 0,
    {basic_nack, DeliveryTag, Multiple, Requeue};

decode_method_args(ClassId, MethodId, _Args) ->
    {unknown, ClassId, MethodId}.

%% ---------------------------------------------------------------------------
%% Frame & Method Encoders
%% ---------------------------------------------------------------------------

encode_frame(Type, Channel, Payload) ->
    PayloadBin = erlang:iolist_to_binary(Payload),
    Size = byte_size(PayloadBin),
    erlang:iolist_to_binary([
        Type,
        u16(Channel),
        u32(Size),
        PayloadBin,
        ?FRAME_END
    ]).

encode_method(Channel, ClassId, MethodId) ->
    encode_method(Channel, ClassId, MethodId, <<>>).

encode_method(Channel, ClassId, MethodId, Args) ->
    encode_frame(?FRAME_METHOD, Channel, [u16(ClassId), u16(MethodId), Args]).

encode_content_header(Channel, ClassId, BodySize) ->
    %% ClassId:16, Weight=0:16, BodySize:64, PropertyFlags=0:16
    encode_frame(?FRAME_HEADER, Channel, [u16(ClassId), u16(0), u64(BodySize), u16(0)]).

encode_content_body(Channel, Body) ->
    encode_frame(?FRAME_BODY, Channel, Body).

%% Connection methods (channel 0)
encode_connection_start() ->
    %% version_major=0, version_minor=9, server_props=empty table (0 len),
    %% mechanisms="PLAIN", locales="en_US"
    Args = [
        0, 9,
        u32(0),
        longstr(<<"PLAIN">>),
        longstr(<<"en_US">>)
    ],
    encode_method(0, 10, 10, Args).

encode_connection_tune() ->
    %% channel_max=2047, frame_max=131072, heartbeat=0
    Args = [u16(2047), u32(131072), u16(0)],
    encode_method(0, 10, 30, Args).

encode_connection_open_ok() ->
    encode_method(0, 10, 41, [shortstr(<<>>)]).

encode_connection_close_ok() ->
    encode_method(0, 10, 51, <<>>).

%% Channel methods
encode_channel_open_ok(Channel) ->
    encode_method(Channel, 20, 11, [longstr(<<>>)]).

encode_channel_close_ok(Channel) ->
    encode_method(Channel, 20, 41, <<>>).

%% Exchange methods
encode_exchange_declare_ok(Channel) ->
    encode_method(Channel, 40, 11, <<>>).

%% Queue methods
encode_queue_declare_ok(Channel, QueueName, MsgCount, ConsumerCount) ->
    Args = [shortstr(QueueName), u32(MsgCount), u32(ConsumerCount)],
    encode_method(Channel, 50, 11, Args).

encode_queue_bind_ok(Channel) ->
    encode_method(Channel, 50, 21, <<>>).

encode_queue_purge_ok(Channel, MsgCount) ->
    encode_method(Channel, 50, 31, [u32(MsgCount)]).

encode_queue_delete_ok(Channel, MsgCount) ->
    encode_method(Channel, 50, 41, [u32(MsgCount)]).

%% Basic methods
encode_basic_consume_ok(Channel, ConsumerTag) ->
    encode_method(Channel, 60, 21, [shortstr(ConsumerTag)]).

encode_basic_deliver(Channel, ConsumerTag, DeliveryTag, Redelivered, Exchange, RoutingKey) ->
    RedelByte = case Redelivered of true -> 1; false -> 0 end,
    Args = [
        shortstr(ConsumerTag),
        u64(DeliveryTag),
        RedelByte,
        shortstr(Exchange),
        shortstr(RoutingKey)
    ],
    encode_method(Channel, 60, 60, Args).

encode_basic_get_ok(Channel, DeliveryTag, Redelivered, Exchange, RoutingKey, MsgCount) ->
    RedelByte = case Redelivered of true -> 1; false -> 0 end,
    Args = [
        u64(DeliveryTag),
        RedelByte,
        shortstr(Exchange),
        shortstr(RoutingKey),
        u32(MsgCount)
    ],
    encode_method(Channel, 60, 71, Args).

encode_basic_get_empty(Channel) ->
    encode_method(Channel, 60, 72, [shortstr(<<>>)]).

%% ---------------------------------------------------------------------------
%% Binary Primitives (big-endian, zero bit-syntax edge cases)
%% ---------------------------------------------------------------------------

u16(N) ->
    [(N bsr 8) band 255, N band 255].

u32(N) ->
    [
        (N bsr 24) band 255,
        (N bsr 16) band 255,
        (N bsr 8) band 255,
        N band 255
    ].

u64(N) ->
    [
        (N bsr 56) band 255,
        (N bsr 48) band 255,
        (N bsr 40) band 255,
        (N bsr 32) band 255,
        (N bsr 24) band 255,
        (N bsr 16) band 255,
        (N bsr 8) band 255,
        N band 255
    ].

shortstr(Bin) ->
    [byte_size(Bin) band 255, Bin].

longstr(Bin) ->
    [u32(byte_size(Bin)), Bin].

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

read_u64(Bin) when byte_size(Bin) >= 8 ->
    [B7, B6, B5, B4, B3, B2, B1, B0] = erlang:binary_to_list(binary:part(Bin, 0, 8)),
    Val =
        (B7 bsl 56) bor (B6 bsl 48) bor (B5 bsl 40) bor (B4 bsl 32) bor
        (B3 bsl 24) bor (B2 bsl 16) bor (B1 bsl 8) bor B0,
    {Val, binary:part(Bin, 8, byte_size(Bin) - 8)};
read_u64(Bin) ->
    {0, Bin}.

read_shortstr(Bin) when byte_size(Bin) >= 1 ->
    [Len] = erlang:binary_to_list(binary:part(Bin, 0, 1)),
    case byte_size(Bin) >= 1 + Len of
        true ->
            Str = binary:part(Bin, 1, Len),
            Rest = binary:part(Bin, 1 + Len, byte_size(Bin) - 1 - Len),
            {Str, Rest};
        false ->
            {<<>>, <<>>}
    end;
read_shortstr(_) ->
    {<<>>, <<>>}.
