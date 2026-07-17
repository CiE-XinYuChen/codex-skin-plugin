#!/bin/bash

set -euo pipefail

ROOT="$(cd "$(/usr/bin/dirname "$0")/.." && pwd -P)"
SOURCE_PREPARE="$ROOT/plugin/plugins/codex-skin-plugin/scripts/prepare-plugin-macos.sh"
SOURCE_START="$ROOT/plugin/plugins/codex-skin-plugin/scripts/start-mcp-macos.sh"
WRITER="$ROOT/scripts/write-release-manifest.sh"
VERIFIER="$ROOT/scripts/verify-release-manifest.sh"
TMP="$(/usr/bin/mktemp -d /tmp/codex-skin-plugin-preparation.XXXXXX)"
trap '/bin/rm -rf "$TMP"' EXIT

fail_test() {
  printf 'Plugin preparation test failed: %s\n' "$*" >&2
  exit 1
}

make_bare_plugin() {
  local plugin_root="$1"
  /bin/mkdir -p \
    "$plugin_root/.codex-plugin" \
    "$plugin_root/scripts" \
    "$plugin_root/engine/scripts"
  /bin/cp "$SOURCE_PREPARE" "$plugin_root/scripts/prepare-plugin-macos.sh"
  /bin/cp "$SOURCE_START" "$plugin_root/scripts/start-mcp-macos.sh"
  /bin/cp "$VERIFIER" "$plugin_root/engine/scripts/verify-release-manifest.sh"
  /usr/bin/printf '%s\n' \
    '#!/bin/bash' \
    'set -euo pipefail' \
    '[ "${1:-}" = "--stdio" ] || exit 9' \
    "printf 'MCP_ENGINE_STARTED\\n'" \
    > "$plugin_root/engine/scripts/start-ai-designer-macos.sh"
  /bin/chmod 755 \
    "$plugin_root/scripts/prepare-plugin-macos.sh" \
    "$plugin_root/scripts/start-mcp-macos.sh" \
    "$plugin_root/engine/scripts/verify-release-manifest.sh" \
    "$plugin_root/engine/scripts/start-ai-designer-macos.sh"
  /usr/bin/printf '%s\n' \
    '{"name":"codex-skin-plugin","version":"1.0.0"}' \
    > "$plugin_root/.codex-plugin/plugin.json"
  /usr/bin/printf 'verified plugin payload\n' > "$plugin_root/payload.txt"
}

make_plugin_only() {
  local case_root="$1"
  local plugin_root="$case_root/shared-plugin"
  make_bare_plugin "$plugin_root"
  "$WRITER" "$plugin_root" >/dev/null
  printf '%s\n' "$plugin_root"
}

make_marketplace() {
  local case_root="$1"
  local marketplace_root="$case_root/marketplace"
  local plugin_root="$marketplace_root/plugins/codex-skin-plugin"
  make_bare_plugin "$plugin_root"
  "$WRITER" "$plugin_root" >/dev/null
  /bin/mkdir -p "$marketplace_root/.agents/plugins"
  /usr/bin/printf '%s\n' \
    '{"name":"codex-skin-plugin-local","plugins":[{"name":"codex-skin-plugin","source":{"source":"local","path":"./plugins/codex-skin-plugin"}}]}' \
    > "$marketplace_root/.agents/plugins/marketplace.json"
  "$WRITER" "$marketplace_root" >/dev/null
  printf '%s\n' "$plugin_root"
}

expect_rejected() {
  local plugin_root="$1"
  local reason="$2"
  if "$plugin_root/scripts/prepare-plugin-macos.sh" --check >/dev/null 2>&1; then
    fail_test "$reason was accepted"
  fi
}

add_quarantine() {
  /usr/bin/xattr -w com.apple.quarantine '0081;00000000;CodexSkinPluginTest;' "$1"
}

has_xattr() {
  /usr/bin/xattr -p "$1" "$2" >/dev/null 2>&1
}

expect_quarantine_check() {
  local plugin_root="$1"
  local result=0
  "$plugin_root/scripts/prepare-plugin-macos.sh" --check >/dev/null 2>&1 || result=$?
  [ "$result" -eq 2 ] || fail_test "quarantine check returned $result instead of 2"
}

for layout in plugin marketplace; do
  case_root="$TMP/$layout-valid"
  if [ "$layout" = "plugin" ]; then
    plugin_root="$(make_plugin_only "$case_root")"
  else
    plugin_root="$(make_marketplace "$case_root")"
  fi
  "$plugin_root/scripts/prepare-plugin-macos.sh" --check >/dev/null

  case_root="$TMP/$layout-tamper"
  if [ "$layout" = "plugin" ]; then
    plugin_root="$(make_plugin_only "$case_root")"
  else
    plugin_root="$(make_marketplace "$case_root")"
  fi
  /usr/bin/printf 'tampered\n' >> "$plugin_root/payload.txt"
  expect_rejected "$plugin_root" "$layout payload tampering"

  case_root="$TMP/$layout-extra"
  if [ "$layout" = "plugin" ]; then
    plugin_root="$(make_plugin_only "$case_root")"
  else
    plugin_root="$(make_marketplace "$case_root")"
  fi
  /usr/bin/printf 'unexpected\n' > "$plugin_root/extra.txt"
  expect_rejected "$plugin_root" "$layout extra file"

  case_root="$TMP/$layout-symlink"
  if [ "$layout" = "plugin" ]; then
    plugin_root="$(make_plugin_only "$case_root")"
  else
    plugin_root="$(make_marketplace "$case_root")"
  fi
  /bin/ln -s payload.txt "$plugin_root/payload-link.txt"
  expect_rejected "$plugin_root" "$layout symbolic link"
