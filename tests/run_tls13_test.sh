#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

XBEAM="${XBEAM:-build/host/xbeam}"
ERLC="${ERLC:-/Users/mio/.asdf/shims/erlc}"
OTP_STDLIB_EBIN="${OTP_STDLIB_EBIN:-/Users/mio/.asdf/installs/erlang/28.0/lib/stdlib-7.0/ebin}"
OTP_KERNEL_EBIN="${OTP_KERNEL_EBIN:-/Users/mio/.asdf/installs/erlang/28.0/lib/kernel-10.3/ebin}"
APP_DIR="examples/tls13_https"
EBIN_DIR="$APP_DIR/ebin"
PORT="${PORT:-8448}"
LOG_FILE="build/tests/tls13_https.log"

mkdir -p "$EBIN_DIR" build/tests

echo "=== Compiling RFC 8446 TLS 1.3 HTTPS server with OTP 28 erlc ==="
"$ERLC" -o "$EBIN_DIR" "$APP_DIR"/src/*.erl

echo "=== Starting RFC 8446 TLS 1.3 HTTPS Server on xbeam (port $PORT, --smp 4 --numa 2) ==="
"$XBEAM" --smp 4 --numa 2 \
    -pa "$OTP_STDLIB_EBIN" \
    -pa "$OTP_KERNEL_EBIN" \
    -pa "$EBIN_DIR" \
    -s tls13_server start >"$LOG_FILE" 2>&1 &
SERVER_PID=$!

cleanup() {
    if kill -0 "$SERVER_PID" 2>/dev/null; then
        kill "$SERVER_PID" 2>/dev/null || true
        wait "$SERVER_PID" 2>/dev/null || true
    fi
}
trap cleanup EXIT

echo "=== Verifying Live RFC 8446 TLS 1.3 Handshake & HTTPS via OpenSSL 3 ==="
python3 - "$PORT" "$SERVER_PID" "$LOG_FILE" <<'PY'
import concurrent.futures
import json
import os
import socket
import ssl
import sys
import time

PORT = int(sys.argv[1])
PID = int(sys.argv[2])
LOG_FILE = sys.argv[3]

def make_ctx():
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
    ctx.check_hostname = False
    ctx.verify_mode = ssl.CERT_NONE
    ctx.minimum_version = ssl.TLSVersion.TLSv1_3
    ctx.maximum_version = ssl.TLSVersion.TLSv1_3
    return ctx

def tls_get(path="/"):
    ctx = make_ctx()
    with socket.create_connection(("127.0.0.1", PORT), timeout=5) as raw:
        with ctx.wrap_socket(raw, server_hostname="localhost") as ss:
            ver = ss.version()
            cipher = ss.cipher()
            ss.sendall(f"GET {path} HTTP/1.1\r\nHost: 127.0.0.1:{PORT}\r\nConnection: close\r\n\r\n".encode("ascii"))
            chunks = []
            while True:
                try:
                    c = ss.recv(4096)
                    if not c:
                        break
                    chunks.append(c)
                except ssl.SSLEOFError:
                    break
            data = b"".join(chunks).decode("utf-8", errors="replace")
            hdr, _, body = data.partition("\r\n\r\n")
            st = int(hdr.splitlines()[0].split()[1])
            return st, ver, cipher, body

# Wait for server ready
ready = False
for _ in range(50):
    try:
        st, ver, cipher, body = tls_get("/")
        if st == 200:
            ready = True
            break
    except Exception:
        try:
            os.kill(PID, 0)
        except OSError:
            print("FAIL: xbeam TLS 1.3 server exited prematurely! Log:")
            print(open(LOG_FILE).read())
            sys.exit(1)
        time.sleep(0.1)

assert ready, f"TLS 1.3 server did not start on port {PORT}:\n{open(LOG_FILE).read()}"
assert ver == "TLSv1.3", f"Expected TLSv1.3, got {ver}"
assert cipher[0] == "TLS_AES_128_GCM_SHA256", f"Unexpected cipher: {cipher}"
d = json.loads(body)
assert d.get("tls") == "1.3" and d.get("vm") == "xbeam" and d.get("kex") == "x25519" and d.get("sig") == "ed25519", f"Bad payload: {d}"
print(f"PASS [OpenSSL 3 {ver} / {cipher[0]}] GET / -> {d}")

# 10 concurrent TLS 1.3 HTTPS handshakes
def worker(i):
    s, v, c, b = tls_get("/api/tls")
    assert s == 200 and v == "TLSv1.3" and '"tls":"1.3"' in b, f"worker {i} failed: {s} {v} {b!r}"
    return s

with concurrent.futures.ThreadPoolExecutor(max_workers=5) as ex:
    results = list(ex.map(worker, range(10)))
assert len(results) == 10
print("PASS [TLS 1.3 Concurrency] 10/10 parallel RFC 8446 X25519+Ed25519+AES-128-GCM handshakes succeeded!")
PY

echo "=== RFC 8446 TLS 1.3 HTTPS Server on xbeam Test Summary: ALL PASSED ==="
