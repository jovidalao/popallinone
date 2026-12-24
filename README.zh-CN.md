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
- **认得出你选了什么**：链接、邮箱、颜色、算式、JSON、JWT、文件路径、时间戳等，全部离线识别。
- **读得到选不中的内容**：按 ⌥S 涂抹视频或图片里的文字，或圈出一块区域生成截图卡片。本机找出隐私信息，点击打码按钮即可遮盖。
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

- **键盘操作与文本处理**：按 ⌥⌘P 或连按两次 ⌘C 唤起动作栏，也可按应用或网站关闭自动弹出。支持原地纠错、润色、精简与离线拼写修正，复制保留格式或纯文本，以及大小写、中英文空格、简繁转换、清理空行和 Markdown 包裹。
- **离线内容识别**：识别链接、邮箱、电话、本地路径、颜色、算式、Unix 时间戳、ISO 日期、JSON、JWT、Base64、URL 编码、Cron 表达式和代码片段。在 macOS 26 及以上，还能在本机识别日期、地址、航班、快递单号和单位。
- **屏幕画笔与截图卡片**：按 ⌥S 涂抹提取文字（macOS 26 及以上保留表格）或画圈生成截图卡片，圈选截图和涂抹取字可在设置中单独绑定快捷键。卡片可置顶、堆叠、原位翻译和标注，本机检出的隐私信息按打码按钮即可遮盖。
- **翻译**：在选区旁打开翻译窗，在第一与第二语言间互译，支持修改原文、回译、在下方对比其他引擎并安全替换原文。支持 Google 翻译、离线 Apple 翻译（macOS 26 及以上）、AI 翻译（每个引擎可单选模型，含本地 Hy-MT3）、DeepL 和自定义 HTTP 接口。
- **AI、搜索、OCR 与朗读**：可向桌面 AI 应用（ChatGPT、Claude、Cursor）、本机命令行（`claude`、`codex`）或直连 API（OpenAI 兼容、Anthropic、Gemini、Ollama）提问并使用常用提示词，也支持网页搜索与原位搜索 API（Firecrawl、Tavily、Exa、Brave、Serper、SearXNG）。OCR 可换用视觉模型、百度 OCR、HTTP 接口或本地命令行（`tesseract`、`paddleocr`），朗读支持离线系统语音和 OpenAI 兼容语音（如本地 Kokoro）。
- **笔记与网页剪藏**：把选中内容存入 Apple 备忘录、Obsidian、Notion、Logseq、Bear 或本地 Markdown 文件。选中网页链接时，Apple 备忘录、Obsidian 和 Markdown 文件可保存整页正文（通过 [Defuddle](https://github.com/kepano/defuddle) 保留公式、代码和表格），Notion、Logseq 和 Bear 保存选中的文字或链接。
- **历史记录、同步与快捷指令**：按 ⌥H 搜索过往划词、取字和截图，默认本地加密，并可选端到端加密的 iCloud 多设备同步。支持在 Apple「快捷指令」中翻译、问 AI、存笔记、给图片打码或打开屏幕画笔，界面支持英文和简体中文。

## 接入本机 AI 编程助手

本机 AI 助手可以向 PopAllInOne 获取最近记录、请求你圈选屏幕，或查看和起草插件。在「设置 › AI 助手接入」中打开「允许本机 AI 助手接入」，勾选要共享的能力，再点「安装」。PopAllInOne 会把通用 Agent Skill 写入 `~/.agents/skills/popallinone/SKILL.md`（若装有 Claude Code 则同步链接到 `~/.claude/skills`），读取该目录的本机助手都会自动发现它。没有终端的应用（如 Claude 桌面版）可从同页复制 stdio MCP 配置，也可直接调用 `popagent`：

```bash
/Applications/PopAllInOne.app/Contents/MacOS/popagent help
/Applications/PopAllInOne.app/Contents/MacOS/popagent history_search limit=1
```

- 只通过本机套接字开放屏幕内容与插件管理，不开任何网络端口，历史文字和截图默认关闭。交出的每条文字和截图都会在本机遮盖 API 密钥、密码、验证码、身份证与护照号、银行卡号及账号，遮盖失败则不发送。
- 请求查看屏幕（`request_capture`）总会唤起屏幕画笔，由你亲自圈选并点「发送」，不支持静默截屏。新增、修改或删除插件都会弹出窗口等待确认。

## URL Scheme（Raycast / Alfred / 快捷指令）

| URL | 作用 |
| --- | --- |
| `popallinone://brush?mode=smart` | 打开屏幕画笔（`smart`、`screenshot` 或 `ocr`） |
| `popallinone://settings?tab=0` | 打开设置（`0` 通用、`1` 动作栏、`2` AI 与服务、`3` 插件、`4` 划词、`5` 屏幕画笔、`6` 历史记录、`7` 快捷键、`8` AI 助手接入、`9` 关于；`tab=2` 还支持 `sub=ocr`、`translation`、`search`、`ai`、`tts` 或 `notes`） |
| `popallinone://repeatocr` | 重新识别上一块屏幕区域 |
| `popallinone://history`、`popallinone://menubar`、`popallinone://onboarding` | 开关历史记录、开关菜单栏弹窗或打开欢迎引导 |

## 从源码构建

运行 `swift test` 执行测试，或运行 `./Scripts/bundle_app.sh && open dist/PopAllInOne.app` 构建并打开 App。需要 Xcode 26 及以上与 Apple Development 证书（免费 Apple ID 即可创建），详见 [CONTRIBUTING.md](CONTRIBUTING.md)。

| 文档（英文） | 内容 |
| --- | --- |
| [CONTRIBUTING.md](CONTRIBUTING.md) | 如何构建、测试、提交改动和发版 |
| [DEVELOPMENT.md](DEVELOPMENT.md) | 架构，以及为什么这样设计 |
| [AGENTS.md](AGENTS.md) | 人和 AI 编程助手都不能违反的规则 |
| [PLUGIN_REVIEW.md](PLUGIN_REVIEW.md) | 插件如何审核、签名和下架 |
| [web/](web/README.md) | 官网与插件商店 |
| [SECURITY.md](SECURITY.md) | 如何报告安全问题 |

## 许可证

[GPL-3.0](LICENSE)。你可以使用、修改和分享 PopAllInOne；如果分发修改后的版本，需要以同样的许可证公开源代码。他人的图标与字体列在 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
