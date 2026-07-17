#!/bin/bash

set -euo pipefail

if [ -z "${HOME:-}" ]; then
  CURRENT_USER="$(/usr/bin/id -un)"
  HOME="$(/usr/bin/dscl . -read "/Users/$CURRENT_USER" NFSHomeDirectory 2>/dev/null \
    | /usr/bin/awk '{print $2}' || true)"
  if [ -z "$HOME" ]; then
    HOME="$(/usr/bin/dscacheutil -q user -a name "$CURRENT_USER" 2>/dev/null \
      | /usr/bin/awk '$1 == "dir:" {print $2; exit}' || true)"
  fi
  [ -n "$HOME" ] || { printf 'Codex Skin Plugin: could not resolve the current macOS home directory.\n' >&2; exit 1; }
  export HOME
fi

SCRIPT_DIR="$(cd "$(/usr/bin/dirname "${BASH_SOURCE[0]}")" && pwd -P)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd -P)"
INJECTOR="$SCRIPT_DIR/injector.mjs"
INSTALL_ROOT="$HOME/.codex/codex-skin-plugin"
STATE_ROOT="$HOME/Library/Application Support/CodexSkinPlugin"
STATE_PATH="$STATE_ROOT/state.json"
THEME_BACKUP_PATH="$STATE_ROOT/theme-backup.json"
THEME_DIR="$STATE_ROOT/theme"
THEME_MUTATION_LOCK="$STATE_ROOT/.theme-mutation.lock"
CONFIG_PATH="$HOME/.codex/config.toml"
INJECTOR_LOG="$STATE_ROOT/injector.log"
INJECTOR_ERROR_LOG="$STATE_ROOT/injector-error.log"
APP_LOG="$STATE_ROOT/codex-launch.log"
APP_ERROR_LOG="$STATE_ROOT/codex-launch-error.log"
START_ERROR_LOG="$STATE_ROOT/start-error.log"
CODEX_APP_JOB_LABEL="io.github.cie-xinyuchen.codex-skin-plugin.app"
INJECTOR_JOB_LABEL="io.github.cie-xinyuchen.codex-skin-plugin.injector"
EXPECTED_CODEX_TEAM_ID="${CODEX_EXPECTED_TEAM_ID:-2DC432GLL2}"
SKIN_VERSION="1.3.1"
STATE_ROOT_VERIFIED="false"
RUNTIME_VERIFIED="false"
THEME_MUTATION_SCOPE_ACQUIRED="false"
THEME_MUTATION_SCOPE_INHERITED="false"

fail() {
  local message="$*"
  if [ "${STATE_ROOT_VERIFIED:-false}" = "true" ] && [ -n "${START_ERROR_LOG:-}" ]; then
    printf '%s %s\n' "$(/bin/date -u '+%Y-%m-%dT%H:%M:%SZ')" "$message" >> "$START_ERROR_LOG" 2>/dev/null || true
  fi
  printf 'Codex Skin Plugin: %s\n' "$message" >&2
  exit 1
}

ensure_state_root() {
  local state_parent="$(/usr/bin/dirname "$STATE_ROOT")"
  /bin/mkdir -p "$state_parent"
  [ ! -L "$STATE_ROOT" ] || fail "State root must not be a symbolic link: $STATE_ROOT"
  if [ ! -e "$STATE_ROOT" ]; then
    if ! /bin/mkdir -m 700 "$STATE_ROOT" 2>/dev/null; then
      # A concurrent lifecycle command may have won the same mkdir. Treat only
      # a now-present regular directory as the benign EEXIST outcome; every
      # other replacement (including a symlink) is still rejected below.
      [ -d "$STATE_ROOT" ] && [ ! -L "$STATE_ROOT" ] \
        || fail "Could not create the state root: $STATE_ROOT"
    fi
  fi
  [ -d "$STATE_ROOT" ] && [ ! -L "$STATE_ROOT" ] \
    || fail "State root must be a regular directory: $STATE_ROOT"
  [ "$(/usr/bin/stat -f '%HT' "$STATE_ROOT" 2>/dev/null || true)" = "Directory" ] \
    || fail "State root identity could not be verified: $STATE_ROOT"
  /bin/chmod -h 700 "$STATE_ROOT"
  [ -d "$STATE_ROOT" ] && [ ! -L "$STATE_ROOT" ] \
    || fail "State root changed while it was being secured: $STATE_ROOT"
  STATE_ROOT_VERIFIED="true"
}

ensure_generated_artwork_dirs() {
  local generated_root="$STATE_ROOT/generated-artwork"
  local directory=""
  ensure_state_root
  for directory in "$generated_root" "$generated_root/inbox" "$generated_root/library"; do
    [ ! -L "$directory" ] || fail "Generated artwork state path must not be a symbolic link: $directory"
    if [ ! -e "$directory" ]; then
      /bin/mkdir -m 700 "$directory" 2>/dev/null \
        || { [ -d "$directory" ] && [ ! -L "$directory" ]; } \
        || fail "Could not create generated artwork state directory: $directory"
    fi
    [ -d "$directory" ] && [ ! -L "$directory" ] \
      || fail "Generated artwork state path must be a regular directory: $directory"
    [ "$(/usr/bin/stat -f '%HT' "$directory" 2>/dev/null || true)" = "Directory" ] \
      || fail "Generated artwork state directory identity could not be verified: $directory"
    /bin/chmod -h 700 "$directory"
  done
}

