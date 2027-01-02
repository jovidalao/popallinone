import AppKit
import XCTest
@testable import PopAllInOneCore

/// Where the action bar comes up: out of the way of an app's own selection popup, or where the user dragged it.
@MainActor
final class BarPlacementTests: XCTestCase {
    private let visible = CGRect(x: 0, y: 0, width: 1440, height: 870)
    private let size = CGSize(width: 300, height: 58)
    private let anchor = CGRect(x: 600, y: 400, width: 200, height: 20)

    // MARK: The rules

    func testUsualPlaceIsCentredAboveAndBelowWhereTheScreenEnds() {
        XCTAssertEqual(BarPlacement().frame(size: size, anchor: anchor, visible: visible), CGRect(x: 550, y: 428, width: 300, height: 58))
        let top = CGRect(x: 600, y: 840, width: 200, height: 20)
        XCTAssertEqual(BarPlacement().frame(size: size, anchor: top, visible: visible).maxY, 832)
        let left = CGRect(x: 0, y: 400, width: 40, height: 20)
        XCTAssertEqual(BarPlacement().frame(size: size, anchor: left, visible: visible).minX, 8)
        let everything = CGRect(x: 0, y: 0, width: 1440, height: 870)
        XCTAssertTrue(visible.contains(BarPlacement().frame(size: size, anchor: everything, visible: visible)))
    }

    func testAPopupSendsTheBarToTheOtherSideAndPastItWhereThereIsNoRoom() {
        let popup = CGRect(x: 620, y: 430, width: 260, height: 40)
        let below = BarPlacement().frame(size: size, anchor: anchor, visible: visible, avoiding: [popup])
        XCTAssertEqual(below.maxY, anchor.minY - 8)
        XCTAssertFalse(BarPlacement.collides(below, with: [popup]))

        // A selection in the last line: no room below, so the bar goes on top of the popup.
        let low = CGRect(x: 600, y: 30, width: 200, height: 20), over = CGRect(x: 620, y: 60, width: 260, height: 40)
        let stacked = BarPlacement().frame(size: size, anchor: low, visible: visible, avoiding: [over])
        XCTAssertGreaterThanOrEqual(stacked.minY + BarPlacement.margin, over.maxY + BarPlacement.clearance)
        XCTAssertLessThan(stacked.minY + BarPlacement.margin, over.maxY + 20)

        // One beside the bar is not in the way.
        XCTAssertEqual(BarPlacement().frame(size: size, anchor: anchor, visible: visible, avoiding: [CGRect(x: 900, y: 430, width: 200, height: 40)]),
                       BarPlacement().frame(size: size, anchor: anchor, visible: visible))
    }

    func testADragIsRememberedAsSideDistanceAndShift() {
        let start = BarPlacement().frame(size: size, anchor: anchor, visible: visible)
        func drag(_ dx: CGFloat, _ dy: CGFloat, from start: CGRect? = nil, anchor other: CGRect? = nil) -> BarPlacement {
            let start = start ?? BarPlacement().frame(size: size, anchor: anchor, visible: visible)
            return BarPlacement().dragged(from: start, to: start.offsetBy(dx: dx, dy: dy), anchor: other ?? anchor)
        }
        XCTAssertEqual(drag(30, 50), BarPlacement(gap: 68, shift: 30))
        XCTAssertEqual(drag(0, -100).isBelow, true)
        XCTAssertEqual(drag(5, -96), BarPlacement(isBelow: true, gap: BarPlacement.defaultGap), "close to the usual spot is the usual spot")
        XCTAssertEqual(drag(-5, 4), BarPlacement())
        // Dropped on the selected text: it goes next to it.
        XCTAssertFalse(drag(0, -30).frame(size: size, anchor: anchor, visible: visible).insetBy(dx: 10, dy: 10).intersects(anchor))
        // The screen edge had pushed the bar aside; that is not something the user chose.
        let left = CGRect(x: 0, y: 400, width: 40, height: 20)
        XCTAssertEqual(drag(0, 40, from: BarPlacement().frame(size: size, anchor: left, visible: visible), anchor: left).shift, 0)
        // What is remembered is what the user saw.
        XCTAssertEqual(drag(30, 50).frame(size: size, anchor: anchor, visible: visible), start.offsetBy(dx: 30, dy: 50))
    }

