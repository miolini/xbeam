-module(cowboy_room).

-behaviour(gen_server).

-export([start_link/0, join/2, leave/2, broadcast/3]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2, terminate/2, code_change/3]).

start_link() ->
    gen_server:start_link({local, ?MODULE}, ?MODULE, [], []).

join(Room, Pid) ->
    gen_server:call(?MODULE, {join, Room, Pid}).

leave(Room, Pid) ->
    gen_server:cast(?MODULE, {leave, Room, Pid}).

broadcast(Room, Opcode, Payload) ->
    gen_server:call(?MODULE, {broadcast, Room, Opcode, Payload}).

init([]) ->
    ets:new(cowboy_rooms, [named_table, public, bag]),
    {ok, #{}}.

handle_call({join, Room, Pid}, _From, State) ->
    ets:insert(cowboy_rooms, {Room, Pid}),
    {reply, ok, State};

handle_call({broadcast, Room, Opcode, Payload}, _From, State) ->
    Members = ets:lookup(cowboy_rooms, Room),
    send_all(Members, Opcode, Payload),
    {reply, ok, State};

handle_call(_Other, _From, State) ->
    {reply, {error, unknown}, State}.

handle_cast({leave, Room, Pid}, State) ->
    Existing = ets:lookup(cowboy_rooms, Room),
    Kept = [Entry || {_R, P} = Entry <- Existing, P =/= Pid],
    ets:delete(cowboy_rooms, Room),
    reinsert(Kept),
    {noreply, State};

handle_cast(_Msg, State) ->
    {noreply, State}.

handle_info(_Info, State) ->
    {noreply, State}.

terminate(_Reason, _State) ->
    ok.

code_change(_OldVsn, State, _Extra) ->
    {ok, State}.

send_all([], _Opcode, _Payload) ->
    ok;
send_all([{_Room, Pid} | Rest], Opcode, Payload) ->
    Pid ! {ws_send, Opcode, Payload},
    send_all(Rest, Opcode, Payload).

reinsert([]) ->
    ok;
reinsert([Entry | Rest]) ->
    ets:insert(cowboy_rooms, Entry),
    reinsert(Rest).
