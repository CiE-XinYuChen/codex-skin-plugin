#!/bin/bash

# SwiftBar plugin — dynamic theme list from themes/ + images/ drop folder.

# <swiftbar.hideAbout>true</swiftbar.hideAbout>
# <swiftbar.hideRunInTerminal>true</swiftbar.hideRunInTerminal>
# <swiftbar.hideLastUpdated>true</swiftbar.hideLastUpdated>
# <swiftbar.hideDisablePlugin>true</swiftbar.hideDisablePlugin>
# <swiftbar.hideSwiftBar>false</swiftbar.hideSwiftBar>

set +e

safe_display_text() {
  local value="$1"
  value="${value//|/ }"
  value="${value//\"/ }"
  value="${value//\'/ }"
  value="${value//\\/ }"
  printf '%s' "$value" \
    | LC_ALL=C /usr/bin/tr '\000-\037\177' ' ' \
    | /usr/bin/awk '{$1=$1; printf "%s", $0}'
}

metadata_path_is_safe() {
  case "$1" in
    *[[:cntrl:]]*|*'|'*|*'"'*|*"'"*|*\\*) return 1 ;;
  esac
  return 0
}

library_token() {
  printf '%s' "$1" \
    | /usr/bin/base64 \
    | /usr/bin/tr -d '\n=' \
    | /usr/bin/tr '+/' '-_'
}

ENGINE="${CODEX_SKIN_PLUGIN_ENGINE:-$HOME/.codex/codex-skin-plugin}"
if [ ! -d "$ENGINE/scripts" ]; then
  HERE="$(cd "$(dirname "$0")" && pwd -P)"
  [ -d "$HERE/../scripts" ] && ENGINE="$(cd "$HERE/.." && pwd -P)"
fi

SCRIPTS="$ENGINE/scripts"
APPLY="$SCRIPTS/apply-from-menubar-macos.sh"
START="$SCRIPTS/start-codex-skin-plugin-macos.sh"
PAUSE="$SCRIPTS/pause-codex-skin-plugin-macos.sh"
CUSTOMIZE="$SCRIPTS/customize-theme-macos.sh"
RESTORE="$SCRIPTS/restore-codex-skin-plugin-macos.sh"
STATUS="$SCRIPTS/status-codex-skin-plugin-macos.sh"
SWITCH="$SCRIPTS/switch-theme-macos.sh"
LOAD_IMG="$SCRIPTS/load-image-theme-macos.sh"
[ -x "$APPLY" ] || APPLY="$START"

for metadata_path in "$APPLY" "$START" "$PAUSE" "$CUSTOMIZE" "$RESTORE" "$STATUS" "$SWITCH" "$LOAD_IMG"; do
  if ! metadata_path_is_safe "$metadata_path"; then
    echo "Skin ?"
    echo "---"
    echo "Unsafe engine path"
    exit 0
  fi
done

STATE_ROOT="$HOME/Library/Application Support/CodexSkinPlugin"
THEMES_ROOT="$STATE_ROOT/themes"
IMAGES_DIR="$STATE_ROOT/images"
if [ -L "$STATE_ROOT" ] || { [ -e "$STATE_ROOT" ] && [ ! -d "$STATE_ROOT" ]; }; then
  echo "Skin ?"
  echo "---"
  echo "Unsafe state path"
  exit 0
fi
/bin/mkdir -m 700 -p "$STATE_ROOT" 2>/dev/null || true
for controlled_dir in "$THEMES_ROOT" "$IMAGES_DIR"; do
  if [ -L "$controlled_dir" ] || { [ -e "$controlled_dir" ] && [ ! -d "$controlled_dir" ]; }; then
    echo "Skin ?"
    echo "---"
    echo "Unsafe theme library path"
    exit 0
  fi
  /bin/mkdir -m 700 -p "$controlled_dir" 2>/dev/null || true
done

if [ ! -x "$START" ] && [ ! -x "$APPLY" ]; then
  echo "Skin ?"
  echo "---"
  echo "Engine missing"
  exit 0
fi

TITLE="Skin 关"
THEME_LINE=""
CODEX_LINE="false"
SESSION_LINE="off"

