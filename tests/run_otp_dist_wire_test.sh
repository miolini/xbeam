#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

echo "=== Running Wire-Compatible OTP Distribution v6 Test (xbeam <-> stock OTP 28 erl) ==="
OUTPUT=$(bash examples/otp_dist_wire/run.sh 2>&1)
echo "$OUTPUT"

if echo "$OUTPUT" | grep -Fq "{ok,otp_wire_verified,stock_otp,60}"; then
    echo "PASS [OTP Distribution Wire v6] xbeam <-> stock OTP 28 erl EPMD + MD5 challenge + rex RPC verified!"
else
    echo "FAIL [OTP Distribution Wire v6] expected {ok,otp_wire_verified,stock_otp,60}"
    exit 1
fi
