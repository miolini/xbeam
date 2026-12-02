-module(ra_sup).

-behaviour(supervisor).

-export([start_link/1, init/1]).

start_link(WalDir) ->
    supervisor:start_link({local, ?MODULE}, ?MODULE, WalDir).

init(WalDir) ->
    SupFlags = #{
        strategy => one_for_one,
        intensity => 20,
        period => 10
    },
    Nodes = [
        {ra_n1, [ra_n2, ra_n3], WalDir ++ "/ra_n1.wal"},
        {ra_n2, [ra_n1, ra_n3], WalDir ++ "/ra_n2.wal"},
        {ra_n3, [ra_n1, ra_n2], WalDir ++ "/ra_n3.wal"}
    ],
    Children = [
        #{
            id => Name,
            start => {ra_node, start_link, [Name, Peers, WalPath]},
            restart => permanent,
            shutdown => 5000,
            type => worker,
            modules => [ra_node]
        }
        || {Name, Peers, WalPath} <- Nodes
    ],
    {ok, {SupFlags, Children}}.
