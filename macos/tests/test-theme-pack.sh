#!/bin/bash

set -euo pipefail

ROOT="$(cd "$(/usr/bin/dirname "$0")/.." && pwd -P)"
NODE="${NODE:-/Applications/ChatGPT.app/Contents/Resources/cua_node/bin/node}"
PACK_TOOL="$ROOT/scripts/theme-pack.mjs"
SHARE_TOOL="$ROOT/scripts/share-theme-macos.sh"
SWITCH_TOOL="$ROOT/scripts/switch-theme-macos.sh"

[ -x "$NODE" ] || { printf 'ChatGPT.app bundled Node.js was not found: %s\n' "$NODE" >&2; exit 1; }
[ -f "$PACK_TOOL" ] || { printf 'Theme package tool was not found: %s\n' "$PACK_TOOL" >&2; exit 1; }
[ -x "$SHARE_TOOL" ] || { printf 'Theme sharing wrapper is not executable: %s\n' "$SHARE_TOOL" >&2; exit 1; }
/bin/bash -n "$SHARE_TOOL"

TMP="$(/usr/bin/mktemp -d /tmp/codex-skin-theme-pack-tests.XXXXXX)"
trap '/bin/rm -rf "$TMP"' EXIT
TEST_HOME="$TMP/home"
ACTIVE_THEME="$TMP/active-theme"
THEMES_ROOT="$TMP/theme-library"
PACKAGE="$TMP/shareable-theme.codexskin"
PACKAGE_WITHOUT_ATTRIBUTION="$TMP/shareable-theme-without-attribution.codexskin"
PRIVATE_SENTINEL='PRIVATE_AI_RATIONALE_DO_NOT_SHARE_73f4d4'
PRIVATE_PATH='/Users/private-user/Secret/commission-source.psd'
COPYRIGHT_SENTINEL='PRIVATE-COPYRIGHT-SENTINEL'
PRIVACY_NOTICE='分享包包含 createdAt、source 项目与版本、主题/包 ID、内容与包 SHA-256、主题中的可见文字、配色与布局、重编码后的图片，以及可选的 author/license。不会包含聊天记录、AI rationale、本机路径、访问令牌、日志或备份。像素重编码只移除文件元数据，不会遮盖图片中可见的文字、人脸或秘密；分享前请自行检查画面内容。'
/bin/mkdir -p "$ACTIVE_THEME" "$TEST_HOME/Desktop"

fail_test() {
  printf 'Theme package test failed: %s\n' "$*" >&2
  exit 1
}

json_field() {
  "$NODE" -e '
    const value = JSON.parse(process.argv[1]);
    const result = process.argv[2].split(".").reduce((current, key) => current?.[key], value);
    if (result === undefined) process.exit(2);
    process.stdout.write(typeof result === "string" ? result : JSON.stringify(result));
  ' "$1" "$2"
}

file_sha256() {
  "$NODE" -e '
    const crypto = require("node:crypto");
    const fs = require("node:fs");
    process.stdout.write(crypto.createHash("sha256").update(fs.readFileSync(process.argv[1])).digest("hex"));
  ' "$1"
}

expect_failure() {
  local label="$1"
  local expected="$2"
  shift 2
  local log="$TMP/${label}.log"
  if "$@" >"$log" 2>&1; then
    fail_test "$label unexpectedly succeeded"
  fi
  /usr/bin/grep -Fqi "$expected" "$log" \
    || fail_test "$label failed without the expected diagnostic '$expected': $(/bin/cat "$log")"
}

# Prepare an active theme carrying fields that must never enter a shared package.
/bin/cp "$ROOT/assets/portal-hero.png" "$ACTIVE_THEME/background.png"
/usr/bin/sips --setProperty copyright "$COPYRIGHT_SENTINEL" "$ACTIVE_THEME/background.png" >/dev/null \
  || fail_test "could not embed the metadata regression sentinel"
"$NODE" "$ROOT/scripts/write-theme.mjs" custom --output-dir "$ACTIVE_THEME" \
  --image background.png --name '可分享主题' --tagline '分享外观，不分享私密对话。' \
  --quote 'SHARE THE LOOK' --accent '#118844' --secondary '#167f91' --highlight '#663399' >/dev/null
