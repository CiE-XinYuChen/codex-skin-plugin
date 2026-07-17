#!/bin/bash

set -euo pipefail
ROOT="$(cd "$(/usr/bin/dirname "$0")/.." && pwd -P)"
NODE="${NODE:-/Applications/ChatGPT.app/Contents/Resources/cua_node/bin/node}"
[ -x "$NODE" ] || { printf 'ChatGPT.app bundled Node.js was not found: %s\n' "$NODE" >&2; exit 1; }
export CODEX_SKIN_TEST_MODE=1
TEST_MODE="repo"
case "${1:-}" in
  "") ;;
  --package-mode) TEST_MODE="package" ;;
  *) printf 'Usage: %s [--package-mode]\n' "$0" >&2; exit 2 ;;
esac
[ "$#" -le 1 ] || { printf 'Usage: %s [--package-mode]\n' "$0" >&2; exit 2; }

while IFS= read -r file; do /bin/bash -n "$file"; done < <(
  /usr/bin/find "$ROOT" -type f \( -name '*.sh' -o -name '*.command' \) \
    ! -path '*/release/*' -print
)
while IFS= read -r file; do "$NODE" --check "$file" >/dev/null; done < <(
  /usr/bin/find "$ROOT/scripts" "$ROOT/assets" -type f \( -name '*.mjs' -o -name '*.js' \) -print
)

if /usr/bin/grep -R -n -E 'dream-skin-skin|DREAM_SKIN_SKIN|1\.0\.0-rc2|CodexDreamSkinStudio|codex-dream-skin-studio' \
  "$ROOT/scripts" "$ROOT/assets" >/dev/null; then
  printf 'Legacy release-candidate identifiers remain in runtime files.\n' >&2
  exit 1
fi
if /usr/bin/grep -q '/Applications/Codex\.app' "$ROOT/scripts/common-macos.sh"; then
  printf 'The new runtime still falls back to the former standalone Codex.app.\n' >&2
  exit 1
fi
if [ "$TEST_MODE" = "repo" ]; then
  # These checks describe repository publishing policy, not the standalone
  # engine contract. A plugin release intentionally embeds only the engine and
  # therefore runs the same test file with --package-mode after extraction.
  REPO_ROOT="$(cd "$ROOT/.." && pwd -P)"
  if /usr/bin/grep -R -n -i -E 'passion8|aff=TuPe' \
    "$REPO_ROOT/README.md" "$REPO_ROOT/README.en.md" "$REPO_ROOT/docs" "$ROOT/assets/theme.json" >/dev/null; then
    printf 'Removed sponsor or relay advertising returned to public project content.\n' >&2
    exit 1
  fi
  [ -s "$REPO_ROOT/docs/images/qq-group-1064534190.jpg" ] \
    || { printf 'The Chinese community QR image is missing.\n' >&2; exit 1; }
  /usr/bin/grep -q '1064534190' "$REPO_ROOT/README.md"
  /usr/bin/grep -q 'Star History / Trending' "$REPO_ROOT/README.md"
  /usr/bin/grep -q 'Star History / Trending' "$REPO_ROOT/README.en.md"
  if /usr/bin/grep -q -E '1064534190|QQ[[:space:]]*(群|group)' "$REPO_ROOT/README.en.md"; then
    printf 'QQ community details must appear only in the Chinese README.\n' >&2
    exit 1
  fi
fi
if /usr/bin/grep -R -n -E '(writeFile|rename|copyFile|rm).*app\.asar' "$ROOT/scripts" >/dev/null; then
  printf 'A runtime script appears to mutate app.asar.\n' >&2
  exit 1
fi
/usr/bin/grep -q 'codesign --verify --deep --strict' "$ROOT/scripts/common-macos.sh"
if /usr/bin/grep -q 'continuing with soft verification' "$ROOT/scripts/start-codex-skin-plugin-macos.sh"; then
  printf 'Start script still permits an unverified CDP fallback.\n' >&2
  exit 1
fi
for consent_script in \
  "$ROOT/scripts/apply-from-menubar-macos.sh" \
  "$ROOT/scripts/load-image-theme-macos.sh" \
  "$ROOT/scripts/switch-theme-macos.sh"; do
  /usr/bin/grep -q -- '--prompt-restart' "$consent_script" \
    || { printf 'Cold apply path does not request restart consent: %s\n' "$consent_script" >&2; exit 1; }
  if /usr/bin/grep -q -- '--restart-existing' "$consent_script"; then
    printf 'Cold apply path still pre-authorizes a ChatGPT restart: %s\n' "$consent_script" >&2
    exit 1
  fi
done

"$NODE" "$ROOT/scripts/injector.mjs" --check-payload >/dev/null
"$NODE" "$ROOT/tests/test-runtime-contract.mjs"
NODE="$NODE" "$ROOT/tests/test-theme-pack.sh"
NODE="$NODE" "$ROOT/tests/test-protocol-safety.sh"
/bin/bash "$ROOT/tests/test-hot-reapply-safety.sh"

