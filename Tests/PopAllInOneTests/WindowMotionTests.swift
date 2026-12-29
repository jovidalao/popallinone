import XCTest
@testable import PopAllInOneCore

@MainActor
final class WindowMotionTests: XCTestCase {
    private func panel() -> FadingPanel {
        let panel = FadingPanel(contentRect: CGRect(x: 40, y: 40, width: 60, height: 30), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.contentView = NSView()
        panel.isReleasedWhenClosed = false
        return panel
    }

    private func wait(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    func testAClosedPanelIsClosedAtOnceAndOnlyFades() throws {
        try XCTSkipIf(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, "nothing fades with Reduce Motion")
        let panel = panel()
        panel.orderFrontRegardless()
        XCTAssertTrue(panel.isVisible)

        panel.orderOutReleasingContent()
        XCTAssertFalse(panel.isVisible)
        XCTAssertTrue(panel.isLeaving)
        XCTAssertTrue(panel.ignoresMouseEvents, "clicks go to what is underneath")
        XCTAssertNotNil(panel.contentView, "or it would go blank instead of fading")

        // Shown again halfway: the end of the first closing must not take it away.
        panel.orderFrontRegardless()
        XCTAssertTrue(panel.isVisible)
        XCTAssertFalse(panel.isLeaving || panel.ignoresMouseEvents)
        wait(PopMotion.leaveDuration * 2)
        XCTAssertTrue(panel.isVisible)
        XCTAssertNotNil(panel.contentView)

        panel.orderOutReleasingContent()
        wait(PopMotion.leaveDuration * 2)
        XCTAssertFalse(panel.isLeaving || panel.isVisible || panel.ignoresMouseEvents)
        XCTAssertNil(panel.contentView)
    }

    /// `.none` stands for Reduce Motion here: no fade, but the answer to a click can still be read.
    func testAPictureStaysAsLongAsItIsNeeded() {
        for behavior in [NSWindow.AnimationBehavior.default, .none] {
            let panel = panel()
            panel.animationBehavior = behavior
            panel.orderFrontRegardless()
            XCTAssertFalse(panel.keepPicture(for: 1), "it is open")
            panel.orderOutReleasingContent(after: 0.15)
            XCTAssertFalse(panel.isVisible)
            XCTAssertTrue(panel.isLeaving && panel.ignoresMouseEvents)
            // Measures how long it stays instead of looking at a set time: a busy machine can sleep through any set time.
            let kept = CACurrentMediaTime()
            XCTAssertTrue(panel.keepPicture(for: 0.4))
            while panel.isLeaving, CACurrentMediaTime() - kept < 10 { wait(0.01) }
            XCTAssertGreaterThanOrEqual(CACurrentMediaTime() - kept, 0.4, "the first end does not count any more")
            XCTAssertFalse(panel.isLeaving || panel.isVisible || panel.ignoresMouseEvents)
            XCTAssertFalse(panel.keepPicture(for: 1), "it is gone")
            XCTAssertNil(panel.contentView)
        }
    }

    func testAPanelWithoutAnimationIsGoneAtOnce() {
        let panel = panel()
        panel.animationBehavior = .none
        panel.orderFrontRegardless()
        panel.orderOutReleasingContent()
        XCTAssertFalse(panel.isLeaving || panel.isVisible)
        // The view goes with the next turn of the main queue. Waits for that turn, not for a time: on a busy machine other
        // work can use up any short wait before it.
        let nextTurn = expectation(description: "next turn of the main queue")
        DispatchQueue.main.async { nextTurn.fulfill() }
        wait(for: [nextTurn], timeout: 10)
        XCTAssertNil(panel.contentView)
    }

    func testMarksGrowAlongTheLine() {
        let line = CGRect(x: 100, y: 500, width: 80, height: 20), longer = CGRect(x: 100, y: 500, width: 200, height: 20)
        let next = CGRect(x: 40, y: 470, width: 90, height: 20), before = CGRect(x: 60, y: 530, width: 300, height: 20)
        func glide(_ shown: [CGRect], _ goal: [CGRect]) -> [CGRect] { BrushOverlayController.glide(shown, to: goal, by: 0.5) }

        XCTAssertEqual(glide([], [line]), [line], "the first mark fades in where it is")
        XCTAssertEqual(glide([line], [longer]), [CGRect(x: 100, y: 500, width: 140, height: 20)])
        XCTAssertEqual(glide([line], [line, next])[1], CGRect(x: 40, y: 470, width: 45, height: 20), "the next line from its start")
        XCTAssertEqual(glide([line], [before, line])[0], CGRect(x: 210, y: 530, width: 150, height: 20), "the line before from its end")
        var shown = [line]
        for _ in 0..<20 { shown = glide(shown, [longer, next]) }
        XCTAssertEqual(shown, [longer, next], "and it arrives")

        // Labels with gaps between them are several marks on one line. The later ones used to start over from the first
        // with every frame, so they stopped a fifth of the way, away from the handle that could be dragged.
        let label = CGRect(x: 240, y: 501, width: 50, height: 18), last = CGRect(x: 330, y: 500, width: 90, height: 20)
        XCTAssertEqual(glide([line], [line, label])[1], CGRect(x: 240, y: 501, width: 25, height: 18), "from its start, not from the first label")
        XCTAssertEqual(glide([label], [line, label]), [CGRect(x: 140, y: 500, width: 40, height: 20), label], "drawn right to left")
        for goal in [[line, label, last, next], [label, last], [longer], [before, line, last]] {
            for _ in 0..<20 { shown = glide(shown, goal) }
            XCTAssertEqual(shown, goal)
        }
    }
}
