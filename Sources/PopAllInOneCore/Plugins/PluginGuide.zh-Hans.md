# PopAllInOne 插件开发文档

一个插件就是动作栏上的一个按钮：选中文字或用屏幕画笔圈选截图，点击按钮，即可执行对应动作。

每个插件都是单个 `.paio` 后缀的 UTF-8 纯文本文件，一文一插件，无需打包压缩或附带额外目录。双击 `.paio` 文件后，PopAllInOne 会先展示完整源码与权限说明，确认后才会安装生效。

## 五分钟写一个插件

新建纯文本文件 `github-search.paio`，写入以下内容：

```paio
paio 1
id: github-search
name: GitHub 搜索
description: 在 GitHub 上搜索选中的关键词或符号
author: 你的名字
version: 1.0.0
icon: kubai:search

--- open
https://github.com/search?q={text}
```

双击该文件并点击「安装」，随后在任意应用中划选一段文字即可看到效果。

在「设置 › 插件 › 插件开发」中，选择「示例插件」或「空白插件」。用表单或源码编辑插件，在编辑器底部点击「测试」，保存前核对源码与权限。

## 文件结构

每个 `.paio` 文件由三部分组成：

1. 首行 `paio 1`：声明这是一个格式版本为 `1` 的 PopAllInOne 插件。
2. 元信息区：每行一个 `字段: 值`。以 `#` 开头的行为注释。
3. 动作区：一行 `--- 动作名` 分隔符，其后直到文件末尾的全部内容原样作为链接、AI 提示词或脚本源码。

动作内容无需缩进或转义，现成脚本可以直接粘贴使用。

格式规范：

- UTF-8 编码，文件大小不超过 64 KB。
- 每个字段最多出现一次，单行书写，无需外加引号。
- 每个文件只定义一个动作。
- 不得包含不可见控制字符或双向文本覆盖字符，否则拒绝解析。

## 元信息字段

- `id`：插件唯一标识，仅限小写字母、数字与连字符（`-`），长度 3 到 40 个字符。发布更新时请保持 `id` 不变，相同 `id` 会直接覆盖升级旧版本。
- `name`：按钮名称，在悬停提示、菜单与设置列表中显示。仅自己本地使用时，只有 `name` 是必填项。
- `description`：一句话说明插件用途及数据流向。
- `author`：作者名称或标识（如 `@yourname`）。
- `version`：`1.0.0` 格式的三段语义化版本号。
- `icon`：支持 `kubai:search`（内置 Kubai 线性图标）、`symbol:globe`（macOS SF Symbols）或 1 到 2 个字符缩写。
- `homepage`：可选的 `https://` 项目主页或说明文档链接。
- `category`：可选的插件库分类标签。
- `minAppVersion`：可选的最低兼容 PopAllInOne 版本号（例如 `1.2.0`）。

## 触发条件（`when`、`match`、`editable`）

`when` 决定插件在选中何种内容时出现，多个值用英文逗号分隔；省略时默认为 `text`。

- `text`：任意划选文字或画笔涂抹取字结果。
- `image`：屏幕画笔圈选的截图。
- 特定内容类型：PopAllInOne 会在本机实时识别选中文本的语义类别；限定具体类型后，按钮仅在命中时出现，并优先进入动作栏的智能推荐位。支持以下类型值：
  - `url`（网址或裸域名）
  - `email`（邮箱地址）
  - `phone`（电话号码）
  - `path`（本机存在的文件或目录路径）
  - `color`（`#HEX`、`rgb()`、`hsl()` 色值）
  - `time`（Unix 时间戳或 ISO-8601 日期）
  - `math`（数学算式）
  - `json`（JSON 对象或数组）
  - `jwt`（JWT 令牌）
  - `base64`（Base64 编码文本）
  - `urlencoded`（URL 百分号编码文本）
  - `cron`（5 段式 Cron 定时表达式）
  - `command`（终端命令）
  - `code`（代码片段或报错堆栈）
  - `word`（单个词查询）

例如，`when: json` 仅在选中 JSON 时显示，`when: url, image` 在选中网址或圈选截图时显示。请勿在 `when` 中同时填写 `text` 与具体文本类型（因为 `text` 已涵盖所有文字）。用户在设置中关闭的识别项不会触发。

进一步过滤条件：

- `match`：正则表达式，仅检查选中文字的前 2000 个字符。适合匹配内部工单号（如 `^PROJ-\d+$`）；耗时过长的回溯正则会自动超时放弃。
- `editable`：设为 `true` 时仅在可编辑输入框中显示（默认为 `false`）。

## 六种执行动作

建议优先评估 `open` 与 `ai` 是否能满足需求：声明式插件不在本机执行脚本代码，无需沙盒权限，用户安装更放心，发布审核也更快。

### `open`：打开网页或应用链接

在 `--- open` 下方写一行链接模板。`{text}` 会替换为自动做过 URL 编码的选中文字。支持打开 `obsidian://` 等本机应用协议链接（安装确认窗会明确提示），禁止 `javascript:`、`data:`、`file:` 与 `vbscript:` 协议。

### `ai`：发送给默认 AI 通道

在 `--- ai` 下方编写提示词模板。`{text}` 会替换为选中文字（未写 `{text}` 时自动附在末尾）。当 `when` 包含 `image` 时，圈选的截图会一并发送，回复在悬浮结果面板中流式展示。

```paio
paio 1
id: key-takeaways
name: 提炼要点
description: 将选中的段落或截图整理为简明结论与待办事项
author: 你的名字
version: 1.0.0
icon: kubai:sparkles
when: text, image

--- ai
请用简洁的中文分条列出以下内容的核心结论与待办事项，不超过 5 条：

{text}
```

