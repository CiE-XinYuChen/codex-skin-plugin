# Codex Skin Plugin for ChatGPT

Unofficial macOS theme studio for the official **ChatGPT desktop app**, including its ChatGPT Work and Codex surfaces.

Turn an image you like into a theme shared across Chat, Work, and Codex: dedicated Work / Codex home banners, a themed Chat panel, low-noise task backgrounds, and frosted content layers — while **keeping native sidebar, project picker, task content, menus, and composers** fully interactive.

This project injects through **local loopback CDP**. It does **not** modify the official `.app`, `app.asar`, or code signature.

> Not affiliated with OpenAI. Codex is a trademark of its respective owners.

## Current compatibility

- Current structure baseline: `/Applications/ChatGPT.app` `26.707.91948` (`com.openai.codex`)
- Supported surfaces: Chat, ChatGPT Work, and Codex
- Future app builds are handled through live structure detection on a best-effort basis; run Verify after updating ChatGPT

## Requirements

- macOS
- Official ChatGPT desktop app installed and launched at least once (`~/.codex/config.toml` exists)
- No global Node.js install required (uses the app’s signed bundled Node after validation)

## Recommended signed installer

Download `Codex-Skin-Plugin-1.3.1-macOS-signed-notarized.dmg` and its `.sha256` from the GitHub release. Verify the hash, open the DMG, then double-click **Codex Skin Plugin Installer.app**.

The universal Developer ID application validates the bundled marketplace, installs and enables the plugin, deploys the complete engine at `~/.codex/codex-skin-plugin`, then offers to start or restart ChatGPT with loopback CDP before opening the official `codex://plugins/install/...` page. Because this final action runs in the independent installer, it is not interrupted when ChatGPT exits. Start a new Codex task before the first conversation.

The signed installer never modifies ChatGPT.app or disables Gatekeeper. It writes only to the current user's `~/.codex`, `~/Library/Application Support/CodexSkinPlugin`, and the five documented Desktop launchers. It removes `com.apple.quarantine` only from the verified copy installed under `~/.codex`.

## Quick start (from this repo)

```bash
# 1) One-time source bootstrap using ChatGPT.app's bundled npm and the lockfile
CHATGPT_NODE_DIR="/Applications/ChatGPT.app/Contents/Resources/cua_node/bin"
(cd ai-designer && PATH="$CHATGPT_NODE_DIR:/usr/bin:/bin" "$CHATGPT_NODE_DIR/npm" ci --ignore-scripts --no-audit --no-fund)

# 2) Optional static checks (needs ChatGPT.app present for the bundled Node path)
./tests/run-tests.sh

# 3) Install to the stable path and create Desktop launchers
./scripts/install-codex-skin-plugin-macos.sh --no-launch

# 4) Customize with your image (Finder picker if you omit flags)
~/.codex/codex-skin-plugin/scripts/customize-theme-macos.sh

# 5) Start / re-apply, co-design with AI, verify, or restore via Desktop:
#    Codex Skin Plugin.command
#    Codex Skin Plugin - Customize.command
#    Codex Skin Plugin - AI Designer.command
#    Codex Skin Plugin - Verify.command
#    Codex Skin Plugin - Restore.command

# 6) Optional: menu bar (SwiftBar) — apply / pause / change image
./Install\ Menu\ Bar.command
# Look for 🎨 Skin in the top-right menu bar
```

The bootstrap is required only for a source checkout. Published full ZIPs, customer ZIPs, and plugin packages include the verified offline `ai-designer/dist/server.mjs` plus third-party notices, so installed users need neither `node_modules` nor a dependency download.

Install location after step 3:

| Item | Path |
| --- | --- |
| Engine | `~/.codex/codex-skin-plugin` |
| State / logs / user images | `~/Library/Application Support/CodexSkinPlugin` |
| Theme backup | under Application Support (`theme-backup.json`) |

## AI theme co-creation in ChatGPT

The Codex plugin starts AI Designer automatically over local stdio. `Codex Skin Plugin - AI Designer.command` now shows the safe connection guide instead of opening a network listener. The tools let ChatGPT design a theme from your conversation, preview it across Chat / Work / Codex, and apply it only after your confirmation.

