#!/bin/bash

set -euo pipefail
. "$(cd "$(/usr/bin/dirname "$0")" && pwd -P)/common-macos.sh"

PORT=9341
PORT_EXPLICIT="false"
RESTORE_BASE_THEME="false"
RESTART_CHATGPT="false"
UNINSTALL="false"
while [ "$#" -gt 0 ]; do
  case "$1" in
    --port) PORT="${2:-}"; PORT_EXPLICIT="true"; shift 2 ;;
    --restore-base-theme) RESTORE_BASE_THEME="true"; shift ;;
    --restart-chatgpt) RESTART_CHATGPT="true"; shift ;;
    --uninstall) UNINSTALL="true"; shift ;;
    *) fail "Unknown restore argument: $1" ;;
  esac
done

discover_codex_app
require_macos_runtime
ensure_state_root
acquire_theme_mutation_lock 30
trap release_theme_mutation_lock EXIT HUP INT TERM
if [ "$PORT_EXPLICIT" = "false" ] && [ -f "$STATE_PATH" ]; then
  PORT="$(state_cdp_port)" || fail "The saved CDP port is invalid; state was preserved."
fi
validate_cdp_port "$PORT" || fail "Port must be a canonical decimal value between 1024 and 65535."

CODEX_RUNNING="false"
codex_is_running && CODEX_RUNNING="true"
DEBUG_READY="false"
verified_cdp_endpoint "$PORT" && DEBUG_READY="true"
require_full_restore_restart_authorization "$CODEX_RUNNING" "$DEBUG_READY" "$RESTART_CHATGPT"

[ -f "$STATE_PATH" ] && stop_recorded_injector
# Always remove the themed Codex launchd babysitter so quitting Codex stays quit.
release_codex_launchd_job || true

if [ "$DEBUG_READY" = "true" ]; then
  "$NODE" "$INJECTOR" --remove --port "$PORT" --theme-dir "$THEME_DIR" --timeout-ms 8000 >/dev/null \
    || fail "The live skin could not be removed and verified; restore stopped safely."
fi

if [ "$RESTORE_BASE_THEME" = "true" ]; then
  "$NODE" "$SCRIPT_DIR/theme-config.mjs" restore "$CONFIG_PATH" "$THEME_BACKUP_PATH"
fi

if [ "$RESTART_CHATGPT" = "true" ]; then
  [ "$CODEX_RUNNING" = "true" ] && stop_codex true
  launch_codex_normally
fi

/bin/rm -f "$STATE_PATH"
if [ "$UNINSTALL" = "true" ]; then
  /bin/rm -f "$HOME/Desktop/Codex Skin Plugin.command"
  /bin/rm -f "$HOME/Desktop/Codex Skin Plugin - Customize.command"
  /bin/rm -f "$HOME/Desktop/Codex Skin Plugin - Verify.command"
  /bin/rm -f "$HOME/Desktop/Codex Skin Plugin - Restore.command"
  /bin/rm -f "$HOME/Desktop/Codex Skin Plugin - AI Designer.command"
fi

release_theme_mutation_lock
trap - EXIT HUP INT TERM
printf 'Codex Skin Plugin was removed and the requested macOS restore actions completed successfully.\n'
