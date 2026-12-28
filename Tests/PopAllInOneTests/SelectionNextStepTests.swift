import AppKit
import XCTest
@testable import PopAllInOneCore

/// What can be done next with a selection or a screenshot: asking, rewriting in place, spelling, reading aloud, copying,
/// quiet websites, annotating, and plugin updates.
@MainActor
final class SelectionNextStepTests: XCTestCase {
    private func throwawaySettings() -> AppSettings {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return AppSettings(customDirectory: folder)
    }

    private func route(_ id: String, here: Bool = false, app: Bool = false) -> AIRouteMenuItem {
        AIRouteMenuItem(id: id, title: id, subtitle: "", symbolName: "sparkles", trustBadge: .isolatedPureQA, answersHere: here, isInstalledApp: app)
    }

    // MARK: Asking and rewriting

    func testRewritesAreOfferedOnlyWhereTheTextCanBeReplaced() {
        func menu(_ text: String, editable: Bool, engine: String?) -> AIOperationMenu {
            .build(kind: .text, text: text, isEditable: editable, appCategory: .general, analysis: SmartContentDetector.analyze(text: text), userPrompts: CustomPromptAction.defaultPrompts, inPlaceEngine: engine)
        }
        let prose = "我觉得这个方案还可以再改改，你看看怎么样呢"
        let editable = menu(prose, editable: true, engine: "Stub")
        XCTAssertEqual(editable.inPlace.map(\.id), AIOperationMenu.rewriteIDs)
        XCTAssertTrue(Set(editable.recommended.map(\.id) + editable.common.map(\.id)).isDisjoint(with: AIOperationMenu.rewriteIDs), "listed once")
        XCTAssertTrue(menu(prose, editable: false, engine: "Stub").inPlace.isEmpty, "a web page cannot be rewritten")
        XCTAssertTrue(menu(prose, editable: true, engine: nil).inPlace.isEmpty, "no AI that answers here")
        XCTAssertTrue(menu("TypeError: Cannot read properties of undefined (reading 'map')\n    at App.render (app.js:42:13)", editable: true, engine: "Stub").inPlace.isEmpty)
    }

    func testAQuestionGoesToAnAppOnThisMacAndARewriteToAnAIThatAnswersHere() throws {
        let settings = throwawaySettings()
        settings.preferredAIRoute = .directAPI
        settings.activeAPIProviderID = "a"
        let web = route("route.app.web.deepseek"), app = route("route.app.app.doubao", app: true)
        let api = route("route.api.a", here: true), cli = route("route.cli.claude", here: true)
        let all = [web, app, api, cli]
        XCTAssertEqual(settings.askRoute(in: all, lastUsed: nil)?.id, app.id)
        XCTAssertEqual(settings.askRoute(in: all, lastUsed: cli.id)?.id, cli.id, "the one picked last time")
        XCTAssertEqual(settings.askRoute(in: [web, api], lastUsed: "gone")?.id, api.id, "without an app, the default AI rather than a website")
        XCTAssertNil(settings.askRoute(in: [], lastUsed: nil))

        XCTAssertEqual(settings.inPlaceRoute(in: all)?.id, api.id)
        XCTAssertNil(settings.inPlaceRoute(in: [web, app, cli]), "a chosen API that cannot be used is not replaced behind the user's back")
        settings.preferredAIRoute = .desktopApp
        XCTAssertEqual(settings.inPlaceRoute(in: all)?.id, api.id, "an app cannot write back; the first that answers here does")
        XCTAssertNil(settings.inPlaceRoute(in: [web, app]))
        let plugin = route("route.plugin.x", here: true)
        XCTAssertNil(settings.inPlaceRoute(in: [web, app, plugin]), "a plugin's program runs only where the user picks it")
        XCTAssertNil(settings.askRoute(in: [plugin], lastUsed: nil))
        // Only the user makes a plugin the default. When it is missing, nothing else takes its place.
        settings.setDefaultAIRoute(plugin.id)
        XCTAssertEqual([settings.defaultAIRoute(in: all + [plugin]), settings.inPlaceRoute(in: all + [plugin]), settings.askRoute(in: all + [plugin], lastUsed: nil)].map { $0?.id }, Array(repeating: plugin.id, count: 3))
        XCTAssertNil(settings.defaultAIRoute(in: all) ?? settings.inPlaceRoute(in: all) ?? settings.askRoute(in: all, lastUsed: nil))
        settings.setDefaultAIRoute(app.id)
        XCTAssertEqual(settings.defaultPluginAI, "")
        settings.preferredDesktopAIAppID = ""

        // "Command line first": without one the next best AI is simply used, the app on this Mac before a website.
        settings.preferredAIRoute = .autoCLI
        XCTAssertEqual(settings.defaultAIRoute(in: [web, app])?.id, app.id)
        XCTAssertEqual(settings.defaultAIRoute(in: [web, app, api])?.id, api.id)
        XCTAssertEqual(settings.inPlaceRoute(in: [web, app, route("route.api.b", here: true)])?.id, "route.api.b")

        let ollama = try XCTUnwrap(settings.apiProviders.first { $0.baseURL.contains("127.0.0.1") })
        let local = route("route.api.\(ollama.id)", here: true)
        XCTAssertNil(settings.inPlaceRoute(in: [web, app, local]), "listed without anyone knowing that it runs")
        settings.setDefaultAIRoute(local.id)
        XCTAssertEqual(settings.inPlaceRoute(in: [web, app, local])?.id, local.id)
    }

