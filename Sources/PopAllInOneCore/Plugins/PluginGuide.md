# PopAllInOne Plugin Developer Guide

A plugin adds a custom button to the Action Bar. Select text or capture a region on screen, click the button, and run your action.

Each plugin is a single UTF-8 plain-text file ending in `.paio`. One file holds one plugin, with no zip archive or sidecar assets. Double-clicking a `.paio` file opens a full source and permission review window before installing it into PopAllInOne.

## Build One in Five Minutes

Create a plain-text file named `github-search.paio`:

```paio
paio 1
id: github-search
name: GitHub Search
description: Search selected keywords or symbols on GitHub
author: Your Name
version: 1.0.0
icon: kubai:search

--- open
https://github.com/search?q={text}
```

Double-click the file, click **Install**, and select any word in macOS to try it out.

In **Settings > Plugins > Plugin Development**, open Examples or Blank Plugin. Edit the form or source code, then use **Test** at the bottom of the editor. Review the source and permissions before saving.

## File Structure

Every `.paio` file has three parts:

1. Header line `paio 1`: declares a PopAllInOne plugin using format version `1`.
2. Metadata lines: one `field: value` pair per line. Lines starting with `#` are comments.
3. Action block: a divider line `--- <action>`, followed verbatim by the URL, AI prompt, or script until the end of the file.

The action body is read verbatim with no indentation or escaping required, so scripts can be pasted as-is.

Format rules:

- UTF-8 text, maximum file size 64 KB.
- Each metadata field may appear at most once, on a single line, without surrounding quotes.
- One action block per file.
- Files containing invisible or bidirectional control characters are rejected on parse.

## Metadata Fields

- `id`: unique plugin identifier (3 to 40 characters using lowercase letters, digits, and hyphens). Keep `id` stable across updates so installing a newer file upgrades the existing plugin in place.
- `name`: button label shown in tooltips, menus, and Settings. Only `name` is required for private local plugins.
- `description`: one-line summary of what the plugin does and where it sends data.
- `author`: author name or handle (for example, `@yourname`).
- `version`: three-part semantic version such as `1.0.0`.
- `icon`: `kubai:search` (built-in Kubai line icon), `symbol:globe` (macOS SF Symbol), or a 1-2 character monogram.
- `homepage`: optional `https://` project or documentation URL.
- `category`: optional directory category label.
- `minAppVersion`: optional minimum PopAllInOne version required (for example, `1.2.0`).

## Trigger Conditions (`when`, `match`, `editable`)

`when` controls which selections display the button. Separate multiple values with commas. When omitted, `when` defaults to `text`.

- `text`: any selected or OCR-extracted text.
- `image`: any screenshot captured with Screen Brush.
- Specific content types: PopAllInOne classifies selected text locally in real time. Listing specific types shows your plugin only when matched and promotes it into the Smart slot on the Action Bar. Supported values:
  - `url` (web URL or bare domain)
  - `email` (email address)
  - `phone` (phone number)
  - `path` (existing local file or folder path)
  - `color` (`#HEX`, `rgb()`, or `hsl()` color value)
  - `time` (Unix timestamp or ISO-8601 date)
  - `math` (arithmetic expression)
  - `json` (JSON object or array)
  - `jwt` (JSON Web Token)
  - `base64` (Base64-encoded text)
  - `urlencoded` (percent-encoded text)
  - `cron` (5-field Cron schedule)
  - `command` (terminal shell command)
  - `code` (source code snippet or stack trace)
  - `word` (single word lookup)

For example, `when: json` appears only on JSON selections, and `when: url, image` appears on URLs or captured images. Do not combine `text` with specific text types in `when` (since `text` already matches all text). Content detectors turned off by the user in Settings will not trigger.

Additional filters:

- `match`: regular expression tested against the first 2,000 characters of selected text. Ideal for custom ticket IDs such as `^PROJ-\d+$`. Slow catastrophic-backtracking patterns time out safely.
- `editable`: set to `true` to show the button only inside editable text fields (`false` by default).

## Actions: Six Execution Modes

Prefer `open` or `ai` whenever they solve the problem. Declarative plugins execute zero local code, need no sandbox permissions, and pass review faster.

### `open`: Open a Web URL or App Deep Link

Put a single URL template below `--- open`. `{text}` is replaced with the URL-encoded selection. Custom macOS app schemes such as `obsidian://` are supported and highlighted during installation review. `javascript:`, `data:`, `file:`, and `vbscript:` URLs are blocked.

### `ai`: Send to the User's Default AI Route

Put your prompt template below `--- ai`. `{text}` is replaced with the selected text (or appended automatically if omitted). When `when` includes `image`, captured screenshots are attached automatically. Replies stream in the floating result panel.

```paio
paio 1
id: key-takeaways
name: Key Takeaways
description: Summarize selected passages or screenshots into concise action bullets
author: Your Name
version: 1.0.0
icon: kubai:sparkles
when: text, image

--- ai
List the key conclusions and action items from the content below in at most 5 concise bullet points:

{text}
```

### `shell`, `python`, `applescript`, `javascript`: Run a Local Script

