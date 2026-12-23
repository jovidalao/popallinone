import Foundation
import AppKit
import ApplicationServices
import Carbon
@_exported import PopAllInOneAgentWire

// MARK: - Appearance & Display Enums

public enum AppearancePreset: String, Codable, CaseIterable, Identifiable {
    case system = "system"
    case light = "light"
    case dark = "dark"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .system: return L("System", "跟随系统")
        case .light: return L("Light", "浅色")
        case .dark: return L("Dark", "深色")
        }
    }

    /// Retired glass presets ("liquid_glass", "frosted_glass") fall back to 系统色.
    public init(from decoder: Decoder) throws {
        self = AppearancePreset(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .system
    }
}

public enum ImageCardAnchor: String, Codable, CaseIterable, Identifiable {
    case topCenter = "top_center"
    case bottomLeft = "bottom_left"
    case bottomRight = "bottom_right"
    case followSelection = "follow_selection"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .topCenter: return L("Top Center (Default)", "屏幕顶部居中（默认）")
        case .bottomLeft: return L("Bottom Left", "屏幕左下角")
        case .bottomRight: return L("Bottom Right", "屏幕右下角")
        case .followSelection: return L("Near Selection", "跟随框选位置")
        }
    }
}

public enum SuppressModifier: String, Codable, CaseIterable, Identifiable {
    case none = "none"
    case option = "option"
    case command = "command"
    case control = "control"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .none: return L("Disabled", "不启用")
        case .option: return L("Hold ⌥ Option", "按住 ⌥ Option")
        case .command: return L("Hold ⌘ Command", "按住 ⌘ Command")
        case .control: return L("Hold ⌃ Control", "按住 ⌃ Control")
        }
    }

    public func isPressed(in flags: NSEvent.ModifierFlags) -> Bool {
        switch self {
        case .none: return false
        case .option: return flags.contains(.option)
        case .command: return flags.contains(.command)
        case .control: return flags.contains(.control)
        }
    }
}

public enum BrushInvocationMode: String, Codable, CaseIterable, Identifiable {
    case smart = "smart"
    case forceScreenshot = "force_screenshot"
    case forceOCR = "force_ocr"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .smart: return L("Auto (Highlight Text or Circle Screenshot)", "自动（涂抹取字 / 画圈截图）")
        case .forceScreenshot: return L("Screenshot Only", "仅截图")
        case .forceOCR: return L("Extract Text Only (OCR)", "仅提取文字（OCR）")
        }
    }
}

// MARK: - HotKey Model

public struct HotKeyShortcut: Codable, Equatable, Hashable {
    public var keyCode: UInt32
    public var carbonModifiers: UInt32

    public init(keyCode: UInt32, carbonModifiers: UInt32) {
        self.keyCode = keyCode
        self.carbonModifiers = carbonModifiers
    }

    /// 全局快捷键只允许带 ⌘ / ⌥ / ⌃；仅 ⌘（或 ⇧⌘）会劫持所有应用的常用快捷键，一律拒绝。
    public var validationError: String? {
        let hasCmd = (carbonModifiers & UInt32(cmdKey)) != 0
        let hasOpt = (carbonModifiers & UInt32(optionKey)) != 0
        let hasCtrl = (carbonModifiers & UInt32(controlKey)) != 0
        if !hasCmd && !hasOpt && !hasCtrl {
            return L("Include at least one modifier key (⌘, ⌥, or ⌃)", "需包含 ⌘ / ⌥ / ⌃ 中至少一个修饰键")
        }
        if hasCmd && !hasOpt && !hasCtrl {
            return L("⌘ or ⇧⌘ alone conflicts with standard app shortcuts; add ⌥ or ⌃", "单独 ⌘ / ⇧⌘ 会占用其他 App 的常用快捷键，请搭配 ⌥ 或 ⌃")
        }
        return nil
    }

    public var displayString: String {
        var parts = ""
        if (carbonModifiers & UInt32(controlKey)) != 0 { parts += "⌃" }
        if (carbonModifiers & UInt32(optionKey)) != 0 { parts += "⌥" }
        if (carbonModifiers & UInt32(shiftKey)) != 0 { parts += "⇧" }
        if (carbonModifiers & UInt32(cmdKey)) != 0 { parts += "⌘" }
        parts += Self.keyName(for: keyCode)
        return parts
    }

