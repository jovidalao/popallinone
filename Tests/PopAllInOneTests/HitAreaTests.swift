import AppKit
import SwiftUI
import Testing
@testable import PopAllInOneCore

/// Real clicks sent to a window: what is drawn as a button has to answer all the way to its edges.
@MainActor
@Suite(.serialized)
struct HitAreaTests {
    /// `point` is from the bottom left, as AppKit counts.
    private func click(_ window: NSWindow, _ point: CGPoint) {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            window.sendEvent(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }

    private func show(_ window: NSWindow) {
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.orderFrontRegardless()
        window.contentView?.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
    }

    @Test func guideButtonAnswersUpToTheStage() {
        var finished = 0
        let window = OnboardingWindowController.makeWindow(
            OnboardingFlowView(settings: .shared, permissions: .shared, step: .finish, moment: 0, onFinish: { finished += 1 }))
        show(window)
        defer { window.close() }
        // The left column is 350 wide with 28 of padding, so the button ends at 322.
        for x in [260.0, 290, 318] { click(window, CGPoint(x: x, y: 39)) }
        #expect(finished == 3)
    }

    @Test func iconButtonAnswersInItsMargin() {
        var clicks = 0
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 40, height: 40), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView:
            Button { clicks += 1 } label: { PopIconView("x", size: 10).frame(width: 40, height: 40) }
                .buttonStyle(PopTactileButtonStyle()))
        show(window)
        defer { window.close() }
        for point in [CGPoint(x: 20, y: 20), CGPoint(x: 5, y: 20), CGPoint(x: 35, y: 20)] { click(window, point) }
        #expect(clicks == 3)
    }

    @Test func checkboxAnswersBetweenBoxAndLabel() {
        var isOn = false
        var changes = 0
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 200, height: 40), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView:
            Toggle("Label", isOn: Binding(get: { isOn }, set: { isOn = $0; changes += 1 }))
                .toggleStyle(PopCheckboxToggleStyle())
                .frame(width: 200, height: 40, alignment: .leading))
        show(window)
        defer { window.close() }
        for x in [8.0, 19, 30] { click(window, CGPoint(x: x, y: 20)) }
        #expect(changes == 3)
    }
}
