import Foundation
import CryptoKit
import CoreGraphics

// MARK: - iCloud Sync State & Vault Manifest

public enum HistoryICloudSyncState: Equatable, Sendable {
    case disabled
    case unavailable(reason: String)
    case downloading
    case needsUnlock(vaultFingerprint: String, hasPassphrase: Bool)
    case encryptionModeMismatch(cloudIsEncrypted: Bool)
    case incompatibleVersion(remoteVersion: Int)
    case syncing
    case synced(lastSyncedAt: Date, remoteItemCount: Int)
    case error(String)

    public var shortLabel: String {
        switch self {
        case .disabled: return L("Off", "未开启")
        case .unavailable: return L("iCloud Unavailable", "iCloud 不可用")
        case .downloading: return L("Downloading from iCloud…", "等待 iCloud 下载…")
        case .needsUnlock: return L("Waiting for Sync Key", "等待同步密钥")
        case .encryptionModeMismatch: return L("Encryption Mismatch", "加密模式不一致")
        case .incompatibleVersion(let v): return L("Update Required (v\(v))", "需升级版本 (v\(v))")
        case .syncing: return L("Syncing…", "正在同步…")
        case .synced(let date, _): return L("Synced · \(Self.relativeSyncTime(date))", "已同步 · \(Self.relativeSyncTime(date))")
        case .error: return L("Sync Error", "同步异常")
        }
    }

    private static func relativeSyncTime(_ date: Date) -> String {
        let elapsed = Date().timeIntervalSince(date)
        if elapsed < 45 { return L("Just now", "刚刚") }
        if elapsed < 3600 {
            let mins = max(1, Int(elapsed / 60))
            return L("\(mins) min ago", "\(mins) 分钟前")
        }
        return date.formatted(date: .omitted, time: .shortened)
    }
}

public enum HistoryICloudBackend: Equatable, Sendable {
    case ubiquityContainer(URL)
    case icloudDrive(URL)
    case customDirectory(URL)

    public var syncDirectory: URL {
        switch self {
        case .ubiquityContainer(let u), .icloudDrive(let u), .customDirectory(let u):
            return u
        }
    }

    public var displayName: String {
        switch self {
        case .ubiquityContainer: return L("iCloud App Container", "iCloud 专属容器")
        case .icloudDrive: return L("iCloud Drive", "iCloud 云盘")
        case .customDirectory: return L("Custom Sync Folder", "自定义同步目录")
        }
    }
}

public struct HistoryCloudVaultManifest: Codable, Sendable, Equatable {
    public static let supportedSchemaVersion = 1

    public var schemaVersion: Int
    public var vaultID: UUID
    public var encryptionEnabled: Bool
    /// Non-secret 16-hex-char fingerprint of the 256-bit DEK when encrypted.
    public var keyFingerprint: String?
    /// PBKDF2-HMAC-SHA256 wrapped DEK when the user sets a custom sync passphrase.
    public var wrappedDEK: Data?
    public var kdfSalt: Data?
    public var kdfIterations: UInt32?
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        schemaVersion: Int = 1,
        vaultID: UUID = UUID(),
        encryptionEnabled: Bool,
        keyFingerprint: String? = nil,
        wrappedDEK: Data? = nil,
        kdfSalt: Data? = nil,
        kdfIterations: UInt32? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.schemaVersion = schemaVersion
        self.vaultID = vaultID
        self.encryptionEnabled = encryptionEnabled
        self.keyFingerprint = keyFingerprint
        self.wrappedDEK = wrappedDEK
        self.kdfSalt = kdfSalt
        self.kdfIterations = kdfIterations
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public var hasPassphrase: Bool {
        wrappedDEK != nil && kdfSalt != nil && (kdfIterations ?? 0) >= 10_000
    }
}

/// Per-item sync record stored at `items/<uuid>.record` (individually conflict-free!).
public struct CloudHistoryRecord: Codable, Sendable, Equatable {
    public var entry: PersistedHistoryEntry
    public var isStarred: Bool
    public var starredModifiedAt: Date
    public var originDeviceID: String

    public init(entry: PersistedHistoryEntry, isStarred: Bool, starredModifiedAt: Date, originDeviceID: String) {
        self.entry = entry
        self.isStarred = isStarred
        self.starredModifiedAt = starredModifiedAt
        self.originDeviceID = originDeviceID
    }
}

/// Per-device deletion tombstones stored at `tombstones/<deviceID>.tombstones`.
public struct CloudTombstoneFile: Codable, Sendable, Equatable {
    public var deviceID: String
    public var updatedAt: Date
    public var tombstones: [UUID: Date]
}

// MARK: - Conflict-Free Merge Planner (Pure, Deterministic, Unit-Testable)

public struct HistorySyncMergePlan: Sendable {
    public var mergedEntries: [PersistedHistoryEntry]
    public var mergedStarredIDs: Set<UUID>
    public var mergedTombstones: [UUID: Date]
    public var recordsToUpload: [CloudHistoryRecord]
    public var remoteIDsToDelete: Set<UUID>
    public var didChangeLocal: Bool
    /// `didChangeLocal` for a reason other than new remote entries: one already here was edited, starred, deleted or evicted.
    var changedExisting: Bool
    /// Remote entries that were added or updated locally and may need image blobs downloaded.
    public var entriesNeedingLocalBlobs: [PersistedHistoryEntry]
}

public enum HistorySyncMerger {
    /// Tombstones older than 60 days are pruned to keep sync metadata tiny.
    public static let tombstoneMaxAge: TimeInterval = 60 * 86_400

