import Foundation

// MARK: - App Language & Runtime Localization

/// User-selectable interface language. `.system` follows macOS preferred languages with English fallback.
public enum AppLanguage: String, Codable, CaseIterable, Identifiable, Sendable {
    case system = "system"
    case english = "en"
    case simplifiedChinese = "zh-Hans"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .system: return L("Follow System", "跟随系统")
        case .english: return "English"
        case .simplifiedChinese: return "简体中文"
        }
    }

    public init(from decoder: Decoder) throws {
        let raw = (try? decoder.singleValueContainer().decode(String.self)) ?? "system"
        self = Self.parse(raw)
    }

    public static func parse(_ raw: String) -> AppLanguage {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch trimmed {
        case "en", "english", "en-us", "en_us":
            return .english
        case "zh-hans", "zh_cn", "zh-cn", "zh", "chinese":
            return .simplifiedChinese
        default:
            return .system
        }
    }

    /// Resolves macOS preferred language tags in priority order, falling back to English.
    public static func resolveSystemLanguage(preferredLanguages: [String] = Locale.preferredLanguages) -> ResolvedLanguage {
        for tag in preferredLanguages {
            let lower = tag.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if lower.hasPrefix("en") {
                return .english
            }
            if lower.hasPrefix("zh") {
                return .simplifiedChinese
            }
        }
        return .english
    }

    public func resolved(preferredLanguages: [String] = Locale.preferredLanguages) -> ResolvedLanguage {
        switch self {
        case .english: return .english
        case .simplifiedChinese: return .simplifiedChinese
        case .system: return Self.resolveSystemLanguage(preferredLanguages: preferredLanguages)
        }
    }
}

/// Concrete resolved UI language used at render time.
public enum ResolvedLanguage: String, Equatable, Sendable {
    case english = "en"
    case simplifiedChinese = "zh-Hans"

    public var isChinese: Bool { self == .simplifiedChinese }
    public var locale: Locale { Locale(identifier: rawValue) }
}

/// Thread-safe localization coordinator shared across the app, `popagent`, `paio`, and XCTest.
public enum PopLocalization {
    @TaskLocal private static var taskOverride: ResolvedLanguage?

    private static let lock = NSLock()
    nonisolated(unsafe) private static var configuredLanguage: AppLanguage?

    /// Sets the process-wide language choice (called by `AppSettings.shared` on startup and whenever changed).
    public static func setAppLanguage(_ language: AppLanguage, syncAppleLanguages: Bool = true) {
        lock.withLock {
            configuredLanguage = language
        }
        guard syncAppleLanguages, NSClassFromString("XCTestCase") == nil else { return }
        switch language {
        case .system:
            UserDefaults.standard.removeObject(forKey: "AppleLanguages")
        case .english:
            UserDefaults.standard.set(["en"], forKey: "AppleLanguages")
        case .simplifiedChinese:
            UserDefaults.standard.set(["zh-Hans", "en"], forKey: "AppleLanguages")
        }
    }

    /// Active resolved language for the current task or process.
    public static var current: ResolvedLanguage {
        if let override = taskOverride {
            return override
        }
        let choice = lock.withLock { () -> AppLanguage in
            if let existing = configuredLanguage {
                return existing
            }
            let loaded = loadPersistedLanguageFromDisk()
            configuredLanguage = loaded
            return loaded
        }
        return choice.resolved()
    }

    public static var currentLocale: Locale {
        current.locale
    }

    public static var isChinese: Bool {
        current == .simplifiedChinese
    }

    /// Runs `operation` with a deterministic language override (safe across sync and async XCTest bodies).
    public static func withLanguage<R>(_ language: ResolvedLanguage, _ operation: () throws -> R) rethrows -> R {
        try $taskOverride.withValue(language, operation: operation)
    }

    /// Async overload of `withLanguage` for `async` tests and tasks.
    nonisolated(nonsending) public static func withLanguage<R>(_ language: ResolvedLanguage, _ operation: nonisolated(nonsending) () async throws -> R) async rethrows -> R {
        try await $taskOverride.withValue(language, operation: operation)
    }

    /// Allows standalone helpers (`popagent`, `paio`) to pick up the user's saved language without linking AppSettings.
    private static func loadPersistedLanguageFromDisk() -> AppLanguage {
        guard NSClassFromString("XCTestCase") == nil else { return .system }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let file = support.appendingPathComponent("PopAllInOne/settings.json")
        guard let data = try? Data(contentsOf: file),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let raw = obj["appLanguage"] as? String else {
            return .system
        }
        return AppLanguage.parse(raw)
    }
}

/// Primary inline bilingual lookup: English is the base/fallback copy; Simplified Chinese is returned when active.
@inlinable
public func L(_ english: String, _ simplifiedChinese: String) -> String {
    PopLocalization.current == .simplifiedChinese ? simplifiedChinese : english
}
