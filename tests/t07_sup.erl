-module(t07_sup).
-behaviour(supervisor).

-export([start_link/0, init/1]).

start_link() ->
    supervisor:start_link({local, t07_sup}, ?MODULE, []).

init([]) ->
    SupFlags = #{strategy => one_for_one, intensity => 5, period => 10},
    ChildSpecs = [
        #{
            id => counter_child,
            start => {t07_counter_gs, start_link_named, [t07_sup_counter, 100]},
            restart => permanent,
            shutdown => 5000,
            type => worker,
            modules => [t07_counter_gs]
        }
    ],
    {ok, {SupFlags, ChildSpecs}}.
