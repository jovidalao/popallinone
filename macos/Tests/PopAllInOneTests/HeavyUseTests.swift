import XCTest
import CryptoKit
import Combine
@testable import PopAllInOneCore

/// Use at a scale, or with services, a quick manual check rarely reaches: long synced histories, AI translation, cloud OCR.
@MainActor
final class HeavyUseTests: XCTestCase {
    private func item(_ text: String) -> CapturePayload {
        CapturePayload(source: .mouseSelection, text: text, anchorRectOnScreen: .zero, screenFrame: .zero)
    }

    private final class KeyBox: @unchecked Sendable {
        private let lock = NSLock()
        private var key: SymmetricKey? = SymmetricKey(size: .bits256) // both Macs already have it: no race to create one
        func load() -> SymmetricKey? { lock.withLock { key } }
        func save(_ new: SymmetricKey) -> Bool { lock.withLock { key = new; return true } }
    }

    /// Two Macs sharing one cloud folder and one sync key, all in a temporary folder.
    private func twoMacs(maxItemsB: Int = 100) -> (a: RecentCapturesStore, b: RecentCapturesStore, cloud: URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("PopHeavy_\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let cloud = root.appendingPathComponent("cloud"), box = KeyBox()
        func mac(_ name: String, _ maxItems: Int) -> RecentCapturesStore {
            let engine = HistoryICloudSyncEngine(customSyncDirectory: cloud, syncKeyLoader: { box.load() }, syncKeySaver: { box.save($0) }, syncKeyDeleter: {})
            let key = SymmetricKey(size: .bits256)
            let store = RecentCapturesStore(baseDirectory: root.appendingPathComponent(name), indexKeyProvider: { key }, syncEngine: engine)
            store.restore(retention: .forever, maxItems: maxItems, encryptionEnabled: true, iCloudSyncEnabled: true, iCloudSyncImages: true)
            return store
        }
        return (mac("A", 100), mac("B", maxItemsB), cloud)
    }

    func testSyncWritesNothingWhenNothingChanged() async throws {
        let (a, b, cloud) = twoMacs()
        let kept = item("keep"), gone = item("gone")
        a.record(kept)
        a.record(gone)
        a.deleteItem(id: gone.id)
        _ = await a.syncNowAndWait()
        _ = await b.syncNowAndWait() // takes over what A wrote, and would still be writing below
        func stamps() throws -> [String: Date] {
            var found: [String: Date] = [:]
            for case let url as URL in try XCTUnwrap(FileManager.default.enumerator(at: cloud, includingPropertiesForKeys: nil)) where !url.hasDirectoryPath {
                found[url.path] = try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date
            }
            return found
        }
        let before = try stamps(), revision = a.revision
        XCTAssertTrue(before.keys.contains { $0.hasSuffix(".tombstones") })
        _ = await a.syncNowAndWait()
        _ = await a.syncNowAndWait()
        // The folder is watched: a write here starts the next pass, so syncing would never stop.
        XCTAssertEqual(try stamps(), before)
        XCTAssertEqual(a.revision, revision, "An unchanged pass must not reload the history")
    }

    func testRecordsReadBeforeAreReadAgainOnceAnotherMacChangesThem() async {
        let (a, b, _) = twoMacs()
        let note = item("first")
        a.record(note)
        _ = await a.syncNowAndWait()
        _ = await b.syncNowAndWait()
        _ = await b.syncNowAndWait()
        a.updateText(for: note.id, newText: "other")
        _ = await a.syncNowAndWait()
        _ = await b.syncNowAndWait()
        XCTAssertEqual(b.items.first?.text, "other")
        a.deleteItem(id: note.id)
        _ = await a.syncNowAndWait()
        _ = await b.syncNowAndWait()
        XCTAssertTrue(b.items.isEmpty)
    }

    func testMoreInTheCloudThanThisMacKeepsIsNotAChange() async {
        let (a, b, _) = twoMacs(maxItemsB: 3)
        for i in 0..<8 { a.record(item("note \(i)")) }
        _ = await a.syncNowAndWait()
        _ = await b.syncNowAndWait()
        XCTAssertEqual(b.items.count, 3)
        let revision = b.revision
        _ = await b.syncNowAndWait()
        XCTAssertEqual(b.revision, revision)
        XCTAssertEqual(a.items.count, 8, "What this Mac doesn't keep stays on the others")
        _ = await a.syncNowAndWait()
        XCTAssertEqual(a.items.count, 8)
    }

    func testCaptureMadeWhileSyncIsRunningIsKept() async {
        let (a, b, _) = twoMacs()
        for i in 0..<20 { a.record(item("from A \(i)")) }
        _ = await a.syncNowAndWait()
        let pass = Task { await b.syncNowAndWait() }
        while b.iCloudSyncState != .syncing { await Task.yield() }
        let mine = item("taken during the pass")
        b.record(mine)
        _ = await pass.value
        XCTAssertTrue(b.items.contains { $0.id == mine.id })
        XCTAssertEqual(b.items.count, 21)
    }

    func testByteSearchFindsWhatStringSearchFound() {
        func finds(_ query: String, in text: String) -> Bool {
            let tokens = query.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current).split(separator: " ").map(String.init)
            return HistoryItemIndex.matcher(for: tokens)(HistoryItemIndex(item: item(text), imageText: "发票 Total"))
        }
        XCTAssertTrue(finds("cafe NOTES", in: "Notes from the Cafe\u{301}"))
        XCTAssertTrue(finds("한국", in: "한국어".decomposedStringWithCanonicalMapping))
        XCTAssertTrue(finds("发票 total", in: "x"))
        XCTAssertTrue(finds("👍", in: "ok 👍"))
        XCTAssertTrue(finds("", in: ""))
        XCTAssertFalse(finds("cafe tea", in: "Cafe"))
    }

