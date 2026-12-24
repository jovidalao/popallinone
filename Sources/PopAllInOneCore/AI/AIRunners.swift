import Foundation
import AppKit
import Carbon.HIToolbox
import UniformTypeIdentifiers

// MARK: - Discovered Desktop AI App Descriptor

public struct DesktopAIAppTarget: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let bundleID: String
    public let appURL: URL?
    public let webFallbackURL: URL?

    public var isInstalledLocally: Bool { appURL != nil }

    public static func discoverTargets(customTargets: [CustomDesktopAITargetConfig] = []) -> [DesktopAIAppTarget] {
        let candidates: [(id: String, name: String, bundleIDs: [String], appNames: [String], web: String?)] = [
            ("app.chatgpt", "ChatGPT", ["com.openai.chat", "com.openai.codex"], ["ChatGPT.app"], "https://chatgpt.com/"),
            ("app.claude", "Claude", ["com.anthropic.claudefordesktop"], ["Claude.app"], "https://claude.ai/new"),
            ("app.alma", "Alma", ["com.yetone.alma", "com.alma.app", "app.alma.desktop", "ai.alma.app"], ["Alma.app"], nil),
            ("app.cursor", "Cursor", ["com.todesktop.230313mzl4w4u92"], ["Cursor.app"], nil),
            ("app.gemini", "Gemini", ["com.google.GeminiMacOS"], ["Gemini.app"], "https://gemini.google.com/app"),
            ("app.doubao", L("Doubao", "豆包"), ["com.bot.pc.doubao"], [], nil),
            ("web.deepseek", L("DeepSeek Web", "DeepSeek 网页版"), ["com.deepseek.web"], [], "https://chat.deepseek.com/")
        ]

        var results: [DesktopAIAppTarget] = []
        for entry in candidates {
            var resolvedURL: URL?
            var matchedBundleID = entry.bundleIDs.first ?? entry.id
            for bid in entry.bundleIDs {
                if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid) {
                    resolvedURL = url
                    matchedBundleID = bid
                    break
                }
            }
            if resolvedURL == nil {
                for appName in entry.appNames {
                    let sysPath = "/Applications/\(appName)"
                    let userPath = (NSHomeDirectory() as NSString).appendingPathComponent("Applications/\(appName)")
                    if FileManager.default.fileExists(atPath: sysPath) {
                        resolvedURL = URL(fileURLWithPath: sysPath)
                        if let bid = Bundle(url: resolvedURL!)?.bundleIdentifier {
                            matchedBundleID = bid
                        }
                        break
                    } else if FileManager.default.fileExists(atPath: userPath) {
                        resolvedURL = URL(fileURLWithPath: userPath)
                        if let bid = Bundle(url: resolvedURL!)?.bundleIdentifier {
                            matchedBundleID = bid
                        }
                        break
                    }
                }
            }

            if resolvedURL != nil || entry.web != nil {
                let webLabel: String
                if entry.name.contains("网页") || entry.name.hasSuffix(" Web") {
                    webLabel = entry.name
                } else {
                    webLabel = L("\(entry.name) (Web)", "\(entry.name)（网页）")
                }
                results.append(DesktopAIAppTarget(
                    id: entry.id,
                    name: resolvedURL != nil ? entry.name : webLabel,
                    bundleID: matchedBundleID,
                    appURL: resolvedURL,
                    webFallbackURL: entry.web.flatMap(URL.init(string:))
                ))
            }
        }

        // Merge user-defined custom desktop apps or Web AI targets
        for custom in customTargets where custom.isEnabled {
            let cleanBID = custom.bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanWeb = custom.webURL.trimmingCharacters(in: .whitespacesAndNewlines)
            let appURL = cleanBID.isEmpty ? nil : NSWorkspace.shared.urlForApplication(withBundleIdentifier: cleanBID)
            let webURL = isHTTPURLString(cleanWeb) ? URL(string: cleanWeb) : nil
            if appURL != nil || webURL != nil {
                results.append(DesktopAIAppTarget(
                    id: custom.id,
                    name: custom.name,
                    bundleID: cleanBID.isEmpty ? custom.id : cleanBID,
                    appURL: appURL,
                    webFallbackURL: webURL
                ))
            }
        }
        return results
    }
}

// MARK: - 1. Desktop App & Web AI Delivery Runner

public enum DesktopAppAIRunner {
    /// 新开对话入口（取自各客户端菜单栏实测）：Claude 用官方 deep link 锁定 Chat 模式（避免 ⌘N 落进 Code 会话），其余发菜单快捷键。
    enum NewChatEntry: Equatable {
        case deepLink(URL)
        case shortcut(key: Int, flags: CGEventFlags)
        case none
        /// 编辑器类客户端：焦点常在代码里，只唤起不发按键，免得把 Prompt 粘进源文件
        case clipboardOnly
    }

    static func newChatEntry(bundleID: String) -> NewChatEntry {
        switch bundleID {
        case "com.anthropic.claudefordesktop":
            return .deepLink(URL(string: "claude://claude.ai/new?surface=chat")!)
        case "com.openai.codex", "com.openai.chat", "com.bot.pc.doubao":
            return .shortcut(key: kVK_ANSI_N, flags: .maskCommand)              // 文件 > 新聊天 / 新建对话
        case "com.google.GeminiMacOS":
            return .shortcut(key: kVK_ANSI_O, flags: [.maskCommand, .maskShift]) // File > New Chat
        case "com.todesktop.230313mzl4w4u92": // Cursor
            return .clipboardOnly
        default:
            return .none
        }
    }

    public static func discoverTargets(customTargets: [CustomDesktopAITargetConfig] = []) -> [DesktopAIAppTarget] {
        DesktopAIAppTarget.discoverTargets(customTargets: customTargets)
    }

