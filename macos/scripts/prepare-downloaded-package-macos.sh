#!/bin/bash

set -euo pipefail
. "$(cd "$(/usr/bin/dirname "$0")" && pwd -P)/common-macos.sh"

MODE="check"
while [ "$#" -gt 0 ]; do
  case "$1" in
    --check) MODE="check"; shift ;;
    --prompt) MODE="prompt"; shift ;;
    --confirm-remove-project-quarantine) MODE="confirmed"; shift ;;
    *) fail "Unknown downloaded-package preparation argument: $1" ;;
  esac
done

QUARANTINE_PRESENT=0
scan_quarantine() {
  local scan_dir scan_output scan_error
  scan_dir="$(/usr/bin/mktemp -d "${TMPDIR:-/tmp}/codex-skin-xattr-scan.XXXXXX")" \
    || fail "Could not create a private quarantine scan directory."
  /bin/chmod 700 "$scan_dir" \
    || { /bin/rm -rf "$scan_dir"; fail "Could not secure the quarantine scan directory."; }
  scan_output="$scan_dir/xattr.out"
  scan_error="$scan_dir/xattr.err"
  if ! /usr/bin/xattr -lr "$PROJECT_ROOT" >"$scan_output" 2>"$scan_error"; then
    /bin/rm -rf "$scan_dir"
    fail "Could not read extended attributes for the complete package. Check ownership and permissions; no quarantine attributes were changed."
  fi
  if /usr/bin/grep -F 'com.apple.quarantine:' "$scan_output" >/dev/null; then
    QUARANTINE_PRESENT=1
  else
    QUARANTINE_PRESENT=0
  fi
  /bin/rm -rf "$scan_dir"
}

verify_package() {
  [ -f "$PROJECT_ROOT/VERSION" ] || fail "Package VERSION is missing."
  [ -f "$PROJECT_ROOT/assets/theme.json" ] || fail "Package theme payload is missing."
  [ -f "$PROJECT_ROOT/scripts/injector.mjs" ] || fail "Package injector is missing."
  [ -f "$PROJECT_ROOT/scripts/install-codex-skin-plugin-macos.sh" ] || fail "Package installer is missing."
  if [ -f "$PROJECT_ROOT/RELEASE_MANIFEST.sha256" ]; then
    "$PROJECT_ROOT/scripts/verify-release-manifest.sh" "$PROJECT_ROOT" "$PROJECT_ROOT/RELEASE_MANIFEST.sha256" >/dev/null \
      || fail "Release manifest verification failed. Download a fresh package from the trusted source."
  fi
}

verify_package
scan_quarantine
if [ "$QUARANTINE_PRESENT" -eq 0 ]; then
  printf 'No com.apple.quarantine attributes were found under %s.\n' "$PROJECT_ROOT"
  exit 0
fi

[ -f "$PROJECT_ROOT/RELEASE_MANIFEST.sha256" ] \
  || fail "A quarantined download must include RELEASE_MANIFEST.sha256. Download a fresh package from the trusted source."

if [ "$MODE" = "check" ]; then
  printf 'This downloaded Codex Skin Plugin package is quarantined: %s\n' "$PROJECT_ROOT" >&2
  printf 'Verify its source, then rerun with --prompt or --confirm-remove-project-quarantine.\n' >&2
  exit 2
fi

if [ "$MODE" = "prompt" ]; then
  if ! /usr/bin/osascript <<EOF >/dev/null
display dialog "macOS 已为这个互联网下载包添加隔离标记。已校验 Codex Skin Plugin 包内清单。是否只移除该项目目录内的 com.apple.quarantine，以便运行安装脚本？\n\n不会关闭 Gatekeeper，也不会修改其他文件。" buttons {"取消", "仅解除此项目隔离"} default button "仅解除此项目隔离" with title "Codex Skin Plugin"
EOF
  then
    fail "Quarantine removal was cancelled. You can also right-click the installer and choose Open, or use System Settings > Privacy & Security > Open Anyway."
  fi
fi

/usr/bin/xattr -dr com.apple.quarantine "$PROJECT_ROOT"
scan_quarantine
if [ "$QUARANTINE_PRESENT" -ne 0 ]; then
  fail "Some quarantine attributes remain under the project directory. Check ownership and permissions, then try again."
fi
printf 'Removed com.apple.quarantine only from %s. Gatekeeper remains enabled.\n' "$PROJECT_ROOT"
