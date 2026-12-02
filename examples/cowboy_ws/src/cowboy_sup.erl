-module(cowboy_sup).

-behaviour(supervisor).

-export([start_link/0, init/1]).

start_link() ->
    supervisor:start_link({local, ?MODULE}, ?MODULE, []).

init([]) ->
    ets:new(cowboy_stats, [named_table, public, set]),
    ets:insert(cowboy_stats, {http_requests, 0}),
    ets:insert(cowboy_stats, {ws_upgrades, 0}),
    ets:insert(cowboy_stats, {ws_frames, 0}),

    SupFlags = #{
        strategy => one_for_one,
        intensity => 10,
        period => 10
    },
    Children = [
        #{
            id => cowboy_room,
            start => {cowboy_room, start_link, []},
            restart => permanent,
            shutdown => 5000,
            type => worker,
            modules => [cowboy_room]
        }
    ],
    {ok, {SupFlags, Children}}.