    func testClipboardComesBackAfterSendingUnlessTheUserCopiedSomething() throws {
        let pb = NSPasteboard(name: .init("PopSend_\(UUID().uuidString)"))
        defer { pb.releaseGlobally() }
        func put(_ s: String) -> Int { pb.clearContents(); pb.setString(s, forType: .string); return pb.changeCount }
        _ = put("the user's")
        let saved = try XCTUnwrap(AXService.shared.snapshotPasteboard(pb))
        let sent = put("sent to the AI")
        DesktopAppAIRunner.restoreClipboard(saved, to: pb, ifStill: sent)
        XCTAssertEqual(pb.string(forType: .string), "the user's")

        let again = put("sent to the AI")
        _ = put("copied while waiting")
        DesktopAppAIRunner.restoreClipboard(saved, to: pb, ifStill: again)
        XCTAssertEqual(pb.string(forType: .string), "copied while waiting")
    }

    func testDoubaoIsAddedOnceForExistingUsers() throws {
        func decoded(_ json: String) throws -> AppSettings.PersistedData { try JSONDecoder().decode(AppSettings.PersistedData.self, from: Data(json.utf8)) }
        let old = try decoded(#"{"enabledDesktopAIAppBundleIDs":["com.anthropic.claudefordesktop"]}"#)
        XCTAssertEqual(old.enabledDesktopAIAppBundleIDs, ["com.anthropic.claudefordesktop", "com.bot.pc.doubao"])
        var off = old
        off.enabledDesktopAIAppBundleIDs = ["com.anthropic.claudefordesktop"]
        off.hasAddedDoubaoV1 = true
        let again = try JSONDecoder().decode(AppSettings.PersistedData.self, from: JSONEncoder().encode(off))
        XCTAssertEqual(again.enabledDesktopAIAppBundleIDs, ["com.anthropic.claudefordesktop"], "switched off stays off")
    }

    func testTypedTextThatMatchesNothingBecomesAQuestion() {
        let state = CapsuleKeyboardNavState()
        state.allActions = ActionDescriptor.standardBuiltinActions.filter { $0.supportedKinds.contains(.text) }
        state.filterQuery = "why is the sky blue"
        XCTAssertEqual(state.filteredActions.map(\.id), ["special.ask_question"])
        state.filterQuery = "copy"
        XCTAssertEqual(state.filteredActions.first?.id, "builtin.copy")
        XCTAssertEqual(state.filteredActions.last?.id, "special.ask_question")
        state.filterQuery = ""
        XCTAssertFalse(state.filteredActions.contains { $0.id == "special.ask_question" })
        state.allActions.removeAll { $0.id == "builtin.ask_ai" }
        state.filterQuery = "copy"
        XCTAssertFalse(state.filteredActions.contains { $0.id == "special.ask_question" }, "AI is switched off")
    }

    func testAReplyCanBeAskedForAgainAfterAnErrorAndAfterAStop() async throws {
        let vm = StreamingSessionViewModel(channelTitle: "T", trustBadge: .isolatedPureQA, payload: CapturePayload(source: .mouseSelection, text: "x", anchorRectOnScreen: .zero, screenFrame: .zero))
        nonisolated(unsafe) var asked: [[String]] = []
        vm.runnerClosure = { messages, onChunk in
            asked.append(messages.map(\.text))
            if asked.count == 1 { throw URLError(.notConnectedToInternet) }
            onChunk("answer \(asked.count)")
        }
        vm.startInitialPrompt("prompt")
        while vm.isStreaming { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertNotNil(vm.errorMessage)
        for expected in ["answer 2", "answer 3"] {
            vm.regenerate()
            while vm.isStreaming { try await Task.sleep(for: .milliseconds(10)) }
            XCTAssertNil(vm.errorMessage)
            XCTAssertEqual(vm.latestAssistantResponse, expected)
        }
        XCTAssertEqual(asked, Array(repeating: ["prompt"], count: 3), "the same question each time, without the reply it replaces")
        XCTAssertEqual(vm.turns.count, 2)
    }

    // MARK: Spelling

    func testOnlyClearSlipsGetASuggestion() {
        XCTAssertEqual(SpellingSuggestion.guesses(for: "recieve").first, "receive")
        XCTAssertEqual(SpellingSuggestion.guesses(for: " definately ").first, "definitely")
        XCTAssertEqual(SpellingSuggestion.guesses(for: "adress").first, "address")
        for fine in ["receive", "colour", "color", "kubectl", "daijia", "Recieve", "NASA", "getUserName", "two words", "你好", "ab", ""] {
            XCTAssertEqual(SpellingSuggestion.guesses(for: fine), [], fine)
        }
    }

    // MARK: Links, copying, websites

    func testSeveralLinksOpenTogether() {
        func links(_ text: String) -> [String] { SmartContentDetector.analyze(text: text).links.map(\.absoluteString) }
        XCTAssertEqual(links("看这两个：https://a.example/1 和 http://b.example/2，谢谢 https://a.example/1"), ["https://a.example/1", "http://b.example/2"])
        XCTAssertEqual(links("only https://a.example/1 here"), [])
        XCTAssertEqual(links("main.swift README.md index.html"), [])
        XCTAssertEqual(links((1...30).map { "https://a.example/\($0)" }.joined(separator: "\n")), [], "never thirty tabs at once")
    }

    func testLinksOpenInTheBrowserTheyCameFrom() throws {
        func browser(_ app: String?, _ url: String) -> String? {
            let payload = CapturePayload(source: .mouseSelection, text: "x", sourceBundleID: app, anchorRectOnScreen: .zero, screenFrame: .zero)
            return URL(string: url).flatMap { AppCoordinator.sourceBrowser(of: payload, for: $0) }.flatMap { Bundle(url: $0)?.bundleIdentifier }
        }
        XCTAssertEqual(browser("com.apple.Safari", "https://a.example"), "com.apple.Safari")
        XCTAssertNil(browser("com.apple.Safari", "mailto:a@a.example"))
        XCTAssertNil(browser("com.apple.Notes", "https://a.example"))
        XCTAssertNil(browser("com.apple.Preview", "https://a.example"), "reads like a browser, opens no web pages")
        XCTAssertNil(browser(nil, "https://a.example"))
    }

    func testACopyCountsOnlyWhenItIsTheSelection() {
        XCTAssertTrue(AXService.isSameText("Name\tAge\nAnn\t3\n", "Name Age\nAnn 3"))
        XCTAssertTrue(AXService.isSameText("picture \u{FFFC} here", "picture here"))
        XCTAssertFalse(AXService.isSameText("something else", "the selection"))
        XCTAssertFalse(AXService.isSameText("", "the selection"))
    }

    func testAWebsiteCanBeQuietAndComesBack() throws {
        let settings = throwawaySettings()
        settings.setWebsiteQuiet(true, host: "www.GitHub.com")
        XCTAssertTrue(settings.isWebsiteQuiet("github.com"))
        XCTAssertTrue(settings.isWebsiteQuiet("gist.github.com"))
        XCTAssertFalse(settings.isWebsiteQuiet("notgithub.com"))
        XCTAssertFalse(settings.isAutoPopupSuppressed(for: "com.apple.Safari"), "the rest of the browser is not touched")
        let saved = try JSONDecoder().decode([AppRule].self, from: JSONEncoder().encode(settings.appRules))
        XCTAssertEqual(AppSettings.sanitizeAppRulesForSync(saved), settings.appRules)
        settings.setWebsiteQuiet(false, host: "gist.github.com")
        XCTAssertFalse(settings.hasWebsiteRules, "resumed on the page the user is on, whichever rule covered it")
    }

    // MARK: Reading aloud

    func testReadingSpeedKeepsTheVoicePaceAsItsBase() {
        let rates = TTSServicePlayer.speeds.map { TTSServicePlayer.systemRate(base: 0.5, speed: $0) }
        XCTAssertEqual(TTSServicePlayer.systemRate(base: 0.5, speed: 1), 0.5)
        XCTAssertEqual(TTSServicePlayer.systemRate(base: 0.3, speed: 1), 0.3, accuracy: 0.0001)
        XCTAssertEqual(rates, rates.sorted())
        XCTAssertEqual(Set(rates).count, rates.count)
        XCTAssertLessThanOrEqual(TTSServicePlayer.systemRate(base: 0.75, speed: 2), 0.75)
    }

    func testReadingMovesBySentences() {
        let text = "One two three four. Five six.\n\nSeven eight nine ten."
        func start(_ step: Int, _ position: Int) -> Int? { TTSServicePlayer.sentenceStart(step, from: position, in: text) }
        XCTAssertEqual([start(1, 0), start(1, 25), start(1, 31)], [20, 31, nil], "over the blank line, and nothing after the last")
        XCTAssertEqual([start(-1, 14), start(-1, 25), start(-1, 0)], [0, 0, 0], "first the start of this sentence, right after it the one before")
        XCTAssertEqual(start(-1, text.utf16.count), 31, "from the end, the last sentence once more")
        XCTAssertEqual(TTSServicePlayer.sentenceStart(1, from: 2, in: "今天下午三点开会。请带上报告。"), 9)
        let family = "Hello,  big world 👨‍👩‍👧 again!"
        XCTAssertEqual([0, 14, 24, family.utf16.count].map { TTSServicePlayer.wordStart(at: $0, in: family) }.prefix(3), [0, 12, 18], "never inside a word or an emoji")
    }

    // MARK: Annotating

    /// 200 × 100, white, with a red square at the top left so that up and down cannot be mixed up.
    private func picture() throws -> NSImage {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 200, height: 100, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 200, height: 100))
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 60, width: 40, height: 40))
        return NSImage(cgImage: try XCTUnwrap(ctx.makeImage()), size: CGSize(width: 200, height: 100))
    }

    private func color(_ image: CGImage, _ x: Int, _ y: Int) throws -> [Int] {
        let c = try XCTUnwrap(NSBitmapImageRep(cgImage: image).colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
        return [c.redComponent, c.greenComponent, c.blueComponent].map { Int(($0 * 255).rounded()) }
    }

    func testMarksLandWhereTheyWereDrawnAndNothingShowsThroughAMask() throws {
        let image = try picture()
        func render(_ marks: [NormalizedImageAnnotation]) throws -> CGImage { try ImageAnnotationRenderer.render(baseImage: image, annotations: marks) }

        let square = CGRect(x: 0, y: 0, width: 0.2, height: 0.4)
        // The mosaic is drawn from the original: put on later, it must still not come out on top of the mask.
        let masked = try render([.init(tool: .opaqueMask, normalizedRect: square), .init(tool: .mosaic, normalizedRect: square)])
        let maskAlone = try render([.init(tool: .opaqueMask, normalizedRect: CGRect(x: 0, y: 0, width: 1, height: 1))])
        for (x, y) in [(0, 0), (39, 0), (0, 39), (39, 39), (20, 20)] { XCTAssertEqual(try color(masked, x, y), try color(maskAlone, x, y), "\(x),\(y)") }
        XCTAssertEqual(try color(masked, 60, 60), [255, 255, 255])

        let arrow = try render([.init(tool: .arrow, from: CGPoint(x: 0.3, y: 0.9), to: CGPoint(x: 0.9, y: 0.9))])
        let tip = try color(arrow, 172, 90), tail = try color(arrow, 172, 70)
        XCTAssertGreaterThan(tip[0], 200); XCTAssertLessThan(tip[1], 90)
        XCTAssertGreaterThan(tail[1], 200)

        let number = try render([.init(tool: .number, from: CGPoint(x: 0.5, y: 0.5), to: CGPoint(x: 0.5, y: 0.5))])
        XCTAssertLessThan(try color(number, 90, 50)[1], 90)
        XCTAssertThrowsError(try render([.init(tool: .opaqueMask, normalizedRect: CGRect(x: 0.1, y: 0.1, width: 0.001, height: 0.001))]))
    }

    func testLabelsStayInsideTheImageAndBoxesAreHitOnTheirLineOnly() {
        let size = CGSize(width: 400, height: 200)
        let edge = NormalizedImageAnnotation(tool: .text, from: CGPoint(x: 0.99, y: 1), to: CGPoint(x: 0.99, y: 1), text: "请点击这里继续")
        XCTAssertTrue(CGRect(origin: .zero, size: size).contains(ImageAnnotationRenderer.labelRect(edge, size: size, unit: 3.5)))
        let box = NormalizedImageAnnotation(tool: .highlightBox, normalizedRect: CGRect(x: 0.1, y: 0.1, width: 0.5, height: 0.5))
        XCTAssertTrue(ImageAnnotationRenderer.hits(box, at: CGPoint(x: 40, y: 60), size: size, unit: 3.5))
        XCTAssertFalse(ImageAnnotationRenderer.hits(box, at: CGPoint(x: 140, y: 70), size: size, unit: 3.5))
        let arrow = NormalizedImageAnnotation(tool: .arrow, from: .zero, to: CGPoint(x: 1, y: 1))
        XCTAssertTrue(ImageAnnotationRenderer.hits(arrow, at: CGPoint(x: 200, y: 100), size: size, unit: 3.5))
        XCTAssertFalse(ImageAnnotationRenderer.hits(arrow, at: CGPoint(x: 300, y: 40), size: size, unit: 3.5))
    }

    func testEditorCoversWhatWasFoundAndUndoesInSteps() throws {
        UserDefaults.standard.removeObject(forKey: "annotation.tool")
        let size = CGSize(width: 400, height: 200)
        var closed: [(CGImage?, Bool)] = []
        var saves = false
        let found = [CGRect(x: 0, y: 0, width: 0.2, height: 0.2), CGRect(x: 0.5, y: 0.5, width: 0.2, height: 0.2)].map { DetectedSensitiveRegion(kind: .email, normalizedRect: $0) }
        let model = ImageAnnotationEditorModel(image: try picture(), detected: found) { closed.append(($0, $1)); return $0 == nil || saves }
        XCTAssertEqual(model.tool, .opaqueMask)
        XCTAssertEqual(model.marks.count, 2)
        model.click(at: CGPoint(x: 20, y: 20), in: size)
        XCTAssertEqual(model.marks.count, 1, "a click takes a cover off")
        model.undo()
        model.undo()
        XCTAssertEqual(model.marks.count, 0, "all covers go in one step")

        model.tool = .number
        for x in [50, 150, 250] { model.click(at: CGPoint(x: x, y: 100), in: size) }
        XCTAssertEqual(model.marks.count, 3)
        model.click(at: CGPoint(x: 150, y: 100), in: size)
        XCTAssertEqual(model.marks.map(\.from.x), [50.0 / 400, 250.0 / 400])

        model.tool = .text
        model.click(at: CGPoint(x: 200, y: 40), in: size)
        model.typing?.text = " here "
        model.tool = .arrow
        XCTAssertEqual(model.marks.last?.text, "here", "changing the tool keeps the text")
        XCTAssertNil(model.drawn(from: .zero, to: CGPoint(x: 5, y: 5), in: size))
        XCTAssertNotNil(model.drawn(from: .zero, to: CGPoint(x: 90, y: 0), in: size), "a level arrow has no height")

        model.finish()
        XCTAssertNotNil(closed.last?.0)
        XCTAssertEqual(model.marks.count, 3, "not saved: still editing")
        saves = true
        model.finish(copies: true)
        XCTAssertEqual(closed.last?.1, true)
        UserDefaults.standard.removeObject(forKey: "annotation.tool")
    }

    func testTheOriginalIsLockedWhileItIsBeingAnnotated() throws {
        _ = NSApplication.shared
        let coordinator = AppCoordinator.shared, store = coordinator.recentCaptures
        let image = try picture()
        let url = try XCTUnwrap(store.saveCGImage(try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil)), prefix: "test"))
        let payload = CapturePayload(source: .brushLasso, imageURL: url, imageSize: image.size, anchorRectOnScreen: .zero, screenFrame: NSScreen.main?.frame ?? .zero)
        coordinator.presentCapturedPayload(payload, image: image)
        func panels(over width: CGFloat) -> Int { NSApp.windows.filter { $0.isVisible && $0 is CommandWClosablePanel && $0.frame.width > width }.count }
        XCTAssertEqual(panels(over: 250), 1)

        coordinator.openAnnotationEditor(for: payload, image: image, detected: [])
        XCTAssertTrue(store.isRedactionLocked(payload))
        XCTAssertEqual(panels(over: 250), 1, "the editor takes the card's place, so the original cannot be dragged out of it")
        let editor = try XCTUnwrap(NSApp.windows.first { $0.isVisible && $0.frame.width > ImageAnnotationEditorView.minWidth } as? FloatingTransientPanel)
        editor.performClose(nil)
        XCTAssertFalse(store.isRedactionLocked(payload))
        XCTAssertFalse(editor.isVisible)
        XCTAssertEqual(panels(over: 250), 1, "the card is back")
        coordinator.closeTopImageCardExplicitly()
        XCTAssertEqual(panels(over: 250), 0)
    }

    // MARK: Plugin updates

    func testOnlyANewerVersionOrATakedownIsNews() throws {
        let listing = try JSONDecoder().decode(PluginUpdates.Listing.self, from: Data(#"""
        {"plugins":[{"id":"a","name":"A","version":"1.10.0","official":true}],"removed":[{"id":"b","version":"1.0.0","reason":"Sends text elsewhere"}]}
        """#.utf8))
        func notice(_ id: String, _ version: String?) -> PluginUpdates.Notice? { PluginUpdates.notice(id: id, version: version, in: listing) }
        XCTAssertEqual(notice("a", "1.9.0"), .update("1.10.0"))
        XCTAssertEqual(notice("a", nil), .update("1.10.0"))
        XCTAssertNil(notice("a", "1.10.0"))
        XCTAssertNil(notice("a", "2.0.0"))
        XCTAssertEqual(notice("b", "1.0.0"), .removed("Sends text elsewhere"))
        XCTAssertNil(notice("mine", "1.0.0"))
    }
}
