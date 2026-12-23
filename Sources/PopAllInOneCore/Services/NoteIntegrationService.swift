import Foundation
import AppKit

// MARK: - Note Tool Configuration Models

public enum NoteTargetKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case appleNotes = "apple_notes"
    case obsidian = "obsidian"
    case notion = "notion"
    case logseq = "logseq"
    case bear = "bear"
    case localMarkdown = "local_markdown"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .appleNotes: return L("Apple Notes", "Apple 备忘录")
        case .obsidian: return "Obsidian"
        case .notion: return "Notion"
        case .logseq: return "Logseq"
        case .bear: return L("Bear", "Bear 熊掌记")
        case .localMarkdown: return L("Local Markdown", "本地 Markdown")
        }
    }

    public var symbolName: String {
        switch self {
        case .appleNotes: return "note.text"
        case .obsidian: return "diamond"
        case .notion: return "doc.text.fill"
        case .logseq: return "list.bullet.indent"
        case .bear: return "pawprint"
        case .localMarkdown: return "doc.append"
        }
    }

    public var associatedBundleIDs: Set<String> {
        switch self {
        case .appleNotes: return ["com.apple.Notes"]
        case .obsidian: return ["md.obsidian"]
        case .notion: return ["notion.id"]
        case .logseq: return ["com.logseq.logseq"]
        case .bear: return ["net.shinyfrog.bear"]
        case .localMarkdown: return []
        }
    }
}

public enum AppleNotesCaptureMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case appendDailyDigest = "append_daily_digest"
    case createNewNote = "create_new_note"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .appendDailyDigest: return L("Append to Today's Digest (Recommended)", "追加到今日摘录备忘录（推荐）")
        case .createNewNote: return L("Create a New Note Every Time", "每次新建独立备忘录")
        }
    }
}

public enum ObsidianWriteMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case localVaultFile = "local_vault_file"
    case uriScheme = "uri_scheme"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .localVaultFile: return L("Write Directly to Local Vault (Background)", "本地 Vault 文件直写（后台零打断）")
        case .uriScheme: return L("Open Client via obsidian:// URI", "obsidian:// 协议唤起客户端")
        }
    }
}

public enum NotionTargetMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case pageAppend = "page_append"
    case databaseCreate = "database_create"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .pageAppend: return L("Append Blocks to Page", "追加块到指定页面 (Page)")
        case .databaseCreate: return L("Create Entry in Database", "新建条目到数据库 (Database)")
        }
    }
}

