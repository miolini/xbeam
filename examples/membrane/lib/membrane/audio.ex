defmodule Membrane.Audio.ToneSource do
  @moduledoc """
  Synthesizes 16-bit signed little-endian (`s16le`) PCM audio buffers
  (20 buffers x 200 samples = 4,000 samples at 8 kHz, triangle wave peak 20000).
  """

  def handle_init(opts) do
    state = %{
      total_buffers: :maps.get(:total_buffers, opts, 20),
      samples_per_buffer: :maps.get(:samples_per_buffer, opts, 200),
      peak: :maps.get(:peak, opts, 20_000),
      sent: 0,
      format_sent: false,
      eos_sent: false
    }

    {:ok, state}
  end

  def handle_playing(state), do: {[], state}

  def handle_demand(_n, %{eos_sent: true} = state), do: {[], state}

  def handle_demand(n, state) do
    {fmt_actions, state1} =
      case state.format_sent do
        false ->
          fmt = %Membrane.StreamFormat.RawAudio{
            sample_rate: 8000,
            channels: 1,
            sample_format: :s16le
          }

          {[{:stream_format, fmt}], %{state | format_sent: true}}

        true ->
          {[], state}
      end

    {buf_actions, state2} = produce_buffers(n, state1, [])
    {fmt_actions ++ buf_actions, state2}
  end

  def handle_stream_format(_fmt, state), do: {[], state}
  def handle_buffer(_buf, state), do: {[], state}
  def handle_end_of_stream(state), do: {[], state}

  defp produce_buffers(0, state, acc), do: {:lists.reverse(acc), state}

  defp produce_buffers(_n, %{sent: sent, total_buffers: total} = state, acc)
       when sent >= total do
    {:lists.reverse([:end_of_stream | acc]), %{state | eos_sent: true}}
  end

  defp produce_buffers(n, state, acc) do
    idx = state.sent
    spb = state.samples_per_buffer
    pcm = synth_pcm(idx * spb, spb, state.peak, [])
    pts = idx * 25_000_000

    buf = %Membrane.Buffer{
      payload: pcm,
      pts: pts,
      dts: pts,
      metadata: %{seq: idx}
    }

    state2 = %{state | sent: idx + 1}

    case idx + 1 >= state.total_buffers do
      true ->
        {:lists.reverse([:end_of_stream, {:buffer, buf} | acc]), %{state2 | eos_sent: true}}

      false ->
        produce_buffers(n - 1, state2, [{:buffer, buf} | acc])
    end
  end

  # Symmetric 40-sample triangle wave hitting exact +peak and -peak (200 Hz at 8 kHz)
  defp synth_pcm(_sample_idx, 0, _peak, acc) do
    :erlang.iolist_to_binary(:lists.reverse(acc))
  end

  defp synth_pcm(sample_idx, rem_count, peak, acc) do
    phase = rem(sample_idx, 40)
    val = triangle_sample(phase, peak)
    packed = pack_s16le(val)
    synth_pcm(sample_idx + 1, rem_count - 1, peak, [packed | acc])
  end

  defp triangle_sample(p, peak) when p <= 10 do
    div(p * peak, 10)
  end

  defp triangle_sample(p, peak) when p <= 30 do
    div((20 - p) * peak, 10)
  end

  defp triangle_sample(p, peak) do
    div((p - 40) * peak, 10)
  end

  defp pack_s16le(s) do
    u = Bitwise.band(s, 65_535)
    [Bitwise.band(u, 255), Bitwise.band(Bitwise.bsr(u, 8), 255)]
  end
end

