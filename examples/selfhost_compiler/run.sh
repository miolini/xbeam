#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"

ERLC="${ERLC:-/Users/mio/.asdf/shims/erlc}"
XBEAM="${XBEAM:-$ROOT_DIR/build/host/xbeam}"
OTP_COMPILER_EBIN="${OTP_COMPILER_EBIN:-/Users/mio/.asdf/installs/erlang/28.0/lib/compiler-9.0/ebin}"
OTP_STDLIB_EBIN="${OTP_STDLIB_EBIN:-/Users/mio/.asdf/installs/erlang/28.0/lib/stdlib-7.0/ebin}"
OTP_KERNEL_EBIN="${OTP_KERNEL_EBIN:-/Users/mio/.asdf/installs/erlang/28.0/lib/kernel-10.3/ebin}"
EBIN_DIR="$SCRIPT_DIR/ebin"

mkdir -p "$EBIN_DIR"

echo "==> Compiling selfhost_demo with $ERLC..."
"$ERLC" -Wall -o "$EBIN_DIR" "$SCRIPT_DIR"/src/*.erl

echo "==> Running Self-Hosting Erlang Compiler (OTP 28 compile:forms/2 + code:load_binary/3) natively on xbeam..."
exec "$XBEAM" --smp 4 --numa 2 \
  -pa "$OTP_COMPILER_EBIN" \
  -pa "$OTP_STDLIB_EBIN" \
  -pa "$OTP_KERNEL_EBIN" \
  -pa "$EBIN_DIR" \
  -s selfhost_demo start
