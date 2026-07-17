# Codex Skin Plugin

<p align="center">
  <img src="docs/images/codex-skin-plugin-icon.png" alt="Codex Skin Plugin 图标" width="180">
</p>

<p align="center">
  <strong>通过对话，为 ChatGPT.app 的 Chat、Work 与 Codex 设计并应用浅色 / 深色主题。</strong>
</p>

<p align="center">
  <a href="./README.en.md">English</a> ·
  <a href="./macos/README.md">完整 macOS 文档</a> ·
  <a href="./macos/CHANGELOG.md">更新记录</a>
</p>

<p align="center">
  <img alt="Version 1.3.1" src="https://img.shields.io/badge/version-1.3.1-D84F6A?style=flat-square">
  <img alt="macOS only" src="https://img.shields.io/badge/platform-macOS%20only-111827?style=flat-square&logo=apple">
  <img alt="License MIT" src="https://img.shields.io/badge/license-MIT-10A37F?style=flat-square">
</p>

> [!IMPORTANT]
> **目前仅支持 macOS，不支持 Windows。** 请在官方合并版 `ChatGPT.app` 中使用；Apple Silicon 与 Intel Mac 均可安装。

## 下载

<p align="center">
  <a href="https://github.com/CiE-XinYuChen/codex-skin-plugin/releases/latest">
    <img alt="下载最新版 macOS 安装包" src="https://img.shields.io/badge/下载最新版-macOS%20DMG-0A84FF?style=for-the-badge&logo=apple">
  </a>
</p>

**当前版本：1.3.1**

- [直接下载 macOS DMG](https://github.com/CiE-XinYuChen/codex-skin-plugin/releases/download/v1.3.1/Codex-Skin-Plugin-1.3.1-macOS-signed-notarized.dmg)
- [下载 SHA-256 校验文件](https://github.com/CiE-XinYuChen/codex-skin-plugin/releases/download/v1.3.1/Codex-Skin-Plugin-1.3.1-macOS-signed-notarized.dmg.sha256)
- [查看全部版本与发布说明](https://github.com/CiE-XinYuChen/codex-skin-plugin/releases)

安装包已使用 Developer ID 签名、通过 Apple 公证并完成 Staple。项目不会修改官方 `ChatGPT.app`、`app.asar` 或应用签名，也不会关闭 Gatekeeper 或 SIP。

## 效果参考

<table>
  <tr>
    <td width="33%"><img src="docs/images/showcase/theme-kipfel-workshop.png" alt="柔光工坊主题效果"></td>
    <td width="33%"><img src="docs/images/showcase/theme-red-command.png" alt="红黑指挥主题效果"></td>
    <td width="33%"><img src="docs/images/showcase/theme-silver-orbit.png" alt="冷银轨道主题效果"></td>
  </tr>
  <tr>
    <td align="center">柔光工坊</td>
    <td align="center">红黑指挥</td>
    <td align="center">冷银轨道</td>
  </tr>
</table>

以上为用户提供的个性化效果参考，不随安装包分发，也不代表项目对图片中人物、角色或商标的授权与背书。请只使用你有权使用和分享的素材。

## 安装

1. 下载 DMG 和同名 `.sha256` 文件，并核对 SHA-256。
2. 打开 DMG，双击 **Codex Skin Plugin Installer.app**。
3. 点击“安装”。安装器会部署 Codex 插件与本地主题引擎。
4. 按安装器提示打开或重启 ChatGPT，然后新建一个 Codex 任务。

如果 macOS 首次阻止打开，请在 Finder 中右键安装器并选择“打开”，或使用系统设置中的“仍要打开”。不要关闭 Gatekeeper。

## 使用方法

安装后，直接在 Codex 中对话。例如：

```text
使用 Codex Skin Plugin 按你喜欢的风格设计一套浅色和深色主题。
如果我没有提供图片，请主动使用 ImageGen 创作背景。
先预览，不要立即应用。
```

使用流程：

1. AI 生成或选择背景，并设计浅色、深色色板。
2. 在预览卡片中切换 Light / Dark 与 Chat / Work / Codex。
3. 满意后点击“应用这套主题”。主题应用前会保留撤销点。
4. 如果当前窗口无法热更新，卡片会显示“安全重启并应用”；确认后由独立启动器完成重启。重启会结束当前任务，请在 ChatGPT 返回后新建任务验证。

也可以直接说：

```text
导出当前主题，准备分享给其他用户。
```

或：

```text
撤销上次应用的主题。
```

## 主要功能

- 支持 Chat、Work、Codex 三个界面。
- 每套主题同时包含浅色与深色方案，并跟随 ChatGPT 外观切换。
- 可主动调用 ChatGPT 内置 ImageGen 创作主题背景。
- 预览、应用、撤销和重启均使用可见确认卡片。
- 可导出与导入数据型 `.codexskin` 主题包。
- 只通过本机回环 CDP 注入样式，不修改官方应用文件。

## 分享主题

`.codexskin` 是主题数据包，不是可执行插件。它可以包含主题文字、浅色 / 深色色板、设计参数和重新编码的背景图片，但不包含聊天记录、密钥、日志或本机绝对路径。

分享前请检查图片中肉眼可见的姓名、文字、人脸或其他隐私内容，并确认你拥有素材的再分发权。接收主题时应先检查 SHA-256，再导入主题库；导入不会自动应用。

详细流程见 [macOS 使用文档](./macos/README.md)。开发、源码安装与打包说明也集中保留在该文档中。

## 兼容性与安全

| 项目 | 状态 |
| --- | --- |
| macOS 官方 `ChatGPT.app` | 支持 |
| Chat / Work / Codex | 支持 |
| Light / Dark | 支持 |
| Apple Silicon / Intel | 支持 |
| Windows | **不支持** |

ChatGPT 更新后界面结构可能变化。如果主题没有生效，请先运行安装器提供的 **Verify**；需要停止主题时使用 **Pause**，完整移除时使用 **Restore**。

## QQ 交流群

QQ群：**1064534190**

<p align="center">
  <img src="docs/images/qq-group-1064534190.jpg" alt="Codex Skin Plugin QQ 群 1064534190" width="320">
</p>

## Star History / Trending

<p align="center">
  <a href="https://github.com/CiE-XinYuChen/codex-skin-plugin/stargazers"><img alt="GitHub Stars" src="https://img.shields.io/github/stars/CiE-XinYuChen/codex-skin-plugin?style=for-the-badge&logo=github"></a>
  <a href="https://github.com/trending"><img alt="GitHub Trending" src="https://img.shields.io/badge/GitHub-Trending-F97316?style=for-the-badge&logo=github"></a>
</p>

[![Star History Chart](https://api.star-history.com/svg?repos=CiE-XinYuChen/codex-skin-plugin&type=Date)](https://star-history.com/#CiE-XinYuChen/codex-skin-plugin&Date)

## 许可

软件使用 [MIT License](./LICENSE)。本项目是社区项目，与 OpenAI 无官方关联；商标、示例素材与第三方权利说明见 [macos/NOTICE.md](./macos/NOTICE.md)。