    func testPartialTranslationsShowInOrderAndCannotBeUsed() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PopHeavy_\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let settings = AppSettings(customDirectory: dir)
        settings.apiProviders = [APIProviderConfig(id: "api.stub", name: "Stub", protocolKind: .openAICompatible, baseURL: "https://stub.invalid/v1", model: "m", requiresAPIKey: false)]
        settings.activeAPIProviderID = "api.stub"
        settings.preferredAIRoute = .directAPI
        settings.translationProviders = [TranslationProviderConfig(id: "trans.stub", name: "AI", kind: .aiChannel)]
        settings.activeTranslationProviderID = "trans.stub"
        let vm = TranslationSessionViewModel(payload: item("hello"), settings: settings)
        StubProtocol.install { _ in
            ["你", "好", "，世界"].map { "data: {\"choices\":[{\"delta\":{\"content\":\"\($0)\"}}]}\n\n" }
        }
        defer { StubProtocol.remove() }

        var seen: [String] = []
        let watch = vm.$translatedText.sink { text in
            seen.append(text)
            if vm.isTranslating { XCTAssertFalse(vm.canActOnTranslation) }
        }
        vm.runTranslation(settings: settings)
        let first = try XCTUnwrap(vm.activeRequestID)
        while vm.isTranslating { try await Task.sleep(nanoseconds: 5_000_000) }
        watch.cancel()
        XCTAssertNil(vm.errorMessage)
        XCTAssertEqual(vm.translatedText, "你好，世界")
        XCTAssertTrue(seen.contains("你"), "Text must show before the answer is complete: \(seen)")
        XCTAssertTrue(vm.canActOnTranslation)

        vm.showPartial("a late piece, longer than the finished text", requestID: first)
        XCTAssertEqual(vm.translatedText, "你好，世界", "The finished text wins")
        vm.runTranslation(settings: settings)
        vm.showPartial("from the previous request", requestID: first)
        XCTAssertEqual(vm.translatedText, "")
        vm.cancel()
        XCTAssertEqual(vm.translatedText, "")
    }

    func testBaiduTokenIsReusedAndRenewedWhenRejected() async throws {
        let provider = OCRProviderConfig(id: "ocr.stub", name: "Baidu", kind: .baiduOCR, endpointURL: "https://stub.invalid/ocr", responseJSONPath: "")
        let tokens = Counter(), reads = Counter()
        StubProtocol.install { url in
            if url.path.hasSuffix("/token") { return ["{\"access_token\":\"t\(tokens.next())\",\"expires_in\":2592000}"] }
            _ = reads.next()
            return [url.query?.contains("access_token=t1") == true && reads.value > 2
                ? "{\"error_code\":110,\"error_msg\":\"Access token invalid\"}" : "{\"words_result\":[{\"words\":\"ok\"}]}"]
        }
        defer { StubProtocol.remove() }
        let credential = "ak-\(UUID().uuidString):sk"
        for _ in 0..<2 {
            let text = try await OCRServiceRouter.recognizeWithBaidu(png: Data([1]), credential: credential, provider: provider)
            XCTAssertEqual(text, "ok")
        }
        XCTAssertEqual(tokens.value, 1, "The second recognition reuses the token")
        let text = try await OCRServiceRouter.recognizeWithBaidu(png: Data([1]), credential: credential, provider: provider)
        XCTAssertEqual(text, "ok", "A rejected token is renewed without bothering the user")
        XCTAssertEqual(tokens.value, 2)
    }
}

final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    func next() -> Int { lock.withLock { count += 1; return count } }
}

/// Answers `URLSession.shared` in place of the network, one piece every 60 ms.
final class StubProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) private static var answer: (@Sendable (URL) -> [String])?
    static func install(_ answer: @escaping @Sendable (URL) -> [String]) { self.answer = answer; URLProtocol.registerClass(self) }
    static func remove() { URLProtocol.unregisterClass(self); answer = nil }

    override class func canInit(with request: URLRequest) -> Bool { answer != nil }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url, let pieces = Self.answer?(url) else { return }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "text/event-stream"])!, cacheStoragePolicy: .notAllowed)
        for piece in pieces {
            client?.urlProtocol(self, didLoad: Data(piece.utf8))
            Thread.sleep(forTimeInterval: 0.06)
        }
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