create_private_state_temp_file() {
  local label="${1:-}"
  local temporary=""
  case "$label" in ''|*[!A-Za-z0-9_-]*) return 1 ;; esac
  ensure_state_root
  temporary="$(/usr/bin/mktemp "$STATE_ROOT/.${label}.XXXXXXXX")" || return 1
  if [ ! -f "$temporary" ] || [ -L "$temporary" ]; then
    /bin/rm -f "$temporary" 2>/dev/null || true
    return 1
  fi
  /bin/chmod 600 "$temporary" || {
    /bin/rm -f "$temporary" 2>/dev/null || true
    return 1
  }
  [ "$(/usr/bin/stat -f '%HT:%Lp' "$temporary" 2>/dev/null || true)" = "Regular File:600" ] || {
    /bin/rm -f "$temporary" 2>/dev/null || true
    return 1
  }
  printf '%s\n' "$temporary"
}

acquire_theme_mutation_lock() {
  local timeout_seconds="${1:-20}"
  local deadline=$((SECONDS + timeout_seconds))
  local lock_size=""
  ensure_state_root
  while [ "$SECONDS" -lt "$deadline" ]; do
    if [ -e "$THEME_MUTATION_LOCK" ] || [ -L "$THEME_MUTATION_LOCK" ]; then
      if [ -L "$THEME_MUTATION_LOCK" ]; then
        fail "Theme mutation lock path is unsafe: $THEME_MUTATION_LOCK"
      fi
      if [ ! -f "$THEME_MUTATION_LOCK" ]; then
        # The owner may legitimately unlink a regular shlock between the
        # existence probe and this type check. Retry only when it disappeared;
        # a symlink or any surviving non-regular object remains fail-closed.
        if [ ! -e "$THEME_MUTATION_LOCK" ] && [ ! -L "$THEME_MUTATION_LOCK" ]; then
          continue
        fi
        fail "Theme mutation lock path is unsafe: $THEME_MUTATION_LOCK"
      fi
      lock_size="$(/usr/bin/stat -f '%z' "$THEME_MUTATION_LOCK" 2>/dev/null || true)"
      case "$lock_size" in
        ''|*[!0-9]*)
          if [ ! -e "$THEME_MUTATION_LOCK" ] && [ ! -L "$THEME_MUTATION_LOCK" ]; then
            continue
          fi
          fail "Theme mutation lock could not be verified."
          ;;
      esac
      [ "$lock_size" -ge 1 ] && [ "$lock_size" -le 64 ] \
        || fail "Theme mutation lock has an invalid size."
    fi
    if /usr/bin/shlock -f "$THEME_MUTATION_LOCK" -p "$$"; then
      [ -f "$THEME_MUTATION_LOCK" ] && [ ! -L "$THEME_MUTATION_LOCK" ] \
        || fail "Theme mutation lock changed while it was being acquired."
      [ "$(/bin/cat "$THEME_MUTATION_LOCK" 2>/dev/null || true)" = "$$" ] \
        || fail "Theme mutation lock ownership could not be verified."
      /bin/chmod 600 "$THEME_MUTATION_LOCK"
      return 0
    fi
    /bin/sleep 0.1
  done
  fail "Another theme operation is still in progress. Try again after it finishes."
}

release_theme_mutation_lock() {
  local owner=""
  [ -f "$THEME_MUTATION_LOCK" ] && [ ! -L "$THEME_MUTATION_LOCK" ] || return 0
  owner="$(/bin/cat "$THEME_MUTATION_LOCK" 2>/dev/null || true)"
  [ "$owner" = "$$" ] && /bin/rm -f "$THEME_MUTATION_LOCK"
  return 0
}

theme_mutation_lock_owned_by_pid() {
  local expected_pid="$1"
  local initial_identity=""
  local current_identity=""
  local lock_size=""
  local owner=""

  case "$expected_pid" in ''|*[!0-9]*) return 1 ;; esac
  [ "$expected_pid" -gt 1 ] 2>/dev/null || return 1
  [ -f "$THEME_MUTATION_LOCK" ] && [ ! -L "$THEME_MUTATION_LOCK" ] || return 1
  initial_identity="$(/usr/bin/stat -f '%d:%i:%z:%HT' "$THEME_MUTATION_LOCK" 2>/dev/null || true)"
  case "$initial_identity" in *:Regular\ File) ;; *) return 1 ;; esac
  lock_size="$(/usr/bin/stat -f '%z' "$THEME_MUTATION_LOCK" 2>/dev/null || true)"
  case "$lock_size" in ''|*[!0-9]*) return 1 ;; esac
  [ "$lock_size" -ge 1 ] && [ "$lock_size" -le 64 ] || return 1
  owner="$(/bin/cat "$THEME_MUTATION_LOCK" 2>/dev/null || true)"
  current_identity="$(/usr/bin/stat -f '%d:%i:%z:%HT' "$THEME_MUTATION_LOCK" 2>/dev/null || true)"
  [ "$current_identity" = "$initial_identity" ] || return 1
  [ "$owner" = "$expected_pid" ] || return 1
  /bin/kill -0 "$expected_pid" 2>/dev/null
}

