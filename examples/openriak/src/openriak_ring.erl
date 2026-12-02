-module(openriak_ring).

-export([ring_size/0, all_indices/0, vnode_name/1, preflist/3]).

ring_size() ->
    16.

all_indices() ->
    [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15].

vnode_name(0)  -> openriak_vnode_0;
vnode_name(1)  -> openriak_vnode_1;
vnode_name(2)  -> openriak_vnode_2;
vnode_name(3)  -> openriak_vnode_3;
vnode_name(4)  -> openriak_vnode_4;
vnode_name(5)  -> openriak_vnode_5;
vnode_name(6)  -> openriak_vnode_6;
vnode_name(7)  -> openriak_vnode_7;
vnode_name(8)  -> openriak_vnode_8;
vnode_name(9)  -> openriak_vnode_9;
vnode_name(10) -> openriak_vnode_10;
vnode_name(11) -> openriak_vnode_11;
vnode_name(12) -> openriak_vnode_12;
vnode_name(13) -> openriak_vnode_13;
vnode_name(14) -> openriak_vnode_14;
vnode_name(15) -> openriak_vnode_15.

%% Consistent hashing preference list: N distinct clockwise partitions.
%% Uses deterministic FNV-1a 32-bit hash over {Bucket, Key}.
preflist(Bucket, Key, N) when N > 0, N =< 16 ->
    H1 = fnv1a_bytes(erlang:binary_to_list(Bucket), 2166136261),
    H2 = fnv1a_bytes([0 | erlang:binary_to_list(Key)], H1),
    Start = H2 rem 16,
    take_clockwise(Start, N).

fnv1a_bytes([], Hash) ->
    Hash;
fnv1a_bytes([B | Rest], Hash) ->
    H1 = (Hash bxor B) * 16777619,
    fnv1a_bytes(Rest, H1 band 4294967295).

take_clockwise(_Idx, 0) ->
    [];
take_clockwise(Idx, Rem) ->
    [Idx | take_clockwise((Idx + 1) rem 16, Rem - 1)].
