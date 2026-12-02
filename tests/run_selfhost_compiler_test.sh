#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

XBEAM="${XBEAM:-build/host/xbeam}"
ERLC="${ERLC:-/Users/mio/.asdf/shims/erlc}"
OTP_STDLIB_EBIN="${OTP_STDLIB_EBIN:-/Users/mio/.asdf/installs/erlang/28.0/lib/stdlib-7.0/ebin}"
OTP_KERNEL_EBIN="${OTP_KERNEL_EBIN:-/Users/mio/.asdf/installs/erlang/28.0/lib/kernel-10.3/ebin}"
OTP_COMPILER_EBIN="${OTP_COMPILER_EBIN:-/Users/mio/.asdf/installs/erlang/28.0/lib/compiler-9.0/ebin}"
APP_DIR="examples/selfhost_compiler"
EBIN_DIR="$APP_DIR/ebin"

mkdir -p "$EBIN_DIR" build/tests

echo "=== Compiling selfhost_demo.erl with OTP 28 erlc ==="
"$ERLC" -o "$EBIN_DIR" "$APP_DIR"/src/*.erl

echo "=== Running Self-Hosting Erlang Compiler (compile:forms/2 + code:load_binary/3) inside xbeam ==="
OUTPUT=$("$XBEAM" --smp 4 --numa 2 \
    -pa "$OTP_COMPILER_EBIN" \
    -pa "$OTP_STDLIB_EBIN" \
    -pa "$OTP_KERNEL_EBIN" \
    -pa "$EBIN_DIR" \
    -s selfhost_demo start 2>&1)

echo "$OUTPUT"

if echo "$OUTPUT" | grep -Eq '\{ok,selfhost_verified,1,144,15,2,42,[0-9]+,[0-9]+\}'; then
    echo "PASS [Self-Hosting Compiler] compiled v1 & v2 .beam binaries inside xbeam + live hot-reloaded via code:load_binary/3!"
else
    echo "FAIL [Self-Hosting Compiler] expected {ok,selfhost_verified,1,144,15,2,42,...}"
    exit 1
fi