# Lifecycle commands must serialize injector/state changes with theme swaps.
# A child may reuse a parent transaction only when the live lock file proves
# that its direct parent owns that transaction; the environment flag alone is
# deliberately insufficient.
begin_theme_mutation_scope() {
  local timeout_seconds="${1:-30}"
  [ "$THEME_MUTATION_SCOPE_ACQUIRED" = "false" ] \
    && [ "$THEME_MUTATION_SCOPE_INHERITED" = "false" ] \
    || fail "Nested theme mutation scopes are not supported."
  ensure_state_root
  if [ "${CODEX_SKIN_THEME_LOCK_HELD:-0}" = "1" ]; then
    theme_mutation_lock_owned_by_pid "$PPID" \
      || fail "Parent theme transaction ownership could not be verified."
    THEME_MUTATION_SCOPE_INHERITED="true"
    return 0
  fi
  acquire_theme_mutation_lock "$timeout_seconds"
  THEME_MUTATION_SCOPE_ACQUIRED="true"
}

end_theme_mutation_scope() {
  if [ "$THEME_MUTATION_SCOPE_ACQUIRED" = "true" ]; then
    release_theme_mutation_lock
  fi
  THEME_MUTATION_SCOPE_ACQUIRED="false"
  THEME_MUTATION_SCOPE_INHERITED="false"
}

require_full_restore_restart_authorization() {
  local codex_running="${1:-false}"
  local debug_ready="${2:-false}"
  local restart_chatgpt="${3:-false}"
  local value=""
  for value in "$codex_running" "$debug_ready" "$restart_chatgpt"; do
    case "$value" in true|false) ;; *) fail "Restore lifecycle state is invalid." ;; esac
  done
  if [ "$restart_chatgpt" = "false" ] \
    && { [ "$codex_running" = "true" ] || [ "$debug_ready" = "true" ]; }; then
    fail "Full restore cannot leave ChatGPT's unauthenticated loopback CDP open. Use pause-codex-skin-plugin-macos.sh for a tracked soft removal, or authorize --restart-chatgpt so full restore can close CDP."
  fi
}

activate_prepared_theme() {
  local prepared="$1"
  local displaced="$STATE_ROOT/.theme-displaced-$$-$(/bin/date '+%s')"

  ensure_state_root
  ensure_node_runtime
  [ -d "$prepared" ] && [ ! -L "$prepared" ] \
    || fail "Prepared theme directory is missing or unsafe."
  "$NODE" "$INJECTOR" --check-payload --theme-dir "$prepared" >/dev/null \
    || fail "Prepared theme failed validation."
  [ ! -L "$THEME_DIR" ] || fail "Active theme directory must not be a symbolic link."
  [ ! -e "$displaced" ] && [ ! -L "$displaced" ] \
    || fail "Temporary recovery path already exists: $displaced"

  if [ -e "$THEME_DIR" ]; then
    [ -d "$THEME_DIR" ] || fail "Active theme path is not a directory."
    "$NODE" -e 'require("node:fs").renameSync(process.argv[1], process.argv[2])' "$THEME_DIR" "$displaced" \
      || fail "Could not preserve the current theme before activation."
  fi

  if ! "$NODE" -e 'require("node:fs").renameSync(process.argv[1], process.argv[2])' "$prepared" "$THEME_DIR"; then
    if [ -d "$displaced" ] && [ ! -e "$THEME_DIR" ]; then
      if ! "$NODE" -e 'require("node:fs").renameSync(process.argv[1], process.argv[2])' "$displaced" "$THEME_DIR"; then
        fail "Theme activation and rollback both failed. The previous theme is preserved at: $displaced"
      fi
    fi
    fail "Could not activate the prepared theme; the previous theme was restored."
  fi

  /bin/rm -rf "$displaced" 2>/dev/null || true
}

require_active_theme() {
  ensure_state_root
  ensure_node_runtime
  [ -d "$THEME_DIR" ] && [ ! -L "$THEME_DIR" ] \
    || fail "Active theme path must be a regular directory."
  "$NODE" "$INJECTOR" --check-payload --theme-dir "$THEME_DIR" >/dev/null \
    || fail "The active theme is incomplete or unsafe."
}

ensure_active_theme_locked() {
  ensure_state_root
  ensure_node_runtime
  if [ -e "$THEME_DIR" ] || [ -L "$THEME_DIR" ]; then
    require_active_theme
    return 0
  fi

  local bundled_manifest="$PROJECT_ROOT/assets/theme.json"
  local image_name=""
  local prepared="$STATE_ROOT/.theme-initial-$$"
  [ -f "$bundled_manifest" ] && [ ! -L "$bundled_manifest" ] \
    || fail "Bundled theme manifest is missing or unsafe."
  image_name="$("$NODE" -e '
    const fs = require("node:fs");
    const path = require("node:path");
    const value = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
    if (typeof value.image !== "string" || value.image !== path.basename(value.image) ||
        !/\.(?:png|jpe?g|webp)$/i.test(value.image)) process.exit(1);
    process.stdout.write(value.image);
  ' "$bundled_manifest")" || fail "Bundled theme artwork name is invalid."
  [ -f "$PROJECT_ROOT/assets/$image_name" ] && [ ! -L "$PROJECT_ROOT/assets/$image_name" ] \
    || fail "Bundled theme artwork is missing or unsafe."
  [ ! -e "$prepared" ] && [ ! -L "$prepared" ] || fail "Temporary theme path already exists."
  /bin/mkdir -m 700 "$prepared"
  /bin/cp "$bundled_manifest" "$prepared/theme.json"
  /bin/cp "$PROJECT_ROOT/assets/$image_name" "$prepared/$image_name"
  /bin/chmod 600 "$prepared/theme.json" "$prepared/$image_name"
  if ! "$NODE" "$INJECTOR" --check-payload --theme-dir "$prepared" >/dev/null; then
    /bin/rm -rf "$prepared"
    fail "Bundled theme failed validation."
  fi
  if ! /bin/mv "$prepared" "$THEME_DIR"; then
    /bin/rm -rf "$prepared"
    fail "Could not initialize the active theme."
  fi
}