TMP="$(/usr/bin/mktemp -d /tmp/codex-skin-plugin-tests.XXXXXX)"
trap '/bin/rm -rf "$TMP"' EXIT
/bin/mkdir -p "$TMP/theme"
/bin/cp "$ROOT/assets/portal-hero.png" "$TMP/theme/background.png"
"$NODE" "$ROOT/scripts/write-theme.mjs" custom --output-dir "$TMP/theme" \
  --image background.png --name '测试主题' --tagline '测试口号' --quote 'TEST' \
  --accent '#11aa55' --secondary '#22bbcc' --highlight '#663399' >/dev/null
PAYLOAD_JSON="$("$NODE" "$ROOT/scripts/injector.mjs" --check-payload --theme-dir "$TMP/theme")"
"$NODE" -e '
  const value = JSON.parse(process.argv[1]);
  if (!value.pass || value.version !== "1.3.1" || value.testedAppBaseline !== "26.707.91948" ||
      value.themeName !== "测试主题" || value.imageBytes < 1 ||
      JSON.stringify(value.supportedSurfaces) !== JSON.stringify(["chat", "work", "codex"])) process.exit(1);
' "$PAYLOAD_JSON"
"$NODE" -e '
  const fs = require("node:fs");
  const theme = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
  if (!theme.modes?.light || !theme.modes?.dark || theme.design?.density !== "balanced") process.exit(1);
' "$TMP/theme/theme.json"
/usr/bin/grep -q 'data-codex-skin-product' "$ROOT/assets/renderer-inject.js"
/usr/bin/grep -q 'data-codex-skin-surface' "$ROOT/assets/renderer-inject.js"
/usr/bin/grep -q 'data-codex-skin-shell' "$ROOT/assets/renderer-inject.js"
/usr/bin/grep -q 'codex-skin-chat-surface' "$ROOT/assets/codex-skin-plugin.css"
"$NODE" "$ROOT/scripts/write-theme.mjs" reset-demo --output-dir "$TMP/theme" >/dev/null
[ ! -e "$TMP/theme" ]

CONFIG="$TMP/config.toml"
BACKUP="$TMP/theme-backup.json"
/usr/bin/printf '%s\n' \
  'model = "gpt-5"' \
  '' \
  '[desktop]' \
  'appearanceTheme = "system"' \
  'appearanceDarkCodeThemeId = "vscode-dark"' \
  'keepMe = true' > "$CONFIG"
/bin/cp "$CONFIG" "$TMP/original.toml"
"$NODE" "$ROOT/scripts/theme-config.mjs" install "$CONFIG" "$BACKUP" >/dev/null
/usr/bin/grep -q 'appearanceTheme = "system"' "$CONFIG"
"$NODE" "$ROOT/scripts/theme-config.mjs" restore "$CONFIG" "$BACKUP" >/dev/null
/usr/bin/cmp -s "$CONFIG" "$TMP/original.toml"

MANIFEST_CASE="$TMP/release-manifest"
/bin/mkdir -p "$MANIFEST_CASE"
/usr/bin/printf 'verified payload\n' > "$MANIFEST_CASE/payload.txt"
"$ROOT/scripts/write-release-manifest.sh" "$MANIFEST_CASE" >/dev/null
"$ROOT/scripts/verify-release-manifest.sh" "$MANIFEST_CASE" >/dev/null
/usr/bin/printf 'unexpected\n' > "$MANIFEST_CASE/extra.txt"
if "$ROOT/scripts/verify-release-manifest.sh" "$MANIFEST_CASE" >/dev/null 2>&1; then
  printf 'Release verifier accepted an extra file.\n' >&2
  exit 1
fi
/bin/rm "$MANIFEST_CASE/extra.txt"
/bin/ln -s payload.txt "$MANIFEST_CASE/link.txt"
if "$ROOT/scripts/verify-release-manifest.sh" "$MANIFEST_CASE" >/dev/null 2>&1; then
  printf 'Release verifier accepted a symbolic link.\n' >&2
  exit 1
fi
/bin/rm "$MANIFEST_CASE/link.txt"
/bin/mkdir "$MANIFEST_CASE/unreadable"
/usr/bin/printf 'hidden extra payload\n' > "$MANIFEST_CASE/unreadable/extra.txt"
/bin/chmod 000 "$MANIFEST_CASE/unreadable"
if "$ROOT/scripts/verify-release-manifest.sh" "$MANIFEST_CASE" >/dev/null 2>&1; then
  /bin/chmod 700 "$MANIFEST_CASE/unreadable"
  printf 'Release verifier accepted an unreadable extra subtree.\n' >&2
  exit 1
fi
/bin/chmod 700 "$MANIFEST_CASE/unreadable"
/bin/rm -rf "$MANIFEST_CASE/unreadable"
/usr/bin/printf 'tampered payload\n' > "$MANIFEST_CASE/payload.txt"
if "$ROOT/scripts/verify-release-manifest.sh" "$MANIFEST_CASE" >/dev/null 2>&1; then
  printf 'Release verifier accepted tampered content.\n' >&2
  exit 1
fi

