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
- **It recognizes what you selected.** Links, dates, colors, math, JSON, JWT, file paths, timestamps and more, all offline.
- **It reads what you cannot select.** Press ⌥S to highlight text in a video or image, or circle an area to take a screenshot with private details covered.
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

- **Text Selection & Keyboard Summoning**:
  - Works with drag selection, double-click word, triple-click paragraph, `Shift`-extend, double-press `⌘C`, and global keyboard summon (`⌥ ⌘ P`) with `1-9`, arrow keys, `/` type-to-filter, `↩`, and `Esc`.
  - **Ask your own question** about the selection in an AI app on your Mac or the AI you connected; **proofread, polish or shorten in place** where the text can be edited; offline spelling fixes; copy with formatting or as plain text; a speech strip with pause and speed; quiet rules per app and per website.
  - Built-in **Text Transformations** (case styles, `camelCase` / `snake_case` / `kebab-case`, CJK-Latin spacing, Simplified/Traditional Chinese conversion, blank-line cleanup, line sort/deduplicate, quotes and Markdown wrapping), `⇧`-click append copy, word/character count badge, and macOS Share sheet.
- **Interface Localization (i18n)**:
  - Full **English** (primary/fallback) and **Simplified Chinese (`zh-Hans`)** interface and plugin documentation, following macOS preferred language by default with an instant override in **Settings > General > Language**.
