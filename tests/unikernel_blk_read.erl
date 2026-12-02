-module(unikernel_blk_read).
-export([main/0]).

main() ->
    {ok, Data} = file:read_file("/disk/persist.txt"),
    <<"xbeam_virtio_blk_persisted_across_reboot!">> = Data,
    io:format("UNIKERNEL_BLK_PERSIST_OK ~p~n", [byte_size(Data)]),
    ok.
