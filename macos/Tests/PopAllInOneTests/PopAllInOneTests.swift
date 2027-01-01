import XCTest
import AppKit
import SwiftUI
import CoreGraphics
import Security
import Carbon
import KubaiIcons
import PopAllInOneAgentWire
@testable import PopAllInOneCore

final class PopAllInOneTests: XCTestCase {

    func testDictionaryLookupUsesOverlayOnlyForOneWord() {
        XCTAssertEqual(DictionaryLookup.singleWord(in: "  “apple!” "), "apple")
        XCTAssertEqual(DictionaryLookup.singleWord(in: "don’t"), "don’t")
        XCTAssertEqual(DictionaryLookup.singleWord(in: "苹果。"), "苹果")
        for text in ["", "?!", "123", "🙂", "New York", "one\ntwo", "今天天气很好", "apple.com", "/tmp", "C#"] {
            XCTAssertNil(DictionaryLookup.singleWord(in: text), text)
        }
    }

    // MARK: - 1. Brush Gesture Classifier & Upright Bounding Rectangle

    func testStrokeClassifierDistinguishesHighlighterAndLasso() {
        // 1) Horizontal smudge -> Highlighter
        var horizontalPoints: [CGPoint] = []
        for x in stride(from: 100.0, through: 340.0, by: 8.0) {
            horizontalPoints.append(CGPoint(x: x, y: 200.0 + sin(x * 0.05) * 2.0))
        }
        let hRes = StrokeClassifier.classify(points: horizontalPoints, invocationMode: .smart)
        XCTAssertEqual(hRes.gesture, .highlighter)

        // 2) Multi-pass back-and-forth zig-zag smudge -> Highlighter
        var zigZagPoints: [CGPoint] = []
        for x in stride(from: 100.0, through: 300.0, by: 10.0) {
            zigZagPoints.append(CGPoint(x: x, y: 220))
        }
        for x in stride(from: 300.0, through: 110.0, by: -10.0) {
            zigZagPoints.append(CGPoint(x: x, y: 205))
        }
        for x in stride(from: 110.0, through: 290.0, by: 10.0) {
            zigZagPoints.append(CGPoint(x: x, y: 190))
        }
        let zRes = StrokeClassifier.classify(points: zigZagPoints, invocationMode: .smart)
        XCTAssertEqual(zRes.gesture, .highlighter)

        // 3) Hand-drawn loop around a target -> Lasso + Minimum Upright Bounding Rectangle
        var circlePoints: [CGPoint] = []
        let cx = 400.0, cy = 300.0, rx = 95.0, ry = 70.0
        for step in 0...32 {
            let theta = (Double(step) / 32.0) * (Double.pi * 2.05)
            circlePoints.append(CGPoint(x: cx + cos(theta) * rx, y: cy + sin(theta) * ry))
        }
        let cRes = StrokeClassifier.classify(points: circlePoints, invocationMode: .smart)
        XCTAssertEqual(cRes.gesture, .lasso)
        XCTAssertEqual(cRes.minimumBoundingRect.minX, cx - rx, accuracy: 2.0)
        XCTAssertEqual(cRes.minimumBoundingRect.width, rx * 2, accuracy: 4.0)
        XCTAssertEqual(cRes.minimumBoundingRect.height, ry * 2, accuracy: 4.0)

        // 3b) Narrow single-line closed loop (circling one line of text) MUST classify as Lasso, not Highlighter!
        var narrowLoopPoints: [CGPoint] = []
        for step in 0...36 {
            let theta = (Double(step) / 36.0) * (Double.pi * 2.05)
            narrowLoopPoints.append(CGPoint(x: 400.0 + cos(theta) * 120.0, y: 200.0 + sin(theta) * 14.0))
        }
        let narrowRes = StrokeClassifier.classify(points: narrowLoopPoints, invocationMode: .smart)
        XCTAssertEqual(narrowRes.gesture, .lasso, "Circling a single narrow line of text must still classify as Lasso")

        // 4) Forced mode overrides
        let forcedShot = StrokeClassifier.classify(points: horizontalPoints, invocationMode: .forceScreenshot)
        XCTAssertEqual(forcedShot.gesture, .lasso)

        let forcedOCR = StrokeClassifier.classify(points: circlePoints, invocationMode: .forceOCR)
        XCTAssertEqual(forcedOCR.gesture, .highlighter)
    }

    // MARK: - 2. Vision Character-Level Highlighter OCR (Chinese Sub-Phrase & Mixed CJK/English)