    /// 先装入剪贴板兜底，再唤起客户端新开对话 → 确认输入框聚焦后自动粘贴 → `autoSubmit` 时回车发送。
    /// 任一步校验失败即停在「已复制，手动 ⌘V」，绝不盲发按键。
    @MainActor
    public static func send(text: String, imageURL: URL?, autoSubmit: Bool, to target: DesktopAIAppTarget) {
        let png: Data?
        do {
            png = try AIImageAttachment.read(imageURL)
        } catch {
            ToastHUDController.shared.show(message: error.localizedDescription, symbol: "photo.badge.exclamationmark", tint: .orange, duration: 3.0)
            return
        }
        // Pasting goes through the clipboard, so what the user had there comes back once the content has arrived.
        let saved = AXService.shared.snapshotPasteboard(.general)
        let firstWrite = writePasteboard(text: text, png: png)

        guard let appURL = target.appURL else {
            if let webURL = target.webFallbackURL {
                NSWorkspace.shared.open(webURL)
                ToastHUDController.shared.show(
                    message: L("Copied and opened \(target.name) — press ⌘V to paste", "已复制内容并打开 \(target.name)，按 ⌘V 粘贴"),
                    symbol: "safari.fill",
                    duration: 2.8
                )
            }
            return
        }

        let isNewChat = newChatEntry(bundleID: target.bundleID) != .none
        Task { @MainActor in
            var written = firstWrite
            let outcome = await deliver(text: text, png: png, autoSubmit: autoSubmit, appURL: appURL, target: target, written: &written)
            if outcome != .copiedOnly, let saved { restoreClipboard(saved, to: .general, ifStill: written) }
            switch outcome {
            case .submitted:
                ToastHUDController.shared.show(
                    message: isNewChat ? L("Sent to a new chat in \(target.name)", "已在 \(target.name) 新建对话并发送") : L("Sent to \(target.name)", "已发送到 \(target.name)"),
                    symbol: "paperplane.fill",
                    duration: 2.4
                )
            case .filled:
                ToastHUDController.shared.show(
                    message: isNewChat
                        ? L("Filled into a new chat in \(target.name) — press Return to send", "已在 \(target.name) 新建对话并填入内容，按回车发送")
                        : L("Filled into \(target.name) — press Return to send", "已填入 \(target.name)，按回车发送"),
                    symbol: "text.cursor",
                    duration: 2.8
                )
            case .copiedOnly:
                ToastHUDController.shared.show(
                    message: L("Copied to clipboard and opened \(target.name) — press ⌘V to paste", "已复制并打开 \(target.name)，按 ⌘V 粘贴"),
                    symbol: "arrow.up.forward.app.fill",
                    duration: 3.0
                )
            }
        }
    }

    private enum DeliveryOutcome { case submitted, filled, copiedOnly }

    // ponytail: 固定等待时长，慢机或客户端改版导致漏粘时调大这几个值
    private static let newChatSettleDelay: Duration = .milliseconds(700)
    private static let pasteSettleDelay: Duration = .milliseconds(350)
    private static let imageUploadDelay: Duration = .milliseconds(1500)

    @MainActor
    private static func deliver(
        text: String, png: Data?, autoSubmit: Bool, appURL: URL, target: DesktopAIAppTarget, written: inout Int
    ) async -> DeliveryOutcome {
        let entry = newChatEntry(bundleID: target.bundleID)
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        if case .deepLink(let url) = entry {
            NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: config, completionHandler: nil)
        } else {
            NSWorkspace.shared.openApplication(at: appURL, configuration: config, completionHandler: nil)
        }

        if entry == .clipboardOnly { return .copiedOnly }

        // 冷启动可能较慢：最多等 8s 让客户端到前台
        var pid: pid_t?
        for _ in 0..<80 {
            if let front = NSWorkspace.shared.frontmostApplication, front.bundleIdentifier == target.bundleID {
                pid = front.processIdentifier
                break
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
        guard let pid else { return .copiedOnly }

        if case .shortcut(let key, let flags) = entry {
            postKey(key, flags: flags)
        }
        if entry != .none {
            try? await Task.sleep(for: newChatSettleDelay)
        }

        // 等新对话输入框聚焦（网页内容加载可能稍慢），最多 6s；记下这个输入框，之后每次粘贴和回车都必须还是它
        var editor: Int?
        for _ in 0..<30 {
            editor = await focusedEditor(pid: pid, bundleID: target.bundleID)
            if editor != nil { break }
            try? await Task.sleep(for: .milliseconds(200))
        }
        guard let editor else { return .copiedOnly }

        // 图文分两次粘贴：同一剪贴板条目里图+文时，客户端常只取其一
        if let png {
            written = writePasteboard(text: nil, png: png)
            guard await pasteIfReady(pid: pid, bundleID: target.bundleID, editor: editor) else { return .copiedOnly }
        }
        if !text.isEmpty {
            written = writePasteboard(text: text, png: nil)
            guard await pasteIfReady(pid: pid, bundleID: target.bundleID, editor: editor) else { return png == nil ? .copiedOnly : .filled }
        }

        guard autoSubmit else { return .filled }
        try? await Task.sleep(for: png == nil ? pasteSettleDelay : imageUploadDelay)
        guard await focusedEditor(pid: pid, bundleID: target.bundleID) == editor else { return .filled }
        postKey(kVK_Return, flags: [])
        return .submitted
    }

    /// 目标仍在前台时，返回聚焦的消息输入框标识（防用户中途切走、或焦点跑到搜索框后误发按键）
    @MainActor
    private static func focusedEditor(pid: pid_t, bundleID: String) async -> Int? {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return nil }
        return await AXService.shared.focusedTextInputToken(pid: pid, bundleID: bundleID)
    }

    @MainActor
    private static func pasteIfReady(pid: pid_t, bundleID: String, editor: Int) async -> Bool {
        guard await focusedEditor(pid: pid, bundleID: bundleID) == editor else { return false }
        postKey(kVK_ANSI_V, flags: .maskCommand)
        try? await Task.sleep(for: pasteSettleDelay) // 让客户端读完剪贴板再改写
        return true
    }

    private static func postKey(_ key: Int, flags: CGEventFlags) {
        guard let source = CGEventSource(stateID: .privateState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(key), keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(key), keyDown: false) else { return }
        down.flags = flags
        up.flags = flags
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }

    /// Something copied in the meantime is the user's own and stays.
    @MainActor
    static func restoreClipboard(_ saved: [AXService.PasteboardSnapshotItem], to pb: NSPasteboard, ifStill written: Int) {
        guard pb.changeCount == written else { return }
        AXService.shared.restorePasteboardSnapshot(saved, to: pb)
    }

    /// The change count of the clipboard afterwards.
    @MainActor
    private static func writePasteboard(text: String?, png: Data?) -> Int {
        let pb = NSPasteboard.general
        let item = NSPasteboardItem()
        if let png {
            item.setData(png, forType: .png)
            if let tiff = NSImage(data: png)?.tiffRepresentation {
                item.setData(tiff, forType: .tiff)
            }
        }
        if let text, !text.isEmpty {
            item.setString(text, forType: .string)
        }
        guard !item.types.isEmpty else { return pb.changeCount }
        pb.clearContents()
        pb.writeObjects([item])
        return pb.changeCount
    }
}

// MARK: - 2. CLI AI Runner (claude --restricted / codex exec / Terminal Launch)

public enum CLIAIRunner {
    private final class BoundedPipeAccumulator: @unchecked Sendable {
        private let lock = NSLock()
        private var buffer = Data()
        private var didReachEOF = false
        private let eofSemaphore = DispatchSemaphore(value: 0)
        private let maxBytes: Int

        init(maxBytes: Int = 65_536) {
            self.maxBytes = maxBytes
        }

