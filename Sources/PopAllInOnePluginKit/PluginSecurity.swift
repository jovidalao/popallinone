import PopAllInOneAgentWire
import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

// MARK: - Permissions (`permissions:` in a script plugin)

/// What a script plugin may touch beyond its own temporary folder. Nothing is granted unless the file declares it,
/// and `PluginSandbox` enforces the declaration, so the review window can state it as fact.
public enum PluginPermission: String, Codable, CaseIterable, Identifiable, Sendable {
    case network
    case files
    case full

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .network: return L("Network Access", "联网访问")
        case .files: return L("Personal Folders", "读写个人文件夹")
        case .full: return L("Full Disk & App Control", "完全访问")
        }
    }

    public var detail: String {
        switch self {
        case .network: return L("Can connect to any URL; selected content may be sent over the network", "可访问任意网址，所选内容可能通过网络发送")
        case .files: return L("Can read and write Desktop, Documents, Downloads, Pictures, Movies, Music, and external drives", "可读写桌面、文稿、下载、图片、影片、音乐与外接磁盘")
        case .full: return L("Unsandboxed: can control other apps, access all files and the network, and inherit PopAllInOne's permissions to control your Mac and record the screen", "不受沙盒限制：可控制其他 App、读写任意文件、联网，并继承本应用控制 Mac 和录制屏幕的权限")
        }
    }

    public var iconKey: String {
        switch self {
        case .network: return "globe"
        case .files: return "folder-open"
        case .full: return "shield-alert"
        }
    }
}

/// One plain-language line of 「这个插件会做什么」, derived from the parsed file rather than from the author's description.
public struct PluginCapability: Equatable, Identifiable {
    public let iconKey: String
    public let text: String
    public let isRisky: Bool

    public var id: String { text }
}

extension PluginDefinition {
    public var hasFullAccess: Bool { isScriptPlugin && permissions.contains(.full) }

    /// Shown on every install. Must never understate what the plugin can do.
    public var capabilities: [PluginCapability] {
        var list: [PluginCapability] = []
        let colon = PopLocalization.isChinese ? "：" : ": "
        switch execution {
        case .openURL(let template):
            let sendsText = template.contains(PluginParser.placeholder)
            if let scheme = PluginRunner.customAppScheme(in: template) {
                let text = sendsText
                    ? L("Opens local app (\(scheme)://) with the selected text in the URL", "打开本机 App（\(scheme)://），所选文字会包含在链接中")
                    : L("Opens local app (\(scheme)://)", "打开本机 App（\(scheme)://）")
                list.append(.init(iconKey: "external-link", text: text, isRisky: true))
            } else {
                let host = PluginRunner.renderURLTemplate(template, text: "x")?.host ?? template
                let text = sendsText
                    ? L("Opens \(host) in your browser with the selected text in the URL", "用浏览器打开 \(host)，所选文字会包含在链接中")
                    : L("Opens \(host) in your browser", "用浏览器打开 \(host)")
                list.append(.init(iconKey: "globe", text: text, isRisky: false))
            }
        case .aiPrompt:
            list.append(.init(iconKey: "sparkles", text: L("Sends the selected content to your default AI route", "将所选内容发送给你的默认 AI"), isRisky: false))
        case .shell, .python, .appleScript, .javaScript:
            list.append(.init(iconKey: "terminal", text: L("Runs a local \(execution.shortBadgeTitle) script on the selected content", "在本机运行 \(execution.shortBadgeTitle) 脚本处理所选内容"), isRisky: false))
            if hasFullAccess {
                list.append(.init(iconKey: PluginPermission.full.iconKey, text: "\(PluginPermission.full.title)\(colon)\(PluginPermission.full.detail)", isRisky: true))
            } else {
                for permission in PluginPermission.allCases where permissions.contains(permission) {
                    list.append(.init(iconKey: permission.iconKey, text: "\(permission.title)\(colon)\(permission.detail)", isRisky: true))
                }
                if PopLocalization.isChinese {
                    let denied = [
                        permissions.contains(.network) ? nil : "联网",
                        permissions.contains(.files) ? nil : "读写个人文件",
                        "控制其他 App"
                    ].compactMap { $0 }
                    list.append(.init(iconKey: "shield-check", text: "在系统沙盒中运行，不能\(denied.joined(separator: "、不能"))", isRisky: false))
                } else {
                    let denied = [
                        permissions.contains(.network) ? nil : "access the network",
                        permissions.contains(.files) ? nil : "read or write your personal files",
                        "control other apps"
                    ].compactMap { $0 }
                    list.append(.init(iconKey: "shield-check", text: "Runs in a sandbox: cannot \(denied.joined(separator: ", "))", isRisky: false))
                }
            }
        }
        if outputHandling == .replace {
            list.append(.init(iconKey: "replace", text: L("Replaces your selected text with the output", "用输出结果替换所选文字"), isRisky: false))
        }
        return list
    }

