# Codex Skin Plugin 宣传文案

以下内容只介绍项目本身，不包含赞助、广告、联盟链接或 API 中转推荐。

## 一句话

**Codex Skin Plugin 1.0.0**：让合并后的 ChatGPT 桌面应用拥有真正可交互、可对话共创、可分享、可恢复的浅色与深色主题。

## 短文案

- Chat、Work、Codex，一套视觉语言
- 和 AI 聊几句，让 ChatGPT 自己设计 light / dark 主题
- 先预览，再确认；随时撤销和 Restore
- 主题可导出为数据型 `.codexskin`，不分享聊天记录
- 不改官方 `.app`、`app.asar` 或代码签名

## 项目介绍

**Codex Skin Plugin** 是为合并后的 ChatGPT 桌面应用设计的外部主题工具。

它保留原生侧栏、卡片、项目选择、对话与输入框的完整交互，只通过本机回环 CDP 增加主题样式和装饰层。Chat、ChatGPT Work 与 Codex 使用一致的视觉语言，并分别适配浅色和深色外观。

你可以从一张图片开始，也可以在 ChatGPT / Codex 对话中描述心情和用途，让 AI 选择配色、排版和氛围。每个方案先在 Widget 中比较 Chat / Work / Codex 和 Light / Dark，只有明确确认后才会应用，并保留撤销点。

主题可以导出为 `.codexskin` 数据包。接收者先检查 SHA-256 和包内容，再导入主题库；导入不会自动应用。项目不会把聊天记录、本机路径、访问密钥、日志、备份或 AI rationale 放进分享包。

## 安全说明

- 只连接经过身份验证的 `127.0.0.1` CDP
- 不修改官方应用、签名、`app.asar` 或 API 配置
- 不关闭 Gatekeeper / SIP
- 下载包先核对可信 SHA-256，再校验 exact manifest
- quarantine 只在用户确认后从已验证包根局部移除
- 图片元数据会被重编码清理，但像素中可见的人脸、文字或秘密仍需人工检查

## 发布说明模板

> Codex Skin Plugin 1.0.0 已发布。支持 Chat / Work / Codex、Light / Dark、AI 对话共创、`.codexskin` 主题分享和 Codex 插件部署。当前结构基线为 ChatGPT macOS 26.707.91948；官方应用升级后请先运行 Verify。

## 边界

- 不承诺未经实机测试的未来 ChatGPT 版本兼容。
- Windows 目录仍是 legacy 实现，暂未与 macOS 1.0.0 对齐。
- 本项目是独立第三方项目，不代表 OpenAI，也不授予任何商标或第三方图片权利。