"$NODE" -e '
  const fs = require("node:fs");
  const file = process.argv[1];
  const value = JSON.parse(fs.readFileSync(file, "utf8"));
  value.ai = { rationale: process.argv[2], mood: "private", previewId: "private-preview" };
  value.privateSource = { absolutePath: process.argv[3], bearerToken: "never-export-this-token" };
  fs.writeFileSync(file, `${JSON.stringify(value, null, 2)}\n`, { mode: 0o600 });
' "$ACTIVE_THEME/theme.json" "$PRIVATE_SENTINEL" "$PRIVATE_PATH"

ACTIVE_THEME_BEFORE="$(file_sha256 "$ACTIVE_THEME/theme.json")"
ACTIVE_ART_BEFORE="$(file_sha256 "$ACTIVE_THEME/background.png")"

# Exercise the data-only engine directly so the isolated test does not depend on
# the locally installed app's signature or touch a real user state directory.
/bin/ln -s "$TMP/lock-target-must-not-be-touched" "$TMP/.theme-mutation.lock"
expect_failure unsafe-mutation-lock 'mutation lock is unsafe' \
  "$NODE" "$PACK_TOOL" export --theme-dir "$ACTIVE_THEME" --output "$PACKAGE"
[ ! -e "$TMP/lock-target-must-not-be-touched" ] || fail_test "unsafe lock handling touched its symlink target"
/bin/rm "$TMP/.theme-mutation.lock"

/bin/sleep 1 &
LOCK_HOLDER_PID=$!
/usr/bin/shlock -f "$TMP/.theme-mutation.lock" -p "$LOCK_HOLDER_PID" \
  || fail_test "could not prepare the cross-process mutation lock test"
EXPORT_JSON="$("$NODE" "$PACK_TOOL" export --theme-dir "$ACTIVE_THEME" --output "$PACKAGE" \
  --author 'Theme Tester' --license 'CC-BY-4.0')"
wait "$LOCK_HOLDER_PID" 2>/dev/null || true
[ "$(json_field "$EXPORT_JSON" action)" = "export" ] || fail_test "export did not report its action"
[ -f "$PACKAGE" ] || fail_test "export did not create a .codexskin package"
[ "$(json_field "$EXPORT_JSON" privacyNotice)" = "$PRIVACY_NOTICE" ] \
  || fail_test "export privacy notice is incomplete or ambiguous"
[ ! -e "$TMP/.theme-mutation.lock" ] || fail_test "export left its mutation lock behind"

"$NODE" -e '
  const value = JSON.parse(process.argv[1]);
  const expected = ["name", "brandSubtitle", "tagline", "workTagline", "projectPrefix", "projectLabel", "statusText", "quote", "author", "license"];
  if (JSON.stringify(Object.keys(value.sharedText)) !== JSON.stringify(expected)) process.exit(1);
  if (value.sharedText.author !== "Theme Tester" || value.sharedText.license !== "CC-BY-4.0") process.exit(1);
' "$EXPORT_JSON" || fail_test "export did not list every shared text field"

if /usr/bin/grep -Fq "$PRIVATE_SENTINEL" "$PACKAGE" || \
   /usr/bin/grep -Fq "$PRIVATE_PATH" "$PACKAGE" || \
   /usr/bin/grep -Fq 'never-export-this-token' "$PACKAGE"; then
  fail_test "private AI rationale, source paths, or tokens leaked into the package"
fi

EXPORTED_ARTWORK="$TMP/exported-artwork.jpg"
"$NODE" -e '
  const fs = require("node:fs");
  const value = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
  fs.writeFileSync(process.argv[2], Buffer.from(value.artwork.data, "base64"));
' "$PACKAGE" "$EXPORTED_ARTWORK"
METADATA_REPORT="$(/usr/bin/sips -g copyright -g artist -g make -g model -g software "$EXPORTED_ARTWORK")"
if printf '%s\n' "$METADATA_REPORT" | /usr/bin/grep -Fq "$COPYRIGHT_SENTINEL"; then
  fail_test "embedded copyright metadata survived the pixel-only artwork export"
fi

# Attribution fields are optional and omitted values remain visible as null in
# the explicit list of text fields that will be shared.
NO_ATTRIBUTION_EXPORT="$("$NODE" "$PACK_TOOL" export --theme-dir "$ACTIVE_THEME" --output "$PACKAGE_WITHOUT_ATTRIBUTION")"
NO_ATTRIBUTION_INSPECT="$("$NODE" "$PACK_TOOL" inspect --input "$PACKAGE_WITHOUT_ATTRIBUTION")"
[ "$(json_field "$NO_ATTRIBUTION_INSPECT" sharedText.author)" = "null" ] \
  || fail_test "author was not optional"
