# Codex Skin Plugin

<p align="center">
  <strong>让合并后的 ChatGPT 桌面端拥有可对话、可分享、可恢复的主题。</strong><br>
  Chat · Work · Codex · Light / Dark · macOS
</p>

<p align="center">
  <a href="./README.en.md">English</a> ·
  <a href="./macos/README.md">macOS 文档</a> ·
  <a href="./macos/CHANGELOG.md">Changelog</a>
</p>

<p align="center">
  <img alt="Version 1.3.0" src="https://img.shields.io/badge/version-1.3.0-D84F6A?style=flat-square">
  <img alt="macOS" src="https://img.shields.io/badge/macOS-ChatGPT.app-111827?style=flat-square&logo=apple">
  <img alt="License MIT" src="https://img.shields.io/badge/license-MIT-10A37F?style=flat-square">
</p>

> 非 OpenAI 官方产品。项目不会修改官方 `.app`、`app.asar` 或代码签名。

## 当前版本

**Codex Skin Plugin 1.3.0** 是当前版本；本项目从 1.0.0 建立独立版本序列，不沿用旧 Dream Skin 仓库的版本号或运行标识。

| 项目 | 当前支持 |
| --- | --- |
| macOS 应用 | 合并后的官方 `ChatGPT.app` |
| 界面 | Chat、ChatGPT Work、Codex |
| 外观 | 独立浅色 / 深色配色，跟随应用外观自动切换 |
| 当前结构适配基线 | `26.707.91948`（`com.openai.codex`） |
| Windows | 保留旧实现，尚未与 macOS 1.3.0 功能对齐 |

官方应用升级后 DOM 可能变化。更新 ChatGPT 后请先运行 Verify；结构探测属于尽力兼容，不代表未经测试的新版本一定可用。

## 能做什么

- **三界面主题化**：在 Chat、Work 与 Codex 之间切换时自动更新主题层，不用整窗截图覆盖原生界面。
- **和 AI 共创**：没有提供图片、并让 AI 自由发挥时，ChatGPT 会主动用内置 ImageGen 创作背景，再设计浅色和深色主题；先预览，明确确认后再应用，并保留撤销点。
- **分享主题**：导出数据型 `.codexskin` 文件；接收者先检查 SHA-256 和内容，再导入主题库，应用是另一项独立确认。
- **Codex 插件**：把部署 Skill、AI Designer MCP、主题分享工具和完整 macOS 引擎装在同一个插件里。
- **自动重启交接**：热应用不可用时，用户在对话中单独授权后，Codex 自动打开清单校验过的一次性独立启动器，不再要求用户双击桌面 `.command`。
- **可恢复**：停止注入并恢复官方外观，不改模型供应商、API Key 或 Base URL。

## 双击安装 Codex 插件（推荐）

