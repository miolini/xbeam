#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

ERLC="${ERLC:-/Users/mio/.asdf/shims/erlc}"
XBEAM="${XBEAM:-build/host/xbeam}"
OTP_STDLIB_EBIN="${OTP_STDLIB_EBIN:-/Users/mio/.asdf/installs/erlang/28.0/lib/stdlib-7.0/ebin}"
OTP_KERNEL_EBIN="${OTP_KERNEL_EBIN:-/Users/mio/.asdf/installs/erlang/28.0/lib/kernel-10.3/ebin}"
OTP_TEST_DIR="reference/otp/erts/emulator/test"
OTP_COMP_TEST_DIR="reference/otp/lib/compiler/test"
OUT_DIR="build/tests/otp_suites"
COMP_OUT_DIR="build/tests/otp_compiler_suites"

if [ ! -d "$OTP_TEST_DIR" ]; then
    echo "ERROR: $OTP_TEST_DIR not found. Run: git -C reference/otp sparse-checkout add erts/emulator/test"
    exit 1
fi

mkdir -p "$OUT_DIR" "$COMP_OUT_DIR"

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
    beam_SUITE
    distribution_SUITE
    evil_SUITE
    statistics_SUITE
    system_info_SUITE
    receive_SUITE
    a_SUITE
    bs_construct_SUITE
    efile_SUITE
    iovec_SUITE
    lttng_SUITE
    nif_SUITE
    prim_eval_SUITE
    trace_session_SUITE
    crypto_SUITE
)

COMP_SUITES=(
    andor_SUITE
    apply_SUITE
    beam_block_SUITE
    beam_except_SUITE
    beam_jump_SUITE
    beam_reorder_SUITE
    beam_type_SUITE
    beam_utils_SUITE
    beam_validator_SUITE
    bs_match_SUITE
    compilation_SUITE
    core_alias_SUITE
    core_fold_SUITE
    match_SUITE
    maybe_SUITE
    mc_SUITE
    misc_SUITE
    overridden_bif_SUITE
    record_SUITE
    trycatch_SUITE
)

COMP_ONLY_SUITES=(
    bif_SUITE
    bs_bincomp_SUITE
    bs_bit_binaries_SUITE
    bs_utf_SUITE
    float_SUITE
    map_SUITE
    receive_SUITE
)

EXPECTED_SUITES=73
EXPECTED_PASS=470

echo "=== Compiling CT shims + ${EXPECTED_SUITES} unmodified official Erlang/OTP 28 BEAM & compiler suites ==="
"$ERLC" -o "$OUT_DIR" tests/ct.erl tests/test_server.erl tests/otp_ct_runner.erl
"$ERLC" -o "$COMP_OUT_DIR" tests/ct.erl tests/test_server.erl tests/otp_ct_runner.erl
if [ ! -f "$OUT_DIR/test_lib.beam" ] || [ "$OTP_COMP_TEST_DIR/test_lib.erl" -nt "$OUT_DIR/test_lib.beam" ]; then
    "$ERLC" -o "$OUT_DIR" -I "$OTP_COMP_TEST_DIR" "$OTP_COMP_TEST_DIR/test_lib.erl" 2>/dev/null
fi
if [ ! -f "$COMP_OUT_DIR/test_lib.beam" ] || [ "$OTP_COMP_TEST_DIR/test_lib.erl" -nt "$COMP_OUT_DIR/test_lib.beam" ]; then
    "$ERLC" -o "$COMP_OUT_DIR" -I "$OTP_COMP_TEST_DIR" "$OTP_COMP_TEST_DIR/test_lib.erl" 2>/dev/null
fi
for s in "${SUITES[@]}"; do
    if [ ! -f "$OUT_DIR/$s.beam" ] || [ "$OTP_TEST_DIR/$s.erl" -nt "$OUT_DIR/$s.beam" ]; then
        "$ERLC" -o "$OUT_DIR" -I "$OTP_TEST_DIR" "$OTP_TEST_DIR/$s.erl" 2>/dev/null
    fi
done
for s in "${COMP_SUITES[@]}"; do
    if [ ! -f "$OUT_DIR/$s.beam" ] || [ "$OTP_COMP_TEST_DIR/$s.erl" -nt "$OUT_DIR/$s.beam" ]; then
        "$ERLC" -o "$OUT_DIR" -I "$OTP_COMP_TEST_DIR" "$OTP_COMP_TEST_DIR/$s.erl" 2>/dev/null
    fi
