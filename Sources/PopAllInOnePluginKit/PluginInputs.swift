import Foundation
import PopAllInOneAgentWire

// What a plugin can take besides the selection: options, a question, placeholders, a program and folders.

// MARK: - Options (`option.<key>:`) and the question (`ask:`)

/// A value the user sets once (`option.<key>`) or gives on every run (`ask`). Written as `<kind> [optional] "<label>" <default or choices>`.
public struct PluginInput: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable { case text, secret, choice }

    public struct Choice: Codable, Equatable, Sendable {
        public let label: String
        public let value: String
    }

    public let key: String
    public let kind: Kind
    public let label: String
    public let defaultValue: String
    public let choices: [Choice]
    /// May stay empty.
    public let isOptional: Bool

    public var id: String { key }
    /// Nothing sensible can run without it.
    public var isRequired: Bool { defaultValue.isEmpty && !isOptional }

    package static let maxOptions = 12
    private static let example = #"text "Model" llama3.2"#

    init(key: String, _ raw: String, isQuestion: Bool = false) throws {
        let field = isQuestion ? "ask" : "option.\(key)"
        func fail(_ en: String, _ zh: String) -> PluginParseError { .invalid(en: "`\(field)`: \(en)", zh: "\(field)：\(zh)") }

        if !isQuestion, key.range(of: "^[a-z][a-z0-9_]{0,23}$", options: .regularExpression) == nil {
            throw fail("the name may use lowercase letters, digits and _, 24 characters at most", "名称只能使用小写字母、数字和下划线，最多 24 个字符")
        }
        let parts = raw.split(separator: "\"", maxSplits: 2, omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        let words = parts[0].lowercased().split(whereSeparator: \.isWhitespace)
        guard parts.count == 3, let kind = words.first.flatMap({ Kind(rawValue: String($0)) }), words.count == 1 || words.dropFirst() == ["optional"],
              (1...80).contains(parts[1].count) else {
            throw fail("write a kind (text, secret or choice), a label in quotes, then the default, such as `\(Self.example)`",
                       "请依次写类型（text、secret 或 choice）、引号内的名称和默认值，例如 \(Self.example)")
        }
        let rest = parts[2]
        isOptional = words.count > 1
        guard !isOptional || (rest.isEmpty && kind != .choice) else {
            throw fail("`optional` means that it may stay empty, so it has no default", "optional 表示可以留空，因此不能再写默认值")
        }
        var choices: [Choice] = []
        switch kind {
        case .text:
            break
        case .secret:
            guard !isQuestion else { throw fail("only text or choice can be asked", "只能询问 text 或 choice") }
            guard rest.isEmpty else { throw fail("a secret has no default; each user enters their own", "secret 不能写默认值，由用户自己填写") }
        case .choice:
            choices = rest.split(separator: "|").map { item in
                let text = item.trimmingCharacters(in: .whitespaces)
                guard let split = text.range(of: " = ") else { return Choice(label: text, value: text) }
                return Choice(label: String(text[..<split.lowerBound]), value: String(text[split.upperBound...]))
            }
            guard (2...30).contains(choices.count), choices.allSatisfy({ !$0.label.isEmpty && !$0.value.isEmpty }),
                  Set(choices.map(\.value)).count == choices.count else {
                throw fail("list 2 to 30 different choices separated by |", "请用 | 分隔 2 到 30 个不同的选项")
            }
        }
        self.key = key
        self.kind = kind
        self.label = parts[1]
        self.choices = choices
        defaultValue = choices.first?.value ?? rest
    }

    /// The field's value, as it would be written in a file.
    package var source: String {
        let rest = kind == .choice ? choices.map { $0.label == $0.value ? $0.label : "\($0.label) = \($0.value)" }.joined(separator: " | ") : defaultValue
        return "\(kind.rawValue)\(isOptional ? " optional" : "") \"\(label)\" \(rest)".trimmingCharacters(in: .whitespaces)
    }
}

