#!/bin/bash

set -euo pipefail

ROOT="$(cd "$(/usr/bin/dirname "$0")/.." && pwd -P)"
TMP="$(/usr/bin/mktemp -d /tmp/codex-skin-hot-reapply-tests.XXXXXX)"

cleanup() {
  local pid_file=""
  local pid=""
  for pid_file in "$TMP"/*/watcher.pid; do
    [ -f "$pid_file" ] || continue
    pid="$(/bin/cat "$pid_file" 2>/dev/null || true)"
    case "$pid" in ''|*[!0-9]*) continue ;; esac
    /bin/kill -TERM "$pid" 2>/dev/null || true
  done
  /bin/rm -rf "$TMP"
}
trap cleanup EXIT HUP INT TERM

FAKE_NODE="$TMP/fake-node.sh"
/usr/bin/printf '%s\n' \
  '#!/bin/bash' \
  'set -eu' \
  'mode="${2:-}"' \
  '/usr/bin/printf "%s\n" "$mode" >> "$HOT_LOG"' \
  '[ ! -e "$HOT_STATE_PATH" ] || exit 91' \
  'case "$mode" in' \
  '  --once) [ "$HOT_ONCE_RESULT" = "pass" ] ;;' \
  '  --verify) [ "$HOT_VERIFY_RESULT" = "pass" ] ;;' \
  '  *) exit 92 ;;' \
  'esac' > "$FAKE_NODE"
/bin/chmod 700 "$FAKE_NODE"

run_case() {
  local name="$1"
  local endpoint_result="$2"
  local once_result="$3"
  local verify_result="$4"
  local state_result="$5"
  local expected_result="$6"
  local case_root="$TMP/$name"
  /bin/mkdir -p "$case_root/home"

  HOME="$case_root/home" \
    HOT_ROOT="$ROOT" \
    HOT_FAKE_NODE="$FAKE_NODE" \
    HOT_ENDPOINT_RESULT="$endpoint_result" \
    HOT_ONCE_RESULT="$once_result" \
    HOT_VERIFY_RESULT="$verify_result" \
    HOT_STATE_RESULT="$state_result" \
    HOT_EXPECTED_RESULT="$expected_result" \
    HOT_LOG="$case_root/events.log" \
    HOT_PID_FILE="$case_root/watcher.pid" \
    /bin/bash -c '
      set -euo pipefail
      . "$HOT_ROOT/scripts/common-macos.sh"
      NODE="$HOT_FAKE_NODE"
      INJECTOR="$HOT_ROOT/scripts/injector.mjs"
      export NODE INJECTOR HOT_LOG HOT_PID_FILE HOT_ONCE_RESULT HOT_VERIFY_RESULT

      ensure_node_runtime() { return 0; }
      verified_cdp_endpoint() { [ "$HOT_ENDPOINT_RESULT" = "pass" ]; }
      stop_recorded_injector() { /usr/bin/printf "stop\n" >> "$HOT_LOG"; }
      launch_injector_daemon() {
        /usr/bin/nohup /bin/sleep 60 >/dev/null 2>&1 &
        local watcher_pid="$!"
        /usr/bin/printf "%s\n" "$watcher_pid" > "$HOT_PID_FILE"
        /usr/bin/printf "%s\n" "$watcher_pid"
      }
      process_started_at() { /usr/bin/printf "verified-start\n"; }
      codex_main_pids() { /usr/bin/printf "4242\n"; }
      write_state() {
        /usr/bin/printf "state\n" >> "$HOT_LOG"
        [ "$HOT_STATE_RESULT" = "pass" ] || return 1
        /usr/bin/printf "active\n" > "$STATE_PATH"
      }

      ensure_state_root
      /usr/bin/printf "stale\n" > "$STATE_PATH"
      export HOT_STATE_PATH="$STATE_PATH"

      set +e
      hot_reapply_theme 9341 100
      result="$?"
      set -e
      [ "$result" -eq "$HOT_EXPECTED_RESULT" ] || {
        /usr/bin/printf "Unexpected hot-reapply result for %s: %s\n" "$HOT_ENDPOINT_RESULT/$HOT_ONCE_RESULT/$HOT_VERIFY_RESULT" "$result" >&2
        exit 1
      }

      if [ "$result" -eq 0 ]; then
        [ "$(/bin/cat "$STATE_PATH")" = "active" ]
        watcher_pid="$(/bin/cat "$HOT_PID_FILE")"
        /bin/kill -0 "$watcher_pid" 2>/dev/null
        /bin/kill -TERM "$watcher_pid" 2>/dev/null || true
      else
        [ ! -e "$STATE_PATH" ]
        if [ -f "$HOT_PID_FILE" ]; then
          watcher_pid="$(/bin/cat "$HOT_PID_FILE")"
          if /bin/kill -0 "$watcher_pid" 2>/dev/null; then
            /usr/bin/printf "Failed hot reapply left its new watcher alive: %s\n" "$watcher_pid" >&2
            exit 1
          fi
        fi
      fi
    '
}

run_case endpoint-failure fail pass pass pass 1
run_case once-failure pass fail pass pass 1
run_case verify-failure pass pass fail pass 1
run_case state-failure pass pass pass fail 1
run_case verified-success pass pass pass pass 0

[ "$(/usr/bin/sed -n '1p' "$TMP/endpoint-failure/events.log")" = "stop" ]
[ "$(/usr/bin/wc -l < "$TMP/endpoint-failure/events.log" | /usr/bin/awk '{$1=$1; print}')" = "1" ]
[ "$(/usr/bin/sed -n '1p' "$TMP/once-failure/events.log")" = "stop" ]
[ "$(/usr/bin/sed -n '2p' "$TMP/once-failure/events.log")" = "--once" ]
[ "$(/usr/bin/wc -l < "$TMP/once-failure/events.log" | /usr/bin/awk '{$1=$1; print}')" = "2" ]
[ "$(/usr/bin/sed -n '1p' "$TMP/verify-failure/events.log")" = "stop" ]
[ "$(/usr/bin/sed -n '2p' "$TMP/verify-failure/events.log")" = "--once" ]
[ "$(/usr/bin/sed -n '3p' "$TMP/verify-failure/events.log")" = "--verify" ]
[ "$(/usr/bin/wc -l < "$TMP/verify-failure/events.log" | /usr/bin/awk '{$1=$1; print}')" = "3" ]
[ "$(/usr/bin/sed -n '1p' "$TMP/state-failure/events.log")" = "stop" ]
[ "$(/usr/bin/sed -n '2p' "$TMP/state-failure/events.log")" = "--once" ]
[ "$(/usr/bin/sed -n '3p' "$TMP/state-failure/events.log")" = "--verify" ]
[ "$(/usr/bin/sed -n '4p' "$TMP/state-failure/events.log")" = "state" ]
[ "$(/usr/bin/wc -l < "$TMP/state-failure/events.log" | /usr/bin/awk '{$1=$1; print}')" = "4" ]
[ "$(/usr/bin/sed -n '1p' "$TMP/verified-success/events.log")" = "stop" ]
[ "$(/usr/bin/sed -n '2p' "$TMP/verified-success/events.log")" = "--once" ]
[ "$(/usr/bin/sed -n '3p' "$TMP/verified-success/events.log")" = "--verify" ]
[ "$(/usr/bin/sed -n '4p' "$TMP/verified-success/events.log")" = "state" ]
[ "$(/usr/bin/wc -l < "$TMP/verified-success/events.log" | /usr/bin/awk '{$1=$1; print}')" = "4" ]

printf 'Hot reapply safety tests passed.\n'