    public var signatureStatus: PluginSignature.Status {
        PluginSignature.status(of: rawSource)
    }

    /// Signed by the official plugin library after human review.
    public var isOfficiallyReviewed: Bool { signatureStatus == .reviewed }
}

// MARK: - Official Review Signature

/// The library signs a file after review by appending one line, so a signed plugin is still a single text file:
/// `--- signature <base64 Ed25519 signature of everything above>`
public enum PluginSignature {
    public enum Status: Equatable, Sendable {
        case unsigned
        case reviewed
        /// Signed, but no trusted key matches: changed after review, or not signed by us. Never installable.
        case invalid
    }

    /// Base64 raw Ed25519 public keys of the plugin directory's signer (PLUGIN_REVIEW.md). To rotate: add the new key,
    /// ship a release, re-sign the directory, then remove the old key.
    public static let officialPublicKeys = ["+s2hRpm+yGiM0eZZaO6qerOOmMSdxZRT3+djhn0sRWE="]

    package static let linePrefix = "--- signature"

    /// Splits off the signature line. The body is normalised the same way for signing and checking.
    package static func split(_ source: String) -> (body: String, signature: String?) {
        var lines = normalized(source).components(separatedBy: "\n")
        guard let last = lines.last, last.hasPrefix(linePrefix) else { return (lines.joined(separator: "\n"), nil) }
        lines.removeLast()
        return (
            normalized(lines.joined(separator: "\n")),
            last.dropFirst(linePrefix.count).trimmingCharacters(in: .whitespaces)
        )
    }

    /// Source without its signature, for editing: an edited file is no longer the reviewed one.
    public static func stripped(_ source: String) -> String { split(source).body }

    public static func status(of source: String, trustedKeys: [String] = officialPublicKeys) -> Status {
        let (body, signature) = split(source)
        guard let signature else {
            // A signature line anywhere else would be displayed to the user but never checked.
            return body.components(separatedBy: "\n").contains { $0.hasPrefix(linePrefix) } ? .invalid : .unsigned
        }
        guard let raw = Data(base64Encoded: signature) else { return .invalid }
        let isTrusted = trustedKeys.contains { encoded in
            guard let data = Data(base64Encoded: encoded),
                  let key = try? Curve25519.Signing.PublicKey(rawRepresentation: data) else { return false }
            return key.isValidSignature(raw, for: Data(body.utf8))
        }
        return isTrusted ? .reviewed : .invalid
    }

    public static func sign(_ source: String, privateKey: Curve25519.Signing.PrivateKey) throws -> String {
        let body = stripped(source)
        let signature = try privateKey.signature(for: Data(body.utf8)).base64EncodedString()
        return "\(body)\n\(linePrefix) \(signature)\n"
    }

