import XCTest
import AppKit
import CryptoKit
@testable import PopAllInOneCore

final class HistoryEngineAndSyncTests: XCTestCase {

    private func makeTestImage(color: NSColor = .systemBlue, width: Int = 24, height: Int = 18) -> CGImage {
        let img = NSImage(size: CGSize(width: width, height: height), flipped: false) { rect in
            color.setFill()
            rect.fill()
            return true
        }
        return img.cgImage(forProposedRect: nil, context: nil, hints: nil)!
    }

    // MARK: - 1. Crash-Safe WAL Replay & Truncated Tail Tolerance

    @MainActor
    func testWALRecoversUncheckpointedMutationsAndIgnoresTruncatedTail() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PopWAL_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let key = SymmetricKey(size: .bits256)

        let store = RecentCapturesStore(baseDirectory: dir, indexKeyProvider: { key })
        store.restore(retention: .forever, maxItems: 100, encryptionEnabled: true)

        let first = CapturePayload(source: .brushOCR, text: "初始文本", anchorRectOnScreen: .zero, screenFrame: .zero)
        let second = CapturePayload(source: .mouseSelection, text: "崩溃前刚捕获的记录", anchorRectOnScreen: .zero, screenFrame: .zero)
        store.record(first)
        store.record(second)
        store.updateText(for: first.id, newText: "修改后的 OCR 文本")
        store.setStarred(true, ids: [first.id])

        // Flush ONLY the WAL frames (do NOT call persistNow / checkpoint) to simulate SIGKILL before checkpoint!
        store.flushWALForTesting()

        let walURL = dir.appendingPathComponent("capture_history.wal")
        XCTAssertTrue(FileManager.default.fileExists(atPath: walURL.path), "Mutations must immediately append to WAL")
        let walBytes = try Data(contentsOf: walURL)
        XCTAssertNil(walBytes.range(of: Data("崩溃前刚捕获的记录".utf8)), "Encrypted WAL must not contain plaintext")

        // Append a simulated half-written trailing frame (as if power failed mid-write).
        var corruptedTail = walBytes
        corruptedTail.append(Data("PWL1\u{01}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}\u{09}\u{00}\u{00}\u{01}\u{00}half".utf8))
        try corruptedTail.write(to: walURL)

