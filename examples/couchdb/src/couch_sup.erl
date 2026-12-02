-module(couch_sup).

-behaviour(supervisor).

-export([start_link/1, init/1]).

start_link(DataDir) ->
    supervisor:start_link({local, ?MODULE}, ?MODULE, DataDir).

init(DataDir) ->
    SupFlags = #{
        strategy => one_for_one,
        intensity => 10,
        period => 10
    },
    Children = [
        #{
            id => couch_db,
            start => {couch_db, start_link, [DataDir]},
            restart => permanent,
            shutdown => 5000,
            type => worker,
            modules => [couch_db]
        }
    ],
    {ok, {SupFlags, Children}}.
