#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

ERLC="${ERLC:-/Users/mio/.asdf/shims/erlc}"
QEMU="${QEMU:-/opt/homebrew/bin/qemu-system-aarch64}"
OUT_DIR="build/tests"
DISK_IMG="$OUT_DIR/unikernel_disk.img"
LOG1="$OUT_DIR/arm64_blk_boot1.log"
LOG2="$OUT_DIR/arm64_blk_boot2.log"

mkdir -p "$OUT_DIR"
rm -f "$DISK_IMG"
dd if=/dev/zero of="$DISK_IMG" bs=1024 count=1024 2>/dev/null

"$ERLC" -o "$OUT_DIR" tests/unikernel_blk_write.erl tests/unikernel_blk_read.erl

run_boot() {
    local beam="$1"
    local log="$2"
    rm -f build/unikernel-arm64/xbeam-arm64.elf
    make unikernel-arm64 BUNDLE_BEAMS="$beam" >/dev/null
    python3 - "$QEMU" "build/unikernel-arm64/xbeam-arm64.elf" "$DISK_IMG" "$log" <<'PY'
import subprocess, sys
qemu, elf, disk, log_path = sys.argv[1:]
cmd = [
    qemu, "-M", "virt", "-accel", "hvf", "-cpu", "host",
    "-smp", "4,sockets=2,cores=2", "-m", "512M",
    "-object", "memory-backend-ram,id=m0,size=256M",
    "-object", "memory-backend-ram,id=m1,size=256M",
    "-numa", "node,nodeid=0,cpus=0-1,memdev=m0",
    "-numa", "node,nodeid=1,cpus=2-3,memdev=m1",
    "-drive", f"file={disk},format=raw,if=none,id=hd0",
    "-device", "virtio-blk-device,drive=hd0",
    "-kernel", elf, "-nographic", "-monitor", "none",
]
p = subprocess.run(cmd, capture_output=True, text=True, timeout=30)
out = p.stdout + p.stderr
open(log_path, "w").write(out)
print(out)
sys.exit(p.returncode)
PY
}

echo "=== [Boot 1] Writing persistent file to VirtIO-Blk disk inside ARM64 HVF Unikernel ==="
run_boot "$OUT_DIR/unikernel_blk_write.beam" "$LOG1"
grep -Fq "UNIKERNEL_BLK_WRITE_OK 41" "$LOG1"

echo "=== [Boot 2] Cold-rebooting ARM64 HVF Unikernel and reading file back from VirtIO-Blk disk ==="
run_boot "$OUT_DIR/unikernel_blk_read.beam" "$LOG2"
grep -Fq "UNIKERNEL_BLK_PERSIST_OK 41" "$LOG2"

echo "PASS [ARM64 HVF Unikernel VirtIO-Blk] file persisted across full VM reboot!"
