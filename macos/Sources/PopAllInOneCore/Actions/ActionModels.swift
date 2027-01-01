import Foundation
import AppKit
import KubaiIcons

public enum ActionIcon: Equatable, Codable {
    case sfSymbol(String)
    case kubai(String)
    case textBadge(String)
    /// Icon of an installed app, by bundle ID.
    case app(String)
    /// A drawing that passed `PluginIcon.validate`. Never made from a one-line `icon:` value.
    case svg(String)

    public static func parse(_ raw: String) -> ActionIcon {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("kubai:") {
            let name = String(trimmed.dropFirst("kubai:".count)).trimmingCharacters(in: .whitespaces)
            return .kubai(name.isEmpty ? "sparkles" : name)
        }
        if trimmed.hasPrefix("symbol:") {
            let sym = String(trimmed.dropFirst("symbol:".count)).trimmingCharacters(in: .whitespaces)
            return .sfSymbol(sym.isEmpty ? "sparkles" : sym)
        }
        if trimmed.lowercased().hasPrefix("app:") {
            return .app(String(trimmed.dropFirst("app:".count)).trimmingCharacters(in: .whitespaces))
        }
        if KubaiLineName(rawValue: trimmed) != nil {
            return .kubai(trimmed)
        }
        if NSImage(systemSymbolName: trimmed, accessibilityDescription: nil) != nil {
            return .sfSymbol(trimmed)
        }
        let short = String(trimmed.prefix(3))
        return .textBadge(short.isEmpty ? "★" : short)
    }

    public var registryKey: String? {
        switch self {
        case .sfSymbol(let s): return s
        case .kubai(let k): return k
        case .textBadge, .app, .svg: return nil
        }
    }
}

public enum ActionCategory: String, Codable {
    case builtin
    case aiMenu
    case searchMenu
    case noteMenu
    case textTransformMenu
    case aiPrompt
    case declarativePlugin
    case scriptPlugin
    case folder
    /// A folder of the disk and the apps that can open it.
    case folderMenu
}

/// One capsule slot that opens a menu of its member actions, so 30+ actions stay two clicks away
/// without widening the bar (PopClip 2026.7 Action Submenus). Members are hidden from the top level.
public struct ActionFolder: Codable, Equatable, Identifiable {
    public var id: String
    public var title: String
    public var symbol: String
    public var actionIDs: [String]

    public init(id: String = "folder.\(UUID().uuidString.prefix(8))", title: String, symbol: String = "folder", actionIDs: [String] = []) {
        self.id = id
        self.title = title
        self.symbol = symbol
        self.actionIDs = actionIDs
    }
}

/// Local O(1) source-application classification used by the 3-Principle Smart Action Bar (zero network / zero AI latency).
public enum SourceAppCategory: String, Codable, CaseIterable, Sendable {
    case browserOrReader = "browser_reader"
    case ideOrCodeEditor = "ide_editor"
    case terminal = "terminal"
    case chatOrMail = "chat_mail"
    case notesOrWriting = "notes_writing"
    case designOrMedia = "design_media"
    case general = "general"

