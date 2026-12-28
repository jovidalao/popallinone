# PopAllInOne Plugin Docs

A plugin adds a button to the Action Bar. Select text or circle a part of the screen, click the button, and your action runs.

One plugin is one plain-text file ending in `.paio`: no build step, no archive, no extra files. Anyone can read it before installing it. It can:

- Open a website or another app with the selection in the link
- Send a prompt you wrote to the user's AI, to an AI program on their Mac, or to a desktop AI app
- Add a new AI, reached in any way you can script, to every place where PopAllInOne lets you pick one
- Run a shell, Python, AppleScript or JavaScript script in a sandbox. The script can ask the user's AI, open pages and say what it is doing
- Show the result, replace the selection, copy it, hand it to AI, or open it as a picture
- Show a short fact about the selection at the end of the bar, without a click
- Have its own icon, its own settings, and a question to ask before it runs

This guide is for PopAllInOne 1.3.0 and later.

## Start

### Let an AI Write It

You do not have to write plugins by hand.

1. In **Settings > Plugins**, click **Copy Instructions for Your AI**. Paste them into any AI and say what you want. An AI that can open web pages only needs the address `https://popallin.one/plugins/guide.md`.
2. Copy its answer and click **Paste the AI's Answer**. You see what the plugin can access, and can test it.
3. If something is wrong, click **Copy for AI to Change**. That copies the source and the test result, so you only add what should change.
4. Click **Save**, read the summary, and install.

An AI agent on your Mac, such as Claude Code or Codex, can do all of this itself once it is connected under **Settings > AI Agents**, including the test. You still approve every change.

### Instructions for the AI

If you are an AI and someone asks you for a plugin:

