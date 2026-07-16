#!/bin/bash

set -euo pipefail
. "$(cd "$(dirname "$0")" && pwd -P)/common-macos.sh"

IMAGE=""
THEME_NAME=""
TAGLINE=""
QUOTE=""
ACCENT="#7cff46"
SECONDARY="#36d7e8"
HIGHLIGHT="#642a8c"
APPLY_NOW="true"
RESET_DEMO="false"

while [ "$#" -gt 0 ]; do
  case "$1" in
    --image) IMAGE="${2:-}"; shift 2 ;;
    --name) THEME_NAME="${2:-}"; shift 2 ;;
    --tagline) TAGLINE="${2:-}"; shift 2 ;;
    --quote) QUOTE="${2:-}"; shift 2 ;;
    --accent) ACCENT="${2:-}"; shift 2 ;;
    --secondary) SECONDARY="${2:-}"; shift 2 ;;
    --highlight) HIGHLIGHT="${2:-}"; shift 2 ;;
    --no-apply) APPLY_NOW="false"; shift ;;
    --reset-demo) RESET_DEMO="true"; shift ;;
    *) fail "Unknown customize argument: $1" ;;
  esac
done

discover_codex_app
require_macos_runtime
ensure_state_root

if [ "$RESET_DEMO" != "true" ]; then
  if [ -z "$IMAGE" ]; then
    IMAGE="$(/usr/bin/osascript -e 'POSIX path of (choose file with prompt "选择一张主题图片（建议横向、宽度 2000px 以上）" of type {"public.image"})')" \
      || fail "Image selection was cancelled."
  fi
  [ -f "$IMAGE" ] && [ ! -L "$IMAGE" ] || fail "Selected image does not exist or is a symbolic link: $IMAGE"
  SOURCE_BYTES="$(/usr/bin/stat -f '%z' "$IMAGE")"
  [ "$SOURCE_BYTES" -le 52428800 ] || fail "Selected image is larger than 50 MB. Choose a smaller file."

  if [ -z "$THEME_NAME" ]; then
    THEME_NAME="$(/usr/bin/osascript -e 'text returned of (display dialog "给这套主题起个名字" default answer "我的 Codex Skin Plugin" buttons {"取消", "继续"} default button "继续")')" \
      || fail "Theme setup was cancelled."
  fi
  if [ -z "$TAGLINE" ]; then TAGLINE="把喜欢的画面变成可交互的 Codex 工作台。"; fi
  if [ -z "$QUOTE" ]; then QUOTE="MAKE SOMETHING WONDERFUL"; fi
fi

acquire_theme_mutation_lock 30
PREPARED_DIR="$STATE_ROOT/.theme-custom-$$-$(/bin/date '+%s')"
cleanup_customize() {
  /bin/rm -rf "$PREPARED_DIR" 2>/dev/null || true
  release_theme_mutation_lock
}
trap cleanup_customize EXIT
trap 'exit 130' HUP INT TERM
[ ! -e "$PREPARED_DIR" ] && [ ! -L "$PREPARED_DIR" ] \
  || fail "Temporary theme path already exists."
/bin/mkdir -m 700 "$PREPARED_DIR"

if [ "$RESET_DEMO" = "true" ]; then
  BUNDLED_MANIFEST="$PROJECT_ROOT/assets/theme.json"
  [ -f "$BUNDLED_MANIFEST" ] && [ ! -L "$BUNDLED_MANIFEST" ] \
    || fail "Bundled theme manifest is missing or unsafe."
  image_name="$("$NODE" -e '
    const fs = require("node:fs");
    const path = require("node:path");
    const value = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
    if (typeof value.image !== "string" || value.image !== path.basename(value.image) ||
        !/\.(?:png|jpe?g|webp)$/i.test(value.image)) process.exit(1);
    process.stdout.write(value.image);
  ' "$BUNDLED_MANIFEST")" || fail "Bundled theme artwork name is invalid."
  [ -f "$PROJECT_ROOT/assets/$image_name" ] && [ ! -L "$PROJECT_ROOT/assets/$image_name" ] \
    || fail "Bundled theme artwork is missing or unsafe."
  /bin/cp "$BUNDLED_MANIFEST" "$PREPARED_DIR/theme.json"
  /bin/cp "$PROJECT_ROOT/assets/$image_name" "$PREPARED_DIR/$image_name"
  /bin/chmod 600 "$PREPARED_DIR/theme.json" "$PREPARED_DIR/$image_name"
else
  image_name="background-$(/bin/date '+%Y%m%d-%H%M%S')-$$.jpg"
  temporary="$PREPARED_DIR/.${image_name}.tmp.jpg"
  prepared="$PREPARED_DIR/$image_name"
  /usr/bin/sips -s format jpeg -s formatOptions 84 -Z 3200 "$IMAGE" --out "$temporary" >/dev/null \
    || fail "macOS could not convert the selected image. Use PNG, JPEG, HEIC, TIFF, or WebP."
  [ -s "$temporary" ] || fail "The converted image is empty."
  PREPARED_BYTES="$(/usr/bin/stat -f '%z' "$temporary")"
  [ "$PREPARED_BYTES" -le 16777216 ] || fail "The prepared image is larger than 16 MB. Choose a simpler or smaller image."
  /bin/mv -f "$temporary" "$prepared"
  /bin/chmod 600 "$prepared"

  "$NODE" "$SCRIPT_DIR/write-theme.mjs" custom \
    --output-dir "$PREPARED_DIR" --image "$image_name" \
    --name "$THEME_NAME" --tagline "$TAGLINE" --quote "$QUOTE" \
    --accent "$ACCENT" --secondary "$SECONDARY" --highlight "$HIGHLIGHT"
fi

activate_prepared_theme "$PREPARED_DIR"

if [ "$APPLY_NOW" = "true" ]; then
  CODEX_SKIN_THEME_LOCK_HELD=1 \
    "$SCRIPT_DIR/start-codex-skin-plugin-macos.sh" --port 9341 --prompt-restart
fi

printf 'Codex Skin Plugin theme is ready.\n'
