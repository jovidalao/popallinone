import Foundation
import AppKit

// MARK: - Plugin Models

public enum PluginOutputHandling: String, Codable, CaseIterable, Identifiable {
    case none = "none"
    case copy = "copy"
    case replace = "replace"
    case toast = "toast"
    case panel = "panel"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .none: return L("Silent (Ignore Output)", "静默运行（不处理输出）")
        case .copy: return L("Copy Output to Clipboard", "复制输出到剪贴板")
        case .replace: return L("Replace Selection (Copy if Read-Only)", "替换所选文字（只读时改为复制）")
        case .toast: return L("Show Toast Notification", "弹出简短提示")
        case .panel: return L("Show in Floating Panel", "在悬浮卡片中显示")
        }
    }

    public var shortLabel: String {
        switch self {
        case .none: return L("Silent", "静默运行")
        case .copy: return L("Copy", "复制结果")
        case .replace: return L("Replace", "替换原文")
        case .toast: return L("Toast", "弹出提示")
        case .panel: return L("Panel", "悬浮卡片")
        }
    }
}

public enum PluginExecutionBody: Codable, Equatable {
    // Declarative (Safe from arbitrary local command execution -> eligible for Select-to-Install after Code Review)
    case openURL(template: String)
    case aiPrompt(template: String)

    // Script subprocess (runs in `PluginSandbox`; still BLOCKED from Select-to-Install and reviewed in the Workshop)
    case shell(script: String)
    case python(script: String)
    case appleScript(script: String)
    case javaScript(script: String)

    public var isScriptSubprocess: Bool {
        switch self {
        case .openURL, .aiPrompt:
            return false
        case .shell, .python, .appleScript, .javaScript:
            return true
        }
    }

    public var shortBadgeTitle: String {
        switch self {
        case .openURL: return L("URL", "网页")
        case .aiPrompt: return "AI"
        case .shell: return "Shell"
        case .python: return "Python"
        case .appleScript: return "AppleScript"
        case .javaScript: return "JXA"
        }
    }

    /// The word after `---` in a plugin file.
    var actionName: String {
        switch self {
        case .openURL: return "open"
        case .aiPrompt: return "ai"
        case .shell: return "shell"
        case .python: return "python"
        case .appleScript: return "applescript"
        case .javaScript: return "javascript"
        }
    }

    init?(actionName: String, body: String) {
        switch actionName {
        case "open": self = .openURL(template: body)
        case "ai": self = .aiPrompt(template: body)
        case "shell": self = .shell(script: body)
        case "python": self = .python(script: body)
        case "applescript": self = .appleScript(script: body)
        case "javascript": self = .javaScript(script: body)
        default: return nil
        }
    }

    /// Everything below the `---` line.
    var body: String {
        switch self {
        case .openURL(let text), .aiPrompt(let text), .shell(let text), .python(let text), .appleScript(let text), .javaScript(let text):
            return text
        }
    }

    /// The script source, or nil for `open` / `ai` plugins.
    public var scriptBody: String? {
        switch self {
        case .openURL, .aiPrompt: return nil
        case .shell(let script), .python(let script), .appleScript(let script), .javaScript(let script): return script
        }
    }
}

/// What smart detection can recognise; the words allowed in `when:` besides `text` and `image`.
public enum PluginContentType: String, Codable, CaseIterable, Identifiable, Sendable {
    case url, email, phone, path, color, time, math, json, jwt, base64, urlencoded, cron, command, code, word

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .url: return L("URL", "网址")
        case .email: return L("Email", "邮箱")
        case .phone: return L("Phone", "电话")
        case .path: return L("Local File Path", "本地文件路径")
        case .color: return L("Color", "色值")
        case .time: return L("Timestamp", "时间戳")
        case .math: return L("Math Expression", "算式")
        case .json: return "JSON"
        case .jwt: return "JWT"
        case .base64: return "Base64"
        case .urlencoded: return L("URL-Encoded", "URL 编码")
        case .cron: return L("Cron Expression", "Cron 表达式")
        case .command: return L("Shell Command", "终端命令")
        case .code: return L("Code or Error", "代码或报错")
        case .word: return L("Single Word", "单个词")
        }
    }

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

