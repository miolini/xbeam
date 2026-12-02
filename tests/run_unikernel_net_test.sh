#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

ERLC="${ERLC:-/Users/mio/.asdf/shims/erlc}"
QEMU="${QEMU:-/opt/homebrew/bin/qemu-system-aarch64}"
OUT_DIR="build/tests"
PORT="${PORT:-18080}"
LOG="$OUT_DIR/arm64_unikernel_net.log"

mkdir -p "$OUT_DIR"
"$ERLC" -o "$OUT_DIR" tests/unikernel_http.erl

echo "=== Building ARM64 Unikernel with embedded unikernel_http.beam ==="
rm -f build/unikernel-arm64/xbeam-arm64.elf
make unikernel-arm64 BUNDLE_BEAMS="$OUT_DIR/unikernel_http.beam"

ELF="build/unikernel-arm64/xbeam-arm64.elf"

echo "=== Booting ARM64 HVF Unikernel with VirtIO-Net (hostfwd tcp::$PORT-:80) ==="
"$QEMU" -M virt -accel hvf -cpu host -smp 4,sockets=2,cores=2 -m 512M \
    -object memory-backend-ram,id=m0,size=256M -object memory-backend-ram,id=m1,size=256M \
    -numa node,nodeid=0,cpus=0-1,memdev=m0 -numa node,nodeid=1,cpus=2-3,memdev=m1 \
    -netdev "user,id=net0,hostfwd=tcp:127.0.0.1:${PORT}-:80" \
    -device virtio-net-device,netdev=net0 \
    -kernel "$ELF" -nographic -monitor none >"$LOG" 2>&1 &
QEMU_PID=$!

cleanup() {
    if kill -0 "$QEMU_PID" 2>/dev/null; then
        kill "$QEMU_PID" 2>/dev/null || true
        wait "$QEMU_PID" 2>/dev/null || true
    fi
}
trap cleanup EXIT

python3 - "$PORT" "$QEMU_PID" "$LOG" <<'PY'
import http.client, os, sys, time

port, pid, log = int(sys.argv[1]), int(sys.argv[2]), sys.argv[3]
body = None
for _ in range(80):
    try:
        c = http.client.HTTPConnection("127.0.0.1", port, timeout=3)
        c.request("GET", "/", headers={"Host": "127.0.0.1", "Connection": "close"})
        r = c.getresponse()
        b = r.read().decode("utf-8", errors="replace")
        c.close()
        if r.status == 200 and "ARM64 HVF Unikernel VirtIO-Net" in b:
            body = b
            break
    except Exception:
        time.sleep(0.1)

assert body is not None, f"Failed to fetch HTTP from ARM64 HVF Unikernel! Serial log:\n{open(log).read()}"
print(f"PASS [ARM64 HVF Unikernel VirtIO-Net HTTP] 200 OK -> {body!r}")
PY

wait "$QEMU_PID" || true
cat "$LOG"
grep -Fq "UNIKERNEL_RAMFS_OK 42" "$LOG"
echo "=== ARM64 HVF Unikernel VirtIO-Net + RAMFS Test Summary: ALL PASSED ==="
