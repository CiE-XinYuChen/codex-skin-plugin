#!/bin/bash

# Menu-bar apply with visible progress notifications.

set +e
export PATH="/usr/bin:/bin:/usr/sbin:/sbin:/usr/local/bin:${PATH:-}"

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd -P)"

# shellcheck source=/dev/null
. "$SCRIPT_DIR/common-macos.sh" || {
  printf 'Codex Skin Plugin: unable to load engine scripts.\n' >&2
  exit 1
}
ensure_state_root || exit 1
LOG_OUT="${STATE_ROOT}/menubar-apply.log"
printf '==== %s apply start ====\n' "$(/bin/date -u '+%Y-%m-%dT%H:%M:%SZ')" >>"$LOG_OUT" 2>/dev/null

progress() {
  local message="$*"
  printf '[progress] %s\n' "$message" >>"$LOG_OUT" 2>/dev/null
  (
    /usr/bin/osascript - "$message" <<'APPLESCRIPT'
on run argv
  display notification (item 1 of argv) with title "Codex Skin Plugin"
end run
APPLESCRIPT
  ) >/dev/null 2>&1 &
}

alert() {
  /usr/bin/osascript - "$1" <<'APPLESCRIPT' >/dev/null 2>&1 || true
on run argv
  display alert "Codex Skin Plugin" message (item 1 of argv)
end run
APPLESCRIPT
}

confirm() {
  local message="$1"
  local ok_label="${2:-继续}"
  /usr/bin/osascript - "$message" "$ok_label" <<'APPLESCRIPT' >/dev/null 2>&1
on run argv
  set dialogMessage to item 1 of argv
  set okLabel to item 2 of argv
  display dialog dialogMessage buttons {"取消", okLabel} default button okLabel with title "Codex Skin Plugin"
end run
APPLESCRIPT
}

progress "已收到点击…"

PORT=9341
if [ -f "$STATE_PATH" ]; then
  PORT="$(state_cdp_port)" || fail "The saved CDP port is invalid."
fi

CHEAP_RUNNING="false"
/usr/bin/pgrep -x ChatGPT >/dev/null 2>&1 && CHEAP_RUNNING="true"

if [ "$CHEAP_RUNNING" = "false" ]; then
  if ! confirm "ChatGPT 未打开。
将启动并应用皮肤（约 10–30 秒，右上角会有进度通知）。" "启动并应用"; then
    progress "已取消"
    exit 0
  fi
else
  if ! confirm "应用当前皮肤？
右上角会显示进度通知。" "应用"; then
    progress "已取消"
    exit 0
  fi
fi

progress "检查 ChatGPT…"
if ! discover_codex_app >>"$LOG_OUT" 2>&1; then
  alert "未找到官方 ChatGPT.app。"
  exit 1
fi
if ! require_macos_runtime >>"$LOG_OUT" 2>&1; then
  alert "ChatGPT.app 运行时校验失败。"
  exit 1
fi

ensure_state_root
progress "启动/连接调试口（可能 10–30 秒）…"

"$SCRIPT_DIR/start-codex-skin-plugin-macos.sh" --port "$PORT" --prompt-restart >>"$LOG_OUT" 2>&1
code=$?

if [ "$code" -eq 0 ]; then
  progress "完成：皮肤已应用"
  exit 0
fi

detail="$(/usr/bin/tail -n 5 "$LOG_OUT" 2>/dev/null | /usr/bin/tr '\n' ' ' | /usr/bin/cut -c1-350)"
alert "应用失败（$code）。$detail"
progress "失败，见通知弹窗"
exit "$code"
