import XCTest
import SwiftUI
import KubaiIcons
@testable import PopAllInOneCore

/// Icons the user picks for the buttons of the bar.
@MainActor
final class ActionIconTests: XCTestCase {
    private var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("ActionIcons-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    private func icon(_ id: String, _ s: AppSettings) -> String? {
        AppCoordinator.shared.buildAllConfigurableActions(using: s).first { $0.id == id }?.drawnIcon.lineName
    }

    func testPickedIconShowsOnTheBarStaysAndCanBeUndone() throws {
        let s = AppSettings(customDirectory: folder)
        s.actionFolders = [ActionFolder(id: "folder.x", title: "X")]
        s.promptActions = [CustomPromptAction(id: "prompt.mine", title: "Mine", symbolName: "sparkles", supportedKinds: [.text], promptTemplate: "{{input}}")]
        let ids = ["builtin.copy", "builtin.ask_ai", "folder.x", "prompt.mine"]
        let before = ids.map { icon($0, s) }
        XCTAssertEqual(before, ["copy", "sparkles", "folder", "sparkles"])

        for id in ids { s.setIcon("rocket", for: id) }
        XCTAssertTrue(ids.allSatisfy(s.hasPickedIcon))
        XCTAssertEqual(s.actionIcons.keys.sorted(), ["builtin.ask_ai", "builtin.copy"], "prompts and folders keep the icon in their own entry")
        s.saveImmediately()

        let reloaded = AppSettings(customDirectory: folder)
        XCTAssertEqual(ids.map { icon($0, reloaded) }, Array(repeating: "rocket", count: 4))
        let payload = CapturePayload(source: .mouseSelection, text: "Hello there", anchorRectOnScreen: .zero, screenFrame: .zero)
        let ai = AppCoordinator.shared.buildOrderedActions(for: payload, using: reloaded).first { $0.id == "builtin.ask_ai" }
        XCTAssertEqual(ai?.icon, .kubai("rocket"), "a picked icon wins over the one of the suggested AI action")

        for id in ids { reloaded.setIcon(nil, for: id) }
        XCTAssertFalse(ids.contains(where: reloaded.hasPickedIcon))
        XCTAssertEqual(ids.map { icon($0, reloaded) }, before)
    }

    func testActionIsInOneFolderAtMost() {
        let s = AppSettings(customDirectory: folder)
        s.actionFolders = [ActionFolder(id: "a", title: "A"), ActionFolder(id: "b", title: "B")]
        s.moveAction("builtin.copy", toFolder: "a")
        s.moveAction("builtin.copy", toFolder: "b")
        XCTAssertEqual(s.actionFolders.map(\.actionIDs), [[], ["builtin.copy"]])
        s.moveAction("builtin.copy", toFolder: ActionItemEditor.noFolder)
        XCTAssertEqual(s.actionFolders.map(\.actionIDs), [[], []])
    }

