#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

XBEAM="${XBEAM:-build/host/xbeam}"
ELIXIRC="${ELIXIRC:-/Users/mio/.asdf/shims/elixirc}"
OTP_STDLIB_EBIN="${OTP_STDLIB_EBIN:-/Users/mio/.asdf/installs/erlang/28.0/lib/stdlib-7.0/ebin}"
OTP_KERNEL_EBIN="${OTP_KERNEL_EBIN:-/Users/mio/.asdf/installs/erlang/28.0/lib/kernel-10.3/ebin}"
APP_DIR="examples/membrane"
EBIN_DIR="$APP_DIR/ebin"
WAV_PATH="/tmp/xbeam_membrane_out.wav"

rm -f "$WAV_PATH"
mkdir -p "$EBIN_DIR" build/tests

echo "=== Compiling Membrane multimedia pipeline with elixirc ==="
"$ELIXIRC" -o "$EBIN_DIR" \
    "$APP_DIR"/lib/membrane/buffer.ex \
    "$APP_DIR"/lib/membrane/pipeline.ex \
    "$APP_DIR"/lib/membrane/audio.ex \
    "$APP_DIR"/lib/membrane/demo.ex

echo "=== Running Membrane Audio Pipeline on xbeam (--smp 4 --numa 2) ==="
OUTPUT=$("$XBEAM" --smp 4 --numa 2 \
    -pa "$OTP_STDLIB_EBIN" \
    -pa "$OTP_KERNEL_EBIN" \
    -pa "$EBIN_DIR" \
    -s Elixir.Membrane.Demo start 2>&1)

echo "$OUTPUT"

if ! echo "$OUTPUT" | grep -Fq "{ok,membrane_verified,20,4000,10000,8044}"; then
    echo "FAIL [Membrane] expected {ok,membrane_verified,20,4000,10000,8044}"
    exit 1
fi

echo "=== Validating generated RIFF/WAVE file ($WAV_PATH) via Python wave stdlib ==="
python3 - "$WAV_PATH" <<'PY'
import os, struct, sys, wave

path = sys.argv[1]
assert os.path.exists(path), f"WAV file not found: {path}"
size = os.path.getsize(path)
assert size == 8044, f"Expected 8044 bytes, got {size}"

raw = open(path, "rb").read()
assert raw[:4] == b"RIFF" and raw[8:16] == b"WAVEfmt " and raw[36:40] == b"data", "Invalid RIFF/WAVE/data headers"

with wave.open(path, "rb") as wf:
    ch = wf.getnchannels()
    sw = wf.getsampwidth()
    sr = wf.getframerate()
    nf = wf.getnframes()
    frames = wf.readframes(nf)

assert (ch, sw, sr, nf) == (1, 2, 8000, 4000), f"Unexpected WAV params: ch={ch} sw={sw} sr={sr} nf={nf}"
samples = struct.unpack(f"<{nf}h", frames)
peak = max(abs(s) for s in samples)
assert peak == 10000, f"Expected peak amplitude 10000 after 1/2 gain, got {peak}"
print(f"PASS [WAV Validation] {path}: {size} B, {sr} Hz, {sw*8}-bit mono, {nf} frames, peak={peak}")
PY

echo "=== Membrane Multimedia Pipeline on xbeam Test Summary: ALL PASSED ==="
