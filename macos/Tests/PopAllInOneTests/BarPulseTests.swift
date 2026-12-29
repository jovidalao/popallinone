import AppKit
import XCTest
@testable import PopAllInOneCore

/// What the action bar shows after a click, with the real bar in its real window.
@MainActor
final class BarPulseTests: XCTestCase {
    private let coordinator = AppCoordinator.shared
    private var clipboard: [NSPasteboardItem] = []
    private var kept: (order: [String], limit: Int, placements: [String: BarPlacement]) = ([], 5, [:])

    private static let plugins = [
        "paio 1\nid: quick\nname: Quick\nicon: Aa\noutput: copy\n\n--- shell\nprintf done",
        "paio 1\nid: silent\nname: Silent\nicon: kubai:link\noutput: none\n\n--- shell\ntrue",
        "paio 1\nid: slow\nname: Slow\nicon: kubai:hourglass\noutput: copy\n\n--- shell\nsleep 1; printf late",
        "paio 1\nid: broken\nname: Broken\nicon: kubai:link\noutput: copy\n\n--- shell\nexit 3"
    ]

    override func setUp() async throws {
        _ = NSApplication.shared
        clipboard = (NSPasteboard.general.pasteboardItems ?? []).map { old in
            let copy = NSPasteboardItem()
            for type in old.types { if let data = old.data(forType: type) { copy.setData(data, forType: type) } }
            return copy
        }
        let settings = coordinator.settings
        kept = (settings.actionOrder, settings.maxPrimaryActions, settings.barPlacements)
        for source in Self.plugins { try coordinator.pluginStore.saveApprovedPlugin(PluginParser.parse(source), replacingExisting: true) }
        settings.actionOrder = ["builtin.copy", "builtin.translate"] + ["quick", "silent", "slow", "broken"].map { "plugin.\($0)" }
        settings.maxPrimaryActions = 6
        settings.barPlacements = [:]
    }

    override func tearDown() async throws {
        coordinator.dismissSelectionPanel()
        coordinator.dismissStreamingPanel()
        for source in Self.plugins { try? coordinator.pluginStore.deletePlugin(id: PluginParser.parse(source).id) }
        (coordinator.settings.actionOrder, coordinator.settings.maxPrimaryActions, coordinator.settings.barPlacements) = kept
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects(clipboard)
    }

    private func pump(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    /// How long until that is so; nil when it never is.
    private func time(until limit: Double = 3, _ isSo: () -> Bool) -> Double? {
        let began = Date()
        while !isSo() {
            guard Date().timeIntervalSince(began) < limit else { return nil }
            pump(0.004)
        }
        return Date().timeIntervalSince(began)
    }

    /// Shows the bar for a new selection, and its window.
    private func bar(_ text: String = "Some selected words") throws -> (window: FadingPanel, payload: CapturePayload, pulse: BarPulse) {
        coordinator.dismissSelectionPanel()
        let screen = try XCTUnwrap(NSScreen.main)
        let payload = CapturePayload(source: .historyReplay, text: text, isEditable: false, anchorRectOnScreen: CGRect(x: screen.frame.midX, y: screen.frame.midY, width: 120, height: 20), screenFrame: screen.frame)
        coordinator.presentCapturedPayload(payload)
        var window: FadingPanel?
        XCTAssertNotNil(time { window = NSApp.windows.first { $0.isVisible && $0 is FloatingTransientPanel } as? FadingPanel; return window != nil })
        pump(0.05) // the buttons say where they are after the first layout
        return (try XCTUnwrap(window), payload, coordinator.capsuleKeyNavState.pulse)
    }

    private func action(_ id: String) throws -> ActionDescriptor {
        try XCTUnwrap(coordinator.capsuleKeyNavState.allActions.first { $0.id == id }, id)
    }

    private var hasToast: Bool { ToastHUDController.shared.currentWindowID != nil }

    private func waitForNoToast() { XCTAssertNotNil(time(until: 5) { !hasToast }) }

    func testCopyIsTickedOnItsButtonAndNowhereElse() throws {
        waitForNoToast()
        let (window, payload, pulse) = try bar()
        // A real press on the button, whose place in the bar is counted from the top left of the surface.
        let button = try XCTUnwrap(pulse.buttons["builtin.copy"]), surface = try XCTUnwrap(pulse.view)
        let spot = surface.convert(CGPoint(x: button.midX, y: button.midY), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            window.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(with: type, location: spot, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                              windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)))
        }
        XCTAssertNotNil(time(until: 1) { !window.isVisible }, "the button was pressed")
        XCTAssertEqual(NSPasteboard.general.string(forType: .string), payload.text, "at once, not after the animation")
        XCTAssertFalse(window.isVisible, "closed for everybody else")
        XCTAssertTrue(window.isLeaving && window.ignoresMouseEvents)
        XCTAssertEqual(pulse.done, "builtin.copy")
        XCTAssertFalse(hasToast, "the tick says it")

