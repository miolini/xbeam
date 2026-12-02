#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

echo "=== Running Interactive Erlang Shell (REPL) + application Demo ==="
OUTPUT=$(bash examples/repl/run.sh 2>&1)
echo "$OUTPUT"

if echo "$OUTPUT" | grep -Eq '\{ok,repl_verified'; then
    echo "PASS [Erlang REPL + application] erl_scan/erl_parse/erl_eval session & application env verified!"
else
    echo "FAIL [Erlang REPL + application] expected {ok,repl_verified,...}"
    exit 1
fi
