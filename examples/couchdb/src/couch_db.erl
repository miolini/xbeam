-module(couch_db).

-behaviour(gen_server).

-export([
    start_link/1,
    create_db/1,
    db_info/1,
    put_doc/3,
    get_doc/2,
    delete_doc/3,
    all_docs/1,
    run_view/2,
    map_reduce/3
]).

-export([
    init/1,
    handle_call/3,
    handle_cast/2,
    handle_info/2,
    terminate/2
]).

%% ---------------------------------------------------------------------------
%% Public API
%% ---------------------------------------------------------------------------

start_link(DataDir) ->
    gen_server:start_link({local, ?MODULE}, ?MODULE, DataDir, []).

create_db(DbName) ->
    gen_server:call(?MODULE, {create_db, DbName}, 10000).

db_info(DbName) ->
    gen_server:call(?MODULE, {db_info, DbName}, 10000).

put_doc(DbName, DocId, DocMap) ->
    gen_server:call(?MODULE, {put_doc, DbName, DocId, DocMap}, 10000).

get_doc(DbName, DocId) ->
    gen_server:call(?MODULE, {get_doc, DbName, DocId}, 10000).

delete_doc(DbName, DocId, Rev) ->
    gen_server:call(?MODULE, {delete_doc, DbName, DocId, Rev}, 10000).

all_docs(DbName) ->
    gen_server:call(?MODULE, {all_docs, DbName}, 10000).

run_view(DbName, ViewSpec) ->
    gen_server:call(?MODULE, {run_view, DbName, ViewSpec}, 10000).

map_reduce(DbName, MapFun, ReduceFun) ->
    gen_server:call(?MODULE, {map_reduce, DbName, MapFun, ReduceFun}, 10000).

%% ---------------------------------------------------------------------------
%% gen_server callbacks
%% ---------------------------------------------------------------------------

