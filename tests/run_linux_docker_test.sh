#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

ERLC="${ERLC:-/Users/mio/.asdf/shims/erlc}"
LINUX_DOCKER_IMAGE="${LINUX_DOCKER_IMAGE:-localhost/linux-kdev:trixie}"
LINUX_AMD64_DOCKER_IMAGE="${LINUX_AMD64_DOCKER_IMAGE:-localhost/xbeam-linux-amd64:trixie}"

if ! command -v docker >/dev/null 2>&1; then
    echo "ERROR: docker not found in PATH"
    exit 1
fi

if ! docker info >/dev/null 2>&1; then
    echo "ERROR: Docker daemon is not running"
    exit 1
fi

echo "=== Building Linux ARM64 & x86_64 xbeam objects (pure LLVM IR) ==="
make linux-arm64 linux-x86_64

echo "=== Compiling Erlang test modules with OTP 28 erlc ==="
mkdir -p build/tests
for f in t01_arith t02_tailrec t05_concurrency t06_jit_bench t11_prod_gaps t12_final_tier; do
    "$ERLC" -o build/tests "tests/$f.erl"
done

echo "=== Linking & Running xbeam LIVE inside Linux ARM64 Docker ($LINUX_DOCKER_IMAGE) ==="
docker run --rm --platform linux/arm64 -v "$ROOT_DIR:/work" -w /work "$LINUX_DOCKER_IMAGE" bash -euo pipefail -c '
    uname -a
    cc -no-pie build/linux-arm64/xbeam.o -lpthread -ldl -Wl,--export-dynamic -o /tmp/xbeam-linux-arm64
    X=/tmp/xbeam-linux-arm64

    echo "--- [Linux ARM64] t01_arith (JIT & --no-jit) ---"
    OUT_JIT=$("$X" --smp 4 --numa 2 build/tests/t01_arith.beam 2>&1)
    echo "$OUT_JIT" | grep -Fq "{ok,610,479001600}" || { echo "FAIL t01_arith JIT: $OUT_JIT"; exit 1; }
    OUT_NOJIT=$("$X" --no-jit --smp 4 --numa 2 build/tests/t01_arith.beam 2>&1)
    echo "$OUT_NOJIT" | grep -Fq "{ok,610,479001600}" || { echo "FAIL t01_arith INTERP: $OUT_NOJIT"; exit 1; }
    echo "PASS [Linux ARM64] t01_arith (JIT & --no-jit) => {ok,610,479001600}"

    echo "--- [Linux ARM64] t02_tailrec ---"
    OUT=$("$X" --smp 4 --numa 2 build/tests/t02_tailrec.beam 2>&1)
    echo "$OUT" | grep -Fq "{ok,500000500000}" || { echo "FAIL t02_tailrec: $OUT"; exit 1; }
    echo "PASS [Linux ARM64] t02_tailrec => {ok,500000500000}"

    echo "--- [Linux ARM64] t05_concurrency (--smp 4 --numa 2) ---"
    OUT=$("$X" --smp 4 --numa 2 build/tests/t05_concurrency.beam 2>&1)
    echo "$OUT" | grep -Fq "{ok,524800,5000,41344}" || { echo "FAIL t05_concurrency: $OUT"; exit 1; }
    echo "PASS [Linux ARM64] t05_concurrency => {ok,524800,5000,41344}"

    echo "--- [Linux ARM64] t06_jit_bench (Native Linux ARM64 JIT vs Interpreter) ---"
    T0=$(date +%s%3N)
    OUT_INT=$("$X" --no-jit --smp 4 --numa 2 build/tests/t06_jit_bench.beam 2>&1)
    T1=$(date +%s%3N)
    OUT_JIT=$("$X" --smp 4 --numa 2 build/tests/t06_jit_bench.beam 2>&1)
    T2=$(date +%s%3N)
    echo "$OUT_INT" | grep -Fq "{ok,121393,12500002500000}" || { echo "FAIL t06_jit_bench INTERP"; exit 1; }
    echo "$OUT_JIT" | grep -Fq "{ok,121393,12500002500000}" || { echo "FAIL t06_jit_bench JIT"; exit 1; }
    INT_MS=$((T1 - T0))
    JIT_MS=$((T2 - T1))
    [ "$JIT_MS" -lt 1 ] && JIT_MS=1
    echo "PASS [Linux ARM64] t06_jit_bench => interp=${INT_MS}ms jit=${JIT_MS}ms"

    echo "--- [Linux ARM64] t11_prod_gaps (UDP + popen + getrandom + TLS 1.3 + atomics + counters) ---"
    OUT=$("$X" --smp 4 --numa 2 build/tests/t11_prod_gaps.beam 2>&1)
    echo "$OUT" | grep -Fq "{ok,udp_ok,port_ok,rand_ok,tls13_ok,atomics_4242,counters_75,float_utf8_ok}" || { echo "FAIL t11_prod_gaps: $OUT"; exit 1; }
    echo "PASS [Linux ARM64] t11_prod_gaps => {ok,udp_ok,port_ok,rand_ok,tls13_ok,atomics_4242,counters_75,float_utf8_ok}"

    echo "--- [Linux ARM64] t12_final_tier (Linux epoll sockets + re + ets:ordered_set, JIT & --no-jit) ---"
    OUT_J=$("$X" --smp 4 --numa 2 build/tests/t12_final_tier.beam 2>&1)
    echo "$OUT_J" | grep -Fq "{ok,kqueue_ok,re_ok,ordered_set_ok,nif_boot_ok}" || { echo "FAIL t12_final_tier JIT: $OUT_J"; exit 1; }
    OUT_I=$("$X" --no-jit --smp 4 --numa 2 build/tests/t12_final_tier.beam 2>&1)
    echo "$OUT_I" | grep -Fq "{ok,kqueue_ok,re_ok,ordered_set_ok,nif_boot_ok}" || { echo "FAIL t12_final_tier INTERP: $OUT_I"; exit 1; }
    echo "PASS [Linux ARM64] t12_final_tier (JIT & --no-jit) => {ok,kqueue_ok,re_ok,ordered_set_ok,nif_boot_ok}"

    echo "=== Linux ARM64 Live Docker Test Summary: ALL 6 SUITES PASSED ==="
