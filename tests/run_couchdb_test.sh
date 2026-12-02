#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

XBEAM="${XBEAM:-build/host/xbeam}"
ERLC="${ERLC:-/Users/mio/.asdf/shims/erlc}"
OTP_STDLIB_EBIN="${OTP_STDLIB_EBIN:-/Users/mio/.asdf/installs/erlang/28.0/lib/stdlib-7.0/ebin}"
OTP_KERNEL_EBIN="${OTP_KERNEL_EBIN:-/Users/mio/.asdf/installs/erlang/28.0/lib/kernel-10.3/ebin}"
APP_DIR="examples/couchdb"
EBIN_DIR="$APP_DIR/ebin"
PORT="${PORT:-5984}"
DATA_DIR="/tmp/xbeam_couchdb"
LOG_FILE="build/tests/couchdb.log"

rm -rf "$DATA_DIR"
mkdir -p "$EBIN_DIR" build/tests "$DATA_DIR"
export COUCH_DATA_DIR="$DATA_DIR"

echo "=== Compiling CouchDB document DB with OTP 28 erlc ==="
"$ERLC" -o "$EBIN_DIR" "$APP_DIR"/src/*.erl

SERVER_PID=""
cleanup() {
    if [ -n "$SERVER_PID" ] && kill -0 "$SERVER_PID" 2>/dev/null; then
        kill "$SERVER_PID" 2>/dev/null || true
        wait "$SERVER_PID" 2>/dev/null || true
    fi
    rm -rf "$DATA_DIR"
}
trap cleanup EXIT

start_couch() {
    "$XBEAM" --smp 4 --numa 2 \
        -pa "$OTP_STDLIB_EBIN" \
        -pa "$OTP_KERNEL_EBIN" \
        -pa "$EBIN_DIR" \
        -s couch_http start >>"$LOG_FILE" 2>&1 &
    SERVER_PID=$!
}

stop_couch() {
    if [ -n "$SERVER_PID" ] && kill -0 "$SERVER_PID" 2>/dev/null; then
        kill "$SERVER_PID" 2>/dev/null || true
        wait "$SERVER_PID" 2>/dev/null || true
    fi
    SERVER_PID=""
}

: > "$LOG_FILE"
echo "=== [Phase 1] Starting CouchDB on xbeam (port $PORT, --smp 4 --numa 2) ==="
start_couch

python3 - "$PORT" "$SERVER_PID" "$LOG_FILE" <<'PY'
import http.client
import json
import os
import sys
import time

PORT = int(sys.argv[1])
PID = int(sys.argv[2])
LOG_FILE = sys.argv[3]

def req(method, path, body=None):
    c = http.client.HTTPConnection("127.0.0.1", PORT, timeout=5)
    try:
        hdrs = {"Host": f"127.0.0.1:{PORT}", "Connection": "close", "Content-Type": "application/json"}
        data = body.encode("utf-8") if isinstance(body, str) else body
        if data is not None:
            hdrs["Content-Length"] = str(len(data))
        c.request(method, path, body=data, headers=hdrs)
        r = c.getresponse()
        return r.status, r.read().decode("utf-8", errors="replace")
    finally:
        c.close()

ready = False
for _ in range(50):
    try:
        st, body = req("GET", "/")
        if st == 200:
            ready = True
            break
    except Exception:
        try:
            os.kill(PID, 0)
        except OSError:
            print("FAIL: xbeam CouchDB exited prematurely! Log:")
            print(open(LOG_FILE).read())
            sys.exit(1)
        time.sleep(0.1)

assert ready, f"CouchDB did not start: {open(LOG_FILE).read()}"
st, body = req("GET", "/")
wel = json.loads(body)
assert wel.get("couchdb") == "Welcome" and wel.get("vm") == "xbeam", f"Bad welcome: {wel}"
print(f"PASS [GET /] 200 -> {wel}")

st, body = req("PUT", "/mydb")
assert st in (201, 200), f"PUT /mydb failed: {st} {body}"
print("PASS [PUT /mydb] 201 Created")

# Create doc1
st, body = req("PUT", "/mydb/doc1", json.dumps({"name": "Alice", "score": 10}))
assert st == 201, f"PUT doc1 failed: {st} {body}"
d1 = json.loads(body)
rev1 = d1["rev"]
assert rev1.startswith("1-"), f"Bad rev1: {d1}"
print(f"PASS [PUT /mydb/doc1] 201 rev={rev1}")

# Stale/missing rev -> 409 Conflict
st, body = req("PUT", "/mydb/doc1", json.dumps({"name": "Alice", "score": 99}))
assert st == 409, f"Expected 409 Conflict on missing rev, got {st} {body}"
print("PASS [MVCC 409 Conflict] rejected update without current _rev")

# Valid rev update -> 201 rev 2-...
st, body = req("PUT", "/mydb/doc1", json.dumps({"_rev": rev1, "name": "Alice", "score": 25}))
assert st == 201, f"Update doc1 failed: {st} {body}"
rev2 = json.loads(body)["rev"]
assert rev2.startswith("2-"), f"Bad rev2: {rev2}"
print(f"PASS [MVCC Update] 201 rev={rev2}")

# Add doc2 and doc3 for _all_docs and MapReduce _view
st, body = req("PUT", "/mydb/doc2", json.dumps({"name": "Bob", "score": 15}))
assert st == 201
st, body = req("PUT", "/mydb/doc3", json.dumps({"name": "Temp", "score": 5}))
assert st == 201
rev3 = json.loads(body)["rev"]

# Delete doc3
st, body = req("DELETE", f"/mydb/doc3?rev={rev3}")
assert st == 200, f"DELETE doc3 failed: {st} {body}"
st, _ = req("GET", "/mydb/doc3")
assert st == 404, f"GET deleted doc3 expected 404, got {st}"
print("PASS [DELETE + 404] deleted doc3 with MVCC rev")

# _all_docs
st, body = req("GET", "/mydb/_all_docs")
assert st == 200
ad = json.loads(body)
assert ad.get("total_rows") == 2, f"Expected 2 live rows, got {ad}"
print(f"PASS [GET /mydb/_all_docs] total_rows={ad['total_rows']}")

# MapReduce _view
st, body = req("POST", "/mydb/_view", json.dumps({"field": "score", "reduce": "sum"}))
assert st == 200, f"POST _view failed: {st} {body}"
vr = json.loads(body)
print(f"PASS [POST /mydb/_view] MapReduce -> {vr}")
PY

echo "=== [Phase 2] Restarting xbeam CouchDB to verify On-Disk Append-Only Recovery ==="
stop_couch
sleep 0.2
start_couch

python3 - "$PORT" "$SERVER_PID" "$LOG_FILE" <<'PY'
import http.client
import json
import os
import sys
import time

PORT = int(sys.argv[1])
PID = int(sys.argv[2])
LOG_FILE = sys.argv[3]

def req(method, path):
    c = http.client.HTTPConnection("127.0.0.1", PORT, timeout=5)
    try:
        c.request(method, path, headers={"Host": f"127.0.0.1:{PORT}", "Connection": "close"})
        r = c.getresponse()
        return r.status, r.read().decode("utf-8", errors="replace")
    finally:
        c.close()

ready = False
for _ in range(50):
    try:
        st, _ = req("GET", "/")
        if st == 200:
            ready = True
            break
    except Exception:
        time.sleep(0.1)
assert ready, "CouchDB failed to restart"

st, body = req("GET", "/mydb/doc1")
assert st == 200, f"Recovered GET doc1 failed: {st} {body}"
doc1 = json.loads(body)
assert doc1.get("score") == 25 and doc1.get("_rev", "").startswith("2-"), f"Bad recovered doc1: {doc1}"
st, _ = req("GET", "/mydb/doc3")
assert st == 404, f"Deleted doc3 reappeared after restart: {st}"
print(f"PASS [Disk Persistence & Recovery] survived restart with doc1={doc1} and doc3 still deleted (404)")
PY

echo "=== CouchDB on xbeam Test Summary: ALL PASSED ==="
