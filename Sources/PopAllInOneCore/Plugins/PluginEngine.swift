@_exported import PopAllInOnePluginKit
import Foundation
import AppKit

// MARK: - App-side Matching

extension PluginContentType {
    public func isRecognized(in analysis: SmartContentAnalysis) -> Bool {
        switch self {
        case .url: return analysis.url != nil
        case .email: return analysis.email != nil
        case .phone: return analysis.phoneNumber != nil
        case .path: return analysis.existingLocalFileURL != nil
        case .color: return analysis.color != nil
        case .time: return analysis.timestampDate != nil
        case .math: return analysis.mathFormattedResult != nil
        case .json: return analysis.prettyJSON != nil
        case .jwt: return analysis.decodedJWTMarkdown != nil
        case .base64: return analysis.decodedBase64 != nil
        case .urlencoded: return analysis.decodedURLText != nil
        case .cron: return analysis.cronDescription != nil
        case .command: return analysis.cleanShellCommand != nil
        case .code: return analysis.isCodeOrError
        case .word: return analysis.singleLookupWord != nil
        }
    }
}

extension PluginDefinition {
    /// Only the start of the selection is tested: this runs on every selection (hot path, DEVELOPMENT.md 3.6).
    /// `analysis` is nil for images. It follows the user's detection switches, so a kind turned off in Settings never matches.
    public func matches(_ text: String?, analysis: SmartContentAnalysis? = nil) -> Bool {
        if let analysis, !contentTypes.isEmpty, !contentTypes.contains(where: { $0.isRecognized(in: analysis) }) { return false }
        guard let matchRegex else { return true }
        guard let text, let regex = try? NSRegularExpression(pattern: matchRegex) else { return false }
        // A pattern like `(a+)+$` can backtrack for minutes and freeze every selection, so matching gets a time budget.
        let sample = String(text.prefix(2000))
        let deadline = Date().addingTimeInterval(0.03)
        var isMatch = false
        regex.enumerateMatches(in: sample, options: [.reportProgress], range: NSRange(sample.startIndex..., in: sample)) { result, _, stop in
            if result != nil { isMatch = true }
            if isMatch || Date() > deadline { stop.pointee = true }
        }
        return isMatch
    }

    public func toActionDescriptor() -> ActionDescriptor {
        ActionDescriptor(
            id: actionID,
            title: name,
            icon: ActionIcon.parse(iconRaw),
            category: isScriptPlugin ? .scriptPlugin : .declarativePlugin,
            supportedKinds: Set(supportedKinds),
            requiresEditable: requiresEditable
        )
    }
}

// MARK: - Plugin Store & Subprocess Runner

@MainActor
public final class PluginStore: ObservableObject {
    public static let shared = PluginStore()

    @Published public private(set) var plugins: [PluginDefinition] = []

    /// Fired after a user approves & saves a plugin (used by iCloud sync to push changes).
    public var onPluginSaved: ((PluginDefinition) -> Void)?
    /// Fired after a user deletes a plugin (used by iCloud sync to record a deletion tombstone).
    public var onPluginDeleted: ((String) -> Void)?

    private let directoryURL: URL

    public init(directoryURL: URL? = nil) {
        self.directoryURL = directoryURL ?? AppSettings.shared.pluginsDirectoryURL
        try? FileManager.default.createDirectory(at: self.directoryURL, withIntermediateDirectories: true)
        reload()
    }

    public func reload() {
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: nil
        ) else {
            plugins = []
            return
        }
        var loaded: [PluginDefinition] = []
        for url in urls.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) where url.pathExtension == "paio" {
            if let text = try? String(contentsOf: url, encoding: .utf8),
               let parsed = try? PluginParser.parse(text) {
                loaded.append(parsed)
            }
        }
        plugins = loaded
    }

    /// Refuses to overwrite a plugin with the same ID unless the user confirmed replacing it in the review dialog.
    public func saveApprovedPlugin(_ plugin: PluginDefinition, replacingExisting: Bool = false) throws {
        // Last gate for every install path (file, selection, backup, iCloud).
        guard plugin.signatureStatus != .invalid else { throw PluginPackageError.badSignature }
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        let fileURL = directoryURL.appendingPathComponent("\(plugin.id).paio")
        if !replacingExisting && FileManager.default.fileExists(atPath: fileURL.path) {
            throw NSError(domain: "PopAllInOne.Plugin", code: 409, userInfo: [
                NSLocalizedDescriptionKey: L(
                    "A plugin with ID \"\(plugin.id)\" is already installed. Change `id` or `name` before installing.",
                    "已存在相同 ID 的插件（\(plugin.id)），未覆盖。请修改插件的 id 或 name 后再安装。"
                )
            ])
        }
        try plugin.rawSource.write(to: fileURL, atomically: true, encoding: .utf8)
        reload()
        onPluginSaved?(plugin)
    }

    public func fileURL(for id: String) -> URL {
        directoryURL.appendingPathComponent("\(id).paio")
    }

    public func plugin(id: String) -> PluginDefinition? {
        plugins.first(where: { $0.id == id })
    }

    public func deletePlugin(id: String, notifySync: Bool = true) {
        let fileURL = fileURL(for: id)
        try? FileManager.default.removeItem(at: fileURL)
        reload()
        if notifySync {
            onPluginDeleted?(id)
        }
    }
}

