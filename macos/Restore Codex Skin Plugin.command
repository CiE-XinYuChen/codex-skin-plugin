#!/bin/bash
set -euo pipefail
INSTALLED="$HOME/.codex/codex-skin-plugin/scripts/restore-codex-skin-plugin-macos.sh"
if [ ! -x "$INSTALLED" ]; then
  /usr/bin/osascript -e 'display alert "没有找到已安装的 Codex Skin Plugin。" as warning' >/dev/null
  exit 1
fi
exec "$INSTALLED" --restore-base-theme --restart-chatgpt
