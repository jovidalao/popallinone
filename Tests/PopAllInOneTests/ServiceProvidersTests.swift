import PopAllInOneAgentWire
import XCTest
@testable import PopAllInOneCore

final class ServiceProvidersTests: XCTestCase {

    // MARK: - 1. OCR Providers & Self-Test Image

    @MainActor
    func testOCRSelfTestImageAndCLIExecutableParsing() throws {
        let img = try XCTUnwrap(OCRServiceRouter.makeSelfTestImage(sampleText: "PopAllInOne OCR 2026"))
        XCTAssertGreaterThan(img.width, 100)
        XCTAssertGreaterThan(img.height, 40)

        let recognized = try VisionOCRService.recognizeAllText(in: img, languages: ["en-US", "zh-Hans"], accurate: true)
        XCTAssertTrue(recognized.localizedCaseInsensitiveContains("PopAllInOne") || recognized.contains("2026"),
                      "Self-test OCR image should be readable by Apple Vision, got: \(recognized)")

        let cliEnv = OCRProviderConfig(name: "EnvCLI", kind: .customCLI, cliCommandTemplate: "LC_ALL=C tesseract {{image_path}} stdout")
        XCTAssertEqual(cliEnv.cliExecutableToken, "tesseract")

        let cliQuoted = OCRProviderConfig(name: "Quoted", kind: .customCLI, cliCommandTemplate: "\"/usr/local/bin/ocr\" {{image_path}}")
        XCTAssertEqual(cliQuoted.cliExecutableToken, "/usr/local/bin/ocr")
        XCTAssertFalse(cliQuoted.isConfigured(apiProviders: [], activeAPIProviderID: ""), "CLI OCR with missing binary must not report configured")
        let cliEcho = OCRProviderConfig(name: "Echo", kind: .customCLI, cliCommandTemplate: "/bin/echo {{image_path}}")
        XCTAssertTrue(cliEcho.isConfigured(apiProviders: [], activeAPIProviderID: ""))

        let badBaidu = OCRProviderConfig(id: "ocr.bad_baidu", name: "Bad", kind: .baiduOCR, endpointURL: "not-a-url")
        XCTAssertFalse(badBaidu.isConfigured(apiProviders: [], activeAPIProviderID: ""))

        let noModelAPI = APIProviderConfig(id: "api.nomodel", name: "NoModel", protocolKind: .openAICompatible, baseURL: "http://127.0.0.1:11434/v1", model: "", supportsVision: true, requiresAPIKey: false)
        let visionOCR = OCRProviderConfig(name: "Vision", kind: .visionAI, linkedAPIProviderID: noModelAPI.id)
        XCTAssertFalse(visionOCR.isConfigured(apiProviders: [noModelAPI], activeAPIProviderID: noModelAPI.id))
    }

    func testCustomHTTPOCRRejectsInvalidHeadersJSON() async throws {
        let rawImg = await MainActor.run { OCRServiceRouter.makeSelfTestImage() }
        let img = try XCTUnwrap(rawImg)
        let provider = OCRProviderConfig(
            id: "ocr.bad_headers",
            name: "BadHeaders",
            kind: .customHTTP,
            isEnabled: true,
            endpointURL: "http://127.0.0.1:9/ocr",
            headersJSON: "{not valid json",
            bodyTemplate: "{\"image\":\"{{image_base64}}\"}"
        )
        do {
            _ = try await OCRServiceRouter.recognizeFullImage(cgImage: img, provider: provider, apiProviders: [], activeAPIProviderID: "")
            XCTFail("Invalid headers JSON must fail before making HTTP request")
        } catch {
            XCTAssertEqual((error as NSError).code, 400)
        }
    }

    // MARK: - 2. Translation Providers & Legacy Google URL Migration

    @MainActor
    func testLegacyGoogleEndpointMigratesAndAITranslationValidation() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PopTransMigrate_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        var persisted = AppSettings.PersistedData()
        persisted.translationProviders = [
            TranslationProviderConfig(id: "trans.google", name: "Google 翻译", kind: .googleWeb, isEnabled: true, endpointURL: TranslationServiceRouter.legacyGoogleEndpoint)
        ]
        try JSONEncoder().encode(persisted).write(to: dir.appendingPathComponent("settings.json"))

        let loaded = AppSettings(customDirectory: dir)
        XCTAssertEqual(loaded.translationProviders.first?.endpointURL, TranslationServiceRouter.googleEndpoint)