    public static func planMerge(
        localSnapshot: PersistedHistorySnapshot,
        remoteRecords: [UUID: CloudHistoryRecord],
        remoteTombstones: [UUID: Date],
        deviceID: String,
        retention: HistoryRetention,
        maxItems: Int,
        lockedImageFiles: Set<String> = [],
        now: Date = Date()
    ) -> HistorySyncMergePlan {
        // 1. Merge tombstones (latest deletion time wins; prune expired tombstones).
        let tombstoneCutoff = now.addingTimeInterval(-tombstoneMaxAge)
        var mergedTombstones: [UUID: Date] = [:]
        for (id, date) in localSnapshot.tombstones where date >= tombstoneCutoff {
            mergedTombstones[id] = max(mergedTombstones[id] ?? .distantPast, date)
        }
        for (id, date) in remoteTombstones where date >= tombstoneCutoff {
            mergedTombstones[id] = max(mergedTombstones[id] ?? .distantPast, date)
        }

        let localByID = Dictionary(uniqueKeysWithValues: localSnapshot.entries.map { ($0.id, $0) })
        let allIDs = Set(localByID.keys).union(remoteRecords.keys)
        let retentionCutoff = retention.maxAge.map { now.addingTimeInterval(-$0) }

        var mergedEntries: [PersistedHistoryEntry] = []
        var mergedStarred: Set<UUID> = []
        var recordsToUpload: [CloudHistoryRecord] = []
        var remoteIDsToDelete: Set<UUID> = []
        var entriesNeedingLocalBlobs: [PersistedHistoryEntry] = []
        var didChangeLocal = false

        for id in allIDs {
            let localEntry = localByID[id]
            let remoteRec = remoteRecords[id]
            let deletedAt = mergedTombstones[id]

            // Deletion dominates unless an entry was modified strictly after the tombstone.
            let latestMod = max(localEntry?.modifiedAt ?? .distantPast, remoteRec?.entry.modifiedAt ?? .distantPast)
            if let deletedAt, deletedAt >= latestMod {
                if localEntry != nil { didChangeLocal = true }
                if remoteRec != nil { remoteIDsToDelete.insert(id) }
                continue
            }

            switch (localEntry, remoteRec) {
            case (let local?, nil):
                // Local-only item: keep locally and schedule upload (skip if currently mid-redaction!).
                let isLocked = local.imageFile.map { lockedImageFiles.contains($0) } == true
                    || local.fallbackImageFile.map { lockedImageFiles.contains($0) } == true
                let isStarred = localSnapshot.starredIDs.contains(id)
                mergedEntries.append(local)
                if isStarred { mergedStarred.insert(id) }
                if !isLocked {
                    recordsToUpload.append(CloudHistoryRecord(
                        entry: local,
                        isStarred: isStarred,
                        starredModifiedAt: local.starredModifiedAt ?? local.timestamp,
                        originDeviceID: deviceID
                    ))
                }

            case (nil, let remote?):
                // Remote-only item: skip if already expired under this Mac's retention window (unless starred).
                if !remote.isStarred, let cutoff = retentionCutoff, remote.entry.timestamp < cutoff {
                    continue
                }
                mergedEntries.append(remote.entry)
                if remote.isStarred { mergedStarred.insert(id) }
                if remote.entry.imageContentHash != nil || remote.entry.fallbackImageContentHash != nil {
                    entriesNeedingLocalBlobs.append(remote.entry)
                }
                // Not a change yet: with more in the cloud than this Mac keeps, the cap below drops it again.

            case (let local?, let remote?):
                // Both exist: conflict-free field-level merge (redaction always dominates unredacted!).
                let localStarred = localSnapshot.starredIDs.contains(id)
                let localStarredAt = local.starredModifiedAt ?? local.timestamp
                let winnerStarred: Bool
                let winnerStarredAt: Date
                if remote.starredModifiedAt > localStarredAt {
                    winnerStarred = remote.isStarred
                    winnerStarredAt = remote.starredModifiedAt
                } else if localStarredAt > remote.starredModifiedAt {
                    winnerStarred = localStarred
                    winnerStarredAt = localStarredAt
                } else {
                    winnerStarred = localStarred || remote.isStarred
                    winnerStarredAt = localStarredAt
                }

                var winnerEntry = mergeEntryContent(local: local, remote: remote.entry)
                winnerEntry.starredModifiedAt = winnerStarredAt

                if winnerEntry != local || winnerStarred != localStarred {
                    didChangeLocal = true
                    if winnerEntry.imageContentHash != local.imageContentHash
                        || winnerEntry.fallbackImageContentHash != local.fallbackImageContentHash {
                        entriesNeedingLocalBlobs.append(winnerEntry)
                    }
                }

                let isLocked = local.imageFile.map { lockedImageFiles.contains($0) } == true
                    || local.fallbackImageFile.map { lockedImageFiles.contains($0) } == true
                if !isLocked && (winnerEntry != remote.entry || winnerStarred != remote.isStarred) {
                    recordsToUpload.append(CloudHistoryRecord(
                        entry: winnerEntry,
                        isStarred: winnerStarred,
                        starredModifiedAt: winnerStarredAt,
                        originDeviceID: deviceID
                    ))
                }

                mergedEntries.append(winnerEntry)
                if winnerStarred { mergedStarred.insert(id) }

            case (nil, nil):
                break
            }
        }

        // Sort newest-first deterministically.
        mergedEntries.sort {
            if $0.timestamp != $1.timestamp { return $0.timestamp > $1.timestamp }
            return $0.id.uuidString < $1.id.uuidString
        }

        // Enforce local retention count/age cap (starred items are always exempt).
        var keptUnstarred = 0
        var finalEntries: [PersistedHistoryEntry] = []
        for entry in mergedEntries {
            if mergedStarred.contains(entry.id) {
                finalEntries.append(entry)
                continue
            }
            if let cutoff = retentionCutoff, entry.timestamp < cutoff {
                if localByID[entry.id] != nil { didChangeLocal = true }
                continue
            }
            keptUnstarred += 1
            if keptUnstarred <= maxItems {
                finalEntries.append(entry)
            } else if localByID[entry.id] != nil {
                didChangeLocal = true
            }
        }

        let keptIDs = Set(finalEntries.map(\.id))
        mergedStarred.formIntersection(keptIDs)
        entriesNeedingLocalBlobs.removeAll { !keptIDs.contains($0.id) }

        if mergedTombstones != localSnapshot.tombstones { didChangeLocal = true }
        let changedExisting = didChangeLocal
        if finalEntries.map(\.id) != localSnapshot.entries.map(\.id) { didChangeLocal = true }

        return HistorySyncMergePlan(
            mergedEntries: finalEntries,
            mergedStarredIDs: mergedStarred,
            mergedTombstones: mergedTombstones,
            recordsToUpload: recordsToUpload,
            remoteIDsToDelete: remoteIDsToDelete,
            didChangeLocal: didChangeLocal,
            changedExisting: changedExisting,
            entriesNeedingLocalBlobs: entriesNeedingLocalBlobs
        )
    }

    public static func mergeCloudRecords(_ a: CloudHistoryRecord, _ b: CloudHistoryRecord) -> CloudHistoryRecord {
        let winnerEntry = mergeEntryContent(local: a.entry, remote: b.entry)
        let winnerStarred: Bool
        let winnerStarredAt: Date
        if b.starredModifiedAt > a.starredModifiedAt {
            winnerStarred = b.isStarred
            winnerStarredAt = b.starredModifiedAt
        } else if a.starredModifiedAt > b.starredModifiedAt {
            winnerStarred = a.isStarred
            winnerStarredAt = a.starredModifiedAt
        } else {
            winnerStarred = a.isStarred || b.isStarred
            winnerStarredAt = a.starredModifiedAt
        }
        var finalEntry = winnerEntry
        finalEntry.starredModifiedAt = winnerStarredAt
        return CloudHistoryRecord(
            entry: finalEntry,
            isStarred: winnerStarred,
            starredModifiedAt: winnerStarredAt,
            originDeviceID: a.originDeviceID <= b.originDeviceID ? a.originDeviceID : b.originDeviceID
        )
    }

    private static func mergeEntryContent(
        local: PersistedHistoryEntry,
        remote: PersistedHistoryEntry
    ) -> PersistedHistoryEntry {
        // Redaction ALWAYS strictly dominates unredacted copies (AGENTS.md rule 6).
        switch (local.redactedAt, remote.redactedAt) {
        case (let lRed?, nil):
            var winner = local
            winner.modifiedAt = max(local.modifiedAt, remote.modifiedAt, lRed)
            return winner
        case (nil, let rRed?):
            var winner = remote
            winner.modifiedAt = max(local.modifiedAt, remote.modifiedAt, rRed)
            return winner
        case (let lRed?, let rRed?):
            if lRed != rRed {
                return lRed > rRed ? local : remote
            }
        case (nil, nil):
            break
        }

        var winner: PersistedHistoryEntry
        let other: PersistedHistoryEntry
        if remote.modifiedAt > local.modifiedAt {
            winner = remote
            other = local
        } else if local.modifiedAt > remote.modifiedAt {
            winner = local
            other = remote
        } else {
            // Deterministic tie-breaker: preserve richer metadata (e.g. OCR text or QR code).
            let remoteScore = (remote.imageText?.isEmpty == false ? 2 : 0) + (remote.detectedQRCode != nil ? 1 : 0)
            let localScore = (local.imageText?.isEmpty == false ? 2 : 0) + (local.detectedQRCode != nil ? 1 : 0)
            if remoteScore > localScore {
                winner = remote
                other = local
            } else {
                winner = local
                other = remote
            }
        }

        // Preserve already-computed screenshot search text when both sides share the exact same image content hash.
        if winner.imageText == nil,
           let otherImgText = other.imageText,
           winner.imageContentHash != nil,
           winner.imageContentHash == other.imageContentHash,
           winner.redactedAt == nil {
            winner.imageText = otherImgText
        }
        if winner.detectedQRCode == nil,
           let otherQR = other.detectedQRCode,
           winner.imageContentHash != nil,
           winner.imageContentHash == other.imageContentHash,
           winner.redactedAt == nil {
            winner.detectedQRCode = otherQR
        }
        // Keep local file name mapping if both sides reference the same content hash.
        if winner.imageContentHash != nil, winner.imageContentHash == local.imageContentHash, let localFile = local.imageFile {
            winner.imageFile = localFile
        }
        if winner.fallbackImageContentHash != nil, winner.fallbackImageContentHash == local.fallbackImageContentHash, let localFallback = local.fallbackImageFile {
            winner.fallbackImageFile = localFallback
        }
        return winner
    }
}

// MARK: - iCloud Sync Engine (iCloud Drive + Ubiquity Container + Coordinated Watchers)

public struct HistorySyncSnapshotContext: Sendable {
    public let snapshot: PersistedHistorySnapshot
    public let retention: HistoryRetention
    public let maxItems: Int
    /// Whether local `Captures/*.png` files are encrypted on disk.
    public let encryptionEnabled: Bool
    /// Whether the cloud sync vault is E2EE encrypted (defaults to `encryptionEnabled`).
    public let cloudEncryptionEnabled: Bool
    public let syncImages: Bool
    public let localEncryptionKey: SymmetricKey?
    public let capturesDirectory: URL
    public let lockedImageFiles: Set<String>
    public let deviceID: String

    public init(
        snapshot: PersistedHistorySnapshot,
        retention: HistoryRetention,
        maxItems: Int,
        encryptionEnabled: Bool,
        cloudEncryptionEnabled: Bool? = nil,
        syncImages: Bool,
        localEncryptionKey: SymmetricKey?,
        capturesDirectory: URL,
        lockedImageFiles: Set<String>,
        deviceID: String
    ) {
        self.snapshot = snapshot
        self.retention = retention
        self.maxItems = maxItems
        self.encryptionEnabled = encryptionEnabled
        self.cloudEncryptionEnabled = cloudEncryptionEnabled ?? encryptionEnabled
        self.syncImages = syncImages
        self.localEncryptionKey = localEncryptionKey
        self.capturesDirectory = capturesDirectory
        self.lockedImageFiles = lockedImageFiles
        self.deviceID = deviceID
    }
}

