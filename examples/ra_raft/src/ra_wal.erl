-module(ra_wal).

-export([
    open/1,
    load/1,
    write_meta/3,
    append_entries/2,
    truncate_after/2,
    close/1,
    delete/1
]).

-define(MAGIC, <<"RWAL">>).

%% Open (or create) a durable WAL file, recovering any previously persisted state.
%% Returns {ok, WalHandle, RecoveredState}.
open(Path) ->
    {ok, Recovered} = load(Path),
    ExistingBin = case file:read_file(Path) of
        {ok, Bin} -> Bin;
        {error, _} -> <<>>
    end,
    case file:open(Path, [read, write, binary, raw]) of
        {ok, Fd} ->
            Offset = ensure_preserved(Fd, ExistingBin),
            Wal = #{path => Path, fd => Fd, offset => Offset},
            {ok, Wal, Recovered};
        {error, Reason} ->
            {error, Reason}
    end.

%% Load and replay all framed records from an existing WAL file on disk.
load(Path) ->
    InitState = #{
        current_term => 0,
        voted_for => undefined,
        log => #{},
        last_index => 0,
        size => 0
    },
    case file:read_file(Path) of
        {ok, Bin} ->
            State = replay_frames(Bin, 0, byte_size(Bin), InitState),
            {ok, State#{size => byte_size(Bin)}};
        {error, enoent} ->
            {ok, InitState};
        {error, _Reason} ->
            {ok, InitState}
    end.

%% Persist current_term and voted_for durably via pwrite + sync.
write_meta(Wal, CurrentTerm, VotedFor) ->
    append_record(Wal, {meta, CurrentTerm, VotedFor}).

%% Persist a list of log entries durably via pwrite + sync.
append_entries(Wal, []) ->
    {ok, Wal};
append_entries(Wal, Entries) ->
    Bin = encode_entries(Entries, []),
    append_raw(Wal, Bin).

%% Persist a truncation marker (used when follower resolves conflicting uncommitted entries).
truncate_after(Wal, LastValidIndex) ->
    append_record(Wal, {truncate, LastValidIndex}).

close(#{fd := Fd}) ->
    file:close(Fd).

delete(Path) ->
    case file:delete(Path) of
        ok -> ok;
        {error, enoent} -> ok;
        Other -> Other
    end.

%% ---------------------------------------------------------------------------
%% Internal helpers
%% ---------------------------------------------------------------------------

%% Verify existing bytes survived open([read, write, binary, raw]); rewrite if truncated.
ensure_preserved(_Fd, <<>>) ->
    0;
ensure_preserved(Fd, ExistingBin) ->
    Size = byte_size(ExistingBin),
    case file:pread(Fd, 0, 4) of
        {ok, ?MAGIC} ->
            Size;
        _ ->
            ok = file:pwrite(Fd, 0, ExistingBin),
            ok = file:sync(Fd),
            Size
    end.

append_record(Wal, Record) ->
    Frame = encode_frame(Record),
    append_raw(Wal, Frame).

append_raw(#{fd := Fd, offset := Offset} = Wal, Bytes) ->
    case file:pwrite(Fd, Offset, Bytes) of
        ok ->
            ok = file:sync(Fd),
            {ok, Wal#{offset => Offset + byte_size(Bytes)}};
        {error, Reason} ->
            {error, Reason}
    end.

encode_entries([], Acc) ->
    erlang:iolist_to_binary(lists:reverse(Acc));
encode_entries([Entry | Rest], Acc) ->
    Frame = encode_frame({entry, Entry}),
    encode_entries(Rest, [Frame | Acc]).

encode_frame(Term) ->
    Payload = erlang:term_to_binary(Term),
    Len = byte_size(Payload),
    erlang:iolist_to_binary([?MAGIC, <<Len:32/big>>, Payload]).

replay_frames(Bin, Off, Total, State) when Off + 8 =< Total ->
    Magic = binary:part(Bin, Off, 4),
    case Magic == ?MAGIC of
        true ->
            <<Len:32/big>> = binary:part(Bin, Off + 4, 4),
            case Off + 8 + Len =< Total of
                true ->
                    Payload = binary:part(Bin, Off + 8, Len),
                    Record = erlang:binary_to_term(Payload),
                    State1 = apply_record(Record, State),
                    replay_frames(Bin, Off + 8 + Len, Total, State1);
                false ->
                    State
            end;
        false ->
            State
    end;
replay_frames(_Bin, _Off, _Total, State) ->
    State.

apply_record({meta, Term, VotedFor}, State) ->
    State#{current_term => Term, voted_for => VotedFor};
apply_record({entry, #{index := Idx} = Entry}, #{log := Log, last_index := LastIdx} = State) ->
    NewLast = case Idx > LastIdx of
        true -> Idx;
        false -> LastIdx
    end,
    State#{log => Log#{Idx => Entry}, last_index => NewLast};
apply_record({truncate, LastValid}, #{log := Log} = State) ->
    Log1 = filter_log_le(maps:to_list(Log), LastValid, #{}),
    State#{log => Log1, last_index => LastValid};
apply_record(_Other, State) ->
    State.

filter_log_le([], _MaxIdx, Acc) ->
    Acc;
filter_log_le([{Idx, Entry} | Rest], MaxIdx, Acc) when Idx =< MaxIdx ->
    filter_log_le(Rest, MaxIdx, Acc#{Idx => Entry});
filter_log_le([_ | Rest], MaxIdx, Acc) ->
    filter_log_le(Rest, MaxIdx, Acc).