    func testWhereTheUserPutTheBarNothingMovesItUnlessItIsOffTheScreen() {
        let mine = BarPlacement(gap: 60), popup = CGRect(x: 620, y: 430, width: 260, height: 80)
        XCTAssertEqual(mine.frame(size: size, anchor: anchor, visible: visible, avoiding: [popup], isFixed: true), mine.frame(size: size, anchor: anchor, visible: visible))
        let top = CGRect(x: 600, y: 800, width: 200, height: 20)
        XCTAssertLessThan(mine.frame(size: size, anchor: top, visible: visible, isFixed: true).maxY, top.minY)
    }

    // MARK: Seeing a popup

    func testOnlyAGroupOrANewButtonIsAPopup() {
        let bar = CGRect(x: 560, y: 438, width: 280, height: 38), across = CGRect(x: 560, y: 344, width: 280, height: 38)
        let bold = CGRect(x: 600, y: 445, width: 24, height: 24), link = CGRect(x: 640, y: 445, width: 40, height: 24)
        let farA = CGRect(x: 600, y: 350, width: 24, height: 24), farB = CGRect(x: 640, y: 350, width: 24, height: 24)
        func found(_ watch: inout PopupWatch, _ frames: [CGRect], in areas: [CGRect] = [.infinite]) -> Int {
            watch.obstacles(PopupLook(controls: PopupControls(frames: frames, areas: areas)), bar: bar, across: across).count
        }

        var watch = PopupWatch()
        XCTAssertEqual(found(&watch, [bold, link]), 2, "a toolbar that was faster than the bar")

        watch = PopupWatch()
        XCTAssertEqual(found(&watch, [bold]), 0, "one button may belong to the page")
        XCTAssertEqual(found(&watch, [bold.offsetBy(dx: 1, dy: -2)]), 0, "a page that settles is not a popup")
        XCTAssertEqual(found(&watch, [bold, link]), 1, "one that appears is a popup")

        watch = PopupWatch()
        XCTAssertEqual(found(&watch, [bold, link, farA, farB]), 0, "buttons on both sides are the page")

        // With the page from before the popup, a single button and a busy page are clear too.
        watch = PopupWatch(before: PopupControls(frames: [farA, farB]))
        XCTAssertEqual(found(&watch, [bold, farA, farB]), 1)
        XCTAssertEqual(found(&watch, [bold, farA, farB]), 0, "it is known now")
        watch = PopupWatch(before: PopupControls(frames: [bold]))
        XCTAssertEqual(found(&watch, [bold]), 0)

        // The bar went somewhere nobody had looked before, so its buttons are not known to be new.
        watch = PopupWatch()
        XCTAssertEqual(found(&watch, [], in: [across]), 0)
        XCTAssertEqual(found(&watch, [bold, link], in: [bar]), 0)

        // A page that was asleep: the first answer is the first look. An app that never answers is left alone.
        watch = PopupWatch()
        watch.gotNoAnswer()
        XCTAssertTrue(watch.readsControls)
        XCTAssertEqual(found(&watch, [bold, link]), 2)
        watch.gotNoAnswer()
        XCTAssertFalse(watch.readsControls)
        XCTAssertEqual(watch.obstacles(PopupLook(windows: [link]), bar: bar, across: across), [link])
    }

    func testPopupWindowsAreTheSmallOnesInFrontOfTheDocument() {
        func window(_ pid: pid_t, _ rect: CGRect, layer: Int = 0, alpha: Double = 1) -> [String: Any] {
            [kCGWindowOwnerPID as String: pid, kCGWindowLayer as String: layer, kCGWindowAlpha as String: alpha, kCGWindowBounds as String: rect.dictionaryRepresentation]
        }
        let toolbar = CGRect(x: 300, y: 200, width: 280, height: 44), other = CGRect(x: 100, y: 300, width: 200, height: 60)
        let found = AXService.popupWindows(in: [
            window(1, CGRect(x: 0, y: 0, width: 1440, height: 33), layer: 24), // the menu bar
            window(9, toolbar, layer: 101), // ours
            window(5, toolbar, layer: 101, alpha: 0),
            window(5, CGRect(x: 0, y: 0, width: 1, height: 1), layer: 8),
            window(5, other, layer: 3), // another selection tool
            window(7, toolbar, layer: 101), // the app's own
            window(7, CGRect(x: 0, y: 33, width: 1200, height: 800)),
            window(7, CGRect(x: 10, y: 10, width: 200, height: 100)) // behind the document
        ], over: 7, at: AXService.cgPointFromAppKitScreenPoint(CGPoint(x: 400, y: 400)), ownPID: 9)
        XCTAssertEqual(found, [other, toolbar].map(AXService.appKitRectFromCGRect))

        // Text in a small window: that window is where the text is, not a popup.
        let note = [window(7, CGRect(x: 300, y: 300, width: 400, height: 160)), window(7, toolbar)]
        XCTAssertTrue(AXService.popupWindows(in: note, over: 7, at: AXService.cgPointFromAppKitScreenPoint(CGPoint(x: 400, y: 400)), ownPID: 9).isEmpty)
    }

