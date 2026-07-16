#!/bin/bash

set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
VERSION="$(/usr/bin/tr -d '[:space:]' < "$ROOT/VERSION")"
RELEASE_DIR="$ROOT/release"
ARCHIVE="$RELEASE_DIR/codex-skin-plugin-macos-v$VERSION.zip"
TMP="$(/usr/bin/mktemp -d /tmp/codex-skin-plugin-release.XXXXXX)"
trap '/bin/rm -rf "$TMP"' EXIT

[ "$#" -eq 0 ] || { printf 'build-release.sh does not accept test-bypass arguments.\n' >&2; exit 1; }
"$ROOT/tests/run-tests.sh"

/bin/mkdir -p "$TMP/codex-skin-plugin" "$RELEASE_DIR"
/usr/bin/rsync -a \
  --exclude '.git/' \
  --exclude '.DS_Store' \
  --exclude 'release/' \
  --exclude 'ai-designer/node_modules/' \
  "$ROOT/" "$TMP/codex-skin-plugin/"
/bin/chmod 755 "$TMP/codex-skin-plugin"/*.command
/bin/chmod 755 "$TMP/codex-skin-plugin"/scripts/*.sh "$TMP/codex-skin-plugin"/tests/*.sh
/usr/bin/xattr -cr "$TMP/codex-skin-plugin"
/usr/bin/find "$TMP/codex-skin-plugin" -type f \( -name '.DS_Store' -o -name '._*' \) -delete
"$TMP/codex-skin-plugin/scripts/write-release-manifest.sh" "$TMP/codex-skin-plugin" >/dev/null
"$TMP/codex-skin-plugin/scripts/verify-release-manifest.sh" "$TMP/codex-skin-plugin" >/dev/null
/bin/rm -f "$ARCHIVE"
COPYFILE_DISABLE=1 /usr/bin/ditto -c -k --keepParent --norsrc --noextattr "$TMP/codex-skin-plugin" "$ARCHIVE"

ZIP_CHECK="$TMP/zip-check"
/bin/mkdir -p "$ZIP_CHECK"
/usr/bin/ditto -x -k "$ARCHIVE" "$ZIP_CHECK"
[ "$(/usr/bin/find "$ZIP_CHECK" -mindepth 1 -maxdepth 1 -print | /usr/bin/wc -l | /usr/bin/awk '{$1=$1;print}')" = "1" ] \
  || { printf 'Release ZIP must contain exactly one top-level directory.\n' >&2; exit 1; }
ZIP_ROOT="$ZIP_CHECK/codex-skin-plugin"
[ -d "$ZIP_ROOT" ] && [ ! -L "$ZIP_ROOT" ] \
  || { printf 'Release ZIP top-level directory is invalid.\n' >&2; exit 1; }
"$ZIP_ROOT/scripts/verify-release-manifest.sh" "$ZIP_ROOT" >/dev/null
NODE="${NODE:-/Applications/ChatGPT.app/Contents/Resources/cua_node/bin/node}" \
  "$ZIP_ROOT/tests/run-tests.sh" --package-mode
SHA256="$(/usr/bin/shasum -a 256 "$ARCHIVE" | /usr/bin/awk '{print $1}')"
/usr/bin/printf '%s  %s\n' "$SHA256" "$(basename "$ARCHIVE")" > "$RELEASE_DIR/SHA256SUMS.txt"
/usr/bin/printf 'Created %s\nSHA-256 %s\n' "$ARCHIVE" "$SHA256"
