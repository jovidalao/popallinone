<p align="right"><a href="README.md">English</a> | 简体中文</p>

<a href="https://popallin.one/zh/">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="macos/Resources/readme/hero-dark.zh-CN.webp">
    <img src="macos/Resources/readme/hero.zh-CN.webp" alt="PopAllInOne。选中任意文字，下一步就弹出来。">
  </picture>
</a>

<p>
  <a href="https://github.com/jovidalao/popallinone/releases/latest"><img src="https://img.shields.io/github/v/release/jovidalao/popallinone?label=release&color=1b66ea" alt="最新版本"></a>
  <a href="https://github.com/jovidalao/popallinone/actions/workflows/ci.yml"><img src="https://github.com/jovidalao/popallinone/actions/workflows/ci.yml/badge.svg?branch=main" alt="CI 状态"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-lightgrey" alt="macOS 14 及以上">
  <a href="#windows-预览版"><img src="https://img.shields.io/badge/Windows-%E9%A2%84%E8%A7%88%E7%89%88-orange" alt="Windows：预览版"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-GPL--3.0-lightgrey" alt="许可证：GPL-3.0"></a>
</p>

**[官网](https://popallin.one/zh/)** · **[下载](https://github.com/jovidalao/popallinone/releases/latest)** · **[插件](https://popallin.one/zh/plugins)** · **[更新日志](CHANGELOG.zh-CN.md)**

在任意 Mac App 里选中文字，动作栏就在指针旁弹出。免费开源，不用注册，也没有追踪。[Windows 版](#windows-预览版)正在预览。

<table>
  <tr>
    <td width="50%" valign="top"><img src="macos/Resources/readme/translate.zh-CN.webp" alt="看明白"><br><b>看明白</b><br>几个引擎的译文上下排开，方便对照。</td>
    <td width="50%" valign="top"><img src="macos/Resources/readme/ask.zh-CN.webp" alt="问清楚"><br><b>问清楚</b><br>输入你自己的问题，连同选中的文字一起发给 Claude、ChatGPT 或本机模型。</td>
  </tr>
  <tr>
    <td width="50%" valign="top"><img src="macos/Resources/readme/fix.zh-CN.webp" alt="改通顺"><br><b>改通顺</b><br>在输入框里纠错、润色或精简，按 ⌘Z 就能撤销。</td>
    <td width="50%" valign="top"><img src="macos/Resources/readme/detect.zh-CN.webp" alt="看得懂你选的是什么"><br><b>看得懂你选的是什么</b><br>链接、颜色、算式、JSON 等，全部离线识别。日期和单位需要 macOS 26 及以上。</td>
  </tr>
  <tr>
    <td width="50%" valign="top"><img src="macos/Resources/readme/brush.zh-CN.webp" alt="选不中？那就画一笔"><br><b>选不中？那就画一笔</b><br>按 ⌥S，涂抹视频、图片或禁止复制的 PDF 里的文字；圈一块区域就是截图。</td>
    <td width="50%" valign="top"><img src="macos/Resources/readme/redact.zh-CN.webp" alt="分享之前，先给隐私打码"><br><b>分享之前，先给隐私打码</b><br>离线找出电话、邮箱和卡号，一键遮住。</td>
  </tr>
</table>

还能朗读文字、翻译图片、把网页存成 Markdown。历史记录加密保存，可以搜索，也能通过 iCloud 同步。全部功能见[更新日志](CHANGELOG.zh-CN.md)。

**接上你已经在用的服务**：翻译、AI、搜索、文字识别、朗读和笔记都能换，比如 Google 翻译、DeepL、ChatGPT、Claude、Gemini、Ollama、Obsidian、Notion。密钥保存在 macOS 钥匙串。

## Windows 预览版

> [!IMPORTANT]
> Windows 版目前是**预览版**：仍在测试，没有签名，也不会自动更新。暂时没有公开下载，需要[从源码构建](DEVELOPMENT.md#6-windows)。

适用于 Windows 11 的原生应用，支持 x64 和 ARM64，动作栏和 Mac 版一样：选中文字，它就弹出来。

<table>
  <tr>
    <td width="50%" valign="top"><img src="web/public/media/windows-bar-zh.webp" alt="Windows 上的 Microsoft Edge 中，动作栏出现在选中的文字旁"></td>
    <td width="50%" valign="top"><img src="web/public/media/windows-translation-zh.webp" alt="Windows 上的 Microsoft Edge 中，选中文字的译文"></td>
  </tr>
</table>

**已经能用的**

- **选中文字**：复制、翻译、搜索、问 AI、朗读、存成笔记、变换格式或直接替换原文。链接、颜色、算式、JSON 等离线识别。
- **屏幕画笔**：涂抹屏幕上任意位置的文字，离线识别出来；圈一块区域就是截图，可以标注、打码、钉在屏幕上或翻译。
- **接上你的服务**：Google 翻译、DeepL、Claude、ChatGPT、Gemini、Ollama、Obsidian、Notion、Logseq 和 Markdown 文件。密钥保存在 Windows 凭据管理器。
- **还有**：可搜索的历史记录、插件、本机 AI 助手接入、浅色与深色外观、中英文界面。

| 快捷键 | 作用 |
| --- | --- |
| **Alt+Shift+P** | 对选中的文字打开动作栏 |
| **Alt+Shift+S** | 打开屏幕画笔 |
| **Alt+Shift+H** | 打开历史记录 |

设置从任务栏右侧的托盘图标进入。

**和 Mac 版的区别**

- Apple 翻译、Apple Vision、Apple 备忘录、Bear、快捷指令和 iCloud 同步只有 Mac 版有。Windows 版用 PP-OCRv6 在本机识别文字。
- Mac 版 26.12.1 新增的自选图标、点击后的对勾反馈和朗读时按句跳转，Windows 版还没有。
- JavaScript 插件隔离运行。Python 插件和 AI 命令需要完全访问权限，由你看过源码后决定是否允许。Shell、AppleScript 插件，以及在动作栏末尾显示信息的插件还不能用。
- 有些应用只能靠模拟复制取词，选中的文字可能留在剪贴板历史记录（Win+V）里，这个功能可以关掉。以管理员身份运行的窗口可能取不到文字。

遇到问题请[提交 issue](https://github.com/jovidalao/popallinone/issues)，并注明用的是 Windows 预览版。

## 安装 Mac 版

1. 从[最新版本](https://github.com/jovidalao/popallinone/releases/latest)下载 `PopAllInOne.dmg`，把 App 拖进「应用程序」。需要 macOS 14 及以上，Apple 芯片和 Intel 芯片都支持。
2. 打开 App，开启「辅助功能」权限，它才能读取你选中的文字。macOS 27.3 及以上叫「系统与App保护覆盖」，[安装页](https://popallin.one/zh/download)有每一步的说明。
3. 选中一段文字试试。

「屏幕录制」权限只在第一次使用屏幕画笔时申请。

## 插件

少一个按钮？插件就是一个文本文件，下面是一个完整的例子：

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

更多插件在[插件商店](https://popallin.one/zh/plugins)。也可以让 AI 做一个：在设置中复制说明，说出想要的功能，再把回答粘贴回来。插件可以打开链接、发送提示词、运行脚本，也能用脚本可以实现的任何方式接入新的 AI，例如 Ollama 或你自己的服务器。全部能力见[插件开发文档](https://popallin.one/zh/plugins/guide)，另有[供 AI 读取的 Markdown 版本](https://popallin.one/zh/plugins/guide.md)。脚本和程序都在沙盒里运行，安装前都能看到完整源码。

## 让 AI 助手接入

Claude Code、Codex、Cursor 等本机 AI 助手，可以请求读取你刚选中的文字，或屏幕上的一块区域。在「设置 › AI 助手接入」里打开。

- 默认关闭，共享哪些内容由你选。
- 每次截图都由你亲自圈选并发送，助手无法静默截屏。
- 读取历史记录要先经你同意，同意一次，一小时内有效。
- 密钥、密码、证件号和卡号会先打码。

<details>
<summary>命令行与 URL</summary>

<br>

AI 助手使用的命令行工具：

```bash
/Applications/PopAllInOne.app/Contents/MacOS/popagent help
```

这些 URL 可以在 Raycast、Alfred 里直接打开，也可以在脚本里用 `open "<URL>"` 打开：

| URL | 作用 |
| --- | --- |
| `popallinone://brush?mode=smart` | 打开屏幕画笔，还可以用 `screenshot`、`ocr` 模式 |
| `popallinone://repeatocr` | 再次识别上一块屏幕区域 |
| `popallinone://history` | 显示或隐藏历史记录 |
| `popallinone://menubar` | 显示或隐藏菜单栏窗口 |
| `popallinone://onboarding` | 打开欢迎引导 |
| `popallinone://settings?tab=0` | 打开设置：`0` 通用、`1` 动作栏、`2` AI 与服务、`3` 插件、`4` 划词、`5` 屏幕画笔、`6` 历史记录、`7` 快捷键、`8` AI 助手接入 |

</details>

## 从源码构建 Mac 版

需要 Xcode 26 及以上，以及一张 Apple Development 证书（免费的 Apple ID 就能创建）。

```bash
cd macos && ./Scripts/bundle_app.sh && open dist/PopAllInOne.app
```

先看 [CONTRIBUTING.md](.github/CONTRIBUTING.md)。其他文档（均为英文）：[架构](DEVELOPMENT.md)、[编程助手须遵守的规则](AGENTS.md)、[产品承诺](docs/PLAN.md)、[插件审核流程](docs/PLUGIN_REVIEW.md)、[官网](web/README.md)、[报告安全问题](.github/SECURITY.md)。

## 鸣谢

特别鸣谢 [Kubai](https://x.com/Kubai087) 老师为 PopAllInOne 设计 App 图标。应用内和官网的界面图标来自开源图标库 [Kubai Icons](https://icons.kubai.design)。

## 许可证

[GPL-3.0](LICENSE)。如果分发修改后的版本，需要以同样的许可证公开源代码。第三方图标与字体列在 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