public struct PluginDefinition: Codable, Identifiable, Equatable {
    public var id: String
    public var name: String
    public var summary: String?
    public var author: String?
    public var version: String?
    public var homepage: String?
    public var category: String?
    public var minAppVersion: String?
    public var iconRaw: String
    public var supportedKinds: [PayloadKind]
    public var requiresEditable: Bool
    public var outputHandling: PluginOutputHandling
    /// Script plugins only. Enforced by `PluginSandbox`; empty means no network, no personal files, no other apps.
    public var permissions: [PluginPermission]
    public var execution: PluginExecutionBody
    public var rawSource: String
    /// `match:`: the action shows only when the selection matches, and a match takes the smart slot,
    /// so a plugin can teach the bar a new kind of content.
    public var matchRegex: String?
    /// `when: json, url`: shows only when smart detection recognised one of these. Empty means any text.
    public var contentTypes: [PluginContentType]

    public init(
        id: String,
        name: String,
        summary: String? = nil,
        author: String? = nil,
        version: String? = nil,
        homepage: String? = nil,
        category: String? = nil,
        minAppVersion: String? = nil,
        iconRaw: String = "symbol:puzzlepiece.extension",
        supportedKinds: [PayloadKind] = [.text],
        requiresEditable: Bool = false,
        outputHandling: PluginOutputHandling = .toast,
        permissions: [PluginPermission] = [],
        execution: PluginExecutionBody,
        rawSource: String,
        matchRegex: String? = nil,
        contentTypes: [PluginContentType] = []
    ) {
        self.id = id
        self.name = name
        self.summary = summary
        self.author = author
        self.version = version
        self.homepage = homepage
        self.category = category
        self.minAppVersion = minAppVersion
        self.iconRaw = iconRaw
        self.supportedKinds = supportedKinds
        self.requiresEditable = requiresEditable
        self.outputHandling = outputHandling
        self.permissions = permissions
        self.execution = execution
        self.rawSource = rawSource
        self.matchRegex = matchRegex
        self.contentTypes = contentTypes
    }

    /// Limited to specific content, so a hit is a deterministic recommendation.
    public var isContentSpecific: Bool { matchRegex != nil || !contentTypes.isEmpty }

    public var isScriptPlugin: Bool {
        execution.isScriptSubprocess
    }

    public var actionID: String {
        "plugin.\(id)"
    }

    public var homepageURL: URL? {
        guard let raw = homepage?.trimmingCharacters(in: .whitespacesAndNewlines),
              let url = URL(string: raw),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return nil
        }
        return url
    }

    /// Concise human-readable description shown on Workshop cards and install review dialogs.
    public var displaySubtitle: String {
        if let summary = summary?.trimmingCharacters(in: .whitespacesAndNewlines), !summary.isEmpty {
            return summary
        }
        switch execution {
        case .openURL(let template):
            if let url = URL(string: template.replacingOccurrences(of: PluginParser.placeholder, with: "q")),
               let host = url.host, !host.isEmpty {
                return L("Open selection on \(host)", "在 \(host) 中打开所选内容")
            }
            return template
        case .aiPrompt(let template):
            let firstLine = template.components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .first { !$0.isEmpty } ?? ""
            return firstLine.isEmpty ? L("Process selection with default AI", "用默认 AI 处理所选内容") : firstLine
        case .shell, .python, .appleScript, .javaScript:
            let kinds = supportedKinds.map { $0 == .text ? L("Text", "文字") : L("Image", "图片") }.joined(separator: " / ")
            return L("\(kinds) · \(outputHandling.shortLabel)", "处理\(kinds) · \(outputHandling.shortLabel)")
        }
    }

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

// MARK: - Parser (PluginGuide.md: `paio 1`, fields, `--- action`, then the body up to the end of the file)

public enum PluginParseError: LocalizedError, Equatable {
    case missingHeaderMarker
    case missingName
    case missingActionBody
    case unsafeURLScheme(String)
    case unsupportedFormat(String)
    case unreadableLine(Int)
    case duplicateField(String)
    case multipleActions
    case unknownAction(String)
    case unknownTrigger(String)
    case unknownPermission(String)
    case multilineURL
    case hiddenCharacter(line: Int)
    case scriptBlockedFromSelectionInstall(PluginDefinition)