// MARK: - Placeholders

public enum PluginTemplate {
    // Constant pattern.
    private static let pattern = try! NSRegularExpression(pattern: #"\{(text|ask|app|date|prompt|image|option\.[a-z][a-z0-9_]*)\}"#)

    package static func names(in template: String) -> Set<String> {
        Set(pattern.matches(in: template, range: NSRange(template.startIndex..., in: template)).compactMap {
            Range($0.range(at: 1), in: template).map { String(template[$0]) }
        })
    }

    /// One pass, so a selection that happens to contain `{option.key}` is never filled in itself. Unknown names stay as they are.
    public static func render(_ template: String, _ values: [String: String], encode: (_ name: String, _ value: String) -> String = { $1 }) -> String {
        var result = "", position = template.startIndex
        for match in pattern.matches(in: template, range: NSRange(template.startIndex..., in: template)) {
            guard let whole = Range(match.range, in: template), let name = Range(match.range(at: 1), in: template).map({ String(template[$0]) }),
                  let value = values[name] else { continue }
            result += template[position..<whole.lowerBound] + encode(name, value)
            position = whole.upperBound
        }
        return result + template[position...]
    }
}

// MARK: - A Local Program (`command:`)

public enum PluginCommand {
    /// Programs that run code or start another program. As `command` they would hide a script from the checks that read scripts.
    private static let launchers = Set("""
        sh bash zsh dash ksh fish csh tcsh nu pwsh elvish xonsh busybox
        python pythonw pypy ipython perl ruby irb php node deno bun lua luajit tclsh wish r rscript java jshell groovy scala kotlin
        swift osascript osacompile automator shortcuts awk gawk mawk nawk julia elixir erl guile racket runghc sqlite
        env xargs nohup nice renice arch caffeinate xcrun time gtime timeout gtimeout script find gfind expect open launchctl sandbox-exec
        sudo su doas login ssh mosh screen tmux parallel watch stdbuf setsid make gmake just task git docker podman nix-shell
        npx npm pnpm yarn bunx uv uvx pip pipx poetry conda mise asdf cargo go gem bundle brew vim nvim vi emacs ed gdb lldb
        """.split(whereSeparator: \.isWhitespace).map(String.init))
    /// Any other program works too, but is pointed out before installing.
    package static let knownAI = Set("""
        ollama llm claude codex gemini opencode aichat mods sgpt tgpt goose cursor-agent copilot qwen kimi amp crush fabric aider droid
        pi lms oterm llama-cli llamafile mlx_lm.generate mlx_lm apfel whisper whisper-cli
        """.split(whereSeparator: \.isWhitespace).map(String.init))

    /// Splits on spaces and honours quotes, like a shell. Nothing is expanded, and no shell ever runs it.
    public static func split(_ line: String) throws -> [String] {
        var words: [String] = [], word = "", isOpen = false
        var quote: Character?
        for character in line {
            if let open = quote {
                if character == open { quote = nil } else { word.append(character) }
            } else if character == "\"" || character == "'" {
                quote = character
                isOpen = true
            } else if character.isWhitespace {
                if isOpen || !word.isEmpty { words.append(word) }
                word = ""
                isOpen = false
            } else {
                word.append(character)
            }
        }
        guard quote == nil else { throw PluginParseError.invalid(en: "`command` has an unclosed quote", zh: "command 中的引号没有成对") }
        if isOpen || !word.isEmpty { words.append(word) }
        return words
    }

