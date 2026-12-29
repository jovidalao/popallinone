import AppKit
import ApplicationServices
import XCTest
@testable import PopAllInOneCore

/// The translation shortcuts against another app that really is in front: its selection is read and written through macOS
/// Accessibility, and the keys arrive as real key events. It takes the screen for some seconds and needs the
/// Accessibility permission for the terminal, so it runs only for `LIVE_FLOWS=<folder for pictures> swift test --filter LiveFlowTests`.
/// Settings, history and engines are throwaway ones; the clipboard is put back.
@MainActor
final class LiveFlowTests: XCTestCase {
    private static let started = Date()
    private var editor: NSRunningApplication!
    private var folder: URL!
    private var clipboard: [NSPasteboardItem] = []
    private let coordinator = AppCoordinator.shared
    private let text = "Notes\n\n  我们周四发布新版本。 \nThe end."
    private let sentence = "  我们周四发布新版本。 "

    override func setUp() async throws {
        guard let path = ProcessInfo.processInfo.environment["LIVE_FLOWS"] else { throw XCTSkip("Takes the screen; run it on purpose") }
        try XCTSkipUnless(AXIsProcessTrusted(), "Needs the Accessibility permission")
        folder = URL(fileURLWithPath: path)
        NSApplication.shared.setActivationPolicy(.accessory)
        clipboard = (NSPasteboard.general.pasteboardItems ?? []).map { old in
            let copy = NSPasteboardItem()
            for type in old.types { if let data = old.data(forType: type) { copy.setData(data, forType: type) } }
            return copy
        }
        let settings = AppSettings.shared
        settings.defaultTranslationTarget = .zhHans
        settings.secondTranslationLanguage = .en
        settings.preferredAIRoute = .directAPI
        settings.apiProviders = [APIProviderConfig(id: "api.stub", name: "Stub", protocolKind: .openAICompatible, baseURL: "https://stub.invalid/v1", model: "m", requiresAPIKey: false)]
        settings.activeAPIProviderID = "api.stub"
        settings.translationProviders = [TranslationProviderConfig(id: "stub", name: "AI", kind: .aiChannel)]
        settings.activeTranslationProviderID = "stub"
        StubProtocol.install { _ in
            ["The new", " version", " ships", " on", " Thursday", ".", "", "", "", ""].map { "data: {\"choices\":[{\"delta\":{\"content\":\"\($0)\"}}]}\n\n" }
        }
        try openEditor()
    }

    override func tearDown() async throws {
        StubProtocol.remove()
        coordinator.dismissTranslationPanel()
        editor?.forceTerminate()
        if folder != nil {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.writeObjects(clipboard)
        }
    }

