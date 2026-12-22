import XCTest
@testable import PopAllInOneCore

@MainActor
final class TransientDismissTests: XCTestCase {
    /// A click in Settings (ignored for selection) must still close the 「在桌面预览」 capsule; a click on a floating panel must not.
    func testClickInOwnAppWindowDismissesButFloatingPanelDoesNot() {
        let monitor = GlobalInputMonitor()
        var dismissals = 0
        monitor.onOutsideInteractionForTransientDismiss = { _ in dismissals += 1 }
        monitor.isPointInsideIgnoredPopWindow = { _ in true }

        monitor.isPointInsideOwnAppWindow = { _ in false }
        monitor.processSyntheticGestureStep(type: .leftMouseDown, screenPoint: .zero)
        XCTAssertEqual(dismissals, 0)

        monitor.isPointInsideOwnAppWindow = { _ in true }
        monitor.processSyntheticGestureStep(type: .leftMouseDown, screenPoint: .zero)
        XCTAssertEqual(dismissals, 1)
    }

    /// The copy fallback's own ⌘C used to cancel its extraction (Gemini never popped) and to arm double-⌘C summon.
    func testOwnSyntheticKeyDownNeitherDismissesNorCountsAsCopy() {
        _ = NSApplication.shared
        let monitor = GlobalInputMonitor()
        var dismissals = 0
        var doubleCopies = 0
        monitor.onOutsideInteractionForTransientDismiss = { _ in dismissals += 1 }
        monitor.onDoubleCopy = { _ in doubleCopies += 1 }
        let ownPID = Int64(getpid())
        let userPID = ownPID + 1

        monitor.handleGlobalKeyDown(sourcePID: ownPID, isCopy: true, timestamp: 10.0)
        XCTAssertEqual(dismissals, 0)
        monitor.handleGlobalKeyDown(sourcePID: userPID, isCopy: true, timestamp: 10.1)
        XCTAssertEqual(dismissals, 1, "a real key press still dismisses")
        XCTAssertEqual(doubleCopies, 0, "our ⌘C plus one user ⌘C is not a double copy")
        monitor.handleGlobalKeyDown(sourcePID: userPID, isCopy: true, timestamp: 10.2)
        XCTAssertEqual(doubleCopies, 1, "two user ⌘C still summon")
    }

    /// Every floating panel (reply, translation, OCR, image card, pin, history) inherits CommandWClosablePanel:
    /// borderless, so AppKit disabled 关闭窗口 for them and ⌘W only beeped.
    func testBorderlessCardClosesOnCommandW() {
        _ = NSApplication.shared
        let panel = FloatingTransientPanel(contentRect: CGRect(x: 0, y: 0, width: 10, height: 10))
        let closeItem = NSMenuItem(title: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let otherItem = NSMenuItem(title: "缩放", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        XCTAssertTrue(panel.validateMenuItem(closeItem))
        XCTAssertFalse(panel.validateMenuItem(otherItem), "only 关闭窗口 is forced on; other items keep AppKit's answer")

        var closes = 0
        panel.onCloseRequest = { closes += 1 }
        panel.performClose(nil)
        XCTAssertEqual(closes, 1)
    }
}
