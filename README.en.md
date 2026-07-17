# Codex Skin Plugin

<p align="center">
  <strong>Conversational, shareable, reversible themes for the merged ChatGPT desktop app.</strong><br>
  Chat · Work · Codex · Light / Dark · macOS
</p>

<p align="center">
  <a href="./README.md">中文</a> ·
  <a href="./macos/README.md">macOS guide</a> ·
  <a href="./macos/CHANGELOG.md">Changelog</a>
</p>

<p align="center">
  <img alt="Version 1.3.0" src="https://img.shields.io/badge/version-1.3.0-D84F6A?style=flat-square">
  <img alt="macOS" src="https://img.shields.io/badge/macOS-ChatGPT.app-111827?style=flat-square&logo=apple">
  <img alt="License MIT" src="https://img.shields.io/badge/license-MIT-10A37F?style=flat-square">
</p>

> Unofficial and not affiliated with OpenAI. The project does not modify the official `.app`, `app.asar`, or code signature.

## Current release

**Codex Skin Plugin 1.3.0** is the current release. The independent version sequence started at 1.0.0 and does not continue the old Dream Skin repository's versions or runtime identifiers.

| Item | Current support |
| --- | --- |
| macOS app | The merged official `ChatGPT.app` |
| Surfaces | Chat, ChatGPT Work, and Codex |
| Appearance | Separate light and dark palettes; follows the app appearance automatically |
| Current structure baseline | `26.707.91948` (`com.openai.codex`) |
| Windows | Legacy implementation; not yet at macOS 1.3.0 feature parity |

Official app updates can change the DOM. Run Verify after updating ChatGPT. Structure detection is best-effort compatibility, not a guarantee for untested future builds.

## What it does

- **Themes three surfaces** — switches styling across Chat, Work, and Codex without placing a fake full-window screenshot over native controls.
- **Co-designs with AI** — when you provide no image and invite its own visual direction, ChatGPT proactively uses built-in ImageGen for the background, then proposes coordinated light and dark themes, previews them before approval, and keeps an undo point when applied.
- **Shares themes safely** — exports a data-only `.codexskin` file that recipients inspect and hash-bind before importing; applying is a separate action.
- **Installs as a Codex plugin** — bundles the deployment skill, AI Designer MCP server, sharing tools, and complete macOS engine.
- **Hands restart off automatically** — when hot apply is unavailable, Codex can open a manifest-verified one-shot external launcher after separate user approval, instead of asking for a Desktop `.command` double-click.
- **Restores cleanly** — removes the injected theme without changing model providers, API keys, or base URLs.

## Double-click install for Codex (recommended)