        // Relaunch and verify EVERY committed WAL mutation survives cleanly.
        let recovered = RecentCapturesStore(baseDirectory: dir, indexKeyProvider: { key })
        recovered.restore(retention: .forever, maxItems: 100, encryptionEnabled: true)
        XCTAssertEqual(recovered.items.count, 2)
        XCTAssertEqual(recovered.items.first(where: { $0.id == first.id })?.text, "修改后的 OCR 文本")
        XCTAssertEqual(recovered.items.first(where: { $0.id == second.id })?.text, "崩溃前刚捕获的记录")
        XCTAssertTrue(recovered.isStarred(first.id))
        XCTAssertFalse(FileManager.default.fileExists(atPath: walURL.path), "Restore must fold WAL into clean checkpoint")
    }

    // MARK: - 2. Automatic Rotating `.bak` Backup Recovery on Primary Corruption

    @MainActor
    func testCorruptedPrimarySnapshotAutomaticallyRecoversFromBackup() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PopBak_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let key = SymmetricKey(size: .bits256)

        let store = RecentCapturesStore(baseDirectory: dir, indexKeyProvider: { key })
        store.restore(retention: .forever, maxItems: 50, encryptionEnabled: true)
        let saved = CapturePayload(source: .brushOCR, text: "重要数据不会丢失", anchorRectOnScreen: .zero, screenFrame: .zero)
        store.record(saved)
        store.persistNow() // Checkpoint #1 -> primary

        let extra = CapturePayload(source: .mouseSelection, text: "第二条记录", anchorRectOnScreen: .zero, screenFrame: .zero)
        store.record(extra)
        store.persistNow() // Checkpoint #2 -> rotates Checkpoint #1 into .bak

        let primaryURL = dir.appendingPathComponent("capture_history.json")
        let backupURL = dir.appendingPathComponent("capture_history.bak")
        XCTAssertTrue(FileManager.default.fileExists(atPath: backupURL.path), "Checkpoint must rotate last-known-good .bak")

        // Corrupt primary with a damaged plaintext envelope header (non-encrypted garbage so it is detected as corrupt, not locked keychain).
        var bad = Data("PAIOPLN1".utf8)
        bad.append(Data(repeating: 0xAA, count: 64))
        try bad.write(to: primaryURL)

        let reloaded = RecentCapturesStore(baseDirectory: dir, indexKeyProvider: { key })
        reloaded.restore(retention: .forever, maxItems: 50, encryptionEnabled: true)
        XCTAssertTrue(reloaded.didRecoverFromBackup, "Must detect and recover from .bak")
        XCTAssertEqual(reloaded.items.map(\.text), ["重要数据不会丢失"])
    }

    // MARK: - 3. Encryption Option (Default ON) + Toggle ON <-> OFF + Encrypted Images

    @MainActor
    func testEncryptionOptionDefaultOnToggleAndImageEncryptionMigration() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PopEncToggle_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }

        // Default setting must be ON.
        let settings = AppSettings(customDirectory: dir.appendingPathComponent("Settings"))
        XCTAssertTrue(settings.historyEncryptionEnabled, "History encryption must be ON by default")

        // Backup import must never turn OFF local encryption or hijack local iCloud sync.
        var imported = settings.makeSnapshot()
        imported.historyEncryptionEnabled = false
        imported.historyICloudSyncEnabled = true
        _ = settings.applyImportedSettings(imported) { _ in .notFound }
        XCTAssertTrue(settings.historyEncryptionEnabled, "Backup import must not disable local encryption")
        XCTAssertFalse(settings.historyICloudSyncEnabled, "Backup import must not alter local iCloud sync")

        // Coherence between retention and iCloud sync toggle.
        XCTAssertEqual(settings.historyRetention, .session)
        settings.historyICloudSyncEnabled = true
        XCTAssertEqual(settings.historyRetention, .oneMonth, "Enabling iCloud sync from session-only upgrades retention to 30 days")
        settings.historyRetention = .session
        XCTAssertFalse(settings.historyICloudSyncEnabled, "Returning to session-only disables iCloud sync")

        // Encrypted store writes encrypted snapshot AND encrypted PNG images.
        let key = SymmetricKey(size: .bits256)
        let store = RecentCapturesStore(baseDirectory: dir, indexKeyProvider: { key })
        store.restore(retention: .forever, maxItems: 50, encryptionEnabled: true)
        let shotURL = try XCTUnwrap(store.saveCGImage(makeTestImage(color: .systemRed), prefix: "encshot"))
        let shot = CapturePayload(source: .brushLasso, imageURL: shotURL, imageSize: CGSize(width: 24, height: 18), anchorRectOnScreen: .zero, screenFrame: .zero)
        let note = CapturePayload(source: .brushOCR, text: "TOP-SECRET-TOKEN-999", anchorRectOnScreen: .zero, screenFrame: .zero)
        store.record(shot)
        store.record(note)
        store.persistNow()

        XCTAssertTrue(CaptureImageCodec.isEncryptedImage(at: shotURL), "Screenshot file on disk must be encrypted when encryption is ON")
        XCTAssertNil(NSImage(contentsOf: shotURL), "Raw NSImage(contentsOf:) must not decode encrypted screenshot")
        XCTAssertNotNil(store.loadNSImage(at: shotURL), "Store reader must transparently decrypt screenshot")
        let indexOnDisk = try Data(contentsOf: dir.appendingPathComponent("capture_history.json"))
        XCTAssertNil(indexOnDisk.range(of: Data("TOP-SECRET-TOKEN-999".utf8)))

        // Toggle encryption OFF -> migrates index AND images to plaintext (still 0600 permissions).
        store.applyPolicy(retention: .forever, maxItems: 50, encryptionEnabled: false)
        for _ in 0..<200 where store.isMigratingEncryption {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertFalse(CaptureImageCodec.isEncryptedImage(at: shotURL), "Turning encryption OFF must decrypt stored screenshots")
        XCTAssertNotNil(NSImage(contentsOf: shotURL), "Plaintext screenshot is standard PNG")
        let plainIndex = try Data(contentsOf: dir.appendingPathComponent("capture_history.json"))
        XCTAssertTrue(plainIndex.starts(with: Data("PAIOPLN1".utf8)), "Plaintext mode still uses SHA-256 integrity-checked envelope")

        // Reload with encryption OFF (even with nil key provider!) -> everything loads cleanly.
        let plainReload = RecentCapturesStore(baseDirectory: dir, indexKeyProvider: { nil })
        plainReload.restore(retention: .forever, maxItems: 50, encryptionEnabled: false)
        XCTAssertEqual(plainReload.items.count, 2)
        XCTAssertFalse(plainReload.isPersistenceBlocked)

        // Toggle encryption back ON -> re-encrypts index, backup (no plaintext .bak!), and images.
        store.applyPolicy(retention: .forever, maxItems: 50, encryptionEnabled: true)
        for _ in 0..<200 where store.isMigratingEncryption {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(CaptureImageCodec.isEncryptedImage(at: shotURL), "Turning encryption back ON must re-encrypt stored screenshots")
        let encIndex = try Data(contentsOf: dir.appendingPathComponent("capture_history.json"))
        XCTAssertTrue(encIndex.starts(with: Data("PAIOHIST".utf8)))
        if let bakData = try? Data(contentsOf: dir.appendingPathComponent("capture_history.bak")) {
            XCTAssertTrue(HistoryEnvelope.looksEncrypted(bakData), "Must never leave plaintext .bak after turning encryption ON")
        }
    }

    /// `settings.json` is a plain file: "off" written there by another program must not decrypt history at launch.
    @MainActor
    func testEncryptionSwitchedOffInTheSettingsFileLeavesHistoryEncrypted() async throws {
        let key = SymmetricKey(size: .bits256)
        // Whichever file is left to load from: the snapshot, its backup or the log.
        for removed in [[], ["capture_history.json"], ["capture_history.json", "capture_history.bak"]] {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PopDowngrade_\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: dir) }
            let store = RecentCapturesStore(baseDirectory: dir, indexKeyProvider: { key })
            store.restore(retention: .forever, maxItems: 50, encryptionEnabled: true)
            let wal = dir.appendingPathComponent("capture_history.wal")
            for number in 1...3 {
                store.record(CapturePayload(source: .brushOCR, text: "TOP-SECRET-\(number)", anchorRectOnScreen: .zero, screenFrame: .zero))
                if number < 3 { store.persistNow() } // the third stays in the log
            }
            for _ in 0..<200 where ((try? Data(contentsOf: wal))?.isEmpty ?? true) {
                try await Task.sleep(nanoseconds: 10_000_000)
            }
            XCTAssertFalse(try Data(contentsOf: wal).isEmpty)
            for name in removed { try? FileManager.default.removeItem(at: dir.appendingPathComponent(name)) }

            let relaunched = RecentCapturesStore(baseDirectory: dir, indexKeyProvider: { key })
            relaunched.restore(retention: .forever, maxItems: 50, encryptionEnabled: false)
            XCTAssertTrue(relaunched.encryptionEnabled, "removed: \(removed)")
            XCTAssertFalse(relaunched.items.isEmpty)
            for file in try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) where !file.hasDirectoryPath {
                XCTAssertNil(try Data(contentsOf: file).range(of: Data("TOP-SECRET".utf8)), "Plain text in \(file.lastPathComponent)")
            }
        }
    }

    // MARK: - 4. E2EE iCloud Sync: Multi-Mac Unlock, Conflict Merge, Blobs, Tombstones & Redaction Dominance

    @MainActor
    func testEndToEndEncryptedICloudSyncAcrossTwoMacs() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("PopICloud_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let cloudDir = root.appendingPathComponent("iCloudDrive", isDirectory: true)
        let macADir = root.appendingPathComponent("MacA", isDirectory: true)
        let macBDir = root.appendingPathComponent("MacB", isDirectory: true)

        // Isolated per-Mac Keychain mocks for sync DEK.
        final class KeyBox: @unchecked Sendable {
            private let lock = NSLock()
            var key: SymmetricKey?
            func load() -> SymmetricKey? { lock.withLock { key } }
            func save(_ k: SymmetricKey) -> Bool { lock.withLock { key = k; return true } }
            func delete() { lock.withLock { key = nil } }
        }
        let keyBoxA = KeyBox()
        let keyBoxB = KeyBox()
        let localKeyA = SymmetricKey(size: .bits256)
        let localKeyB = SymmetricKey(size: .bits256)

        let engineA = HistoryICloudSyncEngine(
            customSyncDirectory: cloudDir,
            syncKeyLoader: { keyBoxA.load() },
            syncKeySaver: { keyBoxA.save($0) },
            syncKeyDeleter: { keyBoxA.delete() }
        )
        let engineB = HistoryICloudSyncEngine(
            customSyncDirectory: cloudDir,
            syncKeyLoader: { keyBoxB.load() },
            syncKeySaver: { keyBoxB.save($0) },
            syncKeyDeleter: { keyBoxB.delete() }
        )

        let storeA = RecentCapturesStore(baseDirectory: macADir, indexKeyProvider: { localKeyA }, syncEngine: engineA)
        let storeB = RecentCapturesStore(baseDirectory: macBDir, indexKeyProvider: { localKeyB }, syncEngine: engineB)

        // Mac A restores with encryption + iCloud sync ON and records text + screenshot.
        storeA.restore(retention: .forever, maxItems: 100, encryptionEnabled: true, iCloudSyncEnabled: true, iCloudSyncImages: true)
        let textItem = CapturePayload(source: .brushOCR, text: "来自 Mac A 的机密笔记", anchorRectOnScreen: .zero, screenFrame: .zero)
        let shotAURL = try XCTUnwrap(storeA.saveCGImage(makeTestImage(color: .systemGreen, width: 32, height: 24), prefix: "lasso"))
        let shotItem = CapturePayload(source: .brushLasso, imageURL: shotAURL, imageSize: CGSize(width: 32, height: 24), anchorRectOnScreen: .zero, screenFrame: .zero)
        storeA.record(textItem)
        storeA.record(shotItem)

        let stateA = await storeA.syncNowAndWait()
        if case .synced(_, let count) = stateA {
            XCTAssertEqual(count, 2)
        } else {
            XCTFail("Expected Mac A synced state, got \(stateA)")
        }

        // Verify cloud files are truly E2EE encrypted (no plaintext text or raw PNG signature in iCloud Drive!).
        let cloudRecordData = try Data(contentsOf: cloudDir.appendingPathComponent("items/\(textItem.id.uuidString).record"))
        XCTAssertNil(cloudRecordData.range(of: Data("来自 Mac A 的机密笔记".utf8)), "Cloud record must be E2EE encrypted")
        let blobFiles = try FileManager.default.contentsOfDirectory(at: cloudDir.appendingPathComponent("blobs"), includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "blob" }
        XCTAssertEqual(blobFiles.count, 1)
        let cloudBlobData = try Data(contentsOf: blobFiles[0])
        XCTAssertTrue(cloudBlobData.starts(with: CaptureImageCodec.encryptedImageMagic), "Cloud image blob must be E2EE encrypted")

        // Verify Recovery Key roundtrip & checksum rejection.
        let recoveryKey = try XCTUnwrap(storeA.iCloudRecoveryKey)
        XCTAssertTrue(recoveryKey.hasPrefix("POP1-"))
        XCTAssertNotNil(HistorySyncCrypto.parseRecoveryKey(recoveryKey))
        var tampered = recoveryKey
        tampered.removeLast()
        tampered.append(recoveryKey.last == "A" ? "B" : "A")
        XCTAssertNil(HistorySyncCrypto.parseRecoveryKey(tampered), "Recovery key checksum must reject typos")

        // Mac A sets a custom passphrase (envelope-wraps DEK without re-encrypting items).
        let passRes = await storeA.setICloudSyncPassphrase("MyStrongSyncPass2026")
        if case .failure(let err) = passRes { XCTFail("Setting passphrase failed: \(err)") }

        // Mac B enables iCloud sync WITHOUT the key -> must enter .needsUnlock and NEVER overwrite cloud vault!
        storeB.restore(retention: .forever, maxItems: 100, encryptionEnabled: true, iCloudSyncEnabled: true, iCloudSyncImages: true)
        let stateBBlocked = await storeB.syncNowAndWait()
        if case .needsUnlock(_, let hasPass) = stateBBlocked {
            XCTAssertTrue(hasPass)
        } else {
            XCTFail("Expected Mac B .needsUnlock, got \(stateBBlocked)")
        }

        // Wrong passphrase must fail cleanly.
        let wrongUnlock = await storeB.unlockICloudVault(secret: "wrong-password")
        if case .success = wrongUnlock { XCTFail("Wrong passphrase must not unlock vault") }

        // Correct passphrase unlocks Mac B and pulls both text AND screenshot blob!
        let goodUnlock = await storeB.unlockICloudVault(secret: "MyStrongSyncPass2026")
        if case .failure(let err) = goodUnlock { XCTFail("Valid passphrase must unlock: \(err)") }

        XCTAssertEqual(storeB.items.count, 2)
        XCTAssertEqual(storeB.items.first(where: { $0.id == textItem.id })?.text, "来自 Mac A 的机密笔记")
        let syncedShotB = try XCTUnwrap(storeB.items.first(where: { $0.id == shotItem.id }))
        let shotBURL = try XCTUnwrap(syncedShotB.imageURL)
        XCTAssertTrue(CaptureImageCodec.isEncryptedImage(at: shotBURL), "Pulled screenshot must be re-encrypted with Mac B's local key")
        XCTAssertNotNil(storeB.loadNSImage(at: shotBURL), "Mac B must decode its locally encrypted screenshot")

        // Conflict-free concurrent edits: Mac A updates text while Mac B pins the SAME item AND adds a new item!
        try await Task.sleep(nanoseconds: 20_000_000)
        storeA.updateText(for: textItem.id, newText: "Mac A 修订后的笔记")
        storeB.setStarred(true, ids: [textItem.id])
        let macBItem = CapturePayload(source: .mouseSelection, text: "来自 Mac B 的新划词", anchorRectOnScreen: .zero, screenFrame: .zero)
        storeB.record(macBItem)

        _ = await storeA.syncNowAndWait()
        _ = await storeB.syncNowAndWait()
        _ = await storeA.syncNowAndWait()

        // Both Macs converge with BOTH the text edit AND the pin AND Mac B's new item!
        for s in [storeA, storeB] {
            XCTAssertEqual(s.items.count, 3)
            XCTAssertEqual(s.items.first(where: { $0.id == textItem.id })?.text, "Mac A 修订后的笔记")
            XCTAssertTrue(s.isStarred(textItem.id))
            XCTAssertNotNil(s.items.first(where: { $0.id == macBItem.id }))
        }

        // Redaction dominance (AGENTS.md rule 6): Mac A redacts the screenshot -> Mac B MUST receive redacted version!
        let redactedURL = try XCTUnwrap(storeA.saveCGImage(makeTestImage(color: .black, width: 32, height: 24), prefix: "redacted"))
        storeA.replaceImageAfterRedaction(for: shotItem.id, oldImageURL: shotAURL, newImageURL: redactedURL, newDetectedQRCode: nil)
        _ = await storeA.syncNowAndWait()
        _ = await storeB.syncNowAndWait()

        let updatedShotB = try XCTUnwrap(storeB.items.first(where: { $0.id == shotItem.id }))
        let updatedShotBURL = try XCTUnwrap(updatedShotB.imageURL)
        let bytesA = try storeA.loadPNGData(at: redactedURL)
        let bytesB = try storeB.loadPNGData(at: updatedShotBURL)
        XCTAssertEqual(HistorySyncCrypto.sha256Hex(bytesA), HistorySyncCrypto.sha256Hex(bytesB), "Redacted screenshot must replace unredacted copy on Mac B")

        // Tombstone deletion propagation: Mac B deletes macBItem -> Mac A removes it too!
        storeB.deleteItem(id: macBItem.id)
        _ = await storeB.syncNowAndWait()
        _ = await storeA.syncNowAndWait()
        XCTAssertNil(storeA.items.first(where: { $0.id == macBItem.id }), "Deletion tombstone must propagate to Mac A")
    }

    // MARK: - 5. High-Volume Search Performance & Memoization Guard (1,000 Items + Huge Selection)

    @MainActor
    func testHighVolumeSearchPerformanceAndMemoization() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PopPerf_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = RecentCapturesStore(baseDirectory: dir, indexKeyProvider: { SymmetricKey(size: .bits256) })
        store.restore(retention: .session, maxItems: 1500, encryptionEnabled: true)

        let hugeText = String(repeating: "Swift concurrency benchmark line with metadata\n", count: 2000) + "needle-omega-99"
        store.record(CapturePayload(source: .mouseSelection, text: hugeText, sourceAppName: "Xcode", anchorRectOnScreen: .zero, screenFrame: .zero))
        for i in 0..<999 {
            store.record(CapturePayload(
                timestamp: Date().addingTimeInterval(TimeInterval(-i)),
                source: i % 3 == 0 ? .brushOCR : .mouseSelection,
                text: "Invoice #\(1000 + i) deployment cluster-eu-\(i % 7)",
                sourceAppName: i % 2 == 0 ? "Safari" : "Ghostty",
                anchorRectOnScreen: .zero,
                screenFrame: .zero
            ))
        }
        XCTAssertEqual(store.items.count, 1000)

        // Bounded list title on 100KB item must never split the entire string.
        let hugeItem = store.items.last!
        XCTAssertLessThanOrEqual(store.indexEntry(for: hugeItem).listTitle.count, 160)

        let model = CaptureHistoryBrowserModel()
        model.query = "Invoice 1501 Ghostty"
        let t0 = CFAbsoluteTimeGetCurrent()
        let firstPass = model.visibleItems(in: store)
        let firstMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000
        XCTAssertEqual(firstPass.count, 1)
        XCTAssertEqual(firstPass.first?.text?.contains("#1501"), true)
        XCTAssertLessThan(firstMs, 150, "Pre-indexed multi-token search over 1,000 items should complete well under 150 ms")

        // Memoized cache hit (simulating rapid mouse hover / focus change) must be practically instantaneous.
        let t1 = CFAbsoluteTimeGetCurrent()
        for _ in 0..<50 {
            _ = model.visibleItems(in: store)
        }
        let cachedMs = (CFAbsoluteTimeGetCurrent() - t1) * 1000
        XCTAssertLessThan(cachedMs, 15, "50 memoized visibleItems passes must take < 15 ms")

        // Standalone popup centered over Settings window must stay clamped inside the visible screen area.
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let popupSize = CGSize(width: 820, height: 540)
        let centered = CaptureHistoryPanelController.frameCentered(
            over: CGRect(x: 260, y: 120, width: 920, height: 660),
            size: popupSize,
            visible: visible
        )
        XCTAssertEqual(centered.midX, 720, accuracy: 0.5)
        XCTAssertEqual(centered.midY, 450, accuracy: 0.5)
        let clamped = CaptureHistoryPanelController.frameCentered(
            over: CGRect(x: 1100, y: -100, width: 600, height: 400),
            size: popupSize,
            visible: visible
        )
        XCTAssertTrue(visible.contains(clamped), "Centered history popup must clamp within visible screen frame")
    }

    func testScreenshotIsNamedByItsFirstWords() {
        let shot = CapturePayload(source: .brushLasso, imageURL: URL(fileURLWithPath: "/tmp/x.png"), imageSize: CGSize(width: 640, height: 480),
                                  sourceAppName: "Preview", anchorRectOnScreen: .zero, screenFrame: .zero)
        let named = HistoryItemIndex(item: shot, imageText: "—\n  RANGER SERVICE \nHEADQUARTERS")
        XCTAssertEqual(named.listTitle, "RANGER SERVICE")
        XCTAssertTrue(named.metaLine.hasSuffix("Preview · 640×480"))
        XCTAssertNotEqual(named.metaLine, "Preview · 640×480", "the kind moves to the second line")
        let bare = HistoryItemIndex(item: shot, imageText: nil)
        XCTAssertEqual(bare.listTitle, shot.summaryTitle)
        XCTAssertEqual(bare.metaLine, "Preview · 640×480", "the kind is the title already")
    }

}
