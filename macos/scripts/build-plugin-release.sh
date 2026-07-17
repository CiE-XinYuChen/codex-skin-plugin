#!/bin/bash

set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
VERSION="$(tr -d '[:space:]' < "$ROOT/VERSION")"
NODE="${NODE:-/Applications/ChatGPT.app/Contents/Resources/cua_node/bin/node}"
OUTPUT="${1:-$ROOT/release/codex-skin-plugin-v$VERSION.zip}"
TMP="$(/usr/bin/mktemp -d /tmp/codex-skin-plugin.XXXXXX)"
MARKETPLACE_ROOT="$TMP/Codex Skin Plugin"
PLUGIN_ROOT="$MARKETPLACE_ROOT/plugins/codex-skin-plugin"
trap '/bin/rm -rf "$TMP"' EXIT
[ -x "$NODE" ] || { printf 'Node.js runtime is missing: %s\n' "$NODE" >&2; exit 1; }

run_optional_official_validator() {
  local plugin_root="$1"
  local codex_home="${CODEX_HOME:-${HOME:-}/.codex}"
  local validator="${PLUGIN_VALIDATOR:-$codex_home/skills/.system/plugin-creator/scripts/validate_plugin.py}"
  local python="${PLUGIN_VALIDATOR_PYTHON:-python3}"
  if [ -n "${PLUGIN_VALIDATOR:-}" ] && [ ! -f "$validator" ]; then
    printf 'Requested official Codex plugin validator is missing: %s\n' "$validator" >&2
    return 1
  fi
  [ -f "$validator" ] || {
    printf 'Optional official Codex plugin validator was not found; repository Node validator remains the release gate.\n'
    return 0
  }
  if ! "$python" -c 'import yaml' >/dev/null 2>&1; then
    if [ -n "${PLUGIN_VALIDATOR:-}${PLUGIN_VALIDATOR_PYTHON:-}" ]; then
      printf 'Requested official validator Python cannot import PyYAML: %s\n' "$python" >&2
      return 1
    fi
    printf 'Optional official Codex plugin validator skipped because PyYAML is unavailable; repository Node validator remains the release gate.\n'
    return 0
  fi
  "$python" "$validator" "$plugin_root"
}

"$ROOT/tests/run-tests.sh"
/usr/bin/rsync -a "$ROOT/plugin/" "$MARKETPLACE_ROOT/"
/bin/mkdir -p "$PLUGIN_ROOT/engine"
/usr/bin/rsync -a \
  --exclude '.git/' \
  --exclude '.DS_Store' \
  --exclude 'release/' \
  --exclude 'runtime/' \
  --exclude 'plugin/' \
  --exclude 'ai-designer/node_modules/' \
  "$ROOT/" "$PLUGIN_ROOT/engine/"

