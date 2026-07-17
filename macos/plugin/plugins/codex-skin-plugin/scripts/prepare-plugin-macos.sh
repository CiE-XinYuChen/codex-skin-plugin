#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(/usr/bin/dirname "${BASH_SOURCE[0]}")" && pwd -P)"
PLUGIN_ROOT="$(cd "$SCRIPT_DIR/.." && pwd -P)"
MODE="${1:---check}"

fail() {
  echo "Codex Skin Plugin preparation failed: $*" >&2
  exit 1
}

[[ "$(/usr/bin/uname -s)" == "Darwin" ]] || fail "this plugin package supports macOS only"
[[ -f "$PLUGIN_ROOT/.codex-plugin/plugin.json" && ! -L "$PLUGIN_ROOT/.codex-plugin/plugin.json" ]] \
  || fail "plugin manifest is missing or unsafe"
VERIFIER="$PLUGIN_ROOT/engine/scripts/verify-release-manifest.sh"
[[ -x "$VERIFIER" && ! -L "$VERIFIER" ]] || fail "bundled engine verifier is missing or unsafe"

# A release ZIP has a complete marketplace root, while ChatGPT workspace
# sharing and Codex's plugin cache may provide only the plugin directory. The
# canonical <root>/plugins/codex-skin-plugin layout is always treated as a
# marketplace, even if both outer metadata files are missing. This prevents a
# damaged marketplace from silently downgrading to plugin-only verification.
# Standalone shared/cache copies use their plugin root as the exact scope.
PACKAGE_ROOT="$PLUGIN_ROOT"
PACKAGE_MANIFEST="$PLUGIN_ROOT/RELEASE_MANIFEST.sha256"
PACKAGE_KIND="plugin"
MARKETPLACE_CANDIDATE="$(cd "$PLUGIN_ROOT/../.." && pwd -P)"
CANONICAL_MARKETPLACE_PLUGIN="$MARKETPLACE_CANDIDATE/plugins/codex-skin-plugin"
MARKETPLACE_METADATA="$MARKETPLACE_CANDIDATE/.agents/plugins/marketplace.json"
MARKETPLACE_MANIFEST="$MARKETPLACE_CANDIDATE/RELEASE_MANIFEST.sha256"

if [[ "$PLUGIN_ROOT" == "$CANONICAL_MARKETPLACE_PLUGIN" ]]; then
  [[ -f "$MARKETPLACE_METADATA" && ! -L "$MARKETPLACE_METADATA" ]] \
    || fail "complete marketplace metadata is missing or unsafe"
  [[ -f "$MARKETPLACE_MANIFEST" && ! -L "$MARKETPLACE_MANIFEST" ]] \
    || fail "complete marketplace release manifest is missing or unsafe; download a fresh package from the trusted source"
  PACKAGE_ROOT="$MARKETPLACE_CANDIDATE"
  PACKAGE_MANIFEST="$MARKETPLACE_MANIFEST"
  PACKAGE_KIND="marketplace"
else
  [[ -f "$PACKAGE_MANIFEST" && ! -L "$PACKAGE_MANIFEST" ]] \
    || fail "plugin release manifest is missing or unsafe; install a complete shared plugin package"
fi

"$VERIFIER" "$PACKAGE_ROOT" "$PACKAGE_MANIFEST" >/dev/null \
  || fail "$PACKAGE_KIND release manifest verification failed"

QUARANTINE_PRESENT=0
scan_quarantine() {
  local scan_dir scan_output scan_error
  scan_dir="$(/usr/bin/mktemp -d "${TMPDIR:-/tmp}/codex-skin-plugin-xattr.XXXXXX")" \
    || fail "could not create a private quarantine scan directory"
  /bin/chmod 700 "$scan_dir" \
    || { /bin/rm -rf "$scan_dir"; fail "could not secure the quarantine scan directory"; }
  scan_output="$scan_dir/xattr.out"
  scan_error="$scan_dir/xattr.err"
  if ! /usr/bin/xattr -lr "$PACKAGE_ROOT" >"$scan_output" 2>"$scan_error"; then
    /bin/rm -rf "$scan_dir"
    fail "could not read extended attributes for the complete $PACKAGE_KIND package; check ownership and permissions"
  fi
  if /usr/bin/grep -F 'com.apple.quarantine:' "$scan_output" >/dev/null; then
    QUARANTINE_PRESENT=1
  else
    QUARANTINE_PRESENT=0
  fi
  /bin/rm -rf "$scan_dir"
}

remove_quarantine() {
  /usr/bin/xattr -dr com.apple.quarantine "$PACKAGE_ROOT"
  scan_quarantine
  [[ "$QUARANTINE_PRESENT" -eq 0 ]] \
    || fail "macOS quarantine remains on part of the verified $PACKAGE_KIND package"
  echo "Removed com.apple.quarantine only from: $PACKAGE_ROOT"
  echo "Gatekeeper remains enabled; com.apple.provenance and unrelated metadata were preserved."
}

case "$MODE" in
  --check)
    scan_quarantine
    if [[ "$QUARANTINE_PRESENT" -ne 0 ]]; then
      echo "macOS quarantine is present on Codex Skin Plugin." >&2
      echo "After explicit approval, run: $0 --confirm-remove-plugin-quarantine" >&2
      exit 2
    fi
    echo "Codex Skin Plugin manifest and quarantine check passed."
    ;;
  --confirm-remove-plugin-quarantine)
    remove_quarantine
    ;;
  --prompt)
    scan_quarantine
    if [[ "$QUARANTINE_PRESENT" -eq 0 ]]; then
      echo "Codex Skin Plugin manifest and quarantine check passed."
      exit 0
    fi
    response="$(PACKAGE_ROOT="$PACKAGE_ROOT" PACKAGE_KIND="$PACKAGE_KIND" /usr/bin/osascript <<'APPLESCRIPT' 2>/dev/null || true
set packageRoot to system attribute "PACKAGE_ROOT"
set packageKind to system attribute "PACKAGE_KIND"
set promptText to "Codex Skin Plugin 已通过 " & packageKind & " 精确清单校验。macOS 为下载包添加了隔离标记。是否只移除以下已验证目录中的 com.apple.quarantine？\n\n" & packageRoot & "\n\nGatekeeper 会保持开启，不会修改 ChatGPT.app。"
button returned of (display dialog promptText buttons {"取消", "仅解除此下载包隔离"} default button "仅解除此下载包隔离" cancel button "取消" with icon caution)
APPLESCRIPT
)"
    [[ "$response" == "仅解除此下载包隔离" ]] || fail "user cancelled quarantine removal"
    remove_quarantine
    ;;
  *)
    fail "unknown option: $MODE"
    ;;
esac