    static func validate(_ line: String) throws {
        let words = try split(line)
        guard let program = words.first, program.range(of: #"^(~?/)?[A-Za-z0-9._+@/-]+$"#, options: .regularExpression) != nil, !program.contains("..") else {
            throw PluginParseError.invalid(en: "`command` must start with the name or the full path of a program", zh: "command 必须以程序名或完整路径开头")
        }
        let name = (program.split(separator: "/").last.map(String.init) ?? program).lowercased()
        // `python3.12` and `perl5.34` are what they are without the number.
        guard !launchers.contains(name.replacingOccurrences(of: #"-?[0-9][0-9.]*$"#, with: "", options: .regularExpression)) else {
            throw PluginParseError.invalid(en: "`command` cannot start `\(name)`; write a script plugin such as `--- shell` instead", zh: "command 不能启动 \(name)，请改用 --- shell 等脚本动作")
        }
        if PluginTemplate.names(in: line).contains("text") {
            throw PluginParseError.invalid(en: "Use `{prompt}` in `command`; `{text}` belongs in the prompt below `--- ai`", zh: "command 中请使用 {prompt}，{text} 应写在 --- ai 下方的提示词里")
        }
    }

    /// The program and its arguments. `readsInput` is true when the prompt belongs on stdin because `{prompt}` is not used.
    /// Without a picture, or a value for an optional option, the argument that would hold it is left out, and with it the flag before it.
    public static func arguments(_ line: String, values: [String: String], prompt: String, imagePath: String?) throws -> (words: [String], readsInput: Bool) {
        var values = values
        // A selection that starts with a dash must not turn into a flag.
        values["prompt"] = prompt.hasPrefix("-") ? " " + prompt : prompt
        values["image"] = imagePath ?? ""
        var words: [String] = []
        for word in try split(line) {
            let names = PluginTemplate.names(in: word)
            if !names.contains("prompt"), names.contains(where: { values[$0]?.isEmpty == true }) {
                if names.count == 1, word == "{\(names.first ?? "")}", words.count > 1, words.last?.hasPrefix("-") == true { words.removeLast() }
                continue
            }
            words.append(PluginTemplate.render(word, values))
        }
        return (words, !line.contains("{prompt}"))
    }
}

// MARK: - Folders (`permissions: ~/Notes, write:~/.ollama`)

/// One folder or file in the user's home that a sandboxed plugin may read, or with `write:` also change. Narrower than
/// `files` or `full`, so what holds keys, starts programs or holds other plugins is never available this way.
public struct PluginFolder: Codable, Equatable, Sendable {
    /// Without `~/`.
    package let name: String
    public let canWrite: Bool

    public var path: String { "~/\(name)" }
    /// As written in `permissions:`.
    package var source: String { (canWrite ? "write:" : "") + path }

