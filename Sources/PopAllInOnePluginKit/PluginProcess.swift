#if os(macOS)
import Foundation
import os
import PopAllInOneAgentWire

// Runs a script, or the program in `command`, in `PluginSandbox`. Shared by the app and `popagent plugin_test`.

/// What the user gives a plugin besides the selection.
public struct PluginInputs: Sendable {
    /// Values of `option.<key>`, by key.
    public var options: [String: String]
    /// The answer to `ask:`.
    public var answer: String?

    public init(options: [String: String] = [:], answer: String? = nil) {
        self.options = options
        self.answer = answer
    }

    /// What placeholders other than `{text}` stand for.
    package func values(for plugin: PluginDefinition, app: String) -> [String: String] {
        var values = ["app": app, "date": Date().formatted(.iso8601.year().month().day())]
        // Secrets are never put into a prompt, a link or an argument list, whatever the file says.
        for option in plugin.options where option.kind != .secret { values["option.\(option.key)"] = options[option.key] ?? option.defaultValue }
        values["ask"] = answer
        return values
    }
}

/// What one run works on.
public struct PluginRun {
    public var text = ""
    /// The screenshot, as a PNG.
    public var image: Data?
    public var isEditable = false
    public var appName = "", appID = ""
    /// Reach a script only with `permissions: page`.
    public var pageTitle = "", pageURL = ""
    public var inputs = PluginInputs()
    /// For a plugin that answers prompts: the complete prompt, and the conversation so far.
    public var prompt = ""
    public var messages: [(role: String, text: String)] = []
    /// The same while a conversation simply goes on, for programs that remember it. Turn 1 needs everything said so far.
    public var session = UUID().uuidString.lowercased()
    public var turn = 1
    /// `$POP_DATA`: kept between runs.
    public var dataFolder: URL
    public var host = PluginHost()

    public init(dataFolder: URL) { self.dataFolder = dataFolder }
}

extension PluginDefinition {
    /// Its output is an AI's answer to a prompt.
    public var answersPrompts: Bool { command != nil || providesAI }

    /// AI takes a while; any other script that runs this long is stuck.
    package var timeoutSeconds: TimeInterval {
        if outputHandling == .badge { return 3 } // the bar is about to be used, or already gone
        return TimeInterval(timeout ?? (answersPrompts || permissions.contains(.ai) ? 300 : 30))
    }
}

/// What a plugin does with a selection, worked out without running anything.
package enum PluginPreview {
    case opens(URL)
    /// Goes to the user's AI, or into an AI app.
    case asks(String)
    /// The command for Terminal.
    case terminal([String])
    /// Has to be run to know. `prompt` is for a plugin that answers prompts.
    case runs(prompt: String)
}

extension PluginRunner {
    package static func preview(_ plugin: PluginDefinition, text: String, inputs: PluginInputs, app: String = "", imagePath: String? = nil) throws -> PluginPreview {
        let values = inputs.values(for: plugin, app: app)
        switch plugin.execution {
        case .openURL(let template):
            guard let url = renderURLTemplate(template, text: text, values: values) else {
                throw failure(422, L("Invalid URL template or disallowed URL scheme", "链接模板无效，或使用了不允许的协议"))
            }
            return .opens(url)
        case .aiPrompt(let template):
            var prompt = PluginTemplate.render(template, values.merging(["text": text]) { $1 })
            if !template.contains(PluginParser.placeholder), !text.isEmpty { prompt += "\n\n\(text)" }
            guard let command = plugin.command else { return .asks(prompt) }
            guard plugin.outputHandling == .terminal else { return .runs(prompt: prompt) }
            return .terminal(try PluginCommand.arguments(command, values: values, prompt: prompt, imagePath: imagePath).words)
        case .shell, .python, .appleScript, .javaScript:
            return .runs(prompt: plugin.providesAI ? text : "")
        }
    }

    public struct Output: Sendable {
        public var text = ""
        /// `output: image`: the PNG or JPEG the script wrote.
        public var image: Data?

        public init(text: String = "", image: Data? = nil) {
            self.text = text
            self.image = image
        }
    }

    static let maxOutputBytes = 1_048_576
    /// macOS passes about 1 MB of arguments and environment to a program.
    private static let maxArgumentBytes = 900_000
    static let maxImageBytes = 40 * 1_048_576

