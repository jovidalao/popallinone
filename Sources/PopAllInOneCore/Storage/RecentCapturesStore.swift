import Foundation
import AppKit
import CryptoKit
import UniformTypeIdentifiers

/// Precomputed display & search metadata for a single history item (updated O(1) on mutation, never on hover/scroll).
public struct HistoryItemIndex: Sendable {
    public let listTitle: String
    public let expandedTitle: String
    public let metaLine: String
    public let detailLine: String
    public let linkURL: URL?
    public let foldedSearchBlob: String

    public init(item: CapturePayload, imageText: String?) {
        let kindLabel = Self.kindLabel(for: item)
        // A screenshot is named by the first words in it; "Screenshot" on every row tells nothing apart.
        let imageHeading = item.primaryKind == .image ? Self.heading(ofImageText: imageText) : nil
        self.listTitle = imageHeading ?? Self.buildListTitle(for: item)
        self.expandedTitle = Self.buildExpandedTitle(for: item, listTitle: self.listTitle)
        self.linkURL = Self.buildLinkURL(for: item)

        var metaParts = item.primaryKind == .image && imageHeading == nil ? [] : [kindLabel] // no "Screenshot" twice
        if let app = item.sourceAppName, !app.isEmpty { metaParts.append(app) }
        if item.primaryKind == .text, let text = item.text {
            metaParts.append(L("\(text.count) chars", "\(text.count) 字"))
        }
        if item.primaryKind == .image, let size = item.imageSize, size.width >= 1 {
            metaParts.append("\(Int(size.width))×\(Int(size.height))")
        }
        self.metaLine = metaParts.joined(separator: " · ")

        var detailParts: [String] = []
        if let app = item.sourceAppName, !app.isEmpty {
            detailParts.append(L("From \(app)", "来源：\(app)"))
        }
        if item.primaryKind != .image, let text = item.text {
            let lineCount = max(1, Self.fastLineCount(in: text))
            detailParts.append(L("\(text.count) chars · \(lineCount) lines", "\(text.count) 字 · \(lineCount) 行"))
        }
        self.detailLine = detailParts.joined(separator: PopLocalization.isChinese ? "　" : "  ·  ")

        var searchParts: [String] = Self.bilingualSearchLabels(for: item)
        if let text = item.text, !text.isEmpty { searchParts.append(text) }
        if let app = item.sourceAppName, !app.isEmpty { searchParts.append(app) }
        if let qr = item.detectedQRCode, !qr.isEmpty { searchParts.append(qr) }
        if let imgText = imageText, !imgText.isEmpty { searchParts.append(imgText) }
        self.foldedSearchBlob = Self.searchForm(searchParts.joined(separator: "\n").folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current))
    }

    /// One byte sequence per text (precomposed UTF-8), so a search can compare bytes: ~10x faster than `String.contains`.
    private static func searchForm(_ folded: String) -> String {
        var form = folded.precomposedStringWithCanonicalMapping
        form.makeContiguousUTF8()
        return form
    }

    /// `tokens` are case- and diacritic-folded like the blob.
    static func matcher(for tokens: [String]) -> (HistoryItemIndex) -> Bool {
        let needles = tokens.map { Array(searchForm($0).utf8) }
        return { index in
            index.foldedSearchBlob.utf8.withContiguousStorageIfAvailable { blob in
                needles.allSatisfy { $0.isEmpty || memmem(blob.baseAddress, blob.count, $0, $0.count) != nil }
            } ?? false
        }
    }

    static func kindLabel(for item: CapturePayload) -> String {
        switch item.source {
        case .brushOCR: return L("Extracted Text", "涂抹取字")
        case .brushLasso: return L("Screenshot", "圈选截图")
        case .mouseSelection: return L("Selected Text", "鼠标划词")
        case .keyboardSelection: return L("Keyboard Selection", "键盘划词")
        case .historyReplay: return item.primaryKind == .image ? L("Screenshot", "截图") : L("Text", "文字")
        }
    }

    private static func bilingualSearchLabels(for item: CapturePayload) -> [String] {
        switch item.source {
        case .brushOCR: return ["Extracted Text OCR", "涂抹取字 涂抹识字"]
        case .brushLasso: return ["Screenshot", "圈选截图 画圈截图"]
        case .mouseSelection: return ["Selected Text", "鼠标划词"]
        case .keyboardSelection: return ["Keyboard Selection", "键盘划词"]
        case .historyReplay: return item.primaryKind == .image ? ["Screenshot", "截图"] : ["Text", "文字"]
        }
    }

    /// Bounded O(1) prefix scan so a 200 KB selection never splits into tens of thousands of substrings.
    static func buildListTitle(for item: CapturePayload) -> String {
        if item.primaryKind == .image { return item.summaryTitle }
        guard let text = item.text, !text.isEmpty else { return L("Empty", "空内容") }
        var out = ""
        out.reserveCapacity(164)
        var lastWasSpace = true
        var scanned = 0
        for ch in text {
            scanned += 1
            if scanned > 600 || out.count >= 160 { break }
            if ch.isWhitespace || ch.isNewline {
                if !lastWasSpace {
                    out.append(" ")
                    lastWasSpace = true
                }
            } else {
                out.append(ch)
                lastWasSpace = false
            }
        }
        let trimmed = out.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? L("Empty", "空内容") : trimmed
    }

    /// The first line of recognized text with at least two letters or digits; noise such as "—" or "•" is skipped.
    static func heading(ofImageText text: String?) -> String? {
        text?.prefix(600).split(whereSeparator: \.isNewline).lazy
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { $0.filter { $0.isLetter || $0.isNumber }.count >= 2 }
            .map { String($0.prefix(80)) }
    }

    static func buildExpandedTitle(for item: CapturePayload, listTitle: String) -> String {
        guard item.primaryKind == .text, let text = item.text, !text.isEmpty else { return listTitle }
        let prefix = text.prefix(1600)
        var lines: [String] = []
        lines.reserveCapacity(8)
        for rawLine in prefix.split(whereSeparator: \.isNewline) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if !trimmed.isEmpty {
                lines.append(trimmed)
                if lines.count >= 12 { break }
            }
        }
        let joined = lines.joined(separator: "\n")
        return joined.isEmpty ? L("Empty", "空内容") : String(joined.prefix(600))
    }

    static func buildLinkURL(for item: CapturePayload) -> URL? {
        if let url = item.detectedURL { return url }
        guard let qr = item.detectedQRCode,
              let url = URL(string: qr),
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              url.host != nil else { return nil }
        return url
    }

    private static func fastLineCount(in text: String) -> Int {
        var lines = 1
        for byte in text.utf8 where byte == 0x0A {
            lines += 1
        }
        return lines
    }
}

/// Capture history: every selection, OCR and screenshot that popped a capsule or card (apps where selection is
/// disabled, password managers included, never get that far).
///
/// Architecture:
/// - **Performance**: Immediate O(1) WAL appends on a dedicated serial background I/O queue (zero main-thread disk stalls),
///   periodic atomic checkpoint compaction, precomputed search & display index, and revision-based memoization.
/// - **Durability**: Framed binary WAL (`F_BARRIERFSYNC`), rotating `.bak` last-known-good snapshot, automatic backup/WAL
///   recovery, and fail-closed Keychain lock preservation (never overwrites or GCs encrypted data when Keychain is locked).
/// - **Encryption (Default ON)**: User-toggleable AES-256-GCM encryption covering snapshot, `.bak`, `.wal`, and `Captures/*.png`
///   via Keychain key (`HistoryIndexKey`), with transparent atomic migration when toggling ON/OFF.
/// - **iCloud Sync**: Conflict-free distributed per-item + content-addressed blob sync over iCloud Drive / Ubiquity container,
///   with zero-knowledge envelope E2EE (`DEK` + Recovery Key / PBKDF2 passphrase) when encryption is enabled.
@MainActor
public final class RecentCapturesStore: ObservableObject {
    public static let shared = RecentCapturesStore(
        baseDirectory: AppSettings.defaultSupportDirectory,
        keyAwareImageTextRecognizer: { url, key in RecentCapturesStore.recognizeImageText(at: url, key: key) },
        syncEngine: HistoryICloudSyncEngine.shared
    )

