-module(ra_node).

-behaviour(gen_server).

-export([
    start_link/3,
    command/2,
    status/1
]).

-export([
    init/1,
    handle_call/3,
    handle_cast/2,
    handle_info/2,
    terminate/2
]).

-define(HEARTBEAT_MS, 40).
-define(ELECTION_BASE_MS, 150).
-define(ELECTION_JITTER_MS, 150).

%% ---------------------------------------------------------------------------
%% Client API
%% ---------------------------------------------------------------------------

start_link(Name, Peers, WalPath) ->
    gen_server:start_link({local, Name}, ?MODULE, {Name, Peers, WalPath}, []).

command(Node, Cmd) ->
    command_retry(Node, Cmd, 30).

command_retry(_Node, _Cmd, 0) ->
    {error, no_leader};
command_retry(Node, Cmd, Retries) ->
    case safe_call(Node, {command, Cmd}, 5000) of
        {ok, Result} ->
            {ok, Result};
        {redirect, Leader} when Leader =/= undefined ->
            command_retry(Leader, Cmd, Retries - 1);
        {error, not_leader} ->
            receive after 50 -> ok end,
            command_retry(Node, Cmd, Retries - 1);
        {error, _Reason} ->
            receive after 50 -> ok end,
            command_retry(Node, Cmd, Retries - 1)
    end.

status(Node) ->
    safe_call(Node, status, 5000).

safe_call(Node, Req, Timeout) ->
    try
        gen_server:call(Node, Req, Timeout)
    catch
        _:_ -> {error, unavailable}
    end.

%% ---------------------------------------------------------------------------
%% gen_server callbacks (explicit follower | candidate | leader state machine)
%% ---------------------------------------------------------------------------

init({Name, Peers, WalPath}) ->
    {ok, Wal, Recovered} = ra_wal:open(WalPath),
    CurrentTerm = maps:get(current_term, Recovered, 0),
    VotedFor = maps:get(voted_for, Recovered, undefined),
    Log = maps:get(log, Recovered, #{}),
    LastIndex = maps:get(last_index, Recovered, 0),
    Data0 = #{
        role => follower,
        name => Name,
        peers => Peers,
        wal_path => WalPath,
        wal => Wal,
        current_term => CurrentTerm,
        voted_for => VotedFor,
        log => Log,
        last_index => LastIndex,
        commit_index => 0,
        last_applied => 0,
        kv => #{},
        leader_id => undefined,
        votes_granted => [],
        next_index => #{},
        match_index => #{},
        pending_clients => #{},
        timer_ref => undefined,
        timer_gen => 0
    },
    Data1 = case LastIndex > 0 of
        true -> start_election_timer(Data0, 350);
        false -> start_election_timer(Data0, 0)
    end,
    {ok, Data1}.

terminate(_Reason, #{wal := Wal}) ->
    catch ra_wal:close(Wal),
    ok.

%% ---------------------------------------------------------------------------
%% handle_call/3 — dispatched by Raft role (follower | candidate | leader)
%% ---------------------------------------------------------------------------

handle_call(status, _From, Data) ->
    {reply, build_status(Data), Data};

handle_call({command, {get, Key}}, _From, #{role := leader, kv := Kv} = Data) ->
    Val = maps:get(Key, Kv, not_found),
    {reply, {ok, Val}, Data};

handle_call({command, {put, _K, _V} = Cmd}, From,
            #{role := leader, current_term := Term, log := Log, last_index := LastIdx,
              wal := Wal, pending_clients := Pending} = Data) ->
    NewIdx = LastIdx + 1,
    Entry = #{index => NewIdx, term => Term, cmd => Cmd},
    {ok, Wal1} = ra_wal:append_entries(Wal, [Entry]),
    Data1 = Data#{
        wal => Wal1,
        log => Log#{NewIdx => Entry},
        last_index => NewIdx,
        pending_clients => Pending#{NewIdx => From}
    },
    broadcast_append_entries(Data1),
    {noreply, Data1};

