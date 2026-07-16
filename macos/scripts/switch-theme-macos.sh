#!/bin/bash

# Switch to a theme pack under themes/<id>/ — hot path when CDP is live.

set -euo pipefail
. "$(cd "$(dirname "$0")" && pwd -P)/common-macos.sh"

THEME_ID=""
APPLY_NOW="true"
while [ "$#" -gt 0 ]; do
  case "$1" in
    --id) THEME_ID="${2:-}"; shift 2 ;;
    --no-apply) APPLY_NOW="false"; shift ;;
    *) fail "Unknown argument: $1" ;;
  esac
done

[ -n "$THEME_ID" ] || fail "Usage: switch-theme-macos.sh --id <theme-id>"
case "$THEME_ID" in
  *[!a-z0-9-]*|''|-*|*-) fail "Theme ID must use lower-case letters, numbers, and internal hyphens only." ;;
esac
[ "${#THEME_ID}" -le 64 ] || fail "Theme ID must be 64 characters or fewer."

ensure_state_root
THEMES_ROOT="$STATE_ROOT/themes"
SRC="$THEMES_ROOT/$THEME_ID"

[ ! -L "$THEMES_ROOT" ] || fail "Theme library must not be a symbolic link."
/bin/mkdir -p "$THEMES_ROOT"
/bin/chmod 700 "$THEMES_ROOT"
[ -d "$SRC" ] && [ ! -L "$SRC" ] || fail "Theme not found or unsafe: $THEME_ID"
[ -f "$SRC/theme.json" ] && [ ! -L "$SRC/theme.json" ] || fail "theme.json missing or unsafe in $THEME_ID"

progress() {
  printf '%s\n' "$*" >&2
  /usr/bin/osascript - "$*" <<'APPLESCRIPT' >/dev/null 2>&1 || true
on run argv
  display notification (item 1 of argv) with title "Codex Skin Plugin"
end run
APPLESCRIPT
}

progress "Switching..."

ensure_node_runtime
[ -f "$INJECTOR" ] || fail "Theme validator is missing: $INJECTOR"
PAYLOAD_JSON="$("$NODE" "$INJECTOR" --check-payload --theme-dir "$SRC")" \
  || fail "Theme validation failed: $THEME_ID"
IMAGE_NAME="$("$NODE" -e '
  const fs = require("node:fs");
  const value = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
  if (typeof value.image !== "string" || value.image !== require("node:path").basename(value.image) ||
      !/\.(?:png|jpe?g|webp)$/i.test(value.image)) process.exit(1);
  process.stdout.write(value.image);
' "$SRC/theme.json")" || fail "Theme artwork name is invalid."
[ -f "$SRC/$IMAGE_NAME" ] && [ ! -L "$SRC/$IMAGE_NAME" ] || fail "Theme artwork is missing or unsafe."

acquire_theme_mutation_lock 30
PREPARED="$STATE_ROOT/.theme-switch-$THEME_ID-$$"
DISPLACED="$STATE_ROOT/.theme-previous-$$"
[ ! -e "$PREPARED" ] && [ ! -L "$PREPARED" ] || fail "Temporary theme path already exists."
[ ! -e "$DISPLACED" ] && [ ! -L "$DISPLACED" ] || fail "Theme backup path already exists."

restore_on_failure() {
  status="$?"
  /bin/rm -rf "$PREPARED" 2>/dev/null || true
  if [ "$status" -ne 0 ] && [ -d "$DISPLACED" ] && [ ! -e "$THEME_DIR" ]; then
    /bin/mv "$DISPLACED" "$THEME_DIR" 2>/dev/null || true
  fi
  release_theme_mutation_lock
  exit "$status"
}
trap restore_on_failure EXIT HUP INT TERM

/bin/mkdir -m 700 "$PREPARED"
/bin/cp "$SRC/theme.json" "$PREPARED/theme.json"
/bin/cp "$SRC/$IMAGE_NAME" "$PREPARED/$IMAGE_NAME"
/bin/chmod 600 "$PREPARED/theme.json" "$PREPARED/$IMAGE_NAME"
if [ -e "$SRC/share-manifest.json" ] || [ -L "$SRC/share-manifest.json" ]; then
  [ -f "$SRC/share-manifest.json" ] && [ ! -L "$SRC/share-manifest.json" ] \
    || fail "Shared-theme provenance manifest is unsafe."
  [ "$(/usr/bin/stat -f '%z' "$SRC/share-manifest.json")" -le 131072 ] \
    || fail "Shared-theme provenance manifest is too large."
  "$NODE" -e 'JSON.parse(require("node:fs").readFileSync(process.argv[1], "utf8"))' "$SRC/share-manifest.json" \
    || fail "Shared-theme provenance manifest is invalid."
  /bin/cp "$SRC/share-manifest.json" "$PREPARED/share-manifest.json"
  /bin/chmod 600 "$PREPARED/share-manifest.json"
fi
"$NODE" "$INJECTOR" --check-payload --theme-dir "$PREPARED" >/dev/null \
  || fail "Prepared theme failed validation."

[ ! -L "$THEME_DIR" ] || fail "Active theme directory must not be a symbolic link."
if [ -e "$THEME_DIR" ]; then
  [ -d "$THEME_DIR" ] || fail "Active theme path is not a directory."
  /bin/mv "$THEME_DIR" "$DISPLACED"
fi
if ! "$NODE" -e 'require("node:fs").renameSync(process.argv[1], process.argv[2])' "$PREPARED" "$THEME_DIR"; then
  [ ! -e "$THEME_DIR" ] && [ -d "$DISPLACED" ] && /bin/mv "$DISPLACED" "$THEME_DIR" 2>/dev/null || true
  fail "Could not activate the prepared theme."
fi
/bin/rm -rf "$DISPLACED" 2>/dev/null || true
trap - EXIT HUP INT TERM

THEME_NAME="$("$NODE" -e 'const v=JSON.parse(process.argv[1]);process.stdout.write(typeof v.themeName==="string"?v.themeName:"")' "$PAYLOAD_JSON" 2>/dev/null || true)"
[ -n "$THEME_NAME" ] || THEME_NAME="$THEME_ID"

if [ "$APPLY_NOW" != "true" ]; then
  progress "Ready: ${THEME_NAME} (not applied)"
  release_theme_mutation_lock
  exit 0
fi

PORT=9341
if [ -f "$STATE_PATH" ]; then
  PORT="$(state_cdp_port)" || fail "The saved CDP port is invalid; theme was prepared but not applied."
fi

# Hot path: CDP already open → seconds, not tens of seconds
if hot_reapply_theme "$PORT" 8000; then
  progress "Done: ${THEME_NAME}"
  release_theme_mutation_lock
  exit 0
fi

# Cold path only when debug port is missing
progress "CDP not ready, full start..."
if CODEX_SKIN_THEME_LOCK_HELD=1 \
  "$SCRIPT_DIR/start-codex-skin-plugin-macos.sh" --port "$PORT" --prompt-restart; then
  progress "Done: ${THEME_NAME}"
  release_theme_mutation_lock
  exit 0
fi

/usr/bin/osascript -e 'display alert "Codex Skin Plugin" message "Theme switched but injection failed. Click Apply Skin."' >/dev/null 2>&1 || true
release_theme_mutation_lock
exit 1