    private static func failure(_ code: Int, _ message: String) -> NSError {
        NSError(domain: "PopAllInOne.Plugin", code: code, userInfo: [NSLocalizedDescriptionKey: message])
    }

    /// Runs a script plugin, or the program in `command`. `onChunk` gets the output while it is written.
    /// Cancelling the task stops the program and everything it started.
    public static func run(
        _ plugin: PluginDefinition, _ run: PluginRun, timeout: TimeInterval? = nil, onChunk: (@Sendable (String) -> Void)? = nil
    ) async throws -> Output {
        _ = await LoginShellPathResolver.shared.ensureResolved()
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("Pop_\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: work) }
        // A badge sees every selection, so it keeps none: a later version with network access could send them all.
        let data = plugin.outputHandling == .badge ? work : run.dataFolder
        // A link left here by an earlier version without a sandbox would open what it points to.
        if (try? fm.destinationOfSymbolicLink(atPath: data.path)) != nil { try fm.removeItem(at: data) }
        try fm.createDirectory(at: data, withIntermediateDirectories: true)

        func file(_ name: String, _ content: Data) throws -> String {
            let url = work.appendingPathComponent(name)
            try content.write(to: url)
            return url.path
        }
        // A copy, because the folder with the captures is closed to plugins, and what is in it is encrypted.
        let imagePath = try run.image.map { try file("selection.png", $0) }
        let outputImage = work.appendingPathComponent("output.png")

        var words: [String], input = run.text, program: String?
        if let command = plugin.command {
            let line = try PluginCommand.arguments(command, values: run.inputs.values(for: plugin, app: run.appName), prompt: run.prompt, imagePath: imagePath)
            words = line.words
            guard words.reduce(0, { $0 + $1.utf8.count }) < maxArgumentBytes else {
                throw failure(413, L(
                    "The text is too long for \"\(plugin.name)\", whose command puts it on the command line. Without {prompt} in the command, the program reads it from standard input.",
                    "文字太长，「\(plugin.name)」把它写在命令参数里，放不下。命令中去掉 {prompt} 后，程序会改从标准输入读取"
                ))
            }
            input = line.readsInput ? run.prompt : ""
            words[0] = try executable(words[0], for: plugin)
            program = words[0]
        } else if plugin.execution.isScriptSubprocess {
            words = try interpreter(for: plugin) { try file($0, Data($1.utf8)) } + [imagePath ?? ""]
            if plugin.providesAI { input = run.prompt }
        } else {
            return Output()
        }
        let launch = try PluginSandbox.wrap(words, plugin: plugin, program: program, work: work, data: data)
        let requests = program == nil ? try PluginRequests(plugin: plugin, host: run.host, work: work) : nil
        defer { requests?.close() }

        let process = Process()
        process.currentDirectoryURL = work
        // Built from scratch: the user's shell environment often holds API keys and tokens.
        process.environment = [
            "PATH": work.appendingPathComponent(".bin").path + ":" + LoginShellPathResolver.shared.currentPathEnvironment,
            "HOME": NSHomeDirectory(),
            "USER": NSUserName(),
            "LANG": ProcessInfo.processInfo.environment["LANG"] ?? "en_US.UTF-8",
            "TMPDIR": work.path,
            "TMPPREFIX": work.appendingPathComponent("zsh").path, // zsh here-documents
            // Tools written in Rust ask the Keychain for root certificates, which the sandbox keeps shut. This is the system's own list.
            "SSL_CERT_FILE": "/etc/ssl/cert.pem",
            "NO_COLOR": "1",
            "TERM": "dumb"
        ]
        var exports = [("POP_DATA", data.path)]
        if program == nil {
            exports += [
                ("POP_TEXT", run.text), ("POP_IMAGE_PATH", imagePath ?? ""), ("POP_OUTPUT_IMAGE", outputImage.path),
                ("POP_ASK", run.inputs.answer ?? ""), ("POP_IS_EDITABLE", run.isEditable ? "1" : "0"),
                ("POP_APP", run.appName), ("POP_APP_ID", run.appID)
            ]
            exports += plugin.options.map { ("POP_OPTION_\($0.key.uppercased())", run.inputs.options[$0.key] ?? $0.defaultValue) }
            if plugin.execution.body.contains("POPCLIP_TEXT") { exports.append(("POPCLIP_TEXT", run.text)) } // imported PopClip scripts
            if plugin.permissions.contains(.page) { exports += [("POP_PAGE_TITLE", run.pageTitle), ("POP_PAGE_URL", run.pageURL)] }
        }
        if program == nil, plugin.providesAI {
            // A file, because a long conversation does not fit into the environment. The shape is what AI services expect.
            let turns = run.messages.isEmpty ? [("user", run.prompt)] : run.messages
            let json = try JSONSerialization.data(withJSONObject: turns.map { ["role": $0.0, "content": $0.1] }, options: .withoutEscapingSlashes)
            exports += [
                ("POP_PROMPT", run.prompt), ("POP_MESSAGES_PATH", try file("messages.json", json)),
                ("POP_MESSAGE", turns.last?.1 ?? ""), ("POP_SESSION_ID", run.session), ("POP_TURN", "\(run.turn)")
            ]
        }
        exports = try fitting(exports, plugin: plugin)

        // `Process` decomposes environment values and arguments ("é" becomes "e" + accent, Hangul splits into letters), which
        // would silently change text a plugin puts back. zsh reads both from files instead, then becomes the program.
        func list(_ name: String, _ items: [String]) throws -> String {
            try file(name, Data(items.map { $0.replacingOccurrences(of: "\0", with: "") }.joined(separator: "\0").utf8))
        }
        let start = #"zmodload zsh/mapfile; env=("${(@0)mapfile[$1]}"); words=("${(@0)mapfile[$2]}"); /bin/rm -f "$1" "$2"; export "${env[@]}"; exec "${words[@]}""#
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-fc", start, "pop", try list(".env", exports.map { "\($0)=\($1)" }), try list(".words", launch)]
        // From a file: a script that never reads its input would leave a pipe half written, and that ends the app (SIGPIPE).
        process.standardInput = try FileHandle(forReadingFrom: URL(fileURLWithPath: try file(".input", Data(input.utf8))))
        try fm.removeItem(at: work.appendingPathComponent(".input"))

        let text = try await execute(process, plugin: plugin, timeout: timeout ?? plugin.timeoutSeconds, onChunk: onChunk)
        return Output(text: text, image: plugin.outputHandling == .image ? try picture(at: outputImage, plugin: plugin) : nil)
    }

    /// Where the program that `command:` names is.
    package static func executable(_ name: String, for plugin: PluginDefinition) throws -> String {
        guard let found = LoginShellPathResolver.shared.resolveExecutable(name) else {
            throw failure(404, L(
                "\"\(plugin.name)\" needs the program `\(name)`, which was not found on this Mac. Install it first; see the plugin's homepage.",
                "「\(plugin.name)」需要程序 \(name)，当前 Mac 上没有找到。请先安装，可查看插件主页"
            ))
        }
        return found
    }

    /// What a script does not mention is left out, and what does not fit is an error that can be explained.
    private static func fitting(_ exports: [(String, String)], plugin: PluginDefinition) throws -> [(String, String)] {
        let kept = exports.filter { $1.utf8.count < 50_000 || plugin.execution.body.contains($0) }
        guard kept.reduce(0, { $0 + $1.1.utf8.count }) < maxArgumentBytes else {
            let name = kept.max { $0.1.utf8.count < $1.1.utf8.count }?.0 ?? ""
            throw failure(413, L(
                "The text is too long for \"\(plugin.name)\", which reads it from $\(name). Standard input takes a text of any length.",
                "文字太长，「\(plugin.name)」用 $\(name) 读取时放不下。改用标准输入读取则没有长度限制"
            ))
        }
        return kept
    }

    /// Read outside the sandbox: a link to a picture the plugin may not see must not be followed.
    private static func picture(at url: URL, plugin: PluginDefinition) throws -> Data {
        let file = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        defer { if file >= 0 { close(file) } }
        var info = stat()
        guard file >= 0, fstat(file, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1, info.st_size > 0 else {
            throw failure(422, L("\"\(plugin.name)\" did not write a picture to $POP_OUTPUT_IMAGE", "「\(plugin.name)」没有把图片写入 $POP_OUTPUT_IMAGE"))
        }
        guard info.st_size <= maxImageBytes else { throw failure(413, L("The picture is larger than 40 MB", "图片超过 40 MB")) }
        return try AgentSocket.read(file, count: Int(info.st_size))
    }

    /// The words that run a script, which `write` puts into a file.
    private static func interpreter(for plugin: PluginDefinition, write: (_ name: String, _ script: String) throws -> String) throws -> [String] {
        switch plugin.execution {
        case .shell(let script): return ["/bin/zsh", try write("script.zsh", script)]
        case .python(let script):
            // /usr/bin/python3 only stands in for the developer tools: slow in the sandbox, and without them it opens an installer.
            let found = LoginShellPathResolver.shared.resolveExecutable("python3").flatMap { $0 == "/usr/bin/python3" ? nil : $0 }
            guard let python = found ?? developerPython() else {
                throw failure(404, L(
                    "\"\(plugin.name)\" needs Python 3, which macOS does not include. Install it with `xcode-select --install` in Terminal.",
                    "「\(plugin.name)」需要 Python 3，macOS 没有自带。可在终端运行 xcode-select --install 安装"
                ))
            }
            return [python, try write("script.py", script)]
        case .appleScript(let script): return ["/usr/bin/osascript", try write("script.scpt", script)]
        case .javaScript(let script): return ["/usr/bin/osascript", "-l", "JavaScript", try write("script.js", script)]
        case .openURL, .aiPrompt: return []
        }
    }

    private static func developerPython() -> String? {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcode-select")
        process.arguments = ["-p"]
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let folder = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        process.waitUntilExit()
        let python = folder + "/usr/bin/python3"
        return folder.hasPrefix("/") && FileManager.default.isExecutableFile(atPath: python) ? python : nil
    }

    /// Process groups of what runs right now.
    private static let groups = OSAllocatedUnfairLock(initialState: Set<pid_t>())

    /// For when this app or `popagent` ends: what it started would go on, and without a time limit.
    package static func endAll() { groups.withLock { $0.forEach { kill(-$0, SIGKILL) } } }

    private static func execute(_ process: Process, plugin: PluginDefinition, timeout: TimeInterval, onChunk: (@Sendable (String) -> Void)?) async throws -> String {
        try Task.checkCancellation()
        let outPipe = Pipe(), errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        let isAnswer = plugin.answersPrompts
        let decoder = IncrementalUTF8Decoder()
        // Drain stdout/stderr while the script runs: reading only after exit deadlocks once the output passes the 64 KB pipe buffer.
        let outReader = BoundedPipeReader(cap: maxOutputBytes) { data in
            guard let onChunk else { return }
            let text = decoder.decode(data)
            onChunk(isAnswer ? withoutTerminalCodes(text) : text)
        }
        let errReader = BoundedPipeReader(cap: maxOutputBytes)
        let group = DispatchGroup()
        try process.run()
        let pid = process.processIdentifier, ownsGroup = process.ownsGroup
        if ownsGroup { groups.withLock { _ = $0.insert(pid) } }
        defer { groups.withLock { _ = $0.remove(pid) } }
        outReader.drain(handle: outPipe.fileHandleForReading, group: group)
        errReader.drain(handle: errPipe.fileHandleForReading, group: group)

        // Waiting never blocks a thread of Swift's small shared pool: an AI program can take minutes. Then it looks less often.
        let started = Date(), deadline = started.addingTimeInterval(timeout)
        func pause() async {
            let seconds = Date().timeIntervalSince(started) < 1 ? 0.02 : 0.1
            await withCheckedContinuation { done in DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { done.resume() } }
        }
        while process.isRunning, !Task.isCancelled, !outReader.isCut, Date() < deadline { await pause() }
        let wasStopped = process.isRunning
        if wasStopped {
            process.terminateGroup()
            for _ in 0..<5 where process.isRunning { await pause() }
        }
        // What a sandboxed plugin leaves running would keep its permissions for as long as it likes.
        if ownsGroup, wasStopped || !plugin.hasFullAccess { kill(-pid, SIGKILL) }
        try Task.checkCancellation()
        if wasStopped, !outReader.isCut {
            throw failure(408, L(
                "Plugin \"\(plugin.name)\" timed out after \(Int(timeout))s and was terminated",
                "插件「\(plugin.name)」运行超过 \(Int(timeout)) 秒，已自动终止"
            ))
        }
        // A background child of a plugin with full access can keep the pipes open; two seconds are enough for what is still in them.
        let last = Date().addingTimeInterval(2)
        while !(outReader.isDone && errReader.isDone), Date() < last { await pause() }
        try Task.checkCancellation()

        // A part of the result must never pass for all of it: it would replace the whole selection.
        guard !outReader.isCut else {
            throw failure(413, L("\"\(plugin.name)\" printed more than 1 MB, so nothing was used", "「\(plugin.name)」的输出超过 1 MB，结果未使用"))
        }
        guard var output = String(data: outReader.data, encoding: .utf8) else {
            throw failure(422, L("Plugin \"\(plugin.name)\" produced non-UTF-8 output", "插件「\(plugin.name)」的输出不是有效的 UTF-8 文本"))
        }
        if isAnswer { output = withoutTerminalCodes(output) }
        // Any non-zero exit is a failure, even with partial output: a half-done result must never replace the original.
        if process.terminationStatus != 0 {
            var reason = withoutTerminalCodes(String(decoding: errReader.data, as: UTF8.self))
                .replacingOccurrences(of: keyboardLog, with: "", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
            // Some AI programs report a missing sign-in on stdout.
            if reason.isEmpty, isAnswer { reason = output.trimmingCharacters(in: .whitespacesAndNewlines) }
            // Interpreters name the script by its path in a folder that is already gone.
            if let folder = process.currentDirectoryURL?.path { reason = reason.replacingOccurrences(of: "(/private)?\(folder)/", with: "", options: .regularExpression) }
            // They also log a lot on the way; what went wrong comes last.
            if isAnswer, reason.count > 600 { reason = "…" + reason.suffix(600) }
            let fallback = L("Script exited with code \(process.terminationStatus)", "脚本退出码 \(process.terminationStatus)")
            throw failure(Int(process.terminationStatus), (reason.isEmpty ? fallback : reason) + sandboxHint(stderr: reason, plugin: plugin))
        }
        return output.trimmingCharacters(in: .newlines)
    }

    /// macOS itself writes this from osascript when keyboard layouts changed, unless the sandbox opened the clipboard, which it must not.
    private static let keyboardLog = #"(?m)^(Keyboard Layouts: |.* osascript\[[0-9:]+\] TISFileInterrogator ).*\n?"#

    // ponytail: per chunk, so a color code split between two chunks shows up; NO_COLOR and a dumb terminal make codes rare.
    private static func withoutTerminalCodes(_ text: String) -> String {
        guard text.contains("\u{1B}") else { return text }
        return text.replacingOccurrences(of: "\u{1B}(\\[[0-?]*[ -/]*[@-~]|\\][^\u{07}\u{1B}]*(\u{07}|\u{1B}\\\\)|[@-Z\\\\-_])", with: "", options: .regularExpression)
    }

    /// A blocked call looks like a plain bug to the author, so say which permission is missing.
    private static func sandboxHint(stderr: String, plugin: PluginDefinition) -> String {
        guard !plugin.hasFullAccess else { return "" }
        let low = stderr.lowercased()
        if !plugin.permissions.contains(.network) {
            if !plugin.permissions.contains(.localhost), plugin.ports.isEmpty, ["localhost", "127.0.0.1", "[::1]"].contains(where: low.contains) {
                return L(
                    "\nThis plugin does not declare access to a local service, such as `permissions: localhost:1234`.",
                    "\n该插件未声明访问本机服务的权限，例如 permissions: localhost:1234"
                )
            }
            if ["could not resolve host", "nodename nor servname", "network is unreachable", "enotfound"].contains(where: low.contains) {
                return L(
                    "\nThis plugin does not declare network access (`permissions: network`).",
                    "\n该插件未声明联网权限（permissions: network）"
                )
            }
        }
        if low.contains("operation not permitted") || low.contains("eperm") {
            return L(
                "\nBlocked by the sandbox. Write temporary files to $TMPDIR and lasting ones to $POP_DATA. To read another folder, name it in `permissions`, such as `~/Notes`; to change it, write `write:~/Notes`.",
                "\n沙盒拦截了该操作。临时文件请写入 $TMPDIR，需要保留的文件写入 $POP_DATA。读取其他文件夹需在 permissions 中写明，例如 ~/Notes；需要修改时写 write:~/Notes"
            )
        }
        return ""
    }
}
#endif
