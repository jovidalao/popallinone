import XCTest
import CryptoKit
@testable import PopAllInOneCore

/// Regressions found in the 2026-12-20 whole-app audit.
final class AuditRegressionTests: XCTestCase {
    @MainActor
    func testLockedKeychainAtLaunchKeepsHistoryAndMergesItBackLater() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PopLocked_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let key = SymmetricKey(size: .bits256)

        let first = RecentCapturesStore(baseDirectory: dir, indexKeyProvider: { key })
        first.restore(retention: .forever, maxItems: 50)
        first.record(CapturePayload(source: .brushOCR, text: "old", anchorRectOnScreen: .zero, screenFrame: .zero))
        first.persistNow()
        let indexURL = dir.appendingPathComponent("capture_history.json")
        let stray = dir.appendingPathComponent("Captures/capture_keep.png")
        try Data([1]).write(to: stray)
        let before = try Data(contentsOf: indexURL)

        // Launch while the Keychain is still locked.
        var unlocked = false
        let second = RecentCapturesStore(baseDirectory: dir, indexKeyProvider: { unlocked ? key : nil })
        second.restore(retention: .forever, maxItems: 50)
        XCTAssertTrue(second.items.isEmpty)
        XCTAssertTrue(second.isPersistenceBlocked)
        XCTAssertEqual(try Data(contentsOf: indexURL), before, "The undecryptable index is never overwritten")
        XCTAssertTrue(FileManager.default.fileExists(atPath: stray.path), "Its screenshots are not garbage-collected")
        second.record(CapturePayload(source: .brushOCR, text: "new", anchorRectOnScreen: .zero, screenFrame: .zero))
        second.prepareForTermination()
        XCTAssertEqual(try Data(contentsOf: indexURL), before)

