-module(unikernel_blk_write).
-export([main/0]).

main() ->
    ok = file:write_file("/disk/persist.txt", <<"xbeam_virtio_blk_persisted_across_reboot!">>),
    {ok, Data} = file:read_file("/disk/persist.txt"),
    <<"xbeam_virtio_blk_persisted_across_reboot!">> = Data,
    io:format("UNIKERNEL_BLK_WRITE_OK ~p~n", [byte_size(Data)]),
    ok.