- Ask first if something is unclear and would change the approach.
- Put the complete file in one code block that starts with `paio 1`. If the file itself contains three backticks, put four around it. Use only fields described in this guide.
- [Pick the simplest action](#pick-the-right-action) that does the job. If none fits, a script may do it in any way, including a completely new way to reach an AI.
- Use what macOS includes. It has no Python, so prefer `--- shell` and `--- javascript`, unless the user has Python or the job needs it.
- Declare only the `permissions` it needs, and say in `description` where the content is sent.
- After the code block, say in a sentence or two what has to be installed or filled in. Then tell the user to copy your answer and click **Paste the AI's Answer** in Settings > Plugins.
- If you are connected to PopAllInOne through `popagent`, find mistakes with `plugin_check`, run the plugin with `plugin_test`, and save it with `plugin_save` when it works. The user confirms it in a window.
- If you are not connected but can run commands, save the plugin as a `.paio` file and `open` it. PopAllInOne then shows it to the user for review. Do not write into PopAllInOne's own folder: a file that appears there is not used before the user has reviewed it.

### A First Plugin

Save this as `github-search.paio`:

```paio
paio 1
id: github-search
name: GitHub Search
description: Search GitHub for the selected words
author: Your Name
version: 1.0.0
icon: kubai:search

--- open
https://github.com/search?q={text}
```

Double-click the file, click **Install**, then select a word in any app.

### Pick the Right Action

Use the first one that does the job. It will be shorter, safer and quicker to review.

| To do this | Use |
| --- | --- |
| Open a page or an app | [`--- open`](#open-a-link) |
| Ask the user's AI | [`--- ai`](#ask-ai) |
| Ask a particular AI program or app | [`--- ai` with `command` or `app`](#use-an-ai-program-on-this-mac) |
| Compute or convert something, or call an API | [`--- shell`, `--- python`, `--- applescript` or `--- javascript`](#run-a-script) |
| Reach an AI in a way that PopAllInOne does not know | [One of these scripts with `provides: ai`](#connect-any-other-ai) |

### File Structure

```text
paio 1                     the format version, always the first line
name: My Plugin            fields, one "field: value" per line
# a comment

--- icon                   optional: an SVG drawing
<svg viewBox="0 0 24 24">...</svg>

--- ai                     the action: open, ai, shell, python, applescript or javascript
Everything below this line, to the end of the file, is the URL, the prompt or the script.
```

- UTF-8, at most 64 KB. The action is used exactly as written, with nothing to escape or indent.
- Each field appears once, on one line, without quotes around the value.
- One action per file.
- Nothing is guessed or skipped. A misspelled field, an unknown permission or a placeholder that nothing fills in is refused, and every mistake is listed with its line. So are invisible and text-direction control characters.

## Actions

### Open a Link

`--- open` takes one URL. Links of other apps work too, such as `obsidian://search?query={text}`, and are pointed out when the plugin is installed. `javascript:`, `data:`, `file:` and `vbscript:` are refused.

Values such as `{text}` are filled in and percent-encoded. See [Placeholders](#placeholders).

### Ask AI

`--- ai` takes a prompt. By default it goes to the AI the user chose in Settings, and the answer streams into a panel where they can ask further. With `when: image`, the screenshot is attached. Unless they turned it off, users see the prompt and can edit it before it is sent, so write it in plain words.

```paio
paio 1
id: key-takeaways
name: Key Takeaways
description: Ask your AI for the main points of a passage or screenshot
author: Your Name
version: 1.0.0
icon: kubai:sparkles
when: text, image

--- ai
List the conclusions and action items below in at most five short bullet points.

{text}
```

With `output: replace` the answer replaces the selection, after a look at the changes. Where the text cannot be changed, it opens in the panel.

### Use an AI Program on This Mac

Add `command` to an `ai` plugin, and a program on the user's Mac answers the prompt instead. Its output streams into the same panel, with retry and follow-up questions.

```paio
paio 1
id: explain-with-ollama
name: Explain Offline
description: Explain the selection with a local Ollama model. Nothing leaves this Mac.
author: Your Name
version: 1.0.0
homepage: https://ollama.com
icon: kubai:lightbulb
command: ollama run {option.model} {prompt}
provides: ai
option.model: choice "Model" Llama 3.2 = llama3.2 | Qwen 3 = qwen3 | Gemma 3 = gemma3
permissions: localhost:11434

--- ai
Explain this in plain words, in the language it is written in:

{text}
```

How `command` is read:

- The first word is the name of the program, found like in Terminal, or its full path. `~/` works.
- Each word is one argument. Quotes keep words together. There is no shell, so `|`, `>`, `$HOME` and `*` mean nothing special.
- `{prompt}` becomes one argument, whatever it contains. Without `{prompt}`, the prompt goes to the program's standard input, which is better for very long text.
- `{image}` becomes the path of the screenshot. Without a screenshot, the argument and the flag before it are left out, so `--image {image}` is safe.
- `{option.key}` and `{ask}` work here too. `{text}` belongs in the prompt.
- Shells and interpreters such as `sh`, `python` or `node` cannot be started this way. Write a script plugin instead, so that the code can be read.

Starting points. Check the program's own help, because flags change:

| Program | `command` | `permissions` |
| --- | --- | --- |
| Ollama | `ollama run llama3.2 {prompt}` | `localhost:11434` |
| Codex | `codex exec --ephemeral --skip-git-repo-check --sandbox read-only {prompt}` | `network, write:~/.codex` |
| Gemini CLI | `gemini -p {prompt}` | `network, write:~/.gemini` |
| llm | `llm {prompt}` | `network, write:~/Library/Application Support/io.datasette.llm` |
| Claude Code | `claude -p --no-session-persistence {prompt}` | `full`, because it keeps its sign-in in the Keychain, which the sandbox never opens |

These programs need `write:` for their own folder, because they renew their sign-in or keep a log there. Without it, a program can lose its sign-in.

`provides: ai` adds the program to the menus where the user picks an AI, for their own questions and for other prompts. It must then work without `{ask}` in `command`. The plugin never becomes the default AI by itself. The user can choose it with **Use as Default AI** in the plugin's menu.

`output: terminal` opens the program in Terminal instead, for a conversation there. It needs `{prompt}` in `command` and `permissions: full`.

To use a desktop app instead, write `app` with its bundle ID, such as `app: com.openai.chat`. The prompt is pasted there and sent. Only apps listed under Settings > AI & Services work. `command` and `app` cannot be combined.

### Connect Any Other AI

A script with `provides: ai` is an AI of its own. It gets a prompt, reaches a model however it likes, and prints the answer: through a web API, a local server such as LM Studio, a shortcut, or another app controlled with AppleScript. It appears in the same menus, streams into the same panel, and takes follow-up questions.

Besides the [values every script gets](#values-for-scripts), it can read:

- `POP_PROMPT`: the complete prompt. After a follow-up question, everything said before is included. Also on standard input.
- `POP_MESSAGES_PATH`: a JSON file with the conversation as `[{"role": "user", "content": "..."}, {"role": "assistant", "content": "..."}]`, which most AI services accept as it is.
- `POP_MESSAGE`, `POP_SESSION_ID` and `POP_TURN`: for a program that [remembers the conversation itself](#programs-that-remember-the-conversation).

Rules:

- Answer `POP_PROMPT`, not `POP_TEXT`. The prompt already contains the selection.
- Print each piece as it arrives and flush it, so that the answer appears while it is written.
- Print only the answer. Errors go to standard error, with an exit code other than 0.
- With `when: text, image` it is offered for screenshots too. The picture is at `POP_IMAGE_PATH`.
- `output` is `panel`, or `replace` to put the answer of the plugin's own button in place of the selection.
- The plugin's own button asks the selection itself. Who only wants the AI in the menus can hide the button in Settings > Action Bar.
- Nothing is asked when it is picked from a menu, so `POP_ASK` is empty there.

```paio
paio 1
id: my-ai-service
name: My AI Service
description: Send questions and the selection to the OpenAI-compatible service at the address you enter
author: Your Name
version: 1.0.0
icon: kubai:bot
provides: ai
option.url: text "Address" https://api.openai.com/v1
option.model: text "Model"
option.key: secret optional "API key"
permissions: network

--- shell
setopt pipefail
jq '{model: env.POP_OPTION_MODEL, messages: ., stream: true}' "$POP_MESSAGES_PATH" |
  curl -sSN --fail-with-body --json @- -H @<(print -r "Authorization: Bearer $POP_OPTION_KEY") "${POP_OPTION_URL%/}/chat/completions" |
  jq --unbuffered -Rrj '
    if startswith("data: {") then .[6:] | fromjson | .choices[0].delta.content // empty
    elif startswith("data:") or . == "" then empty
    else stderr | empty end  # what went wrong
  '
```

`-H @<(...)` keeps the key out of the list of running programs, which every program on the Mac can read.

The same with AppleScript. This one hands the prompt to a shortcut, which can use any model that Shortcuts can. Controlling another app needs `permissions: full`:

```text
paio 1
id: ask-a-shortcut
name: Ask My Shortcut
description: Hand the prompt to one of your shortcuts and show what it returns
author: Your Name
version: 1.0.0
icon: kubai:zap
provides: ai
option.shortcut: text "Name of the shortcut"
permissions: full

--- applescript
set thePrompt to do shell script "printenv POP_PROMPT"
set theShortcut to do shell script "printenv POP_OPTION_SHORTCUT"
tell application "Shortcuts Events"
    return (run shortcut theShortcut with input thePrompt) as text
end tell
```

An AI app without scripting support can be driven through `System Events`. That breaks easily when the app changes, so prefer an API, a command line or `app`.

### Programs That Remember the Conversation

Some programs keep a conversation themselves and only want the next question. `POP_SESSION_ID` is a UUID that stays the same while a conversation goes on, and `POP_TURN` counts its questions.

- When `POP_TURN` is `1`, start a new conversation with `POP_PROMPT`. It contains everything said before, perhaps to another AI.
- After that, continue the conversation and send only `POP_MESSAGE`, the newest question.

```text
paio 1
id: claude-code
name: Claude Code
description: Ask Claude Code on this Mac, which sends the content to Anthropic
author: Your Name
version: 1.0.0
icon: kubai:bot
provides: ai
permissions: full

--- shell
cd "$POP_DATA"  # every run starts in a new folder, and many programs file conversations by folder
if (( POP_TURN == 1 )); then
  claude -p --session-id "$POP_SESSION_ID"  # reads the prompt from standard input
else
  print -r -- "$POP_MESSAGE" | claude -p --resume "$POP_SESSION_ID"
fi
```

### Run a Script

| Action | Runs in |
| --- | --- |
| `--- shell` | `/bin/zsh` |
| `--- python` | The user's Python 3. macOS does not include it |
| `--- applescript` | AppleScript |
| `--- javascript` | JavaScript for Automation, which is not Node.js |

For anything else, such as Node.js, Ruby or Swift, start it from `--- shell` with the code in a here-document, as in `node <<'END'`. Say in `description` what has to be installed.

- **Input:** the selection is in the environment variable `POP_TEXT` and on standard input. A variable holds up to about 900 KB, standard input a text of any length. See [Values for Scripts](#values-for-scripts) for the rest.
- **Result:** print it. [`output`](#output) decides what happens with it. More than 1 MB is an error, and nothing is used.
- **Problems:** print a sentence to standard error and exit with a code other than 0. The user sees that sentence, and nothing is replaced or copied.
- **Limits:** a script runs in a [sandbox](#sandbox-and-permissions) and is stopped after 30 seconds, unless you set `timeout`.

```paio
paio 1
id: deepl-translate
name: DeepL Free
description: Send the selection to api-free.deepl.com and show the translation
author: Your Name
version: 1.0.0
homepage: https://www.deepl.com/pro-api
icon: kubai:languages
option.key: secret "DeepL API key"
option.target: choice "Translate into" English = EN-US | German = DE | Japanese = JA
permissions: network
output: panel

--- shell
setopt pipefail
curl -sS --fail -m 20 -H @<(print -r "Authorization: DeepL-Auth-Key $POP_OPTION_KEY") \
  --data-urlencode "text=$POP_TEXT" --data-urlencode "target_lang=$POP_OPTION_TARGET" \
  https://api-free.deepl.com/v2/translate | jq -r '.translations[0].text'
```

`jq`, which reads and writes JSON, comes with macOS 15 and later.

JavaScript is a good choice for working on text. Its last line, or what `run()` returns, is the output:

```paio
paio 1
id: sort-lines
name: Sort Lines
description: Put the selected lines into alphabetical order
author: Your Name
version: 1.0.0
icon: kubai:list
editable: true
output: replace

--- javascript
const input = $.NSFileHandle.fileHandleWithStandardInput.readDataToEndOfFile
const text = $.NSString.alloc.initWithDataEncoding(input, $.NSUTF8StringEncoding).js
text.split("\n").sort(new Intl.Collator().compare).join("\n")
```

- Other values: `$.NSProcessInfo.processInfo.environment.objectForKey("POP_ASK").js`.
- To stop with a message: `ObjC.import("stdlib")`, then `console.log("Select at least two lines"); $.exit(1)`. `console.log` writes to standard error.

In AppleScript, read a value with `do shell script "printenv POP_TEXT"`; `system attribute` garbles everything but plain English letters.

The user's own environment is not passed on, so an API key from `~/.zshrc` is not there. Use a [`secret` option](#options-and-questions).

Write scripts that survive any selection:

- The selection can come from any web page. Always quote it, `"$POP_TEXT"`, and never pass it to `eval`, `exec` or a command built from text.
- Put `--` before it in a command, so that a selection starting with a dash is not read as a flag.
- Use what macOS has. Not everyone has Homebrew, Python or your packages.

### Use AI and Open Pages from a Script

Every script can call `pop`, a small program that PopAllInOne provides while the script runs:

| Command | What it does | Permission |
| --- | --- | --- |
| `pop status "Reading the page"` | Shows one line about what the script is doing, while the user waits | None |
| `pop ask "Is this true? $POP_TEXT"` | Asks the user's AI and prints the answer | `ai` |
| `pop ask --image FILE "What is this?"` | The same about a PNG or JPEG | `ai` |
| `pop open "https://example.com"` | Opens a page in the browser. Only `http` and `https` | `links` |

```paio
paio 1
id: explain-in-context
name: Explain in Context
description: Load the web page you selected from, and let your AI explain the passage with the whole page in mind
author: Your Name
version: 1.0.0
icon: kubai:book-open
permissions: page, network, ai
output: panel

--- shell
setopt pipefail
[[ -n $POP_PAGE_URL ]] || { echo "Select something on a web page first" >&2; exit 1 }
pop status "Reading $POP_PAGE_TITLE"
page=$(curl -sSL --fail -m 20 -- "$POP_PAGE_URL" |
  textutil -stdin -stdout -format html -inputencoding UTF-8 -convert txt 2>/dev/null) || exit 1
pop ask "Explain this passage to someone who has not read the page:

$POP_TEXT

The page:

${page:0:30000}"
```

- `pop ask` waits for the complete answer. Keep it in a variable, `answer=$(pop ask "...")`, to go on with it, or leave it as the last line, as here. Without a question after `ask`, it reads the question from standard input.
- The answer comes from the user's default AI, or, if that is an app or a website, from the first AI that can answer in the background.
- A script can ask 5 times and open 3 pages per run. If `pop` cannot do something, it says why on standard error and exits with a code other than 0.
- `pop` is an ordinary program, so it works from every language: `do shell script "pop ask " & quoted form of theQuestion` in AppleScript, `subprocess.run(["pop", "ask", question], capture_output=True, text=True)` in Python.
- A plugin with `provides: ai` cannot use `pop ask`, because it may be the AI that is asked.

To only send one prompt to the user's AI, use [`--- ai`](#ask-ai), or a script with `output: ai`. There the user can go on asking.

## Details

### Icons

All buttons of the bar are line icons in one color. A plugin should look as if it had always been there:

1. **Use `kubai:` whenever a name fits.** Show what the plugin does, not whose plugin it is: `kubai:languages` for a translator, `kubai:send` for sending text to another app.
2. **Draw your own only if nothing fits**, for example when people know the service by its symbol. Reduce it to one simple shape of lines, on a 24 × 24 grid: `stroke-width="2"`, round caps and joins, `stroke="currentColor"`, `fill="none"`, everything between 2 and 22. No background, no letters, no second color.
3. **Avoid `app:`, `symbol:` and letters.** The icon of an app is a colored tile that stands out from the rest of the bar, and is missing on a Mac without that app. SF Symbols and letters have other line widths.

Check it at the size of the bar, about 17 points: if it is hard to make out, remove details. Users can pick another icon for any button in Settings > Action Bar.

| Write | You get |
| --- | --- |
| `icon: kubai:search` | A built-in line icon, see below |
| `icon: symbol:globe` | An SF Symbol |
| `icon: app:com.apple.Notes` | The icon of an app on the user's Mac, by bundle ID. If the app is missing, a puzzle piece |
| `icon: Aa` | One to three characters |
| An `--- icon` section, without the field `icon` | Your own drawing as an SVG |

Useful built-in names: `search`, `globe`, `sparkles`, `bot`, `brain`, `terminal`, `code`, `braces`, `file-text`, `image`, `languages`, `pencil`, `wand`, `quote`, `link`, `mail`, `calendar`, `clock`, `calculator`, `ruler`, `palette`, `map-pin`, `phone`, `music`, `mic`, `video`, `book-open`, `bookmark`, `clipboard-list`, `download`, `send`, `share`, `database`, `server`, `cpu`, `key`, `lock`, `shield-check`, `zap`, `package`, `puzzle`, `lightbulb`, `star`, `heart`, `circle-check`, `trash`. The app says so if a name does not exist.

```paio
paio 1
id: shout
name: Shout
description: Copy the selected text in capital letters
author: Your Name
version: 1.0.0
output: copy

--- icon
<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">
  <path d="M4 10v4h4l6 4V6l-6 4z"/>
  <path d="M18 9a4 4 0 0 1 0 6"/>
</svg>

--- shell
print -r -- "${(U)POP_TEXT}"
```

Rules for the drawing:

- At most 8 KB, one `<svg>` with a `viewBox`.
- Shapes only: `path`, `circle`, `ellipse`, `rect`, `line`, `polyline`, `polygon`, `g`, `title`. No text, pictures, gradients, `style`, scripts or links.
- With `currentColor` or black, the icon takes the color of the bar in light and dark mode. With other colors, it is drawn as it is, which does not suit the bar.
- When exporting from a design tool, choose presentation attributes instead of CSS and turn text into outlines.

### When the Button Appears

`when` lists what the plugin works on, separated by commas. The default is `text`. With a kind of text, the button shows up only for that kind and moves to the front of the bar.

| `when` | Matches |
| --- | --- |
| `text` | Any text |
| `image` | A screenshot taken with Screen Brush |
| `url` | A web address |
| `email` | An email address |
| `phone` | A phone number |
| `path` | A file or folder that exists on this Mac |
| `color` | `#HEX`, `rgb()` or `hsl()` |
| `time` | A Unix timestamp or ISO 8601 date |
| `math` | An arithmetic expression |
| `json` | A JSON object or array |
| `jwt` | A JSON Web Token |
| `base64` | Base64 text |
| `urlencoded` | Percent-encoded text |
| `cron` | A cron schedule with five fields |
| `command` | A terminal command |
| `code` | Source code or a stack trace |
| `word` | A single word |

`when: url, image` means addresses and screenshots. Do not mix `text` with a kind of text, because `text` already covers everything. Kinds the user turned off in Settings do not trigger.

Three more filters:

- `match`: a regular expression tried on the first 2,000 characters, such as `^PROJ-\d+$`.
- `editable: true`: only where the text can be changed.
- `apps: com.apple.Safari, com.google.Chrome`: only in these apps, by bundle ID.

### Options and Questions

An option is a setting of your plugin. The user fills it in after installing and can change it from the plugin's menu.

- `option.model: choice "Model" Small = llama3.2 | Large = llama3.3:70b`: a menu. Write `label = value`, or only the value. The first one is the default.
- `option.language: text "Language" English`: a text field with a default. Without a default the user has to fill it in before the first run.
- `option.api_key: secret "API key"`: kept in the Keychain and never synced. Only scripts can read it.
- `option.note: text optional "Note"`: may stay empty. Also `secret optional`. In `command`, an empty value is left out together with the flag before it.

A key is lowercase letters, digits and `_`. A plugin can have up to 12 options.

`ask` puts one question before every run, written the same way: `ask: text "What should change?"` or `ask: choice "Tone" Friendly | Formal`.

```paio
paio 1
id: rewrite-in-tone
name: Change Tone
description: Ask your AI to rewrite the selection in the tone you pick
author: Your Name
version: 1.0.0
icon: kubai:pencil
editable: true
ask: choice "Tone" Friendly | Formal | Shorter = much shorter, keeping every fact
option.language: text "Language" the language of the text
output: replace

--- ai
Rewrite the text below. Tone: {ask}. Write in {option.language}. Return only the new text.

{text}
```

Values stay on this Mac. They are not part of the file, are not exported with it and are not synced. When a plugin is updated, the user decides whether the new version gets them. Only between two officially reviewed versions they are kept without asking.

### Output

| `output` | What happens with the result | Works with |
| --- | --- | --- |
| `toast` | A short message. The default for scripts | Scripts |
| `panel` | A panel that shows Markdown, filled while the script prints. The default for `ai` and `provides: ai` | Scripts, `ai` |
| `replace` | Replaces the selection. If it changed in the meantime, a script's result is copied instead | Scripts, `ai` without `app` |
| `copy` | Copies the result | Scripts |
| `badge` | Runs by itself with every selection and shows its first line at the end of the bar, see [below](#show-something-on-the-bar) | Scripts |
| `ai` | Sends the result to the user's AI. Print the complete prompt. Good for collecting something first, such as the text of a page | Scripts |
| `image` | Opens the PNG or JPEG you wrote to `$POP_OUTPUT_IMAGE` as a screenshot card, up to 40 MB | Scripts |
| `none` | Nothing | Scripts |
| `terminal` | Opens the program in Terminal | `ai` with `command` |

A script with `provides: ai` has only `panel` and `replace`. `open` has no output.

```paio
paio 1
id: half-size
name: Half Size
description: Make a copy of the screenshot at half its size
author: Your Name
version: 1.0.0
icon: kubai:image
when: image
output: image

--- shell
width=$(sips -g pixelWidth "$POP_IMAGE_PATH" | awk '/pixelWidth/ { print $2 }')
sips -s format png --resampleWidth $((width / 2)) "$POP_IMAGE_PATH" --out "$POP_OUTPUT_IMAGE" >/dev/null
```

### Show Something on the Bar

With `output: badge` a plugin has no button. Its script runs by itself whenever text is selected, and the first line it prints appears at the end of the bar, like the word count. A click copies everything it printed. This needs PopAllInOne 26.12.1 or later, so say so with `minAppVersion`.

```paio
paio 1
id: reading-time
name: Reading Time
description: Show how long the selected text takes to read
author: Your Name
version: 1.0.0
minAppVersion: 26.12.1
icon: kubai:clock
output: badge

--- shell
words=$(wc -w)
(( words < 100 )) || print "$(( (words + 100) / 200 )) min read"
```

- **It gets the text and nothing else.** It sees every selection, passwords too, so `permissions`, `ask`, `timeout` and `secret` options are refused, and `$POP_DATA` is emptied after every run. Other options need a default value or `optional`.
- **It is stopped** after 3 seconds, or as soon as the bar closes. The bar does not wait for it.
- **Print nothing when there is nothing to say**, and nothing is shown. If the script fails, nothing is shown either; use Test to see why.
- **Keep the first line short.** After 24 characters it ends in "…". Put details on the lines below, for the copy.
- `when`, `match`, `editable` and `apps` decide when it runs, as for a button, but it works only with text. Text recognized with Screen Brush has no badges.
- The bar has room for two. Plugins for a specific kind of text come first.

### Sandbox and Permissions

Scripts and programs run in a macOS sandbox. Without permissions they can use `$TMPDIR` and `$POP_DATA`, read system files and their own program files, and nothing else: no network, no personal files, no control over other apps, no clipboard, no Keychain.

Ask for more with `permissions`, separated by commas. Every permission is shown when the plugin is installed.

| Permission | Allows |
| --- | --- |
| `localhost:11434` | The program on this Mac that listens on this port, here Ollama. LM Studio uses `localhost:1234` |
| `localhost` | Every program on this Mac that listens on a port. Some of them, such as a proxy, lead to the internet, so name the port if you know it |
| `network` | Any address. Unix sockets stay closed |
| `~/Notes` | Read one folder or file in the home folder, also with spaces as in `~/Library/Application Support/Foo`. Name the narrowest one |
| `write:~/Notes` | Read and change it |
| `files` | Read and change Desktop, Documents, Downloads, Pictures, Movies, Music and external drives |
| `ai` | [`pop ask`](#use-ai-and-open-pages-from-a-script) |
| `links` | [`pop open`](#use-ai-and-open-pages-from-a-script) |
| `page` | The title and the address of the web page the selection is on, in `POP_PAGE_TITLE` and `POP_PAGE_URL`. Both are empty when there is none |
| `full` | No sandbox. Only for controlling other apps, or for programs that need the Keychain. Such a plugin rarely enters the directory |

Places that hold keys or start programs, such as `~/.ssh`, `~/.zshrc`, `~/Library/LaunchAgents` or a browser's data, are refused. Folders with programs, such as `~/.local/bin`, can be read but never changed. In another program's own folder, the same goes for what makes it run commands, such as `config.toml`, `hooks` or `skills`.

```paio
paio 1
id: check-http-status
name: Check HTTP Status
description: Request the selected address and show its HTTP status
author: Your Name
version: 1.0.0
icon: kubai:globe
when: url
permissions: network

--- shell
curl -sS -I -o /dev/null -m 10 -w 'HTTP %{http_code}' -- "$POP_TEXT"
```

## Reference

### All Fields

Only `name` is needed for a plugin of your own. To [publish](#share-and-publish) one, fill in `id`, `description`, `author` and `version` too.

| Field | Value |
| --- | --- |
| `name` | The label in menus and tooltips |
| `id` | 3 to 40 lowercase letters, digits and hyphens. Never change it: a file with the same `id` updates the installed plugin |
| `description` | One line on what it does and where the selection goes |
| `author` | A name or handle, such as `@yourname` |
| `version` | Three numbers, such as `1.0.0` |
| `homepage` | An `https://` address. For a plugin that starts a program, link to where to get it |
| `category` | A label for the directory |
| `minAppVersion` | The oldest PopAllInOne version it works with |
| `icon` | See [Icons](#icons) |
| `when`, `match`, `editable`, `apps` | See [When the Button Appears](#when-the-button-appears) |
| `output` | See [Output](#output) |
| `command`, `app` | Who answers the prompt. See [Use an AI Program on This Mac](#use-an-ai-program-on-this-mac) |
| `provides` | `ai` adds the plugin to the AI menus. See [Connect Any Other AI](#connect-any-other-ai) |
| `option.<key>`, `ask` | See [Options and Questions](#options-and-questions) |
| `permissions` | See [Sandbox and Permissions](#sandbox-and-permissions) |
| `timeout` | Seconds until it is stopped, 5 to 600. The default is 30 for scripts, and 300 for anything that answers prompts or uses `pop ask` |

### Placeholders

These work in an `open` link and in an `ai` prompt. They are all filled in at once, so a selection that contains `{ask}` stays as it is.

| Placeholder | Becomes |
| --- | --- |
| `{text}` | The selection. An `ai` prompt without it gets the selection added at the end |
| `{option.key}` | The value of an option |
| `{ask}` | The answer to the question |
| `{app}` | The name of the app the selection came from |
| `{date}` | Today, such as `2027-01-31` |

In a link, every value is percent-encoded. An option may also be the host name, as in `https://{option.site}/browse/{text}`; the selection and the answer may not.

`{prompt}` and `{image}` work only in [`command`](#use-an-ai-program-on-this-mac). Scripts do not use placeholders. They read environment variables, so that a selection can never become code.

### Values for Scripts

| Environment variable | Contains |
| --- | --- |
| `POP_TEXT` | The selection. Also on standard input |
| `POP_IMAGE_PATH` | The screenshot as a PNG file. Also the first argument |
| `POP_OPTION_MODEL` | The value of `option.model`, and the same for every other option |
| `POP_ASK` | The answer to `ask` |
| `POP_OUTPUT_IMAGE` | Where to write a picture for `output: image` |
| `POP_DATA` | A folder that is kept between runs and deleted with the plugin. With `output: badge` it is emptied after every run |
| `TMPDIR` | A folder that is deleted after the run |
| `POP_APP` | The name of the app the selection came from |
| `POP_APP_ID` | Its bundle ID |
| `POP_IS_EDITABLE` | `1` if the text can be changed there, otherwise `0` |
| `POP_PAGE_TITLE`, `POP_PAGE_URL` | Only with `permissions: page`: the web page the selection is on |
| `POP_PROMPT` | Only with `provides: ai`: the complete prompt. It takes the place of `POP_TEXT` on standard input |
| `POP_MESSAGES_PATH` | Only with `provides: ai`: a JSON file with the conversation |
| `POP_MESSAGE` | Only with `provides: ai`: the newest question alone |
| `POP_SESSION_ID`, `POP_TURN` | Only with `provides: ai`: which conversation this is, and which question in it, starting with `1` |

## Finish

### Test and Fix

Click **Paste the AI's Answer** or **Edit** next to an installed plugin, and use **Test** at the bottom. It runs the same code in the same sandbox as the Action Bar, shows how long it took, and can be stopped.

- A plain `ai` prompt is shown but not sent. A script or a program in `command` really runs, and may use up your quota at an AI service. So does `pop ask`. Pages from `pop open` are only listed.
- For a plugin with `provides: ai`, the test text is the prompt.
- A question is not asked; its default stands in.
- Until you install a version, it has its own option values. It never gets the keys you saved for the installed one.

An AI agent connected through `popagent` tests with `plugin_test`. That runs the same code in the same sandbox, but it gets no saved keys, `$POP_DATA` starts empty, and `pop ask` returns an answer that the agent writes. A plugin with `permissions: full` can only be tested in the app.

Try normal text, nothing, a very long text, and text with quotes, backticks, `$(...)`, accents and emoji.

| You see | Reason and fix |
| --- | --- |
| `Operation not permitted` | The sandbox stopped it. Write to `$TMPDIR` or `$POP_DATA`, or declare the folder |
| `Could not resolve host` | `permissions: network` is missing. For an address on this Mac, declare its port, such as `localhost:1234` |
| "needs Python 3" | Write it for `--- shell` or `--- javascript`, or install Python with `xcode-select --install` |
| "needs the program ..., which was not found" | It is not installed, or not in the `PATH` of the user's login shell. Test with `command -v name` in Terminal, or write the full path |
| It works in Terminal, but here it says you are not signed in | The program keeps its sign-in in a folder you have not declared, or in the Keychain, which needs `full` |
| The button does not appear | Check `when`, `match`, `editable` and `apps`, and that the plugin is on in Settings > Action Bar |

From a terminal, in a copy of the source code:

```bash
swift run paio check my-plugin.paio
```

PopClip snippets that start with `# popclip` can be pasted like an AI's answer and are converted. Make sure you may reuse them.

### Share and Publish

**Export** in the plugin's menu saves the `.paio` file. Whoever gets it double-clicks it, reads what it may do, and installs it. Your option values are not in it.

To list a plugin in the [directory](https://popallin.one/plugins), choose **Publish to the Directory** in its menu. The [submit page](https://popallin.one/plugins/submit) opens with the source filled in; sign in and submit it. The plugin must pass the check that the app shows below the source:

- `id`, `name`, `description`, `author` and `version` are filled in
- Links use `https`, and neither the selection nor the answer is part of the host name

Then a person reads it:

- The description says where the selection is sent, and which program has to be installed
- It asks for no more permissions than it needs
- The code is readable: nothing encoded, nothing downloaded and run
- It does not let an AI program act without asking, for example with `--yolo`
- Name and icon do not pretend to be another product

A reviewed plugin gets a signature line at the end and is shown as **Officially Reviewed**. Changing even one character makes the signature invalid, so edit your own copy without that line and raise the `version` for an update.
