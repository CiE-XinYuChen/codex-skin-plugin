#!/bin/bash

set -euo pipefail
umask 077

fail() {
  /usr/bin/printf 'Remote signing failed: %s\n' "$*" >&2
  exit 1
}

[ "$#" -eq 6 ] || fail \
  "usage: $0 <work-root> <env-file> <identity-hash> <notary-profile> <unsigned-zip-name> <expected-sha256>"

WORK_ROOT="$1"
ENV_INPUT="$2"
IDENTITY="$3"
NOTARY_PROFILE="$4"
INPUT_NAME="$5"
EXPECTED_ZIP_SHA="$6"

[[ "$IDENTITY" =~ ^[0-9A-F]{40}$ ]] \
  || fail "identity must be a 40-character uppercase certificate hash"
[[ "$NOTARY_PROFILE" =~ ^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$ ]] \
  || fail "notary profile name is empty or unsafe"
[[ "$EXPECTED_ZIP_SHA" =~ ^[0-9a-f]{64}$ ]] \
  || fail "expected ZIP SHA-256 must be 64 lowercase hexadecimal characters"
case "$INPUT_NAME" in
  Codex-Skin-Plugin-Installer-*-unsigned.zip) ;;
  *) fail "unsigned ZIP name is unexpected" ;;
