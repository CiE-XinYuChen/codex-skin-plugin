#!/bin/bash

set -euo pipefail
. "$(cd "$(dirname "$0")" && pwd -P)/common-macos.sh"

ACTION="${1:-}"
[ -n "$ACTION" ] || fail "Usage: share-theme-macos.sh export|inspect|import [options]"
shift

discover_codex_app
require_macos_runtime
ensure_state_root

PACK_TOOL="$SCRIPT_DIR/theme-pack.mjs"
[ -f "$PACK_TOOL" ] || fail "Theme sharing tool is missing: $PACK_TOOL"

case "$ACTION" in
  export)
    ensure_active_theme
    OUTPUT=""
    AUTHOR=""
    LICENSE_NAME=""
    FORCE="false"
    while [ "$#" -gt 0 ]; do
      case "$1" in
        --output) OUTPUT="${2:-}"; shift 2 ;;
        --author) AUTHOR="${2:-}"; shift 2 ;;
        --license) LICENSE_NAME="${2:-}"; shift 2 ;;
        --force) FORCE="true"; shift ;;
        *) fail "Unknown theme export argument: $1" ;;
      esac
    done
    if [ -z "$OUTPUT" ]; then
      OUTPUT="$HOME/Desktop/codex-skin-theme-$(/bin/date '+%Y%m%d-%H%M%S').codexskin"
    fi
    command_args=(export --theme-dir "$THEME_DIR" --output "$OUTPUT")
    [ -n "$AUTHOR" ] && command_args+=(--author "$AUTHOR")
    [ -n "$LICENSE_NAME" ] && command_args+=(--license "$LICENSE_NAME")
    [ "$FORCE" = "true" ] && command_args+=(--force)
    "$NODE" "$PACK_TOOL" "${command_args[@]}"
    ;;
  inspect)
    INPUT=""
    while [ "$#" -gt 0 ]; do
      case "$1" in
        --input) INPUT="${2:-}"; shift 2 ;;
        *) fail "Unknown theme inspect argument: $1" ;;
      esac
    done
    [ -n "$INPUT" ] || fail "inspect requires --input <theme.codexskin>"
    "$NODE" "$PACK_TOOL" inspect --input "$INPUT"
    ;;
  import)
    INPUT=""
    EXPECTED_SHA256=""
    REPLACE="false"
    while [ "$#" -gt 0 ]; do
      case "$1" in
        --input) INPUT="${2:-}"; shift 2 ;;
        --expected-sha256) EXPECTED_SHA256="${2:-}"; shift 2 ;;
        --replace) REPLACE="true"; shift ;;
        *) fail "Unknown theme import argument: $1" ;;
      esac
    done
    [ -n "$INPUT" ] || fail "import requires --input <theme.codexskin>"
    [ -n "$EXPECTED_SHA256" ] || fail "Import requires --expected-sha256 from a fresh inspect result."
    THEMES_ROOT="$STATE_ROOT/themes"
    command_args=(import --input "$INPUT" --themes-root "$THEMES_ROOT" --expected-sha256 "$EXPECTED_SHA256")
    [ "$REPLACE" = "true" ] && command_args+=(--replace)
    result="$("$NODE" "$PACK_TOOL" "${command_args[@]}")"
    printf '%s\n' "$result"
    ;;
  *)
    fail "Unknown theme sharing action: $ACTION"
    ;;
esac
