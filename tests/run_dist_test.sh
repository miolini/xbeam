#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

echo "=== Running Multi-Node Distributed Erlang Test (2 live xbeam OS processes) ==="
OUTPUT=$(bash examples/dist_erlang/run.sh 2>&1)
echo "$OUTPUT"

if echo "$OUTPUT" | grep -Fq "{ok,dist_verified,pong,15,remote_spawn_ok}"; then
    echo "PASS [Distributed Erlang] 2-node cluster, cookie auth, remote send, RPC, and remote spawn verified!"
else
    echo "FAIL [Distributed Erlang] expected {ok,dist_verified,pong,15,remote_spawn_ok}"
    exit 1
fi
