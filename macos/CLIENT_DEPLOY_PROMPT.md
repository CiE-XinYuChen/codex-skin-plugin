# Codex Skin Plugin｜客户部署提示词

使用方法：优先发送已签名并公证的 `Codex-Skin-Plugin-1.3.1-macOS-signed-notarized.dmg`。如需 AI 代部署 ZIP，再把完整的 `Codex-Skin-Plugin-1.3.1.zip`、同名 `.zip.sha256`、可信发布页（或独立可信消息）公布的 SHA-256、客户喜欢的主题图片（可选）和下面整段提示词，一起发送给客户自己的 macOS Codex。不要提前删除 ZIP 内的隐藏目录。`.sha256` 只便于核对，不能替代可信来源或发布者签名。

```text
你是我这台 Mac 上的 Codex 主题部署工程师。请直接完成部署、自检和实机验收，不要只给教程，也不要在没有验证证据时声称完成。

我随消息上传了“Codex-Skin-Plugin-1.3.1.zip”和同名 SHA-256 文件，并通过可信发布页或独立可信消息提供了预期 SHA-256。如果还有图片附件，请把图片作为我的主题素材；如果没有图片，初次部署保留项目示例主题，之后在对话共创中请主动使用宿主内置 ImageGen 创作原创背景。

最终目标：
- 为合并后的官方 macOS ChatGPT Desktop 应用一套可持续使用、可更换素材、可验证、可一键恢复的主题；
- 分别适配 Chat、ChatGPT Work 与 Codex，并在原生模式切换后自动更新；
- 提供可选的 ChatGPT 对话式 AI 主题共创：AI 必须同时设计浅色与深色方案，用户预览并明确确认后才可应用；
- 首页使用独立图片横幅，普通任务页使用同一素材作为低干扰环境背景；
- 原生侧栏、建议卡、项目选择器、任务内容、菜单和输入框必须保留真实 DOM 与交互；
- 不得用整张界面截图覆盖原生 UI；
- 不得修改官方 `.app`、`app.asar`、代码签名或系统安全设置；
- 不得把客户密钥、会话内容、本机绝对路径或其他隐私数据上传公网；不要安装来源不明的依赖。部署本身使用客户已有的本机 ZIP 即可，无需为部署新建公开仓库。

请按以下顺序执行：

1. 找到我上传的 ZIP、`.zip.sha256` 和图片附件的本机绝对路径。先用系统自带命令计算 ZIP：
   `/usr/bin/shasum -a 256 "<ZIP绝对路径>"`
   结果必须同时匹配 sidecar 和我从可信发布页或独立可信消息提供的预期值。只收到与 ZIP 同渠道的 sidecar 不能证明发布者身份；若缺少可信预期值或不匹配，立即停止且不要解压、不要运行包内文件。核对成功后，再把完整 ZIP 解压到一个不会被中途清理的工作目录。所有包含空格或中文的路径都要正确引用。

2. 解压后的客户目录根部应能看到：
   - `安装 Codex Skin Plugin.command`
   - `使用说明.txt`
   - `给 Codex 的部署提示词.md`
   完整引擎位于隐藏目录 `.codex-skin-plugin`。这是正常结构，不要删除、改名或只复制其中的 CSS/图片。Finder 默认看不到隐藏目录时，直接从终端使用其绝对路径。

3. 在执行安装器或其他功能脚本前，将隐藏引擎记为 `<ENGINE>`，先审阅并运行唯一的包检查入口：
   `<ENGINE>/scripts/prepare-downloaded-package-macos.sh --check`
   如果返回退出码 2，先说明该目录存在 `com.apple.quarantine`，并向我取得明确确认；确认后只运行：
   `<ENGINE>/scripts/prepare-downloaded-package-macos.sh --confirm-remove-project-quarantine`
   此流程必须先校验包内 `RELEASE_MANIFEST.sha256`。不得关闭 Gatekeeper / SIP，不得使用 `spctl --master-disable`，不得对项目目录以外的路径执行 `xattr`，也不得删除 `com.apple.provenance`。如果 Finder 在脚本启动前阻止它，只使用右键“打开”或“系统设置 → 隐私与安全性 → 仍要打开”的单项目放行。

4. 先完整阅读：
   - `<ENGINE>/README.md`
   - `<ENGINE>/SKILL.md`
   - `<ENGINE>/references/qa-inventory.md`
   然后运行 `<ENGINE>/tests/run-tests.sh`。测试失败时先定位并修复，禁止跳过。

5. 确认官方 ChatGPT 桌面应用至少运行过一次，且 `~/.codex/config.toml` 已存在。运行：
   `<ENGINE>/scripts/install-codex-skin-plugin-macos.sh --no-launch`
   完整项目应被安装到 `~/.codex/codex-skin-plugin`，并生成桌面启动、定制、AI 共创、验证和恢复入口。

6. 如果我上传了主题图片，使用安装后的脚本处理素材：
   `~/.codex/codex-skin-plugin/scripts/customize-theme-macos.sh --image "<图片绝对路径>" --name "我的 Codex Skin Plugin" --no-apply`
   如果我在消息中另写了主题名称、口号或配色，则优先使用我提供的内容。必须让脚本完成图片转换与压缩，不要手工覆盖项目源文件。若没有图片，保留项目内置示例主题。

7. 首次启用本机回环 CDP 需要关闭 ChatGPT，当前 Codex 任务也会随宿主退出，不能声称同一任务能够跨重启继续。若我从设计器卡片应用主题，热更新失败后必须在卡片原位显示“稍后 / 安全重启并应用”，由卡片的一次性状态绑定授权调用 app-only 重启交接，不要让我在聊天框输入确认。只有没有卡片的模型流程才单独询问授权并调用零输入 `codex_skin_handoff_restart`。两条路径都由插件自动打开清单校验过的一次性独立启动器；只有它们不可用或失败时，才让我双击桌面的 `Codex Skin Plugin.command`。ChatGPT 重新打开后，我会在新任务中发送“继续验证”。只允许启动器处理官方 ChatGPT / Codex 及本项目可核验身份的注入守护进程，不得关闭其他应用。

8. 启动后先运行：
   `~/.codex/codex-skin-plugin/scripts/doctor-macos.sh --require-live`
   然后完成 **Light / Dark × Chat / Work / Codex** 六格实机矩阵：每次先在官方应用中手动切换到指定外观和界面，再单独运行：
   `~/.codex/codex-skin-plugin/scripts/verify-codex-skin-plugin-macos.sh --reload --screenshot "<该外观-该界面的独立截图绝对路径>"`
   六次验证都必须真实返回 `pass: true`，输出中的 `surface` / `product` 必须与当前界面吻合，不得用一次结果推断其他界面。Work 与 Codex 还要分别检查首页和一个正常任务页；Chat 要检查原生输入框、模型选择、关闭与宽度调整。确认背景存在且正文、菜单、侧栏、焦点、滚动和输入框仍清晰可用，并保存对应截图。

9. 检查桌面已存在以下五个入口：
   - `Codex Skin Plugin.command`
   - `Codex Skin Plugin - Customize.command`
   - `Codex Skin Plugin - AI Designer.command`
   - `Codex Skin Plugin - Verify.command`
   - `Codex Skin Plugin - Restore.command`

   AI Designer 是可选的本机 ChatGPT App / MCP 服务。Codex Plugin 会通过 stdio 自动启动；连接 ChatGPT 自定义 App 时，先阅读 `<ENGINE>/ai-designer/README.md`，只允许使用 OpenAI Secure MCP Tunnel 直接启动 stdio MCP。不得开放本机 HTTP 入口或把静态密钥放进 URL。用户未提供图片并要求 AI 自由设计时，应主动使用宿主内置 ImageGen；只可通过固定 inbox、安全 basename 与 SHA-256 注册选中的生成图。AI 只能提交受约束的主题字段和已注册素材 ID，不得接受任意 CSS、脚本或文件路径。

10. 如果失败，读取 `~/Library/Application Support/CodexSkinPlugin/` 下的日志并继续修复。不得降低代码签名、回环端口归属、PID 身份、原生结构或截图验证标准；不得用“预计重启后生效”“应该完成”等措辞代替验收。

最终向我汇报：
- Codex Skin Plugin 版本与官方 ChatGPT 桌面应用版本；
- Light / Dark × Chat / Work / Codex 六格逐项 verify 结果；
- 实际使用的主题名和素材文件；
- tests、doctor、verify 的真实结果，其中 verify 必须注明是否 `pass: true`；
- 六格实机截图以及 Work / Codex 任务页截图绝对路径；
- 安装目录；
- 桌面五个入口是否齐全；
- 一键恢复入口；
- 官方应用代码签名是否仍有效；
- 明确说明官方 `.app` 和 `app.asar` 均未被修改。

如果首次 CDP 尚未启动，应停在第 7 步等待我点击设计器的独立重启确认卡片（或在没有卡片时完成模型侧单独授权），再通过独立启动器跨过重启边界，不要声称已经生效。新任务中若尚未取得 `pass: true` 或实机界面不符合要求，请明确报告当前失败原因并继续修复，不要提前结束任务。
```
