#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

ERLC="${ERLC:-/Users/mio/.asdf/shims/erlc}"
ERL="${ERL:-/Users/mio/.asdf/shims/erl}"
QEMU="${QEMU:-/opt/homebrew/bin/qemu-system-aarch64}"
OUT_DIR="build/tests"

mkdir -p "$OUT_DIR"
"$ERLC" -o "$OUT_DIR" tests/unikernel_test.erl

EXPECTED=$("$ERL" -pa "$OUT_DIR" -noshell -eval 'io:format("~p~n", [unikernel_test:main()]), halt().')
echo "=== Oracle expected output for unikernel_test: $EXPECTED ==="

echo "=== Building ARM64 Unikernel with embedded unikernel_test.beam ==="
rm -f build/unikernel-arm64/xbeam-arm64.elf
make unikernel-arm64 BUNDLE_BEAMS="$OUT_DIR/unikernel_test.beam"

ELF="${ELF:-build/unikernel-arm64/xbeam-arm64.elf}"
LOG="$OUT_DIR/arm64_unikernel.log"

echo "=== Booting ARM64 Unikernel under Apple Hypervisor (HVF) with 4 CPUs / 2 NUMA nodes ==="
python3 - "$QEMU" "$ELF" "$LOG" <<'PY'
import subprocess, sys

qemu, elf, log_path = sys.argv[1], sys.argv[2], sys.argv[3]
cmd = [
    qemu,
    "-M", "virt",
    "-accel", "hvf",
    "-cpu", "host",
    "-smp", "4,sockets=2,cores=2",
    "-m", "512M",
    "-object", "memory-backend-ram,id=m0,size=256M",
    "-object", "memory-backend-ram,id=m1,size=256M",
    "-numa", "node,nodeid=0,cpus=0-1,memdev=m0",
    "-numa", "node,nodeid=1,cpus=2-3,memdev=m1",
    "-kernel", elf,
    "-nographic",
    "-monitor", "none",
]
try:
    p = subprocess.run(cmd, capture_output=True, text=True, timeout=30)
    out = p.stdout + p.stderr
    with open(log_path, "w") as f:
        f.write(out)
    print(out)
    sys.exit(p.returncode)
except subprocess.TimeoutExpired as e:
    out = (e.stdout or b"").decode(errors="replace") + (e.stderr or b"").decode(errors="replace")
    with open(log_path, "w") as f:
        f.write(out)
    print(out)
    print("ERROR: ARM64 unikernel timed out after 30s!", file=sys.stderr)
    sys.exit(124)
PY

if grep -Fq "$EXPECTED" "$LOG"; then
    echo "PASS [ARM64 HVF Unikernel] matched oracle output: $EXPECTED"
else
    echo "FAIL [ARM64 HVF Unikernel] expected '$EXPECTED' not found in serial log ($LOG)"
    exit 1
fi
