defmodule Broadway.Producer do
  @moduledoc """
  GenStage-style demand-driven Producer (`:gen_server`).
  Buffers events in an OTP `:queue` and dispatches events only when
  downstream processors request demand via `ask/2`.
  """

  @behaviour :gen_server

  def start_link do
    :gen_server.start_link({:local, __MODULE__}, __MODULE__, [], [])
  end

  def enqueue_many(events) when is_list(events) do
    :gen_server.call(__MODULE__, {:enqueue_many, events})
  end

  def ask(worker_pid, demand) when is_pid(worker_pid) and is_integer(demand) and demand > 0 do
    :gen_server.cast(__MODULE__, {:ask, worker_pid, demand})
  end

  @impl :gen_server
  def init([]) do
    {:ok, %{queue: :queue.new(), waiting: [], dispatched: 0}}
  end

  @impl :gen_server
  def handle_call({:enqueue_many, events}, _from, state) do
    q = enqueue_list(events, state.queue)
    state2 = dispatch_waiting(%{state | queue: q})
    {:reply, :ok, state2}
  end

  def handle_call(_other, _from, state) do
    {:reply, {:error, :unknown}, state}
  end

  @impl :gen_server
  def handle_cast({:ask, worker_pid, demand}, state) do
    {taken, q2} = take_n(demand, state.queue, [])
    taken_count = length(taken)

    state2 =
      case taken_count > 0 do
        true ->
          send(worker_pid, {:events, taken})
          rem_demand = demand - taken_count

          waiting2 =
            case rem_demand > 0 do
              true -> state.waiting ++ [{worker_pid, rem_demand}]
              false -> state.waiting
            end

          %{state | queue: q2, waiting: waiting2, dispatched: state.dispatched + taken_count}

        false ->
          %{state | waiting: state.waiting ++ [{worker_pid, demand}]}
      end

    {:noreply, state2}
  end

  def handle_cast(_msg, state) do
    {:noreply, state}
  end

  @impl :gen_server
  def handle_info(_info, state) do
    {:noreply, state}
  end

  @impl :gen_server
  def terminate(_reason, _state), do: :ok

  @impl :gen_server
  def code_change(_old_vsn, state, _extra), do: {:ok, state}

  defp enqueue_list([], q), do: q
  defp enqueue_list([e | rest], q), do: enqueue_list(rest, :queue.in(e, q))

  defp take_n(0, q, acc), do: {:lists.reverse(acc), q}

  defp take_n(n, q, acc) do
    case :queue.out(q) do
      {:empty, q2} -> {:lists.reverse(acc), q2}
      {{:value, item}, q2} -> take_n(n - 1, q2, [item | acc])
    end
  end

  defp dispatch_waiting(%{waiting: []} = state), do: state

  defp dispatch_waiting(%{waiting: [{worker_pid, demand} | rest], queue: q} = state) do
    case :queue.is_empty(q) do
      true ->
        state

      false ->
        {taken, q2} = take_n(demand, q, [])
        cnt = length(taken)
        send(worker_pid, {:events, taken})
        rem_demand = demand - cnt

        rest2 =
          case rem_demand > 0 do
            true -> rest ++ [{worker_pid, rem_demand}]
            false -> rest
          end

        dispatch_waiting(%{
          state
          | queue: q2,
            waiting: rest2,
            dispatched: state.dispatched + cnt
        })
    end
  end
end

defmodule Broadway.Batcher do
  @moduledoc """
  Aggregates processed messages into fixed-size batches (`batch_size`)
  and tracks pipeline telemetry (`processed`, `batches`, `sum`, `failed`).
  """

  @behaviour :gen_server

  def start_link(batch_size) when is_integer(batch_size) and batch_size > 0 do
    :gen_server.start_link({:local, __MODULE__}, __MODULE__, [batch_size], [])
  end

  def push(value) do
    :gen_server.call(__MODULE__, {:push, value})
  end

  def flush do
    :gen_server.call(__MODULE__, :flush)
  end

  def stats do
    :gen_server.call(__MODULE__, :stats)
  end

  @impl :gen_server
  def init([batch_size]) do
    state = %{
      batch_size: batch_size,
      buffer: [],
      buf_len: 0,
      processed: 0,
      batches: 0,
      sum: 0,
      failed: 0
    }

    {:ok, state}
  end

  @impl :gen_server
  def handle_call({:push, value}, _from, state) do
    buf2 = [value | state.buffer]
    len2 = state.buf_len + 1
    proc2 = state.processed + 1
    sum2 = state.sum + value

    state2 =
      case len2 >= state.batch_size do
        true ->
          %{
            state
            | buffer: [],
              buf_len: 0,
              processed: proc2,
              batches: state.batches + 1,
              sum: sum2
          }

        false ->
          %{state | buffer: buf2, buf_len: len2, processed: proc2, sum: sum2}
      end

    {:reply, :ok, state2}
  end

  def handle_call(:flush, _from, state) do
    state2 =
      case state.buf_len > 0 do
        true -> %{state | buffer: [], buf_len: 0, batches: state.batches + 1}
        false -> state
      end

    {:reply, :ok, state2}
  end

  def handle_call(:stats, _from, state) do
    reply = %{
      processed: state.processed,
      batches: state.batches,
      sum: state.sum,
      failed: state.failed
    }

    {:reply, reply, state}
  end

  def handle_call(_other, _from, state) do
    {:reply, {:error, :unknown}, state}
  end

  @impl :gen_server
  def handle_cast(_msg, state), do: {:noreply, state}

  @impl :gen_server
  def handle_info(_info, state), do: {:noreply, state}

  @impl :gen_server
  def terminate(_reason, _state), do: :ok

  @impl :gen_server
  def code_change(_old_vsn, state, _extra), do: {:ok, state}
end