# The restart boundary is a fixed, no-argument external handoff. It must
# revalidate its complete engine root before forwarding only
# --restart-existing to the trusted launcher.
HANDOFF_CASE="$TMP/restart-handoff"
HANDOFF_CAPTURE="$TMP/restart-handoff-args.txt"
/bin/mkdir -p "$HANDOFF_CASE/scripts"
/bin/cp "$ROOT/Codex Skin Plugin Restart Handoff.command" "$HANDOFF_CASE/"
/bin/cp "$ROOT/scripts/verify-release-manifest.sh" "$HANDOFF_CASE/scripts/"
/bin/cp "$ROOT/scripts/write-release-manifest.sh" "$HANDOFF_CASE/scripts/"
/usr/bin/printf '%s\n' \
  '#!/bin/bash' \
  'set -euo pipefail' \
  '/usr/bin/printf "%s\n" "$*" > "${HANDOFF_CAPTURE:?}"' \
  > "$HANDOFF_CASE/scripts/start-codex-skin-plugin-macos.sh"
/bin/chmod 700 \
  "$HANDOFF_CASE/Codex Skin Plugin Restart Handoff.command" \
  "$HANDOFF_CASE/scripts/verify-release-manifest.sh" \
  "$HANDOFF_CASE/scripts/write-release-manifest.sh" \
  "$HANDOFF_CASE/scripts/start-codex-skin-plugin-macos.sh"
"$HANDOFF_CASE/scripts/write-release-manifest.sh" "$HANDOFF_CASE" >/dev/null
CODEX_SKIN_HANDOFF_TEST_MODE=1 HANDOFF_CAPTURE="$HANDOFF_CAPTURE" \
  "$HANDOFF_CASE/Codex Skin Plugin Restart Handoff.command" >/dev/null
[ "$(/bin/cat "$HANDOFF_CAPTURE")" = "--restart-existing" ] \
  || { printf 'Restart handoff forwarded unexpected arguments.\n' >&2; exit 1; }
if CODEX_SKIN_HANDOFF_TEST_MODE=1 HANDOFF_CAPTURE="$HANDOFF_CAPTURE" \
  "$HANDOFF_CASE/Codex Skin Plugin Restart Handoff.command" unexpected >/dev/null 2>&1; then
  printf 'Restart handoff accepted an argument.\n' >&2
  exit 1
fi
/usr/bin/printf 'tampered\n' >> "$HANDOFF_CASE/scripts/start-codex-skin-plugin-macos.sh"
if CODEX_SKIN_HANDOFF_TEST_MODE=1 HANDOFF_CAPTURE="$HANDOFF_CAPTURE" \
  "$HANDOFF_CASE/Codex Skin Plugin Restart Handoff.command" >/dev/null 2>&1; then
  printf 'Restart handoff accepted a tampered engine root.\n' >&2
  exit 1
fi

/usr/bin/env -u HOME /bin/bash -c '. "$1/scripts/common-macos.sh"; [ -n "$HOME" ] && [ "$SKIN_VERSION" = "1.3.1" ]' _ "$ROOT"

# A reader/startup must wait while another process has temporarily displaced
# the active theme during an atomic swap. It must not recreate the bundled
# theme inside that rename window.
LOCK_HOME="$TMP/lock-home"
LOCK_READY="$TMP/theme-lock-ready"
/bin/mkdir -p "$LOCK_HOME"
HOME="$LOCK_HOME" NODE="$NODE" /bin/bash -c '
  . "$1/scripts/common-macos.sh"
  ensure_active_theme
' _ "$ROOT"
HOME="$LOCK_HOME" NODE="$NODE" /bin/bash -c '
  . "$1/scripts/common-macos.sh"
  held="$STATE_ROOT/.theme-held-test"
  cleanup_lock_test() {
    if [ -d "$held" ] && [ ! -e "$THEME_DIR" ]; then /bin/mv "$held" "$THEME_DIR"; fi
    release_theme_mutation_lock
  }
  trap cleanup_lock_test EXIT HUP INT TERM
  acquire_theme_mutation_lock 5
  /bin/mv "$THEME_DIR" "$held"
  /usr/bin/touch "$2"
  /bin/sleep 0.8
  /bin/mv "$held" "$THEME_DIR"
' _ "$ROOT" "$LOCK_READY" &
LOCK_OWNER_PID="$!"
for _ in 1 2 3 4 5 6 7 8 9 10; do
  [ -f "$LOCK_READY" ] && break
  /bin/sleep 0.1
done
[ -f "$LOCK_READY" ] || { printf 'Theme lock regression owner did not become ready.\n' >&2; exit 1; }
HOME="$LOCK_HOME" NODE="$NODE" /bin/bash -c '
  . "$1/scripts/common-macos.sh"
  ensure_active_theme
' _ "$ROOT" &
LOCK_WAITER_PID="$!"
/bin/sleep 0.2
if ! /bin/kill -0 "$LOCK_WAITER_PID" 2>/dev/null; then
  printf 'Theme initialization bypassed an active cross-process mutation lock.\n' >&2
  exit 1
fi
wait "$LOCK_OWNER_PID"
wait "$LOCK_WAITER_PID"
HOME="$LOCK_HOME" NODE="$NODE" /bin/bash -c '
  . "$1/scripts/common-macos.sh"
  require_active_theme
  [ ! -e "$STATE_ROOT/.theme-held-test" ]
' _ "$ROOT"