esac
case "$INPUT_NAME" in */*|*\\*) fail "unsigned ZIP name must be a basename" ;; esac

[ "$(/usr/bin/uname -s)" = "Darwin" ] || fail "macOS is required"
[ -d "$WORK_ROOT" ] && [ ! -L "$WORK_ROOT" ] || fail "work root is missing or unsafe"
WORK_ROOT_CANONICAL="$(cd "$WORK_ROOT" && pwd -P)"
[ "$WORK_ROOT_CANONICAL" = "$WORK_ROOT" ] || fail "work root must be a canonical absolute path"
[ "$(/usr/bin/stat -f '%Su' "$WORK_ROOT")" = "$(/usr/bin/id -un)" ] \
  || fail "work root must be owned by the current user"
[ "$(/usr/bin/stat -f '%Lp' "$WORK_ROOT")" = "700" ] \
  || fail "work root permissions must be 700"
[ "$(/bin/ls -lde "$WORK_ROOT" | /usr/bin/wc -l | /usr/bin/awk '{$1=$1;print}')" = "1" ] \
  || fail "work root must not have an extended ACL"

ENV_PARENT="$(cd "$(dirname "$ENV_INPUT")" && pwd -P)" \
  || fail "could not canonicalize the .env parent directory"
ENV_FILE="$ENV_PARENT/$(basename "$ENV_INPUT")"
[ "$ENV_FILE" = "$ENV_INPUT" ] || fail ".env path must be canonical"
[ -f "$ENV_FILE" ] && [ ! -L "$ENV_FILE" ] || fail ".env is missing or unsafe"
[ "$(/usr/bin/stat -f '%Su' "$ENV_FILE")" = "$(/usr/bin/id -un)" ] \
  || fail ".env must be owned by the current user"
[ "$(/usr/bin/stat -f '%l' "$ENV_FILE")" = "1" ] || fail ".env must have exactly one hard link"
case "$(/usr/bin/stat -f '%Lp' "$ENV_FILE")" in 400|600) ;; *) fail ".env permissions must be 400 or 600" ;; esac
[ "$(/bin/ls -lde "$ENV_FILE" | /usr/bin/wc -l | /usr/bin/awk '{$1=$1;print}')" = "1" ] \
  || fail ".env must not have an extended ACL"

env_dir="$(cd "$(dirname "$ENV_FILE")" && pwd -P)"
if repo_root="$(/usr/bin/git -C "$env_dir" rev-parse --show-toplevel 2>/dev/null)"; then
  env_relative="${ENV_FILE#"$repo_root"/}"
  if /usr/bin/git -C "$repo_root" ls-files --error-unmatch -- "$env_relative" >/dev/null 2>&1; then
    fail ".env is tracked by Git; remove it from the index before signing"
  fi
fi

INPUT_ZIP="$WORK_ROOT/$INPUT_NAME"
ARCHIVE_LIST="$WORK_ROOT/archive-entries.txt"
EXECUTABLE_LIST="$WORK_ROOT/executable-files.txt"
EXTRACT_ROOT="$WORK_ROOT/extracted"
APP="$EXTRACT_ROOT/Codex Skin Plugin Installer.app"
APP_EXECUTABLE="$APP/Contents/MacOS/CodexSkinPluginInstaller"
APP_MARKETPLACE="$APP/Contents/Resources/marketplace"
APP_PLUGIN="$APP_MARKETPLACE/plugins/codex-skin-plugin"
APP_ENGINE="$APP_PLUGIN/engine"
DMG_ROOT="$WORK_ROOT/dmg-root"
NOTARY_JSON="$WORK_ROOT/notary-submit.json"
NOTARY_LOG="$WORK_ROOT/notary-log.json"
MOUNT_POINT="$WORK_ROOT/mount"
APP_CERT_PREFIX="$WORK_ROOT/app-signer-cert-"
DMG_CERT_PREFIX="$WORK_ROOT/dmg-signer-cert-"
TEMP_KEYCHAIN="$WORK_ROOT/signing.keychain-db"
TEMP_KEYCHAIN_CREATED=0
MOUNTED=0

cleanup() {
  local status="$?"
  trap - EXIT HUP INT TERM
  if [ "$MOUNTED" -eq 1 ]; then
    /usr/bin/hdiutil detach "$MOUNT_POINT" >/dev/null 2>&1 || true
  fi
  if [ "$TEMP_KEYCHAIN_CREATED" -eq 1 ]; then
    /usr/bin/security delete-keychain "$TEMP_KEYCHAIN" >/dev/null 2>&1 \
      || /bin/rm -f "$TEMP_KEYCHAIN"
  fi
  P12_PASSWORD=""
  NOTARY_PASSWORD=""
  TEMP_KEYCHAIN_PASSWORD=""
  exit "$status"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

[ -f "$INPUT_ZIP" ] && [ ! -L "$INPUT_ZIP" ] || fail "input ZIP is missing or unsafe"
[ "$(/usr/bin/stat -f '%Su' "$INPUT_ZIP")" = "$(/usr/bin/id -un)" ] \
  || fail "input ZIP must be owned by the current user"
[ "$(/usr/bin/stat -f '%l' "$INPUT_ZIP")" = "1" ] || fail "input ZIP must have exactly one hard link"
[ "$(/usr/bin/stat -f '%Lp' "$INPUT_ZIP")" = "600" ] || fail "input ZIP permissions must be 600"

for path in "$ARCHIVE_LIST" "$EXECUTABLE_LIST" "$EXTRACT_ROOT" "$DMG_ROOT" "$NOTARY_JSON" "$NOTARY_LOG" "$MOUNT_POINT" "$TEMP_KEYCHAIN"; do
  [ ! -e "$path" ] && [ ! -L "$path" ] || fail "output path already exists or is unsafe: $path"
done

# Establish the independent artifact trust root before reading credentials,
# extracting the archive, or executing anything contained in it.
ACTUAL_ZIP_SHA="$(/usr/bin/shasum -a 256 "$INPUT_ZIP" | /usr/bin/awk '{print $1}')"
[ "$ACTUAL_ZIP_SHA" = "$EXPECTED_ZIP_SHA" ] \
  || fail "input ZIP does not match the independently supplied SHA-256"

/usr/bin/zipinfo -1 "$INPUT_ZIP" > "$ARCHIVE_LIST" \
  || fail "could not inspect ZIP entries"
[ -s "$ARCHIVE_LIST" ] || fail "input ZIP is empty"
while IFS= read -r entry; do
  case "$entry" in
    "Codex Skin Plugin Installer.app/"|"Codex Skin Plugin Installer.app/"*) ;;
    *) fail "ZIP contains an unexpected top-level entry" ;;
  esac
  case "$entry" in
    /*|..|../*|*/../*|*/..|*\\*) fail "ZIP contains an unsafe path" ;;
  esac
