#!/bin/bash

# Dynamically load one pure image as the active theme.
# Hot-applies when CDP is already open (fast).

set -euo pipefail
. "$(cd "$(dirname "$0")" && pwd -P)/common-macos.sh"

IMAGE=""
THEME_NAME=""
FROM_LIBRARY=""
FROM_LIBRARY_TOKEN=""
APPLY_NOW="true"

while [ "$#" -gt 0 ]; do
  case "$1" in
    --file) IMAGE="${2:-}"; shift 2 ;;
    --from-library) FROM_LIBRARY="${2:-}"; shift 2 ;;
    --from-library-token) FROM_LIBRARY_TOKEN="${2:-}"; shift 2 ;;
    --name) THEME_NAME="${2:-}"; shift 2 ;;
    --no-apply) APPLY_NOW="false"; shift ;;
    *) fail "Unknown argument: $1" ;;
  esac
done

[ -z "$FROM_LIBRARY" ] || [ -z "$FROM_LIBRARY_TOKEN" ] \
  || fail "Pass only one of --from-library or --from-library-token."
ensure_node_runtime
if [ -n "$FROM_LIBRARY_TOKEN" ]; then
  case "$FROM_LIBRARY_TOKEN" in *[!A-Za-z0-9_-]*|'') fail "Library image token is invalid." ;; esac
  [ "${#FROM_LIBRARY_TOKEN}" -le 1024 ] || fail "Library image token is too long."
  FROM_LIBRARY="$("$NODE" -e '
    const token = process.argv[1];
    const decoded = Buffer.from(token, "base64url");
    if (decoded.toString("base64url") !== token) process.exit(1);
    const value = new TextDecoder("utf-8", { fatal: true }).decode(decoded);
    if (!value || /[\u0000-\u001f\u007f]/u.test(value)) process.exit(1);
    process.stdout.write(value);
  ' "$FROM_LIBRARY_TOKEN")" || fail "Library image token could not be decoded safely."
fi

ensure_state_root
IMAGES_DIR="$STATE_ROOT/images"
THEMES_ROOT="$STATE_ROOT/themes"
for controlled_dir in "$IMAGES_DIR" "$THEMES_ROOT"; do
  [ ! -L "$controlled_dir" ] || fail "Controlled theme path must not be a symbolic link: $controlled_dir"
  /bin/mkdir -p "$controlled_dir"
  [ -d "$controlled_dir" ] && [ ! -L "$controlled_dir" ] \
    || fail "Controlled theme path is not a regular directory: $controlled_dir"
  /bin/chmod 700 "$controlled_dir"
done

if [ -n "$FROM_LIBRARY" ]; then
  [ "$FROM_LIBRARY" = "$(/usr/bin/basename "$FROM_LIBRARY")" ] \
    || fail "Library image name must not contain a path."
  IMAGE="$IMAGES_DIR/$FROM_LIBRARY"
fi

[ -n "$IMAGE" ] || fail "Pass --file <image> or --from-library <name-in-images-dir>"
[ -f "$IMAGE" ] && [ ! -L "$IMAGE" ] || fail "Image not found or is a symbolic link: $IMAGE"

case "$IMAGE" in
  *.png|*.PNG|*.jpg|*.JPG|*.jpeg|*.JPEG|*.webp|*.WEBP|*.heic|*.HEIC|*.tif|*.tiff|*.TIF|*.TIFF) ;;
  *) fail "Unsupported image type: $IMAGE" ;;
esac

SOURCE_BYTES="$(/usr/bin/stat -f '%z' "$IMAGE")"
[ "$SOURCE_BYTES" -le 52428800 ] || fail "Image larger than 50 MB."

if [ -z "$THEME_NAME" ]; then
  base="$(/usr/bin/basename "$IMAGE")"
  THEME_NAME="${base%.*}"
fi
THEME_NAME="$(printf '%s' "$THEME_NAME" | /usr/bin/tr -d '\n' | /usr/bin/cut -c1-80)"
[ -n "$THEME_NAME" ] || THEME_NAME="我的主题"

theme_id="img-$(/bin/date '+%Y%m%d%H%M%S')-$$"

progress() {
  printf '%s\n' "$*" >&2
  /usr/bin/osascript - "$*" <<'APPLESCRIPT' >/dev/null 2>&1 || true
on run argv
  display notification (item 1 of argv) with title "Codex Skin Plugin"
end run
APPLESCRIPT
}

progress "Loading image..."

