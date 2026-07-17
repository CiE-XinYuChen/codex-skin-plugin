#!/bin/bash

# Fast status for SwiftBar. No codesign / CDP probes by default.

set +e
set -u
SCRIPT_DIR="$(cd "$(/usr/bin/dirname "$0")" && pwd -P)"
. "$SCRIPT_DIR/common-macos.sh"
set +e
set -u

SHORT="false"
JSON="false"
DEEP="false"
while [ "$#" -gt 0 ]; do
  case "$1" in
    --short) SHORT="true"; shift ;;
    --json) JSON="true"; shift ;;
    --deep) DEEP="true"; shift ;;
    *) printf 'Unknown status argument: %s\n' "$1" >&2; exit 1 ;;
  esac
done

PORT="9341"
SESSION="off"
INJECTOR_ALIVE="false"
CDP_OK="false"
THEME_NAME=""
CODEX_RUNNING="false"

read_json_field() {
  /usr/bin/plutil -extract "$2" raw -o - "$1" 2>/dev/null || true
}

sanitize_line_text() {
  printf '%s' "$1" \
    | LC_ALL=C /usr/bin/tr '\000-\037\177' ' ' \
    | /usr/bin/awk '{$1=$1; printf "%s", $0}'
}

json_string() {
  local value
  value="$(sanitize_line_text "$1")"
  value="${value//\\/\\\\}"
  value="${value//\"/\\\"}"
  printf '"%s"' "$value"
}

# Use the same executable-identity check as lifecycle commands. Recent macOS
# builds do not reliably expose the ChatGPT bundle process as an exact pgrep
# name, which previously made a running app appear offline in diagnostics.
for status_bundle in "${CODEX_APP_BUNDLE:-}" "/Applications/ChatGPT.app" "$HOME/Applications/ChatGPT.app"; do
  [ -n "$status_bundle" ] || continue
  status_info="$status_bundle/Contents/Info.plist"
  [ -f "$status_info" ] || continue
  [ "$(/usr/bin/plutil -extract CFBundleIdentifier raw -o - "$status_info" 2>/dev/null)" = "com.openai.codex" ] \
    || continue
  status_executable="$(/usr/bin/plutil -extract CFBundleExecutable raw -o - "$status_info" 2>/dev/null)"
  [ -n "$status_executable" ] || continue
  CODEX_EXE="$status_bundle/Contents/MacOS/$status_executable"
  break
done
if [ -n "${CODEX_EXE:-}" ] && codex_is_running; then
  CODEX_RUNNING="true"
fi

if [ -f "$STATE_PATH" ]; then
  saved_port="$(read_json_field "$STATE_PATH" port)"
  validate_cdp_port "$saved_port" && PORT="$saved_port"
  SESSION="$(read_json_field "$STATE_PATH" session)"
  pid="$(read_json_field "$STATE_PATH" injectorPid)"
  case "$pid" in ''|*[!0-9]*) pid="" ;; esac
  if [ -n "${pid:-}" ] && [ "$pid" != "0" ] && /bin/kill -0 "$pid" 2>/dev/null; then
    INJECTOR_ALIVE="true"
    SESSION="active"
  elif [ "${SESSION:-}" = "paused" ]; then
    SESSION="paused"
  elif [ -n "${pid:-}" ] && [ "$pid" != "0" ]; then
    SESSION="stale"
  elif [ -z "${SESSION:-}" ]; then
    SESSION="unknown"
  fi
fi
case "$SESSION" in active|paused|off|stale|unknown) ;; *) SESSION="unknown" ;; esac

if [ -f "$THEME_DIR/theme.json" ]; then
  THEME_NAME="$(read_json_field "$THEME_DIR/theme.json" name)"
  [ -n "$THEME_NAME" ] || THEME_NAME="$(read_json_field "$THEME_DIR/theme.json" id)"
  THEME_NAME="$(sanitize_line_text "$THEME_NAME")"
fi

if [ "$DEEP" = "true" ]; then
  if /usr/bin/curl --noproxy '*' --silent --fail --max-time 1 "http://127.0.0.1:${PORT}/json/version" >/dev/null 2>&1; then
    CDP_OK="true"
  fi
fi

label="Skin"
case "$SESSION" in
  active) label="Skin ON" ;;
  paused) label="Skin 暂停" ;;
  stale|unknown) label="Skin ?" ;;
  *) label="Skin 关" ;;
esac

if [ "$SHORT" = "true" ]; then
  printf '%s\n' "$label"
  exit 0
fi

if [ "$JSON" = "true" ]; then
  printf '{"session":'
  json_string "$SESSION"
  printf ',"port":%s,"injectorAlive":%s,"cdpOk":%s,"codexRunning":%s,"themeName":' \
    "$PORT" "$INJECTOR_ALIVE" "$CDP_OK" "$CODEX_RUNNING"
  json_string "$THEME_NAME"
  printf '}\n'
  exit 0
fi

printf 'session=%s\n' "$SESSION"
printf 'port=%s\n' "$PORT"
printf 'injector=%s\n' "$INJECTOR_ALIVE"
printf 'cdp=%s\n' "$CDP_OK"
printf 'codex=%s\n' "$CODEX_RUNNING"
printf 'theme=%s\n' "${THEME_NAME:-}"
