-module(dist_epmd).

-export([init/0, register_node/3, lookup/1]).

init() ->
    case ets:info(dist_epmd_table) of
        undefined ->
            ets:new(dist_epmd_table, [named_table, public, set]),
            ets:insert(dist_epmd_table, {'node_a@127.0.0.1', "127.0.0.1", 9101}),
            ets:insert(dist_epmd_table, {'node_b@127.0.0.1', "127.0.0.1", 9102}),
            ok;
        _ ->
            ok
    end.

register_node(NodeName, Host, Port) ->
    init(),
    ets:insert(dist_epmd_table, {NodeName, Host, Port}),
    ok.

lookup(NodeName) ->
    init(),
    case ets:lookup(dist_epmd_table, NodeName) of
        [{NodeName, Host, Port}] -> {ok, Host, Port};
        [] -> not_found
    end.