public enum RemoteFileReadStatus: Sendable {
    /// Confirmed absent: neither the file nor an evicted `.name.icloud` placeholder exists.
    case absent
    /// Evicted `.name.icloud` placeholder exists or ubiquitous download is in progress: NEVER overwrite!
    case pendingDownload
    /// File exists on disk and was read cleanly.
    case data(Data)
    /// File exists on disk, not downloading, but could not be read or exceeded safety size limit: NEVER overwrite!
    case unreadable(String)
}

public enum VaultSyncAccess: Sendable {
    case ready(backend: HistoryICloudBackend, manifest: HistoryCloudVaultManifest, cloudKey: SymmetricKey?, rewriteAllRemote: Bool)
    case unavailable(String)
    case downloading
    case needsUnlock(vaultFingerprint: String, hasPassphrase: Bool)
    case encryptionModeMismatch(cloudIsEncrypted: Bool)
    case incompatibleVersion(remoteVersion: Int)
    case error(String)
}

public struct HistorySyncPullResult: Sendable {
    public let state: HistoryICloudSyncState
    public let plan: HistorySyncMergePlan?
    public let activeDEK: SymmetricKey?
    public let vaultManifest: HistoryCloudVaultManifest?
}

public final class HistoryICloudSyncEngine: @unchecked Sendable {
    public static let shared = HistoryICloudSyncEngine()
    public static let ubiquityContainerIdentifier = "iCloud.com.popallinone.app"
    public static let maxSyncedImageBytes = 16 * 1024 * 1024 // 16 MB safety cap per image
    public static let maxConfigFileBytes = 16 * 1024 * 1024  // 16 MB safety cap per config section
    public static let maxManifestBytes = 2 * 1024 * 1024     // 2 MB safety cap for vault.json

    private let customSyncDirectory: URL?
    private let syncKeyLoader: @Sendable () -> SymmetricKey?
    private let syncKeySaver: @Sendable (SymmetricKey) -> Bool
    private let iCloudKeyLoader: @Sendable (_ fingerprint: String) -> SymmetricKey?
    private let syncKeyDeleter: @Sendable () -> Void

    private let syncQueue = DispatchQueue(label: "com.popallinone.history.icloud.sync", qos: .utility)
    private let lock = NSLock()
    private var watchSources: [DispatchSourceFileSystemObject] = []
    private var watchFDs: [Int32] = []
    private var pollTimer: DispatchSourceTimer?
    private var cachedDEK: SymmetricKey?
    private var cachedManifest: HistoryCloudVaultManifest?
    private var remoteChangeObservers: [UUID: @Sendable () -> Void] = [:]
    private var legacyWatchToken: UUID?

    /// What `stat` says about a file. iCloud and this app both replace files whole, so an equal stamp means equal content.
    private struct FileStamp: Equatable {
        let inode: UInt64, size: Int64, modified: [Int], changed: [Int]

        init?(_ url: URL) {
            var st = stat()
            guard lstat(url.path, &st) == 0 else { return nil }
            inode = st.st_ino
            size = st.st_size
            modified = [st.st_mtimespec.tv_sec, st.st_mtimespec.tv_nsec]
            changed = [st.st_ctimespec.tv_sec, st.st_ctimespec.tv_nsec]
        }
    }

    /// Records decoded by earlier passes, by file name: a coordinated read costs ~600 µs per file, and a pass runs at
    /// least every 25 s over everything ever synced. Memory only; used on `syncQueue` only.
    private var recordCache: [String: (stamp: FileStamp, record: CloudHistoryRecord)] = [:]
    /// Folder and key the cache was filled with; another vault or key starts over.
    private var recordCacheScope = ""

    public enum BackendResolution: Sendable {
        case available(HistoryICloudBackend)
        case unavailable(String)
    }

    public init(
        customSyncDirectory: URL? = nil,
        syncKeyLoader: @escaping @Sendable () -> SymmetricKey? = { HistorySyncKeychain.load() },
        syncKeySaver: @escaping @Sendable (SymmetricKey) -> Bool = { HistorySyncKeychain.save($0) },
        syncKeyDeleter: @escaping @Sendable () -> Void = { HistorySyncKeychain.delete() },
        iCloudKeyLoader: @escaping @Sendable (_ fingerprint: String) -> SymmetricKey? = { HistorySyncKeychain.loadFromICloud(fingerprint: $0) }
    ) {
        self.customSyncDirectory = customSyncDirectory
        self.syncKeyLoader = syncKeyLoader
        self.syncKeySaver = syncKeySaver
        self.syncKeyDeleter = syncKeyDeleter
        self.iCloudKeyLoader = iCloudKeyLoader
    }

    deinit {
        stopWatching()
    }

    // MARK: - Backend Discovery

    /// Resolves the best available iCloud backend:
    /// 1) Injected test directory (for deterministic tests)
    /// 2) Private iCloud Ubiquity Container (when built with Xcode iCloud entitlements)
    /// 3) macOS iCloud Drive (`~/Library/Mobile Documents/com~apple~CloudDocs/PopAllInOne/CloudSync`,
    ///    automatically keeping `HistorySync` when an existing pre-upgrade vault already lives there)
    public func resolveBackend() -> BackendResolution {
        if let custom = customSyncDirectory {
            return .available(.customDirectory(custom))
        }
        let fm = FileManager.default
        if let containerURL = fm.url(forUbiquityContainerIdentifier: Self.ubiquityContainerIdentifier) {
            let docsDir = containerURL.appendingPathComponent("Documents", isDirectory: true)
            let syncDir = Self.preferredSyncSubdirectory(in: docsDir)
            return .available(.ubiquityContainer(syncDir))
        }
        let cloudDocs = fm.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
        var isDir: ObjCBool = false
        let exists = fm.fileExists(atPath: cloudDocs.path, isDirectory: &isDir)
        guard fm.ubiquityIdentityToken != nil || exists else {
            return .unavailable(L(
                "No signed-in iCloud account detected. Enable iCloud Drive in System Settings › Apple Account › iCloud.",
                "未检测到已登录的 iCloud 账户，请在「系统设置 › Apple 账户 › iCloud」开启 iCloud 云盘"
            ))
        }
        guard exists, isDir.boolValue, fm.isWritableFile(atPath: cloudDocs.path) else {
            return .unavailable(L(
                "iCloud Drive is not ready or not writable. Enable iCloud Drive in System Settings.",
                "iCloud 云盘未就绪或无写入权限，请在系统设置中开启「iCloud 云盘」"
            ))
        }
        let appRoot = cloudDocs.appendingPathComponent("PopAllInOne", isDirectory: true)
        let syncDir = Self.preferredSyncSubdirectory(in: appRoot)
        return .available(.icloudDrive(syncDir))
    }

    private static func preferredSyncSubdirectory(in parent: URL) -> URL {
        let fm = FileManager.default
        let unified = parent.appendingPathComponent("CloudSync", isDirectory: true)
        let legacy = parent.appendingPathComponent("HistorySync", isDirectory: true)
        let hasUnified = fm.fileExists(atPath: unified.appendingPathComponent("vault.json").path)
            || fm.fileExists(atPath: unified.appendingPathComponent(".vault.json.icloud").path)
        if hasUnified { return unified }
        let hasLegacy = fm.fileExists(atPath: legacy.appendingPathComponent("vault.json").path)
            || fm.fileExists(atPath: legacy.appendingPathComponent(".vault.json.icloud").path)
        if hasLegacy { return legacy }
        return unified
    }

    public func currentVaultManifest() -> HistoryCloudVaultManifest? {
        lock.withLock { cachedManifest }
    }

    public func currentActiveDEK() -> SymmetricKey? {
        lock.withLock {
            if cachedDEK == nil { cachedDEK = syncKeyLoader() }
            return cachedDEK
        }
    }

    /// The key that opens a vault: this Mac's own, or else the one iCloud Keychain brought from another Mac. This Mac's
    /// key can be an old one, when another Mac has reset the vault since.
    private func dek(opening manifest: HistoryCloudVaultManifest) -> SymmetricKey? {
        let own = currentActiveDEK()
        guard let fingerprint = manifest.keyFingerprint else { return own }
        if let own, HistorySyncCrypto.keyFingerprint(for: own) == fingerprint { return own }
        guard let brought = iCloudKeyLoader(fingerprint),
              HistorySyncCrypto.keyFingerprint(for: brought) == fingerprint,
              syncKeySaver(brought) else { return nil }
        lock.withLock { cachedDEK = brought }
        return brought
    }

