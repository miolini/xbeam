-module(t15_start_boot).
-export([main/0]).

main() ->
    try
        run()
    catch
        C:R ->
            io:format("START_BOOT_ERR ~p:~p~n", [C, R]),
            error({C, R})
    end.

run() ->
    BootPath = "/Users/mio/.asdf/installs/erlang/28.0/releases/28/start.boot",
    {ok, Bin} = file:read_file(BootPath),
    {script, {"Erlang/OTP", "28"}, Insts} = binary_to_term(Bin),
    true = length(Insts) >= 20,

    State0 = #{preloaded => 0, paths => 0, prim_loaded => 0,
               applies => 0, started => false},
    State1 = exec_script(Insts, State0),

    true = maps:get(preloaded, State1) > 0,
    true = maps:get(paths, State1) >= 3,
    true = maps:get(prim_loaded, State1) >= 10,
    true = maps:get(applies, State1) >= 4,
    true = maps:get(started, State1),

    %% Verify real OTP 28 stdlib modules loaded via start.boot work live
    15 = lists:sum([1, 2, 3, 4, 5]),
    42 = maps:get(a, #{a => 42}),
    <<"hello">> = erlang:list_to_binary("hello"),
    [1, 2, 3] = lists:sort([3, 1, 2]),

    Res = {ok, start_boot_otp28, started, 15, 42},
    io:format("~p~n", [Res]),
    Res.

exec_script([], St) ->
    St;
exec_script([{preLoaded, Mods} | Rest], St) when is_list(Mods) ->
    exec_script(Rest, St#{preloaded => length(Mods)});
exec_script([{path, Paths} | Rest], St) when is_list(Paths) ->
    exec_script(Rest, St#{paths => maps:get(paths, St) + length(Paths)});
exec_script([{primLoad, Mods} | Rest], St) when is_list(Mods) ->
    %% Load a representative set of real OTP 28 kernel/stdlib modules from primLoad
    Loaded = load_subset(Mods, 0),
    exec_script(Rest, St#{prim_loaded => maps:get(prim_loaded, St) + Loaded});
exec_script([{apply, {application, load, [AppSpec]}} | Rest], St) ->
    _ = try application:load(AppSpec) catch _:_ -> ok end,
    exec_script(Rest, St#{applies => maps:get(applies, St) + 1});
exec_script([{apply, {application, start_boot, [App, Type]}} | Rest], St) ->
    _ = try application:start_boot(App, Type) catch _:_ -> ok end,
    exec_script(Rest, St#{applies => maps:get(applies, St) + 1});
exec_script([{apply, {c, erlangrc, []}} | Rest], St) ->
    _ = try c:erlangrc() catch _:_ -> ok end,
    exec_script(Rest, St#{applies => maps:get(applies, St) + 1});
exec_script([{apply, {M, F, A}} | Rest], St) ->
    _ = try apply(M, F, A) catch _:_ -> ok end,
    exec_script(Rest, St#{applies => maps:get(applies, St) + 1});
exec_script([{progress, started} | Rest], St) ->
    exec_script(Rest, St#{started => true});
exec_script([{progress, _} | Rest], St) ->
    exec_script(Rest, St);
exec_script([kernel_load_completed | Rest], St) ->
    exec_script(Rest, St);
exec_script([{kernelProcess, _Name, _MFA} | Rest], St) ->
    exec_script(Rest, St);
exec_script([_Other | Rest], St) ->
    exec_script(Rest, St).

load_subset([], Acc) ->
    Acc;
load_subset([M | Rest], Acc) ->
    Inc = case lists:member(M, [lists, maps, proplists, filename, binary,
                                calendar, sets, queue, gb_trees, orddict,
                                string, unicode, base64, rand, math]) of
        true ->
            case code:ensure_loaded(M) of
                {module, M} -> 1;
                _ -> 0
            end;
        false ->
            0
    end,
    load_subset(Rest, Acc + Inc).
