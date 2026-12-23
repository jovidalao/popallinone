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
        let payload = CapturePayload(source: .brushLasso, imageURL: url, imageSize: CGSize(width: 720, height: 480), anchorRectOnScreen: .zero, screenFrame: NSScreen.screens[0].frame)
        coordinator.presentCapturedPayload(payload, image: image)
        let translate = try XCTUnwrap(coordinator.buildOrderedActions(for: payload).first { $0.id == "builtin.translate_image" })
        coordinator.executeAction(translate, on: payload, isFromPersistentImageCard: true)
        try wait("the translated card", seconds: 40) { self.coordinator.recentCaptures.items.first?.imageURL?.lastPathComponent.hasPrefix("translated") == true }
        try picture("card")
        let translated = try XCTUnwrap(coordinator.recentCaptures.items.first?.imageURL.flatMap(coordinator.recentCaptures.loadNSImage(at:)))
        try XCTUnwrap(translated.tiffRepresentation).write(to: folder.appendingPathComponent("translated.tiff"))
        XCTAssertEqual(coordinator.recentCaptures.items.count { $0.primaryKind == .image }, 2, "The original stays")
    }

    // MARK: - Helpers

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
        view.font = .systemFont(ofSize: 18)
        view.textContainerInset = CGSize(width: 16, height: 16)
        window.contentView = view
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
            pump(0.04)
        }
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
            guard Date() < end else { throw TimedOut(what: what) }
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