ensure_active_theme() {
  acquire_theme_mutation_lock 30
  ensure_active_theme_locked
  release_theme_mutation_lock
}

discover_codex_app() {
  local candidate=""
  local identifier=""
  local executable_name=""
  local configured="${CODEX_APP_BUNDLE:-}"

  for candidate in "$configured" "/Applications/ChatGPT.app" "$HOME/Applications/ChatGPT.app"; do
    [ -n "$candidate" ] || continue
    [ -f "$candidate/Contents/Info.plist" ] || continue
    identifier="$(/usr/bin/plutil -extract CFBundleIdentifier raw -o - "$candidate/Contents/Info.plist" 2>/dev/null || true)"
    if [ "$identifier" = "com.openai.codex" ]; then
      CODEX_BUNDLE="$candidate"
      break
    fi
  done

  if [ -z "${CODEX_BUNDLE:-}" ]; then
    candidate="$(/usr/bin/mdfind 'kMDItemCFBundleIdentifier == "com.openai.codex"' | /usr/bin/head -n 1)"
    if [ -n "$candidate" ] && [ -f "$candidate/Contents/Info.plist" ]; then
      identifier="$(/usr/bin/plutil -extract CFBundleIdentifier raw -o - "$candidate/Contents/Info.plist" 2>/dev/null || true)"
      [ "$identifier" = "com.openai.codex" ] && CODEX_BUNDLE="$candidate"
    fi
  fi

  [ -n "${CODEX_BUNDLE:-}" ] || fail "Could not find the official ChatGPT.app bundle (com.openai.codex)."
  executable_name="$(/usr/bin/plutil -extract CFBundleExecutable raw -o - "$CODEX_BUNDLE/Contents/Info.plist")"
  CODEX_EXE="$CODEX_BUNDLE/Contents/MacOS/$executable_name"
  CODEX_VERSION="$(/usr/bin/plutil -extract CFBundleShortVersionString raw -o - "$CODEX_BUNDLE/Contents/Info.plist")"
  [ -x "$CODEX_EXE" ] || fail "ChatGPT.app executable is missing: $CODEX_EXE"
  export CODEX_BUNDLE CODEX_EXE CODEX_VERSION
}

codesign_team_id() {
  /usr/bin/codesign -dv --verbose=4 "$1" 2>&1 \
    | /usr/bin/awk -F= '/^TeamIdentifier=/{print $2; exit}'
}

require_macos_runtime() {
  [ "$(/usr/bin/uname -s)" = "Darwin" ] || fail "This launcher requires macOS."
  [ -n "${CODEX_BUNDLE:-}" ] || fail "Discover ChatGPT.app before validating its runtime."

  RUNTIME_NODE="$CODEX_BUNDLE/Contents/Resources/cua_node/bin/node"
  [ -x "$RUNTIME_NODE" ] || fail "The signed Node.js runtime bundled with Codex was not found: $RUNTIME_NODE"
  /usr/bin/codesign --verify --deep --strict "$CODEX_BUNDLE" >/dev/null 2>&1 \
    || fail "The ChatGPT.app signature is not valid. Restore or reinstall the official app before continuing."
  /usr/bin/codesign --verify --strict "$RUNTIME_NODE" >/dev/null 2>&1 \
    || fail "The Node.js runtime bundled with Codex failed code-signature validation."

  CODEX_TEAM_ID="$(codesign_team_id "$CODEX_BUNDLE")"
  NODE_TEAM_ID="$(codesign_team_id "$RUNTIME_NODE")"
  [ "$CODEX_TEAM_ID" = "$EXPECTED_CODEX_TEAM_ID" ] \
    || fail "Unexpected Codex signing team: ${CODEX_TEAM_ID:-missing}."
  [ "$NODE_TEAM_ID" = "$CODEX_TEAM_ID" ] \
    || fail "The bundled Node.js signer does not match the ChatGPT.app signer."

  local machine_arch
  local node_major
  machine_arch="$(/usr/bin/uname -m)"
  /usr/bin/file "$RUNTIME_NODE" | /usr/bin/grep -q "$machine_arch" \
    || fail "The ChatGPT.app Node.js runtime does not match this Mac architecture ($machine_arch)."
  NODE_VERSION="$($RUNTIME_NODE --version)"
  node_major="${NODE_VERSION#v}"
  node_major="${node_major%%.*}"
  case "$node_major" in ''|*[!0-9]*) fail "Could not parse bundled Node.js version: $NODE_VERSION" ;; esac
  [ "$node_major" -ge 20 ] || fail "ChatGPT.app bundled Node.js $NODE_VERSION is too old; version 20 or newer is required."

  NODE="$RUNTIME_NODE"
  RUNTIME_VERIFIED="true"
  export NODE RUNTIME_NODE NODE_VERSION CODEX_TEAM_ID NODE_TEAM_ID RUNTIME_VERIFIED
}

