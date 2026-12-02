defmodule BroadwayOban.Demo do
  @moduledoc """
  End-to-end verification of Elixir Broadway backpressure pipeline
  + Oban scheduled/retryable job queue running natively on xbeam.
  """

  def start do
    {:ok, _bw_sup} = Broadway.Pipeline.start_link(10, 5)
    {:ok, _ob_sup} = Oban.Supervisor.start_link()

    # 1. Broadway backpressure pipeline: 100 events (1..100) -> 4 concurrent processors -> 10 batches of 10
    events = :lists.seq(1, 100)
    :ok = Broadway.Pipeline.enqueue_many(events)
    bw_stats = Broadway.Pipeline.await_processed(100)

    # Verify exact sum: 2 * (1 + 2 + ... + 100) = 10100
    100 = bw_stats.processed
    10 = bw_stats.batches
    10100 = bw_stats.sum

    # 2. Oban job queue:
    #    - 20 normal jobs
    #    - 5 delayed jobs (schedule_in_ms: 30)
    #    - 3 flaky jobs (fail twice, succeed on attempt 3)
    #    - 2 permanently failing jobs (max_attempts: 2 -> discarded)
    insert_many(:normal, 20, %{max_attempts: 3, schedule_in_ms: 0})
    insert_many(:delayed, 5, %{max_attempts: 3, schedule_in_ms: 30})
    insert_many(:flaky, 3, %{max_attempts: 3, schedule_in_ms: 0})
    insert_many(:always_fail, 2, %{max_attempts: 2, schedule_in_ms: 0})

    ob_stats = Oban.Queue.drain()
    28 = ob_stats.completed
    2 = ob_stats.discarded
    30 = ob_stats.total

    result = {
      :ok,
      :broadway_oban_verified,
      bw_stats.processed,
      bw_stats.batches,
      ob_stats.completed,
      ob_stats.discarded
    }

    :io.format(~c"~p~n", [result])
    :ok
  end

  defp insert_many(_worker, 0, _opts), do: :ok

  defp insert_many(worker, n, opts) do
    {:ok, _id} = Oban.Queue.insert(worker, :maps.put(:args, n, opts))
    insert_many(worker, n - 1, opts)
  end
end
