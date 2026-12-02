#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

XBEAM="${XBEAM:-build/host/xbeam}"
ERLC="${ERLC:-/Users/mio/.asdf/shims/erlc}"
OTP_STDLIB_EBIN="${OTP_STDLIB_EBIN:-/Users/mio/.asdf/installs/erlang/28.0/lib/stdlib-7.0/ebin}"
OTP_KERNEL_EBIN="${OTP_KERNEL_EBIN:-/Users/mio/.asdf/installs/erlang/28.0/lib/kernel-10.3/ebin}"
APP_DIR="examples/emqx_mqtt"
EBIN_DIR="$APP_DIR/ebin"
PORT="${PORT:-1883}"
LOG_FILE="build/tests/emqx_mqtt.log"

mkdir -p "$EBIN_DIR" build/tests

echo "=== Compiling EMQX MQTT 3.1.1 broker with OTP 28 erlc ==="
"$ERLC" -o "$EBIN_DIR" "$APP_DIR"/src/*.erl

echo "=== Starting EMQX MQTT 3.1.1 Broker on xbeam (port $PORT, --smp 4 --numa 2) ==="
"$XBEAM" --smp 4 --numa 2 \
    -pa "$OTP_STDLIB_EBIN" \
    -pa "$OTP_KERNEL_EBIN" \
    -pa "$EBIN_DIR" \
    -s emqx_broker start >"$LOG_FILE" 2>&1 &
SERVER_PID=$!

cleanup() {
    if kill -0 "$SERVER_PID" 2>/dev/null; then
        kill "$SERVER_PID" 2>/dev/null || true
        wait "$SERVER_PID" 2>/dev/null || true
    fi
}
trap cleanup EXIT

echo "=== Running Live MQTT 3.1.1 Binary Wire Protocol Tests ==="
python3 - "$PORT" "$SERVER_PID" "$LOG_FILE" <<'PY'
import concurrent.futures
import os
import socket
import struct
import sys
import time

PORT = int(sys.argv[1])
PID = int(sys.argv[2])
LOG_FILE = sys.argv[3]

def encode_rem_len(n: int) -> bytes:
    out = bytearray()
    while True:
        b = n % 128
        n //= 128
        if n > 0:
            b |= 0x80
        out.append(b)
        if n == 0:
            break
    return bytes(out)

def mstr(s: str) -> bytes:
    b = s.encode("utf-8")
    return struct.pack(">H", len(b)) + b

class MqttClient:
    def __init__(self, client_id: str):
        self.client_id = client_id
        self.sock = socket.create_connection(("127.0.0.1", PORT), timeout=5)

    def close(self):
        try:
            self.sock.sendall(b"\xe0\x00")  # DISCONNECT
        except Exception:
            pass
        try:
            self.sock.close()
        except Exception:
            pass

    def _recv_exact(self, n: int) -> bytes:
        buf = bytearray()
        while len(buf) < n:
            c = self.sock.recv(n - len(buf))
            if not c:
                raise EOFError("MQTT socket closed")
            buf.extend(c)
        return bytes(buf)

    def send_pkt(self, ptype: int, flags: int, body: bytes):
        hdr = bytes([(ptype << 4) | (flags & 0x0F)]) + encode_rem_len(len(body))
        self.sock.sendall(hdr + body)

    def recv_pkt(self):
        b0 = self._recv_exact(1)[0]
        ptype = b0 >> 4
        flags = b0 & 0x0F
        mult = 1
        rem = 0
        while True:
            eb = self._recv_exact(1)[0]
            rem += (eb & 0x7F) * mult
            if (eb & 0x80) == 0:
                break
            mult *= 128
        body = self._recv_exact(rem) if rem > 0 else b""
        return ptype, flags, body

    def connect(self):
        vh = mstr("MQTT") + bytes([4, 2]) + struct.pack(">H", 60)
        self.send_pkt(1, 0, vh + mstr(self.client_id))
        pt, _fl, body = self.recv_pkt()
        assert pt == 2 and len(body) >= 2 and body[1] == 0, f"CONNACK failed: {pt} {body!r}"

    def subscribe(self, pid: int, topic: str, qos: int = 0):
        self.send_pkt(8, 2, struct.pack(">H", pid) + mstr(topic) + bytes([qos]))
        pt, _fl, body = self.recv_pkt()
        assert pt == 9 and struct.unpack(">H", body[:2])[0] == pid, f"SUBACK failed: {pt} {body!r}"

    def unsubscribe(self, pid: int, topic: str):
        self.send_pkt(10, 2, struct.pack(">H", pid) + mstr(topic))
        pt, _fl, body = self.recv_pkt()
        assert pt == 11 and struct.unpack(">H", body[:2])[0] == pid, f"UNSUBACK failed: {pt} {body!r}"

    def publish(self, topic: str, payload: bytes, qos: int = 0, retain: bool = False, pid: int = 1):
        flags = ((qos & 3) << 1) | (1 if retain else 0)
        body = mstr(topic)
        if qos == 1:
            body += struct.pack(">H", pid)
        body += payload
        self.send_pkt(3, flags, body)
        if qos == 1:
            pt, _fl, rb = self.recv_pkt()
            assert pt == 4 and struct.unpack(">H", rb[:2])[0] == pid, f"PUBACK failed: {pt} {rb!r}"

    def recv_publish(self):
        pt, flags, body = self.recv_pkt()
        assert pt == 3, f"Expected PUBLISH (3), got {pt}"
        tlen = struct.unpack(">H", body[:2])[0]
        topic = body[2 : 2 + tlen].decode("utf-8")
        off = 2 + tlen
        qos = (flags >> 1) & 3
        if qos == 1:
            pid = struct.unpack(">H", body[off : off + 2])[0]
            off += 2
            self.send_pkt(4, 0, struct.pack(">H", pid))
        return topic, body[off:]

    def ping(self):
        self.send_pkt(12, 0, b"")
        pt, _, _ = self.recv_pkt()
        assert pt == 13, f"Expected PINGRESP (13), got {pt}"

# Wait for MQTT broker on port 1883
ready = False
for _ in range(50):
    try:
        c0 = MqttClient("probe")
        c0.connect()
        c0.ping()
        c0.close()
        ready = True
        break
    except Exception:
        try:
            os.kill(PID, 0)
        except OSError:
            print("FAIL: xbeam MQTT broker exited prematurely! Log:")
            print(open(LOG_FILE).read())
            sys.exit(1)
        time.sleep(0.1)

if not ready:
    print("FAIL: MQTT broker did not become ready on port", PORT)
    print(open(LOG_FILE).read())
    sys.exit(1)

print("PASS [MQTT 3.1.1 Handshake] CONNECT -> CONNACK + PINGREQ -> PINGRESP")

# 1. Wildcard subscriptions (+ and #), QoS 0 & QoS 1
sub_plus = MqttClient("sub_plus")
sub_plus.connect()
sub_plus.subscribe(1, "sensors/+/temp", qos=0)

sub_hash = MqttClient("sub_hash")
sub_hash.connect()
sub_hash.subscribe(2, "sensors/#", qos=1)

pub = MqttClient("pub_main")
pub.connect()
pub.publish("sensors/room1/temp", b"22.5C", qos=0)
pub.publish("sensors/room2/humidity", b"55%", qos=1, pid=42)

t1, p1 = sub_plus.recv_publish()
assert (t1, p1) == ("sensors/room1/temp", b"22.5C"), f"+ wildcard failed: {(t1, p1)}"
h1 = sub_hash.recv_publish()
h2 = sub_hash.recv_publish()
assert {h1, h2} == {("sensors/room1/temp", b"22.5C"), ("sensors/room2/humidity", b"55%")}, f"# wildcard failed: {h1} {h2}"
print("PASS [MQTT Wildcards + QoS 0/1] sensors/+/temp & sensors/# + PUBACK verified")

# 2. Retained message delivered to late subscriber
pub.publish("status/broker", b"online-xbeam", qos=0, retain=True)
time.sleep(0.05)
sub_late = MqttClient("sub_late")
sub_late.connect()
sub_late.subscribe(3, "status/broker", qos=0)
rt, rp = sub_late.recv_publish()
assert (rt, rp) == ("status/broker", b"online-xbeam"), f"retained failed: {(rt, rp)}"
sub_late.unsubscribe(4, "status/broker")
sub_late.close()
sub_plus.close()
sub_hash.close()
pub.close()
print("PASS [MQTT Retained + Unsubscribe] retained message delivered to late subscriber")

# 3. Concurrency: 15 parallel MQTT clients publishing/receiving on distinct topics
def conc_worker(i: int):
    topic = f"iot/dev_{i}/data"
    msg = f"reading-{i}".encode()
    s = MqttClient(f"cs_{i}")
    s.connect()
    s.subscribe(1, topic, qos=1)
    p = MqttClient(f"cp_{i}")
    p.connect()
    p.publish(topic, msg, qos=1, pid=i + 10)
    gt, gp = s.recv_publish()
    assert (gt, gp) == (topic, msg), f"conc {i} mismatch: {(gt, gp)}"
    p.close()
    s.close()
    return i

with concurrent.futures.ThreadPoolExecutor(max_workers=8) as ex:
    res = list(ex.map(conc_worker, range(15)))
assert len(res) == 15
print("PASS [Concurrency] 15/15 parallel MQTT QoS 1 pub/sub clients succeeded")
PY

echo "=== EMQX MQTT 3.1.1 Broker on xbeam Test Summary: ALL PASSED ==="
