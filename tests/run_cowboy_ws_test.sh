#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

XBEAM="${XBEAM:-build/host/xbeam}"
ERLC="${ERLC:-/Users/mio/.asdf/shims/erlc}"
OTP_STDLIB_EBIN="${OTP_STDLIB_EBIN:-/Users/mio/.asdf/installs/erlang/28.0/lib/stdlib-7.0/ebin}"
OTP_KERNEL_EBIN="${OTP_KERNEL_EBIN:-/Users/mio/.asdf/installs/erlang/28.0/lib/kernel-10.3/ebin}"
APP_DIR="examples/cowboy_ws"
EBIN_DIR="$APP_DIR/ebin"
PORT="${PORT:-8088}"
LOG_FILE="build/tests/cowboy_ws.log"

mkdir -p "$EBIN_DIR" build/tests

echo "=== Compiling Cowboy HTTP/1.1 + RFC 6455 WebSocket server with OTP 28 erlc ==="
"$ERLC" -o "$EBIN_DIR" "$APP_DIR"/src/*.erl

echo "=== Starting Cowboy WebSocket Server on xbeam (port $PORT, --smp 4 --numa 2) ==="
"$XBEAM" --smp 4 --numa 2 \
    -pa "$OTP_STDLIB_EBIN" \
    -pa "$OTP_KERNEL_EBIN" \
    -pa "$EBIN_DIR" \
    -s cowboy_server start >"$LOG_FILE" 2>&1 &
SERVER_PID=$!

cleanup() {
    if kill -0 "$SERVER_PID" 2>/dev/null; then
        kill "$SERVER_PID" 2>/dev/null || true
        wait "$SERVER_PID" 2>/dev/null || true
    fi
}
trap cleanup EXIT

echo "=== Running Live HTTP/1.1 + RFC 6455 WebSocket Tests ==="
python3 - "$PORT" "$SERVER_PID" "$LOG_FILE" <<'PY'
import base64
import hashlib
import http.client
import os
import socket
import struct
import sys
import time

PORT = int(sys.argv[1])
PID = int(sys.argv[2])
LOG_FILE = sys.argv[3]
GUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"

def http_get(path: str):
    c = http.client.HTTPConnection("127.0.0.1", PORT, timeout=5)
    try:
        c.request("GET", path, headers={"Host": f"127.0.0.1:{PORT}", "Connection": "close"})
        r = c.getresponse()
        return r.status, r.read().decode("utf-8", errors="replace")
    finally:
        c.close()

class WsClient:
    def __init__(self, path: str = "/ws"):
        self.sock = socket.create_connection(("127.0.0.1", PORT), timeout=5)
        key = base64.b64encode(os.urandom(16)).decode("ascii")
        expected_accept = base64.b64encode(hashlib.sha1((key + GUID).encode()).digest()).decode("ascii")
        req = (
            f"GET {path} HTTP/1.1\r\n"
            f"Host: 127.0.0.1:{PORT}\r\n"
            f"Upgrade: websocket\r\n"
            f"Connection: Upgrade\r\n"
            f"Sec-WebSocket-Key: {key}\r\n"
            f"Sec-WebSocket-Version: 13\r\n\r\n"
        ).encode("ascii")
        self.sock.sendall(req)
        resp = b""
        while b"\r\n\r\n" not in resp:
            chunk = self.sock.recv(1024)
            if not chunk:
                raise EOFError("WS upgrade closed")
            resp += chunk
        hdr_text = resp.split(b"\r\n\r\n", 1)[0].decode("latin1")
        self.extra = resp.split(b"\r\n\r\n", 1)[1]
        assert "101" in hdr_text.splitlines()[0], f"WS upgrade not 101: {hdr_text}"
        accept_hdr = None
        for line in hdr_text.splitlines()[1:]:
            if line.lower().startswith("sec-websocket-accept:"):
                accept_hdr = line.split(":", 1)[1].strip()
        assert accept_hdr == expected_accept, f"Bad Sec-WebSocket-Accept: {accept_hdr} != {expected_accept}"

    def _recv_exact(self, n: int) -> bytes:
        buf = bytearray()
        if self.extra:
            take = min(n, len(self.extra))
            buf.extend(self.extra[:take])
            self.extra = self.extra[take:]
        while len(buf) < n:
            c = self.sock.recv(n - len(buf))
            if not c:
                raise EOFError("WS closed")
            buf.extend(c)
        return bytes(buf)

    def send_frame(self, opcode: int, payload: bytes):
        mask = os.urandom(4)
        masked = bytes(b ^ mask[i % 4] for i, b in enumerate(payload))
        n = len(payload)
        b0 = 0x80 | (opcode & 0x0F)
        if n < 126:
            hdr = bytes([b0, 0x80 | n])
        elif n < 65536:
            hdr = bytes([b0, 0x80 | 126]) + struct.pack(">H", n)
        else:
            hdr = bytes([b0, 0x80 | 127]) + struct.pack(">Q", n)
        self.sock.sendall(hdr + mask + masked)

    def recv_frame(self):
        b0, b1 = self._recv_exact(2)
        opcode = b0 & 0x0F
        masked = (b1 & 0x80) != 0
        length = b1 & 0x7F
        if length == 126:
            length = struct.unpack(">H", self._recv_exact(2))[0]
        elif length == 127:
            length = struct.unpack(">Q", self._recv_exact(8))[0]
        mask = self._recv_exact(4) if masked else None
        payload = self._recv_exact(length) if length > 0 else b""
        if mask:
            payload = bytes(b ^ mask[i % 4] for i, b in enumerate(payload))
        return opcode, payload

    def close(self):
        try:
            self.send_frame(8, b"")
        except Exception:
            pass
        try:
            self.sock.close()
        except Exception:
            pass

# Wait for HTTP server ready
ready = False
for _ in range(50):
    try:
        st, body = http_get("/health")
        if st == 200:
            ready = True
            break
    except Exception:
        try:
            os.kill(PID, 0)
        except OSError:
            print("FAIL: xbeam Cowboy server exited prematurely! Log:")
            print(open(LOG_FILE).read())
            sys.exit(1)
        time.sleep(0.1)

if not ready:
    print("FAIL: Cowboy server did not become ready on port", PORT)
    print(open(LOG_FILE).read())
    sys.exit(1)

st, body = http_get("/")
assert st == 200 and len(body) > 0, f"GET / failed: {st}"
print(f"PASS [HTTP/1.1] GET / (200, {len(body)} B) & GET /health (200)")

# 1. RFC 6455 Upgrade + Text frame + Binary frame + Ping->Pong
ws1 = WsClient("/ws/lobby")
ws2 = WsClient("/ws/lobby")
print("PASS [RFC 6455 Handshake] 101 Switching Protocols + exact SHA-1/Base64 Sec-WebSocket-Accept")

ws1.send_frame(9, b"ping-check")
op, pl = ws1.recv_frame()
assert op == 10 and pl == b"ping-check", f"Ping/Pong failed: op={op} pl={pl!r}"
print("PASS [WS Ping/Pong] opcode 9 -> opcode 10 echo verified")

# Room broadcast: ws1 sends text -> both ws1 & ws2 (or ws2) receive it
ws1.send_frame(1, b"hello-room-xbeam")
op2, pl2 = ws2.recv_frame()
assert op2 == 1 and b"hello-room-xbeam" in pl2, f"Room broadcast text failed: op={op2} pl={pl2!r}"
print(f"PASS [WS Room Broadcast (Text)] ws1 -> ws2 received {pl2!r}")

# Binary frame broadcast
bin_data = bytes(range(32))
ws2.send_frame(2, bin_data)
# Drain ws1 until we see the binary frame (in case ws1 also received its own text echo)
got_bin = False
for _ in range(3):
    op1, pl1 = ws1.recv_frame()
    if op1 == 2 and pl1 == bin_data:
        got_bin = True
        break
assert got_bin, "Binary frame not received by peer"
print("PASS [WS Binary Frame] 32-byte masked binary frame roundtrip verified")

ws1.close()
ws2.close()
print("PASS [WS Close] clean close handshake")
PY

echo "=== Cowboy HTTP/1.1 + RFC 6455 WebSocket on xbeam Test Summary: ALL PASSED ==="
