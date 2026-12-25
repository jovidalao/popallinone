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

    func testTheAIButtonAlwaysNamesOneAction() {
        for text in ["TypeError: Cannot read properties of undefined (reading 'map')", "serendipity", String(repeating: "长文。", count: 200)] {
            XCTAssertEqual(menu(text, editable: true).suggested?.id, "ai.explain")
        }
        XCTAssertEqual(menu(nil, kind: .image).suggested?.id, "prompt.explain_image")
    }

    /// What the user reads in the field is all that is sent, besides the selection.
    @MainActor
    func testTheInstructionIsSplitFromTheSelectionAndPutTogetherAgain() {
        let payload = CapturePayload(source: .mouseSelection, text: "正文 {{input}}", anchorRectOnScreen: .zero, screenFrame: .zero)
        for language in [ResolvedLanguage.english, .simplifiedChinese] {
            PopLocalization.withLanguage(language) {
                for action in CustomPromptAction.builtinAIOperations where action.supportedKinds == [.text] {
                    let shown = AskQuestionSession.instruction(of: action.promptTemplate)
                    XCTAssertFalse(shown.contains("{{input}}"))
                    XCTAssertEqual(AppCoordinator.shared.composePrompt(payload: payload, template: shown), AppCoordinator.shared.composePrompt(payload: payload, template: action.promptTemplate), action.id)
                }
            }
        }
        XCTAssertEqual(AskQuestionSession.instruction(of: "{{input}}"), "")
        XCTAssertEqual(AskQuestionSession.instruction(of: "把「{{input}}」译成日文"), "把「{{input}}」译成日文", "a selection in the middle stays in sight")
        XCTAssertEqual(AskQuestionSession.instruction(of: "比较 {{input}} 和 {{input}}"), "比较 {{input}} 和 {{input}}")
    }

    @MainActor
    func testSwitchingActionsKeepsWhatTheUserWrote() {
        let explain = CustomPromptAction.builtinAIOperations[0], polish = CustomPromptAction.polish
        let session = AskQuestionSession(action: explain, actions: [explain, polish])
        XCTAssertFalse(session.isOwnWording, "an untouched prompt closes with a click elsewhere")
        session.question += "用小学生能懂的话。"
        XCTAssertTrue(session.isOwnWording)
        session.pick(polish)
        XCTAssertFalse(session.isOwnWording)
        session.pick(explain)
        XCTAssertTrue(session.question.hasSuffix("用小学生能懂的话。"))
        XCTAssertEqual(session.template, session.question)
        session.question = " "
        XCTAssertFalse(session.canSend, "without an AI app to go on in, a bare selection is no request")
    }

    @MainActor
    func testExplanationsComeInTheUsersLanguageAndOldDefaultsAreRenewed() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PopAILanguage_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let settings = AppSettings(customDirectory: dir)
        XCTAssertFalse(settings.sendsToAIDirectly, "the user sees the prompt first")
        settings.appLanguage = .simplifiedChinese
        XCTAssertEqual(settings.answerLanguage, TranslationLanguage.zhHans.promptName, "the language of the app, even on a Mac in English")
        settings.defaultTranslationTarget = .ja
        XCTAssertEqual(settings.answerLanguage, TranslationLanguage.ja.promptName)
        let name = settings.answerLanguage
        for id in ["ai.explain", "ai.summarize", "prompt.explain_image"] {
            let prompt = settings.aiOperation(id)?.promptTemplate ?? ""
            XCTAssertTrue(prompt.contains(name) && !prompt.contains("{{language}}"), id)
        }

        var old = CustomPromptAction.polish, own = CustomPromptAction.explainImage
        old.promptTemplate = "请润色并优化以下文本的表达，保持原意与语种不变，直接输出修改后的正文：\n\n{{input}}"
        own.promptTemplate = "这是什么？"
        settings.promptActions = [old, own]
        settings.saveImmediately()
        XCTAssertEqual(AppSettings(customDirectory: dir).promptActions.map(\.promptTemplate), [CustomPromptAction.polish.promptTemplate, "这是什么？"])
        let saved = PopLocalization.withLanguage(.english) { CustomPromptAction.polish }
        PopLocalization.withLanguage(.simplifiedChinese) {
            XCTAssertTrue(AIOperationMenu.prompt(id: saved.id, userPrompts: [saved])?.promptTemplate.hasPrefix("润色") == true, "an untouched default follows the language of the app")
        }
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