# A lifecycle child may inherit the mutation scope only from the direct parent
# that actually owns the shlock. The child must not remove its parent's lock.
SCOPE_HOME="$TMP/scope-home"
SCOPE_CHILD="$TMP/theme-scope-child.sh"
/bin/mkdir -p "$SCOPE_HOME"
/usr/bin/printf '%s\n' \
  '#!/bin/bash' \
  'set -euo pipefail' \
  '. "$1/scripts/common-macos.sh"' \
  'begin_theme_mutation_scope 5' \
  '[ "$THEME_MUTATION_SCOPE_INHERITED" = "true" ]' \
  'end_theme_mutation_scope' \
  '[ -f "$THEME_MUTATION_LOCK" ]' > "$SCOPE_CHILD"
/bin/chmod 700 "$SCOPE_CHILD"
HOME="$SCOPE_HOME" NODE="$NODE" /bin/bash -c '
  . "$1/scripts/common-macos.sh"
  acquire_theme_mutation_lock 5
  CODEX_SKIN_THEME_LOCK_HELD=1 HOME="$HOME" NODE="$NODE" "$2" "$1"
  [ -f "$THEME_MUTATION_LOCK" ]
  [ "$(/bin/cat "$THEME_MUTATION_LOCK")" = "$$" ]
  release_theme_mutation_lock
' _ "$ROOT" "$SCOPE_CHILD"

# A forged inheritance flag is insufficient when the direct parent does not
# own the lock file.
FORGED_HOME="$TMP/forged-scope-home"
HOME="$FORGED_HOME" NODE="$NODE" /bin/bash -c '
  . "$1/scripts/common-macos.sh"
  ensure_state_root
  /usr/bin/printf "1\n" > "$THEME_MUTATION_LOCK"
  /bin/chmod 600 "$THEME_MUTATION_LOCK"
' _ "$ROOT"
if CODEX_SKIN_THEME_LOCK_HELD=1 HOME="$FORGED_HOME" NODE="$NODE" \
  "$SCOPE_CHILD" "$ROOT" >/dev/null 2>&1; then
  printf 'A lifecycle child trusted a forged parent-lock environment flag.\n' >&2
  exit 1
fi

# Full restore must not stop the injector, remove live DOM, or discard state
# while an unauthenticated CDP session is still running without restart consent.
RESTORE_GUARD_LOG="$TMP/restore-guard.log"
if HOME="$TMP/restore-guard-home" NODE="$NODE" /bin/bash -c '
  . "$1/scripts/common-macos.sh"
  require_full_restore_restart_authorization true true false
' _ "$ROOT" >"$RESTORE_GUARD_LOG" 2>&1; then
  printf 'Full restore accepted a running CDP session without restart authorization.\n' >&2
  exit 1
fi
/usr/bin/grep -q 'pause-codex-skin-plugin-macos.sh' "$RESTORE_GUARD_LOG"
/usr/bin/grep -q -- '--restart-chatgpt' "$RESTORE_GUARD_LOG"
HOME="$TMP/restore-guard-home" NODE="$NODE" /bin/bash -c '
  . "$1/scripts/common-macos.sh"
  require_full_restore_restart_authorization false false false
  require_full_restore_restart_authorization true true true
' _ "$ROOT"

# State PID fields are hostile input. A negative pseudo-PID is rejected before
# any signal syscall, and matching saved path strings must not authorize killing
# an unrelated process even when its real start time is recorded.
HOME="$TMP/pid-validation-home" NODE="$NODE" /bin/bash -c '
  . "$1/scripts/common-macos.sh"
  ! validate_recorded_pid -1
  ! validate_recorded_pid 0
  ! validate_recorded_pid 01
  validate_recorded_pid 2
  ensure_state_root
  /bin/sleep 30 &
  stranger=$!
  cleanup_pid_test() {
    /bin/kill -TERM "$stranger" 2>/dev/null || true
    wait "$stranger" 2>/dev/null || true
  }
  trap cleanup_pid_test EXIT HUP INT TERM
  started=""
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    started="$(process_started_at "$stranger" || true)"
    [ -n "$started" ] && break
    /bin/sleep 0.02
  done
  [ -n "$started" ]
  "$NODE" -e '\''
    const fs = require("node:fs");
    const [file, pid, startedAt, nodePath, injectorPath] = process.argv.slice(1);
    fs.writeFileSync(file, `${JSON.stringify({
      port: 19342,
      injectorPid: Number(pid),
      injectorStartedAt: startedAt,
      nodePath,
      injectorPath
    })}\n`, { mode: 0o600 });
  '\'' "$STATE_PATH" "$stranger" "$started" "$NODE" "$INJECTOR"
  stop_recorded_injector
  /bin/kill -0 "$stranger" 2>/dev/null
' _ "$ROOT"

# A process may forge the expected ps command via argv[0]/process title. The
# kernel-backed executable identity check must reject a different text image.
HOME="$TMP/pid-executable-home" NODE="$NODE" /bin/bash -c '
  . "$1/scripts/common-macos.sh"
  /bin/bash -c '\''exec -a "$1" /bin/sleep 30'\'' _ \
    "$NODE $INJECTOR --watch --port 19344 --theme-dir $THEME_DIR" &
  spoof=$!
  cleanup_executable_test() {
    /bin/kill -TERM "$spoof" 2>/dev/null || true
    wait "$spoof" 2>/dev/null || true
  }
  trap cleanup_executable_test EXIT HUP INT TERM
  /bin/sleep 0.1
  ! process_uses_executable "$spoof" "$NODE"