        func startDraining(_ handle: FileHandle) {
            handle.readabilityHandler = { [weak self] fh in
                let chunk = fh.availableData
                if chunk.isEmpty {
                    fh.readabilityHandler = nil
                    guard let self else { return }
                    self.lock.lock()
                    let firstEOF = !self.didReachEOF
                    self.didReachEOF = true
                    self.lock.unlock()
                    if firstEOF {
                        self.eofSemaphore.signal()
                    }
                    return
                }
                guard let self else { return }
                self.lock.lock()
                let remaining = self.maxBytes - self.buffer.count
                if remaining > 0 {
                    self.buffer.append(chunk.prefix(remaining))
                }
                self.lock.unlock()
            }
        }

        /// Bounded non-blocking drain after process exit: never hangs even if an orphaned grandchild still holds stderr open!
        func finishAndRead(_ handle: FileHandle, waitTimeoutMs: Int = 150) -> String {
            let alreadyEOF = lock.withLock { didReachEOF }
            if !alreadyEOF {
                _ = eofSemaphore.wait(timeout: .now() + .milliseconds(waitTimeoutMs))
            }
            handle.readabilityHandler = nil
            return lock.withLock {
                String(data: buffer, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            }
        }
    }

    /// Incremental UTF-8 chunk decoder that carries trailing split multi-byte sequences across pipe read boundaries so CJK text never turns into ``!
    private final class IncrementalUTF8Decoder: @unchecked Sendable {
        private let lock = NSLock()
        private var pending = Data()

        func decode(_ chunk: Data) -> String {
            lock.withLock {
                pending.append(chunk)
                let count = pending.count
                guard count > 0 else { return "" }

                // Inspect up to the last 3 bytes to see if an incomplete UTF-8 multi-byte character sits at the tail
                var trailingIncomplete = 0
                let inspectStart = max(0, count - 3)
                for idx in stride(from: count - 1, through: inspectStart, by: -1) {
                    let b = pending[idx]
                    if b < 0x80 {
                        // ASCII byte -> everything up to and including this byte is complete
                        break
                    } else if (b & 0xC0) == 0xC0 {
                        // Leading byte of a multi-byte sequence
                        let expectedLen: Int
                        if (b & 0xE0) == 0xC0 { expectedLen = 2 }
                        else if (b & 0xF0) == 0xE0 { expectedLen = 3 }
                        else if (b & 0xF8) == 0xF0 { expectedLen = 4 }
                        else { expectedLen = 1 }
                        let available = count - idx
                        if available < expectedLen {
                            trailingIncomplete = available
                        }
                        break
                    }
                }

                let splitIndex = count - trailingIncomplete
                guard splitIndex > 0 else { return "" }
                let complete = pending.prefix(splitIndex)
                pending = trailingIncomplete > 0 ? Data(pending.suffix(trailingIncomplete)) : Data()
                return String(decoding: complete, as: UTF8.self)
            }
        }

        func flush() -> String {
            lock.withLock {
                guard !pending.isEmpty else { return "" }
                let str = String(decoding: pending, as: UTF8.self)
                pending.removeAll()
                return str
            }
        }
    }

    private final class OnceResumeGate: @unchecked Sendable {
        private let lock = NSLock()
        private var resumed = false
        func claim() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            guard !resumed else { return false }
            resumed = true
            return true
        }
    }

    private static func waitForExitNonBlocking(_ process: Process) async -> Int32 {
        if !process.isRunning {
            return process.terminationStatus
        }
        return await withCheckedContinuation { continuation in
            let gate = OnceResumeGate()
            process.terminationHandler = { proc in
                if gate.claim() {
                    continuation.resume(returning: proc.terminationStatus)
                }
            }
            if !process.isRunning, gate.claim() {
                continuation.resume(returning: process.terminationStatus)
            }
        }
    }

    private static func terminateProcessSafely(_ process: Process) {
        guard process.isRunning else { return }
        let pid = process.processIdentifier
        process.terminate()
        if pid > 0 {
            let childPGID = getpgid(pid)
            if childPGID == pid && childPGID != getpgrp() {
                _ = Darwin.kill(-childPGID, SIGTERM)
            }
        }
    }

