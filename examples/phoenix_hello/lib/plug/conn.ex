defmodule Plug.Conn do
  @moduledoc """
  The Plug connection struct and response helpers for xbeam.
  """

  defstruct method: "GET",
            request_path: "/",
            query_string: "",
            req_headers: [],
            resp_headers: [],
            status: nil,
            resp_body: "",
            params: %{},
            assigns: %{},
            state: :unset

  def put_status(%Plug.Conn{} = conn, status) when is_integer(status) do
    %{conn | status: status}
  end

  def put_resp_header(%Plug.Conn{resp_headers: headers} = conn, key, value)
      when is_binary(key) and is_binary(value) do
    %{conn | resp_headers: replace_header(headers, key, value)}
  end

  def put_resp_content_type(%Plug.Conn{} = conn, content_type) when is_binary(content_type) do
    put_resp_header(conn, "content-type", content_type <> "; charset=utf-8")
  end

  def send_resp(%Plug.Conn{} = conn, status, body) when is_integer(status) and is_binary(body) do
    %{conn | status: status, resp_body: body, state: :sent}
  end

  def send_resp(%Plug.Conn{} = conn, status, body) when is_integer(status) and is_list(body) do
    %{conn | status: status, resp_body: :erlang.iolist_to_binary(body), state: :sent}
  end

  def assign(%Plug.Conn{assigns: assigns} = conn, key, value) when is_atom(key) do
    %{conn | assigns: :maps.put(key, value, assigns)}
  end

  defp replace_header([], key, value), do: [{key, value}]

  defp replace_header([{key, _old} | rest], key, value) do
    [{key, value} | rest]
  end

  defp replace_header([pair | rest], key, value) do
    [pair | replace_header(rest, key, value)]
  end
end