    /// Newest first.
    @Published public private(set) var items: [CapturePayload] = []
    @Published public private(set) var starredIDs: Set<UUID> = []
    /// Text read out of screenshots by on-device Vision, for search only: never copied, replayed or sent anywhere.
    @Published public private(set) var imageTexts: [UUID: String] = [:]
    /// Monotonic version bumped on every item/pin/OCR mutation for O(1) UI search cache invalidation.
    @Published public private(set) var revision: UInt64 = 0

    public private(set) var retention: HistoryRetention = .session
    public private(set) var maxItems: Int = 50
    @Published public private(set) var encryptionEnabled: Bool = true
    @Published public private(set) var isMigratingEncryption: Bool = false
    /// True when encryption is enabled and Keychain refused the key: history lives in memory only, never written plaintext.
    @Published public private(set) var isPersistenceBlocked = false
    /// True when the latest restore recovered cleanly from `.bak` or `.wal` after an unclean shutdown / primary corruption.
    @Published public private(set) var didRecoverFromBackup = false
    @Published public private(set) var localStorageBytes: Int64 = 0
    @Published public private(set) var hasBackupCopy: Bool = false

    // iCloud Sync Observable State
    @Published public private(set) var iCloudSyncEnabled: Bool = false
    @Published public private(set) var iCloudCloudEncryptionEnabled: Bool = true
    @Published public private(set) var iCloudSyncImages: Bool = true
    @Published public private(set) var iCloudSyncState: HistoryICloudSyncState = .disabled
    private var cloudEncryptionExplicitlyOverridden = false
    private var remoteWatchToken: UUID?

    public let baseDirectory: URL
    public let tempCapturesDirectory: URL
    private let storage: HistoryStorageEngine
    private let syncEngine: HistoryICloudSyncEngine
    public var sharedSyncEngine: HistoryICloudSyncEngine { syncEngine }
    private let indexKeyProvider: () -> SymmetricKey?
    private let imageTextRecognizer: (@Sendable (URL, SymmetricKey?) -> String?)?
    private var imageTextIndexing: Task<Void, Never>?
    private var cachedIndexKey: SymmetricKey?
    /// Ephemeral fallback key used ONLY for in-memory `.session` screenshots if Keychain is temporarily denied.
    private let ephemeralSessionKey = SymmetricKey(size: .bits256)
    private var ephemeralEncryptedURLs: Set<URL> = []

    private var pinnedImageURLs: Set<URL> = []
    private var activeTopCardImageURLs: Set<URL> = []
    /// The capture whose redaction is being edited on the screenshot card. Until it is applied or cancelled, every
    /// other export path (history, menu bar, pins, iCloud sync) must refuse it: they would hand out the unredacted original.
    public var redactionEditingURL: URL?

    // Per-item sync/display metadata
    private var itemIndex: [UUID: HistoryItemIndex] = [:]
    private var indexFillID: UUID?
    private var modifiedAtByID: [UUID: Date] = [:]
    private var starredModifiedAtByID: [UUID: Date] = [:]
    private var imageHashByID: [UUID: String] = [:]
    private var fallbackImageHashByID: [UUID: String] = [:]
    private var redactedAtByID: [UUID: Date] = [:]
    private var tombstones: [UUID: Date] = [:]
    private var deviceID: String

    private var pendingCheckpoint: DispatchWorkItem?
    private var pendingSyncWork: DispatchWorkItem?
    private var activeSyncTask: Task<Void, Never>?
    private var queuedSyncAfterCurrent = false
    private var queuedForceRewrite = false
    private var expiryTimer: Timer?
    /// The on-disk index or WAL exists and is encrypted, but could not be decrypted at launch.
    /// While set, nothing may overwrite primary/backup/WAL or GC capture files.
    private var restoreFailed = false

    /// `baseDirectory` is required so tests can never point a throwaway store at the user's real history.
    /// Without `imageTextRecognizer` screenshots are not indexed for search.
    public init(
        baseDirectory: URL,
        indexKeyProvider: @escaping () -> SymmetricKey? = HistoryIndexKey.loadOrCreate,
        imageTextRecognizer: (@Sendable (URL) -> String?)? = nil,
        syncEngine: HistoryICloudSyncEngine? = nil
    ) {
        self.baseDirectory = baseDirectory
        self.tempCapturesDirectory = baseDirectory.appendingPathComponent("Captures", isDirectory: true)
        self.storage = HistoryStorageEngine(baseDirectory: baseDirectory)
        self.syncEngine = syncEngine ?? HistoryICloudSyncEngine()
        self.indexKeyProvider = indexKeyProvider
        self.imageTextRecognizer = imageTextRecognizer.map { fn in { @Sendable url, _ in fn(url) } }
        self.deviceID = Self.loadDeviceIDIfPresent(in: baseDirectory) ?? UUID().uuidString
        Self.makePrivateDirectory(tempCapturesDirectory)
    }

    /// Key-aware initializer used by `.shared` so Vision OCR reads encrypted screenshots transparently.
    public init(
        baseDirectory: URL,
        indexKeyProvider: @escaping () -> SymmetricKey? = HistoryIndexKey.loadOrCreate,
        keyAwareImageTextRecognizer: @escaping @Sendable (URL, SymmetricKey?) -> String?,
        syncEngine: HistoryICloudSyncEngine? = nil
    ) {
        self.baseDirectory = baseDirectory
        self.tempCapturesDirectory = baseDirectory.appendingPathComponent("Captures", isDirectory: true)
        self.storage = HistoryStorageEngine(baseDirectory: baseDirectory)
        self.syncEngine = syncEngine ?? HistoryICloudSyncEngine()
        self.indexKeyProvider = indexKeyProvider
        self.imageTextRecognizer = keyAwareImageTextRecognizer
        self.deviceID = Self.loadDeviceIDIfPresent(in: baseDirectory) ?? UUID().uuidString
        Self.makePrivateDirectory(tempCapturesDirectory)
    }

    // MARK: - Redaction Lock Guard

    public func isRedactionLocked(_ item: CapturePayload) -> Bool {
        guard let locked = redactionEditingURL else { return false }
        return item.imageURL == locked || item.fallbackImageURL == locked
    }

    /// Shows why and returns true when any item is mid-redaction.
    @discardableResult
    public func refuseIfRedactionLocked(_ items: [CapturePayload]) -> Bool {
        guard items.contains(where: isRedactionLocked) else { return false }
        ToastHUDController.shared.show(
            message: L("Finish or cancel redaction before exporting this screenshot", "这张截图正在编辑打码，请先应用或取消后再导出"),
            symbol: "eye.slash",
            tint: .orange,
            duration: 2.8
        )
        return true
    }

    // MARK: - Lifecycle & Policy