/bin/chmod 755 "$PLUGIN_ROOT"/scripts/*.sh
/bin/chmod 755 "$PLUGIN_ROOT"/engine/*.command
/bin/chmod 755 "$PLUGIN_ROOT"/engine/scripts/*.sh
/bin/chmod 755 "$PLUGIN_ROOT"/engine/tests/*.sh
/usr/bin/xattr -cr "$MARKETPLACE_ROOT"
/usr/bin/find "$MARKETPLACE_ROOT" -type f \( -name '.DS_Store' -o -name '._*' \) -delete

/usr/bin/printf '%s\n' \
  "Codex Skin Plugin $VERSION" \
  '' \
  '推荐：使用发布页提供的 Developer ID 签名、公证并 Staple 的 DMG，双击 Codex Skin Plugin Installer.app 自动完成以下步骤。' \
  '' \
  '安装：先从可信发布页核对 ZIP 的 SHA-256，解压后把完整 marketplace 移到稳定目录，再运行：' \
  '  DOWNLOADED_MARKETPLACE="<解压后的 Codex Skin Plugin 目录>"' \
  '  PLUGIN_MARKETPLACE="$HOME/.codex/marketplaces/codex-skin-plugin"' \
  '  /bin/mkdir -p "$HOME/.codex/marketplaces"' \
  '  [ ! -e "$PLUGIN_MARKETPLACE" ] || { echo "目标目录已存在：$PLUGIN_MARKETPLACE" >&2; exit 1; }' \
  '  /bin/mv "$DOWNLOADED_MARKETPLACE" "$PLUGIN_MARKETPLACE"' \
  '  /bin/bash "$PLUGIN_MARKETPLACE/plugins/codex-skin-plugin/scripts/prepare-plugin-macos.sh" --prompt' \
  '  codex plugin marketplace add "$PLUGIN_MARKETPLACE"' \
  '  codex plugin add codex-skin-plugin@codex-skin-plugin-local' \
  '  open "codex://plugins/install/codex-skin-plugin?marketplace=codex-skin-plugin-local"' \
  '' \
  '该目录是 Codex 持续读取的本地 marketplace，安装后不要删除或移动。然后重新启动 ChatGPT.app，或新建一个 Codex 任务。' \
  '' \
  '如果 macOS 标记了互联网下载隔离，准备器会校验完整 marketplace 清单；仅插件本体的 workspace 分享包则校验插件根清单。明确确认后只移除对应已验证范围的 com.apple.quarantine，不会关闭 Gatekeeper、向上越界或修改 ChatGPT.app。' \
  > "$MARKETPLACE_ROOT/安装说明.txt"

"$NODE" "$ROOT/scripts/validate-plugin.mjs" \
  "$PLUGIN_ROOT" "$MARKETPLACE_ROOT/.agents/plugins/marketplace.json"
run_optional_official_validator "$PLUGIN_ROOT"

"$PLUGIN_ROOT/engine/scripts/write-release-manifest.sh" "$PLUGIN_ROOT/engine" >/dev/null
"$PLUGIN_ROOT/engine/scripts/write-release-manifest.sh" "$PLUGIN_ROOT" "$PLUGIN_ROOT/RELEASE_MANIFEST.sha256" >/dev/null
"$PLUGIN_ROOT/engine/scripts/write-release-manifest.sh" "$MARKETPLACE_ROOT" "$MARKETPLACE_ROOT/RELEASE_MANIFEST.sha256" >/dev/null
"$PLUGIN_ROOT/engine/scripts/verify-release-manifest.sh" "$PLUGIN_ROOT/engine" >/dev/null
"$PLUGIN_ROOT/engine/scripts/verify-release-manifest.sh" "$PLUGIN_ROOT" "$PLUGIN_ROOT/RELEASE_MANIFEST.sha256" >/dev/null
"$PLUGIN_ROOT/engine/scripts/verify-release-manifest.sh" "$MARKETPLACE_ROOT" "$MARKETPLACE_ROOT/RELEASE_MANIFEST.sha256" >/dev/null
/bin/mkdir -p "$(dirname "$OUTPUT")"
/bin/rm -f "$OUTPUT"
COPYFILE_DISABLE=1 /usr/bin/ditto -c -k --keepParent --norsrc --noextattr "$MARKETPLACE_ROOT" "$OUTPUT"

ZIP_CHECK="$TMP/zip-check"
/bin/mkdir -p "$ZIP_CHECK"
/usr/bin/ditto -x -k "$OUTPUT" "$ZIP_CHECK"
[ "$(/usr/bin/find "$ZIP_CHECK" -mindepth 1 -maxdepth 1 -print | /usr/bin/wc -l | /usr/bin/awk '{$1=$1;print}')" = "1" ] \
  || { printf 'Plugin ZIP must contain exactly one top-level directory.\n' >&2; exit 1; }
ZIP_MARKETPLACE_ROOT="$ZIP_CHECK/Codex Skin Plugin"
ZIP_PLUGIN_ROOT="$ZIP_MARKETPLACE_ROOT/plugins/codex-skin-plugin"
ZIP_ENGINE_ROOT="$ZIP_PLUGIN_ROOT/engine"
[ -d "$ZIP_ENGINE_ROOT" ] && [ ! -L "$ZIP_ENGINE_ROOT" ] \
  || { printf 'Plugin ZIP engine directory is invalid.\n' >&2; exit 1; }
"$ZIP_ENGINE_ROOT/scripts/verify-release-manifest.sh" "$ZIP_ENGINE_ROOT" >/dev/null
"$ZIP_ENGINE_ROOT/scripts/verify-release-manifest.sh" "$ZIP_PLUGIN_ROOT" "$ZIP_PLUGIN_ROOT/RELEASE_MANIFEST.sha256" >/dev/null
"$ZIP_ENGINE_ROOT/scripts/verify-release-manifest.sh" "$ZIP_MARKETPLACE_ROOT" "$ZIP_MARKETPLACE_ROOT/RELEASE_MANIFEST.sha256" >/dev/null
NODE="$NODE" "$ZIP_ENGINE_ROOT/tests/run-tests.sh" --package-mode
"$NODE" "$ZIP_ENGINE_ROOT/scripts/validate-plugin.mjs" \
  "$ZIP_PLUGIN_ROOT" "$ZIP_MARKETPLACE_ROOT/.agents/plugins/marketplace.json"
run_optional_official_validator "$ZIP_PLUGIN_ROOT"
SHA256="$(/usr/bin/shasum -a 256 "$OUTPUT" | /usr/bin/awk '{print $1}')"
/usr/bin/printf '%s  %s\n' "$SHA256" "$(basename "$OUTPUT")" > "$OUTPUT.sha256"
/usr/bin/printf 'Created %s\nSHA-256 %s\n' "$OUTPUT" "$SHA256"