' _ "$ROOT"

# A genuinely matching watcher remains stoppable after the stronger PID checks.
HOME="$TMP/pid-positive-home" NODE="$NODE" /bin/bash -c '
  . "$1/scripts/common-macos.sh"
  ensure_active_theme
  "$NODE" "$INJECTOR" --watch --port 19343 --theme-dir "$THEME_DIR" >/dev/null 2>/dev/null &
  watcher=$!
  cleanup_watcher_test() {
    /bin/kill -KILL "$watcher" 2>/dev/null || true
    wait "$watcher" 2>/dev/null || true
  }
  trap cleanup_watcher_test EXIT HUP INT TERM
  /bin/sleep 0.2
  started="$(process_started_at "$watcher" || true)"
  [ -n "$started" ]
  process_uses_executable "$watcher" "$NODE"
  write_state 19343 "$watcher" "$started" 0
  stop_recorded_injector
  wait "$watcher" 2>/dev/null || true
  ! /bin/kill -0 "$watcher" 2>/dev/null
' _ "$ROOT"

# A state string that would execute a command if recursively evaluated by Bash
# arithmetic must be rejected before select_available_port reaches `$((...))`.
PORT_ATTACK_HOME="$TMP/port-attack-home"
PORT_ATTACK_MARKER="$TMP/port-arithmetic-executed"
HOME="$PORT_ATTACK_HOME" NODE="$NODE" /bin/bash -c '
  . "$1/scripts/common-macos.sh"
  ensure_state_root
  "$NODE" -e '\''
    const fs = require("node:fs");
    const payload = "9341+$(/usr/bin/touch " + process.argv[2] + ")";
    fs.writeFileSync(process.argv[1], `${JSON.stringify({ port: payload })}\n`, { mode: 0o600 });
  '\'' "$STATE_PATH" "$2"
  ! state_cdp_port >/dev/null
' _ "$ROOT" "$PORT_ATTACK_MARKER"
if HOME="$PORT_ATTACK_HOME" NODE="$NODE" /bin/bash -c '
  . "$1/scripts/common-macos.sh"
  hostile="$(state_field port)"
  select_available_port "$hostile"
' _ "$ROOT" >/dev/null 2>&1; then
  printf 'A malicious state port reached shell arithmetic.\n' >&2
  exit 1
fi
[ ! -e "$PORT_ATTACK_MARKER" ] \
  || { printf 'A malicious state port executed a command.\n' >&2; exit 1; }

# Verification scratch files must be random, private regular files below the
# secured state root. Two creations also guard against the former PID-derived
# predictable /tmp filename pattern.
HOME="$TMP/private-temp-home" NODE="$NODE" /bin/bash -c '
  . "$1/scripts/common-macos.sh"
  first="$(create_private_state_temp_file start-verify)"
  second="$(create_private_state_temp_file start-verify)"
  [ "$first" != "$second" ]
  case "$first" in "$STATE_ROOT"/.start-verify.*) ;; *) exit 1 ;; esac
  case "$second" in "$STATE_ROOT"/.start-verify.*) ;; *) exit 1 ;; esac
  [ "$(/usr/bin/stat -f "%HT:%Lp" "$first")" = "Regular File:600" ]
  [ "$(/usr/bin/stat -f "%HT:%Lp" "$second")" = "Regular File:600" ]
  [ "$(/usr/bin/stat -f "%Lp" "$STATE_ROOT")" = "700" ]
  /bin/rm -f "$first" "$second"
' _ "$ROOT"
if /usr/bin/grep -q '/tmp/codex-skin-plugin-verify' "$ROOT/scripts/start-codex-skin-plugin-macos.sh"; then
  printf 'Start verification returned to a predictable /tmp filename.\n' >&2
  exit 1
fi
/usr/bin/grep -q 'create_private_state_temp_file start-verify' "$ROOT/scripts/start-codex-skin-plugin-macos.sh"
/usr/bin/grep -q '/bin/rm -f "$VERIFY_OUTPUT"' "$ROOT/scripts/start-codex-skin-plugin-macos.sh"

# Releasing a regular shlock while another process is between existence and
# stat probes is a normal retry, not corruption. Stress that window, while
# retaining fail-closed behavior for symlinks and non-regular lock objects.
LOCK_RACE_HOME="$TMP/lock-race-home"
iteration=0
while [ "$iteration" -lt 24 ]; do
  HOME="$LOCK_RACE_HOME" NODE="$NODE" /bin/bash -c '
    . "$1/scripts/common-macos.sh"
    acquire_theme_mutation_lock 5
    /bin/sleep 0.01
    release_theme_mutation_lock
  ' _ "$ROOT" &
  race_owner=$!
  HOME="$LOCK_RACE_HOME" NODE="$NODE" /bin/bash -c '
    . "$1/scripts/common-macos.sh"
    acquire_theme_mutation_lock 5
    release_theme_mutation_lock
  ' _ "$ROOT" &
  race_waiter=$!
  wait "$race_owner"
  wait "$race_waiter"
  iteration=$((iteration + 1))
