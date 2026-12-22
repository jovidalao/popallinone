import Foundation

// MARK: - Sandbox

/// Runs script plugins under Seatbelt (`sandbox-exec`): deny by default, open only what `permissions:` declares.
/// Without it a child process inherits PopAllInOne's Accessibility and Screen Recording grants.
enum PluginSandbox {
    static let executablePath = "/usr/bin/sandbox-exec"

    static let personalFolders = ["Desktop", "Documents", "Downloads", "Pictures", "Movies", "Music"]
    /// Interpreters and version managers that live in the home folder. Read only.
    private static let toolFolders = [
        ".pyenv", ".asdf", ".local/bin", ".local/share/mise", ".local/share/uv", ".local/pipx", ".config/mise",
        ".cargo/bin", ".bun", ".nvm", ".volta", "Library/pnpm", "Library/Python",
        "miniconda3", "miniforge3", "anaconda3"
    ]

    static func profile(permissions: [PluginPermission]) -> String {
        func home(_ folders: [String]) -> String {
            folders.map { "(subpath (string-append (param \"HOME\") \"/\($0)\"))" }.joined(separator: " ")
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
            "(deny file-read-data (subpath \"/Users\") (subpath \"/Volumes\") (subpath \"/private/var/folders\") (subpath \"/private/tmp\"))",
            "(allow file-read-data \(home(toolFolders)))",
            "(allow file-read-data file-write* (subpath (param \"WORK\")))",
            // `sips` & co. write to the per-user temp root and ignore $TMPDIR: single files only, and the folder cannot be listed.
            "(allow file-read-data file-write* (regex #\"^/private/var/folders/[^/]+/[^/]+/T/[^/]+$\"))",
            "(allow file-write-data (literal \"/dev/null\"))"
        ]
        if permissions.contains(.network) {
            lines += [
                "(system-network)",
                // IP only: a Unix socket (Docker, ssh-agent) would be a way out of the sandbox.
                "(allow network-outbound (remote ip) (literal \"/private/var/run/mDNSResponder\"))",
                "(allow mach-lookup (global-name \"com.apple.SystemConfiguration.configd\") (global-name \"com.apple.trustd\")"
                    + " (global-name \"com.apple.trustd.agent\") (global-name \"com.apple.TrustEvaluationAgent\"))"
            ]
        }
        if permissions.contains(.files) {
            // User-visible folders only: dotfiles and ~/Library would allow persistence and unreviewed plugins.
            lines.append("(allow file-read-data file-write* (subpath \"/Volumes\") \(home(personalFolders)))")
        }
        return lines.joined(separator: "\n")
    }

    /// Wraps a command. `full` runs unsandboxed: with Apple Events a script can escape through Terminal anyway,
    /// so a half-open sandbox would only look safe.
    static func wrap(_ command: [String], permissions: [PluginPermission], workDirectory: URL) throws -> [String] {
        if permissions.contains(.full) { return command }
        guard FileManager.default.isExecutableFile(atPath: executablePath) else {
            throw NSError(domain: "PopAllInOne.Plugin", code: 501, userInfo: [
                NSLocalizedDescriptionKey: L(
                    "macOS sandbox-exec is missing on this Mac; refused to run script plugin unsandboxed",
                    "当前 Mac 缺少系统沙盒工具，已停止运行脚本插件"
                )
            ])
        }
        return [
            executablePath, "-p", profile(permissions: permissions),
            "-D", "WORK=\(realPath(workDirectory.path))",
            "-D", "HOME=\(realPath(NSHomeDirectory()))"
        ] + command
    }

    /// The sandbox matches real paths (`/private/var/…`); Foundation's symlink resolution strips `/private`.
    private static func realPath(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }
}
