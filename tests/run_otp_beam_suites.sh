#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

ERLC="${ERLC:-/Users/mio/.asdf/shims/erlc}"
XBEAM="${XBEAM:-build/host/xbeam}"
OTP_STDLIB_EBIN="${OTP_STDLIB_EBIN:-/Users/mio/.asdf/installs/erlang/28.0/lib/stdlib-7.0/ebin}"
OTP_KERNEL_EBIN="${OTP_KERNEL_EBIN:-/Users/mio/.asdf/installs/erlang/28.0/lib/kernel-10.3/ebin}"
OTP_TEST_DIR="reference/otp/erts/emulator/test"
OUT_DIR="build/tests/otp_suites"

if [ ! -d "$OTP_TEST_DIR" ]; then
    echo "ERROR: $OTP_TEST_DIR not found. Run: git -C reference/otp sparse-checkout add erts/emulator/test"
    exit 1
fi

mkdir -p "$OUT_DIR"

SUITES=(
    nested_SUITE
    beam_literals_SUITE
    tuple_SUITE
    map_SUITE
    list_bif_SUITE
    after_SUITE
    op_SUITE
    guard_SUITE
    exception_SUITE
    fun_SUITE
    monitor_SUITE
    bs_match_int_SUITE
    bs_match_misc_SUITE
    binary_SUITE
    big_SUITE
    float_SUITE
    bs_match_bin_SUITE
    bs_bit_binaries_SUITE
    num_bif_SUITE
    bs_match_tail_SUITE
    bs_utf_SUITE
    small_SUITE
    gc_SUITE
    atomics_SUITE
    bs_bincomp_SUITE
    hash_SUITE
    timer_bif_SUITE
    persistent_term_SUITE
    process_SUITE
    time_SUITE
    signal_SUITE
)

EXPECTED_SUITES=31
EXPECTED_PASS=133

echo "=== Compiling CT shims + ${EXPECTED_SUITES} unmodified official Erlang/OTP 28 BEAM suites ==="
"$ERLC" -o "$OUT_DIR" tests/ct.erl tests/test_server.erl tests/otp_ct_runner.erl
for s in "${SUITES[@]}"; do
    "$ERLC" -o "$OUT_DIR" -I "$OTP_TEST_DIR" "$OTP_TEST_DIR/$s.erl" 2>/dev/null
done

echo "=== Running ${EXPECTED_PASS} official OTP 28 BEAM emulator testcases in xbeam (--smp 4 --numa 2) ==="
OUTPUT=$("$XBEAM" --smp 4 --numa 2 \
    -pa "$OUT_DIR" \
    -pa "$OTP_STDLIB_EBIN" \
    -pa "$OTP_KERNEL_EBIN" \
    -s otp_ct_runner run_all 2>&1)

echo "$OUTPUT"

if echo "$OUTPUT" | grep -Fq "OTP_SUITES_SUMMARY suites=${EXPECTED_SUITES} pass=${EXPECTED_PASS} fail=0"; then
    echo "PASS [Official OTP 28 BEAM Emulator Suites] ${EXPECTED_PASS}/${EXPECTED_PASS} testcases across ${EXPECTED_SUITES} unmodified suites PASSED!"
else
    echo "FAIL [Official OTP 28 BEAM Emulator Suites] expected suites=${EXPECTED_SUITES} pass=${EXPECTED_PASS} fail=0"
    exit 1
fi
