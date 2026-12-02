-module(rabbit_exchange).

-behaviour(gen_server).

-export([start_link/0, declare/2, bind/3, route/2, list_exchanges/0, topic_match/2]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2, terminate/2, code_change/3]).

start_link() ->
    gen_server:start_link({local, ?MODULE}, ?MODULE, [], []).

declare(Name, Type) ->
    gen_server:call(?MODULE, {declare, Name, Type}).

bind(Exchange, Queue, RoutingKey) ->
    gen_server:call(?MODULE, {bind, Exchange, Queue, RoutingKey}).

route(Exchange, RoutingKey) ->
    gen_server:call(?MODULE, {route, Exchange, RoutingKey}).

list_exchanges() ->
    gen_server:call(?MODULE, list_exchanges).

init([]) ->
    ets:new(rabbit_exchanges, [named_table, public, set]),
    ets:new(rabbit_bindings, [named_table, public, bag]),
    ets:insert(rabbit_exchanges, {<<>>, <<"direct">>}),
    ets:insert(rabbit_exchanges, {<<"amq.direct">>, <<"direct">>}),
    ets:insert(rabbit_exchanges, {<<"amq.fanout">>, <<"fanout">>}),
    ets:insert(rabbit_exchanges, {<<"amq.topic">>, <<"topic">>}),
    {ok, #{}}.

handle_call({declare, Name, Type}, _From, State) ->
    ets:insert(rabbit_exchanges, {Name, Type}),
    {reply, ok, State};

handle_call({bind, Exchange, Queue, RoutingKey}, _From, State) ->
    ets:insert(rabbit_bindings, {Exchange, Queue, RoutingKey}),
    {reply, ok, State};

handle_call({route, <<>>, RoutingKey}, _From, State) ->
    %% Default exchange routes directly to queue named RoutingKey
    {reply, [RoutingKey], State};

handle_call({route, Exchange, RoutingKey}, _From, State) ->
    Queues = case ets:lookup(rabbit_exchanges, Exchange) of
        [{Exchange, Type}] ->
            Bindings = ets:lookup(rabbit_bindings, Exchange),
            Matched = match_bindings(Type, RoutingKey, Bindings, []),
            lists:usort(Matched);
        [] ->
            []
    end,
    {reply, Queues, State};

handle_call(list_exchanges, _From, State) ->
    All = ets:tab2list(rabbit_exchanges),
    {reply, All, State};

handle_call(_Other, _From, State) ->
    {reply, {error, unknown}, State}.

handle_cast(_Msg, State) ->
    {noreply, State}.

handle_info(_Info, State) ->
    {noreply, State}.

terminate(_Reason, _State) ->
    ok.

code_change(_OldVsn, State, _Extra) ->
    {ok, State}.

%% ---------------------------------------------------------------------------
%% Exchange Routing Logic (direct, fanout, topic)
%% ---------------------------------------------------------------------------

match_bindings(_Type, _RK, [], Acc) ->
    Acc;
match_bindings(<<"fanout">>, RK, [{_Ex, Queue, _BindKey} | Rest], Acc) ->
    match_bindings(<<"fanout">>, RK, Rest, [Queue | Acc]);
match_bindings(<<"direct">>, RK, [{_Ex, Queue, BindKey} | Rest], Acc) ->
    case BindKey =:= RK of
        true -> match_bindings(<<"direct">>, RK, Rest, [Queue | Acc]);
        false -> match_bindings(<<"direct">>, RK, Rest, Acc)
    end;
match_bindings(<<"topic">>, RK, [{_Ex, Queue, Pattern} | Rest], Acc) ->
    case topic_match(Pattern, RK) of
        true -> match_bindings(<<"topic">>, RK, Rest, [Queue | Acc]);
        false -> match_bindings(<<"topic">>, RK, Rest, Acc)
    end;
match_bindings(Other, RK, [_ | Rest], Acc) ->
    match_bindings(Other, RK, Rest, Acc).

%% AMQP topic wildcard matching: '*' = 1 word, '#' = 0 or more words
topic_match(Pattern, RoutingKey) ->
    PatWords = split_dot(Pattern),
    KeyWords = split_dot(RoutingKey),
    match_words(PatWords, KeyWords).

split_dot(<<>>) ->
    [];
split_dot(Bin) ->
    case binary:split(Bin, <<".">>) of
        [H, T] -> [H | split_dot(T)];
        [Only] -> [Only]
    end.

match_words([], []) ->
    true;
match_words([<<"#">>], _Keys) ->
    true;
match_words([<<"#">> | PatRest], []) ->
    match_words(PatRest, []);
match_words([<<"#">> | PatRest], [_K | KeyRest] = Keys) ->
    match_words(PatRest, Keys) orelse match_words([<<"#">> | PatRest], KeyRest);
match_words([<<"*">> | PatRest], [_K | KeyRest]) ->
    match_words(PatRest, KeyRest);
match_words([W | PatRest], [W | KeyRest]) ->
    match_words(PatRest, KeyRest);
match_words(_, _) ->
    false.
