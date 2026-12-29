import PopAllInOneAgentWire
import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

// MARK: - Permissions (`permissions:` in a script plugin)

/// What a script plugin may touch beyond its own temporary folder. Nothing is granted unless the file declares it,
/// and `PluginSandbox` and `PluginRequests` enforce the declaration, so the review window can state it as fact.
/// Single ports and folders are in `PluginDefinition.ports` and `.folders`.
public enum PluginPermission: String, Codable, CaseIterable, Identifiable, Sendable {
    case network
    /// Every program on this Mac.
    case localhost
    case files
    /// `pop ask`.
    case ai
    /// `pop open`.
    case links
    /// Title and address of the web page the selection is on.
    case page
    case full

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .network: return L("Network Access", "联网访问")
        case .localhost: return L("Local Services", "访问本机服务")
        case .files: return L("Personal Folders", "读写个人文件夹")
        case .ai: return L("Ask Your AI", "向你的 AI 提问")
        case .links: return L("Open Web Pages", "打开网页")
        case .page: return L("Current Web Page", "当前网页")
        case .full: return L("Full Disk & App Control", "完全访问")
        }
    }

    public var detail: String {
        switch self {
        case .network: return L("Can connect to any URL; selected content may be sent over the network", "可访问任意网址，所选内容可能通过网络发送")
        case .localhost: return L("Can connect to every program running on this Mac; some, such as a proxy, pass data on to the internet", "可连接本机正在运行的任意程序，其中有些（如代理软件）会把数据发到网上")
        case .files: return L("Can read and write Desktop, Documents, Downloads, Pictures, Movies, Music, and external drives", "可读写桌面、文稿、下载、图片、影片、音乐与外接磁盘")
        case .ai: return L("Can send questions and pictures to your default AI, including the selected content; 5 per run at most", "可向你的默认 AI 发送问题和图片，其中可能包含所选内容，每次运行最多 5 次")
        case .links: return L("Can open pages in your browser, with the selected content in the address; 3 per run at most", "可在浏览器中打开网页，网址中可能带有所选内容，每次运行最多 3 个")
        case .page: return L("Can read the title and address of the web page you selected from", "可读取所选内容所在网页的标题和网址")
        case .full: return L("Unsandboxed: can control other apps, access all files and the network, and inherit PopAllInOne's permissions to control your Mac and record the screen", "不受沙盒限制：可控制其他 App、读写任意文件、联网，并继承本应用控制 Mac 和录制屏幕的权限")
        }
    }

    public var iconKey: String {
        switch self {
        case .network, .page: return "globe"
        case .localhost: return "server"
        case .files: return "folder-open"
        case .ai: return "sparkles"
        case .links: return "external-link"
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
        switch execution {
        case .openURL(let template):
            let sendsText = template.contains(PluginParser.placeholder)
            if let scheme = PluginRunner.customAppScheme(in: template) {
                let text = sendsText
                    ? L("Opens local app (\(scheme)://) with the selected text in the URL", "打开本机 App（\(scheme)://），所选文字会包含在链接中")
                    : L("Opens local app (\(scheme)://)", "打开本机 App（\(scheme)://）")
                list.append(.init(iconKey: "external-link", text: text, isRisky: true))
            } else {
                let host = PluginRunner.renderURLTemplate(template, text: "x", values: sampleValues)?.host ?? template
                let text = sendsText
                    ? L("Opens \(host) in your browser with the selected text in the URL", "用浏览器打开 \(host)，所选文字会包含在链接中")
                    : L("Opens \(host) in your browser", "用浏览器打开 \(host)")
                list.append(.init(iconKey: "globe", text: text, isRisky: false))
            }
        case .aiPrompt:
            if let app = appBundleID {
                list.append(.init(iconKey: "external-link", text: L("Pastes your prompt and the selected content into the AI app \(app) and sends it", "将提示词和所选内容粘贴到 AI 应用 \(app) 并发送"), isRisky: true))
            } else if let program = programName {
                list.append(.init(iconKey: "terminal", text: L("Runs the program \(program) on this Mac with your prompt and the selected content", "在本机运行程序 \(program)，并把提示词和所选内容交给它"), isRisky: false))
                list += accessCapabilities
            } else {
                list.append(.init(iconKey: "sparkles", text: L("Sends the selected content to your default AI route", "将所选内容发送给你的默认 AI"), isRisky: false))
            }
        case .shell, .python, .appleScript, .javaScript:
            list.append(.init(iconKey: "terminal", text: L("Runs a local \(execution.shortBadgeTitle) script on the selected content", "在本机运行 \(execution.shortBadgeTitle) 脚本处理所选内容"), isRisky: false))
            list += accessCapabilities
        }
        if providesAI {
            let receiver = programName.map { " \($0)" } ?? L(" this script", "这个脚本")
            list.append(.init(iconKey: "sparkles", text: L("Adds \"\(name)\" to your AI choices; what you send there goes to\(receiver)", "将「\(name)」加入 AI 选项，通过它发送的内容会交给\(receiver)"), isRisky: false))
        }
        let secrets = options.filter { $0.kind == .secret }.map(\.label)
        if !secrets.isEmpty {
            list.append(.init(iconKey: "key", text: L("Can read the secrets you enter in its options: \(secrets.joined(separator: ", "))", "可读取你在选项中填写的密钥：\(secrets.joined(separator: "、"))"), isRisky: false))
        }
        if outputHandling == .ai {
            list.append(.init(iconKey: "sparkles", text: L("Sends what the script prints to your default AI route", "将脚本的输出发送给你的默认 AI"), isRisky: false))
        }
        if outputHandling == .badge {
            list.append(.init(iconKey: "eye", text: L(
                "Runs by itself whenever you select matching text, without a click. It cannot keep or send what it sees",
                "每次选中符合条件的文字都会自动运行，无需点击。它不能保存或发送看到的内容"
            ), isRisky: true))
        }
        if outputHandling == .replace {
            list.append(.init(iconKey: "replace", text: L("Replaces your selected text with the output", "用输出结果替换所选文字"), isRisky: false))
        }
        return list
    }

    /// What a script or program may reach, exactly as `PluginSandbox` enforces it.
    private var accessCapabilities: [PluginCapability] {
        let colon = PopLocalization.isChinese ? "：" : ": ", comma = PopLocalization.isChinese ? "、" : ", "
        // With full access the narrower ones say nothing new, but `pop` still asks for its own.
        let shown = hasFullAccess ? [PluginPermission.full, .ai, .links, .page] : PluginPermission.allCases
        var list = shown.filter(permissions.contains).map {
            PluginCapability(iconKey: $0.iconKey, text: "\($0.title)\(colon)\($0.detail)", isRisky: true)
        }
        if hasFullAccess { return list }
        if !ports.isEmpty, !permissions.contains(.localhost) {
            let names = ports.map(String.init).joined(separator: comma)
            list.append(.init(iconKey: PluginPermission.localhost.iconKey, text: L("Can connect to the program on this Mac that answers at port \(names)", "可连接本机 \(names) 端口上的程序"), isRisky: true))
        }
        let readable = folders.filter { !$0.canWrite }.map(\.path), writable = folders.filter(\.canWrite).map(\.path)
        if !readable.isEmpty {
            list.append(.init(iconKey: "folder-open", text: L("Can read: \(readable.joined(separator: comma))", "可读取：\(readable.joined(separator: comma))"), isRisky: true))
        }
        if !writable.isEmpty {
            list.append(.init(iconKey: "folder-open", text: L("Can read and change: \(writable.joined(separator: comma))", "可读取和修改：\(writable.joined(separator: comma))"), isRisky: true))
        }
        let hasNetwork = permissions.contains(.network), hasFiles = permissions.contains(.files)
        let hasLocal = permissions.contains(.localhost) || !ports.isEmpty
        if PopLocalization.isChinese {
            let denied = [
                hasNetwork ? nil : hasLocal ? "直接联网" : "联网",
                hasFiles ? nil : folders.isEmpty ? "读写个人文件" : "读写其他个人文件",
                "控制其他 App"
            ].compactMap { $0 }
            list.append(.init(iconKey: "shield-check", text: "在系统沙盒中运行，不能\(denied.joined(separator: "、不能"))", isRisky: false))
        } else {
            let denied = [
                hasNetwork ? nil : hasLocal ? "access the internet directly" : "access the network",
                hasFiles ? nil : folders.isEmpty ? "read or write your personal files" : "read or write your other personal files"
            ].compactMap { $0 }.map { $0 + ", " }.joined()
            list.append(.init(iconKey: "shield-check", text: "Runs in a sandbox: cannot \(denied)\(denied.isEmpty ? "" : "or ")control other apps", isRisky: false))
        }
        return list
    }

    /// The name of the program in `command`.
    public var programName: String? {
        command.flatMap { try? PluginCommand.split($0).first }?.split(separator: "/").last.map(String.init)
    }

    /// Stands in for the user's values where only the shape of the result matters.
    package var sampleValues: [String: String] {
        Dictionary(options.map { ("option.\($0.key)", $0.isRequired ? "your-\($0.key.replacingOccurrences(of: "_", with: "-"))" : $0.defaultValue) }) { $1 }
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
    /// Mistakes that `PluginParser` refuses, or else what the directory asks for and what a person should look at.
    public static func issues(in source: String) -> [PluginIssue] {
        let plugin: PluginDefinition
        do {
            plugin = try PluginParser.parse(source)
        } catch {
            let messages = (error as? PluginParseError)?.all.map(\.localizedDescription) ?? [error.localizedDescription]
            return messages.map { PluginIssue(severity: .error, message: $0) }
        }
        return publishingErrors(plugin) + cautions(for: plugin)
    }

    /// Fine for one's own plugin, but not in the directory.
    private static func publishingErrors(_ plugin: PluginDefinition) -> [PluginIssue] {
        var found: [String] = []
        if Data(plugin.rawSource.utf8).count > PluginPackageIO.maxFileBytes - 256 {
            found.append(L("The file must stay below \(PluginPackageIO.maxFileBytes / 1024) KB with the signature that the directory adds", "加上插件商店的签名后，文件不能超过 \(PluginPackageIO.maxFileBytes / 1024) KB"))
        }
        let id = (try? PluginParser.scan(plugin.rawSource))?.fields["id"] ?? ""
        for (field, value) in [("id", id), ("description", plugin.summary), ("author", plugin.author)] where (value ?? "").isEmpty {
            found.append(L("Missing `\(field)`", "缺少 \(field)"))
        }
        if !id.isEmpty, !matches(id, #"^[a-z0-9][a-z0-9-]{2,39}$"#) {
            found.append(L("`id` must be 3–40 characters using lowercase letters, digits, and hyphens", "id 只能使用小写字母、数字和连字符，长度 3 到 40"))
        }
        if !matches(plugin.version ?? "", #"^\d+\.\d+\.\d+$"#) {
            found.append(L("`version` must use three-part semver such as 1.0.0", "version 需使用 1.0.0 格式的三段版本号"))
        }
        if case .openURL(let template) = plugin.execution {
            if template.lowercased().hasPrefix("http://") {
                found.append(L("URL must use `https`", "网址必须使用 https"))
            }
            let probe = plugin.sampleValues.merging(["ask": "popprobe", "app": "popprobe"]) { $1 }
            if PluginRunner.renderURLTemplate(template, text: "popprobe", values: probe)?.host?.contains("popprobe") == true {
                found.append(L("Selected text placeholder cannot appear inside the hostname", "所选文字占位符不能放在域名中"))
            }
        }
        return found.map { PluginIssue(severity: .error, message: $0) }
    }

    /// Things a person should look at. Also shown in the install window for files that were not reviewed.
    public static func cautions(for plugin: PluginDefinition) -> [PluginIssue] {
        var found: [String] = []
        if case .openURL(let template) = plugin.execution, let scheme = PluginRunner.customAppScheme(in: template) {
            found.append(L("Opens local app (\(scheme)://); make sure it does not trigger unintended actions", "会打开本机 App（\(scheme)://），请确认不会直接执行危险操作"))
        }
        if let program = plugin.programName, !PluginCommand.knownAI.contains(program.lowercased()) {
            found.append(L("`\(program)` is not an AI program this app knows; check what it does with the text it gets", "\(program) 不是本应用认识的 AI 程序，请确认它会如何处理收到的内容"))
        }
        if let script = plugin.execution.scriptBody ?? plugin.command {
            let permissions = plugin.permissions
            if permissions.contains(where: [.network, .links, .localhost].contains), permissions.contains(.files) || !plugin.folders.isEmpty {
                found.append(L("Can read files and reach the internet, so it could upload them", "既能读取文件又能把数据发到网上，具备上传本地文件的能力"))
            }
            if permissions.contains(.localhost) {
                found.append(L("Can reach every program on this Mac; naming the port, such as `localhost:11434`, would be enough for one of them", "可访问本机的所有程序；如果只需要其中一个，写明端口即可，例如 localhost:11434"))
            }
            for folder in plugin.folders where folder.belongsToAProgram {
                found.append(folder.canWrite
                    ? L("Can change \(folder.path), where another program keeps its data, possibly including a sign-in. Well-known settings that start commands stay protected, but there may be others", "可修改 \(folder.path)。其他程序的数据存放在此，其中可能有登录信息。会启动命令的常见设置受到保护，但可能还有其他此类设置")
                    : L("Can read \(folder.path), where another program keeps its data, possibly including a sign-in", "可读取 \(folder.path)。其他程序的数据存放在此，其中可能有登录信息"))
            }
            // ponytail: keyword scan, easy to dodge. It only points a reader at a line; the sandbox is the real boundary.
            let patterns: [(String, String)] = [
                (#"\beval\b|(?<![.\w])(exec|compile)\s*\("#, L("Executes dynamically constructed code (`eval` / `exec`)", "包含动态代码执行（eval / exec）")),
                (#"base64\s+(-d|-D|--decode)|b64decode|fromhex\s*\("#, L("Decodes encoded payloads (`base64` / `hex`)", "包含编码内容解码（base64 / hex）")),
                (#"(curl|wget)[^\n]*\|\s*(ba|z)?sh\b"#, L("Downloads and pipes remote code into a shell", "下载远程脚本并直接执行")),
                (#"\bsudo\b|with administrator privileges"#, L("Requests administrator privileges", "请求管理员权限")),
                (#"launchctl|LaunchAgents|crontab|\.zshrc|\.zprofile|\.bash_profile"#, L("References startup or shell profile persistence", "涉及开机自启或 Shell 配置文件")),
                (#"\.ssh\b|\.aws\b|Keychains|find-generic-password|find-internet-password|Cookies"#, L("References SSH/AWS keys, Keychain, or browser cookies", "涉及密钥、钥匙串或浏览器 Cookie")),
                (#"https?://(?!127\.0\.0\.1)\d{1,3}(\.\d{1,3}){3}"#, L("Connects directly to a raw IP address", "直接连接 IP 地址")),
                (#"--(dangerously[a-z-]*|yolo|full-auto|allow-all-tools)\b"#, L("Lets the AI program act without asking first", "允许 AI 程序不经确认直接执行操作"))
            ]
            for (pattern, message) in patterns where matches(script, pattern) { found.append(message) }
            if script.components(separatedBy: "\n").contains(where: { $0.count > 400 }) {
                found.append(L("Contains lines longer than 400 characters that are hard to audit", "包含超过 400 个字符的超长行，不便于审阅"))
            }
            if !permissions.contains(.network), !permissions.contains(.localhost), plugin.ports.isEmpty, !plugin.hasFullAccess,
               matches(script, #"\bcurl\b|\bwget\b|urllib\.request|import requests|NSURLSession"#) {
                found.append(L("Appears to make network requests without declaring `permissions: network` (will be blocked at runtime)", "脚本尝试联网但未声明 permissions: network，运行时会被沙盒拦截"))
            }
            for (verb, permission) in [("ask", PluginPermission.ai), ("open", .links)]
            where plugin.execution.isScriptSubprocess && !permissions.contains(permission) && matches(script, #"\bpop["',\s]+"# + verb + #"\b"#) {
                found.append(L("Uses `pop \(verb)` without declaring `permissions: \(permission.rawValue)` (will be refused at runtime)", "使用了 pop \(verb) 但未声明 permissions: \(permission.rawValue)，运行时会被拒绝"))
            }
        }
        return found.map { PluginIssue(severity: .caution, message: $0) }
    }

    private static func matches(_ text: String, _ pattern: String) -> Bool {
        text.range(of: pattern, options: .regularExpression) != nil
    }
}