    public static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var mods: UInt32 = 0
        if flags.contains(.control) { mods |= UInt32(controlKey) }
        if flags.contains(.option) { mods |= UInt32(optionKey) }
        if flags.contains(.shift) { mods |= UInt32(shiftKey) }
        if flags.contains(.command) { mods |= UInt32(cmdKey) }
        return mods
    }

    public static func keyName(for keyCode: UInt32) -> String {
        switch Int(keyCode) {
        case kVK_ANSI_A: return "A"
        case kVK_ANSI_B: return "B"
        case kVK_ANSI_C: return "C"
        case kVK_ANSI_D: return "D"
        case kVK_ANSI_E: return "E"
        case kVK_ANSI_F: return "F"
        case kVK_ANSI_G: return "G"
        case kVK_ANSI_H: return "H"
        case kVK_ANSI_I: return "I"
        case kVK_ANSI_J: return "J"
        case kVK_ANSI_K: return "K"
        case kVK_ANSI_L: return "L"
        case kVK_ANSI_M: return "M"
        case kVK_ANSI_N: return "N"
        case kVK_ANSI_O: return "O"
        case kVK_ANSI_P: return "P"
        case kVK_ANSI_Q: return "Q"
        case kVK_ANSI_R: return "R"
        case kVK_ANSI_S: return "S"
        case kVK_ANSI_T: return "T"
        case kVK_ANSI_U: return "U"
        case kVK_ANSI_V: return "V"
        case kVK_ANSI_W: return "W"
        case kVK_ANSI_X: return "X"
        case kVK_ANSI_Y: return "Y"
        case kVK_ANSI_Z: return "Z"
        case kVK_ANSI_0: return "0"
        case kVK_ANSI_1: return "1"
        case kVK_ANSI_2: return "2"
        case kVK_ANSI_3: return "3"
        case kVK_ANSI_4: return "4"
        case kVK_ANSI_5: return "5"
        case kVK_ANSI_6: return "6"
        case kVK_ANSI_7: return "7"
        case kVK_ANSI_8: return "8"
        case kVK_ANSI_9: return "9"
        case kVK_Space: return "Space"
        case kVK_ANSI_Grave: return "`"
        case kVK_ANSI_Minus: return "-"
        case kVK_ANSI_Equal: return "="
        case kVK_ANSI_LeftBracket: return "["
        case kVK_ANSI_RightBracket: return "]"
        case kVK_ANSI_Backslash: return "\\"
        case kVK_ANSI_Semicolon: return ";"
        case kVK_ANSI_Quote: return "'"
        case kVK_ANSI_Comma: return ","
        case kVK_ANSI_Period: return "."
        case kVK_ANSI_Slash: return "/"
        case kVK_Return: return "↩"
        case kVK_Tab: return "⇥"
        case kVK_Delete: return "⌫"
        case kVK_ForwardDelete: return "⌦"
        case kVK_LeftArrow: return "←"
        case kVK_RightArrow: return "→"
        case kVK_UpArrow: return "↑"
        case kVK_DownArrow: return "↓"
        case kVK_Home: return "↖"
        case kVK_End: return "↘"
        case kVK_PageUp: return "⇞"
        case kVK_PageDown: return "⇟"
        case kVK_F1: return "F1"
        case kVK_F2: return "F2"
        case kVK_F3: return "F3"
        case kVK_F4: return "F4"
        case kVK_F5: return "F5"
        case kVK_F6: return "F6"
        case kVK_F7: return "F7"
        case kVK_F8: return "F8"
        case kVK_F9: return "F9"
        case kVK_F10: return "F10"
        case kVK_F11: return "F11"
        case kVK_F12: return "F12"
        default: return "Key(\(keyCode))"
        }
    }
}

// MARK: - Global Shortcut Registry

/// 全部可绑定的全局快捷键动作。`rawValue` 是持久化键，切勿改名。
public enum AppShortcutAction: String, Codable, CaseIterable, Identifiable {
    case smartBrush = "smart_brush"
    case keyboardSummon = "keyboard_summon"
    case showHistory = "show_history"
    case reopenLastCapture = "reopen_last_capture"
    case forceScreenshot = "force_screenshot"
    case forceOCR = "force_ocr"
    case toggleSelectionPopup = "toggle_selection_popup"
    case openSettings = "open_settings"
    case repeatLastOCR = "repeat_last_ocr"
    case translate = "translate"
    case translateReplace = "translate_replace"
    case askQuestion = "ask_question"
    case proofreadReplace = "proofread_replace"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .smartBrush: return L("Screen Brush", "屏幕画笔")
        case .keyboardSummon: return L("Show Action Bar", "唤起动作栏")
        case .showHistory: return L("Toggle History", "打开历史记录")
        case .reopenLastCapture: return L("Reopen Last Capture", "重新打开上一条结果")
        case .forceScreenshot: return L("Screen Brush: Screenshot Only", "屏幕画笔：仅截图")
        case .forceOCR: return L("Screen Brush: Extract Text Only", "屏幕画笔：仅提取文字")
        case .toggleSelectionPopup: return L("Pause / Resume Auto-Popup", "暂停 / 恢复自动弹出")
        case .openSettings: return L("Open Settings", "打开设置")
        case .repeatLastOCR: return L("Re-extract Last Region", "重新识别上一区域")
        case .translate: return L("Translate", "翻译")
        case .translateReplace: return L("Translate and Replace", "翻译并替换")
        case .askQuestion: return L("Ask AI a Question", "向 AI 提问")
        case .proofreadReplace: return L("Proofread and Replace", "纠错并替换")
        }
    }

    public var subtitle: String {
        switch self {
        case .smartBrush: return L("Press once to activate; highlight text to extract it or circle an area to capture. Press again or Esc to cancel.", "按一下唤醒画笔，涂抹提取文字或画圈截图；再按一次或按 Esc 取消")
        case .keyboardSummon: return L("Show the Action Bar for the current selection; navigate with 1–9 and arrow keys.", "选中文字后唤起动作栏，可用数字键 1–9 与方向键操作")
        case .showHistory: return L("Show or hide the History panel on the active display.", "在当前屏幕打开或关闭历史记录面板")
        case .reopenLastCapture: return L("Bring back the most recently closed OCR result or screenshot card.", "找回刚刚关闭的提取文字窗口或截图卡片")
        case .forceScreenshot: return L("Treat every stroke as a region screenshot.", "跳过笔画判断，落笔直接截取矩形图片")
        case .forceOCR: return L("Treat every stroke as text extraction (OCR).", "跳过笔画判断，落笔直接提取文字")
        case .toggleSelectionPopup: return L("Temporarily pause or resume showing the Action Bar on mouse selection.", "临时暂停鼠标选中文字时自动弹出动作栏，再按一次恢复")
        case .openSettings: return L("Open PopAllInOne Settings from any app.", "从任意 App 直接打开设置窗口")
        case .repeatLastOCR: return L("Re-run OCR on the last highlighted screen region; resets if displays or active app change.", "对上次涂抹的位置重新截屏提取文字；显示器或前台 App 切换后需重新涂抹")
        case .translate: return L("Translate the selected text; with nothing selected, open an empty window to type in.", "翻译选中的文字；没有选中文字时，打开空白翻译窗供你输入")
        case .askQuestion: return L("Type a question about the selected text and send both to your AI app.", "针对选中的文字输入问题，连同文字一起发给 AI")
        case .proofreadReplace: return L("Fix typos, grammar, and punctuation in the text you are writing, without opening a window.", "直接改正输入框里选中文字的错别字、语法和标点，不弹窗口")
        case .translateReplace: return L("Write in your language: the selected text is replaced by its translation, without opening a window.", "先用母语写，再把选中的文字直接换成译文，不弹窗口")
        }
    }

    public var icon: String {
        switch self {
        case .smartBrush: return "hand.draw"
        case .keyboardSummon: return "keyboard"
        case .showHistory: return "clock.arrow.circlepath"
        case .reopenLastCapture: return "arrow.uturn.backward.circle"
        case .forceScreenshot: return "camera.viewfinder"
        case .forceOCR: return "text.viewfinder"
        case .toggleSelectionPopup: return "cursorarrow.click.2"
        case .openSettings: return "gearshape"
        case .repeatLastOCR: return "arrow.clockwise.circle"
        case .translate: return "character.bubble"
        case .translateReplace: return "arrow.left.arrow.right"
        case .askQuestion: return "questionmark.bubble"
        case .proofreadReplace: return "checkmark.seal"
        }
    }

    /// nil = 默认不绑定（用户可在设置中自行指定）。
    public var defaultShortcut: HotKeyShortcut? {
        switch self {
        case .smartBrush: return HotKeyShortcut(keyCode: UInt32(kVK_ANSI_S), carbonModifiers: UInt32(optionKey))
        case .keyboardSummon: return HotKeyShortcut(keyCode: UInt32(kVK_ANSI_P), carbonModifiers: UInt32(optionKey | cmdKey))
        case .showHistory: return HotKeyShortcut(keyCode: UInt32(kVK_ANSI_H), carbonModifiers: UInt32(optionKey))
        default: return nil
        }
    }

    /// 画笔类动作需要按下 / 松开两个事件。
    public var brushMode: BrushInvocationMode? {
        switch self {
        case .smartBrush: return .smart
        case .forceScreenshot: return .forceScreenshot
        case .forceOCR: return .forceOCR
        default: return nil
        }
    }
}

