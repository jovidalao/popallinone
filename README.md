<p align="right">English | <a href="README.zh-CN.md">简体中文</a></p>

<a href="https://popallin.one">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="macos/Resources/readme/hero-dark.webp">
    <img src="macos/Resources/readme/hero.webp" alt="PopAllInOne. Select text anywhere. The next step pops up.">
  </picture>
</a>

<p>
  <a href="https://github.com/jovidalao/popallinone/releases/latest"><img src="https://img.shields.io/github/v/release/jovidalao/popallinone?label=release&color=1b66ea" alt="Latest release"></a>
  <a href="https://github.com/jovidalao/popallinone/actions/workflows/ci.yml"><img src="https://github.com/jovidalao/popallinone/actions/workflows/ci.yml/badge.svg?branch=main" alt="CI status"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-lightgrey" alt="macOS 14 or later">
  <a href="#windows-preview"><img src="https://img.shields.io/badge/Windows-preview-orange" alt="Windows: preview"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-GPL--3.0-lightgrey" alt="License: GPL-3.0"></a>
</p>

**[Website](https://popallin.one)** · **[Download](https://github.com/jovidalao/popallinone/releases/latest)** · **[Plugins](https://popallin.one/plugins)** · **[Changelog](CHANGELOG.md)**

Select text in any Mac app, and the action bar pops up beside the pointer. Free and open source, with no account and no tracking. A [Windows version](#windows-preview) is in preview.

<table>
  <tr>
    <td width="50%" valign="top"><img src="macos/Resources/readme/translate.webp" alt="Translate it"><br><b>Translate it</b><br>Translations from several engines, one below another.</td>
    <td width="50%" valign="top"><img src="macos/Resources/readme/ask.webp" alt="Ask about it"><br><b>Ask about it</b><br>Send your own question and the text to Claude, ChatGPT or a model on your Mac.</td>
  </tr>
  <tr>
    <td width="50%" valign="top"><img src="macos/Resources/readme/fix.webp" alt="Fix it"><br><b>Fix it</b><br>Proofread, polish or shorten what you are writing. ⌘Z undoes it.</td>
    <td width="50%" valign="top"><img src="macos/Resources/readme/detect.webp" alt="It knows what you selected"><br><b>It knows what you selected</b><br>Links, colors, math, JSON and more, recognized offline. Dates and units need macOS 26 or later.</td>
  </tr>
  <tr>
    <td width="50%" valign="top"><img src="macos/Resources/readme/brush.webp" alt="Can’t select it? Draw on it"><br><b>Can’t select it? Draw on it</b><br>Press ⌥S and highlight words in a video, an image or a locked PDF. Circle an area to take a screenshot.</td>
    <td width="50%" valign="top"><img src="macos/Resources/readme/redact.webp" alt="Cover it before you share it"><br><b>Cover it before you share it</b><br>Phone numbers, email addresses and card numbers are found offline and covered in one click.</td>
  </tr>
</table>

It also reads text aloud, translates images, saves web pages as Markdown, and keeps an encrypted history you can search and sync over iCloud. The [changelog](CHANGELOG.md) lists everything.

**Bring the services you already use** for translation, AI, search, OCR, speech and notes: Google Translate, DeepL, ChatGPT, Claude, Gemini, Ollama, Obsidian, Notion and more. API keys stay in the macOS Keychain.

## Windows preview

> [!IMPORTANT]
> The Windows version is a **preview**. It is still being tested, is not signed and does not update itself. There is no public download yet: for now you [build it from source](DEVELOPMENT.md#6-windows).

A native app for Windows 11 on x64 and ARM64, with the same action bar. Select text, and it pops up.

<table>
  <tr>
    <td width="50%" valign="top"><img src="web/public/media/windows-bar-en.webp" alt="The action bar beside selected text in Microsoft Edge on Windows"></td>
    <td width="50%" valign="top"><img src="web/public/media/windows-translation-en.webp" alt="The translation of the selected text in Microsoft Edge on Windows"></td>
  </tr>
</table>

**What works**

- **Selected text**: copy, translate, search, ask AI, read aloud, save as a note, transform or replace it. The bar recognizes links, colors, math, JSON and more offline.
- **Screen Brush**: highlight words anywhere on the screen to read them offline, or circle an area for a screenshot. Annotate it, cover private details, pin it or translate it.
- **Your services**: Google Translate, DeepL, Claude, ChatGPT, Gemini, Ollama, Obsidian, Notion, Logseq and Markdown files. Keys stay in Windows Credential Manager.
- **And** a history you can search, plugins, AI agents on your PC, light and dark, English and Chinese.

| Shortcut | What it does |
| --- | --- |
| **Alt+Shift+P** | Shows the action bar for the selected text |
| **Alt+Shift+S** | Starts Screen Brush |
| **Alt+Shift+H** | Opens History |

Settings are in the tray icon.

**What is different from the Mac**

- Apple Translation, Apple Vision, Apple Notes, Bear, Shortcuts and iCloud sync are Mac only. Windows reads text with PP-OCRv6 on your PC.
- What came to the Mac in 26.12.1 is not there yet: your own icons, the tick after a click and jumping between sentences while a text is read aloud.
- JavaScript plugins run isolated. Python plugins and AI commands need full access, which you approve after reading the source. Shell and AppleScript plugins, and plugins that write at the end of the bar, do not work.
- Some apps give out their text only through a simulated copy, which can leave it in the clipboard history (Win+V). You can turn that off. Programs that run as administrator may not give out their text at all.

Found a problem? [Open an issue](https://github.com/jovidalao/popallinone/issues) and say that you use the Windows preview.

## Install on Mac

1. Download `PopAllInOne.dmg` from the [latest release](https://github.com/jovidalao/popallinone/releases/latest) and drag the app into Applications. It needs macOS 14 or later, on Apple silicon or Intel.
2. Open it and allow **Accessibility** so it can read the text you select. On macOS 27.3 and later, this is called **System & App Protection Override**, and [the install page](https://popallin.one/download) shows each step.
3. Select some text.

**Screen Recording** is only requested the first time you use Screen Brush (⌥S).

## Plugins

Missing a button? A plugin is one text file. Here is a complete one:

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

Find more in the [plugin directory](https://popallin.one/plugins), or have an AI make one: copy the instructions in Settings, say what you want, and paste the answer back. A plugin can open a link, send a prompt, run a script, or connect a new AI in any way a script can reach it, from Ollama to your own server. The [plugin docs](https://popallin.one/plugins/guide) have all of it, also [as Markdown for AI](https://popallin.one/plugins/guide.md). Scripts and programs run in a sandbox, and you see the full source before you install anything.

## AI agents

Claude Code, Codex, Cursor and other agents on your Mac can ask for the text you just selected or an area of your screen. Turn it on in **Settings > AI Agents**.

- It is off by default, and you choose what to share.
- You circle and send every new capture yourself. Agents cannot take silent screenshots.
- Reading your history needs your approval, which lasts one hour.
- Keys, passwords, ID numbers and card numbers are redacted first.

<details>
<summary>Command line and URLs</summary>

<br>

The helper that agents use:

```bash
/Applications/PopAllInOne.app/Contents/MacOS/popagent help
```

URLs for Raycast, Alfred or a script, each opened with `open "<URL>"`:

| URL | What it does |
| --- | --- |
| `popallinone://brush?mode=smart` | Opens Screen Brush. Other modes: `screenshot`, `ocr` |
| `popallinone://repeatocr` | Reads the last screen area again |
| `popallinone://history` | Shows or hides the history |
| `popallinone://menubar` | Shows or hides the menu bar window |
| `popallinone://onboarding` | Opens the welcome guide |
| `popallinone://settings?tab=0` | Opens Settings: `0` General, `1` Action Bar, `2` AI & Services, `3` Plugins, `4` Selection, `5` Screen Brush, `6` History, `7` Shortcuts, `8` AI Agents |

</details>

## Build the Mac app from source

You need Xcode 26 or later and an Apple Development certificate, which you can create with a free Apple ID.

```bash
cd macos && ./Scripts/bundle_app.sh && open dist/PopAllInOne.app
```

Start with [CONTRIBUTING.md](.github/CONTRIBUTING.md). See also the [architecture](DEVELOPMENT.md), the [rules for coding agents](AGENTS.md), [what the product promises](docs/PLAN.md), [how plugins are reviewed](docs/PLUGIN_REVIEW.md), [the website](web/README.md) and [how to report a security problem](.github/SECURITY.md).

## Thanks

Special thanks to [Kubai](https://x.com/Kubai087), who designed the PopAllInOne app icon. The interface icons in the app and on the website come from the open-source library [Kubai Icons](https://icons.kubai.design).

## License

[GPL-3.0](LICENSE). If you distribute a changed version, share its source under the same license. Icons and fonts by others are listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