codex_main_pids() {
  local pid
  local command_line
  while read -r pid command_line; do
    [ -n "$pid" ] || continue
    case "$command_line" in
      "$CODEX_EXE"*)
        process_uses_executable "$pid" "$CODEX_EXE" && printf '%s\n' "$pid"
        ;;
    esac
  done < <(/bin/ps -axo pid=,command=)
}

codex_is_running() {
  [ -n "$(codex_main_pids)" ]
}

process_started_at() {
  /bin/ps -p "$1" -o lstart= 2>/dev/null | /usr/bin/awk '{$1=$1; print}'
}

# Accept only a canonical, non-privileged TCP port. In particular, rejecting
# leading zeroes and values longer than five digits keeps later Bash arithmetic
# from reinterpreting untrusted state as octal or as a recursive expression.
validate_cdp_port() {
  local port="${1:-}"
  case "$port" in
    ''|0*|*[!0-9]*) return 1 ;;
  esac
  [ "${#port}" -le 5 ] || return 1
  [ "$port" -ge 1024 ] 2>/dev/null && [ "$port" -le 65535 ] 2>/dev/null
}

validate_recorded_pid() {
  local pid="${1:-}"
  case "$pid" in
    ''|0*|*[!0-9]*) return 1 ;;
  esac
  [ "${#pid}" -le 10 ] || return 1
  [ "$pid" -gt 1 ] 2>/dev/null
}

# `ps command` is process-controlled on macOS and can be forged through argv[0]
# or a custom process title. Require the kernel's open text image to identify
# the expected executable before treating a PID as ChatGPT or the injector.
process_uses_executable() {
  local pid="${1:-}"
  local expected="${2:-}"
  local record=""
  local actual=""
  validate_recorded_pid "$pid" || return 1
  [ -f "$expected" ] && [ -x "$expected" ] || return 1
  while IFS= read -r record; do
    case "$record" in
      n*)
        actual="${record#n}"
        [ -f "$actual" ] && [ "$actual" -ef "$expected" ] && return 0
        ;;
    esac
  done < <(/usr/sbin/lsof -a -p "$pid" -d txt -Fn 2>/dev/null)
  return 1
}

stop_codex() {
  local allow_force="${1:-false}"
  local deadline
  local pid

  [ "${CODEX_SKIN_TEST_MODE:-0}" != "1" ] \
    || fail "Refusing to stop ChatGPT while CODEX_SKIN_TEST_MODE=1."

  release_codex_launchd_job
  codex_is_running || return 0
  /usr/bin/osascript -e 'tell application id "com.openai.codex" to quit' >/dev/null 2>&1 || true
  deadline=$((SECONDS + 15))
  while codex_is_running && [ "$SECONDS" -lt "$deadline" ]; do /bin/sleep 0.25; done
  codex_is_running || return 0

  [ "$allow_force" = "true" ] || fail "ChatGPT did not close within 15 seconds; explicit restart authorization is required for a forced stop."
  while IFS= read -r pid; do
    [ -n "$pid" ] && /bin/kill -TERM "$pid" 2>/dev/null || true
  done < <(codex_main_pids)
  deadline=$((SECONDS + 5))
  while codex_is_running && [ "$SECONDS" -lt "$deadline" ]; do /bin/sleep 0.25; done
  if codex_is_running; then
    while IFS= read -r pid; do
      [ -n "$pid" ] && /bin/kill -KILL "$pid" 2>/dev/null || true
    done < <(codex_main_pids)
  fi
  /bin/sleep 0.5
  codex_is_running && fail "ChatGPT could not be stopped safely."
  return 0
}

listener_pids() {
  local port="${1:-}"
  validate_cdp_port "$port" || return 1
  /usr/sbin/lsof -nP -iTCP:"$port" -sTCP:LISTEN -t 2>/dev/null | /usr/bin/sort -u || true
}

listener_is_loopback_only() {
  local port="$1"
  local endpoint=""
  local found="false"
  validate_cdp_port "$port" || return 1
  while IFS= read -r endpoint; do
    case "$endpoint" in
      n127.0.0.1:"$port"|n\[::1\]:"$port") found="true" ;;
      n*) return 1 ;;
    esac
  done < <(/usr/sbin/lsof -nP -iTCP:"$port" -sTCP:LISTEN -Fn 2>/dev/null)
  [ "$found" = "true" ]
}

port_is_available() {
  local port="${1:-}"
  validate_cdp_port "$port" || return 1
  [ -z "$(listener_pids "$port")" ]
}

pid_is_codex_descendant() {
  local current="$1"
  local parent=""
  local depth=0
  [ -n "${CODEX_EXE:-}" ] || return 1
  while [ "$current" -gt 1 ] 2>/dev/null && [ "$depth" -lt 32 ]; do
    process_uses_executable "$current" "$CODEX_EXE" && return 0
    parent="$(/bin/ps -p "$current" -o ppid= 2>/dev/null | /usr/bin/awk '{$1=$1; print}')"
    case "$parent" in ''|*[!0-9]*) return 1 ;; esac
    [ "$parent" -ne "$current" ] || return 1
    current="$parent"
    depth=$((depth + 1))
  done
  return 1
}

port_belongs_to_codex() {
  local port="$1"
  local found_verified="false"
  local pid
  local command_line
  validate_cdp_port "$port" || return 1
  while IFS= read -r pid; do
    [ -n "$pid" ] || continue
    command_line="$(/bin/ps -p "$pid" -o command= 2>/dev/null || true)"
    pid_is_codex_descendant "$pid" || return 1
    found_verified="true"
  done < <(listener_pids "$port")
  [ "$found_verified" = "true" ]
}

