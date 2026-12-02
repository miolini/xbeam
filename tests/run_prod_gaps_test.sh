#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

ERLC="${ERLC:-/Users/mio/.asdf/shims/erlc}"
ERL="${ERL:-/Users/mio/.asdf/shims/erl}"
XBEAM="${XBEAM:-build/host/xbeam}"
OTP_STDLIB_EBIN="${OTP_STDLIB_EBIN:-/Users/mio/.asdf/installs/erlang/28.0/lib/stdlib-7.0/ebin}"
OTP_KERNEL_EBIN="${OTP_KERNEL_EBIN:-/Users/mio/.asdf/installs/erlang/28.0/lib/kernel-10.3/ebin}"
OUT_DIR="build/tests/prod_gaps"

mkdir -p "$OUT_DIR"

echo "=== Compiling Production Gaps Suite (t11_prod_gaps.erl) with OTP 28 erlc ==="
"$ERLC" -o "$OUT_DIR" tests/t11_prod_gaps.erl

EXPECTED=$("$ERL" -pa "$OUT_DIR" -noshell -eval 't11_prod_gaps:main(), halt().' 2>/dev/null | tail -n 1)
echo "=== Oracle expected output: $EXPECTED ==="

for mode in JIT INTERP; do
    if [ "$mode" = "JIT" ]; then
        FLAGS=(--smp 4 --numa 2)
    else
        FLAGS=(--no-jit --smp 4 --numa 2)
    fi
    OUTPUT=$("$XBEAM" "${FLAGS[@]}" \
        -pa "$OUT_DIR" \
        -pa "$OTP_STDLIB_EBIN" \
        -pa "$OTP_KERNEL_EBIN" \
        -s t11_prod_gaps main 2>&1)
    echo "$OUTPUT" | head -n 5
    if echo "$OUTPUT" | grep -Fq "$EXPECTED"; then
        echo "PASS [Prod Gaps $mode] matched oracle: $EXPECTED"
    else
        echo "FAIL [Prod Gaps $mode] expected $EXPECTED"
        echo "$OUTPUT"
        exit 1
    fi
done

echo "=== Production Gaps Test Summary: ALL PASSED ==="
