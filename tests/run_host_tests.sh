#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

ERLC="${ERLC:-/Users/mio/.asdf/shims/erlc}"
ERL="${ERL:-/Users/mio/.asdf/shims/erl}"
XBEAM="${XBEAM:-build/host/xbeam}"
OTP_STDLIB_EBIN="${OTP_STDLIB_EBIN:-/Users/mio/.asdf/installs/erlang/28.0/lib/stdlib-7.0/ebin}"
OTP_KERNEL_EBIN="${OTP_KERNEL_EBIN:-/Users/mio/.asdf/installs/erlang/28.0/lib/kernel-10.3/ebin}"
OUT_DIR="build/tests"

mkdir -p "$OUT_DIR"

echo "=== Compiling Erlang test suite with OTP 28 erlc ==="
"$ERLC" -o "$OUT_DIR" tests/*.erl

TESTS=(
    t01_arith
    t02_tailrec
    t03_data
    t04_funs_exc
    t05_concurrency
    t06_jit_bench
    t08_bug_hunt
    t09_bug_hunt_v2
    t14_otp_boot
    t17_jit_full_parity
)

PASS=0
FAIL=0

run_one() {
    local mod="$1"
    local mode="$2"
    shift 2
    local extra_beams=()
    local flags=()
    while [ "$#" -gt 0 ]; do
        if [ "$1" = "--" ]; then
            shift
            extra_beams=("$@")
            break
        fi
        flags+=("$1")
        shift
    done

    local expected
    expected=$("$ERL" -pa "$OUT_DIR" -noshell -eval "$mod:main(), halt()." 2>/dev/null | tail -n 1)

    local output
    if ! output=$("$XBEAM" "${flags[@]}" "$OUT_DIR/$mod.beam" "${extra_beams[@]}" 2>&1); then
        echo "FAIL [$mode] $mod: non-zero exit"
        echo "$output"
        FAIL=$((FAIL + 1))
        return
    fi

    if echo "$output" | grep -Fq "$expected"; then
        echo "PASS [$mode] $mod => $expected"
        PASS=$((PASS + 1))
    else
        echo "FAIL [$mode] $mod: expected '$expected'"
        echo "  actual output:"
        echo "$output" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
    fi
}

echo "=== Running Host Tests (JIT enabled, --smp 4 --numa 2) ==="
for mod in "${TESTS[@]}"; do
    run_one "$mod" "JIT" --smp 4 --numa 2
done
run_one unikernel_test "JIT" --smp 4 --numa 2 -- "$OUT_DIR/unikernel_math.beam"
run_one t15_start_boot "JIT" --smp 4 --numa 2 -pa "$OTP_STDLIB_EBIN" -pa "$OTP_KERNEL_EBIN"
TTY_OUT_JIT=$(printf "hello_xbeam\n" | "$XBEAM" --smp 4 --numa 2 "$OUT_DIR/t16_tty_ports.beam" 2>&1 || true)
if echo "$TTY_OUT_JIT" | grep -Fq "{ok,tty_ok,ports_ok,ddll_ok}"; then
    echo "PASS [JIT] t16_tty_ports => {ok,tty_ok,ports_ok,ddll_ok}"
    PASS=$((PASS + 1))
else
    echo "FAIL [JIT] t16_tty_ports: expected '{ok,tty_ok,ports_ok,ddll_ok}'"
    echo "$TTY_OUT_JIT" | sed 's/^/    /'
    FAIL=$((FAIL + 1))
fi

echo "=== Running Host Tests (Interpreter-only, --no-jit --smp 4 --numa 2) ==="
for mod in "${TESTS[@]}"; do
    run_one "$mod" "INTERP" --no-jit --smp 4 --numa 2
done
run_one unikernel_test "INTERP" --no-jit --smp 4 --numa 2 -- "$OUT_DIR/unikernel_math.beam"
run_one t15_start_boot "INTERP" --no-jit --smp 4 --numa 2 -pa "$OTP_STDLIB_EBIN" -pa "$OTP_KERNEL_EBIN"
TTY_OUT_INT=$(printf "hello_xbeam\n" | "$XBEAM" --no-jit --smp 4 --numa 2 "$OUT_DIR/t16_tty_ports.beam" 2>&1 || true)
if echo "$TTY_OUT_INT" | grep -Fq "{ok,tty_ok,ports_ok,ddll_ok}"; then
    echo "PASS [INTERP] t16_tty_ports => {ok,tty_ok,ports_ok,ddll_ok}"
    PASS=$((PASS + 1))
else
    echo "FAIL [INTERP] t16_tty_ports: expected '{ok,tty_ok,ports_ok,ddll_ok}'"
    echo "$TTY_OUT_INT" | sed 's/^/    /'
    FAIL=$((FAIL + 1))
fi

echo "=== Verifying Multi-Core SMP & Multi-NUMA Stats (t05_concurrency) ==="
CONC_OUT=$("$XBEAM" --smp 4 --numa 2 "$OUT_DIR/t05_concurrency.beam" 2>&1)
echo "$CONC_OUT" | grep -E '\[xbeam\]|sched=|nodes='
python3 - "$CONC_OUT" <<'PY'
import re, sys
out = sys.argv[1]
scheds = re.findall(r'sched=(\d+)\s+numa=(\d+)\s+reds=(\d+)', out)
active = [s for s in scheds if int(s[2]) > 0]
nodes = re.search(r'nodes=(\d+)\s+local_alloc=(\d+)', out)
assert len(scheds) == 4, f"Expected 4 schedulers, got {len(scheds)}"
assert len(active) >= 2, f"Expected >=2 active schedulers, got {active}"
assert nodes and int(nodes.group(1)) == 2 and int(nodes.group(2)) > 0, f"NUMA stats missing: {out}"
print(f"PASS [SMP/NUMA] {len(active)}/4 schedulers active across {nodes.group(1)} NUMA nodes (local_alloc={nodes.group(2)})")
PY

echo "=== Measuring JIT vs Interpreter Speedup & Native Execution (t06_jit_bench) ==="
python3 - "$XBEAM" "$OUT_DIR/t06_jit_bench.beam" <<'PY'
import re, subprocess, sys, time

xbeam, beam = sys.argv[1], sys.argv[2]

t0 = time.perf_counter()
r_interp = subprocess.run([xbeam, "--no-jit", "--smp", "4", "--numa", "2", beam], capture_output=True, text=True, check=True)
t_interp = time.perf_counter() - t0

t0 = time.perf_counter()
r_jit = subprocess.run([xbeam, "--smp", "4", "--numa", "2", beam], capture_output=True, text=True, check=True)
t_jit = time.perf_counter() - t0

speedup = t_interp / t_jit if t_jit > 0 else 0.0
print(f"  Interpreter: {t_interp*1000:.2f} ms (rc={r_interp.returncode})")
print(f"  ARM64 JIT:   {t_jit*1000:.2f} ms (rc={r_jit.returncode})")
print(f"  Speedup:     {speedup:.2f}x")

m_jit = re.search(r'JIT stats: enabled=(\d+) arch=(\S+) mods=(\d+) funcs=(\d+) entries=(\d+)', r_jit.stdout)
m_int = re.search(r'JIT stats: enabled=(\d+) arch=(\S+) mods=(\d+) funcs=(\d+) entries=(\d+)', r_interp.stdout)
assert m_jit and int(m_jit.group(1)) == 1 and m_jit.group(2) == "arm64" and int(m_jit.group(5)) > 0, f"JIT did not execute: {r_jit.stdout}"
assert m_int and int(m_int.group(1)) == 0 and int(m_int.group(5)) == 0, f"--no-jit unexpected stats: {r_interp.stdout}"
assert speedup >= 2.0, f"Expected >=2.0x JIT speedup, got {speedup:.2f}x"
print(f"PASS [ARM64 JIT] native code executed ({m_jit.group(0)}), {speedup:.2f}x speedup")
PY

echo "=== Host Test Summary: $PASS passed, $FAIL failed ==="
[ "$FAIL" -eq 0 ]
