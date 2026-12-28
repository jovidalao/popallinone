import AppKit
import XCTest
@testable import PopAllInOneCore
@testable import PopAllInOnePluginKit

/// Plugins with `output: badge`, with real scripts and the real bar in its real window.
@MainActor
final class PluginBadgeTests: XCTestCase {
    private let coordinator = AppCoordinator.shared
    private var clipboard: [NSPasteboardItem] = []
    private var keptPlacements: [String: BarPlacement] = [:]

    private static let any = "paio 1\nid: badge-any\nname: Any\noutput: badge\n\n--- shell\nprint \"$(wc -w | tr -d ' ') words\\nmore\""
    private static let digits = "paio 1\nid: badge-digits\nname: Digits\noutput: badge\nmatch: \\d\n\n--- shell\nsleep 0.3; print digits"
    private static let extra = "paio 1\nid: badge-extra\nname: Extra\noutput: badge\n\n--- shell\nprint extra"
    private static let quiet = "paio 1\nid: badge-aquiet\nname: Quiet\noutput: badge\nmatch: quiet\n\n--- shell\ntrue"
    private static let broken = "paio 1\nid: badge-broken\nname: Broken\noutput: badge\nmatch: quiet\n\n--- shell\nprint no; exit 3"

    override func setUp() async throws {
        _ = NSApplication.shared
        clipboard = (NSPasteboard.general.pasteboardItems ?? []).map { old in
            let copy = NSPasteboardItem()
            for type in old.types { if let data = old.data(forType: type) { copy.setData(data, forType: type) } }
            return copy
        }
        keptPlacements = coordinator.settings.barPlacements
        coordinator.settings.barPlacements = [:]
        for source in [Self.any, Self.digits, Self.extra, Self.quiet, Self.broken] {
            try coordinator.pluginStore.saveApprovedPlugin(PluginParser.parse(source), replacingExisting: true)
        }
    }

    override func tearDown() async throws {
        coordinator.dismissSelectionPanel()
        for id in ["any", "digits", "extra", "aquiet", "broken"] {
            coordinator.pluginStore.deletePlugin(id: "badge-\(id)")
            coordinator.settings.disabledActionIDs.remove("plugin.badge-\(id)")
        }
        coordinator.settings.barPlacements = keptPlacements
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects(clipboard)
    }

    private func pump(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    private func wait(_ limit: Double = 3, until isSo: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(limit)
        while !isSo() {
            guard Date() < end else { return false }
            pump(0.004)
        }
        return true
    }

    private var labels: [String] { coordinator.capsuleKeyNavState.badges.map(\.label) }

    private func payload(_ text: String, source: CaptureSource = .historyReplay, x: CGFloat = 0.5) throws -> CapturePayload {
        let screen = try XCTUnwrap(NSScreen.main).visibleFrame
        let anchor = CGRect(x: screen.minX + screen.width * x - 60, y: screen.midY, width: 120, height: 20)
        return CapturePayload(source: source, text: text, isEditable: false, anchorRectOnScreen: anchor, screenFrame: screen)
    }

    private func bar(_ payload: CapturePayload) throws -> NSWindow {
        coordinator.dismissSelectionPanel()
        coordinator.presentCapturedPayload(payload)
        var window: NSWindow?
        XCTAssertTrue(wait { window = NSApp.windows.first { $0.isVisible && $0 is FloatingTransientPanel }; return window != nil })
        return try XCTUnwrap(window)
    }

    func testTheyComeAfterTheBarAndMoveNothingInIt() throws {
        let window = try bar(payload("Some 3 words")), before = window.frame
        XCTAssertEqual(labels, [], "the bar does not wait")
        pump(0.05)
        let pulse = coordinator.capsuleKeyNavState.pulse, copy = try XCTUnwrap(pulse.buttons["builtin.copy"])
        XCTAssertTrue(wait { self.labels.count == 2 })
        XCTAssertEqual(labels, ["digits", "3 words"], "made for this text comes first, though it was slower; a third has no room")
        pump(0.1)
        XCTAssertEqual(window.frame.minX, before.minX, accuracy: 0.5)
        XCTAssertGreaterThan(window.frame.width, before.width + 60)
        XCTAssertEqual(try XCTUnwrap(pulse.buttons["builtin.copy"]).minX, copy.minX, accuracy: 0.5)
        XCTAssertFalse(coordinator.buildAllConfigurableActions().contains { $0.id.hasPrefix("plugin.badge-") }, "no button, no search result")

        // A real click copies all of it, and the bar stays.
        let button = try XCTUnwrap(pulse.buttons["plugin.badge-any"]), surface = try XCTUnwrap(pulse.view)
        XCTAssertLessThanOrEqual(button.maxX, surface.bounds.maxX + 0.5, "not cut off")
        let spot = surface.convert(CGPoint(x: button.midX, y: button.midY), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            window.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(with: type, location: spot, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                              windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)))
        }
        XCTAssertTrue(wait(1) { NSPasteboard.general.string(forType: .string) == "3 words\nmore" })
        XCTAssertTrue(window.isVisible)
    }

    func testNothingToSayAndMistakesShowNothing() throws {
        let window = try bar(payload("quiet please")), width = window.frame.width
        pump(0.6)
        XCTAssertEqual(labels, [])
        XCTAssertEqual(window.frame.width, width, accuracy: 0.5)
        XCTAssertNil(ToastHUDController.shared.currentWindowID)
    }

    func testWhoRuns() throws {
        func names(_ payload: CapturePayload) -> [String] { coordinator.badgePlugins(for: payload, analysis: SmartContentAnalysis()).map(\.name) }
        XCTAssertEqual(names(try payload("words")), ["Any", "Extra"])
        XCTAssertEqual(names(try payload("words 1")), ["Digits", "Any"])
        XCTAssertEqual(names(try payload("words 1", source: .brushOCR)), [], "its card has no room for them, so nothing runs")
        coordinator.settings.disabledActionIDs.insert("plugin.badge-any")
        XCTAssertEqual(names(try payload("words")), ["Extra"])
    }

    /// The scripts end with the bar, and a late answer never gets onto the next one.
    func testTheyEndWithTheBar() throws {
        _ = try bar(payload("Some 3 words"))
        let first = coordinator.capsuleKeyNavState
        _ = try bar(payload("Other words here"))
        pump(0.6)
        XCTAssertFalse(first.badges.contains { $0.label == "digits" })
        XCTAssertEqual(labels, ["3 words", "extra"])
    }

    func testAtTheEdgeTheBarStaysOnTheScreen() throws {
        let window = try bar(payload("Some 3 words", x: 0.98)), screen = try XCTUnwrap(NSScreen.main).visibleFrame
        try XCTSkipIf(window.frame.contains(NSEvent.mouseLocation), "The pointer is on it")
        XCTAssertTrue(wait { self.labels.count == 2 })
        pump(0.1)
        XCTAssertLessThanOrEqual(window.frame.maxX, screen.maxX)
    }

    func testTheLabelIsShortAndTheCopyIsNot() throws {
        let plugin = try PluginParser.parse(Self.any), long = String(repeating: "长", count: 40)
        let badge = try XCTUnwrap(PluginBadge(plugin, output: "\n  \(long)\r\nsecond\n"))
        XCTAssertEqual(badge.label, String(repeating: "长", count: 23) + "…")
        XCTAssertEqual(badge.output, "\(long)\r\nsecond")
        XCTAssertNil(PluginBadge(plugin, output: " \n\t\n"))
    }
}
