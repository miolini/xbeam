#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

XBEAM="${XBEAM:-build/host/xbeam}"
ELIXIRC="${ELIXIRC:-/Users/mio/.asdf/shims/elixirc}"
OTP_STDLIB_EBIN="${OTP_STDLIB_EBIN:-/Users/mio/.asdf/installs/erlang/28.0/lib/stdlib-7.0/ebin}"
OTP_KERNEL_EBIN="${OTP_KERNEL_EBIN:-/Users/mio/.asdf/installs/erlang/28.0/lib/kernel-10.3/ebin}"
APP_DIR="${APP_DIR:-examples/phoenix_hello}"
EBIN_DIR="${EBIN_DIR:-$APP_DIR/ebin}"
PORT="${PORT:-4000}"
LOG_FILE="build/tests/phoenix_hello.log"

mkdir -p build/tests

if [ ! -d "$EBIN_DIR" ] || [ -z "$(ls -A "$EBIN_DIR"/*.beam 2>/dev/null || true)" ]; then
    echo "=== Compiling Elixir/Phoenix app with elixirc ==="
    mkdir -p "$EBIN_DIR"
    "$ELIXIRC" -o "$EBIN_DIR" \
        "$APP_DIR"/lib/plug/*.ex \
        "$APP_DIR"/lib/phoenix/*.ex \
        "$APP_DIR"/lib/hello_web/stats_server.ex \
        "$APP_DIR"/lib/hello_web/supervisor.ex \
        "$APP_DIR"/lib/hello_web/controllers/*.ex \
        "$APP_DIR"/lib/hello_web/router.ex \
        "$APP_DIR"/lib/hello_web/endpoint.ex
fi

echo "=== Starting OTP-Supervised Phoenix Hello App on xbeam (port $PORT, --smp 4 --numa 2) ==="
"$XBEAM" --smp 4 --numa 2 \
    -pa "$OTP_STDLIB_EBIN" \
    -pa "$OTP_KERNEL_EBIN" \
    -pa "$EBIN_DIR" \
    -s Elixir.HelloWeb.Endpoint start >"$LOG_FILE" 2>&1 &
SERVER_PID=$!

cleanup() {
    if kill -0 "$SERVER_PID" 2>/dev/null; then
        kill "$SERVER_PID" 2>/dev/null || true
        wait "$SERVER_PID" 2>/dev/null || true
    fi
}
trap cleanup EXIT

echo "=== Running Live HTTP Integration & Concurrency Tests ==="
python3 - "$PORT" "$SERVER_PID" "$LOG_FILE" <<'PY'
import concurrent.futures
import http.client
import json
import os
import sys
import time

port = int(sys.argv[1])
pid = int(sys.argv[2])
log_file = sys.argv[3]

def fetch(path):
    conn = http.client.HTTPConnection("127.0.0.1", port, timeout=5)
    try:
        conn.request("GET", path, headers={"Host": f"127.0.0.1:{port}", "Connection": "close"})
        resp = conn.getresponse()
        body = resp.read().decode("utf-8", errors="replace")
        ct = resp.getheader("Content-Type", "")
        return resp.status, ct, body
    finally:
        conn.close()

# Wait for server to bind and accept connections
ready = False
for _ in range(50):
    try:
        status, _, _ = fetch("/health")
        if status == 200:
            ready = True
            break
    except Exception:
        try:
            os.kill(pid, 0)
        except OSError:
            print("FAIL: xbeam server exited prematurely! Log:")
            print(open(log_file).read())
            sys.exit(1)
        time.sleep(0.1)

if not ready:
    print("FAIL: xbeam Phoenix server did not become ready on port", port)
    print(open(log_file).read())
    sys.exit(1)

# 1. GET /
st, ct, body = fetch("/")
assert st == 200, f"GET /: expected 200, got {st}"
assert "text/html" in ct.lower(), f"GET /: expected text/html, got {ct}"
assert "phoenix" in body.lower() and "xbeam" in body.lower(), f"GET /: unexpected body: {body!r}"
print(f"PASS [GET /] {st} ({ct}) -> {len(body)} bytes")

# 2. GET /hello/world
st, ct, body = fetch("/hello/world")
assert st == 200, f"GET /hello/world: expected 200, got {st}"
assert "text/html" in ct.lower(), f"GET /hello/world: expected text/html, got {ct}"
assert "world" in body.lower() and "xbeam" in body.lower(), f"GET /hello/world: unexpected body: {body!r}"
print(f"PASS [GET /hello/world] {st} ({ct}) -> {body.strip()!r}")

# 3. GET /api/status (verify OTP gen_server + ETS request counter)
st, ct, body = fetch("/api/status")
assert st == 200, f"GET /api/status: expected 200, got {st}"
assert "application/json" in ct.lower(), f"GET /api/status: expected application/json, got {ct}"
data = json.loads(body)
assert data.get("status") == "ok", f"GET /api/status: bad status: {data}"
assert data.get("vm") == "xbeam", f"GET /api/status: bad vm: {data}"
assert data.get("framework") == "phoenix", f"GET /api/status: bad framework: {data}"
assert data.get("otp") is True, f"GET /api/status: expected otp=true: {data}"
req_count_1 = data.get("requests", 0)
assert isinstance(req_count_1, int) and req_count_1 >= 3, f"GET /api/status: bad requests count: {data}"
print(f"PASS [GET /api/status] {st} ({ct}) -> {data}")

# 4. GET /health
st, ct, body = fetch("/health")
assert st == 200, f"GET /health: expected 200, got {st}"
assert "text/plain" in ct.lower(), f"GET /health: expected text/plain, got {ct}"
assert body.strip() == "ok", f"GET /health: expected 'ok', got {body!r}"
print(f"PASS [GET /health] {st} ({ct}) -> {body.strip()!r}")

# 5. GET /nonexistent -> 404
st, ct, body = fetch("/nonexistent")
assert st == 404, f"GET /nonexistent: expected 404, got {st}"
print(f"PASS [GET /nonexistent] {st} -> {body.strip()!r}")

# 6. Concurrent burst (20 parallel requests across SMP/NUMA schedulers)
def hit_concurrent(i):
    s, _, b = fetch(f"/hello/user{i}")
    assert s == 200 and f"user{i}" in b, f"Concurrent req {i} failed: {s} {b!r}"
    return s

with concurrent.futures.ThreadPoolExecutor(max_workers=10) as ex:
    results = list(ex.map(hit_concurrent, range(20)))
assert len(results) == 20 and all(r == 200 for r in results)

# 7. Verify ETS + GenServer request counter incremented across all concurrent requests
st, _, body = fetch("/api/status")
assert st == 200
data2 = json.loads(body)
req_count_2 = data2.get("requests", 0)
assert req_count_2 >= req_count_1 + 22, f"Expected requests >= {req_count_1 + 22}, got {req_count_2}"
print(f"PASS [Concurrency + OTP ETS/GenServer] 20/20 parallel HTTP requests succeeded (requests: {req_count_1} -> {req_count_2})")
PY

echo "=== Phoenix Hello Web App Test Summary: ALL PASSED ==="
