#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"

ERL="${ERL:-/Users/mio/.asdf/shims/erl}"
ERLC="${ERLC:-/Users/mio/.asdf/shims/erlc}"
XBEAM="${XBEAM:-$ROOT_DIR/build/host/xbeam}"
OTP_STDLIB_EBIN="${OTP_STDLIB_EBIN:-/Users/mio/.asdf/installs/erlang/28.0/lib/stdlib-7.0/ebin}"
OTP_KERNEL_EBIN="${OTP_KERNEL_EBIN:-/Users/mio/.asdf/installs/erlang/28.0/lib/kernel-10.3/ebin}"
EBIN_DIR="$SCRIPT_DIR/ebin"

mkdir -p "$EBIN_DIR"

echo "==> Compiling OTP Distribution v6 wire client with $ERLC..."
"$ERLC" -Wall -o "$EBIN_DIR" "$SCRIPT_DIR"/src/*.erl

echo "==> Starting real stock Erlang/OTP 28 node (stock_otp, cookie=xbeam_wire_cookie)..."
"$ERL" -sname stock_otp -setcookie xbeam_wire_cookie -noshell > /tmp/xbeam_stock_otp.log 2>&1 &
ERL_PID=$!
trap "kill $ERL_PID 2>/dev/null || true; wait $ERL_PID 2>/dev/null || true" EXIT

sleep 0.6

echo "==> Connecting from build/host/xbeam to stock OTP 28 erl via EPMD + OTP Dist v6..."
"$XBEAM" --smp 4 --numa 2 \
  -pa "$OTP_STDLIB_EBIN" \
  -pa "$OTP_KERNEL_EBIN" \
  -pa "$EBIN_DIR" \
  -s otp_dist_demo start
