# Codex Skin Plugin 1.0.0 发布验收

日期：2026-07-16

## 结论

1.0.0 的源码、离线 AI Designer、主题分享、Codex 插件、三类 ZIP 与 macOS 安全边界已通过自动化和隔离安装验收，可作为首个独立版本发布。

当前适配基线为官方 `ChatGPT.app` 26.707.91948（`com.openai.codex`），内置 Node.js v24.14.0。应用与 Node 的 Developer ID 签名均通过 `codesign --verify --deep --strict` / `codesign --verify --strict`，签名团队为 `2DC432GLL2`（OpenAI OpCo, LLC）。

## 已完成

- 仓库模式全量测试通过：Chat / Work / Codex 结构契约、浅色 / 深色 token、主题包往返与隐私边界、协议输入、热应用事务、一次性用户确认、恢复保护、PID / 端口 / 锁安全及 10 个 MCP 工具。
- AI Designer TypeScript 检查、直接 stdio、离线 bundle stdio 与 widget 资源发现通过。
- 生产依赖执行在线 `npm audit --omit=dev`：0 个漏洞。
- 完整 macOS ZIP、客户 ZIP、Codex marketplace ZIP 均在真实解压目录重新执行精确清单校验和 package-mode 测试。
- Codex marketplace ZIP 通过仓库 validator 与官方 plugin-creator validator。
- 在全新临时 `CODEX_HOME` 中完成 `marketplace add`、`plugin add`、缓存发现和已安装 MCP JSON-RPC 握手。
- 已安装 MCP 在发现 `com.apple.quarantine` 时于引擎启动前返回 2；明确确认并仅清除已验证插件范围后可再次完成 stdio 握手。
- AI Designer widget 已做静态视觉 QA：Chat / Work / Codex、Light / Dark 切换与深色宿主外观均可读，控件保持可交互。
- README 中英文重写完成；QQ 群信息只出现在中文页，旧赞助与中转广告资源已移除。

## 发布候选文件

| 文件 | SHA-256 |
| --- | --- |
| `codex-skin-plugin-macos-v1.0.0.zip` | `24cb977b0a8a417e4e876d7b5773d2b6b049c00ea2076fe836be36b0565ac27b` |
| `Codex-Skin-Plugin-1.0.0.zip` | `0aea85f7d43f892f9f1dc2b128750cd1ab3fdcabf5100fe4ffa06f03e52652b6` |
| `codex-skin-plugin-v1.0.0.zip` | `21cfb11ce90c07eeb8755a794b00c240461fa2c28db3c1df6edd94832cda1dab` |

外部 SHA-256 用于可信渠道比对；包内 `RELEASE_MANIFEST.sha256` 只校验包内完整性，不是发布者签名。

## 尚未在本任务中执行的实机矩阵

没有在当前任务中重启正在承载本次工作的 `ChatGPT.app`，因此没有执行真实应用内的 Light / Dark × Chat / Work / Codex 六格截图矩阵。该限制不影响上述静态、协议、包与隔离安装结果，但这些结果不能替代真实 DOM 的逐格验收。

发布后首次人工验收建议：在 `macos/` 下运行 `scripts/start-codex-skin-plugin-macos.sh --prompt-restart`，依次切换 Chat、Work、Codex 与浅色 / 深色，再用 `scripts/verify-codex-skin-plugin-macos.sh --screenshot <path>` 记录结果。不要在未授权时重启用户正在使用的 ChatGPT。
