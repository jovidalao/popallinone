import AppKit
import PopAllInOneVisionWire
import XCTest
@testable import PopAllInOneCore

@MainActor
final class TranslationFlowTests: XCTestCase {

    // MARK: - Direction

    private func target(_ text: String, _ pair: TranslationPair, source: TranslationLanguage = .auto) -> TranslationLanguage {
        TranslationServiceRouter.resolveEffectiveTarget(for: text, requestedTarget: .auto, pair: pair, source: source).target
    }

    func testForeignTextGoesIntoTheFirstLanguageAndTheFirstIntoTheSecond() {
        let chinese = TranslationPair(first: .zhHans, second: .en)
        XCTAssertEqual(target("今天去公园看樱花，人很多。", chinese), .en)
        XCTAssertEqual(target("The meeting starts at three.", chinese), .zhHans)
        XCTAssertEqual(target("明日の会議は三時からです。", chinese), .zhHans)
        XCTAssertEqual(target("今天下午三點開會，請帶上報告。", chinese), .en, "Traditional text is readable already")

        let english = TranslationPair(first: .en, second: .ja)
        XCTAssertEqual(target("Der Zug fährt heute leider nicht pünktlich ab.", english), .en, "German used to become Chinese")
        XCTAssertEqual(target("Il treno oggi purtroppo non parte in orario.", english), .en, "A language we do not list is still foreign")
        XCTAssertEqual(target("The meeting starts at three.", english), .ja)
        XCTAssertEqual(target("hotel", english), .ja, "One word looks Indonesian; it must not be translated from English to English")

        XCTAssertEqual(target("今天下午三點開會，請帶上報告。", TranslationPair(first: .zhHans, second: .zhHant)), .zhHans)
        XCTAssertEqual(target("今天下午三点开会，请带上报告。", TranslationPair(first: .zhHans, second: .zhHant)), .zhHant)
    }

    func testCorrectedSourceLanguageDecidesTheDirection() {
        let pair = TranslationPair(first: .en, second: .de)
        XCTAssertEqual(target("Gift", pair), .de)
        XCTAssertEqual(target("Gift", pair, source: .de), .en)
        XCTAssertEqual(TranslationServiceRouter.resolveEffectiveTarget(for: "Gift", requestedTarget: .fr, pair: pair, source: .de).target, .fr)
    }

    func testAutomaticPairFollowsTheMac() {
        func pair(_ languages: String..., first: TranslationLanguage = .auto, second: TranslationLanguage = .auto) -> [TranslationLanguage] {
            let p = TranslationPair(first: first, second: second, preferredLanguages: languages)
            return [p.first, p.second]
        }
        XCTAssertEqual(pair("zh-Hans-CN", "en-US"), [.zhHans, .en], "Unchanged for Chinese users")
        XCTAssertEqual(pair("zh-HK"), [.zhHant, .en])
        XCTAssertEqual(pair("de-DE", "en-DE"), [.de, .en])
        XCTAssertEqual(pair("en-US", "ja-JP"), [.en, .ja])
        XCTAssertEqual(pair("en-US"), [.en, .zhHans])
        XCTAssertEqual(pair("it-IT", "fr-FR"), [.fr, .en])
        XCTAssertEqual(pair("zh-Hans-CN", first: .en), [.en, .zhHans], "A fixed target chosen before the pair existed")
        XCTAssertEqual(pair("zh-Hans-CN", first: .en, second: .en), [.en, .zhHans], "Never the same language twice")
    }

    func testSecondLanguageSurvivesSaveBackupAndSync() throws {
        var data = AppSettings.PersistedData()
        let old = try JSONEncoder().encode(SyncedServiceProvidersConfig(from: data))
        XCTAssertFalse(String(decoding: old, as: UTF8.self).contains("secondTranslationLanguage"), "Older records keep their hash")

        data.secondTranslationLanguage = .ja
        let saved = try JSONDecoder().decode(AppSettings.PersistedData.self, from: JSONEncoder().encode(data))
        XCTAssertEqual(saved.secondTranslationLanguage, .ja)
        let remote = SyncedServiceProvidersConfig(from: data)
        let base = SyncedServiceProvidersConfig(from: AppSettings.PersistedData())
        let merged = SyncedServiceProvidersConfig.mergeThreeWay(base: base, local: base, remote: remote, preferRemoteOnConflict: true)
        XCTAssertEqual(merged.secondTranslationLanguage, .ja)
    }

    // MARK: - Wrapped lines