### `shell`、`python`、`applescript`、`javascript`：运行本地脚本

- `shell` 使用 `/bin/zsh` 运行。
- `python` 使用 Shell `PATH` 中的第一个 `python3` 运行，找不到时使用系统 Python 3。
- `applescript` 使用 `/usr/bin/osascript` 运行。
- `javascript` 使用 macOS 原生 JXA（JavaScript for Automation，非 Node.js）运行。

脚本从精简环境变量读取输入：

- `POP_TEXT`：选中的文字（同时也可从标准输入 `stdin` 读取）。
- `POP_IMAGE_PATH`：圈选截图的临时 PNG 路径（同时作为第一个参数传入：zsh 用 `$1`，Python 用 `sys.argv[1]`，JXA 在 `run(argv)` 中用 `argv[0]`）。
- `POP_SOURCE_APP`：来源应用的 Bundle ID。
- `POP_IS_EDITABLE`：来源选区可编辑时为 `1`，只读选区为 `0`。

将处理结果输出到标准输出 `stdout`，并通过 `output` 指定后续动作：

- `toast`：弹出轻提示（默认值）。
- `copy`：复制到系统剪贴板。
- `replace`：安全替换原应用中的选中文本（若焦点或原选区已变化则自动退回复制，防止误写）。
- `panel`：在 Markdown 悬浮结果面板中展示。
- `none`：忽略输出内容。

执行出错时请以非 0 退出码结束，并将原因写入标准错误 `stderr`，用户会直接看到该错误提示。脚本单次运行上限为 30 秒，标准输出上限为 1 MB。

```paio
paio 1
id: json-top-keys
name: 列出 JSON 字段
description: 列出选中 JSON 最外层的字段名称
author: 你的名字
version: 1.0.0
icon: kubai:braces
when: json
output: panel

--- python
import json, os

data = json.loads(os.environ["POP_TEXT"])
if isinstance(data, list):
    data = data[0] if data else {}
print("\n".join(data.keys()) if isinstance(data, dict) else "最外层不是 JSON 对象")
```

## 脚本沙盒与权限（`permissions`）

脚本插件默认在 macOS 系统沙盒（`sandbox-exec`）中隔离运行：默认仅允许读写本次运行的私有临时目录（`$TMPDIR`），禁止联网、禁止访问个人文件，也禁止控制其他应用。

确需额外能力时，请通过 `permissions` 按需声明（多个权限以英文逗号分隔）：

- `network`：允许发起 IP 网络请求（如访问 `https://` 接口）。本地 Unix 套接字仍被阻断。
- `files`：允许读写桌面、文稿、下载、图片、影片、音乐与外接磁盘（`/Volumes`）。隐藏配置目录（如 `~/.ssh`、`~/.zshrc`）与 `~/Library` 始终禁止访问。
- `full`：完全访问模式，不进入沙盒。仅在必须通过 Apple Events 操控其他应用（如用 AppleScript 控制访达或邮件）时使用。

```paio
paio 1
id: check-http-status
name: 检查链接状态
description: 请求选中的网址并提示 HTTP 响应状态码
author: 你的名字
version: 1.0.0
icon: kubai:globe
when: url
permissions: network
output: toast

--- shell
curl -sS -I -o /dev/null -m 10 -w 'HTTP 状态码 %{http_code}' -- "$POP_TEXT"
```

编写脚本时的安全与兼容建议：

- 未在 `permissions` 中声明的操作会被内核拦截并返回 `Operation not permitted`。
- 临时文件请写入 `$TMPDIR`（不要写 `/tmp`），运行结束后工作目录会自动清理。
- 脚本子进程不会继承用户终端里的隐私环境变量（例如 `~/.zshrc` 中的 API 密钥）。
- 选中文字可能来自任意网页或外部文档，请始终将其视为不可信数据：为 Shell 变量加上双引号（`"$POP_TEXT"`），切勿拼接命令或传给 `eval` / `exec`。
- 尽量只依赖 macOS 系统自带工具，不要假设用户安装了第三方命令行或 Python 依赖包。

## 测试与调试

- 插件编辑器底部的「测试」栏使用与正式运行完全一致的系统沙盒环境，便于在保存前验证真实行为。
- 展开编辑器内的「分享与发布」（或在终端运行 `swift run paio check 你的插件.paio`），可实时查看发布检查结果。
- 已有的 PopClip 文本片段（首行为 `# popclip`）可直接粘贴到代码页，保存时会自动转换为 `paio 1` 格式；导入前请确认你有权使用原片段。

## 分享与提交发布

在「设置 › 插件」列表中打开插件右侧的 `•••` 菜单并点击「导出…」，即可保存出独立的 `.paio` 文件，发送给他人双击即可安装。

若希望提交到官方插件库，还需满足以下发布检查要求：

- `id`、`name`、`description`、`author`、`version` 均已填写完整，且不含未知字段。
- `open` 网址使用 `https://`（`http://` 会被拒绝，`obsidian://` 等其他协议由审核者人工判断），且 `{text}` 占位符不得出现在域名部分。
- 遵循最小权限原则：仅声明实际用到的权限；申请 `full` 或同时申请 `network` 与 `files` 时需说明具体理由。
- 源码清晰可读：无混淆、无超长单行拼接、无解码隐藏负载或下载远程脚本直接执行（`curl ... | sh`）。
- 涉及联网请求时，`description` 需写明数据发送目标，不得收集与功能无关的数据。
- 名称与图标不得冒充其他产品或 PopAllInOne 官方内置功能。

每个提交版本均经过人工源码审核。审核通过后，维护者会使用 `paio sign` 在文件末尾追加一行 Ed25519 数字签名；用户安装时将显示「官方已签名审核」标识，签名后一旦修改任何字符，应用都会拒绝安装。