// MARK: - Capture History Retention

public enum HistoryRetention: String, Codable, CaseIterable, Identifiable, Sendable {
    case session = "session"
    case oneHour = "1h"
    case oneDay = "1d"
    case oneWeek = "7d"
    case oneMonth = "30d"
    case forever = "forever"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .session: return L("Current Session Only", "仅本次运行")
        case .oneHour: return L("1 Hour", "1 小时")
        case .oneDay: return L("24 Hours", "24 小时")
        case .oneWeek: return L("7 Days", "7 天")
        case .oneMonth: return L("30 Days", "30 天")
        case .forever: return L("Forever", "永久保留")
        }
    }

    /// nil = 不按时间过期。
    public var maxAge: TimeInterval? {
        switch self {
        case .session, .forever: return nil
        case .oneHour: return 3600
        case .oneDay: return 86_400
        case .oneWeek: return 7 * 86_400
        case .oneMonth: return 30 * 86_400
        }
    }

    /// 除「仅本次运行」外，历史与截图都会写入磁盘并跨重启保留。
    public var persistsAcrossLaunch: Bool { self != .session }
}

// MARK: - App Rule (Per-App Selection & Copy Policy)

public struct AppRule: Codable, Identifiable, Equatable {
    public var bundleIdentifier: String
    public var appName: String
    public var disableSelectionPopup: Bool
    public var disableSimulatedCopy: Bool
    /// No auto popup in this app, but keyboard summon still runs with the app's normal copy rules.
    /// Unlike `disableSelectionPopup` (a mute that also blocks the ⌘C fallback), this is a comfort setting, not a safety one.
    public var shortcutOnly: Bool

    public var id: String { bundleIdentifier }

    public init(
        bundleIdentifier: String,
        appName: String,
        disableSelectionPopup: Bool = false,
        disableSimulatedCopy: Bool = false,
        shortcutOnly: Bool = false
    ) {
        self.bundleIdentifier = bundleIdentifier
        self.appName = appName
        self.disableSelectionPopup = disableSelectionPopup
        self.disableSimulatedCopy = disableSimulatedCopy
        self.shortcutOnly = shortcutOnly
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        bundleIdentifier = try c.decode(String.self, forKey: .bundleIdentifier)
        appName = try c.decode(String.self, forKey: .appName)
        disableSelectionPopup = try c.decodeIfPresent(Bool.self, forKey: .disableSelectionPopup) ?? false
        disableSimulatedCopy = try c.decodeIfPresent(Bool.self, forKey: .disableSimulatedCopy) ?? false
        shortcutOnly = try c.decodeIfPresent(Bool.self, forKey: .shortcutOnly) ?? false
    }

    public var isInert: Bool {
        !disableSelectionPopup && !disableSimulatedCopy && !shortcutOnly
    }

    // MARK: Websites

    /// A website is a rule like an app's, under an ID no app has, so it is saved, synced, backed up and listed with them.
    private static let websitePrefix = "website:"