done < "$ARCHIVE_LIST"
for required_entry in \
  "Codex Skin Plugin Installer.app/Contents/Info.plist" \
  "Codex Skin Plugin Installer.app/Contents/MacOS/CodexSkinPluginInstaller" \
  "Codex Skin Plugin Installer.app/Contents/Resources/install-plugin-macos.sh" \
  "Codex Skin Plugin Installer.app/Contents/Resources/marketplace/RELEASE_MANIFEST.sha256"; do
  /usr/bin/grep -Fqx "$required_entry" "$ARCHIVE_LIST" \
    || fail "ZIP is missing a required installer entry: $required_entry"
done

/bin/mkdir -p "$EXTRACT_ROOT"
/usr/bin/ditto -x -k "$INPUT_ZIP" "$EXTRACT_ROOT"
if ! TOP_LEVEL_COUNT="$(/usr/bin/find "$EXTRACT_ROOT" -mindepth 1 -maxdepth 1 -print \
  | /usr/bin/wc -l | /usr/bin/awk '{$1=$1;print}')"; then
  fail "could not enumerate extracted top-level entries"
fi
[ "$TOP_LEVEL_COUNT" = "1" ] \
  || fail "input ZIP must contain exactly one top-level app"
[ -d "$APP" ] && [ ! -L "$APP" ] || fail "installer app bundle is missing or unsafe"
if ! SYMLINK_PATH="$(/usr/bin/find "$APP" -type l -print -quit)"; then
  fail "could not enumerate installer app symbolic links"
fi
if [ -n "$SYMLINK_PATH" ]; then
  fail "installer app contains a symbolic link"
fi
[ -f "$APP_EXECUTABLE" ] && [ ! -L "$APP_EXECUTABLE" ] && [ -x "$APP_EXECUTABLE" ] \
  || fail "installer executable is missing or unsafe"
/usr/bin/lipo "$APP_EXECUTABLE" -verify_arch arm64 \
  || fail "installer executable is missing arm64 support"
/usr/bin/lipo "$APP_EXECUTABLE" -verify_arch x86_64 \
  || fail "installer executable is missing x86_64 support"

BUNDLE_ID="$(/usr/bin/plutil -extract CFBundleIdentifier raw -o - "$APP/Contents/Info.plist")"
VERSION="$(/usr/bin/plutil -extract CFBundleShortVersionString raw -o - "$APP/Contents/Info.plist")"
[ "$BUNDLE_ID" = "com.cie.xinyuchen.codex-skin-plugin.installer" ] \
  || fail "installer bundle identifier is unexpected"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "installer version is malformed"
OUTPUT_DMG="$WORK_ROOT/Codex-Skin-Plugin-$VERSION-macOS-signed-notarized.dmg"
OUTPUT_SHA="$OUTPUT_DMG.sha256"
for path in "$OUTPUT_DMG" "$OUTPUT_SHA"; do
  [ ! -e "$path" ] && [ ! -L "$path" ] || fail "output path already exists or is unsafe: $path"
done

[ -f "$APP_ENGINE/scripts/verify-release-manifest.sh" ] \
  && [ ! -L "$APP_ENGINE/scripts/verify-release-manifest.sh" ] \
  && [ -x "$APP_ENGINE/scripts/verify-release-manifest.sh" ] \
  || fail "trusted release verifier is missing or unsafe"
"$APP_ENGINE/scripts/verify-release-manifest.sh" "$APP_ENGINE" "$APP_ENGINE/RELEASE_MANIFEST.sha256" >/dev/null
"$APP_ENGINE/scripts/verify-release-manifest.sh" "$APP_PLUGIN" "$APP_PLUGIN/RELEASE_MANIFEST.sha256" >/dev/null
"$APP_ENGINE/scripts/verify-release-manifest.sh" "$APP_MARKETPLACE" "$APP_MARKETPLACE/RELEASE_MANIFEST.sha256" >/dev/null

/usr/bin/find "$APP" -type f -perm -111 -print > "$EXECUTABLE_LIST" \
  || fail "could not enumerate executable files in the installer app"
while IFS= read -r executable_file; do
  if /usr/bin/file -b "$executable_file" | /usr/bin/grep -q 'Mach-O'; then
    [ "$executable_file" = "$APP_EXECUTABLE" ] \
      || fail "unexpected nested Mach-O executable must be signed explicitly: $executable_file"
  fi
done < "$EXECUTABLE_LIST"