    public static func streamHeadless(
        cli: CLIToolConfig,
        prompt: String,
        imageURL: URL?,
        onChunk: @escaping @Sendable (String) -> Void
    ) async throws {
        guard cli.isEnabled else {
            throw NSError(
                domain: "PopAllInOne.CLI",
                code: 403,
                userInfo: [NSLocalizedDescriptionKey: L(
                    "CLI tool \"\(cli.name)\" is disabled. Review and enable it in Settings › AI & Services › AI first.",
                    "命令行工具「\(cli.name)」当前已停用。请先在「设置 › AI 与服务 › AI 连接」中核对并启用。"
                )]
            )
        }
        _ = await LoginShellPathResolver.shared.ensureResolved()
        guard let executablePath = LoginShellPathResolver.shared.resolveExecutable(cli.executableNameOrPath) else {
            throw NSError(
                domain: "PopAllInOne.CLI",
                code: 404,
                userInfo: [NSLocalizedDescriptionKey: L(
                    "CLI tool `\(cli.executableNameOrPath)` was not found in PATH. Click Refresh PATH or check the executable path in Settings › AI & Services › AI.",
                    "未找到命令行工具 `\(cli.executableNameOrPath)`，请在「设置 › AI 与服务 › AI 连接」中点击重新检测 PATH 或检查路径。"
                )]
            )
        }

        // Create isolated single-request empty directory; destroy immediately upon completion!
        let isolatedDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PopAllInOneCLIRun_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: isolatedDir, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: isolatedDir)
        }

        var localImagePath: String?
        if let imageData = try AIImageAttachment.read(imageURL) {
            let stagedURL = isolatedDir.appendingPathComponent("capture.png")
            try imageData.write(to: stagedURL)
            localImagePath = stagedURL.path
        }

        switch cli.kind {
        case .claudeCode:
            try await runClaudeRestricted(
                executablePath: executablePath,
                isolatedDir: isolatedDir,
                prompt: prompt,
                stagedImageName: localImagePath != nil ? "capture.png" : nil,
                onChunk: onChunk
            )

        case .codexCLI:
            try await runCodexReadOnly(
                executablePath: executablePath,
                isolatedDir: isolatedDir,
                prompt: prompt,
                stagedImagePath: localImagePath,
                onChunk: onChunk
            )

        case .custom:
            try await runCustomCLITemplate(
                executablePath: executablePath,
                template: cli.customCommandTemplate,
                isolatedDir: isolatedDir,
                prompt: prompt,
                stagedImagePath: localImagePath,
                onChunk: onChunk
            )
        }
    }

    @MainActor
    public static func launchInTerminal(
        cli: CLIToolConfig,
        prompt: String,
        imageURL: URL?,
        preferredTerminalBundleID: String
    ) throws {
        guard cli.isEnabled else {
            throw NSError(
                domain: "PopAllInOne.CLI",
                code: 403,
                userInfo: [NSLocalizedDescriptionKey: L(
                    "CLI tool \"\(cli.name)\" is disabled and cannot be launched in Terminal.",
                    "命令行工具「\(cli.name)」当前已停用，无法在终端运行。"
                )]
            )
        }
        guard let executablePath = LoginShellPathResolver.shared.resolveExecutable(cli.executableNameOrPath) else {
            throw NSError(
                domain: "PopAllInOne.CLI",
                code: 404,
                userInfo: [NSLocalizedDescriptionKey: L("CLI tool `\(cli.executableNameOrPath)` not found", "未找到命令行工具 `\(cli.executableNameOrPath)`")]
            )
        }

        let sessionDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PopAllInOneTerm_\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: sessionDir, withIntermediateDirectories: true)

        var promptWithImage = prompt
        if let imageData = try AIImageAttachment.read(imageURL) {
            let staged = sessionDir.appendingPathComponent("capture.png")
            try imageData.write(to: staged)
            promptWithImage = L("Attached screenshot path: \(staged.path)\n\n\(prompt)", "参考截图路径：\(staged.path)\n\n\(prompt)")
        }

        let promptFile = sessionDir.appendingPathComponent("prompt.txt")
        try promptWithImage.write(to: promptFile, atomically: true, encoding: .utf8)

        let scriptURL = sessionDir.appendingPathComponent("run_ai.command")
        let escapedExec = shellSingleQuote(executablePath)
        let escapedDir = shellSingleQuote(sessionDir.path)
        // `--` ends options: keeps `-i <FILE>...` from eating the prompt and a prompt starting with `-` from being read as a flag.
        let scriptBody: String
        switch cli.kind {
        case .claudeCode:
            scriptBody = """
            #!/bin/zsh -il
            cd \(escapedDir)
            \(escapedExec) -- "$(cat prompt.txt)"
            """
        case .codexCLI:
            let imgFlag = imageURL != nil ? "-i capture.png " : ""
            scriptBody = """
            #!/bin/zsh -il
            cd \(escapedDir)
            \(escapedExec) \(imgFlag)-- "$(cat prompt.txt)"
            """
        case .custom:
            scriptBody = """
            #!/bin/zsh -il
            cd \(escapedDir)
            \(escapedExec) "$(cat prompt.txt)"
            """
        }

        try scriptBody.write(to: scriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

        if let termURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: preferredTerminalBundleID) {
            NSWorkspace.shared.open([scriptURL], withApplicationAt: termURL, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.open(scriptURL)
        }
    }

    // MARK: - Specific Subprocess Runners

    private static func runClaudeRestricted(
        executablePath: String,
        isolatedDir: URL,
        prompt: String,
        stagedImageName: String?,
        onChunk: @escaping @Sendable (String) -> Void
    ) async throws {
        var args = [
            "-p",
            "--restricted",
            "--output-format", "stream-json",
            "--verbose",
            "--include-partial-messages"
        ]

        let effectivePrompt: String
        if let stagedImageName {
            // `--restricted` confines `Read` strictly to `isolatedDir`, where ONLY `capture.png` exists;
            // `--allowedTools Read` pre-authorizes Read in non-interactive `-p` mode without hanging!
            args += ["--tools", "Read", "--allowedTools", "Read"]
            effectivePrompt = L(
                "First use the Read tool to inspect `\(stagedImageName)` in the current directory, then answer the request below directly (in the language of the request unless asked otherwise):\n\n\(prompt)",
                "请先用 Read 工具查看当前工作目录下的 `\(stagedImageName)` 图片，再直接回答以下请求（默认使用请求本身的语言）：\n\n\(prompt)"
            )
        } else {
            // Zero tools allowed: pure isolated Q&A!
            args += ["--tools", ""]
            effectivePrompt = prompt
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = args
        process.currentDirectoryURL = isolatedDir
        process.environment = LoginShellPathResolver.shared.mergedEnvironment()
        // `--tools` / `--allowedTools` are variadic and swallow a trailing prompt argument (Claude exits 1), so the prompt goes in on stdin.
        process.standardInput = try promptStdin(effectivePrompt, in: isolatedDir)

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        let errDrainer = BoundedPipeAccumulator()
        try process.run()
        errDrainer.startDraining(errPipe.fileHandleForReading)

        try await withTaskCancellationHandler {
            var emittedViaStreamDelta = false
            var fallbackResultText = ""

            for try await line in outPipe.fileHandleForReading.bytes.lines {
                try Task.checkCancellation()
                guard let data = line.data(using: .utf8),
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    continue
                }
                let type = json["type"] as? String ?? ""
                if type == "stream_event",
                   let event = json["event"] as? [String: Any],
                   let delta = event["delta"] as? [String: Any],
                   (delta["type"] as? String) == "text_delta",
                   let text = delta["text"] as? String,
                   !text.isEmpty {
                    emittedViaStreamDelta = true
                    onChunk(text)
                } else if type == "result",
                          let res = json["result"] as? String,
                          !res.isEmpty {
                    fallbackResultText = res
                }
            }

            let exitCode = await waitForExitNonBlocking(process)
            let errMsg = errDrainer.finishAndRead(errPipe.fileHandleForReading)
            if exitCode != 0 && emittedViaStreamDelta {
                let reason = errMsg.isEmpty ? L("exit code \(exitCode)", "退出码 \(exitCode)") : errMsg
                throw NSError(
                    domain: "PopAllInOne.ClaudeCLI",
                    code: Int(exitCode),
                    userInfo: [NSLocalizedDescriptionKey: L("Response interrupted: Claude CLI exited (\(reason))", "回复中断：Claude CLI 退出（\(reason)）")]
                )
            }
            if !emittedViaStreamDelta && !fallbackResultText.isEmpty {
                onChunk(fallbackResultText)
            } else if exitCode != 0 && !emittedViaStreamDelta {
                throw NSError(
                    domain: "PopAllInOne.ClaudeCLI",
                    code: Int(exitCode),
                    userInfo: [NSLocalizedDescriptionKey: errMsg.isEmpty ? L("Claude CLI exited with code \(exitCode)", "Claude CLI 退出码 \(exitCode)") : errMsg]
                )
            }
        } onCancel: {
            errPipe.fileHandleForReading.readabilityHandler = nil
            terminateProcessSafely(process)
        }
    }

    private static func runCodexReadOnly(
        executablePath: String,
        isolatedDir: URL,
        prompt: String,
        stagedImagePath: String?,
        onChunk: @escaping @Sendable (String) -> Void
    ) async throws {
        let lastMsgFile = isolatedDir.appendingPathComponent("codex_last.txt")
        var args = [
            "exec",
            "--ephemeral",
            "--skip-git-repo-check",
            "--ignore-user-config",
            "--json",
            "-s", "read-only",
            "-o", lastMsgFile.path
        ]
        if let stagedImagePath {
            args += ["-i", stagedImagePath]
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = args
        process.currentDirectoryURL = isolatedDir
        process.environment = LoginShellPathResolver.shared.mergedEnvironment()
        // `-i <FILE>...` is variadic and would eat a trailing prompt; with no PROMPT argument `codex exec` reads it from stdin.
        process.standardInput = try promptStdin(prompt, in: isolatedDir)

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        let errDrainer = BoundedPipeAccumulator()
        try process.run()
        errDrainer.startDraining(errPipe.fileHandleForReading)

        try await withTaskCancellationHandler {
            var emittedCleanAnswer = false
            for try await line in outPipe.fileHandleForReading.bytes.lines {
                try Task.checkCancellation()
                guard let data = line.data(using: .utf8),
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let eventType = json["type"] as? String else {
                    continue
                }
                if eventType == "item.completed",
                   let item = json["item"] as? [String: Any],
                   (item["type"] as? String) == "agent_message",
                   let text = item["text"] as? String,
                   !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    emittedCleanAnswer = true
                    onChunk(text)
                }
            }
            let exitCode = await waitForExitNonBlocking(process)
            let errStr = errDrainer.finishAndRead(errPipe.fileHandleForReading)

            if exitCode != 0 && emittedCleanAnswer {
                let reason = errStr.isEmpty ? L("exit code \(exitCode)", "退出码 \(exitCode)") : errStr
                throw NSError(
                    domain: "PopAllInOne.CodexCLI",
                    code: Int(exitCode),
                    userInfo: [NSLocalizedDescriptionKey: L("Response interrupted: Codex CLI exited (\(reason))", "回复中断：Codex CLI 退出（\(reason)）")]
                )
            }
            if !emittedCleanAnswer,
               let finalClean = try? String(contentsOf: lastMsgFile, encoding: .utf8),
               !finalClean.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                emittedCleanAnswer = true
                onChunk(finalClean)
            } else if exitCode != 0 && !emittedCleanAnswer {
                throw NSError(
                    domain: "PopAllInOne.CodexCLI",
                    code: Int(exitCode),
                    userInfo: [NSLocalizedDescriptionKey: errStr.isEmpty ? L("Codex CLI exited with code \(exitCode)", "Codex CLI 退出码 \(exitCode)") : errStr]
                )
            }
        } onCancel: {
            errPipe.fileHandleForReading.readabilityHandler = nil
            terminateProcessSafely(process)
        }
    }

    private static func runCustomCLITemplate(
        executablePath: String,
        template: String,
        isolatedDir: URL,
        prompt: String,
        stagedImagePath: String?,
        onChunk: @escaping @Sendable (String) -> Void
    ) async throws {
        let process = Process()
        let env = LoginShellPathResolver.shared.mergedEnvironment(extra: [
            "POP_PROMPT": prompt,
            "POP_IMAGE_PATH": stagedImagePath ?? ""
        ])
        process.environment = env
        process.currentDirectoryURL = isolatedDir
        process.standardInput = FileHandle.nullDevice

        if template.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            process.executableURL = URL(fileURLWithPath: executablePath)
            var args = [prompt]
            if let stagedImagePath {
                args.append(stagedImagePath)
            }
            process.arguments = args
        } else {
            let rendered = template
                .replacingOccurrences(of: "{{prompt}}", with: shellSingleQuote(prompt))
                .replacingOccurrences(of: "{{image_path}}", with: shellSingleQuote(stagedImagePath ?? ""))
            process.executableURL = URL(fileURLWithPath: "/bin/zsh")
            process.arguments = ["-c", rendered]
        }

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        let errDrainer = BoundedPipeAccumulator()
        try process.run()
        errDrainer.startDraining(errPipe.fileHandleForReading)

        try await withTaskCancellationHandler {
            var hasOutput = false
            // Stream raw UTF-8 chunks with multi-byte carry-over so blank lines AND split CJK chars across 8KB buffers stay intact!
            let utf8Decoder = IncrementalUTF8Decoder()
            let outStream = AsyncStream<String> { continuation in
                outPipe.fileHandleForReading.readabilityHandler = { fh in
                    let data = fh.availableData
                    if data.isEmpty {
                        fh.readabilityHandler = nil
                        let tail = utf8Decoder.flush()
                        if !tail.isEmpty { continuation.yield(tail) }
                        continuation.finish()
                        return
                    }
                    let text = utf8Decoder.decode(data)
                    if !text.isEmpty {
                        continuation.yield(text)
                    }
                }
                continuation.onTermination = { _ in
                    outPipe.fileHandleForReading.readabilityHandler = nil
                }
            }
            for await chunk in outStream {
                try Task.checkCancellation()
                hasOutput = true
                onChunk(chunk)
            }
            let exitCode = await waitForExitNonBlocking(process)
            let errMsg = errDrainer.finishAndRead(errPipe.fileHandleForReading)
            if exitCode != 0 && !hasOutput {
                throw NSError(
                    domain: "PopAllInOne.CustomCLI",
                    code: Int(exitCode),
                    userInfo: [NSLocalizedDescriptionKey: errMsg.isEmpty ? L("Custom CLI failed (exit code \(exitCode))", "自定义命令行运行失败（退出码 \(exitCode)）") : errMsg]
                )
            }
        } onCancel: {
            outPipe.fileHandleForReading.readabilityHandler = nil
            errPipe.fileHandleForReading.readabilityHandler = nil
            terminateProcessSafely(process)
        }
    }

    /// Prompt fed from a file in the isolated dir: no argv length limit, not visible in `ps`, never parsed as a flag, no SIGPIPE.
    private static func promptStdin(_ prompt: String, in dir: URL) throws -> FileHandle {
        let url = dir.appendingPathComponent("prompt.txt")
        try Data(prompt.utf8).write(to: url)
        return try FileHandle(forReadingFrom: url)
    }

    /// Runs a quick headless connectivity check for a CLI tool with a bounded timeout.
    public static func testConnection(cli: CLIToolConfig, timeoutSeconds: TimeInterval = 25) async -> Result<String, Error> {
        final class SnippetBox: @unchecked Sendable {
            private let lock = NSLock()
            private var value = ""
            func append(_ s: String) {
                lock.withLock {
                    if value.count < 60 { value += s }
                }
            }
            var text: String { lock.withLock { value } }
        }

        let start = ProcessInfo.processInfo.systemUptime
        let box = SnippetBox()
        do {
            try await withThrowingTaskGroup(of: Void.self) { group in
                group.addTask {
                    try await streamHeadless(cli: cli, prompt: "Reply with just OK.", imageURL: nil) { chunk in
                        box.append(chunk)
                    }
                }
                group.addTask {
                    try await Task.sleep(nanoseconds: UInt64(timeoutSeconds * 1_000_000_000))
                    throw NSError(
                        domain: "PopAllInOne.CLI",
                        code: 408,
                        userInfo: [NSLocalizedDescriptionKey: L(
                            "Connection test timed out (\(Int(timeoutSeconds))s); make sure the CLI is signed in",
                            "连接测试超时（超过 \(Int(timeoutSeconds)) 秒），请确认命令行工具已完成登录"
                        )]
                    )
                }
                try await group.next()
                group.cancelAll()
            }
            let ms = Int((ProcessInfo.processInfo.systemUptime - start) * 1000)
            let cleaned = box.text.trimmingCharacters(in: .whitespacesAndNewlines)
            return .success(L("Connected (\(ms) ms): \(cleaned.isEmpty ? "OK" : cleaned)", "连接成功（\(ms) ms）：\(cleaned.isEmpty ? "OK" : cleaned)"))
        } catch {
            return .failure(error)
        }
    }

    private static func shellSingleQuote(_ str: String) -> String {
        "'" + str.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

// MARK: - 3. Direct API Streaming Runner (OpenAI-Compatible / Anthropic / Gemini)

/// The picked capture must still be readable when we send. A missing file fails the request instead of silently
/// sending a text-only "look at this image" prompt.
public enum AIImageAttachment {
    public static func read(_ url: URL?) throws -> Data? {
        guard let url else { return nil }
        guard let data = try? CaptureImageCodec.readPNGData(at: url), !data.isEmpty else {
            throw NSError(
                domain: "PopAllInOne.AI",
                code: 410,
                userInfo: [NSLocalizedDescriptionKey: L("Screenshot is no longer available; please capture again", "截图已过期或被清理，请重新截图后再发送")]
            )
        }
        return data
    }

    /// The image as an API request carries it. A large PNG becomes a JPEG: Claude refuses images over 10 MB in Base64, and
    /// a full-screen PNG gets there. `maxEdge` is the size the service scales down to anyway.
    static func forUpload(_ png: Data, maxEdge: Int?) -> (data: Data, mimeType: String) {
        let original = (png, "image/png")
        guard let source = CGImageSourceCreateWithData(png as CFData, nil),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? Int, let height = info[kCGImagePropertyPixelHeight] as? Int else { return original }
        let edge = min(max(width, height), maxEdge ?? .max)
        guard png.count > 1_000_000 || edge < max(width, height) else { return original }
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: edge
        ] as [CFString: Any]
        let jpeg = NSMutableData()
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              // JPEG has no transparency: put the picture on white, or see-through parts turn black.
              let canvas = CGContext(
                  data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
              ) else { return original }
        let frame = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        canvas.setFillColor(CGColor(gray: 1, alpha: 1))
        canvas.fill(frame)
        canvas.draw(image, in: frame)
        guard let flat = canvas.makeImage(),
              let destination = CGImageDestinationCreateWithData(jpeg, UTType.jpeg.identifier as CFString, 1, nil) else { return original }
        CGImageDestinationAddImage(destination, flat, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return original }
        return (jpeg as Data, "image/jpeg")
    }
}

