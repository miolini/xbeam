defmodule HelloWeb.Supervisor do
  @moduledoc """
  Real OTP `:supervisor` (`one_for_one`) supervising `HelloWeb.StatsServer`.
  """

  @behaviour :supervisor

  def start_link do
    :supervisor.start_link({:local, __MODULE__}, __MODULE__, [])
  end

  @impl :supervisor
  def init([]) do
    sup_flags = %{
      strategy: :one_for_one,
      intensity: 5,
      period: 10
    }

    children = [
      %{
        id: HelloWeb.StatsServer,
        start: {HelloWeb.StatsServer, :start_link, []},
        restart: :permanent,
        shutdown: 5000,
        type: :worker,
        modules: [HelloWeb.StatsServer]
      }
    ]

    {:ok, {sup_flags, children}}
  end
end
