import XCTest
@testable import PopAllInOneCore

/// The 动作栏「发给 AI」editor: one default the capsule and the settings agree on, and editable shipped prompts.
final class AIActionEditorTests: XCTestCase {
    private func route(_ id: String) -> AIRouteMenuItem {
        AIRouteMenuItem(id: id, title: id, subtitle: "", symbolName: "sparkles", trustBadge: .externalApp)
    }

    @MainActor
    func testChosenDefaultIsTheRouteTheCapsuleUses() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PopAIDefault_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let settings = AppSettings(customDirectory: dir)
        let clis = Array(settings.cliConfigs.prefix(2))
        try XCTSkipIf(clis.count < 2, "needs two shipped CLI configs")
        let api = try XCTUnwrap(settings.apiProviders.first)
        let routes = [route("route.cli.\(clis[0].id)"), route("route.cli.\(clis[1].id)"), route("route.api.\(api.id)"), route("route.app.app.chatgpt"), route("route.app.app.claude")]

        // A CLI moves to the top, so「first enabled CLI」readers (AI translation too) pick it.
        settings.setDefaultAIRoute("route.cli.\(clis[1].id)")
        XCTAssertEqual(settings.cliConfigs.first?.id, clis[1].id)
        XCTAssertEqual(settings.defaultAIRoute(in: routes)?.id, "route.cli.\(clis[1].id)")

        settings.setDefaultAIRoute("route.app.app.claude")
        XCTAssertEqual(settings.preferredAIRoute, .desktopApp)
        XCTAssertEqual(settings.defaultAIRoute(in: routes)?.id, "route.app.app.claude")
        // A pinned app that is turned off falls back to the first enabled app, never across to a CLI or API.
        XCTAssertEqual(settings.defaultAIRoute(in: routes.filter { $0.id != "route.app.app.claude" })?.id, "route.app.app.chatgpt")

        settings.setDefaultAIRoute("route.api.\(api.id)")
        XCTAssertEqual(settings.preferredAIRoute, .directAPI)
        XCTAssertEqual(settings.activeAPIProviderID, api.id)
        XCTAssertNil(settings.defaultAIRoute(in: routes.filter { !$0.id.hasPrefix("route.api.") }), "a missing API is not swapped silently here")

        settings.saveImmediately()
        let reloaded = AppSettings(customDirectory: dir)
        XCTAssertEqual(reloaded.preferredDesktopAIAppID, "app.claude")
        XCTAssertEqual(reloaded.cliConfigs.first?.id, clis[1].id)
    }

    @MainActor
    func testEditedShippedPromptRunsAndPersists() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PopAIPrompt_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let settings = AppSettings(customDirectory: dir)
        settings.aiPromptOverrides = ["ai.proofread": "只改错别字：{{input}}", "ai.shorten": "  "]
        settings.saveImmediately()
        let overrides = AppSettings(customDirectory: dir).aiPromptOverrides

        XCTAssertEqual(AIOperationMenu.prompt(id: "ai.proofread", userPrompts: [], overrides: overrides)?.promptTemplate, "只改错别字：{{input}}")
        let shippedShorten = CustomPromptAction.builtinAIOperations.first { $0.id == "ai.shorten" }?.promptTemplate
        XCTAssertEqual(AIOperationMenu.prompt(id: "ai.shorten", userPrompts: [], overrides: overrides)?.promptTemplate, shippedShorten, "a blank edit never runs an empty prompt")
        // The user's own entry with a shipped id (润色 and co.) still wins over everything.
        var own = CustomPromptAction.polish
        own.promptTemplate = "译成日文：{{input}}"
        XCTAssertEqual(AIOperationMenu.prompt(id: own.id, userPrompts: [own], overrides: [own.id: "x"])?.promptTemplate, "译成日文：{{input}}")
    }

    @MainActor
    func testTheFormerAITranslateLeavesSavedSettings() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PopAITranslate_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let settings = AppSettings(customDirectory: dir)
        let old = CustomPromptAction(id: "prompt.translate", title: "AI 翻译", symbolName: "character.bubble", supportedKinds: [.text], promptTemplate: "{{input}}")
        settings.promptActions = [old, .polish, .polish]
        settings.saveImmediately()
        XCTAssertEqual(AppSettings(customDirectory: dir).promptActions.map(\.id), ["prompt.polish"])
    }

    func testEverySituationEntryIsAShippedOperation() {
        let shipped = Set(CustomPromptAction.builtinAIOperations.map(\.id))
        let listed = AIOperationMenu.situationGroups.flatMap { $0.items.map(\.id) }
        XCTAssertEqual(Set(listed).subtracting(shipped), [])
        XCTAssertEqual(Set(listed), shipped, "every shipped operation sits under a situation")
        XCTAssertEqual(listed.count, Set(listed).count)
    }
}
