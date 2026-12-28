# PopAllInOne 插件开发文档

插件为动作栏增加一个按钮。选中文字或在屏幕上圈一块区域，点按钮，就会执行你写的动作。

一个插件就是一个 `.paio` 纯文本文件：不用构建，不用打包，没有附属文件。任何人安装前都能直接读懂它。插件可以：

- 把所选内容放进链接，打开网站或其他 App
- 把你写好的提示词发给用户的 AI、本机的 AI 程序，或桌面 AI 应用
- 用任何能写成脚本的方式接入新的 AI，并加入 PopAllInOne 里所有可以选 AI 的地方
- 在沙盒中运行 Shell、Python、AppleScript 或 JavaScript 脚本。脚本可以向用户的 AI 提问、打开网页，并显示正在做什么
- 显示结果、替换原文、复制、交给 AI，或作为图片打开
- 不用点击，直接在动作栏末尾显示一条与所选文字有关的信息
- 使用自己的图标、自己的设置项，并在运行前向用户提一个问题

本文适用于 PopAllInOne 1.3.0 及更高版本。

## 开始

### 让 AI 来写

插件不需要自己动手写。

1. 在「设置 › 插件」中点「复制说明给 AI」，粘贴给任意 AI，再说出你想要的功能。能打开网页的 AI，只要给它地址 `https://popallin.one/zh/plugins/guide.md` 就行。
2. 复制它的回答，点「粘贴 AI 的回答」。这里会列出插件能访问什么，也可以先测试。
3. 有问题时点「复制给 AI 修改」。源码和测试结果会一起复制，你只需补一句要改什么。
4. 点「保存…」，确认说明后安装。

Claude Code、Codex 等本机 AI 助手在「设置 › AI 助手接入」中接入后，可以自己完成以上全部步骤，包括测试。每次改动仍由你确认。

### 给 AI 的要求

如果你是 AI，有人请你写插件：

