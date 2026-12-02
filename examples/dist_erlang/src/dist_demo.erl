-module(dist_demo).

-export([start_node_a/0, start_node_b/0, echo_loop/0, remote_worker/2]).

-define(COOKIE, xbeam_secret_cookie).

%% OS Process 2: node_b@127.0.0.1 on port 9102
start_node_b() ->
    {ok, _Pid} = dist_node:start_node('node_b@127.0.0.1', 9102, ?COOKIE),
    EchoPid = erlang:spawn(?MODULE, echo_loop, []),
    erlang:register(echo_srv, EchoPid),
    io:format("node_b@127.0.0.1 ready on port 9102~n", []),
    stay_alive().

echo_loop() ->
    receive
        {ping, FromNode, ReplyReg, Payload} ->
            ok = dist_node:send_remote(ReplyReg, FromNode, {pong, Payload, dist_node:node_name()}),
            echo_loop();
        stop ->
            ok
    end.

remote_worker(FromNode, ReplyReg) ->
    ok = dist_node:send_remote(ReplyReg, FromNode, {remote_spawn_ok, dist_node:node_name()}).

stay_alive() ->
    receive
        stop -> ok
    after 1000 ->
        stay_alive()
    end.

%% OS Process 1: node_a@127.0.0.1 on port 9101
start_node_a() ->
    try
        {ok, _Pid} = dist_node:start_node('node_a@127.0.0.1', 9101, ?COOKIE),
        erlang:register(node_a_inbox, erlang:self()),

        %% 1. Verify bad cookie is rejected
        pang = dist_node:ping('node_b@127.0.0.1', wrong_secret_cookie),

        %% 2. Connect with valid secret cookie
        pong = wait_ping('node_b@127.0.0.1', 20),
        ['node_b@127.0.0.1'] = dist_node:nodes(),

        %% 3. Remote message passing: {echo_srv, 'node_b@127.0.0.1'} ! {ping, ...}
        ok = dist_node:send_remote(echo_srv, 'node_b@127.0.0.1', {ping, 'node_a@127.0.0.1', node_a_inbox, hello}),
        PongRes = receive
            {pong, hello, 'node_b@127.0.0.1'} -> pong
        after 5000 ->
            timeout
        end,
        pong = PongRes,

        %% 4. Remote RPC: lists:sum([1,2,3,4,5]) -> 15 on node_b
        RpcSum = dist_node:rpc_call('node_b@127.0.0.1', lists, sum, [[1, 2, 3, 4, 5]]),
        15 = RpcSum,

        %% 5. Remote process spawn on node_b replying back to node_a
        ok = dist_node:remote_spawn('node_b@127.0.0.1', dist_demo, remote_worker, ['node_a@127.0.0.1', node_a_inbox]),
        SpawnRes = receive
            {remote_spawn_ok, 'node_b@127.0.0.1'} -> remote_spawn_ok
        after 5000 ->
            timeout
        end,
        remote_spawn_ok = SpawnRes,

        io:format("~p~n", [{ok, dist_verified, PongRes, RpcSum, SpawnRes}]),
        ok
    catch
        Class:Reason:Stack ->
            io:format("DIST_ERR ~p:~p stack=~p~n", [Class, Reason, Stack]),
            {error, Reason}
    end.

wait_ping(_Node, 0) ->
    pang;
wait_ping(Node, Tries) ->
    case dist_node:ping(Node) of
        pong ->
            pong;
        pang ->
            receive after 50 -> ok end,
            wait_ping(Node, Tries - 1)
    end.