handle_call({command, _Cmd}, _From, #{role := follower, leader_id := Leader} = Data) ->
    Reply = case Leader of
        undefined -> {error, not_leader};
        _ -> {redirect, Leader}
    end,
    {reply, Reply, Data};

handle_call({command, _Cmd}, _From, #{role := candidate} = Data) ->
    {reply, {error, not_leader}, Data};

handle_call(_Req, _From, Data) ->
    {reply, {error, unknown_call}, Data}.

handle_cast(_Msg, Data) ->
    {noreply, Data}.

%% ---------------------------------------------------------------------------
%% handle_info/2 — Raft RPCs & Timers (follower | candidate | leader)
%% ---------------------------------------------------------------------------

handle_info({election_timeout, Gen}, #{role := Role, timer_gen := Gen} = Data)
  when Role == follower; Role == candidate ->
    {noreply, start_election(Data)};
handle_info({election_timeout, _OldGen}, Data) ->
    {noreply, Data};

handle_info({heartbeat_timeout, Gen}, #{role := leader, timer_gen := Gen} = Data) ->
    broadcast_append_entries(Data),
    {noreply, start_heartbeat_timer(Data)};
handle_info({heartbeat_timeout, _OldGen}, Data) ->
    {noreply, Data};

handle_info({request_vote, Term, CandId, CandLastIdx, CandLastTerm},
            #{role := Role, current_term := CurTerm} = Data) ->
    Data0 = case Term > CurTerm of
        true ->
            D1 = case Role == leader of
                true -> fail_pending_clients(Data);
                false -> Data
            end,
            D1#{role => follower};
        false ->
            Data
    end,
    Data1 = handle_request_vote(Term, CandId, CandLastIdx, CandLastTerm, Data0),
    {noreply, Data1};

handle_info({append_entries, Term, LeaderId, PrevIdx, PrevTerm, Entries, LeaderCommit},
            #{role := Role, current_term := CurTerm} = Data) ->
    ShouldStepDown = (Term > CurTerm) orelse (Role == candidate andalso Term >= CurTerm),
    Data0 = case ShouldStepDown of
        true ->
            D1 = case Role == leader of
                true -> fail_pending_clients(Data);
                false -> Data
            end,
            D1#{role => follower};
        false ->
            Data
    end,
    Data1 = handle_append_entries(Term, LeaderId, PrevIdx, PrevTerm, Entries, LeaderCommit, Data0),
    {noreply, Data1};

handle_info({request_vote_reply, Term, _Voter, _Granted},
            #{role := candidate, current_term := CurTerm} = Data) when Term > CurTerm ->
    {noreply, step_down(Term, undefined, Data)};
handle_info({request_vote_reply, Term, Voter, true},
            #{role := candidate, current_term := Term, votes_granted := Votes, peers := Peers} = Data) ->
    Votes1 = case lists:member(Voter, Votes) of
        true -> Votes;
        false -> [Voter | Votes]
    end,
    Majority = (length(Peers) + 1) div 2 + 1,
    case length(Votes1) >= Majority of
        true ->
            {noreply, become_leader(Data#{votes_granted => Votes1})};
        false ->
            {noreply, Data#{votes_granted => Votes1}}
    end;
handle_info({request_vote_reply, _Term, _Voter, _Granted}, Data) ->
    {noreply, Data};

handle_info({append_entries_reply, Term, _Follower, _Success, _MatchIdx},
            #{role := leader, current_term := CurTerm} = Data) when Term > CurTerm ->
    Data0 = fail_pending_clients(Data),
    {noreply, step_down(Term, undefined, Data0)};

handle_info({append_entries_reply, Term, Follower, true, MatchIdx},
            #{role := leader, current_term := Term, next_index := NextMap, match_index := MatchMap} = Data) ->
    OldMatch = maps:get(Follower, MatchMap, 0),
    NewMatch = case MatchIdx > OldMatch of
        true -> MatchIdx;
        false -> OldMatch
    end,
    Data1 = Data#{
        match_index => MatchMap#{Follower => NewMatch},
        next_index => NextMap#{Follower => NewMatch + 1}
    },
    Data2 = advance_leader_commit(Data1),
    {noreply, Data2};

handle_info({append_entries_reply, Term, Follower, false, _MatchIdx},
            #{role := leader, current_term := Term, next_index := NextMap} = Data) ->
    CurNext = maps:get(Follower, NextMap, 1),
    NewNext = case CurNext > 1 of
        true -> CurNext - 1;
        false -> 1
    end,
    Data1 = Data#{next_index => NextMap#{Follower => NewNext}},
    send_append_entries_to(Follower, Data1),
    {noreply, Data1};

handle_info(_Other, Data) ->
    {noreply, Data}.

%% ---------------------------------------------------------------------------
%% Raft Protocol Core Helpers
%% ---------------------------------------------------------------------------

start_election(#{name := Name, peers := Peers, current_term := Term, wal := Wal,
                 last_index := LastIdx, log := Log} = Data) ->
    NewTerm = Term + 1,
    {ok, Wal1} = ra_wal:write_meta(Wal, NewTerm, Name),
    LastLogTerm = entry_term(LastIdx, Log),
    Msg = {request_vote, NewTerm, Name, LastIdx, LastLogTerm},
    lists:foreach(fun(P) -> send_peer(P, Msg) end, Peers),
    Data1 = Data#{
        role => candidate,
        wal => Wal1,
        current_term => NewTerm,
        voted_for => Name,
        leader_id => undefined,
        votes_granted => [Name]
    },
    start_election_timer(Data1).

become_leader(#{name := Name, peers := Peers, last_index := LastIdx} = Data) ->
    NextMap = init_peer_map(Peers, LastIdx + 1, #{}),
    MatchMap = init_peer_map(Peers, 0, #{}),
    Data1 = Data#{
        role => leader,
        leader_id => Name,
        next_index => NextMap,
        match_index => MatchMap,
        votes_granted => []
    },
    broadcast_append_entries(Data1),
    start_heartbeat_timer(Data1).

handle_request_vote(Term, CandId, CandLastIdx, CandLastTerm,
                    #{name := Name, current_term := CurTerm, voted_for := VotedFor,
                      wal := Wal, log := Log, last_index := LastIdx} = Data) ->
    if
        Term < CurTerm ->
            send_peer(CandId, {request_vote_reply, CurTerm, Name, false}),
            Data;
        true ->
            {Wal1, Term1, VotedFor1, Leader1} = case Term > CurTerm of
                true ->
                    {ok, W} = ra_wal:write_meta(Wal, Term, undefined),
                    {W, Term, undefined, undefined};
                false ->
                    {Wal, CurTerm, VotedFor, maps:get(leader_id, Data)}
            end,
            MyLastTerm = entry_term(LastIdx, Log),
            UpToDate = (CandLastTerm > MyLastTerm) orelse
                       (CandLastTerm == MyLastTerm andalso CandLastIdx >= LastIdx),
            CanVote = (VotedFor1 == undefined orelse VotedFor1 == CandId) andalso UpToDate,
            case CanVote of
                true ->
                    {ok, Wal2} = ra_wal:write_meta(Wal1, Term1, CandId),
                    send_peer(CandId, {request_vote_reply, Term1, Name, true}),
                    Data1 = Data#{
                        wal => Wal2,
                        current_term => Term1,
                        voted_for => CandId,
                        leader_id => Leader1
                    },
                    start_election_timer(Data1);
                false ->
                    send_peer(CandId, {request_vote_reply, Term1, Name, false}),
                    Data#{
                        wal => Wal1,
                        current_term => Term1,
                        voted_for => VotedFor1,
                        leader_id => Leader1
                    }
            end
    end.

handle_append_entries(Term, LeaderId, PrevIdx, PrevTerm, Entries, LeaderCommit,
                      #{name := Name, current_term := CurTerm, wal := Wal,
                        log := Log, last_index := LastIdx, commit_index := CommitIdx} = Data) ->
    if
        Term < CurTerm ->
            send_peer(LeaderId, {append_entries_reply, CurTerm, Name, false, 0}),
            Data;
        true ->
            {Wal1, Term1, VotedFor1} = case Term > CurTerm of
                true ->
                    {ok, W} = ra_wal:write_meta(Wal, Term, undefined),
                    {W, Term, undefined};
                false ->
                    {Wal, CurTerm, maps:get(voted_for, Data)}
            end,
            Data0 = start_election_timer(Data#{
                role => follower,
                wal => Wal1,
                current_term => Term1,
                voted_for => VotedFor1,
                leader_id => LeaderId
            }),
            PrevOk = (PrevIdx == 0) orelse
                     (PrevIdx =< LastIdx andalso entry_term(PrevIdx, Log) == PrevTerm),
            case PrevOk of
                false ->
                    send_peer(LeaderId, {append_entries_reply, Term1, Name, false, 0}),
                    Data0;
                true ->
                    {Wal2, Log1, LastIdx1} = merge_entries(Wal1, Log, LastIdx, Entries),
                    NewCommit = case LeaderCommit > CommitIdx of
                        true ->
                            case LeaderCommit < LastIdx1 of
                                true -> LeaderCommit;
                                false -> LastIdx1
                            end;
                        false ->
                            CommitIdx
                    end,
                    Data1 = Data0#{
                        wal => Wal2,
                        log => Log1,
                        last_index => LastIdx1,
                        commit_index => NewCommit
                    },
                    Data2 = apply_committed(Data1),
                    send_peer(LeaderId, {append_entries_reply, Term1, Name, true, LastIdx1}),
                    Data2
            end
    end.

merge_entries(Wal, Log, LastIdx, []) ->
    {Wal, Log, LastIdx};
merge_entries(Wal, Log, LastIdx, Entries) ->
    merge_entries_loop(Wal, Log, LastIdx, Entries, []).

merge_entries_loop(Wal, Log, LastIdx, [], ToPersistRev) ->
    case lists:reverse(ToPersistRev) of
        [] ->
            {Wal, Log, LastIdx};
        ToPersist ->
            {ok, Wal1} = ra_wal:append_entries(Wal, ToPersist),
            {Wal1, Log, LastIdx}
    end;
merge_entries_loop(Wal, Log, LastIdx, [#{index := Idx, term := Term} = Entry | Rest], Acc) ->
    case maps:get(Idx, Log, undefined) of
        #{term := Term} ->
            merge_entries_loop(Wal, Log, LastIdx, Rest, Acc);
        #{} ->
            {ok, Wal1} = ra_wal:truncate_after(Wal, Idx - 1),
            LogTrunc = truncate_log_map(Log, Idx - 1),
            Log2 = LogTrunc#{Idx => Entry},
            merge_entries_loop(Wal1, Log2, Idx, Rest, [Entry | Acc]);
        undefined ->
            Log2 = Log#{Idx => Entry},
            NewLast = case Idx > LastIdx of
                true -> Idx;
                false -> LastIdx
            end,
            merge_entries_loop(Wal, Log2, NewLast, Rest, [Entry | Acc])
    end.

truncate_log_map(Log, MaxIdx) ->
    truncate_log_list(maps:to_list(Log), MaxIdx, #{}).

truncate_log_list([], _MaxIdx, Acc) ->
    Acc;
truncate_log_list([{I, E} | Rest], MaxIdx, Acc) when I =< MaxIdx ->
    truncate_log_list(Rest, MaxIdx, Acc#{I => E});
truncate_log_list([_ | Rest], MaxIdx, Acc) ->
    truncate_log_list(Rest, MaxIdx, Acc).

broadcast_append_entries(#{peers := Peers} = Data) ->
    lists:foreach(fun(P) -> send_append_entries_to(P, Data) end, Peers).

send_append_entries_to(Peer, #{name := Name, current_term := Term, log := Log,
                               last_index := LastIdx, commit_index := CommitIdx,
                               next_index := NextMap}) ->
    NextIdx = maps:get(Peer, NextMap, LastIdx + 1),
    PrevIdx = NextIdx - 1,
    PrevTerm = entry_term(PrevIdx, Log),
    Entries = collect_entries(NextIdx, LastIdx, Log, []),
    Msg = {append_entries, Term, Name, PrevIdx, PrevTerm, Entries, CommitIdx},
    send_peer(Peer, Msg).

collect_entries(Idx, LastIdx, _Log, Acc) when Idx > LastIdx ->
    lists:reverse(Acc);
collect_entries(Idx, LastIdx, Log, Acc) ->
    case maps:get(Idx, Log, undefined) of
        undefined -> lists:reverse(Acc);
        Entry -> collect_entries(Idx + 1, LastIdx, Log, [Entry | Acc])
    end.

advance_leader_commit(#{current_term := CurTerm, commit_index := CommitIdx,
                        last_index := LastIdx, log := Log, peers := Peers,
                        match_index := MatchMap} = Data) ->
    Majority = (length(Peers) + 1) div 2 + 1,
    NewCommit = find_commit_index(LastIdx, CommitIdx, CurTerm, Log, Peers, MatchMap, Majority),
    case NewCommit > CommitIdx of
        true ->
            Data1 = Data#{commit_index => NewCommit},
            apply_committed(Data1);
        false ->
            Data
    end.

find_commit_index(N, CommitIdx, _CurTerm, _Log, _Peers, _MatchMap, _Majority) when N =< CommitIdx ->
    CommitIdx;
find_commit_index(N, CommitIdx, CurTerm, Log, Peers, MatchMap, Majority) ->
    case entry_term(N, Log) == CurTerm of
        true ->
            Count = 1 + count_matched(Peers, MatchMap, N, 0),
            case Count >= Majority of
                true -> N;
                false -> find_commit_index(N - 1, CommitIdx, CurTerm, Log, Peers, MatchMap, Majority)
            end;
        false ->
            find_commit_index(N - 1, CommitIdx, CurTerm, Log, Peers, MatchMap, Majority)
    end.

count_matched([], _MatchMap, _N, Acc) ->
    Acc;
count_matched([P | Rest], MatchMap, N, Acc) ->
    M = maps:get(P, MatchMap, 0),
    Acc1 = case M >= N of
        true -> Acc + 1;
        false -> Acc
    end,
    count_matched(Rest, MatchMap, N, Acc1).

apply_committed(#{last_applied := Applied, commit_index := CommitIdx} = Data)
  when Applied >= CommitIdx ->
    Data;
apply_committed(#{last_applied := Applied, log := Log, kv := Kv,
                  pending_clients := Pending} = Data) ->
    NextIdx = Applied + 1,
    Kv1 = case maps:get(NextIdx, Log, undefined) of
        #{cmd := {put, K, V}} -> Kv#{K => V};
        _ -> Kv
    end,
    Pending1 = case maps:get(NextIdx, Pending, undefined) of
        undefined ->
            Pending;
        From ->
            gen_server:reply(From, {ok, applied}),
            maps:remove(NextIdx, Pending)
    end,
    apply_committed(Data#{
        last_applied => NextIdx,
        kv => Kv1,
        pending_clients => Pending1
    }).

step_down(NewTerm, LeaderId, #{wal := Wal} = Data) ->
    {ok, Wal1} = ra_wal:write_meta(Wal, NewTerm, undefined),
    Data1 = Data#{
        role => follower,
        wal => Wal1,
        current_term => NewTerm,
        voted_for => undefined,
        leader_id => LeaderId,
        votes_granted => []
    },
    start_election_timer(Data1).

fail_pending_clients(#{pending_clients := Pending} = Data) ->
    lists:foreach(
        fun({_Idx, From}) -> gen_server:reply(From, {error, not_leader}) end,
        maps:to_list(Pending)
    ),
    Data#{pending_clients => #{}}.

%% ---------------------------------------------------------------------------
%% Timers & Utilities
%% ---------------------------------------------------------------------------

start_election_timer(Data) ->
    start_election_timer(Data, 0).

start_election_timer(#{name := Name, timer_ref := OldRef, timer_gen := Gen} = Data, ExtraMs) ->
    cancel_old_timer(OldRef),
    Gen1 = Gen + 1,
    T = erlang:monotonic_time(nanosecond),
    Seed = node_seed(Name),
    Jitter = erlang:abs((T bxor (Seed * 2654435761) bxor (Gen1 * 40503))) rem ?ELECTION_JITTER_MS,
    Timeout = ?ELECTION_BASE_MS + ExtraMs + Jitter,
    Ref = erlang:send_after(Timeout, self(), {election_timeout, Gen1}),
    Data#{timer_ref => Ref, timer_gen => Gen1}.

node_seed(ra_n1) -> 17;
node_seed(ra_n2) -> 53;
node_seed(ra_n3) -> 97;
node_seed(_) -> 31.

start_heartbeat_timer(#{timer_ref := OldRef, timer_gen := Gen} = Data) ->
    cancel_old_timer(OldRef),
    Gen1 = Gen + 1,
    Ref = erlang:send_after(?HEARTBEAT_MS, self(), {heartbeat_timeout, Gen1}),
    Data#{timer_ref => Ref, timer_gen => Gen1}.

cancel_old_timer(undefined) ->
    ok;
cancel_old_timer(Ref) ->
    erlang:cancel_timer(Ref),
    ok.

send_peer(Peer, Msg) ->
    case erlang:whereis(Peer) of
        undefined -> ok;
        Pid -> Pid ! Msg, ok
    end.

entry_term(0, _Log) ->
    0;
entry_term(Idx, Log) ->
    case maps:get(Idx, Log, undefined) of
        #{term := T} -> T;
        undefined -> 0
    end.

init_peer_map([], _Val, Acc) ->
    Acc;
init_peer_map([P | Rest], Val, Acc) ->
    init_peer_map(Rest, Val, Acc#{P => Val}).

build_status(#{role := Role, name := Name, current_term := Term, leader_id := Leader,
               commit_index := CommitIdx, last_applied := Applied,
               last_index := LastIdx, kv := Kv}) ->
    #{
        name => Name,
        role => Role,
        term => Term,
        leader => Leader,
        commit_index => CommitIdx,
        last_applied => Applied,
        last_index => LastIdx,
        kv => Kv
    }.
