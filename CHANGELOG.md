# Changelog

All notable changes to PopAllInOne. Versions follow [Semantic Versioning](https://semver.org/).

## 1.2.0

First public release. PopAllInOne is now free and open source under GPL-3.0.

- **Action Bar**: select text in any app to copy, translate, search, ask AI, read aloud, save a note or transform it. Works from the keyboard with ⌥⌘P.
- **Content detection**: links, email, phone numbers, paths, colors, math, timestamps, JSON, JWT, Base64, URL encoding and cron are recognised offline. On macOS 26 or later also dates, addresses, flights, parcels and units: add to Calendar, open in Maps, track or convert.
- **Screen Brush** (⌥S): highlight to extract text, circle to take a screenshot. Offline automatic redaction for phone numbers, emails, addresses, plates, cards, bank accounts, ID and passport numbers, keys and recovery phrases.
- **Your own services**: translation, search, OCR, speech, notes and AI providers, with keys in the macOS Keychain. A translation engine can have its own AI connection and model.
- **Translation window**: other languages go into your first language and that one into your second. Edit the original or type your own text, correct the detected language, and show other engines below the result, each translating every time or only when opened. Lines wrapped in a PDF are joined first.
- **Translate and Replace**: a shortcut that swaps the selected text for its translation without opening a window. Set it in Settings, next to the one for the translation window.
- **Translate Image**: puts the translation over the text of a screenshot, in the same place, on a new card.
- **Offline translation**: Apple Translation needs no key (macOS 26 or later). Local Hy-MT3 through Ollama is set up in advance, and so is local Kokoro speech.
- **Tables in screenshots**: Extract Text keeps rows and columns, so a table pastes into a spreadsheet (macOS 26 or later).
- **Web clipping**: save the page a link points to as Markdown, with its formulas, code, tables and comments. Notion entries include the screenshot.
- **Shortcuts**: translate, ask AI, save to notes, redact an image or open Screen Brush from the Shortcuts app.
- **Updates**: checks for new versions and installs them, once you allow it.
- **Plugins**: one-file `.paio` plugins with a sandbox and declared permissions, installed in one click from the [plugin directory](https://popallin.one/plugins).
- **Welcome guide**: turns on access, then lets you practise selecting and drawing on real examples. It follows the new permission steps of macOS 27.3.
- **Installer window**: drag the app into Applications; the disk carries the app's icon.
- **Local AI agents**: an opt-in bridge that lets Claude Code, Codex and others ask for a selection or a screen area.