public struct NoteTargetConfig: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var kind: NoteTargetKind
    public var isEnabled: Bool

    // Apple Notes options
    public var appleNotesFolderName: String
    public var appleNotesMode: AppleNotesCaptureMode

    // Obsidian / Logseq / Local Markdown options
    public var obsidianWriteMode: ObsidianWriteMode
    public var obsidianVaultName: String
    public var localDirectoryPath: String
    public var relativeNotePathTemplate: String

    // Notion options (Integration Token stored strictly in KeychainStore under `id`!)
    public var notionTargetMode: NotionTargetMode
    /// Accepts either a 32-hex Notion Page/Database ID or a full https://www.notion.so/... link.
    public var notionTargetIDOrURL: String

    // Bear / Tagging options
    public var defaultTag: String

    public init(
        id: String,
        name: String,
        kind: NoteTargetKind,
        isEnabled: Bool = true,
        appleNotesFolderName: String = "",
        appleNotesMode: AppleNotesCaptureMode = .appendDailyDigest,
        obsidianWriteMode: ObsidianWriteMode = .localVaultFile,
        obsidianVaultName: String = "",
        localDirectoryPath: String = "",
        relativeNotePathTemplate: String = "Daily/{{date}}.md",
        notionTargetMode: NotionTargetMode = .pageAppend,
        notionTargetIDOrURL: String = "",
        defaultTag: String = "popallinone"
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.isEnabled = isEnabled
        self.appleNotesFolderName = appleNotesFolderName
        self.appleNotesMode = appleNotesMode
        self.obsidianWriteMode = obsidianWriteMode
        self.obsidianVaultName = obsidianVaultName
        self.localDirectoryPath = localDirectoryPath
        self.relativeNotePathTemplate = relativeNotePathTemplate
        self.notionTargetMode = notionTargetMode
        self.notionTargetIDOrURL = notionTargetIDOrURL
        self.defaultTag = defaultTag
    }

    /// Canonical credential destination fingerprint for Keychain isolation on backup import.
    public var credentialDestinationFingerprint: String {
        switch kind {
        case .notion:
            let cleanID = NoteIntegrationService.extractNotionUUID(from: notionTargetIDOrURL) ?? notionTargetIDOrURL.trimmingCharacters(in: .whitespacesAndNewlines)
            return "https://api.notion.com/v1/\(notionTargetMode.rawValue)/\(cleanID.lowercased())"
        default:
            return ""
        }
    }

    public var isAppInstalled: Bool {
        switch kind {
        case .appleNotes, .localMarkdown:
            return true
        case .obsidian:
            return NSWorkspace.shared.urlForApplication(withBundleIdentifier: "md.obsidian") != nil
        case .notion:
            return NSWorkspace.shared.urlForApplication(withBundleIdentifier: "notion.id") != nil
        case .logseq:
            return NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.logseq.logseq") != nil
        case .bear:
            return NSWorkspace.shared.urlForApplication(withBundleIdentifier: "net.shinyfrog.bear") != nil
        }
    }

    private var hasExistingLocalDirectory: Bool {
        let trimmed = localDirectoryPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let expanded = (trimmed as NSString).expandingTildeInPath
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: expanded, isDirectory: &isDir) && isDir.boolValue
    }

    /// Localized display name for built-in default note targets while preserving custom user-renamed labels.
    public var displayName: String {
        switch id {
        case "note.apple_notes" where name == "Apple 备忘录" || name == "Apple Notes":
            return L("Apple Notes", "Apple 备忘录")
        case "note.bear" where name == "Bear 熊掌记" || name == "Bear":
            return L("Bear", "Bear 熊掌记")
        case "note.local_md" where name == "本地 Markdown" || name == "Local Markdown":
            return L("Local Markdown", "本地 Markdown")
        default:
            return name
        }
    }

    /// Honest readiness state for Settings pills, overview cards, and inline editors.
    public var readiness: (label: String, isReady: Bool) {
        let trimmedDir = localDirectoryPath.trimmingCharacters(in: .whitespacesAndNewlines)
        switch kind {
        case .appleNotes:
            return (L("Ready", "原生免配"), true)
        case .obsidian:
            if obsidianWriteMode == .localVaultFile {
                if !trimmedDir.isEmpty {
                    return hasExistingLocalDirectory ? (L("Vault Direct", "Vault 直写"), true) : (L("Folder Missing", "目录不存在"), false)
                }
                return isAppInstalled ? (L("URI (No Folder)", "URI 协议（未选目录）"), true) : (L("Choose Vault Folder", "待选 Vault 目录"), false)
            }
            return isAppInstalled ? (L("URI Scheme", "URI 协议"), true) : (L("Obsidian Not Installed", "未安装 Obsidian"), false)
        case .notion:
            let hasKey = KeychainStore.hasAPIKey(for: id)
            let hasUUID = NoteIntegrationService.extractNotionUUID(from: notionTargetIDOrURL) != nil
            if hasKey && hasUUID { return (L("API Ready", "API 就绪"), true) }
            if hasKey { return (L("Page Link Needed", "待填页面链接"), false) }
            if hasUUID { return (L("Token Needed", "待保存密钥"), false) }
            return (L("Token & Link Needed", "待填密钥与链接"), false)
        case .logseq:
            if !trimmedDir.isEmpty {
                return hasExistingLocalDirectory ? (L("Graph Direct", "Graph 直写"), true) : (L("Folder Missing", "目录不存在"), false)
            }
            return isAppInstalled ? (L("URI Scheme", "URI 协议"), true) : (L("Choose Folder or Install", "待选目录或安装"), false)
        case .bear:
            return isAppInstalled ? (L("URL Scheme", "URL 协议"), true) : (L("Bear Not Installed", "未安装 Bear"), false)
        case .localMarkdown:
            if trimmedDir.isEmpty { return (L("Choose Folder", "待选目录"), false) }
            return hasExistingLocalDirectory ? (L("Direct Write", "本地直写"), true) : (L("Folder Missing", "目录不存在"), false)
        }
    }

    public var statusLabel: String { readiness.label }
    public var isReadyToUse: Bool { readiness.isReady }
    public var needsSetup: Bool { !readiness.isReady }

    public static var defaultTargets: [NoteTargetConfig] {
        [
            NoteTargetConfig(
                id: "note.apple_notes",
                name: L("Apple Notes", "Apple 备忘录"),
                kind: .appleNotes,
                isEnabled: true,
                appleNotesFolderName: "",
                appleNotesMode: .appendDailyDigest
            ),
            NoteTargetConfig(
                id: "note.obsidian",
                name: "Obsidian",
                kind: .obsidian,
                isEnabled: true,
                obsidianWriteMode: .localVaultFile,
                obsidianVaultName: "",
                localDirectoryPath: "",
                relativeNotePathTemplate: "Daily/{{date}}.md",
                defaultTag: "clip"
            ),
            NoteTargetConfig(
                id: "note.notion",
                name: "Notion",
                kind: .notion,
                isEnabled: false, // needs a token and a page first; enabled out of the box it is a menu entry that only errors
                notionTargetMode: .pageAppend,
                notionTargetIDOrURL: ""
            ),
            NoteTargetConfig(
                id: "note.logseq",
                name: "Logseq",
                kind: .logseq,
                isEnabled: false,
                localDirectoryPath: "",
                relativeNotePathTemplate: "journals/{{date_underscore}}.md",
                defaultTag: "clip"
            ),
            NoteTargetConfig(
                id: "note.bear",
                name: L("Bear", "Bear 熊掌记"),
                kind: .bear,
                isEnabled: false,
                defaultTag: "popallinone"
            ),
            NoteTargetConfig(
                id: "note.local_md",
                name: L("Local Markdown", "本地 Markdown"),
                kind: .localMarkdown,
                isEnabled: false,
                localDirectoryPath: "",
                relativeNotePathTemplate: "PopAllInOne/{{date}}.md"
            )
        ]
    }
}

// MARK: - Errors & Outcomes

public enum NoteIntegrationError: LocalizedError, Equatable {
    case emptyPayload
    case missingLocalDirectory(String)
    case unsafeRelativePath(String)
    case missingNotionCredentials
    case invalidNotionTargetID
    case externalAppNotInstalled(String)
    case executionFailed(String)

    public var errorDescription: String? {
        switch self {
        case .emptyPayload:
            return L("No text or image available to save to notes.", "当前没有可写入笔记的文本或图片")
        case .missingLocalDirectory(let tool):
            return L(
                "Choose a local vault folder for \(tool) in Settings › AI & Services › Notes.",
                "请先在「设置 › AI 与服务 › 笔记同步」为 \(tool) 选择本地知识库目录"
            )
        case .unsafeRelativePath(let reason):
            return L(
                "Unsafe relative note path (\(reason)). Only .md or .txt files inside the vault folder are allowed.",
                "笔记相对路径不安全（\(reason)），仅允许知识库目录内的 .md / .txt 路径"
            )
        case .missingNotionCredentials:
            return L(
                "Notion Integration Token is not configured. Save your token and page link in Settings › AI & Services › Notes.",
                "尚未配置 Notion Integration Token，请在「设置 › AI 与服务 › 笔记同步」中填写密钥与页面链接"
            )
        case .invalidNotionTargetID:
            return L(
                "Invalid Notion page or database link. Paste a Notion link containing a 32-character ID.",
                "无效的 Notion 页面或数据库链接（请粘贴包含 32 位 ID 的 Notion 链接）"
            )
        case .externalAppNotInstalled(let app):
            return L("\(app) is not installed on this Mac.", "未检测到已安装的 \(app) 客户端")
        case .executionFailed(let detail):
            return detail
        }
    }
}

// MARK: - Note Integration Execution Engine

public enum NoteIntegrationService {