# Cheap: can we talk to a loopback DevTools HTTP endpoint?
cdp_http_ready() {
  local port="$1"
  validate_cdp_port "$port" || return 1
  /usr/bin/curl --noproxy '*' --silent --fail --max-time 1 \
    "http://127.0.0.1:${port}/json/version" >/dev/null 2>&1
}

verified_cdp_endpoint() {
  local port="$1"
  validate_cdp_port "$port" || return 1
  listener_is_loopback_only "$port" || return 1
  port_belongs_to_codex "$port" || return 1
  cdp_http_ready "$port"
}

select_available_port() {
  local preferred="$1"
  validate_cdp_port "$preferred" \
    || fail "CDP port must be a canonical decimal value between 1024 and 65535."
  local candidate="$preferred"
  local last=$((preferred + 100))
  [ "$last" -le 65535 ] || last=65535
  while [ "$candidate" -le "$last" ]; do
    if port_is_available "$candidate"; then
      printf '%s\n' "$candidate"
      return 0
    fi
    candidate=$((candidate + 1))
  done
  fail "No free loopback port was found between $preferred and $last."
}

wait_for_cdp() {
  local port="$1"
  validate_cdp_port "$port" || return 1
  local deadline=$((SECONDS + 45))
  local last_note=0
  while [ "$SECONDS" -lt "$deadline" ]; do
    verified_cdp_endpoint "$port" && return 0
    if [ $((SECONDS - last_note)) -ge 8 ]; then
      last_note=$SECONDS
      printf 'Waiting for ChatGPT.app debug port %s… (%ss)\n' "$port" "$SECONDS" >&2
    fi
    /bin/sleep 0.35
  done
  return 1
}

state_field() {
  local key="$1"
  "$NODE" -e '
    const fs = require("node:fs");
    const value = JSON.parse(fs.readFileSync(process.argv[1], "utf8"))[process.argv[2]];
    if (value !== undefined && value !== null) process.stdout.write(String(value));
  ' "$STATE_PATH" "$key"
}

state_cdp_port() {
  local port=""
  [ -f "$STATE_PATH" ] && [ ! -L "$STATE_PATH" ] || return 1
  port="$(state_field port 2>/dev/null || true)"
  validate_cdp_port "$port" || return 1
  printf '%s\n' "$port"
}

write_state() {
  local port="$1"
  local injector_pid="$2"
  local injector_started_at="$3"
  local codex_pid="$4"
  local node_ver="${NODE_VERSION:-unknown}"
  local bundle="${CODEX_BUNDLE:-}"
  local exe="${CODEX_EXE:-}"
  local app_ver="${CODEX_VERSION:-}"
  local team="${CODEX_TEAM_ID:-}"
  validate_cdp_port "$port" || fail "Refusing to write an invalid CDP port to state."
  "$NODE" -e '
    const fs = require("node:fs");
    const [file, version, port, pid, startedAt, injector, node, nodeVersion, bundle, exe, appVersion, teamId, root, themeDir, codexPid, arch] = process.argv.slice(1);
    const state = {
      schemaVersion: 4,
      platform: `darwin-${arch}`,
      skinVersion: version,
      port: Number(port),
      injectorPid: Number(pid),
      injectorStartedAt: startedAt,
      injectorPath: injector,
      nodePath: node,
      nodeVersion,
      codexBundle: bundle,
      codexExe: exe,
      codexVersion: appVersion,
      codexTeamId: teamId,
      codexPid: Number(codexPid || 0),
      projectRoot: root,
      themeDir,
      createdAt: new Date().toISOString()
    };
    const temporary = `${file}.${process.pid}.tmp`;
    fs.writeFileSync(temporary, `${JSON.stringify(state, null, 2)}\n`, { mode: 0o600 });
    fs.renameSync(temporary, file);
  ' "$STATE_PATH" "$SKIN_VERSION" "$port" "$injector_pid" "$injector_started_at" "$INJECTOR" "$NODE" "$node_ver" "$bundle" "$exe" "$app_ver" "$team" "$PROJECT_ROOT" "$THEME_DIR" "$codex_pid" "$(/usr/bin/uname -m)"
}