[ "$(json_field "$NO_ATTRIBUTION_INSPECT" sharedText.license)" = "null" ] \
  || fail_test "license was not optional"

INSPECT_JSON="$("$NODE" "$PACK_TOOL" inspect --input "$PACKAGE")"
PACKAGE_SHA="$(json_field "$INSPECT_JSON" packageSha256)"
FINGERPRINT="$(json_field "$INSPECT_JSON" fingerprint)"
PACKAGE_ID="$(json_field "$INSPECT_JSON" packageId)"
[ "$PACKAGE_SHA" = "$(file_sha256 "$PACKAGE")" ] || fail_test "inspect returned the wrong package SHA-256"
[ "$PACKAGE_ID" = "shared-${FINGERPRINT:0:16}" ] || fail_test "package ID is not bound to its content fingerprint"
[ "$(json_field "$INSPECT_JSON" artwork.width)" -gt 0 ] || fail_test "inspect did not decode the artwork"
[ "$(json_field "$INSPECT_JSON" privacyNotice)" = "$PRIVACY_NOTICE" ] \
  || fail_test "inspect privacy notice is incomplete or ambiguous"
"$NODE" -e '
  const value = JSON.parse(process.argv[1]);
  const expected = ["name", "brandSubtitle", "tagline", "workTagline", "projectPrefix", "projectLabel", "statusText", "quote", "author", "license"];
  if (JSON.stringify(Object.keys(value.sharedText)) !== JSON.stringify(expected)) process.exit(1);
' "$INSPECT_JSON" || fail_test "inspect did not list every shared text field"

# A syntactically valid but incorrect confirmation hash must not install anything.
expect_failure wrong-sha 'confirmation does not match' \
  "$NODE" "$PACK_TOOL" import --input "$PACKAGE" --themes-root "$THEMES_ROOT" \
  --expected-sha256 '0000000000000000000000000000000000000000000000000000000000000000'
[ ! -e "$THEMES_ROOT/$PACKAGE_ID" ] || fail_test "wrong-SHA import created a theme"

# Reject ZIP containers, symlinked packages, tampering, unsafe IDs, and low contrast.
"$NODE" -e 'require("node:fs").writeFileSync(process.argv[1], Buffer.concat([Buffer.from("PK\\x03\\x04"), Buffer.alloc(64)]))' "$TMP/zip.codexskin"
expect_failure zip-magic 'ZIP-based themes are not supported' \
  "$NODE" "$PACK_TOOL" inspect --input "$TMP/zip.codexskin"

/bin/ln -s "$PACKAGE" "$TMP/symlink.codexskin"
expect_failure symlink-inspect 'regular file' \
  "$NODE" "$PACK_TOOL" inspect --input "$TMP/symlink.codexskin"
expect_failure symlink-import 'regular file' \
  "$NODE" "$PACK_TOOL" import --input "$TMP/symlink.codexskin" \
    --themes-root "$THEMES_ROOT" --expected-sha256 "$PACKAGE_SHA"

"$NODE" -e '
  const fs = require("node:fs");
  const value = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
  value.theme.tagline = "tampered after export";
  fs.writeFileSync(process.argv[2], JSON.stringify(value));
' "$PACKAGE" "$TMP/tampered.codexskin"
expect_failure tampered 'fingerprint does not match' \
  "$NODE" "$PACK_TOOL" inspect --input "$TMP/tampered.codexskin"

"$NODE" -e '
  const fs = require("node:fs");
  const value = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
  value.theme.modes.light.text = value.theme.modes.light.panel;
  fs.writeFileSync(process.argv[2], JSON.stringify(value));
' "$PACKAGE" "$TMP/low-contrast.codexskin"
expect_failure low-contrast 'contrast must be at least' \
  "$NODE" "$PACK_TOOL" inspect --input "$TMP/low-contrast.codexskin"

"$NODE" -e '
  const fs = require("node:fs");
  const value = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
  value.packageId = "../../escape";
  fs.writeFileSync(process.argv[2], JSON.stringify(value));
