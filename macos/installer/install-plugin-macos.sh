#!/bin/bash

set -euo pipefail
umask 077

fail() {
  /usr/bin/printf 'Codex Skin Plugin installer failed: %s\n' "$*" >&2
  exit 1
}

read_json_value() {
  local file="$1"
  local key="$2"
  /usr/bin/plutil -extract "$key" raw -o - "$file" 2>/dev/null
}

canonical_directory() {
  local directory="$1"
  [ -d "$directory" ] || return 1
  (cd "$directory" && pwd -P)
}

validate_marketplace_identity() {
  local root="$1"
  local metadata="$root/.agents/plugins/marketplace.json"
  local plugin_manifest="$root/plugins/codex-skin-plugin/.codex-plugin/plugin.json"

  [ -d "$root" ] && [ ! -L "$root" ] || return 1
  [ -f "$metadata" ] && [ ! -L "$metadata" ] || return 1
  [ -f "$plugin_manifest" ] && [ ! -L "$plugin_manifest" ] || return 1
  [ "$(read_json_value "$metadata" name)" = "codex-skin-plugin-local" ] || return 1
  [ "$(read_json_value "$metadata" plugins.0.name)" = "codex-skin-plugin" ] || return 1
  [ "$(read_json_value "$metadata" plugins.0.source.source)" = "local" ] || return 1
  [ "$(read_json_value "$metadata" plugins.0.source.path)" = "./plugins/codex-skin-plugin" ] || return 1
  if read_json_value "$metadata" plugins.1.name >/dev/null 2>&1; then return 1; fi
  [ "$(read_json_value "$plugin_manifest" name)" = "codex-skin-plugin" ] || return 1
}

validate_release_manifests() {
  local root="$1"
  local plugin_root="$root/plugins/codex-skin-plugin"
  local engine_root="$plugin_root/engine"
  local verifier="$engine_root/scripts/verify-release-manifest.sh"

  [ -f "$root/RELEASE_MANIFEST.sha256" ] && [ ! -L "$root/RELEASE_MANIFEST.sha256" ] \
    || fail "the marketplace release manifest is missing or unsafe"
  [ -f "$plugin_root/RELEASE_MANIFEST.sha256" ] && [ ! -L "$plugin_root/RELEASE_MANIFEST.sha256" ] \
    || fail "the plugin release manifest is missing or unsafe"
  [ -f "$engine_root/RELEASE_MANIFEST.sha256" ] && [ ! -L "$engine_root/RELEASE_MANIFEST.sha256" ] \
    || fail "the engine release manifest is missing or unsafe"
  [ -f "$verifier" ] && [ ! -L "$verifier" ] && [ -x "$verifier" ] \
    || fail "the signed marketplace verifier is missing or unsafe"

  "$verifier" "$engine_root" "$engine_root/RELEASE_MANIFEST.sha256" >/dev/null
  "$verifier" "$plugin_root" "$plugin_root/RELEASE_MANIFEST.sha256" >/dev/null
  "$verifier" "$root" "$root/RELEASE_MANIFEST.sha256" >/dev/null
}

[ "$#" -eq 2 ] && [ "$1" = "--source" ] \
  || fail "usage: $0 --source <signed-marketplace-root>"