    func testWrappedProseIsJoinedBeforeTranslation() {
        let clean = TextTransformations.cleanedForTranslation
        XCTAssertEqual(
            clean("The quick brown fox jumps over the lazy\ndog while everyone watches an old film\nabout the history of the printing press.\nIt ends well.\nA new paragraph starts here."),
            "The quick brown fox jumps over the lazy dog while everyone watches an old film about the history of the printing press. It ends well.\nA new paragraph starts here."
        )
        XCTAssertEqual(
            clean("该研究提出了一种新的方法来处理大规模数据，并\n在三个公开数据集上验证了它的效果，结果表明新\n方法更快。"),
            "该研究提出了一种新的方法来处理大规模数据，并在三个公开数据集上验证了它的效果，结果表明新方法更快。"
        )
    }

    func testHyphenatedWordsAreRejoined() {
        XCTAssertEqual(
            TextTransformations.cleanedForTranslation("The results were presented to the exam-\nination committee, whose most well-\nknown member asked for another review."),
            "The results were presented to the examination committee, whose most well-known member asked for another review."
        )
    }

    func testMeantLineBreaksStay() {
        for text in [
            "Hi team\nI'll be late\nSee you at ten",
            "New File\nOpen Recent Documents…\nClose Window\nQuit",
            "1. Install the package from the site and\n2. Restart your computer to finish the setup",
            "Roses are red,\nViolets are blue,\nSugar is sweet,\nAnd so are you."
        ] {
            XCTAssertEqual(TextTransformations.cleanedForTranslation(text), text)
        }
    }

    func testCommentMarksAreRemoved() {
        let clean = TextTransformations.cleanedForTranslation
        XCTAssertEqual(clean("    /// Returns the cached value when it is fresh, and\n    /// asks the server for a new one otherwise."),
                       "Returns the cached value when it is fresh, and asks the server for a new one otherwise.")
        XCTAssertEqual(clean("/**\n * Parses the header.\n * @return the size\n */"), "Parses the header.\n@return the size")
        XCTAssertEqual(clean("# Retry twice\n# then give up"), "Retry twice\nthen give up")
        XCTAssertEqual(clean("# Introduction"), "# Introduction")
        XCTAssertEqual(clean("* Milk\n* Eggs"), "* Milk\n* Eggs")
        XCTAssertEqual(clean("see https://a.b/c // later"), "see https://a.b/c // later")
    }

    // MARK: - The window

    /// Three AI engines on made-up hosts; the answer names the engine that gave it.
    private func threeEngines() -> AppSettings {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PopFlow_\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let settings = AppSettings(customDirectory: dir)
        settings.defaultTranslationTarget = .zhHans
        settings.secondTranslationLanguage = .en
        settings.preferredAIRoute = .directAPI
        settings.apiProviders = ["a", "b", "c"].map {
            APIProviderConfig(id: "api.\($0)", name: $0, protocolKind: .openAICompatible, baseURL: "https://\($0).invalid/v1", model: "m", requiresAPIKey: false)
        }
        settings.translationProviders = ["a", "b", "c"].map {
            var engine = TranslationProviderConfig(id: $0, name: $0.uppercased(), kind: .aiChannel)
            engine.linkedAPIProviderID = "api.\($0)"
            return engine
        }
        settings.activeTranslationProviderID = "a"
        return settings
    }

    private func payload(_ text: String, original: String? = nil) -> CapturePayload {
        let token = original.map { SelectionOriginToken(pid: 0, bundleIdentifier: nil, appName: nil, axElement: nil, selectedRange: nil, originalText: $0) }
        return CapturePayload(source: .keyboardSelection, text: text, isEditable: original != nil, originToken: token, anchorRectOnScreen: .zero, screenFrame: .zero)
    }