    func testTranslateAndReplace() throws {
        // 1. Straight into the text, with the spaces around it kept and the clipboard untouched.
        let clips = NSPasteboard.general.changeCount
        try select(sentence)
        coordinator.handleShortcut(.translateReplace)
        try wait("the strip") { self.panel(where: { $0.frame.height < 80 }) != nil && self.coordinator.activeTranslationVM?.translatedText.isEmpty == false }
        XCTAssertEqual(NSWorkspace.shared.frontmostApplication?.processIdentifier, editor.processIdentifier, "The strip must not take the focus")
        try picture("strip", after: 0.02)
        try wait("the replacement") { self.editorText() == "Notes\n\n  The new version ships on Thursday. \nThe end." }
        try wait("the strip to go") { self.panel(where: { $0.frame.height < 80 }) == nil }
        XCTAssertEqual(NSPasteboard.general.changeCount, clips)
        try picture("replaced")

        // 2. Cancelled with Esc: nothing is written, and the editor does not get the key.
        try reset()
        coordinator.handleShortcut(.translateReplace)
        try wait("the request") { self.coordinator.activeTranslationVM?.isTranslating == true }
        for down in [true, false] { CGEvent(keyboardEventSource: nil, virtualKey: 53, keyDown: down)?.post(tap: .cghidEventTap) }
        try wait("Esc") { self.coordinator.activeTranslationVM == nil }
        pump(0.8)
        XCTAssertEqual(editorText(), text)
        XCTAssertEqual(editorTitle(), "LiveFlowEditor", "The editor saw the Esc")
        for down in [true, false] { CGEvent(keyboardEventSource: nil, virtualKey: 53, keyDown: down)?.post(tap: .cghidEventTap) }
        try wait("Esc given back to the editor") { self.editorTitle() == "Esc" }

        // 3. The selection moved meanwhile: the text is left alone and the translation is on the clipboard.
        try reset()
        coordinator.handleShortcut(.translateReplace)
        try wait("the request") { self.coordinator.activeTranslationVM?.isTranslating == true }
        try select("The end.")
        try wait("the clipboard") { NSPasteboard.general.string(forType: .string) == "  The new version ships on Thursday. " }
        XCTAssertEqual(editorText(), text)

        // 4. A click on the strip opens the window, and from then on nothing is replaced by itself.
        try reset()
        coordinator.handleShortcut(.translateReplace)
        try wait("the request") { self.coordinator.activeTranslationVM?.isTranslating == true }
        let strip = try XCTUnwrap(panel(where: { $0.frame.height < 80 }))
        pump(0.15) // until the window server knows the strip; before that a click lands below it
        click(CGPoint(x: strip.frame.midX, y: strip.frame.midY))
        try wait("the window") { !strip.isVisible }
        try wait("the translation") { self.coordinator.activeTranslationVM?.canActOnTranslation == true }
        pump(0.3)
        XCTAssertEqual(editorText(), text)
        XCTAssertNotNil(panel(where: { $0.frame.width > 420 }))
        try picture("opened")
    }

    func testTranslateShortcutAndTyping() throws {
        // With a selection: the window is open and has the keyboard, so ⌘↩ puts the translation in place.
        try select(sentence)
        coordinator.handleShortcut(.translate)
        try wait("the translation") { self.coordinator.activeTranslationVM?.canActOnTranslation == true }
        let window = try XCTUnwrap(panel(where: { $0.frame.width > 420 }))
        try wait("the keyboard") { window.isKeyWindow }
        let vm = try XCTUnwrap(coordinator.activeTranslationVM), first = vm.activeRequestID
        key(15, "r", .maskCommand)
        try wait("⌘R") { vm.activeRequestID != first && vm.canActOnTranslation }
        key(35, "p", .maskCommand)
        try wait("⌘P") { vm.isPinned }
        key(35, "p", .maskCommand)
        try wait("⌘P again") { !vm.isPinned }
        key(24, "=", .maskCommand)
        try wait("⌘+") { UserDefaults.standard.double(forKey: "translation.fontSize") == 15 }
        try picture("window")
        key(29, "0", .maskCommand)
        try wait("⌘0") { UserDefaults.standard.double(forKey: "translation.fontSize") == 14 }
        UserDefaults.standard.removeObject(forKey: "translation.fontSize")
        key(36, "\r", .maskCommand)
        try wait("⌘↩") { self.editorText() == "Notes\n\n  The new version ships on Thursday. \nThe end." }

        // With nothing selected: an empty window to type in.
        try reset(selecting: "")
        coordinator.handleShortcut(.translate)
        try wait("the empty window") { self.coordinator.activeTranslationVM?.isInput == true && NSApp.keyWindow?.firstResponder is NSTextView }
        try picture("empty")
        for letter in "hi" { key(0, String(letter)) }
        key(36, "\r", .maskShift)
        key(0, "u")
        let typed = try XCTUnwrap(coordinator.activeTranslationVM)
        try wait("typing") { typed.sourceText == "hi\nu" }
        XCTAssertTrue(typed.translatedSource.isEmpty, "⇧↩ is a new line, not a request")
        key(36, "\r")
        try wait("↩") { typed.canActOnTranslation && typed.translatedSource == "hi\nu" }
        try picture("typed")
        key(0, "!")
        try wait("typing on") { typed.sourceText == "hi\nu!" }
        XCTAssertFalse(typed.canActOnTranslation, "The shown translation is of the text before")
        // Pressed again it goes away, and comes back with the draft.
        coordinator.handleShortcut(.translate)
        try wait("hiding") { self.panel(where: { $0.frame.width > 420 }) == nil }
        coordinator.handleShortcut(.translate)
        try wait("coming back") { NSApp.keyWindow != nil }
        XCTAssertTrue(coordinator.activeTranslationVM === typed)
        XCTAssertEqual(typed.sourceText, "hi\nu!")
    }