done
for s in "${COMP_ONLY_SUITES[@]}"; do
    if [ ! -f "$COMP_OUT_DIR/$s.beam" ] || [ "$OTP_COMP_TEST_DIR/$s.erl" -nt "$COMP_OUT_DIR/$s.beam" ]; then
        "$ERLC" -o "$COMP_OUT_DIR" -I "$OTP_COMP_TEST_DIR" "$OTP_COMP_TEST_DIR/$s.erl" 2>/dev/null
    fi
done

echo "=== Running ${EXPECTED_PASS} official OTP 28 BEAM emulator & compiler testcases in xbeam (--smp 4 --numa 2) ==="
OUT1=$("$XBEAM" --smp 4 --numa 2 \
    -pa "$OUT_DIR" \
    -pa "$OTP_STDLIB_EBIN" \
    -pa "$OTP_KERNEL_EBIN" \
    -s otp_ct_runner run_batch1 2>&1)
echo "$OUT1"

OUT2=$("$XBEAM" --smp 4 --numa 2 \
    -pa "$OUT_DIR" \
    -pa "$OTP_STDLIB_EBIN" \
    -pa "$OTP_KERNEL_EBIN" \
    -s otp_ct_runner run_batch2 2>&1)
echo "$OUT2"

OUT3=$("$XBEAM" --smp 4 --numa 2 \
    -pa "$OUT_DIR" \
    -pa "$OTP_STDLIB_EBIN" \
    -pa "$OTP_KERNEL_EBIN" \
    -s otp_ct_runner run_batch3 2>&1)
echo "$OUT3"

OUT4=$("$XBEAM" --smp 1 --numa 1 \
    -pa "$OUT_DIR" \
    -pa "$OTP_STDLIB_EBIN" \
    -pa "$OTP_KERNEL_EBIN" \
    -s otp_ct_runner run_batch4 2>&1)
echo "$OUT4"

OUT5=$("$XBEAM" --smp 1 --numa 1 \
    -pa "$OUT_DIR" \
    -pa "$OTP_STDLIB_EBIN" \
    -pa "$OTP_KERNEL_EBIN" \
    -s otp_ct_runner run_batch5 2>&1)
echo "$OUT5"

OUT6=$("$XBEAM" --smp 1 --numa 1 \
    -pa "$OUT_DIR" \
    -pa "$OTP_STDLIB_EBIN" \
    -pa "$OTP_KERNEL_EBIN" \
    -s otp_ct_runner run_batch6 2>&1)
echo "$OUT6"

OUT7=$("$XBEAM" --smp 1 --numa 1 \
    -pa "$COMP_OUT_DIR" \
    -pa "$OTP_STDLIB_EBIN" \
    -pa "$OTP_KERNEL_EBIN" \
    -s otp_ct_runner run_batch7 2>&1)
echo "$OUT7"