    public static func website(_ host: String) -> AppRule {
        let host = normalizedHost(host)
        return AppRule(bundleIdentifier: websitePrefix + host, appName: host, shortcutOnly: true)
    }

    public var websiteHost: String? {
        bundleIdentifier.hasPrefix(Self.websitePrefix) ? String(bundleIdentifier.dropFirst(Self.websitePrefix.count)) : nil
    }

    public static func normalizedHost(_ host: String) -> String {
        let host = host.lowercased()
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// `github.com` also covers `gist.github.com`.
    public func covers(host: String) -> Bool {
        guard let rule = websiteHost else { return false }
        let host = Self.normalizedHost(host)
        return host == rule || host.hasSuffix("." + rule)
    }

    /// 内置敏感密码管理器：始终在底层禁用自动弹窗与模拟 ⌘C，不占用用户的「按应用规则」列表。
    public static let builtInPasswordManagerBundleIDs: Set<String> = [
        "com.1password.1password",
        "com.bitwarden.desktop",
        "com.apple.keychainaccess",
        "com.apple.Passwords"
    ]

    /// 内置终端模拟器：始终在底层禁用模拟 ⌘C 兜底，不占用用户的「按应用规则」列表。
    public static let builtInTerminalBundleIDs: Set<String> = [
        "com.apple.Terminal",
        "com.mitchellh.ghostty",
        "com.googlecode.iterm2",
        "dev.warp.Warp-Stable"
    ]

    /// 旧版本曾预置进 `appRules` 的默认规则，仅用于识别并清理旧配置中用户未修改的默认项。
    public static let defaultSensitiveAppRules: [AppRule] = [
        AppRule(bundleIdentifier: "com.1password.1password", appName: "1Password", disableSelectionPopup: true, disableSimulatedCopy: true),
        AppRule(bundleIdentifier: "com.bitwarden.desktop", appName: "Bitwarden", disableSelectionPopup: true, disableSimulatedCopy: true),
        AppRule(bundleIdentifier: "com.apple.keychainaccess", appName: "钥匙串访问", disableSelectionPopup: true, disableSimulatedCopy: true),
        AppRule(bundleIdentifier: "com.apple.Passwords", appName: "密码", disableSelectionPopup: true, disableSimulatedCopy: true),
        AppRule(bundleIdentifier: "com.apple.Terminal", appName: "终端 (Terminal)", disableSelectionPopup: false, disableSimulatedCopy: true),
        AppRule(bundleIdentifier: "com.mitchellh.ghostty", appName: "Ghostty", disableSelectionPopup: false, disableSimulatedCopy: true),
        AppRule(bundleIdentifier: "com.googlecode.iterm2", appName: "iTerm2", disableSelectionPopup: false, disableSimulatedCopy: true),
        AppRule(bundleIdentifier: "dev.warp.Warp-Stable", appName: "Warp", disableSelectionPopup: false, disableSimulatedCopy: true)
    ]
}

// MARK: - Capture & Origin Verification Models

public final class SelectionOriginToken: @unchecked Sendable {
    public let pid: pid_t
    public let bundleIdentifier: String?
    public let appName: String?
    public let axElement: AXUIElement?
    public let selectedRange: CFRange?
    public let originalText: String

    public init(
        pid: pid_t,
        bundleIdentifier: String?,
        appName: String?,
        axElement: AXUIElement?,
        selectedRange: CFRange?,
        originalText: String
    ) {
        self.pid = pid
        self.bundleIdentifier = bundleIdentifier
        self.appName = appName
        self.axElement = axElement
        self.selectedRange = selectedRange
        self.originalText = originalText
    }

    /// `text` with the spaces and line breaks the user had selected around the original.
    func keepingOuterBlanks(_ text: String) -> String {
        let blank = CharacterSet.whitespacesAndNewlines
        guard let start = originalText.rangeOfCharacter(from: blank.inverted)?.lowerBound,
              let end = originalText.rangeOfCharacter(from: blank.inverted, options: .backwards)?.upperBound else { return text }
        return "\(originalText[..<start])\(text.trimmingCharacters(in: blank))\(originalText[end...])"
    }
}

public enum CaptureSource: String, Codable, Sendable {
    case mouseSelection
    case keyboardSelection
    case brushOCR
    case brushLasso
    case historyReplay
}

public struct SmartDetectionPreferences: Codable, Equatable {
    public var isEnabled: Bool = true
    public var detectURLs: Bool = true
    public var detectEmails: Bool = true
    public var detectPhones: Bool = true
    public var detectLocalPaths: Bool = true
    public var detectColors: Bool = true
    public var detectTimestamps: Bool = true
    public var detectMath: Bool = true
    public var detectJSON: Bool = true
    public var detectJWT: Bool = true
    public var detectEncodedText: Bool = true
    public var detectCron: Bool = true
    public var detectCodeSnippets: Bool = true
    /// Optional so settings saved before this key still decode (the synthesized decoder needs every non-optional key).
    public var aiRecognition: AIRecognitionEngine?
    public var aiEngine: AIRecognitionEngine {
        get { aiRecognition ?? .onDevice }
        set { aiRecognition = newValue }
    }
    /// Optional for the same reason.
    public var detectEntities: Bool?
    public var detectsEntities: Bool {
        get { detectEntities ?? true }
        set { detectEntities = newValue }
    }

    public init() {}
}

public struct SelectionDiagnosticRecord: Equatable {
    public let timestamp: Date
    public let source: CaptureSource
    public let appName: String
    public let bundleID: String
    public let textPreview: String
    public let detectedTagSummary: String
    public let isEditable: Bool
    public let latencyMs: Int

