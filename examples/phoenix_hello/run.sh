#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"

ELIXIRC="${ELIXIRC:-/Users/mio/.asdf/shims/elixirc}"
XBEAM="${XBEAM:-$ROOT_DIR/build/host/xbeam}"
OTP_STDLIB_EBIN="${OTP_STDLIB_EBIN:-/Users/mio/.asdf/installs/erlang/28.0/lib/stdlib-7.0/ebin}"
OTP_KERNEL_EBIN="${OTP_KERNEL_EBIN:-/Users/mio/.asdf/installs/erlang/28.0/lib/kernel-10.3/ebin}"
EBIN_DIR="$SCRIPT_DIR/ebin"

mkdir -p "$EBIN_DIR"

echo "==> Compiling Elixir/Phoenix + OTP Hello app with $ELIXIRC..."
"$ELIXIRC" -o "$EBIN_DIR" \
  "$SCRIPT_DIR/lib/plug/conn.ex" \
  "$SCRIPT_DIR/lib/phoenix/controller.ex" \
  "$SCRIPT_DIR/lib/phoenix/router.ex" \
  "$SCRIPT_DIR/lib/phoenix/endpoint.ex" \
  "$SCRIPT_DIR/lib/hello_web/stats_server.ex" \
  "$SCRIPT_DIR/lib/hello_web/supervisor.ex" \
  "$SCRIPT_DIR/lib/hello_web/controllers/page_controller.ex" \
  "$SCRIPT_DIR/lib/hello_web/router.ex" \
  "$SCRIPT_DIR/lib/hello_web/endpoint.ex"

echo "==> Starting OTP-supervised HelloWeb.Endpoint natively on xbeam (zero erl at runtime)..."
exec "$XBEAM" --smp 4 --numa 2 \
  -pa "$OTP_STDLIB_EBIN" \
  -pa "$OTP_KERNEL_EBIN" \
  -pa "$EBIN_DIR" \
  -s Elixir.HelloWeb.Endpoint start
