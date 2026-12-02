-module(openriak_coord).

-export([put/3, get/2, delete/2, list_keys/1, stats/0]).
-export([put_worker/6, get_worker/5, delete_worker/5]).

-define(N_VAL, 3).
-define(R_VAL, 2).
-define(W_VAL, 2).

%% Dynamo quorum PUT (N=3, W=2)
put(Bucket, Key, Val) ->
    Preflist = openriak_ring:preflist(Bucket, Key, ?N_VAL),
    [Primary | _] = Preflist,
    BaseVC = fetch_base_vclock(Primary, Bucket, Key),
    NewVC = openriak_vclock:increment(Primary, BaseVC),
    Ref = erlang:make_ref(),
    Self = erlang:self(),
    spawn_puts(Preflist, Self, Ref, Bucket, Key, Val, NewVC),
    ok = wait_acks(Ref, ?W_VAL),
    ets:update_counter(openriak_stats, puts, 1),
    {ok, NewVC}.

%% Dynamo quorum GET (N=3, R=2) with vclock reconciliation + async read-repair
get(Bucket, Key) ->
    Preflist = openriak_ring:preflist(Bucket, Key, ?N_VAL),
    Ref = erlang:make_ref(),
    Self = erlang:self(),
    spawn_gets(Preflist, Self, Ref, Bucket, Key),
    Replies = wait_replies(Ref, ?R_VAL, []),
    ets:update_counter(openriak_stats, gets, 1),
    case reconcile(Replies) of
        none ->
            not_found;
        {live, WinVal, WinVC} ->
            trigger_read_repair(Replies, Bucket, Key, WinVal, WinVC, false),
            {ok, WinVal, WinVC};
        {tombstone, WinVC} ->
            trigger_read_repair(Replies, Bucket, Key, <<>>, WinVC, true),
            not_found
    end.

%% Dynamo quorum DELETE (tombstone write across N=3, W=2)
delete(Bucket, Key) ->
    Preflist = openriak_ring:preflist(Bucket, Key, ?N_VAL),
    [Primary | _] = Preflist,
    BaseVC = fetch_base_vclock(Primary, Bucket, Key),
    DelVC = openriak_vclock:increment(Primary, BaseVC),
    Ref = erlang:make_ref(),
    Self = erlang:self(),
    spawn_deletes(Preflist, Self, Ref, Bucket, Key, DelVC),
    ok = wait_acks(Ref, ?W_VAL),
    ets:update_counter(openriak_stats, deletes, 1),
    ok.

%% Collect deduplicated live keys across all 16 vnodes
list_keys(Bucket) ->
    AllKeys = collect_all_vnode_keys(openriak_ring:all_indices(), Bucket, []),
    lists:usort(AllKeys).

%% Cluster & node statistics
stats() ->
    Alive = count_alive_vnodes(openriak_ring:all_indices(), 0),
    Puts = read_stat(puts),
    Gets = read_stat(gets),
    Deletes = read_stat(deletes),
    Scheds = erlang:system_info(schedulers),
    Numa = erlang:system_info(numa_nodes),
    [
        {<<"node">>, <<"openriak@xbeam">>},
        {<<"vm">>, <<"xbeam">>},
        {<<"ring_size">>, openriak_ring:ring_size()},
        {<<"n_val">>, ?N_VAL},
        {<<"r_val">>, ?R_VAL},
        {<<"w_val">>, ?W_VAL},
        {<<"vnodes_alive">>, Alive},
        {<<"puts">>, Puts},
        {<<"gets">>, Gets},
        {<<"deletes">>, Deletes},
        {<<"schedulers">>, Scheds},
        {<<"numa_nodes">>, Numa}
    ].

%% ---------------------------------------------------------------------------
%% Internal helpers
%% ---------------------------------------------------------------------------

fetch_base_vclock(PrimaryIdx, Bucket, Key) ->
    VNode = openriak_ring:vnode_name(PrimaryIdx),
    case gen_server:call(VNode, {get, Bucket, Key}) of
        {ok, _Val, VC} -> VC;
        {tombstone, VC} -> VC;
        not_found -> openriak_vclock:fresh()
    end.

spawn_puts([], _Parent, _Ref, _Bucket, _Key, _Val, _VC) ->
    ok;
spawn_puts([Idx | Rest], Parent, Ref, Bucket, Key, Val, VC) ->
    erlang:spawn(?MODULE, put_worker, [Idx, Parent, Ref, Bucket, Key, {Val, VC}]),
    spawn_puts(Rest, Parent, Ref, Bucket, Key, Val, VC).

put_worker(Idx, Parent, Ref, Bucket, Key, {Val, VC}) ->
    VNode = openriak_ring:vnode_name(Idx),
    Res = gen_server:call(VNode, {put, Bucket, Key, Val, VC}),
    Parent ! {Ref, Res}.

spawn_gets([], _Parent, _Ref, _Bucket, _Key) ->
    ok;
spawn_gets([Idx | Rest], Parent, Ref, Bucket, Key) ->
    erlang:spawn(?MODULE, get_worker, [Idx, Parent, Ref, Bucket, Key]),
    spawn_gets(Rest, Parent, Ref, Bucket, Key).

