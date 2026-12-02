#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

ERLC="${ERLC:-/Users/mio/.asdf/shims/erlc}"
ERL="${ERL:-/Users/mio/.asdf/shims/erl}"
XBEAM="${XBEAM:-build/host/xbeam}"
OTP_STDLIB_EBIN="${OTP_STDLIB_EBIN:-/Users/mio/.asdf/installs/erlang/28.0/lib/stdlib-7.0/ebin}"
OTP_KERNEL_EBIN="${OTP_KERNEL_EBIN:-/Users/mio/.asdf/installs/erlang/28.0/lib/kernel-10.3/ebin}"
OUT_DIR="build/tests/otp"

mkdir -p "$OUT_DIR"

echo "=== Compiling OTP 28 full test suite with erlc ==="
"$ERLC" -o "$OUT_DIR" tests/t07_counter_gs.erl tests/t07_sup.erl tests/t07_otp_full.erl

EXPECTED=$("$ERL" -pa "$OUT_DIR" -noshell -eval 't07_otp_full:main(), halt().' 2>/dev/null | tail -n 1)
echo "=== Oracle expected output: $EXPECTED ==="

echo "=== Running t07_otp_full on xbeam with real OTP 28 stdlib + kernel ==="
OUTPUT=$("$XBEAM" --smp 4 --numa 2 \
    -pa "$OUT_DIR" \
    -pa "$OTP_STDLIB_EBIN" \
    -pa "$OTP_KERNEL_EBIN" \
    -s t07_otp_full main 2>&1)

echo "$OUTPUT"

if echo "$OUTPUT" | grep -Fq "$EXPECTED"; then
    echo "PASS [OTP 28 Full Suite] matched oracle output: $EXPECTED"
else
    echo "FAIL [OTP 28 Full Suite] expected '$EXPECTED' not found in output"
    exit 1
fi