    /// Loads the persisted snapshot + WAL when the policy keeps history across launches, recovering from `.bak` on
    /// corruption and preserving encrypted files untouched if the Keychain is locked.
    public func restore(
        retention: HistoryRetention,
        maxItems: Int,
        encryptionEnabled: Bool = true,
        iCloudSyncEnabled: Bool = false,
        cloudEncryptionEnabled: Bool? = nil,
        iCloudSyncImages: Bool = true
    ) {
        // Turning encryption off in Settings rewrites the files at once. "Off" with encrypted files still here means that
        // settings.json was changed from outside, and following it would decrypt everything on disk.
        let encryptionEnabled = encryptionEnabled || (retention.persistsAcrossLaunch && storage.hasEncryptedData())
        self.retention = retention
        self.maxItems = maxItems
        self.encryptionEnabled = encryptionEnabled
        self.cloudEncryptionExplicitlyOverridden = (cloudEncryptionEnabled != nil)
        self.iCloudCloudEncryptionEnabled = cloudEncryptionEnabled ?? encryptionEnabled
        self.iCloudSyncEnabled = iCloudSyncEnabled && retention.persistsAcrossLaunch
        self.iCloudSyncImages = iCloudSyncImages
        self.restoreFailed = false
        self.didRecoverFromBackup = false
        self.isPersistenceBlocked = false
        self.ephemeralEncryptedURLs.removeAll()

        let key = encryptionEnabled ? indexKey() : indexKeyIfAvailableWithoutCreating()

        if retention.persistsAcrossLaunch {
            switch storage.load(key: key, targetEncryptionEnabled: encryptionEnabled) {
            case .empty:
                resetInMemoryState()
            case .loaded(let snapshot, let recovered, let replayedWAL, let needsRewrite):
                applyLoadedSnapshot(snapshot)
                didRecoverFromBackup = recovered
                if let savedDeviceID = snapshot.deviceID, !savedDeviceID.isEmpty {
                    deviceID = savedDeviceID
                }
                if recovered || replayedWAL > 0 || needsRewrite {
                    // Fold WAL / rewrite legacy or backup recovery into clean checkpoint immediately.
                    _ = checkpointSnapshotNow(overwriteBackup: false)
                }
            case .keyUnavailable:
                // Keychain still locked (login item before unlock) or denied: keep snapshot, .bak, .wal and every PNG untouched!
                resetInMemoryState()
                restoreFailed = true
                isPersistenceBlocked = true
            case .corrupted:
                resetInMemoryState()
            }
        } else {
            resetInMemoryState()
            storage.removeAllIndexFiles()
        }

        if !restoreFailed {
            removeUnreferencedFiles()
        }
        enforcePolicy()
        if retention.persistsAcrossLaunch {
            if !restoreFailed {
                _ = checkpointSnapshotNow(overwriteBackup: false)
            } else {
                isPersistenceBlocked = true
            }
        }
        rescheduleExpiryTimer()
        indexImageTexts()
        refreshStorageStatsAsync()
        configureICloudSyncWatcherAndPull(triggerImmediateSync: self.iCloudSyncEnabled)
    }

    public func applyPolicy(
        retention: HistoryRetention,
        maxItems: Int,
        encryptionEnabled: Bool? = nil,
        iCloudSyncEnabled: Bool? = nil,
        cloudEncryptionEnabled: Bool? = nil,
        iCloudSyncImages: Bool? = nil
    ) {
        let nextEncryption = encryptionEnabled ?? self.encryptionEnabled
        if cloudEncryptionEnabled != nil {
            self.cloudEncryptionExplicitlyOverridden = true
        }
        let nextCloudEncryption: Bool
        if let explicitCloud = cloudEncryptionEnabled {
            nextCloudEncryption = explicitCloud
        } else if cloudEncryptionExplicitlyOverridden {
            nextCloudEncryption = self.iCloudCloudEncryptionEnabled
        } else {
            nextCloudEncryption = nextEncryption
        }
        let nextSyncEnabled = (iCloudSyncEnabled ?? self.iCloudSyncEnabled) && retention.persistsAcrossLaunch
        let nextSyncImages = iCloudSyncImages ?? self.iCloudSyncImages

        let retentionChanged = retention != self.retention
        let limitChanged = maxItems != self.maxItems
        let encryptionChanged = nextEncryption != self.encryptionEnabled
        let cloudEncryptionChanged = nextCloudEncryption != self.iCloudCloudEncryptionEnabled
        let syncChanged = nextSyncEnabled != self.iCloudSyncEnabled || nextSyncImages != self.iCloudSyncImages || cloudEncryptionChanged

        guard retentionChanged || limitChanged || encryptionChanged || syncChanged else { return }

        let oldEncryption = self.encryptionEnabled
        self.retention = retention
        self.maxItems = maxItems
        self.iCloudCloudEncryptionEnabled = nextCloudEncryption
        self.iCloudSyncImages = nextSyncImages

        if !retention.persistsAcrossLaunch {
            // Switching back to session-only drops on-disk index/WAL/backup right away and stops iCloud sync.
            pendingCheckpoint?.cancel()
            pendingSyncWork?.cancel()
            self.iCloudSyncEnabled = false
            self.iCloudSyncState = .disabled
            stopRemoteWatcher()
            storage.removeAllIndexFiles()
        }

        var didActuallyToggleEncryption = false
        if encryptionChanged {
            if restoreFailed && !nextEncryption {
                // Never disable encryption while an encrypted store on disk is still locked!
                ToastHUDController.shared.show(
                    message: L("Keychain is locked. Cannot turn off encryption while existing history is locked.", "钥匙串未解锁，暂无法关闭加密以保护已有历史记录"),
                    symbol: "lock.fill",
                    tint: .orange,
                    duration: 3.2
                )
            } else {
                self.encryptionEnabled = nextEncryption
                didActuallyToggleEncryption = true
                if nextEncryption {
                    if indexKey() == nil {
                        isPersistenceBlocked = true
                    } else {
                        isPersistenceBlocked = false
                    }
                } else {
                    isPersistenceBlocked = false
                }
                migrateImagesEncryptionInBackground(fromEncrypted: oldEncryption, toEncrypted: self.encryptionEnabled)
            }
        }

        enforcePolicy()
        if retention.persistsAcrossLaunch {
            _ = checkpointSnapshotNow(overwriteBackup: didActuallyToggleEncryption)
        }
        rescheduleExpiryTimer()
        refreshStorageStatsAsync()

        let rewriteCloud = cloudEncryptionChanged || (!cloudEncryptionExplicitlyOverridden && didActuallyToggleEncryption)
        if self.iCloudSyncEnabled != nextSyncEnabled {
            self.iCloudSyncEnabled = nextSyncEnabled
            configureICloudSyncWatcherAndPull(triggerImmediateSync: nextSyncEnabled)
        } else if nextSyncEnabled && (rewriteCloud || syncChanged) {
            scheduleICloudSync(immediate: true, forceRewriteEncryptionMode: rewriteCloud)
        }
    }

    /// Recomputes localized display labels when the interface language changes.
    public func rebuildDisplayIndex() {
        for item in items {
            itemIndex[item.id] = HistoryItemIndex(item: item, imageText: imageTexts[item.id])
        }
        bumpRevision()
    }

    /// Expires unstarred items older than the retention window, then trims unstarred items beyond `maxItems`.
    @discardableResult
    public func enforcePolicy(now: Date = Date()) -> Bool {
        let cutoff = retention.maxAge.map { now.addingTimeInterval(-$0) }
        var keptUnstarred = 0
        var evicted: [CapturePayload] = []
        items.removeAll { item in
            if starredIDs.contains(item.id) { return false }
            if let cutoff, item.timestamp < cutoff {
                evicted.append(item)
                return true
            }
            keptUnstarred += 1
            if keptUnstarred > maxItems {
                evicted.append(item)
                return true
            }
            return false
        }
        if !evicted.isEmpty {
            for item in evicted {
                imageTexts[item.id] = nil
                itemIndex[item.id] = nil
                modifiedAtByID[item.id] = nil
                starredModifiedAtByID[item.id] = nil
                imageHashByID[item.id] = nil
                fallbackImageHashByID[item.id] = nil
                redactedAtByID[item.id] = nil
            }
            collectFiles(of: evicted)
            bumpRevision()
            scheduleCheckpoint()
            refreshStorageStatsAsync()
        }
        return !evicted.isEmpty
    }

    /// Unpinned items that switching to `retention` would delete right away, shown before the user picks it.
    public func expiringCount(under retention: HistoryRetention, now: Date = Date()) -> Int {
        guard let maxAge = retention.maxAge else { return 0 }
        let cutoff = now.addingTimeInterval(-maxAge)
        return items.filter { !starredIDs.contains($0.id) && $0.timestamp < cutoff }.count
    }