    private func wait(_ what: String, seconds: Double = 5, until done: () -> Bool) async throws {
        let end = Date().addingTimeInterval(seconds)
        while !done() {
            guard Date() < end else { return XCTFail("Timed out: \(what)") }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    func testOtherEnginesOnlyCostARequestWhenAskedFor() async throws {
        let settings = threeEngines()
        settings.translationProviders[1].staysOpen = true
        let asked = ["a", "b", "c"].reduce(into: [String: Counter]()) { $0[$1] = Counter() }
        StubProtocol.install { url in
            let host = String(url.host!.prefix(1))
            _ = asked[host]!.next()
            return ["data: {\"choices\":[{\"delta\":{\"content\":\"来自 \(host)\"}}]}\n\n"]
        }
        defer { StubProtocol.remove() }
        func counts() -> [Int] { ["a", "b", "c"].map { asked[$0]!.value } }

        let vm = TranslationSessionViewModel(payload: payload("Good morning, everyone."), settings: settings)
        vm.runTranslation(settings: settings)
        try await wait("first answers") { !vm.isTranslating && vm.comparisons["b"]?.text != nil }
        XCTAssertEqual(vm.translatedText, "来自 a")
        XCTAssertEqual(vm.comparisons["b"]?.text, "来自 b")
        XCTAssertEqual(vm.comparisonEngines(settings: settings).map(\.id), ["b", "c"])
        XCTAssertEqual(counts(), [1, 1, 0], "A closed row must not use up quota")

        vm.toggleComparison(providerID: "c", settings: settings)
        try await wait("opened row") { vm.comparisons["c"]?.text != nil }
        vm.toggleComparison(providerID: "c", settings: settings)
        vm.toggleComparison(providerID: "c", settings: settings)
        XCTAssertEqual(counts(), [1, 1, 1], "Closing and opening again shows the answer we have")

        vm.selectedProviderID = "b"
        vm.runTranslation(settings: settings)
        try await wait("other main engine") { !vm.isTranslating }
        XCTAssertEqual(vm.translatedText, "来自 b")
        XCTAssertEqual(vm.comparisons["c"]?.text, "来自 c")
        XCTAssertEqual(counts(), [1, 2, 1], "Only the main engine changed")

        vm.sourceText = "Good night."
        vm.runTranslation(settings: settings)
        XCTAssertNil(vm.comparisons["c"]?.text, "An answer for the old text must not stay under the new one")
        try await wait("new text") { !vm.isTranslating && vm.comparisons["c"]?.text != nil }
        XCTAssertEqual(counts(), [1, 3, 2])

        XCTAssertEqual(settings.translationProviders[2].staysOpen, true, "The next window opens the way this one was left")
        settings.translationProviders[2].isEnabled = false
        XCTAssertEqual(vm.comparisonEngines(settings: settings).map(\.id), ["a"], "Only ticked engines are shown")
    }

    func testAnEditedOriginalCannotUseTheOldTranslation() async throws {
        let settings = threeEngines()
        StubProtocol.install { _ in ["data: {\"choices\":[{\"delta\":{\"content\":\"译文\"}}]}\n\n"] }
        defer { StubProtocol.remove() }
        let vm = TranslationSessionViewModel(payload: payload(""), settings: settings)
        XCTAssertTrue(vm.isInput && vm.showSourceExpanded)
        vm.runTranslation(settings: settings)
        XCTAssertFalse(vm.isTranslating, "Nothing typed, nothing sent")

        vm.sourceText = "Hello there"
        vm.runTranslation(settings: settings)
        try await wait("typed text") { !vm.isTranslating }
        XCTAssertTrue(vm.canActOnTranslation)
        XCTAssertEqual(vm.effectiveTargetLanguage, .zhHans)
        vm.sourceText += "!"
        XCTAssertFalse(vm.canActOnTranslation)
        vm.sourceText = "你好"
        vm.runTranslation(settings: settings)
        try await wait("other direction") { !vm.isTranslating }
        XCTAssertTrue(vm.canActOnTranslation)
        XCTAssertEqual(vm.effectiveTargetLanguage, .en)
        vm.sourceText = "  "
        vm.runTranslation(settings: settings)
        XCTAssertEqual(vm.translatedText, "", "An emptied field goes back to the empty window")
    }

    func testReplacementKeepsTheSpaceAroundTheSelection() {
        let settings = threeEngines()
        let vm = TranslationSessionViewModel(payload: payload("你好", original: "  你好\n\n"), settings: settings)
        vm.setPreviewResult(translated: "Hello\n", detectedCode: "zh-Hans")
        XCTAssertEqual(vm.replacementText, "  Hello\n\n")
        let wrapped = "This sentence was copied out of a PDF, so it\ncontinues on the next line of the page here."
        XCTAssertFalse(TranslationSessionViewModel(payload: payload(wrapped), settings: settings).sourceText.contains("\n"))
        XCTAssertTrue(TranslationSessionViewModel(payload: payload(wrapped, original: wrapped), settings: settings).sourceText.contains("\n"), "The breaks in your own draft are yours")
    }

    // MARK: - Screenshots

    func testTranslateImageDoesNotPushAButtonOffTheCard() {
        let card = CapturePayload(source: .brushLasso, imageURL: URL(fileURLWithPath: "/tmp/x.png"), anchorRectOnScreen: .zero, screenFrame: .zero)
        let shown = ActionDescriptor.primarySplit(AppCoordinator.shared.buildOrderedActions(for: card, using: threeEngines()), maxPrimaryCount: 6)
        XCTAssertEqual(shown.primary.map(\.id), ["builtin.save_to_note", "builtin.copy_image", "builtin.extract_ocr", "builtin.translate_image", "builtin.ask_ai"])
        XCTAssertEqual(shown.overflow.first?.id, "builtin.pin_image")
    }

    /// Lines as recognition gives them: `x`, `y` (from the top), width and height in a picture of 1000 × 1000.
    private func lines(_ all: [(String, Double, Double, Double, Double)]) -> [VisionHelperReply.Line] {
        all.map { .init(text: $0.0, box: CGRect(x: $0.1 / 1000, y: 1 - ($0.2 + $0.4) / 1000, width: $0.3 / 1000, height: $0.4 / 1000), characterBoxes: []) }
    }

    func testLinesOfAScreenshotBecomeParagraphs() {
        let found = ImageTranslation.blocks(from: lines([
            ("Sleeper trains were written off as slow. A new genera-", 50, 100, 400, 20),
            ("Tickets open six months ahead, and the cheapest", 550, 102, 400, 20),
            ("tion is choosing them again.", 50, 128, 210, 20),
            ("beds are gone within days.", 550, 130, 220, 20),
            ("Settings", 50, 300, 80, 20),
            ("Privacy", 50, 326, 70, 20),
            ("• Earplugs and a mask", 50, 400, 200, 20),
            ("• A water bottle", 50, 426, 160, 20),
            ("12:45", 50, 500, 60, 20)
        ]), width: 1000, height: 1000).map(\.text)
        XCTAssertEqual(found, [
            "Sleeper trains were written off as slow. A new generation is choosing them again.",
            "Tickets open six months ahead, and the cheapest beds are gone within days.",
            "Settings", "Privacy", "• Earplugs and a mask", "• A water bottle"
        ])
    }

    func testParagraphsStayInPlaceWhenTheEngineLosesALine() async throws {
        var requests: [String] = []
        let result = try await ImageTranslation.translate(["a", "b", "c", "d"]) { text in
            requests.append(text)
            return text == "a\nb\nc\nd" ? "A B\nC\nD" : text.uppercased()
        }
        XCTAssertEqual(result, ["A", "B", "C", "D"])
        XCTAssertEqual(requests, ["a\nb\nc\nd", "a\nb", "c\nd"])
    }

    /// Read back by the text recognition: the old words are gone, the new ones are there, the rest is untouched.
    func testTranslationIsDrawnOverTheOriginal() throws {
        func picture(_ draw: () -> Void) throws -> CGImage {
            let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 900, pixelsHigh: 400, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            draw()
            NSGraphicsContext.restoreGraphicsState()
            return try XCTUnwrap(rep.cgImage)
        }
        func write(_ text: String, _ x: Double, _ y: Double, _ color: NSColor) {
            NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 32), .foregroundColor: color]).draw(at: CGPoint(x: x, y: y))
        }
        let image = try picture {
            NSColor.white.setFill()
            CGRect(x: 0, y: 0, width: 900, height: 400).fill()
            NSColor.systemBlue.setFill()
            CGRect(x: 40, y: 40, width: 260, height: 70).fill()
            write("Die Sitzung beginnt um drei Uhr", 40, 300, .black)
            write("Weiter", 122, 55, .white)
            write("Invoice 2041", 600, 55, .black)
        }
        func read(_ image: CGImage) throws -> [VisionHelperReply.Line] {
            try VisionHelperClient.perform(text: VisionOCRService.fullImageOptions(languages: ["en-US"], accurate: true, tables: false), on: image).lines
        }
        let blocks = ImageTranslation.blocks(from: try read(image), width: 900, height: 400)
        XCTAssertEqual(blocks.count, 3)
        let result = try ImageTranslation.render(image, blocks: blocks, translations: blocks.map {
            $0.text.hasPrefix("Die") ? "The meeting begins at three" : $0.text.hasPrefix("Weiter") ? "Continue" : $0.text
        })
        let after = try read(result)
        XCTAssertEqual(Set(after.map(\.text)), ["The meeting begins at three", "Continue", "Invoice 2041"])
        let button = try XCTUnwrap(after.first { $0.text == "Continue" })
        XCTAssertEqual(button.box.midX, 170.0 / 900, accuracy: 0.02, "Centered in its button")
        func pixel(_ image: CGImage, _ x: Int, _ y: Int) -> NSColor? { NSBitmapImageRep(cgImage: image).colorAt(x: x, y: y) }
        XCTAssertEqual(pixel(result, 60, 300), pixel(image, 60, 300), "The button keeps its color")
        XCTAssertEqual(pixel(result, 120, 325)?.blueComponent ?? 0, pixel(image, 60, 325)?.blueComponent ?? 1, accuracy: 0.02, "Nothing of the old word is left")
    }
}
