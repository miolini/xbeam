defmodule Oban.Job do
  @moduledoc """
  Oban-style persistent job struct and worker execution callbacks.
  """

  defstruct id: 0,
            worker: :normal,
            args: nil,
            state: :available,
            attempt: 0,
            max_attempts: 3,
            schedule_in_ms: 0,
            result: nil,
            error: nil

  def perform(%Oban.Job{worker: :normal, args: args}) do
    {:ok, {:done, args}}
  end

  def perform(%Oban.Job{worker: :delayed, args: args}) do
    {:ok, {:delayed_done, args}}
  end

  def perform(%Oban.Job{worker: :flaky, attempt: attempt, args: args}) when attempt < 3 do
    {:error, {:transient_failure, attempt, args}}
  end

  def perform(%Oban.Job{worker: :flaky, attempt: attempt, args: args}) do
    {:ok, {:recovered, attempt, args}}
  end

  def perform(%Oban.Job{worker: :always_fail, args: args}) do
    {:error, {:permanent_failure, args}}
  end
end
