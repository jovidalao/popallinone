import AppIntents
import PopAllInOneCore
import UniformTypeIdentifiers

// Actions for the Shortcuts app. Scripts/bundle_app.sh compiles this file once more on its own to extract their description,
// so it may use nothing else from this target. The titles are translated in zh-Hans.lproj/Localizable.strings (same script).

struct TranslateTextIntent: AppIntent {
    static let title: LocalizedStringResource = "Translate Text"
    static let description = IntentDescription("Translates text with the engine and language chosen in PopAllInOne.")
    @Parameter(title: "Text") var text: String

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        .result(value: try await ShortcutActions.translate(text))
    }
}

struct AskAIIntent: AppIntent {
    static let title: LocalizedStringResource = "Ask AI"
    static let description = IntentDescription("Sends a request, and text to work on, to the AI chosen in PopAllInOne.")
    @Parameter(title: "Request") var request: String
    @Parameter(title: "Text") var text: String?

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        .result(value: try await ShortcutActions.askAI(request, about: text))
    }
}

struct SaveToNotesIntent: AppIntent {
    static let title: LocalizedStringResource = "Save to Notes App"
    static let description = IntentDescription("Saves text to the notes app chosen in PopAllInOne.")
    @Parameter(title: "Text") var text: String

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        .result(value: try await ShortcutActions.saveToNotes(text))
    }
}

struct RedactImageIntent: AppIntent {
    static let title: LocalizedStringResource = "Redact Image"
    static let description = IntentDescription("Covers keys, card and ID numbers, addresses, faces and codes in an image, on this Mac. Names are not recognized.")
    @Parameter(title: "Image", supportedTypeIdentifiers: ["public.image"]) var image: IntentFile

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        let name = (image.filename as NSString).deletingPathExtension
        return .result(value: IntentFile(data: try await ShortcutActions.redact(image.data), filename: "\(name)-redacted.png", type: .png))
    }
}

struct OpenScreenBrushIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Screen Brush"
    static let description = IntentDescription("Freezes the screen so you can mark text or circle an area.")

    @MainActor
    func perform() async throws -> some IntentResult {
        ShortcutActions.openScreenBrush()
        return .result()
    }
}
