# Codex Skin Plugin 项目说明

## 定位

**Codex Skin Plugin 1.0.0** 是面向合并后 **ChatGPT 桌面应用**的独立主题项目：

- 当前 macOS 基线为 `ChatGPT.app` `26.707.91948`（`com.openai.codex`）
- 覆盖 Chat、ChatGPT Work 与 Codex 三种界面
- 每套主题同时包含浅色与深色色板
- 允许用户在 AI 对话中共创、预览、确认、撤销和分享主题
- 不修改官方 `.app`、`app.asar`、签名、账号或 API 配置

本项目采用全新的名称、`1.0.0` 版本序列和 `codex-skin-plugin` 运行标识，**不继承 Codex Dream Skin 的版本号**。Windows 目录仍是未对齐 1.0.0 的旧实现，其中的旧路径名称仅表示兼容历史数据。

## 工作方式

```text
用户 / AI 对话
    │
    ├─ 生成 light + dark 受约束主题方案
    │      └─ Widget 预览 Chat / Work / Codex
    │
    ├─ 用户明确确认
    │      └─ 原子备份、写入主题、可撤销
    │
    └─ 本机脚本
           ├─ 验证官方 ChatGPT.app 与内置 Node 签名
           ├─ 启动 127.0.0.1 回环 CDP
           └─ 向受支持的 app:// renderer 注入 CSS / 装饰层

官方 ChatGPT Desktop（原生控件与交互保持不变）
```

注入器在应用外运行，只连接经过进程身份验证的回环 CDP。第一次启用 CDP 或完整 Restore 需要重启 ChatGPT，必须先获得用户授权；已经存在安全会话时优先热应用。

## AI Designer 与插件

- **Codex Plugin**：通过 stdio 启动本机 MCP，不开放监听端口。
- **ChatGPT 自定义 App**：通过 OpenAI Secure MCP Tunnel 启动同一个 stdio MCP，不使用 URL 静态密钥。
- **主题输入**：只接受名称、标语、受限枚举、设计 token 和通过对比度检查的 light / dark 色板；不执行模型生成的 CSS、JavaScript、Shell 或文件路径。
- **确认边界**：模型发起的写操作依赖宿主审批；Widget 点击另使用短时、目标绑定、一次性的随机令牌。

## 分享边界

- `.codexskin` 是严格校验的 JSON + JPEG 数据包，不是可执行插件。
- 检查、导入主题库、应用主题是三项独立操作。
- 包含允许分享的主题文字、色板、设计参数、重新编码素材、时间、版本与哈希；不包含聊天记录、本机路径、访问密钥、日志、备份或 AI rationale。
- 图片重编码会移除嵌入元数据，但不会遮挡像素中可见的人脸、文字或秘密。
- 第三方主题文字是不可提示化的不可信数据；模型只读取摘要与校验后的视觉字段，用户应在本机文本查看器中检查完整文字。

## 分享插件

- **Workspace 分享**：ChatGPT desktop 的 **Plugins → Created by you → Share**，只面向同一 workspace；不会发布到公共 Plugins Directory。
- **CLI / 仓库分发**：使用本地 marketplace 或发布 ZIP。
- Marketplace 安装目录是 Codex 持续读取的来源，必须放在稳定路径并长期保留。

## macOS 下载安全

1. 先从可信发布页核对 ZIP SHA-256。
2. 再运行包内 exact manifest 检查。
3. 只有用户明确同意后，才从已验证包根移除 `com.apple.quarantine`。
4. 不关闭 Gatekeeper / SIP，不越过包根，不修改 ChatGPT.app。

内部 manifest 只能验证文件集合一致性，不是发布者签名，也不能单独证明来源。

## 发布原则

- 版本来源：`macos/VERSION`
- 用户变更：`macos/CHANGELOG.md`
- 当前结构基线：`26.707.91948`
- 官方 ChatGPT 更新后先运行 Verify，再声明新版本兼容
- 自动化测试、静态结构测试与真实 Light / Dark × Chat / Work / Codex 实机矩阵必须分开记录，不能互相替代