    /// Called on quit: flush snapshot + iCloud push (persistent policies) or wipe everything (session policy).
    public func prepareForTermination() {
        expiryTimer?.invalidate()
        imageTextIndexing?.cancel()
        pendingCheckpoint?.cancel()
        pendingSyncWork?.cancel()
        activeSyncTask?.cancel()
        stopRemoteWatcher()
        pinnedImageURLs.removeAll()
        activeTopCardImageURLs.removeAll()
        CaptureImageCodec.cleanupDragStagingFiles()

        if retention.persistsAcrossLaunch {
            enforcePolicy()
            persistNow()
            if !restoreFailed {
                removeUnreferencedFiles()
                if iCloudSyncEnabled, let ctx = makeSyncContext() {
                    syncEngine.pushSyncForTermination(context: ctx)
                }
            }
        } else {
            cleanupAllTempFiles()
        }
    }

    // MARK: - Image Files & Transparent Encryption

    public func makeTempImageURL(prefix: String = "capture") -> URL {
        Self.makePrivateDirectory(tempCapturesDirectory)
        return tempCapturesDirectory.appendingPathComponent("\(prefix)_\(UUID().uuidString).png")
    }

    public func saveCGImage(_ cgImage: CGImage, prefix: String = "capture") -> URL? {
        let url = makeTempImageURL(prefix: prefix)
        let key = encryptionKeyForNewImage(at: url)
        return CaptureImageCodec.writeImage(cgImage, to: url, encryptingWith: key) ? url : nil
    }

    /// Same as `saveCGImage`, with the PNG encode + AES-GCM seal off the main thread.
    public func saveCGImageInBackground(_ cgImage: CGImage, prefix: String = "capture") async -> URL? {
        let url = makeTempImageURL(prefix: prefix)
        let key = encryptionKeyForNewImage(at: url)
        let ok = await Task.detached(priority: .userInitiated) {
            CaptureImageCodec.writeImage(cgImage, to: url, encryptingWith: key)
        }.value
        return ok ? url : nil
    }

    /// Owner-only plaintext PNG writer, written to a temp name and renamed so a reader never sees half a file.
    nonisolated public static func writePNG(_ cgImage: CGImage, to url: URL) -> Bool {
        CaptureImageCodec.writeImage(cgImage, to: url, encryptingWith: nil)
    }

    /// Returns the active key for reading images belonging to this store (avoids touching Keychain for plaintext files).
    public func imageDecryptionKey(for url: URL) -> SymmetricKey? {
        if ephemeralEncryptedURLs.contains(url) { return ephemeralSessionKey }
        if !encryptionEnabled && !CaptureImageCodec.isEncryptedImage(at: url) { return nil }
        return indexKey()
    }

    /// Active encryption key of this store (nil when encryption is disabled or Keychain unavailable).
    public var activeEncryptionKey: SymmetricKey? {
        guard encryptionEnabled else { return nil }
        return indexKey()
    }

    public func loadNSImage(at url: URL) -> NSImage? {
        CaptureImageCodec.readNSImage(at: url, key: imageDecryptionKey(for: url))
    }

    public func loadPNGData(at url: URL) throws -> Data {
        try CaptureImageCodec.readPNGData(at: url, key: imageDecryptionKey(for: url))
    }

    public func makeDragItemProvider(for item: CapturePayload) -> NSItemProvider {
        guard !refuseIfRedactionLocked([item]) else { return NSItemProvider() }
        if item.primaryKind == .image, let url = item.imageURL {
            return CaptureImageCodec.makeDragItemProvider(for: url, key: imageDecryptionKey(for: url))
        }
        return NSItemProvider(object: (item.text ?? "") as NSString)
    }

    public func setActiveTopCardImageURLs(_ urls: Set<URL>) {
        let removed = activeTopCardImageURLs.subtracting(urls)
        activeTopCardImageURLs = urls
        for url in removed {
            garbageCollectIfUnreferenced(url)
        }
    }

    public func markPinned(_ url: URL) {
        pinnedImageURLs.insert(url)
    }

    public func unmarkPinned(_ url: URL) {
        pinnedImageURLs.remove(url)
        garbageCollectIfUnreferenced(url)
    }

    // MARK: - Precomputed Fast Search & Display Access

    public func indexEntry(for item: CapturePayload) -> HistoryItemIndex {
        if let cached = itemIndex[item.id] { return cached }
        let built = HistoryItemIndex(item: item, imageText: imageTexts[item.id])
        itemIndex[item.id] = built
        return built
    }

    public func matchesFoldedTokens(_ tokens: [String], for item: CapturePayload) -> Bool {
        tokens.isEmpty || HistoryItemIndex.matcher(for: tokens)(indexEntry(for: item))
    }

    // MARK: - Mutations (Immediate Background WAL + Revision Bump + Debounced Sync)

    public func record(_ payload: CapturePayload) {
        guard payload.source != .historyReplay else { return } // reopening an item is not a new capture

        // Coalesce accidental back-to-back duplicate text captures within 2.5 seconds from the same app.
        if payload.primaryKind == .text,
           let text = payload.text, !text.isEmpty,
           let first = items.first,
           first.id != payload.id,
           first.primaryKind == .text,
           first.text == text,
           first.sourceBundleID == payload.sourceBundleID,
           abs(payload.timestamp.timeIntervalSince(first.timestamp)) < 2.5 {
            return
        }

        let now = Date()
        items.removeAll(where: { $0.id == payload.id })
        items.insert(payload, at: 0)
        tombstones.removeValue(forKey: payload.id)
        modifiedAtByID[payload.id] = max(payload.timestamp, now)
        rebuildIndex(for: payload)

        // Compute image content hash off main thread if this capture has an image (for iCloud dedup).
        computeImageHashesIfNeeded(for: payload)

        let entry = makePersistedEntry(for: payload)
        let isStarred = starredIDs.contains(payload.id)

        let evicted = enforcePolicy()
        bumpRevision()

        // If item was already expired on arrival by `enforcePolicy`, don't append it to WAL.
        if items.contains(where: { $0.id == payload.id }) {
            appendWAL(.upsert(entry: entry, starred: isStarred))
        }
        if evicted {
            scheduleCheckpoint()
        }
        indexImageTexts()
        scheduleICloudSync(immediate: false)
        refreshStorageStatsAsync()
    }

    /// Commits edited OCR text back into the matching recent history record so corrections are never lost.
    public func updateText(for payloadID: UUID, newText: String) {
        guard let idx = items.firstIndex(where: { $0.id == payloadID }) else { return }
        let now = Date()
        items[idx].text = newText
        modifiedAtByID[payloadID] = now
        rebuildIndex(for: items[idx])
        bumpRevision()
        appendWAL(.updateText(id: payloadID, text: newText, modifiedAt: now))
        scheduleICloudSync(immediate: false)
    }

    public func setDetectedQRCode(_ qr: String, forImageAt url: URL) {
        let now = Date()
        var changedIDs: [UUID] = []
        for idx in items.indices where items[idx].imageURL == url {
            items[idx].detectedQRCode = qr
            let id = items[idx].id
            modifiedAtByID[id] = now
            rebuildIndex(for: items[idx])
            changedIDs.append(id)
        }
        guard !changedIDs.isEmpty else { return }
        bumpRevision()
        for id in changedIDs {
            appendWAL(.updateQR(id: id, qr: qr, modifiedAt: now))
        }
        scheduleICloudSync(immediate: false)
    }

