-module(emqx_sup).

-behaviour(supervisor).

-export([start_link/0, init/1]).

start_link() ->
    supervisor:start_link({local, ?MODULE}, ?MODULE, []).

init([]) ->
    ets:new(emqx_stats, [named_table, public, set]),
    ets:insert(emqx_stats, {clients, 0}),
    ets:insert(emqx_stats, {published, 0}),
    ets:insert(emqx_stats, {delivered, 0}),
    ets:insert(emqx_stats, {retained, 0}),

    SupFlags = #{
        strategy => one_for_one,
        intensity => 10,
        period => 10
    },
    Children = [
        #{
            id => emqx_router,
            start => {emqx_router, start_link, []},
            restart => permanent,
            shutdown => 5000,
            type => worker,
            modules => [emqx_router]
        }
    ],
    {ok, {SupFlags, Children}}.
