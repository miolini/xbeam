-module(rabbit_sup).

-behaviour(supervisor).

-export([start_link/0, init/1]).

start_link() ->
    supervisor:start_link({local, ?MODULE}, ?MODULE, []).

init([]) ->
    ets:new(rabbit_stats, [named_table, public, set]),
    ets:insert(rabbit_stats, {published, 0}),
    ets:insert(rabbit_stats, {delivered, 0}),
    ets:insert(rabbit_stats, {acked, 0}),

    SupFlags = #{
        strategy => one_for_one,
        intensity => 10,
        period => 10
    },
    Children = [
        #{
            id => rabbit_exchange,
            start => {rabbit_exchange, start_link, []},
            restart => permanent,
            shutdown => 5000,
            type => worker,
            modules => [rabbit_exchange]
        },
        #{
            id => rabbit_queue_mgr,
            start => {rabbit_queue_mgr, start_link, []},
            restart => permanent,
            shutdown => 5000,
            type => worker,
            modules => [rabbit_queue_mgr]
        }
    ],
    {ok, {SupFlags, Children}}.