    /// The card of a screenshot: 「翻译图片」 puts a translated copy on top, and the original is one step back.
    func testScreenshotIsTranslatedInPlace() throws {
        try wait("the editor on screen") { self.editorText() == self.text }
        pump(0.3)
        let shot = folder.appendingPathComponent("shot.png")
        try picture("shot")
        let image = try XCTUnwrap(NSImage(contentsOf: shot)), pixels = try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let url = try XCTUnwrap(coordinator.recentCaptures.saveCGImage(pixels, prefix: "live"))
        StubProtocol.install { _ in ["data: {\"choices\":[{\"delta\":{\"content\":\"One answer for every line\"}}]}\n\n"] }
        let before = coordinator.recentCaptures.items.count { $0.primaryKind == .image }
        let payload = CapturePayload(source: .brushLasso, imageURL: url, imageSize: CGSize(width: 720, height: 480), anchorRectOnScreen: .zero, screenFrame: NSScreen.screens[0].frame)
        coordinator.presentCapturedPayload(payload, image: image)
        let translate = try XCTUnwrap(coordinator.buildOrderedActions(for: payload).first { $0.id == "builtin.translate_image" })
        coordinator.executeAction(translate, on: payload, isFromPersistentImageCard: true)
        try wait("the translated card", seconds: 40) { self.coordinator.recentCaptures.items.first?.imageURL?.lastPathComponent.hasPrefix("translated") == true }
        try picture("card")
        let translated = try XCTUnwrap(coordinator.recentCaptures.items.first?.imageURL.flatMap(coordinator.recentCaptures.loadNSImage(at:)))
        try XCTUnwrap(translated.tiffRepresentation).write(to: folder.appendingPathComponent("translated.tiff"))
        XCTAssertEqual(coordinator.recentCaptures.items.count { $0.primaryKind == .image }, before + 2, "The original stays")
    }

