#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"

ELIXIRC="${ELIXIRC:-/Users/mio/.asdf/shims/elixirc}"
XBEAM="${XBEAM:-$ROOT_DIR/build/host/xbeam}"
EBIN_DIR="$SCRIPT_DIR/ebin"

mkdir -p "$EBIN_DIR"

echo "==> Compiling Elixir/Phoenix Hello app with $ELIXIRC..."
"$ELIXIRC" -o "$EBIN_DIR" \
  "$SCRIPT_DIR/lib/plug/conn.ex" \
  "$SCRIPT_DIR/lib/phoenix/controller.ex" \
  "$SCRIPT_DIR/lib/phoenix/router.ex" \
  "$SCRIPT_DIR/lib/phoenix/endpoint.ex" \
  "$SCRIPT_DIR/lib/hello_web/controllers/page_controller.ex" \
  "$SCRIPT_DIR/lib/hello_web/router.ex" \
  "$SCRIPT_DIR/lib/hello_web/endpoint.ex"

echo "==> Starting HelloWeb.Endpoint natively on xbeam (zero erl at runtime)..."
exec "$XBEAM" --smp 4 --numa 2 -pa "$EBIN_DIR" -s Elixir.HelloWeb.Endpoint start
