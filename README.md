# PopAllInOne

English | [简体中文](README.zh-CN.md)

A native macOS (`macOS 14.0+`, with native **Liquid Glass** on `macOS 26+`) text-selection and screen-capture utility. Select text in any app or sketch a single stroke with **Screen Brush**, and context-aware actions appear right at your cursor.

PopAllInOne combines three-tier Accessibility text extraction, 12+ offline content detectors, single-stroke character-level OCR, fail-closed screenshot redaction, customizable providers for OCR / Translation / Search / AI / Speech / Notes, **Kubai Icons** vector iconography, sandboxed `.paio` plugins, and an opt-in local bridge for AI coding agents.

## Build, Test, and Bundle

```bash
# Run all unit, localization, and security regression tests
swift test

# Build Release app bundle (including KubaiIcons bundle, AppIcon.icns, and lproj resources)
# and sign with your local Apple Development certificate so macOS TCC grants persist
./Scripts/bundle_app.sh

# Launch the app
open dist/PopAllInOne.app
```

## URL Schemes (Raycast / Alfred / Shortcuts)

- `open "popallinone://brush?mode=smart"` (modes: `smart`, `screenshot`, `ocr`)
- `open "popallinone://settings?tab=0"` (`0` General, `1` Action Bar, `2` AI & Services, `3` Plugins, `4` Selection, `5` Screen Brush, `6` History, `7` Shortcuts, `8` AI Agents)
- `open "popallinone://history"` / `open "popallinone://menubar"` / `open "popallinone://onboarding"`
- `open "popallinone://repeatocr"` (re-run OCR on the previous screen region)

## Highlights

- **Text Selection & Keyboard Summoning**:
  - Works with drag selection, double-click word, triple-click paragraph, `Shift`-extend, double-press `⌘C`, and global keyboard summon (`⌥ ⌘ P`) with `1-9`, arrow keys, `/` type-to-filter, `↩`, and `Esc`.
  - Built-in **Text Transformations** (case styles, `camelCase` / `snake_case` / `kebab-case`, CJK-Latin spacing, Simplified/Traditional Chinese conversion, blank-line cleanup, line sort/deduplicate, quotes and Markdown wrapping), `⇧`-click append copy, word/character count badge, and macOS Share sheet.
- **Interface Localization (i18n)**:
  - Full **English** (primary/fallback) and **Simplified Chinese (`zh-Hans`)** interface and plugin documentation, following macOS preferred language by default with an instant override in **Settings > General > Language**.
- **12+ Offline Smart Content Detectors**:
  - Instant local detection for **URLs & bare domains**, **emails**, **phone numbers**, **existing local paths** (Reveal in Finder), **colors** (`#HEX`, `rgb()`, `hsl()` swatch + format converter), **math expressions** (inline `= result`), **Unix timestamps & ISO dates**, **JSON** (pretty-print / replace), **JWT** (offline header/payload/expiry inspector), **Base64 & URL encoding**, **Cron expressions**, and **code snippets / stack traces**.
- **Single-Stroke Screen Brush & Redacted Screenshot Cards**:
  - `⌥ S` Screen Brush (highlight or underline text for offline character-level OCR; circle any region for a pinned screenshot card), `⌥ ⇧ S` Circle Screenshot, `⌥ ⌘ S` Highlight Text (OCR).
  - Persistent screenshot cards support multi-shot stacks, drag-and-drop export, desktop pinning, solid blackout, pixelation, red callout boxes, and one-click offline **Auto-Redact** via Apple Vision + `NSDataDetector` (fail-closed rendering; drag/export locked while editing redactions).
- **Customizable AI & Service Providers (Keychain-backed)**:
  - **OCR**: Apple Vision (isolated short-lived helper process), Multimodal Vision AI, Baidu Cloud OCR, custom HTTP REST, and local CLI (`tesseract`, `paddleocr`).
  - **Translation**: Inline popover with back-translation, side-by-side comparison, safe in-place replacement, Google Translate, AI Translation, DeepL API, and custom HTTP REST.
  - **Search**: Web URL templates + inline Search APIs (Firecrawl, Tavily, Exa, Brave, Serper, custom HTTP / SearXNG).
  - **AI Connections**: Desktop AI apps (ChatGPT, Claude, Cursor, custom web AI), local CLI tools (`claude --restricted`, `codex exec -s read-only`, custom CLI), direct SSE APIs (OpenAI-compatible, Anthropic, Gemini, local Ollama, magpie gateway), and reusable Quick Prompts.
  - **Speech (TTS) & Notes**: Offline macOS System Voices + OpenAI-compatible TTS; one-click capture and full-page web clipping to **Apple Notes, Obsidian, Notion, Logseq, Bear, and Local Markdown**.
- **Plugins (`.paio`)**:
  - One readable UTF-8 `.paio` file per plugin. Install via Finder double-click or drag-and-drop after reviewing full source and permissions.
  - Script plugins run inside a macOS `sandbox-exec` profile with explicit `permissions` (`network`, `files`, `full`) and optional Ed25519 official review signatures. See the [Plugin Developer Guide](Sources/PopAllInOneCore/Plugins/PluginGuide.md).
- **Encrypted History & End-to-End Encrypted iCloud Sync**:
  - Frame-level WAL history storage with AES-256-GCM local encryption by default, plus optional multi-Mac iCloud sync protected by PBKDF2 / recovery-key envelope encryption.

## Connecting Local AI Coding Agents (`popagent`)

In **Settings > AI Agents**, turn on **Allow Local AI Agents to Connect**, choose which capabilities to share, and click **Install**. PopAllInOne installs a shared Agent Skill (`~/.agents/skills/popallinone/SKILL.md`, symlinked for Claude Code) discovered automatically by Claude Code, Codex, Antigravity, Gemini CLI, Grok Build, Cursor, GitHub Copilot, OpenCode, and Muse Code. Desktop MCP clients without terminal access can paste the stdio MCP config from the same page.

You can also invoke the bundled helper directly:

```bash
/Applications/PopAllInOne.app/Contents/MacOS/popagent help
/Applications/PopAllInOne.app/Contents/MacOS/popagent history_search limit=1
```

Security boundaries:

- Exposes only two scopes: user screen content (history excerpts, screenshots, or interactive Screen Brush capture) and plugin management.
- History and screenshots are off by default. Every returned text snippet and image passes through mandatory `AgentPrivacy` redaction for API keys, passwords, verification codes, ID numbers, and bank cards (fail-closed on error).
- Live screen capture (`request_capture`) always prompts the user to circle a region and click **Send**; silent screenshots are never supported.
- Creating, updating, or deleting plugins always requires interactive user confirmation.

## Developer Documentation

- **[DEVELOPMENT.md](DEVELOPMENT.md)**: Architecture map, coordinate-system formulas, state machines, i18n engine, and macOS engineering invariants.
- **[AGENTS.md](AGENTS.md)**: Hard engineering constraints for contributors and AI coding agents.
- **[PLAN.md](PLAN.md)**: Product requirements and baseline engineering specification.
- **[PLUGIN_REVIEW.md](PLUGIN_REVIEW.md)**: Maintainer workflow for reviewing, signing, and publishing `.paio` plugins.
