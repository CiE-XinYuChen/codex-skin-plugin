#!/bin/bash

# CodexSkinPlugin verified one-shot restart handoff.
# This command is opened by the MCP tool only after the user separately
# authorizes closing and reopening ChatGPT. Running in Terminal keeps the
# restart outside the host process that is about to exit.

set -euo pipefail
umask 077

[ "$#" -eq 0 ] || {
  /usr/bin/printf 'Codex Skin Plugin restart handoff does not accept arguments.\n' >&2
  exit 64
}

ENGINE_ROOT="$(cd "$(/usr/bin/dirname "${BASH_SOURCE[0]}")" && pwd -P)"
VERIFIER="$ENGINE_ROOT/scripts/verify-release-manifest.sh"
MANIFEST="$ENGINE_ROOT/RELEASE_MANIFEST.sha256"
START_SCRIPT="$ENGINE_ROOT/scripts/start-codex-skin-plugin-macos.sh"

[ -x "$VERIFIER" ] && [ ! -L "$VERIFIER" ] \
  || { /usr/bin/printf 'Verified release checker is missing.\n' >&2; exit 70; }
[ -f "$MANIFEST" ] && [ ! -L "$MANIFEST" ] \
  || { /usr/bin/printf 'Engine release manifest is missing.\n' >&2; exit 70; }
[ -x "$START_SCRIPT" ] && [ ! -L "$START_SCRIPT" ] \
  || { /usr/bin/printf 'Verified theme launcher is missing.\n' >&2; exit 70; }

/usr/bin/printf '%s\n' \
  'Codex Skin Plugin received the approved restart handoff.' \
  'The current Codex task will close. Open a new task after ChatGPT returns.'

# Give the MCP response time to reach the UI before the official host exits.
# Repository tests may skip only this delay; they still exercise manifest
# verification and a fixed stub launcher rather than the real application.
if [ "${CODEX_SKIN_HANDOFF_TEST_MODE:-0}" != "1" ]; then
  /bin/sleep 3
fi

"$VERIFIER" "$ENGINE_ROOT" "$MANIFEST" >/dev/null
exec "$START_SCRIPT" --restart-existing
