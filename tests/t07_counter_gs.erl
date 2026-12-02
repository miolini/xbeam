-module(t07_counter_gs).
-behaviour(gen_server).

-export([start_link/1, start_link_named/2, inc/1, add/2, get_val/1, stop/1]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2, terminate/2]).

start_link(Init) ->
    gen_server:start_link(?MODULE, Init, []).

start_link_named(Name, Init) ->
    gen_server:start_link({local, Name}, ?MODULE, Init, []).

inc(Server) ->
    gen_server:cast(Server, {add, 1}).

add(Server, N) ->
    gen_server:cast(Server, {add, N}).

get_val(Server) ->
    gen_server:call(Server, get).

stop(Server) ->
    gen_server:stop(Server).

init(Init) ->
    {ok, Init}.

handle_call(get, _From, State) ->
    {reply, State, State};
handle_call(pid, _From, State) ->
    {reply, self(), State};
handle_call(_Req, _From, State) ->
    {reply, {error, unknown}, State}.

handle_cast({add, N}, State) ->
    {noreply, State + N};
handle_cast(_Msg, State) ->
    {noreply, State}.

handle_info(_Info, State) ->
    {noreply, State}.

terminate(_Reason, _State) ->
    ok.