public enum DirectAPIAIRunner {
    public static func stream(
        provider: APIProviderConfig,
        messages: [(role: String, text: String)],
        imageURL: URL?,
        onChunk: @escaping @Sendable (String) -> Void
    ) async throws {
        let apiKey = KeychainStore.readAPIKey(for: provider.id, destination: provider.baseURL) ?? ""
        if provider.requiresAPIKey && apiKey.isEmpty,
           let bound = KeychainStore.boundHostMismatch(for: provider.id, destination: provider.baseURL) {
            throw NSError(
                domain: "PopAllInOne.API",
                code: 401,
                userInfo: [NSLocalizedDescriptionKey: L(
                    "The saved API key for \(provider.displayName) is bound to \(bound). Because the Base URL changed, the request was blocked. Re-save your key in Settings › AI & Services › AI.",
                    "\(provider.displayName) 的密钥绑定于 \(bound)，Base URL 已更改，为防泄露未发送请求。请在「设置 › AI 与服务 › AI 连接」中重新保存密钥。"
                )]
            )
        }
        if provider.requiresAPIKey && apiKey.isEmpty {
            throw NSError(
                domain: "PopAllInOne.API",
                code: 401,
                userInfo: [NSLocalizedDescriptionKey: L(
                    "No API key configured for \(provider.displayName). Add one in Settings › AI & Services › AI (stored in macOS Keychain).",
                    "尚未在「设置 › AI 与服务 › AI 连接」中为 \(provider.displayName) 保存 API Key（存储于 macOS 钥匙串）。"
                )]
            )
        }

        let image = provider.supportsVision ? try AIImageAttachment.read(imageURL).map {
            AIImageAttachment.forUpload($0, maxEdge: provider.protocolKind == .anthropic ? 2576 : nil)
        } : nil
        let request = try buildRequest(provider: provider, apiKey: apiKey, messages: messages, image: image)

        let (bytes, response): (URLSession.AsyncBytes, URLResponse)
        do {
            (bytes, response) = try await URLSession.shared.bytes(for: request)
        } catch let error as URLError where [.cannotConnectToHost, .cannotFindHost, .networkConnectionLost].contains(error.code) {
            throw NSError(
                domain: "PopAllInOne.API",
                code: error.errorCode,
                userInfo: [NSLocalizedDescriptionKey: L(
                    "Cannot connect to \(provider.displayName) (\(AIRecipient.endpoint(provider.baseURL))). If using a local gateway, make sure Ollama or magpie is running.",
                    "无法连接 \(provider.displayName)（\(AIRecipient.endpoint(provider.baseURL))）：若为本地服务，请确认 Ollama 或 magpie 已启动。"
                )]
            )
        }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            var errorBody = ""
            for try await line in bytes.lines {
                errorBody += line
                if errorBody.count > 1200 { break }
            }
            // OpenAI / Anthropic / Gemini / magpie all wrap the reason as {"error": {"message": …}}
            if let json = try? JSONSerialization.jsonObject(with: Data(errorBody.utf8)) as? [String: Any],
               let message = (json["error"] as? [String: Any])?["message"] as? String {
                errorBody = message
            }
            throw NSError(
                domain: "PopAllInOne.API",
                code: http.statusCode,
                userInfo: [NSLocalizedDescriptionKey: L(
                    "\(provider.displayName) request failed (HTTP \(http.statusCode)): \(errorBody)",
                    "\(provider.displayName) 请求失败（HTTP \(http.statusCode)）：\(errorBody)"
                )]
            )
        }