    public var errorDescription: String? {
        let sep = PopLocalization.isChinese ? "、" : ", "
        switch self {
        case .missingHeaderMarker:
            return L("Not a valid plugin file: the first line must be \(PluginParser.header)", "不是有效的插件文件：首行应为 \(PluginParser.header)")
        case .missingName:
            return L("Missing `name` (button label)", "缺少 name（按钮名称）")
        case .missingActionBody:
            return L(
                "Missing action: add `--- <action>` (\(PluginParser.actionNames.joined(separator: sep))) followed by its content",
                "缺少动作：请写一行 --- 加动作名（\(PluginParser.actionNames.joined(separator: sep))），并在下方填写内容"
            )
        case .unsafeURLScheme(let scheme):
            return L("URLs starting with \(scheme): are not allowed", "不允许打开 \(scheme): 开头的链接")
        case .unsupportedFormat(let found):
            return L(
                "This plugin uses format version \(found); this version of PopAllInOne supports up to \(PluginParser.formatVersion). Please update the app.",
                "该插件使用格式版本 \(found)，当前应用最高支持 \(PluginParser.formatVersion)，请先更新 PopAllInOne"
            )
        case .unreadableLine(let line):
            return L("Line \(line) is invalid; expected `field: value`", "第 \(line) 行格式有误，应写成「字段: 值」")
        case .duplicateField(let key):
            return L("Duplicate field `\(key)`; keep only one", "字段 \(key) 重复出现，请只保留一行")
        case .multipleActions:
            return L("Each `.paio` file can define only one action; split multiple actions into separate files", "每个插件文件只能定义一个动作，请拆分为多个文件")
        case .unknownAction(let raw):
            return L("Unknown action `\(raw)`; allowed actions: \(PluginParser.actionNames.joined(separator: sep))", "不支持的动作 \(raw)，可选值：\(PluginParser.actionNames.joined(separator: sep))")
        case .unknownTrigger(let raw):
            return L(
                "Unknown `when` trigger `\(raw)`; allowed values: text, image, \(PluginContentType.allCases.map(\.rawValue).joined(separator: sep))",
                "when 中不支持 \(raw)，可选值：text、image、\(PluginContentType.allCases.map(\.rawValue).joined(separator: sep))"
            )
        case .unknownPermission(let raw):
            return L(
                "Unknown permission `\(raw)`; allowed values: \(PluginPermission.allCases.map(\.rawValue).joined(separator: sep))",
                "不支持的权限 \(raw)，可选值：\(PluginPermission.allCases.map(\.rawValue).joined(separator: sep))"
            )
        case .multilineURL:
            return L("`--- open` accepts only a single-line URL", "--- open 下方只能写一行网址")
        case .hiddenCharacter(let line):
            return L(
                "Line \(line) contains hidden control characters that could disguise what runs; installation refused",
                "第 \(line) 行包含隐藏控制字符，显示内容可能与实际运行不一致，已拒绝加载"
            )
        case .scriptBlockedFromSelectionInstall(let def):
            return L(
                "\"\(def.name)\" runs a script and cannot be installed directly from a text selection. It has been opened in Plugins for code review.",
                "「\(def.name)」包含脚本，不能从划选文字直接安装。已在插件页打开，请审阅代码后再保存。"
            )
        }
    }
}

public enum PluginParser {
    /// Highest format this build reads. Raise it only when an old app would misread a new file.
    public static let formatVersion = 1
    public static let header = "paio \(formatVersion)"
    /// Replaced by the selected text in `open` and `ai` bodies.
    public static let placeholder = "{text}"
    static let actionNames = ["open", "ai", "shell", "python", "applescript", "javascript"]

    /// The version in `paio <version>`, or nil when the line is not our header.
    private static func headerVersion(_ line: String) -> String? {
        let parts = line.split(whereSeparator: \.isWhitespace)
        guard parts.count == 2, parts[0].lowercased() == "paio", parts[1].first?.isNumber == true else { return nil }
        return String(parts[1])
    }