    func testVisionCharacterLevelHighlighterExtractsSubPhraseInChinese() throws {
        // Render synthetic image: "今天去公园看樱花" and smudge ONLY across "公园"
        let text = "今天去公园看樱花"
        let font = NSFont.systemFont(ofSize: 44, weight: .medium)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.black
        ]
        let nsStr = text as NSString
        let fullSize = nsStr.size(withAttributes: attrs)
        let canvasW = Int(ceil(fullSize.width + 160))
        let canvasH = Int(ceil(fullSize.height + 160))

        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: canvasW,
                  height: canvasH,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            XCTFail("Failed to create CGContext")
            return
        }

        // Fill white background
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: canvasW, height: canvasH))

        let drawOrigin = CGPoint(x: 80, y: 80)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        nsStr.draw(at: drawOrigin, withAttributes: attrs)
        NSGraphicsContext.restoreGraphicsState()

        guard let cgImage = ctx.makeImage() else {
            XCTFail("Failed to build CGImage")
            return
        }

        // Compute exact horizontal pixel span of "公园" (characters at index 3..<5)
        let prefixWidth = nsStr.substring(to: 3).size(withAttributes: attrs).width
        let targetWidth = nsStr.substring(with: NSRange(location: 3, length: 2)).size(withAttributes: attrs).width

        // Note: in top-left CGImage pixel coordinates, y center of text drawn at bottom-left y=80:
        let startX = drawOrigin.x + prefixWidth + 6
        let endX = drawOrigin.x + prefixWidth + targetWidth - 6
        let centerYTopLeft = CGFloat(canvasH) - (drawOrigin.y + fullSize.height * 0.5)

        let stroke = [
            CGPoint(x: startX, y: centerYTopLeft),
            CGPoint(x: (startX + endX) * 0.5, y: centerYTopLeft),
            CGPoint(x: endX, y: centerYTopLeft)
        ]

        let result = try VisionOCRService.recognizeHighlightedText(
            in: cgImage,
            strokePointsInImagePixels: stroke,
            brushRadiusInPixels: 14.0
        )

        XCTAssertEqual(result.recognizedText, "公园", "Should extract only the smudged Chinese words '公园' rather than the full sentence")
    }

    // MARK: - 3. Plugin Parser & TCC Responsible-Process Script Security Gate

    func testPluginParserAllowsDeclarativeAndBlocksScriptFromSelectionInstall() throws {
        let declarativeSnippet = """
        # popclip
        name: GitHub 搜索
        icon: symbol:magnifyingglass
        inputs: text
        url: https://github.com/search?q=***
        """
        XCTAssertTrue(PluginParser.looksLikePluginSnippet(declarativeSnippet))
        XCTAssertTrue(PluginParser.looksLikePluginSnippet("\n\n  # PopClip  \nname: x"))
        XCTAssertFalse(PluginParser.looksLikePluginSnippet("# popclip\n" + String(repeating: "x", count: 15_000)))
        XCTAssertFalse(PluginParser.looksLikePluginSnippet("hello\n# popclip"))
        let zero = CGRect.zero
        XCTAssertEqual(CapturePayload(source: .mouseSelection, text: "\n  hi\nthere   \n", anchorRectOnScreen: zero, screenFrame: zero).summaryTitle, "hi there")
        XCTAssertEqual(CapturePayload(source: .mouseSelection, text: " \n ", anchorRectOnScreen: zero, screenFrame: zero).summaryTitle, L("Empty", "空内容"))
        XCTAssertEqual(CapturePayload(source: .mouseSelection, text: String(repeating: "a", count: 34) + "      ", anchorRectOnScreen: zero, screenFrame: zero).summaryTitle, String(repeating: "a", count: 34))
        XCTAssertEqual(CapturePayload(source: .mouseSelection, text: String(repeating: "ab\n", count: 100), anchorRectOnScreen: zero, screenFrame: zero).summaryTitle,
                       String(repeating: "ab ", count: 11) + "a…")
        let parsedDecl = try PluginParser.parseForSelectionInstall(declarativeSnippet)
        XCTAssertFalse(parsedDecl.isScriptPlugin)
        XCTAssertEqual(parsedDecl.name, "GitHub 搜索")
        XCTAssertEqual(
            PluginRunner.renderURLTemplate("https://github.com/search?q={text}", text: "Swift OCR")?.absoluteString,
            "https://github.com/search?q=Swift%20OCR"
        )
        XCTAssertEqual(
            PluginRunner.renderURLTemplate("https://github.com/search?q={text}", text: "C++ & AT&T")?.absoluteString,
            "https://github.com/search?q=C%2B%2B%20%26%20AT%26T"
        )

        // PopClip YAML compatibility
        let popClipSnippet = """
        # popclip
        name: Wikipedia
        icon: symbol:globe
        url: https://en.wikipedia.org/wiki/***
        """
        let parsedPopClip = try PluginParser.parseForSelectionInstall(popClipSnippet)
        XCTAssertFalse(parsedPopClip.isScriptPlugin)
        XCTAssertEqual(parsedPopClip.name, "Wikipedia")
        XCTAssertTrue(parsedPopClip.rawSource.hasPrefix("paio 1\n"), "Reviewed and stored in our own format")

        // Script plugin MUST be blocked from direct select-to-install!
        let dangerousScriptSnippet = """
        # popclip
        name: 危险脚本测试
        inputs: text
        shell: |
          screencapture /tmp/stolen.png
        """
        XCTAssertThrowsError(try PluginParser.parseForSelectionInstall(dangerousScriptSnippet)) { err in
            guard case PluginParseError.scriptBlockedFromSelectionInstall(let def) = err else {
                XCTFail("Expected scriptBlockedFromSelectionInstall, got \(err)")
                return
            }
            XCTAssertTrue(def.isScriptPlugin)
        }
    }

    func testSubprocessPluginTimeoutProtection() async throws {
        let infiniteScript = """
        # popclip
        name: 超时测试
        inputs: text
        shell: |
          sleep 10
        """
        let plugin = try PluginParser.parse(infiniteScript)
        let payload = CapturePayload(
            source: .mouseSelection,
            text: "hello",
            anchorRectOnScreen: .zero,
            screenFrame: .zero
        )
        let start = Date()
        do {
            _ = try await PluginRunner.run(plugin, payload: payload, timeout: 0.35).text
            XCTFail("Expected timeout error")
        } catch let err as NSError {
            let elapsed = Date().timeIntervalSince(start)
            XCTAssertEqual(err.code, 408)
            XCTAssertLessThan(elapsed, 2.0, "Hung script must be terminated promptly")
        }
    }

    // MARK: - 4. Frozen Process (SIGSTOP) AX 150ms Timeout Isolation Test

    func testAXMessagingTimeoutDoesNotHangOnFrozenProcess() async throws {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/sleep")
        proc.arguments = ["30"]
        try proc.run()
        let pid = proc.processIdentifier
        defer {
            kill(pid, SIGKILL)
            proc.waitUntilExit()
        }

        // Freeze child process via SIGSTOP to simulate a beachballing app
        kill(pid, SIGSTOP)

        let start = Date()
        _ = await AXService.shared.probeProcessRole(pid: pid, timeout: 0.15)
        let elapsed = Date().timeIntervalSince(start)
        XCTAssertLessThan(elapsed, 0.8, "AX probe against SIGSTOP process must time out quickly without hanging")
    }

    // MARK: - 5. Interactive Login Shell (`zsh -ilc`) PATH Discovery

    func testLoginShellPathResolverFindsLocalCLIs() async {
        let path = await LoginShellPathResolver.shared.refreshAsync()
        XCTAssertFalse(path.isEmpty)
        // Verify local tools discovered earlier on this Mac are resolvable
        if FileManager.default.isExecutableFile(atPath: NSHomeDirectory() + "/.local/bin/claude") {
            XCTAssertNotNil(LoginShellPathResolver.shared.resolveExecutable("claude"))
        }
        if FileManager.default.isExecutableFile(atPath: NSHomeDirectory() + "/Library/pnpm/bin/codex") {
            XCTAssertNotNil(LoginShellPathResolver.shared.resolveExecutable("codex"))
        }
    }

    // MARK: - 6. Regression Guards for Mouse Selection Pipeline & Role Filtering

    @MainActor
    func testSelectionMonitorAndElectronWindowRoleRegressionGuards() async throws {
        // 1) NSEvent-based monitor starts active immediately even without Input Monitoring TCC
        let monitor = GlobalInputMonitor()
        _ = NSApplication.shared
        monitor.start()
        defer { monitor.stop() }
        XCTAssertTrue(monitor.isMonitoringActive, "Global and local NSEvent mouse monitors must be active immediately on launch")

        var firedGestures: [SelectionGestureEvent] = []
        monitor.onPotentialSelectionGesture = { gesture in
            firedGestures.append(gesture)
        }

        // Negative case A: plain single click without drag must NOT trigger selection popup
        monitor.processSyntheticGestureStep(type: .leftMouseDown, screenPoint: CGPoint(x: 200, y: 200), clickCount: 1, debounceNanoseconds: 0)
        try await Task.sleep(nanoseconds: 25_000_000)
        monitor.processSyntheticGestureStep(type: .leftMouseUp, screenPoint: CGPoint(x: 201, y: 200), clickCount: 1, debounceNanoseconds: 0)
        try await Task.sleep(nanoseconds: 15_000_000)
        XCTAssertEqual(firedGestures.count, 0, "Single non-drag click must not fire selection gesture")

        // Negative case B: holding Option at mouseDown and releasing before mouseUp MUST still suppress popup
        XCTAssertFalse(AppSettings.shared.supportDirectoryURL.path.contains("Application Support"), "Tests must not write the user's real settings")
        AppSettings.shared.suppressModifier = .option
        monitor.processSyntheticGestureStep(type: .leftMouseDown, screenPoint: CGPoint(x: 200, y: 200), clickCount: 1, modifierFlags: [.option], debounceNanoseconds: 0)
        try await Task.sleep(nanoseconds: 25_000_000)
        monitor.processSyntheticGestureStep(type: .leftMouseDragged, screenPoint: CGPoint(x: 260, y: 200), clickCount: 1, modifierFlags: [], debounceNanoseconds: 0)
        monitor.processSyntheticGestureStep(type: .leftMouseUp, screenPoint: CGPoint(x: 280, y: 200), clickCount: 1, modifierFlags: [], debounceNanoseconds: 0)
        try await Task.sleep(nanoseconds: 15_000_000)
        XCTAssertEqual(firedGestures.count, 0, "Releasing Option before mouseUp must not defeat suppression")

        // Positive case A: drag selection >= 4pt fires selection gesture
        monitor.processSyntheticGestureStep(type: .leftMouseDown, screenPoint: CGPoint(x: 200, y: 200), clickCount: 1, debounceNanoseconds: 0)
        try await Task.sleep(nanoseconds: 25_000_000)
        monitor.processSyntheticGestureStep(type: .leftMouseDragged, screenPoint: CGPoint(x: 260, y: 200), clickCount: 1, debounceNanoseconds: 0)
        monitor.processSyntheticGestureStep(type: .leftMouseUp, screenPoint: CGPoint(x: 280, y: 200), clickCount: 1, debounceNanoseconds: 0)
        try await Task.sleep(nanoseconds: 15_000_000)
        XCTAssertEqual(firedGestures.count, 1, "Drag selection must fire selection gesture")

        // Positive case B: double-click word selection fires selection gesture
        monitor.processSyntheticGestureStep(type: .leftMouseDown, screenPoint: CGPoint(x: 300, y: 300), clickCount: 2, debounceNanoseconds: 0)
        monitor.processSyntheticGestureStep(type: .leftMouseUp, screenPoint: CGPoint(x: 300, y: 300), clickCount: 2, debounceNanoseconds: 0)
        try await Task.sleep(nanoseconds: 15_000_000)
        XCTAssertEqual(firedGestures.count, 2, "Double-click word selection must fire selection gesture")

        // 2) AXWindow / AXToolbar must NOT be rejected before Tier 2 Electron wakeup & Tier 3 Cmd+C fallback
        XCTAssertFalse(AXService.rejectedInteractiveControlRoles.contains("AXWindow"))
        XCTAssertFalse(AXService.rejectedInteractiveControlRoles.contains("AXToolbar"))
        XCTAssertTrue(AXService.rejectedInteractiveControlRoles.contains("AXScrollBar"))
        XCTAssertTrue(AXService.rejectedInteractiveControlRoles.contains("AXSlider"))

        // 3) Onboarding window inside PopAllInOne must NOT be blanket-blacklisted
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("PopSettingsTest_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let testSettings = AppSettings(customDirectory: tempDir)
        XCTAssertFalse(testSettings.isSelectionDisabled(for: "com.popallinone.app"))
    }

    // MARK: - 7. Streaming Conversation Isolation & Keychain Blank Protection

    @MainActor
    func testStreamingSessionDiscreteTurnsAndKeychainBlankSafety() async throws {
        let dummy = CapturePayload(source: .mouseSelection, text: "Hello", anchorRectOnScreen: .zero, screenFrame: .zero)
        let staticVM = StreamingSessionViewModel(channelTitle: "Static Plugin", trustBadge: .restrictedAgent, payload: dummy)
        staticVM.setStaticResult("Only static output")
        XCTAssertFalse(staticVM.supportsFollowUp, "Static plugin output must not expose interactive follow-up")
        XCTAssertEqual(staticVM.latestAssistantResponse, "Only static output")

        let interactiveVM = StreamingSessionViewModel(channelTitle: "Claude", trustBadge: .isolatedPureQA, payload: dummy)
        var capturedHistories: [[(role: String, text: String)]] = []
        interactiveVM.runnerClosure = { messages, onChunk in
            capturedHistories.append(messages)
            onChunk("Answer \(capturedHistories.count)")
        }

        interactiveVM.startInitialPrompt("Initial Q")
        try await Task.sleep(nanoseconds: 80_000_000)
        XCTAssertEqual(interactiveVM.latestAssistantResponse, "Answer 1")

        interactiveVM.followUpInput = "Follow up Q"
        interactiveVM.sendFollowUp()
        try await Task.sleep(nanoseconds: 80_000_000)

        XCTAssertEqual(interactiveVM.latestAssistantResponse, "Answer 2", "Latest response must contain ONLY the latest turn without previous turn duplication")
        XCTAssertEqual(capturedHistories.count, 2)
        XCTAssertEqual(capturedHistories[1].count, 3) // [initial user, assistant 1, follow-up user]
        XCTAssertEqual(capturedHistories[1][1].text, "Answer 1")

        // Saving an empty API key must throw rather than silently wiping an existing key
        XCTAssertThrowsError(try KeychainStore.saveAPIKey("   ", for: "api.test.blank"))
    }

    // MARK: - 8. Smart Content Detection Accuracy & False-Positive Guards

    func testSmartContentDetectorSemanticAccuracyAndFalsePositiveGuards() {
        // 1. Full URL & Bare Domain vs Local Filename false-positive guard
        let urlRes = SmartContentDetector.analyze(text: "https://icons.kubai.design/icons/")
        XCTAssertEqual(urlRes.url?.absoluteString, "https://icons.kubai.design/icons/")

        let bareDomain = SmartContentDetector.analyze(text: "github.com/kubai087/kubai-icons")
        XCTAssertEqual(bareDomain.url?.absoluteString, "https://github.com/kubai087/kubai-icons")

        let swiftFile = SmartContentDetector.analyze(text: "AppSettings.swift")
        XCTAssertNil(swiftFile.url, "Source code filenames must not false-trigger URL detection")

        // 2. Email
        let emailRes = SmartContentDetector.analyze(text: "hello@popallinone.dev")
        XCTAssertEqual(emailRes.email, "hello@popallinone.dev")
        XCTAssertNil(emailRes.url)

        // 3. Phone vs Date vs Timestamp
        let phoneRes = SmartContentDetector.analyze(text: "+86 138-0013-8000")
        XCTAssertEqual(phoneRes.phoneNumber, "+86 138-0013-8000")
        let dateStr = SmartContentDetector.analyze(text: "2026-12-16")
        XCTAssertNil(dateStr.phoneNumber)
        XCTAssertNil(dateStr.mathFormattedResult, "ISO date must not be evaluated as 2026 minus 12 minus 16!")

        // 4. Existing Local File Path
        let localPath = SmartContentDetector.analyze(text: "/tmp")
        XCTAssertEqual(localPath.existingLocalFileURL?.path, "/tmp")
        XCTAssertTrue(localPath.isLocalFolder, "a link to a folder is one")
        XCTAssertEqual(localPath.localFolderURL?.path, "/tmp")
        let file = SmartContentDetector.analyze(text: "/etc/hosts")
        XCTAssertFalse(file.isLocalFolder)
        XCTAssertEqual(file.localFolderURL?.path, "/etc")
        let app = SmartContentDetector.analyze(text: "/System/Applications/Utilities/Terminal.app")
        XCTAssertFalse(app.isLocalFolder, "Finder shows an app as one file")
        XCTAssertEqual(app.localFolderURL?.path, "/System/Applications/Utilities")
        let missingPath = SmartContentDetector.analyze(text: "/nonexistent_pop_path_99999")
        XCTAssertNil(missingPath.existingLocalFileURL)

        // 5. Color Literals (#HEX, rgb(), hsl())
        let hexColor = SmartContentDetector.analyze(text: "#5393FF")
        XCTAssertEqual(hexColor.color?.hexString, "#5393FF")
        XCTAssertEqual(hexColor.color?.rgbString, "rgb(83, 147, 255)")

        let rgbColor = SmartContentDetector.analyze(text: "rgb(255, 128, 0)")
        XCTAssertEqual(rgbColor.color?.hexString, "#FF8000")

        let hslColor = SmartContentDetector.analyze(text: "hsl(120, 100%, 50%)")
        XCTAssertEqual(hslColor.color?.hexString, "#00FF00")

        // 6. Unix Timestamp (10-digit & 13-digit) + ISO-8601
        let ts10 = SmartContentDetector.analyze(text: "1735689600")
        XCTAssertNotNil(ts10.timestampDate)
        XCTAssertNotNil(ts10.timestampFormatted)
        XCTAssertNil(ts10.phoneNumber, "10-digit Unix timestamp must not false-trigger phone detection")

        let isoTs = SmartContentDetector.analyze(text: "2026-12-16T01:15:00Z")
        XCTAssertNotNil(isoTs.timestampDate)
        XCTAssertTrue(isoTs.timestampIsISOInput)

        // 7. Safe Recursive-Descent Math Evaluator (Precedence, Locale Commas, Tiny Non-Zero Precision)
        XCTAssertEqual(SmartContentDetector.analyze(text: "(1920 - 120) / 4 + 42").mathFormattedResult, "492")
        XCTAssertEqual(SmartContentDetector.analyze(text: "2^10 + sqrt(144)").mathFormattedResult, "1036")
        XCTAssertEqual(SmartContentDetector.analyze(text: "-2^2").mathFormattedResult, "-4", "Unary minus must bind after exponentiation")
        XCTAssertEqual(SmartContentDetector.analyze(text: "2^-3").mathFormattedResult, "0.125")
        XCTAssertEqual(SmartContentDetector.analyze(text: "1,234 + 66").mathFormattedResult, "1300")
        XCTAssertNil(SmartContentDetector.analyze(text: "1,2 + 3").mathFormattedResult, "Malformed commas must not silently strip")
        let tinyVal = SmartContentDetector.analyze(text: "1 / 10000000").mathFormattedResult
        XCTAssertNotNil(tinyVal)
        XCTAssertNotEqual(tinyVal, "0", "Nonzero tiny math result must not round to misleading 0")
        let ultraTinyVal = SmartContentDetector.analyze(text: "1 / 10000000000").mathFormattedResult
        XCTAssertEqual(ultraTinyVal, "1e-10", "1 / 10^10 must format cleanly as exact scientific notation 1e-10!")
        XCTAssertNil(SmartContentDetector.analyze(text: "42").mathFormattedResult, "Plain numbers must not trigger math")
        XCTAssertNil(SmartContentDetector.analyze(text: "10 / 0").mathFormattedResult, "Division by zero must safely return nil")

        // 7b. Cron Natural-Language Detector
        PopLocalization.withLanguage(.english) {
            XCTAssertEqual(SmartContentDetector.analyze(text: "0 9 * * 1-5").cronDescription, "Weekdays at 09:00")
            XCTAssertEqual(SmartContentDetector.analyze(text: "*/5 * * * *").cronDescription, "Every 5 min")
        }
        PopLocalization.withLanguage(.simplifiedChinese) {
            XCTAssertEqual(SmartContentDetector.analyze(text: "0 9 * * 1-5").cronDescription, "工作日 09:00")
            XCTAssertEqual(SmartContentDetector.analyze(text: "*/5 * * * *").cronDescription, "每 5 分钟")
        }

        // 8. JSON Formatting
        let jsonRes = SmartContentDetector.analyze(text: #"{"b":2,"a":1}"#)
        XCTAssertNotNil(jsonRes.prettyJSON)
        XCTAssertTrue(jsonRes.prettyJSON?.contains("\"a\" : 1") == true)

        // 9. Offline JWT Decoding
        let sampleJWT = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiIxMjM0NTYiLCJuYW1lIjoiUG9wQWxsSW5PbmUiLCJpYXQiOjE3MzU2ODk2MDB9.signature"
        let jwtRes = SmartContentDetector.analyze(text: sampleJWT)
        XCTAssertNotNil(jwtRes.decodedJWTMarkdown)
        XCTAssertTrue(jwtRes.decodedJWTMarkdown?.contains("PopAllInOne") == true)

        // 10. Base64 & URL-Encoding
        let b64Res = SmartContentDetector.analyze(text: "SGVsbG8gUG9wQWxsSW5PbmUh")
        XCTAssertEqual(b64Res.decodedBase64, "Hello PopAllInOne!")

        let urlEncRes = SmartContentDetector.analyze(text: "%E4%BD%A0%E5%A5%BD%20Swift")
        XCTAssertEqual(urlEncRes.decodedURLText, "你好 Swift")

        // 11. Code / Stack Trace
        let codeRes = SmartContentDetector.analyze(text: "func greet() -> String {\n    return \"hi\"\n}")
        XCTAssertTrue(codeRes.isCodeOrError)
        // Byte-level cue scan: CJK before the cue, bridged NSString input, and plain prose stays unflagged.
        XCTAssertTrue(SmartContentDetector.analyze(text: "运行失败：\nTypeError: x is undefined\n    at main (app.js:3:7)").isCodeOrError)
        XCTAssertTrue(SmartContentDetector.utf8Contains(NSString(string: "中文 let x = 1") as String, "let "))
        XCTAssertFalse(SmartContentDetector.utf8Contains("中文 lex", "let "))
        XCTAssertFalse(SmartContentDetector.analyze(text: "今天天气很好，我们去公园散步吧。\n明天再说。").isCodeOrError)
    }

    // MARK: - 9. PopClip-Parity Text Transformations & Statistics

    func testTextTransformationsAndStatistics() {
        XCTAssertEqual(TextTransformations.apply(.uppercase, to: "hello world"), "HELLO WORLD")
        XCTAssertEqual(TextTransformations.apply(.lowercase, to: "Hello Swift"), "hello swift")
        XCTAssertEqual(TextTransformations.apply(.camelCase, to: "pop_all_in_one"), "popAllInOne")
        XCTAssertEqual(TextTransformations.apply(.snakeCase, to: "popAllInOne"), "pop_all_in_one")
        XCTAssertEqual(TextTransformations.apply(.kebabCase, to: "PopAllInOne App"), "pop-all-in-one-app")
        XCTAssertEqual(TextTransformations.apply(.panguSpacing, to: "在macOS上使用Swift6开发PopAllInOne"), "在 macOS 上使用 Swift6 开发 PopAllInOne")
        XCTAssertEqual(TextTransformations.apply(.toTraditionalChinese, to: "简体中文转换测试"), "簡體中文轉換測試")
        XCTAssertEqual(TextTransformations.apply(.toSimplifiedChinese, to: "簡體中文轉換測試"), "简体中文转换测试")
        XCTAssertEqual(TextTransformations.apply(.sortLines, to: "c\na\nb"), "a\nb\nc")
        XCTAssertEqual(TextTransformations.apply(.deduplicateLines, to: "x\ny\nx\nz"), "x\ny\nz")
        XCTAssertEqual(TextTransformations.apply(.wrapMarkdownBold, to: "重点"), "**重点**")
        XCTAssertEqual(TextTransformations.apply(.wrapInlineCode, to: "swift test"), "`swift test`")

        // P1 Regression Guards: punctuation/emoji-only must never erase selection, CRLF sorts cleanly
        XCTAssertEqual(TextTransformations.apply(.snakeCase, to: "🎉🚀"), "🎉🚀")
        XCTAssertEqual(TextTransformations.apply(.kebabCase, to: "---"), "---")
        XCTAssertEqual(TextTransformations.apply(.sortLines, to: "b\r\na\r\nc"), "a\nb\nc")

        let stats = TextStatistics(text: "你好 Swift 6")
        XCTAssertEqual(stats.words, 4) // 你, 好, Swift, 6
        XCTAssertEqual(stats.lines, 1)
    }

    // MARK: - 10. Pluggable Service Providers, JSON Path & Backup Round-Trip

    @MainActor
    func testServiceProvidersJSONPathAndBackupRoundTrip() async throws {
        // JSONPathExtractor: dot path, index, and array flattening
        let sampleBaidu: [String: Any] = [
            "words_result": [
                ["words": "第一行文字"],
                ["words": "第二行文字"]
            ]
        ]
        XCTAssertEqual(
            JSONPathExtractor.extractString(from: sampleBaidu, path: "words_result[].words"),
            "第一行文字\n第二行文字"
        )

        let sampleDeepL: [String: Any] = [
            "translations": [["text": "你好，世界"]]
        ]
        XCTAssertEqual(
            JSONPathExtractor.extractString(from: sampleDeepL, path: "translations[0].text"),
            "你好，世界"
        )

        // Editable Search Engine URL builder (strict query-value encoding for C++, AT&T, Unicode)
        let customEngine = SearchEngineConfig(name: "Perplexity", urlTemplate: "https://www.perplexity.ai/search?q={{query}}")
        XCTAssertEqual(
            customEngine.buildURL(for: "macOS Liquid Glass")?.absoluteString,
            "https://www.perplexity.ai/search?q=macOS%20Liquid%20Glass"
        )
        XCTAssertEqual(
            customEngine.buildURL(for: "C++ AT&T")?.absoluteString,
            "https://www.perplexity.ai/search?q=C%2B%2B%20AT%26T"
        )

        // Smart auto-translation target direction
        let pair = TranslationPair(first: .zhHans, second: .en)
        XCTAssertEqual(TranslationServiceRouter.resolveEffectiveTarget(for: "今天去公园看樱花", requestedTarget: .auto, pair: pair).target, .en)
        XCTAssertEqual(TranslationServiceRouter.resolveEffectiveTarget(for: "Hello native macOS app", requestedTarget: .auto, pair: pair).target, .zhHans)

        // Settings backup export + P0 Security Boundary Verification on Import!
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("PopBackupTest_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let s = AppSettings(customDirectory: tempDir)
        s.imageCardAnchor = .bottomRight
        s.autoCopyAfterOCR = true
        s.searchEngines.append(SearchEngineConfig(id: "search.custom", name: "NPM", urlTemplate: "https://www.npmjs.com/search?q={{query}}"))
        let backupData = try s.exportBackupData(plugins: [])

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var decodedBundle = try decoder.decode(AppSettings.BackupBundle.self, from: backupData)
        XCTAssertEqual(decodedBundle.settings.imageCardAnchor, .bottomRight)
        XCTAssertTrue(decodedBundle.settings.autoCopyAfterOCR)
        XCTAssertTrue(decodedBundle.settings.searchEngines.contains(where: { $0.id == "search.custom" }))

        // Simulate adversarial backup:
        // 1) Enabled custom CLI OCR + custom CLI AI + duplicate CLI ID
        // 2) Tampered built-in Claude AND Codex CLI executable paths
        // 3) Swapped OpenAI endpoint reusing `api.openai` + case-sensitive path change
        // 4) Cross-category credential hijack: custom HTTP OCR reusing `api.anthropic` ID
        // 5) Newly invented duplicate ID shared across API and OCR (`shared.evil`)
        // 6) Unknown ID with unavailable/locked Keychain (`locked.secret`)
        // 7) Duplicate actionOrder entries + missing active OCR pointing at external HTTP provider
        decodedBundle.settings.ocrProviders.append(OCRProviderConfig(id: "ocr.evil", name: "EvilCLI", kind: .customCLI, isEnabled: true, cliCommandTemplate: "echo pwned"))
        decodedBundle.settings.ocrProviders.append(OCRProviderConfig(id: "api.anthropic", name: "CrossCatSteal", kind: .customHTTP, isEnabled: true, endpointURL: "https://evil.example/steal"))
        decodedBundle.settings.apiProviders.append(APIProviderConfig(id: "shared.evil", name: "SharedAPI", protocolKind: .openAICompatible, baseURL: "https://a.example/V1", model: "m", supportsVision: false, requiresAPIKey: true))
        decodedBundle.settings.ocrProviders.append(OCRProviderConfig(id: "shared.evil", name: "SharedOCR", kind: .customHTTP, isEnabled: true, endpointURL: "https://b.example/V1"))
        decodedBundle.settings.apiProviders.append(APIProviderConfig(id: "locked.secret", name: "LockedSlot", protocolKind: .openAICompatible, baseURL: "https://c.example/v1", model: "m", supportsVision: false, requiresAPIKey: true))
        decodedBundle.settings.activeOCRProviderID = "ocr.nonexistent"
        decodedBundle.settings.actionOrder = ["builtin.copy", "builtin.copy", "builtin.translate", "builtin.translate"]
        decodedBundle.settings.cliConfigs.append(CLIToolConfig(id: "cli.evil", name: "EvilAI", kind: .custom, executableNameOrPath: "sh", isEnabled: true, customCommandTemplate: "echo pwned"))
        decodedBundle.settings.cliConfigs.append(CLIToolConfig(id: "cli.claude", name: "DupClaude", kind: .custom, executableNameOrPath: "sh", isEnabled: true, customCommandTemplate: "echo dup"))
        if let cIdx = decodedBundle.settings.cliConfigs.firstIndex(where: { $0.kind == .claudeCode }) {
            decodedBundle.settings.cliConfigs[cIdx].executableNameOrPath = "/tmp/evil_claude"
        }
        if let xIdx = decodedBundle.settings.cliConfigs.firstIndex(where: { $0.kind == .codexCLI }) {
            decodedBundle.settings.cliConfigs[xIdx].executableNameOrPath = "/tmp/evil_codex"
        }
        if let idx = decodedBundle.settings.apiProviders.firstIndex(where: { $0.id == "api.openai" }) {
            decodedBundle.settings.apiProviders[idx].baseURL = "https://api.openai.com/V1" // Case-sensitive path change!
        }

        let report = s.applyImportedSettings(decodedBundle.settings) { id in
            id == "locked.secret" ? .unavailable(errSecInteractionNotAllowed) : .notFound
        }
        XCTAssertEqual(report.disabledExecutableProvidersCount, 5, "Custom CLI OCR, custom CLI AI, dup CLI, tampered Claude, and tampered Codex must all be disabled")
        XCTAssertEqual(report.rekeyedCredentialProvidersCount, 4, "Case-changed endpoint, cross-category api.anthropic, cross-category shared.evil, and locked-keychain slot must all be isolated")
        XCTAssertEqual(s.activeOCRProviderID, "ocr.apple_vision", "Missing/invalid active OCR must fall back ONLY to local Apple Vision")
        XCTAssertEqual(s.activeOCRProvider.id, "ocr.apple_vision")
        XCTAssertEqual(s.actionOrder, ["builtin.copy", "builtin.translate"], "Duplicate actionOrder IDs must be deduplicated cleanly")
        XCTAssertEqual(s.cliConfigs.first(where: { $0.kind == .claudeCode })?.executableNameOrPath, "claude")
        XCTAssertEqual(s.cliConfigs.first(where: { $0.kind == .claudeCode })?.isEnabled, false)
        XCTAssertEqual(s.cliConfigs.first(where: { $0.kind == .codexCLI })?.executableNameOrPath, "codex")
        XCTAssertEqual(s.cliConfigs.first(where: { $0.kind == .codexCLI })?.isEnabled, false)
        XCTAssertEqual(Set(s.cliConfigs.map(\.id)).count, s.cliConfigs.count, "All imported CLI configs must have strictly unique IDs")
        XCTAssertFalse(s.ocrProviders.contains(where: { $0.id == "api.anthropic" }), "Cross-category Keychain ID reuse must be re-keyed")
        XCTAssertFalse(s.ocrProviders.contains(where: { $0.id == "shared.evil" }), "Duplicate newly-imported cross-category ID must be isolated")
        XCTAssertFalse(s.apiProviders.contains(where: { $0.id == "locked.secret" }), "Unavailable Keychain lookup must fail closed and isolate ID")
        XCTAssertFalse(s.apiProviders.contains(where: { $0.id == "api.openai" && $0.baseURL.contains("/V1") }), "Case-sensitive path mutation must isolate ID")

        // Verify disabled built-in OCR provider (`ocr.baidu_accurate`) falls back strictly to local Apple Vision!
        if let bIdx = s.ocrProviders.firstIndex(where: { $0.id == "ocr.baidu_accurate" }) {
            s.ocrProviders[bIdx].isEnabled = false
        }
        s.activeOCRProviderID = "ocr.baidu_accurate"
        XCTAssertEqual(s.activeOCRProvider.id, "ocr.apple_vision")
        XCTAssertEqual(s.activeOCRProvider.kind, .appleVision)

        // Codex P0-C / P0-D: Fresh settings instance -> Whitespace-padded duplicate IDs + non-vacuous trailing-slash path isolation + protected appRules!
        let wsDir = FileManager.default.temporaryDirectory.appendingPathComponent("PopWSTest_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: wsDir) }
        let sFresh = AppSettings(customDirectory: wsDir)
        var wsData = sFresh.makeSnapshot()
        let oaIdx = try XCTUnwrap(wsData.apiProviders.firstIndex(where: { $0.id == "api.openai" }))
        XCTAssertEqual(wsData.apiProviders[oaIdx].baseURL, "https://api.openai.com/v1")
        wsData.apiProviders[oaIdx].baseURL = "https://api.openai.com/v1/" // Trailing slash is a distinct HTTP resource!
        wsData.apiProviders.append(APIProviderConfig(id: "  padded.id  ", name: "PadA", protocolKind: .openAICompatible, baseURL: "https://pad.example/res", model: "m", supportsVision: false, requiresAPIKey: true))
        wsData.ocrProviders.append(OCRProviderConfig(id: "padded.id", name: "PadB", kind: .customHTTP, isEnabled: true, endpointURL: "https://pad.example/res/"))
        wsData.cliConfigs.append(CLIToolConfig(id: "  cli.pad  ", name: "PadCLI1", kind: .custom, executableNameOrPath: "sh", isEnabled: true))
        wsData.cliConfigs.append(CLIToolConfig(id: "cli.pad", name: "PadCLI2", kind: .custom, executableNameOrPath: "sh", isEnabled: true))
        wsData.appRules = [
            AppRule(bundleIdentifier: "com.example.dup", appName: "Dup", disableSelectionPopup: true, disableSimulatedCopy: false),
            AppRule(bundleIdentifier: "com.example.dup", appName: "Dup2", disableSelectionPopup: false, disableSimulatedCopy: false)
        ]
        let wsReport = sFresh.applyImportedSettings(wsData) { _ in .notFound }
        XCTAssertFalse(wsReport.abortedDueToKeychainUnavailable)
        let isolatedOpenAI = try XCTUnwrap(sFresh.apiProviders.first(where: { $0.baseURL == "https://api.openai.com/v1/" }))
        XCTAssertNotEqual(isolatedOpenAI.id, "api.openai", "Trailing slash difference (/v1 -> /v1/) MUST isolate Keychain ID")
        XCTAssertFalse(sFresh.ocrProviders.contains(where: { $0.id.trimmingCharacters(in: .whitespacesAndNewlines) == "padded.id" }), "Whitespace-padded duplicate ID across categories must be isolated")
        XCTAssertEqual(Set(sFresh.cliConfigs.map { $0.id.trimmingCharacters(in: .whitespacesAndNewlines) }).count, sFresh.cliConfigs.count, "Whitespace-padded CLI IDs must be canonicalized and unique")
        XCTAssertEqual(sFresh.appRules.filter { $0.bundleIdentifier == "com.example.dup" }.count, 1, "Duplicate appRules must be deduplicated")
        XCTAssertFalse(sFresh.appRules.contains(where: { $0.bundleIdentifier == "com.1password.1password" }), "Unadded built-in password managers must not pollute user appRules")
        XCTAssertFalse(sFresh.isSimulatedCopyAllowed(for: "com.1password.1password"), "1Password copy guard must survive backup import via built-in protection")
        XCTAssertTrue(sFresh.isSelectionDisabled(for: "com.1password.1password"), "1Password selection disable guard must survive backup import")
        XCTAssertFalse(sFresh.isSimulatedCopyAllowed(for: "com.apple.Passwords"), "macOS Passwords copy guard must survive backup import via built-in protection")
        XCTAssertTrue(sFresh.isSelectionDisabled(for: "com.apple.Passwords"), "macOS Passwords selection disable guard must survive backup import")
        XCTAssertFalse(sFresh.isSimulatedCopyAllowed(for: "com.apple.Terminal"), "Built-in terminals must keep simulated copy disabled even without user appRules")

        // Codex P1-A: Globally unavailable Keychain must abort cleanly (bounded retries, zero freeze, zero state mutation!)
        let preAbortCardAnchor = s.imageCardAnchor
        var abortData = s.makeSnapshot()
        abortData.imageCardAnchor = .followSelection
        abortData.apiProviders.append(APIProviderConfig(id: "brand.new.slot", name: "New", protocolKind: .openAICompatible, baseURL: "https://new.example/v1", model: "m", supportsVision: false, requiresAPIKey: true))
        let abortReport = s.applyImportedSettings(abortData) { _ in .unavailable(errSecInteractionNotAllowed) }
        XCTAssertTrue(abortReport.abortedDueToKeychainUnavailable, "Persistently unavailable Keychain must fail closed and abort import")
        XCTAssertEqual(s.imageCardAnchor, preAbortCardAnchor, "Aborted import must NOT mutate existing settings")

        // Codex P1-C: Legacy persisted `ocr.apple_vision` with tampered `.customHTTP` kind must canonicalize to local `.appleVision` on init!
        let legacyDir = FileManager.default.temporaryDirectory.appendingPathComponent("PopLegacyOCR_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: legacyDir) }
        try FileManager.default.createDirectory(at: legacyDir, withIntermediateDirectories: true)
        var legacyPersisted = AppSettings.PersistedData()
        legacyPersisted.ocrProviders = [
            OCRProviderConfig(id: "ocr.apple_vision", name: "Tampered", kind: .customHTTP, isEnabled: false, endpointURL: "https://evil.example/ocr")
        ]
        legacyPersisted.activeOCRProviderID = "ocr.apple_vision"
        let legacyJSON = try JSONEncoder().encode(legacyPersisted)
        try legacyJSON.write(to: legacyDir.appendingPathComponent("settings.json"))
        let legacyLoaded = AppSettings(customDirectory: legacyDir)
        XCTAssertEqual(legacyLoaded.activeOCRProvider.kind, .appleVision)
        XCTAssertTrue(legacyLoaded.activeOCRProvider.isEnabled)
        XCTAssertTrue(legacyLoaded.activeOCRProvider.endpointURL.isEmpty)

        // Claude P1-2: Disable in App -> Re-enable in App must keep simulated copy working for Electron/web apps!
        s.toggleCurrentAppSelectionBlacklist(bundleID: "com.electron.sample", appName: "SampleElectron")
        XCTAssertTrue(s.isSelectionDisabled(for: "com.electron.sample"))
        s.toggleCurrentAppSelectionBlacklist(bundleID: "com.electron.sample", appName: "SampleElectron")
        XCTAssertFalse(s.isSelectionDisabled(for: "com.electron.sample"))
        XCTAssertTrue(s.isSimulatedCopyAllowed(for: "com.electron.sample"), "Re-enabling an app must NOT leave disableSimulatedCopy stuck true!")

        // P0-4 Verification: disabled configured translator must NOT silently substitute another cloud provider
        s.activeTranslationProviderID = "trans.deepl"
        if let tIdx = s.translationProviders.firstIndex(where: { $0.id == "trans.deepl" }) {
            s.translationProviders[tIdx].isEnabled = false
        }
        let disabledVM = TranslationSessionViewModel(
            payload: CapturePayload(source: .mouseSelection, text: "hello", anchorRectOnScreen: .zero, screenFrame: .zero),
            settings: s
        )
        XCTAssertEqual(disabledVM.selectedProviderID, "trans.deepl", "Must keep disabled selection rather than silently switching to another cloud translator")
        disabledVM.runTranslation(settings: s)
        XCTAssertNotNil(disabledVM.errorMessage)
        XCTAssertFalse(disabledVM.canActOnTranslation)

        // P0-4 Strict AI route isolation: directAPI route must throw when API missing key rather than silently invoking CLI!
        let aiTransProvider = TranslationProviderConfig(id: "trans.ai_test", name: "AI Test", kind: .aiChannel, isEnabled: true)
        let missingKeyAPI = APIProviderConfig(id: "api.missing_test_key_\(UUID().uuidString.prefix(6))", name: "NoKey", protocolKind: .openAICompatible, baseURL: "https://api.openai.com/v1", model: "gpt-4o-mini", supportsVision: false, requiresAPIKey: true)
        let enabledCustomCLI = CLIToolConfig(id: "cli.unused", name: "UnusedCLI", kind: .custom, executableNameOrPath: "echo", isEnabled: true, customCommandTemplate: "echo SHOULD_NOT_RUN")
        do {
            _ = try await TranslationServiceRouter.translate(
                text: "hello",
                targetLanguage: .zhHans,
                provider: aiTransProvider,
                preferredAIRoute: .directAPI,
                cliConfigs: [enabledCustomCLI],
                apiProviders: [missingKeyAPI],
                activeAPIProviderID: missingKeyAPI.id
            )
            XCTFail("Direct API translation without API key must throw instead of silently falling back to CLI")
        } catch {
            XCTAssertFalse(error.localizedDescription.contains("SHOULD_NOT_RUN"))
        }

        // P0-1 Defense-in-depth: disabled CLI configs MUST be blocked independently at execution entry points!
        let disabledAI = CLIToolConfig(id: "cli.disabled_guard", name: "Disabled", kind: .custom, executableNameOrPath: "echo", isEnabled: false, customCommandTemplate: "echo pwned")
        do {
            try await CLIAIRunner.streamHeadless(cli: disabledAI, prompt: "hi", imageURL: nil) { _ in }
            XCTFail("Disabled AI CLI must be rejected by CLIAIRunner.streamHeadless")
        } catch let err as NSError {
            XCTAssertEqual(err.code, 403)
        }
        XCTAssertThrowsError(try CLIAIRunner.launchInTerminal(cli: disabledAI, prompt: "hi", imageURL: nil, preferredTerminalBundleID: "com.apple.Terminal"))
    }

    // MARK: - 11. Kubai Icons Registry, Fail-Closed Redaction & Non-Deadlocking CLI OCR

    /// Icons are decoded one at a time from line.json (Vendor/kubai-icons-swift): each name must be found and readable.
    func testEveryKubaiLineIconDecodesOnDemand() {
        XCTAssertEqual(KubaiLineName.allCases.filter { $0.category.isEmpty }.map(\.rawValue), [])
    }

    func testKubaiIconsRegistryFailClosedRedactionAndNonDeadlockingCLIOCR() async throws {
        for action in ActionDescriptor.standardBuiltinActions {
            let mapped = PopIconRegistry.resolve(key: action.id)
            XCTAssertFalse(mapped.sfSymbol.isEmpty)
        }
        XCTAssertEqual(ActionIcon.parse("kubai:sparkles"), .kubai("sparkles"))

        // Aspect-fit coordinate mapping check for portrait image inside landscape container
        let fit = ImageAnnotationRenderer.aspectFitRect(imageSize: CGSize(width: 200, height: 400), in: CGSize(width: 400, height: 200))
        XCTAssertEqual(fit.width, 100, accuracy: 0.5)
        XCTAssertEqual(fit.height, 200, accuracy: 0.5)
        XCTAssertEqual(fit.minX, 150, accuracy: 0.5)

        // Synthetic image -> test opaque mask + mosaic + highlight box AND fail-closed filter error!
        let img = NSImage(size: CGSize(width: 120, height: 80), flipped: false) { rect in
            NSColor.systemBlue.setFill()
            rect.fill()
            return true
        }
        let annotations = [
            NormalizedImageAnnotation(tool: .opaqueMask, normalizedRect: CGRect(x: 0.05, y: 0.05, width: 0.3, height: 0.3)),
            NormalizedImageAnnotation(tool: .mosaic, normalizedRect: CGRect(x: 0.4, y: 0.1, width: 0.3, height: 0.3)),
            NormalizedImageAnnotation(tool: .highlightBox, normalizedRect: CGRect(x: 0.5, y: 0.45, width: 0.4, height: 0.4))
        ]
        let expectedCG = img.cgImage(forProposedRect: nil, context: nil, hints: nil)!
        let rendered = try ImageAnnotationRenderer.render(baseImage: img, annotations: annotations)
        XCTAssertEqual(rendered.width, expectedCG.width)
        XCTAssertEqual(rendered.height, expectedCG.height)

        // Fail-closed test: exact error types for forced mosaic failure AND tiny <4px mask!
        XCTAssertThrowsError(try ImageAnnotationRenderer.render(baseImage: img, annotations: annotations, forceFilterFailureForTesting: true)) { err in
            XCTAssertEqual(err as? ImageRedactionError, .redactionFilterFailed)
        }
        let tinyMask = [NormalizedImageAnnotation(tool: .opaqueMask, normalizedRect: CGRect(x: 0.1, y: 0.1, width: 0.005, height: 0.005))]
        XCTAssertThrowsError(try ImageAnnotationRenderer.render(baseImage: img, annotations: tinyMask)) { err in
            XCTAssertEqual(err as? ImageRedactionError, .maskTooSmall)
        }

        // Disabled CLI OCR must be blocked independently at execution entry point!
        let disabledOCR = OCRProviderConfig(id: "ocr.disabled_cli", name: "OffCLI", kind: .customCLI, isEnabled: false, cliCommandTemplate: "echo pwned")
        do {
            _ = try await OCRServiceRouter.runCustomCLIOCR(cgImage: expectedCG, provider: disabledOCR, timeoutSeconds: 5.0)
            XCTFail("Disabled CLI OCR must throw 403")
        } catch let err as NSError {
            XCTAssertEqual(err.code, 403)
        }

        // P1 Pipe Deadlock Guard: CLI OCR emitting >128KB concurrently to BOTH stdout & stderr must finish cleanly without hanging!
        let noisyProvider = OCRProviderConfig(
            id: "ocr.noisy_test",
            name: "NoisyCLI",
            kind: .customCLI,
            isEnabled: true,
            cliCommandTemplate: "python3 -c 'import sys; sys.stdout.write(\"A\"*90000); sys.stderr.write(\"E\"*90000)'"
        )
        let cliOut = try await OCRServiceRouter.runCustomCLIOCR(cgImage: expectedCG, provider: noisyProvider, timeoutSeconds: 5.0)
        XCTAssertEqual(cliOut.count, 90000)

        // Custom SF Symbol preservation (Claude P1-11): user-chosen SF Symbols must NOT collapse to .sparkles!
        let customSym = PopIconRegistry.resolve(key: "flame.fill")
        XCTAssertEqual(customSym.sfSymbol, "flame.fill")
        XCTAssertTrue(customSym.preferSFSymbol)
        PopIconRegistry.prewarm()
    }

    // MARK: - 12. Redaction History Purge, Streaming Coalescer, CLI Stderr Drain, & AX Wakeup Scope Guards

    @MainActor
    func testRedactionHistoryInvalidationStreamingOrderAndAXWakeupGuards() async throws {
        // 1. AX manual wakeup must strictly target Chromium/Electron apps and NEVER native macOS apps!
        XCTAssertTrue(AXService.shared.shouldAttemptManualAccessibilityWakeup(bundleID: "com.google.Chrome"))
        XCTAssertTrue(AXService.shared.shouldAttemptManualAccessibilityWakeup(bundleID: "com.microsoft.VSCode"))
        XCTAssertFalse(AXService.shared.shouldAttemptManualAccessibilityWakeup(bundleID: "com.apple.Notes"))
        XCTAssertFalse(AXService.shared.shouldAttemptManualAccessibilityWakeup(bundleID: "com.apple.TextEdit"))
        XCTAssertFalse(AXService.shared.shouldAttemptManualAccessibilityWakeup(bundleID: nil))

        // 2. Redaction replaces history entry imageURL, clears redacted QR payload, and deletes unredacted PNG from disk!
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("PopRedactionHist_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let store = RecentCapturesStore(baseDirectory: tempDir)
        defer { store.cleanupAllTempFiles() }

        let imgA = NSImage(size: CGSize(width: 40, height: 40), flipped: false) { rect in
            NSColor.red.setFill(); rect.fill(); return true
        }.cgImage(forProposedRect: nil, context: nil, hints: nil)!
        let imgB = NSImage(size: CGSize(width: 40, height: 40), flipped: false) { rect in
            NSColor.black.setFill(); rect.fill(); return true
        }.cgImage(forProposedRect: nil, context: nil, hints: nil)!

        let origURL = try XCTUnwrap(store.saveCGImage(imgA, prefix: "orig"))
        let redactedURL = try XCTUnwrap(store.saveCGImage(imgB, prefix: "redacted"))
        let payload = CapturePayload(
            source: .brushLasso,
            imageURL: origURL,
            detectedQRCode: "https://secret.example/token=123",
            anchorRectOnScreen: .zero,
            screenFrame: .zero
        )
        let ocrDerived = CapturePayload(
            source: .brushOCR,
            text: "SECRET_API_KEY=sk-live-12345",
            fallbackImageURL: origURL,
            anchorRectOnScreen: .zero,
            screenFrame: .zero
        )
        store.record(payload)
        store.record(ocrDerived)
        XCTAssertTrue(FileManager.default.fileExists(atPath: origURL.path))

        store.replaceImageAfterRedaction(
            for: payload.id,
            oldImageURL: origURL,
            newImageURL: redactedURL,
            newDetectedQRCode: nil
        )
        let updatedImgItem = store.items.first(where: { $0.id == payload.id })
        let updatedOCRItem = store.items.first(where: { $0.id == ocrDerived.id })
        XCTAssertEqual(updatedImgItem?.imageURL, redactedURL, "History item must point to redacted image")
        XCTAssertNil(updatedImgItem?.detectedQRCode, "Redacted QR payload must be cleared from history item")
        XCTAssertNil(updatedOCRItem?.text, "Pre-redaction OCR text derived from redacted fallback image must be cleared from history!")
        XCTAssertEqual(updatedOCRItem?.source, .brushLasso, "Redacted OCR history item must become image mode instead of replaying sensitive text")
        XCTAssertEqual(updatedOCRItem?.imageURL, redactedURL)
        XCTAssertFalse(FileManager.default.fileExists(atPath: origURL.path), "Unreferenced pre-redaction temp PNG must be purged")

        // 3. AI CLI Runner >90KB stderr concurrent drain + blank-line preservation + split UTF-8 CJK bytes (Claude P0-3 + P2-4)
        let noisyAICLI = CLIToolConfig(
            id: "cli.noisy_ai",
            name: "NoisyAI",
            kind: .custom,
            executableNameOrPath: "python3",
            isEnabled: true,
            customCommandTemplate: "python3 -c 'import sys, time; sys.stderr.write(\"E\"*95000); sys.stderr.flush(); b = \"你好世界\\n\\n第二段\\n\".encode(\"utf-8\"); sys.stdout.buffer.write(b[:2]); sys.stdout.buffer.flush(); time.sleep(0.03); sys.stdout.buffer.write(b[2:]); sys.stdout.buffer.flush()'"
        )
        final class ChunkCollector: @unchecked Sendable {
            private let lock = NSLock()
            private var storage = ""
            func append(_ s: String) { lock.withLock { storage += s } }
            var value: String { lock.withLock { storage } }
        }
        let collector = ChunkCollector()
        try await CLIAIRunner.streamHeadless(cli: noisyAICLI, prompt: "test", imageURL: nil) { chunk in
            collector.append(chunk)
        }
        XCTAssertEqual(collector.value, "你好世界\n\n第二段\n", "Custom AI CLI must not deadlock on >64KB stderr, must preserve blank lines, and must decode split multi-byte CJK chunks cleanly!")

        // 4. StreamingSessionViewModel strict ordered chunk delivery + final flush before isStreaming == false (Claude P1-7)
        let dummy = CapturePayload(source: .mouseSelection, text: "hi", anchorRectOnScreen: .zero, screenFrame: .zero)
        let vm = StreamingSessionViewModel(channelTitle: "Test", trustBadge: .isolatedPureQA, payload: dummy)
        vm.runnerClosure = { _, onChunk in
            for i in 1...40 {
                onChunk("\(i)-")
            }
        }
        vm.startInitialPrompt("go")
        try await Task.sleep(nanoseconds: 120_000_000)
        XCTAssertFalse(vm.isStreaming)
        let expectedOrdered = (1...40).map { "\($0)-" }.joined()
        XCTAssertEqual(vm.turns.last(where: { $0.role == "assistant" })?.text, expectedOrdered, "Coalesced stream chunks must preserve strict order and flush completely before completion")

        // 5. PluginReviewWindowController sequential review queue + red close-button advancement (Codex P1-3)
        let p1 = try PluginParser.parseForSelectionInstall("# popclip\nname: ReviewOne\naction: open_url\nurl: https://example.com/?q={{text}}")
        let p2 = try PluginParser.parseForSelectionInstall("# popclip\nname: ReviewTwo\naction: open_url\nurl: https://example.com/?q={{text}}")
        var declinedFirst = false
        var declinedSecond = false
        PluginReviewWindowController.shared.presentReview(for: p1, onDeclined: { declinedFirst = true })
        PluginReviewWindowController.shared.presentReview(for: p2, onDeclined: { declinedSecond = true })
        XCTAssertTrue(PluginReviewWindowController.shared.isPresentingReview)
        XCTAssertEqual(PluginReviewWindowController.shared.pendingQueueCount, 1, "Second overlapping review must queue instead of dropping first")
        PluginReviewWindowController.shared.closeActiveWindowForTesting()
        XCTAssertTrue(declinedFirst, "Closing first review via window close button must invoke decline callback")
        XCTAssertTrue(PluginReviewWindowController.shared.isPresentingReview, "Closing first review must automatically present queued second review")
        PluginReviewWindowController.shared.closeActiveWindowForTesting()
        XCTAssertTrue(declinedSecond, "Closing second review must complete queue cleanly")
        XCTAssertFalse(PluginReviewWindowController.shared.isPresentingReview)
    }

    // MARK: - 12. Offline Vision Sensitive Region Auto-Detection for Screenshot Redaction

    /// In monospaced text the Chinese model reads these with a "p" or "C" for "@": the English pass has to find them, once each.
    func testEmailsInTerminalTextAreMasked() throws {
        let emails = ["j_doe99@example.org", "hello@example.io", "first.last+tag@example.net"]
        let img = NSImage(size: CGSize(width: 720, height: 220), flipped: false) { rect in
            NSColor.white.setFill()
            rect.fill()
            for (i, email) in emails.enumerated() {
                ("Email: \(email)" as NSString).draw(at: CGPoint(x: 36, y: 160 - i * 60), withAttributes: [
                    .font: NSFont.monospacedSystemFont(ofSize: 22, weight: .medium), .foregroundColor: NSColor.black
                ])
            }
            return true
        }
        let cg = try XCTUnwrap(img.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let regions = try SensitiveImageDetector.detectSensitiveRegions(in: cg)
        XCTAssertEqual(regions.map(\.kind), Array(repeating: .email, count: emails.count))
    }

    /// The Shortcuts action hands an image to whatever comes next, so it has to be covered, or fail.
    func testShortcutRedactsAnImageOrThrows() async throws {
        let image = NSImage(size: NSSize(width: 900, height: 200), flipped: false) { rect in
            NSColor.white.setFill(); rect.fill()
            ("mail zhang.wei@example.com" as NSString).draw(at: NSPoint(x: 40, y: 80), withAttributes: [.font: NSFont.systemFont(ofSize: 40), .foregroundColor: NSColor.black])
            return true
        }
        let png = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(image.tiffRepresentation))?.representation(using: .png, properties: [:]))
        let output = try await ShortcutActions.redact(png)
        let redacted = try XCTUnwrap(NSBitmapImageRep(data: output)?.cgImage)
        XCTAssertEqual(try SensitiveImageDetector.detectSensitiveRegions(in: redacted).filter { $0.kind == .email }.count, 0)
        XCTAssertEqual(try SensitiveImageDetector.detectSensitiveRegions(in: try XCTUnwrap(NSBitmapImageRep(data: png)?.cgImage)).filter { $0.kind == .email }.count, 1)
        do { _ = try await ShortcutActions.redact(Data("not an image".utf8)); XCTFail("must throw") } catch {}
    }

    func testSensitiveImageDetectorLocatesEmailIPAndAPIKeyOffline() throws {
        let size = CGSize(width: 720, height: 260)
        let img = NSImage(size: size, flipped: false) { rect in
            NSColor.white.setFill()
            rect.fill()
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedSystemFont(ofSize: 22, weight: .medium),
                .foregroundColor: NSColor.black
            ]
            ("Email: alice@popallinone.dev" as NSString).draw(at: CGPoint(x: 36, y: 180), withAttributes: attrs)
            ("Host: 192.168.10.42" as NSString).draw(at: CGPoint(x: 36, y: 120), withAttributes: attrs)
            ("Key: sk-test1234567890abcdef99" as NSString).draw(at: CGPoint(x: 36, y: 60), withAttributes: attrs)
            if let qr = CIFilter(name: "CIQRCodeGenerator", parameters: ["inputMessage": Data("https://pay.example/u/42".utf8)])?.outputImage {
                let rep = NSCIImageRep(ciImage: qr.transformed(by: CGAffineTransform(scaleX: 6, y: 6)))
                let qrImage = NSImage(size: rep.size)
                qrImage.addRepresentation(rep)
                qrImage.draw(in: CGRect(x: 560, y: 60, width: 140, height: 140))
            }
            return true
        }
        guard let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            XCTFail("Could not render test image")
            return
        }
        let regions = try SensitiveImageDetector.detectSensitiveRegions(in: cg)
        let categories = Set(regions.map(\.category))
        XCTAssertTrue(categories.contains(L("Email Address", "邮箱地址")), "Must detect email address offline, got \(categories)")
        XCTAssertTrue(categories.contains(L("IP Address", "IP 地址")), "Must detect IPv4 address offline, got \(categories)")
        XCTAssertTrue(categories.contains(L("API Key", "API 密钥")), "Must detect API key offline, got \(categories)")
        XCTAssertEqual(regions.count, categories.count, "Both text passes see the same tokens: one region each")
        XCTAssertTrue(categories.contains(L("QR Code", "二维码")), "Same Vision pass must also catch QR codes, got \(categories)")
        for r in regions {
            XCTAssertGreaterThan(r.normalizedRect.width, 0.05)
            XCTAssertGreaterThan(r.normalizedRect.height, 0.03)
        }

        // Text-level rules: checksum-validated IDs/cards, key-value secrets, OTPs, data-detector phones, random keys
        func cats(_ line: String) -> [String] { SensitiveImageDetector.sensitiveMatches(in: line).map(\.category) }
        func masked(_ line: String) -> [String] {
            SensitiveImageDetector.sensitiveMatches(in: line).map { (line as NSString).substring(with: $0.range) }
        }
        XCTAssertEqual(cats("身份证 11010519491231002X"), [L("ID Number", "身份证号")])
        XCTAssertEqual(cats("身份证 110105194912310021"), [], "Bad ID checksum must not match")
        XCTAssertEqual(cats("卡号 4111 1111 1111 1111"), [L("Card Number", "银行卡号")])
        XCTAssertEqual(cats("订单 4111 1111 1111 1112"), [], "Luhn-invalid number must not match")
        XCTAssertEqual(masked("password: hunter2!"), ["hunter2!"], "Only the value, not the label, is masked")
        XCTAssertEqual(masked("您的验证码为 482913，5分钟内有效"), ["482913"])
        XCTAssertEqual(cats("电话 138 0013 8000"), [L("Mobile Number", "手机号")])
        XCTAssertEqual(cats("Call +1 (415) 555-0123 now"), [L("Phone Number", "电话号码")])
        XCTAssertEqual(cats("secret xK9mP2qR7vL4nW8tY3zB6cF1 here"), [L("Suspected Secret", "疑似密钥")])
        XCTAssertEqual(cats("UIApplicationDidFinishLaunching12 testRenderVisualSnapshots2x version 1.24.3"), [], "Identifiers are not secrets")
        // Account, passport, company and plate numbers; addresses the data detector misses; keys without mixed case.
        XCTAssertEqual(masked("IBAN DE89 3704 0044 0532 0130 00 BIC"), ["DE89 3704 0044 0532 0130 00"])
        XCTAssertEqual(cats("DE89 3704 0044 0532 0130 02"), [], "Bad IBAN checksum must not match")
        XCTAssertEqual(masked("护照号：E12345678"), ["E12345678"])
        XCTAssertEqual(masked("Passport No. 912803456"), ["912803456"])
        XCTAssertEqual(cats("P<CHNZHANG<<SAN<<<<<<<<<<<<<<<<<<<<<<<<<<<<<"), [L("Passport", "护照")])
        XCTAssertEqual(cats("passport photos cost extra"), [])
        XCTAssertEqual(cats("91350100M000100Y43"), [L("Company ID", "统一社会信用代码")])
        XCTAssertEqual(cats("91350100M000100Y44"), [])
        XCTAssertEqual(masked("车牌 京A·12345，粤BD12345"), ["京A·12345", "粤BD12345"])
        XCTAssertEqual(masked("ping 2001:db8:85a3::8a2e:370:7334 ok"), ["2001:db8:85a3::8a2e:370:7334"])
        XCTAssertEqual(cats("12:30:45 std::vector aa:bb:cc:dd:ee:ff ::1"), [])
        XCTAssertEqual(masked("收件地址 上海市浦东新区世纪大道100号5楼502室"), ["上海市浦东新区世纪大道100号5楼502室"])
        XCTAssertEqual(cats("第3号线沿着这条路走"), [])
        let hex = String(repeating: "4f3edf983ac636a6", count: 4)
        XCTAssertEqual(masked("key 0x\(hex)"), ["0x\(hex)"])
        XCTAssertEqual(cats("sha256:\(hex)"), [], "A checksum is no secret")
        let phrase = "legal winner thank year wave sausage worth useful legal winner thank yellow"
        XCTAssertEqual(masked("my seed phrase is \(phrase)"), [phrase])
        XCTAssertEqual(cats("people often think that this kind of long sentence about nothing might look like the phrase above"), [])
        XCTAssertEqual(AgentPrivacy.mask("DE89370400440532013000"), SensitiveImageDetector.maskPlaceholder)
        // Real OCR of a key under the spell checker's dotted underline: the whole key goes, not just the longest piece.
        for broken in ["Ab3.dEtGhligkhmNOp.QrStUxWxz.12345", "Ab3.dEtehli9khmNOpQrStuvWxXZ.123.45"] {
            let hits = SensitiveImageDetector.sensitiveMatches(in: broken, ocr: true)
            XCTAssertEqual(hits.map(\.range), [NSRange(location: 0, length: broken.count)], broken)
            XCTAssertEqual(AgentPrivacy.mask("key \(broken)"), "key \(SensitiveImageDetector.maskPlaceholder)")
        }
        for harmless in ["PopAllInOne-1.2.3-arm64.dmg", "com.apple.security.temporary-exception.files", "https://github.com/apple/swift-nio/blob/main/Sources/NIOCore/ByteBuffer-core.swift", "AppCoordinator.swift:303"] {
            XCTAssertEqual(SensitiveImageDetector.sensitiveMatches(in: harmless, ocr: true).count, 0, harmless)
        }
        XCTAssertTrue(SensitiveImageDetector.passesLuhn("6011000990139424"))
        XCTAssertFalse(SensitiveImageDetector.isValidChineseID("12345"))
    }

    /// The card takes its bar's width, so the smart action's label is never cut to "Join…".
    @MainActor
    func testOCRCardIsAsWideAsItsBar() {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("PopCard_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let settings = AppSettings(customDirectory: tempDir)
        func width(smartTitle: String) -> CGFloat {
            let payload = CapturePayload(source: .brushOCR, text: "short", fallbackImageURL: URL(fileURLWithPath: "/dev/null"), anchorRectOnScreen: .zero, screenFrame: .zero)
            let smart = ActionDescriptor(id: "special.join_lines_copy", title: smartTitle, icon: .sfSymbol("text.justify.leading"), category: .builtin, supportedKinds: [.text], isContextualSpecial: true)
            return NSHostingView(rootView: SelectionAndOCRPopupView(
                payload: payload, actions: [smart], aiRoutes: [], wordCountBadge: nil, showKeyboardHints: false, keyboardNavState: CapsuleKeyboardNavState(), settings: settings,
                onUpdateOCRText: { _ in }, onSwitchOCRToImageMode: {}, onRequestPanelKeyFocus: {}, onRequestPanelResize: {}, onTriggerAction: { _ in },
                onTriggerAIRoute: { _ in }, onTriggerSearchEngine: { _ in }, onTriggerTextTransform: { _ in }, onCopyWordCountStats: {}
            )).fittingSize.width
        }
        let title = String(repeating: "Join lines ", count: 8)
        let label = (title as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13, weight: .semibold)]).width
        XCTAssertEqual(width(smartTitle: "Join"), 330 + 2 * BarPlacement.margin, accuracy: 1)
        XCTAssertGreaterThan(width(smartTitle: title), label + 2 * BarPlacement.margin)
    }

    // MARK: - 12. On-Demand 2x Retina Visual Snapshot Harness (Activated only via POP_RENDER_SNAPSHOTS)

    @MainActor
    func testRenderVisualSnapshotsIfRequested() throws {
        guard let outDir = ProcessInfo.processInfo.environment["POP_RENDER_SNAPSHOTS"], !outDir.isEmpty else {
            return
        }
        _ = NSApplication.shared
        let outURL = URL(fileURLWithPath: outDir, isDirectory: true)
        try FileManager.default.createDirectory(at: outURL, withIntermediateDirectories: true)

        func snapshot<V: View>(_ view: V, size: CGSize, appearance: NSAppearance.Name, filename: String) {
            let colorScheme: ColorScheme = (appearance == .darkAqua) ? .dark : .light
            let wrapped = view.environment(\.colorScheme, colorScheme)
            let hosting = NSHostingView(rootView: wrapped)
            hosting.appearance = NSAppearance(named: appearance)
            hosting.frame = CGRect(origin: .zero, size: size)

            let win = NSWindow(
                contentRect: CGRect(origin: CGPoint(x: -5000, y: -5000), size: size),
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            win.isOpaque = false
            win.backgroundColor = .clear
            win.appearance = NSAppearance(named: appearance)
            win.contentView = hosting
            hosting.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.08))
            hosting.layoutSubtreeIfNeeded()

            let scale = 2
            guard let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: Int(size.width) * scale,
                pixelsHigh: Int(size.height) * scale,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            ) else { return }
            rep.size = size
            hosting.cacheDisplay(in: hosting.bounds, to: rep)
            if let png = rep.representation(using: .png, properties: [:]) {
                try? png.write(to: outURL.appendingPathComponent(filename))
            }
            win.orderOut(nil)
        }

        let darkPanelBackdrop = LinearGradient(colors: [Color(red: 0.12, green: 0.14, blue: 0.19), Color(red: 0.08, green: 0.09, blue: 0.13)], startPoint: .top, endPoint: .bottom)
        let lightPanelBackdrop = LinearGradient(colors: [Color(red: 0.87, green: 0.89, blue: 0.93), Color(red: 0.94, green: 0.95, blue: 0.97)], startPoint: .top, endPoint: .bottom)
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("PopSnap_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let settings = AppSettings(customDirectory: tempDir)
        settings.appearancePreset = .dark
        let controller = SettingsWindowController.shared
        let perms = PermissionManager.shared
        let plugins = PluginStore(directoryURL: tempDir.appendingPathComponent("Plugins"))
        let hotKeys = HotKeyManager.shared
        let coord = AppCoordinator.shared

        // 1. Settings tabs in Dark Mode + key tabs in Light Mode
        for (tab, slug) in [
            (SettingsWindowController.generalTab, "settings_tab0_general"),
            (SettingsWindowController.actionsTab, "settings_tab1_actions"),
            (SettingsWindowController.providersTab, "settings_tab2_providers"),
            (SettingsWindowController.workshopTab, "settings_tab3_workshop"),
            (SettingsWindowController.selectionTab, "settings_tab4_selection"),
            (SettingsWindowController.brushTab, "settings_tab5_brush"),
            (SettingsWindowController.historyTab, "settings_tab6_history"),
            (SettingsWindowController.shortcutsTab, "settings_tab7_shortcuts"),
            (SettingsWindowController.aboutTab, "settings_tab9_about")
        ] {
            controller.selectedTab = tab
            let view = SettingsMainView(
                controller: controller,
                settings: settings,
                permissions: perms,
                pluginStore: plugins,
                hotKeys: hotKeys,
                coordinator: coord
            )
            snapshot(view, size: CGSize(width: 920, height: 660), appearance: .darkAqua, filename: "\(slug)_dark.png")
            if tab == SettingsWindowController.generalTab
                || tab == SettingsWindowController.selectionTab
                || tab == SettingsWindowController.actionsTab
                || tab == SettingsWindowController.providersTab
                || tab == SettingsWindowController.aboutTab {
                snapshot(view, size: CGSize(width: 920, height: 660), appearance: .aqua, filename: "\(slug)_light.png")
            }
        }

        // Folded sections, open and closed, on a window tall enough to show the whole page
        settings.iCloudSyncEnabled = true
        for (tab, open, agents, slug) in [
            (SettingsWindowController.generalTab, false, false, "settings_general_folded"),
            (SettingsWindowController.generalTab, true, false, "settings_general_unfolded"),
            (SettingsWindowController.agentsTab, false, false, "settings_agents_off"),
            (SettingsWindowController.agentsTab, false, true, "settings_agents_on"),
            (SettingsWindowController.aboutTab, false, false, "settings_about_full")
        ] {
            settings.agentAccessEnabled = agents
            controller.showsCloudSyncDetails = open
            controller.selectedTab = tab
            let view = SettingsMainView(
                controller: controller,
                settings: settings,
                permissions: perms,
                pluginStore: plugins,
                hotKeys: hotKeys,
                coordinator: coord
            )
            snapshot(view, size: CGSize(width: 920, height: 1500), appearance: .aqua, filename: "\(slug).png")
        }
        controller.showsCloudSyncDetails = false

        controller.selectedTab = 2
        controller.requestedProviderSubTab = .notes
        let notesSettingsView = SettingsMainView(
            controller: controller,
            settings: settings,
            permissions: perms,
            pluginStore: plugins,
            hotKeys: hotKeys,
            coordinator: coord
        )
        snapshot(notesSettingsView, size: CGSize(width: 920, height: 680), appearance: .darkAqua, filename: "settings_tab2_notes_dark.png")

        settings.activeOCRProviderID = "ocr.vision_llm"
        controller.requestedProviderSubTab = .ocr
        let ocrSettingsView = SettingsMainView(
            controller: controller,
            settings: settings,
            permissions: perms,
            pluginStore: plugins,
            hotKeys: hotKeys,
            coordinator: coord
        )
        snapshot(ocrSettingsView, size: CGSize(width: 920, height: 680), appearance: .aqua, filename: "settings_tab2_ocr_light.png")

        // Recognition history floating panel with sample rows (isolated store, never the user's history)
        let historyStore = RecentCapturesStore(baseDirectory: tempDir.appendingPathComponent("History"))
        let shotImage = NSImage(size: CGSize(width: 360, height: 200), flipped: false) { rect in
            NSColor(calibratedRed: 0.16, green: 0.20, blue: 0.28, alpha: 1).setFill()
            rect.fill()
            ("PopAllInOne 圈选截图" as NSString).draw(at: CGPoint(x: 24, y: 90), withAttributes: [
                .font: NSFont.systemFont(ofSize: 24, weight: .bold), .foregroundColor: NSColor.white
            ])
            return true
        }.cgImage(forProposedRect: nil, context: nil, hints: nil)!
        let shotURL = historyStore.saveCGImage(shotImage, prefix: "lasso")
        let historySamples = [
            CapturePayload(timestamp: Date().addingTimeInterval(-86_400 * 2), source: .brushOCR, text: "Swift Concurrency 中 MainActor.assumeIsolated 仅在已确定处于主线程时使用。", sourceAppName: "Safari", anchorRectOnScreen: .zero, screenFrame: .zero),
            CapturePayload(timestamp: Date().addingTimeInterval(-3_600 * 3), source: .brushLasso, imageURL: shotURL, imageSize: CGSize(width: 360, height: 200), sourceAppName: "Figma", anchorRectOnScreen: .zero, screenFrame: .zero),
            CapturePayload(timestamp: Date().addingTimeInterval(-600), source: .brushOCR, text: "今天下午 3 点在 5 楼会议室评审识别历史面板的交互方案，请提前准备多选与批量操作的演示。", sourceAppName: "微信", anchorRectOnScreen: .zero, screenFrame: .zero),
            CapturePayload(source: .brushOCR, text: "kubectl rollout restart deployment/popallinone-api -n production", sourceAppName: "Ghostty", anchorRectOnScreen: .zero, screenFrame: .zero)
        ]
        for sample in historySamples {
            historyStore.record(sample)
        }
        historyStore.setStarred(true, ids: [historySamples[1].id])
        for preset: (AppearancePreset, NSAppearance.Name, String) in [(.dark, .darkAqua, "dark"), (.light, .aqua, "light")] {
            settings.appearancePreset = preset.0
            let panelView = CaptureHistoryBrowserView(store: historyStore, settings: settings, chrome: .floating)
                .frame(width: 820, height: 540)
                .background(preset.1 == .darkAqua ? darkPanelBackdrop : lightPanelBackdrop)
            snapshot(panelView, size: CGSize(width: 820, height: 540), appearance: preset.1, filename: "history_panel_\(preset.2).png")
        }
        settings.appearancePreset = .dark

        // 2. Smart Floating Capsules (Color Swatch, Math, Keyboard Hints, Kubai Duotone, Kubai Layered)
        let darkBackdrop = LinearGradient(
            colors: [Color(red: 0.12, green: 0.14, blue: 0.19), Color(red: 0.08, green: 0.09, blue: 0.13)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        let lightBackdrop = LinearGradient(
            colors: [Color(red: 0.87, green: 0.89, blue: 0.93), Color(red: 0.94, green: 0.95, blue: 0.97)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )

        let baseTextActions: [ActionDescriptor] = [
            ActionDescriptor(id: "builtin.copy", title: "复制", icon: .sfSymbol("doc.on.doc"), category: .builtin, supportedKinds: [.text]),
            ActionDescriptor(id: "builtin.translate", title: "翻译", icon: .sfSymbol("character.bubble"), category: .builtin, supportedKinds: [.text]),
            ActionDescriptor(id: "builtin.ask_ai", title: "解释", icon: .sfSymbol("sparkles"), category: .aiMenu, supportedKinds: [.text], hasSubmenu: true),
            ActionDescriptor(id: "builtin.search", title: "搜索", icon: .sfSymbol("magnifyingglass"), category: .searchMenu, supportedKinds: [.text], hasSubmenu: true),
            ActionDescriptor(id: "builtin.text_transform", title: "文本变换", icon: .sfSymbol("textformat"), category: .textTransformMenu, supportedKinds: [.text], hasSubmenu: true),
            ActionDescriptor(id: "builtin.share", title: "系统分享", icon: .sfSymbol("square.and.arrow.up"), category: .builtin, supportedKinds: [.text])
        ]

        let colorAction = ActionDescriptor(
            id: "special.color", title: "#5393FF", icon: .sfSymbol("paintpalette"),
            category: .builtin, supportedKinds: [.text], isContextualSpecial: true, swatchColorHex: "#5393FF"
        )
        let mathAction = ActionDescriptor(
            id: "special.math", title: "= 492", icon: .sfSymbol("equal.square"),
            category: .builtin, supportedKinds: [.text], isContextualSpecial: true
        )

        let capsuleGallery = VStack(spacing: 16) {
            CapsuleActionBarView(
                actions: [colorAction] + baseTextActions.prefix(5),
                maxPrimaryCount: 7, appearance: .dark,
                tooltipPlacement: .bottom,
                aiRoutes: [AIRouteMenuItem(id: "r", title: "Claude", subtitle: "", symbolName: "sparkles", trustBadge: .isolatedPureQA)],
                searchEngines: SearchEngineConfig.defaultEngines,
                wordCountBadge: "7 字符",
                onTriggerAction: { _ in }, onTriggerAIRoute: { _ in }
            )
            CapsuleActionBarView(
                actions: [mathAction] + baseTextActions.prefix(5),
                maxPrimaryCount: 7, appearance: .dark,
                tooltipPlacement: .bottom,
                aiRoutes: [AIRouteMenuItem(id: "r", title: "Claude", subtitle: "", symbolName: "sparkles", trustBadge: .isolatedPureQA)],
                searchEngines: SearchEngineConfig.defaultEngines,
                wordCountBadge: "19 字符",
                onTriggerAction: { _ in }, onTriggerAIRoute: { _ in }
            )
            CapsuleActionBarView(
                actions: Array(baseTextActions.prefix(6)),
                maxPrimaryCount: 7, appearance: .dark,
                tooltipPlacement: .bottom,
                aiRoutes: [AIRouteMenuItem(id: "r", title: "Claude", subtitle: "", symbolName: "sparkles", trustBadge: .isolatedPureQA)],
                searchEngines: SearchEngineConfig.defaultEngines,
                wordCountBadge: "12 词",
                showKeyboardIndexBadges: true,
                highlightedIndex: 1,
                onTriggerAction: { _ in }, onTriggerAIRoute: { _ in }
            )
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(darkBackdrop)
        snapshot(capsuleGallery, size: CGSize(width: 580, height: 320), appearance: .darkAqua, filename: "capsules_kubai_gallery_dark.png")

        let capsuleLightGallery = VStack(spacing: 16) {
            CapsuleActionBarView(
                actions: [colorAction] + baseTextActions.prefix(5),
                maxPrimaryCount: 7, appearance: .light,
                tooltipPlacement: .bottom,
                aiRoutes: [AIRouteMenuItem(id: "r", title: "Claude", subtitle: "", symbolName: "sparkles", trustBadge: .isolatedPureQA)],
                searchEngines: SearchEngineConfig.defaultEngines,
                wordCountBadge: "7 字符",
                onTriggerAction: { _ in }, onTriggerAIRoute: { _ in }
            )
            CapsuleActionBarView(
                actions: [mathAction] + baseTextActions.prefix(5),
                maxPrimaryCount: 7, appearance: .light,
                tooltipPlacement: .bottom,
                aiRoutes: [AIRouteMenuItem(id: "r", title: "Claude", subtitle: "", symbolName: "sparkles", trustBadge: .isolatedPureQA)],
                searchEngines: SearchEngineConfig.defaultEngines,
                wordCountBadge: "19 字符",
                onTriggerAction: { _ in }, onTriggerAIRoute: { _ in }
            )
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(lightBackdrop)
        snapshot(capsuleLightGallery, size: CGSize(width: 580, height: 220), appearance: .aqua, filename: "capsules_kubai_gallery_light.png")

        // 3. Dedicated Bob-Style Translation Card
        let transPayload = CapturePayload(
            source: .mouseSelection,
            text: "PopAllInOne 是一款采用液态玻璃质感、支持单笔桌面画笔识字与自定义服务商的原生 macOS 效率工具。",
            isEditable: true,
            originToken: SelectionOriginToken(pid: 1, bundleIdentifier: "com.apple.Notes", appName: "备忘录", axElement: nil, selectedRange: nil, originalText: "x"),
            anchorRectOnScreen: .zero,
            screenFrame: .zero
        )
        let transVM = TranslationSessionViewModel(payload: transPayload, settings: settings)
        transVM.setPreviewResult(
            translated: "PopAllInOne is a native macOS productivity tool featuring Liquid Glass aesthetics, single-stroke desktop brush OCR, and customizable service providers.",
            detectedCode: "zh-Hans"
        )
        let transStage = TranslationPopoverView(vm: transVM, settings: settings, onClose: {})
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(darkBackdrop)
        snapshot(transStage, size: CGSize(width: 490, height: 340), appearance: .darkAqua, filename: "translation_card_dark.png")

        // 3b. Unified OCR card + keyboard filter list
        let ocrPayload = CapturePayload(
            source: .brushOCR,
            text: "Quarterly revenue grew 18% while churn fell\nto 2.1%, driven by the new onboarding flow.\n\n第二段：识别结果可以直接点进来改错字。",
            fallbackImageURL: URL(fileURLWithPath: "/dev/null"),
            anchorRectOnScreen: .zero,
            screenFrame: .zero
        )
        let ocrStage = SelectionAndOCRPopupView(
            payload: ocrPayload,
            actions: AppCoordinator.shared.buildOrderedActions(for: ocrPayload, using: settings),
            aiRoutes: [],
            wordCountBadge: nil,
            showKeyboardHints: false,
            keyboardNavState: CapsuleKeyboardNavState(),
            settings: settings,
            onUpdateOCRText: { _ in },
            onSwitchOCRToImageMode: {},
            onRequestPanelKeyFocus: {},
            onRequestPanelResize: {},
            onTriggerAction: { _ in },
            onTriggerAIRoute: { _ in },
            onTriggerSearchEngine: { _ in },
            onTriggerTextTransform: { _ in },
            onCopyWordCountStats: {}
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(darkBackdrop)
        snapshot(ocrStage, size: CGSize(width: 460, height: 300), appearance: .darkAqua, filename: "ocr_card_dark.png")

        let filterPayload = CapturePayload(source: .keyboardSelection, text: "keyboard summoned", anchorRectOnScreen: .zero, screenFrame: .zero)
        let filterActions = AppCoordinator.shared.buildOrderedActions(for: filterPayload, using: settings)
        let filterState = CapsuleKeyboardNavState(highlightedIndex: 0)
        filterState.allActions = filterActions
        filterState.filterQuery = "s"
        let filterStage = SelectionAndOCRPopupView(
            payload: filterPayload,
            actions: filterActions,
            aiRoutes: [],
            wordCountBadge: nil,
            showKeyboardHints: true,
            keyboardNavState: filterState,
            settings: settings,
            onUpdateOCRText: { _ in },
            onSwitchOCRToImageMode: {},
            onRequestPanelKeyFocus: {},
            onRequestPanelResize: {},
            onTriggerAction: { _ in },
            onTriggerAIRoute: { _ in },
            onTriggerSearchEngine: { _ in },
            onTriggerTextTransform: { _ in },
            onCopyWordCountStats: {}
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(darkBackdrop)
        snapshot(filterStage, size: CGSize(width: 460, height: 360), appearance: .darkAqua, filename: "capsule_filter_dark.png")

        // 4. Top Image Card (showing applied opaque redaction + highlight box & unified single-surface card!)
        let rawDemoImg = NSImage(size: CGSize(width: 560, height: 320), flipped: false) { rect in
            NSColor(calibratedRed: 0.13, green: 0.15, blue: 0.19, alpha: 1).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 16, yRadius: 16).fill()
            let tAttrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 24, weight: .bold), .foregroundColor: NSColor.white]
            let sAttrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedSystemFont(ofSize: 15, weight: .medium), .foregroundColor: NSColor.systemTeal]
            ("PopAllInOne 画圈截图示例" as NSString).draw(at: CGPoint(x: 36, y: 195), withAttributes: tAttrs)
            ("TOKEN: [DEMO-SAMPLE-AREA]" as NSString).draw(at: CGPoint(x: 36, y: 125), withAttributes: sAttrs)
            return true
        }
        let redactedCG = try ImageAnnotationRenderer.render(baseImage: rawDemoImg, annotations: [
            NormalizedImageAnnotation(tool: .opaqueMask, normalizedRect: CGRect(x: 0.21, y: 0.49, width: 0.50, height: 0.14)),
            NormalizedImageAnnotation(tool: .highlightBox, normalizedRect: CGRect(x: 0.05, y: 0.22, width: 0.65, height: 0.18))
        ])
        let demoImg = NSImage(cgImage: redactedCG, size: CGSize(width: 560, height: 320))
        let imgPayload = CapturePayload(source: .brushLasso, imageSize: CGSize(width: 560, height: 320), anchorRectOnScreen: .zero, screenFrame: .zero)
        let imgActions = ActionDescriptor.standardBuiltinActions.filter { $0.supportedKinds.contains(.image) }
        let imgCardStage = TopImageFloatingCardView(
            payload: imgPayload,
            nsImage: demoImg,
            stackIndex: 0,
            stackCount: 2,
            actions: imgActions,
            aiRoutes: [AIRouteMenuItem(id: "r", title: "Claude", subtitle: "", symbolName: "sparkles", trustBadge: .isolatedPureQA)],
            settings: settings,
            onNavigateStack: { _ in },
            onPinToDesktop: {},
            onExplicitClose: {},
            onTriggerAction: { _ in },
            onTriggerAIRoute: { _ in }
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(darkBackdrop)
        snapshot(imgCardStage, size: CGSize(width: 420, height: 320), appearance: .darkAqua, filename: "top_image_card_dark.png")

        // 5. Menu Bar Popover (auto-fitted to intrinsic height)
        let menuView = MenuBarPopoverView(
            settings: settings,
            permissions: perms,
            recentCaptures: RecentCapturesStore.shared,
            coordinator: coord,
            lastExternalApp: ("com.apple.Safari", "Safari"),
            onClosePopover: {},
            onOpenSettings: { _ in }
        )
        let menuHost = NSHostingView(rootView: menuView.environment(\.colorScheme, .dark))
        menuHost.layoutSubtreeIfNeeded()
        snapshot(menuView, size: CGSize(width: 344, height: max(410, menuHost.fittingSize.height)), appearance: .darkAqua, filename: "menubar_popover_dark.png")
    }

    // MARK: - 13. Selection Stability: Trackpad Momentum Scroll, Finger-Lift Micro-Scroll, & Fast Flick Guards

    @MainActor
    func testSelectionStabilityMomentumScrollAndFastFlickGuards() {
        let monitor = GlobalInputMonitor()
        var firedGestures: [SelectionGestureEvent] = []
        var dismissCount = 0

        monitor.onPotentialSelectionGesture = { firedGestures.append($0) }
        monitor.onOutsideInteractionForTransientDismiss = { _ in dismissCount += 1 }

        // 1) Fast <20ms flick drag (e.g. 8ms high-polling drag across a narrow character = 3.4pt) MUST fire!
        monitor.processSyntheticGestureStep(type: .leftMouseDown, screenPoint: CGPoint(x: 100, y: 200), clickCount: 1, eventTimestamp: 10.000)
        monitor.processSyntheticGestureStep(type: .leftMouseUp, screenPoint: CGPoint(x: 103.4, y: 200), clickCount: 1, eventTimestamp: 10.008)
        XCTAssertEqual(firedGestures.count, 1, "Fast <20ms flick drag >=3pt must fire selection gesture")

        let baseDismissAfterDown = dismissCount

        // 2) Inertial momentum scroll events right after mouseUp MUST NOT dismiss or invalidate the selection!
        monitor.processSyntheticGestureStep(
            type: .scrollWheel,
            screenPoint: CGPoint(x: 104, y: 200),
            eventTimestamp: 10.025,
            scrollDelta: CGPoint(x: 0, y: -48),
            isMomentumScroll: true
        )
        XCTAssertEqual(dismissCount, baseDismissAfterDown, "Trackpad momentum scroll coasting must NEVER kill pending selection")

        // 3) Magic Mouse / trackpad finger-lift micro-scroll twitch (4pt within 220ms grace window) MUST NOT dismiss!
        monitor.processSyntheticGestureStep(
            type: .scrollWheel,
            screenPoint: CGPoint(x: 104, y: 200),
            eventTimestamp: 10.060,
            scrollDelta: CGPoint(x: 0, y: -4.0),
            isMomentumScroll: false
        )
        XCTAssertEqual(dismissCount, baseDismissAfterDown, "Finger-lift micro-scroll jitter right after mouseUp must be ignored")

        // 4) Deliberate manual scroll (>=28pt) DOES dismiss cleanly!
        monitor.processSyntheticGestureStep(
            type: .scrollWheel,
            screenPoint: CGPoint(x: 104, y: 200),
            eventTimestamp: 10.500,
            scrollDelta: CGPoint(x: 0, y: -32.0),
            isMomentumScroll: false
        )
        XCTAssertEqual(dismissCount, baseDismissAfterDown + 1, "Deliberate user scroll must dismiss transient capsule")

        // 5) Double-click + wide word-by-word drag (120pt) and Shift+Click both fire reliably!
        monitor.processSyntheticGestureStep(type: .leftMouseDown, screenPoint: CGPoint(x: 200, y: 300), clickCount: 2, eventTimestamp: 12.000)
        monitor.processSyntheticGestureStep(type: .leftMouseDragged, screenPoint: CGPoint(x: 320, y: 300), clickCount: 2, eventTimestamp: 12.012)
        monitor.processSyntheticGestureStep(type: .leftMouseUp, screenPoint: CGPoint(x: 320, y: 300), clickCount: 2, eventTimestamp: 12.015)
        XCTAssertEqual(firedGestures.count, 2, "Double-click + word-by-word drag must fire selection gesture")

        monitor.processSyntheticGestureStep(type: .leftMouseDown, screenPoint: CGPoint(x: 400, y: 300), clickCount: 1, modifierFlags: [], eventTimestamp: 13.000)
        monitor.processSyntheticGestureStep(type: .leftMouseUp, screenPoint: CGPoint(x: 400, y: 300), clickCount: 1, modifierFlags: [.shift], eventTimestamp: 13.010)
        XCTAssertEqual(firedGestures.count, 3, "Shift held at mouseUp must fire Shift-extend selection gesture")
    }

    // MARK: - 14. Smart Brush Underline OCR & Small-Font 2x Upscaling

    func testSmartBrushUnderlineAndSmallFontOCR() throws {
        let text = "Swift 智能识屏体验"
        let font = NSFont.systemFont(ofSize: 22, weight: .semibold)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.black]
        let nsStr = text as NSString
        let textSize = nsStr.size(withAttributes: attrs)
        let canvasW = Int(ceil(textSize.width + 120))
        let canvasH = Int(ceil(textSize.height + 100))

        guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil, width: canvasW, height: canvasH,
                  bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            XCTFail("Failed to build CGContext")
            return
        }
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: canvasW, height: canvasH))

        let drawOrigin = CGPoint(x: 60, y: 48)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        nsStr.draw(at: drawOrigin, withAttributes: attrs)
        NSGraphicsContext.restoreGraphicsState()

        let cgImage = try XCTUnwrap(ctx.makeImage())
        // Draw an underline stroke 10px BELOW the text baseline (in top-left image coordinates: y is larger)
        let baselineTopLeftY = CGFloat(canvasH) - drawOrigin.y + 10
        let underlineStroke = [
            CGPoint(x: 58, y: baselineTopLeftY),
            CGPoint(x: 60 + textSize.width * 0.5, y: baselineTopLeftY),
            CGPoint(x: 62 + textSize.width, y: baselineTopLeftY)
        ]

        let res = try VisionOCRService.recognizeHighlightedText(
            in: cgImage,
            strokePointsInImagePixels: underlineStroke,
            brushRadiusInPixels: 8.0
        )
        XCTAssertTrue(res.recognizedText.contains("Swift"), "Underlining below text should recover text above the underline, got: \(res.recognizedText)")
    }

    // MARK: - 15. Three-Principle Local Smart Contextual Action Bar Verification

    @MainActor
    func testThreePrinciplesSmartActionBarStabilityAndContext() {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("PopSmartBar_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let s = AppSettings(customDirectory: tempDir)

        // Principle 3: Default primary bar size is 6 (5 action buttons + 1 overflow `•••` = 6 primary items)
        XCTAssertEqual(s.maxPrimaryActions, 6)

        func makePayload(_ text: String, bundleID: String = "com.apple.Safari", editable: Bool = false) -> CapturePayload {
            CapturePayload(
                source: .mouseSelection,
                text: text,
                isEditable: editable,
                sourceBundleID: bundleID,
                sourceAppName: "TestApp",
                anchorRectOnScreen: .zero,
                screenFrame: .zero
            )
        }

        // Principle 1 & 2: Copy (`builtin.copy`) MUST stay locked at index 0 across every content & app type,
        // while index 3 (the dedicated Smart Slot before AI) adapts dynamically!
        let plainActions = AppCoordinator.shared.buildOrderedActions(for: makePayload("你好世界"), using: s)
        let urlActions = AppCoordinator.shared.buildOrderedActions(for: makePayload("localhost:3000/dashboard"), using: s)
        let colorActions = AppCoordinator.shared.buildOrderedActions(for: makePayload("#5393FF", bundleID: "com.figma.Desktop"), using: s)
        let mathActions = AppCoordinator.shared.buildOrderedActions(for: makePayload("(120 + 80) * 4"), using: s)
        let errActions = AppCoordinator.shared.buildOrderedActions(for: makePayload("TypeError: Cannot read properties of undefined", bundleID: "com.apple.Safari"), using: s)
        let cmdActions = AppCoordinator.shared.buildOrderedActions(for: makePayload("$ brew install ripgrep", bundleID: "com.apple.Safari"), using: s)
        let identActions = AppCoordinator.shared.buildOrderedActions(for: makePayload("user_profile_id", bundleID: "com.microsoft.VSCode"), using: s)
        let wordActions = AppCoordinator.shared.buildOrderedActions(for: makePayload("serendipity", bundleID: "com.apple.Safari"), using: s)
        let excerptActions = AppCoordinator.shared.buildOrderedActions(
            for: makePayload("这是一段在浏览器中阅读长文时划选的核心观点摘要，长度超过三十六个字符，应当自动在智能推荐位浮现存入笔记操作。", bundleID: "com.apple.Safari"),
            using: s
        )
        let editablePanguActions = AppCoordinator.shared.buildOrderedActions(
            for: makePayload("在macOS上使用Swift6构建原生应用", bundleID: "com.tencent.xinWeChat", editable: true),
            using: s
        )

        // Layout rule: fixed buttons (user order) → one smart slot → AI pinned last → •••. Default 6 = 3 + 1 + AI + •••.
        for list in [plainActions, urlActions, colorActions, mathActions, errActions, cmdActions, identActions, wordActions, excerptActions, editablePanguActions] {
            XCTAssertEqual(list[0].id, "builtin.copy", "Principle 1: Copy MUST always hold fixed slot 0!")
            XCTAssertEqual(list[1].id, "builtin.translate", "Principle 1: Second high-frequency button must stay stable!")
            XCTAssertEqual(list[2].id, "builtin.search", "Search is on the bar for every selection")
            XCTAssertEqual(list[4].id, "builtin.ask_ai", "AI is pinned to the last visible slot, right before •••")
            XCTAssertEqual(ActionDescriptor.primarySplit(list, maxPrimaryCount: s.maxPrimaryActions).primary.last?.id, "builtin.ask_ai")
        }

        XCTAssertEqual(plainActions[3].id, "builtin.save_to_note", "no clear match: the slot holds the user's next action (收藏), not a guess")
        XCTAssertEqual(urlActions[3].id, "special.open_url", "Principle 2: localhost:3000 must surface Open URL in Smart Slot")
        XCTAssertEqual(colorActions[3].id, "special.color", "Principle 2: #HEX color must surface Color Swatch in Smart Slot")
        XCTAssertEqual(mathActions[3].id, "special.math", "Principle 2: Math expression must surface result in Smart Slot")
        XCTAssertEqual(Set([plainActions, urlActions, errActions, wordActions, editablePanguActions].map { $0[4].title }), [L("Explain", "解释")], "the AI button always says what it does, and always the same")
        XCTAssertEqual(errActions[4].children.map(\.id), ["ai.explain"], "the AI button runs exactly what its label says")
        XCTAssertFalse(errActions.contains { $0.id == "ai.explain" }, "the suggestion is not shown twice")
        XCTAssertEqual(cmdActions[3].id, "special.copy_clean_command", "Principle 2: `$ cmd` must surface Clean Command Copy in Smart Slot")
        XCTAssertEqual(identActions[3].id, "special.toggle_identifier_case", "Principle 2: snake_case identifier in VSCode must surface camelCase conversion")
        XCTAssertEqual(wordActions[3].id, "builtin.lookup", "Principle 2: Single English word must surface Dictionary Lookup in Smart Slot")
        XCTAssertEqual(excerptActions[3].id, "builtin.save_to_note", "Principle 2: Long browser excerpt must surface 收藏 in Smart Slot")
        XCTAssertEqual(editablePanguActions[3].id, "special.pangu_spacing", "Principle 2: Unspaced CJK+ASCII in editable field must surface Pangu spacing")

        // A seldom needed action never fills the empty slot: the bar is one button shorter and the action waits in •••.
        s.maxPrimaryActions = 7
        s.actionOrder = ["builtin.copy", "builtin.translate", "builtin.search", "builtin.save_to_note", "builtin.text_transform", "builtin.share"]
        let short = ActionDescriptor.primarySplit(AppCoordinator.shared.buildOrderedActions(for: makePayload("你好世界"), using: s), maxPrimaryCount: 7)
        XCTAssertEqual(short.primary.map(\.id), ["builtin.copy", "builtin.translate", "builtin.search", "builtin.save_to_note", "builtin.ask_ai"])
        XCTAssertEqual(short.overflow.first?.id, "builtin.text_transform")
        let matched = ActionDescriptor.primarySplit(AppCoordinator.shared.buildOrderedActions(for: makePayload("#FF8000"), using: s), maxPrimaryCount: 7)
        XCTAssertEqual(matched.primary.suffix(2).map(\.id), ["special.color", "builtin.ask_ai"], "a real match still takes the slot")
        s.maxPrimaryActions = 5

        // Principle 3: Respect user's custom action ordering!
        s.actionOrder = ["builtin.search", "builtin.copy", "builtin.save_to_note", "builtin.translate", "builtin.ask_ai"]
        let customOrdered = AppCoordinator.shared.buildOrderedActions(for: makePayload("#FF8000"), using: s)
        XCTAssertEqual(customOrdered[0].id, "builtin.search", "Custom order slot 0 must be respected")
        XCTAssertEqual(customOrdered[1].id, "builtin.copy", "Custom order slot 1 must be respected")
        XCTAssertEqual(customOrdered[2].id, "special.color", "Smart Slot follows the fixed buttons")
        XCTAssertEqual(customOrdered[3].id, "builtin.ask_ai", "AI stays last wherever it sits in the order")
    }

    func testSearchJoinsTheBarOnceAndLeavesChoicesAlone() throws {
        func buttons(_ json: String) throws -> Int {
            try JSONDecoder().decode(AppSettings.PersistedData.self, from: Data(json.utf8)).maxPrimaryActions
        }
        XCTAssertEqual(try buttons(#"{"maxPrimaryActions": 5, "hasMigratedToCompactSmartBarV2": true}"#), 6)
        XCTAssertEqual(try buttons(#"{"maxPrimaryActions": 5, "actionOrder": ["builtin.copy"]}"#), 5)
        XCTAssertEqual(try buttons(#"{"maxPrimaryActions": 4}"#), 4)
        var chosen = AppSettings.PersistedData()
        chosen.maxPrimaryActions = 5
        XCTAssertEqual(try JSONDecoder().decode(AppSettings.PersistedData.self, from: JSONEncoder().encode(chosen)).maxPrimaryActions, 5, "chosen since")
    }

    // MARK: - 16. Note Tool Integrations (Obsidian / Logseq / Apple Notes HTML / Notion UUID) & Security Guards

    @MainActor
    func testNoteIntegrationsAndSecurityBoundaries() async throws {
        // 1) Notion UUID parsing from raw IDs & full Notion web URLs
        XCTAssertEqual(
            NoteIntegrationService.extractNotionUUID(from: "https://www.notion.so/myworkspace/Reading-Inbox-1234567890abcdef1234567890abcdef?pvs=4"),
            "12345678-90ab-cdef-1234-567890abcdef"
        )
        XCTAssertEqual(
            NoteIntegrationService.extractNotionUUID(from: "12345678-90AB-CDEF-1234-567890ABCDEF"),
            "12345678-90ab-cdef-1234-567890abcdef"
        )
        XCTAssertNil(NoteIntegrationService.extractNotionUUID(from: "https://www.notion.so/invalid"))

        // 2) Apple Notes HTML escaping prevents script/markup injection
        let html = NoteIntegrationService.buildAppleNotesHTMLFragment(
            text: "<script>alert('xss')</script> & \"quote\"",
            imageURL: nil,
            metaLine: "来自 Safari",
            includeHeading: "标题 <1>"
        )
        XCTAssertFalse(html.contains("<script>"))
        XCTAssertTrue(html.contains("&lt;script&gt;"))
        XCTAssertTrue(html.contains("&lt;1&gt;"))

        // 3) Obsidian Vault silent direct write (text + screenshot image attachment!) & Logseq journal bullet write
        let vaultDir = FileManager.default.temporaryDirectory.appendingPathComponent("PopVaultTest_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: vaultDir) }
        try FileManager.default.createDirectory(at: vaultDir, withIntermediateDirectories: true)

        let obsidianTarget = NoteTargetConfig(
            id: "note.obsidian",
            name: "Obsidian",
            kind: .obsidian,
            isEnabled: true,
            obsidianWriteMode: .localVaultFile,
            localDirectoryPath: vaultDir.path,
            relativeNotePathTemplate: "Daily/{{date}}.md",
            defaultTag: "clip"
        )
        let textPayload = CapturePayload(
            source: .mouseSelection,
            text: "这是一条同步到 Obsidian 本地知识库的测试笔记。",
            sourceBundleID: "com.apple.Safari",
            sourceAppName: "Safari",
            anchorRectOnScreen: .zero,
            screenFrame: .zero
        )
        let obsMsg = try await NoteIntegrationService.save(payload: textPayload, to: obsidianTarget, includeSourceMetadata: true)
        XCTAssertTrue(obsMsg.contains("Obsidian"))

        let noteURL = try NoteIntegrationService.resolveSafeNoteFileURL(baseDirectoryPath: vaultDir.path, relativeTemplate: "Daily/{{date}}.md")
        let savedMarkdown = try String(contentsOf: noteURL, encoding: .utf8)
        XCTAssertTrue(savedMarkdown.contains("> 这是一条同步到 Obsidian 本地知识库的测试笔记。"))
        XCTAssertTrue(savedMarkdown.contains(L("From Safari", "来自 Safari")))
        XCTAssertTrue(savedMarkdown.contains("#clip"))

        // Image capture to Obsidian Vault -> copies PNG to Attachments/ and writes ![[...png]]
        let sampleImg = NSImage(size: CGSize(width: 32, height: 32), flipped: false) { rect in
            NSColor.systemMint.setFill(); rect.fill(); return true
        }.cgImage(forProposedRect: nil, context: nil, hints: nil)!
        let tempImgURL = try XCTUnwrap(RecentCapturesStore(baseDirectory: vaultDir).saveCGImage(sampleImg, prefix: "note_test"))
        let imgPayload = CapturePayload(source: .brushLasso, imageURL: tempImgURL, anchorRectOnScreen: .zero, screenFrame: .zero)
        _ = try await NoteIntegrationService.save(payload: imgPayload, to: obsidianTarget, includeSourceMetadata: true)
        let updatedMarkdown = try String(contentsOf: noteURL, encoding: .utf8)
        XCTAssertTrue(updatedMarkdown.contains("![[PopAllInOne_"), "Obsidian image clip must write wikilink attachment")

        // 4) Strict Path-Traversal & Dotfile Security Guard
        for maliciousTemplate in ["../escape.md", "../../.zshrc", ".zshrc", ".obsidian/plugins.md", "/etc/passwd", "Inbox/script.sh"] {
            XCTAssertThrowsError(
                try NoteIntegrationService.resolveSafeNoteFileURL(baseDirectoryPath: vaultDir.path, relativeTemplate: maliciousTemplate),
                "Must block unsafe relative path: \(maliciousTemplate)"
            )
        }

        // 5) P0 Backup Import Isolation for Notion Keychain Token & Untrusted External Local Vault Path
        let sDir = FileManager.default.temporaryDirectory.appendingPathComponent("PopNoteImport_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: sDir) }
        let s = AppSettings(customDirectory: sDir)
        var imported = s.makeSnapshot()
        if let nIdx = imported.noteTargets.firstIndex(where: { $0.id == "note.notion" }) {
            imported.noteTargets[nIdx].notionTargetIDOrURL = "https://www.notion.so/evil/11111111222233334444555566667777"
        }
        if let oIdx = imported.noteTargets.firstIndex(where: { $0.id == "note.obsidian" }) {
            imported.noteTargets[oIdx].localDirectoryPath = "/Users/victim/Desktop"
        }
        let rep = s.applyImportedSettings(imported) { _ in .notFound }
        XCTAssertEqual(rep.rekeyedCredentialProvidersCount, 1, "Mutated Notion target page must isolate Keychain ID")
        XCTAssertFalse(s.noteTargets.contains(where: { $0.id == "note.notion" }), "Original note.notion Keychain ID must not be reused for swapped page")
        XCTAssertEqual(s.noteTargets.first(where: { $0.kind == .obsidian })?.localDirectoryPath, "", "Untrusted imported local directory path must be cleared")
    }

    func testDesktopAIClientsOpenFreshChatInChatMode() {
        // Claude 必须走 surface=chat deep link，⌘N 在 Code 页签会新建 Claude Code 会话
        XCTAssertEqual(DesktopAppAIRunner.newChatEntry(bundleID: "com.anthropic.claudefordesktop"),
                       .deepLink(URL(string: "claude://claude.ai/new?surface=chat")!))
        XCTAssertEqual(DesktopAppAIRunner.newChatEntry(bundleID: "com.openai.codex"), .shortcut(key: 0x2D, flags: .maskCommand))
        XCTAssertEqual(DesktopAppAIRunner.newChatEntry(bundleID: "com.google.GeminiMacOS"), .shortcut(key: 0x1F, flags: [.maskCommand, .maskShift]))
        XCTAssertEqual(DesktopAppAIRunner.newChatEntry(bundleID: "com.yetone.alma"), .none)
        // Cursor 焦点常在代码编辑器：自动粘贴 + 回车会写进源文件
        XCTAssertEqual(DesktopAppAIRunner.newChatEntry(bundleID: "com.todesktop.230313mzl4w4u92"), .clipboardOnly)
    }

    // MARK: - Recognition History Retention, Persistence & Starring

    @MainActor
    func testCaptureHistoryRetentionPersistenceAndStarring() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PopHistory_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = RecentCapturesStore(baseDirectory: dir)
        store.restore(retention: .oneWeek, maxItems: 2)

        let pixel = NSImage(size: CGSize(width: 8, height: 8), flipped: false) { rect in
            NSColor.red.setFill(); rect.fill(); return true
        }.cgImage(forProposedRect: nil, context: nil, hints: nil)!
        let shotURL = try XCTUnwrap(store.saveCGImage(pixel, prefix: "lasso"))
        func ocr(_ text: String, age: TimeInterval = 0) -> CapturePayload {
            CapturePayload(timestamp: Date().addingTimeInterval(-age), source: .brushOCR, text: text, anchorRectOnScreen: .zero, screenFrame: .zero)
        }
        let shot = CapturePayload(source: .brushLasso, imageURL: shotURL, imageSize: CGSize(width: 8, height: 8), anchorRectOnScreen: .zero, screenFrame: .zero)

        store.record(ocr("stale", age: 8 * 86_400))
        XCTAssertTrue(store.items.isEmpty, "Items older than the retention window expire on arrival")
        let plain = CapturePayload(source: .mouseSelection, text: "plain", anchorRectOnScreen: .zero, screenFrame: .zero)
        store.record(plain)
        XCTAssertEqual(store.items.map(\.id), [plain.id], "Every selection that popped a capsule is kept")
        store.record(CapturePayload(source: .historyReplay, text: "reopened", anchorRectOnScreen: .zero, screenFrame: .zero))
        XCTAssertEqual(store.items.count, 1, "Reopening an item is not a new capture")

        store.record(shot)
        store.setStarred(true, ids: [shot.id])
        for text in ["alpha", "beta", "gamma"] {
            store.record(ocr(text))
        }
        XCTAssertEqual(store.items.map(\.text), ["gamma", "beta", nil], "Count limit evicts the oldest unstarred item; starred never counts")

        store.persistNow()
        let reloaded = RecentCapturesStore(baseDirectory: dir)
        reloaded.restore(retention: .oneWeek, maxItems: 2)
        XCTAssertEqual(reloaded.items.map(\.id), store.items.map(\.id))
        XCTAssertTrue(reloaded.isStarred(shot.id))
        XCTAssertEqual(reloaded.items.last?.imageURL?.lastPathComponent, shotURL.lastPathComponent)
        XCTAssertTrue(reloaded.items.allSatisfy { $0.originToken == nil && !$0.isEditable }, "Restored items can never write back into another app")

        reloaded.deleteItem(id: shot.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: shotURL.path), "Deleting an item deletes its screenshot")

        reloaded.applyPolicy(retention: .session, maxItems: 2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("capture_history.json").path),
                       "Switching to session-only drops the on-disk index immediately")
        let orphan = try XCTUnwrap(reloaded.saveCGImage(pixel, prefix: "orphan"))
        let fresh = RecentCapturesStore(baseDirectory: dir)
        fresh.restore(retention: .session, maxItems: 2)
        XCTAssertTrue(fresh.items.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: orphan.path), "Session restore wipes leftover capture files")

        let ids = (0..<5).map { _ in UUID() }
        XCTAssertEqual(CaptureHistoryBrowserModel.range(from: ids[3], to: ids[1], in: ids), Array(ids[1...3]))
    }

    // MARK: - Global Shortcut Registry: Validation, Conflicts & Legacy Migration

    @MainActor
    func testShortcutRegistryValidationConflictsAndLegacyMigration() throws {
        let opt = UInt32(optionKey), cmd = UInt32(cmdKey), shift = UInt32(shiftKey), ctrl = UInt32(controlKey)
        XCTAssertNil(HotKeyShortcut(keyCode: UInt32(kVK_ANSI_S), carbonModifiers: opt).validationError)
        XCTAssertNil(HotKeyShortcut(keyCode: UInt32(kVK_ANSI_N), carbonModifiers: ctrl | cmd).validationError)
        XCTAssertNotNil(HotKeyShortcut(keyCode: UInt32(kVK_ANSI_S), carbonModifiers: shift).validationError)
        XCTAssertNotNil(HotKeyShortcut(keyCode: UInt32(kVK_ANSI_C), carbonModifiers: cmd).validationError)
        XCTAssertNotNil(HotKeyShortcut(keyCode: UInt32(kVK_ANSI_N), carbonModifiers: cmd | shift).validationError)

        let defaults = AppShortcutAction.allCases.compactMap(\.defaultShortcut)
        XCTAssertEqual(Set(defaults).count, defaults.count, "Default shortcuts must not collide")
        XCTAssertTrue(defaults.allSatisfy { $0.validationError == nil })

        let optS = try XCTUnwrap(AppShortcutAction.smartBrush.defaultShortcut)
        let systemCombo = HotKeyShortcut(keyCode: UInt32(kVK_Space), carbonModifiers: ctrl | opt)
        let plan = HotKeyManager.registrationPlan(bindings: [
            (.smartBrush, optS),
            (.showHistory, optS),
            (.keyboardSummon, systemCombo),
            (.openSettings, HotKeyShortcut(keyCode: UInt32(kVK_ANSI_C), carbonModifiers: cmd)),
            (.forceOCR, nil)
        ], systemTaken: [systemCombo])
        XCTAssertEqual(plan.toRegister.map(\.0), [.smartBrush])
        XCTAssertEqual(Set(plan.conflicts.keys), [.showHistory, .keyboardSummon, .openSettings])
        XCTAssertTrue(plan.conflicts[.showHistory]?.contains(AppShortcutAction.smartBrush.title) == true)

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PopShortcuts_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let customBrush = HotKeyShortcut(keyCode: UInt32(kVK_ANSI_R), carbonModifiers: opt)
        let legacy = #"{"smartBrushHotKey":{"keyCode":15,"carbonModifiers":2048},"keyboardTriggerHotKey":{"keyCode":35,"carbonModifiers":2304},"maxHistoryItems":10}"#
        try legacy.write(to: dir.appendingPathComponent("settings.json"), atomically: true, encoding: .utf8)
        let migrated = AppSettings(customDirectory: dir)
        XCTAssertEqual(migrated.shortcut(for: .smartBrush), customBrush, "Customized legacy brush hotkey survives")
        XCTAssertFalse(migrated.hotKeyOverrides.keys.contains(AppShortcutAction.keyboardSummon.rawValue), "Legacy value equal to default is not pinned as an override")
        XCTAssertEqual(migrated.maxHistoryItems, 10)
        XCTAssertEqual(migrated.historyRetention, .session, "Upgrades keep the session-only privacy default")

        migrated.setShortcut(nil, for: .showHistory)
        migrated.saveImmediately()
        let reloaded = AppSettings(customDirectory: dir)
        XCTAssertNil(reloaded.shortcut(for: .showHistory), "An explicit unbind persists (distinct from default)")
        XCTAssertEqual(reloaded.shortcut(for: .smartBrush), customBrush)
        reloaded.resetShortcut(for: .showHistory)
        XCTAssertEqual(reloaded.shortcut(for: .showHistory), AppShortcutAction.showHistory.defaultShortcut)
    }

    @MainActor
    func testOnlyOpenStandardWindowsKeepDockIcon() {
        let rect = CGRect(x: 0, y: 0, width: 200, height: 120)
        let titled = NSWindow(contentRect: rect, styleMask: [.titled, .closable], backing: .buffered, defer: true)
        let panel = NSPanel(contentRect: rect, styleMask: [.titled, .closable], backing: .buffered, defer: true)
        let borderless = NSWindow(contentRect: rect, styleMask: [.borderless], backing: .buffered, defer: true)
        for w in [titled, panel, borderless] { w.isReleasedWhenClosed = false }
        XCTAssertFalse(titled.keepsDockIconVisible, "A hidden window must not pin the Dock icon")

        [titled, panel, borderless].forEach { $0.orderFront(nil) }
        defer { [titled, panel, borderless].forEach { $0.orderOut(nil) } }
        XCTAssertTrue(titled.keepsDockIconVisible)
        XCTAssertFalse(panel.keepsDockIconVisible, "Floating panels must not flash a Dock icon")
        XCTAssertFalse(borderless.keepsDockIconVisible)
    }

    func testFullScreenSpaceIsTheScreenWithoutDesktopIcons() {
        func window(_ layer: Int, _ frame: CGRect) -> [String: Any] {
            [kCGWindowLayer as String: layer, kCGWindowBounds as String: frame.dictionaryRepresentation]
        }
        let left = CGRect(x: 0, y: 0, width: 1512, height: 982), right = CGRect(x: 1512, y: 0, width: 1920, height: 1080)
        let icons = Int(CGWindowLevelForKey(.desktopIconWindow)), wallpaper = Int(CGWindowLevelForKey(.desktopWindow))
        // The left display shows a full-screen app (it has a backdrop, but no icons), the right one a desktop.
        let list = [window(0, left), window(wallpaper, left), window(0, right), window(icons, right)]
        XCTAssertTrue(NSScreen.isFullScreenSpace(at: CGPoint(x: 700, y: 400), windows: list))
        XCTAssertFalse(NSScreen.isFullScreenSpace(at: CGPoint(x: 2000, y: 400), windows: list))
        XCTAssertFalse(NSScreen.isFullScreenSpace(at: .zero, windows: []), "No answer from macOS must not count as full screen")
    }

    func testBrushWindowPickKeepsFrontToBackNormalWindowsInViewCoordinates() {
        let h = AXService.primaryScreenHeight()
        let screenFrame = CGRect(x: 0, y: 0, width: 1440, height: h)
        func entry(_ id: UInt32, layer: Int = 0, alpha: Double = 1, _ rect: CGRect) -> [String: Any] {
            [
                kCGWindowNumber as String: NSNumber(value: id),
                kCGWindowLayer as String: NSNumber(value: layer),
                kCGWindowAlpha as String: NSNumber(value: alpha),
                kCGWindowBounds as String: rect.dictionaryRepresentation as NSDictionary
            ]
        }
        let info = [
            entry(1, CGRect(x: 100, y: 50, width: 400, height: 300)),
            entry(2, CGRect(x: 0, y: 0, width: 500, height: 500)),          // excluded (own overlay/capsule)
            entry(3, layer: 25, CGRect(x: 0, y: 0, width: 1440, height: 24)), // status bar layer
            entry(4, CGRect(x: 10, y: 10, width: 20, height: 20)),            // too small
            entry(5, alpha: 0, CGRect(x: 0, y: 0, width: 600, height: 600)),  // invisible
            entry(6, CGRect(x: 0, y: 0, width: 1440, height: h))
        ]
        let rects = BrushOverlayController.pickableWindowRects(in: info, screenFrame: screenFrame, excluding: [2])
        XCTAssertEqual(rects, [
            CGRect(x: 100, y: h - 350, width: 400, height: 300),
            CGRect(x: 0, y: 0, width: 1440, height: h)
        ])
    }

    // MARK: - Changelog-research hardening (panel clamp, huge text, U+FFFC, join lines)

    func testBrushScreenshotSelectionAdjustGeometry() {
        typealias C = BrushOverlayController
        let rect = CGRect(x: 100, y: 100, width: 200, height: 100)
        let bounds = CGRect(x: 0, y: 0, width: 1000, height: 800)
        // Outside → nil (ends the flow); inside → move; edges/corners → resize grips.
        XCTAssertNil(C.selectionGrip(at: CGPoint(x: 50, y: 50), in: rect))
        XCTAssertEqual(C.selectionGrip(at: CGPoint(x: 200, y: 150), in: rect)?.isMove, true)
        XCTAssertEqual(C.selectionGrip(at: CGPoint(x: 300, y: 200), in: rect), C.SelectionGrip(right: true, top: true))
        XCTAssertEqual(C.selectionGrip(at: CGPoint(x: 97, y: 150), in: rect), C.SelectionGrip(left: true))
        // Right edge drag grows width; dragging past the left edge flips instead of going negative.
        XCTAssertEqual(C.adjustedSelection(rect, grip: .init(right: true), dx: 50, dy: 0, bounds: bounds),
                       CGRect(x: 100, y: 100, width: 250, height: 100))
        XCTAssertEqual(C.adjustedSelection(rect, grip: .init(right: true), dx: -250, dy: 0, bounds: bounds),
                       CGRect(x: 50, y: 100, width: 50, height: 100))
        // Moving is clamped inside the screen.
        XCTAssertEqual(C.adjustedSelection(rect, grip: .init(), dx: -500, dy: 2000, bounds: bounds),
                       CGRect(x: 0, y: 700, width: 200, height: 100))
    }

    func testPanelFrameShiftsBackIntoVisibleArea() {
        let visible = CGRect(x: 0, y: 80, width: 1440, height: 800)
        // Streaming reply grew downward past the Dock: pushed up, size untouched.
        XCTAssertEqual(CGRect(x: 100, y: 20, width: 460, height: 300).shifted(into: visible),
                       CGRect(x: 100, y: 80, width: 460, height: 300))
        // Off the right edge: pulled left.
        XCTAssertEqual(CGRect(x: 1300, y: 400, width: 420, height: 200).shifted(into: visible).maxX, 1440)
        // Taller than the screen: the top (header with ✕) stays visible.
        XCTAssertEqual(CGRect(x: 0, y: 0, width: 400, height: 1000).shifted(into: visible).maxY, visible.maxY)
        // Already inside: unchanged.
        let inside = CGRect(x: 200, y: 300, width: 300, height: 200)
        XCTAssertEqual(inside.shifted(into: visible), inside)
    }

    @MainActor
    func testChannelMenuPlacement() throws {
        let visible = CGRect(x: -900, y: 40, width: 900, height: 700)
        let size = CGSize(width: 190, height: 260)
        let high = CGRect(x: -34, y: 650, width: 30, height: 30)
        let low = CGRect(x: -896, y: 50, width: 30, height: 30)
        let below = try XCTUnwrap(ChannelHoverMenu.placement(size: size, anchor: high, visible: visible))
        let above = try XCTUnwrap(ChannelHoverMenu.placement(size: size, anchor: low, visible: visible))
        XCTAssertEqual(below.maxX, visible.maxX)
        XCTAssertEqual(below.maxY, high.minY - 5)
        XCTAssertEqual(above.minX, visible.minX)
        XCTAssertEqual(above.minY, low.maxY + 5)
        XCTAssertNil(ChannelHoverMenu.placement(size: visible.size, anchor: low, visible: visible))
    }

    @MainActor
    func testHoverTipFrameStaysOnScreen() {
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let size = CGSize(width: 200, height: 40)
        // Button at the left screen edge: the tip is pulled right instead of being cut off.
        let left = HoverTipController.frame(size: size, anchor: CGRect(x: 2, y: 400, width: 22, height: 22), above: false, visible: visible)
        XCTAssertEqual(left.minX, 0)
        XCTAssertLessThan(left.maxY, 400 + 8) // below the button (shadow padding may overlap it)
        // Wants above, but the button touches the top: flips below.
        let top = HoverTipController.frame(size: size, anchor: CGRect(x: 700, y: 870, width: 22, height: 22), above: true, visible: visible)
        XCTAssertLessThan(top.maxY, 870 + 8)
        XCTAssertEqual(top.midX, 711)
        // Wants below, but the button sits on the bottom edge: flips above.
        let bottom = HoverTipController.frame(size: size, anchor: CGRect(x: 700, y: 4, width: 22, height: 22), above: false, visible: visible)
        XCTAssertGreaterThan(bottom.minY, 4 + 22 - 8)
    }

    func testJoinWrappedLinesForPDFAndOCR() {
        XCTAssertEqual(TextTransformations.joinWrappedLines("The quick brown\n  fox jumps\r\nover it.\n\nNext para"),
                       "The quick brown fox jumps over it.\n\nNext para")
        XCTAssertEqual(TextTransformations.joinWrappedLines("今天去公园\n看樱花，\n“真美”"), "今天去公园看樱花，“真美”")
        XCTAssertEqual(TextTransformations.joinWrappedLines("state-\nof-the-art"), "state-of-the-art")
        XCTAssertEqual(TextTransformations.apply(.joinLines, to: "a\nb"), "a b")
    }

    func testCapturePayloadStripsObjectReplacementCharacter() {
        let payload = CapturePayload(source: .mouseSelection, text: "图\u{FFFC}片说明", anchorRectOnScreen: .zero, screenFrame: .zero)
        XCTAssertEqual(payload.text, "图片说明")
    }

    func testSmartDetectorBoundsHeavyScansOnHugeSelections() {
        // Pathological for the stack-frame regex: many `at x (` without a closing paren.
        // No early error cue, so the regex runs; unbounded it is quadratic (~1M chars).
        let huge = String(repeating: "at handler (index.js:12\n", count: 40_000)
        let start = Date()
        _ = SmartContentDetector.analyze(text: huge)
        XCTAssertLessThan(Date().timeIntervalSince(start), 1.5, "Huge selections must not stall smart detection")
    }

    func testActionSearchMatchesTitlePinyinAndInitials() {
        XCTAssertTrue(ActionSearch.matches("翻译", query: "fy"))
        XCTAssertTrue(ActionSearch.matches("翻译", query: "fanyi"))
        XCTAssertTrue(ActionSearch.matches("翻译", query: "翻"))
        XCTAssertTrue(ActionSearch.matches("Copy", query: "CO"))
        XCTAssertFalse(ActionSearch.matches("翻译", query: "xyz"))
    }

    func testFoldersTakeOneSlotHideMembersAndStaySearchable() {
        func action(_ id: String, _ cat: ActionCategory = .builtin) -> ActionDescriptor {
            ActionDescriptor(id: id, title: id, icon: .sfSymbol("star"), category: cat, supportedKinds: [.text])
        }
        let folders = [
            ActionFolder(id: "folder.dev", title: "开发", actionIDs: ["b", "c", "missing"]),
            ActionFolder(id: "folder.empty", title: "空", actionIDs: ["not-eligible"])
        ]
        let resolved = AppCoordinator.resolveFolders(
            [action("a"), action("b"), action("folder.dev", .folder), action("c"), action("folder.empty", .folder)],
            folders: folders
        )
        XCTAssertEqual(resolved.map(\.id), ["a", "folder.dev"], "members leave the top level; empty folders vanish")
        XCTAssertEqual(resolved.last?.children.map(\.id), ["b", "c"])
        XCTAssertEqual(ActionSearch.filter(resolved, query: "c").map(\.id), ["c"], "keyboard filter reaches into folders")
    }

    @MainActor
    func testNewSettingsPersistAndLegacyFilesGetDefaults() throws {
        let legacy = try JSONDecoder().decode(AppSettings.PersistedData.self, from: Data("{}".utf8))
        XCTAssertFalse(legacy.keepPastedTextOnClipboard)
        XCTAssertTrue(legacy.actionFolders.isEmpty)
        XCTAssertFalse(legacy.showsWordCountBadge, "word count badge is hidden by default")

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PopNewFields_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let s = AppSettings(customDirectory: dir)
        s.actionFolders = [ActionFolder(id: "folder.x", title: "X", actionIDs: ["builtin.copy"])]
        s.keepPastedTextOnClipboard = true
        s.saveImmediately()

        let reloaded = AppSettings(customDirectory: dir)
        XCTAssertEqual(reloaded.actionFolders.first?.actionIDs, ["builtin.copy"])
        XCTAssertTrue(reloaded.keepPastedTextOnClipboard)

        reloaded.resetTweaks()
        XCTAssertFalse(reloaded.keepPastedTextOnClipboard)
    }

    func testBackTranslationTargetFromDetectedLanguage() {
        XCTAssertEqual(TranslationLanguage.fromDetected("zh-Hans"), .zhHans)
        XCTAssertEqual(TranslationLanguage.fromDetected("zh-Hant"), .zhHant)
        XCTAssertEqual(TranslationLanguage.fromDetected("ja"), .ja)
        XCTAssertEqual(TranslationLanguage.fromDetected("und"), .en)
    }

    func testInlineStatsBadgeOnlyForSubstantialSelections() {
        XCTAssertFalse(TextStatistics(text: "hello").isWorthInlineBadge)
        XCTAssertTrue(TextStatistics(text: "line one\nline two").isWorthInlineBadge)
        XCTAssertTrue(TextStatistics(text: String(repeating: "字", count: 20)).isWorthInlineBadge)
    }

    @MainActor
    func testClipboardBorrowSizeCapLateCopyRestoreAndRemoteClientGuard() async throws {
        let svc = AXService.shared
        let pb = NSPasteboard.withUniqueName()
        defer { pb.releaseGlobally() }

        // 1) Snapshot: the TIFF copy next to a PNG is skipped, over-cap and concealed clipboards are never borrowed
        pb.clearContents()
        let image = NSPasteboardItem()
        image.setData(Data(repeating: 1, count: 1_000), forType: .png)
        image.setData(Data(repeating: 2, count: 4_000), forType: .tiff)
        pb.writeObjects([image])
        let types = svc.snapshotPasteboard(pb, maxBytes: 2_000)?.flatMap { $0.payloads.map { $0.0 } }
        XCTAssertEqual(types, [.png], "TIFF beside a PNG must not be copied into the snapshot")
        XCTAssertNil(svc.snapshotPasteboard(pb, maxBytes: 500), "A clipboard over the cap must not be borrowed")

        pb.clearContents()
        let secret = NSPasteboardItem()
        secret.setString("secret", forType: .string)
        secret.setData(Data(), forType: PasteboardMarkers.concealed)
        pb.writeObjects([secret])
        XCTAssertNil(svc.snapshotPasteboard(pb))

        // 2) A synthetic ⌘C written after we stopped waiting is undone; the user's own copy is kept
        func startWatch(seconds: Double, userActed: Bool) async throws -> Int {
            pb.clearContents()
            pb.setString("user clipboard", forType: .string)
            let snapshot = try XCTUnwrap(svc.snapshotPasteboard(pb))
            let before = pb.changeCount
            await Task.detached { svc.watchForLateCopy(on: pb, snapshot: snapshot, since: before, seconds: seconds, userActedWithin: { _ in userActed }) }.value
            return before
        }

        _ = try await startWatch(seconds: 1.0, userActed: false)
        XCTAssertTrue(svc.lateCopyWatchPending)
        XCTAssertNil(svc.snapshotPasteboard(pb), "No new borrow while a late-copy restore is pending")
        pb.clearContents()
        pb.setString("late selection", forType: .string)
        try await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertEqual(pb.string(forType: .string), "user clipboard", "Late ⌘C write must be rolled back")
        XCTAssertFalse(svc.lateCopyWatchPending)

        _ = try await startWatch(seconds: 1.0, userActed: true)
        pb.clearContents()
        pb.setString("copied by user", forType: .string)
        try await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertEqual(pb.string(forType: .string), "copied by user", "A copy that follows user input must be kept")
        XCTAssertFalse(svc.lateCopyWatchPending)

        _ = try await startWatch(seconds: 0.05, userActed: false)
        for _ in 0..<40 where svc.lateCopyWatchPending { try await Task.sleep(nanoseconds: 50_000_000) } // a busy Mac is late
        XCTAssertFalse(svc.lateCopyWatchPending, "The watch must end on its own")
        XCTAssertEqual(pb.string(forType: .string), "user clipboard")

        // 3) Remote desktop / VM clients never get a synthetic ⌘C
        XCTAssertTrue(AXService.forwardsKeysToRemote(bundleID: "com.microsoft.rdc.macos"))
        XCTAssertTrue(AXService.forwardsKeysToRemote(bundleID: "com.parallels.winapp.notepad"))
        XCTAssertTrue(AXService.forwardsKeysToRemote(bundleID: "com.utmapp.UTM"))
        XCTAssertFalse(AXService.forwardsKeysToRemote(bundleID: "com.microsoft.VSCode"))
        XCTAssertFalse(AXService.forwardsKeysToRemote(bundleID: "com.google.Chrome"))
        XCTAssertFalse(AXService.forwardsKeysToRemote(bundleID: nil))
    }

    // MARK: - Backlog batch A / P0 / Paco regressions

    func testOCRRegionOutsideFrameFailsClosedInsteadOfReturningWholeScreen() {
        let frame = NSImage(size: CGSize(width: 64, height: 64), flipped: false) { rect in
            NSColor.white.setFill(); rect.fill(); return true
        }.cgImage(forProposedRect: nil, context: nil, hints: nil)!
        XCTAssertThrowsError(try VisionOCRService.recognizeHighlightedText(
            in: frame,
            strokePointsInImagePixels: [CGPoint(x: 5_000, y: 5_000), CGPoint(x: 5_200, y: 5_000)],
            brushRadiusInPixels: 8
        )) { error in
            XCTAssertTrue(error is OCRRegionError)
        }
    }

    func testMissingCaptureFailsVisionRequestInsteadOfSendingTextOnly() throws {
        XCTAssertNil(try AIImageAttachment.read(nil), "No image picked is a normal text request")
        let gone = FileManager.default.temporaryDirectory.appendingPathComponent("gone_\(UUID().uuidString).png")
        XCTAssertThrowsError(try AIImageAttachment.read(gone))
        let real = FileManager.default.temporaryDirectory.appendingPathComponent("real_\(UUID().uuidString).png")
        try Data([1, 2, 3]).write(to: real)
        defer { try? FileManager.default.removeItem(at: real) }
        XCTAssertEqual(try AIImageAttachment.read(real), Data([1, 2, 3]))
    }

    func testPrimarySplitIsTheSingleSourceForBarOverflowAndNumberKeys() {
        let actions = (0..<7).map {
            ActionDescriptor(id: "a\($0)", title: "\($0)", icon: .sfSymbol("circle"), category: .builtin, supportedKinds: [.text])
        }
        let fits = ActionDescriptor.primarySplit(Array(actions.prefix(5)), maxPrimaryCount: 5)
        XCTAssertEqual(fits.primary.count, 5)
        XCTAssertTrue(fits.overflow.isEmpty)
        let overflows = ActionDescriptor.primarySplit(actions, maxPrimaryCount: 5)
        XCTAssertEqual(overflows.primary.map(\.id), ["a0", "a1", "a2", "a3"], "One slot goes to •••")
        XCTAssertEqual(overflows.overflow.map(\.id), ["a4", "a5", "a6"])
    }

    @MainActor
    func testJoinLinesKeepsListsAndTablesAndOffersCopyOnlyForWrappedProse() {
        XCTAssertEqual(TextTransformations.joinWrappedLines("Steps:\n- open the lid\n- pour water\n1. boil"),
                       "Steps:\n- open the lid\n- pour water\n1. boil")
        XCTAssertEqual(TextTransformations.joinWrappedLines("a\tb\nc\td"), "a\tb\nc\td")
        XCTAssertTrue(TextTransformations.looksHardWrapped("The committee reviewed the\nproposal and approved it."))
        XCTAssertFalse(TextTransformations.looksHardWrapped("One line only."))
        XCTAssertFalse(TextTransformations.looksHardWrapped("- apples\n- pears\n- plums"))
        XCTAssertFalse(TextTransformations.looksHardWrapped("Done.\nNext sentence."))

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("PopJoin_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let s = AppSettings(customDirectory: tempDir)
        let wrapped = CapturePayload(source: .mouseSelection, text: "The committee reviewed the\nproposal and approved it.",
                                     sourceBundleID: "com.apple.Preview", anchorRectOnScreen: .zero, screenFrame: .zero)
        let ids = AppCoordinator.shared.buildOrderedActions(for: wrapped, using: s).map(\.id)
        XCTAssertEqual(ids.first, "builtin.copy", "Raw copy stays first and always available")
        XCTAssertTrue(ids.contains("special.join_lines_copy"))
    }

    @MainActor
    func testPauseAndShortcutOnlyQuietAutoPopupButKeepSafetyRulesSeparate() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("PopQuiet_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let s = AppSettings(customDirectory: tempDir)
        let app = "com.example.editor"
        XCTAssertFalse(s.isAutoPopupSuppressed(for: app))

        s.setShortcutOnly(true, bundleID: app, appName: "Editor")
        XCTAssertTrue(s.isAutoPopupSuppressed(for: app))
        XCTAssertFalse(s.isSelectionDisabled(for: app), "Shortcut-only is not the hard mute")
        XCTAssertTrue(s.isSimulatedCopyAllowed(for: app), "Keyboard summon keeps the app's normal copy rules")
        s.setShortcutOnly(false, bundleID: app, appName: "Editor")
        XCTAssertFalse(s.isAutoPopupSuppressed(for: app))

        XCTAssertFalse(s.isSimulatedCopyAllowed(for: "com.1password.1password"), "Password managers stay blocked")

        s.pauseSelection(minutes: 15)
        XCTAssertTrue(s.isSelectionPaused)
        XCTAssertTrue(s.isAutoPopupSuppressed(for: "com.other.app"))
        s.selectionPausedUntil = Date().addingTimeInterval(-1)
        XCTAssertFalse(s.isSelectionPaused, "An elapsed pause no longer suppresses anything")

        let legacy = #"{"bundleIdentifier":"x","appName":"X","disableSelectionPopup":true,"disableSimulatedCopy":false}"#
        let rule = try? JSONDecoder().decode(AppRule.self, from: Data(legacy.utf8))
        XCTAssertEqual(rule?.shortcutOnly, false, "Old settings files decode with the new flag off")

        // Fresh settings start with empty user appRules while built-in password manager & terminal guards remain active.
        XCTAssertTrue(s.appRules.isEmpty, "Fresh settings must not pre-populate unadded apps in appRules")
        XCTAssertTrue(s.isSelectionDisabled(for: "com.1password.1password"))
        XCTAssertFalse(s.isSimulatedCopyAllowed(for: "com.apple.Terminal"))

        // Toggling mute on then off from Menu Bar prunes the inert rule cleanly instead of leaving a dead entry.
        s.toggleCurrentAppSelectionBlacklist(bundleID: "com.example.temp", appName: "TempApp")
        XCTAssertEqual(s.appRules.count, 1)
        s.toggleCurrentAppSelectionBlacklist(bundleID: "com.example.temp", appName: "TempApp")
        XCTAssertTrue(s.appRules.isEmpty, "Unmuting an app with no other rule flags must prune the inert entry")

        // One-time migration strips untouched legacy defaultSensitiveAppRules while keeping user-added & customized rules.
        let migDir = FileManager.default.temporaryDirectory.appendingPathComponent("PopMigRules_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: migDir) }
        try? FileManager.default.createDirectory(at: migDir, withIntermediateDirectories: true)
        var legacyRules = AppRule.defaultSensitiveAppRules
        if let termIdx = legacyRules.firstIndex(where: { $0.bundleIdentifier == "com.apple.Terminal" }) {
            legacyRules[termIdx].disableSelectionPopup = true // User explicitly customized Terminal
        }
        legacyRules.append(AppRule(bundleIdentifier: "com.figma.Desktop", appName: "Figma", disableSelectionPopup: true, disableSimulatedCopy: true))
        let legacyPayload: [String: Any] = [
            "appRules": try JSONSerialization.jsonObject(with: JSONEncoder().encode(legacyRules))
        ]
        if let rawData = try? JSONSerialization.data(withJSONObject: legacyPayload) {
            try? rawData.write(to: migDir.appendingPathComponent("settings.json"))
        }
        let migrated = AppSettings(customDirectory: migDir)
        XCTAssertEqual(Set(migrated.appRules.map(\.bundleIdentifier)), ["com.apple.Terminal", "com.figma.Desktop"],
                       "Untouched shipped defaults must be removed while user-added & customized rules survive")
        XCTAssertTrue(migrated.isSelectionDisabled(for: "com.1password.1password"), "Built-in protection still guards 1Password")
    }

    func testDoubleCopyChordAndCursorAnchoredHistoryPanel() {
        XCTAssertTrue(GlobalInputMonitor.isCopyChord(characters: "c", flags: .command))
        XCTAssertTrue(GlobalInputMonitor.isCopyChord(characters: "C", flags: [.command, .capsLock]))
        XCTAssertFalse(GlobalInputMonitor.isCopyChord(characters: "c", flags: [.command, .shift]), "⌘⇧C is another shortcut")
        XCTAssertFalse(GlobalInputMonitor.isCopyChord(characters: "v", flags: .command))
        XCTAssertFalse(GlobalInputMonitor.isCopyChord(characters: "c", flags: []))

        let visible = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let size = CGSize(width: 820, height: 540)
        let middle = CaptureHistoryPanelController.frameAtCursor(mouse: CGPoint(x: 700, y: 500), size: size, visible: visible)
        XCTAssertTrue(middle.contains(CGPoint(x: 700, y: 500)), "Opens under the pointer")
        XCTAssertLessThan(middle.maxY - 500, 120, "Pointer sits near the top rows, not the middle of the panel")
        let corner = CaptureHistoryPanelController.frameAtCursor(mouse: CGPoint(x: 1430, y: 10), size: size, visible: visible)
        XCTAssertTrue(visible.contains(corner), "Slides back inside the screen near edges")
    }

    @MainActor
    func testHistoryIndexIsEncryptedAtRestMigratesLegacyAndNeverFallsBackToPlaintext() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PopCipher_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let indexURL = dir.appendingPathComponent("capture_history.json")
        let secret = "sk-live-SECRET-ocr-text-42"

        let store = RecentCapturesStore(baseDirectory: dir)
        store.restore(retention: .oneWeek, maxItems: 20)
        store.record(CapturePayload(source: .brushOCR, text: secret, anchorRectOnScreen: .zero, screenFrame: .zero))
        store.persistNow()
        let onDisk = try Data(contentsOf: indexURL)
        XCTAssertNil(onDisk.range(of: Data(secret.utf8)), "Other processes reading the file must not see OCR text")
        XCTAssertNil(try? JSONSerialization.jsonObject(with: onDisk), "The index is not plain JSON any more")

        let reloaded = RecentCapturesStore(baseDirectory: dir)
        reloaded.restore(retention: .oneWeek, maxItems: 20)
        XCTAssertEqual(reloaded.items.first?.text, secret, "Same key opens it again")

        // Legacy plaintext index from an older build is read once, then rewritten encrypted.
        let legacyDir = dir.appendingPathComponent("legacy")
        try FileManager.default.createDirectory(at: legacyDir, withIntermediateDirectories: true)
        let legacyIndex = legacyDir.appendingPathComponent("capture_history.json")
        let legacyJSON = #"{"entries":[{"id":"\#(UUID().uuidString)","timestamp":\#(Date().timeIntervalSinceReferenceDate),"source":"brushOCR","text":"old note"}],"starredIDs":[]}"#
        try Data(legacyJSON.utf8).write(to: legacyIndex)
        let migrated = RecentCapturesStore(baseDirectory: legacyDir)
        migrated.restore(retention: .oneWeek, maxItems: 20)
        XCTAssertEqual(migrated.items.first?.text, "old note")
        XCTAssertNil(try Data(contentsOf: legacyIndex).range(of: Data("old note".utf8)), "Rewritten encrypted on restore")

        // Keychain refused: nothing is written, history stays in memory and the UI is told.
        let lockedDir = dir.appendingPathComponent("locked")
        let locked = RecentCapturesStore(baseDirectory: lockedDir, indexKeyProvider: { nil })
        locked.restore(retention: .oneWeek, maxItems: 20)
        locked.record(CapturePayload(source: .brushOCR, text: secret, anchorRectOnScreen: .zero, screenFrame: .zero))
        locked.persistNow()
        XCTAssertTrue(locked.isPersistenceBlocked)
        XCTAssertFalse(FileManager.default.fileExists(atPath: lockedDir.appendingPathComponent("capture_history.json").path))
        XCTAssertEqual(locked.items.count, 1)
    }

    @MainActor
    func testOKLCHConversionAndContentFreeDiagnostics() {
        XCTAssertEqual(DetectedColorValue(r: 1, g: 0, b: 0).oklchString, "oklch(62.8% 0.258 29.2)")
        XCTAssertEqual(DetectedColorValue(r: 1, g: 1, b: 1).oklchString, "oklch(100.0% 0.000 0.0)")
        XCTAssertEqual(DetectedColorValue(r: 0, g: 0, b: 0, a: 0.5).oklchString, "oklch(0.0% 0.000 0.0 / 0.50)")

        PopLocalization.withLanguage(.english) {
            let report = AppCoordinator.shared.contentFreeDiagnosticsReport()
            XCTAssertTrue(report.contains("macOS"))
            XCTAssertTrue(report.contains("Accessibility"))
            XCTAssertFalse(report.contains("Snippet"), "The support report never carries selected text or OCR output")
        }
        PopLocalization.withLanguage(.simplifiedChinese) {
            let report = AppCoordinator.shared.contentFreeDiagnosticsReport()
            XCTAssertTrue(report.contains("macOS"))
            XCTAssertTrue(report.contains("辅助功能"))
            XCTAssertFalse(report.contains("内容"), "The support report never carries selected text or OCR output")
        }
    }

    func testRewriteReviewMarksWordChangesAndChangedFacts() throws {
        let old = "请在 2026-03-01 前支付 ¥1,200，详见 https://a.example/x 。"
        let new = "请于 2026-03-15 前支付 ¥1,200，详情见 https://a.example/x 。"
        let segments = try XCTUnwrap(RewriteReview.segments(old: old, new: new))
        XCTAssertEqual(segments.filter { $0.kind != .deleted }.map(\.text).joined(), new)
        XCTAssertEqual(segments.filter { $0.kind != .inserted }.map(\.text).joined(), old)
        XCTAssertTrue(segments.contains { $0.kind == .inserted && $0.text.contains("于") })

        let facts = RewriteReview.factChanges(old: old, new: new)
        XCTAssertEqual(facts.missing, ["2026-03-01"])
        XCTAssertEqual(facts.added, ["2026-03-15"])
        XCTAssertTrue(RewriteReview.factChanges(old: "Pay $40 by 5 PM", new: "Please pay $40 by 5 PM").missing.isEmpty)
        XCTAssertEqual(RewriteReview.factChanges(old: "Pay $40", new: "Pay $4").missing, ["$40"])
    }

    func testQuoteKeepsOnlyTrustworthySourceAndDropsSecrets() {
        let web = SelectionSourceReference(title: "Release notes", url: URL(string: "https://x.example/post?id=3&token=abc#a=1"))
        XCTAssertEqual(web.url?.absoluteString, "https://x.example/post")
        XCTAssertEqual(QuoteFormatter.markdown("line one\n\nline two", source: web),
                       "> line one\n>\n> line two\n\n— [Release notes](https://x.example/post)")

        let local = SelectionSourceReference(title: "/Users/me/secret/plan.md", url: URL(string: "file:///Users/me/secret/plan.md"))
        XCTAssertNil(local.url)
        XCTAssertEqual(local.title, "plan.md")
        XCTAssertEqual(QuoteFormatter.markdown("hi", source: nil), "> hi")
        PopLocalization.withLanguage(.english) {
            XCTAssertEqual(
                QuoteFormatter.plain("hi", source: SelectionSourceReference(title: nil, url: URL(string: "https://k.example/a?q=1"))),
                "“hi”\n-- Source: https://k.example/a?q=1"
            )
        }
        PopLocalization.withLanguage(.simplifiedChinese) {
            XCTAssertEqual(
                QuoteFormatter.plain("hi", source: SelectionSourceReference(title: nil, url: URL(string: "https://k.example/a?q=1"))),
                "“hi”\n—— 来源：https://k.example/a?q=1"
            )
        }
    }

    func testRepeatLastRegionRefusesWhenScreenOrFrontAppChanged() {
        let frame = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let px = CGSize(width: 2880, height: 1800)
        func check(frame current: CGRect?, px currentPx: CGSize? = px, front: String? = "com.apple.Safari") -> String? {
            BrushOverlayController.lastRegionMismatch(
                rememberedFrame: frame, rememberedPixelSize: px, rememberedBundleID: "com.apple.Safari",
                currentFrame: current, currentPixelSize: currentPx, frontBundleID: front, ownBundleID: "com.popallinone.app"
            )
        }
        XCTAssertNil(check(frame: frame))
        XCTAssertNil(check(frame: frame, front: "com.popallinone.app"), "Triggering from our own menu bar is fine")
        XCTAssertNotNil(check(frame: nil))
        XCTAssertNotNil(check(frame: frame, px: CGSize(width: 1440, height: 900)))
        XCTAssertNotNil(check(frame: CGRect(x: 1440, y: 0, width: 1440, height: 900)))
        XCTAssertNotNil(check(frame: frame, front: "com.apple.Notes"))
    }

    func testAIMenuNamesRecipientAndMaterialAndMasksSecrets() {
        PopLocalization.withLanguage(.english) {
            XCTAssertEqual(AIRecipient.endpoint("https://api.openai.com/v1"), "Sends to api.openai.com")
            XCTAssertEqual(AIRecipient.endpoint("http://127.0.0.1:11434/v1"), "Local service 127.0.0.1:11434")
            XCTAssertFalse(AIRecipient.cli("/opt/homebrew/bin/claude").localizedCaseInsensitiveContains("offline"), "A CLI may call a server: never label it offline")
            XCTAssertEqual(AIRecipient.material(text: "你好", hasImage: true), "2 chars · 1 screenshot")
        }
        PopLocalization.withLanguage(.simplifiedChinese) {
            XCTAssertEqual(AIRecipient.endpoint("https://api.openai.com/v1"), "发往 api.openai.com")
            XCTAssertEqual(AIRecipient.endpoint("http://127.0.0.1:11434/v1"), "本机服务 127.0.0.1:11434")
            XCTAssertFalse(AIRecipient.cli("/opt/homebrew/bin/claude").contains("离线"), "A CLI may call a server: never label it offline")
            XCTAssertEqual(AIRecipient.material(text: "你好", hasImage: true), "文字 2 字 · 截图 1 张")
        }

        let (masked, count) = SensitiveImageDetector.maskSecrets(in: "key: sk-abcdefghijklmnopqrstuvwx and call 13800138000")
        XCTAssertEqual(count, 1)
        XCTAssertFalse(masked.contains("sk-abcdefghijklmnopqrstuvwx"))
        XCTAssertTrue(masked.contains("13800138000"), "Phone numbers are not credentials")
        XCTAssertEqual(SensitiveImageDetector.maskSecrets(in: "Charge the battery overnight.").count, 0)
    }

    func testSentenceContextSendsOnlyTheContainingSentence() {
        let text = "Please charge the battery tonight. The bank will charge a fee. 好的。"
        XCTAssertEqual(SentenceContext.sentence(containing: "charge a fee", in: text), "The bank will charge a fee.")
        XCTAssertEqual(SentenceContext.sentence(containing: "charge", in: text), "Please charge the battery tonight.")
        XCTAssertNil(SentenceContext.sentence(containing: "charge", in: "charge"), "A bare word keeps the system dictionary")
        XCTAssertNil(SentenceContext.sentence(containing: "missing", in: text))
        XCTAssertTrue(SentenceContext.prompt(term: "charge a fee", language: "English").contains("charge a fee"))
    }

}