    public init(
        timestamp: Date = Date(),
        source: CaptureSource,
        appName: String,
        bundleID: String,
        textPreview: String,
        detectedTagSummary: String,
        isEditable: Bool,
        latencyMs: Int
    ) {
        self.timestamp = timestamp
        self.source = source
        self.appName = appName
        self.bundleID = bundleID
        self.textPreview = textPreview
        self.detectedTagSummary = detectedTagSummary
        self.isEditable = isEditable
        self.latencyMs = latencyMs
    }
}

public struct CapturePayload: Identifiable {
    public let id: UUID
    public let timestamp: Date
    public var source: CaptureSource
    public var text: String?
    public var imageURL: URL?
    public var imageSize: CGSize?
    /// Stored during brushOCR so clicking "切为图片" immediately switches to the cropped screenshot without re-capturing.
    public var fallbackImageURL: URL?
    public var fallbackImageSize: CGSize?
    public var detectedQRCode: String?
    public var isEditable: Bool
    public var originToken: SelectionOriginToken?
    public var sourceBundleID: String?
    public var sourceAppName: String?
    /// Screen-space rectangle (AppKit coordinates: bottom-left origin) where selection/stroke occurred.
    public var anchorRectOnScreen: CGRect
    /// Screen frame of the display where capture occurred.
    public var screenFrame: CGRect

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        source: CaptureSource,
        text: String? = nil,
        imageURL: URL? = nil,
        imageSize: CGSize? = nil,
        fallbackImageURL: URL? = nil,
        fallbackImageSize: CGSize? = nil,
        detectedQRCode: String? = nil,
        isEditable: Bool = false,
        originToken: SelectionOriginToken? = nil,
        sourceBundleID: String? = nil,
        sourceAppName: String? = nil,
        anchorRectOnScreen: CGRect,
        screenFrame: CGRect
    ) {
        self.id = id
        self.timestamp = timestamp
        self.source = source
        // U+FFFC marks inline attachments in rich text; it is meaningless to every text action and has hung
        // AppKit text rendering on macOS 26 (Maccy #1543). The origin token keeps the raw text for safe replacement.
        self.text = text?.replacingOccurrences(of: "\u{FFFC}", with: "")
        self.imageURL = imageURL
        self.imageSize = imageSize
        self.fallbackImageURL = fallbackImageURL
        self.fallbackImageSize = fallbackImageSize
        self.detectedQRCode = detectedQRCode
        self.isEditable = isEditable
        self.originToken = originToken
        self.sourceBundleID = sourceBundleID
        self.sourceAppName = sourceAppName
        self.anchorRectOnScreen = anchorRectOnScreen
        self.screenFrame = screenFrame
    }

    public var primaryKind: PayloadKind {
        if imageURL != nil && (source == .brushLasso || (text ?? "").isEmpty) {
            return .image
        }
        if let text, !text.isEmpty {
            return .text
        }
        return imageURL != nil ? .image : .text
    }

    public var detectedURL: URL? {
        guard primaryKind == .text,
              let raw = text?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.contains("\n"),
              raw.count < 2048 else {
            return nil
        }
        if let url = URL(string: raw),
           let scheme = url.scheme?.lowercased(),
           ["http", "https", "mailto"].contains(scheme),
           url.host != nil || scheme == "mailto" {
            return url
        }
        return nil
    }

    public var summaryTitle: String {
        if primaryKind == .image { return L("Screenshot", "圈选截图") }
        // Reads only the head: a 200 KB selection is never copied and counted just to show 34 characters.
        let body = (text ?? "").drop(while: \.isWhitespace)
        if body.dropFirst(34).contains(where: { !$0.isWhitespace }) {
            return String(body.prefix(34)).replacingOccurrences(of: "\n", with: " ") + "…"
        }
        let cleaned = String(body).replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? L("Empty", "空内容") : cleaned
    }
}

// MARK: - AI Channel & Security Models

public enum AITrustBadge: String, Codable {
    case isolatedPureQA = "isolated_pure_qa"
    case restrictedAgent = "restricted_agent"
    case externalApp = "external_app"

    public var label: String {
        switch self {
        case .isolatedPureQA: return L("Isolated Q&A", "纯问答隔离")
        case .restrictedAgent: return L("Read-Only CLI", "只读命令行")
        case .externalApp: return L("External App", "外部应用")
        }
    }

    public var detailNote: String {
        switch self {
        case .isolatedPureQA:
            return L("Cannot run local shell commands or read arbitrary folders", "不执行本地命令，也不读取其他目录")
        case .restrictedAgent:
            return L("Runs in an empty temp folder with read-only CLI tools", "在独立空临时目录中运行，仅保留受限只读能力")
        case .externalApp:
            return L("Hands content to the target desktop app or terminal, which manages its own permissions", "将内容转交至对应桌面应用或终端，由目标软件自行管理权限")
        }
    }
}

public enum CLIExecutionDisplayMode: String, Codable, CaseIterable, Identifiable {
    case floatingCard = "floating_card"
    case terminalSession = "terminal_session"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .floatingCard: return L("Inline Streaming Panel", "悬浮回复卡片")
        case .terminalSession: return L("Interactive Terminal Session", "在终端打开会话")
        }
    }
}

public enum CLIBuiltinKind: String, Codable, CaseIterable, Identifiable {
    case claudeCode = "claude"
    case codexCLI = "codex"
    case custom = "custom"

    public var id: String { rawValue }
}