        // Unlocked later: old history comes back behind the new item.
        unlocked = true
        second.persistNow()
        XCTAssertFalse(second.isPersistenceBlocked)
        XCTAssertEqual(second.items.map(\.text), ["new", "old"])
    }

    func testNonFiniteColorComponentsNeverTrap() {
        let c = DetectedColorValue(r: .nan, g: .infinity, b: 0.5, a: .nan)
        XCTAssertEqual(c.hexString, "#000080") // NaN/∞ read as 0, alpha as opaque; no Int(round(.nan)) trap
        _ = c.hslString
        let analysis = SmartContentDetector.analyze(text: "hsl(0,nan%,50%)")
        _ = analysis.summaryTags
    }

    @MainActor
    func testDiagnosticsKeepTagKindsButDropSelectedValues() {
        XCTAssertEqual(AppCoordinator.contentFreeTagSummary("色值 #FF0000 · 计算 = 42 · 链接 · Cron 每天"), "色值 · 计算 · 链接 · Cron")
    }

    @MainActor
    func testImportDisablesEveryCLIKeepsLocalHistoryPolicyAndOnDeviceOCR() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PopImport_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let s = AppSettings(customDirectory: dir)
        s.historyRetention = .forever
        s.maxHistoryItems = 500
        var incoming = s.makeSnapshot()
        incoming.historyRetention = .session
        incoming.maxHistoryItems = 20
        for i in incoming.cliConfigs.indices { incoming.cliConfigs[i].isEnabled = true }
        incoming.ocrProviders.append(OCRProviderConfig(id: "ocr.remote", name: "Remote", kind: .customHTTP, isEnabled: true, endpointURL: "https://ocr.example/api"))
        incoming.activeOCRProviderID = "ocr.remote"
        if let p = incoming.promptActions.first { incoming.promptActions.append(p) }

        _ = s.applyImportedSettings(incoming) { _ in .notFound }
        XCTAssertTrue(s.cliConfigs.allSatisfy { !$0.isEnabled }, "AGENTS.md rule 5: imported CLIs start disabled")
        XCTAssertEqual(s.historyRetention, .forever)
        XCTAssertEqual(s.maxHistoryItems, 500)
        XCTAssertEqual(s.activeOCRProviderID, "ocr.apple_vision")
        XCTAssertEqual(Set(s.promptActions.map(\.id)).count, s.promptActions.count)
    }

    /// Background capture PNGs: owner-only, decodable, and no temp file left behind.
    func testBackgroundPNGWriteIsPrivateAndAtomic() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 8, height: 6, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try XCTUnwrap(ctx.makeImage())
        let url = dir.appendingPathComponent("capture.png")

        XCTAssertTrue(RecentCapturesStore.writePNG(image, to: url))
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        XCTAssertEqual((attrs[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        XCTAssertEqual(NSImage(contentsOf: url)?.representations.first?.pixelsWide, 8)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path), ["capture.png"])
    }

    // MARK: - Deferred items, second pass

    func testKeysBindToTheServerTheyWereSavedFor() {
        XCTAssertEqual(KeychainStore.destinationHost("https://API.OpenAI.com/v1/"), "https://api.openai.com")
        XCTAssertEqual(KeychainStore.destinationHost("http://localhost:11434/api"), "http://localhost:11434")
        XCTAssertEqual(KeychainStore.destinationHost("https://api.openai.com/v2"), KeychainStore.destinationHost("https://api.openai.com/v1"),
                       "Changing only the path keeps the key")
        XCTAssertNotEqual(KeychainStore.destinationHost("https://evil.example/v1"), KeychainStore.destinationHost("https://api.openai.com/v1"))
        XCTAssertEqual(KeychainStore.destinationHost(""), "")
        XCTAssertEqual(KeychainStore.destinationHost("not a url"), "")
    }

    @MainActor
    func testSameIDPluginIsNotOverwrittenWithoutConfirmation() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PopPlugins_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = PluginStore(directoryURL: dir)
        let v1 = try PluginParser.parse("# popallinone-plugin\nname: Same\nurl: https://example.com/?q={{text}}\n")
        let v2 = try PluginParser.parse("# popallinone-plugin\nname: Same\nurl: https://example.org/?q={{text}}\n")
        XCTAssertEqual(v1.id, v2.id)
        try store.saveApprovedPlugin(v1)
        XCTAssertThrowsError(try store.saveApprovedPlugin(v2))
        XCTAssertEqual(store.plugins.first?.rawSource, v1.rawSource, "The user's plugin is untouched")
        try store.saveApprovedPlugin(v2, replacingExisting: true)
        XCTAssertEqual(store.plugins.first?.rawSource, v2.rawSource)
    }

    @MainActor
    func testUnreadableSettingsAreSetAsideWithHistoryBeforeDefaultsTakeOver() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PopCorrupt_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("Captures"), withIntermediateDirectories: true)
        try Data("{ not json".utf8).write(to: dir.appendingPathComponent("settings.json"))
        try Data([7]).write(to: dir.appendingPathComponent("capture_history.json"))
        try Data([1]).write(to: dir.appendingPathComponent("Captures/capture_a.png"))

        let settings = AppSettings(customDirectory: dir)
        XCTAssertNotNil(settings.startupRecoveryNote)
        let recovered = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasPrefix("Recovered-") }
        XCTAssertEqual(recovered.count, 1)
        let folder = dir.appendingPathComponent(recovered[0])
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent("settings.json"), encoding: .utf8), "{ not json")
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("capture_history.json")), Data([7]))
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("Captures/capture_a.png").path))

        XCTAssertNil(AppSettings(customDirectory: dir.appendingPathComponent("fresh")).startupRecoveryNote, "A first launch is not a recovery")
    }

    @MainActor
    func testHistorySearchesScreenshotTextPinsOnTopAndForgetsRedactedText() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PopFind_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let key = SymmetricKey(size: .bits256)
        let store = RecentCapturesStore(baseDirectory: dir, indexKeyProvider: { key }, imageTextRecognizer: { url in
            url.lastPathComponent.hasPrefix("lasso") ? "Invoice 4820\nTotal 12" : ""
        })
        store.restore(retention: .oneWeek, maxItems: 20)
        let pixel = CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 8, space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
        let shotURL = try XCTUnwrap(store.saveCGImage(pixel, prefix: "lasso"))
        let shot = CapturePayload(source: .brushLasso, imageURL: shotURL, anchorRectOnScreen: .zero, screenFrame: .zero)
        let link = CapturePayload(source: .brushOCR, text: "https://example.com/a", anchorRectOnScreen: .zero, screenFrame: .zero)
        store.record(shot)
        store.record(link)
        func settle(_ id: UUID) async throws {
            for _ in 0..<200 where store.imageTexts[id] == nil { try await Task.sleep(nanoseconds: 5_000_000) }
        }
        try await settle(shot.id)
        XCTAssertEqual(store.imageTexts[shot.id], "Invoice 4820\nTotal 12")
        XCTAssertNil(store.imageTexts[link.id], "Text items are searched by their own text, never OCR'd again")

        let model = CaptureHistoryBrowserModel()
        model.query = "4820"
        XCTAssertEqual(model.visibleItems(in: store).map(\.id), [shot.id], "Search reads text inside screenshots")
        XCTAssertEqual(model.imageTextMatch(for: shot, in: store), "Invoice 4820")
        model.query = ""
        XCTAssertEqual(model.visibleItems(in: store).map(\.id), [link.id, shot.id])
        store.setStarred(true, ids: [shot.id])
        XCTAssertEqual(model.visibleItems(in: store).map(\.id), [shot.id, link.id], "Pinned rows sit on top")
        let twoDaysOn = Date().addingTimeInterval(2 * 86_400)
        XCTAssertEqual(store.expiringCount(under: .oneDay, now: twoDaysOn), 1, "The retention menu warns how many would go; pinned never do")
        XCTAssertEqual(store.expiringCount(under: .oneWeek, now: twoDaysOn), 0)
        XCTAssertEqual(store.expiringCount(under: .forever, now: twoDaysOn), 0)
        model.filter = .link
        XCTAssertEqual(model.visibleItems(in: store).map(\.id), [link.id])
        model.filter = .all
        model.selection = [link.id, shot.id]
        XCTAssertEqual(model.selectionNumbers(in: model.visibleItems(in: store)), [shot.id: 1, link.id: 2], "Numbers follow the merge-copy order")

        store.persistNow()
        let onDisk = try Data(contentsOf: dir.appendingPathComponent("capture_history.json"))
        XCTAssertNil(onDisk.range(of: Data("Invoice".utf8)), "Screenshot text is stored inside the encrypted index only")
        let reloaded = RecentCapturesStore(baseDirectory: dir, indexKeyProvider: { key })
        reloaded.restore(retention: .oneWeek, maxItems: 20)
        XCTAssertEqual(reloaded.imageTexts[shot.id], "Invoice 4820\nTotal 12")

        let redactedURL = try XCTUnwrap(store.saveCGImage(pixel, prefix: "redacted"))
        store.replaceImageAfterRedaction(for: shot.id, oldImageURL: shotURL, newImageURL: redactedURL, newDetectedQRCode: nil)
        XCTAssertNil(store.imageTexts[shot.id], "Text read from the unredacted original is dropped with it")
        try await settle(shot.id)
        XCTAssertEqual(store.imageTexts[shot.id], "", "The redacted image is read again")
        store.deleteItem(id: shot.id)
        XCTAssertNil(store.imageTexts[shot.id])
    }

    @MainActor
    func testRedactionLockCoversHistoryCopies() {
        let store = RecentCapturesStore(baseDirectory: FileManager.default.temporaryDirectory.appendingPathComponent("PopLock_\(UUID().uuidString)"),
                                        indexKeyProvider: { SymmetricKey(size: .bits256) })
        let url = URL(fileURLWithPath: "/tmp/capture_x.png")
        let item = CapturePayload(source: .brushLasso, imageURL: url, anchorRectOnScreen: .zero, screenFrame: .zero)
        XCTAssertFalse(store.isRedactionLocked(item))
        store.redactionEditingURL = url
        XCTAssertTrue(store.isRedactionLocked(item))
        store.redactionEditingURL = nil
        XCTAssertFalse(store.isRedactionLocked(item))
    }

    func testUnconfiguredOCRProvidersAreNotUsable() async {
        XCTAssertTrue(OCRProviderConfig.defaultProviders[0].isConfigured(apiProviders: [], activeAPIProviderID: ""))
        let blankHTTP = OCRProviderConfig(id: "ocr.blank_http", name: "Blank", kind: .customHTTP, isEnabled: true, endpointURL: "")
        XCTAssertFalse(blankHTTP.isConfigured(apiProviders: [], activeAPIProviderID: ""))
        XCTAssertTrue(OCRProviderConfig(name: "Ok", kind: .customHTTP, endpointURL: "https://ocr.example/api").isConfigured(apiProviders: [], activeAPIProviderID: ""))
        XCTAssertFalse(OCRProviderConfig(name: "AI", kind: .visionAI).isConfigured(apiProviders: [], activeAPIProviderID: "missing"))
        XCTAssertFalse(OCRProviderConfig(id: "ocr.no_key_baidu", name: "Baidu", kind: .baiduOCR, endpointURL: "https://aip.baidubce.com/x").isConfigured(apiProviders: [], activeAPIProviderID: ""))
        let image = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
        do {
            _ = try await OCRServiceRouter.recognizeFullImage(cgImage: image, provider: blankHTTP, apiProviders: [], activeAPIProviderID: "")
            XCTFail("unconfigured provider must not run")
        } catch {
            XCTAssertEqual((error as NSError).code, 428)
        }
    }

    func testUnconfiguredTranslationAndSearchProvidersAreNotUsable() async {
        let google = TranslationProviderConfig.defaultProviders[0]
        XCTAssertTrue(google.isConfigured(preferredAIRoute: .autoCLI, cliConfigs: [], apiProviders: [], activeAPIProviderID: ""))
        let ai = TranslationProviderConfig(name: "AI", kind: .aiChannel)
        XCTAssertFalse(ai.isConfigured(preferredAIRoute: .directAPI, cliConfigs: [], apiProviders: [], activeAPIProviderID: "missing"))
        XCTAssertFalse(ai.isConfigured(preferredAIRoute: .desktopApp, cliConfigs: [], apiProviders: [], activeAPIProviderID: ""))
        let blank = TranslationProviderConfig(id: "trans.blank", name: "Blank", kind: .customHTTP, endpointURL: "")
        XCTAssertFalse(blank.isConfigured(preferredAIRoute: .autoCLI, cliConfigs: [], apiProviders: [], activeAPIProviderID: ""))
        XCTAssertFalse(TranslationProviderConfig(id: "trans.no_key_deepl", name: "D", kind: .deepL, endpointURL: "https://api-free.deepl.com/v2/translate")
            .isConfigured(preferredAIRoute: .autoCLI, cliConfigs: [], apiProviders: [], activeAPIProviderID: ""))
        do {
            _ = try await TranslationServiceRouter.translate(text: "hi", targetLanguage: .zhHans, provider: blank, cliConfigs: [], apiProviders: [], activeAPIProviderID: "")
            XCTFail("unconfigured engine must not run")
        } catch {
            XCTAssertEqual((error as NSError).code, 428)
        }

        XCTAssertTrue(SearchEngineConfig.defaultWebEngines.allSatisfy(\.isConfigured))
        XCTAssertTrue(SearchEngineConfig.defaultAPIEngines.allSatisfy { $0.isAPI && !$0.isEnabled && $0.requiresAPIKey })
        XCTAssertFalse(SearchEngineConfig(name: "NoPlaceholder", urlTemplate: "https://example.com/search").isConfigured)
        XCTAssertFalse(SearchEngineConfig(name: "Empty", urlTemplate: "").isUsable)
        XCTAssertFalse(SearchEngineConfig(name: "Scheme", urlTemplate: "javascript:{{query}}").isConfigured)
    }
}