SOURCE_INPUT="$2"
case "$SOURCE_INPUT" in /*) ;; *) fail "the signed marketplace path must be absolute" ;; esac
[ -d "$SOURCE_INPUT" ] && [ ! -L "$SOURCE_INPUT" ] \
  || fail "the signed marketplace directory is missing or unsafe"
SOURCE_ROOT="$(canonical_directory "$SOURCE_INPUT")" \
  || fail "could not canonicalize the signed marketplace directory"
[ "$SOURCE_ROOT" = "$SOURCE_INPUT" ] \
  || fail "the signed marketplace path must not traverse aliases or symbolic links"

validate_marketplace_identity "$SOURCE_ROOT" \
  || fail "the signed marketplace metadata does not identify Codex Skin Plugin"
validate_release_manifests "$SOURCE_ROOT"

PLUGIN_MANIFEST="$SOURCE_ROOT/plugins/codex-skin-plugin/.codex-plugin/plugin.json"
PLUGIN_NAME="$(read_json_value "$PLUGIN_MANIFEST" name)"
PLUGIN_VERSION="$(read_json_value "$PLUGIN_MANIFEST" version)"
MARKETPLACE_NAME="$(read_json_value "$SOURCE_ROOT/.agents/plugins/marketplace.json" name)"
case "$PLUGIN_VERSION" in ''|*[!0-9A-Za-z.+-]*) fail "the plugin version is malformed" ;; esac

[ -n "${HOME:-}" ] || fail "HOME is unavailable"
case "$HOME" in /*) ;; *) fail "HOME must be absolute" ;; esac
CODEX_HOME="${CODEX_HOME:-$HOME/.codex}"
case "$CODEX_HOME" in /*) ;; *) fail "CODEX_HOME must be absolute" ;; esac
/bin/mkdir -p "$CODEX_HOME"
CODEX_HOME="$(canonical_directory "$CODEX_HOME")" \
  || fail "could not prepare CODEX_HOME"

CODEX_BIN="${CODEX_SKIN_CODEX_BIN:-}"
if [ -z "$CODEX_BIN" ]; then
  for candidate in \
    "${CODEX_SKIN_CHATGPT_APP:-}/Contents/Resources/codex" \
    "/Applications/ChatGPT.app/Contents/Resources/codex" \
    "$HOME/Applications/ChatGPT.app/Contents/Resources/codex"; do
    if [ -f "$candidate" ] && [ -x "$candidate" ]; then
      CODEX_BIN="$candidate"
      break
    fi
  done
fi
if [ -z "$CODEX_BIN" ] && command -v codex >/dev/null 2>&1; then
  CODEX_BIN="$(command -v codex)"
fi
[ -f "$CODEX_BIN" ] && [ -x "$CODEX_BIN" ] \
  || fail "ChatGPT.app with the bundled Codex CLI was not found"

NODE_BIN="$(cd "$(/usr/bin/dirname "$CODEX_BIN")" && pwd -P)/cua_node/bin/node"
if [ ! -x "$NODE_BIN" ]; then
  for candidate in \
    "/Applications/ChatGPT.app/Contents/Resources/cua_node/bin/node" \
    "$HOME/Applications/ChatGPT.app/Contents/Resources/cua_node/bin/node"; do
    if [ -f "$candidate" ] && [ -x "$candidate" ]; then
      NODE_BIN="$candidate"
      break
    fi
  done
fi
[ -f "$NODE_BIN" ] && [ -x "$NODE_BIN" ] \
  || fail "ChatGPT.app's signed Node.js runtime was not found"

MARKETPLACE_PARENT="$CODEX_HOME/marketplaces"
/bin/mkdir -p "$MARKETPLACE_PARENT"
MARKETPLACE_PARENT="$(canonical_directory "$MARKETPLACE_PARENT")" \
  || fail "could not prepare the marketplace directory"
TARGET_ROOT="$MARKETPLACE_PARENT/codex-skin-plugin"

if [ -e "$TARGET_ROOT" ] || [ -L "$TARGET_ROOT" ]; then
  [ -d "$TARGET_ROOT" ] && [ ! -L "$TARGET_ROOT" ] \
    || fail "the existing marketplace path is not a safe directory: $TARGET_ROOT"
  validate_marketplace_identity "$TARGET_ROOT" \
    || fail "refusing to replace an unrelated directory at $TARGET_ROOT"
fi

TEMP_ROOT="$(/usr/bin/mktemp -d "$MARKETPLACE_PARENT/.codex-skin-plugin.installing.XXXXXX")" \
  || fail "could not create a private staging directory"
/bin/chmod 700 "$TEMP_ROOT"
BACKUP_ROOT=""
ACTIVE_NEW=0
FILESYSTEM_COMMITTED=0
CLI_OUTPUT=""

safe_cleanup_tree() {
  local path="$1"
  [ -n "$path" ] || return 0
  case "$path" in
    "$MARKETPLACE_PARENT"/.codex-skin-plugin.installing.*|\
    "$MARKETPLACE_PARENT"/.codex-skin-plugin.previous.*|\
    "$MARKETPLACE_PARENT"/.codex-skin-plugin.failed.*)
      [ ! -L "$path" ] || return 1
      /bin/rm -rf -- "$path"
      ;;
    *) return 1 ;;
  esac
}

safe_cleanup_cli_output() {
  local path="$1"
  [ -n "$path" ] || return 0
  case "$path" in
    "${TMPDIR:-/tmp}"/codex-skin-installer-cli.*)
      [ -d "$path" ] && [ ! -L "$path" ] || return 1
      /bin/rm -rf -- "$path"
      ;;
    *) return 1 ;;
  esac
}

cleanup() {
  local status="$?"
  trap - EXIT HUP INT TERM
  if [ "$status" -ne 0 ] && [ "$ACTIVE_NEW" -eq 1 ] && [ "$FILESYSTEM_COMMITTED" -eq 0 ]; then
    failed_root="$MARKETPLACE_PARENT/.codex-skin-plugin.failed.$$.$RANDOM"
    if [ -d "$TARGET_ROOT" ] && [ ! -L "$TARGET_ROOT" ]; then
      /bin/mv "$TARGET_ROOT" "$failed_root" 2>/dev/null || true
    fi
    if [ -n "$BACKUP_ROOT" ] && [ -d "$BACKUP_ROOT" ] && [ ! -L "$BACKUP_ROOT" ]; then
      /bin/mv "$BACKUP_ROOT" "$TARGET_ROOT" 2>/dev/null || true
      BACKUP_ROOT=""
    fi
    safe_cleanup_tree "$failed_root" 2>/dev/null || true
  fi
  safe_cleanup_tree "$TEMP_ROOT" 2>/dev/null || true
  safe_cleanup_tree "$BACKUP_ROOT" 2>/dev/null || true
  safe_cleanup_cli_output "$CLI_OUTPUT" 2>/dev/null || true
  exit "$status"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

/usr/bin/ditto --norsrc "$SOURCE_ROOT" "$TEMP_ROOT"
validate_marketplace_identity "$TEMP_ROOT" \
  || fail "the staged marketplace identity changed during copy"
validate_release_manifests "$TEMP_ROOT"

PREPARER="$TEMP_ROOT/plugins/codex-skin-plugin/scripts/prepare-plugin-macos.sh"
prepare_status=0
/bin/bash "$PREPARER" --check >/dev/null 2>&1 || prepare_status=$?
case "$prepare_status" in
  0) ;;
  2) /bin/bash "$PREPARER" --confirm-remove-plugin-quarantine >/dev/null ;;
  *) fail "the staged marketplace quarantine check failed" ;;
esac
validate_release_manifests "$TEMP_ROOT"

if [ -e "$TARGET_ROOT" ]; then
  BACKUP_ROOT="$MARKETPLACE_PARENT/.codex-skin-plugin.previous.$$.$RANDOM"
  [ ! -e "$BACKUP_ROOT" ] && [ ! -L "$BACKUP_ROOT" ] \
    || fail "could not allocate a safe backup path"
  /bin/mv "$TARGET_ROOT" "$BACKUP_ROOT"
fi
if ! /bin/mv "$TEMP_ROOT" "$TARGET_ROOT"; then
  if [ -n "$BACKUP_ROOT" ] && [ -d "$BACKUP_ROOT" ]; then
    /bin/mv "$BACKUP_ROOT" "$TARGET_ROOT" 2>/dev/null || true
    BACKUP_ROOT=""
  fi
  fail "could not activate the new marketplace"
fi
TEMP_ROOT=""
ACTIVE_NEW=1
validate_release_manifests "$TARGET_ROOT"

CLI_OUTPUT="$(/usr/bin/mktemp -d "${TMPDIR:-/tmp}/codex-skin-installer-cli.XXXXXX")" \
  || fail "could not create a private CLI verification directory"
/bin/chmod 700 "$CLI_OUTPUT"

export HOME CODEX_HOME
"$CODEX_BIN" plugin marketplace add "$TARGET_ROOT" --json > "$CLI_OUTPUT/marketplace.json"
[ "$(read_json_value "$CLI_OUTPUT/marketplace.json" marketplaceName)" = "$MARKETPLACE_NAME" ] \
  || fail "Codex registered an unexpected marketplace"
[ "$(canonical_directory "$(read_json_value "$CLI_OUTPUT/marketplace.json" installedRoot)")" = "$TARGET_ROOT" ] \
  || fail "Codex registered the wrong marketplace path"

# From this point the Codex configuration references TARGET_ROOT, so retaining
# the verified new root is safer than rolling it back to a missing path.
FILESYSTEM_COMMITTED=1
safe_cleanup_tree "$BACKUP_ROOT" 2>/dev/null || true
BACKUP_ROOT=""

"$CODEX_BIN" plugin add "$PLUGIN_NAME@$MARKETPLACE_NAME" --json > "$CLI_OUTPUT/plugin-add.json"
[ "$(read_json_value "$CLI_OUTPUT/plugin-add.json" pluginId)" = "$PLUGIN_NAME@$MARKETPLACE_NAME" ] \
  || fail "Codex installed an unexpected plugin"
[ "$(read_json_value "$CLI_OUTPUT/plugin-add.json" version)" = "$PLUGIN_VERSION" ] \
  || fail "Codex installed an unexpected plugin version"
INSTALLED_PATH="$(read_json_value "$CLI_OUTPUT/plugin-add.json" installedPath)"
[ -d "$INSTALLED_PATH" ] && [ ! -L "$INSTALLED_PATH" ] \
  || fail "Codex did not create a safe plugin cache directory"
INSTALLED_PATH="$(canonical_directory "$INSTALLED_PATH")"
[ "$INSTALLED_PATH" = "$CODEX_HOME/plugins/cache/$MARKETPLACE_NAME/$PLUGIN_NAME/$PLUGIN_VERSION" ] \
  || fail "Codex installed the plugin outside its expected cache path"

"$CODEX_BIN" plugin list --json > "$CLI_OUTPUT/plugin-list.json"
"$NODE_BIN" -e '
  const fs = require("node:fs");
  const [file, pluginId, version] = process.argv.slice(1);
  const state = JSON.parse(fs.readFileSync(file, "utf8"));
  const match = state.installed?.find((entry) => entry.pluginId === pluginId);
  if (!match || match.version !== version || match.installed !== true || match.enabled !== true) {
    process.exit(1);
  }
' "$CLI_OUTPUT/plugin-list.json" "$PLUGIN_NAME@$MARKETPLACE_NAME" "$PLUGIN_VERSION" \
  || fail "Codex did not report the plugin as installed and enabled"

CACHED_VERIFIER="$INSTALLED_PATH/engine/scripts/verify-release-manifest.sh"
[ -f "$CACHED_VERIFIER" ] && [ ! -L "$CACHED_VERIFIER" ] && [ -x "$CACHED_VERIFIER" ] \
  || fail "the installed plugin cache is incomplete"
"$CACHED_VERIFIER" "$INSTALLED_PATH/engine" "$INSTALLED_PATH/engine/RELEASE_MANIFEST.sha256" >/dev/null
"$CACHED_VERIFIER" "$INSTALLED_PATH" "$INSTALLED_PATH/RELEASE_MANIFEST.sha256" >/dev/null

# The Codex plugin and the local theme engine are separate runtime layers. A
# plugin-only install can save theme data through MCP, but it cannot inject the
# theme until the engine has been deployed. Keep launch/restart outside this
# helper so the signed native installer remains alive while ChatGPT exits.
ENGINE_INSTALLER="$INSTALLED_PATH/engine/scripts/install-codex-skin-plugin-macos.sh"
[ -f "$ENGINE_INSTALLER" ] && [ ! -L "$ENGINE_INSTALLER" ] && [ -x "$ENGINE_INSTALLER" ] \
  || fail "the installed plugin does not contain a safe theme-engine installer"
NODE="$NODE_BIN" "$INSTALLED_PATH/engine/tests/run-tests.sh" --package-mode >/dev/null
CODEX_APP_BUNDLE="${CODEX_SKIN_CHATGPT_APP:-}" NODE="$NODE_BIN" \
  "$ENGINE_INSTALLER" --no-launch >/dev/null

ENGINE_PARENT="$(canonical_directory "$HOME/.codex")" \
  || fail "could not canonicalize the theme engine parent directory"
EXPECTED_ENGINE_ROOT="$ENGINE_PARENT/codex-skin-plugin"
ENGINE_ROOT="$HOME/.codex/codex-skin-plugin"
[ -d "$ENGINE_ROOT" ] && [ ! -L "$ENGINE_ROOT" ] \
  || fail "the theme engine was not deployed to its expected location"
ENGINE_ROOT="$(canonical_directory "$ENGINE_ROOT")"
[ "$ENGINE_ROOT" = "$EXPECTED_ENGINE_ROOT" ] \
  || fail "the theme engine resolved outside its expected location"
ENGINE_VERIFIER="$ENGINE_ROOT/scripts/verify-release-manifest.sh"
[ -f "$ENGINE_VERIFIER" ] && [ ! -L "$ENGINE_VERIFIER" ] && [ -x "$ENGINE_VERIFIER" ] \
  || fail "the deployed theme engine verifier is missing or unsafe"
"$ENGINE_VERIFIER" "$ENGINE_ROOT" "$ENGINE_ROOT/RELEASE_MANIFEST.sha256" >/dev/null
START_SCRIPT="$ENGINE_ROOT/scripts/start-codex-skin-plugin-macos.sh"
[ -f "$START_SCRIPT" ] && [ ! -L "$START_SCRIPT" ] && [ -x "$START_SCRIPT" ] \
  || fail "the deployed theme engine launcher is missing or unsafe"

safe_cleanup_cli_output "$CLI_OUTPUT"
CLI_OUTPUT=""

DEEP_LINK="codex://plugins/install/$PLUGIN_NAME?marketplace=$MARKETPLACE_NAME"
/usr/bin/printf 'PLUGIN_ID=%s@%s\nPLUGIN_VERSION=%s\nMARKETPLACE_ROOT=%s\nINSTALLED_PATH=%s\nENGINE_ROOT=%s\nSTART_SCRIPT=%s\nDEEP_LINK=%s\n' \
  "$PLUGIN_NAME" "$MARKETPLACE_NAME" "$PLUGIN_VERSION" "$TARGET_ROOT" "$INSTALLED_PATH" \
  "$ENGINE_ROOT" "$START_SCRIPT" "$DEEP_LINK"
