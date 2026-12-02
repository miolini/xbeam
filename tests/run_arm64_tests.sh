#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

ERLC="${ERLC:-/Users/mio/.asdf/shims/erlc}"
ERL="${ERL:-/Users/mio/.asdf/shims/erl}"
QEMU="${QEMU:-/opt/homebrew/bin/qemu-system-aarch64}"
OUT_DIR="build/tests"

mkdir -p "$OUT_DIR"
"$ERLC" -o "$OUT_DIR" tests/unikernel_test.erl tests/unikernel_math.erl

EXPECTED=$("$ERL" -pa "$OUT_DIR" -noshell -eval 'unikernel_test:main(), halt().')
echo "=== Oracle expected output for unikernel_test: $EXPECTED ==="

echo "=== Building ARM64 Unikernel with embedded XBMB bundle (unikernel_test + unikernel_math) ==="
rm -f build/unikernel-arm64/xbeam-arm64.elf
make unikernel-arm64 BUNDLE_BEAMS="$OUT_DIR/unikernel_test.beam $OUT_DIR/unikernel_math.beam"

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

python3 - "$LOG" "$EXPECTED" <<'PY'
import re, sys
log_text = open(sys.argv[1]).read()
expected = sys.argv[2]
assert expected in log_text, f"Expected '{expected}' not found in ARM64 serial log"
scheds = re.findall(r'sched=(\d+)\s+numa=(\d+)\s+reds=(\d+)', log_text)
active = [s for s in scheds if int(s[2]) > 0]
nodes = re.search(r'nodes=(\d+)\s+local_alloc=(\d+)', log_text)
jit = re.search(r'JIT stats: enabled=(\d+) arch=(\S+) mods=(\d+) funcs=(\d+) entries=(\d+)', log_text)
assert len(scheds) == 4 and len(active) >= 2, f"Expected >=2/4 active schedulers, got {scheds}"
assert nodes and int(nodes.group(1)) == 2 and int(nodes.group(2)) > 0, f"Expected 2 NUMA nodes, got {nodes}"
assert jit and int(jit.group(1)) == 1 and jit.group(2) == "arm64" and int(jit.group(3)) >= 1 and int(jit.group(5)) >= 1, f"ARM64 JIT did not execute: {jit}"
print(f"PASS [ARM64 HVF Unikernel] output={expected}, {len(active)}/4 schedulers active, {nodes.group(1)} NUMA nodes, {jit.group(0)}")
PY
