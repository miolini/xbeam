defmodule Phoenix.Controller do
  @moduledoc """
  Phoenix controller response helpers (html/2, json/2, text/2, put_status/2).
  """

  defmacro __using__(_opts) do
    quote do
      import Plug.Conn,
        only: [
          put_status: 2,
          put_resp_header: 3,
          put_resp_content_type: 2,
          send_resp: 3,
          assign: 3
        ]

      import Phoenix.Controller, only: [html: 2, json: 2, text: 2]
    end
  end

  def put_status(%Plug.Conn{} = conn, status) when is_integer(status) do
    Plug.Conn.put_status(conn, status)
  end

  def html(%Plug.Conn{} = conn, data) do
    status = default_status(conn.status)

    conn
    |> Plug.Conn.put_resp_content_type("text/html")
    |> Plug.Conn.send_resp(status, data)
  end

  def text(%Plug.Conn{} = conn, data) do
    status = default_status(conn.status)

    conn
    |> Plug.Conn.put_resp_content_type("text/plain")
    |> Plug.Conn.send_resp(status, data)
  end

  def json(%Plug.Conn{} = conn, data) do
    status = default_status(conn.status)
    body = encode_json(data)

    conn
    |> Plug.Conn.put_resp_content_type("application/json")
    |> Plug.Conn.send_resp(status, body)
  end

  defp default_status(nil), do: 200
  defp default_status(status), do: status

  @doc """
  Minimal zero-dependency JSON encoder supporting maps, keyword/pair lists,
  lists, binaries, integers, booleans, nil, and atoms.
  """
  def encode_json(data) do
    :erlang.iolist_to_binary(encode_value(data))
  end

  defp encode_value(nil), do: "null"
  defp encode_value(true), do: "true"
  defp encode_value(false), do: "false"

  defp encode_value(n) when is_integer(n) do
    :erlang.integer_to_binary(n)
  end

  defp encode_value(s) when is_binary(s) do
    [?", escape_json_string(s), ?"]
  end

  defp encode_value(a) when is_atom(a) do
    [?", escape_json_string(:erlang.atom_to_binary(a, :utf8)), ?"]
  end

  defp encode_value(m) when is_map(m) do
    pairs = :maps.to_list(m)
    [?{, encode_object_pairs(pairs), ?}]
  end

  defp encode_value(list) when is_list(list) do
    case is_kv_list(list) do
      true -> [?{, encode_object_pairs(list), ?}]
      false -> [?[, encode_array_items(list), ?]]
    end
  end

  defp is_kv_list([]), do: false
  defp is_kv_list([{k, _v} | rest]) when is_binary(k) or is_atom(k), do: is_kv_list_tail(rest)
  defp is_kv_list(_), do: false

  defp is_kv_list_tail([]), do: true
  defp is_kv_list_tail([{k, _v} | rest]) when is_binary(k) or is_atom(k), do: is_kv_list_tail(rest)
  defp is_kv_list_tail(_), do: false

  defp encode_object_pairs([]), do: []

  defp encode_object_pairs([{k, v}]) do
    [encode_key(k), ?:, encode_value(v)]
  end

  defp encode_object_pairs([{k, v} | rest]) do
    [encode_key(k), ?:, encode_value(v), ?,, encode_object_pairs(rest)]
  end

  defp encode_key(k) when is_binary(k), do: [?", escape_json_string(k), ?"]
  defp encode_key(k) when is_atom(k), do: [?", escape_json_string(:erlang.atom_to_binary(k, :utf8)), ?"]

  defp encode_array_items([]), do: []
  defp encode_array_items([x]), do: [encode_value(x)]
  defp encode_array_items([x | rest]), do: [encode_value(x), ?,, encode_array_items(rest)]

  defp escape_json_string(bin) do
    escape_bytes(:erlang.binary_to_list(bin))
  end

  defp escape_bytes([]), do: []
  defp escape_bytes([?" | rest]), do: [?\\, ?" | escape_bytes(rest)]
  defp escape_bytes([?\\ | rest]), do: [?\\, ?\\ | escape_bytes(rest)]
  defp escape_bytes([?\n | rest]), do: [?\\, ?n | escape_bytes(rest)]
  defp escape_bytes([?\r | rest]), do: [?\\, ?r | escape_bytes(rest)]
  defp escape_bytes([?\t | rest]), do: [?\\, ?t | escape_bytes(rest)]
  defp escape_bytes([b | rest]), do: [b | escape_bytes(rest)]
end
