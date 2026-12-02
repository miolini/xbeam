defmodule Membrane.Demo do
  @moduledoc """
  Runs the 4-stage Membrane Framework audio pipeline:
  `ToneSource -> GainFilter(1/2) -> MeterFilter -> WavSink`,
  verifies the output RIFF/WAVE file on disk, and prints the summary tuple.
  """

  def start do
    out_path = "/tmp/xbeam_membrane_out.wav"

    {:ok, _sup} =
      Membrane.Pipeline.start_link(%{
        out_path: out_path,
        notify_pid: :erlang.self()
      })

    total_bytes =
      receive do
        {:membrane_done, ^out_path, bytes} -> bytes
      after
        5000 -> :erlang.error(:membrane_timeout)
      end

    meter = Membrane.Element.get_element_state(:membrane_meter_filter)

    {:ok, wav_bin} = :file.read_file(out_path)
    ^total_bytes = :erlang.byte_size(wav_bin)
    8044 = total_bytes

    # Verify RIFF/WAVE header on disk
    <<"RIFF", 8036::little-32, "WAVEfmt ", 16::little-32, 1::little-16, 1::little-16,
      8000::little-32, 16000::little-32, 2::little-16, 16::little-16, "data",
      8000::little-32, _pcm::binary>> = wav_bin

    20 = meter.buffers
    4000 = meter.samples
    10_000 = meter.peak

    result = {:ok, :membrane_verified, meter.buffers, meter.samples, meter.peak, total_bytes}
    :io.format(~c"~p~n", [result])
    :ok
  end
end
