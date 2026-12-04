-module(t16_tty_ports).
-export([main/0]).

main() ->
    %% 1. Piped stdin via io:get_line/1
    Line = io:get_line(""),
    "hello_xbeam\n" = Line,

    %% 2. prim_tty:isatty/1 & prim_tty:write/2
    IsTty = prim_tty:isatty(stdin),
    true = is_boolean(IsTty),
    _ = prim_tty:write(tty, <<>>),

    %% 3. Legacy Port Driver BIFs: open_port({spawn_driver, ...}), port_command, port_control, port_info, ports, port_close
    Self = self(),
    Port = erlang:open_port({spawn_driver, "tty_sl"}, []),
    true = is_port(Port),
    Ports = erlang:ports(),
    true = is_list(Ports) andalso lists:member(Port, Ports),
    true = erlang:port_command(Port, <<"ping">>),
    Ctrl = erlang:port_control(Port, 1, <<"echo">>),
    true = is_binary(Ctrl) orelse is_list(Ctrl),
    Info = erlang:port_info(Port),
    true = is_list(Info),
    {connected, Self} = erlang:port_info(Port, connected),
    {name, _Name} = erlang:port_info(Port, name),
    true = erlang:port_close(Port),

    %% 4. erl_ddll:loaded_drivers/0
    {ok, Drivers} = erl_ddll:loaded_drivers(),
    true = is_list(Drivers) andalso lists:member("tty_sl", Drivers),

    Res = {ok, tty_ok, ports_ok, ddll_ok},
    io:format("~p~n", [Res]),
    Res.