stop_recorded_injector() {
  [ -f "$STATE_PATH" ] || return 0
  local pid
  local saved_start
  local saved_port
  local actual_start
  local command_line
  local expected_command
  pid="$(state_field injectorPid 2>/dev/null || true)"
  # Already paused / no daemon
  if [ -z "${pid:-}" ] || [ "$pid" = "0" ]; then
    /bin/launchctl remove "$INJECTOR_JOB_LABEL" >/dev/null 2>&1 || true
    return 0
  fi
  validate_recorded_pid "$pid" || return 0
  /bin/kill -0 "$pid" 2>/dev/null || {
    /bin/launchctl remove "$INJECTOR_JOB_LABEL" >/dev/null 2>&1 || true
    return 0
  }
  saved_start="$(state_field injectorStartedAt 2>/dev/null || true)"
  [ -n "$saved_start" ] || return 0
  actual_start="$(process_started_at "$pid")"
  [ -n "$actual_start" ] && [ "$actual_start" = "$saved_start" ] || return 0
  process_uses_executable "$pid" "$NODE" || return 0

  # State-controlled path fields are evidence only and must never authorize a
  # signal. Match the complete live argv rendering against this installation's
  # already-trusted runtime, injector, validated port, and theme directory.
  saved_port="$(state_cdp_port 2>/dev/null || true)"
  [ -n "$saved_port" ] || return 0
  command_line="$(/bin/ps -ww -p "$pid" -o command= 2>/dev/null || true)"
  expected_command="$NODE $INJECTOR --watch --port $saved_port --theme-dir $THEME_DIR"
  [ -n "$command_line" ] && [ "$command_line" = "$expected_command" ] || return 0

  # Recheck start time after reading the command line so a recycled PID cannot
  # be signalled across the identity-check window.
  actual_start="$(process_started_at "$pid")"
  [ -n "$actual_start" ] && [ "$actual_start" = "$saved_start" ] || return 0
  /bin/launchctl remove "$INJECTOR_JOB_LABEL" >/dev/null 2>&1 || true
  /bin/kill -TERM "$pid" 2>/dev/null || true
  local deadline=$((SECONDS + 6))
  while /bin/kill -0 "$pid" 2>/dev/null && [ "$SECONDS" -lt "$deadline" ]; do /bin/sleep 0.2; done
  /bin/kill -KILL "$pid" 2>/dev/null || true
  return 0
}

launch_injector_daemon() {
  local port="$1"
  local pid=""
  local deadline=$((SECONDS + 10))
  validate_cdp_port "$port" || fail "Refusing to launch the injector with an invalid CDP port."
  : > "$INJECTOR_LOG"
  : > "$INJECTOR_ERROR_LOG"
  /bin/launchctl remove "$INJECTOR_JOB_LABEL" >/dev/null 2>&1 || true

  # Prefer a direct background process — launchctl submit is unreliable on newer macOS.
  /usr/bin/nohup "$NODE" "$INJECTOR" --watch --port "$port" --theme-dir "$THEME_DIR" \
    >>"$INJECTOR_LOG" 2>>"$INJECTOR_ERROR_LOG" &
  pid="$!"
  /bin/sleep 0.4
  if [ -n "$pid" ] && /bin/kill -0 "$pid" 2>/dev/null; then
    printf '%s\n' "$pid"
    return 0
  fi

  # Fallback: launchctl submit
  /bin/launchctl submit -l "$INJECTOR_JOB_LABEL" -o "$INJECTOR_LOG" -e "$INJECTOR_ERROR_LOG" -- \
    "$NODE" "$INJECTOR" --watch --port "$port" --theme-dir "$THEME_DIR" >/dev/null 2>&1 || true
  /bin/launchctl kickstart -k "gui/$(/usr/bin/id -u)/$INJECTOR_JOB_LABEL" >/dev/null 2>&1 || true
  while [ "$SECONDS" -lt "$deadline" ]; do
    pid="$(/bin/launchctl print "gui/$(/usr/bin/id -u)/$INJECTOR_JOB_LABEL" 2>/dev/null \
      | /usr/bin/awk '/^[[:space:]]*pid = [0-9]+/{print $3; exit}')"
    if [ -n "$pid" ] && /bin/kill -0 "$pid" 2>/dev/null; then
      printf '%s\n' "$pid"
      return 0
    fi
    # Also detect the nohup node process by command line
    pid="$(/bin/ps -axo pid=,command= | /usr/bin/awk -v inj="$INJECTOR" -v port="$port" '
      index($0, inj) && index($0, "--watch") && index($0, port) { print $1; exit }
    ')"
    if [ -n "$pid" ] && /bin/kill -0 "$pid" 2>/dev/null; then
      printf '%s\n' "$pid"
      return 0
    fi
    /bin/sleep 0.2
  done
  fail "The injector did not start. See $INJECTOR_ERROR_LOG and $INJECTOR_LOG"
}

# Production always uses the currently discovered, signature-verified
# ChatGPT.app runtime. Tests may inject an explicit Node executable only while
# CODEX_SKIN_TEST_MODE=1.
ensure_node_runtime() {
  if [ "${RUNTIME_VERIFIED:-false}" = "true" ] && [ -n "${NODE:-}" ] && [ -x "${NODE:-}" ]; then
    if [ -z "${NODE_VERSION:-}" ]; then
      NODE_VERSION="$("$NODE" --version 2>/dev/null || echo unknown)"
      export NODE_VERSION
    fi
    return 0
  fi
  if [ "${CODEX_SKIN_TEST_MODE:-0}" = "1" ]; then
    [ -n "${NODE:-}" ] && [ -x "${NODE:-}" ] \
      || fail "Test mode requires an explicit executable NODE path."
    NODE_VERSION="$("$NODE" --version 2>/dev/null || echo unknown)"
    export NODE NODE_VERSION
    : "${CODEX_BUNDLE:=}"
    : "${CODEX_EXE:=}"
    : "${CODEX_VERSION:=}"
    : "${CODEX_TEAM_ID:=}"
    return 0
  fi
  discover_codex_app
  require_macos_runtime
}

