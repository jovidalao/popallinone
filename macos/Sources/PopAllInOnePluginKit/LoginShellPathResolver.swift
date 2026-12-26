#if os(macOS)
import Foundation

public final class LoginShellPathResolver: @unchecked Sendable {
    public static let shared = LoginShellPathResolver()

    private let lock = NSLock()
    private var cachedPathString: String
    private var hasResolvedFromShell: Bool = false
    private var _revision: Int = 0

    /// Bumped whenever the resolved PATH changes so callers caching executable lookups know to re-check.
    public var revision: Int {
        lock.withLock { _revision }
    }

    private static let beginMarker = "__POPALLINONE_PATH_BEGIN__"
    private static let endMarker = "__POPALLINONE_PATH_END__"

    public init() {
        self.cachedPathString = Self.fallbackSearchPaths().joined(separator: ":")
    }

    public var currentPathEnvironment: String {
        lock.lock()
        defer { lock.unlock() }
        return cachedPathString
    }

    /// Asynchronously resolves interactive login shell `$PATH` (`zsh -ilc`) with a 3-second timeout so `.zshrc` tools like `pnpm` and `~/.local/bin` are discovered in GUI apps.
    @discardableResult
    public func refreshAsync() async -> String {
        let resolved = await Task.detached(priority: .utility) {
            Self.probeInteractiveLoginShellPath(timeoutSeconds: 3.0)
        }.value

        let merged = Self.mergePaths(shellPath: resolved, fallbacks: Self.fallbackSearchPaths())
        storeResolvedPath(merged)
        return merged
    }

    public func ensureResolved() async -> String {
        if checkHasResolved() {
            return currentPathEnvironment
        }
        return await refreshAsync()
    }

    private func storeResolvedPath(_ merged: String) {
        lock.withLock {
            cachedPathString = merged
            hasResolvedFromShell = true
            _revision += 1
        }
    }

    private func checkHasResolved() -> Bool {
        lock.withLock {
            hasResolvedFromShell
        }
    }

    public func resolveExecutable(_ nameOrPath: String) -> String? {
        let trimmed = nameOrPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let expanded = (trimmed as NSString).expandingTildeInPath
        if expanded.contains("/") {
            return FileManager.default.isExecutableFile(atPath: expanded) ? expanded : nil
        }

        let dirs = currentPathEnvironment.split(separator: ":").map(String.init)
        for dir in dirs {
            let candidate = (dir as NSString).appendingPathComponent(expanded)
            if FileManager.default.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        return nil
    }

    public func mergedEnvironment(extra: [String: String] = [:]) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = currentPathEnvironment
        // Scrub internal variables before spawning external processes
        env.removeValue(forKey: "DYLD_INSERT_LIBRARIES")
        for (k, v) in extra {
            env[k] = v
        }
        return env
    }

    // MARK: - Internal Shell Probe

    private static func probeInteractiveLoginShellPath(timeoutSeconds: TimeInterval) -> String? {
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        let executable = FileManager.default.isExecutableFile(atPath: shell) ? shell : "/bin/zsh"

        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        var env = ProcessInfo.processInfo.environment
        env["DISABLE_AUTO_UPDATE"] = "true"
        env["ZSH_DISABLE_COMPFIX"] = "true"
        process.environment = env
        process.arguments = [
            "+o", "monitor",
            "-ilc",
            "printf '\(beginMarker)%s\(endMarker)' \"$PATH\"; exit 0"
        ]
        process.standardInput = FileHandle.nullDevice
        let outPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = FileHandle.nullDevice

        let bufferLock = NSLock()
        var collectedData = Data()
        outPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if !chunk.isEmpty {
                bufferLock.withLock {
                    collectedData.append(chunk)
                }
            }
        }

        do {
            try process.run()
        } catch {
            outPipe.fileHandleForReading.readabilityHandler = nil
            return nil
        }

        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while process.isRunning && Date() < deadline {
            usleep(15_000)
        }
        outPipe.fileHandleForReading.readabilityHandler = nil
        if process.isRunning {
            process.terminate()
        } else {
            let tail = outPipe.fileHandleForReading.readDataToEndOfFile()
            if !tail.isEmpty {
                bufferLock.withLock { collectedData.append(tail) }
            }
        }

        let data = bufferLock.withLock { collectedData }
        guard let output = String(data: data, encoding: .utf8),
              let startRange = output.range(of: beginMarker),
              let endRange = output.range(of: endMarker, range: startRange.upperBound..<output.endIndex) else {
            return nil
        }
        let extracted = String(output[startRange.upperBound..<endRange.lowerBound])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return extracted.isEmpty ? nil : extracted
    }

    private static func fallbackSearchPaths() -> [String] {
        let home = NSHomeDirectory()
        var list: [String] = [
            "\(home)/.local/bin",
            "\(home)/.local/share/mise/shims",
            "\(home)/Library/pnpm/bin",
            "\(home)/Library/pnpm",
            "\(home)/.lmstudio/bin",
            "\(home)/.bun/bin",
            "\(home)/.cargo/bin",
            "/opt/homebrew/bin",
            "/opt/homebrew/sbin",
            "/usr/local/bin",
            "/usr/bin",
            "/bin",
            "/usr/sbin",
            "/sbin"
        ]
        if let inherited = ProcessInfo.processInfo.environment["PATH"] {
            list.append(contentsOf: inherited.split(separator: ":").map(String.init))
        }
        return list
    }

    private static func mergePaths(shellPath: String?, fallbacks: [String]) -> String {
        var seen = Set<String>()
        var ordered: [String] = []
        if let shellPath {
            for part in shellPath.split(separator: ":").map(String.init) where !part.isEmpty {
                if seen.insert(part).inserted {
                    ordered.append(part)
                }
            }
        }
        for part in fallbacks where !part.isEmpty {
            if seen.insert(part).inserted {
                ordered.append(part)
            }
        }
        return ordered.joined(separator: ":")
    }
}
#endif
