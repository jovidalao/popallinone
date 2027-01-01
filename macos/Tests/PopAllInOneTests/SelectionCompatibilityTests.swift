import AppKit
import XCTest
@testable import PopAllInOneCore

final class SelectionCompatibilityTests: XCTestCase {
    func testCopyWaitsForCompletedWriteWithoutDelayingNormalText() {
        XCTAssertTrue(AXService.needsAnotherCopyPoll(isHerdr: false, previousCount: nil, currentCount: 4, hasTypes: false))
        XCTAssertFalse(AXService.needsAnotherCopyPoll(isHerdr: false, previousCount: nil, currentCount: 5, hasTypes: true))
        XCTAssertTrue(AXService.needsAnotherCopyPoll(isHerdr: true, previousCount: nil, currentCount: 4, hasTypes: true))
        XCTAssertTrue(AXService.needsAnotherCopyPoll(isHerdr: true, previousCount: 4, currentCount: 5, hasTypes: true))
        XCTAssertFalse(AXService.needsAnotherCopyPoll(isHerdr: true, previousCount: 5, currentCount: 5, hasTypes: true))
    }

    func testHerdrRequiresNamedCopyAndUnmodifiedCommandC() {
        XCTAssertEqual(SourceAppCategory.classify(bundleID: "dev.herdr.app"), .terminal)
        for title in ["Copy", "复制", "拷贝"] {
            XCTAssertTrue(AXService.matchesCopyCommand(title: title, key: "c", modifiers: 0, requireCopyShortcut: true))
        }
        XCTAssertFalse(AXService.matchesCopyCommand(title: "Cancel", key: "C", modifiers: 0, requireCopyShortcut: true))
        XCTAssertFalse(AXService.matchesCopyCommand(title: "Copy", key: "C", modifiers: nil, requireCopyShortcut: true))
        XCTAssertFalse(AXService.matchesCopyCommand(title: "Copy", key: "C", modifiers: 1, requireCopyShortcut: true))
        XCTAssertFalse(AXService.matchesCopyCommand(title: "Copy", key: "X", modifiers: 0, requireCopyShortcut: true))
    }

    func testOrdinaryCopyMenuCanStillMatchTitleOrShortcut() {
        XCTAssertTrue(AXService.matchesCopyCommand(title: "Copy", key: nil, modifiers: nil, requireCopyShortcut: false))
        XCTAssertTrue(AXService.matchesCopyCommand(title: "Copiar", key: "C", modifiers: 0, requireCopyShortcut: false))
    }

    func testOffEditorDragRejectsOldFocusButAllowsReleaseOutside() {
        let editor = CGRect(x: -900, y: 120, width: 350, height: 240)
        let inside = CGPoint(x: -700, y: 185)
        let outside = CGPoint(x: -210, y: 185)
        XCTAssertTrue(AXService.missesEditor(editor, down: outside, up: CGPoint(x: -100, y: 185)))
        XCTAssertFalse(AXService.missesEditor(editor, down: inside, up: outside))
        XCTAssertFalse(AXService.missesEditor(editor, down: outside, up: inside))
        XCTAssertFalse(AXService.missesEditor(.zero, down: inside, up: outside))
    }