done

# A damaged complete marketplace must not downgrade to its still-valid inner
# plugin manifest.
case_root="$TMP/marketplace-partial"
plugin_root="$(make_marketplace "$case_root")"
/bin/rm "$case_root/marketplace/RELEASE_MANIFEST.sha256"
expect_rejected "$plugin_root" "partial marketplace downgrade"

# Removing both outer trust anchors from the canonical marketplace layout must
# also fail instead of being reclassified as a standalone plugin copy.
case_root="$TMP/marketplace-both-anchors-missing"
plugin_root="$(make_marketplace "$case_root")"
/bin/rm \
  "$case_root/marketplace/RELEASE_MANIFEST.sha256" \
  "$case_root/marketplace/.agents/plugins/marketplace.json"
expect_rejected "$plugin_root" "marketplace downgrade with both outer anchors missing"

# The MCP launcher must run the same manifest/quarantine gate before executing
# the engine, including for automatic host startup.
case_root="$TMP/mcp-launch-valid"
plugin_root="$(make_plugin_only "$case_root")"
launch_output="$("$plugin_root/scripts/start-mcp-macos.sh" 2>&1)"
/usr/bin/grep -q 'MCP_ENGINE_STARTED' <<<"$launch_output" \
  || fail_test "verified MCP launcher did not start the engine"

case_root="$TMP/mcp-launch-tampered"
plugin_root="$(make_plugin_only "$case_root")"
/usr/bin/printf 'tampered\n' >> "$plugin_root/payload.txt"
launch_output=""
launch_status=0
launch_output="$("$plugin_root/scripts/start-mcp-macos.sh" 2>&1)" || launch_status=$?
[[ "$launch_status" -ne 0 ]] || fail_test "MCP launcher accepted a tampered plugin"
! /usr/bin/grep -q 'MCP_ENGINE_STARTED' <<<"$launch_output" \
  || fail_test "MCP engine ran after manifest verification failed"

case_root="$TMP/mcp-launch-quarantine"
plugin_root="$(make_plugin_only "$case_root")"
add_quarantine "$plugin_root/payload.txt"
launch_output=""
launch_status=0
launch_output="$("$plugin_root/scripts/start-mcp-macos.sh" 2>&1)" || launch_status=$?
[[ "$launch_status" -eq 2 ]] || fail_test "quarantined MCP launcher returned $launch_status instead of 2"
! /usr/bin/grep -q 'MCP_ENGINE_STARTED' <<<"$launch_output" \
  || fail_test "MCP engine ran before explicit quarantine preparation"
/usr/bin/grep -q -- '--prompt' <<<"$launch_output" \
  || fail_test "quarantined MCP launcher did not print an actionable preparation command"

# Plugin-only sharing removes quarantine from the plugin root, but not from
# its parent directory. Unrelated extended attributes inside the scope remain.
case_root="$TMP/plugin-scope"
plugin_root="$(make_plugin_only "$case_root")"
/usr/bin/printf 'outside\n' > "$case_root/outside.txt"
add_quarantine "$case_root/outside.txt"
add_quarantine "$plugin_root/payload.txt"
/usr/bin/xattr -w com.example.codex-skin-test preserved "$plugin_root/payload.txt"
expect_quarantine_check "$plugin_root"
"$plugin_root/scripts/prepare-plugin-macos.sh" --confirm-remove-plugin-quarantine >/dev/null
has_xattr com.apple.quarantine "$plugin_root/payload.txt" \
  && fail_test "plugin-only quarantine was not removed"
has_xattr com.apple.quarantine "$case_root/outside.txt" \
  || fail_test "plugin-only preparation escaped above the plugin root"
has_xattr com.example.codex-skin-test "$plugin_root/payload.txt" \
  || fail_test "plugin-only preparation removed an unrelated extended attribute"

# A complete marketplace intentionally scopes preparation to that exact
# marketplace root, while leaving its parent untouched.
case_root="$TMP/marketplace-scope"
plugin_root="$(make_marketplace "$case_root")"
marketplace_root="$case_root/marketplace"
/usr/bin/printf 'outside\n' > "$case_root/outside.txt"
add_quarantine "$case_root/outside.txt"
add_quarantine "$marketplace_root/.agents/plugins/marketplace.json"
add_quarantine "$plugin_root/payload.txt"
/usr/bin/xattr -w com.example.codex-skin-test preserved "$plugin_root/payload.txt"
expect_quarantine_check "$plugin_root"
"$plugin_root/scripts/prepare-plugin-macos.sh" --confirm-remove-plugin-quarantine >/dev/null
has_xattr com.apple.quarantine "$marketplace_root/.agents/plugins/marketplace.json" \
  && fail_test "marketplace metadata quarantine was not removed"
has_xattr com.apple.quarantine "$plugin_root/payload.txt" \
  && fail_test "marketplace plugin quarantine was not removed"
has_xattr com.apple.quarantine "$case_root/outside.txt" \
  || fail_test "marketplace preparation escaped above the marketplace root"
has_xattr com.example.codex-skin-test "$plugin_root/payload.txt" \
  || fail_test "marketplace preparation removed an unrelated extended attribute"

printf 'PASS: plugin preparation verified marketplace and plugin-only layouts without quarantine scope escape.\n'
