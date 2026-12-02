-module(rabbit_queue).

-behaviour(gen_server).

-export([
    start_link/1,
    publish/2,
    basic_get/2,
    basic_consume/5,
    cancel_consumer/2,
    ack/3,
    nack/4,
    purge/1,
    info/1,
    stop/1
]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2, terminate/2, code_change/3]).

start_link(Name) ->
    gen_server:start_link(?MODULE, [Name], []).

publish(Pid, Msg) ->
    gen_server:call(Pid, {publish, Msg}).

basic_get(Pid, NoAck) ->
    gen_server:call(Pid, {basic_get, NoAck}).

basic_consume(Pid, ConsumerTag, Channel, ConnPid, NoAck) ->
    gen_server:call(Pid, {basic_consume, ConsumerTag, Channel, ConnPid, NoAck}).

cancel_consumer(Pid, ConnPid) ->
    gen_server:cast(Pid, {cancel_consumer, ConnPid}).

ack(Pid, DeliveryTag, Multiple) ->
    gen_server:call(Pid, {ack, DeliveryTag, Multiple}).

nack(Pid, DeliveryTag, Multiple, Requeue) ->
    gen_server:call(Pid, {nack, DeliveryTag, Multiple, Requeue}).

purge(Pid) ->
    gen_server:call(Pid, purge).

info(Pid) ->
    gen_server:call(Pid, info).

stop(Pid) ->
    gen_server:call(Pid, stop).

init([Name]) ->
    State = #{
        name => Name,
        ready => queue:new(),
        unacked => #{},
        consumers => [],
        next_tag => 1
    },
    {ok, State}.