'

echo "=== Linking & Running xbeam LIVE inside Linux x86_64 Docker ($LINUX_AMD64_DOCKER_IMAGE) ==="
docker run --rm --platform linux/amd64 -v "$ROOT_DIR:/work" -w /work "$LINUX_AMD64_DOCKER_IMAGE" bash -euo pipefail -c '
    uname -a
    cc -no-pie build/linux-x86_64/xbeam.o -lpthread -ldl -Wl,--export-dynamic -o /tmp/xbeam-linux-x86_64
    X=/tmp/xbeam-linux-x86_64

    echo "--- [Linux x86_64] t01_arith (JIT & --no-jit) ---"
    OUT_JIT=$("$X" --smp 4 --numa 2 build/tests/t01_arith.beam 2>&1)
    echo "$OUT_JIT" | grep -Fq "{ok,610,479001600}" || { echo "FAIL t01_arith JIT: $OUT_JIT"; exit 1; }
    OUT_NOJIT=$("$X" --no-jit --smp 4 --numa 2 build/tests/t01_arith.beam 2>&1)
    echo "$OUT_NOJIT" | grep -Fq "{ok,610,479001600}" || { echo "FAIL t01_arith INTERP: $OUT_NOJIT"; exit 1; }
    echo "PASS [Linux x86_64] t01_arith (JIT & --no-jit) => {ok,610,479001600}"

    echo "--- [Linux x86_64] t02_tailrec ---"
    OUT=$("$X" --smp 4 --numa 2 build/tests/t02_tailrec.beam 2>&1)
    echo "$OUT" | grep -Fq "{ok,500000500000}" || { echo "FAIL t02_tailrec: $OUT"; exit 1; }
    echo "PASS [Linux x86_64] t02_tailrec => {ok,500000500000}"

    echo "--- [Linux x86_64] t05_concurrency (--smp 4 --numa 2) ---"
    OUT=$("$X" --smp 4 --numa 2 build/tests/t05_concurrency.beam 2>&1)
    echo "$OUT" | grep -Fq "{ok,524800,5000,41344}" || { echo "FAIL t05_concurrency: $OUT"; exit 1; }
    echo "PASS [Linux x86_64] t05_concurrency => {ok,524800,5000,41344}"

    echo "--- [Linux x86_64] t06_jit_bench (Native Linux x86_64 JIT vs Interpreter) ---"
    T0=$(date +%s%3N)
    OUT_INT=$("$X" --no-jit --smp 4 --numa 2 build/tests/t06_jit_bench.beam 2>&1)
    T1=$(date +%s%3N)
    OUT_JIT=$("$X" --smp 4 --numa 2 build/tests/t06_jit_bench.beam 2>&1)
    T2=$(date +%s%3N)
    echo "$OUT_INT" | grep -Fq "{ok,121393,12500002500000}" || { echo "FAIL t06_jit_bench INTERP"; exit 1; }
    echo "$OUT_JIT" | grep -Fq "{ok,121393,12500002500000}" || { echo "FAIL t06_jit_bench JIT"; exit 1; }
    INT_MS=$((T1 - T0))
    JIT_MS=$((T2 - T1))
    [ "$JIT_MS" -lt 1 ] && JIT_MS=1
    echo "PASS [Linux x86_64] t06_jit_bench => interp=${INT_MS}ms jit=${JIT_MS}ms"

    echo "--- [Linux x86_64] t12_final_tier (Linux x86_64 epoll sockets + re + ets:ordered_set, JIT & --no-jit) ---"
    OUT_J=$("$X" --smp 4 --numa 2 build/tests/t12_final_tier.beam 2>&1)
    echo "$OUT_J" | grep -Fq "{ok,kqueue_ok,re_ok,ordered_set_ok,nif_boot_ok}" || { echo "FAIL t12_final_tier JIT: $OUT_J"; exit 1; }
    OUT_I=$("$X" --no-jit --smp 4 --numa 2 build/tests/t12_final_tier.beam 2>&1)
    echo "$OUT_I" | grep -Fq "{ok,kqueue_ok,re_ok,ordered_set_ok,nif_boot_ok}" || { echo "FAIL t12_final_tier INTERP: $OUT_I"; exit 1; }
    echo "PASS [Linux x86_64] t12_final_tier (JIT & --no-jit) => {ok,kqueue_ok,re_ok,ordered_set_ok,nif_boot_ok}"

    echo "=== Linux x86_64 Live Docker Test Summary: ALL 5 SUITES PASSED ==="
'
