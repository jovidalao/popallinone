import SwiftUI
import Translation

/// macOS's own translator: on device, no key. It runs in a system service, so its models never load into this app.
/// macOS 26 is the first version that can translate without a SwiftUI view.
enum AppleTranslation {
    struct LanguagePair: Equatable {
        let source: Locale.Language
        let target: Locale.Language
    }

    /// The pair is supported but its languages are not on this Mac yet. `appleLanguageDownload` asks macOS to fetch them.
    struct LanguagesMissing: LocalizedError {
        let pair: LanguagePair
        var errorDescription: String? {
            L(
                "Apple Translation needs these languages on your Mac: \(name(pair.source)) and \(name(pair.target)). Download them once, then it works offline.",
                "Apple 翻译需要先下载「\(name(pair.source))」和「\(name(pair.target))」语言包，下载一次后即可离线使用。"
            )
        }
    }

    static var isSupported: Bool {
        if #available(macOS 26.0, *) { return true } else { return false }
    }

    static func translate(_ text: String, to target: TranslationLanguage) async throws -> String {
        guard #available(macOS 26.0, *) else { throw failure(L("Apple Translation requires macOS 26 or later.", "Apple 翻译需要 macOS 26 或更高版本。")) }
        let likely = TranslationServiceRouter.likelyLanguage(of: text)
        let pair = LanguagePair(source: Locale.Language(languageCode: likely.languageCode, script: likely.script), target: language(target))
        switch await LanguageAvailability().status(from: pair.source, to: pair.target) {
        case .installed:
            return try await TranslationSession(installedSource: pair.source, target: pair.target).translate(text).targetText
        case .supported:
            throw LanguagesMissing(pair: pair)
        default:
            throw failure(L(
                "Apple Translation cannot translate \(name(pair.source)) into \(name(pair.target)). Choose another language or engine.",
                "Apple 翻译不支持从「\(name(pair.source))」译为「\(name(pair.target))」，请更换语言或翻译引擎。"
            ))
        }
    }

    static func language(_ target: TranslationLanguage) -> Locale.Language {
        switch target {
        case .auto, .zhHans: return Locale.Language(identifier: "zh-Hans")
        case .zhHant: return Locale.Language(identifier: "zh-Hant")
        default: return Locale.Language(identifier: target.rawValue)
        }
    }

    private static func name(_ language: Locale.Language) -> String {
        TranslationLanguage.localizedDisplayName(forDetectedCode: language.minimalIdentifier)
    }

    private static func failure(_ message: String) -> NSError {
        NSError(domain: "PopAllInOne.Translate", code: 422, userInfo: [NSLocalizedDescriptionKey: message])
    }
}

extension View {
    /// Setting `pair` shows the system's download sheet for these languages; `onReady` runs once they are installed.
    @ViewBuilder
    func appleLanguageDownload(_ pair: Binding<AppleTranslation.LanguagePair?>, onReady: @escaping @MainActor () -> Void) -> some View {
        if #available(macOS 15.0, *) {
            translationTask(pair.wrappedValue.map { TranslationSession.Configuration(source: $0.source, target: $0.target) }) { session in
                let ready = (try? await session.prepareTranslation()) != nil
                await MainActor.run {
                    pair.wrappedValue = nil
                    if ready { onReady() }
                }
            }
        } else {
            self
        }
    }
}