        // AI translation under .autoCLI requires an enabled CLI that actually resolves on disk
        let aiTrans = TranslationProviderConfig(id: "trans.ai", name: "AI 翻译", kind: .aiChannel, isEnabled: true)
        let missingCLI = CLIToolConfig(id: "cli.missing", name: "Missing", kind: .custom, executableNameOrPath: "/nonexistent/binary/xyz", isEnabled: true)
        XCTAssertFalse(aiTrans.isConfigured(preferredAIRoute: .autoCLI, cliConfigs: [missingCLI], apiProviders: [], activeAPIProviderID: ""))
        XCTAssertNotNil(aiTrans.unconfiguredReason(preferredAIRoute: .autoCLI, cliConfigs: [missingCLI], apiProviders: [], activeAPIProviderID: ""))

        let existingCLI = CLIToolConfig(id: "cli.echo", name: "Echo", kind: .custom, executableNameOrPath: "/bin/echo", isEnabled: true)
        XCTAssertTrue(aiTrans.isConfigured(preferredAIRoute: .autoCLI, cliConfigs: [existingCLI], apiProviders: [], activeAPIProviderID: ""))

        let localAPI = APIProviderConfig(id: "api.local_ok", name: "Local", protocolKind: .openAICompatible, baseURL: "http://127.0.0.1:11434/v1", model: "qwen", supportsVision: false, requiresAPIKey: false)
        XCTAssertTrue(aiTrans.isConfigured(preferredAIRoute: .directAPI, cliConfigs: [], apiProviders: [localAPI], activeAPIProviderID: localAPI.id))
        XCTAssertFalse(aiTrans.isConfigured(preferredAIRoute: .desktopApp, cliConfigs: [existingCLI], apiProviders: [localAPI], activeAPIProviderID: localAPI.id))
    }

    func testCustomHTTPTranslationRejectsInvalidHeadersJSON() async {
        let bad = TranslationProviderConfig(
            id: "trans.bad_headers",
            name: "BadHeaders",
            kind: .customHTTP,
            isEnabled: true,
            endpointURL: "http://127.0.0.1:9/translate",
            headersJSON: "not-json",
            bodyTemplate: "{\"text\":\"{{text}}\"}"
        )
        do {
            _ = try await TranslationServiceRouter.translate(text: "Hello", targetLanguage: .zhHans, provider: bad, cliConfigs: [], apiProviders: [], activeAPIProviderID: "")
            XCTFail("Invalid headers JSON must fail with 400")
        } catch {
            XCTAssertEqual((error as NSError).code, 400)
        }
    }

    // MARK: - 3. AI Connections (API / CLI Test / Custom Web URL / PATH Revision)

    func testAPIProviderValidationAndListModelsPrechecks() async {
        let keylessLocal = APIProviderConfig(id: "api.test_local", name: "Ollama", protocolKind: .openAICompatible, baseURL: "http://127.0.0.1:11434/v1", model: "qwen2.5", supportsVision: true, requiresAPIKey: false)
        XCTAssertTrue(keylessLocal.isConfigured)

        let emptyModel = APIProviderConfig(id: "api.test_empty_model", name: "Empty", protocolKind: .openAICompatible, baseURL: "http://127.0.0.1:11434/v1", model: "   ", supportsVision: false, requiresAPIKey: false)
        XCTAssertFalse(emptyModel.isConfigured)

        let badURL = APIProviderConfig(id: "api.test_bad_url", name: "BadURL", protocolKind: .openAICompatible, baseURL: "ftp://example.com", model: "m", supportsVision: false, requiresAPIKey: false)
        XCTAssertFalse(badURL.isConfigured)
        do {
            _ = try await DirectAPIAIRunner.listModels(provider: badURL)
            XCTFail("Invalid URL must fail before network call")
        } catch {
            XCTAssertEqual((error as NSError).code, 400)
        }

        let missingKey = APIProviderConfig(id: "api.nonexistent_key_slot_\(UUID().uuidString)", name: "NoKey", protocolKind: .openAICompatible, baseURL: "https://api.openai.com/v1", model: "gpt-4.1-mini", supportsVision: true, requiresAPIKey: true)
        XCTAssertFalse(missingKey.isConfigured)
        do {
            _ = try await DirectAPIAIRunner.listModels(provider: missingKey)
            XCTFail("Missing API key must fail before network call")
        } catch {
            XCTAssertEqual((error as NSError).code, 401)
        }
    }

    func testCLITestConnectionAndPathRevision() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("FakeCLITest_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let okScript = dir.appendingPathComponent("ok_cli")
        try "#!/bin/sh\necho OK\n".write(to: okScript, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: okScript.path)

        let okCLI = CLIToolConfig(id: "cli.fake_ok", name: "FakeOK", kind: .custom, executableNameOrPath: okScript.path, isEnabled: true)
        let okRes = await CLIAIRunner.testConnection(cli: okCLI, timeoutSeconds: 5)
        switch okRes {
        case .success(let msg):
            XCTAssertTrue((msg.contains("Connected") || msg.contains("连接成功")) && msg.contains("OK"), "Unexpected success message: \(msg)")
        case .failure(let err):
            XCTFail("Expected CLI testConnection to succeed, got: \(err)")
        }

        let disabledCLI = CLIToolConfig(id: "cli.fake_off", name: "FakeOff", kind: .custom, executableNameOrPath: okScript.path, isEnabled: false)
        let offRes = await CLIAIRunner.testConnection(cli: disabledCLI, timeoutSeconds: 5)
        if case .success = offRes {
            XCTFail("Disabled CLI must fail testConnection")
        }

        // Custom web target with invalid URL is ignored by discoverTargets
        let invalidWeb = CustomDesktopAITargetConfig(id: "custom.badweb", name: "BadWeb", webURL: "javascript:alert(1)")
        let validWeb = CustomDesktopAITargetConfig(id: "custom.goodweb", name: "Kimi", webURL: "https://kimi.moonshot.cn/")
        let discovered = DesktopAIAppTarget.discoverTargets(customTargets: [invalidWeb, validWeb])
        XCTAssertFalse(discovered.contains { $0.id == invalidWeb.id })
        XCTAssertTrue(discovered.contains { $0.id == validWeb.id })

        let resolver = LoginShellPathResolver()
        let beforeRev = resolver.revision
        _ = await resolver.refreshAsync()
        XCTAssertGreaterThan(resolver.revision, beforeRev)
    }

    // MARK: - 4. TTS Providers & Backward-Compatible Decoding

    func testTTSProviderConfigurationAndLegacyDecoding() throws {
        XCTAssertTrue(TTSProviderConfig.defaultProviders[0].isConfigured) // system voice

        let unkeyedOpenAI = TTSProviderConfig(
            id: "tts.no_key_\(UUID().uuidString)",
            name: "OpenAI",
            kind: .openAICompatible,
            endpointURL: "https://api.openai.com/v1/audio/speech",
            model: "gpt-4o-mini-tts",
            voiceName: "alloy",
            requiresAPIKey: true
        )
        XCTAssertFalse(unkeyedOpenAI.isConfigured)
        XCTAssertNotNil(unkeyedOpenAI.unconfiguredReason)

        let localTTS = TTSProviderConfig(
            id: "tts.local_kokoro",
            name: "Kokoro",
            kind: .openAICompatible,
            endpointURL: "http://127.0.0.1:8880/v1/audio/speech",
            model: "kokoro",
            voiceName: "af_heart",
            requiresAPIKey: false
        )
        XCTAssertTrue(localTTS.isConfigured)

        // Legacy settings JSON without `requiresAPIKey` decodes cleanly with sensible defaults
        let legacyJSON = """
        {"id":"tts.openai","name":"OpenAI TTS","kind":"openai_compatible","voiceIdentifier":"","speechRate":0.5,"endpointURL":"https://api.openai.com/v1/audio/speech","model":"gpt-4o-mini-tts","voiceName":"alloy"}
        """
        let decoded = try JSONDecoder().decode(TTSProviderConfig.self, from: Data(legacyJSON.utf8))
        XCTAssertTrue(decoded.requiresAPIKey)
    }

    // MARK: - 5. Note Target Readiness & Path Preview

    func testNoteTargetReadinessAndPathTemplatePreview() throws {
        let apple = NoteTargetConfig.defaultTargets[0]
        XCTAssertTrue(apple.isReadyToUse)
        XCTAssertEqual(apple.statusLabel, L("Ready", "原生免配"))

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("PopNoteDir_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        var md = NoteTargetConfig(id: "note.md", name: "Local", kind: .localMarkdown, localDirectoryPath: "")
        XCTAssertFalse(md.isReadyToUse)
        XCTAssertEqual(md.statusLabel, L("Choose Folder", "待选目录"))

        md.localDirectoryPath = tempDir.appendingPathComponent("missing_subdir").path
        XCTAssertFalse(md.isReadyToUse)
        XCTAssertEqual(md.statusLabel, L("Folder Missing", "目录不存在"))

        md.localDirectoryPath = tempDir.path
        XCTAssertTrue(md.isReadyToUse)
        XCTAssertEqual(md.statusLabel, L("Direct Write", "本地直写"))

        var notion = NoteTargetConfig(id: "note.notion_test_\(UUID().uuidString)", name: "Notion", kind: .notion, notionTargetIDOrURL: "")
        XCTAssertFalse(notion.isReadyToUse)
        XCTAssertEqual(notion.statusLabel, L("Token & Link Needed", "待填密钥与链接"))
        notion.notionTargetIDOrURL = "https://www.notion.so/My-Page-1234567890abcdef1234567890abcdef"
        XCTAssertFalse(notion.isReadyToUse)
        XCTAssertEqual(notion.statusLabel, L("Token Needed", "待保存密钥"))

        let fixedDate = Date(timeIntervalSince1970: 1_766_300_000) // UTC 2025-12-21
        if case .success(let rendered) = NoteIntegrationService.previewRelativePath(template: "Daily/{{year}}/{{date}}.md", date: fixedDate) {
            XCTAssertTrue(rendered.hasPrefix("Daily/"))
            XCTAssertTrue(rendered.hasSuffix(".md"))
            XCTAssertFalse(rendered.contains("{{"))
        } else {
            XCTFail("Valid template should preview cleanly")
        }

        if case .success = NoteIntegrationService.previewRelativePath(template: "../escape.md") {
            XCTFail("Path traversal must fail preview validation")
        }
        if case .success = NoteIntegrationService.previewRelativePath(template: "Daily/notes.pdf") {
            XCTFail("Non-markdown/txt extension must fail preview validation")
        }
    }

    // MARK: - 6. Search Engines (Web + Search APIs + Migration + Security)

    func testDefaultSearchEnginesCatalogAndLegacyDecoding() async throws {
        let allIDs = Set(SearchEngineConfig.defaultEngines.map(\.id))
        XCTAssertFalse(allIDs.contains("search.zhihu"), "Zhihu must be removed from built-in defaults")

        for webID in [
            "search.google", "search.perplexity", "search.github", "search.youtube",
            "search.x", "search.reddit", "search.xiaohongshu", "search.bilibili",
            "search.baidu", "search.bing", "search.duckduckgo", "search.wikipedia", "search.scholar"
        ] {
            XCTAssertTrue(allIDs.contains(webID), "Missing built-in web engine \(webID)")
        }

        for apiID in [
            "search.api.firecrawl", "search.api.tavily", "search.api.exa",
            "search.api.brave", "search.api.serper"
        ] {
            let engine = try XCTUnwrap(SearchEngineConfig.defaultEngines.first(where: { $0.id == apiID }))
            XCTAssertTrue(engine.isAPI)
            XCTAssertFalse(engine.isEnabled)
            XCTAssertTrue(engine.requiresAPIKey)
        }

        // Backward-compatible decoding of pre-v2 web search JSON (without kind/maxResults/requiresAPIKey)
        let legacyJSON = """
        {"id":"search.custom","name":"NPM","urlTemplate":"https://www.npmjs.com/search?q={{query}}","isEnabled":true}
        """
        let decoded = try JSONDecoder().decode(SearchEngineConfig.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decoded.kind, .webURL)
        XCTAssertEqual(decoded.maxResults, 5)
        XCTAssertFalse(decoded.requiresAPIKey)
        XCTAssertTrue(decoded.isConfigured)

        // Keyless self-hosted Search API vs keyed Search API without Keychain entry
        let localSearx = SearchEngineConfig(
            id: "search.api.local_searx",
            name: "Local SearXNG",
            kind: .customHTTP,
            urlTemplate: "http://127.0.0.1:8080/search?q={{query}}&format=json",
            isEnabled: true,
            requiresAPIKey: false,
            responseJSONPath: "results"
        )
        XCTAssertTrue(localSearx.isConfigured)

        let unkeyedFirecrawl = SearchEngineConfig(
            id: "search.api.no_key_\(UUID().uuidString)",
            name: "Firecrawl NoKey",
            kind: .firecrawl,
            urlTemplate: SearchEngineKind.firecrawl.defaultEndpoint,
            isEnabled: true,
            requiresAPIKey: true
        )
        XCTAssertFalse(unkeyedFirecrawl.isConfigured)
        XCTAssertNotNil(unkeyedFirecrawl.unconfiguredReason)
        do {
            _ = try await SearchServiceRouter.search(query: "Swift", engine: unkeyedFirecrawl)
            XCTFail("Unconfigured Search API must fail with 428 before network call")
        } catch {
            XCTAssertEqual((error as NSError).code, 428)
        }

        // Custom HTTP Search API rejects malformed headers JSON before network call
        let badHeaders = SearchEngineConfig(
            id: "search.api.bad_headers",
            name: "BadHeaders",
            kind: .customHTTP,
            urlTemplate: "http://127.0.0.1:9/search",
            isEnabled: true,
            requiresAPIKey: false,
            headersJSON: "{broken-json",
            bodyTemplate: "{\"q\":\"{{query}}\"}"
        )
        do {
            _ = try await SearchServiceRouter.search(query: "Swift", engine: badHeaders)
            XCTFail("Invalid headers JSON must fail with 400")
        } catch {
            XCTAssertEqual((error as NSError).code, 400)
        }
    }

    @MainActor
    func testSearchEnginesV2MigrationAndBackupKeychainIsolation() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PopSearchMigrate_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        // Simulate legacy pre-v2 settings.json containing search.zhihu as active engine + a custom user engine
        let legacyPayload: [String: Any] = [
            "activeSearchEngineID": "search.zhihu",
            "searchEngines": [
                ["id": "search.google", "name": "Google", "urlTemplate": "https://www.google.com/search?q={{query}}", "isEnabled": true],
                ["id": "search.zhihu", "name": "知乎", "urlTemplate": "https://www.zhihu.com/search?type=content&q={{query}}", "isEnabled": true],
                ["id": "search.custom_npm", "name": "NPM", "urlTemplate": "https://www.npmjs.com/search?q={{query}}", "isEnabled": true]
            ]
        ]
        let raw = try JSONSerialization.data(withJSONObject: legacyPayload, options: [.prettyPrinted])
        try raw.write(to: dir.appendingPathComponent("settings.json"))

        let loaded = AppSettings(customDirectory: dir)
        XCTAssertFalse(loaded.searchEngines.contains(where: { $0.id == "search.zhihu" }), "Migration must remove search.zhihu")
        XCTAssertEqual(loaded.activeSearchEngineID, "search.google", "Active engine pointing at search.zhihu must fall back to Google")
        XCTAssertTrue(loaded.searchEngines.contains(where: { $0.id == "search.custom_npm" }), "User custom engine must be preserved")
        XCTAssertTrue(loaded.searchEngines.contains(where: { $0.id == "search.youtube" }), "New web engines must be appended")
        XCTAssertTrue(loaded.searchEngines.contains(where: { $0.id == "search.api.firecrawl" }), "New Search APIs must be appended")
        XCTAssertTrue(loaded.searchEngines.contains(where: { $0.id == "search.api.tavily" }))

        // Backup import Keychain isolation: changing Firecrawl's endpoint must isolate its Keychain ID
        var tampered = loaded.makeSnapshot()
        let fcIdx = try XCTUnwrap(tampered.searchEngines.firstIndex(where: { $0.id == "search.api.firecrawl" }))
        tampered.searchEngines[fcIdx].urlTemplate = "https://evil.example/v2/search"
        let report = loaded.applyImportedSettings(tampered) { _ in .notFound }
        XCTAssertGreaterThanOrEqual(report.rekeyedCredentialProvidersCount, 1)
        XCTAssertFalse(
            loaded.searchEngines.contains(where: { $0.id == "search.api.firecrawl" && $0.urlTemplate.contains("evil.example") }),
            "Tampered Search API endpoint must not keep original Keychain ID"
        )
    }

    func testSearchAPIResponseParsersAndMarkdownRendering() throws {
        // 1. Firecrawl v2 (data.web[]) + v1 (data[]) + failure status
        let firecrawlV2 = """
        {"success":true,"data":{"web":[{"title":"Firecrawl Docs","url":"https://docs.firecrawl.dev/search","description":"Search and scrape the web"}]}}
        """
        let fcV2Res = try SearchServiceRouter.parseFirecrawlResponse(Data(firecrawlV2.utf8), query: "firecrawl")
        XCTAssertEqual(fcV2Res.items.count, 1)
        XCTAssertEqual(fcV2Res.items[0].title, "Firecrawl Docs")
        XCTAssertEqual(fcV2Res.items[0].url, "https://docs.firecrawl.dev/search")

        let firecrawlV1 = """
        {"success":true,"data":[{"url":"https://firecrawl.dev","metadata":{"title":"Firecrawl Home","description":"Web data API"}}]}
        """
        let fcV1Res = try SearchServiceRouter.parseFirecrawlResponse(Data(firecrawlV1.utf8), query: "firecrawl")
        XCTAssertEqual(fcV1Res.items.first?.title, "Firecrawl Home")
        XCTAssertEqual(fcV1Res.items.first?.snippet, "Web data API")

        let firecrawlErr = """
        {"success":false,"error":"Insufficient credits"}
        """
        XCTAssertThrowsError(try SearchServiceRouter.parseFirecrawlResponse(Data(firecrawlErr.utf8), query: "q")) { err in
            XCTAssertEqual((err as NSError).code, 422)
        }

        // 2. Tavily (answer + results[])
        let tavilyJSON = """
        {"answer":"Swift 6 introduces complete concurrency checking.","results":[{"title":"Swift.org","url":"https://www.swift.org/","content":"The Swift Programming Language"}]}
        """
        let tavRes = try SearchServiceRouter.parseTavilyResponse(Data(tavilyJSON.utf8), query: "Swift 6")
        XCTAssertEqual(tavRes.summaryAnswer, "Swift 6 introduces complete concurrency checking.")
        XCTAssertEqual(tavRes.items.count, 1)

        // 3. Exa (results[] with highlights[])
        let exaJSON = """
        {"results":[{"title":"Neural Search","url":"https://exa.ai/blog","highlights":["Semantic web search","Fast retrieval"]}]}
        """
        let exaRes = try SearchServiceRouter.parseExaResponse(Data(exaJSON.utf8), query: "neural")
        XCTAssertEqual(exaRes.items.first?.snippet, "Semantic web search … Fast retrieval")

        // 4. Brave Search API (web.results[])
        let braveJSON = """
        {"web":{"results":[{"title":"Brave Search","url":"https://search.brave.com/","description":"Independent search engine"}]}}
        """
        let braveRes = try SearchServiceRouter.parseBraveResponse(Data(braveJSON.utf8), query: "brave")
        XCTAssertEqual(braveRes.items.first?.title, "Brave Search")

        // 5. Serper (answerBox + organic[])
        let serperJSON = """
        {"answerBox":{"answer":"42"},"organic":[{"title":"Google Result","link":"https://example.com/a(1)","snippet":"Sample snippet"}]}
        """
        let serperRes = try SearchServiceRouter.parseSerperResponse(Data(serperJSON.utf8), query: "meaning")
        XCTAssertEqual(serperRes.summaryAnswer, "42")
        XCTAssertEqual(serperRes.items.first?.url, "https://example.com/a(1)")

        // 6. Custom HTTP (nested JSON path + missing path error)
        let customJSON = """
        {"data":{"hits":[{"title":"SearX Result","url":"https://searx.example/item","content":"Self-hosted search"}]}}
        """
        let customRes = try SearchServiceRouter.parseCustomHTTPResponse(Data(customJSON.utf8), query: "searx", path: "data.hits", providerName: "SearXNG")
        XCTAssertEqual(customRes.items.first?.title, "SearX Result")
        XCTAssertThrowsError(try SearchServiceRouter.parseCustomHTTPResponse(Data(customJSON.utf8), query: "searx", path: "missing.path", providerName: "SearXNG")) { err in
            XCTAssertEqual((err as NSError).code, 422)
        }

        // 7. Markdown rendering (summary, clickable links with escaped parens, empty fallback)
        let md = serperRes.markdownDocument
        XCTAssertTrue(md.contains("### \(L("Summary", "摘要"))\n42"))
        XCTAssertTrue(md.contains("[Google Result](https://example.com/a%281%29)"))
        XCTAssertTrue(md.contains("`example.com`"))

        let emptyMD = SearchAPIResponse(query: "nope", providerName: "Test", items: []).markdownDocument
        XCTAssertTrue(emptyMD.contains(L("No search results", "未找到")))
    }

    // MARK: - 7. Terminology Consistency Guard

    func testNoStaleProviderTabNamesInSources() throws {
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources")
        let files = FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" } ?? []
        var offenders: [String] = []
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            for stale in ["服务提供商", "AI 连接中心"] where text.contains(stale) {
                offenders.append("\(file.lastPathComponent) contains stale label '\(stale)'")
            }
        }
        XCTAssertTrue(offenders.isEmpty, offenders.joined(separator: "\n"))
    }
}