    /// Saves a `CapturePayload` (text, brush OCR, or circled screenshot) into the specified note target.
    /// Returns a concise user-facing confirmation message on success.
    public static func save(
        payload: CapturePayload,
        to target: NoteTargetConfig,
        includeSourceMetadata: Bool = true,
        source: SelectionSourceReference? = nil
    ) async throws -> String {
        let text = payload.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let imageURL = (payload.primaryKind == .image) ? payload.imageURL : nil
        guard !text.isEmpty || imageURL != nil else {
            throw NoteIntegrationError.emptyPayload
        }

        let now = Date()
        let plainMeta = buildSourceMetadataLine(payload: payload, date: now, includeMetadata: includeSourceMetadata)
        // The page the excerpt came from rides on the source line: a Markdown link, an HTML link, or a Notion link.
        let webSource = includeSourceMetadata && source?.url != nil ? source : nil
        let metaLine = plainMeta.map { markdownSourceLine($0, source: webSource) }
        let titleLine = buildNoteEntryTitle(text: text, payload: payload, date: now)

        switch target.kind {
        case .appleNotes:
            return try await saveToAppleNotes(
                text: text,
                imageURL: imageURL,
                titleLine: titleLine,
                metaLine: plainMeta,
                source: webSource,
                date: now,
                target: target
            )

        case .obsidian:
            return try saveToObsidian(
                text: text,
                imageURL: imageURL,
                titleLine: titleLine,
                metaLine: metaLine,
                date: now,
                target: target
            )

        case .notion:
            return try await saveToNotion(
                text: text,
                imageURL: imageURL,
                titleLine: titleLine,
                metaLine: plainMeta,
                source: webSource,
                target: target
            )

        case .logseq:
            return try saveToLogseq(
                text: text,
                imageURL: imageURL,
                metaLine: metaLine,
                date: now,
                target: target
            )

        case .bear:
            return try saveToBear(
                text: text,
                imageURL: imageURL,
                titleLine: titleLine,
                metaLine: metaLine,
                target: target
            )

        case .localMarkdown:
            return try saveToLocalVaultMarkdown(
                text: text,
                imageURL: imageURL,
                metaLine: metaLine,
                date: now,
                baseDirPath: target.localDirectoryPath,
                relativeTemplate: target.relativeNotePathTemplate,
                toolDisplayName: target.displayName,
                asOutlinerBullet: false,
                tag: target.defaultTag
            )
        }
    }

    // MARK: - 1. Apple Notes (Parameterized JXA via Temp JSON — Zero Script Injection & Inline Image Support)

    struct AppleNotesJXAPayload: Codable {
        let mode: String
        let folderName: String
        let digestTitle: String
        let entryTitle: String
        let htmlEntry: String
    }

    private static func saveToAppleNotes(
        text: String,
        imageURL: URL?,
        titleLine: String,
        metaLine: String?,
        source: SelectionSourceReference?,
        date: Date,
        target: NoteTargetConfig
    ) async throws -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd"
        let digestTitle = L("PopAllInOne Clips · \(df.string(from: date))", "PopAllInOne 摘录 · \(df.string(from: date))")

        let htmlEntry = buildAppleNotesHTMLFragment(
            text: text,
            imageURL: imageURL,
            metaLine: metaLine,
            includeHeading: target.appleNotesMode == .createNewNote ? titleLine : nil,
            source: source
        )

        let jxaPayload = AppleNotesJXAPayload(
            mode: target.appleNotesMode.rawValue,
            folderName: target.appleNotesFolderName.trimmingCharacters(in: .whitespacesAndNewlines),
            digestTitle: digestTitle,
            entryTitle: titleLine,
            htmlEntry: htmlEntry
        )