extension PluginRunner {
    /// Runs a script plugin in `PluginSandbox` (default 30s timeout, 1MB output cap).
    public static func executeSubprocessScript(
        plugin: PluginDefinition,
        payload: CapturePayload,
        timeoutSeconds: TimeInterval = 30.0
    ) async throws -> String {
        _ = await LoginShellPathResolver.shared.ensureResolved()
        let inputText = payload.text ?? ""
        let tempScriptDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PopPluginExec_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempScriptDir, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: tempScriptDir)
        }

        let imagePath: String
        if let rawURL = payload.imageURL {
            if let materialized = try? CaptureImageCodec.materializeTemporaryPlaintextPNG(from: rawURL, in: tempScriptDir) {
                imagePath = materialized.path
            } else {
                imagePath = rawURL.path
            }
        } else {
            imagePath = ""
        }

        let process = Process()
        process.currentDirectoryURL = tempScriptDir
        // Built from scratch: the user's shell environment often holds API keys and tokens.
        process.environment = [
            "PATH": LoginShellPathResolver.shared.currentPathEnvironment,
            "HOME": NSHomeDirectory(),
            "USER": NSUserName(),
            "LANG": ProcessInfo.processInfo.environment["LANG"] ?? "en_US.UTF-8",
            "TMPDIR": tempScriptDir.path,
            "TMPPREFIX": tempScriptDir.appendingPathComponent("zsh").path, // zsh here-documents
            "POP_IMAGE_PATH": imagePath,
            "POP_SOURCE_APP": payload.sourceBundleID ?? "",
            "POP_IS_EDITABLE": payload.isEditable ? "1" : "0"
        ]
        let command: [String]

        switch plugin.execution {
        case .shell(let script):
            let scriptFile = tempScriptDir.appendingPathComponent("script.zsh")
            try script.write(to: scriptFile, atomically: true, encoding: .utf8)
            command = ["/bin/zsh", scriptFile.path, imagePath]

        case .python(let script):
            let scriptFile = tempScriptDir.appendingPathComponent("script.py")
            try script.write(to: scriptFile, atomically: true, encoding: .utf8)
            let found = LoginShellPathResolver.shared.resolveExecutable("python3") ?? systemPythonShim
            command = [found == systemPythonShim ? resolvedSystemPython : found, scriptFile.path, imagePath]

        case .appleScript(let script):
            let scriptFile = tempScriptDir.appendingPathComponent("script.scpt")
            try script.write(to: scriptFile, atomically: true, encoding: .utf8)
            command = ["/usr/bin/osascript", scriptFile.path, imagePath]

        case .javaScript(let script):
            let scriptFile = tempScriptDir.appendingPathComponent("script.js")
            try script.write(to: scriptFile, atomically: true, encoding: .utf8)
            command = ["/usr/bin/osascript", "-l", "JavaScript", scriptFile.path, imagePath]

        case .openURL, .aiPrompt:
            return ""
        }
        let launch = try PluginSandbox.wrap(command, permissions: plugin.permissions, workDirectory: tempScriptDir)
        // `Process` decomposes environment values ("é" becomes "e" + accent, Hangul splits into letters), which would
        // silently change text a plugin puts back. zsh reads the selection from a file instead, then becomes the script.
        let textFile = tempScriptDir.appendingPathComponent("selection.txt")
        try Data(inputText.utf8).write(to: textFile)
        // POPCLIP_TEXT: imported PopClip scripts.
        let exportText = #"zmodload zsh/mapfile; export POP_TEXT="$mapfile[$1]" POPCLIP_TEXT="$mapfile[$1]"; shift; exec "$@""#
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-fc", exportText, "pop", textFile.path] + launch

        let inPipe = Pipe()
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardInput = inPipe
        process.standardOutput = outPipe
        process.standardError = errPipe

        return try await Task.detached(priority: .userInitiated) {
            // Blocking waits (usleep, DispatchGroup) live in a plain function: not allowed directly in async code.
            func runBlocking() throws -> String {
                try process.run()
                // Drain stdout/stderr while the script runs and feed stdin from another queue: reading only after exit
                // deadlocks once the output passes the 64 KB pipe buffer, and a blocked stdin write would stall the timer.
                let maxBytes = 1_048_576 // 1MB cap
                let group = DispatchGroup()
                let outReader = BoundedPipeReader(cap: maxBytes)
                let errReader = BoundedPipeReader(cap: maxBytes)
                outReader.drain(handle: outPipe.fileHandleForReading, group: group)
                errReader.drain(handle: errPipe.fileHandleForReading, group: group)
                let inputData = inputText.data(using: .utf8) ?? Data()
                DispatchQueue.global(qos: .userInitiated).async {
                    if !inputData.isEmpty { try? inPipe.fileHandleForWriting.write(contentsOf: inputData) }
                    try? inPipe.fileHandleForWriting.close()
                }

                let deadline = Date().addingTimeInterval(timeoutSeconds)
                while process.isRunning && Date() < deadline {
                    usleep(20_000)
                }
                if process.isRunning {
                    process.terminate()
                    usleep(500_000)
                    if process.isRunning { kill(process.processIdentifier, SIGKILL) }
                    throw NSError(
                        domain: "PopAllInOne.Plugin",
                        code: 408,
                        userInfo: [NSLocalizedDescriptionKey: L(
                            "Plugin \"\(plugin.name)\" timed out after \(Int(timeoutSeconds))s and was terminated",
                            "插件「\(plugin.name)」运行超过 \(Int(timeoutSeconds)) 秒，已自动终止"
                        )]
                    )
                }
                _ = group.wait(timeout: .now() + 2)

                guard let stdoutRaw = String(data: outReader.data, encoding: .utf8) else {
                    throw NSError(domain: "PopAllInOne.Plugin", code: 422,
                                  userInfo: [NSLocalizedDescriptionKey: L(
                                    "Plugin \"\(plugin.name)\" produced non-UTF-8 output",
                                    "插件「\(plugin.name)」的输出不是有效的 UTF-8 文本"
                                  )])
                }
                let stdoutStr = stdoutRaw.trimmingCharacters(in: .newlines)
                // Any non-zero exit is a failure, even with partial output: a half-done result must never replace the original.
                if process.terminationStatus != 0 {
                    let stderrStr = String(data: errReader.data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    let fallbackExit = L("Script exited with code \(process.terminationStatus)", "脚本退出码 \(process.terminationStatus)")
                    throw NSError(
                        domain: "PopAllInOne.Plugin",
                        code: Int(process.terminationStatus),
                        userInfo: [NSLocalizedDescriptionKey: (stderrStr.isEmpty ? fallbackExit : stderrStr)
                            + sandboxHint(stderr: stderrStr, plugin: plugin)]
                    )
                }
                return stdoutStr
            }
            return try runBlocking()
        }.value
    }

    /// `/usr/bin/python3` is a shim that asks `xcrun` for the real one; inside the sandbox that is slow and noisy.
    private static let systemPythonShim = "/usr/bin/python3"
    private static let resolvedSystemPython: String = {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        process.arguments = ["-f", "python3"]
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return systemPythonShim }
        let path = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        process.waitUntilExit()
        return FileManager.default.isExecutableFile(atPath: path) ? path : systemPythonShim
    }()

    /// A blocked call looks like a plain bug to the author, so say which permission is missing.
    private static func sandboxHint(stderr: String, plugin: PluginDefinition) -> String {
        guard !plugin.hasFullAccess else { return "" }
        let low = stderr.lowercased()
        if !plugin.permissions.contains(.network),
           ["could not resolve host", "nodename nor servname", "network is unreachable"].contains(where: low.contains) {
            return L(
                "\nThis plugin does not declare network access (`permissions: network`).",
                "\n该插件未声明联网权限（permissions: network）"
            )
        }
        if low.contains("operation not permitted") {
            return L(
                "\nBlocked by sandbox. Write temporary files to $TMPDIR; declare `permissions: files` to access personal folders.",
                "\n沙盒拦截了该操作。临时文件请写入 $TMPDIR；读写个人文件夹需声明 permissions: files"
            )
        }
        return ""
    }
}

