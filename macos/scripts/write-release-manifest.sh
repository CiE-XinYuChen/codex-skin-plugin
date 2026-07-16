#!/bin/bash

set -euo pipefail
ROOT="${1:-$(cd "$(dirname "$0")/.." && pwd -P)}"
OUTPUT="${2:-$ROOT/RELEASE_MANIFEST.sha256}"
[ -d "$ROOT" ] && [ ! -L "$ROOT" ] \
  || { printf 'Invalid or unsafe Codex Skin Plugin release root: %s\n' "$ROOT" >&2; exit 1; }
case "$OUTPUT" in
  "$ROOT"/*) ;;
  *) printf 'Release manifest output must stay inside its release root: %s\n' "$OUTPUT" >&2; exit 1 ;;
esac

temporary="$(/usr/bin/mktemp "${TMPDIR:-/tmp}/codex-skin-manifest.XXXXXX")"
trap '/bin/rm -f "$temporary"' EXIT
(
  cd "$ROOT"
  /usr/bin/find . -type f \
    ! -path './ai-designer/node_modules/*' \
    ! -path './release/*' \
    ! -path './RELEASE_MANIFEST.sha256' \
    ! -name '.DS_Store' \
    -print | LC_ALL=C /usr/bin/sort | while IFS= read -r file; do
      /usr/bin/shasum -a 256 "$file"
    done
) > "$temporary"
/bin/mv "$temporary" "$OUTPUT"
/bin/chmod 600 "$OUTPUT"
printf 'Wrote release manifest: %s\n' "$OUTPUT"