init(DataDir) ->
    {ok, #{data_dir => DataDir, dbs => #{}}}.

handle_call({create_db, DbName}, _From, #{data_dir := DataDir, dbs := Dbs} = State) ->
    case maps:is_key(DbName, Dbs) of
        true ->
            {reply, {error, file_exists}, State};
        false ->
            case couch_storage:open(DbName, DataDir) of
                {ok, Storage} ->
                    {reply, ok, State#{dbs => Dbs#{DbName => Storage}}};
                {error, Reason} ->
                    {reply, {error, Reason}, State}
            end
    end;

handle_call({db_info, DbName}, _From, State) ->
    case ensure_db(DbName, State) of
        {ok, Storage, State1} ->
            Count = couch_storage:doc_count(Storage),
            {reply, {ok, #{db_name => DbName, doc_count => Count}}, State1};
        {error, db_not_found} ->
            {reply, {error, db_not_found}, State}
    end;

handle_call({put_doc, DbName, DocId, DocMap}, _From, State) ->
    case ensure_db(DbName, State) of
        {ok, Storage, #{dbs := Dbs} = State1} ->
            case couch_storage:put_doc(Storage, DocId, DocMap) of
                {ok, Rev, Storage1} ->
                    {reply, {ok, Rev}, State1#{dbs => Dbs#{DbName => Storage1}}};
                {error, conflict} ->
                    {reply, {error, conflict}, State1}
            end;
        {error, db_not_found} ->
            {reply, {error, db_not_found}, State}
    end;

handle_call({get_doc, DbName, DocId}, _From, State) ->
    case ensure_db(DbName, State) of
        {ok, Storage, State1} ->
            Reply = couch_storage:get_doc(Storage, DocId),
            {reply, Reply, State1};
        {error, db_not_found} ->
            {reply, {error, db_not_found}, State}
    end;

handle_call({delete_doc, DbName, DocId, Rev}, _From, State) ->
    case ensure_db(DbName, State) of
        {ok, Storage, #{dbs := Dbs} = State1} ->
            case couch_storage:delete_doc(Storage, DocId, Rev) of
                {ok, NewRev, Storage1} ->
                    {reply, {ok, NewRev}, State1#{dbs => Dbs#{DbName => Storage1}}};
                {error, Reason} ->
                    {reply, {error, Reason}, State1}
            end;
        {error, db_not_found} ->
            {reply, {error, db_not_found}, State}
    end;

handle_call({all_docs, DbName}, _From, State) ->
    case ensure_db(DbName, State) of
        {ok, Storage, State1} ->
            Rows = couch_storage:all_docs(Storage),
            {reply, {ok, Rows}, State1};
        {error, db_not_found} ->
            {reply, {error, db_not_found}, State}
    end;

handle_call({run_view, DbName, ViewSpec}, _From, State) ->
    case ensure_db(DbName, State) of
        {ok, Storage, State1} ->
            Rows = couch_storage:all_docs(Storage),
            Docs = [Doc || #{doc := Doc} <- Rows],
            {MapFun, ReduceFun} = build_view_funs(ViewSpec),
            Results = execute_map_reduce(Docs, MapFun, ReduceFun),
            {reply, {ok, Results}, State1};
        {error, db_not_found} ->
            {reply, {error, db_not_found}, State}
    end;

handle_call({map_reduce, DbName, MapFun, ReduceFun}, _From, State) ->
    case ensure_db(DbName, State) of
        {ok, Storage, State1} ->
            Rows = couch_storage:all_docs(Storage),
            Docs = [Doc || #{doc := Doc} <- Rows],
            Results = execute_map_reduce(Docs, MapFun, ReduceFun),
            {reply, {ok, Results}, State1};
        {error, db_not_found} ->
            {reply, {error, db_not_found}, State}
    end;

handle_call(_Req, _From, State) ->
    {reply, {error, unknown_request}, State}.

handle_cast(_Msg, State) ->
    {noreply, State}.

handle_info(_Info, State) ->
    {noreply, State}.

terminate(_Reason, #{dbs := Dbs}) ->
    lists:foreach(
        fun({_Name, Storage}) -> couch_storage:close(Storage) end,
        maps:to_list(Dbs)
    ),
    ok.

%% ---------------------------------------------------------------------------
%% Internal helpers: Lazy disk recovery + Dynamic Erlang MapReduce
%% ---------------------------------------------------------------------------

ensure_db(DbName, #{dbs := Dbs, data_dir := DataDir} = State) ->
    case maps:get(DbName, Dbs, undefined) of
        undefined ->
            case couch_storage:exists_on_disk(DbName, DataDir) of
                true ->
                    case couch_storage:open(DbName, DataDir) of
                        {ok, Storage} ->
                            {ok, Storage, State#{dbs => Dbs#{DbName => Storage}}};
                        {error, _} ->
                            {error, db_not_found}
                    end;
                false ->
                    {error, db_not_found}
            end;
        Storage ->
            {ok, Storage, State}
    end.

build_view_funs(Spec) when is_map(Spec) ->
    KeyField = pick_first(Spec, [<<"group_by">>, <<"key_field">>, <<"map_field">>, <<"map">>], <<"_id">>),
    ValField = pick_first(Spec, [<<"value_field">>, <<"sum_field">>, <<"field">>], undefined),
    DefaultReduce = case ValField of
        undefined -> <<"count">>;
        _ -> <<"sum">>
    end,
    ReduceOp = maps:get(<<"reduce">>, Spec, DefaultReduce),

    MapFun = fun(Doc) ->
        case maps:find(KeyField, Doc) of
            {ok, K} ->
                V = case ValField of
                    undefined -> 1;
                    VF -> maps:get(VF, Doc, 0)
                end,
                [{K, V}];
            error ->
                []
        end
    end,

    ReduceFun = case ReduceOp of
        <<"none">> ->
            none;
        false ->
            none;
        <<"count">> ->
            fun(_K, Vals) -> length(Vals) end;
        <<"sum">> ->
            fun(_K, Vals) -> lists:foldl(fun(X, Acc) -> safe_add(X, Acc) end, 0, Vals) end;
        <<"min">> ->
            fun(_K, [H | T]) -> lists:foldl(fun(X, Acc) -> case X < Acc of true -> X; false -> Acc end end, H, T) end;
        <<"max">> ->
            fun(_K, [H | T]) -> lists:foldl(fun(X, Acc) -> case X > Acc of true -> X; false -> Acc end end, H, T) end;
        _ ->
            fun(_K, Vals) -> lists:foldl(fun(X, Acc) -> safe_add(X, Acc) end, 0, Vals) end
    end,
    {MapFun, ReduceFun}.

pick_first(_Map, [], Default) ->
    Default;
pick_first(Map, [K | Rest], Default) ->
    case maps:find(K, Map) of
        {ok, V} -> V;
        error -> pick_first(Map, Rest, Default)
    end.

safe_add(X, Acc) when is_number(X) -> X + Acc;
safe_add(_X, Acc) -> Acc.

execute_map_reduce(Docs, MapFun, ReduceFun) ->
    Emitted = lists:flatmap(MapFun, Docs),
    case ReduceFun of
        none ->
            Sorted = lists:sort(Emitted),
            [#{<<"key">> => K, <<"value">> => V} || {K, V} <- Sorted];
        Fun when is_function(Fun, 2) ->
            Grouped = group_by_key(Emitted, #{}),
            Keys = lists:sort(maps:keys(Grouped)),
            [#{<<"key">> => K, <<"value">> => Fun(K, maps:get(K, Grouped))} || K <- Keys]
    end.

group_by_key([], Acc) ->
    Acc;
group_by_key([{K, V} | Rest], Acc) ->
    Existing = maps:get(K, Acc, []),
    group_by_key(Rest, Acc#{K => [V | Existing]}).