# Node was resolved before decoding any optional SwiftBar library token.
acquire_theme_mutation_lock 30
WORK_DIR="$STATE_ROOT/.theme-image-$$-$(/bin/date '+%s')"
cleanup_load_image() {
  /bin/rm -rf "$WORK_DIR" 2>/dev/null || true
  release_theme_mutation_lock
}
trap cleanup_load_image EXIT
trap 'exit 130' HUP INT TERM
[ ! -e "$WORK_DIR" ] && [ ! -L "$WORK_DIR" ] || fail "Temporary theme path already exists."
/bin/mkdir -m 700 "$WORK_DIR"

image_name="background.jpg"
temporary="$WORK_DIR/.${image_name}.tmp.jpg"
prepared="$WORK_DIR/$image_name"

# Prefer copying already-JPEG; sips only when needed (large PNG conversion is the slow part)
ext="$(printf '%s' "$IMAGE" | /usr/bin/tr '[:upper:]' '[:lower:]')"
case "$ext" in
  *.jpg|*.jpeg)
    /bin/cp -f "$IMAGE" "$prepared"
    /bin/chmod 600 "$prepared"
    ;;
  *)
    /usr/bin/sips -s format jpeg -s formatOptions 82 -Z 2400 "$IMAGE" --out "$temporary" >/dev/null \
      || fail "Could not convert image. Use PNG/JPEG/HEIC/TIFF/WebP."
    [ -s "$temporary" ] || fail "Converted image is empty."
    PREPARED_BYTES="$(/usr/bin/stat -f '%z' "$temporary")"
    [ "$PREPARED_BYTES" -le 16777216 ] || fail "Prepared image larger than 16 MB."
    /bin/mv -f "$temporary" "$prepared"
    /bin/chmod 600 "$prepared"
    ;;
esac

PREPARED_BYTES="$(/usr/bin/stat -f '%z' "$prepared")"
[ "$PREPARED_BYTES" -le 16777216 ] || fail "Prepared image larger than 16 MB."

"$NODE" "$SCRIPT_DIR/write-theme.mjs" custom \
  --output-dir "$WORK_DIR" --image "$image_name" \
  --name "$THEME_NAME" \
  --tagline "dynamic pure background" \
  --quote "MAKE SOMETHING WONDERFUL" \
  --accent "#E25563" --secondary "#F3A8AF" --highlight "#C93D4C" >/dev/null

"$NODE" "$INJECTOR" --check-payload --theme-dir "$WORK_DIR" >/dev/null \
  || fail "Prepared image theme failed validation."

lib_dir="$THEMES_ROOT/$theme_id"
[ ! -e "$lib_dir" ] && [ ! -L "$lib_dir" ] || fail "Theme library destination already exists."
/bin/mkdir -m 700 "$lib_dir"
/bin/cp "$WORK_DIR/$image_name" "$WORK_DIR/theme.json" "$lib_dir/"
/bin/chmod 600 "$lib_dir/"* 2>/dev/null || true

activate_prepared_theme "$WORK_DIR"

dest_lib_img="$IMAGES_DIR/$(/usr/bin/basename "$IMAGE")"
src_dir="$(cd "$(dirname "$IMAGE")" && pwd -P)"
img_dir="$(cd "$IMAGES_DIR" && pwd -P)"
if [ "$src_dir/$(/usr/bin/basename "$IMAGE")" != "$img_dir/$(/usr/bin/basename "$IMAGE")" ]; then
  /bin/cp -f "$IMAGE" "$dest_lib_img" 2>/dev/null || true
fi

if [ "$APPLY_NOW" != "true" ]; then
  progress "Ready: ${THEME_NAME} (not applied)"
  exit 0
fi

PORT=9341
if [ -f "$STATE_PATH" ]; then
  PORT="$(state_cdp_port)" || fail "The saved CDP port is invalid; image theme was prepared but not applied."
fi

progress "Hot reapply..."
if hot_reapply_theme "$PORT" 8000; then
  progress "Done: ${THEME_NAME}"
  exit 0
fi

progress "CDP not ready, full start..."
if CODEX_SKIN_THEME_LOCK_HELD=1 \
  "$SCRIPT_DIR/start-codex-skin-plugin-macos.sh" --port "$PORT" --prompt-restart; then
  progress "Done: ${THEME_NAME}"
  exit 0
fi

/usr/bin/osascript -e 'display alert "Codex Skin Plugin" message "Image saved but inject failed. Click Apply Skin."' >/dev/null 2>&1 || true
exit 1
