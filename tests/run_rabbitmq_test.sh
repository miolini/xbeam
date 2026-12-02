#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

XBEAM="${XBEAM:-build/host/xbeam}"
ERLC="${ERLC:-/Users/mio/.asdf/shims/erlc}"
OTP_STDLIB_EBIN="${OTP_STDLIB_EBIN:-/Users/mio/.asdf/installs/erlang/28.0/lib/stdlib-7.0/ebin}"
OTP_KERNEL_EBIN="${OTP_KERNEL_EBIN:-/Users/mio/.asdf/installs/erlang/28.0/lib/kernel-10.3/ebin}"
APP_DIR="${APP_DIR:-examples/rabbitmq}"
EBIN_DIR="${EBIN_DIR:-$APP_DIR/ebin}"
AMQP_PORT="${AMQP_PORT:-5672}"
HTTP_PORT="${HTTP_PORT:-15672}"
LOG_FILE="build/tests/rabbitmq.log"

mkdir -p build/tests "$EBIN_DIR"

echo "=== Compiling RabbitMQ broker with OTP 28 erlc ==="
"$ERLC" -o "$EBIN_DIR" "$APP_DIR"/src/*.erl

echo "=== Starting RabbitMQ on xbeam (AMQP :$AMQP_PORT, HTTP :$HTTP_PORT, --smp 4 --numa 2) ==="
"$XBEAM" --smp 4 --numa 2 \
    -pa "$OTP_STDLIB_EBIN" \
    -pa "$OTP_KERNEL_EBIN" \
    -pa "$EBIN_DIR" \
    -s rabbit_server start >"$LOG_FILE" 2>&1 &
SERVER_PID=$!

cleanup() {
    if kill -0 "$SERVER_PID" 2>/dev/null; then
        kill "$SERVER_PID" 2>/dev/null || true
        wait "$SERVER_PID" 2>/dev/null || true
    fi
}
trap cleanup EXIT

echo "=== Running Live AMQP 0-9-1 Binary Wire + Management HTTP Tests ==="
python3 - "$AMQP_PORT" "$HTTP_PORT" "$SERVER_PID" "$LOG_FILE" <<'PY'
import concurrent.futures
import http.client
import json
import os
import socket
import struct
import sys
import time

AMQP_PORT = int(sys.argv[1])
HTTP_PORT = int(sys.argv[2])
SERVER_PID = int(sys.argv[3])
LOG_FILE = sys.argv[4]

def shortstr(s: str) -> bytes:
    b = s.encode("utf-8")
    return bytes([len(b)]) + b

def longstr(s: str) -> bytes:
    b = s.encode("utf-8")
    return struct.pack(">I", len(b)) + b

def read_shortstr(buf: bytes, off: int):
    n = buf[off]
    return buf[off + 1 : off + 1 + n].decode("utf-8", errors="replace"), off + 1 + n

class AmqpClient:
    def __init__(self, host="127.0.0.1", port=AMQP_PORT):
        self.sock = socket.create_connection((host, port), timeout=5)

    def close_sock(self):
        try:
            self.sock.close()
        except Exception:
            pass

    def _recv_exact(self, n: int) -> bytes:
        chunks = []
        rem = n
        while rem > 0:
            c = self.sock.recv(rem)
            if not c:
                raise EOFError("AMQP socket closed")
            chunks.append(c)
            rem -= len(c)
        return b"".join(chunks)

    def send_frame(self, ftype: int, channel: int, payload: bytes):
        self.sock.sendall(struct.pack(">BHI", ftype, channel, len(payload)) + payload + b"\xce")

    def recv_frame(self):
        hdr = self._recv_exact(7)
        ftype, chan, size = struct.unpack(">BHI", hdr)
        payload = self._recv_exact(size) if size > 0 else b""
        end = self._recv_exact(1)
        assert end == b"\xce", f"Bad AMQP frame end: {end!r}"
        return ftype, chan, payload

    def send_method(self, chan: int, cid: int, mid: int, args: bytes = b""):
        self.send_frame(1, chan, struct.pack(">HH", cid, mid) + args)

    def recv_method(self):
        ftype, chan, payload = self.recv_frame()
        assert ftype == 1, f"Expected method frame (1), got {ftype}"
        cid, mid = struct.unpack(">HH", payload[:4])
        return chan, cid, mid, payload[4:]

    def recv_content(self):
        ftype, chan, payload = self.recv_frame()
        assert ftype == 2, f"Expected content-header (2), got {ftype}"
        _cid, _weight, body_size = struct.unpack(">HHQ", payload[:12])
        body = b""
        while len(body) < body_size:
            ft, _ch, chunk = self.recv_frame()
            assert ft == 3, f"Expected content-body (3), got {ft}"
            body += chunk
        return body

    def handshake(self):
        self.sock.sendall(b"AMQP\x00\x00\x09\x01")
        ch, cid, mid, _ = self.recv_method()
        assert (ch, cid, mid) == (0, 10, 10), f"Expected Connection.Start, got {(ch,cid,mid)}"
        self.send_method(0, 10, 11, struct.pack(">I", 0) + shortstr("PLAIN") + longstr("\x00guest\x00guest") + shortstr("en_US"))
        ch, cid, mid, _ = self.recv_method()
        assert (ch, cid, mid) == (0, 10, 30), f"Expected Connection.Tune, got {(ch,cid,mid)}"
        self.send_method(0, 10, 31, struct.pack(">HIH", 2047, 131072, 0))
        self.send_method(0, 10, 40, shortstr("/") + shortstr("") + b"\x00")
        ch, cid, mid, _ = self.recv_method()
        assert (ch, cid, mid) == (0, 10, 41), f"Expected Connection.Open-Ok, got {(ch,cid,mid)}"

    def open_channel(self, chan: int = 1):
        self.send_method(chan, 20, 10, shortstr(""))
        ch, cid, mid, _ = self.recv_method()
        assert (ch, cid, mid) == (chan, 20, 11), f"Expected Channel.Open-Ok, got {(ch,cid,mid)}"

    def exchange_declare(self, chan: int, name: str, ex_type: str):
        self.send_method(chan, 40, 10, struct.pack(">H", 0) + shortstr(name) + shortstr(ex_type) + b"\x00" + struct.pack(">I", 0))
        ch, cid, mid, _ = self.recv_method()
        assert (ch, cid, mid) == (chan, 40, 11), f"Expected Exchange.Declare-Ok, got {(ch,cid,mid)}"

    def queue_declare(self, chan: int, name: str):
        self.send_method(chan, 50, 10, struct.pack(">H", 0) + shortstr(name) + b"\x00" + struct.pack(">I", 0))
        ch, cid, mid, _ = self.recv_method()
        assert (ch, cid, mid) == (chan, 50, 11), f"Expected Queue.Declare-Ok, got {(ch,cid,mid)}"

    def queue_bind(self, chan: int, queue: str, exchange: str, rkey: str):
        self.send_method(chan, 50, 20, struct.pack(">H", 0) + shortstr(queue) + shortstr(exchange) + shortstr(rkey) + b"\x00" + struct.pack(">I", 0))
        ch, cid, mid, _ = self.recv_method()
        assert (ch, cid, mid) == (chan, 50, 21), f"Expected Queue.Bind-Ok, got {(ch,cid,mid)}"

    def basic_publish(self, chan: int, exchange: str, rkey: str, body: bytes):
        self.send_method(chan, 60, 40, struct.pack(">H", 0) + shortstr(exchange) + shortstr(rkey) + b"\x00")
        self.send_frame(2, chan, struct.pack(">HHQH", 60, 0, len(body), 0))
        if len(body) > 0:
            self.send_frame(3, chan, body)

    def basic_get(self, chan: int, queue: str, no_ack: bool = False):
        self.send_method(chan, 60, 70, struct.pack(">H", 0) + shortstr(queue) + bytes([1 if no_ack else 0]))
        ch, cid, mid, args = self.recv_method()
        if (cid, mid) == (60, 72):
            return None
        assert (cid, mid) == (60, 71), f"Expected Basic.Get-Ok/Empty, got {(cid,mid)}"
        dtag = struct.unpack(">Q", args[:8])[0]
        body = self.recv_content()
        return dtag, body

    def basic_consume(self, chan: int, queue: str, tag: str = "ctag1"):
        self.send_method(chan, 60, 20, struct.pack(">H", 0) + shortstr(queue) + shortstr(tag) + b"\x00" + struct.pack(">I", 0))
        ch, cid, mid, _ = self.recv_method()
        assert (ch, cid, mid) == (chan, 60, 21), f"Expected Basic.Consume-Ok, got {(ch,cid,mid)}"

    def recv_deliver(self):
        ch, cid, mid, args = self.recv_method()
        assert (cid, mid) == (60, 60), f"Expected Basic.Deliver (60,60), got {(cid,mid)}"
        ctag, off = read_shortstr(args, 0)
        dtag = struct.unpack(">Q", args[off : off + 8])[0]
        redelivered = args[off + 8]
        body = self.recv_content()
        return dtag, redelivered, body

    def basic_ack(self, chan: int, dtag: int):
        self.send_method(chan, 60, 80, struct.pack(">QB", dtag, 0))

    def basic_nack(self, chan: int, dtag: int, requeue: bool = True):
        bits = 2 if requeue else 0
        self.send_method(chan, 60, 120, struct.pack(">QB", dtag, bits))

    def close(self):
        self.send_method(0, 10, 50, struct.pack(">H", 200) + shortstr("Bye") + struct.pack(">HH", 0, 0))
        ch, cid, mid, _ = self.recv_method()
        assert (ch, cid, mid) == (0, 10, 51), f"Expected Connection.Close-Ok, got {(ch,cid,mid)}"
        self.close_sock()

def http_req(method: str, path: str, body=None, headers=None):
    conn = http.client.HTTPConnection("127.0.0.1", HTTP_PORT, timeout=5)
    try:
        hdrs = {"Host": f"127.0.0.1:{HTTP_PORT}", "Connection": "close"}
        if headers:
            hdrs.update(headers)
        data = body.encode("utf-8") if isinstance(body, str) else body
        if data is not None:
            hdrs["Content-Length"] = str(len(data))
        conn.request(method, path, body=data, headers=hdrs)
        resp = conn.getresponse()
        return resp.status, resp.read().decode("utf-8", errors="replace")
    finally:
        conn.close()

# Wait for broker startup
ready = False
for _ in range(50):
    try:
        st, body = http_req("GET", "/api/overview")
        if st == 200:
            ready = True
            break
    except Exception:
        try:
            os.kill(SERVER_PID, 0)
        except OSError:
            print("FAIL: xbeam RabbitMQ exited prematurely! Log:")
            print(open(LOG_FILE).read())
            sys.exit(1)
        time.sleep(0.1)

if not ready:
    print("FAIL: RabbitMQ did not become ready")
    print(open(LOG_FILE).read())
    sys.exit(1)

# 1. AMQP 0-9-1 handshake + direct exchange + Basic.Get + Basic.Ack
c = AmqpClient()
c.handshake()
c.open_channel(1)
print("PASS [AMQP 0-9-1 Handshake] Connection.Start/Tune/Open + Channel.Open")

c.queue_declare(1, "q_direct")
c.queue_bind(1, "q_direct", "amq.direct", "jobs")
c.basic_publish(1, "amq.direct", "jobs", b"hello-direct")
res = c.basic_get(1, "q_direct", no_ack=False)
assert res is not None and res[1] == b"hello-direct", f"direct get failed: {res}"
c.basic_ack(1, res[0])
assert c.basic_get(1, "q_direct") is None, "direct queue should be empty after get"
print("PASS [Direct Exchange] publish -> Basic.Get -> Basic.Ack")

# 2. Fanout exchange -> 2 bound queues
c.exchange_declare(1, "events", "fanout")
c.queue_declare(1, "q_fan1")
c.queue_declare(1, "q_fan2")
c.queue_bind(1, "q_fan1", "events", "")
c.queue_bind(1, "q_fan2", "events", "")
c.basic_publish(1, "events", "ignored", b"broadcast-msg")
r1 = c.basic_get(1, "q_fan1", no_ack=True)
r2 = c.basic_get(1, "q_fan2", no_ack=True)
assert r1 and r1[1] == b"broadcast-msg" and r2 and r2[1] == b"broadcast-msg", f"fanout failed: {r1} {r2}"
print("PASS [Fanout Exchange] 1 publish delivered to 2 bound queues")

# 3. Topic exchange wildcard routing (* and #)
c.exchange_declare(1, "logs", "topic")
c.queue_declare(1, "q_err")
c.queue_declare(1, "q_all")
c.queue_bind(1, "q_err", "logs", "logs.*.error")
c.queue_bind(1, "q_all", "logs", "logs.#")
c.basic_publish(1, "logs", "logs.auth.error", b"err1")
c.basic_publish(1, "logs", "logs.auth.info", b"info1")
c.basic_publish(1, "logs", "logs.a.b.c", b"deep1")
e1 = c.basic_get(1, "q_err", no_ack=True)
e2 = c.basic_get(1, "q_err", no_ack=True)
assert e1 and e1[1] == b"err1" and e2 is None, f"topic * filter failed: {e1} {e2}"
a1 = c.basic_get(1, "q_all", no_ack=True)
a2 = c.basic_get(1, "q_all", no_ack=True)
a3 = c.basic_get(1, "q_all", no_ack=True)
assert [a1[1], a2[1], a3[1]] == [b"err1", b"info1", b"deep1"], f"topic # failed: {a1} {a2} {a3}"
print("PASS [Topic Exchange] logs.*.error & logs.# wildcard routing verified")

# 4. Basic.Consume push delivery + Basic.Nack(requeue=True) redelivery + Basic.Ack
c.queue_declare(1, "q_push")
c.queue_bind(1, "q_push", "amq.direct", "push_key")
c.basic_consume(1, "q_push", "my_consumer")
c.basic_publish(1, "amq.direct", "push_key", b"push-payload")
dtag1, _red1, body1 = c.recv_deliver()
assert body1 == b"push-payload", f"consume deliver failed: {body1}"
c.basic_nack(1, dtag1, requeue=True)
dtag2, _red2, body2 = c.recv_deliver()
assert body2 == b"push-payload", f"nack requeue redelivery failed: {body2}"
c.basic_ack(1, dtag2)
c.close()
print("PASS [Basic.Consume + Nack Requeue + Ack] push delivery & redelivery verified")

# 5. Concurrency: 20 parallel AMQP publishers/consumers
def worker(i: int):
    qname = f"q_conc_{i}"
    rkey = f"conc_{i}"
    payload = f"amqp-msg-{i}".encode()
    cl = AmqpClient()
    cl.handshake()
    cl.open_channel(1)
    cl.queue_declare(1, qname)
    cl.queue_bind(1, qname, "amq.direct", rkey)
    cl.basic_publish(1, "amq.direct", rkey, payload)
    got = cl.basic_get(1, qname, no_ack=False)
    assert got is not None and got[1] == payload, f"conc worker {i} got {got}"
    cl.basic_ack(1, got[0])
    cl.close()
    return i

with concurrent.futures.ThreadPoolExecutor(max_workers=10) as ex:
    done = list(ex.map(worker, range(20)))
assert len(done) == 20
print("PASS [Concurrency] 20/20 parallel AMQP 0-9-1 publishers/consumers succeeded")

# 6. Management HTTP API on port 15672
st, body = http_req("GET", "/api/overview")
assert st == 200
ov = json.loads(body)
assert ov.get("vm") == "xbeam" and ov.get("protocol") == "AMQP 0-9-1", f"bad overview: {ov}"
assert ov.get("published", 0) >= 25 and ov.get("acked", 0) >= 22, f"bad overview counters: {ov}"
print(f"PASS [HTTP GET /api/overview] 200 -> {ov}")

st, body = http_req("GET", "/api/exchanges")
assert st == 200 and "amq.direct" in body and "amq.topic" in body
print("PASS [HTTP GET /api/exchanges] 200")

st, body = http_req("GET", "/api/queues")
assert st == 200 and "q_direct" in body
print("PASS [HTTP GET /api/queues] 200")

st, _ = http_req("POST", "/api/exchanges/amq.direct/publish", body="http-pub-msg", headers={"X-Routing-Key": "jobs"})
assert st == 200, f"HTTP publish failed: {st}"
st, body = http_req("POST", "/api/queues/q_direct/get")
assert st == 200 and body == "http-pub-msg", f"HTTP get failed: {st} {body!r}"
st, _ = http_req("POST", "/api/queues/q_direct/get")
assert st == 404, f"HTTP empty get should be 404, got {st}"
print("PASS [HTTP Publish + Get] POST /api/exchanges/amq.direct/publish -> POST /api/queues/q_direct/get")
PY

echo "=== RabbitMQ on xbeam Test Summary: ALL PASSED ==="
