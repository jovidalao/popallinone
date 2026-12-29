#if os(macOS)
import Foundation
import PopAllInOneAgentWire

// MARK: - Sandbox

/// Runs script plugins under Seatbelt (`sandbox-exec`): deny by default, open only what `permissions:` declares.
/// Without it a child process inherits PopAllInOne's Accessibility and Screen Recording grants.
package enum PluginSandbox {
    static let executablePath = "/usr/bin/sandbox-exec"

    private static let personalFolders = ["Desktop", "Documents", "Downloads", "Pictures", "Movies", "Music"]
    /// Interpreters and version managers that live in the home folder. Read only.
    private static let toolFolders = [
        ".pyenv", ".asdf", ".local/bin", ".local/share/mise", ".local/share/uv", ".local/pipx", ".config/mise",
        ".cargo/bin", ".bun", ".nvm", ".volta", "Library/pnpm", "Library/Python",
        "miniconda3", "miniforge3", "anaconda3"
    ]
    /// Where people's things are, and the logs and databases of other programs.
    private static let closedFolders = [
        "/Users", "/Volumes", "/private/var/folders", "/private/tmp", "/private/var/tmp", "/private/var/log", "/Library/Logs",
        "/opt/homebrew/var", "/usr/local/var"
    ]

    /// `PROGRAM0…`, `PATH0…` and `ABOVE0…` are parameters, because a path can contain anything.
    static func profile(for plugin: PluginDefinition, programFiles: Int = 0, pathFolders: Int = 0, foldersAbove: Int = 0) -> String {
        // Seatbelt prefers a rule that names the operation over `file-read*`, so the exceptions name it too.
        let read = "file-read-data file-read-xattr"
        func home(_ folders: [String], _ filter: String = "subpath") -> String {
            folders.map { "(\(filter) (string-append (param \"HOME\") \"/\($0)\"))" }.joined(separator: " ")
        }
        func parameters(_ name: String, _ count: Int, _ filter: String = "subpath") -> String {
            (0..<count).map { "(\(filter) (param \"\(name)\($0)\"))" }.joined(separator: " ")
        }
        var lines = [
            "(version 1)",
            "(deny default)",
            "(import \"system.sb\")",
            "(allow process-fork)",
            "(allow process-exec)",
            "(allow sysctl-read)",
            "(allow signal (target same-sandbox))",
            // System files are readable; everything personal is not.
            "(allow file-read*)",
            "(deny \(read) \(closedFolders.map { "(subpath \"\($0)\")" }.joined(separator: " ")))",
            "(allow \(read) \(home(toolFolders)))",
            "(allow \(read) file-write* (subpath (param \"WORK\")) (subpath (param \"DATA\")))",
            // Moved away and replaced by a link, its own folder would open another one to the next run.
            "(deny file-write* (literal (param \"WORK\")) (literal (param \"DATA\")))",
            "(allow network-outbound (literal (string-append (param \"WORK\") \"/\(PluginRequests.socketName)\")))",
            // Looked up by the developer tools in /usr/bin, which complain without it.
            "(allow file-read-data (regex #\"^/private/var/folders/[^/]+/[^/]+/T/xcrun_db$\"))",
            "(allow file-write-data (literal \"/dev/null\"))"
        ]
        // A badge does without: under a name of its own choice, it could keep there what it saw.
        if plugin.outputHandling != .badge {
            // `sips` and `mktemp` ignore $TMPDIR and use the user's temp folder. Only names nobody can guess, since the folder
            // cannot be listed: other programs keep files there that decide what they run.
            lines.append("(allow \(read) file-write* (regex #\"^/private/var/folders/[^/]+/[^/]+/T/(\\.?[0-9A-F]+-[0-9A-F]+-[0-9A-F]+-[0-9A-F]+-[0-9A-F]+(-[A-Za-z0-9]+)?|tmp\\.\(String(repeating: "[A-Za-z0-9]", count: 10))(/.*)?)$\"))") // its regular expressions have no {10}
        }
        let permissions = plugin.permissions
        if permissions.contains(.network) {
            lines += [
                "(system-network)",
                // IP only: a Unix socket (Docker, ssh-agent) would be a way out of the sandbox.
                "(allow network-outbound (remote ip) (literal \"/private/var/run/mDNSResponder\"))",
                "(allow mach-lookup (global-name \"com.apple.SystemConfiguration.configd\") (global-name \"com.apple.trustd\")"
                    + " (global-name \"com.apple.trustd.agent\") (global-name \"com.apple.TrustEvaluationAgent\"))"
            ]
        }
        for port in permissions.contains(.localhost) ? ["*"] : plugin.ports.map(String.init) {
            lines.append("(allow network-outbound (remote ip \"localhost:\(port)\"))")
        }
        // `PluginFolder` allows letters, digits, spaces and ._+- only, so a name cannot end the string early.
        // ponytail: not followed through symlinks, so a folder kept elsewhere by a dotfiles manager stays closed; resolve it here if that comes up.
        for folder in plugin.folders {
            lines.append("(allow \(read)\(folder.canWrite ? " file-write*" : "") \(home([folder.name])))")
        }
        if programFiles > 0 { lines.append("(allow \(read) \(parameters("PROGRAM", programFiles)))") }
        if permissions.contains(.files) {
            // User-visible folders only: dotfiles and ~/Library would allow persistence and unreviewed plugins.
            lines.append("(allow \(read) file-write* (subpath \"/Volumes\") \(home(personalFolders)))")
        }
        // Last, so that no permission above reaches them: what runs later, outside the sandbox.
        let closed = PluginFolder.startsPrograms + plugin.folders.flatMap(\.startsCommands)
        lines.append("(deny file-write* \(home(closed)) \(parameters("PATH", pathFolders)))")
        // A folder on the way there, moved away and replaced by a link, would lead to what the plugin put behind the link.
        let above = home(parents(of: closed), "literal") + " " + parameters("ABOVE", foldersAbove, "literal")
        lines.append("(deny file-write-unlink \(above))")
        lines.append("(deny file-write-create (require-all (vnode-type SYMLINK) (require-any \(above))))")
        return lines.joined(separator: "\n")
    }

    /// `a` and `a/b` for `a/b/c`.
    private static func parents(of paths: [String]) -> [String] {
        Set(paths.flatMap { path in path.indices.filter { path[$0] == "/" }.map { String(path[..<$0]) } }).filter { !$0.isEmpty }.sorted()
    }

    /// Wraps a command. `full` runs unsandboxed: with Apple Events a script can escape through Terminal anyway,
    /// so a half-open sandbox would only look safe. `program` is the installed program of a `command:` plugin.
    static func wrap(_ command: [String], plugin: PluginDefinition, program: String? = nil, work: URL, data: URL) throws -> [String] {
        if plugin.permissions.contains(.full) { return command }
        guard FileManager.default.isExecutableFile(atPath: executablePath) else {
            throw NSError(domain: "PopAllInOne.Plugin", code: 501, userInfo: [
                NSLocalizedDescriptionKey: L(
                    "macOS sandbox-exec is missing on this Mac; refused to run script plugin unsandboxed",
                    "当前 Mac 缺少系统沙盒工具，已停止运行脚本插件"
                )
            ])
        }
        let home = realPath(NSHomeDirectory()), files = program.map(programFiles) ?? []
        // The others belong to the system or to an administrator, except on a disk that `files` opens.
        let path = LoginShellPathResolver.shared.currentPathEnvironment.split(separator: ":").map { realPath(String($0)) }
            .filter { $0.hasPrefix(home + "/") || $0.hasPrefix("/Volumes/") }
        let above = parents(of: path)
        var wrapped = [
            executablePath, "-p", profile(for: plugin, programFiles: files.count, pathFolders: path.count, foldersAbove: above.count),
            "-D", "WORK=\(realPath(work.path))", "-D", "DATA=\(realPath(data.path))", "-D", "HOME=\(home)"
        ]
        // One at a time: the compiler of CI gives up on a single long expression.
        for (name, folders) in [("PROGRAM", files), ("PATH", path), ("ABOVE", above)] {
            for (index, folder) in folders.enumerated() { wrapped += ["-D", "\(name)\(index)=\(folder)"] }
        }
        return wrapped + command
    }

    /// What a program installed in the home folder has to read of itself: the file, and the package around it.
    private static func programFiles(_ program: String) -> [String] {
        let real = realPath(program)
        var files = [program, real]
        // npm keeps a tool and what it depends on side by side; other installers use ~/.local/share/<tool>.
        for pattern in [#"^.*?/node_modules(?=/)"#, #"^.*/\.local/share/[^/]+(?=/)"#] {
            if let range = real.range(of: pattern, options: .regularExpression) { files.append(String(real[range])) }
        }
        return files
    }

    /// The sandbox matches real paths (`/private/var/…`); Foundation's symlink resolution strips `/private`.
    private static func realPath(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }
}
#endif