    /// Bidi overrides, zero-width and control characters make the reviewed text differ from what runs ("Trojan Source").
    private static func rejectHiddenCharacters(_ text: String) throws {
        for (index, line) in text.components(separatedBy: "\n").enumerated() {
            for scalar in line.unicodeScalars {
                switch scalar.value {
                case 0x09: continue
                case 0x00...0x1F, 0x7F...0x9F, 0xAD, 0x200B, 0x200E, 0x200F, 0x2028, 0x2029,
                     0x202A...0x202E, 0x2060...0x2069, 0xFEFF, 0xE0000...0xE007F:
                    throw PluginParseError.hiddenCharacter(line: index + 1)
                default: continue
                }
            }
        }
    }
    public static func looksLikePluginSnippet(_ text: String?) -> Bool {
        guard let text else { return false }
        // Header first: runs on every selection, so a 200 KB one must not be trimmed, counted and split (~2 ms).
        let firstLine = String(text.drop(while: \.isWhitespace).prefix(while: { !$0.isNewline }).prefix(256))
        guard headerVersion(firstLine) != nil || LegacyPluginImporter.isHeader(firstLine) else { return false }
        return text.trimmingCharacters(in: .whitespacesAndNewlines).count <= 15_000
    }

    /// Splits a file into its fields (keys lowercased), action name and body. Also used by `PluginLinter`.
    static func scan(_ source: String) throws -> (fields: [String: String], action: String?, body: String) {
        let lines = PluginSignature.stripped(source).components(separatedBy: "\n")
        guard let version = lines.first.flatMap(headerVersion) else { throw PluginParseError.missingHeaderMarker }
        guard let number = Int(version), (1...formatVersion).contains(number) else {
            throw PluginParseError.unsupportedFormat(version)
        }
        var fields: [String: String] = [:]
        for (index, line) in lines.enumerated().dropFirst() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            if trimmed.hasPrefix("---") {
                let action = trimmed.dropFirst(3).trimmingCharacters(in: .whitespaces).lowercased()
                let body = lines[(index + 1)...].joined(separator: "\n").trimmingCharacters(in: .newlines)
                return (fields, action, body)
            }
            guard let colon = trimmed.firstIndex(of: ":") else { throw PluginParseError.unreadableLine(index + 1) }
            let key = trimmed[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            // Last-one-wins would let a file show one value and use another.
            guard fields[key] == nil else { throw PluginParseError.duplicateField(key) }
            fields[key] = trimmed[trimmed.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        return (fields, nil, "")
    }

    static func list(_ raw: String?) -> [String] {
        (raw ?? "").lowercased().split(whereSeparator: { ", \t[]".contains($0) }).map(String.init)
    }

    public static func parse(_ rawText: String) throws -> PluginDefinition {
        // Strip optional markdown code fences if the user selected a whole ``` block.
        let source = stripMarkdownCodeFences(rawText.replacingOccurrences(of: "\r\n", with: "\n"))
        try rejectHiddenCharacters(source)
        if LegacyPluginImporter.isHeader(source.components(separatedBy: "\n")[0]) {
            // Converted before anyone reviews or saves it, so what is shown, stored and run is always our own format.
            return try parse(LegacyPluginImporter.convert(source))
        }

        let (fields, action, body) = try scan(source)
        guard let name = cleanOptional(fields["name"]) else { throw PluginParseError.missingName }
        guard let action, !action.isEmpty else { throw PluginParseError.missingActionBody }
        guard let execution = PluginExecutionBody(actionName: action, body: action == "open" ? body.trimmingCharacters(in: .whitespacesAndNewlines) : body) else {
            throw PluginParseError.unknownAction(action)
        }
        guard !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw PluginParseError.missingActionBody }
        if case .openURL(let template) = execution {
            if let blocked = PluginRunner.blockedURLScheme(in: template) { throw PluginParseError.unsafeURLScheme(blocked) }
            if template.contains("\n") { throw PluginParseError.multilineURL }
        }

        var permissions: [PluginPermission] = []
        for raw in list(fields["permissions"]) {
            guard let permission = PluginPermission(rawValue: raw) else { throw PluginParseError.unknownPermission(raw) }
            if !permissions.contains(permission) { permissions.append(permission) }
        }

        var kinds = Set<PayloadKind>()
        var contentTypes: [PluginContentType] = []
        for raw in list(fields["when"]) {
            if raw == "text" || raw == "image" {
                kinds.insert(raw == "text" ? .text : .image)
            } else if let type = PluginContentType(rawValue: raw) {
                if !contentTypes.contains(type) { contentTypes.append(type) }
            } else {
                // Ignoring it would make the button appear everywhere.
                throw PluginParseError.unknownTrigger(raw)
            }
        }
        if kinds.contains(.text) { contentTypes = [] } // `text` already means any text
        if kinds.isEmpty || !contentTypes.isEmpty { kinds.insert(.text) }

        let explicitID = sanitizeID(fields["id"] ?? "")
        let homepage = cleanOptional(fields["homepage"]).flatMap { raw in
            ["http", "https"].contains(URL(string: raw)?.scheme?.lowercased() ?? "") ? raw : nil
        }

        return PluginDefinition(
            id: explicitID.contains { $0.isLetter || $0.isNumber } ? explicitID : makeDeterministicID(from: name),
            name: name,
            summary: cleanOptional(fields["description"]),
            author: cleanOptional(fields["author"]),
            version: cleanOptional(fields["version"]),
            homepage: homepage,
            category: cleanOptional(fields["category"]),
            minAppVersion: cleanOptional(fields["minappversion"]),
            iconRaw: cleanOptional(fields["icon"]) ?? "kubai:puzzle",
            supportedKinds: [.text, .image].filter(kinds.contains),
            requiresEditable: fields["editable"]?.lowercased() == "true",
            outputHandling: fields["output"].flatMap { PluginOutputHandling(rawValue: $0.lowercased()) } ?? defaultOutput(for: execution),
            permissions: permissions,
            execution: execution,
            rawSource: source.trimmingCharacters(in: .whitespacesAndNewlines),
            // An invalid pattern would hide the plugin forever, so it is ignored instead.
            matchRegex: cleanOptional(fields["match"]).flatMap { (try? NSRegularExpression(pattern: $0)) != nil ? $0 : nil },
            contentTypes: contentTypes
        )
    }

    static func defaultOutput(for execution: PluginExecutionBody) -> PluginOutputHandling {
        switch execution {
        case .openURL: return .none
        case .aiPrompt: return .panel
        default: return .toast
        }
    }

    /// Validates a selection-triggered installation request: strictly blocks script plugins from direct selection install!
    public static func parseForSelectionInstall(_ rawText: String) throws -> PluginDefinition {
        let parsed = try parse(rawText)
        if parsed.isScriptPlugin {
            throw PluginParseError.scriptBlockedFromSelectionInstall(parsed)
        }
        return parsed
    }

    private static func stripMarkdownCodeFences(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("```") else { return trimmed }
        var lines = trimmed.components(separatedBy: .newlines)
        if !lines.isEmpty { lines.removeFirst() }
        if lines.last?.trimmingCharacters(in: .whitespaces) == "```" {
            lines.removeLast()
        }
        return lines.joined(separator: "\n")
    }

    private static func cleanOptional(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    public static func sanitizeID(_ raw: String) -> String {
        let allowed = raw.lowercased().map { ch -> Character in
            if ch.isASCII && (ch.isLetter || ch.isNumber || ch == "_" || ch == "-") {
                return ch
            }
            return "_"
        }
        return String(allowed)
    }

    private static func makeDeterministicID(from name: String) -> String {
        var hash: UInt64 = 5381
        for byte in name.utf8 {
            hash = ((hash << 5) &+ hash) &+ UInt64(byte)
        }
        return String(format: "ext_%08x", UInt32(hash & 0xFFFF_FFFF))
    }
}

// MARK: - Import of YAML-style snippets (`# popclip` and our own pre-release `# popallinone-plugin`)

/// Import only: a snippet is rewritten in our format before review, and never stored or listed as it was.
enum LegacyPluginImporter {
    static func isHeader(_ line: String) -> Bool {
        let low = line.lowercased().filter { !$0.isWhitespace }
        return low == "#popclip" || low == "#popallinone-plugin"
    }

    static func convert(_ source: String) throws -> String {
        let fields = try scanFields(source)
        func first(_ keys: String...) -> String? { keys.lazy.compactMap { fields[$0] }.first { !$0.isEmpty } }
        func ours(_ template: String) -> String {
            ["***", "{{text}}", "{{input}}"].reduce(template) { $0.replacingOccurrences(of: $1, with: PluginParser.placeholder) }
        }
        if let format = first("format"), format != "1" { throw PluginParseError.unsupportedFormat(format) }
        guard let name = first("name") else { throw PluginParseError.missingName }

        let actions: [PluginExecutionBody] = [
            first("url").map { .openURL(template: ours($0)) },
            first("aiprompt", "ai_prompt", "prompt").map { .aiPrompt(template: ours($0)) },
            first("shell", "shell script", "shellscript").map { .shell(script: $0) },
            first("python", "python script").map { .python(script: $0) },
            first("applescript", "apple script").map { .appleScript(script: $0) },
            first("javascript", "jxa").map { .javaScript(script: $0) }
        ].compactMap { $0 }
        guard let execution = actions.first else { throw PluginParseError.missingActionBody }
        guard actions.count == 1 else { throw PluginParseError.multipleActions }

        let after: [String: PluginOutputHandling] = [
            "copy-result": .copy, "paste-result": .replace, "show-result": .toast, "preview-result": .panel
        ]
        let popAfter = first("after")?.lowercased()
        let inputs = first("inputs")?.lowercased() ?? "text"
        let permissions = try PluginParser.list(first("permissions")).filter { $0 != "none" }.map { raw in
            guard let permission = PluginPermission(rawValue: raw) else { throw PluginParseError.unknownPermission(raw) }
            return permission
        }
        return PluginSerializer.serialize(
            id: first("id"),
            name: name,
            summary: first("description", "summary"),
            author: first("author"),
            version: first("version"),
            homepage: first("homepage", "website"),
            category: first("category"),
            minAppVersion: first("minappversion", "min_app_version"),
            iconRaw: first("icon") ?? "",
            supportedKinds: [.text, .image].filter { inputs.contains($0.rawValue) },
            requiresEditable: ["true", "yes", "1"].contains(first("requireseditable")?.lowercased() ?? "") || popAfter == "paste-result",
            outputHandling: first("output").flatMap { PluginOutputHandling(rawValue: $0.lowercased()) }
                ?? popAfter.flatMap { after[$0] } ?? PluginParser.defaultOutput(for: execution),
            permissions: permissions,
            matchRegex: first("regex"),
            execution: execution
        )
    }

    /// Top-level `key: value` and `key: |` fields, keys lowercased.
    private static func scanFields(_ source: String) throws -> [String: String] {
        let lines = source.components(separatedBy: "\n")
        let headerIdx = 0
        let isPopClip = lines[0].lowercased().contains("popclip")
        var fields: [String: String] = [:]
        var i = headerIdx + 1
        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") {
                i += 1
                continue
            }
            guard let colonIdx = line.firstIndex(of: ":") else {
                i += 1
                continue
            }
            let key = line[..<colonIdx].trimmingCharacters(in: .whitespaces).lowercased()
            let afterColon = line[line.index(after: colonIdx)...].trimmingCharacters(in: .whitespaces)
            // PopClip action lists repeat keys legitimately.
            if fields[key] != nil, !isPopClip {
                throw PluginParseError.duplicateField(key)
            }

            if afterColon == "|" || afterColon == "|-" || afterColon == ">" {
                i += 1
                var blockLines: [String] = []
                var baseIndent: Int?
                while i < lines.count {
                    let nextLine = lines[i]
                    if nextLine.trimmingCharacters(in: .whitespaces).isEmpty {
                        blockLines.append("")
                        i += 1
                        continue
                    }
                    let indent = nextLine.prefix(while: { $0 == " " || $0 == "\t" }).count
                    if indent == 0 {
                        break
                    }
                    if baseIndent == nil {
                        baseIndent = indent
                    }
                    let dropCount = min(indent, baseIndent ?? indent)
                    blockLines.append(String(nextLine.dropFirst(dropCount)))
                    i += 1
                }
                fields[key] = blockLines.joined(separator: "\n").trimmingCharacters(in: .newlines)
            } else {
                fields[key] = unquoteYAMLValue(afterColon)
                i += 1
            }
        }

        return fields
    }

