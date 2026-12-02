#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

ERLC="${ERLC:-/Users/mio/.asdf/shims/erlc}"
ERL="${ERL:-/Users/mio/.asdf/shims/erl}"
XBEAM="${XBEAM:-build/host/xbeam}"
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
    unikernel_test
)

PASS=0
FAIL=0

run_one() {
    local mod="$1"
    local mode="$2"
    shift 2
    local flags=("$@")

    local expected
    expected=$("$ERL" -pa "$OUT_DIR" -noshell -eval "io:format(\"~p~n\", [$mod:main()]), halt().")

    local output
    if ! output=$("$XBEAM" "${flags[@]}" "$OUT_DIR/$mod.beam" 2>&1); then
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

echo "=== Running Host Tests (Interpreter-only, --no-jit --smp 4 --numa 2) ==="
for mod in "${TESTS[@]}"; do
    run_one "$mod" "INTERP" --no-jit --smp 4 --numa 2
done

echo "=== Measuring JIT vs Interpreter Speedup (t06_jit_bench) ==="
python3 - "$XBEAM" "$OUT_DIR/t06_jit_bench.beam" <<'PY'
import subprocess, sys, time

xbeam, beam = sys.argv[1], sys.argv[2]

t0 = time.perf_counter()
r_interp = subprocess.run([xbeam, "--no-jit", "--smp", "4", "--numa", "2", beam], capture_output=True, text=True)
t_interp = time.perf_counter() - t0

t0 = time.perf_counter()
r_jit = subprocess.run([xbeam, "--smp", "4", "--numa", "2", beam], capture_output=True, text=True)
t_jit = time.perf_counter() - t0

speedup = t_interp / t_jit if t_jit > 0 else 0.0
print(f"  Interpreter: {t_interp*1000:.2f} ms (rc={r_interp.returncode})")
print(f"  ARM64 JIT:   {t_jit*1000:.2f} ms (rc={r_jit.returncode})")
print(f"  Speedup:     {speedup:.2f}x")
PY

echo "=== Host Test Summary: $PASS passed, $FAIL failed ==="
[ "$FAIL" -eq 0 ]