- **12+ Offline Smart Content Detectors**:
  - Instant local detection for **URLs & bare domains**, **emails**, **phone numbers**, **existing local paths** (Reveal in Finder), **colors** (`#HEX`, `rgb()`, `hsl()` swatch + format converter), **math expressions** (inline `= result`), **Unix timestamps & ISO dates**, **JSON** (pretty-print / replace), **JWT** (offline header/payload/expiry inspector), **Base64 & URL encoding**, **Cron expressions**, and **code snippets / stack traces**.
  - On macOS 26+ also **dates** (add to Calendar), **addresses** (Maps), **flights**, **parcels** and **units** (converted to your region's).
- **Single-Stroke Screen Brush & Redacted Screenshot Cards**:
  - `⌥ S` Screen Brush (highlight or underline text for offline character-level OCR; circle any region for a pinned screenshot card, which can be translated in place), `⌥ ⇧ S` Circle Screenshot, `⌥ ⌘ S` Highlight Text (OCR).
  - Persistent screenshot cards support multi-shot stacks, drag-and-drop export, desktop pinning, an **annotation window** (arrow, box, text, numbers, pixelation, solid mask), and one-click offline **Auto-Redact** via Apple Vision + `NSDataDetector` (fail-closed rendering; the card is out of reach while its image is being edited).
- **Customizable AI & Service Providers (Keychain-backed)**:
  - **OCR**: Apple Vision (isolated short-lived helper process; keeps table rows and columns on macOS 26+), Multimodal Vision AI, Baidu Cloud OCR, custom HTTP REST, and local CLI (`tesseract`, `paddleocr`).
  - **Translation**: A window at the selection that translates between your first and second language, with an editable original, back-translation, other engines below the result, and safe in-place replacement. Google Translate, offline Apple Translation (macOS 26+), AI Translation (each engine can use its own model, such as local Hy-MT3), DeepL API, and custom HTTP REST.
  - **Search**: Web URL templates + inline Search APIs (Firecrawl, Tavily, Exa, Brave, Serper, custom HTTP / SearXNG).
  - **AI Connections**: Desktop AI apps (ChatGPT, Claude, Cursor, custom web AI), local CLI tools (`claude --restricted`, `codex exec -s read-only`, custom CLI), direct SSE APIs (OpenAI-compatible, Anthropic, Gemini, local Ollama, magpie gateway), and reusable Quick Prompts.
  - **Speech (TTS) & Notes**: Offline macOS System Voices that follow the language of the text + OpenAI-compatible TTS (including local Kokoro); one-click capture and full-page web clipping (via [Defuddle](https://github.com/kepano/defuddle); keeps formulas, code and tables) to **Apple Notes, Obsidian, Notion, Logseq, Bear, and Local Markdown**.
- **Shortcuts**: translate, ask AI, save to notes, redact an image, or open Screen Brush from Apple's Shortcuts app.
- **Plugins (`.paio`)**:
  - One readable UTF-8 `.paio` file per plugin. Install via Finder double-click or drag-and-drop after reviewing full source and permissions.
  - Script plugins run inside a macOS `sandbox-exec` profile with explicit `permissions` (`network`, `files`, `full`) and optional Ed25519 official review signatures. See the [Plugin Developer Guide](Sources/PopAllInOneCore/Plugins/PluginGuide.md).
- **Encrypted History & End-to-End Encrypted iCloud Sync**:
  - Frame-level WAL history storage with AES-256-GCM local encryption by default, plus optional end-to-end encrypted iCloud sync between Macs. iCloud Keychain carries the key, so there is nothing to write down.

## Connecting Local AI Coding Agents (`popagent`)

In **Settings > AI Agents**, turn on **Allow Local AI Agents to Connect**, choose which capabilities to share, and click **Install**. PopAllInOne installs a shared Agent Skill (`~/.agents/skills/popallinone/SKILL.md`, symlinked for Claude Code) discovered automatically by Claude Code, Codex, Antigravity, Gemini CLI, Grok Build, Cursor, GitHub Copilot, OpenCode, and Muse Code. Desktop MCP clients without terminal access can paste the stdio MCP config from the same page.

You can also invoke the bundled helper directly:

```bash
/Applications/PopAllInOne.app/Contents/MacOS/popagent help
/Applications/PopAllInOne.app/Contents/MacOS/popagent history_search limit=1
```

Security boundaries:

- Exposes only two scopes: user screen content (history excerpts, screenshots, or interactive Screen Brush capture) and plugin management.
- History and screenshots are off by default. Once on, PopAllInOne still asks you before agents read them, and one yes lasts an hour. Every returned text snippet and image passes through mandatory `AgentPrivacy` redaction for API keys, passwords, verification codes, ID and passport numbers, and bank cards and accounts (fail-closed on error).
- Live screen capture (`request_capture`) always prompts the user to circle a region and click **Send**; silent screenshots are never supported.
- Creating, updating, or deleting plugins always requires interactive user confirmation.

## URL Schemes (Raycast / Alfred / Shortcuts)

- `open "popallinone://brush?mode=smart"` (modes: `smart`, `screenshot`, `ocr`)
- `open "popallinone://settings?tab=0"` (`0` General, `1` Action Bar, `2` AI & Services, `3` Plugins, `4` Selection, `5` Screen Brush, `6` History, `7` Shortcuts, `8` AI Agents)
- `open "popallinone://history"` / `open "popallinone://menubar"` / `open "popallinone://onboarding"`
- `open "popallinone://repeatocr"` (re-run OCR on the previous screen region)

## Build from source

```bash
swift test
```

```bash
./Scripts/bundle_app.sh && open dist/PopAllInOne.app
```

You need Xcode 26 or later and an Apple Development certificate, which a free Apple ID can create. See [CONTRIBUTING.md](CONTRIBUTING.md).

| Document | What is in it |
| --- | --- |
| [CONTRIBUTING.md](CONTRIBUTING.md) | How to build, test, propose changes and release |
| [DEVELOPMENT.md](DEVELOPMENT.md) | Architecture, and why things are the way they are |
| [AGENTS.md](AGENTS.md) | Rules that people and coding agents must not break |
| [PLAN.md](PLAN.md) | What the product promises |
| [PLUGIN_REVIEW.md](PLUGIN_REVIEW.md) | How plugins are reviewed, signed and removed |
| [web/](web/README.md) | The website and plugin directory |
| [SECURITY.md](SECURITY.md) | How to report a security problem |

## License

[GPL-3.0](LICENSE). You may use, change and share PopAllInOne; if you distribute a changed version, share its source under the same license. Icons and fonts by others are listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
