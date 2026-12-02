defmodule Membrane.Element do
  @moduledoc """
  Pad-linked Membrane Element `:gen_server` runtime with demand-driven flow control:
  `{:demand, n}`, `{:stream_format, fmt}`, `{:buffer, %Membrane.Buffer{}}`, `:end_of_stream`.
  """

  @behaviour :gen_server

  def start_link(name, mod, opts) do
    :gen_server.start_link({:local, name}, __MODULE__, [mod, opts], [])
  end

  def link_pads(up_pid, down_pid) do
    :ok = :gen_server.call(up_pid, {:set_downstream, down_pid})
    :ok = :gen_server.call(down_pid, {:set_upstream, up_pid})
  end

  def start_flow(sink_pid) do
    :gen_server.cast(sink_pid, :start_flow)
  end

  def get_element_state(name) do
    :gen_server.call(name, :get_element_state)
  end

  @impl :gen_server
  def init([mod, opts]) do
    {:ok, elem_state} = :erlang.apply(mod, :handle_init, [opts])

    state = %{
      mod: mod,
      elem_state: elem_state,
      upstream: nil,
      downstream: nil
    }

    {:ok, state}
  end

  @impl :gen_server
  def handle_call({:set_upstream, pid}, _from, state) do
    {:reply, :ok, %{state | upstream: pid}}
  end

  def handle_call({:set_downstream, pid}, _from, state) do
    {:reply, :ok, %{state | downstream: pid}}
  end

  def handle_call(:get_element_state, _from, state) do
    {:reply, state.elem_state, state}
  end

  def handle_call(_other, _from, state) do
    {:reply, {:error, :unknown}, state}
  end

  @impl :gen_server
  def handle_cast(:start_flow, state) do
    {actions, elem_state2} = :erlang.apply(state.mod, :handle_playing, [state.elem_state])
    execute_actions(actions, state)
    {:noreply, %{state | elem_state: elem_state2}}
  end

  def handle_cast({:demand, n}, state) do
    {actions, elem_state2} = :erlang.apply(state.mod, :handle_demand, [n, state.elem_state])
    execute_actions(actions, state)
    {:noreply, %{state | elem_state: elem_state2}}
  end

  def handle_cast({:stream_format, fmt}, state) do
    {actions, elem_state2} =
      :erlang.apply(state.mod, :handle_stream_format, [fmt, state.elem_state])

    execute_actions(actions, state)
    {:noreply, %{state | elem_state: elem_state2}}
  end

  def handle_cast({:buffer, buf}, state) do
    {actions, elem_state2} = :erlang.apply(state.mod, :handle_buffer, [buf, state.elem_state])
    execute_actions(actions, state)
    {:noreply, %{state | elem_state: elem_state2}}
  end

  def handle_cast(:end_of_stream, state) do
    {actions, elem_state2} = :erlang.apply(state.mod, :handle_end_of_stream, [state.elem_state])
    execute_actions(actions, state)
    {:noreply, %{state | elem_state: elem_state2}}
  end

  def handle_cast(_other, state) do
    {:noreply, state}
  end

  @impl :gen_server
  def handle_info(_info, state), do: {:noreply, state}

  @impl :gen_server
  def terminate(_reason, _state), do: :ok

  @impl :gen_server
  def code_change(_old_vsn, state, _extra), do: {:ok, state}

  defp execute_actions([], _state), do: :ok

  defp execute_actions([{:stream_format, fmt} | rest], state) do
    send_downstream(state.downstream, {:stream_format, fmt})
    execute_actions(rest, state)
  end

  defp execute_actions([{:buffer, buf} | rest], state) do
    send_downstream(state.downstream, {:buffer, buf})
    execute_actions(rest, state)
  end

  defp execute_actions([:end_of_stream | rest], state) do
    send_downstream(state.downstream, :end_of_stream)
    execute_actions(rest, state)
  end

  defp execute_actions([{:demand, n} | rest], state) do
    send_upstream(state.upstream, {:demand, n})
    execute_actions(rest, state)
  end

  defp execute_actions([_other | rest], state) do
    execute_actions(rest, state)
  end

  defp send_downstream(nil, _msg), do: :ok
  defp send_downstream(pid, msg), do: :gen_server.cast(pid, msg)

  defp send_upstream(nil, _msg), do: :ok
  defp send_upstream(pid, msg), do: :gen_server.cast(pid, msg)
end

defmodule Membrane.Pipeline do
  @moduledoc """
  OTP `:supervisor` (`one_for_one`) supervising and pad-linking
  the 4-stage Membrane audio pipeline:
  `ToneSource -> GainFilter -> MeterFilter -> WavSink`.
  """

  @behaviour :supervisor

  def start_link(opts) do
    {:ok, sup_pid} = :supervisor.start_link({:local, __MODULE__}, __MODULE__, [opts])

    src = :erlang.whereis(:membrane_tone_source)
    gain = :erlang.whereis(:membrane_gain_filter)
    meter = :erlang.whereis(:membrane_meter_filter)
    sink = :erlang.whereis(:membrane_wav_sink)

    :ok = Membrane.Element.link_pads(src, gain)
    :ok = Membrane.Element.link_pads(gain, meter)
    :ok = Membrane.Element.link_pads(meter, sink)
    Membrane.Element.start_flow(sink)

    {:ok, sup_pid}
  end

  @impl :supervisor
  def init([opts]) do
    out_path = :maps.get(:out_path, opts, "/tmp/xbeam_membrane_out.wav")
    notify_pid = :maps.get(:notify_pid, opts, nil)

    sup_flags = %{
      strategy: :one_for_one,
      intensity: 10,
      period: 10
    }

    children = [
      elem_spec(:membrane_tone_source, Membrane.Audio.ToneSource, %{
        total_buffers: 20,
        samples_per_buffer: 200,
        peak: 20_000
      }),
      elem_spec(:membrane_gain_filter, Membrane.Audio.GainFilter, %{
        gain_num: 1,
        gain_den: 2
      }),
      elem_spec(:membrane_meter_filter, Membrane.Audio.MeterFilter, %{}),
      elem_spec(:membrane_wav_sink, Membrane.Audio.WavSink, %{
        out_path: out_path,
        notify_pid: notify_pid
      })
    ]

    {:ok, {sup_flags, children}}
  end

  defp elem_spec(name, mod, opts) do
    %{
      id: name,
      start: {Membrane.Element, :start_link, [name, mod, opts]},
      restart: :permanent,
      shutdown: 5000,
      type: :worker,
      modules: [Membrane.Element]
    }
  end
end