    // MARK: Remembering

    func testPlacesAreKeptPerAppAndSurviveARestart() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let settings = AppSettings(customDirectory: folder)
        XCTAssertNil(settings.barPlacement(for: ["a.b"]).key)
        settings.barPlacements = ["website:docs.test": BarPlacement(gap: 70), "a.b": BarPlacement(isBelow: true)]
        XCTAssertTrue(settings.saveImmediately())

        let again = AppSettings(customDirectory: folder)
        XCTAssertEqual(again.barPlacement(for: ["website:docs.test", "a.b"]).placement.gap, 70, "the website before its browser")
        XCTAssertTrue(again.barPlacement(for: ["website:other.test", "a.b"]).placement.isBelow)
        XCTAssertNil(again.barPlacement(for: ["c.d"]).key)
        again.barPlacements[AppSettings.everywhere] = BarPlacement(shift: 40)
        XCTAssertEqual(again.barPlacement(for: ["c.d"]).placement.shift, 40)

        // A damaged or older file is no reason to lose the other settings or to put the bar out of reach.
        XCTAssertEqual(try JSONDecoder().decode(BarPlacement.self, from: Data(#"{"isBelow":true,"gap":9000,"shift":-9000}"#.utf8)), BarPlacement(isBelow: true, gap: 240, shift: -240))
        XCTAssertTrue(try JSONDecoder().decode(AppSettings.PersistedData.self, from: Data(#"{"barPlacements":{"a":3}}"#.utf8)).barPlacements.isEmpty)
    }

    // MARK: The bar itself

    private func pump(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    private var bar: NSWindow? { NSApp.windows.first { $0.isVisible && $0 is FloatingTransientPanel } }

    /// The selection is put in the half of the screen the pointer is not in: a bar under the pointer stays where it is.
    private func present(app: String?, at anchor: CGRect) {
        AppCoordinator.shared.presentCapturedPayload(CapturePayload(
            source: .mouseSelection, text: "Some selected words", isEditable: false,
            originToken: SelectionOriginToken(pid: 1, bundleIdentifier: app, appName: "Test", axElement: nil, selectedRange: nil, originalText: "Some selected words"),
            sourceBundleID: app, sourceAppName: "Test", anchorRectOnScreen: anchor, screenFrame: NSScreen.main?.frame ?? .zero
        ))
        let end = Date().addingTimeInterval(3)
        while bar == nil, Date() < end { pump(0.005) }
    }

    func testTheBarMovesOffAPopupOnceAndStartsThereNextTime() throws {
        _ = NSApplication.shared
        let coordinator = AppCoordinator.shared, real = (coordinator.popupWindows, coordinator.popupControls), kept = coordinator.settings.barPlacements
        defer {
            coordinator.dismissSelectionPanel()
            (coordinator.popupWindows, coordinator.popupControls) = real
            coordinator.settings.barPlacements = kept
        }
        coordinator.settings.barPlacements = [:]
        let screen = try XCTUnwrap(NSScreen.main).visibleFrame
        let x = NSEvent.mouseLocation.x > screen.midX ? screen.minX + screen.width * 0.25 : screen.minX + screen.width * 0.75
        let anchor = CGRect(x: x - 60, y: screen.midY, width: 120, height: 20)
        let app = "test.\(UUID().uuidString)"

        // The app's toolbar comes up 120 ms after the bar, above the text.
        let popup = CGRect(x: anchor.midX - 100, y: anchor.maxY + 10, width: 200, height: 36)
        var began = Date()
        coordinator.popupControls = { _, _, _, _ in PopupControls(frames: []) }
        coordinator.popupWindows = { _, _ in Date().timeIntervalSince(began) > 0.12 ? [popup] : [] }
        present(app: app, at: anchor)
        XCTAssertGreaterThan(try XCTUnwrap(bar).frame.minY, anchor.maxY)
        pump(0.9)
        let moved = try XCTUnwrap(bar).frame
        XCTAssertEqual(moved.maxY, anchor.minY - 8, accuracy: 0.5)

        began = Date()
        coordinator.dismissSelectionPanel()
        present(app: app, at: anchor)
        XCTAssertEqual(try XCTUnwrap(bar).frame.origin.y, moved.origin.y, accuracy: 0.5, "it starts on the free side")
        pump(0.5)
        XCTAssertEqual(try XCTUnwrap(bar).frame.origin.y, moved.origin.y, accuracy: 0.5)

        // Another app has no popup, and nothing of the slide before is left in the shared window.
        coordinator.popupWindows = { _, _ in [] }
        coordinator.dismissSelectionPanel()
        present(app: app + ".other", at: anchor)
        pump(0.4)
        XCTAssertGreaterThan(try XCTUnwrap(bar).frame.minY, anchor.maxY)
    }

    /// What the user saw as a flash: the bar came up in one place and jumped to another while it was still fading in.
    func testAPopupThatIsThereFirstNeverSeesTheBarInItsPlace() throws {
        _ = NSApplication.shared
        let coordinator = AppCoordinator.shared, real = (coordinator.popupWindows, coordinator.popupControls), kept = coordinator.settings.barPlacements
        defer {
            coordinator.dismissSelectionPanel()
            (coordinator.popupWindows, coordinator.popupControls) = real
            coordinator.settings.barPlacements = kept
        }
        coordinator.settings.barPlacements = [:]
        let screen = try XCTUnwrap(NSScreen.main).visibleFrame
        let x = NSEvent.mouseLocation.x > screen.midX ? screen.minX + screen.width * 0.25 : screen.minX + screen.width * 0.75
        let anchor = CGRect(x: x - 60, y: screen.midY, width: 120, height: 20)
        let popup = CGRect(x: anchor.midX - 100, y: anchor.maxY + 10, width: 200, height: 36)
        let buttons = (0..<5).map { CGRect(x: popup.minX + 10 + CGFloat($0) * 36, y: popup.minY + 6, width: 28, height: 24) }

        /// Every height the bar was seen at, in order.
        func heights(_ seconds: Double) -> [CGFloat] {
            coordinator.dismissSelectionPanel()
            pump(0.2)
            present(app: "test.\(UUID().uuidString)", at: anchor)
            let end = Date().addingTimeInterval(seconds)
            var seen: [CGFloat] = []
            while Date() < end {
                if let y = bar?.frame.minY, y != seen.last { seen.append(y) }
                pump(0.003)
            }
            return seen
        }

        coordinator.popupControls = { _, _, _, _ in PopupControls(frames: []) }
        coordinator.popupWindows = { _, _ in [popup] }
        var bars = heights(0.4)
        XCTAssertEqual(bars.count, 1, "a window: \(bars)")
        XCTAssertLessThan(bars[0], anchor.minY)

        coordinator.popupWindows = { _, _ in [] }
        coordinator.popupControls = { _, _, _, _ in
            try? await Task.sleep(nanoseconds: 15_000_000)
            return PopupControls(frames: buttons)
        }
        // It answers in time. On a busy machine 15 ms can be more than the bar waits for.
        let patience = coordinator.popupPatience
        defer { coordinator.popupPatience = patience }
        coordinator.popupPatience = .seconds(3)
        bars = heights(0.4)
        XCTAssertEqual(bars.count, 1, "buttons in the page: \(bars)")
        XCTAssertLessThan(bars[0], anchor.minY)

        // An app that takes long to answer does not hold up the bar, and a move that has to be seen is a glide.
        // This one says nothing until it sees the bar. A bar that waited for it would come up below at once.
        coordinator.popupPatience = patience
        coordinator.popupControls = { _, _, _, _ in
            let end = Date().addingTimeInterval(2)
            while self.bar == nil, Date() < end { try? await Task.sleep(nanoseconds: 5_000_000) }
            return PopupControls(frames: buttons)
        }
        let slow = heights(0.9)
        XCTAssertGreaterThan(slow[0], anchor.maxY)
        XCTAssertLessThan(try XCTUnwrap(slow.last), anchor.minY)
        XCTAssertEqual(slow, slow.sorted(by: >), "one way only")
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            XCTAssertEqual(slow.count, 2, "\(slow)")
        } else {
            XCTAssertGreaterThan(slow.count, 5, "\(slow)")
        }
    }

    /// Real mouse events through the bar's own window: `•••` is a handle when the pointer moves and a button when it does not.
    func testTheMenuButtonDragsTheBarAndTheNextBarComesUpThere() throws {
        _ = NSApplication.shared
        let coordinator = AppCoordinator.shared, real = (coordinator.popupWindows, coordinator.popupControls), kept = coordinator.settings.barPlacements
        var pointer = CGPoint.zero, titles: [String] = []
        WindowHandle.pointer = { pointer }
        let menus = NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil) { note in
            MainActor.assumeIsolated {
                guard let menu = note.object as? NSMenu else { return }
                titles = menu.items.map(\.title)
                RunLoop.main.perform(inModes: [.eventTracking, .common]) { MainActor.assumeIsolated { menu.cancelTrackingWithoutAnimation() } }
            }
        }
        defer {
            NotificationCenter.default.removeObserver(menus)
            WindowHandle.pointer = { NSEvent.mouseLocation }
            coordinator.dismissSelectionPanel()
            (coordinator.popupWindows, coordinator.popupControls) = real
            coordinator.settings.barPlacements = kept
        }
        coordinator.settings.barPlacements = [:]
        coordinator.popupWindows = { _, _ in [] }
        coordinator.popupControls = { _, _, _, _ in PopupControls(frames: []) }
        let screen = try XCTUnwrap(NSScreen.main).visibleFrame
        let anchor = CGRect(x: screen.midX - 60, y: screen.midY, width: 120, height: 20)
        let app = "test.\(UUID().uuidString)"

        /// Presses `•••`, moves by each step in turn and lets go.
        func press(_ steps: [CGSize]) throws {
            let window = try XCTUnwrap(bar)
            let start = try XCTUnwrap(WindowHandle.centre(in: window)), spot = window.convertPoint(fromScreen: start)
            XCTAssertTrue(window.contentView?.hitTest(spot) is WindowHandle.HandleView, "nothing lies over the handle")
            func event(_ type: NSEvent.EventType) throws -> NSEvent {
                try XCTUnwrap(NSEvent.mouseEvent(with: type, location: spot, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            }
            var places = steps.map { CGPoint(x: start.x + $0.width, y: start.y + $0.height) } + [CGPoint(x: start.x + (steps.last?.width ?? 0), y: start.y + (steps.last?.height ?? 0))]
            pointer = start
            WindowHandle.pointer = { pointer = places.isEmpty ? pointer : places.removeFirst(); return pointer }
            for _ in steps { NSApp.postEvent(try event(.leftMouseDragged), atStart: false) }
            NSApp.postEvent(try event(.leftMouseUp), atStart: false)
            window.sendEvent(try event(.leftMouseDown))
        }

        present(app: app, at: anchor)
        pump(0.3)
        let usual = try XCTUnwrap(bar).frame
        try press([CGSize(width: 2, height: 1)])
        XCTAssertEqual(bar?.frame, usual, "a hand that is not quite still")
        XCTAssertTrue(coordinator.settings.barPlacements.isEmpty)
        XCTAssertFalse(titles.isEmpty, "a click opens the menu")
        XCTAssertFalse(titles.contains(L("Reset Bar Position", "动作栏恢复默认位置")))

        titles = []
        try press([CGSize(width: 10, height: -40), CGSize(width: 40, height: -160)])
        XCTAssertTrue(titles.isEmpty, "a drag is not a click")
        pump(0.4)
        let mine = try XCTUnwrap(bar).frame
        XCTAssertEqual(mine.minX, usual.minX + 40, accuracy: 0.5)
        XCTAssertEqual(mine.minY, usual.minY - 160, accuracy: 0.5)
        XCTAssertEqual(coordinator.settings.barPlacements[app]?.isBelow, true)
        XCTAssertEqual(coordinator.settings.barPlacements[app]?.shift, 40)

        coordinator.dismissSelectionPanel()
        present(app: app, at: anchor)
        XCTAssertEqual(try XCTUnwrap(bar).frame, mine)
        pump(0.3)
        try press([])
        XCTAssertTrue(titles.contains(L("Reset Bar Position", "动作栏恢复默认位置")))
        XCTAssertTrue(titles.contains(L("Use This Position in All Apps", "所有 App 都用这个位置")))

        coordinator.dismissSelectionPanel()
        present(app: nil, at: anchor)
        pump(0.3)
        try press([CGSize(width: 0, height: 60)])
        XCTAssertEqual(coordinator.settings.barPlacements["Test"]?.gap ?? 0, BarPlacement.defaultGap + 60, accuracy: 1, "a program without a bundle ID goes by its name")
    }
}

extension WindowHandle {
    /// Where `•••` is on the screen. The window can be wider than the bar, with the key hint under it.
    static func centre(in window: NSWindow) -> CGPoint? {
        func handle(in view: NSView) -> NSView? { view is HandleView ? view : view.subviews.lazy.compactMap(handle).first }
        return window.contentView.flatMap(handle).map { window.convertPoint(toScreen: $0.convert(CGPoint(x: $0.bounds.midX, y: $0.bounds.midY), to: nil)) }
    }
}
