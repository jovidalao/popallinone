import AppKit
import CryptoKit
import SwiftUI
import Vision
import XCTest
@testable import PopAllInOneCore
@testable import PopAllInOneAgentWire
@testable import PopAllInOnePluginKit

/// Photographs the app's own windows for popallin.one, on a picture of a desk so that their glass is the real one. Not a
/// check: it runs only for `SITE_MEDIA=<folder> swift test --filter SiteMediaTests` (see web/tools/media/README.md), and
/// the settings and review windows flash on screen. XCTest's settings are throwaway ones, so nothing of the maintainer's shows.
final class SiteMediaTests: XCTestCase {
    private var open: [NSWindow] = []
    private let shots = DispatchGroup()
    private let media = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../web/public/media")

    @MainActor
    func testExportPanels() throws {
        guard let folder = ProcessInfo.processInfo.environment["SITE_MEDIA"] else { throw XCTSkip("Only for making website pictures") }
        let out = URL(fileURLWithPath: folder)
        NSApplication.shared.setActivationPolicy(.accessory)
        NSApplication.shared.applicationIconImage = NSImage(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Resources/AppIcon.png"))
        try readPoster(to: out)
        for lang in [ResolvedLanguage.english, .simplifiedChinese] {
            try PopLocalization.withLanguage(lang) { try export(lang == .english ? "en" : "zh", to: out) }
            waitForShots()
            for window in open { window.close() } // the settings window is made anew in the next language
            open = []
        }
    }

    /// The dictionary popup of macOS, opened by the app's own code. Once over white and once over black: the difference is
    /// what shows through, and stills.py cuts the popup out with it. It shows this Mac's dictionaries, so look at the picture.
    @MainActor
    func testExportLookUp() throws {
        guard let folder = ProcessInfo.processInfo.environment["SITE_MEDIA"] else { throw XCTSkip("Only for making website pictures") }
        NSApplication.shared.setActivationPolicy(.accessory)
        NSApplication.shared.appearance = NSAppearance(named: .aqua)
        defer { NSApplication.shared.appearance = nil }
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let desk = NSWindow(contentRect: CGRect(x: screen.frame.midX - 250, y: screen.frame.midY - 300, width: 500, height: 600), styleMask: .borderless, backing: .buffered, defer: false)
        desk.isReleasedWhenClosed = false
        desk.orderFrontRegardless()
        AppCoordinator.shared.showDictionaryOverlay("alpenglow", near: CGRect(x: desk.frame.midX - 1, y: desk.frame.maxY - 51, width: 2, height: 2))
        spin(1)
        // The entry comes from another process, and pictures leave it out of windows as high up as the app's.
        for window in NSApplication.shared.windows where window.isVisible { window.level = .floating }
        spin(3)
        for (name, color) in [("white", NSColor.white), ("black", .black)] {
            desk.backgroundColor = color
            desk.display()
            spin(0.5)
            // onScreenAboveWindow | includingWindow
            capture(desk.frame, on: screen, options: 2 | 8, desk, "lookup-\(name)", to: URL(fileURLWithPath: folder))
            waitForShots()
        }
        desk.close()
    }

    /// The guide's demos play in a loop: the pointer must end where it starts, and be on what it presses.
    @MainActor
    func testGuideDemosLoopWithoutAJump() {
        let width = SelectDemo.width
        XCTAssertEqual(SelectDemo.pointer(0, width: width), SelectDemo.pointer(SelectDemo.duration, width: width))
        XCTAssertEqual(BrushDemo.pointer(0), BrushDemo.pointer(BrushDemo.duration))
        let start = SelectDemo.pointer(1.4, width: width).x
        XCTAssertEqual(SelectDemo.pointer(2.2, width: width).x - start, width, accuracy: 0.01, "all of the sentence is selected")
        XCTAssertEqual([1.0, 2.5, 4.0].map { DemoTime.shown($0, 2, 3) }, [0, 1, 0])
    }

    /// The guide must name the list the way this version of System Settings does.
    func testPermissionIsNamedAsInSystemSettings() {
        func name(_ major: Int, _ minor: Int) -> String {
            PopLocalization.withLanguage(.english) { PermissionManager.accessibilityName(.init(majorVersion: major, minorVersion: minor, patchVersion: 0)) }
        }
        XCTAssertEqual([name(14, 0), name(26, 4)], ["Accessibility", "Accessibility"])
        XCTAssertEqual([name(27, 0), name(27, 2)], ["Device Control and Data Access", "Device Control and Data Access"])
        XCTAssertEqual([name(27, 3), name(28, 0)], ["System & App Protection Override", "System & App Protection Override"])
    }

    /// Every word on the poster with its box, so that the brush on the site picks up what the app would.
    private func readPoster(to out: URL) throws {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["en-US"]
        try VNImageRequestHandler(cgImage: image(media.appendingPathComponent("poster.webp"))).perform([request])
        let lines = (request.results ?? []).compactMap { line -> [[Any]]? in
            guard let best = line.topCandidates(1).first else { return nil }
            var words: [[Any]] = []
            best.string.enumerateSubstrings(in: best.string.startIndex..., options: .byWords) { word, range, _, _ in
                guard let word, let b = try? best.boundingBox(for: range)?.boundingBox else { return }
                words.append([word, round(b.minX * 1000), round((1 - b.maxY) * 1000), round(b.width * 1000), round(b.height * 1000)])
            }
            return words
        }
        try JSONSerialization.data(withJSONObject: lines).write(to: out.appendingPathComponent("poster.json"))
    }

    @MainActor
    private func export(_ lang: String, to out: URL) throws {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("SiteMedia-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: temp) }
        let settings = AppSettings(customDirectory: temp)
        settings.appLanguage = lang == "zh" ? .simplifiedChinese : .english
        settings.appearancePreset = .system
        AppSettings.shared.appLanguage = settings.appLanguage // the app's own windows read the shared settings

        // The panels the site rebuilds in HTML: photographed to compare against, see compare.mjs
        let foreign = L("明日は雨の予報なので、集合場所を駅の北口に変更します。", "We're moving the launch to Thursday so the team can finish the security review.")
        let translated = L("Rain is forecast tomorrow, so we'll meet at the north exit of the station instead.", "我们把发布改到周四，好让团队完成安全审查。")
        try panel(popup(foreign, source: .mouseSelection, settings: settings), "ref-bar-\(lang)", to: out)
        try panel(popup("3 * 248 + 56", source: .mouseSelection, settings: settings), "ref-smart-\(lang)", to: out)
        try panel(popup("MOTOR CARAVANS", source: .brushOCR, settings: settings), "ref-ocr-\(lang)", to: out)
        let payload = CapturePayload(source: .mouseSelection, text: foreign, sourceAppName: "Mail", anchorRectOnScreen: .zero, screenFrame: .zero)
        let vm = TranslationSessionViewModel(payload: payload, settings: settings)
        vm.setPreviewResult(translated: translated, detectedCode: lang == "zh" ? "en" : "ja", target: lang == "zh" ? .zhHans : .en)
        try panel(TranslationPopoverView(vm: vm, settings: settings, onClose: {}).frame(width: 440).padding(10), "ref-translate-\(lang)", to: out)
        let poster = try image(media.appendingPathComponent("poster.webp"))
        let volcano = try XCTUnwrap(poster.cropping(to: CGRect(x: 60, y: 190, width: 1140, height: 1000)))
        try card(volcano, "ref-shot-\(lang)", settings: settings, to: out)

        // Redaction: the regions the app finds in the order, and the card before and after
        let receipt = try image(out.appendingPathComponent("receipt-\(lang).png"))
        let regions = try SensitiveImageDetector.detectSensitiveRegions(in: receipt)
        XCTAssertEqual(regions.count, 3)
        let boxes = regions.map { r in [r.normalizedRect.minX, r.normalizedRect.minY, r.normalizedRect.width, r.normalizedRect.height].map { round($0 * 1000) / 10 } }
        try JSONEncoder().encode(boxes).write(to: out.appendingPathComponent("receipt-\(lang).json"))
        try card(receipt, "ref-receipt-\(lang)", settings: settings, to: out)
        let masked = try ImageAnnotationRenderer.render(
            baseImage: NSImage(cgImage: receipt, size: CGSize(width: receipt.width / 2, height: receipt.height / 2)),
            annotations: regions.map { NormalizedImageAnnotation(tool: .opaqueMask, normalizedRect: $0.normalizedRect) }
        )

        // Pictures shown as they are
        let ai = StreamingSessionViewModel(channelTitle: "Claude Code", trustBadge: .isolatedPureQA, payload: payload)
        ai.setStaticResult(L(
            "**The launch moves to Thursday.**\n\n- Why: the security review is not finished\n- What to do: move the announcement and tell support today",
            "**发布改到周四。**\n\n- 原因：安全审查还没做完\n- 要做的事：顺延公告，今天通知客服"
        ))
        try panel(StreamingResultPopoverView(vm: ai, settings: settings, onRequestKeyWindow: {}, onClose: {}).padding(10), "ai-\(lang)", margin: 40, to: out)

        let key = SymmetricKey(size: .bits256) // not the maintainer's Keychain
        let history = RecentCapturesStore(baseDirectory: temp.appendingPathComponent("History"), indexKeyProvider: { key })
        let samples: [(CaptureSource, String?, CGImage?, String, String, Double)] = [
            (.mouseSelection, "#1F6FF5", nil, "Figma", "com.figma.Desktop", 180_000),
            (.brushOCR, "kubectl rollout restart deployment/api -n staging", nil, L("Terminal", "终端"), "com.apple.Terminal", 90_000),
            (.mouseSelection, foreign, nil, L("Mail", "邮件"), "com.apple.mail", 9200),
            (.brushLasso, nil, masked, "Safari", "com.apple.Safari", 5400),
            (.brushOCR, "MOTOR CARAVANS\nCAMPFIRE PROGRAMS", nil, L("Preview", "预览"), "com.apple.Preview", 620),
            (.brushLasso, nil, volcano, L("Preview", "预览"), "com.apple.Preview", 60)
        ]
        for (source, text, picture, app, bundleID, ago) in samples {
            history.record(CapturePayload(
                timestamp: Date().addingTimeInterval(-ago), source: source, text: text, imageURL: picture.map { history.saveCGImage($0, prefix: "lasso") } ?? nil,
                imageSize: picture.map { CGSize(width: $0.width / 2, height: $0.height / 2) }, sourceBundleID: bundleID, sourceAppName: app, anchorRectOnScreen: .zero, screenFrame: .zero
            ))
        }
        try panel(CaptureHistoryBrowserView(store: history, settings: settings, chrome: .floating).frame(width: 820, height: 520).padding(10), "history-\(lang)", margin: 36, wait: 2.5, to: out)

        let plugin = try PluginPackageIO.parse(Data(contentsOf: out.appendingPathComponent("clean-link.paio")))
        PluginReviewWindowController.shared.presentReview(for: plugin, source: .directory)
        try window("review-\(lang)", to: out) { $0.delegate === PluginReviewWindowController.shared }
        PluginReviewWindowController.shared.closeActiveWindowForTesting()

        SettingsWindowController.shared.open(tab: SettingsWindowController.actionsTab)
        try window("settings-\(lang)", to: out) { $0.title == "PopAllInOne" }

        for step in OnboardingStep.allCases {
            let guide = OnboardingWindowController.makeWindow(OnboardingFlowView(settings: settings, permissions: .shared, step: step, moment: DemoLoop<EmptyView>.best, onFinish: {}))
            guide.isReleasedWhenClosed = false
            guide.orderFrontRegardless()
            try window("guide-\(step.rawValue)-\(lang)", to: out) { $0 === guide }
        }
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
    private func card(_ picture: CGImage, _ name: String, settings: AppSettings, to out: URL) throws {
        let size = CGSize(width: picture.width / 2, height: picture.height / 2)
        let payload = CapturePayload(source: .brushLasso, imageSize: size, anchorRectOnScreen: .zero, screenFrame: .zero)
        try panel(TopImageFloatingCardView(
            payload: payload, nsImage: NSImage(cgImage: picture, size: size), stackIndex: 0, stackCount: 1,
            actions: AppCoordinator.shared.buildOrderedActions(for: payload, using: settings), aiRoutes: [], settings: settings,
            onNavigateStack: { _ in }, onPinToDesktop: {}, onExplicitClose: {}, onTriggerAction: { _ in }, onTriggerAIRoute: { _ in }
        ).fixedSize(), name, wait: 3, to: out)
    }

    /// A floating panel, in the same kind of borderless window the app uses.
    @MainActor
    private func panel<V: View>(_ content: V, _ name: String, margin: Double = 0, wait: Double = 0.4, to out: URL) throws {
        let view = NSHostingView(rootView: content)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: view.fittingSize), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.contentView = view
        try photograph(window, name, margin: margin, wait: wait, to: out)
    }

    @MainActor
    private func window(_ name: String, to out: URL, where isIt: (NSWindow) -> Bool) throws {
        let window = try XCTUnwrap(NSApp.windows.last { $0.isVisible && isIt($0) }, name)
        try photograph(window, name, margin: 48, wait: 0.8, to: out)
    }

    @MainActor
    private func spin(_ seconds: Double) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }

    @MainActor
    private func waitForShots() {
        let end = Date().addingTimeInterval(120)
        while shots.wait(timeout: .now()) == .timedOut, Date() < end { spin(0.2) }
    }

    /// What the window server draws, at full resolution: the window over the desk picture, with its glass and shadow. Only
    /// this process's own two windows are in the shot, which needs no Screen Recording permission. The call is looked up
    /// by name because the SDK marks it as deprecated, and warnings fail the build.
    @MainActor
    private func photograph(_ window: NSWindow, _ name: String, margin: Double, wait: Double, to out: URL) throws {
        let screen = try XCTUnwrap(NSScreen.screens.first)
        window.appearance = NSAppearance(named: .aqua)
        // Under the wallpaper: nobody sees the pair, but the window server still draws the glass.
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) - 10)
        spin(0.3) // a hosting controller sizes its window on the next turn of the run loop
        window.setFrameOrigin(CGPoint(x: screen.frame.midX - window.frame.width / 2, y: screen.frame.midY - window.frame.height / 2))
        let frame = window.frame.insetBy(dx: -margin, dy: -margin).integral
        let desk = NSWindow(contentRect: frame.insetBy(dx: -400, dy: -400), styleMask: .borderless, backing: .buffered, defer: false)
        desk.isReleasedWhenClosed = false
        desk.level = window.level
        desk.contentView?.wantsLayer = true
        let picture = CALayer()
        picture.frame = CGRect(x: 400, y: 400, width: frame.width, height: frame.height)
        picture.contents = try image(media.appendingPathComponent("desk.webp"))
        picture.contentsGravity = .resizeAspectFill
        picture.masksToBounds = true
        desk.contentView?.layer?.addSublayer(picture)
        desk.orderFrontRegardless()
        desk.setFrame(frame.insetBy(dx: -400, dy: -400), display: true)
        window.orderFrontRegardless()
        spin(wait)
        open += [window, desk]
        capture(frame, on: screen, options: 4 | 8, window, name, to: out) // onScreenBelowWindow | includingWindow
        spin(0.3)
    }

    /// The capture service can take half a minute to answer, so this only asks; `shots` tells when all are there.
    @MainActor
    private func capture(_ frame: CGRect, on screen: NSScreen, options: UInt32, _ window: NSWindow, _ name: String, to out: URL) {
        typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        let capture = unsafeBitCast(dlsym(dlopen(nil, RTLD_NOW), "CGWindowListCreateImage"), to: Capture.self)
        let area = CGRect(x: frame.minX, y: screen.frame.height - frame.maxY, width: frame.width, height: frame.height)
        let number = UInt32(window.windowNumber), file = out.appendingPathComponent("\(name).png")
        DispatchQueue.global().async(group: shots) {
            guard let shot = capture(area, options, number, 8)?.takeRetainedValue() else { return print("no picture: \(name)") } // bestResolution
            try? NSBitmapImageRep(cgImage: shot).representation(using: .png, properties: [:])?.write(to: file)
        }
    }

    private func image(_ url: URL) throws -> CGImage {
        try XCTUnwrap(NSBitmapImageRep(data: Data(contentsOf: url))?.cgImage, url.lastPathComponent)
    }
}
