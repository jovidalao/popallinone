import AppKit
import ImageIO
import UniformTypeIdentifiers

/// What the actions in the Shortcuts app do. They follow the engines chosen in Settings, and never reach the capture history.
@MainActor
public enum ShortcutActions {
    private static var settings: AppSettings { AppCoordinator.shared.settings }

    public static func translate(_ text: String) async throws -> String {
        let s = settings
        guard let engine = s.translationProviders.first(where: { $0.id == s.activeTranslationProviderID }) else {
            throw NoteIntegrationError.executionFailed(L("No translation engine selected", "尚未选择翻译引擎"))
        }
        return try await TranslationServiceRouter.translate(
            text: text, targetLanguage: .auto, pair: s.translationPair, provider: engine, preferredAIRoute: s.preferredAIRoute,
            cliConfigs: s.cliConfigs, apiProviders: s.apiProviders, activeAPIProviderID: s.activeAPIProviderID
        ).translatedText
    }

    public static func askAI(_ request: String, about text: String?) async throws -> String {
        let s = settings
        let answer = ProviderStringCollector()
        try await TranslationServiceRouter.runPreferredAI(
            prompt: [request, text].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n\n"),
            route: s.preferredAIRoute, cliConfigs: s.cliConfigs, apiProviders: s.apiProviders, activeAPIProviderID: s.activeAPIProviderID
        ) { answer.append($0) }
        return answer.value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func saveToNotes(_ text: String) async throws -> String {
        let payload = CapturePayload(source: .historyReplay, text: text, anchorRectOnScreen: .zero, screenFrame: .zero)
        return try await NoteIntegrationService.save(payload: payload, to: settings.activeNoteTarget, includeSourceMetadata: false)
    }

    /// Throws when the scan or the masking fails: never hands back the bare image as if it were clean.
    nonisolated public static func redact(_ image: Data) async throws -> Data {
        guard let source = CGImageSourceCreateWithData(image as CFData, nil),
              let picture = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, // upright
                kCGImageSourceThumbnailMaxPixelSize: 16_384
              ] as CFDictionary) else { throw ImageRedactionError.invalidSourceImage }
        let masks = try SensitiveImageDetector.detectSensitiveRegions(in: picture)
            .map { NormalizedImageAnnotation(tool: .opaqueMask, normalizedRect: $0.normalizedRect) }
        let base = NSImage(cgImage: picture, size: NSSize(width: picture.width, height: picture.height))
        let masked = try ImageAnnotationRenderer.render(baseImage: base, annotations: masks)
        let png = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(png, UTType.png.identifier as CFString, 1, nil) else { throw ImageRedactionError.invalidSourceImage }
        CGImageDestinationAddImage(destination, masked, nil)
        guard CGImageDestinationFinalize(destination) else { throw ImageRedactionError.invalidSourceImage }
        return png as Data
    }

    public static func openScreenBrush() { AppCoordinator.shared.triggerBrushManually() }
}
