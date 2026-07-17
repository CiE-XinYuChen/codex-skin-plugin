#!/bin/bash

set -euo pipefail
umask 077

ROOT="$(cd "$(/usr/bin/dirname "$0")/.." && pwd -P)"
VERSION="$(/usr/bin/tr -d '[:space:]' < "$ROOT/VERSION")"
OUTPUT="${1:-$ROOT/release/Codex-Skin-Plugin-Installer-$VERSION-unsigned.zip}"
TMP="$(/usr/bin/mktemp -d /private/tmp/codex-skin-installer-build.XXXXXX)"
trap '/bin/rm -rf "$TMP"' EXIT

[ "$#" -le 1 ] || {
  /usr/bin/printf 'Usage: %s [output-unsigned-zip]\n' "$0" >&2
  exit 2
}
case "$OUTPUT" in /*) ;; *) OUTPUT="$(pwd -P)/$OUTPUT" ;; esac
case "$OUTPUT" in *.zip) ;; *) /usr/bin/printf 'Output must end in .zip\n' >&2; exit 2 ;; esac

PLUGIN_ZIP="$TMP/codex-skin-plugin-v$VERSION.zip"
PLUGIN_EXTRACT="$TMP/plugin-extract"
APP="$TMP/Codex Skin Plugin Installer.app"
CONTENTS="$APP/Contents"
MACOS_DIR="$CONTENTS/MacOS"
RESOURCES="$CONTENTS/Resources"
EXECUTABLE="$MACOS_DIR/CodexSkinPluginInstaller"
MARKETPLACE_ROOT="$PLUGIN_EXTRACT/Codex Skin Plugin"

"$ROOT/scripts/build-plugin-release.sh" "$PLUGIN_ZIP"
/bin/mkdir -p "$PLUGIN_EXTRACT"
/usr/bin/ditto -x -k "$PLUGIN_ZIP" "$PLUGIN_EXTRACT"
[ -d "$MARKETPLACE_ROOT" ] && [ ! -L "$MARKETPLACE_ROOT" ] \
  || { /usr/bin/printf 'Built plugin marketplace is missing or unsafe.\n' >&2; exit 1; }
[ "$(/usr/bin/find "$PLUGIN_EXTRACT" -mindepth 1 -maxdepth 1 -print | /usr/bin/wc -l | /usr/bin/awk '{$1=$1;print}')" = "1" ] \
  || { /usr/bin/printf 'Built plugin ZIP must contain exactly one top-level directory.\n' >&2; exit 1; }

/bin/mkdir -p "$MACOS_DIR" "$RESOURCES/marketplace"
SDK="$(/usr/bin/xcrun --sdk macosx --show-sdk-path)"
CLANG="$(/usr/bin/xcrun --find clang)"
"$CLANG" \
  -fobjc-arc -Os -Wall -Wextra \
  -mmacosx-version-min=13.0 \
  -arch arm64 -arch x86_64 \
  -isysroot "$SDK" \
  "$ROOT/installer/CodexSkinPluginInstaller.m" \
  -framework AppKit -framework Foundation \
  -o "$EXECUTABLE"

/usr/bin/plutil -create xml1 "$CONTENTS/Info.plist"
/usr/bin/plutil -insert CFBundleDevelopmentRegion -string en "$CONTENTS/Info.plist"
/usr/bin/plutil -insert CFBundleDisplayName -string "Codex Skin Plugin Installer" "$CONTENTS/Info.plist"
/usr/bin/plutil -insert CFBundleExecutable -string CodexSkinPluginInstaller "$CONTENTS/Info.plist"
/usr/bin/plutil -insert CFBundleIdentifier -string com.cie.xinyuchen.codex-skin-plugin.installer "$CONTENTS/Info.plist"
/usr/bin/plutil -insert CFBundleInfoDictionaryVersion -string 6.0 "$CONTENTS/Info.plist"
/usr/bin/plutil -insert CFBundleName -string "Codex Skin Plugin Installer" "$CONTENTS/Info.plist"
/usr/bin/plutil -insert CFBundlePackageType -string APPL "$CONTENTS/Info.plist"
/usr/bin/plutil -insert CFBundleShortVersionString -string "$VERSION" "$CONTENTS/Info.plist"
/usr/bin/plutil -insert CFBundleVersion -string "$VERSION" "$CONTENTS/Info.plist"
/usr/bin/plutil -insert LSApplicationCategoryType -string public.app-category.utilities "$CONTENTS/Info.plist"
/usr/bin/plutil -insert LSMinimumSystemVersion -string 13.0 "$CONTENTS/Info.plist"
/usr/bin/plutil -insert NSHighResolutionCapable -bool YES "$CONTENTS/Info.plist"
/usr/bin/plutil -insert NSHumanReadableCopyright -string "Copyright © 2026 CiE-XinYuChen. MIT License." "$CONTENTS/Info.plist"
/usr/bin/plutil -insert NSPrincipalClass -string NSApplication "$CONTENTS/Info.plist"

/bin/cp "$ROOT/installer/install-plugin-macos.sh" "$RESOURCES/install-plugin-macos.sh"
/usr/bin/ditto --norsrc "$MARKETPLACE_ROOT" "$RESOURCES/marketplace"
/bin/chmod 755 "$EXECUTABLE" "$RESOURCES/install-plugin-macos.sh"
/usr/bin/xattr -cr "$APP"
/usr/bin/find "$APP" -type f \( -name '.DS_Store' -o -name '._*' \) -delete

/usr/bin/lipo "$EXECUTABLE" -verify_arch arm64
/usr/bin/lipo "$EXECUTABLE" -verify_arch x86_64
[ "$(/usr/bin/plutil -extract CFBundleIdentifier raw -o - "$CONTENTS/Info.plist")" = \
  "com.cie.xinyuchen.codex-skin-plugin.installer" ]
[ "$(/usr/bin/plutil -extract CFBundleShortVersionString raw -o - "$CONTENTS/Info.plist")" = "$VERSION" ]
[ -z "$(/usr/bin/find "$APP" -type l -print -quit)" ] \
  || { /usr/bin/printf 'Unsigned installer app must not contain symbolic links.\n' >&2; exit 1; }

APP_MARKETPLACE="$RESOURCES/marketplace"
APP_PLUGIN="$APP_MARKETPLACE/plugins/codex-skin-plugin"
APP_ENGINE="$APP_PLUGIN/engine"
"$APP_ENGINE/scripts/verify-release-manifest.sh" "$APP_ENGINE" "$APP_ENGINE/RELEASE_MANIFEST.sha256" >/dev/null
"$APP_ENGINE/scripts/verify-release-manifest.sh" "$APP_PLUGIN" "$APP_PLUGIN/RELEASE_MANIFEST.sha256" >/dev/null
"$APP_ENGINE/scripts/verify-release-manifest.sh" "$APP_MARKETPLACE" "$APP_MARKETPLACE/RELEASE_MANIFEST.sha256" >/dev/null

INSTALL_TEST_HOME="$TMP/installer-test-home"
INSTALL_TEST_OUTPUT="$TMP/installer-test-output.txt"
/bin/mkdir -p "$INSTALL_TEST_HOME"
/bin/chmod 700 "$INSTALL_TEST_HOME"
/bin/mkdir -p "$INSTALL_TEST_HOME/.codex"
/usr/bin/printf 'model = "gpt-5"\n\n[desktop]\nappearanceTheme = "system"\n' \
  > "$INSTALL_TEST_HOME/.codex/config.toml"
CODEX_SKIN_INSTALLER_NONINTERACTIVE=1 \
CODEX_SKIN_INSTALLER_TEST_HOME="$INSTALL_TEST_HOME" \
  "$EXECUTABLE" > "$INSTALL_TEST_OUTPUT"
/usr/bin/grep -Fqx "PLUGIN_ID=codex-skin-plugin@codex-skin-plugin-local" "$INSTALL_TEST_OUTPUT"
/usr/bin/grep -Fqx "PLUGIN_VERSION=$VERSION" "$INSTALL_TEST_OUTPUT"
/usr/bin/grep -Fqx \
  "DEEP_LINK=codex://plugins/install/codex-skin-plugin?marketplace=codex-skin-plugin-local" \
  "$INSTALL_TEST_OUTPUT"
TEST_ENGINE_PARENT="$(cd "$INSTALL_TEST_HOME/.codex" && pwd -P)"
/usr/bin/grep -Fqx "ENGINE_ROOT=$TEST_ENGINE_PARENT/codex-skin-plugin" \
  "$INSTALL_TEST_OUTPUT"
/usr/bin/grep -Fqx \
  "START_SCRIPT=$TEST_ENGINE_PARENT/codex-skin-plugin/scripts/start-codex-skin-plugin-macos.sh" \
  "$INSTALL_TEST_OUTPUT"
TEST_INSTALLED_PLUGIN="$INSTALL_TEST_HOME/.codex/plugins/cache/codex-skin-plugin-local/codex-skin-plugin/$VERSION"
[ -d "$TEST_INSTALLED_PLUGIN" ] && [ ! -L "$TEST_INSTALLED_PLUGIN" ] \
  || { /usr/bin/printf 'Native installer did not create the expected plugin cache.\n' >&2; exit 1; }
"$TEST_INSTALLED_PLUGIN/engine/scripts/verify-release-manifest.sh" \
  "$TEST_INSTALLED_PLUGIN/engine" "$TEST_INSTALLED_PLUGIN/engine/RELEASE_MANIFEST.sha256" >/dev/null
"$TEST_INSTALLED_PLUGIN/engine/scripts/verify-release-manifest.sh" \
  "$TEST_INSTALLED_PLUGIN" "$TEST_INSTALLED_PLUGIN/RELEASE_MANIFEST.sha256" >/dev/null
TEST_INSTALLED_ENGINE="$TEST_ENGINE_PARENT/codex-skin-plugin"
[ -d "$TEST_INSTALLED_ENGINE" ] && [ ! -L "$TEST_INSTALLED_ENGINE" ] \
  || { /usr/bin/printf 'Native installer did not deploy the expected theme engine.\n' >&2; exit 1; }
"$TEST_INSTALLED_ENGINE/scripts/verify-release-manifest.sh" \
  "$TEST_INSTALLED_ENGINE" "$TEST_INSTALLED_ENGINE/RELEASE_MANIFEST.sha256" >/dev/null
[ -x "$TEST_INSTALLED_ENGINE/scripts/start-codex-skin-plugin-macos.sh" ] \
  || { /usr/bin/printf 'Native installer did not deploy the theme-engine launcher.\n' >&2; exit 1; }
[ -x "$INSTALL_TEST_HOME/Desktop/Codex Skin Plugin.command" ] \
  || { /usr/bin/printf 'Native installer did not create the recovery launcher.\n' >&2; exit 1; }

/bin/mkdir -p "$(/usr/bin/dirname "$OUTPUT")"
/bin/rm -f "$OUTPUT" "$OUTPUT.sha256"
COPYFILE_DISABLE=1 /usr/bin/ditto -c -k --keepParent --norsrc --noextattr "$APP" "$OUTPUT"

VERIFY_ROOT="$TMP/verify-app"
/bin/mkdir -p "$VERIFY_ROOT"
/usr/bin/ditto -x -k "$OUTPUT" "$VERIFY_ROOT"
VERIFY_APP="$VERIFY_ROOT/Codex Skin Plugin Installer.app"
[ -d "$VERIFY_APP" ] && [ ! -L "$VERIFY_APP" ] \
  || { /usr/bin/printf 'Unsigned installer ZIP did not preserve the app bundle.\n' >&2; exit 1; }
/usr/bin/lipo "$VERIFY_APP/Contents/MacOS/CodexSkinPluginInstaller" -verify_arch arm64
/usr/bin/lipo "$VERIFY_APP/Contents/MacOS/CodexSkinPluginInstaller" -verify_arch x86_64
/bin/bash -n "$VERIFY_APP/Contents/Resources/install-plugin-macos.sh"

SHA256="$(/usr/bin/shasum -a 256 "$OUTPUT" | /usr/bin/awk '{print $1}')"
/usr/bin/printf '%s  %s\n' "$SHA256" "$(basename "$OUTPUT")" > "$OUTPUT.sha256"
/bin/chmod 644 "$OUTPUT" "$OUTPUT.sha256"
/usr/bin/printf 'Created %s\nSHA-256 %s\n' "$OUTPUT" "$SHA256"
