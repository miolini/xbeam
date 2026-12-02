-module(unikernel_http).
-export([main/0]).

%% Minimal self-contained HTTP/1.1 + RAM-disk file:* server embedded in
%% bare-metal ARM64 Apple Hypervisor unikernel (VirtIO-Net TCP port 80).
main() ->
    %% 1. Verify bare-metal in-memory RAM-disk file:* HAL
    ok = file:write_file("/ram/hello.txt", <<"Hello from ARM64 HVF Unikernel VirtIO-Net!">>),
    {ok, Body} = file:read_file("/ram/hello.txt"),
    io:format("UNIKERNEL_RAMFS_OK ~p~n", [byte_size(Body)]),

    %% 2. Listen on VirtIO-Net TCP port 80 and serve 1 HTTP/1.1 request
    {ok, LSock} = gen_tcp:listen(80, []),
    io:format("UNIKERNEL_HTTP_LISTENING~n", []),
    {ok, CSock} = gen_tcp:accept(LSock),
    {ok, _Req} = gen_tcp:recv(CSock, 0),
    Resp = <<"HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nContent-Length: 42\r\nConnection: close\r\n\r\nHello from ARM64 HVF Unikernel VirtIO-Net!">>,
    ok = gen_tcp:send(CSock, Resp),
    ok = gen_tcp:close(CSock),
    ok = gen_tcp:close(LSock),
    io:format("UNIKERNEL_HTTP_SERVED_OK~n", []),
    ok.
