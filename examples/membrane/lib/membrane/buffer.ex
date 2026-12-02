defmodule Membrane.Buffer do
  @moduledoc """
  Membrane multimedia buffer carrying raw binary payload, timestamps, and metadata.
  """

  defstruct payload: <<>>,
            pts: 0,
            dts: 0,
            metadata: %{}
end

defmodule Membrane.StreamFormat.RawAudio do
  @moduledoc """
  Membrane raw PCM audio stream format descriptor.
  """

  defstruct sample_rate: 8000,
            channels: 1,
            sample_format: :s16le
end
