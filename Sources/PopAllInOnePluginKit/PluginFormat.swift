import Foundation
@_exported import PopAllInOneAgentWire

// The `.paio` format: models, parser and serializer. Foundation only, so the plugin directory server runs
// exactly the same rules as the app (DEVELOPMENT.md 3.10).

// MARK: - Plugin Models

/// What a selection or capture contains.
public enum PayloadKind: String, Codable, CaseIterable {
    case text
    case image
}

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
    package var actionName: String {
        switch self {
        case .openURL: return "open"
        case .aiPrompt: return "ai"
        case .shell: return "shell"
        case .python: return "python"
        case .appleScript: return "applescript"
        case .javaScript: return "javascript"
        }
    }

    package init?(actionName: String, body: String) {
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
    package var body: String {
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
    package static let actionNames = ["open", "ai", "shell", "python", "applescript", "javascript"]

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
    package static func scan(_ source: String) throws -> (fields: [String: String], action: String?, body: String) {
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

    package static func list(_ raw: String?) -> [String] {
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

    package static func defaultOutput(for execution: PluginExecutionBody) -> PluginOutputHandling {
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
package enum LegacyPluginImporter {
    package static func isHeader(_ line: String) -> Bool {
        let low = line.lowercased().filter { !$0.isWhitespace }
        return low == "#popclip" || low == "#popallinone-plugin"
    }

    package static func convert(_ source: String) throws -> String {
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

// MARK: - URL Templates

public enum PluginRunner {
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
