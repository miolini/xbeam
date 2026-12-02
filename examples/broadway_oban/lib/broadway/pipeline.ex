defmodule Broadway.Processor do
  @moduledoc """
  Concurrent Broadway Processor worker (`:gen_server`).
  Pulls demand-limited event batches (`max_demand`) from `Broadway.Producer`,
  transforms each event across xbeam's SMP/NUMA schedulers, and forwards
  results to `Broadway.Batcher`.
  """

  @behaviour :gen_server

  def start_link(worker_id, max_demand) do
    :gen_server.start_link(__MODULE__, [worker_id, max_demand], [])
  end

  @impl :gen_server
  def init([worker_id, max_demand]) do
    Broadway.Producer.ask(:erlang.self(), max_demand)
    {:ok, %{id: worker_id, max_demand: max_demand, handled: 0}}
  end

  @impl :gen_server
  def handle_call(_other, _from, state) do
    {:reply, :ok, state}
  end

  @impl :gen_server
  def handle_cast(_msg, state) do
    {:noreply, state}
  end

  @impl :gen_server
  def handle_info({:events, events}, state) do
    count = process_events(events, 0)
    Broadway.Producer.ask(:erlang.self(), count)
    {:noreply, %{state | handled: state.handled + count}}
  end

  def handle_info(_other, state) do
    {:noreply, state}
  end

  @impl :gen_server
  def terminate(_reason, _state), do: :ok

  @impl :gen_server
  def code_change(_old_vsn, state, _extra), do: {:ok, state}

  defp process_events([], count), do: count

  defp process_events([x | rest], count) do
    transformed = x * 2
    :ok = Broadway.Batcher.push(transformed)
    process_events(rest, count + 1)
  end
end

defmodule Broadway.Pipeline do
  @moduledoc """
  OTP `:supervisor` (`one_for_one`) supervising the Broadway Producer,
  Batcher, and a pool of 4 concurrent Processor workers.
  """

  @behaviour :supervisor

  def start_link(batch_size, max_demand) do
    :supervisor.start_link({:local, __MODULE__}, __MODULE__, [batch_size, max_demand])
  end

  def enqueue_many(events) do
    Broadway.Producer.enqueue_many(events)
  end

  def await_processed(expected) do
    stats = Broadway.Batcher.stats()

    case stats.processed >= expected do
      true ->
        :ok = Broadway.Batcher.flush()
        Broadway.Batcher.stats()

      false ->
        receive do
        after
          5 -> await_processed(expected)
        end
    end
  end

  @impl :supervisor
  def init([batch_size, max_demand]) do
    sup_flags = %{
      strategy: :one_for_one,
      intensity: 10,
      period: 10
    }

    children = [
      %{
        id: Broadway.Producer,
        start: {Broadway.Producer, :start_link, []},
        restart: :permanent,
        shutdown: 5000,
        type: :worker,
        modules: [Broadway.Producer]
      },
      %{
        id: Broadway.Batcher,
        start: {Broadway.Batcher, :start_link, [batch_size]},
        restart: :permanent,
        shutdown: 5000,
        type: :worker,
        modules: [Broadway.Batcher]
      },
      proc_spec(:broadway_proc_1, 1, max_demand),
      proc_spec(:broadway_proc_2, 2, max_demand),
      proc_spec(:broadway_proc_3, 3, max_demand),
      proc_spec(:broadway_proc_4, 4, max_demand)
    ]

    {:ok, {sup_flags, children}}
  end

  defp proc_spec(id, worker_num, max_demand) do
    %{
      id: id,
      start: {Broadway.Processor, :start_link, [worker_num, max_demand]},
      restart: :permanent,
      shutdown: 5000,
      type: :worker,
      modules: [Broadway.Processor]
    }
  end
end
