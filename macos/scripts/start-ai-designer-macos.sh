#!/bin/bash

set -euo pipefail
. "$(cd "$(/usr/bin/dirname "$0")" && pwd -P)/common-macos.sh"

INSTALL_DEPS="true"
TRANSPORT="guide"
while [ "$#" -gt 0 ]; do
  case "$1" in
    --no-install) INSTALL_DEPS="false"; shift ;;
    --stdio) TRANSPORT="stdio"; shift ;;
    --help|-h) TRANSPORT="guide"; shift ;;
    *) fail "Unknown AI Designer argument: $1" ;;
  esac
done

if [ "$TRANSPORT" = "guide" ]; then
  printf '%s\n' \
    'Codex Skin AI Designer does not expose a local HTTP endpoint.' \
    '• Codex: install the plugin; its MCP server starts automatically over stdio.' \
    '• ChatGPT: use OpenAI Secure MCP Tunnel with this launcher and --stdio.' \
    "See: $PROJECT_ROOT/ai-designer/README.md"
  exit 0
fi

if [ "${CODEX_SKIN_TEST_MODE:-0}" = "1" ]; then
  ensure_state_root
  ensure_generated_artwork_dirs
  ensure_node_runtime
else
  discover_codex_app
  require_macos_runtime
  ensure_state_root
  ensure_generated_artwork_dirs
fi

AI_DIR="$PROJECT_ROOT/ai-designer"
BUNDLE="$AI_DIR/dist/server.mjs"
SOURCE_SERVER="$AI_DIR/src/server.ts"
WIDGET="$AI_DIR/web/designer-widget.html"
[ -f "$WIDGET" ] && [ ! -L "$WIDGET" ] || fail "AI Designer widget is missing or unsafe: $WIDGET"

if [ -f "$BUNDLE" ] && [ ! -L "$BUNDLE" ]; then
  SERVER_ARGS=("$BUNDLE")
else
  [ ! -e "$BUNDLE" ] || fail "AI Designer bundle is unsafe: $BUNDLE"
  [ -f "$AI_DIR/package-lock.json" ] || fail "AI Designer package lock is missing: $AI_DIR/package-lock.json"
  [ -f "$SOURCE_SERVER" ] || fail "AI Designer server is missing: $SOURCE_SERVER"
  if [ ! -f "$AI_DIR/node_modules/tsx/dist/loader.mjs" ]; then
    [ "$INSTALL_DEPS" = "true" ] || fail "AI Designer release bundle is missing and development dependencies are not installed. Rebuild the package or run this launcher once without --no-install from a source checkout."
    NPM="$CODEX_BUNDLE/Contents/Resources/cua_node/bin/npm"
    [ -x "$NPM" ] || fail "The signed ChatGPT runtime does not include npm."
    printf 'Installing locked AI Designer development dependencies with ChatGPT.app signed Node.js…\n' >&2
    (
      cd "$AI_DIR"
      PATH="$(/usr/bin/dirname "$NODE"):/usr/bin:/bin" "$NPM" ci --ignore-scripts --no-audit --no-fund
    ) >&2
  fi
  SERVER_ARGS=(--import tsx "$SOURCE_SERVER")
fi

cd "$AI_DIR"
export CODEX_SKIN_ENGINE_ROOT="$PROJECT_ROOT" CODEX_SKIN_STATE_ROOT="$STATE_ROOT"
exec "$NODE" "${SERVER_ARGS[@]}" --stdio
