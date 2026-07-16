# Runtime notes

- Discover the official `com.openai.codex` bundle on every launch; do not assume an upgrade keeps the same executable internals.
- Use `Contents/Resources/cua_node/bin/node` from that bundle. Require Node.js 20+, a valid strict code signature, matching architecture, and OpenAI Team ID `2DC432GLL2` on both app and runtime.
- Do not ship a Node binary and do not depend on a globally installed `node` or `npm`.
- Launch the official bundle as a normal user process with `--remote-debugging-address=127.0.0.1` and a selected port. Do not register a keep-alive job that silently relaunches ChatGPT after the user quits.
- Prefer port `9341`; scan through `9441` on collision and record the selected port in state.
- Accept CDP only when the listener belongs to the discovered Codex main process or one of its legitimate descendants, the WebSocket URL is loopback-only, and an `app://` renderer exposes expected native shell markers.
- Treat loopback CDP as locally privileged but unauthenticated. Keep the themed session limited to trusted local use and close the port through a full Restore when finished.
- Poll page targets and reinject after document loads. A debounced mutation observer plus a low-frequency safety timer handles in-page route changes.
- Record injector PID, start time, executable, script path, app identity, selected port, and theme directory. A stop signal requires a canonical decimal PID greater than 1, an exact live command line built from the trusted current runtime / injector / validated port / theme directory, and a non-empty matching process start time; saved path strings alone never authorize a signal.
- Revalidate every state-derived CDP port as a canonical decimal value in `1024..65535` before shell arithmetic, listener inspection, or a network request. Keep startup verification output in a random `mktemp` regular file inside the mode-`0700` state root, force mode `0600`, and remove it from the lifecycle exit trap.
- Store mutable data under `~/Library/Application Support/CodexSkinPlugin`; keep the installed program under `~/.codex/codex-skin-plugin` so it remains independent from legacy Dream Skin installs.
- Back up and restore only `appearanceTheme` and `appearanceDarkCodeThemeId`. Leave `appearanceDarkChromeTheme` and unrelated TOML content untouched.
- Never modify, replace, unpack, repack, re-sign, or back up `app.asar`.
