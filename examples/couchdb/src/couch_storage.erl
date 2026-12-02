-module(couch_storage).

-export([
    open/2,
    exists_on_disk/2,
    put_doc/3,
    get_doc/2,
    delete_doc/3,
    all_docs/1,
    doc_count/1,
    close/1
]).

-define(MAGIC, <<"COUCH">>).
-define(HEADER_SIZE, 9). %% 5-byte magic + 4-byte big-endian payload len

exists_on_disk(DbName, DataDir) ->
    Path = db_path(DbName, DataDir),
    case file:read_file(Path) of
        {ok, _Bin} -> true;
        {error, _} -> false
    end.

%% Open (or create) an append-only .couch file and rebuild the in-memory ETS index.
open(DbName, DataDir) ->
    Path = db_path(DbName, DataDir),
    ExistingBin = case file:read_file(Path) of
        {ok, Bin} -> Bin;
        {error, _} -> <<>>
    end,
    case file:open(Path, [read, write, binary, raw]) of
        {ok, Fd} ->
            Offset = ensure_preserved(Fd, ExistingBin),
            Idx = ets:new(couch_idx, [set, private]),
            Seq = replay_index(ExistingBin, 0, byte_size(ExistingBin), Idx, 0),
            Storage = #{
                db_name => DbName,
                path => Path,
                fd => Fd,
                offset => Offset,
                index => Idx,
                seq => Seq
            },
            {ok, Storage};
        {error, Reason} ->
            {error, Reason}
    end.

