#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

ERLC="${ERLC:-/Users/mio/.asdf/shims/erlc}"
ERL="${ERL:-/Users/mio/.asdf/shims/erl}"
XBEAM="${XBEAM:-build/host/xbeam}"
BEAM="benchmarks/bench_1m_procs.beam"
LOG_XBEAM="build/tests/bench_1m_xbeam.log"
LOG_ERL="build/tests/bench_1m_erl.log"

mkdir -p build/tests

echo "=== Compiling benchmarks/bench_1m_procs.erl with OTP 28 erlc ==="
"$ERLC" -o benchmarks benchmarks/bench_1m_procs.erl

echo "=== [1/2] Running 1,000,000 Concurrent Processes on xbeam (--smp 4 --numa 2) ==="
/usr/bin/time -l "$XBEAM" --smp 4 --numa 2 "$BEAM" >"$LOG_XBEAM" 2>&1
cat "$LOG_XBEAM"

if ! grep -Fq "{ok,1000000}" "$LOG_XBEAM"; then
    echo "FAIL [xbeam 1M procs] expected {ok,1000000}"
    exit 1
fi

echo ""
echo "=== [2/2] Running identical .beam on Reference Erlang/OTP 28 (erl +P 2000000) ==="
/usr/bin/time -l "$ERL" +P 2000000 -pa benchmarks -noshell -eval 'bench_1m_procs:main(), halt().' >"$LOG_ERL" 2>&1
grep -E 'BENCH_1M|\{ok,1000000\}|maximum resident set size|real' "$LOG_ERL" || cat "$LOG_ERL"

echo ""
echo "=== Side-by-Side Comparison (1,000,000 Live Concurrent Processes) ==="
python3 - "$LOG_XBEAM" "$LOG_ERL" <<'PY'
import re, sys

def parse(path):
    txt = open(path).read()
    m = re.search(r'BENCH_1M procs=(\d+) spawn_ms=(\d+) procs_per_sec=(\d+) pingpong_ms=(\d+) msgs_per_sec=(\d+) total_ms=(\d+)', txt)
    rss = re.search(r'(\d+)\s+maximum resident set size', txt)
    rss_mb = int(rss.group(1)) / (1024 * 1024) if rss else 0.0
    return m.groups() if m else None, rss_mb

xb, xb_rss = parse(sys.argv[1])
er, er_rss = parse(sys.argv[2])
if xb and er:
    print(f"  xbeam (Pure LLVM IR): spawn={xb[1]} ms ({int(xb[2]):,} procs/s), 2M-msg pingpong={xb[3]} ms ({int(xb[4]):,} msgs/s), total={xb[5]} ms, peak RSS={xb_rss:.1f} MiB")
    print(f"  OTP 28 erl (+P 2M):   spawn={er[1]} ms ({int(er[2]):,} procs/s), 2M-msg pingpong={er[3]} ms ({int(er[4]):,} msgs/s), total={er[5]} ms, peak RSS={er_rss:.1f} MiB")
PY
echo "PASS [1,000,000 Concurrent Processes Benchmark]"