    public static func classify(bundleID: String?) -> SourceAppCategory {
        guard let raw = bundleID?.lowercased(), !raw.isEmpty else { return .general }

        let terminalPrefixes = [
            "com.apple.terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty",
            "dev.warp.", "net.kovidgoyal.kitty", "io.alacritty", "co.zeit.hyper", "com.termius"
        ]
        if ["dev.herdr.app", "fun.tw93.kaku", "io.appmakes.otty"].contains(raw)
            || terminalPrefixes.contains(where: { raw.hasPrefix($0) }) { return .terminal }

        let idePrefixes = [
            "com.apple.dt.xcode", "com.microsoft.vscode", "com.todesktop.230313",
            "ai.cursor.", "com.exafunction.windsurf", "com.trae.", "dev.zed.",
            "com.jetbrains.", "com.sublimetext.", "com.panic.nova", "abnerworks.typora"
        ]
        if idePrefixes.contains(where: { raw.hasPrefix($0) }) { return .ideOrCodeEditor }

        let notePrefixes = [
            "com.apple.notes", "md.obsidian", "notion.id", "com.logseq.",
            "net.shinyfrog.bear", "com.lukilabs.lukiapp", "io.anytype.", "pro.affine.",
            "org.b3log.siyuan", "com.microsoft.word", "com.apple.iwork.pages", "ia.writer"
        ]
        if notePrefixes.contains(where: { raw.hasPrefix($0) }) { return .notesOrWriting }

        let browserReaderPrefixes = [
            "com.apple.safari", "com.google.chrome", "company.thebrowser.browser",
            "com.microsoft.edgemac", "org.mozilla.", "com.brave.browser", "com.vivaldi.",
            "com.operasoftware.", "app.zen-browser.", "com.kagi.", "com.apple.preview",
            "com.reederapp.", "com.ranchero.netnewswire", "com.apple.ibooksx",
            "net.sourceforge.skim-app", "com.PDFExpert"
        ]
        if browserReaderPrefixes.contains(where: { raw.hasPrefix($0.lowercased()) }) { return .browserOrReader }

        let chatMailPrefixes = [
            "com.tencent.xinwechat", "com.tencent.qq", "com.tinyspeck.slackmacgap",
            "ru.keepcoder.telegram", "com.apple.mobilesms", "com.apple.mail",
            "com.larksuite.", "com.bytedance.feishu", "com.alibaba.dingtalkmac",
            "com.hnc.discord", "com.microsoft.outlook", "com.readdle.smartemail"
        ]
        if chatMailPrefixes.contains(where: { raw.hasPrefix($0) }) { return .chatOrMail }

        let designPrefixes = [
            "com.figma.", "com.bohemiancoding.sketch3", "com.adobe.", "com.canva."
        ]
        if designPrefixes.contains(where: { raw.hasPrefix($0) }) { return .designOrMedia }

        return .general
    }
}

public struct ActionDescriptor: Identifiable, Equatable {
    /// The single rule for what sits on the capsule (and gets 1–9) versus `•••`. The view and the keyboard
    /// handler must both use it, or a number key would run a different action than the one shown.
    public static func primarySplit(_ actions: [ActionDescriptor], maxPrimaryCount: Int) -> (primary: [ActionDescriptor], overflow: [ActionDescriptor]) {
        let fold = actions.firstIndex(where: \.startsOverflow) ?? actions.count
        guard actions.count > maxPrimaryCount || fold < actions.count else { return (actions, []) }
        let shown = max(1, min(fold, maxPrimaryCount - 1))
        return (Array(actions.prefix(shown)), Array(actions.dropFirst(shown)))
    }

    public let id: String
    public var title: String
    public var icon: ActionIcon
    public var category: ActionCategory
    public var supportedKinds: Set<PayloadKind>
    public var requiresEditable: Bool
    public var isContextualSpecial: Bool
    public var hasSubmenu: Bool
    /// Optional hex color (e.g. "#5393FF") rendered as a real live color swatch inside the capsule button.
    public var swatchColorHex: String?
    /// Member actions of a `.folder` descriptor, already filtered for the current payload, or the ways to open a folder of the disk.
    public var children: [ActionDescriptor] = []
    /// Built-in actions are drawn by ID, unless the user picked an icon.
    var drawnIcon: ActionIcon {
        guard case .sfSymbol = icon, id.hasPrefix("builtin.") || id.hasPrefix("special.") else { return icon }
        return .sfSymbol(id)
    }
    /// This action and everything after it stay in `•••`, even when the bar has room (the smart slot is empty).
    public var startsOverflow = false

    /// Seldom needed: on the bar only when the content calls for one or the user pins it, never to fill an empty smart slot.
    static let neverFillsSmartSlot: Set<String> = [
        "builtin.text_transform", "builtin.share", "builtin.copy_quote", "builtin.copy_plain", "builtin.lookup"
    ]

    public init(
        id: String,
        title: String,
        icon: ActionIcon,
        category: ActionCategory,
        supportedKinds: Set<PayloadKind>,
        requiresEditable: Bool = false,
        isContextualSpecial: Bool = false,
        hasSubmenu: Bool = false,
        swatchColorHex: String? = nil
    ) {
        self.id = id
        self.title = title
        self.icon = icon
        self.category = category
        self.supportedKinds = supportedKinds
        self.requiresEditable = requiresEditable
        self.isContextualSpecial = isContextualSpecial
        self.hasSubmenu = hasSubmenu
        self.swatchColorHex = swatchColorHex
    }