    private static func unquoteYAMLValue(_ raw: String) -> String {
        if raw.hasPrefix("\"") && raw.hasSuffix("\""), raw.count >= 2 {
            let inner = String(raw.dropFirst().dropLast())
            return inner
                .replacingOccurrences(of: "\\\"", with: "\"")
                .replacingOccurrences(of: "\\\\", with: "\\")
        }
        if raw.hasPrefix("'") && raw.hasSuffix("'"), raw.count >= 2 {
            return String(raw.dropFirst().dropLast())
        }
        return raw
    }
}

// MARK: - Serializer

public enum PluginSerializer {
    /// Emits clean, round-trip-safe source from structured fields.
    public static func serialize(
        id: String? = nil,
        name: String,
        summary: String? = nil,
        author: String? = nil,
        version: String? = nil,
        homepage: String? = nil,
        category: String? = nil,
        minAppVersion: String? = nil,
        iconRaw: String,
        supportedKinds: [PayloadKind],
        contentTypes: [PluginContentType] = [],
        requiresEditable: Bool = false,
        outputHandling: PluginOutputHandling = .toast,
        permissions: [PluginPermission] = [],
        matchRegex: String? = nil,
        execution: PluginExecutionBody
    ) -> String {
        var lines = [PluginParser.header]
        func append(_ key: String, _ value: String?) {
            // One field, one line: a line break in a value could otherwise smuggle in another field.
            let flat = (value ?? "").components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(in: .whitespaces)
            if !flat.isEmpty { lines.append("\(key): \(flat)") }
        }

        append("id", id.map { PluginParser.sanitizeID($0) })
        append("name", name)
        append("description", summary)
        append("author", author)
        append("version", version)
        append("category", category)
        append("homepage", homepage)
        append("minAppVersion", minAppVersion)
        append("icon", iconRaw.trimmingCharacters(in: .whitespaces).isEmpty ? "kubai:puzzle" : iconRaw)

        let takesText = supportedKinds.contains(.text) || supportedKinds.isEmpty
        var when = takesText ? PluginContentType.allCases.filter(contentTypes.contains).map(\.rawValue) : []
        if takesText, when.isEmpty { when = ["text"] }
        if supportedKinds.contains(.image) { when.append("image") }
        append("when", when.joined(separator: ", "))
        append("match", matchRegex)
        if requiresEditable { append("editable", "true") }
        if execution.isScriptSubprocess {
            append("permissions", PluginPermission.allCases.filter(permissions.contains).map(\.rawValue).joined(separator: ", "))
        }
        if execution.isScriptSubprocess { append("output", outputHandling.rawValue) }

        lines += ["", "--- \(execution.actionName)", execution.body.trimmingCharacters(in: .newlines)]
        return lines.joined(separator: "\n")
    }