defmodule Membrane.Audio.GainFilter do
  @moduledoc """
  Unpacks `s16le` PCM audio buffers, applies integer gain (`gain_num / gain_den`)
  with clamping to `-32768..32767`, and repacks `s16le` into `Membrane.Buffer`.
  """

  def handle_init(opts) do
    state = %{
      gain_num: :maps.get(:gain_num, opts, 1),
      gain_den: :maps.get(:gain_den, opts, 2)
    }

    {:ok, state}
  end

  def handle_playing(state), do: {[], state}
  def handle_demand(n, state), do: {[{:demand, n}], state}
  def handle_stream_format(fmt, state), do: {[{:stream_format, fmt}], state}

  def handle_buffer(%Membrane.Buffer{payload: payload} = buf, state) do
    scaled = apply_gain(payload, state.gain_num, state.gain_den, [])
    buf2 = %{buf | payload: scaled}
    {[{:buffer, buf2}], state}
  end

  def handle_end_of_stream(state), do: {[:end_of_stream], state}

  defp apply_gain(<<>>, _num, _den, acc) do
    :erlang.iolist_to_binary(:lists.reverse(acc))
  end

  defp apply_gain(<<s::signed-little-16, rest::binary>>, num, den, acc) do
    scaled = clamp_s16(div(s * num, den))
    packed = <<scaled::signed-little-16>>
    apply_gain(rest, num, den, [packed | acc])
  end

  defp clamp_s16(v) when v > 32_767, do: 32_767
  defp clamp_s16(v) when v < -32_768, do: -32_768
  defp clamp_s16(v), do: v
end

defmodule Membrane.Audio.MeterFilter do
  @moduledoc """
  Inspects live `s16le` PCM buffers, tracking total buffers, total samples,
  and peak absolute amplitude, passing buffers downstream unchanged.
  """

  def handle_init(_opts) do
    {:ok, %{buffers: 0, samples: 0, peak: 0}}
  end

  def handle_playing(state), do: {[], state}
  def handle_demand(n, state), do: {[{:demand, n}], state}
  def handle_stream_format(fmt, state), do: {[{:stream_format, fmt}], state}

  def handle_buffer(%Membrane.Buffer{payload: payload} = buf, state) do
    {buf_samples, buf_peak} = measure_pcm(payload, 0, state.peak)

    state2 = %{
      state
      | buffers: state.buffers + 1,
        samples: state.samples + buf_samples,
        peak: buf_peak
    }

    {[{:buffer, buf}], state2}
  end

  def handle_end_of_stream(state), do: {[:end_of_stream], state}

  defp measure_pcm(<<>>, count, peak), do: {count, peak}

  defp measure_pcm(<<s::signed-little-16, rest::binary>>, count, peak) do
    a = abs_val(s)
    peak2 = if a > peak, do: a, else: peak
    measure_pcm(rest, count + 1, peak2)
  end

  defp abs_val(x) when x < 0, do: -x
  defp abs_val(x), do: x
end

defmodule Membrane.Audio.WavSink do
  @moduledoc """
  Accumulates `s16le` PCM buffers and on `:end_of_stream` writes a valid
  RIFF/WAVE `.wav` file via `:file.write_file/2`.
  """

  def handle_init(opts) do
    state = %{
      out_path: :maps.get(:out_path, opts, "/tmp/xbeam_membrane_out.wav"),
      notify_pid: :maps.get(:notify_pid, opts, nil),
      sample_rate: 8000,
      channels: 1,
      chunks: [],
      eos_received: false
    }

    {:ok, state}
  end

  def handle_playing(state) do
    {[{:demand, 4}], state}
  end

  def handle_demand(_n, state), do: {[], state}

  def handle_stream_format(%Membrane.StreamFormat.RawAudio{sample_rate: sr, channels: ch}, state) do
    {[], %{state | sample_rate: sr, channels: ch}}
  end

  def handle_buffer(%Membrane.Buffer{payload: payload}, state) do
    {[{:demand, 1}], %{state | chunks: [payload | state.chunks]}}
  end

  def handle_end_of_stream(%{eos_received: true} = state), do: {[], state}

  def handle_end_of_stream(state) do
    pcm = :erlang.iolist_to_binary(:lists.reverse(state.chunks))
    data_size = :erlang.byte_size(pcm)
    riff_size = 36 + data_size
    byte_rate = state.sample_rate * state.channels * 2
    block_align = state.channels * 2

    wav = <<
      "RIFF",
      riff_size::little-32,
      "WAVEfmt ",
      16::little-32,
      1::little-16,
      state.channels::little-16,
      state.sample_rate::little-32,
      byte_rate::little-32,
      block_align::little-16,
      16::little-16,
      "data",
      data_size::little-32,
      pcm::binary
    >>

    :ok = :file.write_file(state.out_path, wav)

    case state.notify_pid do
      nil -> :ok
      pid -> send(pid, {:membrane_done, state.out_path, :erlang.byte_size(wav)})
    end

    {[], %{state | eos_received: true}}
  end
end