    /// A selection in an editable place: a question of one's own, a rewrite put back in place, a spelling fix, reading aloud.
    func testNextStepsForASelection() throws {
        let settings = AppSettings.shared
        UserDefaults.standard.set("route.api.api.stub", forKey: "ask.route")
        defer { UserDefaults.standard.removeObject(forKey: "ask.route") }

        // 1. Ask: the window has the keyboard, ⇧↩ is a new line, ↩ sends; the answer names the question.
        try select(sentence)
        coordinator.handleShortcut(.askQuestion)
        try wait("the question window") { NSApp.keyWindow?.firstResponder is NSTextView }
        for letter in "why" { key(0, String(letter)) }
        try picture("ask")
        key(36, "\r")
        try wait("the answer") { self.coordinator.activeStreamingVM?.isStreaming == false && self.coordinator.activeStreamingVM?.latestAssistantResponse.isEmpty == false }
        XCTAssertEqual(coordinator.activeStreamingVM?.question, "why")
        try picture("answer")
        coordinator.dismissStreamingPanel()
        XCTAssertEqual(editorText(), text)

        // 2. Proofread in place: only the words change, ⌘Z in the editor takes it back.
        try reset()
        let clips = NSPasteboard.general.changeCount
        coordinator.handleShortcut(.proofreadReplace)
        try wait("the strip") { self.panel(where: { $0.frame.height < 80 }) != nil }
        XCTAssertEqual(NSWorkspace.shared.frontmostApplication?.processIdentifier, editor.processIdentifier, "The strip must not take the focus")
        try picture("rewrite", after: 0.02)
        try wait("the rewrite") { self.editorText() == "Notes\n\n  The new version ships on Thursday. \nThe end." }
        XCTAssertEqual(NSPasteboard.general.changeCount, clips)
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: 6, keyDown: down)
            event?.flags = .maskCommand
            event?.postToPid(editor.processIdentifier)
        }
        try wait("⌘Z") { self.editorText() == self.text }

        // A rewrite started while a translation is on its way replaces it: only one of them writes.
        try reset()
        coordinator.handleShortcut(.translateReplace)
        try wait("the translation") { self.coordinator.activeTranslationVM?.isTranslating == true }
        coordinator.handleShortcut(.proofreadReplace)
        try wait("the translation to stop") { self.coordinator.activeTranslationVM == nil }
        try wait("the rewrite") { self.editorText() == "Notes\n\n  The new version ships on Thursday. \nThe end." }

        // 3. A misspelled word: the fix is the third thing on the bar, and its number puts it into the text.
        let word = "Please recieve it."
        AXUIElementSetAttributeValue(try XCTUnwrap(editorField()), kAXValueAttribute as CFString, word as CFString)
        try select("recieve")
        coordinator.handleShortcut(.keyboardSummon)
        try wait("the bar") { self.panel(where: { $0.frame.height < 120 }) != nil } // with the key hint
        try picture("spelling")
        for down in [true, false] { CGEvent(keyboardEventSource: nil, virtualKey: 20, keyDown: down)?.post(tap: .cghidEventTap) }
        try wait("the fixed word") { self.editorText() == "Please receive it." }

        // 4. Reading aloud: pause, go on, faster, and the strip goes with the voice.
        settings.ttsProviders = [TTSProviderConfig(id: "sys", name: "System", kind: .systemVoice)]
        settings.activeTTSProviderID = "sys"
        try reset()
        let player = TTSServicePlayer.shared
        coordinator.speak(String(repeating: "This is a rather long sentence. ", count: 6), near: CapturePayload(source: .mouseSelection, text: "", anchorRectOnScreen: CGRect(x: 500, y: 560, width: 80, height: 20), screenFrame: NSScreen.screens[0].frame))
        try wait("the voice's strip") { self.panel(where: { $0.frame.height < 80 }) != nil }
        pump(0.6)
        try picture("speech", after: 0)
        player.togglePause()
        XCTAssertTrue(player.isPaused)
        player.togglePause()
        player.setSpeed(1.5)
        pump(0.5)
        XCTAssertTrue(player.isPlaying, "A new speed goes on from the same sentence")
        XCTAssertNotNil(panel(where: { $0.frame.height < 80 }), "… and the strip stays")
        try picture("speech-faster", after: 0)
        player.setSpeed(1)
        pump(0.3)
        player.stop()
        try wait("the strip to go") { self.panel(where: { $0.frame.height < 80 }) == nil }
        coordinator.speak("Done.", near: CapturePayload(source: .mouseSelection, text: "", anchorRectOnScreen: CGRect(x: 500, y: 560, width: 80, height: 20), screenFrame: NSScreen.screens[0].frame))
        XCTAssertNotNil(panel(where: { $0.frame.height < 80 }))
        try wait("the end of the text and the moment after it", seconds: 12) { self.panel(where: { $0.frame.height < 80 }) == nil && !player.isPlaying }
    }

    /// The card's one entry leads to the editor; ↩ puts the annotated image on the card, Esc leaves everything as it was.
    func testScreenshotIsAnnotated() throws {
        UserDefaults.standard.set("arrow", forKey: "annotation.tool")
        defer { UserDefaults.standard.removeObject(forKey: "annotation.tool") }
        pump(0.3)
        try picture("shot")
        let image = try XCTUnwrap(NSImage(contentsOf: folder.appendingPathComponent("shot.png"))), pixels = try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let url = try XCTUnwrap(coordinator.recentCaptures.saveCGImage(pixels, prefix: "live"))
        let payload = CapturePayload(source: .brushLasso, imageURL: url, imageSize: CGSize(width: 720, height: 480), anchorRectOnScreen: .zero, screenFrame: NSScreen.screens[0].frame)
        coordinator.presentCapturedPayload(payload, image: image)
        coordinator.openAnnotationEditor(for: payload, image: image, detected: [])
        let editor = try XCTUnwrap(NSApp.windows.first { $0.isVisible && $0.frame.width > ImageAnnotationEditorView.minWidth && $0 is FloatingTransientPanel })
        try wait("the keyboard") { editor.isKeyWindow }
        pump(0.3) // until the window server knows the window; before that a drag lands below it
        let top = NSScreen.screens[0].frame.height, middle = CGPoint(x: editor.frame.midX, y: top - editor.frame.midY)
        func drag(_ from: CGPoint, _ to: CGPoint) {
            for (type, at) in [(CGEventType.leftMouseDown, from), (.leftMouseDragged, CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2)), (.leftMouseDragged, to), (.leftMouseUp, to)] {
                CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: at, mouseButton: .left)?.post(tap: .cghidEventTap)
                pump(0.06)
            }
        }
        drag(CGPoint(x: middle.x - 120, y: middle.y - 60), CGPoint(x: middle.x + 60, y: middle.y - 20))
        click(CGPoint(x: editor.frame.minX + 110, y: editor.frame.minY + 36)) // Box
        drag(CGPoint(x: middle.x - 120, y: middle.y + 20), CGPoint(x: middle.x + 60, y: middle.y + 70))
        try picture("annotate")
        key(36, "\r")
        try wait("the annotated card") { self.coordinator.recentCaptures.items.first?.imageURL?.lastPathComponent.hasPrefix("live") == false }
        XCTAssertFalse(editor.isVisible)
        let annotated = try XCTUnwrap(coordinator.recentCaptures.items.first?.imageURL.flatMap(coordinator.recentCaptures.loadNSImage(at:)))
        XCTAssertEqual(try changedBands(image, annotated), 2, "The arrow and the box below it")
        try picture("annotated-card")
        coordinator.closeTopImageCardExplicitly()
    }

    func testTheBarStaysClearOfTheAppsOwnToolbarAndWhereItIsDragged() throws {
        let settings = AppSettings.shared, pointer = NSEvent.mouseLocation, top = NSScreen.screens[0].frame.height
        defer {
            settings.barPlacements = [:]
            coordinator.dismissSelectionPanel()
            CGWarpMouseCursorPosition(CGPoint(x: pointer.x, y: top - pointer.y))
        }
        var bar: NSWindow? { panel(where: { $0.frame.height < 120 }) }
        /// Selects the sentence and summons the bar at once, as it is with the mouse: the toolbar comes after it.
        func summon() throws -> CGFloat {
            coordinator.dismissSelectionPanel()
            try select("")
            CGWarpMouseCursorPosition(CGPoint(x: 340, y: top - 300))
            try select(sentence)
            coordinator.handleShortcut(.keyboardSummon)
            try wait("the bar") { bar != nil }
            return try XCTUnwrap(bar).frame.minY
        }
        func write(_ kind: String) {
            AXUIElementSetAttributeValue(editorField()!, kAXValueAttribute as CFString, "\(kind)\n\n\n\n\(sentence)\nThe end." as CFString)
        }

        // 1. A toolbar with a window of its own: the bar comes up above, slides below, and starts there next time.
        write("Window")
        let above = try summon()
        try wait("the bar to move", seconds: 2) { bar!.frame.minY < above - 60 }
        pump(0.3)
        let below = bar!.frame.minY
        try picture("avoid-window")
        XCTAssertEqual(try summon(), below, accuracy: 1, "it starts on the free side")
        try picture("avoid-window-again", after: 0.6)
        XCTAssertEqual(bar!.frame.minY, below, accuracy: 1)

        // One that is there before the bar: the bar is never seen in its place.
        coordinator.forgetFreeSides()
        write("Early")
        XCTAssertEqual(try summon(), below, accuracy: 1)
        pump(0.6)
        XCTAssertEqual(bar!.frame.minY, below, accuracy: 1)

        // 2. Buttons drawn inside the document.
        coordinator.forgetFreeSides()
        write("Inside")
        XCTAssertEqual(try summon(), above, accuracy: 1)
        try wait("the bar to move", seconds: 2) { bar!.frame.minY < above - 60 }
        try picture("avoid-inside", after: 0.5)

        // 3. Dragged by •••: it stays there, now and next time, toolbar or not.
        coordinator.forgetFreeSides()
        write("Window")
        _ = try summon()
        try wait("the bar to move", seconds: 2) { bar!.frame.minY < above - 60 }
        pump(0.3)
        let from = try XCTUnwrap(WindowHandle.centre(in: bar!))
        let post: @Sendable (CGEventType, CGPoint) -> Void = { type, point in
            CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: CGPoint(x: point.x, y: top - point.y), mouseButton: .left)?.post(tap: .cghidEventTap)
        }
        // The drag runs in a loop of its own, so its events are sent from elsewhere.
        let steps = 20, by = CGSize(width: 60, height: 150)
        DispatchQueue.global().async {
            post(.leftMouseDown, from)
            for step in 1...steps {
                usleep(12_000)
                post(.leftMouseDragged, CGPoint(x: from.x + by.width * CGFloat(step) / CGFloat(steps), y: from.y + by.height * CGFloat(step) / CGFloat(steps)))
            }
            usleep(12_000)
            post(.leftMouseUp, CGPoint(x: from.x + by.width, y: from.y + by.height))
        }
        try wait("the place to be saved") { settings.barPlacements.count == 1 }
        pump(0.4)
        let mine = bar!.frame
        XCTAssertEqual(mine.minY, below + by.height, accuracy: 3)
        XCTAssertEqual(settings.barPlacements.values.first?.isBelow, false)
        XCTAssertEqual(settings.barPlacements.values.first?.shift ?? 0, by.width, accuracy: 3)
        try picture("dragged")
        _ = try summon()
        pump(0.6)
        XCTAssertEqual(bar!.frame.minY, mine.minY, accuracy: 1)
        XCTAssertEqual(bar!.frame.minX, mine.minX, accuracy: 1)

        // 4. A press without a move is still a click: the menu opens, now with the way back.
        var titles: [String] = []
        let watcher = NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil) { note in
            titles = (note.object as? NSMenu)?.items.map(\.title) ?? []
        }
        defer { NotificationCenter.default.removeObserver(watcher) }
        let close = Timer(timeInterval: 0.8, repeats: false) { [folder] _ in
            let tool = Process()
            tool.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            tool.arguments = ["-x", "-R", "330,180,720,480", folder!.appendingPathComponent("menu.png").path]
            try? tool.run()
            tool.waitUntilExit()
            for down in [true, false] { CGEvent(keyboardEventSource: nil, virtualKey: 53, keyDown: down)?.post(tap: .cghidEventTap) }
        }
        RunLoop.main.add(close, forMode: .common)
        click(try XCTUnwrap(WindowHandle.centre(in: bar!)))
        try wait("the menu") { !titles.isEmpty }
        XCTAssertTrue(titles.contains(L("Reset Bar Position", "动作栏恢复默认位置")), titles.joined(separator: ", "))
        XCTAssertTrue(titles.contains(L("Use This Position in All Apps", "所有 App 都用这个位置")))
    }

    // MARK: - Helpers

    /// How many separate horizontal bands of an image were drawn on.
    private func changedBands(_ old: NSImage, _ new: NSImage) throws -> Int {
        let width = 720, height = 480
        func pixels(_ image: NSImage) throws -> [UInt8] {
            let picture = try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
            var bytes = [UInt8](repeating: 0, count: width * height * 4)
            try bytes.withUnsafeMutableBytes {
                let context = try XCTUnwrap(CGContext(data: $0.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                context.draw(picture, in: CGRect(x: 0, y: 0, width: width, height: height))
            }
            return bytes
        }
        let a = try pixels(old), b = try pixels(new)
        let rows = (0..<height).map { row in (row * width * 4..<(row + 1) * width * 4).contains { abs(Int(a[$0]) - Int(b[$0])) > 60 } }
        return rows.indices.count { rows[$0] && ($0 == 0 || !rows[$0 - 1]) }
    }

    /// A small separate app with one text view, so that no document of the user is involved.
    private func openEditor() throws {
        let source = folder.appendingPathComponent("editor.swift"), program = folder.appendingPathComponent("LiveFlowEditor")
        try """
        import AppKit
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let window = NSWindow(contentRect: CGRect(x: 380, y: 420, width: 620, height: 260), styleMask: [.titled], backing: .buffered, defer: false)
        window.title = "LiveFlowEditor"
        class Editor: NSTextView { override func keyDown(with event: NSEvent) { if event.keyCode == 53 { window?.title = "Esc" }; super.keyDown(with: event) } }
        let view = Editor(frame: window.contentView!.bounds)
        view.isRichText = false
        view.allowsUndo = true
        let edit = NSMenuItem()
        edit.submenu = NSMenu(title: "Edit")
        edit.submenu!.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        app.mainMenu = NSMenu()
        app.mainMenu!.addItem(edit)
        view.font = .systemFont(ofSize: 18)
        view.textContainerInset = CGSize(width: 16, height: 16)
        window.contentView = view
        // Its own selection toolbar, later than the bar: a window of its own for a text that starts with "Window",
        // buttons inside the document for one that starts with "Inside". "Early" is a window that comes at once.
        func toolbar() -> NSStackView {
            let bar = NSStackView(views: ["B", "I", "Link", "Comment"].map { NSButton(title: $0, target: nil, action: nil) })
            bar.edgeInsets = NSEdgeInsets(top: 4, left: 8, bottom: 4, right: 8)
            bar.wantsLayer = true
            bar.layer!.backgroundColor = NSColor.systemYellow.cgColor
            bar.setFrameSize(CGSize(width: 260, height: 36))
            return bar
        }
        let own = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 260, height: 36), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        own.contentView = toolbar()
        own.level = .floating
        let inside = toolbar()
        inside.isHidden = true
        view.addSubview(inside)
        NotificationCenter.default.addObserver(forName: NSTextView.didChangeSelectionNotification, object: view, queue: .main) { _ in
            own.orderOut(nil)
            inside.isHidden = true
            let range = view.selectedRange()
            guard range.length > 0 else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + (view.string.hasPrefix("Early") ? 0 : 0.6)) {
                let text = view.firstRect(forCharacterRange: range, actualRange: nil)
                let place = CGRect(x: text.midX - 130, y: text.maxY + 8, width: 260, height: 36)
                if view.string.hasPrefix("Window") || view.string.hasPrefix("Early") { own.setFrame(place, display: true); own.orderFrontRegardless() }
                if view.string.hasPrefix("Inside") { inside.frame = view.convert(window.convertFromScreen(place), from: nil); inside.isHidden = false }
            }
        }
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(view)
        app.activate(ignoringOtherApps: true)
        app.run()
        """.write(to: source, atomically: true, encoding: .utf8)
        if ((try? program.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) < Self.started {
            let compiler = Process()
            compiler.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
            compiler.arguments = ["swiftc", source.path, "-o", program.path]
            try compiler.run()
            compiler.waitUntilExit()
        }
        let process = Process()
        process.executableURL = program
        try process.run()
        addTeardownBlock { process.terminate() } // also when it never came to the front, as on a locked screen
        try wait("the editor in front") { NSWorkspace.shared.frontmostApplication?.processIdentifier == process.processIdentifier }
        editor = try XCTUnwrap(NSRunningApplication(processIdentifier: process.processIdentifier))
        try reset()
    }

    private func reset(selecting part: String? = nil) throws {
        coordinator.dismissTranslationPanel()
        editor.activate()
        try wait("the editor in front") { NSWorkspace.shared.frontmostApplication?.processIdentifier == self.editor.processIdentifier && self.editorField() != nil }
        AXUIElementSetAttributeValue(try XCTUnwrap(editorField()), kAXValueAttribute as CFString, text as CFString)
        try select(part ?? sentence)
    }

    private func editorField() -> AXUIElement? {
        var field: CFTypeRef?
        AXUIElementCopyAttributeValue(AXUIElementCreateApplication(editor.processIdentifier), kAXFocusedUIElementAttribute as CFString, &field)
        return field.map { $0 as! AXUIElement }
    }

    private func editorTitle() -> String? {
        var window: CFTypeRef?, title: CFTypeRef?
        AXUIElementCopyAttributeValue(AXUIElementCreateApplication(editor.processIdentifier), kAXMainWindowAttribute as CFString, &window)
        guard let window else { return nil }
        AXUIElementCopyAttributeValue(window as! AXUIElement, kAXTitleAttribute as CFString, &title)
        return title as? String
    }

    private func editorText() -> String? {
        var value: CFTypeRef?
        guard let field = editorField() else { return nil }
        AXUIElementCopyAttributeValue(field, kAXValueAttribute as CFString, &value)
        return value as? String
    }

    private func select(_ part: String) throws {
        let found = (try XCTUnwrap(editorText()) as NSString).range(of: part)
        var range = part.isEmpty ? CFRange(location: 0, length: 0) : CFRange(location: found.location, length: found.length)
        AXUIElementSetAttributeValue(try XCTUnwrap(editorField()), kAXSelectedTextRangeAttribute as CFString, try XCTUnwrap(AXValueCreate(.cfRange, &range)))
        pump(0.1)
    }

    private func panel(where isIt: (NSWindow) -> Bool) -> NSWindow? {
        NSApp.windows.first { $0.isVisible && $0 is FloatingTransientPanel && isIt($0) }
    }

    private func key(_ code: CGKeyCode, _ characters: String, _ flags: CGEventFlags = []) {
        for down in [true, false] {
            guard let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down) else { return }
            event.flags = flags
            event.keyboardSetUnicodeString(stringLength: characters.utf16.count, unicodeString: Array(characters.utf16))
            event.postToPid(getpid())
        }
        pump(0.05)
    }

    /// A real click; the pointer goes back to where it was.
    private func click(_ point: CGPoint) {
        let top = NSScreen.screens[0].frame.height, old = NSEvent.mouseLocation, target = CGPoint(x: point.x, y: top - point.y)
        for type in [CGEventType.leftMouseDown, .leftMouseUp] {
            CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: target, mouseButton: .left)?.post(tap: .cghidEventTap)
            usleep(40_000) // not `pump`: a view that waits for the button to come up would wait for ever
        }
        pump(0.08)
        CGWarpMouseCursorPosition(CGPoint(x: old.x, y: top - old.y))
    }

    /// XCTest does not run the app's event loop.
    private func pump(_ seconds: Double) {
        let end = Date().addingTimeInterval(seconds)
        repeat {
            if let event = NSApp.nextEvent(matching: .any, until: Date().addingTimeInterval(0.01), inMode: .default, dequeue: true) { NSApp.sendEvent(event) }
        } while Date() < end
    }

    private struct TimedOut: Error { let what: String }
    private func wait(_ what: String, seconds: Double = 5, until done: () -> Bool) throws {
        let end = Date().addingTimeInterval(seconds)
        while !done() {
            guard Date() < end else {
                try? picture("timed-out")
                throw TimedOut(what: "\(what); in front: \(NSWorkspace.shared.frontmostApplication?.localizedName ?? "nothing")")
            }
            pump(0.01)
        }
    }

    private func picture(_ name: String, after delay: Double = 0.35) throws {
        pump(delay)
        let tool = Process()
        tool.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        tool.arguments = ["-x", "-R", "330,180,720,480", folder.appendingPathComponent("\(name).png").path]
        try tool.run()
        tool.waitUntilExit()
    }
}