    /// Default built-in action catalog ordered so universal high-frequency buttons (`Copy`, `Translate`, `Search`, `Ask AI`)
    /// hold stable positions across read-only and editable contexts.
    public static var standardBuiltinActions: [ActionDescriptor] {
        [
            ActionDescriptor(
                id: "builtin.copy",
                title: L("Copy", "复制"),
                icon: .sfSymbol("doc.on.doc"),
                category: .builtin,
                supportedKinds: [.text]
            ),
            ActionDescriptor(
                id: "builtin.translate",
                title: L("Translate", "翻译"),
                icon: .sfSymbol("character.bubble"),
                category: .builtin,
                supportedKinds: [.text]
            ),
            ActionDescriptor(
                id: "builtin.ask_ai",
                title: L("AI Actions", "AI 动作"),
                icon: .sfSymbol("sparkles"),
                category: .aiMenu,
                supportedKinds: [.text, .image],
                hasSubmenu: true
            ),
            ActionDescriptor(
                id: "builtin.search",
                title: L("Search", "搜索"),
                icon: .sfSymbol("magnifyingglass"),
                category: .searchMenu,
                supportedKinds: [.text],
                hasSubmenu: true
            ),
            ActionDescriptor(
                id: "builtin.save_to_note",
                title: L("Save", "收藏"),
                icon: .sfSymbol("bookmark"),
                category: .noteMenu,
                supportedKinds: [.text, .image],
                hasSubmenu: true
            ),
            ActionDescriptor(
                id: "builtin.cut",
                title: L("Cut", "剪切"),
                icon: .sfSymbol("scissors"),
                category: .builtin,
                supportedKinds: [.text],
                requiresEditable: true
            ),
            ActionDescriptor(
                id: "builtin.paste",
                title: L("Paste", "粘贴"),
                icon: .sfSymbol("doc.on.clipboard"),
                category: .builtin,
                supportedKinds: [.text],
                requiresEditable: true
            ),
            ActionDescriptor(
                id: "builtin.copy_image",
                title: L("Copy Image", "复制图片"),
                icon: .sfSymbol("photo.on.rectangle"),
                category: .builtin,
                supportedKinds: [.image]
            ),
            ActionDescriptor(
                id: "builtin.extract_ocr",
                title: L("Extract Text", "提取文字"),
                icon: .sfSymbol("text.viewfinder"),
                category: .builtin,
                supportedKinds: [.image]
            ),
            ActionDescriptor(
                id: "builtin.translate_image",
                title: L("Translate Image", "翻译图片"),
                icon: .sfSymbol("character.bubble"),
                category: .builtin,
                supportedKinds: [.image]
            ),
            ActionDescriptor(
                id: "builtin.text_transform",
                title: L("Transform Text", "文本转换"),
                icon: .sfSymbol("textformat"),
                category: .textTransformMenu,
                supportedKinds: [.text],
                hasSubmenu: true
            ),
            ActionDescriptor(
                id: "builtin.pin_image",
                title: L("Pin to Screen", "贴在屏幕上"),
                icon: .sfSymbol("pin"),
                category: .builtin,
                supportedKinds: [.image]
            ),
            ActionDescriptor(
                id: "builtin.save_image",
                title: L("Save Image", "保存图片"),
                icon: .sfSymbol("square.and.arrow.down"),
                category: .builtin,
                supportedKinds: [.image]
            ),
            ActionDescriptor(
                id: "builtin.share",
                title: L("Share", "分享"),
                icon: .sfSymbol("square.and.arrow.up"),
                category: .builtin,
                supportedKinds: [.text, .image]
            ),
            ActionDescriptor(
                id: "builtin.copy_quote",
                title: L("Copy as Quote", "复制为引用"),
                icon: .sfSymbol("quote.opening"),
                category: .builtin,
                supportedKinds: [.text]
            ),
            ActionDescriptor(
                id: "builtin.copy_plain",
                title: L("Copy Plain Text", "复制纯文本"),
                icon: .sfSymbol("doc.plaintext"),
                category: .builtin,
                supportedKinds: [.text]
            ),
            ActionDescriptor(
                id: "builtin.lookup",
                title: L("Look Up", "查询"),
                icon: .sfSymbol("character.book.closed"),
                category: .builtin,
                supportedKinds: [.text]
            ),
            ActionDescriptor(
                id: "builtin.speak",
                title: L("Speak", "朗读"),
                icon: .sfSymbol("speaker.wave.2"),
                category: .builtin,
                supportedKinds: [.text]
            )
        ]
    }
}

