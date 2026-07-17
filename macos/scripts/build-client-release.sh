#!/bin/bash

set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
VERSION="$(/usr/bin/tr -d '[:space:]' < "$ROOT/VERSION")"
OUTPUT="${1:-$HOME/Desktop/Codex-Skin-Plugin-$VERSION.zip}"
TMP="$(/usr/bin/mktemp -d /tmp/codex-skin-plugin-client.XXXXXX)"
CLIENT_ROOT="$TMP/Codex Skin Plugin"
ENGINE="$CLIENT_ROOT/.codex-skin-plugin"
trap '/bin/rm -rf "$TMP"' EXIT

"$ROOT/tests/run-tests.sh"
/bin/mkdir -p "$ENGINE"
/usr/bin/rsync -a \
  --exclude '.git/' \
  --exclude '.DS_Store' \
  --exclude 'release/' \
  --exclude 'runtime/' \
  --exclude 'ai-designer/node_modules/' \
  "$ROOT/" "$ENGINE/"
/usr/bin/printf '%s\n' \
  '#!/bin/bash' \
  'set -euo pipefail' \
  'ROOT="$(cd "$(dirname "$0")" && pwd -P)"' \
  '"$ROOT/.codex-skin-plugin/scripts/prepare-downloaded-package-macos.sh" --prompt' \
  'exec "$ROOT/.codex-skin-plugin/scripts/install-codex-skin-plugin-macos.sh"' \
  > "$CLIENT_ROOT/安装 Codex Skin Plugin.command"

/usr/bin/printf '%s\n' \
  "Codex Skin Plugin $VERSION" \
  '' \
  '推荐方式：把这个完整 ZIP、同名 .zip.sha256、可信发布页公布的 SHA-256、你喜欢的图片和“给 Codex 的部署提示词.md”一起发给自己的 Codex。解压前先核对 ZIP 哈希；sidecar 不是发布者签名。' \
  '' \
  '手动方式：双击“安装 Codex Skin Plugin.command”。安装完成后，桌面会出现启动、定制、AI 共创、验证和恢复入口。' \
  '主题已保存但无法热应用时，设计器卡片会显示“稍后 / 安全重启并应用”；点击即可自动打开清单校验过的一次性独立启动器，无需在聊天框输入确认或双击桌面启动文件。' \
  '' \
  '若 macOS 提示文件来自互联网，安装器会先校验发布清单，再询问是否只解除本项目目录的隔离标记；不会关闭 Gatekeeper，也不会修改 ChatGPT.app。' \
  '' \
  '不要只复制图片或 CSS。隐藏目录 .codex-skin-plugin 是完整运行引擎，请勿删除。' \
  > "$CLIENT_ROOT/使用说明.txt"

/bin/cp "$ROOT/CLIENT_DEPLOY_PROMPT.md" "$CLIENT_ROOT/给 Codex 的部署提示词.md"
/bin/chmod 755 "$CLIENT_ROOT/安装 Codex Skin Plugin.command"
/bin/chmod 755 "$ENGINE"/*.command "$ENGINE"/scripts/*.sh "$ENGINE"/tests/*.sh
/usr/bin/xattr -cr "$CLIENT_ROOT"
/usr/bin/find "$CLIENT_ROOT" -type f \( -name '.DS_Store' -o -name '._*' \) -delete
"$ENGINE/scripts/write-release-manifest.sh" "$ENGINE" >/dev/null
"$ENGINE/scripts/write-release-manifest.sh" "$CLIENT_ROOT" "$CLIENT_ROOT/RELEASE_MANIFEST.sha256" >/dev/null
"$ENGINE/scripts/verify-release-manifest.sh" "$ENGINE" >/dev/null
"$ENGINE/scripts/verify-release-manifest.sh" "$CLIENT_ROOT" "$CLIENT_ROOT/RELEASE_MANIFEST.sha256" >/dev/null
/bin/mkdir -p "$(dirname "$OUTPUT")"
/bin/rm -f "$OUTPUT"
COPYFILE_DISABLE=1 /usr/bin/ditto -c -k --keepParent --norsrc --noextattr "$CLIENT_ROOT" "$OUTPUT"

ZIP_CHECK="$TMP/zip-check"
/bin/mkdir -p "$ZIP_CHECK"
/usr/bin/ditto -x -k "$OUTPUT" "$ZIP_CHECK"
[ "$(/usr/bin/find "$ZIP_CHECK" -mindepth 1 -maxdepth 1 -print | /usr/bin/wc -l | /usr/bin/awk '{$1=$1;print}')" = "1" ] \
  || { printf 'Client ZIP must contain exactly one top-level directory.\n' >&2; exit 1; }
ZIP_CLIENT_ROOT="$ZIP_CHECK/Codex Skin Plugin"
ZIP_ENGINE="$ZIP_CLIENT_ROOT/.codex-skin-plugin"
[ -d "$ZIP_ENGINE" ] && [ ! -L "$ZIP_ENGINE" ] \
  || { printf 'Client ZIP engine directory is invalid.\n' >&2; exit 1; }
"$ZIP_ENGINE/scripts/verify-release-manifest.sh" "$ZIP_ENGINE" >/dev/null
"$ZIP_ENGINE/scripts/verify-release-manifest.sh" "$ZIP_CLIENT_ROOT" "$ZIP_CLIENT_ROOT/RELEASE_MANIFEST.sha256" >/dev/null
NODE="${NODE:-/Applications/ChatGPT.app/Contents/Resources/cua_node/bin/node}" \
  "$ZIP_ENGINE/tests/run-tests.sh" --package-mode
SHA256="$(/usr/bin/shasum -a 256 "$OUTPUT" | /usr/bin/awk '{print $1}')"
/usr/bin/printf '%s  %s\n' "$SHA256" "$(basename "$OUTPUT")" > "$OUTPUT.sha256"
/usr/bin/printf 'Created %s\nSHA-256 %s\n' "$OUTPUT" "$SHA256"