    /// Replaces the stored image URL, re-scanned QR payload, and clears any pre-redaction OCR-derived text
    /// across ALL history records referencing the unredacted image, then immediately deletes the unredacted file if unreferenced.
    public func replaceImageAfterRedaction(
        for payloadID: UUID,
        oldImageURL: URL?,
        newImageURL: URL,
        newDetectedQRCode: String?,
        newImageSize: CGSize? = nil
    ) {
        let now = Date()
        var replacedOldURLs: Set<URL> = []
        if let oldImageURL {
            replacedOldURLs.insert(oldImageURL)
        }
        let newHash = computeHashSync(for: newImageURL)

        for idx in items.indices {
            let matchesID = items[idx].id == payloadID
            let matchesURL = oldImageURL != nil && (items[idx].imageURL == oldImageURL || items[idx].fallbackImageURL == oldImageURL)
            guard matchesID || matchesURL else { continue }
            if let existingImg = items[idx].imageURL, existingImg != newImageURL {
                replacedOldURLs.insert(existingImg)
                items[idx].imageURL = newImageURL
                imageHashByID[items[idx].id] = newHash
            }
            if let existingFallback = items[idx].fallbackImageURL,
               existingFallback != newImageURL,
               matchesID || existingFallback == oldImageURL {
                replacedOldURLs.insert(existingFallback)
                items[idx].fallbackImageURL = newImageURL
                fallbackImageHashByID[items[idx].id] = newHash
            }
            // Invalidate any previously recognized OCR text derived from the unredacted image so history replay can NEVER expose or auto-copy it!
            if items[idx].source == .brushOCR || items[idx].text != nil {
                items[idx].text = nil
                items[idx].imageURL = newImageURL
                imageHashByID[items[idx].id] = newHash
                if items[idx].source == .brushOCR {
                    items[idx].source = .brushLasso
                }
            }
            items[idx].detectedQRCode = newDetectedQRCode
            if let newImageSize { items[idx].imageSize = newImageSize }
            redactedAtByID[items[idx].id] = now
            modifiedAtByID[items[idx].id] = now
        }
        // Text read from the unredacted original goes with it; the redacted image is read again below.
        for item in items where item.imageURL == newImageURL || item.fallbackImageURL == newImageURL {
            imageTexts[item.id] = nil
            rebuildIndex(for: item)
        }
        for staleURL in replacedOldURLs where staleURL != newImageURL {
            HistoryThumbnailCache.shared.invalidate(url: staleURL)
            garbageCollectIfUnreferenced(staleURL)
        }
        HistoryThumbnailCache.shared.invalidate(url: newImageURL)
        bumpRevision()

        // Flush now AND overwrite `.bak`: the unredacted original and its OCR text must vanish from every on-disk copy!
        _ = checkpointSnapshotNow(overwriteBackup: true)
        indexImageTexts()
        scheduleICloudSync(immediate: true)
        refreshStorageStatsAsync()
    }

    public func deleteItem(id: UUID) {
        deleteItems(ids: [id])
    }

    public func deleteItems(ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        let now = Date()
        var removed: [CapturePayload] = []
        items.removeAll { item in
            guard ids.contains(item.id) else { return false }
            removed.append(item)
            return true
        }
        starredIDs.subtract(ids)
        for id in ids {
            imageTexts[id] = nil
            itemIndex[id] = nil
            modifiedAtByID[id] = nil
            starredModifiedAtByID[id] = nil
            imageHashByID[id] = nil
            fallbackImageHashByID[id] = nil
            redactedAtByID[id] = nil
            tombstones[id] = now
        }
        collectFiles(of: removed)
        bumpRevision()
        _ = checkpointSnapshotNow(overwriteBackup: true)
        scheduleICloudSync(immediate: false)
        refreshStorageStatsAsync()
    }

    /// Starred items survive both the retention window and the count limit.
    public func setStarred(_ starred: Bool, ids: Set<UUID>) {
        let valid = ids.intersection(items.map(\.id))
        guard !valid.isEmpty else { return }
        let now = Date()
        if starred {
            starredIDs.formUnion(valid)
        } else {
            starredIDs.subtract(valid)
        }
        for id in valid {
            starredModifiedAtByID[id] = now
        }
        if !starred {
            enforcePolicy()
        }
        bumpRevision()
        appendWAL(.setStarred(ids: Array(valid), starred: starred, modifiedAt: now))
        scheduleICloudSync(immediate: false)
    }

    public func isStarred(_ id: UUID) -> Bool {
        starredIDs.contains(id)
    }

    /// Clears unstarred items; pass `includeStarred` for a full wipe.
    public func clearHistory(includeStarred: Bool = false) {
        let ids = Set(items.map(\.id)).subtracting(includeStarred ? [] : starredIDs)
        deleteItems(ids: ids)
    }

    public func cleanupAllTempFiles() {
        pendingCheckpoint?.cancel()
        pendingSyncWork?.cancel()
        activeSyncTask?.cancel()
        imageTextIndexing?.cancel()
        stopRemoteWatcher()
        resetInMemoryState()
        pinnedImageURLs.removeAll()
        activeTopCardImageURLs.removeAll()
        ephemeralEncryptedURLs.removeAll()
        storage.removeAllIndexFiles()
        try? FileManager.default.removeItem(at: tempCapturesDirectory)
        CaptureImageCodec.cleanupDragStagingFiles()
        HistoryThumbnailCache.shared.invalidateAll()
        localStorageBytes = 0
        hasBackupCopy = false
    }

    // MARK: - Persistence (WAL + Atomic Checkpointing + Keychain Unlock Merge)

