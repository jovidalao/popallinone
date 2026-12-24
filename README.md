<p align="right">English | <a href="README.zh-CN.md">简体中文</a></p>

<a href="https://popallin.one">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Resources/readme/hero-dark.webp">
    <img src="Resources/readme/hero.webp" alt="PopAllInOne. Select text anywhere. The next step pops up.">
  </picture>
</a>

<p>
  <a href="https://github.com/jovidalao/popallinone/releases/latest"><img src="https://img.shields.io/github/v/release/jovidalao/popallinone?label=release&color=1b66ea" alt="Latest release"></a>
  <a href="https://github.com/jovidalao/popallinone/actions/workflows/ci.yml"><img src="https://github.com/jovidalao/popallinone/actions/workflows/ci.yml/badge.svg?branch=main" alt="CI status"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-lightgrey" alt="macOS 14 or later">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-GPL--3.0-lightgrey" alt="License: GPL-3.0"></a>
</p>

**[Website](https://popallin.one)** · **[Download](https://github.com/jovidalao/popallinone/releases/latest)** · **[Plugins](https://popallin.one/plugins)** · **[Changelog](CHANGELOG.md)**

PopAllInOne is a native Mac app. Select text in any app, or mark something on screen with one stroke, and the action bar pops up beside the pointer: copy, translate, search, ask AI, read aloud, save a note, or run a plugin.

- **It stays out of the way.** The action bar appears when you select and disappears when you do not need it. Hold ⌥ to keep it hidden, or press ⌥⌘P to open it from the keyboard.
- **It recognizes what you selected.** Links, emails, colors, math, JSON, JWT, file paths, timestamps and more, all offline.
- **It reads what you cannot select.** Press ⌥S to highlight text in a video or image, or circle an area for a screenshot card. Private details are found on your Mac and covered when you click to redact.
- **It uses your services.** Bring your own translation, search, OCR, speech, notes and AI providers. Keys stay in the macOS Keychain.
- **You can extend it.** A plugin is one readable text file that runs in a sandbox.
- **It is yours.** Free, open source, no account, no analytics.

## Install

Download `PopAllInOne.dmg` from the [latest release](https://github.com/jovidalao/popallinone/releases/latest), open it and drag the app to Applications. Requires macOS 14 or later on Apple silicon or Intel.

On first launch it asks for **Accessibility** access to read the text you select. macOS 27.3 and later call it **System & App Protection Override**: click +, choose PopAllInOne, then **Override System Protections**, and confirm each item. It asks for **Screen Recording** only when you first use Screen Brush.

## Plugins

Browse the [plugin directory](https://popallin.one/plugins) and click Install. The app downloads the file, checks its signature and shows you the full source before anything is saved.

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

That is a complete plugin. The [plugin guide](Sources/PopAllInOneCore/Plugins/PluginGuide.md) covers AI prompts and scripts, and you can [submit yours](https://popallin.one/plugins/submit). Every submission is checked automatically, read by a person and signed before it is listed.

## Everything it does

- **Keyboard and text edits.** Open the bar with ⌥⌘P or double-press ⌘C, and disable auto-popup per app or website. Proofread, polish or shorten in place, fix spelling offline, copy with or without formatting, or transform text (case styles, CJK-Latin spacing, Simplified/Traditional Chinese, line cleanup, Markdown).
- **Offline content detection.** Recognizes links, emails, phone numbers, local paths, colors, math, Unix timestamps, ISO dates, JSON, JWT, Base64, URL encoding, cron expressions and code snippets. On macOS 26 or later, it also detects dates, addresses, flights, parcels and units on your Mac.
- **Screen Brush and screenshots.** Press ⌥S to highlight text for offline OCR (keeping tables on macOS 26+) or circle an area for a screenshot card; Circle Screenshot and Highlight Text can be given shortcuts in Settings. Cards can be pinned, stacked, translated in place or annotated, and locally found private details are covered when you click the redact button.
- **Translation.** Translates between your first and second language beside the selection, with an editable original, back-translation, extra engines below the result and safe in-place replacement. Supports Google Translate, offline Apple Translation (macOS 26+), AI models (per-engine model choice, including local Hy-MT3), DeepL and custom HTTP APIs.
- **AI, search, OCR and speech.** Ask desktop AI apps (ChatGPT, Claude, Cursor), local CLIs (`claude`, `codex`) or direct APIs (OpenAI-compatible, Anthropic, Gemini, Ollama) with reusable prompts, and search via web URLs or inline APIs (Firecrawl, Tavily, Exa, Brave, Serper, SearXNG). Swap OCR to Vision AI, Baidu OCR, HTTP or local CLIs (`tesseract`, `paddleocr`), and read aloud with offline macOS voices or OpenAI-compatible speech such as local Kokoro.
- **Notes and web clipping.** Save selections to Apple Notes, Obsidian, Notion, Logseq, Bear or local Markdown files. When you select a web link, Apple Notes, Obsidian and Markdown files can save the whole page as an article (keeping formulas, code and tables via [Defuddle](https://github.com/kepano/defuddle)); Notion, Logseq and Bear save the selection or the link.
- **History, sync and Shortcuts.** Press ⌥H to search past selections, OCR results and screenshots, encrypted locally with optional end-to-end encrypted iCloud sync. Translate, ask AI, save to notes, redact an image or open Screen Brush from Apple's Shortcuts app, with English and Simplified Chinese UI.

## Connecting Local AI Coding Agents

Local AI agents on your Mac can ask PopAllInOne for recent captures, request a screen selection, or inspect and draft plugins. In Settings > AI Agents, turn on Allow Local AI Agents to Connect, choose what to share, and click Install. PopAllInOne writes one shared Agent Skill to `~/.agents/skills/popallinone/SKILL.md` (and links `~/.claude/skills` for Claude Code), so any local agent that reads `~/.agents/skills` finds it automatically. Apps without a terminal, such as Claude Desktop, can copy the stdio MCP config from the same page, or you can call `popagent` directly:

```bash
/Applications/PopAllInOne.app/Contents/MacOS/popagent help
/Applications/PopAllInOne.app/Contents/MacOS/popagent history_search limit=1
```

- Only screen content and plugin management are exposed over a local socket with no network ports, and history text and screenshots are off by default. Every returned text snippet and screenshot is redacted on your Mac for API keys, passwords, verification codes, ID and passport numbers, and bank cards or accounts; if redaction fails, nothing is sent.
- Live capture (`request_capture`) always asks you to circle an area and click Send, never silently. Adding, editing or deleting a plugin always requires confirmation in a dialog.

## URL Schemes (Raycast / Alfred / Shortcuts)

| URL | Action |
| --- | --- |
| `popallinone://brush?mode=smart` | Open Screen Brush (`smart`, `screenshot`, or `ocr`) |
| `popallinone://settings?tab=0` | Open Settings (`0` General, `1` Action Bar, `2` AI & Services, `3` Plugins, `4` Selection, `5` Screen Brush, `6` History, `7` Shortcuts, `8` AI Agents, `9` About; `tab=2` also takes `sub=ocr`, `translation`, `search`, `ai`, `tts`, or `notes`) |
| `popallinone://repeatocr` | Re-run OCR on the previous screen region |
| `popallinone://history`, `popallinone://menubar`, `popallinone://onboarding` | Toggle History, toggle the menu bar popover, or open the welcome guide |

## Build from source

Run `swift test` to test, or `./Scripts/bundle_app.sh && open dist/PopAllInOne.app` to build and open the app. Requires Xcode 26 or later and an Apple Development certificate (a free Apple ID works). See [CONTRIBUTING.md](CONTRIBUTING.md).

| Document | What is in it |
| --- | --- |
| [CONTRIBUTING.md](CONTRIBUTING.md) | How to build, test, propose changes and release |
| [DEVELOPMENT.md](DEVELOPMENT.md) | Architecture, and why things are the way they are |
| [AGENTS.md](AGENTS.md) | Rules that people and coding agents must not break |
| [PLUGIN_REVIEW.md](PLUGIN_REVIEW.md) | How plugins are reviewed, signed and removed |
| [web/](web/README.md) | The website and plugin directory |
| [SECURITY.md](SECURITY.md) | How to report a security problem |

## License

[GPL-3.0](LICENSE). You may use, change and share PopAllInOne; if you distribute a changed version, share its source under the same license. Icons and fonts by others are listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