public struct CLIToolConfig: Codable, Identifiable, Equatable {
    public var id: String
    public var name: String
    public var kind: CLIBuiltinKind
    public var executableNameOrPath: String
    public var isEnabled: Bool
    public var displayMode: CLIExecutionDisplayMode
    /// Custom command template for `.custom`, supporting `{{prompt}}` and `{{image_path}}`.
    public var customCommandTemplate: String

    public init(
        id: String,
        name: String,
        kind: CLIBuiltinKind,
        executableNameOrPath: String,
        isEnabled: Bool = true,
        displayMode: CLIExecutionDisplayMode = .floatingCard,
        customCommandTemplate: String = ""
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.executableNameOrPath = executableNameOrPath
        self.isEnabled = isEnabled
        self.displayMode = displayMode
        self.customCommandTemplate = customCommandTemplate
    }

    public var trustBadge: AITrustBadge {
        if displayMode == .terminalSession {
            return .externalApp
        }
        switch kind {
        case .claudeCode:
            // Uses `claude -p --restricted --tools ""` (or `--tools Read` locked to single-image temp dir)
            return .isolatedPureQA
        case .codexCLI, .custom:
            return .restrictedAgent
        }
    }

    public static let defaultConfigs: [CLIToolConfig] = [
        CLIToolConfig(
            id: "cli.claude",
            name: "Claude Code CLI",
            kind: .claudeCode,
            executableNameOrPath: "claude",
            isEnabled: true,
            displayMode: .floatingCard
        ),
        CLIToolConfig(
            id: "cli.codex",
            name: "Codex CLI",
            kind: .codexCLI,
            executableNameOrPath: "codex",
            isEnabled: true,
            displayMode: .floatingCard
        )
    ]
}

public enum APIProtocolKind: String, Codable, CaseIterable, Identifiable {
    case openAICompatible = "openai_compatible"
    case anthropic = "anthropic"
    case gemini = "gemini"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .openAICompatible: return L("OpenAI-Compatible (OpenAI / DeepSeek / OpenRouter / Ollama)", "OpenAI 兼容（OpenAI / DeepSeek / OpenRouter / Ollama）")
        case .anthropic: return "Anthropic Messages API"
        case .gemini: return "Google Gemini API"
        }
    }

    public var shortLabel: String {
        switch self {
        case .openAICompatible: return L("OpenAI-Compatible", "OpenAI 兼容")
        case .anthropic: return "Anthropic"
        case .gemini: return "Gemini"
        }
    }

    public var defaultBaseURL: String {
        switch self {
        case .openAICompatible: return "https://api.openai.com/v1"
        case .anthropic: return "https://api.anthropic.com/v1"
        case .gemini: return "https://generativelanguage.googleapis.com/v1beta"
        }
    }
}

public struct APIProviderConfig: Codable, Identifiable, Equatable {
    public var id: String
    public var name: String
    public var protocolKind: APIProtocolKind
    public var baseURL: String
    public var model: String
    public var supportsVision: Bool
    public var requiresAPIKey: Bool

    public init(
        id: String,
        name: String,
        protocolKind: APIProtocolKind,
        baseURL: String,
        model: String,
        supportsVision: Bool = true,
        requiresAPIKey: Bool = true
    ) {
        self.id = id
        self.name = name
        self.protocolKind = protocolKind
        self.baseURL = baseURL
        self.model = model
        self.supportsVision = supportsVision
        self.requiresAPIKey = requiresAPIKey
    }

