defmodule HelloWeb.PageController do
  use Phoenix.Controller

  def index(conn, _params) do
    pid_bin = :erlang.list_to_binary(:erlang.pid_to_list(:erlang.self()))
    scheds_bin = :erlang.integer_to_binary(:erlang.system_info(:schedulers))
    numa_bin = :erlang.integer_to_binary(:erlang.system_info(:numa_nodes))

    body =
      :erlang.iolist_to_binary([
        "<!DOCTYPE html>\n",
        "<html><head><title>Phoenix on xbeam</title></head><body>\n",
        "<h1>Hello from Phoenix on xbeam!</h1>\n",
        "<p>Pure LLVM IR BEAM VM running compiled Elixir/Phoenix bytecode natively.</p>\n",
        "<ul>\n",
        "  <li>Process PID: <code>", pid_bin, "</code></li>\n",
        "  <li>SMP Schedulers: <strong>", scheds_bin, "</strong></li>\n",
        "  <li>NUMA Nodes: <strong>", numa_bin, "</strong></li>\n",
        "</ul>\n",
        "</body></html>\n"
      ])

    html(conn, body)
  end

  def hello(conn, %{"name" => name}) do
    body =
      :erlang.iolist_to_binary([
        "<!DOCTYPE html>\n",
        "<html><head><title>Hello, ", name, "</title></head><body>\n",
        "<h1>Hello, ", name, " from Phoenix on xbeam!</h1>\n",
        "</body></html>\n"
      ])

    html(conn, body)
  end

  def status(conn, _params) do
    scheds = :erlang.system_info(:schedulers)
    numa = :erlang.system_info(:numa_nodes)

    json(conn, [
      {"status", "ok"},
      {"vm", "xbeam"},
      {"framework", "phoenix"},
      {"schedulers", scheds},
      {"numa_nodes", numa}
    ])
  end

  def health(conn, _params) do
    text(conn, "ok")
  end
end
