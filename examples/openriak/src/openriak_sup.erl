-module(openriak_sup).

-behaviour(supervisor).

-export([start_link/0, init/1]).

start_link() ->
    supervisor:start_link({local, ?MODULE}, ?MODULE, []).

init([]) ->
    ets:new(openriak_stats, [named_table, public, set]),
    ets:insert(openriak_stats, {puts, 0}),
    ets:insert(openriak_stats, {gets, 0}),
    ets:insert(openriak_stats, {deletes, 0}),

    SupFlags = #{
        strategy => one_for_one,
        intensity => 10,
        period => 10
    },
    Children = build_children(openriak_ring:all_indices()),
    {ok, {SupFlags, Children}}.

build_children([]) ->
    [];
build_children([Idx | Rest]) ->
    Spec = #{
        id => openriak_ring:vnode_name(Idx),
        start => {openriak_vnode, start_link, [Idx]},
        restart => permanent,
        shutdown => 5000,
        type => worker,
        modules => [openriak_vnode]
    },
    [Spec | build_children(Rest)].
