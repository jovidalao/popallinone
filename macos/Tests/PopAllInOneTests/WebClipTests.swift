import PopAllInOneAgentWire
import WebKit
import XCTest
@testable import PopAllInOneCore

final class WebClipTests: XCTestCase {
    private func article(title: String = "How we built: Intelligent UI?") -> WebClipArticle {
        WebClipArticle(
            title: title, byline: "Andrew \"AC\" Chen", published: "2026-12-18", siteName: "OpenAI",
            excerpt: "Richer formats", leadImage: "https://x.test/cover.png", url: "https://openai.com/index/x/",
            markdown: "## Intro\n\nBody text.", contentHTML: "<p>Body text.</p>", images: [], textLength: 10
        )
    }

    func testOnlyABareHTTPLinkCountsAsTheClipURL() {
        XCTAssertEqual(WebClipService.clipURL(fromSelection: "  https://openai.com/index/x/ \n")?.host, "openai.com")
        XCTAssertNil(WebClipService.clipURL(fromSelection: "see https://openai.com"))
        XCTAssertNil(WebClipService.clipURL(fromSelection: "file:///etc/passwd"))
        XCTAssertNil(WebClipService.clipURL(fromSelection: "openai.com"))
    }

    func testFileNameDropsPathAndLinkSyntax() {
        let date = Date(timeIntervalSince1970: 0)
        XCTAssertEqual(NoteIntegrationService.webClipFileName("How we built: Intelligent UI?", date: date), "How we built Intelligent UI")
        XCTAssertEqual(NoteIntegrationService.webClipFileName("../[[evil]]/x", date: date), "evil x")
        PopLocalization.withLanguage(.english) {
            XCTAssertTrue(NoteIntegrationService.webClipFileName("  ", date: date).hasPrefix("Web Clip "))
        }
        PopLocalization.withLanguage(.simplifiedChinese) {
            XCTAssertTrue(NoteIntegrationService.webClipFileName("  ", date: date).hasPrefix("网页收藏 "))
        }
    }

    func testMarkdownHasEscapedFrontmatterAndCover() {
        let doc = NoteIntegrationService.webClipMarkdownDocument(article(), tag: "#clip", date: Date())
        XCTAssertTrue(doc.hasPrefix("---\ntitle: \"How we built: Intelligent UI?\"\nsource: \"https://openai.com/index/x/\""))
        XCTAssertTrue(doc.contains("author: \"Andrew \\\"AC\\\" Chen\""))
        XCTAssertTrue(doc.contains("tags:\n  - \"clip\"\n---\n\n![](https://x.test/cover.png)\n\n## Intro"))
    }

    func testLocalMarkdownClipWritesOwnFileAndLinksItFromTheDailyNote() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PopClip_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        var target = NoteTargetConfig.defaultTargets.first { $0.kind == .localMarkdown }!
        target.localDirectoryPath = dir.path
        target.relativeNotePathTemplate = "Daily/{{date}}.md"
        let date = Date()

        _ = try await NoteIntegrationService.saveWebClip(article(), to: target, date: date)
        _ = try await NoteIntegrationService.saveWebClip(article(), to: target, date: date)

