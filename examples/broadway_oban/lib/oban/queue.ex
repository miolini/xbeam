defmodule Oban.Queue do
  @moduledoc """
  Oban-style job queue (`:gen_server`) backed by ETS `:oban_jobs`.
  Supports immediate jobs, delayed/scheduled jobs (`:erlang.send_after/3`),
  automatic retries with backoff, and dead-letter `:discarded` state.
  """

  @behaviour :gen_server

  def start_link do
    :gen_server.start_link({:local, __MODULE__}, __MODULE__, [], [])
  end

  def insert(worker, opts) when is_atom(worker) and is_map(opts) do
    :gen_server.call(__MODULE__, {:insert, worker, opts})
  end

  def stats do
    :gen_server.call(__MODULE__, :stats)
  end

  def drain do
    s = stats()

    case s.completed + s.discarded >= s.total do
      true ->
        s

      false ->
        receive do
        after
          5 -> drain()
        end
    end
  end

  @impl :gen_server
  def init([]) do
    :ets.new(:oban_jobs, [:named_table, :public, :set])

    state = %{
      next_id: 1,
      total: 0,
      completed: 0,
      discarded: 0,
      retried: 0
    }

    {:ok, state}
  end

  @impl :gen_server
  def handle_call({:insert, worker, opts}, _from, state) do
    id = state.next_id
    args = :maps.get(:args, opts, nil)
    max_attempts = :maps.get(:max_attempts, opts, 3)
    schedule_in_ms = :maps.get(:schedule_in_ms, opts, 0)

    init_state =
      case schedule_in_ms > 0 do
        true -> :scheduled
        false -> :available
      end

    job = %Oban.Job{
      id: id,
      worker: worker,
      args: args,
      state: init_state,
      attempt: 0,
      max_attempts: max_attempts,
      schedule_in_ms: schedule_in_ms
    }

    :ets.insert(:oban_jobs, {id, job})

    case schedule_in_ms > 0 do
      true ->
        :erlang.send_after(schedule_in_ms, :erlang.self(), {:run_job, id})

      false ->
        send(:erlang.self(), {:run_job, id})
    end

    state2 = %{state | next_id: id + 1, total: state.total + 1}
    {:reply, {:ok, id}, state2}
  end

  def handle_call(:stats, _from, state) do
    reply = %{
      completed: state.completed,
      discarded: state.discarded,
      retried: state.retried,
      total: state.total
    }

    {:reply, reply, state}
  end

  def handle_call(_other, _from, state) do
    {:reply, {:error, :unknown}, state}
  end

  @impl :gen_server
  def handle_cast(_msg, state), do: {:noreply, state}

  @impl :gen_server
  def handle_info({:run_job, id}, state) do
    case :ets.lookup(:oban_jobs, id) do
      [{^id, job}] ->
        job_exec = %{job | attempt: job.attempt + 1, state: :executing}
        :ets.insert(:oban_jobs, {id, job_exec})

        case Oban.Job.perform(job_exec) do
          {:ok, res} ->
            job_done = %{job_exec | state: :completed, result: res}
            :ets.insert(:oban_jobs, {id, job_done})
            {:noreply, %{state | completed: state.completed + 1}}

          {:error, reason} ->
            case job_exec.attempt < job_exec.max_attempts do
              true ->
                job_retry = %{job_exec | state: :retryable, error: reason}
                :ets.insert(:oban_jobs, {id, job_retry})
                backoff_ms = job_exec.attempt * 10
                :erlang.send_after(backoff_ms, :erlang.self(), {:run_job, id})
                {:noreply, %{state | retried: state.retried + 1}}

              false ->
                job_disc = %{job_exec | state: :discarded, error: reason}
                :ets.insert(:oban_jobs, {id, job_disc})
                {:noreply, %{state | discarded: state.discarded + 1}}
            end
        end

      [] ->
        {:noreply, state}
    end
  end

  def handle_info(_other, state), do: {:noreply, state}

  @impl :gen_server
  def terminate(_reason, _state), do: :ok

  @impl :gen_server
  def code_change(_old_vsn, state, _extra), do: {:ok, state}
end

defmodule Oban.Supervisor do
  @moduledoc """
  OTP `:supervisor` (`one_for_one`) supervising `Oban.Queue`.
  """

  @behaviour :supervisor

  def start_link do
    :supervisor.start_link({:local, __MODULE__}, __MODULE__, [])
  end

  @impl :supervisor
  def init([]) do
    sup_flags = %{
      strategy: :one_for_one,
      intensity: 10,
      period: 10
    }

    children = [
      %{
        id: Oban.Queue,
        start: {Oban.Queue, :start_link, []},
        restart: :permanent,
        shutdown: 5000,
        type: :worker,
        modules: [Oban.Queue]
      }
    ]

    {:ok, {sup_flags, children}}
  end
end