    private func appendWAL(_ op: HistoryWALOperation) {
        guard retention.persistsAcrossLaunch, !restoreFailed else { return }
        let encrypt = encryptionEnabled
        let key: SymmetricKey? = encrypt ? indexKey() : nil
        if encrypt && key == nil {
            isPersistenceBlocked = true
            return
        }
        let gen = storage.currentGeneration()
        storage.appendWALAsync(op, encryptionEnabled: encrypt, key: key, expectedGeneration: gen) { [weak self] ok, shouldCompact in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if !ok {
                    self.isPersistenceBlocked = true
                } else {
                    self.isPersistenceBlocked = false
                    if shouldCompact {
                        self.scheduleCheckpoint(delay: 0.25)
                    } else {
                        self.scheduleCheckpoint(delay: 15.0)
                    }
                }
            }
        }
    }

    private func scheduleCheckpoint(delay: TimeInterval = 2.0) {
        guard retention.persistsAcrossLaunch, !restoreFailed else { return }
        pendingCheckpoint?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.checkpointSnapshotAsync(overwriteBackup: false)
        }
        pendingCheckpoint = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// Synchronously flushes WAL and writes an atomic checkpoint snapshot + `.bak` (used on quit, redaction, tests).
    public func persistNow() {
        _ = checkpointSnapshotNow(overwriteBackup: false)
    }

    /// Flushes any pending async WAL frames synchronously without forcing a full snapshot rewrite (useful for WAL recovery tests).
    public func flushWALForTesting() {
        storage.flushSync()
    }

    /// Creates an on-demand clean checkpoint + backup snapshot and reports success.
    @discardableResult
    public func compactAndBackupNow() -> Bool {
        let ok = checkpointSnapshotNow(overwriteBackup: false)
        refreshStorageStatsAsync()
        return ok
    }

    private func checkpointSnapshotAsync(overwriteBackup: Bool) {
        pendingCheckpoint?.cancel()
        pendingCheckpoint = nil
        guard retention.persistsAcrossLaunch else { return }
        if restoreFailed {
            guard tryRecoverLockedRestore() else { return }
        }
        let encrypt = encryptionEnabled
        let key: SymmetricKey? = encrypt ? indexKey() : nil
        if encrypt && key == nil {
            isPersistenceBlocked = true
            return
        }
        let snapshot = buildCurrentSnapshot()
        let gen = storage.currentGeneration()
        storage.checkpoint(
            snapshot,
            encryptionEnabled: encrypt,
            key: key,
            expectedGeneration: gen,
            synchronous: false,
            overwriteBackup: overwriteBackup
        ) { [weak self] ok in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isPersistenceBlocked = !ok
                self.hasBackupCopy = self.storage.hasBackupSnapshot
                self.refreshStorageStatsAsync()
            }
        }
    }

    @discardableResult
    private func checkpointSnapshotNow(overwriteBackup: Bool) -> Bool {
        pendingCheckpoint?.cancel()
        pendingCheckpoint = nil
        guard retention.persistsAcrossLaunch else { return true }
        if restoreFailed {
            guard tryRecoverLockedRestore() else { return false }
        }
        let encrypt = encryptionEnabled
        let key: SymmetricKey? = encrypt ? indexKey() : nil
        if encrypt && key == nil {
            isPersistenceBlocked = true
            return false
        }
        // Re-encrypt any images captured while Keychain was locked before persisting their references.
        if encrypt, let key, !ephemeralEncryptedURLs.isEmpty {
            let pending = ephemeralEncryptedURLs
            for url in pending {
                if FileManager.default.fileExists(atPath: url.path) {
                    _ = CaptureImageCodec.convertFile(at: url, readKey: ephemeralSessionKey, writeKey: key)
                }
            }
            ephemeralEncryptedURLs.removeAll()
        }
        let snapshot = buildCurrentSnapshot()
        let gen = storage.currentGeneration()
        let ok = storage.checkpoint(
            snapshot,
            encryptionEnabled: encrypt,
            key: key,
            expectedGeneration: gen,
            synchronous: true,
            overwriteBackup: overwriteBackup
        )
        isPersistenceBlocked = !ok
        hasBackupCopy = storage.hasBackupSnapshot
        return ok
    }

    /// When Keychain was locked at launch (`restoreFailed == true`) and later unlocks, merge the old on-disk history
    /// back behind any new items captured during this session so ZERO data is lost!
    private func tryRecoverLockedRestore() -> Bool {
        let key = encryptionEnabled ? indexKey() : indexKeyIfAvailableWithoutCreating()
        guard case .loaded(let old, let recovered, _, _) = storage.load(key: key, targetEncryptionEnabled: encryptionEnabled) else {
            isPersistenceBlocked = true
            return false
        }
        let newIDs = Set(items.map(\.id))
        let restoredPayloads = old.entries.compactMap { $0.payload(in: tempCapturesDirectory) }.filter { !newIDs.contains($0.id) }
        let oldByID = Dictionary(uniqueKeysWithValues: old.entries.map { ($0.id, $0) })
        items += restoredPayloads
        starredIDs.formUnion(old.starredIDs.intersection(restoredPayloads.map(\.id)))
        imageTexts.merge(old.imageTexts(for: restoredPayloads)) { current, _ in current }
        for payload in restoredPayloads {
            if let entry = oldByID[payload.id] {
                modifiedAtByID[payload.id] = entry.modifiedAt
                starredModifiedAtByID[payload.id] = entry.starredModifiedAt
                imageHashByID[payload.id] = entry.imageContentHash
                fallbackImageHashByID[payload.id] = entry.fallbackImageContentHash
                redactedAtByID[payload.id] = entry.redactedAt
            }
            rebuildIndex(for: payload)
        }
        for (id, date) in old.tombstones {
            tombstones[id] = max(tombstones[id] ?? .distantPast, date)
        }
        restoreFailed = false
        isPersistenceBlocked = false
        if recovered { didRecoverFromBackup = true }
        enforcePolicy()
        bumpRevision()
        indexImageTexts()
        return true
    }

    private func buildCurrentSnapshot() -> PersistedHistorySnapshot {
        let cutoff = Date().addingTimeInterval(-HistorySyncMerger.tombstoneMaxAge)
        let activeTombstones = tombstones.filter { $0.value >= cutoff }
        return PersistedHistorySnapshot(
            schemaVersion: 2,
            entries: items.map { makePersistedEntry(for: $0) },
            starredIDs: starredIDs,
            tombstones: activeTombstones,
            deviceID: deviceID
        )
    }

    private func makePersistedEntry(for payload: CapturePayload) -> PersistedHistoryEntry {
        PersistedHistoryEntry(
            payload,
            imageText: imageTexts[payload.id],
            modifiedAt: modifiedAtByID[payload.id] ?? payload.timestamp,
            starredModifiedAt: starredModifiedAtByID[payload.id],
            imageContentHash: imageHashByID[payload.id],
            fallbackImageContentHash: fallbackImageHashByID[payload.id],
            redactedAt: redactedAtByID[payload.id]
        )
    }

    private func applyLoadedSnapshot(_ snapshot: PersistedHistorySnapshot) {
        let restored = snapshot.entries.compactMap { $0.payload(in: tempCapturesDirectory) }
        let entryMap = Dictionary(uniqueKeysWithValues: snapshot.entries.map { ($0.id, $0) })
        items = restored
        starredIDs = snapshot.starredIDs.intersection(restored.map(\.id))
        imageTexts = snapshot.imageTexts(for: restored)
        tombstones = snapshot.tombstones
        itemIndex.removeAll(keepingCapacity: true)
        modifiedAtByID.removeAll(keepingCapacity: true)
        starredModifiedAtByID.removeAll(keepingCapacity: true)
        imageHashByID.removeAll(keepingCapacity: true)
        fallbackImageHashByID.removeAll(keepingCapacity: true)
        redactedAtByID.removeAll(keepingCapacity: true)

        for payload in restored {
            if let entry = entryMap[payload.id] {
                modifiedAtByID[payload.id] = entry.modifiedAt
                starredModifiedAtByID[payload.id] = entry.starredModifiedAt
                imageHashByID[payload.id] = entry.imageContentHash
                fallbackImageHashByID[payload.id] = entry.fallbackImageContentHash
                redactedAtByID[payload.id] = entry.redactedAt
            }
        }
        fillIndexInBackground()
        bumpRevision()
    }

    /// ~120 ms for 2000 items, so not on the main thread; `indexEntry` builds any entry needed before this is done.
    private func fillIndexInBackground() {
        let fill = UUID(), items = items, texts = imageTexts
        indexFillID = fill
        Task { [weak self] in
            let built = await Task.detached(priority: .userInitiated) {
                items.map { ($0.id, HistoryItemIndex(item: $0, imageText: texts[$0.id])) }
            }.value
            guard let self, self.indexFillID == fill else { return }
            // Anything edited meanwhile already has its new entry; anything deleted must not come back.
            let present = Set(self.items.map(\.id))
            for (id, index) in built where self.itemIndex[id] == nil && present.contains(id) { self.itemIndex[id] = index }
        }
    }

    private func resetInMemoryState() {
        indexFillID = nil
        items.removeAll()
        starredIDs.removeAll()
        imageTexts.removeAll()
        itemIndex.removeAll()
        modifiedAtByID.removeAll()
        starredModifiedAtByID.removeAll()
        imageHashByID.removeAll()
        fallbackImageHashByID.removeAll()
        redactedAtByID.removeAll()
        tombstones.removeAll()
        bumpRevision()
    }

    // MARK: - Encryption Toggle Image Migration

    private func migrateImagesEncryptionInBackground(fromEncrypted: Bool, toEncrypted: Bool) {
        guard fromEncrypted != toEncrypted else { return }
        let readKey: SymmetricKey? = fromEncrypted ? indexKey() : nil
        let writeKey: SymmetricKey? = toEncrypted ? indexKey() : nil
        if toEncrypted && writeKey == nil {
            isPersistenceBlocked = true
            return
        }
        let dir = tempCapturesDirectory
        let urls = Set(items.flatMap { [$0.imageURL, $0.fallbackImageURL].compactMap { $0 } })
            .filter { $0.path.hasPrefix(dir.path) }
        guard !urls.isEmpty else { return }

        isMigratingEncryption = true
        Task.detached(priority: .utility) {
            for url in urls {
                _ = CaptureImageCodec.convertFile(at: url, readKey: readKey, writeKey: writeKey)
            }
            await MainActor.run { [weak self] in
                HistoryThumbnailCache.shared.invalidateAll()
                self?.isMigratingEncryption = false
                self?.refreshStorageStatsAsync()
            }
        }
    }

    // MARK: - iCloud Sync Integration

    public var iCloudBackend: HistoryICloudBackend? {
        if case .available(let backend) = syncEngine.resolveBackend() { return backend }
        return nil
    }

    public var iCloudRecoveryKey: String? {
        syncEngine.currentRecoveryKeyString()
    }

    public var iCloudKeyFingerprint: String? {
        syncEngine.currentKeyShortFingerprint()
    }

    public var iCloudVaultHasPassphrase: Bool {
        syncEngine.currentVaultManifest()?.hasPassphrase ?? false
    }

    public func revealICloudFolderInFinder() {
        guard let dir = iCloudBackend?.syncDirectory else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([dir])
    }

    public func syncNow(forceRewriteEncryptionMode: Bool = false) {
        guard iCloudSyncEnabled, retention.persistsAcrossLaunch else {
            iCloudSyncState = .disabled
            return
        }
        scheduleICloudSync(immediate: true, forceRewriteEncryptionMode: forceRewriteEncryptionMode)
    }

    /// Awaits a full two-way sync pass deterministically (serialized behind any in-flight sync pass).
    @discardableResult
    public func syncNowAndWait(forceRewriteEncryptionMode: Bool = false) async -> HistoryICloudSyncState {
        guard iCloudSyncEnabled, retention.persistsAcrossLaunch, !restoreFailed else {
            let state: HistoryICloudSyncState = iCloudSyncEnabled ? .error(L("Keychain is locked; sync paused", "钥匙串未解锁，暂停同步")) : .disabled
            iCloudSyncState = state
            return state
        }
        pendingSyncWork?.cancel()
        pendingSyncWork = nil
        if let inFlight = activeSyncTask {
            await inFlight.value
        }
        let task = Task { @MainActor [weak self] () -> HistoryICloudSyncState in
            guard let self else { return .disabled }
            return await self.runSyncPass(forceRewriteEncryptionMode: forceRewriteEncryptionMode)
        }
        activeSyncTask = Task { @MainActor in _ = await task.value }
        let state = await task.value
        activeSyncTask = nil
        return state
    }

    public func unlockICloudVault(secret: String) async -> Result<Void, HistoryEnvelopeError> {
        let engine = syncEngine
        let res = await Task.detached(priority: .userInitiated) {
            engine.unlockVault(secretInput: secret)
        }.value
        switch res {
        case .success:
            _ = await syncNowAndWait()
            return .success(())
        case .failure(let err):
            return .failure(err)
        }
    }

    public func setICloudSyncPassphrase(_ passphrase: String) async -> Result<Void, HistoryEnvelopeError> {
        let engine = syncEngine
        let res = await Task.detached(priority: .userInitiated) {
            engine.setSyncPassphrase(passphrase)
        }.value
        switch res {
        case .success:
            bumpRevision()
            return .success(())
        case .failure(let err):
            return .failure(err)
        }
    }

    public func resetICloudVault() async -> Result<Void, HistoryEnvelopeError> {
        let engine = syncEngine
        let enc = iCloudCloudEncryptionEnabled
        let res = await Task.detached(priority: .userInitiated) {
            engine.resetCloudVault(encryptionEnabled: enc)
        }.value
        switch res {
        case .success:
            _ = await syncNowAndWait(forceRewriteEncryptionMode: true)
            return .success(())
        case .failure(let err):
            return .failure(err)
        }
    }

    private func stopRemoteWatcher() {
        if let token = remoteWatchToken {
            syncEngine.removeRemoteChangeObserver(token)
            remoteWatchToken = nil
        }
    }

    private func configureICloudSyncWatcherAndPull(triggerImmediateSync: Bool) {
        pendingSyncWork?.cancel()
        pendingSyncWork = nil
        guard iCloudSyncEnabled, retention.persistsAcrossLaunch else {
            stopRemoteWatcher()
            iCloudSyncState = .disabled
            return
        }
        switch syncEngine.resolveBackend() {
        case .unavailable(let reason):
            stopRemoteWatcher()
            iCloudSyncState = .unavailable(reason: reason)
            return
        case .available:
            break
        }
        if remoteWatchToken == nil {
            remoteWatchToken = syncEngine.addRemoteChangeObserver { [weak self] in
                Task { @MainActor [weak self] in
                    self?.scheduleICloudSync(immediate: false)
                }
            }
        }
        if triggerImmediateSync {
            scheduleICloudSync(immediate: true)
        }
    }

    private func scheduleICloudSync(immediate: Bool, forceRewriteEncryptionMode: Bool = false) {
        guard iCloudSyncEnabled, retention.persistsAcrossLaunch, !restoreFailed else { return }
        if activeSyncTask != nil {
            queuedSyncAfterCurrent = true
            if forceRewriteEncryptionMode { queuedForceRewrite = true }
            return
        }
        pendingSyncWork?.cancel()
        if immediate {
            pendingSyncWork = nil
            activeSyncTask = Task { @MainActor [weak self] in
                guard let self else { return }
                _ = await self.runSyncPass(forceRewriteEncryptionMode: forceRewriteEncryptionMode)
                self.activeSyncTask = nil
                if self.queuedSyncAfterCurrent {
                    let nextForce = self.queuedForceRewrite
                    self.queuedSyncAfterCurrent = false
                    self.queuedForceRewrite = false
                    self.scheduleICloudSync(immediate: true, forceRewriteEncryptionMode: nextForce)
                }
            }
        } else {
            let work = DispatchWorkItem { [weak self] in
                self?.scheduleICloudSync(immediate: true, forceRewriteEncryptionMode: forceRewriteEncryptionMode)
            }
            pendingSyncWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: work)
        }
    }

    private func runSyncPass(forceRewriteEncryptionMode: Bool) async -> HistoryICloudSyncState {
        guard let ctx = makeSyncContext() else {
            iCloudSyncState = .disabled
            return .disabled
        }
        iCloudSyncState = .syncing
        let snapshotRevision = revision
        let result = await syncEngine.performSync(context: ctx, forceRewriteEncryptionMode: forceRewriteEncryptionMode)
        guard iCloudSyncEnabled else {
            iCloudSyncState = .disabled
            return .disabled
        }
        if let plan = result.plan, plan.didChangeLocal {
            // The plan replaces the whole history. Something captured, edited or deleted during the pass isn't in it and
            // would be lost, file included: merge again from the history as it is now.
            guard revision == snapshotRevision else { return await runSyncPass(forceRewriteEncryptionMode: false) }
            applyMergedSyncPlan(plan)
        }
        iCloudSyncState = result.state
        refreshStorageStatsAsync()
        return result.state
    }

    private func makeSyncContext() -> HistorySyncSnapshotContext? {
        guard iCloudSyncEnabled, retention.persistsAcrossLaunch, !restoreFailed else { return nil }
        persistDeviceIDIfNeeded()
        var lockedFiles: Set<String> = []
        if let locked = redactionEditingURL {
            lockedFiles.insert(locked.lastPathComponent)
        }
        return HistorySyncSnapshotContext(
            snapshot: buildCurrentSnapshot(),
            retention: retention,
            maxItems: maxItems,
            encryptionEnabled: encryptionEnabled,
            cloudEncryptionEnabled: iCloudCloudEncryptionEnabled,
            syncImages: iCloudSyncImages,
            localEncryptionKey: encryptionEnabled ? indexKey() : nil,
            capturesDirectory: tempCapturesDirectory,
            lockedImageFiles: lockedFiles,
            deviceID: deviceID
        )
    }

    private func applyMergedSyncPlan(_ plan: HistorySyncMergePlan) {
        let previousURLs = Set(items.flatMap { [$0.imageURL, $0.fallbackImageURL].compactMap { $0 } })
        let snapshot = PersistedHistorySnapshot(
            schemaVersion: 2,
            entries: plan.mergedEntries,
            starredIDs: plan.mergedStarredIDs,
            tombstones: plan.mergedTombstones,
            deviceID: deviceID
        )
        applyLoadedSnapshot(snapshot)
        let currentURLs = Set(items.flatMap { [$0.imageURL, $0.fallbackImageURL].compactMap { $0 } })
        for removedURL in previousURLs.subtracting(currentURLs) {
            HistoryThumbnailCache.shared.invalidate(url: removedURL)
            garbageCollectIfUnreferenced(removedURL)
        }
        _ = checkpointSnapshotNow(overwriteBackup: false)
        indexImageTexts()
    }

    // MARK: - Key Management & Helpers

    private func indexKey() -> SymmetricKey? {
        if cachedIndexKey == nil { cachedIndexKey = indexKeyProvider() }
        return cachedIndexKey
    }

    private func indexKeyIfAvailableWithoutCreating() -> SymmetricKey? {
        cachedIndexKey ?? indexKeyProvider()
    }

    private func encryptionKeyForNewImage(at url: URL) -> SymmetricKey? {
        guard encryptionEnabled else { return nil }
        if let key = indexKey() { return key }
        // Keychain temporarily refused: still never write plaintext when encryption is ON.
        ephemeralEncryptedURLs.insert(url)
        return ephemeralSessionKey
    }

    private func rebuildIndex(for item: CapturePayload) {
        itemIndex[item.id] = HistoryItemIndex(item: item, imageText: imageTexts[item.id])
    }

    private func bumpRevision() {
        revision &+= 1
    }

    private func computeImageHashesIfNeeded(for payload: CapturePayload) {
        let id = payload.id
        let imgURL = payload.imageURL
        let fbURL = payload.fallbackImageURL
        guard imgURL != nil || fbURL != nil else { return }
        let imgKey = imgURL.flatMap { imageDecryptionKey(for: $0) }
        let fbKey = fbURL.flatMap { imageDecryptionKey(for: $0) }
        Task.detached(priority: .utility) {
            let imgHash = imgURL.flatMap { url -> String? in
                guard let png = try? CaptureImageCodec.readPNGData(at: url, key: imgKey) else { return nil }
                return HistorySyncCrypto.sha256Hex(png)
            }
            let fbHash = fbURL.flatMap { url -> String? in
                guard let png = try? CaptureImageCodec.readPNGData(at: url, key: fbKey) else { return nil }
                return HistorySyncCrypto.sha256Hex(png)
            }
            await MainActor.run { [weak self] in
                guard let self, self.items.contains(where: { $0.id == id }) else { return }
                if let imgHash { self.imageHashByID[id] = imgHash }
                if let fbHash { self.fallbackImageHashByID[id] = fbHash }
            }
        }
    }

    private func computeHashSync(for url: URL) -> String? {
        guard let png = try? CaptureImageCodec.readPNGData(at: url, key: imageDecryptionKey(for: url)) else { return nil }
        return HistorySyncCrypto.sha256Hex(png)
    }

    private func refreshStorageStatsAsync() {
        let engine = storage
        let captures = tempCapturesDirectory
        Task.detached(priority: .utility) {
            let bytes = engine.computeLocalStorageBytes(capturesDirectory: captures)
            let hasBak = engine.hasBackupSnapshot
            await MainActor.run { [weak self] in
                self?.localStorageBytes = bytes
                self?.hasBackupCopy = hasBak
            }
        }
    }

    private func rescheduleExpiryTimer() {
        expiryTimer?.invalidate()
        expiryTimer = nil
        guard retention.maxAge != nil else { return }
        expiryTimer = Timer.scheduledTimer(withTimeInterval: 600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { () -> Void in
                self?.enforcePolicy()
            }
        }
    }

    // MARK: - Text Inside Screenshots (search)

    /// Reads the text in screenshots not read yet, newest first and one at a time, off the main thread.
    public func indexImageTexts() {
        guard let recognize = imageTextRecognizer, imageTextIndexing == nil else { return }
        imageTextIndexing = Task { [weak self] in
            while !Task.isCancelled, let self,
                  let next = self.items.first(where: { $0.primaryKind == .image && $0.imageURL != nil && self.imageTexts[$0.id] == nil }),
                  let url = next.imageURL {
                let key = self.imageDecryptionKey(for: url)
                let text = await Task.detached(priority: .utility) { recognize(url, key) }.value
                // A redaction or delete meanwhile swapped or removed the file: keep only text read from the current one.
                guard !Task.isCancelled,
                      let current = self.items.first(where: { $0.id == next.id && $0.imageURL == url }) else { continue }
                let resolvedText = text ?? ""
                self.imageTexts[next.id] = resolvedText // "" = read, nothing found: never retried in a loop
                self.rebuildIndex(for: current)
                self.bumpRevision()
                let now = Date()
                self.modifiedAtByID[next.id] = max(self.modifiedAtByID[next.id] ?? current.timestamp, now)
                self.appendWAL(.updateImageText(id: next.id, imageText: resolvedText, modifiedAt: now))
                self.scheduleICloudSync(immediate: false)
            }
            self?.imageTextIndexing = nil
        }
    }

    /// On-device Vision only: screenshots are never sent to a cloud OCR provider just to be searchable.
    nonisolated public static func recognizeImageText(at url: URL, key: SymmetricKey? = nil) -> String? {
        guard let image = CaptureImageCodec.readCGImage(at: url, key: key) else { return nil }
        return try? VisionOCRService.recognizeAllText(in: image)
    }

    // MARK: - File Garbage Collection

    private func collectFiles(of removed: [CapturePayload]) {
        for item in removed {
            if let img = item.imageURL {
                HistoryThumbnailCache.shared.invalidate(url: img)
                garbageCollectIfUnreferenced(img)
            }
            if let fallback = item.fallbackImageURL {
                HistoryThumbnailCache.shared.invalidate(url: fallback)
                garbageCollectIfUnreferenced(fallback)
            }
        }
    }

    private func removeUnreferencedFiles() {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: tempCapturesDirectory, includingPropertiesForKeys: nil) else { return }
        let referenced = Set(
            items.flatMap { [$0.imageURL, $0.fallbackImageURL] }.compactMap { $0?.lastPathComponent }
            + pinnedImageURLs.map(\.lastPathComponent)
            + activeTopCardImageURLs.map(\.lastPathComponent)
        )
        for file in files where !referenced.contains(file.lastPathComponent) {
            try? fm.removeItem(at: file)
        }
    }

    private func garbageCollectIfUnreferenced(_ url: URL) {
        guard url.path.hasPrefix(tempCapturesDirectory.path) else { return }
        if activeTopCardImageURLs.contains(url) { return }
        if pinnedImageURLs.contains(url) { return }
        let referencedInHistory = items.contains { $0.imageURL == url || $0.fallbackImageURL == url }
        if !referencedInHistory {
            ephemeralEncryptedURLs.remove(url)
            try? FileManager.default.removeItem(at: url)
        }
    }

    private static func makePrivateDirectory(_ url: URL) {
        try? FileManager.default.createDirectory(
            at: url,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
    }

    private static func loadDeviceIDIfPresent(in baseDirectory: URL) -> String? {
        let file = baseDirectory.appendingPathComponent(".device_id")
        guard let existing = try? String(contentsOf: file, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !existing.isEmpty else {
            return nil
        }
        return existing
    }

    private func persistDeviceIDIfNeeded() {
        let file = baseDirectory.appendingPathComponent(".device_id")
        if !FileManager.default.fileExists(atPath: file.path) {
            _ = CaptureImageCodec.writeAtomicPrivateFile(Data(deviceID.utf8), to: file)
        }
    }
}