    /// Earlier defaults whose service has shut the model down or announced the date. A saved connection still on one moves
    /// to today's default. Decoding is the one place local settings, backups and iCloud all pass through.
    private static let retiredDefaults = [
        "api.openai": "gpt-4.1-mini", "api.anthropic": "claude-sonnet-4-0",
        "api.gemini": "gemini-2.5-flash", "api.deepseek": "deepseek-chat"
    ]

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        protocolKind = try c.decode(APIProtocolKind.self, forKey: .protocolKind)
        baseURL = try c.decode(String.self, forKey: .baseURL)
        model = try c.decode(String.self, forKey: .model)
        supportsVision = try c.decode(Bool.self, forKey: .supportsVision)
        requiresAPIKey = try c.decode(Bool.self, forKey: .requiresAPIKey)
        // A gateway behind the same entry may still serve the old name, so only the service's own address counts.
        if model == Self.retiredDefaults[id], let current = Self.defaultProviders.first(where: { $0.id == id }),
           URL(string: baseURL)?.host == URL(string: current.baseURL)?.host {
            model = current.model
            supportsVision = current.supportsVision
        }
    }

    /// Whether this API provider has a valid http(s) Base URL, a model name, and a matching Keychain key when required.
    public var isConfigured: Bool {
        guard isHTTPURLString(baseURL),
              !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return false
        }
        if !requiresAPIKey { return true }
        return KeychainStore.hasAPIKey(for: id)
            && KeychainStore.boundHostMismatch(for: id, destination: baseURL) == nil
    }

    public var displayName: String {
        switch id {
        case "api.ollama" where ["本地 Ollama", "Local Ollama"].contains(name):
            return L("Local Ollama", "本地 Ollama")
        case "api.magpie" where ["magpie 本地网关", "magpie Local Gateway"].contains(name):
            return L("magpie Local Gateway", "magpie 本地网关")
        default:
            return name
        }
    }

    public var unconfiguredReason: String? {
        if !isHTTPURLString(baseURL) {
            return L("Enter a Base URL starting with http:// or https://", "请填写以 http:// 或 https:// 开头的 Base URL")
        }
        if model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return L("Enter or select a model name", "请填写或选择模型名称")
        }
        if requiresAPIKey {
            if let bound = KeychainStore.boundHostMismatch(for: id, destination: baseURL) {
                return L("Saved key is bound to \(bound); Base URL changed, so re-save your API key", "密钥仅绑定于 \(bound)，Base URL 已变更，请重新保存密钥")
            }
            if !KeychainStore.hasAPIKey(for: id) {
                return L("API key not saved yet", "尚未保存 API Key")
            }
        }
        return nil
    }

    public static let defaultProviders: [APIProviderConfig] = [
        APIProviderConfig(
            id: "api.openai",
            name: "OpenAI",
            protocolKind: .openAICompatible,
            baseURL: "https://api.openai.com/v1",
            model: "gpt-6-luna",
            supportsVision: true,
            requiresAPIKey: true
        ),
        APIProviderConfig(
            id: "api.anthropic",
            name: "Anthropic Claude",
            protocolKind: .anthropic,
            baseURL: "https://api.anthropic.com/v1",
            model: "claude-haiku-5-5",
            supportsVision: true,
            requiresAPIKey: true
        ),
        APIProviderConfig(
            id: "api.gemini",
            name: "Google Gemini",
            protocolKind: .gemini,
            baseURL: "https://generativelanguage.googleapis.com/v1beta",
            model: "gemini-3.8-flash",
            supportsVision: true,
            requiresAPIKey: true
        ),
        APIProviderConfig(
            id: "api.deepseek",
            name: "DeepSeek",
            protocolKind: .openAICompatible,
            baseURL: "https://api.deepseek.com/v1",
            model: "deepseek-flash",
            supportsVision: true,
            requiresAPIKey: true
        ),
        APIProviderConfig(
            id: "api.ollama",
            name: "Local Ollama",
            protocolKind: .openAICompatible,
            baseURL: "http://127.0.0.1:11434/v1",
            model: "qwen3-vl:8b",
            supportsVision: true,
            requiresAPIKey: false
        )
    ]

    /// magpie (yetone) local gateway: reuses local Claude Code / Codex login via OpenAI-compatible SSE on loopback.
    public static let magpieGateway = APIProviderConfig(
        id: "api.magpie",
        name: "magpie Local Gateway",
        protocolKind: .openAICompatible,
        baseURL: "http://127.0.0.1:3425/v1",
        model: "claude/claude-sonnet-5-5",
        supportsVision: true,
        requiresAPIKey: false
    )
    public static let magpieBundleID = "com.yetone.magpie"
}

public enum PreferredAIDefaultRoute: String, Codable, CaseIterable, Identifiable {
    case autoCLI = "auto_cli"
    case directAPI = "direct_api"
    case desktopApp = "desktop_app"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .autoCLI: return L("CLI Tool First (Reuse Local Subscription)", "优先命令行工具（复用本机登录）")
        case .directAPI: return L("Direct API / Local Model First", "优先直连 API / 本地模型")
        case .desktopApp: return L("Desktop AI App First", "优先桌面 AI 应用")
        }
    }

    public var shortLabel: String {
        switch self {
        case .autoCLI: return L("CLI", "命令行")
        case .directAPI: return L("Direct API", "直连 API")
        case .desktopApp: return L("Desktop App", "桌面应用")
        }
    }
}

public struct CustomPromptAction: Codable, Identifiable, Equatable {
    public var id: String
    public var title: String
    public var symbolName: String
    public var supportedKinds: [PayloadKind]
    public var promptTemplate: String
    public var pinToPrimaryBar: Bool

    public init(
        id: String = "prompt." + UUID().uuidString.prefix(8),
        title: String,
        symbolName: String,
        supportedKinds: [PayloadKind],
        promptTemplate: String,
        pinToPrimaryBar: Bool = true
    ) {
        self.id = String(id)
        self.title = title
        self.symbolName = symbolName
        self.supportedKinds = supportedKinds
        self.promptTemplate = promptTemplate
        self.pinToPrimaryBar = pinToPrimaryBar
    }

    /// Returns the localized built-in title unless the user renamed this action to a custom label.
    public var displayTitle: String {
        if let pair = Self.builtInTitleTable[id], pair.knownDefaults.contains(title) {
            return L(pair.en, pair.zh)
        }
        return title
    }

    private static let builtInTitleTable: [String: (en: String, zh: String, knownDefaults: Set<String>)] = [
        "prompt.translate": ("AI Translate", "AI 翻译", ["AI Translate", "AI 翻译"]),
        "prompt.polish": ("Polish", "润色", ["Polish", "Polish Text", "润色", "润色文本"]),
        "prompt.explain_image": ("Analyze Image", "识图解析", ["Analyze Image", "AI 识图解析", "识图解析"]),
        "ai.proofread": ("Proofread", "纠错", ["Proofread", "纠错"]),
        "ai.summarize": ("Summarize", "总结要点", ["Summarize", "总结要点"]),
        "ai.explain": ("Explain", "解释说明", ["Explain", "解释说明"]),
        "ai.shorten": ("Make Shorter", "精简", ["Make Shorter", "Shorten", "精简"]),
        "ai.expand": ("Expand", "扩写", ["Expand", "扩写"]),
        "ai.formal": ("Formal Tone", "正式语气", ["Formal Tone", "改为正式语气", "正式语气"]),
        "ai.reply": ("Draft Reply", "起草回复", ["Draft Reply", "起草回复"]),
        "ai.image_to_markdown": ("Extract Text & Tables", "提取文字与表格", ["Extract Text & Tables", "提取文字与表格"])
    ]