S1=$(echo "$OUT1" | sed -n 's/.*OTP_BATCH_SUMMARY batch=1 suites=\([0-9]*\) pass=\([0-9]*\) fail=\([0-9]*\).*/\1/p')
P1=$(echo "$OUT1" | sed -n 's/.*OTP_BATCH_SUMMARY batch=1 suites=\([0-9]*\) pass=\([0-9]*\) fail=\([0-9]*\).*/\2/p')
F1=$(echo "$OUT1" | sed -n 's/.*OTP_BATCH_SUMMARY batch=1 suites=\([0-9]*\) pass=\([0-9]*\) fail=\([0-9]*\).*/\3/p')
S2=$(echo "$OUT2" | sed -n 's/.*OTP_BATCH_SUMMARY batch=2 suites=\([0-9]*\) pass=\([0-9]*\) fail=\([0-9]*\).*/\1/p')
P2=$(echo "$OUT2" | sed -n 's/.*OTP_BATCH_SUMMARY batch=2 suites=\([0-9]*\) pass=\([0-9]*\) fail=\([0-9]*\).*/\2/p')
F2=$(echo "$OUT2" | sed -n 's/.*OTP_BATCH_SUMMARY batch=2 suites=\([0-9]*\) pass=\([0-9]*\) fail=\([0-9]*\).*/\3/p')
S3=$(echo "$OUT3" | sed -n 's/.*OTP_BATCH_SUMMARY batch=3 suites=\([0-9]*\) pass=\([0-9]*\) fail=\([0-9]*\).*/\1/p')
P3=$(echo "$OUT3" | sed -n 's/.*OTP_BATCH_SUMMARY batch=3 suites=\([0-9]*\) pass=\([0-9]*\) fail=\([0-9]*\).*/\2/p')
F3=$(echo "$OUT3" | sed -n 's/.*OTP_BATCH_SUMMARY batch=3 suites=\([0-9]*\) pass=\([0-9]*\) fail=\([0-9]*\).*/\3/p')
S4=$(echo "$OUT4" | sed -n 's/.*OTP_BATCH_SUMMARY batch=4 suites=\([0-9]*\) pass=\([0-9]*\) fail=\([0-9]*\).*/\1/p')
P4=$(echo "$OUT4" | sed -n 's/.*OTP_BATCH_SUMMARY batch=4 suites=\([0-9]*\) pass=\([0-9]*\) fail=\([0-9]*\).*/\2/p')
F4=$(echo "$OUT4" | sed -n 's/.*OTP_BATCH_SUMMARY batch=4 suites=\([0-9]*\) pass=\([0-9]*\) fail=\([0-9]*\).*/\3/p')
S5=$(echo "$OUT5" | sed -n 's/.*OTP_BATCH_SUMMARY batch=5 suites=\([0-9]*\) pass=\([0-9]*\) fail=\([0-9]*\).*/\1/p')
P5=$(echo "$OUT5" | sed -n 's/.*OTP_BATCH_SUMMARY batch=5 suites=\([0-9]*\) pass=\([0-9]*\) fail=\([0-9]*\).*/\2/p')
F5=$(echo "$OUT5" | sed -n 's/.*OTP_BATCH_SUMMARY batch=5 suites=\([0-9]*\) pass=\([0-9]*\) fail=\([0-9]*\).*/\3/p')
S6=$(echo "$OUT6" | sed -n 's/.*OTP_BATCH_SUMMARY batch=6 suites=\([0-9]*\) pass=\([0-9]*\) fail=\([0-9]*\).*/\1/p')
P6=$(echo "$OUT6" | sed -n 's/.*OTP_BATCH_SUMMARY batch=6 suites=\([0-9]*\) pass=\([0-9]*\) fail=\([0-9]*\).*/\2/p')
F6=$(echo "$OUT6" | sed -n 's/.*OTP_BATCH_SUMMARY batch=6 suites=\([0-9]*\) pass=\([0-9]*\) fail=\([0-9]*\).*/\3/p')
S7=$(echo "$OUT7" | sed -n 's/.*OTP_BATCH_SUMMARY batch=7 suites=\([0-9]*\) pass=\([0-9]*\) fail=\([0-9]*\).*/\1/p')
P7=$(echo "$OUT7" | sed -n 's/.*OTP_BATCH_SUMMARY batch=7 suites=\([0-9]*\) pass=\([0-9]*\) fail=\([0-9]*\).*/\2/p')
F7=$(echo "$OUT7" | sed -n 's/.*OTP_BATCH_SUMMARY batch=7 suites=\([0-9]*\) pass=\([0-9]*\) fail=\([0-9]*\).*/\3/p')

TOT_S=$(( ${S1:-0} + ${S2:-0} + ${S3:-0} + ${S4:-0} + ${S5:-0} + ${S6:-0} + ${S7:-0} ))
TOT_P=$(( ${P1:-0} + ${P2:-0} + ${P3:-0} + ${P4:-0} + ${P5:-0} + ${P6:-0} + ${P7:-0} ))
TOT_F=$(( ${F1:-0} + ${F2:-0} + ${F3:-0} + ${F4:-0} + ${F5:-0} + ${F6:-0} + ${F7:-0} ))

echo "OTP_SUITES_SUMMARY suites=${TOT_S} pass=${TOT_P} fail=${TOT_F}"

if [ "$TOT_S" -eq "$EXPECTED_SUITES" ] && [ "$TOT_P" -eq "$EXPECTED_PASS" ] && [ "$TOT_F" -eq 0 ]; then
    echo "PASS [Official OTP 28 BEAM Emulator Suites] ${EXPECTED_PASS}/${EXPECTED_PASS} testcases across ${EXPECTED_SUITES} unmodified suites PASSED!"
else
    echo "FAIL [Official OTP 28 BEAM Emulator Suites] expected suites=${EXPECTED_SUITES} pass=${EXPECTED_PASS} fail=0, got suites=${TOT_S} pass=${TOT_P} fail=${TOT_F}"
    exit 1
fi