// MARK: - Instant Action Filter (keyboard-summoned capsule, Settings search)

public enum ActionSearch {
    /// Searchable keys for a title: itself, its pinyin ("fanyi") and pinyin initials ("fy").
    public static func keys(for title: String) -> [String] {
        // ICU transliteration costs ~0.2–0.5 ms per title and runs for every title on every keystroke.
        keyCacheLock.withLock { keyCache[title] } ?? {
            let computed = computeKeys(for: title)
            keyCacheLock.withLock { keyCache[title] = computed }
            return computed
        }()
    }

    private static let keyCacheLock = NSLock()
    nonisolated(unsafe) private static var keyCache: [String: [String]] = [:] // titles are a small, fixed-ish set

    private static func computeKeys(for title: String) -> [String] {
        let latin = title.applyingTransform(.mandarinToLatin, reverse: false)?
            .applyingTransform(.stripDiacritics, reverse: false)?
            .lowercased() ?? title.lowercased()
        let words = latin.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        return [title.lowercased(), words.joined(), String(words.compactMap(\.first))]
    }

    public static func matches(_ title: String, query: String) -> Bool {
        let q = query.lowercased().filter { !$0.isWhitespace }
        return q.isEmpty || keys(for: title).contains { $0.contains(q) }
    }

    /// Flattens folders into their members and the ways to open one of the disk, then keeps the actions whose title matches.
    public static func filter(_ actions: [ActionDescriptor], query: String) -> [ActionDescriptor] {
        actions.flatMap { $0.category == .folder || $0.category == .folderMenu ? $0.children : [$0] }
            .filter { matches($0.title, query: query) }
    }
}

extension ActionDescriptor {
    /// Opens the question field. In the keyboard list it carries what was typed there, so it reads as the way on when no action matches.
    public static func askQuestion(_ typed: String = "") -> ActionDescriptor {
        ActionDescriptor(
            id: "special.ask_question",
            title: typed.isEmpty ? L("Ask a Question…", "提问…") : L("Ask AI: \(typed)", "问 AI：\(typed)"),
            icon: .sfSymbol("questionmark.bubble"),
            category: .builtin,
            supportedKinds: [.text, .image]
        )
    }

    public static var manageAIPrompts: ActionDescriptor {
        ActionDescriptor(
            id: "special.manage_ai_prompts",
            title: L("Customize AI Actions…", "管理 AI 动作…"),
            icon: .sfSymbol("slider.horizontal.3"),
            category: .builtin,
            supportedKinds: [.text, .image]
        )
    }
}

/// What the AI button's hover menu lists: local picks for this selection, the shipped operations, then the user's own prompts.
/// Built on device from the smart analysis, so opening the menu never waits on a model.
public struct AIOperationMenu: Equatable {
    /// Rewrites of text the user can edit: they replace the selection where it is, done by `inPlaceEngine`.
    public var inPlace: [ActionDescriptor] = []
    public var inPlaceEngine: String?
    public var recommended: [ActionDescriptor] = []
    public var common: [ActionDescriptor] = []
    public var custom: [ActionDescriptor] = []
    /// What the AI button itself does and says.
    public var suggested: ActionDescriptor?

    public init() {}

    public var isEmpty: Bool { inPlace.isEmpty && recommended.isEmpty && common.isEmpty && custom.isEmpty }