    @MainActor
    func testRichClipboardAndMultipleFilesSurviveBorrow() throws {
        let pb = NSPasteboard.withUniqueName()
        defer { pb.releaseGlobally() }
        let svc = AXService.shared
        let rich = NSPasteboardItem()
        rich.setString("甲 👩‍💻", forType: .string)
        let text = NSAttributedString(string: "甲 👩‍💻")
        let rtf = try text.data(
            from: NSRange(location: 0, length: text.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        rich.setData(rtf, forType: .rtf)
        let files = ["a.txt", "b.txt"].map { name in
            let item = NSPasteboardItem()
            item.setString("file:///tmp/" + name, forType: .fileURL)
            return item
        }
        for items in [[rich], files] {
            pb.clearContents()
            XCTAssertTrue(pb.writeObjects(items))
            let original = try XCTUnwrap(svc.snapshotPasteboard(pb))
            pb.clearContents()
            pb.setString("temporary", forType: .string)
            svc.restorePasteboardSnapshot(original, to: pb)
            let restored = try XCTUnwrap(pb.pasteboardItems)
            XCTAssertEqual(restored.count, items.count)
            for (entry, result) in zip(original, restored) {
                for (type, data) in entry.payloads { XCTAssertEqual(result.data(forType: type), data) }
            }
        }
    }

    /// The watch runs at utility QoS, which macOS slows down behind a locked screen, so a fixed sleep is flaky.
    /// The limit stays below the watch's own 0.5 s expiry: finishing in time means it reacted to the write.
    @MainActor
    private func waitForLateCopyWatch(_ svc: AXService) async {
        let deadline = ProcessInfo.processInfo.systemUptime + 0.4
        while svc.lateCopyWatchPending, ProcessInfo.processInfo.systemUptime < deadline {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    @MainActor
    func testLateCopyWaitsForDataAfterClear() async throws {
        let pb = NSPasteboard.withUniqueName()
        defer { pb.releaseGlobally() }
        let svc = AXService.shared
        pb.setString("original", forType: .string)
        let snapshot = try XCTUnwrap(svc.snapshotPasteboard(pb))
        let version = pb.changeCount
        await Task.detached {
            svc.watchForLateCopy(on: pb, snapshot: snapshot, since: version, seconds: 0.5, userActedWithin: { _ in false })
        }.value
        pb.clearContents()
        try await Task.sleep(nanoseconds: 65_000_000)
        XCTAssertTrue(svc.lateCopyWatchPending)
        pb.setString("late selection", forType: .string)
        await waitForLateCopyWatch(svc)
        XCTAssertEqual(pb.string(forType: .string), "original")
        XCTAssertFalse(svc.lateCopyWatchPending)
    }

    @MainActor
    func testScrollingDuringDragAndCancellingWithRightClick() {
        let monitor = GlobalInputMonitor()
        var gestures = 0
        monitor.onPotentialSelectionGesture = { _ in gestures += 1 }
        for cancel in [false, true] {
            monitor.processSyntheticGestureStep(type: .leftMouseDown, screenPoint: .zero)
            monitor.processSyntheticGestureStep(type: .scrollWheel, screenPoint: .zero, scrollDelta: CGPoint(x: 0, y: 120))
            if cancel { monitor.processSyntheticGestureStep(type: .rightMouseDown, screenPoint: .zero) }
            monitor.processSyntheticGestureStep(type: .leftMouseUp, screenPoint: CGPoint(x: 20, y: 10))
            XCTAssertEqual(gestures, 1)
        }
    }

    @MainActor
    func testDraggingAFileIsNotASelection() {
        let monitor = GlobalInputMonitor()
        var gestures = 0, dragCount = 7
        monitor.onPotentialSelectionGesture = { _ in gestures += 1 }
        monitor.dragPasteboardCount = { dragCount }
        for (startsDrag, expected) in [(false, 1), (true, 1), (false, 2)] {
            monitor.processSyntheticGestureStep(type: .leftMouseDown, screenPoint: .zero)
            monitor.processSyntheticGestureStep(type: .leftMouseDragged, screenPoint: CGPoint(x: 20, y: 0))
            if startsDrag { dragCount += 1 }
            monitor.processSyntheticGestureStep(type: .leftMouseUp, screenPoint: CGPoint(x: 200, y: 0))
            XCTAssertEqual(gestures, expected)
        }
    }

    @MainActor
    func testCopiedFilesAreNoSelectedTextButTheKeyboardTakesTheirPaths() {
        let pb = NSPasteboard.withUniqueName()
        defer { pb.releaseGlobally() }
        pb.setString("words", forType: .string)
        XCTAssertEqual(AXService.copiedText(on: pb, ignoringFiles: true), "words")
        pb.clearContents()
        let item = NSPasteboardItem()
        item.setString("file:///Applications/PopAllInOne.app/", forType: .fileURL)
        item.setString("PopAllInOne", forType: .string)
        pb.writeObjects([item])
        XCTAssertNil(AXService.copiedText(on: pb, ignoringFiles: true))
        XCTAssertEqual(AXService.copiedText(on: pb, ignoringFiles: false), "/Applications/PopAllInOne.app")
        pb.clearContents()
        pb.writeObjects([URL(fileURLWithPath: "/tmp/我的 项目", isDirectory: true) as NSURL, URL(fileURLWithPath: "/tmp/a.txt") as NSURL])
        XCTAssertEqual(AXService.copiedText(on: pb, ignoringFiles: false), "/tmp/我的 项目\n/tmp/a.txt")
    }

    @MainActor
    func testUniversalClipboardIsNotBorrowedOrOverwrittenByLateCopy() async throws {
        let pb = NSPasteboard.withUniqueName()
        defer { pb.releaseGlobally() }
        let svc = AXService.shared
        pb.setString("local", forType: .string)
        let snapshot = try XCTUnwrap(svc.snapshotPasteboard(pb))
        let version = pb.changeCount
        await Task.detached {
            svc.watchForLateCopy(on: pb, snapshot: snapshot, since: version, seconds: 0.5, userActedWithin: { _ in false })
        }.value
        let remote = NSPasteboardItem()
        remote.setData(Data(), forType: PasteboardMarkers.remote)
        pb.clearContents()
        pb.writeObjects([remote])
        await waitForLateCopyWatch(svc)
        XCTAssertFalse(svc.lateCopyWatchPending)
        XCTAssertTrue(pb.types?.contains(PasteboardMarkers.remote) == true)
        XCTAssertNil(svc.snapshotPasteboard(pb))
    }

    // MARK: Our own windows are never asked through AX

    /// AX answers for the calling process on the calling thread, so a hit on one of our panels ran SwiftUI off the main
    /// thread and could hang the app.
    @MainActor
    func testHitTestNeverEntersOurOwnWindow() async throws {
        final class Probe: NSView {
            nonisolated(unsafe) var wasAsked = false
            override func accessibilityHitTest(_ point: NSPoint) -> Any? {
                wasAsked = true
                return nil
            }
        }
        let finder = try XCTUnwrap(NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first).processIdentifier
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let probe = Probe()
        let panel = NSPanel(contentRect: CGRect(x: screen.frame.midX, y: screen.frame.midY, width: 60, height: 40), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.level = .screenSaver
        panel.contentView = probe
        panel.orderFrontRegardless()
        defer { panel.close() }
        let point = AXService.cgPointFromAppKitScreenPoint(CGPoint(x: panel.frame.midX, y: panel.frame.midY))
        func onScreen() -> [[String: Any]] { CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? [] }
        for _ in 0..<50 where !AXService.isOwnWindow(in: onScreen(), over: finder, at: point) { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertTrue(AXService.isOwnWindow(in: onScreen(), over: finder, at: point))

        let own = getpid()
        await Task.detached {
            var hit: AXUIElement?
            // The test runner answers "not implemented" for itself, before it gets to the view.
            XCTAssertNotEqual(AXService.shared.copyElement(at: point, pid: finder, &hit), .notImplemented)
            XCTAssertNotEqual(AXService.shared.copyElement(at: point, pid: own, &hit), .success)
        }.value
        XCTAssertFalse(probe.wasAsked)
    }

    func testOwnWindowCountsOnlyInFrontOfTheTarget() {
        func window(_ pid: pid_t, _ rect: CGRect) -> [String: Any] {
            [kCGWindowOwnerPID as String: pid, kCGWindowBounds as String: rect.dictionaryRepresentation]
        }
        let bar = window(9, CGRect(x: 100, y: 100, width: 200, height: 40)), page = window(7, CGRect(x: 0, y: 0, width: 800, height: 600))
        let onBar = CGPoint(x: 150, y: 120), beside = CGPoint(x: 400, y: 400)
        XCTAssertTrue(AXService.isOwnWindow(in: [bar, page], over: 7, at: onBar, ownPID: 9))
        XCTAssertFalse(AXService.isOwnWindow(in: [bar, page], over: 7, at: beside, ownPID: 9))
        XCTAssertFalse(AXService.isOwnWindow(in: [page, bar], over: 7, at: onBar, ownPID: 9))
    }
}