    public func currentRecoveryKeyString() -> String? {
        currentActiveDEK().map(HistorySyncCrypto.formatRecoveryKey)
    }

    public func currentKeyShortFingerprint() -> String? {
        currentActiveDEK().map(HistorySyncCrypto.shortFingerprint)
    }

    // MARK: - Watching Remote Changes

    @discardableResult
    public func addRemoteChangeObserver(_ onRemoteChange: @escaping @Sendable () -> Void) -> UUID {
        let token = UUID()
        let shouldStart = lock.withLock { () -> Bool in
            remoteChangeObservers[token] = onRemoteChange
            return watchSources.isEmpty && pollTimer == nil
        }
        if shouldStart {
            startDirectoryWatchersIfNeeded()
        }
        return token
    }

    public func removeRemoteChangeObserver(_ token: UUID) {
        let shouldStop = lock.withLock { () -> Bool in
            remoteChangeObservers.removeValue(forKey: token)
            return remoteChangeObservers.isEmpty
        }
        if shouldStop {
            teardownDirectoryWatchers()
        }
    }

    public func startWatching(onRemoteChange: @escaping @Sendable () -> Void) {
        let old = lock.withLock { () -> UUID? in
            let prev = legacyWatchToken
            legacyWatchToken = nil
            return prev
        }
        if let old { removeRemoteChangeObserver(old) }
        let token = addRemoteChangeObserver(onRemoteChange)
        lock.withLock { legacyWatchToken = token }
    }

    public func stopWatching() {
        let old = lock.withLock { () -> UUID? in
            let prev = legacyWatchToken
            legacyWatchToken = nil
            return prev
        }
        if let old {
            removeRemoteChangeObserver(old)
        } else {
            let hasOthers = lock.withLock { !remoteChangeObservers.isEmpty }
            if !hasOthers { teardownDirectoryWatchers() }
        }
    }

    private func notifyRemoteChangeObservers() {
        let handlers = lock.withLock { Array(remoteChangeObservers.values) }
        for handler in handlers {
            handler()
        }
    }

    private func startDirectoryWatchersIfNeeded() {
        teardownDirectoryWatchers()
        guard case .available(let backend) = resolveBackend() else { return }
        let root = backend.syncDirectory
        let dirs = [
            root,
            root.appendingPathComponent("items", isDirectory: true),
            root.appendingPathComponent("tombstones", isDirectory: true),
            root.appendingPathComponent("config", isDirectory: true)
        ]
        ensureDirectories(root: root)

        var sources: [DispatchSourceFileSystemObject] = []
        var fds: [Int32] = []
        for dir in dirs {
            let fd = open(dir.path, O_EVTONLY)
            guard fd >= 0 else { continue }
            let src = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd,
                eventMask: [.write, .rename, .delete, .extend],
                queue: syncQueue
            )
            src.setEventHandler { [weak self] in
                self?.notifyRemoteChangeObservers()
            }
            src.setCancelHandler {
                close(fd)
            }
            src.resume()
            sources.append(src)
            fds.append(fd)
        }

        // Periodic fallback poll (25s) catches `.icloud` eviction downloads and deep changes missed by directory vnodes.
        let timer = DispatchSource.makeTimerSource(queue: syncQueue)
        timer.schedule(deadline: .now() + 25, repeating: 25, leeway: .seconds(5))
        timer.setEventHandler { [weak self] in
            self?.notifyRemoteChangeObservers()
        }
        timer.resume()

