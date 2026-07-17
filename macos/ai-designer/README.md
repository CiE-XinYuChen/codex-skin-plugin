# Codex Skin AI Designer

AI Designer 是 Codex Skin Plugin 的本机 MCP：用户在 ChatGPT / Codex 中描述心情或用途，AI 同时设计浅色与深色主题；用户预览并明确确认后才会应用。

## 最简单的用法：Codex Plugin

安装 Codex Plugin 后，新建一个 Codex 任务即可使用。插件会自动通过 **stdio** 启动 AI Designer，不需要 URL、端口或额外密钥。

可以直接说：

> 按你的审美，为我设计一套适合夜间写代码、白天也清晰的主题。先让我预览，不要直接应用。

AI 会生成预览，并让你比较 Chat / Work / Codex 与 Light / Dark。只有你明确确认后才会应用；之后可以撤销。

如果你没有提供图片，并让 AI 按自己的审美或原创方向设计，插件会主动使用 ChatGPT / Codex 宿主内置的 ImageGen 先生成一张宽幅背景，不需要再问一次“要不要生成”。用户已有图片、只想调整配色、要求纯色极简或明确保留当前图片时，不会擅自替换素材。ImageGen 不可用时会说明并回退到当前或内置图片，不会静默请求外部图片 API。

生成结果不会以任意路径直接交给 MCP。Codex 只把选中的一张图复制到 `~/Library/Application Support/CodexSkinPlugin/generated-artwork/inbox/`，计算 SHA-256，再调用注册工具传递安全 basename 与哈希。引擎会解码、缩放、像素重编码并清理元数据，返回不可变素材 ID。设计器会把这同一份素材真实合成到完整应用壳、首页横幅与 Chat 面板中；如果宿主未能加载背景缩略图，应用按钮会停用，而不是用占位图让用户误确认。注册与预览都不会改变当前主题。

## 连接 ChatGPT 自定义 App