    private static func normalized(_ source: String) -> String {
        source.replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - Submission & Safety Checks

/// The one rule set for publishing: shown live in the editor, printed by `paio check`, and used by reviewers.
public struct PluginIssue: Equatable, Identifiable {
    public enum Severity: Equatable {
        /// Cannot be listed until fixed.
        case error
        /// A reviewer has to look at it; also shown to the user before installing.
        case caution
    }

    public let severity: Severity
    public let message: String

    public var id: String { message }
}

public enum PluginLinter {
    package static let fields: Set<String> = [
        "id", "name", "description", "author", "version", "category", "homepage", "minappversion", "icon",
        "when", "match", "editable", "output", "permissions"
    ]

    public static func issues(in source: String) -> [PluginIssue] {
        let plugin: PluginDefinition
        do {
            plugin = try PluginParser.parse(source)
        } catch {
            return [PluginIssue(severity: .error, message: error.localizedDescription)]
        }
        return publishingErrors(plugin) + cautions(for: plugin)
    }

    private static func publishingErrors(_ plugin: PluginDefinition) -> [PluginIssue] {
        var found: [String] = []
        let raw = (try? PluginParser.scan(plugin.rawSource))?.fields ?? [:]

        if Data(plugin.rawSource.utf8).count > PluginPackageIO.maxFileBytes {
            found.append(L("File exceeds \(PluginPackageIO.maxFileBytes / 1024) KB", "文件超过 \(PluginPackageIO.maxFileBytes / 1024) KB"))
        }
        for (field, value) in [("id", raw["id"]), ("description", plugin.summary), ("author", plugin.author)]
        where (value ?? "").isEmpty {
            found.append(L("Missing `\(field)`", "缺少 \(field)"))
        }
        if let id = raw["id"], !matches(id, #"^[a-z0-9][a-z0-9-]{2,39}$"#) {
            found.append(L("`id` must be 3–40 characters using lowercase letters, digits, and hyphens", "id 只能使用小写字母、数字和连字符，长度 3 到 40"))
        }
        if !matches(plugin.version ?? "", #"^\d+\.\d+\.\d+$"#) {
            found.append(L("`version` must use three-part semver such as 1.0.0", "version 需使用 1.0.0 格式的三段版本号"))
        }
        for key in raw.keys.sorted() where !fields.contains(key) {
            found.append(L("Unknown field `\(key)`", "未知字段 \(key)"))
        }
        if let pattern = raw["match"], !pattern.isEmpty, plugin.matchRegex == nil {
            found.append(L("Invalid `match` regular expression", "match 的正则表达式无效"))
        }
        let when = PluginParser.list(raw["when"])
        if when.contains("text"), when.contains(where: { PluginContentType(rawValue: $0) != nil }) {
            found.append(L("`when` includes both `text` (any text) and specific types; remove `text` or the specific types", "when 中同时写了 text（任意文字）和具体类型，请移除 text 或具体类型"))
        }
        if let editable = raw["editable"], !["true", "false"].contains(editable.lowercased()) {
            found.append(L("`editable` must be `true` or `false`", "editable 只能填 true 或 false"))
        }
        if !plugin.isScriptPlugin {
            let foreign = ["{{text}}", "{{input}}"] + (plugin.execution.actionName == "open" ? ["***"] : [])
            if foreign.contains(where: plugin.execution.body.contains) {
                found.append(L("Use \(PluginParser.placeholder) as the selected-text placeholder", "所选文字占位符请写成 \(PluginParser.placeholder)"))
            }
            if raw["output"] != nil {
                found.append(L("`output` applies only to script plugins; remove it", "只有脚本插件需要 output，请移除"))
            }
        }
        if let output = raw["output"], PluginOutputHandling(rawValue: output.lowercased()) == nil {
            let sep = PopLocalization.isChinese ? "、" : ", "
            found.append(L("`output` must be one of: \(PluginOutputHandling.allCases.map(\.rawValue).joined(separator: sep))", "output 只能是 \(PluginOutputHandling.allCases.map(\.rawValue).joined(separator: sep))"))
        }
        if case .openURL(let template) = plugin.execution {
            if template.lowercased().hasPrefix("http://") {
                found.append(L("URL must use `https`", "网址必须使用 https"))
            }
            if PluginRunner.renderURLTemplate(template, text: "popprobe")?.host?.contains("popprobe") == true {
                found.append(L("Selected text placeholder cannot appear inside the hostname", "所选文字占位符不能放在域名中"))
            }
        }
        if !plugin.isScriptPlugin, !plugin.permissions.isEmpty {
            found.append(L("`permissions` applies only to script plugins; remove it", "只有脚本插件需要 permissions，请移除"))
        }
        return found.map { PluginIssue(severity: .error, message: $0) }
    }

    /// Things a person should look at. Also shown in the install window for files that were not reviewed.
    public static func cautions(for plugin: PluginDefinition) -> [PluginIssue] {
        var found: [String] = []
        if case .openURL(let template) = plugin.execution, let scheme = PluginRunner.customAppScheme(in: template) {
            found.append(L("Opens local app (\(scheme)://); make sure it does not trigger unintended actions", "会打开本机 App（\(scheme)://），请确认不会直接执行危险操作"))
        }
        if let script = plugin.execution.scriptBody {
            if plugin.permissions.contains(.network), plugin.permissions.contains(.files) {
                found.append(L("Requests both file and network access, allowing local files to be uploaded", "同时声明了文件读写与联网权限，具备上传本地文件的能力"))
            }
            // ponytail: keyword scan, easy to dodge. It only points a reader at a line; the sandbox is the real boundary.
            let patterns: [(String, String)] = [
                (#"\beval\b|\bexec\s*\(|\bcompile\s*\("#, L("Executes dynamically constructed code (`eval` / `exec`)", "包含动态代码执行（eval / exec）")),
                (#"base64\s+(-d|-D|--decode)|b64decode|fromhex\s*\("#, L("Decodes encoded payloads (`base64` / `hex`)", "包含编码内容解码（base64 / hex）")),
                (#"(curl|wget)[^\n]*\|\s*(ba|z)?sh\b"#, L("Downloads and pipes remote code into a shell", "下载远程脚本并直接执行")),
                (#"\bsudo\b|with administrator privileges"#, L("Requests administrator privileges", "请求管理员权限")),
                (#"launchctl|LaunchAgents|crontab|\.zshrc|\.zprofile|\.bash_profile"#, L("References startup or shell profile persistence", "涉及开机自启或 Shell 配置文件")),
                (#"\.ssh\b|\.aws\b|Keychains|find-generic-password|find-internet-password|Cookies"#, L("References SSH/AWS keys, Keychain, or browser cookies", "涉及密钥、钥匙串或浏览器 Cookie")),
                (#"https?://\d{1,3}(\.\d{1,3}){3}"#, L("Connects directly to a raw IP address", "直接连接 IP 地址"))
            ]
            for (pattern, message) in patterns where matches(script, pattern) { found.append(message) }
            if script.components(separatedBy: "\n").contains(where: { $0.count > 400 }) {
                found.append(L("Contains lines longer than 400 characters that are hard to audit", "包含超过 400 个字符的超长行，不便于审阅"))
            }
            if !plugin.permissions.contains(.network), !plugin.hasFullAccess,
               matches(script, #"\bcurl\b|\bwget\b|urllib\.request|import requests|NSURLSession"#) {
                found.append(L("Appears to make network requests without declaring `permissions: network` (will be blocked at runtime)", "脚本尝试联网但未声明 permissions: network，运行时会被沙盒拦截"))
            }
        }
        return found.map { PluginIssue(severity: .caution, message: $0) }
    }

    private static func matches(_ text: String, _ pattern: String) -> Bool {
        text.range(of: pattern, options: .regularExpression) != nil
    }
}
