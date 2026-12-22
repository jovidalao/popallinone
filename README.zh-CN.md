# PopAllInOne

[English](README.md) | 简体中文

面向 `macOS 14.0+`（在 `macOS 26+` 上原生支持 **Liquid Glass**）的原生划词与屏幕画笔工具：选中文字或圈选屏幕，常用动作即刻出现在手边。

集三级无障碍取词与键盘唤起、中英双语界面（默认英文回退）、12+ 类离线内容识别、单笔屏幕画笔（字符级离线取字 + 敏感信息自动打码截图卡）、全服务可定制架构（OCR / 翻译 / 搜索 / AI / 朗读 / 笔记）、**Kubai Icons** 线性矢量图标、系统沙盒插件以及本机 AI 编程助手接入于一体。

## 构建、测试与签名打包

```bash
# 运行全部自动化单元、多语言与安全回归测试
swift test

# 编译 Release 应用包（含 KubaiIcons 资源包、AppIcon.icns 与多语言资源）并使用 Apple Development 证书固定签名
./Scripts/bundle_app.sh

# 启动应用
open dist/PopAllInOne.app
```

## URL Scheme 快捷唤起（支持 Raycast / Alfred / 快捷指令）

- `open "popallinone://brush?mode=smart"`（支持 `smart` / `screenshot` / `ocr`）
- `open "popallinone://settings?tab=0"`（`0` 通用、`1` 动作栏、`2` AI 与服务、`3` 插件、`4` 划词、`5` 屏幕画笔、`6` 历史记录、`7` 快捷键、`8` AI 助手接入）
- `open "popallinone://history"` / `open "popallinone://menubar"` / `open "popallinone://onboarding"`
- `open "popallinone://repeatocr"`（再次识别上一块屏幕区域）

## 核心能力一览

- **划词与键盘唤起**：
  - 支持鼠标拖拽、双击选词、三击选段、`Shift` 扩选、连按两次 `⌘C`，以及全局快捷键唤起（`⌥ ⌘ P`，支持 `1-9` 数字键、方向键、`/` 即时过滤、`↩` 与 `Esc` 无泄漏操控）。
  - 内置**文本变换组**（大小写、驼峰/蛇形/短横线命名、中英文自动加空格、简繁转换、清理空行、按行排序/去重、引号与 Markdown 包裹）、`⇧` 点击追加复制、字词数统计徽标与系统原生分享。
- **多语言支持（i18n）**：
  - 完整支持 **English**（主语言及默认回退语言）与 **简体中文**，默认跟随 macOS 系统语言，也可在「设置 › 通用 › 界面语言」中随时切换，插件开发文档同步切换双语版本。
- **12+ 类离线智能内容识别**：
  - 在本机毫秒级识别 **URL / 裸域名**、**邮箱**、**电话**、**本地文件与目录路径**（访达定位）、**颜色色值 `#HEX / rgb() / hsl()`**（动作栏显色块 + 格式互转）、**数学算式**（原位显示 `= 结果`）、**Unix 时间戳 / ISO 日期**、**JSON**（缩进美化或原地替换）、**JWT**（离线解析 Header / Payload / 过期时间）、**Base64 / URL 编码**、**Cron 表达式**以及**代码片段 / 报错堆栈**。
- **单笔屏幕画笔与隐私打码截图卡**：
  - `⌥ S` 屏幕画笔（涂抹或下划线即时取字，画圈框选截图）、`⌥ ⇧ S` 圈选截图、`⌥ ⌘ S` 涂抹取字。
  - 常驻截图卡片支持多图堆叠翻页、拖拽导出、置顶桌面贴图、纯色遮盖、马赛克、红框标注，以及基于离线 Apple Vision 的一键**自动打码**（Fail-Closed 防泄密渲染，编辑打码期间自动锁定拖拽与外部发送）。
