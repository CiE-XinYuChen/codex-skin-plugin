#!/bin/bash

set -euo pipefail

ROOT="$(cd "$(/usr/bin/dirname "$0")/.." && pwd -P)"
NODE="${NODE:-/Applications/ChatGPT.app/Contents/Resources/cua_node/bin/node}"
[ -x "$NODE" ] || { printf 'ChatGPT.app bundled Node.js was not found: %s\n' "$NODE" >&2; exit 1; }

TMP="$(/usr/bin/mktemp -d /tmp/codex-skin-protocol-tests.XXXXXX)"
trap '/bin/rm -rf "$TMP"' EXIT
TEST_HOME="$TMP/home"
STATE_ROOT="$TEST_HOME/Library/Application Support/CodexSkinPlugin"
THEME_DIR="$STATE_ROOT/theme"
LIBRARY_DIR="$STATE_ROOT/themes/shared-deadbeefdeadbeef"
IMAGES_DIR="$STATE_ROOT/images"
MALICIOUS_THEME=$'Night | bash="/bin/bash" param1="-c" param2="touch /private/tmp/codex-skin-injected" \'quoted\' \\slash\nsecond line'
MALICIOUS_IMAGE=$'danger | "quoted" \'single\\slash.png'
CONTROL_IMAGE=$'newline-payload\n.png'

/bin/mkdir -p "$THEME_DIR" "$LIBRARY_DIR" "$IMAGES_DIR"
"$NODE" -e '
  const fs = require("node:fs");
  const value = { schemaVersion: 1, id: "shared-deadbeefdeadbeef", name: process.argv[3], image: "artwork.jpg" };
  for (const directory of [process.argv[1], process.argv[2]]) {
    fs.writeFileSync(`${directory}/theme.json`, `${JSON.stringify(value)}\n`);
  }
' "$THEME_DIR" "$LIBRARY_DIR" "$MALICIOUS_THEME"
/usr/bin/printf 'image\n' > "$IMAGES_DIR/$MALICIOUS_IMAGE"
/usr/bin/printf 'image\n' > "$IMAGES_DIR/$CONTROL_IMAGE"

MENU_OUTPUT="$(HOME="$TEST_HOME" CODEX_SKIN_PLUGIN_ENGINE="$ROOT" /bin/bash "$ROOT/menubar/codex_skin_plugin.10s.sh")"
STATUS_JSON="$(HOME="$TEST_HOME" /bin/bash "$ROOT/scripts/status-codex-skin-plugin-macos.sh" --json)"

CONTROL_ENGINE="$TMP/engine-with-tab"$'\t'"suffix"
/bin/mkdir -p "$CONTROL_ENGINE"
/bin/ln -s "$ROOT/scripts" "$CONTROL_ENGINE/scripts"
CONTROL_PATH_OUTPUT="$(HOME="$TEST_HOME" CODEX_SKIN_PLUGIN_ENGINE="$CONTROL_ENGINE" \
  /bin/bash "$ROOT/menubar/codex_skin_plugin.10s.sh")"
[ "$CONTROL_PATH_OUTPUT" = $'Skin ?\n---\nUnsafe engine path' ] \
  || { printf 'Protocol safety test failed: control-character engine path was accepted.\n' >&2; exit 1; }

"$NODE" -e '
  const output = process.argv[1];
  const expectedImage = process.argv[2];
  const status = JSON.parse(process.argv[3]);
  for (const line of output.split("\n")) {
    const separator = line.indexOf("|");
    if (separator < 0) continue;
    if (line.indexOf("|", separator + 1) >= 0) throw new Error(`SwiftBar line contains a second metadata separator: ${line}`);
    const display = line.slice(0, separator);
    const metadata = line.slice(separator + 1);
    if (/["\x27\\\r\n]/u.test(display)) throw new Error(`SwiftBar display text was not sanitized: ${display}`);
    if (
      metadata.includes("touch /private/tmp/codex-skin-injected")
      || metadata.includes(`param1="-c"`)
      || metadata.includes(`bash="/bin/bash"`)
    ) {
      throw new Error(`Untrusted theme text became executable SwiftBar metadata: ${metadata}`);
    }
  }
  const imageLine = output.split("\n").find((line) => line.includes(`param1="--from-library-token"`));
  if (!imageLine) throw new Error("Safe image token menu entry is missing.");
  const token = imageLine.match(/param2="([A-Za-z0-9_-]+)"/)?.[1];
  if (!token || Buffer.from(token, "base64url").toString("utf8") !== expectedImage) {
    throw new Error("SwiftBar image token did not round-trip to the original basename.");
  }
  if (output.includes("newline-payload")) throw new Error("A control-character filename entered the SwiftBar protocol.");
  if (typeof status.themeName !== "string" || /[\r\n]/u.test(status.themeName)) {
    throw new Error("Status JSON did not safely encode the external theme name.");
  }
' "$MENU_OUTPUT" "$MALICIOUS_IMAGE" "$STATUS_JSON"

for script in \
  "$ROOT/scripts/apply-from-menubar-macos.sh" \
  "$ROOT/scripts/load-image-theme-macos.sh" \
  "$ROOT/scripts/switch-theme-macos.sh"; do
  if /usr/bin/grep -F '/usr/bin/osascript -e "' "$script" >/dev/null; then
    printf 'Protocol safety test failed: AppleScript source still interpolates shell text: %s\n' "$script" >&2
    exit 1
  fi
  /usr/bin/grep -F "<<'APPLESCRIPT'" "$script" >/dev/null \
    || { printf 'Protocol safety test failed: fixed AppleScript heredoc missing: %s\n' "$script" >&2; exit 1; }
done

if /usr/bin/grep -R -n '/usr/bin/python3\|python3' \
  "$ROOT/menubar" \
  "$ROOT/scripts/status-codex-skin-plugin-macos.sh" \
  "$ROOT/scripts/load-image-theme-macos.sh" >/dev/null; then
  printf 'Protocol safety test failed: runtime menu/status/image code still requires Python.\n' >&2
  exit 1
fi

printf 'PASS: untrusted theme text cannot inject SwiftBar metadata or AppleScript source, safe image tokens round-trip, and runtime UI parsing has no Python dependency.\n'