    /// The prompt an operation id runs: the user's own first, then a shipped one with its edited template if any.
    public static func prompt(id: String, userPrompts: [CustomPromptAction], overrides: [String: String] = [:]) -> CustomPromptAction? {
        if let own = userPrompts.first(where: { $0.id == id }) { return own.renewed }
        guard var shipped = CustomPromptAction.builtinAIOperations.first(where: { $0.id == id }) else { return nil }
        if let edited = overrides[id], !edited.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            shipped.promptTemplate = edited
        }
        return shipped
    }

    /// Shipped operations grouped by when the Action Bar offers them, for the settings list.
    public static var situationGroups: [(title: String, items: [(id: String, when: String?)])] {
        [
            (L("On the AI Button", "AI 按钮上的动作"), [
                ("ai.explain", L("Text", "文字")),
                ("prompt.explain_image", L("Screenshots or images", "截图或图片"))
            ]),
            (L("Suggested by Context", "按内容推荐"), [
                ("prompt.polish", L("Editable text fields", "输入框内的文字")),
                ("ai.proofread", L("Editable text fields", "输入框内的文字")),
                ("ai.summarize", L("Long passages (200+ chars)", "200 字以上长文")),
                ("ai.reply", L("Chat or email messages", "聊天或邮件消息")),
                ("ai.image_to_markdown", L("Screenshots or images", "截图或图片"))
            ]),
            (L("Manual in Menu", "菜单中手动选用"), [
                ("ai.shorten", nil),
                ("ai.expand", nil),
                ("ai.formal", nil)
            ])
        ]
    }

    /// Operations whose whole answer is a new version of the text, best first.
    static let rewriteIDs = ["ai.proofread", "prompt.polish", "ai.shorten", "ai.expand", "ai.formal"]

    public static func build(
        kind: PayloadKind,
        text: String?,
        isEditable: Bool,
        appCategory: SourceAppCategory,
        analysis: SmartContentAnalysis,
        userPrompts: [CustomPromptAction],
        inPlaceEngine: String? = nil
    ) -> AIOperationMenu {
        let builtinIDs = Set(CustomPromptAction.builtinAIOperations.map(\.id))
        let common = CustomPromptAction.builtinAIOperations
            .map { prompt(id: $0.id, userPrompts: userPrompts) ?? $0 }
            .filter { $0.supportedKinds.contains(kind) }
            .map(descriptor)
        let custom = userPrompts
            .filter { !builtinIDs.contains($0.id) && $0.supportedKinds.contains(kind) }
            .map(descriptor)

        var menu = AIOperationMenu()
        if kind == .text, isEditable, let inPlaceEngine, !analysis.isCodeOrError {
            menu.inPlace = rewriteIDs.compactMap { id in common.first { $0.id == id } }
            menu.inPlaceEngine = inPlaceEngine
        }
        var seen = Set(menu.inPlace.map(\.id))
        menu.recommended = recommendedIDs(kind: kind, text: text, isEditable: isEditable, appCategory: appCategory, analysis: analysis)
            .compactMap { id in seen.insert(id).inserted ? common.first { $0.id == id } : nil }
            .prefix(3)
            .map { $0 }
        let picked = seen
        menu.common = common.filter { !picked.contains($0.id) }
        menu.custom = custom
        menu.suggested = common.first { $0.id == suggestedID(kind: kind) }
        return menu
    }

    /// What the AI button does, and says. Always the same for text: a button that changes its mind with the length of the text is hard to learn.
    static func suggestedID(kind: PayloadKind) -> String { kind == .image ? "prompt.explain_image" : "ai.explain" }

    /// Ordered best first; ids missing from the pool (disabled kinds) are skipped by the caller.
    static func recommendedIDs(kind: PayloadKind, text: String?, isEditable: Bool, appCategory: SourceAppCategory, analysis: SmartContentAnalysis) -> [String] {
        guard kind == .text else { return ["prompt.explain_image", "ai.image_to_markdown"] }
        if analysis.isCodeOrError { return ["ai.explain"] }

        if analysis.singleLookupWord != nil { return ["ai.explain"] }
        var ids: [String] = []
        let length = text?.trimmingCharacters(in: .whitespacesAndNewlines).count ?? 0
        if isEditable && length >= 10 { ids += ["prompt.polish", "ai.proofread"] }
        if !isEditable && appCategory == .chatOrMail { ids.append("ai.reply") }
        ids.append(length >= 200 ? "ai.summarize" : "ai.explain")
        return ids
    }

    private static func descriptor(_ prompt: CustomPromptAction) -> ActionDescriptor {
        ActionDescriptor(id: prompt.id, title: prompt.displayTitle, icon: .sfSymbol(prompt.symbolName), category: .aiPrompt, supportedKinds: Set(prompt.supportedKinds))
    }
}
