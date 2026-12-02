#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

XBEAM="${XBEAM:-build/host/xbeam}"
ERLC="${ERLC:-/Users/mio/.asdf/shims/erlc}"
OTP_STDLIB_EBIN="${OTP_STDLIB_EBIN:-/Users/mio/.asdf/installs/erlang/28.0/lib/stdlib-7.0/ebin}"
OTP_KERNEL_EBIN="${OTP_KERNEL_EBIN:-/Users/mio/.asdf/installs/erlang/28.0/lib/kernel-10.3/ebin}"
APP_DIR="examples/ra_raft"
EBIN_DIR="$APP_DIR/ebin"

mkdir -p "$EBIN_DIR" build/tests

echo "=== Compiling Ra/Raft consensus engine with OTP 28 erlc ==="
"$ERLC" -o "$EBIN_DIR" "$APP_DIR"/src/*.erl

echo "=== Running 3-Node Raft Consensus + Leader Failover + WAL Recovery on xbeam ==="
OUTPUT=$("$XBEAM" --smp 4 --numa 2 \
    -pa "$OTP_STDLIB_EBIN" \
    -pa "$OTP_KERNEL_EBIN" \
    -pa "$EBIN_DIR" \
    -s ra_cluster demo 2>&1)

echo "$OUTPUT"

if echo "$OUTPUT" | grep -Eq '\{ok,raft_verified,.*,15\}'; then
    echo "PASS [Ra/Raft Consensus Engine] 3-node leader election, quorum replication, leader failover, and on-disk WAL recovery verified!"
else
    echo "FAIL [Ra/Raft Consensus Engine] expected {ok,raft_verified,...,15}"
    exit 1
fi