- `shell` runs under `/bin/zsh`.
- `python` runs under the first `python3` in your shell's `PATH`, or the system Python 3 if there is none.
- `applescript` runs via `/usr/bin/osascript`.
- `javascript` runs via macOS JavaScript for Automation (JXA, not Node.js).

Scripts read input from a minimal, clean environment:

- `POP_TEXT`: selected text (also piped via `stdin`).
- `POP_IMAGE_PATH`: temporary PNG file path when acting on a screenshot (also passed as the first argument: `$1` in zsh, `sys.argv[1]` in Python, `argv[0]` in JXA's `run(argv)`).
- `POP_SOURCE_APP`: bundle identifier of the source app.
- `POP_IS_EDITABLE`: `1` when the source selection is editable, `0` otherwise.

Write your result to `stdout` and configure how PopAllInOne handles it with `output`:

- `toast`: show a brief HUD notification (`toast` is the default).
- `copy`: copy `stdout` to the macOS clipboard.
- `replace`: safely replace the original selection in place (falls back to copying if focus or selection changed).
- `panel`: display `stdout` in a Markdown floating result panel.
- `none`: ignore `stdout`.

If an error occurs, exit with a non-zero status code and print a clear message to `stderr`; PopAllInOne surfaces that message to the user. Scripts have a 30-second timeout and a 1 MB output cap.

```paio
paio 1
id: json-top-keys
name: List JSON Keys
description: List top-level property names from a selected JSON object or array
author: Your Name
version: 1.0.0
icon: kubai:braces
when: json
output: panel

--- python
import json, os

data = json.loads(os.environ["POP_TEXT"])
if isinstance(data, list):
    data = data[0] if data else {}
print("\n".join(data.keys()) if isinstance(data, dict) else "Top-level value is not an object")
```

## Script Sandbox & `permissions`

Script plugins run inside a macOS Seatbelt sandbox (`sandbox-exec`) with deny-by-default isolation. Without any declared permissions, a script can read and write only its own private temporary work directory (`$TMPDIR`), cannot make network requests, cannot read personal files, and cannot control other apps.

Request additional capabilities only when needed via `permissions` (comma-separated):

- `network`: outbound IP network access (`https://` APIs, `curl`, `urllib`). Unix domain sockets remain blocked.
- `files`: read and write user-visible folders (`Desktop`, `Documents`, `Downloads`, `Pictures`, `Movies`, `Music`, and `/Volumes`). Dotfiles (`~/.ssh`, `~/.zshrc`) and `~/Library` remain inaccessible even with `files`.
- `full`: runs unsandboxed with the user's full privileges. Reserve `full` strictly for plugins that must automate other macOS apps via Apple Events (such as controlling Finder or Mail).

```paio
paio 1
id: check-http-status
name: Check HTTP Status
description: Send a HEAD request to the selected URL and show its HTTP status code
author: Your Name
version: 1.0.0
icon: kubai:globe
when: url
permissions: network
output: toast

--- shell
curl -sS -I -o /dev/null -m 10 -w 'HTTP %{http_code}' -- "$POP_TEXT"
```

Security and reliability guidelines for scripts:

- Undeclared operations are blocked by the kernel with `Operation not permitted`.
- Write temporary files to `$TMPDIR` rather than `/tmp`; the work directory is deleted automatically after execution.
- User shell secrets (such as API keys in `~/.zshrc`) are never passed into plugin subprocesses.
- Selected text is untrusted input from arbitrary web pages or documents. Always quote shell variables (`"$POP_TEXT"`), pass arguments safely, and never pass selection text into `eval` or `exec`.
- Rely on tools built into macOS rather than assuming third-party Homebrew or PyPI packages are installed.

## Testing & Debugging

- The **Test** dock at the bottom of the plugin editor runs scripts inside the exact same `sandbox-exec` profile used in production.
- Expand **Sharing & Publishing** in the editor (or run `swift run paio check your-plugin.paio` from the terminal) to run live **Check for Publishing** diagnostics.
- Legacy PopClip YAML snippets starting with `# popclip` can be pasted into the Code tab; PopAllInOne converts supported actions into `paio 1` format before saving. Make sure you have permission to reuse third-party snippets.

## Sharing & Publishing to the Official Directory

Open a plugin's `•••` menu in **Settings > Plugins** and click **Export...** to save a standalone `.paio` file that anyone can double-click to install.

To submit a plugin to the official directory, make sure it meets all publishing checks:

- `id`, `name`, `description`, `author`, and `version` are all populated, with zero unknown fields.
- `open` URLs use `https://` (`http://` is refused, and a reviewer looks at other schemes such as `obsidian://`), and `{text}` never appears inside the hostname.
- Only necessary `permissions` are declared. Requesting `full` or combining `network` and `files` requires a clear justification.
- Source code is human-readable: no obfuscation, minified single-line blobs, base64 payload execution, or remote script piping (`curl ... | sh`).
- `description` states clearly where data is sent if the plugin connects to external servers.
- Name and icon do not impersonate another product or official PopAllInOne built-ins.

Every version undergoes human code review. Once approved, maintainers append a cryptographic Ed25519 `--- signature` line via `paio sign`. Signed plugins display the **Officially Reviewed** badge during installation, and any post-signature modification causes PopAllInOne to reject the file.