        var emitted = false
        var cutShort: String?
        let emit: (String) -> Void = { emitted = true; onChunk($0) }
        for try await line in bytes.lines {
            try Task.checkCancellation()
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("data:") else { continue }
            let payload = String(trimmed.dropFirst(5)).trimmingCharacters(in: .whitespaces)
            if payload == "[DONE]" { break }
            guard let data = payload.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                continue
            }
            // Gateways (magpie, OpenRouter…) and Anthropic report mid-stream failures as an `error` event after HTTP 200.
            if let err = json["error"] {
                let message = ((err as? [String: Any])?["message"] as? String) ?? "\(err)"
                throw NSError(domain: "PopAllInOne.API", code: 502, userInfo: [NSLocalizedDescriptionKey: L("\(provider.displayName) returned an error: \(message)", "\(provider.displayName) 返回错误：\(message)")])
            }

            cutShort = cutShortReason(json, provider.protocolKind) ?? cutShort
            switch provider.protocolKind {
            case .openAICompatible:
                if let choices = json["choices"] as? [[String: Any]],
                   let delta = choices.first?["delta"] as? [String: Any],
                   let content = delta["content"] as? String,
                   !content.isEmpty {
                    emit(content)
                }

            case .anthropic:
                if (json["type"] as? String) == "content_block_delta",
                   let delta = json["delta"] as? [String: Any],
                   let text = delta["text"] as? String,
                   !text.isEmpty {
                    emit(text)
                }

            case .gemini:
                if let candidates = json["candidates"] as? [[String: Any]],
                   let content = candidates.first?["content"] as? [String: Any],
                   let parts = content["parts"] as? [[String: Any]] {
                    for part in parts {
                        if let text = part["text"] as? String, !text.isEmpty {
                            emit(text)
                        }
                    }
                }
            }
        }
        // Thrown after the text went out: callers keep what they show, but never copy, replace or save half an answer as whole.
        if let cutShort {
            throw NSError(domain: "PopAllInOne.API", code: 206, userInfo: [NSLocalizedDescriptionKey: cutShort])
        }
        if !emitted {
            throw NSError(
                domain: "PopAllInOne.API",
                code: 204,
                userInfo: [NSLocalizedDescriptionKey: L(
                    "\(provider.displayName) returned an empty response. Check the model name \"\(provider.model)\" and Base URL.",
                    "\(provider.displayName) 未返回任何内容，请检查模型名称「\(provider.model)」或 Base URL 是否正确。"
                )]
            )
        }
    }

    /// Why a stream event says the answer is not whole, in words for the user. nil for every other event and a normal end.
    static func cutShortReason(_ event: [String: Any], _ kind: APIProtocolKind) -> String? {
        let reason: String?
        switch kind {
        case .openAICompatible:
            reason = (event["choices"] as? [[String: Any]])?.first?["finish_reason"] as? String
        case .anthropic:
            reason = (event["delta"] as? [String: Any])?["stop_reason"] as? String
        case .gemini:
            reason = (event["candidates"] as? [[String: Any]])?.first?["finishReason"] as? String
                ?? (event["promptFeedback"] as? [String: Any])?["blockReason"] as? String
        }
        switch reason {
        case "length", "max_tokens", "model_context_window_exceeded", "MAX_TOKENS":
            return L("The answer was cut off: the model reached its length limit. Try a shorter text or another model.", "回答不完整：已达到模型的长度上限。请缩短内容或换一个模型。")
        case "content_filter", "refusal", "SAFETY", "RECITATION", "BLOCKLIST", "PROHIBITED_CONTENT", "SPII", "OTHER":
            return L("The service stopped this answer under its content rules.", "服务方按其内容规则中止了这次回答。")
        default:
            return nil
        }
    }

    /// The shipped default models think before they answer unless told otherwise. What this app asks for is short and waited
    /// for, so they are asked to think little. Any other model or address gets no extra field it might refuse.
    private static func quickAnswerOptions(_ provider: APIProviderConfig) -> [String: Any] {
        guard let shipped = APIProviderConfig.defaultProviders.first(where: { $0.id == provider.id }),
              shipped.model == provider.model, shipped.baseURL == provider.baseURL else { return [:] }
        switch provider.id {
        case "api.openai": return ["reasoning_effort": "low"]
        case "api.anthropic": return ["output_config": ["effort": "low"]]
        case "api.gemini": return ["generationConfig": ["thinkingConfig": ["thinkingLevel": "low"]]]
        case "api.deepseek": return ["thinking": ["type": "disabled"]]
        default: return [:]
        }
    }

    static func buildRequest(
        provider: APIProviderConfig,
        apiKey: String,
        messages: [(role: String, text: String)],
        image: (data: Data, mimeType: String)?
    ) throws -> URLRequest {
        switch provider.protocolKind {
        case .openAICompatible:
            return try buildOpenAIRequest(provider: provider, apiKey: apiKey, messages: messages, image: image)
        case .anthropic:
            return try buildAnthropicRequest(provider: provider, apiKey: apiKey, messages: messages, image: image)
        case .gemini:
            return try buildGeminiRequest(provider: provider, apiKey: apiKey, messages: messages, image: image)
        }
    }

    /// Same auth per dialect for chat and the model list. Gemini's key goes in a header so it never lands in a URL or error text.
    private static func authorize(_ req: inout URLRequest, provider: APIProviderConfig, apiKey: String) {
        switch provider.protocolKind {
        case .openAICompatible:
            if !apiKey.isEmpty { req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization") }
        case .anthropic:
            req.setValue(apiKey, forHTTPHeaderField: "x-api-key")
            req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        case .gemini:
            req.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        }
    }

    /// `GET {base}/models`, as magpie / OpenAI / Anthropic (`data[].id`) and Gemini (`models[].name`) serve it.
    public static func listModels(provider: APIProviderConfig) async throws -> [String] {
        guard isHTTPURLString(provider.baseURL) else {
            throw NSError(domain: "PopAllInOne.API", code: 400, userInfo: [NSLocalizedDescriptionKey: L("Invalid Base URL; must start with http:// or https://", "Base URL 无效，需以 http:// 或 https:// 开头")])
        }
        let apiKey = KeychainStore.readAPIKey(for: provider.id, destination: provider.baseURL) ?? ""
        if provider.requiresAPIKey && apiKey.isEmpty {
            if let bound = KeychainStore.boundHostMismatch(for: provider.id, destination: provider.baseURL) {
                throw NSError(domain: "PopAllInOne.API", code: 401, userInfo: [NSLocalizedDescriptionKey: L("Saved key is bound to \(bound); re-save your API key first", "已保存的密钥绑定于 \(bound)，请先重新保存密钥")])
            }
            throw NSError(domain: "PopAllInOne.API", code: 401, userInfo: [NSLocalizedDescriptionKey: L("Save an API key for \(provider.displayName) before fetching models", "请先为 \(provider.displayName) 保存 API Key 再拉取模型列表")])
        }
        let cleanBase = provider.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(cleanBase)/models") else { throw URLError(.badURL) }
        var req = URLRequest(url: url)
        req.timeoutInterval = 10
        authorize(&req, provider: provider, apiKey: apiKey)
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await URLSession.shared.data(for: req)
        } catch let error as URLError where [.cannotConnectToHost, .cannotFindHost, .networkConnectionLost].contains(error.code) {
            throw NSError(
                domain: "PopAllInOne.API",
                code: error.errorCode,
                userInfo: [NSLocalizedDescriptionKey: L(
                    "Cannot connect to \(provider.displayName) (\(AIRecipient.endpoint(provider.baseURL))). Make sure Ollama or magpie is running.",
                    "无法连接 \(provider.displayName)（\(AIRecipient.endpoint(provider.baseURL))）：请确认 Ollama 或 magpie 已启动。"
                )]
            )
        }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            var preview = String(data: data.prefix(300), encoding: .utf8) ?? ""
            if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let message = (json["error"] as? [String: Any])?["message"] as? String {
                preview = message
            }
            throw NSError(domain: "PopAllInOne.API", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: L("Failed to fetch models (HTTP \(http.statusCode)): \(preview)", "拉取模型列表失败（HTTP \(http.statusCode)）：\(preview)")])
        }
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        if let list = json?["data"] as? [[String: Any]] {
            return list.compactMap { $0["id"] as? String }
        }
        let geminiRaw = (json?["models"] as? [[String: Any]] ?? [])
        let chatCapable = geminiRaw.filter { item in
            guard let methods = item["supportedGenerationMethods"] as? [String] else { return true }
            return methods.contains("generateContent")
        }
        let source = chatCapable.isEmpty ? geminiRaw : chatCapable
        return source.compactMap {
            ($0["name"] as? String).map { $0.hasPrefix("models/") ? String($0.dropFirst(7)) : $0 }
        }
    }

    private static func buildOpenAIRequest(
        provider: APIProviderConfig,
        apiKey: String,
        messages: [(role: String, text: String)],
        image: (data: Data, mimeType: String)?
    ) throws -> URLRequest {
        let cleanBase = provider.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(cleanBase)/chat/completions") else {
            throw URLError(.badURL)
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        authorize(&req, provider: provider, apiKey: apiKey)

        var apiMessages: [[String: Any]] = []
        for (idx, msg) in messages.enumerated() {
            if idx == 0, let image, msg.role == "user" {
                apiMessages.append([
                    "role": "user",
                    "content": [
                        ["type": "text", "text": msg.text],
                        ["type": "image_url", "image_url": ["url": "data:\(image.mimeType);base64,\(image.data.base64EncodedString())"]]
                    ]
                ])
            } else {
                apiMessages.append(["role": msg.role, "content": msg.text])
            }
        }

        let body: [String: Any] = [
            "model": provider.model,
            "stream": true,
            "messages": apiMessages
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body.merging(quickAnswerOptions(provider)) { $1 })
        return req
    }

    private static func buildAnthropicRequest(
        provider: APIProviderConfig,
        apiKey: String,
        messages: [(role: String, text: String)],
        image: (data: Data, mimeType: String)?
    ) throws -> URLRequest {
        let cleanBase = provider.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(cleanBase)/messages") else {
            throw URLError(.badURL)
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        authorize(&req, provider: provider, apiKey: apiKey)

        var apiMessages: [[String: Any]] = []
        for (idx, msg) in messages.enumerated() {
            if idx == 0, let image, msg.role == "user" {
                apiMessages.append([
                    "role": "user",
                    "content": [
                        [
                            "type": "image",
                            "source": [
                                "type": "base64",
                                "media_type": image.mimeType,
                                "data": image.data.base64EncodedString()
                            ]
                        ],
                        ["type": "text", "text": msg.text]
                    ]
                ])
            } else {
                apiMessages.append(["role": msg.role, "content": msg.text])
            }
        }

        let body: [String: Any] = [
            "model": provider.model,
            // Counts the model's thinking too. Every current Claude model takes this much.
            "max_tokens": 32_000,
            "stream": true,
            "messages": apiMessages
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body.merging(quickAnswerOptions(provider)) { $1 })
        return req
    }

    private static func buildGeminiRequest(
        provider: APIProviderConfig,
        apiKey: String,
        messages: [(role: String, text: String)],
        image: (data: Data, mimeType: String)?
    ) throws -> URLRequest {
        let cleanBase = provider.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(cleanBase)/models/\(provider.model):streamGenerateContent?alt=sse") else {
            throw URLError(.badURL)
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        authorize(&req, provider: provider, apiKey: apiKey)

        var contents: [[String: Any]] = []
        for (idx, msg) in messages.enumerated() {
            var parts: [[String: Any]] = [["text": msg.text]]
            if idx == 0, let image, msg.role == "user" {
                parts.insert([
                    "inline_data": [
                        "mime_type": image.mimeType,
                        "data": image.data.base64EncodedString()
                    ]
                ], at: 0)
            }
            contents.append([
                "role": msg.role == "assistant" ? "model" : "user",
                "parts": parts
            ])
        }

        req.httpBody = try JSONSerialization.data(withJSONObject: ["contents": contents].merging(quickAnswerOptions(provider)) { $1 })
        return req
    }

    public static func testConnection(provider: APIProviderConfig) async -> Result<String, Error> {
        final class SnippetBox: @unchecked Sendable {
            private let lock = NSLock()
            private var value = ""
            func append(_ s: String) {
                lock.withLock {
                    if value.count < 40 { value += s }
                }
            }
            var text: String { lock.withLock { value } }
        }

        let start = ProcessInfo.processInfo.systemUptime
        let box = SnippetBox()
        do {
            try await stream(
                provider: provider,
                messages: [("user", "Reply with just OK.")],
                imageURL: nil
            ) { chunk in
                box.append(chunk)
            }
            let ms = Int((ProcessInfo.processInfo.systemUptime - start) * 1000)
            let cleaned = box.text.trimmingCharacters(in: .whitespacesAndNewlines)
            return .success(L("Connected (\(ms) ms): \(cleaned.isEmpty ? "OK" : cleaned)", "连接成功（\(ms) ms）：\(cleaned.isEmpty ? "OK" : cleaned)"))
        } catch {
            return .failure(error)
        }
    }
}

