-module(emqx_broker).

-export([start/0, start/1, handle_client/1]).

-define(MQTT_PORT, 1883).

start() ->
    start(?MQTT_PORT).

start(Port) when is_integer(Port) ->
    {ok, SupPid} = emqx_sup:start_link(),
    Scheds = erlang:system_info(schedulers),
    Numa = erlang:system_info(numa_nodes),
    {ok, ListenSock} = gen_tcp:listen(Port, [binary, {active, false}, {reuseaddr, true}]),
    io:format("EMQX MQTT 3.1.1 Broker (sup=~p) listening on 0.0.0.0:~p (schedulers=~p, numa_nodes=~p)~n",
              [SupPid, Port, Scheds, Numa]),
    accept_loop(ListenSock).

accept_loop(ListenSock) ->
    case gen_tcp:accept(ListenSock, 0) of
        {ok, ClientSock} ->
            erlang:spawn(?MODULE, handle_client, [ClientSock]),
            accept_loop(ListenSock);
        {error, timeout} ->
            receive after 1 -> ok end,
            accept_loop(ListenSock);
        {error, _Reason} ->
            ok
    end.

handle_client(Socket) ->
    State = #{
        socket => Socket,
        buf => <<>>,
        client_id => <<>>,
        next_pid => 1
    },
    try
        client_loop(State)
    catch
        Class:Reason ->
            io:format("EMQX client error ~p:~p~n", [Class, Reason]),
            cleanup_client(Socket)
    end.

cleanup_client(Socket) ->
    emqx_router:unsubscribe_all(erlang:self()),
    gen_tcp:close(Socket).

client_loop(#{socket := Socket} = State0) ->
    State1 = drain_deliveries(State0),
    case gen_tcp:recv(Socket, 0, 0) of
        {ok, Chunk} ->
            #{buf := Buf} = State1,
            Buf2 = erlang:iolist_to_binary([Buf, Chunk]),
            case process_buffer(State1#{buf => Buf2}) of
                {continue, State2} ->
                    client_loop(State2);
                close ->
                    cleanup_client(Socket)
            end;
        {error, timeout} ->
            receive
                {mqtt_deliver, Topic, Payload, QoS, Retain} ->
                    State2 = send_deliver(Topic, Payload, QoS, Retain, State1),
                    client_loop(State2)
            after 1 ->
                client_loop(State1)
            end;
        {error, _Reason} ->
            cleanup_client(Socket)
    end.

drain_deliveries(State) ->
    receive
        {mqtt_deliver, Topic, Payload, QoS, Retain} ->
            State2 = send_deliver(Topic, Payload, QoS, Retain, State),
            drain_deliveries(State2)
    after 0 ->
        State
    end.

send_deliver(Topic, Payload, 0, Retain, #{socket := Socket} = State) ->
    Frame = emqx_packet:encode_publish(Topic, Payload, 0, Retain),
    gen_tcp:send(Socket, Frame),
    State;
send_deliver(Topic, Payload, QoS, Retain, #{socket := Socket, next_pid := Pid} = State) ->
    Frame = encode_qos_publish(Topic, Payload, QoS, Retain, Pid),
    gen_tcp:send(Socket, Frame),
    NextPid = case Pid >= 65535 of true -> 1; false -> Pid + 1 end,
    State#{next_pid => NextPid}.

encode_qos_publish(Topic, Payload, QoS, Retain, PacketId) ->
    RetBit = case Retain of true -> 1; false -> 0 end,
    HdrByte = (3 bsl 4) bor ((QoS band 3) bsl 1) bor RetBit,
    BodyBin = erlang:iolist_to_binary([
        (byte_size(Topic) bsr 8) band 255, byte_size(Topic) band 255, Topic,
        (PacketId bsr 8) band 255, PacketId band 255,
        Payload
    ]),
    erlang:iolist_to_binary([HdrByte, encode_var_len(byte_size(BodyBin)), BodyBin]).

encode_var_len(0) -> [0];
encode_var_len(N) ->
    B = N rem 128,
    Next = N div 128,
    case Next > 0 of
        true -> [B bor 128 | encode_var_len(Next)];
        false -> [B]
    end.

process_buffer(#{buf := Buf} = State) ->
    case emqx_packet:decode(Buf) of
        incomplete ->
            {continue, State};
        {error, _Reason} ->
            close;
        {ok, Packet, Rest} ->
            case handle_packet(Packet, State#{buf => Rest}) of
                {continue, State2} ->
                    process_buffer(State2);
                close ->
                    close
            end
    end.

handle_packet({connect, _Proto, _Level, _Clean, _KA, ClientId}, #{socket := Socket} = State) ->
    ets:update_counter(emqx_stats, clients, 1),
    gen_tcp:send(Socket, emqx_packet:encode_connack(false, 0)),
    {continue, State#{client_id => ClientId}};

handle_packet({publish, Topic, QoS, Retain, _Dup, PacketId, Payload}, #{socket := Socket} = State) ->
    ok = emqx_router:publish(Topic, Payload, QoS, Retain),
    case QoS of
        1 -> gen_tcp:send(Socket, emqx_packet:encode_puback(PacketId));
        _ -> ok
    end,
    {continue, State};

handle_packet({puback, _PacketId}, State) ->
    {continue, State};

handle_packet({subscribe, PacketId, Filters}, #{socket := Socket} = State) ->
    {ok, Granted, RetainedMsgs} = emqx_router:subscribe(erlang:self(), Filters),
    gen_tcp:send(Socket, emqx_packet:encode_suback(PacketId, Granted)),
    State2 = send_retained_list(RetainedMsgs, State),
    {continue, State2};

handle_packet({unsubscribe, PacketId, Filters}, #{socket := Socket} = State) ->
    ok = emqx_router:unsubscribe(erlang:self(), Filters),
    gen_tcp:send(Socket, emqx_packet:encode_unsuback(PacketId)),
    {continue, State};

handle_packet(pingreq, #{socket := Socket} = State) ->
    gen_tcp:send(Socket, emqx_packet:encode_pingresp()),
    {continue, State};

handle_packet(disconnect, _State) ->
    close;

handle_packet(_Other, State) ->
    {continue, State}.

send_retained_list([], State) ->
    State;
send_retained_list([{Topic, Payload, QoS} | Rest], State) ->
    State2 = send_deliver(Topic, Payload, QoS, true, State),
    send_retained_list(Rest, State2).
