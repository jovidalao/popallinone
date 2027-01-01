# Changelog

All notable changes to PopAllInOne. After 1.3.0, a version is its year, its month and its number within that month: 26.12.1 is the first release of December 2026.

## Unreleased

- **Search on the bar**: Search now has its own button next to Translate, instead of waiting in •••. If you changed the order or the number of buttons, your bar stays as it is.
- **Open a folder in a terminal or coding agent**: select the path of a folder or file, or select it in Finder or File Explorer and press the shortcut for selected text. One button opens the folder in Claude Code, Codex, Claude, Cursor or your terminal, and the menu on it lists the others you have installed. It remembers the one you picked last.
- **Windows preview** for x64 and ARM64, with selection actions, Screen Brush, local OCR, redaction, translation, AI, notes, history, plugin review and opt-in local agents. Includes bilingual settings, a tray menu, first-run guide, installer and portable package. There is no public download yet.
- The Mac app now lives in `macos/`, alongside `windows/`, `web/` and `Plugins/`. Both apps and the website use the same Swift plugin validator.

## 26.12.1

- **A tighter bar**: larger icons in smaller buttons. When nothing special fits the selection, seldom used actions such as Text Transform and Share stay in ••• instead of filling the free place. PopAllInOne Settings is in that menu too.
- **You see that it worked**: light runs over the bar from the button you pressed, and a tick appears once the action is done. This also works for plugins and your own prompts.
- **Your own icons**: in Settings › Action Bar, click any action to change its icon, folder and order, and the prompt or name where it has one. More than a thousand line icons to choose from, with search.
- **Controls for reading aloud**: go back or forward by a sentence, pause, read again, drag to any place, choose a speed from 0.75× to 2× and pick a voice. The voice is remembered for each language.
- **Plugins that tell you something without a click**: a plugin can show a short line at the end of the bar, like the word count. It gets the selected text and nothing else, and it can neither keep nor send it.
- **Translate with Bob**: a new official plugin that sends the selected text or a screenshot to Bob 1.5 or later on your Mac.
- **Plugin icons that match**: the official plugins now use line icons like the rest of the bar, and the plugin guide explains how to draw one.

Fixed:

- ••• and other menus of the bar did not open over a full-screen app while the Settings window was open.
- Two copies of PopAllInOne could run at once and show two bars. A second copy now closes by itself and opens the Settings of the first.

## 1.3.0

- **AI actions that say what they do**: the AI button now reads Explain, or Explain Image on a screenshot, instead of Ask AI. Summarize, Draft Reply, Polish and the others are in its menu.
- **Edit before sending**: an AI action first shows its prompt, what goes along and which AI answers. Change it, switch to another action, or press Return. Rewriting in place still runs at once. You can turn this off in Settings › AI & Services › AI Connections.
- **Better prompts, answers in your language**: the built-in prompts are rewritten to be short and clear. Explanations and summaries come in your language, and rewrites keep the language of the text. Prompts you changed yourself stay as they are.
- **Publish a plugin**: choose Publish to the Directory in a plugin's menu, and the submission page opens with its source filled in.
- **Plugins that use AI on your Mac**: a plugin can send its prompt to a program such as Ollama, Codex or Gemini CLI, or to a desktop AI app. The answer streams into the usual panel.
- **Any way to an AI**: a script in shell, Python, AppleScript or JavaScript can answer prompts and joins your AI choices, with streaming and follow-up questions.
- **Plugins are written by AI**: copy the instructions into any AI, paste its answer, test it and install. The instructions are in English; the AI still talks to you in your language. The form for writing plugins by hand is gone.
- **Icons for plugins**: a built-in icon, the icon of an app, or a drawing of its own as an SVG.
- **Options and questions**: a plugin can have settings, such as a model or an API key kept in the Keychain, and can ask you something before it runs.
- **More results**: a plugin can pass what it found to your AI, or make a picture that opens as a screenshot card. Panels fill while a script is still running, and Stop ends it.
- **Plugins can use your AI and open pages**: a script can ask your default AI a question, open a web page and say what it is doing. Each needs its own permission, and there is a limit per run.
- **A plugin as your default AI**: choose it in the plugin's menu, and it answers wherever your AI is asked. PopAllInOne never picks one by itself.
- **Progress for plugins without a panel**: a small strip shows what a longer script is doing, with a button to stop it.
- **Narrower permissions**: a plugin can ask for one program on this Mac by its port, or for a single folder to read or to change, instead of the whole network or all your files. It can never change folders that hold programs, or the well-known settings that make another program run commands.
- **Only in the apps you name**: a plugin can limit its button to certain apps.
- **Mistakes are explained**: a plugin file with a mistake is refused with the line and the reason, and an update shows which lines changed.
- **AI agents test before they save**: a connected agent such as Claude Code can check a plugin and try it in the sandbox. If the plugin needs files or the network, you are asked first.
- **Official plugins without Python**: they now run on every Mac as it is, and Minify JSON leaves long decimals alone.
- **Plugin docs on the website**: rewritten, with tables to look things up, complete examples, and a Markdown version that an AI can read from its address.
- **Windows open where you look**: the welcome guide and the plugin review window now open in the middle of the screen, and the review window always shows its buttons, however much there is to read.

Security fixes for plugins, also relevant if you use 1.2.0:

- A script that ignores a selection of more than 64 KB no longer ends the app, and output of more than 1 MB is refused instead of replacing your text with a part of it.
- A plugin without permissions could change files that other programs keep in the shared temporary folder. That folder is now closed.
- A plugin file that another program adds or changes, even a reviewed one, is no longer loaded until you have seen its source and approved it.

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