// MARK: - Who receives a send, and what it carries (shown in the AI menu)

public enum AIRecipient {
    public static func endpoint(_ baseURL: String) -> String {
        guard let url = URL(string: baseURL), let host = url.host?.lowercased() else {
            return L("Invalid endpoint URL", "接口地址无效")
        }
        let port = url.port.map { ":\($0)" } ?? ""
        let local = host == "localhost" || host == "127.0.0.1" || host == "::1" || host.hasSuffix(".local")
        return local
            ? L("Local service \(host)\(port)", "本机服务 \(host)\(port)")
            : L("Sends to \(host)\(port)", "发往 \(host)\(port)")
    }

    /// A CLI runs locally; whether it then calls a server is up to that tool, so never claim offline.
    public static func cli(_ executable: String) -> String {
        let bin = (executable as NSString).lastPathComponent
        return L("Runs `\(bin)` locally (network access depends on that CLI)", "本机运行 \(bin)，联网与否由它决定")
    }

    public static func material(text: String?, hasImage: Bool) -> String {
        var parts: [String] = []
        if let text, !text.isEmpty {
            parts.append(L("\(text.count) chars", "文字 \(text.count) 字"))
        }
        if hasImage {
            parts.append(L("1 screenshot", "截图 1 张"))
        }
        return parts.joined(separator: " · ")
    }
}