%% Insert or update a document with MVCC _rev checking.
%% Returns {ok, NewRev, Storage1} | {error, conflict}.
put_doc(#{fd := Fd, offset := Offset, index := Idx, seq := Seq} = Storage, DocId, DocMap)
  when is_binary(DocId), is_map(DocMap) ->
    ProvidedRev = maps:get(<<"_rev">>, DocMap, undefined),
    case ets:lookup(Idx, DocId) of
        [] ->
            case ProvidedRev of
                undefined ->
                    write_new_rev(Storage, Fd, Offset, Idx, Seq, DocId, 1, DocMap);
                _ ->
                    {error, conflict}
            end;
        [{DocId, #{deleted := true, gen := OldGen}}] ->
            case ProvidedRev of
                undefined ->
                    write_new_rev(Storage, Fd, Offset, Idx, Seq, DocId, OldGen + 1, DocMap);
                _ ->
                    {error, conflict}
            end;
        [{DocId, #{deleted := false, rev := CurRev, gen := CurGen}}] ->
            case ProvidedRev == CurRev of
                true ->
                    write_new_rev(Storage, Fd, Offset, Idx, Seq, DocId, CurGen + 1, DocMap);
                false ->
                    {error, conflict}
            end
    end.

%% Read a live document directly from the append-only file via file:pread/3.
get_doc(#{fd := Fd, index := Idx}, DocId) when is_binary(DocId) ->
    case ets:lookup(Idx, DocId) of
        [{DocId, #{deleted := false, payload_offset := POff, payload_len := PLen}}] ->
            case file:pread(Fd, POff, PLen) of
                {ok, Payload} ->
                    case erlang:binary_to_term(Payload) of
                        {put, DocId, _Rev, _Gen, FullDoc} -> {ok, FullDoc};
                        _ -> {error, not_found}
                    end;
                _ ->
                    {error, not_found}
            end;
        _ ->
            {error, not_found}
    end.

%% Delete a live document with MVCC _rev checking.
%% Returns {ok, NewRev, Storage1} | {error, not_found} | {error, conflict}.
delete_doc(#{fd := Fd, offset := Offset, index := Idx, seq := Seq} = Storage, DocId, ProvidedRev)
  when is_binary(DocId) ->
    case ets:lookup(Idx, DocId) of
        [] ->
            {error, not_found};
        [{DocId, #{deleted := true}}] ->
            {error, not_found};
        [{DocId, #{deleted := false, rev := CurRev, gen := CurGen}}] ->
            case ProvidedRev == CurRev of
                true ->
                    NewGen = CurGen + 1,
                    NewRev = make_rev(NewGen, DocId, deleted),
                    Record = {delete, DocId, NewRev, NewGen},
                    Payload = erlang:term_to_binary(Record),
                    PLen = byte_size(Payload),
                    Frame = erlang:iolist_to_binary([?MAGIC, <<PLen:32/big>>, Payload]),
                    ok = file:pwrite(Fd, Offset, Frame),
                    ok = file:sync(Fd),
                    NewSeq = Seq + 1,
                    ets:insert(Idx, {DocId, #{
                        deleted => true,
                        rev => NewRev,
                        gen => NewGen,
                        seq => NewSeq,
                        payload_offset => Offset + ?HEADER_SIZE,
                        payload_len => PLen
                    }}),
                    {ok, NewRev, Storage#{
                        offset => Offset + byte_size(Frame),
                        seq => NewSeq
                    }};
                false ->
                    {error, conflict}
            end
    end.

%% Return all live documents sorted by DocId, reading each from disk via pread.
all_docs(#{index := Idx} = Storage) ->
    Entries = ets:tab2list(Idx),
    LiveIds = lists:sort([DocId || {DocId, #{deleted := false}} <- Entries]),
    collect_docs(LiveIds, Storage, []).

doc_count(#{index := Idx}) ->
    Entries = ets:tab2list(Idx),
    count_live(Entries, 0).

close(#{fd := Fd, index := Idx}) ->
    catch ets:delete(Idx),
    catch file:close(Fd),
    ok.

%% ---------------------------------------------------------------------------
%% Internal helpers
%% ---------------------------------------------------------------------------

db_path(DbName, DataDir) when is_binary(DbName) ->
    DataDir ++ "/" ++ erlang:binary_to_list(DbName) ++ ".couch";
db_path(DbName, DataDir) when is_list(DbName) ->
    DataDir ++ "/" ++ DbName ++ ".couch".

ensure_preserved(_Fd, <<>>) ->
    0;
ensure_preserved(Fd, ExistingBin) ->
    Size = byte_size(ExistingBin),
    case file:pread(Fd, 0, 5) of
        {ok, ?MAGIC} ->
            Size;
        _ ->
            ok = file:pwrite(Fd, 0, ExistingBin),
            ok = file:sync(Fd),
            Size
    end.

write_new_rev(Storage, Fd, Offset, Idx, Seq, DocId, Gen, DocMap) ->
    CleanMap = maps:remove(<<"_rev">>, DocMap),
    Rev = make_rev(Gen, DocId, CleanMap),
    FullDoc = CleanMap#{<<"_id">> => DocId, <<"_rev">> => Rev},
    Record = {put, DocId, Rev, Gen, FullDoc},
    Payload = erlang:term_to_binary(Record),
    PLen = byte_size(Payload),
    Frame = erlang:iolist_to_binary([?MAGIC, <<PLen:32/big>>, Payload]),
    ok = file:pwrite(Fd, Offset, Frame),
    ok = file:sync(Fd),
    NewSeq = Seq + 1,
    ets:insert(Idx, {DocId, #{
        deleted => false,
        rev => Rev,
        gen => Gen,
        seq => NewSeq,
        payload_offset => Offset + ?HEADER_SIZE,
        payload_len => PLen
    }}),
    {ok, Rev, Storage#{
        offset => Offset + byte_size(Frame),
        seq => NewSeq
    }}.

replay_index(Bin, FrameOff, Total, Idx, Seq) when FrameOff + ?HEADER_SIZE =< Total ->
    Magic = binary:part(Bin, FrameOff, 5),
    case Magic == ?MAGIC of
        true ->
            <<PLen:32/big>> = binary:part(Bin, FrameOff + 5, 4),
            case FrameOff + ?HEADER_SIZE + PLen =< Total of
                true ->
                    POff = FrameOff + ?HEADER_SIZE,
                    Payload = binary:part(Bin, POff, PLen),
                    Seq1 = Seq + 1,
                    case erlang:binary_to_term(Payload) of
                        {put, DocId, Rev, Gen, _FullDoc} ->
                            ets:insert(Idx, {DocId, #{
                                deleted => false,
                                rev => Rev,
                                gen => Gen,
                                seq => Seq1,
                                payload_offset => POff,
                                payload_len => PLen
                            }});
                        {delete, DocId, Rev, Gen} ->
                            ets:insert(Idx, {DocId, #{
                                deleted => true,
                                rev => Rev,
                                gen => Gen,
                                seq => Seq1,
                                payload_offset => POff,
                                payload_len => PLen
                            }});
                        _ ->
                            ok
                    end,
                    replay_index(Bin, POff + PLen, Total, Idx, Seq1);
                false ->
                    Seq
            end;
        false ->
            Seq
    end;
replay_index(_Bin, _FrameOff, _Total, _Idx, Seq) ->
    Seq.

collect_docs([], _Storage, Acc) ->
    lists:reverse(Acc);
collect_docs([DocId | Rest], Storage, Acc) ->
    case get_doc(Storage, DocId) of
        {ok, Doc} ->
            Rev = maps:get(<<"_rev">>, Doc, <<>>),
            Row = #{id => DocId, rev => Rev, doc => Doc},
            collect_docs(Rest, Storage, [Row | Acc]);
        {error, _} ->
            collect_docs(Rest, Storage, Acc)
    end.

count_live([], Acc) ->
    Acc;
count_live([{_Id, #{deleted := false}} | Rest], Acc) ->
    count_live(Rest, Acc + 1);
count_live([_ | Rest], Acc) ->
    count_live(Rest, Acc).

make_rev(Gen, DocId, Data) ->
    <<Hash:32/big, _/binary>> = crypto:hash(sha, erlang:term_to_binary({Gen, DocId, Data})),
    GenBin = erlang:integer_to_binary(Gen),
    HexBin = int_to_hex8(Hash),
    erlang:iolist_to_binary([GenBin, <<"-">>, HexBin]).

int_to_hex8(N) ->
    <<
        (hex_digit((N bsr 28) band 15)),
        (hex_digit((N bsr 24) band 15)),
        (hex_digit((N bsr 20) band 15)),
        (hex_digit((N bsr 16) band 15)),
        (hex_digit((N bsr 12) band 15)),
        (hex_digit((N bsr 8) band 15)),
        (hex_digit((N bsr 4) band 15)),
        (hex_digit(N band 15))
    >>.

hex_digit(D) when D < 10 -> $0 + D;
hex_digit(D) -> $a + (D - 10).
