import AppKit
import SwiftUI
import XCTest
@testable import PopAllInOneCore
@testable import PopAllInOneAgentWire
@testable import PopAllInOnePluginKit

/// Exports the app's own panels as transparent pictures for popallin.one. Not a check: it runs only for
/// `SITE_MEDIA=<folder> swift test --filter SiteMediaTests` (see web/tools/media/README.md). The text and the masks come
/// from the real recognition; the settings are XCTest's throwaway ones, so nothing of the maintainer's shows up.
final class SiteMediaTests: XCTestCase {
    @MainActor
    func testExportPanels() throws {
        guard let folder = ProcessInfo.processInfo.environment["SITE_MEDIA"] else { throw XCTSkip("Only for making website pictures") }
        let out = URL(fileURLWithPath: folder)
        NSApplication.shared.applicationIconImage = NSImage(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Resources/AppIcon.png"))
        for lang in [ResolvedLanguage.english, .simplifiedChinese] {
            try PopLocalization.withLanguage(lang) { try export(lang == .english ? "en" : "zh", to: out) }
        }
    }

    /// Screen Recording needs a restart, so the guide must reopen where it was, not at the start.
    func testGuideResumesAfterRestart() {
        XCTAssertEqual(OnboardingStep.resume(accessibility: false, screenRecording: true), .access)
        XCTAssertEqual(OnboardingStep.resume(accessibility: true, screenRecording: false), .select)
        XCTAssertEqual(OnboardingStep.resume(accessibility: true, screenRecording: true), .brush)
    }

    private var sizes: [String: [Double]] = [:]

    @MainActor
    private func export(_ lang: String, to out: URL) throws {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("SiteMedia-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: temp) }
        let settings = AppSettings(customDirectory: temp)
        settings.appLanguage = lang == "zh" ? .simplifiedChinese : .english
        settings.appearancePreset = .light
        AppSettings.shared.appLanguage = settings.appLanguage // the review dialog reads the shared settings

        // The action bar for different selections: the buttons are whatever the app itself would show.
        let foreign = L("明日は雨の予報なので、集合場所を駅の北口に変更します。", "We're moving the launch to Thursday so the team can finish the security review.")
        for (name, text) in [("bar", foreign), ("bar-math", "3 * 248 + 56"), ("bar-color", "#1F6FF5"), ("bar-time", "1766412000")] {
            try save(popup(text, source: .mouseSelection, settings: settings), "\(name)-\(lang)", to: out)
        }

        // Translation, as it is written out
        let translated = L("Rain is forecast tomorrow, so we'll meet at the north exit of the station instead.", "我们把发布改到周四，好让团队完成安全审查。")
        let payload = CapturePayload(source: .mouseSelection, text: foreign, sourceAppName: "Mail", anchorRectOnScreen: .zero, screenFrame: .zero)
        let steps = 12
        for step in 0...steps {
            let vm = TranslationSessionViewModel(payload: payload, settings: settings)
            let shown = String(translated.prefix(translated.count * step / steps))
            vm.setPreviewResult(translated: shown, detectedCode: lang == "zh" ? "en" : "ja", target: lang == "zh" ? .zhHans : .en)
            vm.isTranslating = step < steps
            try save(TranslationPopoverView(vm: vm, settings: settings, onClose: {}).frame(width: 440).padding(10), "translate-\(step)-\(lang)", to: out)
        }

        // Screen Brush: read the highlighted line and cut out the circled diagram for real
        let lecture = try image("lecture-\(lang)", in: out)
        let y = 142.0 + 27 * 1.95 * 1.5
        let stroke = stride(from: 50.0, through: lang == "zh" ? 372 : 462, by: 6).map { CGPoint(x: $0 * 2, y: y * 2) }
        let read = try VisionOCRService.recognizeHighlightedText(in: lecture, strokePointsInImagePixels: stroke, brushRadiusInPixels: 24)
        print("OCR \(lang): \(read.recognizedText)")
        XCTAssertTrue(read.recognizedText.contains("5"))
        try save(popup(read.recognizedText, source: .brushOCR, settings: settings), "ocr-\(lang)", to: out)
        let circled = try XCTUnwrap(lecture.cropping(to: CGRect(x: 1050, y: 100, width: 820, height: 800)))
        try saveCard(circled, "shot-\(lang)", settings: settings, to: out)

        // Redaction
        let receipt = try image("receipt-\(lang)", in: out)
        let regions = try SensitiveImageDetector.detectSensitiveRegions(in: receipt)
        print("Masked \(lang): \(regions.map(\.category))")
        XCTAssertEqual(regions.count, 3)
        let masked = try ImageAnnotationRenderer.render(
            baseImage: NSImage(cgImage: receipt, size: CGSize(width: receipt.width / 2, height: receipt.height / 2)),
            annotations: regions.map { NormalizedImageAnnotation(tool: .opaqueMask, normalizedRect: $0.normalizedRect) }
        )
        try saveCard(receipt, "receipt-card-\(lang)", settings: settings, to: out)
        try saveCard(masked, "receipt-masked-\(lang)", settings: settings, to: out)
        try png(masked).write(to: out.appendingPathComponent("receipt-masked-full-\(lang).png"))

        // AI answer
        let ai = StreamingSessionViewModel(channelTitle: "Claude Code", trustBadge: .isolatedPureQA, payload: payload)
        ai.setStaticResult(L(
            "**The launch moves to Thursday.**\n\n- Why: the security review is not finished\n- What to do: move the announcement and tell support today",
            "**发布改到周四。**\n\n- 原因：安全审查还没做完\n- 要做的事：顺延公告，今天通知客服"
        ))
        try save(StreamingResultPopoverView(vm: ai, settings: settings, onRequestKeyWindow: {}, onClose: {}).padding(10), "ai-\(lang)", to: out)

        // History
        let history = RecentCapturesStore(baseDirectory: temp.appendingPathComponent("History"))
        let lectureURL = history.saveCGImage(circled, prefix: "lasso"), maskedURL = history.saveCGImage(masked, prefix: "lasso")
        let samples: [(CaptureSource, String?, URL?, CGImage?, String, Double)] = [
            (.brushOCR, "kubectl rollout restart deployment/api -n staging", nil, nil, L("Terminal", "终端"), 90_000),
            (.brushLasso, nil, maskedURL, masked, "Safari", 5400),
            (.brushOCR, read.recognizedText, nil, nil, L("QuickTime Player", "QuickTime Player"), 620),
            (.brushLasso, nil, lectureURL, circled, L("QuickTime Player", "QuickTime Player"), 60)
        ]
        for (source, text, url, picture, app, ago) in samples {
            history.record(CapturePayload(
                timestamp: Date().addingTimeInterval(-ago), source: source, text: text, imageURL: url,
                imageSize: picture.map { CGSize(width: $0.width / 2, height: $0.height / 2) }, sourceAppName: app, anchorRectOnScreen: .zero, screenFrame: .zero
            ))
        }
        try save(CaptureHistoryBrowserView(store: history, settings: settings, chrome: .floating).frame(width: 820, height: 520).padding(10), "history-\(lang)", wait: 2.5, to: out)

        // Reviewing a plugin before it is saved
        let source = try Data(contentsOf: out.appendingPathComponent("clean-link.paio"))
        let plugin = try PluginPackageIO.parse(source)
        PluginReviewWindowController.shared.presentReview(for: plugin, source: .directory)
        let window = try XCTUnwrap(NSApp.windows.last { $0.isVisible && $0.delegate === PluginReviewWindowController.shared })
        spin(0.2)
        try photograph(try XCTUnwrap(window.contentView), "review-\(lang)", to: out)
        PluginReviewWindowController.shared.closeActiveWindowForTesting()

        // Settings: the actions page
        let controller = SettingsWindowController.shared
        controller.selectedTab = SettingsWindowController.actionsTab
        try save(SettingsMainView(
            controller: controller, settings: settings, permissions: .shared, pluginStore: PluginStore(directoryURL: temp.appendingPathComponent("Plugins")),
            hotKeys: .shared, coordinator: .shared
        ).frame(width: 920, height: 660), "settings-\(lang)", wait: 0.3, to: out)

        // The welcome guide
        for step in OnboardingStep.allCases {
            try save(OnboardingFlowView(settings: settings, permissions: .shared, step: step, didSelect: true, onFinish: {}), "guide-\(step.rawValue)-\(lang)", wait: 0.5, to: out)
        }

        try JSONEncoder().encode(sizes).write(to: out.appendingPathComponent("sizes.json"))
    }

    // MARK: - Helpers

    @MainActor
    private func popup(_ text: String, source: CaptureSource, settings: AppSettings) -> some View {
        let payload = CapturePayload(source: source, text: text, anchorRectOnScreen: .zero, screenFrame: .zero)
        let state = CapsuleKeyboardNavState()
        state.allActions = AppCoordinator.shared.buildOrderedActions(for: payload, using: settings)
        return SelectionAndOCRPopupView(
            payload: payload, actions: state.allActions, aiRoutes: [], wordCountBadge: nil, showKeyboardHints: false, keyboardNavState: state, settings: settings,
            onUpdateOCRText: { _ in }, onSwitchOCRToImageMode: {}, onRequestPanelKeyFocus: {}, onRequestPanelResize: {}, onTriggerAction: { _ in },
            onTriggerAIRoute: { _ in }, onTriggerSearchEngine: { _ in }, onTriggerTextTransform: { _ in }, onCopyWordCountStats: {}
        ).fixedSize()
    }

    /// The card scans its picture in the background, so wait for that before the photo.
    @MainActor
    private func saveCard(_ picture: CGImage, _ name: String, settings: AppSettings, to out: URL) throws {
        let size = CGSize(width: picture.width / 2, height: picture.height / 2)
        let payload = CapturePayload(source: .brushLasso, imageSize: size, anchorRectOnScreen: .zero, screenFrame: .zero)
        let view = TopImageFloatingCardView(
            payload: payload, nsImage: NSImage(cgImage: picture, size: size), stackIndex: 0, stackCount: 1,
            actions: AppCoordinator.shared.buildOrderedActions(for: payload, using: settings), aiRoutes: [], settings: settings,
            onNavigateStack: { _ in }, onPinToDesktop: {}, onExplicitClose: {}, onTriggerAction: { _ in }, onTriggerAIRoute: { _ in }
        )
        try save(view.padding(10).fixedSize(), name, wait: 3, to: out)
    }

    @MainActor
    private func save<V: View>(_ content: V, _ name: String, wait: Double = 0.12, to out: URL) throws {
        let view = NSHostingView(rootView: content.environment(\.colorScheme, .light))
        let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -6000, y: -6000), size: view.fittingSize), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        spin(wait)
        view.layoutSubtreeIfNeeded()
        try photograph(view, name, to: out)
        window.close()
    }

    @MainActor
    private func spin(_ seconds: Double) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }

    @MainActor
    private func photograph(_ view: NSView, _ name: String, to out: URL) throws {
        let size = view.bounds.size, scale = 3.0
        let rep = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale), bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ), name)
        rep.size = size
        view.cacheDisplay(in: view.bounds, to: rep)
        // The panels are slightly see-through and the blur behind them is not in the picture, so put them on white.
        if let pixels = rep.bitmapData {
            for i in stride(from: 0, to: rep.bytesPerRow * rep.pixelsHigh, by: 4) where pixels[i + 3] > 200 {
                let missing = 255 - pixels[i + 3]
                for channel in 0..<3 { pixels[i + channel] = pixels[i + channel] &+ min(missing, 255 - pixels[i + channel]) }
                pixels[i + 3] = 255
            }
        }
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: out.appendingPathComponent("\(name).png"))
        sizes[name] = [size.width, size.height]
    }

    private func image(_ name: String, in folder: URL) throws -> CGImage {
        let data = try Data(contentsOf: folder.appendingPathComponent("\(name).png"))
        return try XCTUnwrap(NSBitmapImageRep(data: data)?.cgImage)
    }

    private func png(_ image: CGImage) throws -> Data {
        try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
    }
}