ChatGPT 不接收自定义静态 API Key。这个项目因此不开放本机 HTTP 入口，也不把密钥放入 URL。请使用 [OpenAI Secure MCP Tunnel](https://developers.openai.com/api/docs/guides/secure-mcp-tunnels)，让官方 `tunnel-client` 直接启动 stdio MCP。

1. 在 [OpenAI Platform tunnel settings](https://platform.openai.com/settings/organization/tunnels) 创建 Tunnel，并取得 `tunnel_id` 与运行密钥。
2. 安装官方 `tunnel-client`，然后配置本机命令：

```bash
export CONTROL_PLANE_API_KEY="sk-..."
AI_LAUNCHER="$HOME/.codex/codex-skin-plugin/scripts/start-ai-designer-macos.sh"

tunnel-client init \
  --sample sample_mcp_stdio_local \
  --profile codex-skin-plugin \
  --tunnel-id tunnel_0123456789abcdef0123456789abcdef \
  --mcp-command "/bin/bash \"$AI_LAUNCHER\" --stdio"

tunnel-client doctor --profile codex-skin-plugin --explain
tunnel-client run --profile codex-skin-plugin
```

3. 在 ChatGPT 打开 **Settings → Plugins**，新建开发者模式 App，连接方式选择 **Tunnel**，再选择对应 Tunnel。

桌面的 `Codex Skin Plugin - AI Designer.command` 只显示这条安全连接说明，不会启动网络监听器。运行密钥应放在环境或受保护的密钥存储中，不要提交到仓库。

正式 ZIP 与 Codex 插件包已内置离线 `dist/server.mjs`，不会在运行时安装依赖。只有直接从源码运行且尚未构建 bundle 时，启动器才会按 `package-lock.json` 首次准备开发依赖。

## 工具与确认

| 工具 | 作用 |
| --- | --- |
| `codex_skin_get_state` | 读取当前主题与预览，不修改主题 |
| `codex_skin_register_generated_artwork` | 按固定 inbox basename 与 SHA-256 注册选中的 ImageGen 图片，不接收任意路径 |
| `codex_skin_create_preview` | 生成浅色 / 深色预览 |
| `codex_skin_show_designer` | 比较三种界面与两种外观 |
| `codex_skin_request_user_presence` | 仅供预览组件记录本次点击，签发 90 秒、一次性、目标绑定令牌 |
| `codex_skin_apply_preview` | 明确确认后应用，并保存撤销点 |
| `codex_skin_handoff_restart` | 热应用不可用且用户另行授权重启后，自动打开清单校验过的一次性独立启动器；当前任务会结束 |
| `codex_skin_handoff_restart_from_widget` | 仅供设计器重启确认卡片使用；绑定状态版本与 90 秒单次令牌，无需用户在聊天框输入确认 |
| `codex_skin_undo_last_apply` | 恢复最近一次备份 |
| `codex_skin_export_theme_pack` | 确认后导出 `.codexskin` |
| `codex_skin_inspect_theme_pack` | 只读检查收到的主题包 |
| `codex_skin_import_theme_pack` | 绑定整包 SHA-256 后导入，不自动应用 |
| `codex_skin_apply_imported_theme` | 再次绑定主题 ID 与指纹后应用 |

## 安全边界

- MCP 只使用 stdio；ChatGPT 连接走 OpenAI Secure MCP Tunnel 的出站通道，不建立公共入站端口。
- AI 只能提交经过校验的主题字段、浅色 / 深色色板、设计 token 与已注册生成素材 ID，不能执行任意 CSS、JavaScript、Shell 或文件路径。生成素材入口拒绝路径、符号链接、错误扩展、超限文件和 SHA-256 校验后变化的内容。
- 生成图缩略图通过仅预览组件可见的 MCP 元数据提供；模型可见状态中不含图片字节、本机路径或 ImageGen 源位置。
- 模型调用写工具时由 ChatGPT / Codex 宿主的写工具审批策略负责；固定的 `apply` / `undo` / `yes` 字符串不再被当作授权。预览组件的 Apply / Undo / Restart 点击会附加一个 90 秒内有效、只能使用一次且绑定预览或状态版本的随机令牌。
- 收到的 `.codexskin` 文件名、名称、标签、标语、引语、作者、许可和来源版本全部是不可信展示数据。ASCII 文件名只作为 inspect/import 的不透明输入选择器，MCP 不会把它或包内文字回显到模型可见的检查、导入、应用或状态结果。MCP 只返回固定字段名、存在性 / 字节数、哈希、受约束视觉参数和图片事实；完整文字只能由用户在 AI 对话之外用本机 CLI 或文本查看器检查。
- 应用前会备份；同一预览再次应用会重新尝试热更新。没有已验证的回环 CDP 会话时，设计器原位显示独立重启确认卡片，卡片点击调用 app-only 工具；无需再输入“应用主题”或“是的”。没有卡片的模型流程仍需单独授权后调用 destructive 的零输入 `codex_skin_handoff_restart`。两条路径都不接收任意路径、命令或端口，并在独立 Terminal 进程中重启，当前任务不会跨重启继续。
- `.codexskin` 是严格 JSON 与重新编码 JPEG 组成的非可执行数据。导入不会自动应用。
- MCP stdio 协议本身没有可由服务器验证的“真人点击”身份位；`app` 可见性与模型写操作审批由可信宿主执行，不是裸 MCP 客户端的密码学证明。不要把这个本机 stdio 进程连接给不可信客户端，也不要把宿主策略设为无条件自动批准主题写操作。
- 项目不修改 ChatGPT.app、`app.asar`、代码签名、模型供应商或 API 配置。

## 开发验证

```bash
CHATGPT_NPM="/Applications/ChatGPT.app/Contents/Resources/cua_node/bin/npm"
"$CHATGPT_NPM" ci --ignore-scripts --no-audit --no-fund
"$CHATGPT_NPM" run check
"$CHATGPT_NPM" run build
"$CHATGPT_NPM" run test:stdio:direct
```

可用 `CODEX_SKIN_STATE_ROOT` 指向临时目录进行隔离测试；`CODEX_SKIN_ENGINE_ROOT` 可指定主引擎目录。