1. 从 [GitHub Releases](https://github.com/CiE-XinYuChen/codex-skin-plugin/releases) 下载 `Codex-Skin-Plugin-1.3.0-macOS-signed-notarized.dmg` 和同名 `.sha256`。
2. 核对 SHA-256 后打开 DMG，双击 **Codex Skin Plugin Installer.app**，选择“安装”。
3. 安装器会注册 marketplace、安装插件与完整主题引擎；最后点击“应用主题并打开 Codex”，由独立安装器安全启动或重启 ChatGPT。新建任务后即可对话调用：

```text
使用 codex-skin-plugin 按你喜欢的风格设计一套浅色和深色主题；如果我没有提供图片，请主动使用 ImageGen 创作背景。先预览，不要立即应用。
```

主题已保存但热应用不可用时，Codex 会先单独询问是否允许关闭并重新打开 ChatGPT；确认后插件自动交给独立启动器。重启会结束当前任务，应用恢复后请开启新任务验证。

安装器为 Apple Silicon / Intel 通用应用，发布包使用 Developer ID 签名、Apple 公证并 Staple；它不会修改 `ChatGPT.app`、`app.asar` 或关闭 Gatekeeper。受企业策略管理的设备仍需管理员允许本地 marketplace、插件与 MCP。

## 从源码安装 macOS 主题引擎

要求：macOS、官方 ChatGPT 桌面应用至少启动过一次，以及应用内自带的已签名 Node.js 20 或更新版本。无需全局安装 Node.js。

```bash
git clone https://github.com/CiE-XinYuChen/codex-skin-plugin.git
cd codex-skin-plugin/macos
CHATGPT_NODE_DIR="/Applications/ChatGPT.app/Contents/Resources/cua_node/bin"
(cd ai-designer && PATH="$CHATGPT_NODE_DIR:/usr/bin:/bin" "$CHATGPT_NODE_DIR/npm" ci --ignore-scripts --no-audit --no-fund)
./tests/run-tests.sh
./scripts/install-codex-skin-plugin-macos.sh --no-launch
```

上面的 `npm ci` 只用于从源码构建和测试，并严格使用锁文件。正式发布的完整 ZIP、客户包和 Codex 插件包已内置离线 AI Designer bundle，运行时不需要 `node_modules` 或联网下载。

安装后桌面会出现启动、定制、AI Designer、Verify 和 Restore 入口。第一次启用 CDP 需要重启 ChatGPT；启动器会先征求确认。

也可以在 `macos/` 中双击 `Install Codex Skin Plugin.command`。完整说明见 [macos/README.md](./macos/README.md)。

### 给非 Git 用户的 ZIP

从全新源码目录构建前，先完成上方一次性的锁定依赖准备。

```bash
cd macos
./scripts/build-client-release.sh "$HOME/Desktop/Codex-Skin-Plugin-1.3.0.zip"
```

构建同时生成 `.sha256`。分发时请把 ZIP、可信渠道发布的 SHA-256 和需要的主题图片一起发送；不要只发送 CSS 或隐藏引擎的一部分。

## 手动安装 / 构建 Codex 插件

在 `macos/` 下构建本地 marketplace 包：

```bash
./scripts/build-plugin-release.sh "$HOME/Desktop/codex-skin-plugin-v1.3.0.zip"
./scripts/build-installer-app.sh "$HOME/Desktop/Codex-Skin-Plugin-Installer-1.3.0-unsigned.zip"
```

解压后先把完整 marketplace 移到稳定目录，再执行安装：

```bash
DOWNLOADED_MARKETPLACE="$HOME/Downloads/Codex Skin Plugin"
PLUGIN_MARKETPLACE="$HOME/.codex/marketplaces/codex-skin-plugin"
/bin/mkdir -p "$HOME/.codex/marketplaces"
[ ! -e "$PLUGIN_MARKETPLACE" ] || { echo "目标目录已存在，请先使用签名安装器安全升级：$PLUGIN_MARKETPLACE" >&2; exit 1; }
/bin/mv "$DOWNLOADED_MARKETPLACE" "$PLUGIN_MARKETPLACE"
/bin/bash "$PLUGIN_MARKETPLACE/plugins/codex-skin-plugin/scripts/prepare-plugin-macos.sh" --prompt
codex plugin marketplace add "$PLUGIN_MARKETPLACE"
codex plugin add codex-skin-plugin@codex-skin-plugin-local
```

这个目录是 Codex 持续读取的本地 marketplace，安装后不要删除或移动。新建一个 Codex 任务后，`$codex-skin-plugin` Skill 与 `codex-skin-plugin` MCP 工具会一起加载。当前 CLI 命令、插件结构与 `codex://plugins/install/...` 深链以 [OpenAI 的插件文档](https://learn.chatgpt.com/docs/build-plugins) 为准。

### 分享插件与分享主题不是一回事

- **分享插件**：在 ChatGPT 桌面应用中打开 **Plugins → Created by you → Share**，可把本地插件分享给同一 ChatGPT workspace 的成员或群组。管理员可以禁用该功能；workspace 分享不会把插件公开发布到 Plugins Directory。详见 [OpenAI 官方说明](https://learn.chatgpt.com/docs/build-plugins#share-a-local-plugin-with-your-workspace)。
- **分发插件**：面向仓库或 CLI 用户时使用 marketplace / 发布 ZIP。
- **分享主题**：发送 `.codexskin` 数据文件；接收者无需获得你的聊天记录或本机配置。

## AI 主题共创

有两种连接方式：

1. **Codex 插件模式**：插件通过 stdio 启动 MCP，不需要公网 URL 或隧道。
2. **ChatGPT 自定义 App 模式**：按 [AI Designer 文档](./macos/ai-designer/README.md) 使用 OpenAI Secure MCP Tunnel，让官方 `tunnel-client` 直接启动本机 stdio MCP。项目不会开放本机 HTTP 端口，也不会把静态密钥放进 URL。

模型只能提交受约束的主题字段、浅色 / 深色色板和设计 token，不能提交任意 CSS、JavaScript、Shell 命令或文件路径供执行。

## 分享 `.codexskin` 主题

```bash
# 1. 导出当前主题
~/.codex/codex-skin-plugin/scripts/share-theme-macos.sh export \
  --output "$HOME/Desktop/my-theme.codexskin" \
  --author "Your Name" \
  --license "CC-BY-4.0"

# 2. 收到文件后只读检查，并记下 packageSha256
~/.codex/codex-skin-plugin/scripts/share-theme-macos.sh inspect \
  --input "/path/to/my-theme.codexskin"

# 3. 绑定刚才的 SHA-256 导入主题库；不会自动应用
~/.codex/codex-skin-plugin/scripts/share-theme-macos.sh import \
  --input "/path/to/my-theme.codexskin" \
  --expected-sha256 "<fresh packageSha256>"
```

分享包包含：允许导出的主题文字、浅色 / 深色色板、设计参数、重新编码的 JPEG 素材、创建时间、格式与项目版本、包 ID / 内容哈希，以及可选作者和许可。它不包含聊天记录、AI rationale、本机绝对路径、访问密钥、日志或备份。

重新编码会剥离 EXIF / IPTC / GPS 等嵌入元数据，**不会识别或遮挡图片像素中肉眼可见的姓名、文字、人脸或秘密**。发送前请同时检查导出结果和图片本身，并只分享你有权再分发的素材。

## 深色模式

- 每套 AI 方案都必须同时提供通过可读性校验的 light / dark 色板。
- 运行时通过 `data-codex-skin-shell` 跟随 ChatGPT 当前外观，界面切换后自动重算主题变量。
- 安装器只备份相关外观键，不强制把 `appearanceTheme` 改成深色。
- 预览可切换 Chat / Work / Codex 与 Light / Dark，不会因此修改当前主题。

## macOS 隔离标记与安全边界

从互联网下载时，先把 ZIP 的 SHA-256 与可信发布页或随可信渠道提供的 `.sha256` 比对。包内 `RELEASE_MANIFEST.sha256` 只证明文件集合内部一致，**不是发布者签名，也不能单独证明来源可信**。

确认来源后，准备脚本会校验内部清单；只有在用户明确同意时，才对该下载目录移除 `com.apple.quarantine`：

```bash
./scripts/prepare-downloaded-package-macos.sh --check
./scripts/prepare-downloaded-package-macos.sh --confirm-remove-project-quarantine
```

- 不关闭 Gatekeeper 或 SIP，不使用全局 `spctl --master-disable`。
- 保留 `com.apple.provenance` 和无关扩展属性，不处理项目目录之外的文件。
- CDP 只接受经验证的回环监听器；回环调试端口本身没有认证，主题运行时不要运行不可信本机程序。
- 注入目标限于预期的 `app://` renderer；官方应用、签名和 `app.asar` 保持不变。
- 完整 Restore 会先征得重启授权，再停止注入并通过重启 ChatGPT 关闭未认证的回环 CDP；若暂时不能重启，请使用 Pause 做有状态的软移除。

## 主要路径

| 用途 | 路径 |
| --- | --- |
| 已安装引擎 | `~/.codex/codex-skin-plugin` |
| 状态、主题、日志 | `~/Library/Application Support/CodexSkinPlugin` |
| 插件 manifest | `macos/plugin/plugins/codex-skin-plugin/.codex-plugin/plugin.json` |
| 平台能力对照 | [docs/platforms.md](./docs/platforms.md) |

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

软件以 MIT 许可发布，见 [LICENSE](./LICENSE)；商标、示例素材与第三方权利说明见 [macos/NOTICE.md](./macos/NOTICE.md)。本项目不授予 OpenAI / ChatGPT / Codex 商标权，也不替你取得主题图片的再分发权。