- **全服务可定制（密钥加密存于 macOS 钥匙串且绑定服务器域名）**：
  - **OCR 识别**：Apple Vision 本地离线（独立短命辅助进程零常驻内存）、多模态视觉模型、百度智能云 OCR、自定义 HTTP REST 与本地命令行 CLI（Tesseract / PaddleOCR）。
  - **翻译引擎**：独立原位翻译窗，支持自动语种互译、回译校验、双引擎并排对比与安全替换原文；内置 Google 翻译、AI 翻译、DeepL API 与自定义 HTTP REST。
  - **搜索引擎**：网页 URL 模板 + 原位搜索 API 浮窗（Firecrawl、Tavily、Exa、Brave、Serper、自建 SearXNG 等）。
  - **AI 连接**：桌面 AI 客户端（ChatGPT、Claude、Cursor 及自定义网页 AI）、本机命令行工具（`claude --restricted`、`codex exec -s read-only`、自定义 CLI）、直连流式 API（OpenAI 兼容、Anthropic、Gemini、本地 Ollama、magpie 网关）与快捷指令。
  - **朗读语音与笔记同步**：macOS 离线系统语音 + OpenAI 兼容语音 API；一键摘录与整页网页剪藏直达 **Apple 备忘录、Obsidian、Notion、Logseq、Bear 与本地 Markdown**。
- **插件（`.paio`）**：
  - 一文一插件的纯文本 `.paio` 格式，双击或拖入即可在审阅完整源码与权限清单后安装。
  - 脚本插件在系统沙盒（`sandbox-exec`）中隔离运行，未声明权限一律拦截，并支持 Ed25519 官方审核签名校验。详见 [插件开发文档](Sources/PopAllInOneCore/Plugins/PluginGuide.zh-Hans.md)。
- **加密历史记录与端到端加密 iCloud 同步**：
  - 后台 WAL 预写日志 + 默认开启的本地 AES-256-GCM 历史与截图加密，并支持基于同步口令/恢复密钥的多设备端到端加密 iCloud 同步。

## 让本机 AI 编程助手接入（`popagent`）

在「设置 › AI 助手接入」中打开「允许本机 AI 助手接入」，勾选允许共享的数据与功能后点击「安装」。PopAllInOne 会写入通用 Agent Skill（`~/.agents/skills/popallinone/SKILL.md`，并为 Claude Code 建立软链接），Claude Code、Codex、Antigravity、Gemini CLI、Grok Build、Cursor、GitHub Copilot、OpenCode、Muse Code 等本机助手均可自动发现使用；无终端权限的桌面客户端可粘贴同页的 stdio MCP 配置。

也可直接通过命令行调用：

```bash
/Applications/PopAllInOne.app/Contents/MacOS/popagent help
/Applications/PopAllInOne.app/Contents/MacOS/popagent history_search limit=1
```

安全边界：

- 仅开放两类能力：读取用户屏幕上的内容（历史记录、截图、当场圈选）与管理插件。
- 历史文字与截图默认关闭；任何交出的文字与图片都会强制经过 `AgentPrivacy` 遮盖密钥、密码、验证码、身份证号与银行卡号（失败即报错中止）。
- 助手请求查看屏幕时，必须由用户亲自用屏幕画笔圈出内容并点击「发送」，绝不提供静默截屏。
- 新增、修改或删除插件均需用户在弹窗中明确确认。

## 开发者与架构文档

- **[DEVELOPMENT.md](DEVELOPMENT.md)**（英文主文档）：完整模块职责地图、四套坐标系换算公式、核心状态机、多语言引擎与 macOS 底层工程铁律。
- **[AGENTS.md](AGENTS.md)**（英文主文档）：编码 AI 代理与维护者的硬性工程约束清单。
- **[PLAN.md](PLAN.md)**（英文主文档）：产品需求与工程实施规格基线。
- **[PLUGIN_REVIEW.md](PLUGIN_REVIEW.md)**（英文主文档）：插件审核、Ed25519 签名与发布流程（维护者手册）。