' "$PACKAGE" "$TMP/traversal-id.codexskin"
expect_failure traversal-package 'ID does not match' \
  "$NODE" "$PACK_TOOL" inspect --input "$TMP/traversal-id.codexskin"
expect_failure traversal-switch 'Theme ID must use lower-case letters' \
  env HOME="$TEST_HOME" /bin/bash "$SWITCH_TOOL" --id '../escape' --no-apply

# Required envelope/theme structure is strict. Imported files must not silently
# acquire fallback text, palettes, layout, or density values.
"$NODE" -e '
  const fs = require("node:fs");
  const value = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
  delete value.source;
  fs.writeFileSync(process.argv[2], JSON.stringify(value));
' "$PACKAGE" "$TMP/missing-envelope-field.codexskin"
expect_failure missing-envelope-field 'missing required fields: source' \
  "$NODE" "$PACK_TOOL" inspect --input "$TMP/missing-envelope-field.codexskin"

"$NODE" -e '
  const fs = require("node:fs");
  const value = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
  delete value.theme.name;
  fs.writeFileSync(process.argv[2], JSON.stringify(value));
' "$PACKAGE" "$TMP/missing-name.codexskin"
expect_failure missing-name 'missing required fields: name' \
  "$NODE" "$PACK_TOOL" inspect --input "$TMP/missing-name.codexskin"

"$NODE" -e '
  const fs = require("node:fs");
  const value = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
  value.theme.name = "";
  value.name = "";
  fs.writeFileSync(process.argv[2], JSON.stringify(value));
' "$PACKAGE" "$TMP/empty-name.codexskin"
expect_failure empty-name 'theme.name is required' \
  "$NODE" "$PACK_TOOL" inspect --input "$TMP/empty-name.codexskin"

for required_mode in light dark; do
  "$NODE" -e '
    const fs = require("node:fs");
    const value = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
    delete value.theme.modes[process.argv[3]];
    fs.writeFileSync(process.argv[2], JSON.stringify(value));
  ' "$PACKAGE" "$TMP/missing-$required_mode.codexskin" "$required_mode"
  expect_failure "missing-$required_mode" "missing required fields: $required_mode" \
    "$NODE" "$PACK_TOOL" inspect --input "$TMP/missing-$required_mode.codexskin"
done

"$NODE" -e '
  const fs = require("node:fs");
  const value = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
  value.theme.modes.light = null;
  fs.writeFileSync(process.argv[2], JSON.stringify(value));
' "$PACKAGE" "$TMP/null-light.codexskin"
expect_failure null-light 'theme.modes.light must be an object' \
  "$NODE" "$PACK_TOOL" inspect --input "$TMP/null-light.codexskin"

"$NODE" -e '
  const fs = require("node:fs");
  const value = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
  delete value.theme.design;
  fs.writeFileSync(process.argv[2], JSON.stringify(value));
' "$PACKAGE" "$TMP/missing-design.codexskin"
expect_failure missing-design 'missing required fields: design' \
  "$NODE" "$PACK_TOOL" inspect --input "$TMP/missing-design.codexskin"

"$NODE" -e '
  const fs = require("node:fs");
  const value = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
  value.theme.design.density = "ultra-secret";
  fs.writeFileSync(process.argv[2], JSON.stringify(value));
' "$PACKAGE" "$TMP/invalid-density.codexskin"
expect_failure invalid-density 'density must be compact, balanced, or airy' \
  "$NODE" "$PACK_TOOL" inspect --input "$TMP/invalid-density.codexskin"

# Import is library-only: the active theme must remain byte-for-byte unchanged.
IMPORT_JSON="$("$NODE" "$PACK_TOOL" import --input "$PACKAGE" --themes-root "$THEMES_ROOT" \
  --expected-sha256 "$PACKAGE_SHA")"
[ "$(json_field "$IMPORT_JSON" action)" = "import" ] || fail_test "import did not report its action"
[ "$(json_field "$IMPORT_JSON" fingerprint)" = "$FINGERPRINT" ] || fail_test "imported fingerprint changed"
DESTINATION="$(json_field "$IMPORT_JSON" destination)"
THEMES_ROOT_REAL="$(cd "$THEMES_ROOT" && pwd -P)"
[ "$DESTINATION" = "$THEMES_ROOT_REAL/$PACKAGE_ID" ] || fail_test "theme was installed outside the controlled library"
[ -f "$DESTINATION/theme.json" ] && [ -f "$DESTINATION/artwork.jpg" ] \
  || fail_test "imported theme is incomplete"