done
for unsafe_kind in symlink directory; do
  unsafe_home="$TMP/unsafe-lock-$unsafe_kind-home"
  HOME="$unsafe_home" NODE="$NODE" /bin/bash -c '
    . "$1/scripts/common-macos.sh"
    ensure_state_root
    if [ "$2" = symlink ]; then
      /bin/ln -s "$STATE_ROOT" "$THEME_MUTATION_LOCK"
    else
      /bin/mkdir "$THEME_MUTATION_LOCK"
    fi
  ' _ "$ROOT" "$unsafe_kind"
  if HOME="$unsafe_home" NODE="$NODE" /bin/bash -c '
    . "$1/scripts/common-macos.sh"
    acquire_theme_mutation_lock 1
  ' _ "$ROOT" >/dev/null 2>&1; then
    printf 'Theme lock accepted unsafe %s object.\n' "$unsafe_kind" >&2
    exit 1
  fi
done

"$NODE" -e '
  const fs = require("node:fs");
  const start = fs.readFileSync(process.argv[1], "utf8");
  const hot = fs.readFileSync(process.argv[2], "utf8");
  const engine = fs.readFileSync(process.argv[3], "utf8");
  const restore = fs.readFileSync(process.argv[4], "utf8");
  const ordered = (source, needles) => {
    let cursor = -1;
    for (const needle of needles) {
      cursor = source.indexOf(needle, cursor + 1);
      if (cursor < 0) return false;
    }
    return true;
  };
  if (!ordered(start, [
    "begin_theme_mutation_scope 30",
    "trap cleanup_start_theme_scope EXIT",
    "ensure_active_theme_locked",
    "stop_recorded_injector",
    "write_state \"$PORT\" \"$INJECTOR_PID\"",
    "\ncleanup_start_theme_scope\ntrap - EXIT HUP INT TERM",
  ])) throw new Error("start lifecycle is no longer fully covered by the mutation scope");
  const promptBranch = start.indexOf("if [ \"$PROMPT_RESTART\" = \"true\" ]");
  const restartDialog = start.indexOf("display dialog \"ChatGPT 需要重启一次", promptBranch);
  const promptAuthorization = start.indexOf("    RESTART_EXISTING=\"true\"", restartDialog);
  const authorizedStop = start.indexOf("  stop_codex true", promptAuthorization);
  if (promptBranch < 0 || restartDialog < promptBranch || promptAuthorization < restartDialog ||
      authorizedStop < promptAuthorization) {
    throw new Error("prompted cold start no longer obtains dialog consent before restart authorization");
  }
  const foreground = start.indexOf("if [ \"$FOREGROUND_INJECTOR\" = \"true\" ]");
  const foregroundState = start.indexOf("  write_state \"$PORT\" \"$$\"", foreground);
  const foregroundRelease = start.indexOf("  end_theme_mutation_scope", foreground);
  const foregroundExec = start.indexOf("  exec \"$NODE\"", foreground);
  if (foreground < 0 || foregroundState < foreground || foregroundRelease < foregroundState ||
      foregroundExec < foregroundRelease) {
    throw new Error("foreground start no longer records itself and releases its lifecycle scope before exec");
  }
  if (!ordered(hot, [
    "begin_theme_mutation_scope 30",
    "trap cleanup_hot_apply_scope EXIT",
    "require_active_theme",
    "hot_reapply_theme",
    "  end_theme_mutation_scope",
  ])) throw new Error("hot apply is no longer fully covered by the mutation scope");
  if (!engine.includes("CODEX_SKIN_THEME_LOCK_HELD: \"1\"")) {
    throw new Error("AI hot apply no longer declares its verified parent transaction");
  }
  if (!ordered(restore, [
    "require_full_restore_restart_authorization",
    "stop_recorded_injector",
    "release_codex_launchd_job",
    "\"$NODE\" \"$INJECTOR\" --remove",
    "/bin/rm -f \"$STATE_PATH\"",
  ])) throw new Error("full restore mutates its live session before restart authorization");
' "$ROOT/scripts/start-codex-skin-plugin-macos.sh" \
  "$ROOT/scripts/hot-apply-codex-skin-plugin-macos.sh" \
  "$ROOT/ai-designer/src/theme-engine.ts" \
  "$ROOT/scripts/restore-codex-skin-plugin-macos.sh"

/bin/mkdir -p "$TMP/doctor-home/.codex"
/bin/cp "$CONFIG" "$TMP/doctor-home/.codex/config.toml"
HOME="$TMP/doctor-home" NODE="$NODE" "$ROOT/scripts/doctor-macos.sh" >/dev/null

[ -f "$ROOT/ai-designer/web/designer-widget.html" ]
/usr/bin/grep -q 'ui/notifications/tool-result' "$ROOT/ai-designer/web/designer-widget.html"
/usr/bin/grep -q 'data-host-theme="dark"' "$ROOT/ai-designer/web/designer-widget.html"
[ -f "$ROOT/ai-designer/THIRD_PARTY_NOTICES.md" ] \
  || { printf 'AI Designer third-party notice policy is missing.\n' >&2; exit 1; }