        let stayed = try XCTUnwrap(time { !window.isLeaving })
        XCTAssertGreaterThan(stayed, BarPulse.tickStay)
        XCTAssertLessThan(stayed, BarPulse.tickStay + PopMotion.leaveDuration + 0.15)
        XCTAssertNil(window.contentView)
    }

    /// The bar knows nothing of plugins: what they report decides.
    func testPluginsGetTheTickOnlyWhenTheyAreDone() throws {
        for (id, message) in [("plugin.quick", "done"), ("plugin.silent", nil)] {
            waitForNoToast()
            let (_, payload, pulse) = try bar()
            coordinator.executeAction(try action(id), on: payload, isFromPersistentImageCard: false)
            XCTAssertNil(pulse.done, "\(id) has only begun")
            let took = time(until: 1) { pulse.done != nil }
            XCTAssertLessThan(try XCTUnwrap(took, id), BarPulse.patience)
            XCTAssertEqual(pulse.done, id)
            XCTAssertFalse(hasToast)
            if let message { XCTAssertEqual(NSPasteboard.general.string(forType: .string), message) }
        }

        // Too slow for the bar: it goes, and the message comes as ever.
        waitForNoToast()
        var (window, payload, pulse) = try bar()
        coordinator.executeAction(try action("plugin.slow"), on: payload, isFromPersistentImageCard: false)
        let stayed = try XCTUnwrap(time { !window.isLeaving })
        XCTAssertGreaterThan(stayed, BarPulse.patience)
        XCTAssertNotNil(time(until: 4) { hasToast })
        XCTAssertNil(pulse.done)
        XCTAssertEqual(NSPasteboard.general.string(forType: .string), "late")

        // Failed: never a tick.
        waitForNoToast()
        (window, payload, pulse) = try bar()
        coordinator.executeAction(try action("plugin.broken"), on: payload, isFromPersistentImageCard: false)
        XCTAssertNotNil(time { hasToast }, "the reason")
        XCTAssertNil(pulse.done)

        // Reports nothing, like all that opens something: that is an answer by itself. (This one is not installed, so nothing opens.)
        (window, payload, pulse) = try bar()
        coordinator.executeAction(ActionDescriptor(id: "plugin.none", title: "", icon: .sfSymbol("globe"), category: .scriptPlugin, supportedKinds: [.text]), on: payload, isFromPersistentImageCard: false)
        XCTAssertLessThan(try XCTUnwrap(time { !window.isLeaving }), BarPulse.glance + PopMotion.leaveDuration + 0.2)
        XCTAssertNil(pulse.done)
    }

    func testAnActionOfAMenuCountsForTheButtonThatOpenedIt() throws {
        let (_, payload, pulse) = try bar()
        pulse.press(BarPulse.more)
        coordinator.executeAction(ActionDescriptor(id: "builtin.copy_plain", title: "", icon: .sfSymbol("doc"), category: .builtin, supportedKinds: [.text]), on: payload, isFromPersistentImageCard: false)
        XCTAssertEqual(pulse.done, BarPulse.more)
    }

    /// An answer that comes when the next bar is up already belongs to the old one.
    func testALateAnswerDoesNotTickTheNextBar() throws {
        let (_, payload, first) = try bar()
        coordinator.executeAction(try action("plugin.slow"), on: payload, isFromPersistentImageCard: false)
        let (window, next, second) = try bar("Other words")
        XCTAssertNotEqual(payload.id, next.id)
        XCTAssertNotNil(time(until: 4) { hasToast })
        XCTAssertTrue(first.done == nil && second.done == nil)
        XCTAssertTrue(window.isVisible)
    }

    /// `BAR_PULSE=<folder> swift test --filter BarPulseTests/testPictures`: the bar as the window server draws it, one picture
    /// before the click and one for every 1/60 s after it. The animations stand still for each, and all of it happens under the wallpaper.
    func testPictures() throws {
        guard let path = ProcessInfo.processInfo.environment["BAR_PULSE"] else { throw XCTSkip("Makes pictures; run it on purpose") }
        let folder = URL(fileURLWithPath: path), screen = try XCTUnwrap(NSScreen.screens.first)
        typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        let capture = unsafeBitCast(dlsym(dlopen(nil, RTLD_NOW), "CGWindowListCreateImage"), to: Capture.self)
        for (look, name) in [(NSAppearance.Name.aqua, "light"), (.darkAqua, "dark")] {
            for id in ["builtin.copy", "plugin.quick", "builtin.ask_ai", BarPulse.more] {
                let (window, _, pulse) = try bar()
                window.appearance = NSAppearance(named: look)
                window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) - 10)
                let area = window.frame.insetBy(dx: -30, dy: -30)
                let desk = NSWindow(contentRect: area, styleMask: .borderless, backing: .buffered, defer: false)
                desk.isReleasedWhenClosed = false
                desk.level = window.level
                desk.backgroundColor = look == .aqua ? NSColor(white: 0.93, alpha: 1) : NSColor(white: 0.16, alpha: 1)
                desk.orderFrontRegardless()
                window.orderFrontRegardless()
                pump(0.4)

                func picture(_ number: Int) throws {
                    let shot = capture(CGRect(x: area.minX, y: screen.frame.height - area.maxY, width: area.width, height: area.height), 4 | 8, UInt32(window.windowNumber), 8)
                    let picture = NSBitmapImageRep(cgImage: try XCTUnwrap(shot).takeRetainedValue())
                    try XCTUnwrap(picture.representation(using: .png, properties: [:])).write(to: folder.appendingPathComponent("\(name)-\(id)-\(String(format: "%02d", number)).png"))
                }
                try picture(0)
                pulse.press(id)
                pulse.play()
                window.orderOutReleasingContent(after: 60)
                let began = CACurrentMediaTime(), layer = try XCTUnwrap(window.contentView?.layer)
                if id != "builtin.ask_ai" { XCTAssertTrue(pulse.tick()) }
                window.keepPicture(for: 60)
                pump(0.4) // the icon has made room
                layer.speed = 0
                for frame in 0..<30 {
                    layer.timeOffset = began + Double(frame) / 60
                    CATransaction.flush()
                    pump(0.03)
                    try picture(frame + 1)
                }
                layer.speed = 1
                window.orderFrontRegardless()
                window.orderOut(nil)
                desk.close()
                pump(0.3)
            }
        }
    }
}