// MARK: - Developer Guide (one document for the in-app page, the AI prompt and the repository)

public enum PluginDeveloperGuide {
    public static let englishMarkdown: String = {
        guard let url = Bundle.module.url(forResource: "PluginGuide", withExtension: "md"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return "" }
        return text
    }()

    public static let chineseMarkdown: String = {
        guard let url = Bundle.module.url(forResource: "PluginGuide.zh-Hans", withExtension: "md"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return "" }
        return text
    }()

    public static var markdown: String {
        if PopLocalization.isChinese, !chineseMarkdown.isEmpty {
            return chineseMarkdown
        }
        return englishMarkdown
    }

    public static func buildExternalAIPrompt(userRequirement: String = "") -> String {
        let requirement = userRequirement.trimmingCharacters(in: .whitespacesAndNewlines)
        if PopLocalization.isChinese {
            return """
            请按照下方格式文档，为 macOS 工具 PopAllInOne 编写一个插件。
            只输出一个以 `\(PluginParser.header)` 开头的代码块，不要使用文档中未定义的字段。
            能用 open 或 ai 实现时不要写脚本；使用脚本时仅声明必需的 permissions。

            插件需求：
            \(requirement.isEmpty ? "（在此填写需求，比如：用必应词典查询选中的单词）" : requirement)

            ---

            \(markdown)
            """
        }
        return """
        Write a plugin for the macOS utility PopAllInOne following the specification below.
        Output a single code block starting with `\(PluginParser.header)` and do not invent undocumented fields.
        Prefer `open` or `ai` whenever possible; if a script is required, declare only the minimum necessary `permissions`.

        What I want the plugin to do:
        \(requirement.isEmpty ? "(Describe your goal here, e.g. look up the selected word on Cambridge Dictionary)" : requirement)

        ---

        \(markdown)
        """
    }
}
