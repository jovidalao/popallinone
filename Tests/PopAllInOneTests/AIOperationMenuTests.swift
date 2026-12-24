import XCTest
@testable import PopAllInOneCore

final class AIOperationMenuTests: XCTestCase {

    private func menu(_ text: String?, kind: PayloadKind = .text, editable: Bool = false, app: SourceAppCategory = .general, prompts: [CustomPromptAction] = CustomPromptAction.defaultPrompts) -> AIOperationMenu {
        AIOperationMenu.build(kind: kind, text: text, isEditable: editable, appCategory: app, analysis: SmartContentDetector.analyze(text: text), userPrompts: prompts)
    }

    func testEditableProseRecommendsPolishAndKeepsItOutOfCommon() {
        let m = menu("我觉得这个方案还可以再改改，你看看怎么样呢", editable: true, app: .chatOrMail)
        XCTAssertTrue(m.recommended.map(\.id).contains("prompt.polish"))
        XCTAssertTrue(m.recommended.map(\.id).contains("ai.proofread"))
        XCTAssertLessThanOrEqual(m.recommended.count, 3)
        XCTAssertFalse(m.common.map(\.id).contains("prompt.polish"), "a recommended operation is not listed twice")
        XCTAssertTrue(m.common.map(\.id).contains("ai.summarize"))
        XCTAssertFalse(m.common.contains { $0.supportedKinds.contains(.image) && !$0.supportedKinds.contains(.text) })
    }

    func testErrorRecommendsFixAndImageGetsImageOperations() {
        let err = menu("TypeError: Cannot read properties of undefined (reading 'map')\n    at App.render (app.js:42:13)")
        XCTAssertEqual(err.recommended.map(\.id), ["ai.explain"], "code and error logs get the general explain, no code-only operation")

        let image = menu(nil, kind: .image)
        XCTAssertEqual(image.recommended.map(\.id), ["prompt.explain_image", "ai.image_to_markdown"])
        XCTAssertTrue(image.common.isEmpty)
    }

    func testAIButtonSuggestionOnlyOnClearSignals() {
        XCTAssertEqual(menu("TypeError: Cannot read properties of undefined (reading 'map')\n    at App.render (app.js:42:13)").suggested?.id, "ai.explain")
        XCTAssertNotEqual(menu("我觉得这个方案还可以再改改，你看看怎么样呢", editable: true).suggested?.id, "prompt.polish",
                          "length/editability guesses never relabel the button")
        XCTAssertNil(menu("明日は雨の予報なので、集合場所を駅の北口に変更します。").suggested, "foreign text gets the Translate button, not a second one from AI")
        XCTAssertNil(menu(nil, kind: .image).suggested, "images keep the plain 发给 AI")
    }

    func testUserPromptsOverrideBuiltinsAndOwnPromptsAreCustom() {
        var polish = CustomPromptAction.polish
        polish.title = "我的润色"
        polish.promptTemplate = "改得更口语：{{input}}"
        let mine = CustomPromptAction(id: "prompt.mine", title: "写成周报", symbolName: "doc", supportedKinds: [.text], promptTemplate: "{{input}}")
        let m = menu("hello", prompts: [polish, mine])

        XCTAssertEqual(m.custom.map(\.id), ["prompt.mine"])
        XCTAssertEqual(m.common.first { $0.id == "prompt.polish" }?.title, "我的润色")
        XCTAssertEqual(AIOperationMenu.prompt(id: "prompt.polish", userPrompts: [polish])?.promptTemplate, "改得更口语：{{input}}")
        XCTAssertNotNil(AIOperationMenu.prompt(id: "ai.summarize", userPrompts: []), "shipped operations run without a saved prompt")
    }
}