if [ "$TEST_MODE" = "repo" ]; then
  [ -f "$ROOT/ai-designer/package-lock.json" ]
  [ -f "$ROOT/ai-designer/src/server.ts" ]
  /usr/bin/grep -q 'codex_skin_apply_preview' "$ROOT/ai-designer/src/server.ts"
  /usr/bin/grep -q 'codex_skin_undo_last_apply' "$ROOT/ai-designer/src/server.ts"
  /usr/bin/grep -q 'codex_skin_export_theme_pack' "$ROOT/ai-designer/src/server.ts"
  /usr/bin/grep -q 'codex_skin_inspect_theme_pack' "$ROOT/ai-designer/src/server.ts"
  /usr/bin/grep -q 'codex_skin_import_theme_pack' "$ROOT/ai-designer/src/server.ts"
  /usr/bin/grep -q 'codex_skin_apply_imported_theme' "$ROOT/ai-designer/src/server.ts"
  /usr/bin/grep -q 'codex_skin_handoff_restart' "$ROOT/ai-designer/src/server.ts"
  /usr/bin/grep -q 'codex_skin_handoff_restart_from_widget' "$ROOT/ai-designer/src/server.ts"
  /usr/bin/grep -q 'restart-handoff' "$ROOT/ai-designer/src/user-presence.ts"
  /usr/bin/grep -q '安全重启并应用' "$ROOT/ai-designer/web/designer-widget.html"
  /usr/bin/grep -q 'successfulStructured' "$ROOT/ai-designer/web/designer-widget.html"
  /usr/bin/grep -q 'const live = await hotApply();' "$ROOT/ai-designer/src/theme-engine.ts"
  /usr/bin/grep -q 'spawn("/usr/bin/open", \["-b", "com.apple.Terminal", RESTART_HANDOFF_PATH\]' "$ROOT/ai-designer/src/server.ts"
  [ -x "$ROOT/Codex Skin Plugin Restart Handoff.command" ]
  /bin/bash -n "$ROOT/Codex Skin Plugin Restart Handoff.command"
  /usr/bin/grep -q 'verify-release-manifest.sh' "$ROOT/Codex Skin Plugin Restart Handoff.command"
  /usr/bin/grep -q -- '--restart-existing' "$ROOT/Codex Skin Plugin Restart Handoff.command"
  /usr/bin/grep -q 'StdioServerTransport' "$ROOT/ai-designer/src/server.ts"
  [ -x "$ROOT/ai-designer/node_modules/.bin/tsc" ] \
    || { printf 'AI Designer dependencies are missing; run npm ci in %s/ai-designer.\n' "$ROOT" >&2; exit 1; }
  [ -f "$ROOT/ai-designer/node_modules/tsx/dist/loader.mjs" ] \
    || { printf 'AI Designer tsx runtime is missing after dependency installation.\n' >&2; exit 1; }
  [ -f "$ROOT/ai-designer/node_modules/esbuild/bin/esbuild" ] \
    || { printf 'AI Designer esbuild dependency is missing after dependency installation.\n' >&2; exit 1; }
  (cd "$ROOT/ai-designer" && "$NODE" ./node_modules/typescript/bin/tsc --noEmit)
  (cd "$ROOT/ai-designer" && "$NODE" --import tsx test/user-presence.mts)
  (cd "$ROOT/ai-designer" && "$NODE" --import tsx test/theme-engine-transaction.mts)
  (cd "$ROOT/ai-designer" && "$NODE" test/stdio-smoke.mjs --direct)
  (cd "$ROOT/ai-designer" && "$NODE" scripts/build-bundle.mjs)
  (cd "$ROOT/ai-designer" && "$NODE" test/stdio-smoke.mjs --bundle)
else
  [ ! -e "$ROOT/ai-designer/node_modules" ] \
    || { printf 'Release engine unexpectedly contains ai-designer/node_modules.\n' >&2; exit 1; }
fi

[ -s "$ROOT/ai-designer/dist/server.mjs" ] \
  || { printf 'Offline AI Designer server bundle is missing.\n' >&2; exit 1; }
[ -s "$ROOT/ai-designer/dist/server.mjs.LEGAL.txt" ] \
  || { printf 'AI Designer bundle legal comments are missing.\n' >&2; exit 1; }
[ -s "$ROOT/ai-designer/dist/THIRD_PARTY_LICENSES.txt" ] \
  || { printf 'AI Designer bundled third-party licenses are missing.\n' >&2; exit 1; }
"$NODE" --check "$ROOT/ai-designer/dist/server.mjs" >/dev/null
/bin/mkdir -p "$TMP/ai-home"
(cd "$ROOT/ai-designer" && HOME="$TMP/ai-home" NODE="$NODE" \
  "$NODE" test/stdio-bundle-smoke.mjs "$ROOT/scripts/start-ai-designer-macos.sh")