read_env_value() {
  local key="$1"
  /usr/bin/awk -v wanted="$key" '
    index($0, wanted "=") == 1 {
      count += 1
      value = substr($0, length(wanted) + 2)
      sub(/\r$/, "", value)
    }
    END {
      if (count != 1) exit 1
      print value
    }
  ' "$ENV_FILE"
}

APPLE_ID="$(read_env_value APPLE_ID)" || fail "APPLE_ID must occur exactly once in .env"
NOTARY_PASSWORD="$(read_env_value APPLE_APP_SPECIFIC_PASSWORD)" \
  || fail "APPLE_APP_SPECIFIC_PASSWORD must occur exactly once in .env"
APPLE_TEAM_ID="$(read_env_value APPLE_TEAM_ID)" \
  || fail "APPLE_TEAM_ID must occur exactly once in .env"
P12_INPUT="$(read_env_value CSC_LINK 2>/dev/null || true)"
P12_PASSWORD="$(read_env_value CSC_KEY_PASSWORD 2>/dev/null || true)"
case "$APPLE_ID" in *@*.*) ;; *) fail "APPLE_ID is missing or malformed" ;; esac
[[ "$APPLE_TEAM_ID" =~ ^[A-Z0-9]{10}$ ]] || fail "APPLE_TEAM_ID is malformed"
[ -n "$NOTARY_PASSWORD" ] || fail "APPLE_APP_SPECIFIC_PASSWORD is empty"
TEMP_KEYCHAIN_ACTIVE=0
if [ -n "$P12_INPUT" ]; then
  case "$P12_INPUT" in /*) ;; *) fail "CSC_LINK must be an absolute path when configured" ;; esac
fi
if [ -e "$P12_INPUT" ] || [ -L "$P12_INPUT" ]; then
  [ -n "$P12_PASSWORD" ] || fail "CSC_KEY_PASSWORD is empty for the configured CSC_LINK"
  P12_PARENT="$(cd "$(dirname "$P12_INPUT")" && pwd -P)" \
    || fail "could not canonicalize the CSC_LINK parent directory"
  P12_FILE="$P12_PARENT/$(basename "$P12_INPUT")"
  [ "$P12_FILE" = "$P12_INPUT" ] || fail "CSC_LINK must be canonical"
  [ -f "$P12_FILE" ] && [ ! -L "$P12_FILE" ] || fail "CSC_LINK is unsafe"
  [ "$(/usr/bin/stat -f '%Su' "$P12_FILE")" = "$(/usr/bin/id -un)" ] \
    || fail "CSC_LINK must be owned by the current user"
  [ "$(/usr/bin/stat -f '%l' "$P12_FILE")" = "1" ] || fail "CSC_LINK must have exactly one hard link"
  case "$(/usr/bin/stat -f '%Lp' "$P12_FILE")" in 400|600) ;; *) fail "CSC_LINK permissions must be 400 or 600" ;; esac
  [ "$(/bin/ls -lde "$P12_FILE" | /usr/bin/wc -l | /usr/bin/awk '{$1=$1;print}')" = "1" ] \
    || fail "CSC_LINK must not have an extended ACL"

  TEMP_KEYCHAIN_PASSWORD="$(/usr/bin/openssl rand -hex 32)"
  [ "${#TEMP_KEYCHAIN_PASSWORD}" -eq 64 ] || fail "could not create a temporary keychain password"
  /usr/bin/security create-keychain -p "$TEMP_KEYCHAIN_PASSWORD" "$TEMP_KEYCHAIN" >/dev/null
  TEMP_KEYCHAIN_CREATED=1
  /usr/bin/security set-keychain-settings -lut 21600 "$TEMP_KEYCHAIN" >/dev/null
  /usr/bin/security unlock-keychain -p "$TEMP_KEYCHAIN_PASSWORD" "$TEMP_KEYCHAIN" >/dev/null

  export P12_FILE TEMP_KEYCHAIN
  if ! /usr/bin/printf '%s\n' "$P12_PASSWORD" | \
    /usr/bin/env -u CSC_KEY_PASSWORD /usr/bin/expect -c '
      log_user 0
      set timeout 90
      set password [gets stdin]
      catch { unset env(CSC_KEY_PASSWORD) }
      if {[string length $password] == 0} { exit 2 }
      spawn /usr/bin/security import $env(P12_FILE) -k $env(TEMP_KEYCHAIN) -T /usr/bin/codesign -T /usr/bin/security
      expect {
        -re {(?i)(password|passphrase)[^:]*:} {
          send -- "$password\r"
          set password ""
          exp_continue
        }
        eof {}
        timeout {
          set password ""
          catch { close }
          catch { wait }
          exit 124
        }
      }
      set password ""
      set result [wait]
      exit [lindex $result 3]
    '; then
    P12_PASSWORD=""
    fail "could not import CSC_LINK into the temporary signing keychain"
  fi
  /usr/bin/security set-key-partition-list \
    -S apple-tool:,apple:,codesign: -s -k "$TEMP_KEYCHAIN_PASSWORD" "$TEMP_KEYCHAIN" >/dev/null
  TEMP_KEYCHAIN_ACTIVE=1
else
  LOGIN_KEYCHAIN="${HOME:?}/Library/Keychains/login.keychain-db"
  [ -f "$LOGIN_KEYCHAIN" ] && [ ! -L "$LOGIN_KEYCHAIN" ] \
    || fail "CSC_LINK is unavailable and the login keychain could not be found"
  /usr/bin/security show-keychain-info "$LOGIN_KEYCHAIN" >/dev/null 2>&1 \
    || fail "CSC_LINK is unavailable and the remote login keychain is locked"
fi
P12_PASSWORD=""
unset P12_PASSWORD
export TEMP_KEYCHAIN_ACTIVE

if [ "$TEMP_KEYCHAIN_ACTIVE" -eq 1 ]; then
  IDENTITY_INVENTORY="$(/usr/bin/security find-identity -v -p codesigning "$TEMP_KEYCHAIN")"
else
  IDENTITY_INVENTORY="$(/usr/bin/security find-identity -v -p codesigning)"
fi
if ! IDENTITY_NAME="$(/usr/bin/printf '%s\n' "$IDENTITY_INVENTORY" | /usr/bin/awk -v hash="$IDENTITY" '
  $2 == hash {
    line = $0
    sub(/^[^"]*"/, "", line)
    sub(/"$/, "", line)
    print line
    hits += 1
  }
  END { if (hits != 1) exit 1 }
')"; then
  fail "the requested signing identity is missing or ambiguous"
fi
case "$IDENTITY_NAME" in
  "Developer ID Application: "*" ($APPLE_TEAM_ID)") ;;
  *) fail "the requested identity is not a Developer ID Application certificate for the configured team" ;;
esac

command -v /usr/bin/expect >/dev/null 2>&1 || fail "expect is required for secure notary credential input"
export APPLE_ID APPLE_TEAM_ID NOTARY_PROFILE
if ! printf '%s\n' "$NOTARY_PASSWORD" | \
  /usr/bin/env -u APPLE_APP_SPECIFIC_PASSWORD /usr/bin/expect -c '
    log_user 0
    set timeout 90
    set password [gets stdin]
    catch { unset env(APPLE_APP_SPECIFIC_PASSWORD) }
    if {[string length $password] == 0} { exit 2 }
    if {$env(TEMP_KEYCHAIN_ACTIVE) eq "1"} {
      spawn /usr/bin/xcrun notarytool store-credentials $env(NOTARY_PROFILE) --apple-id $env(APPLE_ID) --team-id $env(APPLE_TEAM_ID) --keychain $env(TEMP_KEYCHAIN) --validate
    } else {
      spawn /usr/bin/xcrun notarytool store-credentials $env(NOTARY_PROFILE) --apple-id $env(APPLE_ID) --team-id $env(APPLE_TEAM_ID) --validate
    }
    expect {
      -re {(?i)password[^:]*:} {
        send -- "$password\r"
        set password ""
        exp_continue
      }
      eof {}
      timeout {
        set password ""
        catch { close }
        catch { wait }
        exit 124
      }
    }
    set password ""
    set result [wait]
    exit [lindex $result 3]
  '; then
  NOTARY_PASSWORD=""
  fail "notarytool credential validation failed"
fi
NOTARY_PASSWORD=""
unset NOTARY_PASSWORD
TEMP_KEYCHAIN_PASSWORD=""
unset TEMP_KEYCHAIN_PASSWORD

SIGNING_REQUIREMENT="anchor apple generic and certificate leaf[subject.OU] = \"$APPLE_TEAM_ID\" and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"

verify_signature() {
  local target="$1"
  local details
  /usr/bin/codesign --verify --deep --strict --verbose=4 "$target"
  /usr/bin/codesign --verify --deep --strict "-R=$SIGNING_REQUIREMENT" "$target"
  details="$(/usr/bin/codesign --display --verbose=4 "$target" 2>&1)"
  /usr/bin/printf '%s\n' "$details" | /usr/bin/grep -Fqx "Authority=$IDENTITY_NAME" \
    || fail "signed artifact authority does not match the requested Developer ID identity"
  /usr/bin/printf '%s\n' "$details" | /usr/bin/grep -Fqx "TeamIdentifier=$APPLE_TEAM_ID" \
    || fail "signed artifact TeamIdentifier does not match the configured team"
}

if [ "$TEMP_KEYCHAIN_ACTIVE" -eq 1 ]; then
  /usr/bin/codesign --force --timestamp --options runtime --keychain "$TEMP_KEYCHAIN" --sign "$IDENTITY" "$APP"
else
  /usr/bin/codesign --force --timestamp --options runtime --sign "$IDENTITY" "$APP"
fi
verify_signature "$APP"
/usr/bin/codesign --display "--extract-certificates=$APP_CERT_PREFIX" "$APP" >/dev/null 2>&1
[ -f "${APP_CERT_PREFIX}0" ] && [ ! -L "${APP_CERT_PREFIX}0" ] \
  || fail "could not extract the app signing certificate"
APP_CERT_HASH="$(/usr/bin/shasum -a 1 "${APP_CERT_PREFIX}0" | /usr/bin/awk '{print toupper($1)}')"
[ "$APP_CERT_HASH" = "$IDENTITY" ] || fail "app signer certificate hash does not match the requested identity"

/bin/mkdir -p "$DMG_ROOT"
/usr/bin/ditto --norsrc "$APP" "$DMG_ROOT/Codex Skin Plugin Installer.app"
/usr/bin/hdiutil create \
  -volname "Codex Skin Plugin $VERSION" \
  -srcfolder "$DMG_ROOT" \
  -format UDZO "$OUTPUT_DMG" >/dev/null
if [ "$TEMP_KEYCHAIN_ACTIVE" -eq 1 ]; then
  /usr/bin/codesign --force --timestamp --keychain "$TEMP_KEYCHAIN" --sign "$IDENTITY" "$OUTPUT_DMG"
else
  /usr/bin/codesign --force --timestamp --sign "$IDENTITY" "$OUTPUT_DMG"
fi
verify_signature "$OUTPUT_DMG"
/usr/bin/codesign --display "--extract-certificates=$DMG_CERT_PREFIX" "$OUTPUT_DMG" >/dev/null 2>&1
[ -f "${DMG_CERT_PREFIX}0" ] && [ ! -L "${DMG_CERT_PREFIX}0" ] \
  || fail "could not extract the DMG signing certificate"
DMG_CERT_HASH="$(/usr/bin/shasum -a 1 "${DMG_CERT_PREFIX}0" | /usr/bin/awk '{print toupper($1)}')"
[ "$DMG_CERT_HASH" = "$IDENTITY" ] || fail "DMG signer certificate hash does not match the requested identity"
/usr/bin/hdiutil verify "$OUTPUT_DMG" >/dev/null

submit_for_notarization() {
  if [ "$TEMP_KEYCHAIN_ACTIVE" -eq 1 ]; then
    /usr/bin/xcrun notarytool submit "$OUTPUT_DMG" \
      --keychain-profile "$NOTARY_PROFILE" --keychain "$TEMP_KEYCHAIN" \
      --wait --output-format json
  else
    /usr/bin/xcrun notarytool submit "$OUTPUT_DMG" \
      --keychain-profile "$NOTARY_PROFILE" \
      --wait --output-format json
  fi
}

fetch_notary_log() {
  local submission_id="$1"
  local output_path="$2"
  if [ "$TEMP_KEYCHAIN_ACTIVE" -eq 1 ]; then
    /usr/bin/xcrun notarytool log "$submission_id" \
      --keychain-profile "$NOTARY_PROFILE" --keychain "$TEMP_KEYCHAIN" "$output_path"
  else
    /usr/bin/xcrun notarytool log "$submission_id" \
      --keychain-profile "$NOTARY_PROFILE" "$output_path"
  fi
}

if ! submit_for_notarization > "$NOTARY_JSON"; then
  submission_id="$(/usr/bin/plutil -extract id raw -o - "$NOTARY_JSON" 2>/dev/null || true)"
  if [ -n "$submission_id" ]; then
    fetch_notary_log "$submission_id" "$NOTARY_LOG" >/dev/null 2>&1 \
      || /usr/bin/printf 'Notary log could not be retrieved: %s\n' "$submission_id" >&2
  fi
  fail "notarytool submission command failed; inspect $NOTARY_JSON and $NOTARY_LOG"
fi

NOTARY_STATUS="$(/usr/bin/plutil -extract status raw -o - "$NOTARY_JSON" 2>/dev/null || true)"
SUBMISSION_ID="$(/usr/bin/plutil -extract id raw -o - "$NOTARY_JSON" 2>/dev/null || true)"
if [ "$NOTARY_STATUS" != "Accepted" ]; then
  if [ -n "$SUBMISSION_ID" ]; then
    fetch_notary_log "$SUBMISSION_ID" "$NOTARY_LOG" >/dev/null 2>&1 \
      || /usr/bin/printf 'Notary log could not be retrieved: %s\n' "$SUBMISSION_ID" >&2
  fi
  fail "Apple notarization returned ${NOTARY_STATUS:-an unknown status}; inspect $NOTARY_JSON and $NOTARY_LOG"
fi

/usr/bin/xcrun stapler staple "$OUTPUT_DMG"
/usr/bin/xcrun stapler validate "$OUTPUT_DMG"
verify_signature "$OUTPUT_DMG"
/usr/bin/hdiutil verify "$OUTPUT_DMG" >/dev/null
/usr/sbin/spctl --assess --type open --context context:primary-signature --verbose=4 "$OUTPUT_DMG"

/bin/mkdir -p "$MOUNT_POINT"
/usr/bin/hdiutil attach -readonly -nobrowse -mountpoint "$MOUNT_POINT" "$OUTPUT_DMG" >/dev/null
MOUNTED=1
MOUNTED_APP="$MOUNT_POINT/Codex Skin Plugin Installer.app"
verify_signature "$MOUNTED_APP"
/usr/sbin/spctl --assess --type execute --verbose=4 "$MOUNTED_APP"
MOUNTED_MARKETPLACE="$MOUNTED_APP/Contents/Resources/marketplace"
MOUNTED_PLUGIN="$MOUNTED_MARKETPLACE/plugins/codex-skin-plugin"
MOUNTED_ENGINE="$MOUNTED_PLUGIN/engine"
"$MOUNTED_ENGINE/scripts/verify-release-manifest.sh" "$MOUNTED_ENGINE" "$MOUNTED_ENGINE/RELEASE_MANIFEST.sha256" >/dev/null
"$MOUNTED_ENGINE/scripts/verify-release-manifest.sh" "$MOUNTED_PLUGIN" "$MOUNTED_PLUGIN/RELEASE_MANIFEST.sha256" >/dev/null
"$MOUNTED_ENGINE/scripts/verify-release-manifest.sh" "$MOUNTED_MARKETPLACE" "$MOUNTED_MARKETPLACE/RELEASE_MANIFEST.sha256" >/dev/null
/usr/bin/hdiutil detach "$MOUNT_POINT" >/dev/null
MOUNTED=0

SHA256="$(/usr/bin/shasum -a 256 "$OUTPUT_DMG" | /usr/bin/awk '{print $1}')"
/usr/bin/printf '%s  %s\n' "$SHA256" "$(basename "$OUTPUT_DMG")" > "$OUTPUT_SHA"
/bin/chmod 644 "$OUTPUT_DMG" "$OUTPUT_SHA"
/usr/bin/printf 'SIGNED_DMG=%s\nSHA256=%s\nNOTARY_SUBMISSION=%s\n' \
  "$OUTPUT_DMG" "$SHA256" "$SUBMISSION_ID"
