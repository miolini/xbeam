#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

XBEAM="${XBEAM:-build/host/xbeam}"
ELIXIRC="${ELIXIRC:-/Users/mio/.asdf/shims/elixirc}"
OTP_STDLIB_EBIN="${OTP_STDLIB_EBIN:-/Users/mio/.asdf/installs/erlang/28.0/lib/stdlib-7.0/ebin}"
OTP_KERNEL_EBIN="${OTP_KERNEL_EBIN:-/Users/mio/.asdf/installs/erlang/28.0/lib/kernel-10.3/ebin}"
APP_DIR="examples/broadway_oban"
EBIN_DIR="$APP_DIR/ebin"

mkdir -p "$EBIN_DIR" build/tests

echo "=== Compiling Elixir Broadway + Oban pipeline with elixirc ==="
"$ELIXIRC" -o "$EBIN_DIR" \
    "$APP_DIR"/lib/broadway/stage.ex \
    "$APP_DIR"/lib/broadway/pipeline.ex \
    "$APP_DIR"/lib/oban/job.ex \
    "$APP_DIR"/lib/oban/queue.ex \
    "$APP_DIR"/lib/demo.ex

echo "=== Running Broadway Backpressure Pipeline + Oban Job Queue on xbeam (--smp 4 --numa 2) ==="
OUTPUT=$("$XBEAM" --smp 4 --numa 2 \
    -pa "$OTP_STDLIB_EBIN" \
    -pa "$OTP_KERNEL_EBIN" \
    -pa "$EBIN_DIR" \
    -s Elixir.BroadwayOban.Demo start 2>&1)

echo "$OUTPUT"

if echo "$OUTPUT" | grep -Fq "{ok,broadway_oban_verified,100,10,28,2}"; then
    echo "PASS [Broadway + Oban] 100 events / 10 batches + 28 completed / 2 discarded Oban jobs verified!"
else
    echo "FAIL [Broadway + Oban] expected {ok,broadway_oban_verified,100,10,28,2}"
    exit 1
fi