PLUGIN_ROOT=""
if [ "$TEST_MODE" = "repo" ]; then
  PLUGIN_ROOT="$ROOT/plugin/plugins/codex-skin-plugin"
  MARKETPLACE_MANIFEST="$ROOT/plugin/.agents/plugins/marketplace.json"
  [ -f "$PLUGIN_ROOT/.codex-plugin/plugin.json" ]
  [ -f "$PLUGIN_ROOT/.mcp.json" ]
  [ -f "$PLUGIN_ROOT/skills/codex-skin-plugin/SKILL.md" ]
  [ -x "$PLUGIN_ROOT/scripts/start-mcp-macos.sh" ]
  [ -x "$PLUGIN_ROOT/scripts/prepare-plugin-macos.sh" ]
  /usr/bin/grep -q 'prepare-plugin-macos.sh' "$PLUGIN_ROOT/scripts/start-mcp-macos.sh"
  "$NODE" "$ROOT/scripts/validate-plugin.mjs" "$PLUGIN_ROOT" "$MARKETPLACE_MANIFEST"
  if /usr/bin/grep -R -n '\[TODO' "$PLUGIN_ROOT" >/dev/null; then
    printf 'Plugin package still contains scaffold TODO markers.\n' >&2
    exit 1
  fi
  /usr/bin/grep -q 'xattr -dr com.apple.quarantine' "$PLUGIN_ROOT/scripts/prepare-plugin-macos.sh"
  "$ROOT/tests/test-plugin-preparation.sh"

  [ -f "$ROOT/installer/CodexSkinPluginInstaller.m" ]
  [ -x "$ROOT/installer/install-plugin-macos.sh" ]
  [ -x "$ROOT/scripts/build-installer-app.sh" ]
  [ -x "$ROOT/scripts/sign-notarize-installer-remote.sh" ]
  /bin/bash -n "$ROOT/installer/install-plugin-macos.sh"
  /bin/bash -n "$ROOT/scripts/build-installer-app.sh"
  /bin/bash -n "$ROOT/scripts/sign-notarize-installer-remote.sh"
  [ "$(/usr/bin/grep -c -- '--extract-certificates=' "$ROOT/scripts/sign-notarize-installer-remote.sh")" = "2" ]
  /usr/bin/grep -q 'codex://plugins/install/' "$ROOT/installer/install-plugin-macos.sh"
  /usr/bin/grep -q 'plugin marketplace add' "$ROOT/installer/install-plugin-macos.sh"
  /usr/bin/grep -q 'plugin list --json' "$ROOT/installer/install-plugin-macos.sh"
  /usr/bin/grep -q 'install-codex-skin-plugin-macos.sh' "$ROOT/installer/install-plugin-macos.sh"
  /usr/bin/grep -q 'ENGINE_ROOT=' "$ROOT/installer/install-plugin-macos.sh"
  /usr/bin/grep -q 'RunThemeEngine' "$ROOT/installer/CodexSkinPluginInstaller.m"
  /usr/bin/grep -q 'start-codex-skin-plugin-macos.sh' "$ROOT/installer/CodexSkinPluginInstaller.m"
  if /usr/bin/grep -q 'RestartChatGPTIfRunning' "$ROOT/installer/CodexSkinPluginInstaller.m"; then
    printf 'Native installer still restarts ChatGPT without starting the verified theme engine.\n' >&2
    exit 1
  fi
  if /usr/bin/grep -q 'pgrep -x ChatGPT' "$ROOT/scripts/status-codex-skin-plugin-macos.sh"; then
    printf 'Status still relies on an unreliable exact ChatGPT process name.\n' >&2
    exit 1
  fi
  /usr/bin/grep -q 'Never stop or restart ChatGPT directly from the current task' \
    "$PLUGIN_ROOT/skills/codex-skin-plugin/SKILL.md"
  /usr/bin/grep -q 'codex_skin_handoff_restart' \
    "$PLUGIN_ROOT/skills/codex-skin-plugin/SKILL.md"
  /usr/bin/grep -q 'codex_skin_handoff_restart_from_widget' \
    "$PLUGIN_ROOT/skills/codex-skin-plugin/SKILL.md"
  SDK="$(/usr/bin/xcrun --sdk macosx --show-sdk-path)"
  CLANG="$(/usr/bin/xcrun --find clang)"
  "$CLANG" -fobjc-arc -fsyntax-only -mmacosx-version-min=13.0 \
    -isysroot "$SDK" "$ROOT/installer/CodexSkinPluginInstaller.m" \
    -framework AppKit -framework Foundation
fi
/usr/bin/grep -q 'xattr -dr com.apple.quarantine' "$ROOT/scripts/prepare-downloaded-package-macos.sh"
SECURITY_SCAN_PATHS=("$ROOT/scripts" "$ROOT/installer")
[ -z "${PLUGIN_ROOT:-}" ] || SECURITY_SCAN_PATHS+=("$PLUGIN_ROOT/scripts")
if /usr/bin/grep -R -n -E 'spctl[[:space:]].*master-disable|csrutil[[:space:]]+disable' \
  "${SECURITY_SCAN_PATHS[@]}" >/dev/null; then
  printf 'A runtime script attempts to globally disable macOS security.\n' >&2
  exit 1
fi
"$ROOT/scripts/prepare-downloaded-package-macos.sh" --check >/dev/null

printf 'PASS (%s mode): syntax, payload, light/dark theme, offline AI Designer stdio, scoped quarantine handling, config round-trip, HOME recovery, production signature guard, and isolated doctor checks.\n' "$TEST_MODE"
