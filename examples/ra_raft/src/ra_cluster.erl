-module(ra_cluster).

-export([
    demo/0,
    demo/1,
    start/1,
    find_leader/0,
    find_leader/1,
    command/1
]).

-define(NODES, [ra_n1, ra_n2, ra_n3]).
-define(DEFAULT_WAL_DIR, "/tmp/xbeam_ra_raft").

demo() ->
    demo(?DEFAULT_WAL_DIR).

demo(WalDir) ->
    %% Clean any stale WAL files from previous runs
    lists:foreach(
        fun(N) -> ra_wal:delete(wal_path(WalDir, N)) end,
        ?NODES
    ),
    Scheds = erlang:system_info(schedulers),
    Numa = try erlang:system_info(numa_nodes) catch _:_ -> 1 end,
    io:format("Ra Raft 3-node cluster starting (wal_dir=~s, schedulers=~p, numa_nodes=~p)~n",
              [WalDir, Scheds, Numa]),
    {ok, SupPid} = start(WalDir),
    io:format("Supervisor started: ~p~n", [SupPid]),

    %% Step 1: Wait for initial leader election
    Leader1 = wait_for_leader(undefined, 100),
    Leader1Pid = erlang:whereis(Leader1),
    io:format("Step 1: Elected Leader1 = ~p (~p)~n", [Leader1, Leader1Pid]),

    %% Step 2: Commit 10 KV commands through Raft quorum
    commit_range(Leader1, 1, 10),
    wait_all_converged(10, 100),
    verify_all_nodes(10),
    io:format("Step 2: Committed & verified 10 entries across all 3 nodes~n", []),

    %% Step 3: Kill Leader1, wait for new leader from surviving 2 nodes, commit 5 more
    io:format("Step 3: Killing Leader1 (~p, ~p)...~n", [Leader1, Leader1Pid]),
    erlang:exit(Leader1Pid, kill),
    Leader2 = wait_for_leader(Leader1, 120),
    io:format("Step 3: Re-elected Leader2 = ~p (~p)~n", [Leader2, erlang:whereis(Leader2)]),
    commit_range(Leader2, 11, 15),
    io:format("Step 3: Committed 5 more entries (11..15) on Leader2 (~p)~n", [Leader2]),

    %% Step 4: Verify restarted Leader1 recovered WAL and caught up to all 15 entries
    wait_all_converged(15, 120),
    verify_all_nodes(15),
    {ok, WalRecovered} = ra_wal:load(wal_path(WalDir, Leader1)),
    15 = maps:get(last_index, WalRecovered),
    NewLeader1Pid = erlang:whereis(Leader1),
    true = (NewLeader1Pid =/= undefined andalso NewLeader1Pid =/= Leader1Pid),
    io:format("Step 4: Restarted ~p (~p) recovered WAL & caught up to 15 entries~n",
              [Leader1, NewLeader1Pid]),

    %% Step 5: Print deterministic verification result and exit cleanly
    Result = {ok, raft_verified, Leader1, Leader2, 15},
    io:format("~p~n", [Result]),
    %% Cleanly shut down supervisor so xbeam terminates with exit code 0
    erlang:unlink(SupPid),
    erlang:exit(SupPid, shutdown),
    receive after 50 -> ok end,
    Result.

start(WalDir) ->
    ra_sup:start_link(WalDir).

command(Cmd) ->
    case find_leader() of
        {ok, Leader} -> ra_node:command(Leader, Cmd);
        error -> {error, no_leader}
    end.

find_leader() ->
    find_leader(undefined).

find_leader(Exclude) ->
    find_leader_in(?NODES, Exclude).

find_leader_in([], _Exclude) ->
    error;
find_leader_in([N | Rest], Exclude) when N == Exclude ->
    find_leader_in(Rest, Exclude);
find_leader_in([N | Rest], Exclude) ->
    case ra_node:status(N) of
        #{role := leader} -> {ok, N};
        _ -> find_leader_in(Rest, Exclude)
    end.

%% ---------------------------------------------------------------------------
%% Verification helpers
%% ---------------------------------------------------------------------------

wait_for_leader(_Exclude, 0) ->
    erlang:error(leader_election_timeout);
wait_for_leader(Exclude, Attempts) ->
    case find_leader(Exclude) of
        {ok, Leader} ->
            Leader;
        error ->
            receive after 30 -> ok end,
            wait_for_leader(Exclude, Attempts - 1)
    end.

commit_range(_Leader, I, Max) when I > Max ->
    ok;
commit_range(Leader, I, Max) ->
    Key = erlang:iolist_to_binary([<<"key_">>, erlang:integer_to_binary(I)]),
    Val = erlang:iolist_to_binary([<<"val_">>, erlang:integer_to_binary(I)]),
    {ok, applied} = ra_node:command(Leader, {put, Key, Val}),
    commit_range(Leader, I + 1, Max).

wait_all_converged(_Expected, 0) ->
    erlang:error(convergence_timeout);
wait_all_converged(Expected, Attempts) ->
    Ready = lists:all(
        fun(N) ->
            case ra_node:status(N) of
                #{last_applied := A, last_index := L} when A == Expected, L == Expected ->
                    true;
                _ ->
                    false
            end
        end,
        ?NODES
    ),
    case Ready of
        true ->
            ok;
        false ->
            receive after 30 -> ok end,
            wait_all_converged(Expected, Attempts - 1)
    end.

verify_all_nodes(Expected) ->
    ExpectedKv = build_expected_kv(1, Expected, #{}),
    lists:foreach(
        fun(N) ->
            #{commit_index := C, last_applied := A, last_index := L, kv := Kv} = ra_node:status(N),
            Expected = C,
            Expected = A,
            Expected = L,
            ExpectedKv = Kv
        end,
        ?NODES
    ),
    ok.

build_expected_kv(I, Max, Acc) when I > Max ->
    Acc;
build_expected_kv(I, Max, Acc) ->
    Key = erlang:iolist_to_binary([<<"key_">>, erlang:integer_to_binary(I)]),
    Val = erlang:iolist_to_binary([<<"val_">>, erlang:integer_to_binary(I)]),
    build_expected_kv(I + 1, Max, Acc#{Key => Val}).

wal_path(WalDir, Name) ->
    WalDir ++ "/" ++ erlang:atom_to_list(Name) ++ ".wal".