        let clips = dir.appendingPathComponent("Daily/Clippings")
        XCTAssertTrue(FileManager.default.fileExists(atPath: clips.appendingPathComponent("How we built Intelligent UI.md").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: clips.appendingPathComponent("How we built Intelligent UI 2.md").path), "a second clip must not overwrite the first")
        let dailyURL = try FileManager.default.contentsOfDirectory(at: dir.appendingPathComponent("Daily"), includingPropertiesForKeys: nil)
            .first { $0.pathExtension == "md" }!
        let daily = try String(contentsOf: dailyURL, encoding: .utf8)
        XCTAssertTrue(daily.contains(L("- Saved [How we built Intelligent UI](Clippings/How%20we%20built%20Intelligent%20UI.md)", "- 收藏 [How we built Intelligent UI](Clippings/How%20we%20built%20Intelligent%20UI.md)")))
    }

    func testExcerptCarriesThePageTitleAndLink() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PopExcerpt_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        var target = NoteTargetConfig.defaultTargets.first { $0.kind == .obsidian }!
        target.localDirectoryPath = dir.path
        target.obsidianWriteMode = .localVaultFile
        let source = SelectionSourceReference(title: "How [we] built", url: URL(string: "https://openai.com/index/x/?token=secret"))
        let payload = CapturePayload(source: .mouseSelection, text: "Answers can be useful while incomplete.", sourceAppName: "Safari", anchorRectOnScreen: .zero, screenFrame: .zero)

        _ = try await NoteIntegrationService.save(payload: payload, to: target, includeSourceMetadata: true, source: source)

        let daily = try FileManager.default.contentsOfDirectory(at: dir.appendingPathComponent("Daily"), includingPropertiesForKeys: nil)
            .first { $0.pathExtension == "md" }!
        let text = try String(contentsOf: daily, encoding: .utf8)
        XCTAssertTrue(text.contains("> Answers can be useful while incomplete."))
        XCTAssertTrue(text.contains("> — *[How (we) built](https://openai.com/index/x/) · \(L("From Safari", "来自 Safari")) · "), text)
        XCTAssertFalse(text.contains("secret"), "credential-looking query params never reach the note")
    }

    func testAppleNotesSourceLineLinksThePage() {
        let html = NoteIntegrationService.buildAppleNotesHTMLFragment(
            text: "quote", imageURL: nil, metaLine: "来自 Safari · 2026-12-21 21:00", includeHeading: nil,
            source: SelectionSourceReference(title: "A <b>", url: URL(string: "https://example.com/a"))
        )
        XCTAssertTrue(html.contains("<a href=\"https://example.com/a\">A &lt;b&gt;</a> · 来自 Safari"))
    }

    @MainActor
    func testSavedOrderWithTheOldSeparateClipButtonKeepsOneClipButton() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PopClipMerge_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let first = AppSettings(customDirectory: dir)
        first.actionOrder = ["builtin.copy", "builtin.translate", "builtin.ask_ai", "builtin.web_clip", "builtin.search", "builtin.save_to_note"]
        first.saveImmediately()
        let reloaded = AppSettings(customDirectory: dir)
        XCTAssertEqual(reloaded.actionOrder, ["builtin.copy", "builtin.translate", "builtin.ask_ai", "builtin.save_to_note", "builtin.search"])
        PopLocalization.withLanguage(.english) {
            XCTAssertEqual(ActionDescriptor.standardBuiltinActions.first { $0.id == "builtin.save_to_note" }?.title, "Save")
        }
        PopLocalization.withLanguage(.simplifiedChinese) {
            XCTAssertEqual(ActionDescriptor.standardBuiltinActions.first { $0.id == "builtin.save_to_note" }?.title, "收藏")
        }
        XCTAssertFalse(ActionDescriptor.standardBuiltinActions.contains { $0.id == "builtin.web_clip" })
    }

    @MainActor
    func testExtractorKeepsTheArticleWithItsFormulaAndDropsTheRest() async throws {
        let config = WKWebViewConfiguration()
        config.userContentController.addUserScript(WKUserScript(
            source: WebClipService.defuddle, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient
        ))
        let view = WKWebView(frame: NSRect(x: 0, y: 0, width: 1000, height: 1000), configuration: config)
        let text = String(repeating: "The roots of the equation follow from completing the square. ", count: 12)
        view.loadHTMLString("""
            <html><head><title>Roots</title></head><body><nav><a href="/a">Home</a> <a href="/b">Pricing</a></nav>
            <article><h1>Roots</h1><p>\(text)</p>
            <p><math xmlns="http://www.w3.org/1998/Math/MathML"><semantics><mrow><mi>x</mi></mrow><annotation encoding="application/x-tex">x=\\frac{-b}{2a}</annotation></semantics></math></p>
            <pre><code class="language-swift">let a = 1</code></pre><p><img src="/p.png" width="600" height="400"> <a href="javascript:alert(1)">run</a></p></article>
            <footer>Cookie settings</footer></body></html>
            """, baseURL: URL(string: "https://example.com/post"))
        var article: WebClipArticle?
        for _ in 0..<100 where article == nil {
            try await Task.sleep(for: .milliseconds(50))
            let json = try? await view.evaluateJavaScript(WebClipService.extractorScript, contentWorld: .defaultClient) as? String
            article = json.flatMap { try? JSONDecoder().decode(WebClipArticle.self, from: Data($0.utf8)) }.flatMap { $0.textLength > 0 ? $0 : nil }
        }
        let clip = try XCTUnwrap(article)
        XCTAssertTrue(clip.markdown.contains(#"\frac{-b}{2a}"#), clip.markdown)
        XCTAssertTrue(clip.contentHTML.contains(#"<tt>x=\frac{-b}{2a}</tt>"#), clip.contentHTML)
        XCTAssertTrue(clip.markdown.contains("```swift\nlet a = 1\n```"), clip.markdown)
        XCTAssertEqual(clip.images, ["https://example.com/p.png"])
        XCTAssertFalse((clip.markdown + clip.contentHTML).contains("Pricing"))
        XCTAssertFalse((clip.markdown + clip.contentHTML).contains("Cookie settings"))
        XCTAssertFalse(clip.contentHTML.contains("javascript:"))
    }
}
