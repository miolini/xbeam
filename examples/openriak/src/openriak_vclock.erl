-module(openriak_vclock).

-export([fresh/0, increment/2, merge/2, descends/2, dominates/2, total_count/1, encode/1]).

%% A vector clock is a sorted list of {NodeId :: integer(), Counter :: integer()}.

fresh() ->
    [].

increment(NodeId, []) ->
    [{NodeId, 1}];
increment(NodeId, [{NodeId, C} | Rest]) ->
    [{NodeId, C + 1} | Rest];
increment(NodeId, [{Other, C} | Rest]) when NodeId < Other ->
    [{NodeId, 1}, {Other, C} | Rest];
increment(NodeId, [Head | Rest]) ->
    [Head | increment(NodeId, Rest)].

merge([], VC2) ->
    VC2;
merge(VC1, []) ->
    VC1;
merge([{N, C1} | R1], [{N, C2} | R2]) ->
    Max = case C1 >= C2 of
        true -> C1;
        false -> C2
    end,
    [{N, Max} | merge(R1, R2)];
merge([{N1, C1} | R1], [{N2, C2} | R2]) when N1 < N2 ->
    [{N1, C1} | merge(R1, [{N2, C2} | R2])];
merge(VC1, [H2 | R2]) ->
    [H2 | merge(VC1, R2)].

%% Returns true iff VC1 causally descends from (is >=) VC2.
descends(_VC1, []) ->
    true;
descends(VC1, [{N, C2} | R2]) ->
    case lookup(N, VC1) of
        C1 when C1 >= C2 ->
            descends(VC1, R2);
        _ ->
            false
    end.

%% Strictly newer than VC2.
dominates(VC1, VC2) ->
    descends(VC1, VC2) andalso (not descends(VC2, VC1)).

total_count(VC) ->
    total_count(VC, 0).

total_count([], Acc) ->
    Acc;
total_count([{_N, C} | Rest], Acc) ->
    total_count(Rest, Acc + C).

lookup(_N, []) ->
    0;
lookup(N, [{N, C} | _]) ->
    C;
lookup(N, [{Other, _} | _]) when N < Other ->
    0;
lookup(N, [_ | Rest]) ->
    lookup(N, Rest).

%% Compact binary encoding for X-Riak-Vclock HTTP header, e.g. <<"v1:0=2,3=1">>.
encode([]) ->
    <<"v1:empty">>;
encode(VC) ->
    erlang:iolist_to_binary([<<"v1:">>, encode_entries(VC)]).

encode_entries([{N, C}]) ->
    [erlang:integer_to_binary(N), <<"=">>, erlang:integer_to_binary(C)];
encode_entries([{N, C} | Rest]) ->
    [erlang:integer_to_binary(N), <<"=">>, erlang:integer_to_binary(C), <<",">> | encode_entries(Rest)].
