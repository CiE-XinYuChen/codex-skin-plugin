#!/bin/bash

# Reapply the active theme only when the existing loopback CDP listener is
# verified as the official ChatGPT process. Never starts or restarts the app.

set -euo pipefail
. "$(cd "$(dirname "$0")" && pwd -P)/common-macos.sh"

PORT="${1:-}"
case "$PORT" in
  ''|*[!0-9]*) fail "Usage: hot-apply-codex-skin-plugin-macos.sh <verified-cdp-port>" ;;
esac
[ "$PORT" -ge 1024 ] && [ "$PORT" -le 65535 ] || fail "Port must be between 1024 and 65535."

discover_codex_app
require_macos_runtime
begin_theme_mutation_scope 30
cleanup_hot_apply_scope() {
  end_theme_mutation_scope
}
trap cleanup_hot_apply_scope EXIT
trap 'exit 130' HUP INT TERM
# Hot apply may run inside a verified parent theme transaction. It only reads
# the committed theme and must never initialize one.
require_active_theme
verified_cdp_endpoint "$PORT" \
  || fail "The saved endpoint is not a verified loopback ChatGPT CDP listener."

if hot_reapply_theme "$PORT" 8000; then
  end_theme_mutation_scope
  trap - EXIT HUP INT TERM
  printf '{"ok":true,"live":true,"port":%s}\n' "$PORT"
  exit 0
fi

fail "The verified loopback theme session could not be hot-applied."
