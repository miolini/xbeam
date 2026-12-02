-module(rabbit_queue_mgr).

-behaviour(gen_server).

-export([start_link/0, declare/1, lookup/1, delete/1, list_queues/0, cancel_all_for_conn/1]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2, terminate/2, code_change/3]).

start_link() ->
    gen_server:start_link({local, ?MODULE}, ?MODULE, [], []).

declare(Name) ->
    gen_server:call(?MODULE, {declare, Name}).

lookup(Name) ->
    case ets:lookup(rabbit_queues, Name) of
        [{Name, Pid}] -> {ok, Pid};
        [] -> not_found
    end.

delete(Name) ->
    gen_server:call(?MODULE, {delete, Name}).

list_queues() ->
    All = ets:tab2list(rabbit_queues),
    collect_infos(All, []).

cancel_all_for_conn(ConnPid) ->
    All = ets:tab2list(rabbit_queues),
    cancel_loop(All, ConnPid).

init([]) ->
    ets:new(rabbit_queues, [named_table, public, set]),
    {ok, #{gen_seq => 1}}.

handle_call({declare, <<>>}, _From, #{gen_seq := Seq} = State) ->
    Name = erlang:iolist_to_binary([<<"amq.gen-">>, erlang:integer_to_binary(Seq)]),
    {ok, Pid} = rabbit_queue:start_link(Name),
    ets:insert(rabbit_queues, {Name, Pid}),
    {reply, {ok, Name, Pid}, State#{gen_seq => Seq + 1}};

handle_call({declare, Name}, _From, State) ->
    case ets:lookup(rabbit_queues, Name) of
        [{Name, Pid}] ->
            {reply, {ok, Name, Pid}, State};
        [] ->
            {ok, Pid} = rabbit_queue:start_link(Name),
            ets:insert(rabbit_queues, {Name, Pid}),
            {reply, {ok, Name, Pid}, State}
    end;

handle_call({delete, Name}, _From, State) ->
    case ets:lookup(rabbit_queues, Name) of
        [{Name, Pid}] ->
            ets:delete(rabbit_queues, Name),
            Count = rabbit_queue:stop(Pid),
            {reply, {ok, Count}, State};
        [] ->
            {reply, {ok, 0}, State}
    end;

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

collect_infos([], Acc) ->
    Acc;
collect_infos([{_Name, Pid} | Rest], Acc) ->
    Info = rabbit_queue:info(Pid),
    collect_infos(Rest, [Info | Acc]).

cancel_loop([], _ConnPid) ->
    ok;
cancel_loop([{_Name, Pid} | Rest], ConnPid) ->
    rabbit_queue:cancel_consumer(Pid, ConnPid),
    cancel_loop(Rest, ConnPid).
