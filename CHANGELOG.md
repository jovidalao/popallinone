# Changelog

All notable changes to PopAllInOne. Versions follow [Semantic Versioning](https://semver.org/).

## 1.2.0

First public release. PopAllInOne is now free and open source under GPL-3.0.

- **Action Bar**: select text in any app to copy, translate, search, ask AI, read aloud, save a note or transform it. Works from the keyboard with ⌥⌘P.
- **Ask about a selection**: type your own question and it goes, with the text, to an AI app on your Mac or to the AI you connected. Retry, ask again or switch AI in the answer.
- **Fix and rewrite in place**: proofread, polish or shorten text where you are typing. Shown only where the text can be changed, and ⌘Z takes it back.
- **Spelling**: a misspelled English word in a text field gets its correction on the bar, offline.
- **Copy keeps formatting**: links, bold and tables survive. ⌥-click, or Copy as Plain Text, for the words only.
- **Content detection**: links, email, phone numbers, paths, colors, math, timestamps, JSON, JWT, Base64, URL encoding and cron are recognised offline. On macOS 26 or later also dates, addresses, flights, parcels and units: add to Calendar, open in Maps, track or convert.
- **Screen Brush** (⌥S): highlight to extract text, circle to take a screenshot. Offline automatic redaction for phone numbers, emails, addresses, plates, cards, bank accounts, ID and passport numbers, keys and recovery phrases.
- **Annotate a screenshot**: arrows, boxes, text, numbers, mosaic and solid masks in a window of its own. After circling, arrow keys move the frame and ⌘C copies.
- **Your own services**: translation, search, OCR, speech, notes and AI providers, with keys in the macOS Keychain. A translation engine can have its own AI connection and model.
- **Translation window**: other languages go into your first language and that one into your second. Edit the original or type your own text, correct the detected language, and show other engines below the result: each translates once you open it, and stays open next time. Lines wrapped in a PDF are joined first.
- **Translate and Replace**: a shortcut that swaps the selected text for its translation without opening a window. Set it in Settings, next to the one for the translation window.
- **Translate Image**: puts the translation over the text of a screenshot, in the same place, on a new card.
- **Reading aloud**: a small strip with pause, speed and stop.
- **Room for other toolbars**: when an app or a website shows its own toolbar for selected text, the bar moves to the other side, and starts there next time. To choose the place yourself, drag the bar by •••: each app and website remembers its own.
- **Quiet websites**: turn the bar off for one website from •••, and the rest of the browser keeps it.
- **Links**: open in the browser they were selected in, several at once if you like.
- **iCloud sync**: settings, plugins and history on all your Macs, end-to-end encrypted. iCloud Keychain carries the key, so there is nothing to write down.
- **Offline translation**: Apple Translation needs no key (macOS 26 or later). Local Hy-MT3 through Ollama is set up in advance, and so is local Kokoro speech.
- **Tables in screenshots**: Extract Text keeps rows and columns, so a table pastes into a spreadsheet (macOS 26 or later).
- **Web clipping**: save the page a link points to as Markdown, with its formulas, code, tables and comments. Notion entries include the screenshot.
- **Shortcuts**: translate, ask AI, save to notes, redact an image or open Screen Brush from the Shortcuts app.
- **Updates**: checks for new versions and installs them, once you allow it.
- **Plugins**: one-file `.paio` plugins with a sandbox and declared permissions, installed in one click from the [plugin directory](https://popallin.one/plugins). Tells you when an installed one has an update or was taken down.
- **Welcome guide**: shows selecting and Screen Brush in short animations, then helps you turn on access. It follows the new permission steps of macOS 27.3.
- **Installer window**: drag the app into Applications; the disk carries the app's icon.
- **Local AI agents**: an opt-in bridge that lets Claude Code, Codex and others ask for a selection or a screen area. Before they read your history, you are asked in a window; a yes lasts one hour.
