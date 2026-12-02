#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

ERLC="${ERLC:-/Users/mio/.asdf/shims/erlc}"
ERL="${ERL:-/Users/mio/.asdf/shims/erl}"
XBEAM="${XBEAM:-build/host/xbeam}"
OTP_STDLIB_EBIN="${OTP_STDLIB_EBIN:-/Users/mio/.asdf/installs/erlang/28.0/lib/stdlib-7.0/ebin}"
OTP_KERNEL_EBIN="${OTP_KERNEL_EBIN:-/Users/mio/.asdf/installs/erlang/28.0/lib/kernel-10.3/ebin}"
OUT_DIR="build/tests/final_tier"

mkdir -p "$OUT_DIR"

echo "=== Compiling Final-Tier Suite (t12_final_tier.erl) with OTP 28 erlc ==="
"$ERLC" -o "$OUT_DIR" tests/t12_final_tier.erl

EXPECTED=$("$ERL" -pa "$OUT_DIR" -noshell -eval 't12_final_tier:main(), halt().' 2>/dev/null | tail -n 1)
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
        -s t12_final_tier main 2>&1)
    echo "$OUTPUT" | head -n 5
    if echo "$OUTPUT" | grep -Fq "$EXPECTED"; then
        echo "PASS [Final-Tier $mode] matched oracle: $EXPECTED"
    else
        echo "FAIL [Final-Tier $mode] expected $EXPECTED"
        echo "$OUTPUT"
        exit 1
    fi
done

echo "=== Final-Tier Test Summary: ALL PASSED ==="