    /// Folders that only group others: naming one would open them all.
    private static let groups: Set<String> = [
        "library", "library/application support", "library/caches", "library/containers", "library/group containers",
        ".config", ".local", ".local/share", ".local/state", ".cache"
    ]
    /// Keys, passwords, sign-ins, histories and messages.
    private static let closed = [
        ".ssh", ".gnupg", ".aws", ".azure", ".kube", ".docker", ".netrc", ".npmrc", ".pypirc", ".git-credentials", ".gitconfig", ".trash",
        ".password-store", ".zshrc", ".zshenv", ".zprofile", ".zlogin", ".zlogout", ".zsh_history", ".zsh_sessions",
        ".bashrc", ".bash_profile", ".bash_login", ".bash_logout", ".bash_history", ".profile", ".inputrc",
        ".config/git", ".config/gh", ".config/gcloud", ".config/op", ".config/1password", ".config/rclone", ".agents",
        "library/application support/popallinone", "library/application support/google", "library/application support/chromium",
        "library/application support/firefox", "library/application support/zen", "library/application support/bravesoftware",
        "library/application support/microsoft edge", "library/application support/arc", "library/application support/dia",
        "library/application support/vivaldi", "library/application support/1password", "library/application support/bitwarden",
        "library/application support/keepassxc", "library/application support/dashlane", "library/application support/enpass",
        "library/application support/mobilesync", "library/application support/signal", "library/application support/addressbook",
        "library/application support/callhistorydb"
    ]
    /// What the user or another program runs later, outside the sandbox. Readable, but `PluginSandbox` lets nothing change it.
    static let startsPrograms = [
        "bin", "go/bin", "Applications", ".local/bin", ".local/pipx", ".local/share/mise", ".local/share/uv", ".local/share/pipx",
        ".cargo/bin", ".bun", ".deno", ".nvm", ".volta", ".pyenv", ".rbenv", ".rvm", ".asdf", ".sdkman", ".lmstudio/bin",
        "Library/pnpm", "Library/Python", "miniconda3", "miniforge3", "anaconda3",
        ".oh-my-zsh", ".zsh", ".config/zsh", ".config/fish", ".config/mise", ".config/direnv", ".config/tmux", ".tmux.conf",
        ".config/raycast", ".config/karabiner", ".hammerspoon", ".config/iterm2", "Library/Application Support/iTerm2",
        ".vscode", ".cursor", ".vim", ".vimrc", ".config/nvim", ".emacs.d", ".claude", ".claude.json",
        "Library/Application Support/Claude", "Library/Application Support/Code", "Library/Application Support/Cursor"
    ]
    /// The same inside another program's own folder, such as `~/.codex`. Its sign-in and its log can still be written.
    private static let startsCommands = [
        "bin", "packages", "plugins", "installed-plugins", "extensions", "hooks", "hooks.json", "skills", "agents", "commands", "rules",
        "automations", "shell_snapshots", "config", "settings.json", "config.toml", "config.yaml", "opencode.json", "opencode.jsonc",
        "mcp.json", "mcp-config.json", "mcp_config.json", "AGENTS.md", "CLAUDE.md", "GEMINI.md", "antigravity", "antigravity-cli", "antigravity-ide"
    ]
    /// Unlike `~/Notes`.
    var belongsToAProgram: Bool { name.hasPrefix(".") || name.lowercased().hasPrefix("library/") }
    /// What stays as it is although this folder may be changed.
    var startsCommands: [String] { canWrite && belongsToAProgram ? Self.startsCommands.map { "\(name)/\($0)" } : [] }

    init(_ raw: String) throws {
        func fail(_ en: String, _ zh: String) -> PluginParseError { .invalid(en: "`\(raw)` \(en)", zh: "\(raw) \(zh)") }
        canWrite = raw.hasPrefix("write:")
        let path = canWrite ? raw.dropFirst("write:".count).trimmingCharacters(in: .whitespaces) : raw
        let parts = path.dropFirst(2).split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard path.hasPrefix("~/"), path.count <= 120, !parts.isEmpty,
              parts.allSatisfy({ $0 != "." && $0 != ".." && $0.range(of: "^[A-Za-z0-9 ._+-]+$", options: .regularExpression) != nil }) else {
            throw fail("must be a plain path such as `~/Notes`", "应写成 ~/Notes 这样的路径")
        }
        name = parts.joined(separator: "/")
        // The disk ignores case, so the comparison does too.
        let low = name.lowercased()
        func isIn(_ folders: [String]) -> Bool { folders.contains { low == $0.lowercased() || low.hasPrefix($0.lowercased() + "/") } }
        let isPrivateLibrary = low.hasPrefix("library/") && !low.hasPrefix("library/application support/") && !low.hasPrefix("library/caches/")
        if Self.groups.contains(low) || isPrivateLibrary || low.hasPrefix("library/application support/com.apple.") || isIn(Self.closed) {
            throw fail("cannot be opened to a plugin", "不能开放给插件")
        }
        let isSetting = belongsToAProgram && low.split(separator: "/").dropFirst().contains { part in Self.startsCommands.contains { $0.lowercased() == part } }
        if canWrite, isSetting || isIn(Self.startsPrograms) {
            throw fail("holds programs or what starts them, so a plugin may only read it", "存放程序或启动程序的设置，插件只能读取")
        }
    }
}
