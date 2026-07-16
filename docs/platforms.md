# 平台与路径对照

## macOS 1.0.0

```text
Codex Skin Plugin
    │  校验官方签名与运行时
    │  启动官方 ChatGPT + 127.0.0.1 回环 CDP
    ▼
官方 ChatGPT Desktop（Chat / Work / Codex）
```

| 项目 | 路径 / 状态 |
| --- | --- |
| 当前应用基线 | `/Applications/ChatGPT.app` `26.707.91948`（`com.openai.codex`） |
| 安装引擎 | `~/.codex/codex-skin-plugin` |
| 状态、主题、日志 | `~/Library/Application Support/CodexSkinPlugin` |
| Codex 插件 manifest | `macos/plugin/plugins/codex-skin-plugin/.codex-plugin/plugin.json` |
| Marketplace 建议路径 | `~/.codex/marketplaces/codex-skin-plugin-1.0.0` |
| 注入方式 | 经身份验证的回环 CDP；不改 `app.asar` / 签名 |

## Windows legacy

Windows 目录保留前身实现，尚未采用 1.0.0 的新状态路径、插件、AI Designer 与主题分享模型。

| 项目 | 旧路径 / 状态 |
| --- | --- |
| 应用 | 独立 Codex Desktop |
| 状态 / 日志 | `%LOCALAPPDATA%\CodexDreamSkin` |
| 启动 / 恢复 | `windows/scripts/*.ps1` |

## 能力矩阵

| 能力 | macOS 1.0.0 | Windows legacy |
| --- | ---: | ---: |
| Chat、Work、Codex 三界面 | ✅ | ❌ |
| 独立浅色 / 深色色板 | ✅ | ❌ |
| ChatGPT 对话式 AI 主题共创 | ✅ | ❌ |
| 预览后确认、撤销 | ✅ | ❌ |
| `.codexskin` 导出 / 检查 / 导入 / 应用 | ✅ | ❌ |
| Codex Plugin / stdio MCP | ✅ | ❌ |
| exact manifest 后局部处理 quarantine | ✅ | ❌ |
| 外部注入且不修改官方应用 | ✅ | ✅ |

## 永不收集或分享

- 聊天记录与隐私对话
- API Key、访问令牌、`auth.json`
- 中转站密钥、服务器私钥
- 本机绝对路径、日志、备份和 AI rationale

主题图片像素中的可见内容不在自动清理范围内，发送前必须人工检查。
