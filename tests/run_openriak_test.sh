#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

XBEAM="${XBEAM:-build/host/xbeam}"
ERLC="${ERLC:-/Users/mio/.asdf/shims/erlc}"
OTP_STDLIB_EBIN="${OTP_STDLIB_EBIN:-/Users/mio/.asdf/installs/erlang/28.0/lib/stdlib-7.0/ebin}"
OTP_KERNEL_EBIN="${OTP_KERNEL_EBIN:-/Users/mio/.asdf/installs/erlang/28.0/lib/kernel-10.3/ebin}"
APP_DIR="${APP_DIR:-examples/openriak}"
EBIN_DIR="${EBIN_DIR:-$APP_DIR/ebin}"
PORT="${PORT:-8098}"
LOG_FILE="build/tests/openriak.log"

mkdir -p build/tests "$EBIN_DIR"

echo "=== Compiling OpenRiak with OTP 28 erlc ==="
"$ERLC" -o "$EBIN_DIR" "$APP_DIR"/src/*.erl

echo "=== Starting OpenRiak on xbeam (port $PORT, --smp 4 --numa 2) ==="
"$XBEAM" --smp 4 --numa 2 \
    -pa "$OTP_STDLIB_EBIN" \
    -pa "$OTP_KERNEL_EBIN" \
    -pa "$EBIN_DIR" \
    -s openriak_http start >"$LOG_FILE" 2>&1 &
SERVER_PID=$!

cleanup() {
    if kill -0 "$SERVER_PID" 2>/dev/null; then
        kill "$SERVER_PID" 2>/dev/null || true
        wait "$SERVER_PID" 2>/dev/null || true
    fi
}
trap cleanup EXIT

echo "=== Running Live OpenRiak HTTP REST & Dynamo Quorum Tests ==="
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

def req(method, path, body=None, content_type=None):
    conn = http.client.HTTPConnection("127.0.0.1", port, timeout=5)
    try:
        headers = {"Host": f"127.0.0.1:{port}", "Connection": "close"}
        if content_type:
            headers["Content-Type"] = content_type
        if body is not None:
            data = body.encode("utf-8") if isinstance(body, str) else body
            headers["Content-Length"] = str(len(data))
        else:
            data = None
        conn.request(method, path, body=data, headers=headers)
        resp = conn.getresponse()
        resp_body = resp.read().decode("utf-8", errors="replace")
        hdrs = {k.lower(): v for k, v in resp.getheaders()}
        return resp.status, hdrs, resp_body
    finally:
        conn.close()

# Wait for OpenRiak to boot all 16 vnodes and bind port 8098
ready = False
for _ in range(50):
    try:
        st, _, body = req("GET", "/ping")
        if st == 200 and body.strip() == "OK":
            ready = True
            break
    except Exception:
        try:
            os.kill(pid, 0)
        except OSError:
            print("FAIL: xbeam OpenRiak exited prematurely! Log:")
            print(open(log_file).read())
            sys.exit(1)
        time.sleep(0.1)

if not ready:
    print("FAIL: OpenRiak did not become ready on port", port)
    print(open(log_file).read())
    sys.exit(1)

print("PASS [GET /ping] 200 OK")

# 1. GET /stats
st, hdrs, body = req("GET", "/stats")
assert st == 200, f"GET /stats: expected 200, got {st}"
stats = json.loads(body)
assert stats.get("vm") == "xbeam", f"bad vm: {stats}"
assert stats.get("ring_size") == 16, f"bad ring_size: {stats}"
assert stats.get("vnodes_alive") == 16, f"bad vnodes_alive: {stats}"
assert stats.get("n_val") == 3 and stats.get("r_val") == 2 and stats.get("w_val") == 2, f"bad N/R/W: {stats}"
print(f"PASS [GET /stats] 200 -> {stats}")

# 2. PUT /buckets/users/keys/alice
val1 = '{"name":"Alice"}'
st, hdrs, body = req("PUT", "/buckets/users/keys/alice", body=val1, content_type="application/json")
assert st == 204, f"PUT alice: expected 204, got {st} ({body!r})"
vc1 = hdrs.get("x-riak-vclock", "")
assert len(vc1) > 0, f"PUT alice: missing X-Riak-Vclock header: {hdrs}"
print(f"PASS [PUT /buckets/users/keys/alice] 204 (X-Riak-Vclock: {vc1})")

# 3. GET /buckets/users/keys/alice
st, hdrs, body = req("GET", "/buckets/users/keys/alice")
assert st == 200, f"GET alice: expected 200, got {st}"
assert body == val1, f"GET alice: expected {val1!r}, got {body!r}"
vc_get = hdrs.get("x-riak-vclock", "")
assert len(vc_get) > 0, f"GET alice: missing X-Riak-Vclock header: {hdrs}"
print(f"PASS [GET /buckets/users/keys/alice] 200 -> {body} (X-Riak-Vclock: {vc_get})")

# 4. Update PUT /buckets/users/keys/alice
val2 = '{"name":"Alice","v":2}'
st, hdrs, _ = req("PUT", "/buckets/users/keys/alice", body=val2, content_type="application/json")
assert st == 204, f"Update PUT alice: expected 204, got {st}"
st, _, body = req("GET", "/buckets/users/keys/alice")
assert st == 200 and body == val2, f"Updated GET alice: expected {val2!r}, got {st} {body!r}"
print(f"PASS [Update PUT + GET alice] 200 -> {body}")

# 5. GET /buckets/users/keys
st, _, body = req("GET", "/buckets/users/keys")
assert st == 200, f"list keys: expected 200, got {st}"
keys_data = json.loads(body)
assert "alice" in keys_data.get("keys", []), f"list keys missing alice: {keys_data}"
print(f"PASS [GET /buckets/users/keys] 200 -> {keys_data}")

# 6. DELETE /buckets/users/keys/alice -> 204, then GET -> 404
st, _, _ = req("DELETE", "/buckets/users/keys/alice")
assert st == 204, f"DELETE alice: expected 204, got {st}"
st, _, _ = req("GET", "/buckets/users/keys/alice")
assert st == 404, f"GET deleted alice: expected 404, got {st}"
print("PASS [DELETE /buckets/users/keys/alice] 204 -> subsequent GET 404")

# 7. Concurrency test: 20 parallel PUTs + 20 parallel GETs across item_1..item_20
def do_put(i):
    payload = json.dumps({"item": i, "val": f"value_{i}"})
    s, h, _ = req("PUT", f"/buckets/bench/keys/item_{i}", body=payload, content_type="application/json")
    assert s == 204 and h.get("x-riak-vclock"), f"parallel PUT item_{i} failed: {s}"
    return payload

def do_get(i):
    expected = json.dumps({"item": i, "val": f"value_{i}"})
    s, h, b = req("GET", f"/buckets/bench/keys/item_{i}")
    assert s == 200 and b == expected, f"parallel GET item_{i} failed: {s} {b!r} != {expected!r}"
    return s

with concurrent.futures.ThreadPoolExecutor(max_workers=10) as ex:
    list(ex.map(do_put, range(1, 21)))
with concurrent.futures.ThreadPoolExecutor(max_workers=10) as ex:
    list(ex.map(do_get, range(1, 21)))

st, _, body = req("GET", "/stats")
assert st == 200
stats2 = json.loads(body)
assert stats2.get("puts", 0) >= 22, f"expected puts >= 22, got {stats2}"
assert stats2.get("gets", 0) >= 22, f"expected gets >= 22, got {stats2}"
assert stats2.get("deletes", 0) >= 1, f"expected deletes >= 1, got {stats2}"
print(f"PASS [Concurrency] 20 parallel PUTs + 20 parallel GETs verified (puts={stats2['puts']}, gets={stats2['gets']}, deletes={stats2['deletes']}, vnodes_alive={stats2['vnodes_alive']})")
PY

echo "=== OpenRiak on xbeam Test Summary: ALL PASSED ==="