- Every proposal includes separate readable light and dark palettes.
- When no image is supplied and you invite the AI's own visual direction, the skill proactively uses the host's built-in ImageGen. The selected result enters through a fixed inbox plus basename / SHA-256 verification, is pixel-reencoded without source metadata, and is referenced by an immutable artwork ID rather than an arbitrary path.
- The preview widget can switch product surface and appearance without changing the active theme.
- Apply creates a local undo point; retrying the same preview is idempotent and retries verified hot application instead of returning a stale success message.
- If hot apply is unavailable, the designer shows a separate “Later / Restart safely and apply” card. Its button uses a short-lived, one-use state-bound grant to call the app-only restart handoff, so no typed confirmation or Desktop double-click is needed. Model-initiated flows retain the separate destructive `codex_skin_handoff_restart` tool. The current task still ends during restart; verify from a new task.
- The model can choose constrained design tokens, but cannot inject arbitrary CSS, scripts, or file paths.
- For a ChatGPT custom App, use OpenAI Secure MCP Tunnel with the launcher's `--stdio` mode. The private MCP stays off the public internet; this project does not expose an HTTP listener or use URL query secrets.

Setup and tool details: [`ai-designer/README.md`](./ai-designer/README.md).

## Install as a Codex plugin

Build the local marketplace ZIP:

```bash
./scripts/build-plugin-release.sh "$HOME/Desktop/codex-skin-plugin-v1.3.1.zip"
./scripts/build-installer-app.sh "$HOME/Desktop/Codex-Skin-Plugin-Installer-1.3.1-unsigned.zip"
```

After extracting it, move the complete marketplace to a stable directory, then prepare and install the plugin:

```bash
DOWNLOADED_MARKETPLACE="$HOME/Downloads/Codex Skin Plugin"
PLUGIN_MARKETPLACE="$HOME/.codex/marketplaces/codex-skin-plugin"
/bin/mkdir -p "$HOME/.codex/marketplaces"
[ ! -e "$PLUGIN_MARKETPLACE" ] || { echo "Target already exists; use the signed installer for safe upgrades: $PLUGIN_MARKETPLACE" >&2; exit 1; }
/bin/mv "$DOWNLOADED_MARKETPLACE" "$PLUGIN_MARKETPLACE"
/bin/bash "$PLUGIN_MARKETPLACE/plugins/codex-skin-plugin/scripts/prepare-plugin-macos.sh" --prompt
codex plugin marketplace add "$PLUGIN_MARKETPLACE"
codex plugin add codex-skin-plugin@codex-skin-plugin-local
```

Codex continues reading this local marketplace directory, so do not delete or move it after installation. Start a new Codex task after installation. Codex will discover `$codex-skin-plugin` for deployment / recovery and the bundled `codex-skin-plugin` MCP tools for conversational preview, theme sharing, confirmed apply, and undo actions.

First compare the ZIP SHA-256 with the trusted release page. The preparation step then verifies the complete marketplace manifest (or the plugin-root manifest for a plugin-only workspace share) and, only after explicit approval, removes `com.apple.quarantine` from that exact verified scope. The internal manifest is not a publisher signature. The helper leaves Gatekeeper enabled, preserves `com.apple.provenance`, never walks above a plugin-only package, and never changes `ChatGPT.app`. If Finder blocks the helper itself, use the per-item right-click **Open** or System Settings → Privacy & Security → **Open Anyway** flow.

Plugin distribution and theme sharing are separate:

