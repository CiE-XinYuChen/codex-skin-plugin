#!/bin/bash
set -euo pipefail
INSTALLED="$HOME/.codex/codex-skin-plugin/scripts/start-codex-skin-plugin-macos.sh"
if [ ! -x "$INSTALLED" ]; then
  /usr/bin/osascript -e 'display alert "请先双击 Install Codex Skin Plugin.command 完成安装。" as warning' >/dev/null
  exit 1
fi
exec "$INSTALLED" --prompt-restart