        let stillNeeded = lock.withLock { () -> Bool in
            guard !remoteChangeObservers.isEmpty else { return false }
            watchSources = sources
            watchFDs = fds
            pollTimer = timer
            return true
        }
        if !stillNeeded {
            for s in sources { s.cancel() }
            timer.cancel()
        }
    }

    private func teardownDirectoryWatchers() {
        let (sources, timer) = lock.withLock { () -> ([DispatchSourceFileSystemObject], DispatchSourceTimer?) in
            let s = watchSources
            let t = pollTimer
            watchSources = []
            watchFDs = []
            pollTimer = nil
            return (s, t)
        }
        for s in sources { s.cancel() }
        timer?.cancel()
    }

    // MARK: - Key Unlock / Passphrase / Vault Reset

    /// Attempts to unlock an existing encrypted cloud vault using either a `POP1-...` recovery key or a custom passphrase.
    public func unlockVault(secretInput: String) -> Result<SymmetricKey, HistoryEnvelopeError> {
        let trimmed = secretInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .failure(.wrongKeyOrTampered) }
        guard case .available(let backend) = resolveBackend() else { return .failure(.keyUnavailable) }
        let manifestURL = backend.syncDirectory.appendingPathComponent("vault.json")
        guard let manifest = readManifest(at: manifestURL), manifest.encryptionEnabled else {
            return .failure(.corruptedFormat)
        }

        // 1. Try parsing as `POP1-...` recovery key first.
        if let parsedKey = HistorySyncCrypto.parseRecoveryKey(trimmed) {
            if let expectedFP = manifest.keyFingerprint,
               HistorySyncCrypto.keyFingerprint(for: parsedKey) != expectedFP {
                return .failure(.wrongKeyOrTampered)
            }
            _ = syncKeySaver(parsedKey)
            lock.withLock {
                cachedDEK = parsedKey
                cachedManifest = manifest
            }
            return .success(parsedKey)
        }

        // 2. Try unwrapping DEK with PBKDF2 passphrase.
        guard let wrapped = manifest.wrappedDEK,
              let salt = manifest.kdfSalt,
              let iterations = manifest.kdfIterations else {
            return .failure(.wrongKeyOrTampered)
        }
        do {
            let dek = try HistorySyncCrypto.unwrapDEK(
                wrappedDEK: wrapped,
                passphrase: trimmed,
                salt: salt,
                iterations: iterations
            )
            if let expectedFP = manifest.keyFingerprint,
               HistorySyncCrypto.keyFingerprint(for: dek) != expectedFP {
                return .failure(.wrongKeyOrTampered)
            }
            _ = syncKeySaver(dek)
            lock.withLock {
                cachedDEK = dek
                cachedManifest = manifest
            }
            return .success(dek)
        } catch {
            return .failure(.wrongKeyOrTampered)
        }
    }

    /// Sets or updates the custom sync passphrase by re-wrapping the active DEK in `vault.json` (O(1), no item re-encryption!).
    public func setSyncPassphrase(_ passphrase: String) -> Result<HistoryCloudVaultManifest, HistoryEnvelopeError> {
        let trimmed = passphrase.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 6 else { return .failure(.wrongKeyOrTampered) }
        guard case .available(let backend) = resolveBackend() else { return .failure(.keyUnavailable) }
        let root = backend.syncDirectory
        ensureDirectories(root: root)
        let manifestURL = root.appendingPathComponent("vault.json")

        let dek: SymmetricKey
        if let existing = currentActiveDEK() {
            dek = existing
        } else {
            let generated = HistorySyncCrypto.generateDEK()
            guard syncKeySaver(generated) else { return .failure(.keyUnavailable) }
            lock.withLock { cachedDEK = generated }
            dek = generated
        }

        guard let wrapped = try? HistorySyncCrypto.wrapDEK(dek, passphrase: trimmed) else {
            return .failure(.corruptedFormat)
        }

        var manifest = readManifest(at: manifestURL) ?? HistoryCloudVaultManifest(
            encryptionEnabled: true,
            keyFingerprint: HistorySyncCrypto.keyFingerprint(for: dek)
        )
        manifest.encryptionEnabled = true
        manifest.keyFingerprint = HistorySyncCrypto.keyFingerprint(for: dek)
        manifest.wrappedDEK = wrapped.wrappedDEK
        manifest.kdfSalt = wrapped.salt
        manifest.kdfIterations = wrapped.iterations
        manifest.updatedAt = Date()

        guard writeManifest(manifest, to: manifestURL) else {
            return .failure(.corruptedFormat)
        }
        lock.withLock { cachedManifest = manifest }
        return .success(manifest)
    }

    /// Resets the cloud vault (e.g. when a user lost their old recovery key) and creates a fresh vault ready for push.
    public func resetCloudVault(encryptionEnabled: Bool) -> Result<HistoryCloudVaultManifest, HistoryEnvelopeError> {
        guard case .available(let backend) = resolveBackend() else { return .failure(.keyUnavailable) }
        let root = backend.syncDirectory
        return syncQueue.sync {
            let fm = FileManager.default
            for sub in ["items", "blobs", "tombstones", "config", "vault.json"] {
                try? fm.removeItem(at: root.appendingPathComponent(sub))
            }
            ensureDirectories(root: root)

            var dek: SymmetricKey?
            var fp: String?
            if encryptionEnabled {
                let fresh = HistorySyncCrypto.generateDEK()
                guard syncKeySaver(fresh) else { return .failure(.keyUnavailable) }
                dek = fresh
                fp = HistorySyncCrypto.keyFingerprint(for: fresh)
            }
            let manifest = HistoryCloudVaultManifest(
                encryptionEnabled: encryptionEnabled,
                keyFingerprint: fp
            )
            guard writeManifest(manifest, to: root.appendingPathComponent("vault.json")) else {
                return .failure(.corruptedFormat)
            }
            lock.withLock {
                cachedDEK = dek
                cachedManifest = manifest
            }
            return .success(manifest)
        }
    }

    // MARK: - Shared Vault Serial Queue Operations (Used by Config Sync & History Sync)

    public func runVaultOperationAsync<T: Sendable>(
        encryptionEnabled: Bool,
        forceRewriteEncryptionMode: Bool = false,
        _ body: @escaping @Sendable (VaultSyncAccess) -> T
    ) async -> T {
        await withCheckedContinuation { continuation in
            syncQueue.async { [weak self] in
                guard let self else {
                    continuation.resume(returning: body(.unavailable(L("Sync engine released", "同步引擎已释放"))))
                    return
                }
                let access = self.prepareVaultOnQueue(
                    encryptionEnabled: encryptionEnabled,
                    forceRewriteEncryptionMode: forceRewriteEncryptionMode
                )
                continuation.resume(returning: body(access))
            }
        }
    }

    public func runVaultOperationSync<T: Sendable>(
        encryptionEnabled: Bool,
        forceRewriteEncryptionMode: Bool = false,
        _ body: @escaping @Sendable (VaultSyncAccess) -> T
    ) -> T {
        syncQueue.sync {
            let access = prepareVaultOnQueue(
                encryptionEnabled: encryptionEnabled,
                forceRewriteEncryptionMode: forceRewriteEncryptionMode
            )
            return body(access)
        }
    }

    private func prepareVaultOnQueue(
        encryptionEnabled: Bool,
        forceRewriteEncryptionMode: Bool
    ) -> VaultSyncAccess {
        let backend: HistoryICloudBackend
        switch resolveBackend() {
        case .available(let resolved):
            backend = resolved
        case .unavailable(let reason):
            return .unavailable(reason)
        }

        let root = backend.syncDirectory
        ensureDirectories(root: root)
        let manifestURL = root.appendingPathComponent("vault.json")

        var manifest: HistoryCloudVaultManifest?
        switch coordinatedReadStatus(at: manifestURL, maxBytes: Self.maxManifestBytes) {
        case .pendingDownload:
            return .downloading
        case .unreadable(let reason):
            return .error(L(
                "Could not read cloud vault manifest (paused safely without overwriting cloud data): \(reason)",
                "无法读取云端同步库清单（已安全暂停，不会覆盖云端数据）：\(reason)"
            ))
        case .absent:
            manifest = nil
        case .data(let raw):
            guard let decoded = try? JSONDecoder().decode(HistoryCloudVaultManifest.self, from: raw) else {
                // Fail-closed: vault.json exists on disk but could not be parsed -> NEVER overwrite with a new vault!
                return .error(L(
                    "Cloud vault.json format is unrecognized or corrupted (paused safely without overwriting cloud data)",
                    "云端 vault.json 格式无法识别或已损坏（已安全暂停，避免覆盖云端数据）"
                ))
            }
            if decoded.schemaVersion > HistoryCloudVaultManifest.supportedSchemaVersion {
                return .incompatibleVersion(remoteVersion: decoded.schemaVersion)
            }
            // Also check for unresolved iCloud conflict versions on vault.json and resolve safely when compatible.
            var resolved = decoded
            let conflicts = unresolvedConflictDatas(at: manifestURL, maxBytes: Self.maxManifestBytes)
            if !conflicts.isEmpty {
                var allVersions: [HistoryCloudVaultManifest] = [decoded]
                for cData in conflicts {
                    if let cm = try? JSONDecoder().decode(HistoryCloudVaultManifest.self, from: cData) {
                        if cm.schemaVersion > HistoryCloudVaultManifest.supportedSchemaVersion {
                            return .incompatibleVersion(remoteVersion: cm.schemaVersion)
                        }
                        allVersions.append(cm)
                    }
                }
                // Deterministic canonical winner: prefer encrypted vault over plaintext; then earliest createdAt; then smallest UUID.
                allVersions.sort { a, b in
                    if a.encryptionEnabled != b.encryptionEnabled { return a.encryptionEnabled }
                    if a.createdAt != b.createdAt { return a.createdAt < b.createdAt }
                    return a.vaultID.uuidString < b.vaultID.uuidString
                }
                if let best = allVersions.first {
                    // Carry over wrapped passphrase if another version of the exact same vaultID/DEK added one!
                    var mergedBest = best
                    for other in allVersions where other.vaultID == best.vaultID && other.keyFingerprint == best.keyFingerprint {
                        if other.hasPassphrase && (!mergedBest.hasPassphrase || other.updatedAt > mergedBest.updatedAt) {
                            mergedBest.wrappedDEK = other.wrappedDEK
                            mergedBest.kdfSalt = other.kdfSalt
                            mergedBest.kdfIterations = other.kdfIterations
                            mergedBest.updatedAt = max(mergedBest.updatedAt, other.updatedAt)
                        }
                    }
                    resolved = mergedBest
                    if writeManifest(mergedBest, to: manifestURL) {
                        markConflictVersionsResolved(at: manifestURL)
                    }
                }
            }
            manifest = resolved
        }

        var syncDEK: SymmetricKey?
        var rewriteAllRemote = forceRewriteEncryptionMode

        if let existing = manifest {
            // Fail-closed against silent encryption downgrade:
            // If this Mac expects E2EE ON, never silently downgrade to plaintext unless the user explicitly toggles encryption!
            if encryptionEnabled && !existing.encryptionEnabled && !forceRewriteEncryptionMode {
                lock.withLock { cachedManifest = existing }
                return .encryptionModeMismatch(cloudIsEncrypted: false)
            }

            if existing.encryptionEnabled {
                if let key = dek(opening: existing) {
                    syncDEK = key
                } else {
                    lock.withLock { cachedManifest = existing }
                    return .needsUnlock(
                        vaultFingerprint: existing.keyFingerprint ?? "UNKNOWN",
                        hasPassphrase: existing.hasPassphrase
                    )
                }
            }

            // If the user explicitly changed encryption toggle on this Mac, update the cloud vault mode cleanly.
            if forceRewriteEncryptionMode && existing.encryptionEnabled != encryptionEnabled {
                var updated = existing
                updated.encryptionEnabled = encryptionEnabled
                updated.updatedAt = Date()
                if encryptionEnabled {
                    let key = syncDEK ?? currentActiveDEK() ?? HistorySyncCrypto.generateDEK()
                    guard syncKeySaver(key) else {
                        return .error(L("Could not save sync key to Keychain", "无法写入同步密钥到钥匙串"))
                    }
                    syncDEK = key
                    updated.keyFingerprint = HistorySyncCrypto.keyFingerprint(for: key)
                } else {
                    syncDEK = nil
                    updated.keyFingerprint = nil
                    updated.wrappedDEK = nil
                    updated.kdfSalt = nil
                    updated.kdfIterations = nil
                }
                guard writeManifest(updated, to: manifestURL) else {
                    return .error(L("Could not update iCloud vault configuration", "无法更新 iCloud 同步库配置"))
                }
                manifest = updated
                rewriteAllRemote = true
            }
        } else {
            // Confirmed no vault.json AND no .vault.json.icloud exists -> safe for first Mac to initialize cloud vault.
            var fp: String?
            if encryptionEnabled {
                let key = currentActiveDEK() ?? HistorySyncCrypto.generateDEK()
                guard syncKeySaver(key) else {
                    return .error(L("Could not create sync key in Keychain", "无法在钥匙串中创建同步密钥"))
                }
                syncDEK = key
                fp = HistorySyncCrypto.keyFingerprint(for: key)
            }
            let created = HistoryCloudVaultManifest(
                encryptionEnabled: encryptionEnabled,
                keyFingerprint: fp
            )
            guard writeManifest(created, to: manifestURL) else {
                return .error(L("Could not initialize sync vault in iCloud folder", "无法在 iCloud 目录初始化同步库"))
            }
            manifest = created
            rewriteAllRemote = true
        }

        let resolvedManifest = manifest!
        let effectiveEncryption = resolvedManifest.encryptionEnabled
        let cloudKey: SymmetricKey? = effectiveEncryption ? syncDEK : nil
        lock.withLock {
            cachedDEK = syncDEK
            cachedManifest = resolvedManifest
        }
        return .ready(
            backend: backend,
            manifest: resolvedManifest,
            cloudKey: cloudKey,
            rewriteAllRemote: rewriteAllRemote
        )
    }

    // MARK: - Two-Way Sync Execution

    /// Performs a complete coordinated two-way sync off the main thread.
    public func performSync(
        context: HistorySyncSnapshotContext,
        forceRewriteEncryptionMode: Bool = false
    ) async -> HistorySyncPullResult {
        await withCheckedContinuation { continuation in
            syncQueue.async { [weak self] in
                guard let self else {
                    continuation.resume(returning: HistorySyncPullResult(state: .disabled, plan: nil, activeDEK: nil, vaultManifest: nil))
                    return
                }
                let result = self.performSyncOnQueue(context: context, forceRewriteEncryptionMode: forceRewriteEncryptionMode)
                continuation.resume(returning: result)
            }
        }
    }

    /// Synchronous bounded push used during app termination so recent changes land in iCloud Drive before exit.
    public func pushSyncForTermination(context: HistorySyncSnapshotContext) {
        syncQueue.sync {
            _ = performSyncOnQueue(context: context, forceRewriteEncryptionMode: false)
        }
    }

    private func performSyncOnQueue(
        context: HistorySyncSnapshotContext,
        forceRewriteEncryptionMode: Bool
    ) -> HistorySyncPullResult {
        let backend: HistoryICloudBackend
        let manifest: HistoryCloudVaultManifest
        let cloudKey: SymmetricKey?
        let rewriteAllRemote: Bool

        switch prepareVaultOnQueue(
            encryptionEnabled: context.cloudEncryptionEnabled,
            forceRewriteEncryptionMode: forceRewriteEncryptionMode
        ) {
        case .ready(let b, let m, let k, let rewrite):
            backend = b
            manifest = m
            cloudKey = k
            rewriteAllRemote = rewrite
        case .unavailable(let reason):
            return HistorySyncPullResult(state: .unavailable(reason: reason), plan: nil, activeDEK: nil, vaultManifest: nil)
        case .downloading:
            return HistorySyncPullResult(state: .downloading, plan: nil, activeDEK: nil, vaultManifest: currentVaultManifest())
        case .needsUnlock(let fp, let hasPass):
            return HistorySyncPullResult(
                state: .needsUnlock(vaultFingerprint: fp, hasPassphrase: hasPass),
                plan: nil,
                activeDEK: nil,
                vaultManifest: currentVaultManifest()
            )
        case .encryptionModeMismatch(let cloudIsEncrypted):
            return HistorySyncPullResult(
                state: .encryptionModeMismatch(cloudIsEncrypted: cloudIsEncrypted),
                plan: nil,
                activeDEK: nil,
                vaultManifest: currentVaultManifest()
            )
        case .incompatibleVersion(let remoteVersion):
            return HistorySyncPullResult(
                state: .incompatibleVersion(remoteVersion: remoteVersion),
                plan: nil,
                activeDEK: nil,
                vaultManifest: currentVaultManifest()
            )
        case .error(let msg):
            return HistorySyncPullResult(state: .error(msg), plan: nil, activeDEK: nil, vaultManifest: currentVaultManifest())
        }

        let root = backend.syncDirectory
        let itemsDir = root.appendingPathComponent("items", isDirectory: true)
        let blobsDir = root.appendingPathComponent("blobs", isDirectory: true)
        let tombstonesDir = root.appendingPathComponent("tombstones", isDirectory: true)
        let syncDEK = cloudKey

        // 2. Read remote tombstones from all device files (including unresolved NSFileVersion conflict copies!).
        let tombstoneListing = listLogicalFilesWithPendingFlag(in: tombstonesDir, extensionFilter: "tombstones")
        var remoteTombstones: [UUID: Date] = [:]
        var storedOwnTombstones: [UUID: Date]?
        for fileURL in tombstoneListing.files {
            let isOwn = fileURL.lastPathComponent == "\(context.deviceID).tombstones"
            var datas: [Data] = []
            if let raw = coordinatedRead(at: fileURL) { datas.append(raw) }
            let conflicts = unresolvedConflictDatas(at: fileURL, maxBytes: Self.maxConfigFileBytes)
            datas.append(contentsOf: conflicts)
            for raw in datas {
                guard let opened = try? HistoryEnvelope.open(raw, key: cloudKey),
                      let tf = try? JSONDecoder().decode(CloudTombstoneFile.self, from: opened.plaintext) else {
                    continue
                }
                if isOwn, conflicts.isEmpty { storedOwnTombstones = tf.tombstones }
                for (id, date) in tf.tombstones {
                    remoteTombstones[id] = max(remoteTombstones[id] ?? .distantPast, date)
                }
            }
            if !conflicts.isEmpty && isOwn {
                markConflictVersionsResolved(at: fileURL)
            }
        }

        // 3. Read all remote item records (merging any NSFileVersion conflict copies so redaction ALWAYS dominates!).
        let recordListing = listLogicalFilesWithPendingFlag(in: itemsDir, extensionFilter: "record")
        var remoteRecords: [UUID: CloudHistoryRecord] = [:]
        var recordsWithResolvedConflicts: Set<UUID> = []
        var hasUnreadableRemoteRecords = false
        let cacheScope = root.path + "|" + (cloudKey.map { HistorySyncCrypto.keyFingerprint(for: $0) } ?? "")
        let cachedRecords = cacheScope == recordCacheScope ? recordCache : [:]
        recordCacheScope = cacheScope
        recordCache = [:]
        for fileURL in recordListing.files {
            let name = fileURL.lastPathComponent
            let stamp = FileStamp(fileURL) // before the read: a change during it is read again next pass
            var rec: CloudHistoryRecord
            if let stamp, let cached = cachedRecords[name], cached.stamp == stamp {
                rec = cached.record
            } else if let raw = coordinatedRead(at: fileURL),
                      let opened = try? HistoryEnvelope.open(raw, key: cloudKey),
                      let decoded = try? JSONDecoder().decode(CloudHistoryRecord.self, from: opened.plaintext) {
                rec = decoded
            } else {
                hasUnreadableRemoteRecords = true
                continue
            }
            if let stamp { recordCache[name] = (stamp, rec) }
            let conflicts = unresolvedConflictDatas(at: fileURL, maxBytes: Self.maxConfigFileBytes)
            if !conflicts.isEmpty {
                for cRaw in conflicts {
                    guard let cOpened = try? HistoryEnvelope.open(cRaw, key: cloudKey),
                          let cRec = try? JSONDecoder().decode(CloudHistoryRecord.self, from: cOpened.plaintext),
                          cRec.entry.id == rec.entry.id else { continue }
                    rec = HistorySyncMerger.mergeCloudRecords(rec, cRec)
                }
                recordsWithResolvedConflicts.insert(rec.entry.id)
                markConflictVersionsResolved(at: fileURL)
            }
            if let existing = remoteRecords[rec.entry.id] {
                remoteRecords[rec.entry.id] = HistorySyncMerger.mergeCloudRecords(existing, rec)
            } else {
                remoteRecords[rec.entry.id] = rec
            }
        }
        let hasPendingRemoteItems = recordListing.hasPendingDownloads || tombstoneListing.hasPendingDownloads || hasUnreadableRemoteRecords

        // 4. Plan conflict-free merge!
        var plan = HistorySyncMerger.planMerge(
            localSnapshot: context.snapshot,
            remoteRecords: remoteRecords,
            remoteTombstones: remoteTombstones,
            deviceID: context.deviceID,
            retention: context.retention,
            maxItems: context.maxItems,
            lockedImageFiles: context.lockedImageFiles
        )

        // If encryption mode just switched, force-rewrite all active remote records & blobs in the new format.
        if rewriteAllRemote {
            let locked = context.lockedImageFiles
            var uploadByID = Dictionary(uniqueKeysWithValues: plan.recordsToUpload.map { ($0.entry.id, $0) })
            for entry in plan.mergedEntries {
                let isLocked = entry.imageFile.map { locked.contains($0) } == true
                    || entry.fallbackImageFile.map { locked.contains($0) } == true
                guard !isLocked else { continue }
                uploadByID[entry.id] = CloudHistoryRecord(
                    entry: entry,
                    isStarred: plan.mergedStarredIDs.contains(entry.id),
                    starredModifiedAt: entry.starredModifiedAt ?? entry.timestamp,
                    originDeviceID: context.deviceID
                )
            }
            plan.recordsToUpload = Array(uploadByID.values)
        }

        // Also ensure any record whose NSFileVersion conflicts were merged gets rewritten cleanly.
        if !recordsWithResolvedConflicts.isEmpty {
            var uploadByID = Dictionary(uniqueKeysWithValues: plan.recordsToUpload.map { ($0.entry.id, $0) })
            for id in recordsWithResolvedConflicts where !plan.remoteIDsToDelete.contains(id) {
                if uploadByID[id] == nil, let mergedEntry = plan.mergedEntries.first(where: { $0.id == id }) {
                    uploadByID[id] = CloudHistoryRecord(
                        entry: mergedEntry,
                        isStarred: plan.mergedStarredIDs.contains(id),
                        starredModifiedAt: mergedEntry.starredModifiedAt ?? mergedEntry.timestamp,
                        originDeviceID: context.deviceID
                    )
                }
            }
            plan.recordsToUpload = Array(uploadByID.values)
        }

        // 5. Download missing blobs for pulled remote entries into local `Captures/` (encrypted with local key if local encryption ON).
        let canWriteLocalBlobs = !context.encryptionEnabled || context.localEncryptionKey != nil
        var downloadedImages = false
        if context.syncImages && canWriteLocalBlobs {
            for idx in plan.mergedEntries.indices {
                var entry = plan.mergedEntries[idx]
                var mutated = false
                if let hash = entry.imageContentHash, !hash.isEmpty {
                    let targetFile = sanitizedLocalFileName(entry.imageFile, fallbackPrefix: "cloud_\(entry.id.uuidString.prefix(8))")
                    let localURL = context.capturesDirectory.appendingPathComponent(targetFile)
                    if !FileManager.default.fileExists(atPath: localURL.path) {
                        if downloadBlob(
                            hash: hash,
                            from: blobsDir,
                            cloudKey: cloudKey,
                            toLocalURL: localURL,
                            localKey: context.encryptionEnabled ? context.localEncryptionKey : nil
                        ) {
                            entry.imageFile = targetFile
                            mutated = true
                        }
                    }
                }
                if let fbHash = entry.fallbackImageContentHash, !fbHash.isEmpty {
                    let targetFile = sanitizedLocalFileName(entry.fallbackImageFile, fallbackPrefix: "cloud_roi_\(entry.id.uuidString.prefix(8))")
                    let localURL = context.capturesDirectory.appendingPathComponent(targetFile)
                    if !FileManager.default.fileExists(atPath: localURL.path) {
                        if downloadBlob(
                            hash: fbHash,
                            from: blobsDir,
                            cloudKey: cloudKey,
                            toLocalURL: localURL,
                            localKey: context.encryptionEnabled ? context.localEncryptionKey : nil
                        ) {
                            entry.fallbackImageFile = targetFile
                            mutated = true
                        }
                    }
                }
                if mutated {
                    plan.mergedEntries[idx] = entry
                    plan.didChangeLocal = true
                    downloadedImages = true
                }
            }
        }

        // A screenshot whose image isn't here (image sync off, too large, still downloading) cannot be shown and would be
        // dropped on load, so adopting it would report a change, and reload the whole history, on every pass.
        let localIDs = Set(context.snapshot.entries.map(\.id))
        plan.mergedEntries.removeAll { !localIDs.contains($0.id) && $0.payload(in: context.capturesDirectory) == nil }
        plan.mergedStarredIDs.formIntersection(plan.mergedEntries.map(\.id))
        if !plan.changedExisting, !downloadedImages, plan.mergedEntries.map(\.id) == context.snapshot.entries.map(\.id) {
            plan.didChangeLocal = false
        }

        // 6. Upload records & content-addressed image blobs to iCloud.
        let encoder = JSONEncoder()
        for var record in plan.recordsToUpload {
            if context.syncImages {
                if let imgFile = record.entry.imageFile {
                    let localURL = context.capturesDirectory.appendingPathComponent(imgFile)
                    if let hash = uploadBlobIfNeeded(
                        localURL: localURL,
                        existingHash: record.entry.imageContentHash,
                        localKey: context.localEncryptionKey,
                        blobsDir: blobsDir,
                        cloudKey: cloudKey,
                        forceRewrite: rewriteAllRemote
                    ) {
                        if record.entry.imageContentHash != hash {
                            record.entry.imageContentHash = hash
                            if let idx = plan.mergedEntries.firstIndex(where: { $0.id == record.entry.id }) {
                                plan.mergedEntries[idx].imageContentHash = hash
                                plan.didChangeLocal = true
                            }
                        }
                    }
                }
                if let fbFile = record.entry.fallbackImageFile {
                    let localURL = context.capturesDirectory.appendingPathComponent(fbFile)
                    if let hash = uploadBlobIfNeeded(
                        localURL: localURL,
                        existingHash: record.entry.fallbackImageContentHash,
                        localKey: context.localEncryptionKey,
                        blobsDir: blobsDir,
                        cloudKey: cloudKey,
                        forceRewrite: rewriteAllRemote
                    ) {
                        if record.entry.fallbackImageContentHash != hash {
                            record.entry.fallbackImageContentHash = hash
                            if let idx = plan.mergedEntries.firstIndex(where: { $0.id == record.entry.id }) {
                                plan.mergedEntries[idx].fallbackImageContentHash = hash
                                plan.didChangeLocal = true
                            }
                        }
                    }
                }
            }

            if let json = try? encoder.encode(record),
               let sealed = try? HistoryEnvelope.seal(json, encryptingWith: cloudKey) {
                let recordURL = itemsDir.appendingPathComponent("\(record.entry.id.uuidString).record")
                _ = coordinatedWrite(sealed, to: recordURL)
            }
        }

        // 7. Delete tombstoned remote item files.
        for deadID in plan.remoteIDsToDelete {
            let recordURL = itemsDir.appendingPathComponent("\(deadID.uuidString).record")
            coordinatedDelete(at: recordURL)
        }

        // 8. Write this device's tombstone file (conflict-free per-device filename).
        let myTombstoneURL = tombstonesDir.appendingPathComponent("\(context.deviceID).tombstones")
        // Only when it changed: this folder is watched, so rewriting it every pass started the next pass, forever.
        if rewriteAllRemote || storedOwnTombstones != plan.mergedTombstones,
           !plan.mergedTombstones.isEmpty || FileManager.default.fileExists(atPath: myTombstoneURL.path) {
            let tf = CloudTombstoneFile(
                deviceID: context.deviceID,
                updatedAt: Date(),
                tombstones: plan.mergedTombstones
            )
            if let json = try? encoder.encode(tf),
               let sealed = try? HistoryEnvelope.seal(json, encryptingWith: cloudKey) {
                _ = coordinatedWrite(sealed, to: myTombstoneURL)
            }
        }

        // 9. Garbage-collect orphaned remote blobs ONLY when every remote record is locally visible (zero pending `.icloud` downloads or unreadable files!).
        if !hasPendingRemoteItems {
            var activeHashes = Set<String>()
            for entry in plan.mergedEntries {
                if let h = entry.imageContentHash { activeHashes.insert(h) }
                if let h = entry.fallbackImageContentHash { activeHashes.insert(h) }
            }
            for (id, rec) in remoteRecords where !plan.remoteIDsToDelete.contains(id) {
                if let h = rec.entry.imageContentHash { activeHashes.insert(h) }
                if let h = rec.entry.fallbackImageContentHash { activeHashes.insert(h) }
            }
            // Only prune old unreferenced blobs (mtime > 10 minutes) so an in-flight upload on another Mac is never raced.
            let blobGraceCutoff = Date().addingTimeInterval(-600)
            // Images still in use stay evicted: fetching all of them on every pass undid "Optimize Mac Storage".
            let blobs = listLogicalFilesWithPendingFlag(in: blobsDir, extensionFilter: "blob") {
                !activeHashes.contains(($0 as NSString).deletingPathExtension)
            }
            for blobURL in blobs.files {
                let hash = blobURL.deletingPathExtension().lastPathComponent
                guard !activeHashes.contains(hash) else { continue }
                if let mtime = (try? blobURL.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
                   mtime < blobGraceCutoff {
                    coordinatedDelete(at: blobURL)
                }
            }
        }

        let liveCount = plan.mergedEntries.count
        return HistorySyncPullResult(
            state: .synced(lastSyncedAt: Date(), remoteItemCount: liveCount),
            plan: plan,
            activeDEK: syncDEK,
            vaultManifest: manifest
        )
    }

    // MARK: - Blob & Coordinated File Helpers

    private func uploadBlobIfNeeded(
        localURL: URL,
        existingHash: String?,
        localKey: SymmetricKey?,
        blobsDir: URL,
        cloudKey: SymmetricKey?,
        forceRewrite: Bool
    ) -> String? {
        guard FileManager.default.fileExists(atPath: localURL.path) else { return nil }
        if let existingHash, !forceRewrite,
           FileManager.default.fileExists(atPath: blobsDir.appendingPathComponent("\(existingHash).blob").path) {
            return existingHash
        }
        guard let pngData = try? CaptureImageCodec.readPNGData(at: localURL, key: localKey),
              !pngData.isEmpty,
              pngData.count <= Self.maxSyncedImageBytes else {
            return nil
        }
        let hash = existingHash ?? HistorySyncCrypto.sha256Hex(pngData)
        let destURL = blobsDir.appendingPathComponent("\(hash).blob")
        if !forceRewrite, FileManager.default.fileExists(atPath: destURL.path) {
            return hash
        }
        guard let encoded = try? CaptureImageCodec.encodeStoredImageBytes(pngData: pngData, encryptingWith: cloudKey) else {
            return nil
        }
        return coordinatedWrite(encoded, to: destURL) ? hash : nil
    }

    private func downloadBlob(
        hash: String,
        from blobsDir: URL,
        cloudKey: SymmetricKey?,
        toLocalURL localURL: URL,
        localKey: SymmetricKey?
    ) -> Bool {
        guard !hash.contains("/"), !hash.contains("..") else { return false }
        let blobURL = blobsDir.appendingPathComponent("\(hash).blob")
        triggerEvictedDownloadIfNeeded(for: blobURL)
        guard let raw = coordinatedRead(at: blobURL),
              let pngData = try? CaptureImageCodec.decodeStoredImageBytes(raw, key: cloudKey),
              !pngData.isEmpty else {
            return false
        }
        // Verify content integrity against expected SHA-256 hash.
        guard HistorySyncCrypto.sha256Hex(pngData) == hash else { return false }
        return CaptureImageCodec.writePNGData(pngData, to: localURL, encryptingWith: localKey)
    }

    private func sanitizedLocalFileName(_ raw: String?, fallbackPrefix: String) -> String {
        if let raw, !raw.isEmpty, !raw.contains("/"), !raw.contains(".."), raw.hasSuffix(".png") {
            return raw
        }
        return "\(fallbackPrefix).png"
    }

    private func ensureDirectories(root: URL) {
        let fm = FileManager.default
        for sub in ["", "items", "blobs", "tombstones", "config"] {
            let dir = sub.isEmpty ? root : root.appendingPathComponent(sub, isDirectory: true)
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
    }

    private func readManifest(at url: URL) -> HistoryCloudVaultManifest? {
        guard let data = coordinatedRead(at: url) else { return nil }
        return try? JSONDecoder().decode(HistoryCloudVaultManifest.self, from: data)
    }

    private func writeManifest(_ manifest: HistoryCloudVaultManifest, to url: URL) -> Bool {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(manifest) else { return false }
        return coordinatedWrite(data, to: url)
    }

    /// Lists files matching `extensionFilter`, transparently triggering downloads for iCloud `.name.icloud` placeholders.
    public func listLogicalFiles(in directory: URL, extensionFilter: String) -> [URL] {
        listLogicalFilesWithPendingFlag(in: directory, extensionFilter: extensionFilter).files
    }

    /// `downloadEvicted`: whether to fetch a file iCloud moved off this Mac to save space, by its logical name.
    public func listLogicalFilesWithPendingFlag(
        in directory: URL,
        extensionFilter: String,
        downloadEvicted: (String) -> Bool = { _ in true }
    ) -> (files: [URL], hasPendingDownloads: Bool) {
        let fm = FileManager.default
        guard let contents = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.ubiquitousItemDownloadingStatusKey],
            options: []
        ) else {
            return ([], false)
        }

        var result: [URL] = []
        var hasPending = false
        for url in contents {
            let name = url.lastPathComponent
            if name.hasPrefix("."), name.hasSuffix(".icloud") {
                // Evicted iCloud Drive placeholder: `.foo.record.icloud` -> trigger download asynchronously.
                let stripped = String(name.dropFirst().dropLast(".icloud".count))
                if stripped.hasSuffix(".\(extensionFilter)") {
                    hasPending = true
                    if downloadEvicted(stripped) { try? fm.startDownloadingUbiquitousItem(at: url) }
                }
                continue
            }
            guard !name.hasPrefix("."), url.pathExtension == extensionFilter else { continue }
            if let status = (try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]))?.ubiquitousItemDownloadingStatus,
               status == .notDownloaded {
                hasPending = true
                if downloadEvicted(name) { try? fm.startDownloadingUbiquitousItem(at: url) }
                continue
            }
            result.append(url)
        }
        return (result, hasPending)
    }

    /// Strict fail-closed read that distinguishes absent files from evicted `.icloud` placeholders, downloading files,
    /// oversized files, and disk read failures so sync NEVER overwrites an undownloaded or unreadable remote file!
    public func coordinatedReadStatus(at url: URL, maxBytes: Int = HistoryICloudSyncEngine.maxConfigFileBytes) -> RemoteFileReadStatus {
        let fm = FileManager.default
        let placeholder = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).icloud")
        let fileExists = fm.fileExists(atPath: url.path)
        let placeholderExists = fm.fileExists(atPath: placeholder.path)

        if !fileExists {
            if placeholderExists {
                try? fm.startDownloadingUbiquitousItem(at: placeholder)
                return .pendingDownload
            }
            return .absent
        }

        if let status = (try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]))?.ubiquitousItemDownloadingStatus,
           status == .notDownloaded {
            try? fm.startDownloadingUbiquitousItem(at: url)
            return .pendingDownload
        }

        if let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size > maxBytes {
            return .unreadable(L("File size (\(size) bytes) exceeds safety limit", "文件大小（\(size) 字节）超过安全上限"))
        }

        var coordError: NSError?
        var out: Data?
        var readError: Error?
        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(readingItemAt: url, options: .withoutChanges, error: &coordError) { readURL in
            do {
                let d = try Data(contentsOf: readURL)
                if d.count > maxBytes {
                    readError = NSError(domain: "PopAllInOne.Sync", code: 413, userInfo: [NSLocalizedDescriptionKey: L("File exceeds maximum safe size", "文件超出安全大小上限")])
                } else {
                    out = d
                }
            } catch {
                readError = error
            }
        }
        if let out {
            return .data(out)
        }
        if let fallback = try? Data(contentsOf: url) {
            if fallback.count > maxBytes {
                return .unreadable(L("File exceeds maximum safe size", "文件超出安全大小上限"))
            }
            return .data(fallback)
        }
        let reason = readError?.localizedDescription ?? coordError?.localizedDescription ?? L("Read failed", "读取失败")
        return .unreadable(reason)
    }

    /// Reads any unresolved iCloud Drive `NSFileVersion` conflict copies for `url` so concurrent offline edits are merged, never dropped.
    public func unresolvedConflictDatas(at url: URL, maxBytes: Int = HistoryICloudSyncEngine.maxConfigFileBytes) -> [Data] {
        guard FileManager.default.fileExists(atPath: url.path),
              let conflicts = NSFileVersion.unresolvedConflictVersionsOfItem(at: url),
              !conflicts.isEmpty else {
            return []
        }
        var results: [Data] = []
        for version in conflicts {
            let vURL = version.url
            if let size = (try? vURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size > maxBytes {
                continue
            }
            if let d = try? Data(contentsOf: vURL), d.count <= maxBytes {
                results.append(d)
            }
        }
        return results
    }

    /// Marks all unresolved `NSFileVersion` conflict copies at `url` as resolved after their merged winner has been durably written.
    public func markConflictVersionsResolved(at url: URL) {
        guard let conflicts = NSFileVersion.unresolvedConflictVersionsOfItem(at: url), !conflicts.isEmpty else { return }
        for version in conflicts {
            version.isResolved = true
        }
        try? NSFileVersion.removeOtherVersionsOfItem(at: url)
    }

    public func triggerEvictedDownloadIfNeeded(for url: URL) {
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) {
            if let status = (try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]))?.ubiquitousItemDownloadingStatus,
               status == .notDownloaded {
                try? fm.startDownloadingUbiquitousItem(at: url)
            }
            return
        }
        let placeholder = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).icloud")
        if fm.fileExists(atPath: placeholder.path) {
            try? fm.startDownloadingUbiquitousItem(at: placeholder)
        }
    }

    public func coordinatedRead(at url: URL) -> Data? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        var coordError: NSError?
        var out: Data?
        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(readingItemAt: url, options: .withoutChanges, error: &coordError) { readURL in
            out = try? Data(contentsOf: readURL)
        }
        return out ?? (try? Data(contentsOf: url))
    }

    public func coordinatedWrite(_ data: Data, to url: URL) -> Bool {
        var coordError: NSError?
        var ok = false
        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(writingItemAt: url, options: .forReplacing, error: &coordError) { writeURL in
            ok = CaptureImageCodec.writeAtomicPrivateFile(data, to: writeURL)
        }
        return ok
    }

    public func coordinatedDelete(at url: URL) {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        var coordError: NSError?
        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(writingItemAt: url, options: .forDeleting, error: &coordError) { delURL in
            try? FileManager.default.removeItem(at: delURL)
        }
    }
}
