-module(dist_node).

-behaviour(gen_server).

-export([
    start_node/3,
    node_name/0,
    nodes/0,
    ping/1,
    ping/2,
    send_remote/3,
    rpc_call/4,
    remote_spawn/4,
    accept_loop/1,
    handle_peer_conn/1,
    rpc_worker/5
]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2, terminate/2, code_change/3]).

start_node(NodeName, Port, Cookie) ->
    dist_epmd:init(),
    dist_epmd:register_node(NodeName, "127.0.0.1", Port),
    gen_server:start_link({local, ?MODULE}, ?MODULE, [NodeName, Port, Cookie], []).

node_name() ->
    gen_server:call(?MODULE, node_name).

nodes() ->
    gen_server:call(?MODULE, nodes).

ping(RemoteNode) ->
    gen_server:call(?MODULE, {ping, RemoteNode, default}).

ping(RemoteNode, Cookie) ->
    gen_server:call(?MODULE, {ping, RemoteNode, Cookie}).

send_remote(RegName, RemoteNode, Msg) ->
    gen_server:call(?MODULE, {send_remote, RegName, RemoteNode, Msg}).

rpc_call(RemoteNode, Mod, Fun, Args) ->
    RpcId = ets:update_counter(dist_rpc_waiters, rpc_seq, 1),
    ok = gen_server:call(?MODULE, {register_rpc, RpcId, erlang:self()}),
    ok = gen_server:call(?MODULE, {send_packet, RemoteNode, {rpc_call, RpcId, node_name(), Mod, Fun, Args}}),
    receive
        {dist_rpc_reply, RpcId, Result} ->
            Result
    after 5000 ->
        {badrpc, timeout}
    end.

remote_spawn(RemoteNode, Mod, Fun, Args) ->
    gen_server:call(?MODULE, {send_packet, RemoteNode, {remote_spawn, node_name(), Mod, Fun, Args}}).

init([NodeName, Port, Cookie]) ->
    ets:new(dist_rpc_waiters, [named_table, public, set]),
    ets:insert(dist_rpc_waiters, {rpc_seq, 0}),
    {ok, ListenSock} = gen_tcp:listen(Port, [binary, {active, false}, {reuseaddr, true}]),
    erlang:spawn(?MODULE, accept_loop, [ListenSock]),
    State = #{
        name => NodeName,
        port => Port,
        cookie => Cookie,
        peers => #{}
    },
    {ok, State}.

