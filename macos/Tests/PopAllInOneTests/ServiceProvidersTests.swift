import PopAllInOneAgentWire
import XCTest
import AVFoundation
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

    /// Left to the system default, an English voice reads Chinese as silence.
    @MainActor func testSystemVoiceFollowsTheTextLanguage() throws {
        func voice(_ text: String, chosen: String? = nil, user: [String] = ["en-US"]) -> String? {
            TTSServicePlayer.systemVoice(for: text, chosen: chosen.flatMap(AVSpeechSynthesisVoice.init(language:)), preferredLanguages: user)?.language
        }
        XCTAssertEqual(voice("今天下午三点开会，请带上报告。"), "zh-CN")
        XCTAssertEqual(voice("今天下午三點開會，請帶上報告。"), "zh-TW")
        XCTAssertEqual(voice("明日の会議は三時からです。"), "ja-JP")
        XCTAssertEqual(voice("The meeting starts at three this afternoon.", user: ["zh-Hans-CN"])?.prefix(2), "en")
        XCTAssertEqual(voice("hotel", user: ["zh-Hans-CN"])?.prefix(2), "en", "One word is too little to tell the language")
        XCTAssertEqual(voice("你好", user: ["zh-Hans-CN"]), "zh-CN")
        XCTAssertEqual(voice("今天下午三点开会，请带上报告。", chosen: "en-US"), "zh-CN", "The chosen voice cannot speak Chinese")
        XCTAssertEqual(voice("The meeting starts at three.", chosen: "zh-CN"), "zh-CN", "The chosen voice can read Latin letters")
    }

    func testVoiceNameCanDependOnTheLanguage() {
        let kokoro = TTSProviderConfig(name: "K", kind: .openAICompatible, voiceName: "af_heart, zh=zf_xiaobei")
        XCTAssertEqual(kokoro.voiceName(for: "今天下午三点开会，请带上报告。"), "zf_xiaobei")
        XCTAssertEqual(kokoro.voiceName(for: "The meeting starts at three."), "af_heart")
        XCTAssertEqual(TTSProviderConfig(name: "O", kind: .openAICompatible, voiceName: " ").voiceName(for: "hi"), "alloy")
    }

    /// An engine tied to one AI connection uses that one or reports a problem; it never falls back to the default connection.
    func testTranslationEngineUsesItsLinkedConnection() throws {
        let local = APIProviderConfig(id: "api.local", name: "Local", protocolKind: .openAICompatible, baseURL: "http://127.0.0.1:1/v1", model: "big", requiresAPIKey: false)
        var engine = TranslationProviderConfig(name: "T", kind: .aiChannel, linkedAPIProviderID: "api.local", linkedModel: "small")
        XCTAssertEqual(engine.linkedAPI(in: [local])?.model, "small")
        func isReady(_ apis: [APIProviderConfig]) -> Bool {
            engine.isConfigured(preferredAIRoute: .desktopApp, cliConfigs: [], apiProviders: apis, activeAPIProviderID: "api.other")
        }
        XCTAssertTrue(isReady([local]))
        engine.linkedAPIProviderID = "api.gone"
        XCTAssertFalse(isReady([local]))
        XCTAssertNotNil(engine.unconfiguredReason(preferredAIRoute: .directAPI, cliConfigs: [], apiProviders: [local], activeAPIProviderID: "api.local"))

        // Settings saved before these fields and the Apple engine existed.
        let old = try JSONDecoder().decode([TranslationProviderConfig].self, from: Data(#"""
        [{"id":"trans.google","name":"G","kind":"google_web","isEnabled":true,"endpointURL":"https://a.b","headersJSON":"","bodyTemplate":"","responseJSONPath":"","customPrompt":""}]
        """#.utf8))
        XCTAssertNil(old[0].linkedAPIProviderID)
        let upgraded = TranslationProviderConfig.addingAppleEngine(to: old)
        XCTAssertEqual(upgraded.map(\.id), ["trans.google", "trans.apple"])
        XCTAssertEqual(TranslationProviderConfig.addingAppleEngine(to: upgraded), upgraded)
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

    // MARK: - Direct API: retired models, half answers, images

    func testSavedConnectionsLeaveRetiredDefaultModels() throws {
        func reload(_ id: String, _ url: String, _ model: String) throws -> APIProviderConfig {
            let saved = APIProviderConfig(id: id, name: "S", protocolKind: .openAICompatible, baseURL: url, model: model, supportsVision: false)
            return try JSONDecoder().decode(APIProviderConfig.self, from: JSONEncoder().encode(saved))
        }
        for shipped in APIProviderConfig.defaultProviders {
            XCTAssertEqual(try reload(shipped.id, shipped.baseURL, shipped.model).model, shipped.model)
        }
        XCTAssertEqual(try reload("api.deepseek", "https://api.deepseek.com", "deepseek-chat").model, "deepseek-flash")
        XCTAssertTrue(try reload("api.deepseek", "https://api.deepseek.com", "deepseek-chat").supportsVision)
        XCTAssertEqual(try reload("api.openai", "https://gateway.example/v1", "gpt-4.1-mini").model, "gpt-4.1-mini", "Another server may still have it")
        XCTAssertEqual(try reload("api.openai", "https://api.openai.com/v1", "gpt-6").model, "gpt-6", "A model the user chose stays")
    }

    func testHalfAnswersAreReported() {
        func reason(_ kind: APIProtocolKind, _ json: String) -> String? {
            DirectAPIAIRunner.cutShortReason(try! JSONSerialization.jsonObject(with: Data(json.utf8)) as! [String: Any], kind)
        }
        XCTAssertNotNil(reason(.openAICompatible, #"{"choices":[{"delta":{},"finish_reason":"length"}]}"#))
        XCTAssertNil(reason(.openAICompatible, #"{"choices":[{"delta":{"content":"a"},"finish_reason":null}]}"#))
        XCTAssertNil(reason(.openAICompatible, #"{"choices":[{"delta":{},"finish_reason":"stop"}]}"#))
        XCTAssertNotNil(reason(.anthropic, #"{"type":"message_delta","delta":{"stop_reason":"max_tokens"}}"#))
        XCTAssertNil(reason(.anthropic, #"{"type":"message_delta","delta":{"stop_reason":"end_turn"}}"#))
        XCTAssertNotNil(reason(.gemini, #"{"candidates":[{"finishReason":"MAX_TOKENS"}]}"#))
        XCTAssertNotNil(reason(.gemini, #"{"promptFeedback":{"blockReason":"SAFETY"}}"#))
        XCTAssertNil(reason(.gemini, #"{"candidates":[{"finishReason":"STOP"}]}"#))
    }

    /// The extra "think less" field goes only to the shipped model at the service's own address.
    func testOnlyShippedModelsGetTheQuickAnswerField() throws {
        func body(_ provider: APIProviderConfig) throws -> [String: Any] {
            let request = try DirectAPIAIRunner.buildRequest(provider: provider, apiKey: "k", messages: [("user", "hi")], image: (Data([1]), "image/jpeg"))
            return try JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as! [String: Any]
        }
        let fields = ["api.openai": "reasoning_effort", "api.anthropic": "output_config", "api.gemini": "generationConfig", "api.deepseek": "thinking"]
        for provider in APIProviderConfig.defaultProviders {
            let sent = try body(provider)
            XCTAssertTrue("\(sent)".contains("image/jpeg"), provider.id)
            guard let field = fields[provider.id] else { continue }
            XCTAssertNotNil(sent[field], provider.id)
            var other = provider
            other.model = "other"
            XCTAssertNil(try body(other)[field], provider.id)
        }
    }

    func testLargeImagesAreSentAsJPEG() throws {
        func png(_ side: Int, noise: Bool) throws -> Data {
            let context = try XCTUnwrap(CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            if noise { arc4random_buf(context.data!, side * side * 4) }
            return try XCTUnwrap(CaptureImageCodec.encodePNGData(context.makeImage()!))
        }
        let small = try png(200, noise: false)
        XCTAssertEqual(AIImageAttachment.forUpload(small, maxEdge: 2576).data, small, "A small PNG goes out as it is")
        let large = AIImageAttachment.forUpload(try png(1200, noise: true), maxEdge: 600)
        XCTAssertEqual(large.mimeType, "image/jpeg")
        XCTAssertEqual(NSBitmapImageRep(data: large.data)?.pixelsWide, 600)
        let clear = AIImageAttachment.forUpload(try png(700, noise: false), maxEdge: 600)
        let corner = NSBitmapImageRep(data: clear.data)?.colorAt(x: 5, y: 5)
        XCTAssertGreaterThan(corner?.brightnessComponent ?? 0, 0.95, "See-through parts turn white, not black")
    }

    func testTheRetiredOpenAIVoicePresetGoesUnlessInUse() {
        let old = TTSProviderConfig(id: "tts.openai", name: "OpenAI TTS", kind: .openAICompatible, endpointURL: "https://api.openai.com/v1/audio/speech")
        let own = TTSProviderConfig(id: "tts.openai", name: "Mine", kind: .openAICompatible, endpointURL: "http://127.0.0.1:8880/v1/audio/speech")
        XCTAssertEqual([old].droppingRetiredOpenAIPreset(activeID: "tts.system"), [])
        XCTAssertEqual([old].droppingRetiredOpenAIPreset(activeID: "tts.openai"), [old])
        XCTAssertEqual([own].droppingRetiredOpenAIPreset(activeID: "tts.system"), [own])
        XCTAssertFalse(TTSProviderConfig.defaultProviders.contains { $0.id == "tts.openai" })
    }

    // MARK: - Notion

    /// A database with two data sources refuses the old `database_id` parent; a screenshot has to be uploaded first.
    func testNotionSavesAScreenshotIntoTheFirstDataSource() async throws {
        NotionStub.install { method, path in
            switch (method, path) {
            case ("GET", "/v1/databases/db"): return (200, #"{"data_sources":[{"id":"ds1"},{"id":"ds2"}]}"#)
            case ("GET", "/v1/data_sources/ds1"): return (200, #"{"properties":{"Tags":{"type":"multi_select"},"标题":{"type":"title"}}}"#)
            case ("POST", "/v1/file_uploads"): return (200, #"{"id":"up1"}"#)
            case ("POST", "/v1/file_uploads/up1/send"), ("POST", "/v1/pages"): return (200, "{}")
            default: return (404, #"{"message":"not found"}"#)
            }
        }
        defer { NotionStub.remove() }
        func save(_ id: String, text: String = "", png: Data? = nil) async throws {
            _ = try await NoteIntegrationService.sendToNotion(
                text: text, png: png, titleLine: "T", metaLine: "from Safari", source: nil, mode: .databaseCreate, targetID: id, token: "secret"
            )
        }
        try await save("db", png: Data([1, 2, 3]))
        XCTAssertEqual(NotionStub.requests.map(\.path), ["/v1/databases/db", "/v1/data_sources/ds1", "/v1/file_uploads", "/v1/file_uploads/up1/send", "/v1/pages"])
        XCTAssertEqual(Set(NotionStub.requests.map(\.version)), ["2025-09-03"])
        let page = try XCTUnwrap(JSONSerialization.jsonObject(with: NotionStub.requests[4].body) as? [String: Any])
        XCTAssertEqual((page["parent"] as? [String: String])?["data_source_id"], "ds1")
        XCTAssertNotNil((page["properties"] as? [String: Any])?["标题"])
        XCTAssertTrue("\(page["children"] ?? "")".contains("up1"))
        XCTAssertNotNil(NotionStub.requests[3].body.range(of: Data([1, 2, 3])))

        // An ID that names a data source, not a database.
        NotionStub.clear()
        try await save("ds1", text: "hi")
        XCTAssertEqual(NotionStub.requests.map(\.path), ["/v1/databases/ds1", "/v1/data_sources/ds1", "/v1/pages"])

        do { try await save("gone", png: Data([1])); XCTFail("must report") } catch { XCTAssertTrue(error.localizedDescription.contains("not found")) }
        XCTAssertFalse(NotionStub.requests.contains { $0.path == "/v1/file_uploads" }, "A wrong link must not leave an uploaded picture behind")
    }
}

private final class NotionStub: URLProtocol, @unchecked Sendable {
    struct Request { let method: String, path: String, version: String, body: Data }
    nonisolated(unsafe) private(set) static var requests: [Request] = []
    nonisolated(unsafe) private static var answer: ((String, String) -> (Int, String))?
    static func install(_ answer: @escaping (String, String) -> (Int, String)) { self.answer = answer; requests = []; URLProtocol.registerClass(self) }
    static func remove() { URLProtocol.unregisterClass(self); answer = nil }
    static func clear() { requests = [] }

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "api.notion.com" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        var body = Data()
        if let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 65_536)
            while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 { body.append(contentsOf: buffer[..<count]) }
            stream.close()
        }
        let method = request.httpMethod ?? "", path = request.url!.path
        Self.requests.append(Request(method: method, path: path, version: request.value(forHTTPHeaderField: "Notion-Version") ?? "", body: body))
        let (code, text) = Self.answer?(method, path) ?? (500, "")
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(text.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