[ "$(file_sha256 "$ACTIVE_THEME/theme.json")" = "$ACTIVE_THEME_BEFORE" ] \
  || fail_test "import unexpectedly changed the active theme manifest"
[ "$(file_sha256 "$ACTIVE_THEME/background.png")" = "$ACTIVE_ART_BEFORE" ] \
  || fail_test "import unexpectedly changed active artwork"
if /usr/bin/grep -R -Fq "$PRIVATE_SENTINEL" "$DESTINATION"; then
  fail_test "private AI rationale was reconstructed in the imported theme"
fi

PAYLOAD_JSON="$("$NODE" "$ROOT/scripts/injector.mjs" --check-payload --theme-dir "$DESTINATION")"
[ "$(json_field "$PAYLOAD_JSON" pass)" = "true" ] || fail_test "imported theme failed injector payload validation"
"$NODE" -e '
  const fs = require("node:fs");
  const manifest = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
  if (manifest.packageSha256 !== process.argv[2] || manifest.contentSha256 !== process.argv[3]) process.exit(1);
' "$DESTINATION/share-manifest.json" "$PACKAGE_SHA" "$FINGERPRINT" \
  || fail_test "installed share manifest does not bind package and content hashes"

# Re-importing identical content is safe and idempotent.
SECOND_IMPORT_JSON="$("$NODE" "$PACK_TOOL" import --input "$PACKAGE" --themes-root "$THEMES_ROOT" \
  --expected-sha256 "$PACKAGE_SHA")"
[ "$(json_field "$SECOND_IMPORT_JSON" alreadyInstalled)" = "true" ] \
  || fail_test "second import was not reported as already installed"
[ "$(file_sha256 "$ACTIVE_THEME/theme.json")" = "$ACTIVE_THEME_BEFORE" ] \
  || fail_test "idempotent import changed the active theme"

# A matching share-manifest is not sufficient for idempotence: verify the actual
# installed artwork and theme bytes before reporting alreadyInstalled.
/bin/cp "$DESTINATION/artwork.jpg" "$TMP/original-installed-artwork.jpg"
"$NODE" -e 'require("node:fs").appendFileSync(process.argv[1], "x")' "$DESTINATION/artwork.jpg"
expect_failure tampered-installed-artwork 'different content' \
  "$NODE" "$PACK_TOOL" import --input "$PACKAGE" --themes-root "$THEMES_ROOT" \
    --expected-sha256 "$PACKAGE_SHA"
REPAIR_ART_JSON="$("$NODE" "$PACK_TOOL" import --input "$PACKAGE" --themes-root "$THEMES_ROOT" \
  --expected-sha256 "$PACKAGE_SHA" --replace)"
[ "$(json_field "$REPAIR_ART_JSON" replaced)" = "true" ] \
  || fail_test "replace did not repair modified installed artwork"
[ "$(file_sha256 "$DESTINATION/artwork.jpg")" = "$(file_sha256 "$TMP/original-installed-artwork.jpg")" ] \
  || fail_test "replace did not restore installed artwork"

"$NODE" -e '
  const fs = require("node:fs");
  const file = process.argv[1];
  const value = JSON.parse(fs.readFileSync(file, "utf8"));
  value.tagline = "modified locally while manifest stayed unchanged";
  fs.writeFileSync(file, JSON.stringify(value));
' "$DESTINATION/theme.json"
expect_failure tampered-installed-theme 'different content' \
  "$NODE" "$PACK_TOOL" import --input "$PACKAGE" --themes-root "$THEMES_ROOT" \
    --expected-sha256 "$PACKAGE_SHA"
REPAIR_THEME_JSON="$("$NODE" "$PACK_TOOL" import --input "$PACKAGE" --themes-root "$THEMES_ROOT" \
  --expected-sha256 "$PACKAGE_SHA" --replace)"
[ "$(json_field "$REPAIR_THEME_JSON" replaced)" = "true" ] \
  || fail_test "replace did not repair modified installed theme"
[ ! -e "$TMP/.theme-mutation.lock" ] || fail_test "import left its mutation lock behind"

printf 'PASS: theme package round-trip, embedded metadata stripping, strict schema, privacy disclosure, explicit SHA confirmation, locked library-only import, tamper defenses, path safety, contrast, verified idempotence, and replacement.\n'