handle_call(node_name, _From, #{name := Name} = State) ->
    {reply, Name, State};

handle_call(nodes, _From, #{peers := Peers} = State) ->
    {reply, maps:keys(Peers), State};

handle_call({ping, RemoteNode, CookieOpt}, _From, #{name := LocalName, port := LocalPort, cookie := LocalCookie, peers := Peers} = State) ->
    UseCookie = case CookieOpt of
        default -> LocalCookie;
        Other -> Other
    end,
    case maps:is_key(RemoteNode, Peers) andalso CookieOpt =:= default of
        true ->
            {reply, pong, State};
        false ->
            case dist_epmd:lookup(RemoteNode) of
                {ok, Host, Port} ->
                    case connect_and_handshake(Host, Port, LocalName, LocalPort, UseCookie) of
                        {ok, Sock} ->
                            ConnPid = erlang:spawn(?MODULE, handle_peer_conn, [{connected, RemoteNode, Sock}]),
                            Peers2 = maps:put(RemoteNode, ConnPid, Peers),
                            {reply, pong, State#{peers => Peers2}};
                        {error, _Reason} ->
                            {reply, pang, State}
                    end;
                not_found ->
                    {reply, pang, State}
            end
    end;

handle_call({send_remote, RegName, RemoteNode, Msg}, _From, State) ->
    Packet = {reg_send, RegName, maps:get(name, State), Msg},
    {Reply, State2} = deliver_to_peer(RemoteNode, Packet, State),
    {reply, Reply, State2};

handle_call({send_packet, RemoteNode, Packet}, _From, State) ->
    {Reply, State2} = deliver_to_peer(RemoteNode, Packet, State),
    {reply, Reply, State2};

handle_call({register_rpc, Ref, CallerPid}, _From, State) ->
    ets:insert(dist_rpc_waiters, {Ref, CallerPid}),
    {reply, ok, State};

handle_call({auth_incoming, PeerNode, PeerCookie, ConnPid}, _From, #{name := LocalName, cookie := LocalCookie, peers := Peers} = State) ->
    case PeerCookie =:= LocalCookie of
        true ->
            Peers2 = maps:put(PeerNode, ConnPid, Peers),
            {reply, {ok, LocalName}, State#{peers => Peers2}};
        false ->
            {reply, {error, bad_cookie}, State}
    end;

handle_call(_Other, _From, State) ->
    {reply, {error, unknown}, State}.

handle_cast({peer_down, PeerNode}, #{peers := Peers} = State) ->
    {noreply, State#{peers => maps:remove(PeerNode, Peers)}};

handle_cast(_Msg, State) ->
    {noreply, State}.

handle_info(_Info, State) ->
    {noreply, State}.

terminate(_Reason, _State) ->
    ok.

code_change(_OldVsn, State, _Extra) ->
    {ok, State}.

deliver_to_peer(RemoteNode, Packet, #{name := LocalName, port := LocalPort, cookie := LocalCookie, peers := Peers} = State) ->
    case maps:find(RemoteNode, Peers) of
        {ok, ConnPid} ->
            ConnPid ! {send_term, Packet},
            {ok, State};
        error ->
            case dist_epmd:lookup(RemoteNode) of
                {ok, Host, Port} ->
                    case connect_and_handshake(Host, Port, LocalName, LocalPort, LocalCookie) of
                        {ok, Sock} ->
                            ConnPid = erlang:spawn(?MODULE, handle_peer_conn, [{connected, RemoteNode, Sock}]),
                            ConnPid ! {send_term, Packet},
                            {ok, State#{peers => maps:put(RemoteNode, ConnPid, Peers)}};
                        {error, Reason} ->
                            {{error, Reason}, State}
                    end;
                not_found ->
                    {{error, noconnection}, State}
            end
    end.

%% ---------------------------------------------------------------------------
%% TCP + ETF Framing (4-byte big-endian length prefix + term_to_binary)
%% ---------------------------------------------------------------------------

encode_packet(Term) ->
    Bin = erlang:term_to_binary(Term),
    Len = byte_size(Bin),
    erlang:iolist_to_binary([
        (Len bsr 24) band 255,
        (Len bsr 16) band 255,
        (Len bsr 8) band 255,
        Len band 255,
        Bin
    ]).

decode_packet(Bin) when byte_size(Bin) < 4 ->
    incomplete;
decode_packet(Bin) ->
    [B3, B2, B1, B0] = erlang:binary_to_list(binary:part(Bin, 0, 4)),
    Len = (B3 bsl 24) bor (B2 bsl 16) bor (B1 bsl 8) bor B0,
    case byte_size(Bin) >= 4 + Len of
        false ->
            incomplete;
        true ->
            Payload = binary:part(Bin, 4, Len),
            Rest = binary:part(Bin, 4 + Len, byte_size(Bin) - 4 - Len),
            {ok, erlang:binary_to_term(Payload), Rest}
    end.

connect_and_handshake(Host, Port, LocalName, LocalPort, Cookie) ->
    case gen_tcp:connect(Host, Port, [binary, {active, false}]) of
        {ok, Sock} ->
            ok = gen_tcp:send(Sock, encode_packet({dist_hello, LocalName, LocalPort, Cookie})),
            case recv_one_packet(Sock, <<>>, 500) of
                {ok, {dist_welcome, _RemoteName, ok}, _Rest} ->
                    {ok, Sock};
                _Other ->
                    gen_tcp:close(Sock),
                    {error, auth_failed}
            end;
        {error, Reason} ->
            {error, Reason}
    end.

recv_one_packet(_Sock, _Buf, 0) ->
    {error, timeout};
recv_one_packet(Sock, Buf, Tries) ->
    case decode_packet(Buf) of
        {ok, Term, Rest} ->
            {ok, Term, Rest};
        incomplete ->
            case gen_tcp:recv(Sock, 0, 0) of
                {ok, Chunk} ->
                    recv_one_packet(Sock, erlang:iolist_to_binary([Buf, Chunk]), Tries);
                {error, timeout} ->
                    receive after 2 -> ok end,
                    recv_one_packet(Sock, Buf, Tries - 1);
                {error, Reason} ->
                    {error, Reason}
            end
    end.

accept_loop(ListenSock) ->
    case gen_tcp:accept(ListenSock, 0) of
        {ok, ClientSock} ->
            erlang:spawn(?MODULE, handle_peer_conn, [{incoming, ClientSock}]),
            accept_loop(ListenSock);
        {error, timeout} ->
            receive after 1 -> ok end,
            accept_loop(ListenSock);
        {error, _Reason} ->
            ok
    end.

handle_peer_conn({incoming, Sock}) ->
    case recv_one_packet(Sock, <<>>, 500) of
        {ok, {dist_hello, PeerNode, _PeerPort, PeerCookie}, Rest} ->
            case gen_server:call(?MODULE, {auth_incoming, PeerNode, PeerCookie, erlang:self()}) of
                {ok, LocalName} ->
                    gen_tcp:send(Sock, encode_packet({dist_welcome, LocalName, ok})),
                    peer_loop(PeerNode, Sock, Rest);
                {error, bad_cookie} ->
                    gen_tcp:send(Sock, encode_packet({dist_reject, bad_cookie})),
                    gen_tcp:close(Sock)
            end;
        _ ->
            gen_tcp:close(Sock)
    end;
handle_peer_conn({connected, PeerNode, Sock}) ->
    peer_loop(PeerNode, Sock, <<>>).

peer_loop(PeerNode, Sock, Buf0) ->
    drain_outgoing(Sock),
    {ok, Buf1} = process_incoming_buf(Buf0),
    case gen_tcp:recv(Sock, 0, 0) of
        {ok, Chunk} ->
            peer_loop(PeerNode, Sock, erlang:iolist_to_binary([Buf1, Chunk]));
        {error, timeout} ->
            receive
                {send_term, Term} ->
                    gen_tcp:send(Sock, encode_packet(Term)),
                    peer_loop(PeerNode, Sock, Buf1)
            after 1 ->
                peer_loop(PeerNode, Sock, Buf1)
            end;
        {error, _Reason} ->
            gen_server:cast(?MODULE, {peer_down, PeerNode}),
            gen_tcp:close(Sock)
    end.

drain_outgoing(Sock) ->
    receive
        {send_term, Term} ->
            gen_tcp:send(Sock, encode_packet(Term)),
            drain_outgoing(Sock)
    after 0 ->
        ok
    end.

process_incoming_buf(Buf) ->
    case decode_packet(Buf) of
        incomplete ->
            {ok, Buf};
        {ok, Packet, Rest} ->
            dispatch_dist_packet(Packet),
            process_incoming_buf(Rest)
    end.

dispatch_dist_packet({reg_send, RegName, _FromNode, Msg}) ->
    case erlang:whereis(RegName) of
        undefined -> ok;
        Pid -> Pid ! Msg
    end;
dispatch_dist_packet({rpc_call, Ref, FromNode, Mod, Fun, Args}) ->
    erlang:spawn(?MODULE, rpc_worker, [FromNode, Ref, Mod, Fun, Args]);
dispatch_dist_packet({rpc_reply, Ref, Result}) ->
    case ets:lookup(dist_rpc_waiters, Ref) of
        [{Ref, CallerPid}] ->
            ets:delete(dist_rpc_waiters, Ref),
            CallerPid ! {dist_rpc_reply, Ref, Result};
        [] ->
            ok
    end;
dispatch_dist_packet({remote_spawn, _FromNode, Mod, Fun, Args}) ->
    erlang:spawn(Mod, Fun, Args);
dispatch_dist_packet(_Other) ->
    ok.

rpc_worker(FromNode, Ref, Mod, Fun, Args) ->
    Result = erlang:apply(Mod, Fun, Args),
    gen_server:call(?MODULE, {send_packet, FromNode, {rpc_reply, Ref, Result}}).