    public static func serialize(_ plugin: PluginDefinition) -> String {
        serialize(
            id: plugin.id,
            name: plugin.name,
            summary: plugin.summary,
            author: plugin.author,
            version: plugin.version,
            homepage: plugin.homepage,
            category: plugin.category,
            minAppVersion: plugin.minAppVersion,
            iconRaw: plugin.iconRaw,
            supportedKinds: plugin.supportedKinds,
            contentTypes: plugin.contentTypes,
            requiresEditable: plugin.requiresEditable,
            outputHandling: plugin.outputHandling,
            permissions: plugin.permissions,
            matchRegex: plugin.matchRegex,
            execution: plugin.execution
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

public enum PluginRunner {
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
            "POP_TEXT": inputText,
            "POPCLIP_TEXT": inputText, // imported PopClip scripts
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
        process.executableURL = URL(fileURLWithPath: launch[0])
        process.arguments = Array(launch.dropFirst())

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

    private static let blockedSchemes: Set<String> = ["javascript", "data", "file", "vbscript"]

    public static func blockedURLScheme(in template: String) -> String? {
        let trimmed = template.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let colon = trimmed.firstIndex(of: ":") else { return nil }
        let scheme = trimmed[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
        return blockedSchemes.contains(scheme) ? scheme : nil
    }

    /// Returns the custom URL scheme when a URL plugin launches a local app protocol instead of http/https.
    public static func customAppScheme(in template: String) -> String? {
        let trimmed = template.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let colon = trimmed.firstIndex(of: ":") else { return nil }
        let scheme = trimmed[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
        guard !scheme.isEmpty, scheme != "http", scheme != "https" else { return nil }
        return scheme
    }

    public static func renderURLTemplate(_ template: String, text: String) -> URL? {
        if blockedURLScheme(in: template) != nil { return nil }
        let queryValueAllowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        let encoded = text.addingPercentEncoding(withAllowedCharacters: queryValueAllowed) ?? text
        let replaced = template
            .replacingOccurrences(of: PluginParser.placeholder, with: encoded)
        guard let url = URL(string: replaced),
              let scheme = url.scheme?.lowercased(),
              !blockedSchemes.contains(scheme) else {
            return nil
        }
        return url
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
