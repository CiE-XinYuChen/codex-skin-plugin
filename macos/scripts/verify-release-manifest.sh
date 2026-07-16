#!/bin/bash

set -euo pipefail

ROOT="${1:-$(cd "$(dirname "$0")/.." && pwd -P)}"
MANIFEST="${2:-$ROOT/RELEASE_MANIFEST.sha256}"
[ -d "$ROOT" ] && [ ! -L "$ROOT" ] || { printf 'Release root is missing or unsafe: %s\n' "$ROOT" >&2; exit 1; }
[ -f "$MANIFEST" ] && [ ! -L "$MANIFEST" ] || { printf 'Release manifest is missing or unsafe: %s\n' "$MANIFEST" >&2; exit 1; }
case "$MANIFEST" in
  "$ROOT"/*) MANIFEST_REL="./${MANIFEST#"$ROOT"/}" ;;
  *) printf 'Release manifest must stay inside its release root.\n' >&2; exit 1 ;;
esac

TMP="$(/usr/bin/mktemp -d "${TMPDIR:-/tmp}/codex-skin-manifest-check.XXXXXX")"
trap '/bin/rm -rf "$TMP"' EXIT
EXPECTED="$TMP/expected"
ACTUAL="$TMP/actual"
INVENTORY="$TMP/inventory.nul"

if /usr/bin/grep -Ev '^[0-9a-f]{64}  \./[^[:cntrl:]]+$' "$MANIFEST" > "$TMP/invalid"; then
  printf 'Release manifest contains malformed entries.\n' >&2
  exit 1
fi

/usr/bin/sed -E 's/^[0-9a-f]{64}  //' "$MANIFEST" > "$EXPECTED"
[ -s "$EXPECTED" ] || { printf 'Release manifest is empty.\n' >&2; exit 1; }
while IFS= read -r relative; do
  case "$relative" in
    ./*) ;;
    *) printf 'Release manifest path is not relative: %s\n' "$relative" >&2; exit 1 ;;
  esac
  case "/${relative#./}/" in
    */../*|*/./*) printf 'Release manifest path escapes its root: %s\n' "$relative" >&2; exit 1 ;;
  esac
  [ "$relative" != "$MANIFEST_REL" ] \
    || { printf 'Release manifest must not hash itself.\n' >&2; exit 1; }
done < "$EXPECTED"

if [ -n "$(LC_ALL=C /usr/bin/sort "$EXPECTED" | /usr/bin/uniq -d)" ]; then
  printf 'Release manifest contains duplicate paths.\n' >&2
  exit 1
fi

: > "$ACTUAL"
if ! /usr/bin/find "$ROOT" ! -type d -print0 > "$INVENTORY"; then
  printf 'Release inventory traversal failed; refusing an incomplete manifest check.\n' >&2
  exit 1
fi
while IFS= read -r -d '' entry; do
  [ "$entry" != "$MANIFEST" ] || continue
  relative=".${entry#"$ROOT"}"
  case "$relative" in
    *$'\n'*|*$'\r'*|*$'\t'*) printf 'Release contains a filename with control characters.\n' >&2; exit 1 ;;
  esac
  if [ -L "$entry" ] || [ ! -f "$entry" ]; then
    printf 'Release contains a symlink or non-regular file: %s\n' "$relative" >&2
    exit 1
  fi
  printf '%s\n' "$relative" >> "$ACTUAL"
done < "$INVENTORY"

LC_ALL=C /usr/bin/sort -o "$ACTUAL" "$ACTUAL"
LC_ALL=C /usr/bin/sort -o "$EXPECTED" "$EXPECTED"
/usr/bin/cmp -s "$EXPECTED" "$ACTUAL" || {
  printf 'Release file set does not exactly match its manifest.\n' >&2
  /usr/bin/diff -u "$EXPECTED" "$ACTUAL" >&2 || true
  exit 1
}

(
  cd "$ROOT"
  /usr/bin/shasum -a 256 -c "$MANIFEST" >/dev/null
) || { printf 'Release manifest checksum verification failed.\n' >&2; exit 1; }

printf 'Release manifest and exact file set verified: %s\n' "$ROOT"