    func testMacWithAnOlderVersionDoesNotClearPickedIcons() throws {
        var data = AppSettings.PersistedData()
        let base = SyncedActionsAndSmartConfig(from: data)
        data.actionIcons = ["builtin.copy": "kubai:rocket"]
        let local = SyncedActionsAndSmartConfig(from: data)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(base)) as? [String: Any])
        json["actionIcons"] = nil
        let old = try JSONDecoder().decode(SyncedActionsAndSmartConfig.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(old.actionIcons)
        for preferRemote in [true, false] {
            XCTAssertEqual(SyncedActionsAndSmartConfig.mergeThreeWay(base: local, local: local, remote: old, preferRemoteOnConflict: preferRemote).actionIcons, data.actionIcons)
            XCTAssertEqual(SyncedActionsAndSmartConfig.mergeThreeWay(base: local, local: local, remote: base, preferRemoteOnConflict: preferRemote).actionIcons, [:], "an icon undone on the other Mac is undone here")
        }
    }

    func testCatalogIsCompleteAndFoundInBothLanguages() async {
        let entries = await IconCatalog.all.value
        XCTAssertEqual(entries.count, KubaiLineName.allCases.count)
        XCTAssertEqual(Set(entries.map(\.category)), Set(IconCatalog.categories.map(\.id)))
        for name in IconCatalog.suggested {
            XCTAssertNotNil(KubaiLineName(rawValue: name), name)
            for guide in [PluginDeveloperGuide.englishMarkdown, PluginDeveloperGuide.chineseMarkdown] {
                XCTAssertTrue(guide.contains("`\(name)`"), "\(name) is not in the plugin guide")
            }
        }
        XCTAssertEqual(IconCatalog.search(" ", category: "", in: entries), IconCatalog.suggested)
        for (query, name) in [("send", "send"), ("map pin", "map-pin"), ("翻译", "languages"), ("发送", "send"), ("机器人", "bot"), ("计算器", "calculator")] {
            XCTAssertTrue(IconCatalog.search(query, category: "", in: entries).prefix(12).contains(name), query)
        }
        XCTAssertTrue(IconCatalog.search("", category: "weather", in: entries).contains("sun"))
        XCTAssertEqual(IconCatalog.search("qqqq", category: "", in: entries), [])
    }

    /// Real clicks: the rows can also be dragged, which must not swallow them.
    func testClicksOpenTheEditorAndTheIconPicker() async throws {
        let s = AppSettings(customDirectory: folder), controller = SettingsWindowController.shared
        controller.selectedTab = SettingsWindowController.actionsTab
        controller.openActionID = nil
        defer { controller.openActionID = nil }
        let view = SettingsMainView(controller: controller, settings: s, permissions: .shared, pluginStore: PluginStore(directoryURL: folder), hotKeys: .shared, coordinator: .shared)
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: CGRect(x: -5000, y: -5000, width: 920, height: 900), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(500))

        func click(_ x: CGFloat, _ y: CGFloat) async throws {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                window.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: 900 - y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                                  windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)))
                try await Task.sleep(for: .milliseconds(60))
            }
            try await Task.sleep(for: .milliseconds(400))
        }
        // The second row of the default order is Translate.
        try await click(600, 320)
        XCTAssertEqual(controller.openActionID, "builtin.translate")
        try await click(600, 320)
        XCTAssertNil(controller.openActionID, "a second click closes it")
        // A button of the preview opens its row. The bar is centered above the list; the first button left of the middle will do.
        try await click(540, 96)
        XCTAssertTrue(controller.openActionID?.hasPrefix("builtin.") == true, "clicked the preview, open: \(controller.openActionID ?? "nothing")")
        XCTAssertNil(controller.actionToReveal)
        controller.openActionID = nil
        controller.selectedTab = SettingsWindowController.generalTab // back to the top of the list
        try await Task.sleep(for: .milliseconds(100))
        controller.selectedTab = SettingsWindowController.actionsTab
        try await Task.sleep(for: .milliseconds(400))
        let before = NSApp.windows.filter(\.isVisible).count
        try await click(313, 320)
        XCTAssertNil(controller.openActionID, "the icon opens only the picker")
        XCTAssertEqual(NSApp.windows.filter(\.isVisible).count, before + 1)
    }

    /// `ACTION_ICONS=<folder> swift test --filter ActionIconTests/testPictures`
    func testPictures() async throws {
        guard let path = ProcessInfo.processInfo.environment["ACTION_ICONS"] else { throw XCTSkip("Set ACTION_ICONS to a folder") }
        _ = await IconCatalog.all.value
        PopLocalization.setAppLanguage(.simplifiedChinese)
        defer { PopLocalization.setAppLanguage(.system) }
        let s = AppSettings(customDirectory: folder), controller = SettingsWindowController.shared
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let store = PluginStore(directoryURL: folder.appendingPathComponent("Plugins"))
        s.actionFolders = [ActionFolder(id: "folder.x", title: L("Formatting", "排版"), actionIDs: ["builtin.copy_quote", "builtin.copy_plain"])]
        s.maxPrimaryActions = 8
        s.actionOrder = ["builtin.copy", "folder.x", "prompt.polish", "builtin.translate"]
        controller.selectedTab = SettingsWindowController.actionsTab
        defer { controller.openActionID = nil }

        func save<V: View>(_ view: V, _ size: CGSize, _ name: String, dark: Bool) async throws {
            let host = NSHostingView(rootView: view.environment(\.colorScheme, dark ? .dark : .light))
            host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -5000, y: -5000), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = host.appearance
            window.contentView = host
            window.orderFrontRegardless()
            try await Task.sleep(for: .milliseconds(700))
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path).appendingPathComponent("\(name).png"))
            window.close()
        }
        for (open, name, dark) in [(nil, "list", false), ("builtin.copy", "copy", false), ("prompt.polish", "prompt", true), ("folder.x", "folder", false), ("builtin.save_to_note", "notes", true)] as [(String?, String, Bool)] {
            controller.openActionID = open
            let view = SettingsMainView(controller: controller, settings: s, permissions: .shared, pluginStore: store, hotKeys: .shared, coordinator: .shared)
            try await save(view, CGSize(width: 920, height: 1250), name, dark: dark)
        }
        try await save(ActionIconPicker(selected: "send", onPick: { _ in }, onReset: {}).background(Color(white: 0.97)), CGSize(width: 370, height: 330), "picker", dark: false)

        let plugins = try ["send-to-muse", "bob-translate", "half-size", "json-to-typescript", "clean-link"].map { id in
            try PluginPackageIO.parse(Data(contentsOf: root.appendingPathComponent("Plugins/\(id).paio"))).toActionDescriptor()
        }
        for dark in [false, true] {
            let bar = CapsuleActionBarView(actions: Array(ActionDescriptor.standardBuiltinActions.prefix(3)) + plugins, maxPrimaryCount: 12, appearance: dark ? .dark : .light, aiRoutes: [],
                                           onTriggerAction: { _ in }, onTriggerAIRoute: { _ in }, onTriggerSearchEngine: { _ in }, onTriggerTextTransform: { _ in }, onCopyWordCountStats: {})
            try await save(bar.padding(20).background(Color(white: dark ? 0.25 : 0.85)), CGSize(width: 420, height: 80), "bar-\(dark ? "dark" : "light")", dark: dark)
        }
    }
}