# Fast path when CDP is already open: restart injector + one-shot inject.
# Returns 0 only after injection, verification, and state publication succeed;
# otherwise the caller should use the full consent-aware start path.
hot_reapply_theme() {
  local port="${1:-9341}"
  local timeout_ms="${2:-8000}"

  validate_cdp_port "$port" || return 1
  ensure_node_runtime || return 1
  ensure_state_root
  if ! verified_cdp_endpoint "$port"; then
    stop_recorded_injector 2>/dev/null || true
    /bin/rm -f "$STATE_PATH"
    return 1
  fi

  stop_recorded_injector 2>/dev/null || true
  # The recorded watcher has just been stopped. Do not keep a stale active
  # marker while the replacement is still unverified.
  /bin/rm -f "$STATE_PATH"
  # Kill any leftover watch injectors for this theme injector path
  local old
  while IFS= read -r old; do
    [ -n "$old" ] || continue
    /bin/kill -TERM "$old" 2>/dev/null || true
  done < <(/bin/ps -axo pid=,command= 2>/dev/null | /usr/bin/awk -v inj="$INJECTOR" '
    index($0, inj) && index($0, "--watch") { print $1 }
  ')
  /bin/sleep 0.15

  local inj_pid
  inj_pid="$(launch_injector_daemon "$port")"
  /bin/sleep 0.25
  if ! /bin/kill -0 "$inj_pid" 2>/dev/null; then
    /bin/launchctl remove "$INJECTOR_JOB_LABEL" >/dev/null 2>&1 || true
    /bin/rm -f "$STATE_PATH"
    return 1
  fi

  # The watcher's existence alone is not proof that the active theme reached
  # the renderer. Require a one-shot injection and a separate follow-up verify
  # before publishing an active state. Any failure tears down this new watcher
  # so the caller can retry through the full, consent-aware start path.
  if ! "$NODE" "$INJECTOR" --once --port "$port" --theme-dir "$THEME_DIR" --timeout-ms "$timeout_ms" >/dev/null 2>&1 \
    || ! "$NODE" "$INJECTOR" --verify --port "$port" --theme-dir "$THEME_DIR" --timeout-ms "$timeout_ms" >/dev/null 2>&1 \
    || ! /bin/kill -0 "$inj_pid" 2>/dev/null; then
    /bin/launchctl remove "$INJECTOR_JOB_LABEL" >/dev/null 2>&1 || true
    /bin/kill -TERM "$inj_pid" 2>/dev/null || true
    local stop_deadline=$((SECONDS + 4))
    while /bin/kill -0 "$inj_pid" 2>/dev/null && [ "$SECONDS" -lt "$stop_deadline" ]; do
      /bin/sleep 0.1
    done
    /bin/kill -KILL "$inj_pid" 2>/dev/null || true
    /bin/rm -f "$STATE_PATH"
    return 1
  fi

  local started_at codex_pid
  started_at="$(process_started_at "$inj_pid")"
  codex_pid="$(codex_main_pids 2>/dev/null | /usr/bin/head -n 1)"
  [ -n "$started_at" ] || started_at="$(/bin/date)"
  if ! write_state "$port" "$inj_pid" "$started_at" "${codex_pid:-0}"; then
    /bin/launchctl remove "$INJECTOR_JOB_LABEL" >/dev/null 2>&1 || true
    /bin/kill -TERM "$inj_pid" 2>/dev/null || true
    local state_stop_deadline=$((SECONDS + 4))
    while /bin/kill -0 "$inj_pid" 2>/dev/null && [ "$SECONDS" -lt "$state_stop_deadline" ]; do
      /bin/sleep 0.1
    done
    /bin/kill -KILL "$inj_pid" 2>/dev/null || true
    /bin/rm -f "$STATE_PATH"
    return 1
  fi
  return 0
}

# Always tear down any leftover launchd babysitter for the themed Codex process.
# Older builds used `launchctl submit` which can relaunch Codex after the user quits
# or after SwiftBar exits — that is unexpected and unwanted.
release_codex_launchd_job() {
  /bin/launchctl remove "gui/$(/usr/bin/id -u)/$CODEX_APP_JOB_LABEL" >/dev/null 2>&1 || true
  /bin/launchctl remove "$CODEX_APP_JOB_LABEL" >/dev/null 2>&1 || true
}

launch_codex_with_cdp() {
  local port="$1"
  validate_cdp_port "$port" || fail "Refusing to launch ChatGPT with an invalid CDP port."
  [ "${CODEX_SKIN_TEST_MODE:-0}" != "1" ] \
    || fail "Refusing to launch ChatGPT while CODEX_SKIN_TEST_MODE=1."
  : > "$APP_LOG"
  : > "$APP_ERROR_LOG"
  release_codex_launchd_job
  # Start as a normal user process (NOT launchctl submit). submit keeps a job
  # that will restart Codex when the window is closed.
  /usr/bin/open -na "$CODEX_BUNDLE" --args \
    --remote-debugging-address=127.0.0.1 \
    --remote-debugging-port="$port" \
    >>"$APP_LOG" 2>>"$APP_ERROR_LOG" || true
  # Fallback if open failed to pass args on some builds
  if ! codex_is_running; then
    /usr/bin/nohup "$CODEX_EXE" \
      --remote-debugging-address=127.0.0.1 \
      --remote-debugging-port="$port" \
      >>"$APP_LOG" 2>>"$APP_ERROR_LOG" &
  fi
}

launch_codex_normally() {
  [ "${CODEX_SKIN_TEST_MODE:-0}" != "1" ] \
    || fail "Refusing to launch ChatGPT while CODEX_SKIN_TEST_MODE=1."
  release_codex_launchd_job
  /usr/bin/open -na "$CODEX_BUNDLE"
}
