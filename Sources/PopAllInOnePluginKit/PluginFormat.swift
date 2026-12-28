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
    /// `ai`: what the script prints is the prompt for the default AI. `image`: the script writes a picture to
    /// `$POP_OUTPUT_IMAGE`. `terminal`: the program of an `ai` plugin runs in a Terminal window.
    case ai, image, terminal
    /// Runs by itself with every selection it is made for, and shows its first line at the end of the bar.
    case badge

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .none: return L("Silent (Ignore Output)", "静默运行（不处理输出）")
        case .copy: return L("Copy Output to Clipboard", "复制输出到剪贴板")
        case .replace: return L("Replace Selection (Copy if Read-Only)", "替换所选文字（只读时改为复制）")
        case .toast: return L("Show Toast Notification", "弹出简短提示")
        case .panel: return L("Show in Floating Panel", "在悬浮卡片中显示")
        case .ai: return L("Send Output to Default AI", "把输出交给默认 AI")
        case .image: return L("Show the Image It Creates", "显示生成的图片")
        case .terminal: return L("Open in Terminal", "在终端中打开")
        case .badge: return L("Show at the End of the Bar", "在动作栏末尾显示")
        }
    }

    public var shortLabel: String {
        switch self {
        case .none: return L("Silent", "静默运行")
        case .copy: return L("Copy", "复制结果")
        case .replace: return L("Replace", "替换原文")
        case .toast: return L("Toast", "弹出提示")
        case .panel: return L("Panel", "悬浮卡片")
        case .ai: return L("Default AI", "交给 AI")
        case .image: return L("Image", "生成图片")
        case .terminal: return L("Terminal", "终端")
        case .badge: return L("Badge", "角标")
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

    // See PluginInputs.swift.
    /// The checked drawing of an `--- icon` section.
    public var iconSVG: String?
    /// `command:`: the program on this Mac that answers an `ai` prompt instead of the default AI.
    public var command: String?
    /// `app:`: bundle ID of the desktop AI app that gets the prompt instead.
    public var appBundleID: String?
    /// `provides: ai`: the script or `command` answers prompts, and can be picked wherever the app lists AI services.
    public var providesAI = false
    public var options: [PluginInput] = []
    public var question: PluginInput?
    /// Seconds a script or program may run.
    public var timeout: Int?
    /// Folders in the user's home that `permissions:` opens one by one.
    public var folders: [PluginFolder] = []
    /// `permissions: localhost:11434`: the only ports on this Mac it may connect to.
    public var ports: [Int] = []
    /// `apps:`: bundle IDs of the only apps where the button shows. Empty means everywhere.
    public var apps: [String] = []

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

    /// Everything `permissions:` opens, as written there.
    package var declaredPermissions: [String] {
        PluginPermission.allCases.filter(permissions.contains).map(\.rawValue) + ports.map { "localhost:\($0)" } + folders.map(\.source)
    }

    /// Limited to specific content, so a hit is a deterministic recommendation.
    public var isContentSpecific: Bool { matchRegex != nil || !contentTypes.isEmpty }

    /// Runs something on this Mac: a script, or the program in `command`. Every rule for scripts applies to both.
    public var isScriptPlugin: Bool {
        execution.isScriptSubprocess || command != nil
    }

    /// The `output:` values that make sense for this action, the default first.
    public var allowedOutputs: [PluginOutputHandling] {
        switch execution {
        case .openURL: return [.none]
        case .aiPrompt:
            if appBundleID != nil { return [.panel] }
            return command == nil ? [.panel, .replace] : [.panel, .replace, .terminal]
        case .shell, .python, .appleScript, .javaScript:
            return providesAI ? [.panel, .replace] : [.toast, .panel, .replace, .copy, .badge, .ai, .image, .none]
        }
    }

    /// What the plugin's own button asks an AI; nil when it runs a script for its result.
    package var promptTemplate: String? {
        if case .aiPrompt(let template) = execution { return template }
        return providesAI ? PluginParser.placeholder : nil
    }

    /// Can answer a prompt about a screenshot.
    package var answersImages: Bool { command?.contains("{image}") ?? supportedKinds.contains(.image) }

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
    case needsNewerApp(required: String, current: String)
    case unreadableLine
    case duplicateField(String)
    case unknownField(String)
    case multipleActions
    case unknownAction(String)
    case unknownTrigger(String)
    case unknownPermission(String)
    case multilineURL
    case hiddenCharacter
    case scriptBlockedFromSelectionInstall(PluginDefinition)
    /// A value that breaks a rule of its field. Holds both languages because the reader's language is known later.
    case invalid(en: String, zh: String)
    /// Where in the file the mistake is.
    indirect case atLine(Int, PluginParseError)
    /// Every mistake in the file, so that they can be fixed in one go.
    indirect case several([PluginParseError])

    /// One by one, for lists of problems.
    package var all: [PluginParseError] {
        if case .several(let errors) = self { return errors }
        return [self]
    }

    fileprivate var line: Int {
        if case .atLine(let line, _) = self { return line }
        return 0
    }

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
                "This plugin uses format version \(found); this version of PopAllInOne reads version \(PluginParser.formatVersion). Please update the app.",
                "该插件使用格式版本 \(found)，当前应用支持版本 \(PluginParser.formatVersion)，请先更新 PopAllInOne"
            )
        case .needsNewerApp(let required, let current):
            return L(
                "This plugin needs PopAllInOne \(required) or later; you have \(current). Please update the app first.",
                "该插件需要 PopAllInOne \(required) 或更新版本（当前为 \(current)），请先更新应用"
            )
        case .unreadableLine:
            return L("Expected `field: value`", "应写成「字段: 值」")
        case .duplicateField(let key):
            return L("`\(key)` appears twice; keep only one", "\(key) 重复出现，请只保留一处")
        case .unknownField(let key):
            return L("Unknown field `\(key)`", "未知字段 \(key)")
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
                "Unknown permission `\(raw)`; allowed values: \(PluginPermission.allCases.map(\.rawValue).joined(separator: sep)), one port such as `localhost:11434`, or a folder such as `~/Notes`",
                "不支持的权限 \(raw)，可选值：\(PluginPermission.allCases.map(\.rawValue).joined(separator: sep))，也可写单个端口（如 localhost:11434）或文件夹（如 ~/Notes）"
            )
        case .multilineURL:
            return L("`--- open` accepts only a single-line URL", "--- open 下方只能写一行网址")
        case .hiddenCharacter:
            return L(
                "Contains hidden control characters that could disguise what runs; installation refused",
                "包含隐藏控制字符，显示内容可能与实际运行不一致，已拒绝加载"
            )
        case .scriptBlockedFromSelectionInstall(let def):
            return L(
                "\"\(def.name)\" runs a script and cannot be installed directly from a text selection. It has been opened in Plugins for code review.",
                "「\(def.name)」包含脚本，不能从划选文字直接安装。已在插件页打开，请审阅代码后再保存。"
            )
        case .invalid(let en, let zh):
            return L(en, zh)
        case .atLine(let line, let error):
            let text = error.errorDescription ?? ""
            return L("Line \(line): \(text)", "第 \(line) 行：\(text)")
        case .several(let errors):
            return errors.compactMap(\.errorDescription).joined(separator: "\n")
        }
    }
}