        try await runAppleNotesJXA(jxaPayload)
        return target.appleNotesMode == .appendDailyDigest
            ? L("Appended to Apple Notes \"\(digestTitle)\"", "已追加到 Apple 备忘录「\(digestTitle)」")
            : L("Created new note in Apple Notes", "已新建 Apple 备忘录")
    }

    /// Runs the Notes JXA writer with the payload passed through a temp JSON file (never interpolated into script source).
    static func runAppleNotesJXA(_ jxaPayload: AppleNotesJXAPayload) async throws {
        let tempFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("PopNotes_\(UUID().uuidString).json")
        let payloadData = try JSONEncoder().encode(jxaPayload)
        try payloadData.write(to: tempFile, options: .atomic)
        defer { try? FileManager.default.removeItem(at: tempFile) }

        let jxaScript = """
        ObjC.import('Foundation');
        function run(argv) {
            const path = argv[0];
            const nsData = $.NSData.dataWithContentsOfFile(path);
            if (!nsData || nsData.isNil()) { throw new Error('Failed to read temporary clip payload'); }
            const rawStr = ObjC.unwrap($.NSString.alloc.initWithDataEncoding(nsData, $.NSUTF8StringEncoding));
            const req = JSON.parse(rawStr);

            const Notes = Application('Notes');
            let folder = Notes.defaultAccount().defaultFolder();
            if (req.folderName && req.folderName.length > 0) {
                const matched = Notes.folders.whose({ name: req.folderName })();
                if (matched.length > 0) {
                    folder = matched[0];
                } else {
                    folder = Notes.Folder({ name: req.folderName });
                    Notes.defaultAccount().folders.push(folder);
                }
            }

            if (req.mode === 'append_daily_digest') {
                const existing = folder.notes.whose({ name: req.digestTitle })();
                if (existing.length > 0) {
                    const note = existing[0];
                    note.body = note.body() + '<hr/>' + req.htmlEntry;
                    return 'appended';
                } else {
                    const fullBody = '<h1>' + req.digestTitle + '</h1>' + req.htmlEntry;
                    const note = Notes.Note({ body: fullBody });
                    folder.notes.push(note);
                    return 'created_digest';
                }
            } else {
                const note = Notes.Note({ body: req.htmlEntry });
                folder.notes.push(note);
                return 'created_new';
            }
        }
        """

        try await Task.detached(priority: .userInitiated) {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            proc.arguments = ["-l", "JavaScript", "-e", jxaScript, tempFile.path]

            let outPipe = Pipe()
            let errPipe = Pipe()
            proc.standardOutput = outPipe
            proc.standardError = errPipe

            try proc.run()
            proc.waitUntilExit()

            if proc.terminationStatus != 0 {
                let errStr = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if errStr.contains("-1743") || errStr.lowercased().contains("not authorized") {
                    throw NoteIntegrationError.executionFailed(
                        L(
                            "Automation permission is required to control Notes (System Settings › Privacy & Security › Automation).",
                            "需要授予控制「备忘录」的自动化权限（系统设置 › 隐私与安全性 › 自动化）"
                        )
                    )
                }
                let fallbackStatus = L("exit code \(proc.terminationStatus)", "退出码 \(proc.terminationStatus)")
                throw NoteIntegrationError.executionFailed(
                    L(
                        "Failed to write to Apple Notes: \(errStr.isEmpty ? fallbackStatus : errStr)",
                        "写入 Apple 备忘录失败：\(errStr.isEmpty ? fallbackStatus : errStr)"
                    )
                )
            }
        }.value
    }

    public static func buildAppleNotesHTMLFragment(
        text: String,
        imageURL: URL?,
        metaLine: String?,
        includeHeading: String?,
        source: SelectionSourceReference? = nil
    ) -> String {
        var parts: [String] = []
        if let heading = includeHeading, !heading.isEmpty {
            parts.append("<h1>\(escapeHTML(heading))</h1>")
        }
        if let imageURL, let dataURI = makeCompactImageDataURI(from: imageURL) {
            parts.append("<div><img src=\"\(dataURI)\" style=\"max-width: 100%; border-radius: 6px;\" /></div>")
        }
        if !text.isEmpty {
            let linesHTML = text
                .components(separatedBy: .newlines)
                .map { escapeHTML($0) }
                .joined(separator: "<br/>")
            parts.append("<blockquote style=\"margin: 6px 0; padding-left: 10px; border-left: 3px solid #4F8BFF;\">\(linesHTML)</blockquote>")
        }
        if let metaLine, !metaLine.isEmpty {
            var line = escapeHTML(metaLine)
            if let url = source?.url {
                let label = escapeHTML(source?.title ?? url.host ?? url.absoluteString)
                line = "<a href=\"\(escapeHTML(url.absoluteString))\">\(label)</a> · " + line
            }
            parts.append("<p style=\"color: #888888; font-size: 12px;\">\(line)</p>")
        }
        return parts.joined(separator: "\n")
    }

    private static func makeCompactImageDataURI(from url: URL) -> String? {
        guard let img = CaptureImageCodec.readNSImage(at: url),
              let tiff = img.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else {
            return nil
        }
        if let jpeg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.86]) {
            return "data:image/jpeg;base64,\(jpeg.base64EncodedString())"
        }
        if let png = rep.representation(using: .png, properties: [:]) {
            return "data:image/png;base64,\(png.base64EncodedString())"
        }
        return nil
    }

    public static func escapeHTML(_ raw: String) -> String {
        raw.replacingOccurrences(of: "&", with: "&amp;")
           .replacingOccurrences(of: "<", with: "&lt;")
           .replacingOccurrences(of: ">", with: "&gt;")
           .replacingOccurrences(of: "\"", with: "&quot;")
           .replacingOccurrences(of: "'", with: "&#39;")
    }

    // MARK: - 2. Obsidian (Silent Local Vault Direct Write + URI Fallback)

    private static func saveToObsidian(
        text: String,
        imageURL: URL?,
        titleLine: String,
        metaLine: String?,
        date: Date,
        target: NoteTargetConfig
    ) throws -> String {
        let trimmedVaultDir = target.localDirectoryPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if target.obsidianWriteMode == .localVaultFile && !trimmedVaultDir.isEmpty {
            return try saveToLocalVaultMarkdown(
                text: text,
                imageURL: imageURL,
                metaLine: metaLine,
                date: date,
                baseDirPath: trimmedVaultDir,
                relativeTemplate: target.relativeNotePathTemplate,
                toolDisplayName: "Obsidian",
                asOutlinerBullet: false,
                useWikilinkEmbed: true,
                tag: target.defaultTag
            )
        }

        // URI scheme fallback (works with zero directory selection when Obsidian.app is installed!)
        let mdEntry = formatMarkdownEntry(
            text: text,
            embeddedImageSyntax: nil,
            metaLine: metaLine,
            asOutlinerBullet: false,
            tag: target.defaultTag
        )
        var comps = URLComponents()
        comps.scheme = "obsidian"
        comps.host = "new"
        var items: [URLQueryItem] = [
            URLQueryItem(name: "name", value: renderRelativeTemplate(target.relativeNotePathTemplate, date: date, stripExtension: true)),
            URLQueryItem(name: "content", value: "\n" + mdEntry),
            URLQueryItem(name: "append", value: "true")
        ]
        let vault = target.obsidianVaultName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !vault.isEmpty {
            items.insert(URLQueryItem(name: "vault", value: vault), at: 0)
        }
        comps.queryItems = items
        guard let url = comps.url else {
            throw NoteIntegrationError.executionFailed(L("Failed to build Obsidian URI", "无法构建 Obsidian URI"))
        }
        guard NSWorkspace.shared.urlForApplication(toOpen: url) != nil else {
            if trimmedVaultDir.isEmpty {
                throw NoteIntegrationError.missingLocalDirectory(L("Obsidian (or install the Obsidian app first)", "Obsidian（或先安装 Obsidian 客户端）"))
            }
            throw NoteIntegrationError.externalAppNotInstalled("Obsidian")
        }
        if let imageURL, let img = CaptureImageCodec.readNSImage(at: imageURL) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.writeObjects([img])
        }
        NSWorkspace.shared.open(url)
        return imageURL != nil
            ? L("Opened Obsidian (screenshot copied, press ⌘V to paste)", "已唤起 Obsidian（截图已复制，可按 ⌘V 粘贴）")
            : L("Saved to Obsidian via URI", "已通过 URI 存入 Obsidian")
    }

    // MARK: - 3. Notion REST API (version 2025-09-03: databases hold data sources)

    public static func extractNotionUUID(from raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // Match dashed UUID: 8-4-4-4-12 hex
        let dashedPattern = #"[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}"#
        if let range = trimmed.range(of: dashedPattern, options: .regularExpression) {
            return String(trimmed[range]).lowercased()
        }

        // Extract last 32 contiguous hex characters (from Notion URLs like `.../My-Page-1234567890abcdef1234567890abcdef?pvs=4`)
        let pathOnly = trimmed.split(separator: "?").first.map(String.init) ?? trimmed
        let rawPattern = #"[0-9a-fA-F]{32}"#
        var lastMatch: String?
        var searchRange = pathOnly.startIndex..<pathOnly.endIndex
        while let r = pathOnly.range(of: rawPattern, options: .regularExpression, range: searchRange) {
            lastMatch = String(pathOnly[r]).lowercased()
            searchRange = r.upperBound..<pathOnly.endIndex
        }
        guard let hex = lastMatch, hex.count == 32 else { return nil }
        let s = Array(hex)
        return "\(String(s[0..<8]))-\(String(s[8..<12]))-\(String(s[12..<16]))-\(String(s[16..<20]))-\(String(s[20..<32]))"
    }

    public static func testNotionConnection(target: NoteTargetConfig) async throws -> String {
        guard let token = KeychainStore.readAPIKey(for: target.id), !token.isEmpty else {
            throw NoteIntegrationError.missingNotionCredentials
        }
        guard let targetUUID = extractNotionUUID(from: target.notionTargetIDOrURL) else {
            throw NoteIntegrationError.invalidNotionTargetID
        }

        do {
            if target.notionTargetMode == .databaseCreate {
                _ = try await notionDataSource(for: targetUUID, token: token)
            } else {
                _ = try await notionRequest("GET", "pages/\(targetUUID)", token: token)
            }
        } catch let error as NotionAPIError {
            throw NoteIntegrationError.executionFailed(
                L(
                    "Notion verification failed: \(error.message) (make sure this Integration is connected in the page's top-right Connections menu).",
                    "Notion 验证失败：\(error.message)（请确认已在页面右上角 Connections 授权该 Integration）"
                )
            )
        }
        return target.notionTargetMode == .databaseCreate
            ? L("Connected to Notion (database ready)", "Notion 连接成功（数据库已就绪）")
            : L("Connected to Notion (page ready)", "Notion 连接成功（页面已就绪）")
    }

    private static func saveToNotion(
        text: String,
        imageURL: URL?,
        titleLine: String,
        metaLine: String?,
        source: SelectionSourceReference?,
        target: NoteTargetConfig
    ) async throws -> String {
        guard let token = KeychainStore.readAPIKey(for: target.id), !token.isEmpty else {
            throw NoteIntegrationError.missingNotionCredentials
        }
        guard let targetUUID = extractNotionUUID(from: target.notionTargetIDOrURL) else {
            throw NoteIntegrationError.invalidNotionTargetID
        }

        return try await sendToNotion(
            text: text, png: try AIImageAttachment.read(imageURL), titleLine: titleLine, metaLine: metaLine, source: source,
            mode: target.notionTargetMode, targetID: targetUUID, token: token
        )
    }

    static func sendToNotion(
        text: String, png: Data?, titleLine: String, metaLine: String?, source: SelectionSourceReference?,
        mode: NotionTargetMode, targetID: String, token: String
    ) async throws -> String {
        guard !text.isEmpty || png != nil else { throw NoteIntegrationError.emptyPayload }
        var blocks = try buildNotionBlocks(contentText: text, metaLine: metaLine, source: source)
        do {
            // The target first: a wrong link should not leave an uploaded picture behind.
            let dataSource = mode == .databaseCreate ? try await notionDataSource(for: targetID, token: token) : nil
            if let png {
                blocks.insert(["object": "block", "type": "image", "image": [
                    "type": "file_upload", "file_upload": ["id": try await uploadToNotion(png: png, token: token)]
                ] as [String: Any]], at: 0)
            }
            guard let dataSource else {
                _ = try await notionRequest("PATCH", "blocks/\(targetID)/children", token: token, json: ["children": blocks])
                return L("Appended to Notion page", "已同步追加到 Notion 页面")
            }
            _ = try await notionRequest("POST", "pages", token: token, json: [
                "parent": ["type": "data_source_id", "data_source_id": dataSource.id],
                "properties": [dataSource.titleProperty: ["title": [["type": "text", "text": ["content": String(titleLine.prefix(120))]]]]],
                "children": blocks
            ])
            return L("Created clip in Notion database", "已在 Notion 数据库新建摘录")
        } catch let error as NotionAPIError {
            throw NoteIntegrationError.executionFailed(L("Failed to save to Notion: \(error.message)", "保存到 Notion 失败：\(error.message)"))
        }
    }

    private struct NotionAPIError: Error { let message: String }

    @discardableResult
    private static func notionRequest(
        _ method: String, _ path: String, token: String, json: [String: Any]? = nil, form: (body: Data, boundary: String)? = nil
    ) async throws -> [String: Any] {
        guard let url = URL(string: "https://api.notion.com/v1/\(path)") else { throw NoteIntegrationError.invalidNotionTargetID }
        var req = URLRequest(url: url, timeoutInterval: form == nil ? 15 : 60)
        req.httpMethod = method
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("2025-09-03", forHTTPHeaderField: "Notion-Version")
        if let json {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: json)
        } else if let form {
            req.setValue("multipart/form-data; boundary=\(form.boundary)", forHTTPHeaderField: "Content-Type")
            req.httpBody = form.body
        }
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            throw NotionAPIError(message: extractNotionAPIErrorMessage(from: data) ?? "HTTP \(code)")
        }
        return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }

    /// Where a new entry goes, and what its title property is called. A database can hold several data sources: a database
    /// link means its first one, and a data source ID names one exactly.
    private static func notionDataSource(for id: String, token: String) async throws -> (id: String, titleProperty: String) {
        var sourceID = id
        var databaseError: NotionAPIError?
        do {
            let database = try await notionRequest("GET", "databases/\(id)", token: token)
            sourceID = (database["data_sources"] as? [[String: Any]])?.first?["id"] as? String ?? id
        } catch let error as NotionAPIError {
            databaseError = error
        }
        do {
            let properties = try await notionRequest("GET", "data_sources/\(sourceID)", token: token)["properties"] as? [String: Any]
            let title = properties?.first { ($0.value as? [String: Any])?["type"] as? String == "title" }?.key
            return (sourceID, title ?? "Name")
        } catch let error as NotionAPIError {
            throw databaseError ?? error
        }
    }

    private static func uploadToNotion(png: Data, token: String) async throws -> String {
        let image = AIImageAttachment.forUpload(png, maxEdge: nil)
        let name = image.mimeType == "image/png" ? "screenshot.png" : "screenshot.jpg"
        let created = try await notionRequest("POST", "file_uploads", token: token, json: ["filename": name, "content_type": image.mimeType])
        guard let id = created["id"] as? String else { throw NotionAPIError(message: L("Unexpected response", "返回内容异常")) }
        let boundary = "PopAllInOne-\(UUID().uuidString)"
        var body = Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(name)\"\r\nContent-Type: \(image.mimeType)\r\n\r\n".utf8)
        body.append(image.data)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        _ = try await notionRequest("POST", "file_uploads/\(id)/send", token: token, form: (body, boundary))
        return id
    }

    private static func buildNotionBlocks(contentText: String, metaLine: String?, source: SelectionSourceReference? = nil) throws -> [[String: Any]] {
        var blocks: [[String: Any]] = []
        // Notion caps a rich_text item at 2000 UTF-16 units and a request at 100 child blocks (2 kept for meta + divider).
        var chunk = ""
        var chunkUnits = 0
        var chunks: [String] = []
        for ch in contentText {
            let units = ch.utf16.count
            if chunkUnits + units > 1900 {
                chunks.append(chunk)
                chunk = ""
                chunkUnits = 0
            }
            chunk.append(ch)
            chunkUnits += units
        }
        if !chunk.isEmpty { chunks.append(chunk) }
        guard chunks.count <= 98 else {
            throw NoteIntegrationError.executionFailed(
                L(
                    "Content exceeds Notion's single-write block limit and was not saved. Clip in smaller sections.",
                    "内容过长（超过 Notion 单次写入上限），未保存，请分段摘录"
                )
            )
        }
        for chunk in chunks {
            blocks.append([
                "object": "block",
                "type": "quote",
                "quote": [
                    "rich_text": [
                        ["type": "text", "text": ["content": chunk]]
                    ]
                ]
            ])
        }
        if let metaLine, !metaLine.isEmpty {
            var richText: [[String: Any]] = []
            if let url = source?.url {
                richText.append([
                    "type": "text",
                    "text": ["content": String((source?.title ?? url.host ?? url.absoluteString).prefix(300)), "link": ["url": url.absoluteString]],
                    "annotations": ["italic": true, "color": "gray"]
                ])
                richText.append(["type": "text", "text": ["content": " · "], "annotations": ["italic": true, "color": "gray"]])
            }
            richText.append([
                "type": "text",
                "text": ["content": metaLine],
                "annotations": ["italic": true, "color": "gray"]
            ])
            blocks.append([
                "object": "block",
                "type": "paragraph",
                "paragraph": ["rich_text": richText]
            ])
        }
        blocks.append(["object": "block", "type": "divider", "divider": [:] as [String: Any]])
        return blocks
    }

    private static func extractNotionAPIErrorMessage(from data: Data) -> String? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let msg = obj["message"] as? String, !msg.isEmpty else {
            return nil
        }
        return msg
    }

    // MARK: - 4. Logseq & Bear

    private static func saveToLogseq(
        text: String,
        imageURL: URL?,
        metaLine: String?,
        date: Date,
        target: NoteTargetConfig
    ) throws -> String {
        let dir = target.localDirectoryPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if !dir.isEmpty {
            return try saveToLocalVaultMarkdown(
                text: text,
                imageURL: imageURL,
                metaLine: metaLine,
                date: date,
                baseDirPath: dir,
                relativeTemplate: target.relativeNotePathTemplate.isEmpty ? "journals/{{date_underscore}}.md" : target.relativeNotePathTemplate,
                toolDisplayName: "Logseq",
                asOutlinerBullet: true,
                useWikilinkEmbed: false,
                tag: target.defaultTag
            )
        }
        var comps = URLComponents()
        comps.scheme = "logseq"
        comps.host = "x-callback-url"
        comps.path = "/quickCapture"
        let body = metaLine != nil ? "\(text)\n\(metaLine!)" : text
        comps.queryItems = [
            URLQueryItem(name: "page", value: "TODAY"),
            URLQueryItem(name: "append", value: "true"),
            URLQueryItem(name: "content", value: body)
        ]
        guard let url = comps.url, NSWorkspace.shared.urlForApplication(toOpen: url) != nil else {
            throw NoteIntegrationError.missingLocalDirectory("Logseq")
        }
        NSWorkspace.shared.open(url)
        return L("Saved to Logseq today's journal", "已存入 Logseq 今日日志")
    }

    private static func saveToBear(
        text: String,
        imageURL: URL?,
        titleLine: String,
        metaLine: String?,
        target: NoteTargetConfig
    ) throws -> String {
        var comps = URLComponents()
        comps.scheme = "bear"
        comps.host = "x-callback-url"
        comps.path = "/create"
        let mdBody = formatMarkdownEntry(text: text, embeddedImageSyntax: nil, metaLine: metaLine, asOutlinerBullet: false, tag: "")
        var items = [
            URLQueryItem(name: "title", value: titleLine),
            URLQueryItem(name: "text", value: mdBody),
            URLQueryItem(name: "open_note", value: "no")
        ]
        let cleanTag = target.defaultTag.trimmingCharacters(in: CharacterSet(charactersIn: "# ").union(.whitespacesAndNewlines))
        if !cleanTag.isEmpty {
            items.append(URLQueryItem(name: "tags", value: cleanTag))
        }
        comps.queryItems = items
        guard let url = comps.url, NSWorkspace.shared.urlForApplication(toOpen: url) != nil else {
            throw NoteIntegrationError.externalAppNotInstalled(L("Bear", "Bear 熊掌记"))
        }
        if let imageURL, let img = CaptureImageCodec.readNSImage(at: imageURL) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.writeObjects([img])
        }
        NSWorkspace.shared.open(url)
        return L("Saved to Bear", "已静默存入 Bear 熊掌记")
    }

    // MARK: - 5. Path-Traversal-Hardened Local Vault / Markdown Appender

    /// Renders and validates a relative path template for live preview in Settings (no disk access).
    public static func previewRelativePath(template: String, date: Date = Date()) -> Result<String, NoteIntegrationError> {
        let rendered = renderRelativeTemplate(template, date: date, stripExtension: false)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rendered.isEmpty, !rendered.hasPrefix("/"), !rendered.hasPrefix("~") else {
            return .failure(.unsafeRelativePath(L("absolute paths are not allowed", "禁止使用绝对路径")))
        }
        let comps = rendered.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        for comp in comps {
            if comp.isEmpty || comp == "." || comp == ".." || comp.hasPrefix(".") || comp.contains("\\") {
                return .failure(.unsafeRelativePath(L("'..' and hidden folders or files are not allowed", "禁止包含 .. 或隐藏目录/文件")))
            }
        }
        let ext = (rendered as NSString).pathExtension.lowercased()
        guard ext == "md" || ext == "markdown" || ext == "txt" else {
            return .failure(.unsafeRelativePath(L("file extension must be .md or .txt", "文件后缀需为 .md 或 .txt")))
        }
        return .success(rendered)
    }

    public static func resolveSafeNoteFileURL(
        baseDirectoryPath: String,
        relativeTemplate: String,
        date: Date = Date()
    ) throws -> URL {
        let trimmedBase = baseDirectoryPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedBase.isEmpty else {
            throw NoteIntegrationError.missingLocalDirectory(L("Local Vault", "本地知识库"))
        }
        let expandedBase = (trimmedBase as NSString).expandingTildeInPath
        let baseURL = URL(fileURLWithPath: expandedBase, isDirectory: true).standardizedFileURL

        let renderedRel = renderRelativeTemplate(relativeTemplate, date: date, stripExtension: false)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !renderedRel.isEmpty, !renderedRel.hasPrefix("/"), !renderedRel.hasPrefix("~") else {
            throw NoteIntegrationError.unsafeRelativePath(L("absolute paths are not allowed", "禁止使用绝对路径"))
        }

        let rawComponents = renderedRel.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard !rawComponents.isEmpty else {
            throw NoteIntegrationError.unsafeRelativePath(L("path cannot be empty", "路径不能为空"))
        }
        for comp in rawComponents {
            if comp.isEmpty || comp == "." || comp == ".." || comp.hasPrefix(".") || comp.contains("\\") {
                throw NoteIntegrationError.unsafeRelativePath(L("'..' and hidden folders or files are not allowed", "禁止包含 .. 或隐藏目录/隐藏文件"))
            }
        }

        let finalURL = baseURL.appendingPathComponent(renderedRel, isDirectory: false).standardizedFileURL
        let ext = finalURL.pathExtension.lowercased()
        guard ext == "md" || ext == "markdown" || ext == "txt" else {
            throw NoteIntegrationError.unsafeRelativePath(L("file extension must be .md or .txt", "目标文件后缀必须为 .md 或 .txt"))
        }

        let basePrefix = baseURL.path.hasSuffix("/") ? baseURL.path : (baseURL.path + "/")
        guard finalURL.path.hasPrefix(basePrefix) else {
            throw NoteIntegrationError.unsafeRelativePath(L("path escapes vault root folder", "路径越出知识库根目录"))
        }
        return finalURL
    }

    public static func saveToLocalVaultMarkdown(
        text: String,
        imageURL: URL?,
        metaLine: String?,
        date: Date = Date(),
        baseDirPath: String,
        relativeTemplate: String,
        toolDisplayName: String,
        asOutlinerBullet: Bool,
        useWikilinkEmbed: Bool = false,
        tag: String = ""
    ) throws -> String {
        let trimmedBase = baseDirPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedBase.isEmpty else {
            throw NoteIntegrationError.missingLocalDirectory(toolDisplayName)
        }
        let noteFileURL = try resolveSafeNoteFileURL(
            baseDirectoryPath: trimmedBase,
            relativeTemplate: relativeTemplate,
            date: date
        )
        let baseURL = URL(fileURLWithPath: (trimmedBase as NSString).expandingTildeInPath, isDirectory: true).standardizedFileURL
        try FileManager.default.createDirectory(at: noteFileURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        var embeddedImageSyntax: String?
        if let srcImg = imageURL, FileManager.default.fileExists(atPath: srcImg.path) {
            let attachFolderName = asOutlinerBullet ? "assets" : "Attachments"
            let attachDir = baseURL.appendingPathComponent(attachFolderName, isDirectory: true)
            try FileManager.default.createDirectory(at: attachDir, withIntermediateDirectories: true)
            let tf = DateFormatter()
            tf.locale = Locale(identifier: "en_US_POSIX")
            tf.dateFormat = "yyyyMMdd_HHmmss"
            let fileName = "PopAllInOne_\(tf.string(from: date))_\(UUID().uuidString.prefix(4)).png"
            let destImg = attachDir.appendingPathComponent(fileName)
            if let pngBytes = try? CaptureImageCodec.readPNGData(at: srcImg) {
                try? pngBytes.write(to: destImg, options: .atomic)
            } else {
                try? FileManager.default.copyItem(at: srcImg, to: destImg)
            }
            if useWikilinkEmbed {
                embeddedImageSyntax = "![[\(fileName)]]"
            } else {
                embeddedImageSyntax = "![PopAllInOne](\(attachFolderName)/\(fileName))"
            }
        }

        let formattedBlock = formatMarkdownEntry(
            text: text,
            embeddedImageSyntax: embeddedImageSyntax,
            metaLine: metaLine,
            asOutlinerBullet: asOutlinerBullet,
            tag: tag
        )

        try appendMarkdownBlock(formattedBlock, to: noteFileURL, asOutlinerBullet: asOutlinerBullet)
        return L("Saved to \(toolDisplayName) (\(noteFileURL.lastPathComponent))", "已静默存入 \(toolDisplayName)（\(noteFileURL.lastPathComponent)）")
    }

    /// Appends one block to a note file, creating it (with a title heading unless outliner) when missing.
    static func appendMarkdownBlock(_ formattedBlock: String, to noteFileURL: URL, asOutlinerBullet: Bool) throws {
        if FileManager.default.fileExists(atPath: noteFileURL.path) {
            // Append in place: never rewrite the whole note, so an unreadable or non-UTF-8 file can't be wiped.
            let handle = try FileHandle(forUpdating: noteFileURL)
            defer { try? handle.close() }
            let end = try handle.seekToEnd()
            var tail = Data()
            if end > 0 {
                try handle.seek(toOffset: end >= 2 ? end - 2 : 0)
                tail = try handle.readToEnd() ?? Data()
                try handle.seekToEnd()
            }
            let separator = end == 0 || tail == Data("\n\n".utf8) ? "" : (tail.last == 0x0A ? "\n" : "\n\n")
            try handle.write(contentsOf: Data((separator + formattedBlock + "\n").utf8))
        } else {
            let headerTitle = noteFileURL.deletingPathExtension().lastPathComponent
            let initial = asOutlinerBullet
                ? "\(formattedBlock)\n"
                : "# \(headerTitle)\n\n\(formattedBlock)\n"
            try initial.write(to: noteFileURL, atomically: true, encoding: .utf8)
        }
    }

    // MARK: - Formatting Helpers

    static func renderRelativeTemplate(_ template: String, date: Date, stripExtension: Bool) -> String {
        let dfDate = DateFormatter()
        dfDate.locale = Locale(identifier: "en_US_POSIX")
        dfDate.dateFormat = "yyyy-MM-dd"

        let dfUnder = DateFormatter()
        dfUnder.locale = Locale(identifier: "en_US_POSIX")
        dfUnder.dateFormat = "yyyy_MM_dd"

        let dfYear = DateFormatter()
        dfYear.locale = Locale(identifier: "en_US_POSIX")
        dfYear.dateFormat = "yyyy"

        let dfMonth = DateFormatter()
        dfMonth.locale = Locale(identifier: "en_US_POSIX")
        dfMonth.dateFormat = "yyyy-MM"

        let raw = template.trimmingCharacters(in: .whitespacesAndNewlines)
        let effective = raw.isEmpty ? "Daily/{{date}}.md" : raw
        var out = effective
            .replacingOccurrences(of: "{{date}}", with: dfDate.string(from: date))
            .replacingOccurrences(of: "{{date_underscore}}", with: dfUnder.string(from: date))
            .replacingOccurrences(of: "{{year}}", with: dfYear.string(from: date))
            .replacingOccurrences(of: "{{month}}", with: dfMonth.string(from: date))

        if stripExtension {
            if out.lowercased().hasSuffix(".md") {
                out = String(out.dropLast(3))
            } else if out.lowercased().hasSuffix(".markdown") {
                out = String(out.dropLast(9))
            }
        }
        return out
    }

    public static func formatMarkdownEntry(
        text: String,
        embeddedImageSyntax: String?,
        metaLine: String?,
        asOutlinerBullet: Bool,
        tag: String
    ) -> String {
        let cleanTag = tag.trimmingCharacters(in: CharacterSet(charactersIn: "# ").union(.whitespacesAndNewlines))
        let tagSuffix = cleanTag.isEmpty ? "" : " #\(cleanTag)"

        if asOutlinerBullet {
            var lines: [String] = []
            if !text.isEmpty {
                let textLines = text.components(separatedBy: .newlines)
                lines.append("- \(textLines[0])\(tagSuffix)")
                for extra in textLines.dropFirst() {
                    lines.append("  \(extra)")
                }
            } else if let img = embeddedImageSyntax {
                lines.append("- \(img)\(tagSuffix)")
            }
            if !text.isEmpty, let img = embeddedImageSyntax {
                lines.append("  \(img)")
            }
            if let metaLine, !metaLine.isEmpty {
                lines.append("  *\(metaLine)*")
            }
            return lines.joined(separator: "\n")
        }

        var parts: [String] = []
        if let img = embeddedImageSyntax {
            parts.append(img)
        }
        if !text.isEmpty {
            let quoted = text
                .components(separatedBy: .newlines)
                .map { "> \($0)" }
                .joined(separator: "\n")
            parts.append(quoted)
        }
        if let metaLine, !metaLine.isEmpty {
            parts.append("> — *\(metaLine)*\(tagSuffix)")
        } else if !tagSuffix.isEmpty {
            parts.append(tagSuffix.trimmingCharacters(in: .whitespaces))
        }
        return parts.joined(separator: "\n")
    }

    /// `[页面标题](url) · 来自 Safari · 时间` for Markdown note tools; the plain line when there is no web source.
    static func markdownSourceLine(_ plain: String, source: SelectionSourceReference?) -> String {
        guard let url = source?.url else { return plain }
        let label = (source?.title ?? url.host ?? url.absoluteString)
            .replacingOccurrences(of: "[", with: "(")
            .replacingOccurrences(of: "]", with: ")")
            .replacingOccurrences(of: "\n", with: " ")
        let target = url.absoluteString.replacingOccurrences(of: " ", with: "%20")
            .replacingOccurrences(of: "(", with: "%28").replacingOccurrences(of: ")", with: "%29")
        return "[\(label)](\(target)) · \(plain)"
    }

    private static func buildSourceMetadataLine(payload: CapturePayload, date: Date, includeMetadata: Bool) -> String? {
        guard includeMetadata else { return nil }
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd HH:mm"
        let timeStr = df.string(from: date)
        if let app = payload.sourceAppName, !app.isEmpty {
            return L("From \(app) · \(timeStr)", "来自 \(app) · \(timeStr)")
        }
        return L("PopAllInOne Clip · \(timeStr)", "PopAllInOne 摘录 · \(timeStr)")
    }

    private static func buildNoteEntryTitle(text: String, payload: CapturePayload, date: Date) -> String {
        let firstLine = text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty }) ?? ""
        if !firstLine.isEmpty {
            return firstLine.count > 42 ? String(firstLine.prefix(42)) + "…" : firstLine
        }
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd HH:mm"
        return L("PopAllInOne Screenshot · \(df.string(from: date))", "PopAllInOne 截图摘录 · \(df.string(from: date))")
    }
}