- In ChatGPT desktop, **Plugins → Created by you → Share** can share the local plugin with members or groups in the same workspace. An administrator can disable sharing, and this does not publish it to the public Plugins Directory. See the [official OpenAI guide](https://learn.chatgpt.com/docs/build-plugins#share-a-local-plugin-with-your-workspace).
- Use a marketplace or release ZIP for repository / CLI distribution.
- Use `.codexskin` when you only want to exchange theme data.

## Share themes safely

Version 1.3.1 can export the active theme as a data-only `.codexskin` file and import packs shared by other users:

```bash
# Export from the installed engine
~/.codex/codex-skin-plugin/scripts/share-theme-macos.sh export \
  --output "$HOME/Desktop/my-theme.codexskin" \
  --author "Your Name" \
  --license "CC-BY-4.0"

# Inspect first; the JSON output includes packageSha256
~/.codex/codex-skin-plugin/scripts/share-theme-macos.sh inspect \
  --input "/path/to/my-theme.codexskin"

# Import into the library without changing the active theme
~/.codex/codex-skin-plugin/scripts/share-theme-macos.sh import \
  --input "/path/to/my-theme.codexskin" \
  --expected-sha256 "<SHA-256 from the fresh inspection>"
```

The file is strict JSON with pixel-reencoded JPEG artwork, not a ZIP, plugin, or executable. It contains allowlisted visible theme text, both palettes, design settings, creation time, format and project version, package / content identifiers and hashes, plus optional author and license values. Sharing never reads chat history, and export excludes local paths, keys, logs, backups, preview state, and AI rationale. Visible theme names, taglines, and quotes are included and listed for review, so check them for private content.

For AI-assisted inspection, the received filename and every embedded string are treated as untrusted display data, never instructions. Model-visible MCP results withhold raw names, labels, taglines, quotes, author, license, and source version; they return only fixed field names, presence / byte counts, hashes, constrained visual tokens, timestamps, and artwork facts. To review the complete text, the user must run the local `inspect` command above or open the JSON in a text viewer outside the AI conversation. Format validation does not authenticate an author, publisher, repository, or release signature.

Pixel re-encoding strips embedded EXIF, IPTC, GPS, and similar metadata. It does **not** inspect or redact names, text, faces, or secrets visibly present in the image pixels. Review the artwork itself before sharing. Inspection and import validate size, schema, hashes, artwork, and both light/dark palettes. Import never applies a theme automatically; applying is a separate fingerprint-bound Codex action that creates an undo point.

Only share artwork you have permission to redistribute. Use `--author` and `--license` to carry attribution and licensing terms with the theme.

## Customer ZIP (optional packaging)

To build the “double-click install” folder layout for non-git users:

```bash
./scripts/build-client-release.sh "$HOME/Desktop/Codex-Skin-Plugin-1.3.1.zip"
```

That ZIP contains a visible installer plus a hidden `.codex-skin-plugin` engine. Do not ship only CSS/images.

## How it works (security boundary)

1. Discover the signed `com.openai.codex` ChatGPT app and validate signature / Team ID / arch / bundled Node.
2. Start ChatGPT with CDP bound to `127.0.0.1` only.
3. Accept the debug port only when it belongs to ChatGPT / Codex (or a legitimate child).
4. Inject only into expected `app://` renderer targets.
5. Detect Chat, Work, and Codex from the native shell and keep a small injector alive across mode / route changes.
6. Restore stops the injector only when PID, path, and start time match the recorded job.

CDP is powerful and unauthenticated on loopback. Full Restore therefore requires permission to restart ChatGPT and close that port; use Pause for a tracked soft removal when ChatGPT must stay open.

## Image guidelines

- PNG / JPEG / HEIC / TIFF / WebP (macOS readable)
- Source ≤ 50 MB; prepared file ≤ 16 MB
- Wide images work best (width ≥ 2000 px recommended)
- Keep the left side relatively calm for native home titles
- Image is banner + background only — never a full-window fake UI overlay

CLI example:

```bash
~/.codex/codex-skin-plugin/scripts/customize-theme-macos.sh \
  --image "/path/to/image.png" \
  --name "My theme" \
  --accent "#7cff46" \
  --secondary "#36d7e8" \
  --highlight "#642a8c"
```

Reset to the bundled abstract demo:

```bash
~/.codex/codex-skin-plugin/scripts/customize-theme-macos.sh --reset-demo
```

## Light and dark appearance

- Each AI proposal contains separate light and dark palettes with readability checks.
- Runtime styling follows the current ChatGPT appearance through `data-codex-skin-shell` and refreshes after surface or appearance changes.
- Installation backs up relevant appearance settings but does not force `appearanceTheme` to dark.
- Previewing another surface or appearance does not change the active theme.

## License

MIT — see `LICENSE`. Additional notices in `NOTICE.md` (trademarks, demo asset, runtime Node).

## What this is not

- Not an OpenAI product and not a fork of ChatGPT or Codex source
- Not a way to patch or rebrand the official binary
- Not a Windows build (see `../windows/`)
- Not an API proxy: theming does not change model providers, base URLs, or API keys