handle_call({publish, Msg}, _From, State) ->
    ets:update_counter(rabbit_stats, published, 1),
    #{ready := Ready, consumers := Consumers} = State,
    case Consumers of
        [{CTag, Chan, ConnPid, NoAck} | RestConsumers] ->
            State1 = deliver_to_consumer(Msg, CTag, Chan, ConnPid, NoAck, State),
            %% Round-robin consumers
            State2 = State1#{consumers => RestConsumers ++ [{CTag, Chan, ConnPid, NoAck}]},
            {reply, ok, State2};
        [] ->
            Ready2 = queue:in(Msg, Ready),
            {reply, ok, State#{ready => Ready2}}
    end;

handle_call({basic_get, NoAck}, _From, State) ->
    #{ready := Ready, unacked := Unacked, next_tag := Tag} = State,
    case queue:out(Ready) of
        {empty, _} ->
            {reply, empty, State};
        {{value, Msg}, Ready2} ->
            ets:update_counter(rabbit_stats, delivered, 1),
            Unacked2 = case NoAck of
                true -> Unacked;
                false -> maps:put(Tag, Msg, Unacked)
            end,
            RemCount = queue:len(Ready2),
            State2 = State#{ready => Ready2, unacked => Unacked2, next_tag => Tag + 1},
            {reply, {ok, Tag, Msg, RemCount}, State2}
    end;

handle_call({basic_consume, CTag, Chan, ConnPid, NoAck}, _From, State) ->
    #{consumers := Consumers} = State,
    Consumer = {CTag, Chan, ConnPid, NoAck},
    State1 = State#{consumers => Consumers ++ [Consumer]},
    State2 = flush_ready_to_consumers(State1),
    {reply, ok, State2};

handle_call({ack, DeliveryTag, Multiple}, _From, State) ->
    #{unacked := Unacked} = State,
    {Unacked2, AckedCount} = remove_unacked(Unacked, DeliveryTag, Multiple),
    case AckedCount > 0 of
        true -> ets:update_counter(rabbit_stats, acked, AckedCount);
        false -> ok
    end,
    {reply, ok, State#{unacked => Unacked2}};

handle_call({nack, DeliveryTag, Multiple, Requeue}, _From, State) ->
    #{ready := Ready, unacked := Unacked} = State,
    {Unacked2, RemovedMsgs} = take_unacked(Unacked, DeliveryTag, Multiple),
    Ready2 = case Requeue of
        true -> requeue_front(RemovedMsgs, Ready);
        false -> Ready
    end,
    State1 = State#{ready => Ready2, unacked => Unacked2},
    State2 = flush_ready_to_consumers(State1),
    {reply, ok, State2};

handle_call(purge, _From, State) ->
    #{ready := Ready} = State,
    Count = queue:len(Ready),
    {reply, Count, State#{ready => queue:new()}};

handle_call(info, _From, State) ->
    #{name := Name, ready := Ready, unacked := Unacked, consumers := Consumers} = State,
    Info = #{
        name => Name,
        messages_ready => queue:len(Ready),
        messages_unacked => maps:size(Unacked),
        consumers => length(Consumers)
    },
    {reply, Info, State};

handle_call(stop, _From, State) ->
    #{ready := Ready} = State,
    Count = queue:len(Ready),
    {stop, normal, Count, State};

handle_call(_Other, _From, State) ->
    {reply, {error, unknown}, State}.

handle_cast({cancel_consumer, ConnPid}, State) ->
    #{consumers := Consumers} = State,
    Consumers2 = filter_consumers(Consumers, ConnPid),
    {noreply, State#{consumers => Consumers2}};

handle_cast(_Msg, State) ->
    {noreply, State}.

handle_info(_Info, State) ->
    {noreply, State}.

terminate(_Reason, _State) ->
    ok.

code_change(_OldVsn, State, _Extra) ->
    {ok, State}.

%% ---------------------------------------------------------------------------
%% Internal Helpers
%% ---------------------------------------------------------------------------

deliver_to_consumer(Msg, CTag, Chan, ConnPid, NoAck, State) ->
    #{unacked := Unacked, next_tag := Tag} = State,
    ets:update_counter(rabbit_stats, delivered, 1),
    Unacked2 = case NoAck of
        true -> Unacked;
        false -> maps:put(Tag, Msg, Unacked)
    end,
    ConnPid ! {amqp_deliver, Chan, CTag, Tag, Msg, erlang:self()},
    State#{unacked => Unacked2, next_tag => Tag + 1}.

flush_ready_to_consumers(#{consumers := []} = State) ->
    State;
flush_ready_to_consumers(#{ready := Ready, consumers := [{CTag, Chan, ConnPid, NoAck} | Rest]} = State) ->
    case queue:out(Ready) of
        {empty, _} ->
            State;
        {{value, Msg}, Ready2} ->
            State1 = State#{ready => Ready2, consumers => Rest ++ [{CTag, Chan, ConnPid, NoAck}]},
            State2 = deliver_to_consumer(Msg, CTag, Chan, ConnPid, NoAck, State1),
            flush_ready_to_consumers(State2)
    end.

remove_unacked(Unacked, DeliveryTag, false) ->
    case maps:is_key(DeliveryTag, Unacked) of
        true -> {maps:remove(DeliveryTag, Unacked), 1};
        false -> {Unacked, 0}
    end;
remove_unacked(Unacked, DeliveryTag, true) ->
    Pairs = maps:to_list(Unacked),
    remove_le(Pairs, DeliveryTag, #{}, 0).

remove_le([], _Tag, Acc, Count) ->
    {Acc, Count};
remove_le([{K, _V} | Rest], Tag, Acc, Count) when K =< Tag ->
    remove_le(Rest, Tag, Acc, Count + 1);
remove_le([{K, V} | Rest], Tag, Acc, Count) ->
    remove_le(Rest, Tag, maps:put(K, V, Acc), Count).

take_unacked(Unacked, DeliveryTag, false) ->
    case maps:find(DeliveryTag, Unacked) of
        {ok, Msg} -> {maps:remove(DeliveryTag, Unacked), [Msg]};
        error -> {Unacked, []}
    end;
take_unacked(Unacked, DeliveryTag, true) ->
    Pairs = maps:to_list(Unacked),
    take_le(Pairs, DeliveryTag, #{}, []).

take_le([], _Tag, Acc, Msgs) ->
    {Acc, Msgs};
take_le([{K, V} | Rest], Tag, Acc, Msgs) when K =< Tag ->
    take_le(Rest, Tag, Acc, [V | Msgs]);
take_le([{K, V} | Rest], Tag, Acc, Msgs) ->
    take_le(Rest, Tag, maps:put(K, V, Acc), Msgs).

requeue_front([], Ready) ->
    Ready;
requeue_front([Msg | Rest], Ready) ->
    Msg2 = Msg#{redelivered => true},
    requeue_front(Rest, queue:in_r(Msg2, Ready)).

filter_consumers([], _ConnPid) ->
    [];
filter_consumers([{_CT, _Ch, ConnPid, _NA} | Rest], ConnPid) ->
    filter_consumers(Rest, ConnPid);
filter_consumers([C | Rest], ConnPid) ->
    [C | filter_consumers(Rest, ConnPid)].