public enum PluginParser {
    /// The one format this build reads.
    public static let formatVersion = 1
    public static let header = "paio \(formatVersion)"
    /// Replaced by the selected text in `open` and `ai` bodies.
    public static let placeholder = "{text}"
    package static let actionNames = ["open", "ai", "shell", "python", "applescript", "javascript"]
    /// Every field besides `option.<key>`, in lowercase.
    package static let fieldNames: Set<String> = [
        "id", "name", "description", "author", "version", "category", "homepage", "minappversion", "icon", "when", "match", "editable",
        "apps", "output", "permissions", "command", "app", "provides", "ask", "timeout"
    ]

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
                    throw PluginParseError.atLine(index + 1, .hiddenCharacter)
                default: continue
                }
            }
        }
    }
    public static func looksLikePluginSnippet(_ text: String?) -> Bool {
        guard let text else { return false }
        // Header first: runs on every selection, so a 200 KB one must not be trimmed, counted and split (~2 ms).
        let firstLine = String(text.drop(while: \.isWhitespace).prefix(while: { !$0.isNewline }).prefix(256))
        guard headerVersion(firstLine) != nil || PopClipImporter.isHeader(firstLine) else { return false }
        return text.trimmingCharacters(in: .whitespacesAndNewlines).count <= 15_000
    }

    package struct Scan {
        package var fields: [String: String] = [:]
        /// Field names in the order they were written; options are shown in this order.
        package var keys: [String] = []
        package var icon: String?
        package var action: String?
        package var body = ""
        /// Where each field, `--- icon`, `---` (the action) and `body` start.
        var lines: [String: Int] = [:]
        var problems: [PluginParseError] = []
    }

    /// Splits a file into its fields (keys lowercased), icon, action name and body. Also used by `PluginLinter`.
    package static func scan(_ source: String) throws -> Scan {
        let lines = PluginSignature.stripped(source).components(separatedBy: "\n")
        guard let version = lines.first.flatMap(headerVersion) else { throw PluginParseError.missingHeaderMarker }
        guard Int(version) == formatVersion else { throw PluginParseError.unsupportedFormat(version) }
        var result = Scan()
        var iconLines: [String]?
        for (index, line) in lines.enumerated().dropFirst() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("---") {
                let action = trimmed.dropFirst(3).trimmingCharacters(in: .whitespaces).lowercased()
                if action == "icon" {
                    if iconLines != nil { result.problems.append(.atLine(index + 1, .duplicateField("--- icon"))) }
                    iconLines = []
                    result.lines["--- icon"] = index + 1
                    continue
                }
                let body = lines[(index + 1)...]
                result.action = action
                result.lines["---"] = index + 1
                result.lines["body"] = index + 2 + body.prefix(while: \.isEmpty).count
                result.body = body.joined(separator: "\n").trimmingCharacters(in: .newlines)
                break
            }
            if iconLines != nil {
                iconLines?.append(line)
                continue
            }
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            guard let colon = trimmed.firstIndex(of: ":") else {
                result.problems.append(.atLine(index + 1, .unreadableLine))
                continue
            }
            let key = trimmed[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            // Last-one-wins would let a file show one value and use another; ignored, it would look as if it worked.
            if result.fields[key] != nil {
                result.problems.append(.atLine(index + 1, .duplicateField(key)))
            } else if !fieldNames.contains(key), !key.hasPrefix("option.") {
                result.problems.append(.atLine(index + 1, .unknownField(key)))
            }
            result.fields[key] = trimmed[trimmed.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            result.keys.append(key)
            result.lines[key] = index + 1
        }
        result.icon = iconLines?.joined(separator: "\n")
        return result
    }

    package static func list(_ raw: String?) -> [String] {
        (raw ?? "").lowercased().split(whereSeparator: { ", \t[]".contains($0) }).map(String.init)
    }

    /// Whatever the file says has to have an effect: a mistake is refused with its line, never skipped.
    /// `appVersion` is nil outside the app, such as on the directory server.
    public static func parse(_ rawText: String, appVersion: String? = PluginPackageIO.appVersion) throws -> PluginDefinition {
        var source = rawText.replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        if source.hasPrefix("```") || source.hasPrefix("~~~") { source = self.source(inReply: source) }
        try rejectHiddenCharacters(source)
        if PopClipImporter.isHeader(source.components(separatedBy: "\n")[0]) {
            // Converted before anyone reviews or saves it, so what is shown, stored and run is always our own format.
            return try parse(PopClipImporter.convert(source), appVersion: appVersion)
        }

        let file = try scan(source)
        let fields = file.fields.filter { !$0.value.isEmpty }
        if let appVersion, let required = fields["minappversion"], PluginPackageIO.compareSemVer(appVersion, required) == .orderedAscending {
            // First, because what looks like a mistake here may be something a later version reads.
            throw PluginParseError.needsNewerApp(required: required, current: appVersion)
        }
        var problems = file.problems
        // Goes on after a mistake, so that all of them are reported.
        func check(_ place: String, _ body: () throws -> Void) {
            do {
                try body()
            } catch {
                let problem = error as? PluginParseError ?? .invalid(en: error.localizedDescription, zh: error.localizedDescription)
                problems.append(file.lines[place].map { .atLine($0, problem) } ?? problem)
            }
        }
        func fail(_ en: String, _ zh: String) -> PluginParseError { .invalid(en: en, zh: zh) }
        func refused() -> PluginParseError { problems.count == 1 ? problems[0] : .several(problems.sorted { $0.line < $1.line }) }

        if fields["name"] == nil { problems.append(.missingName) }
        var execution: PluginExecutionBody?
        check("---") {
            let body = file.body.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let action = file.action, !action.isEmpty else { throw PluginParseError.missingActionBody }
            guard let found = PluginExecutionBody(actionName: action, body: action == "open" ? body : file.body) else { throw PluginParseError.unknownAction(action) }
            guard !body.isEmpty else { throw PluginParseError.missingActionBody }
            execution = found
        }
        guard let execution else { throw refused() } // the other rules depend on the action

        let name = fields["name"] ?? ""
        var plugin = PluginDefinition(
            id: fields["id"] ?? makeDeterministicID(from: name),
            name: name,
            summary: fields["description"],
            author: fields["author"],
            version: fields["version"],
            homepage: fields["homepage"],
            category: fields["category"],
            minAppVersion: fields["minappversion"],
            iconRaw: fields["icon"] ?? "kubai:puzzle",
            requiresEditable: fields["editable"]?.lowercased() == "true",
            execution: execution,
            rawSource: source,
            matchRegex: fields["match"]
        )
        check("id") {
            guard plugin.id.range(of: "^[a-z0-9][a-z0-9_-]{0,63}$", options: .regularExpression) != nil else {
                throw fail("`id` may use lowercase letters, digits and hyphens, 64 characters at most", "id 只能使用小写字母、数字和连字符，最多 64 个字符")
            }
        }
        check("homepage") {
            if fields["homepage"] != nil, plugin.homepageURL?.host == nil { throw fail("`homepage` must be an address that starts with https://", "homepage 应为以 https:// 开头的网址") }
        }
        check("icon") {
            guard let icon = fields["icon"] else { return }
            if file.icon != nil { throw fail("Use either `icon` or `--- icon`, not both", "icon 和 --- icon 只能写一个") }
            if icon.lowercased().hasPrefix("app:"), !isBundleID(String(icon.dropFirst(4)).trimmingCharacters(in: .whitespaces)) {
                throw fail("`icon: app:` needs a bundle ID such as `com.apple.Notes`", "icon: app: 后应填写 com.apple.Notes 这样的 Bundle ID")
            }
        }
        check("--- icon") { plugin.iconSVG = try file.icon.map(PluginIcon.validate) }

        check("when") {
            var kinds = Set<PayloadKind>()
            for raw in list(fields["when"]) {
                if let kind = PayloadKind(rawValue: raw) {
                    kinds.insert(kind)
                } else if let type = PluginContentType(rawValue: raw) {
                    if !plugin.contentTypes.contains(type) { plugin.contentTypes.append(type) }
                } else {
                    throw PluginParseError.unknownTrigger(raw)
                }
            }
            if kinds.contains(.text), !plugin.contentTypes.isEmpty {
                throw fail("`when` includes both `text` (any text) and specific types; remove `text` or the specific types", "when 中同时写了 text（任意文字）和具体类型，请移除 text 或具体类型")
            }
            if kinds.isEmpty || !plugin.contentTypes.isEmpty { kinds.insert(.text) }
            plugin.supportedKinds = [.text, .image].filter(kinds.contains)
        }
        check("match") {
            guard let pattern = fields["match"] else { return }
            guard (try? NSRegularExpression(pattern: pattern)) != nil else { throw fail("`match` is not a valid regular expression", "match 的正则表达式无效") }
            guard plugin.supportedKinds.contains(.text) else { throw fail("`match` only applies to text; remove it", "match 只适用于文字，请移除") }
        }
        check("editable") {
            guard ["true", "false"].contains(fields["editable"]?.lowercased() ?? "false") else { throw fail("`editable` must be `true` or `false`", "editable 只能填 true 或 false") }
        }
        check("apps") {
            plugin.apps = (fields["apps"] ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            guard plugin.apps.count <= 20, plugin.apps.allSatisfy(isBundleID) else {
                throw fail("`apps` takes up to 20 bundle IDs such as `com.apple.Safari`, separated by commas", "apps 应为 com.apple.Safari 这样的 Bundle ID，用逗号分隔，最多 20 个")
            }
        }

        for key in file.keys where key.hasPrefix("option.") {
            check(key) { plugin.options.append(try PluginInput(key: String(key.dropFirst("option.".count)), file.fields[key] ?? "")) }
        }
        if plugin.options.count > PluginInput.maxOptions {
            problems.append(fail("A plugin can have \(PluginInput.maxOptions) options at most", "一个插件最多有 \(PluginInput.maxOptions) 个选项"))
        }
        check("ask") { plugin.question = try fields["ask"].map { try PluginInput(key: "ask", $0, isQuestion: true) } }

        check("command") {
            guard let command = fields["command"] else { return }
            guard case .aiPrompt = execution else { throw fail("`command` answers the prompt of an `--- ai` plugin; other actions cannot use it", "command 用于回答 --- ai 的提示词，其他动作不能使用") }
            try PluginCommand.validate(command)
            plugin.command = command
            if plugin.supportedKinds.contains(.image), !command.contains("{image}") {
                throw fail("`when` includes `image`, but `command` never receives it; add `{image}`", "when 中包含 image，但 command 没有接收图片，请加上 {image}")
            }
        }
        check("app") {
            guard let app = fields["app"] else { return }
            guard case .aiPrompt = execution else { throw fail("`app` receives the prompt of an `--- ai` plugin; other actions cannot use it", "app 用于接收 --- ai 的提示词，其他动作不能使用") }
            guard fields["command"] == nil else { throw fail("Use either `command` or `app`, not both", "command 和 app 只能写一个") }
            guard isBundleID(app) else { throw fail("`app` must be a bundle ID such as `com.openai.chat`", "app 应为 com.openai.chat 这样的 Bundle ID") }
            plugin.appBundleID = app
        }
        let isScript = execution.isScriptSubprocess || fields["command"] != nil
        check("provides") {
            guard let provides = fields["provides"] else { return }
            guard provides.lowercased() == "ai", isScript else { throw fail("`provides` can only be `ai`, and needs a script or a `command`", "provides 只能填 ai，并且需要有脚本或 command") }
            plugin.providesAI = true
        }
        check("permissions") {
            guard let raw = fields["permissions"] else { return }
            guard isScript else { throw fail("`permissions` applies only to scripts and `command`; remove it", "只有脚本和 command 需要 permissions，请移除") }
            try readPermissions(raw, into: &plugin)
        }
        check("timeout") {
            guard let raw = fields["timeout"] else { return }
            guard isScript else { throw fail("`timeout` applies only to scripts and `command`; remove it", "只有脚本和 command 需要 timeout，请移除") }
            guard let seconds = Int(raw), (5...600).contains(seconds) else { throw fail("`timeout` must be a number of seconds from 5 to 600", "timeout 应为 5 到 600 之间的秒数") }
            plugin.timeout = seconds
        }
        plugin.outputHandling = plugin.providesAI ? .panel : defaultOutput(for: execution)
        check("output") {
            guard let raw = fields["output"] else { return }
            let allowed = plugin.allowedOutputs
            guard allowed.count > 1 else { throw fail("`output` does nothing for this action; remove it", "output 对该动作不起作用，请移除") }
            guard let output = PluginOutputHandling(rawValue: raw.lowercased()), allowed.contains(output) else {
                throw fail("`output: \(raw)` does not fit this action; use \(allowed.map(\.rawValue).joined(separator: ", "))", "该动作不能使用 output: \(raw)，可选值：\(allowed.map(\.rawValue).joined(separator: "、"))")
            }
            plugin.outputHandling = output
            // A Terminal window runs outside the sandbox, so only the permission that says so may open one.
            guard output != .terminal || plugin.hasFullAccess else {
                throw fail("`output: terminal` needs `permissions: full`, because Terminal runs outside the sandbox", "output: terminal 需要 permissions: full，因为终端不受沙盒限制")
            }
            // It sees every selection without a click, passwords too: it gets the text and nothing else, and there is nobody to ask.
            guard output == .badge else { return }
            for name in ["permissions", "ask", "timeout"] where fields[name] != nil {
                throw fail("`output: badge` runs by itself with every selection, so it cannot have `\(name)`; remove it", "output: badge 会在每次选中文字时自动运行，不能使用 \(name)，请移除")
            }
            guard plugin.supportedKinds == [.text] else { throw fail("`output: badge` works only with text; remove `image` from `when`", "output: badge 只适用于文字，请从 when 中移除 image") }
            guard !plugin.options.contains(where: { $0.isRequired || $0.kind == .secret }) else {
                throw fail("With `output: badge`, every option needs a default value or `optional`, and none can be `secret`", "使用 output: badge 时，选项必须有默认值或写明 optional，并且不能是 secret")
            }
        }
        if case .openURL(let template) = execution { check("body") { try checkLink(template, of: plugin) } }
        problems += placeholderProblems(in: plugin, file)

        guard problems.isEmpty else { throw refused() }
        return plugin
    }

    private static func readPermissions(_ raw: String, into plugin: inout PluginDefinition) throws {
        for part in raw.split(separator: ",").map({ $0.trimmingCharacters(in: .whitespaces) }) {
            if ["~", "/", "write:"].contains(where: part.hasPrefix) {
                let folder = try PluginFolder(part)
                if plugin.folders.contains(where: { $0.name.lowercased() == folder.name.lowercased() }) { throw PluginParseError.duplicateField(folder.path) }
                plugin.folders.append(folder)
                continue
            }
            for word in list(part) {
                if word.hasPrefix("localhost:"), let port = Int(word.dropFirst("localhost:".count)), (1...65_535).contains(port) {
                    if !plugin.ports.contains(port) { plugin.ports.append(port) }
                } else if let permission = PluginPermission(rawValue: word) {
                    if !plugin.permissions.contains(permission) { plugin.permissions.append(permission) }
                } else {
                    throw PluginParseError.unknownPermission(word)
                }
            }
        }
        if !plugin.execution.isScriptSubprocess, let extra = [PluginPermission.ai, .links, .page].first(where: plugin.permissions.contains) {
            throw PluginParseError.invalid(en: "`permissions: \(extra.rawValue)` is only for scripts, not for `command`", zh: "permissions: \(extra.rawValue) 只适用于脚本，不适用于 command")
        }
        if plugin.providesAI, plugin.permissions.contains(.ai) {
            throw PluginParseError.invalid(en: "A plugin that `provides: ai` cannot ask your AI itself: it may be the one that is asked", zh: "使用 provides: ai 的插件不能再声明 permissions: ai，因为被提问的可能就是它自己")
        }
    }

    private static func checkLink(_ template: String, of plugin: PluginDefinition) throws {
        if let blocked = PluginRunner.blockedURLScheme(in: template) { throw PluginParseError.unsafeURLScheme(blocked) }
        if template.contains("\n") { throw PluginParseError.multilineURL }
        // An option must never decide what kind of link is opened.
        guard template.range(of: "^[A-Za-z][A-Za-z0-9+.-]*:", options: .regularExpression) != nil else {
            throw PluginParseError.invalid(en: "The link must start with a scheme such as `https:`", zh: "链接必须以 https: 等协议开头")
        }
        let values = plugin.sampleValues.merging(["ask": "x", "app": "x", "date": "x"]) { $1 }
        guard !template.contains(where: \.isWhitespace), let url = PluginRunner.renderURLTemplate(template, text: "x", values: values),
              PluginRunner.customAppScheme(in: template) != nil || url.host?.isEmpty == false else {
            throw PluginParseError.invalid(en: "This is not a valid link; write a space as %20", zh: "链接无效；其中的空格应写成 %20")
        }
    }

    /// A placeholder that nothing fills in would reach the link, the prompt or the program as it is.
    private static func placeholderProblems(in plugin: PluginDefinition, _ file: Scan) -> [PluginParseError] {
        guard !plugin.execution.isScriptSubprocess else { return [] }
        var problems: [PluginParseError] = [], used = Set<String>()
        func report(_ line: Int?, _ en: String, _ zh: String) {
            let problem = PluginParseError.invalid(en: en, zh: zh)
            problems.append(line.map { .atLine($0, problem) } ?? problem)
        }
        var texts: [(text: String, line: Int?, isCommand: Bool)] = plugin.command.map { [($0, file.lines["command"], true)] } ?? []
        for (index, text) in file.body.components(separatedBy: "\n").enumerated() { texts.append((text, (file.lines["body"] ?? 1) + index, false)) }
        for (text, line, isCommand) in texts {
            if !isCommand, ["{{text}}", "{{input}}"].contains(where: text.contains) || (plugin.execution.actionName == "open" && text.contains("***")) {
                report(line, "Use \(placeholder) as the selected-text placeholder", "所选文字占位符请写成 \(placeholder)")
            }
            for name in PluginTemplate.names(in: text).sorted() where used.insert(isCommand ? "command " + name : name).inserted {
                switch name {
                case "prompt" where !isCommand, "image" where !isCommand:
                    report(line, "`{\(name)}` works only in `command`", "{\(name)} 只能用在 command 中")
                case "ask" where file.fields["ask"] == nil:
                    report(line, "`{ask}` is used but there is no `ask` field", "使用了 {ask}，但没有写 ask 字段")
                case "ask" where isCommand && plugin.providesAI:
                    report(line, "`{ask}` cannot be used in `command` with `provides: ai`; nothing is asked there", "使用 provides: ai 时，command 中不能写 {ask}，因为那时不会询问用户")
                case _ where name.hasPrefix("option.") && file.fields[name] == nil:
                    report(line, "`{\(name)}` is used but there is no `\(name)` field", "使用了 {\(name)}，但没有写 \(name) 字段")
                default: break
                }
            }
        }
        let names = Set(used.map { $0.replacingOccurrences(of: "command ", with: "") })
        for option in plugin.options {
            let line = file.lines["option.\(option.key)"]
            if option.kind == .secret {
                // Visible to every process in the argument list, or kept in the browser's history.
                report(line, "Only a script can read a secret; it cannot be used here", "secret 只能由脚本读取，不能用在这里")
            } else if !names.contains("option.\(option.key)") {
                report(line, "This option is never used; put `{option.\(option.key)}` where it belongs", "该选项没有用到，请在需要的位置写 {option.\(option.key)}")
            }
        }
        if plugin.question != nil, !names.contains("ask") {
            report(file.lines["ask"], "The answer is never used; put `{ask}` where it belongs", "用户的回答没有用到，请在需要的位置写 {ask}")
        }
        if plugin.outputHandling == .terminal, !used.contains("command prompt") {
            report(file.lines["command"], "`output: terminal` needs `{prompt}` in `command`; a program in Terminal reads the keyboard, not the prompt", "output: terminal 需要在 command 中写 {prompt}：终端里的程序读取的是键盘输入")
        }
        return problems
    }

    package static func isBundleID(_ raw: String) -> Bool {
        raw.count <= 155 && raw.range(of: #"^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$"#, options: .regularExpression) != nil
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

    /// The plugin in an AI's reply, which often has words and a code fence around it.
    public static func source(inReply reply: String) -> String {
        var lines = reply.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        guard let start = lines.firstIndex(where: { headerVersion($0) != nil || PopClipImporter.isHeader($0) }) else { return reply }
        func fence(_ line: String) -> (mark: Substring, info: Substring)? {
            let line = line.trimmingCharacters(in: .whitespaces)[...]
            guard let first = line.first, first == "`" || first == "~" else { return nil }
            let mark = line.prefix { $0 == first }
            return mark.count >= 3 ? (mark, line.dropFirst(mark.count)) : nil
        }
        let opening = lines[..<start].last { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.flatMap(fence)?.mark
        lines.removeFirst(start)
        guard let opening else { return lines.joined(separator: "\n") }
        var depth = 0
        for (index, line) in lines.enumerated() {
            guard let (mark, info) = fence(line), mark.hasPrefix(opening) else { continue }
            // A block inside the plugin names its language, as in ```json; the one that ends a block names nothing.
            depth += info.isEmpty ? -1 : 1
            if depth < 0 { return lines[..<index].joined(separator: "\n") }
        }
        return lines.joined(separator: "\n")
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

// MARK: - Import of PopClip snippets (`# popclip`)

/// Import only: a snippet is rewritten in our format before review, and never stored or listed as it was.
package enum PopClipImporter {
    package static func isHeader(_ line: String) -> Bool {
        line.lowercased().filter { !$0.isWhitespace } == "#popclip"
    }

    package static func convert(_ source: String) throws -> String {
        let fields = try scanFields(source)
        func first(_ keys: String...) -> String? { keys.lazy.compactMap { fields[$0] }.first { !$0.isEmpty } }
        func ours(_ template: String) -> String {
            ["***", "{{text}}", "{{input}}"].reduce(template) { $0.replacingOccurrences(of: $1, with: PluginParser.placeholder) }
        }
        guard let name = first("name") else { throw PluginParseError.missingName }

        let actions: [PluginExecutionBody] = [
            first("url").map { .openURL(template: ours($0).replacingOccurrences(of: " ", with: "%20")) },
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
            homepage: first("homepage", "website").flatMap { ["http", "https"].contains(URL(string: $0)?.scheme?.lowercased()) ? $0 : nil },
            category: first("category"),
            minAppVersion: first("minappversion", "min_app_version"),
            iconRaw: first("icon") ?? "",
            supportedKinds: [.text, .image].filter { inputs.contains($0.rawValue) },
            requiresEditable: ["true", "yes", "1"].contains(first("requireseditable")?.lowercased() ?? "") || popAfter == "paste-result",
            outputHandling: first("output").flatMap { PluginOutputHandling(rawValue: $0.lowercased()) }
                ?? popAfter.flatMap { after[$0] } ?? PluginParser.defaultOutput(for: execution),
            permissions: permissions,
            matchRegex: first("regex").flatMap { (try? NSRegularExpression(pattern: $0)) != nil ? $0 : nil },
            execution: execution
        )
    }

    /// Top-level `key: value` and `key: |` fields, keys lowercased.
    private static func scanFields(_ source: String) throws -> [String: String] {
        let lines = source.components(separatedBy: "\n")
        let headerIdx = 0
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
            // Action lists repeat keys legitimately, so the last one wins.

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
        serialize(PluginDefinition(
            id: id ?? "", name: name, summary: summary, author: author, version: version, homepage: homepage, category: category,
            minAppVersion: minAppVersion, iconRaw: iconRaw, supportedKinds: supportedKinds, requiresEditable: requiresEditable,
            outputHandling: outputHandling, permissions: permissions, execution: execution, rawSource: "", matchRegex: matchRegex,
            contentTypes: contentTypes
        ))
    }

    public static func serialize(_ plugin: PluginDefinition) -> String {
        var lines = [PluginParser.header]
        func append(_ key: String, _ value: String?) {
            // One field, one line: a line break in a value could otherwise smuggle in another field.
            let flat = (value ?? "").components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(in: .whitespaces)
            if !flat.isEmpty { lines.append("\(key): \(flat)") }
        }

        append("id", String(PluginParser.sanitizeID(plugin.id).trimmingCharacters(in: CharacterSet(charactersIn: "_-")).prefix(64)))
        append("name", plugin.name)
        append("description", plugin.summary)
        append("author", plugin.author)
        append("version", plugin.version)
        append("category", plugin.category)
        append("homepage", plugin.homepage)
        append("minAppVersion", plugin.minAppVersion)
        if plugin.iconSVG == nil {
            append("icon", plugin.iconRaw.trimmingCharacters(in: .whitespaces).isEmpty ? "kubai:puzzle" : plugin.iconRaw)
        }

        let takesText = plugin.supportedKinds.contains(.text) || plugin.supportedKinds.isEmpty
        var when = takesText ? PluginContentType.allCases.filter(plugin.contentTypes.contains).map(\.rawValue) : []
        if takesText, when.isEmpty { when = ["text"] }
        if plugin.supportedKinds.contains(.image) { when.append("image") }
        append("when", when.joined(separator: ", "))
        append("match", plugin.matchRegex)
        if plugin.requiresEditable { append("editable", "true") }
        append("apps", plugin.apps.joined(separator: ", "))

        append("command", plugin.command)
        append("app", plugin.appBundleID)
        if plugin.providesAI { append("provides", "ai") }
        append("ask", plugin.question?.source)
        for option in plugin.options { append("option.\(option.key)", option.source) }
        if plugin.isScriptPlugin {
            append("permissions", plugin.declaredPermissions.joined(separator: ", "))
            append("timeout", plugin.timeout.map(String.init))
        }
        if plugin.execution.isScriptSubprocess || plugin.outputHandling != PluginParser.defaultOutput(for: plugin.execution) {
            if plugin.allowedOutputs.contains(plugin.outputHandling) { append("output", plugin.outputHandling.rawValue) }
        }

        if let icon = plugin.iconSVG { lines += ["", "--- icon", icon] }
        lines += ["", "--- \(plugin.execution.actionName)", plugin.execution.body.trimmingCharacters(in: .newlines)]
        return lines.joined(separator: "\n")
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

    public static func renderURLTemplate(_ template: String, text: String, values: [String: String] = [:]) -> URL? {
        if blockedURLScheme(in: template) != nil { return nil }
        let queryValueAllowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        let replaced = PluginTemplate.render(template, values.merging(["text": text]) { $1 }) { name, value in
            // An option can name the server, such as `localhost:8080`.
            if name.hasPrefix("option."), value.range(of: #"^[A-Za-z0-9.-]+(:[0-9]{1,5})?$"#, options: .regularExpression) != nil { return value }
            return value.addingPercentEncoding(withAllowedCharacters: queryValueAllowed) ?? value
        }
        guard let url = URL(string: replaced),
              let scheme = url.scheme?.lowercased(),
              !blockedSchemes.contains(scheme) else {
            return nil
        }
        return url
    }
}
