#!/bin/bash

set -euo pipefail
. "$(cd "$(/usr/bin/dirname "$0")" && pwd -P)/common-macos.sh"

record_start_error() {
  local code="$1"
  local line="$2"
  ensure_state_root
  printf '%s exit=%s line=%s\n' "$(/bin/date -u '+%Y-%m-%dT%H:%M:%SZ')" "$code" "$line" >> "$START_ERROR_LOG"
  printf 'Codex Skin Plugin: start failed at line %s (exit %s). See %s\n' "$line" "$code" "$START_ERROR_LOG" >&2
}
trap 'code=$?; record_start_error "$code" "$LINENO"' ERR

PORT=9341
PORT_EXPLICIT="false"
RESTART_EXISTING="false"
PROMPT_RESTART="false"
FOREGROUND_INJECTOR="false"
VERIFY_OUTPUT=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    --port) PORT="${2:-}"; PORT_EXPLICIT="true"; shift 2 ;;
    --restart-existing) RESTART_EXISTING="true"; shift ;;
    --prompt-restart) PROMPT_RESTART="true"; shift ;;
    --foreground-injector) FOREGROUND_INJECTOR="true"; shift ;;
    *) fail "Unknown start argument: $1" ;;
  esac
done
validate_cdp_port "$PORT" || fail "Port must be a canonical decimal value between 1024 and 65535."

discover_codex_app
require_macos_runtime
ensure_state_root
begin_theme_mutation_scope 30
cleanup_start_theme_scope() {
  if [ -n "$VERIFY_OUTPUT" ]; then
    /bin/rm -f "$VERIFY_OUTPUT"
    VERIFY_OUTPUT=""
  fi
  end_theme_mutation_scope
}
trap cleanup_start_theme_scope EXIT
trap 'exit 130' HUP INT TERM
ensure_active_theme_locked

if [ "$PORT_EXPLICIT" = "false" ] && [ -f "$STATE_PATH" ]; then
  PORT="$(state_cdp_port)" || fail "The saved CDP port is invalid; state was preserved."
fi

DEBUG_READY="false"
if verified_cdp_endpoint "$PORT"; then DEBUG_READY="true"; fi

if codex_is_running && [ "$DEBUG_READY" = "false" ]; then
  if [ "$PROMPT_RESTART" = "true" ] && [ "$RESTART_EXISTING" = "false" ]; then
    /usr/bin/osascript -e 'display dialog "ChatGPT 需要重启一次才能启用 Codex Skin Plugin。" buttons {"取消", "重启并应用"} default button "重启并应用" with title "Codex Skin Plugin"' >/dev/null \
      || fail "Theme launch was cancelled."
    RESTART_EXISTING="true"
  fi
  [ "$RESTART_EXISTING" = "true" ] || fail "ChatGPT is already running without the verified skin CDP endpoint. Close it first or pass --restart-existing."
  stop_codex true
fi

if [ "$DEBUG_READY" = "false" ]; then
  PORT="$(select_available_port "$PORT")"
  printf 'Launching ChatGPT with skin debug port %s…\n' "$PORT" >&2
  launch_codex_with_cdp "$PORT"
  if ! wait_for_cdp "$PORT"; then
    fail "ChatGPT.app did not expose a verified loopback CDP endpoint on port $PORT within 45 seconds. See $APP_LOG and $APP_ERROR_LOG"
  fi
fi

if [ -f "$STATE_PATH" ]; then
  stop_recorded_injector
  /bin/rm -f "$STATE_PATH"
fi

if [ "$FOREGROUND_INJECTOR" = "true" ]; then
  [ "$THEME_MUTATION_SCOPE_INHERITED" = "false" ] \
    || fail "Foreground injector mode cannot inherit a parent theme transaction."
  INJECTOR_STARTED_AT="$(process_started_at "$$")"
  [ -n "$INJECTOR_STARTED_AT" ] || fail "Could not record the foreground injector process start time."
  CODEX_PID="$(codex_main_pids | /usr/bin/head -n 1)"
  write_state "$PORT" "$$" "$INJECTOR_STARTED_AT" "$CODEX_PID"
  end_theme_mutation_scope
  trap - EXIT HUP INT TERM
  exec "$NODE" "$INJECTOR" --watch --port "$PORT" --theme-dir "$THEME_DIR"
fi

INJECTOR_PID="$(launch_injector_daemon "$PORT")"
/bin/sleep 0.8
/bin/kill -0 "$INJECTOR_PID" 2>/dev/null || fail "The injector exited during startup. See $INJECTOR_ERROR_LOG"
INJECTOR_STARTED_AT="$(process_started_at "$INJECTOR_PID")"
[ -n "$INJECTOR_STARTED_AT" ] || fail "Could not record the injector process start time."
CODEX_PID="$(codex_main_pids | /usr/bin/head -n 1)"
write_state "$PORT" "$INJECTOR_PID" "$INJECTOR_STARTED_AT" "$CODEX_PID"

# Soft verify: keep the injector even if secondary selectors differ by Codex version.
VERIFY_OUTPUT="$(create_private_state_temp_file start-verify)" \
  || fail "Could not create a private verification result file."
set +e
"$NODE" "$INJECTOR" --verify --port "$PORT" --theme-dir "$THEME_DIR" --timeout-ms 20000 >"$VERIFY_OUTPUT" 2>/dev/null
verify_code=$?
set -e
if [ "$verify_code" -ne 0 ]; then
  # One more force inject before giving up
  "$NODE" "$INJECTOR" --once --port "$PORT" --theme-dir "$THEME_DIR" --timeout-ms 15000 >/dev/null 2>&1 || true
  set +e
  "$NODE" "$INJECTOR" --verify --port "$PORT" --theme-dir "$THEME_DIR" --timeout-ms 12000 >"$VERIFY_OUTPUT" 2>/dev/null
  verify_code=$?
  set -e
fi
if [ "$verify_code" -ne 0 ]; then
  # If CSS markers are present, treat as soft success (do not kill injector).
  if /usr/bin/grep -q '"installed": true' "$VERIFY_OUTPUT" 2>/dev/null; then
    printf 'Codex Skin Plugin %s is active (soft verify) on port %s.\n' "$SKIN_VERSION" "$PORT"
    exit 0
  fi
  /bin/launchctl remove "$INJECTOR_JOB_LABEL" >/dev/null 2>&1 || /bin/kill -TERM "$INJECTOR_PID" 2>/dev/null || true
  /bin/rm -f "$STATE_PATH"
  fail "Injection verification failed. The injector was stopped; see $INJECTOR_ERROR_LOG"
fi

cleanup_start_theme_scope
trap - EXIT HUP INT TERM
printf 'Codex Skin Plugin %s is active on loopback port %s.\n' "$SKIN_VERSION" "$PORT"
