#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"

ERLC="${ERLC:-/Users/mio/.asdf/shims/erlc}"
XBEAM="${XBEAM:-$ROOT_DIR/build/host/xbeam}"
OTP_STDLIB_EBIN="${OTP_STDLIB_EBIN:-/Users/mio/.asdf/installs/erlang/28.0/lib/stdlib-7.0/ebin}"
OTP_KERNEL_EBIN="${OTP_KERNEL_EBIN:-/Users/mio/.asdf/installs/erlang/28.0/lib/kernel-10.3/ebin}"
EBIN_DIR="$SCRIPT_DIR/ebin"

mkdir -p "$EBIN_DIR"

echo "==> Compiling Distributed Erlang clustering example with $ERLC..."
"$ERLC" -o "$EBIN_DIR" "$SCRIPT_DIR"/src/*.erl

echo "==> Launching node_b@127.0.0.1 (port 9102) in OS process 1..."
"$XBEAM" --smp 2 --numa 2 \
  -pa "$OTP_STDLIB_EBIN" \
  -pa "$OTP_KERNEL_EBIN" \
  -pa "$EBIN_DIR" \
  -s dist_demo start_node_b > /tmp/xbeam_dist_node_b.log 2>&1 &
NODE_B_PID=$!
trap "kill $NODE_B_PID 2>/dev/null || true; wait $NODE_B_PID 2>/dev/null || true" EXIT

sleep 0.4

echo "==> Launching node_a@127.0.0.1 (port 9101) in OS process 2..."
"$XBEAM" --smp 2 --numa 2 \
  -pa "$OTP_STDLIB_EBIN" \
  -pa "$OTP_KERNEL_EBIN" \
  -pa "$EBIN_DIR" \
  -s dist_demo start_node_a
