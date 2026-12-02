defmodule HelloWeb.StatsServer do
  @moduledoc """
  Real OTP `:gen_server` backed by an `:ets` table (`:phoenix_stats`)
  tracking live HTTP request counts across xbeam's SMP/NUMA schedulers.
  """

  @behaviour :gen_server

  @table :phoenix_stats

  def start_link do
    :gen_server.start_link({:local, __MODULE__}, __MODULE__, [], [])
  end

  def record_request do
    :ets.update_counter(@table, :requests, 1)
  end

  def get_requests do
    :gen_server.call(__MODULE__, :get_requests)
  end

  @impl :gen_server
  def init([]) do
    :ets.new(@table, [:named_table, :public, :set])
    :ets.insert(@table, {:requests, 0})
    {:ok, %{table: @table}}
  end

  @impl :gen_server
  def handle_call(:get_requests, _from, state) do
    count =
      case :ets.lookup(@table, :requests) do
        [{:requests, n}] -> n
        _ -> 0
      end

    {:reply, count, state}
  end

  @impl :gen_server
  def handle_cast(_msg, state) do
    {:noreply, state}
  end

  @impl :gen_server
  def handle_info(_msg, state) do
    {:noreply, state}
  end

  @impl :gen_server
  def terminate(_reason, _state) do
    :ok
  end

  @impl :gen_server
  def code_change(_old_vsn, state, _extra) do
    {:ok, state}
  end
end
