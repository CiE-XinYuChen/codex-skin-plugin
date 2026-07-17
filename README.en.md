# Codex Skin Plugin

<p align="center">
  <img src="docs/images/codex-skin-plugin-icon.png" alt="Codex Skin Plugin icon" width="180">
</p>

<p align="center">
  <strong>Design and apply coordinated light and dark themes to Chat, Work, and Codex through conversation.</strong>
</p>

<p align="center">
  <a href="./README.md">中文</a> ·
  <a href="./macos/README.md">Full macOS guide</a> ·
  <a href="./macos/CHANGELOG.md">Changelog</a>
</p>

<p align="center">
  <img alt="Version 1.3.1" src="https://img.shields.io/badge/version-1.3.1-D84F6A?style=flat-square">
  <img alt="macOS only" src="https://img.shields.io/badge/platform-macOS%20only-111827?style=flat-square&logo=apple">
  <img alt="License MIT" src="https://img.shields.io/badge/license-MIT-10A37F?style=flat-square">
</p>

> [!IMPORTANT]
> **macOS is currently the only supported platform. Windows is not supported.** Use the plugin with the official merged `ChatGPT.app`. Both Apple Silicon and Intel Macs are supported.

## Download

<p align="center">
  <a href="https://github.com/CiE-XinYuChen/codex-skin-plugin/releases/latest">
    <img alt="Download the latest macOS installer" src="https://img.shields.io/badge/Download%20latest-macOS%20DMG-0A84FF?style=for-the-badge&logo=apple">
  </a>
</p>

**Current version: 1.3.1**

- [Download the macOS DMG](https://github.com/CiE-XinYuChen/codex-skin-plugin/releases/download/v1.3.1/Codex-Skin-Plugin-1.3.1-macOS-signed-notarized.dmg)
- [Download the SHA-256 file](https://github.com/CiE-XinYuChen/codex-skin-plugin/releases/download/v1.3.1/Codex-Skin-Plugin-1.3.1-macOS-signed-notarized.dmg.sha256)
- [View all releases and release notes](https://github.com/CiE-XinYuChen/codex-skin-plugin/releases)

The installer is Developer ID signed, Apple-notarized, and stapled. It does not modify `ChatGPT.app`, `app.asar`, or the app signature, and it never disables Gatekeeper or SIP.

## Theme showcase

<table>
  <tr>
    <td width="33%"><img src="docs/images/showcase/theme-kipfel-workshop.png" alt="Soft workshop theme"></td>
    <td width="33%"><img src="docs/images/showcase/theme-red-command.png" alt="Red command theme"></td>
    <td width="33%"><img src="docs/images/showcase/theme-silver-orbit.png" alt="Silver orbit theme"></td>
  </tr>
  <tr>
    <td align="center">Soft Workshop</td>
    <td align="center">Red Command</td>
    <td align="center">Silver Orbit</td>
  </tr>
</table>

These user-provided screenshots are customization examples only. They are not bundled with the installer and do not grant or imply rights to any depicted person, character, or trademark. Use and share only artwork you have permission to use.

## Install

1. Download the DMG and matching `.sha256` file, then verify the SHA-256.
2. Open the DMG and double-click **Codex Skin Plugin Installer.app**.
3. Click Install. The installer deploys both the Codex plugin and the local theme engine.
4. Let the installer open or restart ChatGPT, then start a new Codex task.

If macOS blocks the first launch, right-click the installer in Finder and choose **Open**, or use **Open Anyway** in System Settings. Do not disable Gatekeeper.

## Use

After installation, talk to Codex directly. For example:

```text
Use Codex Skin Plugin to design coordinated light and dark themes in your preferred style.
If I provide no image, proactively create the background with ImageGen.
Preview everything before applying.
```

The normal flow is:

1. AI generates or selects artwork and designs light and dark palettes.
2. Review Light / Dark across Chat / Work / Codex in the preview card.
3. Click **Apply this theme** when satisfied. An undo point is kept before applying.
4. If the active window cannot hot-reload, choose **Restart safely and apply** in the card. Restart ends the current task; start a new task after ChatGPT returns to verify the theme.

You can also say:

```text
Export the active theme so I can share it with another user.
```

or:

```text
Undo the last applied theme.
```

## Highlights

- Themes Chat, Work, and Codex.
- Includes coordinated light and dark palettes that follow ChatGPT appearance.
- Can proactively use built-in ImageGen for original background artwork.
- Uses visible cards for preview, apply, undo, and restart confirmation.
- Exports and imports data-only `.codexskin` theme packs.
- Injects styling only through verified loopback CDP; official app files remain untouched.

## Share themes

A `.codexskin` file is theme data, not an executable plugin. It can contain visible theme text, light and dark palettes, design settings, and pixel-reencoded artwork. It excludes chat history, secrets, logs, and absolute local paths.

Before sharing, inspect the artwork for visible names, text, faces, or private information and make sure you have redistribution rights. Recipients should verify SHA-256 before importing. Importing a theme does not apply it automatically.

See the [macOS guide](./macos/README.md) for theme-sharing, source installation, development, and packaging details.

## Compatibility and safety

| Item | Status |
| --- | --- |
| Official macOS `ChatGPT.app` | Supported |
| Chat / Work / Codex | Supported |
| Light / Dark | Supported |
| Apple Silicon / Intel | Supported |
| Windows | **Not supported** |

ChatGPT updates can change its interface structure. If a theme stops working, run **Verify** from the installed tools. Use **Pause** to stop theming temporarily and **Restore** for complete removal.

## Star History / Trending

<p align="center">
  <a href="https://github.com/CiE-XinYuChen/codex-skin-plugin/stargazers"><img alt="GitHub Stars" src="https://img.shields.io/github/stars/CiE-XinYuChen/codex-skin-plugin?style=for-the-badge&logo=github"></a>
  <a href="https://github.com/trending"><img alt="GitHub Trending" src="https://img.shields.io/badge/GitHub-Trending-F97316?style=for-the-badge&logo=github"></a>
</p>

[![Star History Chart](https://api.star-history.com/svg?repos=CiE-XinYuChen/codex-skin-plugin&type=Date)](https://star-history.com/#CiE-XinYuChen/codex-skin-plugin&Date)

## License

Released under the [MIT License](./LICENSE). This is a community project and is not affiliated with OpenAI. See [macos/NOTICE.md](./macos/NOTICE.md) for trademark, demo-asset, and third-party notices.