    public static var translate: CustomPromptAction {
        CustomPromptAction(
            id: "prompt.translate",
            title: L("AI Translate", "AI 翻译"),
            symbolName: "character.bubble",
            supportedKinds: [.text],
            promptTemplate: L(
                "Translate the following text between English and Simplified Chinese (if it is in another language, translate it into English). Output only the translation with no extra commentary:\n\n{{input}}",
                "请将以下内容在中文与地道英文之间互译（若为其他外语则译为中文），只输出译文，不要额外解释：\n\n{{input}}"
            ),
            pinToPrimaryBar: false
        )
    }

    public static var polish: CustomPromptAction {
        CustomPromptAction(
            id: "prompt.polish",
            title: L("Polish", "润色"),
            symbolName: "wand.and.stars",
            supportedKinds: [.text],
            promptTemplate: L(
                "Polish the following text for clarity and natural flow while preserving its original meaning and language. Output only the revised text:\n\n{{input}}",
                "请润色以下文本，使其表达更自然清晰，保持原意与语种不变，直接输出修改后的正文：\n\n{{input}}"
            ),
            pinToPrimaryBar: false
        )
    }

    public static var explainImage: CustomPromptAction {
        CustomPromptAction(
            id: "prompt.explain_image",
            title: L("Analyze Image", "识图解析"),
            symbolName: "sparkles.rectangle.stack",
            supportedKinds: [.image],
            promptTemplate: L(
                "Inspect this screenshot carefully: if it shows code or an error, explain the root cause and fix; if it shows a table or formula, extract clean Markdown or LaTeX; otherwise summarize the key information clearly.",
                "请仔细查看这张截图：如果是代码或报错，指出原因与修复办法；如果是表格或公式，提取为整洁的 Markdown / LaTeX；如果是其他界面或图文，简明解释关键信息。"
            ),
            pinToPrimaryBar: true
        )
    }

    public static var defaultPrompts: [CustomPromptAction] { [translate, polish, explainImage] }

    /// Shipped operations listed under Common in the AI button's hover menu. Not persisted, so templates stay localized;
    /// a user prompt with the same id (the three defaults above) replaces the shipped one.
    public static var builtinAIOperations: [CustomPromptAction] {
        [
            polish,
            builtin(
                "ai.proofread",
                L("Proofread", "纠错"),
                "checkmark.seal",
                L(
                    "Fix typos, grammar, and punctuation in the following text without changing its meaning, tone, or language. Output only the corrected text:",
                    "请修正以下文本中的错别字、语法与标点错误，不改变原意、语气与语种，直接输出修正后的全文："
                )
            ),
            translate,
            builtin(
                "ai.summarize",
                L("Summarize", "总结要点"),
                "list.bullet",
                L(
                    "Summarize the key points of the following content concisely in the same language as the original:",
                    "请用简洁的要点总结以下内容的关键信息，使用与原文相同的语言："
                )
            ),
            builtin(
                "ai.explain",
                L("Explain", "解释说明"),
                "questionmark.bubble",
                L(
                    "Explain the meaning of the following content in plain, clear language, briefly clarifying any technical terms or context:",
                    "请用清楚易懂的语言解释以下内容的含义；如涉及专业术语或背景，一并简要说明："
                )
            ),
            builtin(
                "ai.shorten",
                L("Make Shorter", "精简"),
                "arrow.down.right.and.arrow.up.left",
                L(
                    "Tighten the following text while keeping every key fact and the original language. Output only the shortened text:",
                    "请在保留关键信息的前提下精简以下文本，保持语种不变，直接输出结果："
                )
            ),
            builtin(
                "ai.expand",
                L("Expand", "扩写"),
                "arrow.up.left.and.arrow.down.right",
                L(
                    "Expand the following text with helpful detail while keeping its original meaning, tone, and language. Output only the expanded text:",
                    "请在保持原意与语气的前提下扩写以下文本，补充必要细节，保持语种不变，直接输出结果："
                )
            ),
            builtin(
                "ai.formal",
                L("Formal Tone", "正式语气"),
                "briefcase",
                L(
                    "Rewrite the following text in a clear, professional tone while preserving its meaning and language. Output only the rewritten text:",
                    "请将以下文本改写为正式、得体的书面语气，保持原意与语种不变，直接输出结果："
                )
            ),
            builtin(
                "ai.reply",
                L("Draft Reply", "起草回复"),
                "arrowshape.turn.up.left",
                L(
                    "Draft a polite, concise reply to the following message in the same language. Output only the reply:",
                    "请针对以下消息起草一段得体、简洁的回复，使用与原消息相同的语言，直接输出回复正文："
                )
            ),
            explainImage,
            CustomPromptAction(
                id: "ai.image_to_markdown",
                title: L("Extract Text & Tables", "提取文字与表格"),
                symbolName: "doc.text.viewfinder",
                supportedKinds: [.image],
                promptTemplate: L(
                    "Extract all text from this screenshot while preserving paragraph hierarchy; convert tables to Markdown tables and formulas to LaTeX. Output only the extracted content.",
                    "请提取这张截图中的全部文字并保留段落层级；表格转为 Markdown 表格，公式转为 LaTeX，只输出提取结果。"
                ),
                pinToPrimaryBar: false
            )
        ]
    }

    private static func builtin(_ id: String, _ title: String, _ symbol: String, _ instruction: String) -> CustomPromptAction {
        CustomPromptAction(id: id, title: title, symbolName: symbol, supportedKinds: [.text], promptTemplate: instruction + "\n\n{{input}}", pinToPrimaryBar: false)
    }
}
