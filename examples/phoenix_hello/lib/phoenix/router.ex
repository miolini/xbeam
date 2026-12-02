defmodule Phoenix.Router do
  @moduledoc """
  Compile-time Phoenix Router macro DSL supporting static and dynamic `:param` segments.
  Compiles routes directly into BEAM pattern-matching clauses for zero-overhead dispatch on xbeam.
  """

  defmacro __using__(_opts) do
    quote do
      import Phoenix.Router, only: [get: 3, post: 3, match: 4]
      Module.register_attribute(__MODULE__, :phoenix_routes, accumulate: true)
      @before_compile Phoenix.Router
    end
  end

  defmacro get(path, controller, action) do
    quote do
      Phoenix.Router.match("GET", unquote(path), unquote(controller), unquote(action))
    end
  end

  defmacro post(path, controller, action) do
    quote do
      Phoenix.Router.match("POST", unquote(path), unquote(controller), unquote(action))
    end
  end

  defmacro match(method, path, controller, action) do
    quote do
      @phoenix_routes {unquote(method), unquote(path), unquote(controller), unquote(action)}
    end
  end

  defmacro __before_compile__(env) do
    routes =
      env.module
      |> Module.get_attribute(:phoenix_routes)
      |> Enum.reverse()

    clauses =
      for {method, path, controller, action} <- routes do
        {seg_patterns, param_pairs} = compile_path(path)
        params_ast = {:%{}, [], param_pairs}

        quote do
          def dispatch(unquote(method), unquote(seg_patterns), %Plug.Conn{} = conn) do
            params = unquote(params_ast)
            conn = %{conn | params: params}
            :erlang.apply(unquote(controller), unquote(action), [conn, params])
          end
        end
      end

    quote do
      def call(%Plug.Conn{method: method, request_path: path} = conn) do
        segments = Phoenix.Router.split_path(path)
        dispatch(method, segments, conn)
      end

      unquote_splicing(clauses)

      def dispatch(_method, _segments, %Plug.Conn{} = conn) do
        conn
        |> Plug.Conn.put_resp_content_type("text/plain")
        |> Plug.Conn.send_resp(404, "404 Not Found")
      end
    end
  end

  # Compile-time helper (executes in elixirc during macro expansion)
  defp compile_path(path) do
    segments = String.split(path, "/", trim: true)

    {patterns, params} =
      Enum.reduce(segments, {[], []}, fn
        ":" <> param_name, {pats, ps} ->
          var = Macro.var(String.to_atom("param_" <> param_name), __MODULE__)
          {[var | pats], [{param_name, var} | ps]}

        literal, {pats, ps} ->
          {[literal | pats], ps}
      end)

    {Enum.reverse(patterns), Enum.reverse(params)}
  end

  # Runtime helper (executes on xbeam using only :binary.split/2 + pattern matching)
  def split_path(path) when is_binary(path) do
    drop_empty(split_all(path, "/"))
  end

  defp split_all(bin, sep) do
    case :binary.split(bin, sep) do
      [head, rest] -> [head | split_all(rest, sep)]
      [only] -> [only]
    end
  end

  defp drop_empty([]), do: []
  defp drop_empty(["" | rest]), do: drop_empty(rest)
  defp drop_empty([seg | rest]), do: [seg | drop_empty(rest)]
end
