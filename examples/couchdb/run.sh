#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"

ERLC="${ERLC:-/Users/mio/.asdf/shims/erlc}"
XBEAM="${XBEAM:-$ROOT_DIR/build/host/xbeam}"
OTP_STDLIB_EBIN="${OTP_STDLIB_EBIN:-/Users/mio/.asdf/installs/erlang/28.0/lib/stdlib-7.0/ebin}"
OTP_KERNEL_EBIN="${OTP_KERNEL_EBIN:-/Users/mio/.asdf/installs/erlang/28.0/lib/kernel-10.3/ebin}"
EBIN_DIR="$SCRIPT_DIR/ebin"
DATA_DIR="${COUCH_DATA_DIR:-/tmp/xbeam_couchdb}"
PORT="${COUCH_PORT:-5984}"

mkdir -p "$EBIN_DIR" "$DATA_DIR"

echo "==> Compiling CouchDB with $ERLC (data_dir=$DATA_DIR, port=$PORT)..."
"$ERLC" -Wall \
  "-DCOUCH_DEFAULT_DATA_DIR=\"$DATA_DIR\"" \
  "-DCOUCH_DEFAULT_PORT=$PORT" \
  -o "$EBIN_DIR" "$SCRIPT_DIR"/src/*.erl

echo "==> Starting CouchDB natively on xbeam (http://127.0.0.1:$PORT)..."
exec "$XBEAM" --smp 4 --numa 2 \
  -pa "$OTP_STDLIB_EBIN" \
  -pa "$OTP_KERNEL_EBIN" \
  -pa "$EBIN_DIR" \
  -s couch_http start