get_worker(Idx, Parent, Ref, Bucket, Key) ->
    VNode = openriak_ring:vnode_name(Idx),
    Res = gen_server:call(VNode, {get, Bucket, Key}),
    Parent ! {Ref, Idx, Res}.

spawn_deletes([], _Parent, _Ref, _Bucket, _Key, _VC) ->
    ok;
spawn_deletes([Idx | Rest], Parent, Ref, Bucket, Key, VC) ->
    erlang:spawn(?MODULE, delete_worker, [Idx, Parent, Ref, Bucket, {Key, VC}]),
    spawn_deletes(Rest, Parent, Ref, Bucket, Key, VC).

delete_worker(Idx, Parent, Ref, Bucket, {Key, VC}) ->
    VNode = openriak_ring:vnode_name(Idx),
    Res = gen_server:call(VNode, {delete, Bucket, Key, VC}),
    Parent ! {Ref, Res}.

wait_acks(_Ref, 0) ->
    ok;
wait_acks(Ref, Rem) ->
    receive
        {Ref, ok} ->
            wait_acks(Ref, Rem - 1)
    after 5000 ->
        {error, timeout}
    end.

wait_replies(_Ref, 0, Acc) ->
    Acc;
wait_replies(Ref, Rem, Acc) ->
    receive
        {Ref, Idx, Reply} ->
            wait_replies(Ref, Rem - 1, [{Idx, Reply} | Acc])
    after 5000 ->
        Acc
    end.

%% Reconcile quorum replies by vector clock dominance (tie-break by total count)
reconcile(Replies) ->
    reconcile_loop(Replies, none).

reconcile_loop([], Best) ->
    Best;
reconcile_loop([{_Idx, not_found} | Rest], Best) ->
    reconcile_loop(Rest, Best);
reconcile_loop([{_Idx, {ok, Val, VC}} | Rest], Best) ->
    reconcile_loop(Rest, pick_newer(Best, {live, Val, VC}));
reconcile_loop([{_Idx, {tombstone, VC}} | Rest], Best) ->
    reconcile_loop(Rest, pick_newer(Best, {tombstone, VC})).

pick_newer(none, Cand) ->
    Cand;
pick_newer(Best, Cand) ->
    BestVC = entry_vc(Best),
    CandVC = entry_vc(Cand),
    case openriak_vclock:dominates(CandVC, BestVC) of
        true ->
            Cand;
        false ->
            case openriak_vclock:dominates(BestVC, CandVC) of
                true ->
                    Best;
                false ->
                    case openriak_vclock:total_count(CandVC) > openriak_vclock:total_count(BestVC) of
                        true -> Cand;
                        false -> Best
                    end
            end
    end.

entry_vc({live, _Val, VC}) -> VC;
entry_vc({tombstone, VC}) -> VC.

trigger_read_repair([], _Bucket, _Key, _Val, _WinVC, _Deleted) ->
    ok;
trigger_read_repair([{Idx, not_found} | Rest], Bucket, Key, Val, WinVC, Deleted) ->
    gen_server:cast(openriak_ring:vnode_name(Idx), {repair, Bucket, Key, Val, WinVC, Deleted}),
    trigger_read_repair(Rest, Bucket, Key, Val, WinVC, Deleted);
trigger_read_repair([{Idx, {ok, _V, VC}} | Rest], Bucket, Key, Val, WinVC, Deleted) ->
    case openriak_vclock:dominates(WinVC, VC) of
        true ->
            gen_server:cast(openriak_ring:vnode_name(Idx), {repair, Bucket, Key, Val, WinVC, Deleted});
        false ->
            ok
    end,
    trigger_read_repair(Rest, Bucket, Key, Val, WinVC, Deleted);
trigger_read_repair([{Idx, {tombstone, VC}} | Rest], Bucket, Key, Val, WinVC, Deleted) ->
    case openriak_vclock:dominates(WinVC, VC) of
        true ->
            gen_server:cast(openriak_ring:vnode_name(Idx), {repair, Bucket, Key, Val, WinVC, Deleted});
        false ->
            ok
    end,
    trigger_read_repair(Rest, Bucket, Key, Val, WinVC, Deleted).

collect_all_vnode_keys([], _Bucket, Acc) ->
    Acc;
collect_all_vnode_keys([Idx | Rest], Bucket, Acc) ->
    VNode = openriak_ring:vnode_name(Idx),
    {ok, Keys} = gen_server:call(VNode, {list_keys, Bucket}),
    collect_all_vnode_keys(Rest, Bucket, Keys ++ Acc).

count_alive_vnodes([], Acc) ->
    Acc;
count_alive_vnodes([Idx | Rest], Acc) ->
    case erlang:whereis(openriak_ring:vnode_name(Idx)) of
        undefined -> count_alive_vnodes(Rest, Acc);
        _Pid -> count_alive_vnodes(Rest, Acc + 1)
    end.

read_stat(Key) ->
    case ets:lookup(openriak_stats, Key) of
        [{Key, Val}] -> Val;
        _ -> 0
    end.
