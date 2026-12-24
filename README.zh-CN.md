<p align="right"><a href="README.md">English</a> | 简体中文</p>

<a href="https://popallin.one/zh/">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Resources/readme/hero-dark.zh-CN.webp">
    <img src="Resources/readme/hero.zh-CN.webp" alt="PopAllInOne。选中任意文字，下一步就弹出来。">
  </picture>
</a>

<p>
  <a href="https://github.com/jovidalao/popallinone/releases/latest"><img src="https://img.shields.io/github/v/release/jovidalao/popallinone?label=release&color=1b66ea" alt="最新版本"></a>
  <a href="https://github.com/jovidalao/popallinone/actions/workflows/ci.yml"><img src="https://github.com/jovidalao/popallinone/actions/workflows/ci.yml/badge.svg?branch=main" alt="CI 状态"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-lightgrey" alt="macOS 14 及以上">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-GPL--3.0-lightgrey" alt="许可证：GPL-3.0"></a>
</p>

**[官网](https://popallin.one/zh/)** · **[下载](https://github.com/jovidalao/popallinone/releases/latest)** · **[插件](https://popallin.one/zh/plugins)** · **[更新日志](CHANGELOG.zh-CN.md)**

PopAllInOne 是原生 Mac App。在任意 App 里选中文字，或在屏幕上画一笔，动作栏就在指针旁弹出：复制、翻译、搜索、问 AI、朗读、记笔记，或运行插件。

- **不打扰**：选中时出现，不用时自动收起。按住 ⌥ 就不弹出，按 ⌥⌘P 用键盘唤起。
- **认得出你选了什么**：链接、日期、颜色、算式、JSON、JWT、文件路径、时间戳等，全部离线识别。
- **读得到选不中的内容**：按 ⌥S 涂抹视频或图片里的文字，或圈出一块区域截图，隐私信息自动打码。
- **用你自己的服务**：翻译、搜索、文字识别、朗读、笔记和 AI 都可以换成你的。密钥保存在 macOS 钥匙串。
- **可以扩展**：插件就是一个可直接阅读的文本文件，在沙盒里运行。
- **归你所有**：免费、开源、无需账号、不收集使用数据。

## 安装

从[最新版本](https://github.com/jovidalao/popallinone/releases/latest)下载 `PopAllInOne.dmg`，打开后把 App 拖进「应用程序」。需要 macOS 14 及以上，Apple 芯片和 Intel 都支持。

首次启动会请求「辅助功能」权限，用来读取选中的文字。macOS 27.3 起它叫「系统与App保护覆盖」：点按 +，选 PopAllInOne，再选「覆盖系统保护」，逐条确认。「屏幕录制」只在第一次使用屏幕画笔时请求。

## 插件

在[插件商店](https://popallin.one/zh/plugins)点「安装」，App 会下载文件、校验签名，并在保存前展示完整源码。

```
paio 1
id: github-search
name: GitHub Search
description: Search the selection on GitHub
author: PopAllInOne
version: 1.0.0
icon: kubai:git-branch

--- open
https://github.com/search?q={text}
```

这就是一个完整的插件。[插件开发文档](Sources/PopAllInOneCore/Plugins/PluginGuide.zh-Hans.md)介绍了 AI 提示词和脚本的写法，写好后可以[在网站投稿](https://popallin.one/zh/plugins/submit)。每份投稿都先自动检查，再由人工阅读源码，签名后才上架。

## 全部功能

- **划词与键盘唤起**：
  - 支持鼠标拖拽、双击选词、三击选段、`Shift` 扩选、连按两次 `⌘C`，以及全局快捷键唤起（`⌥ ⌘ P`，支持 `1-9` 数字键、方向键、`/` 即时过滤、`↩` 与 `Esc` 无泄漏操控）。
  - **针对选中内容提问**，交给 Mac 上的 AI 应用或你连接的 AI；在可编辑的地方**原地纠错、润色、精简**；离线拼写建议；复制可保留格式或只要纯文本；朗读可暂停和调速；可按应用或按网站停用自动弹出。
  - 内置**文本变换组**（大小写、驼峰/蛇形/短横线命名、中英文自动加空格、简繁转换、清理空行、按行排序/去重、引号与 Markdown 包裹）、`⇧` 点击追加复制、字词数统计徽标与系统原生分享。
- **多语言支持（i18n）**：
  - 完整支持 **English**（主语言及默认回退语言）与 **简体中文**，默认跟随 macOS 系统语言，也可在「设置 › 通用 › 界面语言」中随时切换，插件开发文档同步切换双语版本。
- **12+ 类离线智能内容识别**：
  - 在本机毫秒级识别 **URL / 裸域名**、**邮箱**、**电话**、**本地文件与目录路径**（访达定位）、**颜色色值 `#HEX / rgb() / hsl()`**（动作栏显色块 + 格式互转）、**数学算式**（原位显示 `= 结果`）、**Unix 时间戳 / ISO 日期**、**JSON**（缩进美化或原地替换）、**JWT**（离线解析 Header / Payload / 过期时间）、**Base64 / URL 编码**、**Cron 表达式**以及**代码片段 / 报错堆栈**。
  - macOS 26 起还能识别**日期**（加入日历）、**地址**（打开地图）、**航班**、**快递单号**和**单位**（换算成你所在地区的单位）。
- **单笔屏幕画笔与隐私打码截图卡**：
  - `⌥ S` 屏幕画笔（涂抹或下划线即时取字，画圈框选截图）、`⌥ ⇧ S` 圈选截图、`⌥ ⌘ S` 涂抹取字。
  - 常驻截图卡片支持原位翻译图中文字、多图堆叠翻页、拖拽导出、置顶桌面贴图、独立的**标注窗口**（箭头、方框、文字、序号、马赛克、纯色遮盖），以及基于离线 Apple Vision 的一键**自动打码**（Fail-Closed 防泄密渲染，编辑期间截图卡收起，原图无法拖出或外发）。
- **全服务可定制（密钥加密存于 macOS 钥匙串且绑定服务器域名）**：
  - **OCR 识别**：Apple Vision 本地离线（独立短命辅助进程零常驻内存；macOS 26 起保留表格行列）、多模态视觉模型、百度智能云 OCR、自定义 HTTP REST 与本地命令行 CLI（Tesseract / PaddleOCR）。
  - **翻译引擎**：在选中文字旁打开翻译窗，在第一语言和第二语言之间互译；可修改原文、回译校验、在译文下方对比其他引擎，并安全替换原文；内置 Google 翻译、离线 Apple 翻译（macOS 26 起）、AI 翻译（每个引擎可单独指定模型，如本地 Hy-MT3）、DeepL API 与自定义 HTTP REST。
  - **搜索引擎**：网页 URL 模板 + 原位搜索 API 浮窗（Firecrawl、Tavily、Exa、Brave、Serper、自建 SearXNG 等）。
  - **AI 连接**：桌面 AI 客户端（ChatGPT、Claude、Cursor 及自定义网页 AI）、本机命令行工具（`claude --restricted`、`codex exec -s read-only`、自定义 CLI）、直连流式 API（OpenAI 兼容、Anthropic、Gemini、本地 Ollama、magpie 网关）与快捷指令。
  - **朗读语音与笔记同步**：macOS 离线系统语音（按文字语种自动选音色）+ OpenAI 兼容语音 API（含本地 Kokoro）；一键摘录与整页网页剪藏（采用 [Defuddle](https://github.com/kepano/defuddle)，保留公式、代码与表格）直达 **Apple 备忘录、Obsidian、Notion、Logseq、Bear 与本地 Markdown**。
- **快捷指令 App**：可在 Apple「快捷指令」中翻译、问 AI、存笔记、给图片打码或打开屏幕画笔。
- **插件（`.paio`）**：
  - 一文一插件的纯文本 `.paio` 格式，双击或拖入即可在审阅完整源码与权限清单后安装。
  - 脚本插件在系统沙盒（`sandbox-exec`）中隔离运行，未声明权限一律拦截，并支持 Ed25519 官方审核签名校验。详见 [插件开发文档](Sources/PopAllInOneCore/Plugins/PluginGuide.zh-Hans.md)。
- **加密历史记录与端到端加密 iCloud 同步**：
  - 后台 WAL 预写日志 + 默认开启的本地 AES-256-GCM 历史与截图加密，并支持多台 Mac 间的端到端加密 iCloud 同步，密钥由 iCloud 钥匙串自动传送，无需记录。

## 让本机 AI 编程助手接入（`popagent`）

在「设置 › AI 助手接入」中打开「允许本机 AI 助手接入」，勾选允许共享的数据与功能后点击「安装」。PopAllInOne 会写入通用 Agent Skill（`~/.agents/skills/popallinone/SKILL.md`，并为 Claude Code 建立软链接），Claude Code、Codex、Antigravity、Gemini CLI、Grok Build、Cursor、GitHub Copilot、OpenCode、Muse Code 等本机助手均可自动发现使用；无终端权限的桌面客户端可粘贴同页的 stdio MCP 配置。

也可直接通过命令行调用：

```bash
/Applications/PopAllInOne.app/Contents/MacOS/popagent help
/Applications/PopAllInOne.app/Contents/MacOS/popagent history_search limit=1
```

安全边界：

- 仅开放两类能力：读取用户屏幕上的内容（历史记录、截图、当场圈选）与管理插件。
- 历史文字与截图默认关闭；打开后，助手读取前仍会先征得你同意，每次同意有效一小时；任何交出的文字与图片都会强制经过 `AgentPrivacy` 遮盖密钥、密码、验证码、身份证与护照号、银行卡号与账号（失败即报错中止）。
- 助手请求查看屏幕时，必须由用户亲自用屏幕画笔圈出内容并点击「发送」，绝不提供静默截屏。
- 新增、修改或删除插件均需用户在弹窗中明确确认。

## URL Scheme 快捷唤起（支持 Raycast / Alfred / 快捷指令）

- `open "popallinone://brush?mode=smart"`（支持 `smart` / `screenshot` / `ocr`）
- `open "popallinone://settings?tab=0"`（`0` 通用、`1` 动作栏、`2` AI 与服务、`3` 插件、`4` 划词、`5` 屏幕画笔、`6` 历史记录、`7` 快捷键、`8` AI 助手接入）
- `open "popallinone://history"` / `open "popallinone://menubar"` / `open "popallinone://onboarding"`
- `open "popallinone://repeatocr"`（再次识别上一块屏幕区域）

## 从源码构建

```bash
swift test
```

```bash
./Scripts/bundle_app.sh && open dist/PopAllInOne.app
```

需要 Xcode 26 及以上，以及一张 Apple Development 证书（免费的 Apple ID 就能创建）。详见 [CONTRIBUTING.md](CONTRIBUTING.md)。

以下文档均为英文：

| 文档 | 内容 |
| --- | --- |
| [CONTRIBUTING.md](CONTRIBUTING.md) | 如何构建、测试、提交改动和发版 |
| [DEVELOPMENT.md](DEVELOPMENT.md) | 架构，以及为什么这样设计 |
| [AGENTS.md](AGENTS.md) | 人和 AI 编程助手都不能违反的规则 |
| [PLAN.md](PLAN.md) | 产品承诺 |
| [PLUGIN_REVIEW.md](PLUGIN_REVIEW.md) | 插件如何审核、签名和下架 |
| [web/](web/README.md) | 官网与插件商店 |
| [SECURITY.md](SECURITY.md) | 如何报告安全问题 |

## 许可证

[GPL-3.0](LICENSE)。你可以使用、修改和分享 PopAllInOne；如果分发修改后的版本，需要以同样的许可证公开源代码。他人的图标与字体列在 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