- 如果有会影响做法的疑问，先问清楚。
- 把完整的文件放在一个代码块里，以 `paio 1` 开头。文件里如果有三个反引号，代码块就用四个。只使用本文写明的字段。
- [选用能满足需求的最简单的动作](#选择合适的动作)。现有动作做不到时，可以用脚本自由实现，包括用全新的方式接入某个 AI。
- 使用 macOS 自带的工具。macOS 没有自带 Python，所以优先用 `--- shell` 和 `--- javascript`，除非用户装了 Python，或者确实需要它。
- 只声明必需的 `permissions`，并在 `description` 中写明内容会发到哪里。
- 代码块之后，用一两句话说明需要安装或填写什么，再请用户复制你的回答，到「设置 › 插件」点「粘贴 AI 的回答」。
- 如果你已通过 `popagent` 接入 PopAllInOne，请用 `plugin_check` 查错，用 `plugin_test` 试跑，没有问题后用 `plugin_save` 保存。用户会在窗口中确认。
- 如果没有接入，但可以运行命令，请把插件保存为 `.paio` 文件，再用 `open` 打开，PopAllInOne 会请用户审核。不要直接写入 PopAllInOne 自己的文件夹：出现在那里的文件，经用户审核后才会使用。

### 第一个插件

把下面的内容存为 `github-search.paio`：

```paio
paio 1
id: github-search
name: GitHub 搜索
description: 在 GitHub 上搜索选中的词
author: 你的名字
version: 1.0.0
icon: kubai:search

--- open
https://github.com/search?q={text}
```

双击文件，点「安装」，然后在任意 App 中选中一个词试试。

### 选择合适的动作

从上往下，用第一个能满足需求的。越靠前越简短、越安全，审核也越快。

| 想做什么 | 使用 |
| --- | --- |
| 打开网页或 App | [`--- open`](#打开链接) |
| 问用户的 AI | [`--- ai`](#问-ai) |
| 指定某个 AI 程序或应用来回答 | [`--- ai` 加上 `command` 或 `app`](#使用本机的-ai-程序) |
| 计算、转换或调用 API | [`--- shell`、`--- python`、`--- applescript` 或 `--- javascript`](#运行脚本) |
| 用 PopAllInOne 没有内置的方式接入 AI | [以上任一脚本加上 `provides: ai`](#接入其他任何-ai) |

### 文件结构

```text
paio 1                     格式版本，必须是第一行
name: 我的插件              字段，每行一个「字段: 值」
# 注释

--- icon                   可选：SVG 图标
<svg viewBox="0 0 24 24">...</svg>

--- ai                     动作：open、ai、shell、python、applescript 或 javascript
从这一行往下直到文件末尾，都是网址、提示词或脚本。
```

- UTF-8 编码，不超过 64 KB。动作内容原样使用，不需要转义或缩进。
- 每个字段只能出现一次，写在一行内，值两边不加引号。
- 一个文件只有一个动作。
- 有错误的文件会被拒绝，不会猜测或跳过。写错的字段名、不存在的权限、没有内容可填的占位符，都会连同行号一次列出。不可见字符和文字方向控制符也不允许。

## 动作

### 打开链接

`--- open` 下方写一个网址。也可以打开其他 App 的链接，例如 `obsidian://search?query={text}`，安装时会特别提示。不允许使用 `javascript:`、`data:`、`file:` 和 `vbscript:`。

`{text}` 等占位符会填入内容并进行 URL 编码，见[占位符](#占位符)。

### 问 AI

`--- ai` 下方写提示词。默认发给用户在设置中选定的 AI，回答会逐字显示在面板里，可以继续追问。写了 `when: image` 时会附上截图。发送前，用户会看到提示词并可以修改（可在设置中关闭），所以请写得通俗易懂。

```paio
paio 1
id: key-takeaways
name: 提炼要点
description: 让 AI 列出一段文字或截图的要点
author: 你的名字
version: 1.0.0
icon: kubai:sparkles
when: text, image

--- ai
用不超过五条简短的要点，列出下面内容的结论和待办事项。

{text}
```

加上 `output: replace` 后，用户确认改动，回答就会替换原文。文字不能修改时，改为在面板中显示。

### 使用本机的 AI 程序

为 `ai` 插件加上 `command`，提示词就由用户 Mac 上的程序来回答。输出同样逐字显示在面板里，可以重试和追问。

```paio
paio 1
id: explain-with-ollama
name: 离线解释
description: 用本机的 Ollama 模型解释所选文字，内容不会离开这台 Mac
author: 你的名字
version: 1.0.0
homepage: https://ollama.com
icon: kubai:lightbulb
command: ollama run {option.model} {prompt}
provides: ai
option.model: choice "模型" Llama 3.2 = llama3.2 | Qwen 3 = qwen3 | Gemma 3 = gemma3
permissions: localhost:11434

--- ai
用原文的语言，通俗地解释下面的内容：

{text}
```

`command` 的规则：

- 第一个词是程序名，查找方式与终端相同；也可以写完整路径，支持 `~/`。
- 每个词是一个参数，用引号把含空格的内容括在一起。这里没有 Shell，所以 `|`、`>`、`$HOME`、`*` 都没有特殊含义。
- `{prompt}` 无论包含什么，都只会成为一个参数。不写 `{prompt}` 时，提示词从标准输入传给程序，更适合很长的文字。
- `{image}` 会替换为截图的路径。没有截图时，这个参数和它前面的选项会一起省略，所以可以放心写 `--image {image}`。
- `{option.key}` 和 `{ask}` 在这里也能用。`{text}` 应写在提示词里。
- 不能用这种方式启动 `sh`、`python`、`node` 等 Shell 或解释器。请改写成脚本插件，让别人能读到代码。

可以从下面这些写法开始。各程序的参数会变化，请以它自己的帮助为准：

| 程序 | `command` | `permissions` |
| --- | --- | --- |
| Ollama | `ollama run llama3.2 {prompt}` | `localhost:11434` |
| Codex | `codex exec --ephemeral --skip-git-repo-check --sandbox read-only {prompt}` | `network, write:~/.codex` |
| Gemini CLI | `gemini -p {prompt}` | `network, write:~/.gemini` |
| llm | `llm {prompt}` | `network, write:~/Library/Application Support/io.datasette.llm` |
| Claude Code | `claude -p --no-session-persistence {prompt}` | `full`，因为它的登录信息存放在钥匙串里，而沙盒始终不开放钥匙串 |

这些程序会在自己的文件夹里更新登录信息或写日志，所以要写 `write:`，否则登录可能失效。

`provides: ai` 会把这个程序加入所有可选 AI 的菜单，用户可以用它回答自己的提问和其他提示词。此时 `command` 中不能有 `{ask}`。插件不会自动成为默认 AI，用户可以在插件的菜单中选择「设为默认 AI」。

`output: terminal` 会改为在终端中打开程序，在那里继续对话。需要在 `command` 中写 `{prompt}`，并声明 `permissions: full`。

如果想用桌面应用回答，请用 `app` 写明它的 Bundle ID，例如 `app: com.openai.chat`。提示词会粘贴到该应用并发送。只支持「设置 › AI 与服务」中列出的应用。`command` 与 `app` 不能同时使用。

### 接入其他任何 AI

写了 `provides: ai` 的脚本本身就是一个 AI。它收到提示词，用任意方式得到回答，再打印出来：可以调用网络 API、LM Studio 这类本机服务、快捷指令，也可以用 AppleScript 控制其他 App。它会出现在同样的菜单里，回答同样逐字显示，也能继续追问。

除[所有脚本都能读取的值](#脚本可以读取的值)以外，还可以读取：

- `POP_PROMPT`：完整的提示词。追问时包含之前的全部对话。也会从标准输入传入。
- `POP_MESSAGES_PATH`：一个 JSON 文件，内容是对话记录 `[{"role": "user", "content": "..."}, {"role": "assistant", "content": "..."}]`，可直接交给大多数 AI 服务。
- `POP_MESSAGE`、`POP_SESSION_ID` 和 `POP_TURN`：供[自己保存对话的程序](#自己保存对话的程序)使用。

规则：

- 回答 `POP_PROMPT`，而不是 `POP_TEXT`。提示词中已经包含所选内容。
- 收到一段就打印一段并立即刷新输出，回答才能边生成边显示。
- 只打印回答。错误写到标准错误，并以非 0 状态码退出。
- 写了 `when: text, image` 时，也可以用来回答截图问题，图片在 `POP_IMAGE_PATH`。
- `output` 可用 `panel`；用 `replace` 时，点插件自己的按钮会用回答替换原文。
- 插件自己的按钮会把所选内容直接作为问题。只想在菜单中使用时，可在「设置 › 动作栏」中隐藏按钮。
- 从菜单中选用时不会提问，此时 `POP_ASK` 为空。

```paio
paio 1
id: my-ai-service
name: 我的 AI 服务
description: 将提问和所选内容发送到你填写的 OpenAI 兼容服务
author: 你的名字
version: 1.0.0
icon: kubai:bot
provides: ai
option.url: text "地址" https://api.openai.com/v1
option.model: text "模型"
option.key: secret optional "API 密钥"
permissions: network

--- shell
setopt pipefail
jq '{model: env.POP_OPTION_MODEL, messages: ., stream: true}' "$POP_MESSAGES_PATH" |
  curl -sSN --fail-with-body --json @- -H @<(print -r "Authorization: Bearer $POP_OPTION_KEY") "${POP_OPTION_URL%/}/chat/completions" |
  jq --unbuffered -Rrj '
    if startswith("data: {") then .[6:] | fromjson | .choices[0].delta.content // empty
    elif startswith("data:") or . == "" then empty
    else stderr | empty end  # 出错时的说明
  '
```

`-H @<(...)` 让密钥不出现在进程列表里，那里的内容这台 Mac 上的任何程序都能看到。

也可以用 AppleScript。下面的插件把提示词交给一个快捷指令，快捷指令能用的模型它都能用。控制其他 App 需要 `permissions: full`：

```text
paio 1
id: ask-a-shortcut
name: 问我的快捷指令
description: 将提示词交给你的一个快捷指令，并显示它返回的内容
author: 你的名字
version: 1.0.0
icon: kubai:zap
provides: ai
option.shortcut: text "快捷指令名称"
permissions: full

--- applescript
set thePrompt to do shell script "printenv POP_PROMPT"
set theShortcut to do shell script "printenv POP_OPTION_SHORTCUT"
tell application "Shortcuts Events"
    return (run shortcut theShortcut with input thePrompt) as text
end tell
```

没有脚本接口的 AI 应用，可以通过 `System Events` 操作界面。对方改版后很容易失效，所以优先使用 API、命令行或 `app`。

### 自己保存对话的程序

有些程序自己会保存对话，追问时只需要最新的问题。`POP_SESSION_ID` 是一个 UUID，同一段对话中保持不变；`POP_TURN` 是这段对话中的第几次提问。

- `POP_TURN` 为 `1` 时，用 `POP_PROMPT` 开始新对话。它包含此前的全部内容，其中可能有其他 AI 的回答。
- 之后接着这段对话，只发送最新的问题 `POP_MESSAGE`。

```text
paio 1
id: claude-code
name: Claude Code
description: 使用本机的 Claude Code 回答，内容会发送到 Anthropic
author: 你的名字
version: 1.0.0
icon: kubai:bot
provides: ai
permissions: full

--- shell
cd "$POP_DATA"  # 每次运行都从新的文件夹开始，而很多程序按文件夹保存对话
if (( POP_TURN == 1 )); then
  claude -p --session-id "$POP_SESSION_ID"  # 从标准输入读取提示词
else
  print -r -- "$POP_MESSAGE" | claude -p --resume "$POP_SESSION_ID"
fi
```

### 运行脚本

| 动作 | 运行环境 |
| --- | --- |
| `--- shell` | `/bin/zsh` |
| `--- python` | 用户的 Python 3，macOS 没有自带 |
| `--- applescript` | AppleScript |
| `--- javascript` | JavaScript for Automation，不是 Node.js |

Node.js、Ruby、Swift 等其他语言，可以在 `--- shell` 中用 here-document 启动，例如 `node <<'END'`，并在 `description` 中写明需要安装什么。

- **输入**：所选文字在环境变量 `POP_TEXT` 中，也会从标准输入传入。环境变量最多约 900 KB，标准输入不限长度。其他值见[脚本可以读取的值](#脚本可以读取的值)。
- **结果**：打印出来即可，怎样处理由 [`output`](#输出) 决定。超过 1 MB 会报错，结果不会使用。
- **出错**：向标准错误输出一句说明，并以非 0 状态码退出。用户会看到这句话，原文和剪贴板都不会改动。
- **限制**：脚本在[沙盒](#沙盒与权限)中运行，30 秒后会被停止，可以用 `timeout` 调整。

```paio
paio 1
id: deepl-translate
name: DeepL 免费版
description: 将所选文字发送到 api-free.deepl.com 并显示译文
author: 你的名字
version: 1.0.0
homepage: https://www.deepl.com/pro-api
icon: kubai:languages
option.key: secret "DeepL API 密钥"
option.target: choice "译为" 中文 = ZH-HANS | 英语 = EN-US | 日语 = JA
permissions: network
output: panel

--- shell
setopt pipefail
curl -sS --fail -m 20 -H @<(print -r "Authorization: DeepL-Auth-Key $POP_OPTION_KEY") \
  --data-urlencode "text=$POP_TEXT" --data-urlencode "target_lang=$POP_OPTION_TARGET" \
  https://api-free.deepl.com/v2/translate | jq -r '.translations[0].text'
```

读写 JSON 的 `jq` 从 macOS 15 开始自带。

处理文字适合用 JavaScript。最后一行的值，或 `run()` 的返回值，就是输出：

```paio
paio 1
id: sort-lines
name: 按行排序
description: 将选中的各行按拼音和字母顺序排列
author: 你的名字
version: 1.0.0
icon: kubai:list
editable: true
output: replace

--- javascript
const input = $.NSFileHandle.fileHandleWithStandardInput.readDataToEndOfFile
const text = $.NSString.alloc.initWithDataEncoding(input, $.NSUTF8StringEncoding).js
text.split("\n").sort(new Intl.Collator("zh").compare).join("\n")
```

- 读取其他值：`$.NSProcessInfo.processInfo.environment.objectForKey("POP_ASK").js`。
- 出错时停止并说明原因：先写 `ObjC.import("stdlib")`，再写 `console.log("请至少选中两行"); $.exit(1)`。`console.log` 会写到标准错误。

在 AppleScript 中，用 `do shell script "printenv POP_TEXT"` 读取；`system attribute` 会把中文等非英文字符变成乱码。

用户自己的环境变量不会传进来，所以读不到 `~/.zshrc` 里的 API 密钥，请改用 [`secret` 选项](#选项与提问)。

让脚本经得起任何内容：

- 所选文字可能来自任意网页。使用时始终加引号 `"$POP_TEXT"`，不要传给 `eval`、`exec`，也不要用它拼接命令。
- 在命令中先写 `--` 再写所选文字，避免以短横线开头的内容被当成参数。
- 只依赖 macOS 自带的工具。别人不一定装了 Homebrew、Python 或你用的软件包。

### 在脚本中使用 AI 和打开网页

所有脚本都能调用 `pop`，这是 PopAllInOne 在脚本运行期间提供的一个小程序：

| 命令 | 作用 | 权限 |
| --- | --- | --- |
| `pop status "正在读取网页"` | 用户等待时，显示一行文字说明正在做什么 | 不需要 |
| `pop ask "这是真的吗？$POP_TEXT"` | 向用户的 AI 提问，并打印回答 | `ai` |
| `pop ask --image 文件 "这是什么？"` | 同上，并附上一张 PNG 或 JPEG 图片 | `ai` |
| `pop open "https://example.com"` | 在浏览器中打开网页，只支持 `http` 和 `https` | `links` |

```paio
paio 1
id: explain-in-context
name: 结合全文解释
description: 读取所选文字所在的网页，让 AI 结合全文解释
author: 你的名字
version: 1.0.0
icon: kubai:book-open
permissions: page, network, ai
output: panel

--- shell
setopt pipefail
[[ -n $POP_PAGE_URL ]] || { echo "请先在网页中选中文字" >&2; exit 1 }
pop status "正在读取「$POP_PAGE_TITLE」"
page=$(curl -sSL --fail -m 20 -- "$POP_PAGE_URL" |
  textutil -stdin -stdout -format html -inputencoding UTF-8 -convert txt 2>/dev/null) || exit 1
pop ask "向没有读过全文的人解释这段文字：

$POP_TEXT

全文：

${page:0:30000}"
```

- `pop ask` 会等到回答完整后再返回。可以用 `answer=$(pop ask "...")` 存进变量继续处理，也可以像上面这样放在最后一行。`ask` 后面不写问题时，从标准输入读取。
- 由用户的默认 AI 回答。如果默认 AI 是应用或网站，则由第一个能在后台回答的 AI 代替。
- 每次运行最多提问 5 次、打开 3 个网页。做不到时，`pop` 会在标准错误中说明原因，并以非 0 状态码退出。
- `pop` 是普通的命令行程序，任何语言都能调用：AppleScript 写 `do shell script "pop ask " & quoted form of theQuestion`，Python 写 `subprocess.run(["pop", "ask", question], capture_output=True, text=True)`。
- 写了 `provides: ai` 的插件不能使用 `pop ask`，因为被提问的可能就是它自己。

如果只是向用户的 AI 发送一次提示词，请用 [`--- ai`](#问-ai)，或 `output: ai` 的脚本，这样用户还能继续追问。

## 细节

### 图标

动作栏上的按钮都是单色线条图标。插件图标应该和它们看起来是一套：

1. **有合适的名称就用 `kubai:`。** 图标表示插件做什么，而不是它属于谁：翻译用 `kubai:languages`，发送到其他 App 用 `kubai:send`。
2. **没有合适的再自己画**，比如大家本来就靠标志认出这个服务。把它简化成一个线条图形，使用 24 × 24 网格：`stroke-width="2"`、圆头圆角、`stroke="currentColor"`、`fill="none"`，图形都在 2 到 22 之间。不要底板、文字和第二种颜色。
3. **尽量不用 `app:`、`symbol:` 和字符。** App 图标是带底板的彩色方块，在动作栏里很突兀，没装这个 App 的 Mac 上也显示不出来。SF Symbols 和字符的线条粗细也不一样。

请按动作栏的实际大小（约 17 点）检查，看不清就减少细节。用户可以在「设置 > 动作栏」里给任何按钮换图标。

| 写法 | 效果 |
| --- | --- |
| `icon: kubai:search` | 内置线条图标，名称见下文 |
| `icon: symbol:globe` | SF Symbols 图标 |
| `icon: app:com.apple.Notes` | 用户 Mac 上某个 App 的图标，填 Bundle ID。未安装时显示拼图图标 |
| `icon: Aa` | 1 到 3 个字符 |
| 不写 `icon`，添加 `--- icon` 段落 | 自己画的 SVG 图标 |

常用的内置图标：`search`、`globe`、`sparkles`、`bot`、`brain`、`terminal`、`code`、`braces`、`file-text`、`image`、`languages`、`pencil`、`wand`、`quote`、`link`、`mail`、`calendar`、`clock`、`calculator`、`ruler`、`palette`、`map-pin`、`phone`、`music`、`mic`、`video`、`book-open`、`bookmark`、`clipboard-list`、`download`、`send`、`share`、`database`、`server`、`cpu`、`key`、`lock`、`shield-check`、`zap`、`package`、`puzzle`、`lightbulb`、`star`、`heart`、`circle-check`、`trash`。名称不存在时 App 会提示。

```paio
paio 1
id: shout
name: 转为大写
description: 把选中的文字转为大写并复制
author: 你的名字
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

对图标的要求：

- 不超过 8 KB，只有一个带 `viewBox` 的 `<svg>`。
- 只能包含图形：`path`、`circle`、`ellipse`、`rect`、`line`、`polyline`、`polygon`、`g`、`title`。不支持文字、图片、渐变、`style`、脚本和链接。
- 使用 `currentColor` 或黑色时，图标会随动作栏的深浅色变化；使用其他颜色时按原样显示，和动作栏不协调。
- 从设计工具导出时，选择「表现属性」而不是 CSS，并把文字转为轮廓。

### 按钮何时出现

`when` 写明插件处理什么内容，多个值用逗号分隔，默认为 `text`。写某一类文字时，只有选中这类内容按钮才出现，并排到动作栏前面。

| `when` | 匹配内容 |
| --- | --- |
| `text` | 任意文字 |
| `image` | 屏幕画笔截取的图片 |
| `url` | 网址 |
| `email` | 邮箱地址 |
| `phone` | 电话号码 |
| `path` | 本机存在的文件或文件夹路径 |
| `color` | `#HEX`、`rgb()` 或 `hsl()` 颜色 |
| `time` | Unix 时间戳或 ISO 8601 日期 |
| `math` | 算式 |
| `json` | JSON 对象或数组 |
| `jwt` | JSON Web Token |
| `base64` | Base64 文本 |
| `urlencoded` | URL 编码的文字 |
| `cron` | 五段式 Cron 表达式 |
| `command` | 终端命令 |
| `code` | 代码或报错堆栈 |
| `word` | 单个词 |

`when: url, image` 表示网址和截图。不要把 `text` 与某一类文字写在一起，因为 `text` 已经包含全部文字。用户在设置中关闭的识别类型不会触发。

还有三个筛选条件：

- `match`：正则表达式，只检查前 2000 个字符，例如 `^PROJ-\d+$`。
- `editable: true`：只在文字可以修改的地方出现。
- `apps: com.apple.Safari, com.google.Chrome`：只在这些 App 中出现，填 Bundle ID。

### 选项与提问

选项是插件自己的设置项。用户安装后填写，之后可以在插件的菜单中修改。

- `option.model: choice "模型" 小 = llama3.2 | 大 = llama3.3:70b`：下拉菜单。可以写「名称 = 值」，也可以只写值。第一项为默认值。
- `option.language: text "语言" 中文`：文本框，末尾是默认值。没有默认值时，用户必须先填写才能运行。
- `option.api_key: secret "API 密钥"`：保存在钥匙串中，不会同步。只有脚本可以读取。
- `option.note: text optional "备注"`：可以留空，也可以写 `secret optional`。在 `command` 中，空值会和它前面的选项一起省略。

key 只能使用小写字母、数字和 `_`。一个插件最多 12 个选项。

`ask` 会在每次运行前提一个问题，写法相同：`ask: text "想怎么改？"` 或 `ask: choice "语气" 友好 | 正式`。

```paio
paio 1
id: rewrite-in-tone
name: 改变语气
description: 让 AI 按你选的语气改写所选文字
author: 你的名字
version: 1.0.0
icon: kubai:pencil
editable: true
ask: choice "语气" 友好 | 正式 | 更简短 = 大幅缩短，但保留所有事实
option.language: text "语言" 与原文相同的语言
output: replace

--- ai
改写下面的文字。语气：{ask}。使用{option.language}。只返回改写后的文字。

{text}
```

填写的值只保存在这台 Mac 上，不会写进插件文件，也不会随文件导出或同步。更新插件时，由用户决定新版本能否继续使用这些值；只有新旧两个版本都通过官方审核时，才会直接保留。

### 输出

| `output` | 怎样处理结果 | 适用于 |
| --- | --- | --- |
| `toast` | 显示一条短消息，脚本的默认值 | 脚本 |
| `panel` | 在面板中显示 Markdown，边运行边更新。`ai` 和 `provides: ai` 的默认值 | 脚本、`ai` |
| `replace` | 替换所选文字。如果原文在此期间有变化，脚本的结果会改为复制 | 脚本、没有 `app` 的 `ai` |
| `copy` | 复制结果 | 脚本 |
| `badge` | 每次选中文字时自动运行，在动作栏末尾显示第一行，见[下文](#在动作栏上显示信息) | 脚本 |
| `ai` | 把结果发给用户的 AI，请打印完整的提示词。适合先收集内容再提问，例如先取得网页正文 | 脚本 |
| `image` | 把写入 `$POP_OUTPUT_IMAGE` 的 PNG 或 JPEG 作为截图卡片打开，最大 40 MB | 脚本 |
| `none` | 不处理 | 脚本 |
| `terminal` | 在终端中打开程序 | 有 `command` 的 `ai` |

写了 `provides: ai` 的脚本只能用 `panel` 和 `replace`。`open` 没有输出。

```paio
paio 1
id: half-size
name: 缩小一半
description: 生成一张尺寸减半的截图
author: 你的名字
version: 1.0.0
icon: kubai:image
when: image
output: image

--- shell
width=$(sips -g pixelWidth "$POP_IMAGE_PATH" | awk '/pixelWidth/ { print $2 }')
sips -s format png --resampleWidth $((width / 2)) "$POP_IMAGE_PATH" --out "$POP_OUTPUT_IMAGE" >/dev/null
```

### 在动作栏上显示信息

写了 `output: badge` 的插件没有按钮。选中文字时脚本自动运行，打印的第一行显示在动作栏末尾，和字数统计一样。点一下会复制它打印的全部内容。需要 PopAllInOne 26.12.1 或更高版本，请用 `minAppVersion` 写明。

```paio
paio 1
id: reading-time
name: 阅读时间
description: 显示读完所选文字大约需要多久
author: 你的名字
version: 1.0.0
minAppVersion: 26.12.1
icon: kubai:clock
output: badge

--- shell
chars=$(wc -m)
(( chars < 200 )) || print "约 $(( (chars + 200) / 400 )) 分钟读完"
```

- **只能拿到文字，没有别的。** 它会看到每次选中的内容，包括密码，所以不能使用 `permissions`、`ask`、`timeout` 和 `secret` 选项，`$POP_DATA` 也会在每次运行后清空。其他选项必须有默认值，或写明 `optional`。
- **运行时间很短。** 3 秒后，或动作栏关闭时，脚本就会被停止。动作栏不会等它。
- **没有要说的就不要打印**，动作栏上也就不显示。脚本出错时同样不显示，可以用「测试」查看原因。
- **第一行要短。** 超过 24 个字符时，末尾会显示为「…」。详细内容写在后面几行，点击时会一起复制。
- 何时运行由 `when`、`match`、`editable` 和 `apps` 决定，与按钮相同，但只适用于文字。屏幕画笔识别出的文字不显示角标。
- 动作栏最多显示两个，针对某一类文字的插件优先。

### 沙盒与权限

脚本和程序都在 macOS 沙盒中运行。不声明权限时，只能使用 `$TMPDIR` 和 `$POP_DATA`，读取系统文件和程序自身的文件；不能联网、读写个人文件、控制其他 App、使用剪贴板或访问钥匙串。

需要更多能力时，在 `permissions` 中声明，多个值用逗号分隔。安装时会逐项告诉用户。

| 权限 | 允许访问 |
| --- | --- |
| `localhost:11434` | 本机上使用这个端口的程序，这里是 Ollama。LM Studio 用 `localhost:1234` |
| `localhost` | 本机上所有监听端口的程序。其中有些能通往互联网，例如代理，所以知道端口时请写明 |
| `network` | 任意网址。Unix 套接字仍然禁止 |
| `~/Notes` | 读取个人文件夹中的某一个文件夹或文件，路径可以含空格，例如 `~/Library/Application Support/Foo`。范围越小越好 |
| `write:~/Notes` | 读取并修改它 |
| `files` | 读取并修改桌面、文稿、下载、图片、影片、音乐和外接磁盘 |
| `ai` | 使用 [`pop ask`](#在脚本中使用-ai-和打开网页) |
| `links` | 使用 [`pop open`](#在脚本中使用-ai-和打开网页) |
| `page` | 所选内容所在网页的标题和网址，在 `POP_PAGE_TITLE` 和 `POP_PAGE_URL` 中。不在网页中时为空 |
| `full` | 不使用沙盒。仅用于控制其他 App，或程序必须访问钥匙串的情况。这类插件很少能进入插件商店 |

存放密钥或会自动启动程序的位置会被拒绝，例如 `~/.ssh`、`~/.zshrc`、`~/Library/LaunchAgents` 和浏览器数据。存放程序的文件夹（例如 `~/.local/bin`）只能读取，不能修改。在其他程序的文件夹中，会让它执行命令的内容（例如 `config.toml`、`hooks`、`skills`）也是如此。

```paio
paio 1
id: check-http-status
name: 检查 HTTP 状态
description: 请求选中的网址并显示 HTTP 状态码
author: 你的名字
version: 1.0.0
icon: kubai:globe
when: url
permissions: network

--- shell
curl -sS -I -o /dev/null -m 10 -w 'HTTP %{http_code}' -- "$POP_TEXT"
```

## 查阅

### 全部字段

自用插件只需要填 `name`。要[发布](#分享与发布)，还需填写 `id`、`description`、`author` 和 `version`。

| 字段 | 值 |
| --- | --- |
| `name` | 菜单和提示中显示的名称 |
| `id` | 3 到 40 个小写字母、数字或连字符。确定后不要改：安装 `id` 相同的文件会更新原插件 |
| `description` | 一句话说明功能，以及所选内容会发到哪里 |
| `author` | 名字或账号，例如 `@yourname` |
| `version` | 三段版本号，例如 `1.0.0` |
| `homepage` | `https://` 开头的网址。插件需要启动某个程序时，填该程序的获取地址 |
| `category` | 插件商店中的分类 |
| `minAppVersion` | 需要的最低 PopAllInOne 版本 |
| `icon` | 见[图标](#图标) |
| `when`、`match`、`editable`、`apps` | 见[按钮何时出现](#按钮何时出现) |
| `output` | 见[输出](#输出) |
| `command`、`app` | 由谁回答提示词，见[使用本机的 AI 程序](#使用本机的-ai-程序) |
| `provides` | 填 `ai`，把插件加入可选 AI 的菜单，见[接入其他任何 AI](#接入其他任何-ai) |
| `option.<key>`、`ask` | 见[选项与提问](#选项与提问) |
| `permissions` | 见[沙盒与权限](#沙盒与权限) |
| `timeout` | 最长运行秒数，5 到 600。脚本默认 30 秒，用于回答提示词或使用 `pop ask` 时默认 300 秒 |

### 占位符

可用于 `open` 的链接和 `ai` 的提示词。所有占位符一次填完，所以选中的文字里即使含有 `{ask}`，也会保持原样。

| 占位符 | 替换为 |
| --- | --- |
| `{text}` | 所选文字。`ai` 提示词中没写时，会自动附在末尾 |
| `{option.key}` | 选项的值 |
| `{ask}` | 用户对提问的回答 |
| `{app}` | 所选内容来自哪个 App |
| `{date}` | 今天的日期，例如 `2027-01-31` |

在链接中，所有值都会进行 URL 编码。选项还可以用作域名，例如 `https://{option.site}/browse/{text}`；所选文字和回答不能放在域名里。

`{prompt}` 和 `{image}` 只能用在 [`command`](#使用本机的-ai-程序) 中。脚本不使用占位符，而是读取环境变量，这样所选文字永远不会变成代码。

### 脚本可以读取的值

| 环境变量 | 内容 |
| --- | --- |
| `POP_TEXT` | 所选文字，也会从标准输入传入 |
| `POP_IMAGE_PATH` | 截图的 PNG 文件路径，也是第一个参数 |
| `POP_OPTION_MODEL` | `option.model` 的值，其他选项以此类推 |
| `POP_ASK` | 用户对 `ask` 的回答 |
| `POP_OUTPUT_IMAGE` | 使用 `output: image` 时，把图片写到这个路径 |
| `POP_DATA` | 一个长期保留的文件夹，删除插件时一并删除。使用 `output: badge` 时，每次运行后都会清空 |
| `TMPDIR` | 一个运行结束就删除的文件夹 |
| `POP_APP` | 来源 App 的名称 |
| `POP_APP_ID` | 来源 App 的 Bundle ID |
| `POP_IS_EDITABLE` | 文字可以修改时为 `1`，否则为 `0` |
| `POP_PAGE_TITLE`、`POP_PAGE_URL` | 仅限 `permissions: page`：所选内容所在的网页 |
| `POP_PROMPT` | 仅限 `provides: ai`：完整的提示词，此时标准输入传入的也是它，而不是 `POP_TEXT` |
| `POP_MESSAGES_PATH` | 仅限 `provides: ai`：保存对话记录的 JSON 文件 |
| `POP_MESSAGE` | 仅限 `provides: ai`：最新的一个问题 |
| `POP_SESSION_ID`、`POP_TURN` | 仅限 `provides: ai`：这是哪一段对话，以及其中的第几次提问，从 `1` 开始 |

## 完成

### 测试与排错

点「粘贴 AI 的回答」，或已安装插件旁的「编辑」，使用底部的「测试」。它与动作栏使用同样的代码和沙盒，会显示耗时，也可以随时停止。

- 普通的 `ai` 提示词只预览，不发送。脚本和 `command` 中的程序会真正运行，可能消耗你在 AI 服务的额度，`pop ask` 也一样。`pop open` 的网页只列出，不打开。
- 写了 `provides: ai` 时，测试文本就是提示词。
- 测试时不会弹出提问，而是使用默认值。
- 新版本在安装之前使用单独的选项值，读不到你为已安装版本保存的密钥。

通过 `popagent` 接入的 AI 助手用 `plugin_test` 试跑。代码和沙盒都相同，但读不到保存的密钥，`$POP_DATA` 每次都是空的，`pop ask` 返回由 AI 助手自己写的回答。写了 `permissions: full` 的插件只能在 App 中测试。

建议试试：普通文字、空内容、很长的文字，以及含有引号、反引号、`$(...)`、重音字母和表情符号的文字。

| 看到的现象 | 原因和办法 |
| --- | --- |
| `Operation not permitted` | 被沙盒拦截。请写入 `$TMPDIR` 或 `$POP_DATA`，或声明要访问的文件夹 |
| `Could not resolve host` | 缺少 `permissions: network`；如果是本机地址，请声明端口，例如 `localhost:1234` |
| 「需要 Python 3」 | 改用 `--- shell` 或 `--- javascript`，或运行 `xcode-select --install` 安装 Python |
| 「需要程序……没有找到」 | 程序未安装，或不在登录 Shell 的 `PATH` 中。可在终端用 `command -v 程序名` 检查，或改写完整路径 |
| 在终端里正常，在插件里却提示未登录 | 登录信息存放在你没有声明的文件夹中，或在钥匙串里（需要 `full`） |
| 按钮没有出现 | 检查 `when`、`match`、`editable` 和 `apps`，并确认已在「设置 › 动作栏」中启用 |

如果有源代码，也可以在终端检查：

```bash
swift run paio check my-plugin.paio
```

以 `# popclip` 开头的 PopClip 片段可以像 AI 的回答一样粘贴，会自动转换。请先确认你有权使用它。

### 分享与发布

在插件菜单中点「导出」可保存 `.paio` 文件。对方双击打开，查看插件能做什么，然后安装。文件中不包含你填写的选项。

要发布到[插件商店](https://popallin.one/zh/plugins)，在插件菜单中点「发布到插件商店」。[投稿页](https://popallin.one/zh/plugins/submit)会打开并填好源码，登录后提交即可。插件需要先通过 App 在源码下方显示的检查：

- `id`、`name`、`description`、`author`、`version` 都已填写
- 链接使用 `https`，域名中不含所选文字或回答

然后由人工阅读：

- 描述中写明了所选内容会发到哪里，以及需要安装什么程序
- 没有申请多余的权限
- 代码可读：没有编码过的内容，也没有下载后直接执行的代码
- 没有让 AI 程序跳过确认直接操作，例如使用 `--yolo`
- 名称和图标没有冒充其他产品

通过审核的插件末尾会加上一行签名，安装时显示「官方已签名审核」。改动任何一个字符都会使签名失效，所以更新时请修改自己那份没有签名的文件，并提高 `version`。