1. Download `Codex-Skin-Plugin-1.3.0-macOS-signed-notarized.dmg` and its `.sha256` from [GitHub Releases](https://github.com/CiE-XinYuChen/codex-skin-plugin/releases).
2. Verify SHA-256, open the DMG, and double-click **Codex Skin Plugin Installer.app**.
3. The installer registers the marketplace, installs the plugin and complete theme engine, then starts or restarts ChatGPT from the independent installer before opening Codex. Start a new task and say:

```text
Use codex-skin-plugin to design coordinated light and dark themes in your preferred style. If I provide no image, proactively create the background with ImageGen. Preview everything before applying.
```

If a saved theme cannot hot-apply, Codex asks separately for permission to close and reopen ChatGPT, then hands off to the independent launcher automatically. Restart ends the current task; open a new task to verify after the app returns.

The installer is universal for Apple Silicon and Intel. The release DMG is Developer ID signed, Apple-notarized, and stapled. It does not modify `ChatGPT.app`, `app.asar`, or Gatekeeper. Managed devices may still require an administrator to allow local marketplaces, plugins, and MCP.

## Install the macOS engine from source

Requirements: macOS, the official ChatGPT desktop app launched at least once, and its signed bundled Node.js 20 or newer. A global Node.js installation is not required.

```bash
git clone https://github.com/CiE-XinYuChen/codex-skin-plugin.git
cd codex-skin-plugin/macos
CHATGPT_NODE_DIR="/Applications/ChatGPT.app/Contents/Resources/cua_node/bin"
(cd ai-designer && PATH="$CHATGPT_NODE_DIR:/usr/bin:/bin" "$CHATGPT_NODE_DIR/npm" ci --ignore-scripts --no-audit --no-fund)
./tests/run-tests.sh
./scripts/install-codex-skin-plugin-macos.sh --no-launch
```

That `npm ci` step is only for source builds and tests, and it follows the committed lockfile. Published full ZIPs, customer packages, and Codex plugin packages contain the verified offline AI Designer bundle; running them needs neither `node_modules` nor a dependency download.

The installer creates Desktop launchers for start, customize, AI Designer, Verify, and Restore. Enabling CDP for the first time requires a ChatGPT restart, and the launcher asks before doing so.

You can also double-click `Install Codex Skin Plugin.command` inside `macos/`. See [macos/README.md](./macos/README.md) for the complete guide.

### Customer ZIP

From a fresh source checkout, complete the one-time locked dependency bootstrap above before building.

```bash
cd macos
./scripts/build-client-release.sh "$HOME/Desktop/Codex-Skin-Plugin-1.3.0.zip"
```

The build also creates a `.sha256` sidecar. Distribute the ZIP together with a SHA-256 from a trusted channel and any intended theme artwork. Do not distribute only the CSS or part of the hidden engine.

## Manual Codex plugin install and build

Build a local marketplace package from `macos/`:

```bash
./scripts/build-plugin-release.sh "$HOME/Desktop/codex-skin-plugin-v1.3.0.zip"
./scripts/build-installer-app.sh "$HOME/Desktop/Codex-Skin-Plugin-Installer-1.3.0-unsigned.zip"
```

After extracting it, move the complete marketplace to a stable directory before installing:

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

Codex continues reading this local marketplace directory, so do not delete or move it after installation. Start a new Codex task so the `$codex-skin-plugin` skill and `codex-skin-plugin` MCP tools load together. Refer to the current [OpenAI plugin documentation](https://learn.chatgpt.com/docs/build-plugins) for the CLI, bundle format, and `codex://plugins/install/...` deep link.

### Plugin sharing and theme sharing are different

- **Share the plugin** — in the ChatGPT desktop app, open **Plugins → Created by you → Share** to share a local plugin with members or groups in the same ChatGPT workspace. An admin can disable sharing, and workspace sharing does not publish the plugin to the public Plugins Directory. See the [official OpenAI guide](https://learn.chatgpt.com/docs/build-plugins#share-a-local-plugin-with-your-workspace).
- **Distribute the plugin** — use a marketplace or release ZIP for repository and CLI distribution.
- **Share a theme** — send a `.codexskin` data file; recipients do not receive your chat history or local configuration.

## AI theme co-design

There are two connection paths:

1. **Codex plugin mode** — the plugin starts the MCP server over stdio, with no public URL or tunnel.
2. **ChatGPT custom App mode** — follow the [AI Designer guide](./macos/ai-designer/README.md) and use OpenAI Secure MCP Tunnel so the official `tunnel-client` starts the local stdio MCP directly. The project opens no local HTTP endpoint and places no static secret in a URL.

If no artwork is supplied and the request invites an original direction, the skill uses the host's built-in ImageGen and registers only the selected result through a fixed local inbox, safe basename, and SHA-256. The model can submit constrained theme fields, light/dark palettes, design tokens, and the resulting immutable artwork ID. It cannot submit arbitrary CSS, JavaScript, shell commands, or file paths for execution.

## Share `.codexskin` themes

```bash
# 1. Export the active theme
~/.codex/codex-skin-plugin/scripts/share-theme-macos.sh export \
  --output "$HOME/Desktop/my-theme.codexskin" \
  --author "Your Name" \
  --license "CC-BY-4.0"

# 2. Inspect a received file and copy packageSha256
~/.codex/codex-skin-plugin/scripts/share-theme-macos.sh inspect \
  --input "/path/to/my-theme.codexskin"

# 3. Bind import to that fresh SHA-256; this does not apply the theme
~/.codex/codex-skin-plugin/scripts/share-theme-macos.sh import \
  --input "/path/to/my-theme.codexskin" \
  --expected-sha256 "<fresh packageSha256>"
```

A pack contains allowlisted visible theme text, both palettes, design settings, pixel-reencoded JPEG artwork, creation time, format and project version, package/content identifiers and hashes, plus optional author and license values. It excludes chat history, AI rationale, absolute local paths, access keys, logs, and backups.

Pixel re-encoding strips embedded EXIF, IPTC, GPS, and similar metadata. It **does not inspect or redact names, text, faces, or secrets visibly present in the image pixels**. Review both the export result and the artwork itself, and share only material you have permission to redistribute.

## Dark mode

- Every AI proposal must include readable light and dark palettes.
- Runtime styling follows ChatGPT through `data-codex-skin-shell` and recalculates theme variables when the app appearance changes.
- Installation backs up relevant appearance keys but does not force `appearanceTheme` to dark.
- Preview can switch Chat / Work / Codex and Light / Dark without changing the active theme.

## Quarantine and security boundary

For an internet download, compare the ZIP SHA-256 with a trusted release page or a `.sha256` delivered through a trusted channel first. The internal `RELEASE_MANIFEST.sha256` checks package consistency; it is **not a publisher signature and cannot establish provenance by itself**.

After the source is trusted, the preparation helper verifies the internal manifest and removes `com.apple.quarantine` from that downloaded directory only after explicit approval:

```bash
./scripts/prepare-downloaded-package-macos.sh --check
./scripts/prepare-downloaded-package-macos.sh --confirm-remove-project-quarantine
```

- Gatekeeper and SIP stay enabled; the project never recommends global `spctl --master-disable`.
- `com.apple.provenance` and unrelated extended attributes are preserved, and paths outside the package are not touched.
- CDP is accepted only on a verified loopback listener. The debugging port itself is unauthenticated, so avoid untrusted local software while the themed session is active.
- Injection is limited to expected `app://` renderers; the official app, signature, and `app.asar` remain unchanged.
- Full Restore asks for restart approval, stops the injector, and restarts ChatGPT to close the unauthenticated loopback CDP. Use Pause for a tracked soft removal when ChatGPT must stay open.

## Main paths

| Purpose | Path |
| --- | --- |
| Installed engine | `~/.codex/codex-skin-plugin` |
| State, themes, and logs | `~/Library/Application Support/CodexSkinPlugin` |
| Plugin manifest | `macos/plugin/plugins/codex-skin-plugin/.codex-plugin/plugin.json` |
| Platform matrix | [docs/platforms.md](./docs/platforms.md) |

## Star History / Trending

<p align="center">
  <a href="https://github.com/CiE-XinYuChen/codex-skin-plugin/stargazers"><img alt="GitHub Stars" src="https://img.shields.io/github/stars/CiE-XinYuChen/codex-skin-plugin?style=for-the-badge&logo=github"></a>
  <a href="https://github.com/trending"><img alt="GitHub Trending" src="https://img.shields.io/badge/GitHub-Trending-F97316?style=for-the-badge&logo=github"></a>
</p>

[![Star History Chart](https://api.star-history.com/svg?repos=CiE-XinYuChen/codex-skin-plugin&type=Date)](https://star-history.com/#CiE-XinYuChen/codex-skin-plugin&Date)

## License

The software is released under MIT; see [LICENSE](./LICENSE). Trademark, demo-asset, and third-party-rights notices are in [macos/NOTICE.md](./macos/NOTICE.md). This project grants no rights to OpenAI, ChatGPT, or Codex trademarks and cannot grant redistribution rights for your theme artwork.