if [ -x "$STATUS" ]; then
  while IFS= read -r line; do
    case "$line" in
      session=*) SESSION_LINE="${line#session=}" ;;
      codex=*) CODEX_LINE="${line#codex=}" ;;
      theme=*) THEME_LINE="${line#theme=}" ;;
    esac
  done < <("$STATUS" 2>/dev/null)
  case "$SESSION_LINE" in
    active) TITLE="Skin ON" ;;
    paused) TITLE="Skin 暂停" ;;
    stale|unknown) TITLE="Skin ?" ;;
    *) TITLE="Skin 关" ;;
  esac
fi

echo "$TITLE"
echo "---"
if [ -n "$THEME_LINE" ]; then
  safe_current="$(safe_display_text "$THEME_LINE")"
  [ -n "$safe_current" ] || safe_current="(未命名)"
  echo "当前: $safe_current | color=#888888"
else
  echo "当前: (未设置) | color=#888888"
fi
if [ "$CODEX_LINE" = "true" ]; then
  echo "ChatGPT: 已打开 | color=#888888"
else
  echo "ChatGPT: 未打开 | color=#c45c26"
fi

echo "---"
echo "应用皮肤 | bash=\"$APPLY\" terminal=false refresh=true"
echo "暂停皮肤 | bash=\"$PAUSE\" terminal=false refresh=true"
echo "换一张图… | bash=\"$CUSTOMIZE\" terminal=false refresh=true"

# Dynamic: saved theme packs
echo "已保存的主题"
theme_count=0
if [ -d "$THEMES_ROOT" ]; then
  for dir in "$THEMES_ROOT"/*; do
    [ -d "$dir" ] || continue
    [ ! -L "$dir" ] || continue
    [ -f "$dir/theme.json" ] || continue
    tid="$(/usr/bin/basename "$dir")"
    case "$tid" in *[!a-z0-9-]*|''|-*|*-) continue ;; esac
    [ "${#tid}" -le 64 ] || continue
    tname="$(/usr/bin/plutil -extract name raw -o - "$dir/theme.json" 2>/dev/null)"
    [ -n "$tname" ] || tname="$tid"
    tname="$(safe_display_text "$tname")"
    [ -n "$tname" ] || tname="$tid"
    mark=""
    [ "$tname" = "$THEME_LINE" ] && mark=" ✓"
    echo "-- $tname$mark | bash=\"$SWITCH\" param1=\"--id\" param2=\"$tid\" terminal=false refresh=true"
    theme_count=$((theme_count + 1))
  done
fi
if [ "$theme_count" -eq 0 ]; then
  echo "-- (还没有，换图后会自动出现) | color=#888888"
fi

# Dynamic: pure images dropped into images/
echo "图片文件夹"
img_count=0
if [ -d "$IMAGES_DIR" ]; then
  # shellcheck disable=SC2012
  for img in "$IMAGES_DIR"/*; do
    [ -f "$img" ] || continue
    case "$img" in
      *.png|*.PNG|*.jpg|*.JPG|*.jpeg|*.JPEG|*.webp|*.WEBP) ;;
      *) continue ;;
    esac
    base="$(/usr/bin/basename "$img")"
    case "$base" in *$'\n'*|*$'\r'*|*$'\t'*) continue ;; esac
    token="$(library_token "$base")"
    case "$token" in ''|*[!A-Za-z0-9_-]*) continue ;; esac
    display_base="$(safe_display_text "$base")"
    [ -n "$display_base" ] || display_base="(unnamed image)"
    echo "-- $display_base | bash=\"$LOAD_IMG\" param1=\"--from-library-token\" param2=\"$token\" terminal=false refresh=true"
    img_count=$((img_count + 1))
  done
fi
if [ "$img_count" -eq 0 ]; then
  echo "-- (把纯背景图放进 images 文件夹) | color=#888888"
fi
if metadata_path_is_safe "$IMAGES_DIR"; then
  echo "-- 打开图片文件夹 | bash=\"/usr/bin/open\" param1=\"$IMAGES_DIR\" terminal=false"
else
  echo "-- 图片文件夹路径不安全 | color=#c45c26"
fi

echo "---"
echo "完全恢复 | bash=\"$RESTORE\" param1=\"--restore-base-theme\" param2=\"--restart-chatgpt\" terminal=false refresh=true"
echo "---"
echo "刷新 | refresh=true"
