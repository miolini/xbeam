defmodule Phoenix.Endpoint do
  @moduledoc """
  Phoenix Endpoint and concurrent HTTP/1.1 TCP server running natively on xbeam.
  Accepts TCP connections via :gen_tcp and spawns an Erlang process per request
  so connections execute across xbeam's multi-core NUMA schedulers.
  """

  defmacro __using__(opts) do
    router = Keyword.fetch!(opts, :router)
    port = Keyword.get(opts, :port, 4000)
    supervisor = Keyword.get(opts, :supervisor, nil)
    on_request = Keyword.get(opts, :on_request, nil)

    quote do
      def start do
        Phoenix.Endpoint.start_server(
          unquote(router),
          unquote(port),
          unquote(supervisor),
          unquote(on_request)
        )
      end

      def start(custom_port) when is_integer(custom_port) do
        Phoenix.Endpoint.start_server(
          unquote(router),
          custom_port,
          unquote(supervisor),
          unquote(on_request)
        )
      end

      def router, do: unquote(router)
      def port, do: unquote(port)
    end
  end

  def start_server(router, port) when is_atom(router) and is_integer(port) do
    start_server(router, port, nil, nil)
  end

  def start_server(router, port, supervisor, on_request)
      when is_atom(router) and is_integer(port) do
    start_supervisor(supervisor)

    case :gen_tcp.listen(port, [:binary, {:active, false}, {:reuseaddr, true}]) do
      {:ok, listen_sock} ->
        scheds = :erlang.system_info(:schedulers)
        numa = :erlang.system_info(:numa_nodes)

        :io.format(
          ~c"Phoenix.Endpoint listening on http://0.0.0.0:~p (schedulers=~p, numa_nodes=~p, otp=true)~n",
          [port, scheds, numa]
        )

        accept_loop(listen_sock, router, on_request)

      {:error, reason} ->
        :io.format(~c"Phoenix.Endpoint failed to listen on port ~p: ~p~n", [port, reason])
        {:error, reason}
    end
  end

  defp start_supervisor(nil), do: :ok

  defp start_supervisor(supervisor) when is_atom(supervisor) do
    case :erlang.apply(supervisor, :start_link, []) do
      {:ok, sup_pid} ->
        :io.format(~c"OTP Supervisor ~p started (pid=~p)~n", [supervisor, sup_pid])
        {:ok, sup_pid}

      other ->
        :io.format(~c"OTP Supervisor ~p start returned: ~p~n", [supervisor, other])
        other
    end
  end

  defp accept_loop(listen_sock, router, on_request) do
    case :gen_tcp.accept(listen_sock) do
      {:ok, client_sock} ->
        :erlang.spawn(Phoenix.Endpoint, :handle_connection, [client_sock, router, on_request])
        accept_loop(listen_sock, router, on_request)

      {:error, _reason} ->
        :ok
    end
  end

  def handle_connection(socket, router) do
    handle_connection(socket, router, nil)
  end

  def handle_connection(socket, router, on_request) do
    case :gen_tcp.recv(socket, 0) do
      {:ok, raw_request} ->
        run_hook(on_request)
        conn = parse_request(raw_request)
        resp_conn = :erlang.apply(router, :call, [conn])
        response = format_response(resp_conn)
        :gen_tcp.send(socket, response)
        :gen_tcp.close(socket)

      {:error, _reason} ->
        :gen_tcp.close(socket)
    end
  end

  defp run_hook(nil), do: :ok

  defp run_hook({mod, fun, args}) do
    :erlang.apply(mod, fun, args)
  end

  def parse_request(raw) when is_binary(raw) do
    {req_line, rest} = split_once(raw, "\r\n")
    {method, target} = parse_request_line(req_line)
    {path, query_string} = split_target(target)
    headers = parse_headers(rest)

    %Plug.Conn{
      method: method,
      request_path: path,
      query_string: query_string,
      req_headers: headers
    }
  end

  defp parse_request_line(line) do
    case :binary.split(line, " ") do
      [method, rest] ->
        case :binary.split(rest, " ") do
          [target, _version] -> {method, target}
          [target] -> {method, target}
        end

      _ ->
        {"GET", "/"}
    end
  end

  defp split_target(target) do
    case :binary.split(target, "?") do
      [path, qs] -> {path, qs}
      [path] -> {path, ""}
    end
  end

  defp parse_headers(""), do: []

  defp parse_headers(rest) do
    case :binary.split(rest, "\r\n") do
      ["", _body] ->
        []

      [line, more] ->
        case parse_header_line(line) do
          {:ok, pair} -> [pair | parse_headers(more)]
          :skip -> parse_headers(more)
        end

      [line] ->
        case parse_header_line(line) do
          {:ok, pair} -> [pair]
          :skip -> []
        end
    end
  end

  defp parse_header_line(""), do: :skip

  defp parse_header_line(line) do
    case :binary.split(line, ": ") do
      [key, val] -> {:ok, {key, val}}
      _ -> :skip
    end
  end

  defp split_once(bin, sep) do
    case :binary.split(bin, sep) do
      [a, b] -> {a, b}
      [a] -> {a, ""}
    end
  end

  def format_response(%Plug.Conn{status: status, resp_headers: headers, resp_body: body}) do
    code = default_code(status)
    body_bin = ensure_binary(body)
    len_bin = :erlang.integer_to_binary(:erlang.byte_size(body_bin))
    code_bin = :erlang.integer_to_binary(code)

    status_line = ["HTTP/1.1 ", code_bin, " ", reason_phrase(code), "\r\n"]
    header_lines = format_headers(headers)

    fixed_headers = [
      "content-length: ",
      len_bin,
      "\r\n",
      "connection: close\r\n",
      "server: Phoenix/xbeam\r\n",
      "\r\n"
    ]

    :erlang.iolist_to_binary([status_line, header_lines, fixed_headers, body_bin])
  end

  defp default_code(nil), do: 200
  defp default_code(code), do: code

  defp ensure_binary(b) when is_binary(b), do: b
  defp ensure_binary(l) when is_list(l), do: :erlang.iolist_to_binary(l)

  defp format_headers([]), do: []

  defp format_headers([{k, v} | rest]) do
    [[k, ": ", v, "\r\n"] | format_headers(rest)]
  end

  defp reason_phrase(200), do: "OK"
  defp reason_phrase(201), do: "Created"
  defp reason_phrase(204), do: "No Content"
  defp reason_phrase(400), do: "Bad Request"
  defp reason_phrase(404), do: "Not Found"
  defp reason_phrase(405), do: "Method Not Allowed"
  defp reason_phrase(500), do: "Internal Server Error"
  defp reason_phrase(_), do: "OK"
end
