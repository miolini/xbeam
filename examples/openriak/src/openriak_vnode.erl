-module(openriak_vnode).

-behaviour(gen_server).

-export([start_link/1]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2, terminate/2, code_change/3]).

start_link(Idx) ->
    Name = openriak_ring:vnode_name(Idx),
    gen_server:start_link({local, Name}, ?MODULE, [Idx], []).

init([Idx]) ->
    Tab = ets:new(openriak_vnode_data, [set]),
    {ok, #{idx => Idx, table => Tab}}.

handle_call({put, Bucket, Key, Val, VClock}, _From, #{table := Tab} = State) ->
    BKey = {Bucket, Key},
    case ets:lookup(Tab, BKey) of
        [{_, _OldVal, OldVC, _OldDel}] ->
            case openriak_vclock:dominates(OldVC, VClock) of
                true ->
                    ok;
                false ->
                    MergedVC = openriak_vclock:merge(OldVC, VClock),
                    ets:insert(Tab, {BKey, Val, MergedVC, false})
            end;
        [] ->
            ets:insert(Tab, {BKey, Val, VClock, false})
    end,
    {reply, ok, State};

handle_call({get, Bucket, Key}, _From, #{table := Tab} = State) ->
    case ets:lookup(Tab, {Bucket, Key}) of
        [{_, Val, VC, false}] ->
            {reply, {ok, Val, VC}, State};
        [{_, _Val, VC, true}] ->
            {reply, {tombstone, VC}, State};
        [] ->
            {reply, not_found, State}
    end;

handle_call({delete, Bucket, Key, VClock}, _From, #{table := Tab} = State) ->
    BKey = {Bucket, Key},
    case ets:lookup(Tab, BKey) of
        [{_, _OldVal, OldVC, _OldDel}] ->
            case openriak_vclock:dominates(OldVC, VClock) of
                true ->
                    ok;
                false ->
                    MergedVC = openriak_vclock:merge(OldVC, VClock),
                    ets:insert(Tab, {BKey, <<>>, MergedVC, true})
            end;
        [] ->
            ets:insert(Tab, {BKey, <<>>, VClock, true})
    end,
    {reply, ok, State};

handle_call({list_keys, Bucket}, _From, #{table := Tab} = State) ->
    All = ets:tab2list(Tab),
    Keys = collect_bucket_keys(All, Bucket, []),
    {reply, {ok, Keys}, State};

handle_call(ping, _From, State) ->
    {reply, pong, State};

handle_call(_Other, _From, State) ->
    {reply, {error, unknown_request}, State}.

handle_cast({repair, Bucket, Key, Val, VClock, Deleted}, #{table := Tab} = State) ->
    BKey = {Bucket, Key},
    case ets:lookup(Tab, BKey) of
        [{_, _OldVal, OldVC, _OldDel}] ->
            case openriak_vclock:descends(OldVC, VClock) of
                true ->
                    ok;
                false ->
                    MergedVC = openriak_vclock:merge(OldVC, VClock),
                    ets:insert(Tab, {BKey, Val, MergedVC, Deleted})
            end;
        [] ->
            ets:insert(Tab, {BKey, Val, VClock, Deleted})
    end,
    {noreply, State};

handle_cast(_Msg, State) ->
    {noreply, State}.

handle_info(_Info, State) ->
    {noreply, State}.

terminate(_Reason, _State) ->
    ok.

code_change(_OldVsn, State, _Extra) ->
    {ok, State}.

collect_bucket_keys([], _Bucket, Acc) ->
    Acc;
collect_bucket_keys([{{Bucket, Key}, _Val, _VC, false} | Rest], Bucket, Acc) ->
    collect_bucket_keys(Rest, Bucket, [Key | Acc]);
collect_bucket_keys([_ | Rest], Bucket, Acc) ->
    collect_bucket_keys(Rest, Bucket, Acc).
