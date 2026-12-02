-module(emqx_router).

-behaviour(gen_server).

-export([
    start_link/0,
    subscribe/2,
    unsubscribe/2,
    unsubscribe_all/1,
    publish/4,
    topic_match/2
]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2, terminate/2, code_change/3]).

start_link() ->
    gen_server:start_link({local, ?MODULE}, ?MODULE, [], []).

subscribe(Pid, Filters) ->
    gen_server:call(?MODULE, {subscribe, Pid, Filters}).

unsubscribe(Pid, Filters) ->
    gen_server:call(?MODULE, {unsubscribe, Pid, Filters}).

unsubscribe_all(Pid) ->
    gen_server:cast(?MODULE, {unsubscribe_all, Pid}).

publish(Topic, Payload, QoS, Retain) ->
    gen_server:call(?MODULE, {publish, Topic, Payload, QoS, Retain}).

init([]) ->
    ets:new(emqx_subs, [named_table, public, bag]),
    ets:new(emqx_retained, [named_table, public, set]),
    {ok, #{}}.

handle_call({subscribe, Pid, Filters}, _From, State) ->
    insert_subs(Pid, Filters),
    RetainedAll = ets:tab2list(emqx_retained),
    MatchedRetained = collect_retained(Filters, RetainedAll, []),
    Granted = [min_qos(Q) || {_F, Q} <- Filters],
    {reply, {ok, Granted, MatchedRetained}, State};

handle_call({unsubscribe, Pid, Filters}, _From, State) ->
    remove_subs(Pid, Filters),
    {reply, ok, State};

handle_call({publish, Topic, Payload, QoS, Retain}, _From, State) ->
    ets:update_counter(emqx_stats, published, 1),
    case Retain of
        true ->
            case Payload of
                <<>> ->
                    ets:delete(emqx_retained, Topic);
                _ ->
                    ets:insert(emqx_retained, {Topic, Payload, QoS}),
                    ets:update_counter(emqx_stats, retained, 1)
            end;
        false ->
            ok
    end,
    AllSubs = ets:tab2list(emqx_subs),
    Deliveries = match_subscribers(Topic, AllSubs, []),
    send_to_subscribers(Deliveries, Topic, Payload, QoS),
    {reply, ok, State};

handle_call(_Other, _From, State) ->
    {reply, {error, unknown}, State}.

handle_cast({unsubscribe_all, Pid}, State) ->
    AllSubs = ets:tab2list(emqx_subs),
    remove_all_for_pid(AllSubs, Pid),
    {noreply, State};

handle_cast(_Msg, State) ->
    {noreply, State}.

handle_info(_Info, State) ->
    {noreply, State}.

terminate(_Reason, _State) ->
    ok.

code_change(_OldVsn, State, _Extra) ->
    {ok, State}.

%% ---------------------------------------------------------------------------
%% Subscription & Retained Helpers
%% ---------------------------------------------------------------------------

min_qos(Q) when Q > 1 -> 1;
min_qos(Q) -> Q.

insert_subs(_Pid, []) ->
    ok;
insert_subs(Pid, [{Filter, QoS} | Rest]) ->
    ets:insert(emqx_subs, {Filter, Pid, min_qos(QoS)}),
    insert_subs(Pid, Rest).

remove_subs(_Pid, []) ->
    ok;
remove_subs(Pid, [Filter | Rest]) ->
    Existing = ets:lookup(emqx_subs, Filter),
    Kept = [Entry || {_F, P, _Q} = Entry <- Existing, P =/= Pid],
    ets:delete(emqx_subs, Filter),
    reinsert(Kept),
    remove_subs(Pid, Rest).

remove_all_for_pid([], _Pid) ->
    ok;
remove_all_for_pid([{Filter, Pid, _Q} | Rest], Pid) ->
    Existing = ets:lookup(emqx_subs, Filter),
    Kept = [Entry || {_F, P, _Q2} = Entry <- Existing, P =/= Pid],
    ets:delete(emqx_subs, Filter),
    reinsert(Kept),
    remove_all_for_pid(Rest, Pid);
remove_all_for_pid([_ | Rest], Pid) ->
    remove_all_for_pid(Rest, Pid).

reinsert([]) ->
    ok;
reinsert([Entry | Rest]) ->
    ets:insert(emqx_subs, Entry),
    reinsert(Rest).

collect_retained([], _Retained, Acc) ->
    lists:reverse(Acc);
collect_retained([{Filter, SubQoS} | Rest], Retained, Acc) ->
    Acc2 = collect_retained_for_filter(Filter, min_qos(SubQoS), Retained, Acc),
    collect_retained(Rest, Retained, Acc2).

collect_retained_for_filter(_Filter, _SubQoS, [], Acc) ->
    Acc;
collect_retained_for_filter(Filter, SubQoS, [{Topic, Payload, RetQoS} | Rest], Acc) ->
    case topic_match(Filter, Topic) of
        true ->
            EffQoS = case RetQoS < SubQoS of true -> RetQoS; false -> SubQoS end,
            collect_retained_for_filter(Filter, SubQoS, Rest, [{Topic, Payload, EffQoS} | Acc]);
        false ->
            collect_retained_for_filter(Filter, SubQoS, Rest, Acc)
    end.

match_subscribers(_Topic, [], Acc) ->
    Acc;
match_subscribers(Topic, [{Filter, Pid, SubQoS} | Rest], Acc) ->
    case topic_match(Filter, Topic) of
        true ->
            match_subscribers(Topic, Rest, upsert_sub(Pid, SubQoS, Acc));
        false ->
            match_subscribers(Topic, Rest, Acc)
    end.

upsert_sub(Pid, QoS, []) ->
    [{Pid, QoS}];
upsert_sub(Pid, QoS, [{Pid, PrevQ} | Rest]) ->
    MaxQ = case QoS > PrevQ of true -> QoS; false -> PrevQ end,
    [{Pid, MaxQ} | Rest];
upsert_sub(Pid, QoS, [Head | Rest]) ->
    [Head | upsert_sub(Pid, QoS, Rest)].

send_to_subscribers([], _Topic, _Payload, _PubQoS) ->
    ok;
send_to_subscribers([{Pid, SubQoS} | Rest], Topic, Payload, PubQoS) ->
    EffQoS = case PubQoS < SubQoS of true -> PubQoS; false -> SubQoS end,
    ets:update_counter(emqx_stats, delivered, 1),
    Pid ! {mqtt_deliver, Topic, Payload, EffQoS, false},
    send_to_subscribers(Rest, Topic, Payload, PubQoS).

%% ---------------------------------------------------------------------------
%% MQTT 3.1.1 Wildcard Topic Matcher ('+' = 1 level, '#' = 0+ levels)
%% ---------------------------------------------------------------------------

topic_match(Filter, Topic) ->
    FLevels = split_slash(Filter),
    TLevels = split_slash(Topic),
    match_levels(FLevels, TLevels).

split_slash(Bin) ->
    case binary:split(Bin, <<"/">>) of
        [H, T] -> [H | split_slash(T)];
        [Only] -> [Only]
    end.

match_levels([<<"#">>], _TLevels) ->
    true;
match_levels([], []) ->
    true;
match_levels([<<"+">> | FRest], [_T | TRest]) ->
    match_levels(FRest, TRest);
match_levels([Level | FRest], [Level | TRest]) ->
    match_levels(FRest, TRest);
match_levels([Level, <<"#">>], [Level]) ->
    true;
match_levels(_, _) ->
    false.
