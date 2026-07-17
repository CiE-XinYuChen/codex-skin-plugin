#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(/usr/bin/dirname "${BASH_SOURCE[0]}")" && pwd -P)"
PLUGIN_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
PREPARER="$PLUGIN_ROOT/scripts/prepare-plugin-macos.sh"
LAUNCHER="$PLUGIN_ROOT/engine/scripts/start-ai-designer-macos.sh"

if [[ ! -f "$PREPARER" || -L "$PREPARER" ]]; then
  echo "Codex Skin Plugin preparation helper is missing or unsafe: $PREPARER" >&2
  exit 1
fi

prepare_status=0
/bin/bash "$PREPARER" --check >&2 || prepare_status=$?
if [[ "$prepare_status" -ne 0 ]]; then
  if [[ "$prepare_status" -eq 2 ]]; then
    echo "MCP startup is paused until you explicitly prepare this verified download:" >&2
    echo "  /bin/bash \"$PREPARER\" --prompt" >&2
  fi
  exit "$prepare_status"
fi

if [[ ! -x "$LAUNCHER" ]]; then
  echo "Codex Skin Plugin engine is missing or not executable: $LAUNCHER" >&2
  exit 1
fi

exec "$LAUNCHER" --stdio
