#!/bin/bash
set -euo pipefail
INSTALLED="$HOME/.codex/codex-skin-plugin/scripts/verify-codex-skin-plugin-macos.sh"
OUTPUT="$HOME/Desktop/Codex Skin Plugin Verification.png"
if [ ! -x "$INSTALLED" ]; then
  /usr/bin/osascript -e 'display alert "请先双击 Install Codex Skin Plugin.command 完成安装。" as warning' >/dev/null
  exit 1
fi
"$INSTALLED" --screenshot "$OUTPUT"
/usr/bin/open "$OUTPUT"
