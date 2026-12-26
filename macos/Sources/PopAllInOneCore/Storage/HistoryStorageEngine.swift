import Foundation
import CryptoKit
import CoreGraphics

// MARK: - Persisted History Models (Backward-Compatible Schema v2)

/// On-disk history snapshot. Images are stored by file name so the index survives a moved Application Support folder.
public struct PersistedHistorySnapshot: Codable, Sendable {
    public var schemaVersion: Int
    public var entries: [PersistedHistoryEntry]
    public var starredIDs: Set<UUID>
    /// Deletion tombstones (`itemID -> deletedAt`) retained for 60 days so deletions propagate across iCloud devices.
    public var tombstones: [UUID: Date]
    public var deviceID: String?

    public init(
        schemaVersion: Int = 2,
        entries: [PersistedHistoryEntry],
        starredIDs: Set<UUID>,
        tombstones: [UUID: Date] = [:],
        deviceID: String? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.entries = entries
        self.starredIDs = starredIDs
        self.tombstones = tombstones
        self.deviceID = deviceID
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = (try? c.decodeIfPresent(Int.self, forKey: .schemaVersion)) ?? 1
        entries = (try? c.decodeIfPresent([PersistedHistoryEntry].self, forKey: .entries)) ?? []
        starredIDs = (try? c.decodeIfPresent(Set<UUID>.self, forKey: .starredIDs)) ?? []
        tombstones = (try? c.decodeIfPresent([UUID: Date].self, forKey: .tombstones)) ?? [:]
        deviceID = try? c.decodeIfPresent(String.self, forKey: .deviceID)
    }

    public func imageTexts(for restored: [CapturePayload]) -> [UUID: String] {
        let kept = Set(restored.map(\.id))
        return Dictionary(entries.compactMap { e in e.imageText.flatMap { kept.contains(e.id) ? (e.id, $0) : nil } }) { a, _ in a }
    }
}

public struct PersistedHistoryEntry: Codable, Sendable, Equatable {
    public var id: UUID
    public var timestamp: Date
    public var source: CaptureSource
    public var text: String?
    public var imageFile: String?
    public var imageSize: CGSize?
    public var fallbackImageFile: String?
    public var fallbackImageSize: CGSize?
    public var detectedQRCode: String?
    public var sourceBundleID: String?
    public var sourceAppName: String?
    /// Absent in indexes written before screenshot text search.
    public var imageText: String?
    /// Last content mutation time (for CRDT/LWW iCloud merge). Defaults to `timestamp` for legacy entries.
    public var modifiedAt: Date
    /// Independent pin/star LWW timestamp so pinning on Mac B never clobbers an OCR text edit on Mac A.
    public var starredModifiedAt: Date?
    /// SHA-256 hex digest of plaintext PNG bytes for content-addressed iCloud blob deduplication.
    public var imageContentHash: String?
    public var fallbackImageContentHash: String?
    /// Set when the user applied redaction; redacted versions strictly dominate unredacted remote copies.
    public var redactedAt: Date?

    public init(
        id: UUID,
        timestamp: Date,
        source: CaptureSource,
        text: String? = nil,
        imageFile: String? = nil,
        imageSize: CGSize? = nil,
        fallbackImageFile: String? = nil,
        fallbackImageSize: CGSize? = nil,
        detectedQRCode: String? = nil,
        sourceBundleID: String? = nil,
        sourceAppName: String? = nil,
        imageText: String? = nil,
        modifiedAt: Date? = nil,
        starredModifiedAt: Date? = nil,
        imageContentHash: String? = nil,
        fallbackImageContentHash: String? = nil,
        redactedAt: Date? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.source = source
        self.text = text
        self.imageFile = imageFile
        self.imageSize = imageSize
        self.fallbackImageFile = fallbackImageFile
        self.fallbackImageSize = fallbackImageSize
        self.detectedQRCode = detectedQRCode
        self.sourceBundleID = sourceBundleID
        self.sourceAppName = sourceAppName
        self.imageText = imageText
        self.modifiedAt = modifiedAt ?? timestamp
        self.starredModifiedAt = starredModifiedAt
        self.imageContentHash = imageContentHash
        self.fallbackImageContentHash = fallbackImageContentHash
        self.redactedAt = redactedAt
    }

    public init(
        _ payload: CapturePayload,
        imageText: String? = nil,
        modifiedAt: Date? = nil,
        starredModifiedAt: Date? = nil,
        imageContentHash: String? = nil,
        fallbackImageContentHash: String? = nil,
        redactedAt: Date? = nil
    ) {
        self.init(
            id: payload.id,
            timestamp: payload.timestamp,
            source: payload.source,
            text: payload.text,
            imageFile: payload.imageURL?.lastPathComponent,
            imageSize: payload.imageSize,
            fallbackImageFile: payload.fallbackImageURL?.lastPathComponent,
            fallbackImageSize: payload.fallbackImageSize,
            detectedQRCode: payload.detectedQRCode,
            sourceBundleID: payload.sourceBundleID,
            sourceAppName: payload.sourceAppName,
            imageText: imageText,
            modifiedAt: modifiedAt ?? payload.timestamp,
            starredModifiedAt: starredModifiedAt,
            imageContentHash: imageContentHash,
            fallbackImageContentHash: fallbackImageContentHash,
            redactedAt: redactedAt
        )
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        timestamp = try c.decode(Date.self, forKey: .timestamp)
        source = try c.decode(CaptureSource.self, forKey: .source)
        text = try c.decodeIfPresent(String.self, forKey: .text)
        imageFile = try c.decodeIfPresent(String.self, forKey: .imageFile)
        imageSize = try c.decodeIfPresent(CGSize.self, forKey: .imageSize)
        fallbackImageFile = try c.decodeIfPresent(String.self, forKey: .fallbackImageFile)
        fallbackImageSize = try c.decodeIfPresent(CGSize.self, forKey: .fallbackImageSize)
        detectedQRCode = try c.decodeIfPresent(String.self, forKey: .detectedQRCode)
        sourceBundleID = try c.decodeIfPresent(String.self, forKey: .sourceBundleID)
        sourceAppName = try c.decodeIfPresent(String.self, forKey: .sourceAppName)
        imageText = try c.decodeIfPresent(String.self, forKey: .imageText)
        modifiedAt = (try? c.decodeIfPresent(Date.self, forKey: .modifiedAt)) ?? timestamp
        starredModifiedAt = try? c.decodeIfPresent(Date.self, forKey: .starredModifiedAt)
        imageContentHash = try? c.decodeIfPresent(String.self, forKey: .imageContentHash)
        fallbackImageContentHash = try? c.decodeIfPresent(String.self, forKey: .fallbackImageContentHash)
        redactedAt = try? c.decodeIfPresent(Date.self, forKey: .redactedAt)
    }

    /// Restored items carry no live AX origin token (they can never write back into another app)
    /// and drop image references whose files are gone.
    public func payload(in directory: URL) -> CapturePayload? {
        func existing(_ name: String?) -> URL? {
            guard let name, !name.contains("/"), !name.contains(".."), !name.isEmpty else { return nil }
            let url = directory.appendingPathComponent(name)
            return FileManager.default.fileExists(atPath: url.path) ? url : nil
        }
        let image = existing(imageFile)
        let fallback = existing(fallbackImageFile)
        guard image != nil || !(text ?? "").isEmpty else { return nil }
        return CapturePayload(
            id: id,
            timestamp: timestamp,
            source: source,
            text: text,
            imageURL: image,
            imageSize: image == nil ? nil : imageSize,
            fallbackImageURL: fallback,
            fallbackImageSize: fallback == nil ? nil : fallbackImageSize,
            detectedQRCode: detectedQRCode,
            isEditable: false,
            sourceBundleID: sourceBundleID,
            sourceAppName: sourceAppName,
            anchorRectOnScreen: .zero,
            screenFrame: .zero
        )
    }
}

// MARK: - Write-Ahead Log (WAL) Operations & Framed Binary Codec

public enum HistoryWALOperation: Codable, Sendable {
    case upsert(entry: PersistedHistoryEntry, starred: Bool)
    case updateText(id: UUID, text: String, modifiedAt: Date)
    case updateQR(id: UUID, qr: String?, modifiedAt: Date)
    case updateImageAfterRedaction(
        targetID: UUID,
        oldImageFile: String?,
        newImageFile: String,
        newImageHash: String?,
        newImageSize: CGSize?,
        newDetectedQRCode: String?,
        redactedAt: Date
    )
    case updateImageText(id: UUID, imageText: String, modifiedAt: Date)
    case setStarred(ids: [UUID], starred: Bool, modifiedAt: Date)
    case delete(ids: [UUID], deletedAt: Date)
    case clear(includeStarred: Bool, deletedAt: Date)

    /// Deterministically replays a WAL record onto an in-memory snapshot during crash recovery.
    public func apply(to snapshot: inout PersistedHistorySnapshot) {
        switch self {
        case .upsert(let entry, let starred):
            snapshot.entries.removeAll { $0.id == entry.id }
            snapshot.entries.insert(entry, at: 0)
            snapshot.tombstones.removeValue(forKey: entry.id)
            if starred {
                snapshot.starredIDs.insert(entry.id)
            } else {
                snapshot.starredIDs.remove(entry.id)
            }

        case .updateText(let id, let text, let modifiedAt):
            if let idx = snapshot.entries.firstIndex(where: { $0.id == id }) {
                snapshot.entries[idx].text = text
                snapshot.entries[idx].modifiedAt = max(snapshot.entries[idx].modifiedAt, modifiedAt)
            }

        case .updateQR(let id, let qr, let modifiedAt):
            if let idx = snapshot.entries.firstIndex(where: { $0.id == id }) {
                snapshot.entries[idx].detectedQRCode = qr
                snapshot.entries[idx].modifiedAt = max(snapshot.entries[idx].modifiedAt, modifiedAt)
            }

        case .updateImageAfterRedaction(let targetID, let oldFile, let newFile, let newHash, let newSize, let newQR, let redactedAt):
            for idx in snapshot.entries.indices {
                let matchesID = snapshot.entries[idx].id == targetID
                let matchesFile = oldFile != nil && (snapshot.entries[idx].imageFile == oldFile || snapshot.entries[idx].fallbackImageFile == oldFile)
                guard matchesID || matchesFile else { continue }
                if let existingImg = snapshot.entries[idx].imageFile, existingImg != newFile {
                    snapshot.entries[idx].imageFile = newFile
                    snapshot.entries[idx].imageContentHash = newHash
                }
                if let existingFallback = snapshot.entries[idx].fallbackImageFile,
                   existingFallback != newFile,
                   matchesID || existingFallback == oldFile {
                    snapshot.entries[idx].fallbackImageFile = newFile
                    snapshot.entries[idx].fallbackImageContentHash = newHash
                }
                if snapshot.entries[idx].source == .brushOCR || snapshot.entries[idx].text != nil {
                    snapshot.entries[idx].text = nil
                    snapshot.entries[idx].imageFile = newFile
                    snapshot.entries[idx].imageContentHash = newHash
                    if snapshot.entries[idx].source == .brushOCR {
                        snapshot.entries[idx].source = .brushLasso
                    }
                }
                snapshot.entries[idx].detectedQRCode = newQR
                snapshot.entries[idx].imageText = nil
                if let newSize { snapshot.entries[idx].imageSize = newSize }
                snapshot.entries[idx].redactedAt = redactedAt
                snapshot.entries[idx].modifiedAt = max(snapshot.entries[idx].modifiedAt, redactedAt)
            }

        case .updateImageText(let id, let imageText, let modifiedAt):
            if let idx = snapshot.entries.firstIndex(where: { $0.id == id }) {
                snapshot.entries[idx].imageText = imageText
                snapshot.entries[idx].modifiedAt = max(snapshot.entries[idx].modifiedAt, modifiedAt)
            }

        case .setStarred(let ids, let starred, let modifiedAt):
            let idSet = Set(ids)
            if starred {
                snapshot.starredIDs.formUnion(idSet)
            } else {
                snapshot.starredIDs.subtract(idSet)
            }
            for idx in snapshot.entries.indices where idSet.contains(snapshot.entries[idx].id) {
                snapshot.entries[idx].starredModifiedAt = max(snapshot.entries[idx].starredModifiedAt ?? .distantPast, modifiedAt)
            }

        case .delete(let ids, let deletedAt):
            let idSet = Set(ids)
            snapshot.entries.removeAll { idSet.contains($0.id) }
            snapshot.starredIDs.subtract(idSet)
            for id in idSet {
                snapshot.tombstones[id] = max(snapshot.tombstones[id] ?? .distantPast, deletedAt)
            }

        case .clear(let includeStarred, let deletedAt):
            let removedIDs = snapshot.entries
                .map(\.id)
                .filter { includeStarred || !snapshot.starredIDs.contains($0) }
            let idSet = Set(removedIDs)
            snapshot.entries.removeAll { idSet.contains($0.id) }
            if includeStarred { snapshot.starredIDs.removeAll() }
            for id in idSet {
                snapshot.tombstones[id] = max(snapshot.tombstones[id] ?? .distantPast, deletedAt)
            }
        }
    }
}

/// Framed binary WAL codec:
/// `PWL1` (4B) | flags (1B: bit0=encrypted, bit1=compressed) | seq (8B BE) | payloadLen (4B BE) | payload | trailerHash (4B)
public enum HistoryWALCodec {
    static let magic = Data("PWL1".utf8) // 4 bytes
    static let flagEncrypted: UInt8 = 1 << 0
    static let flagCompressed: UInt8 = 1 << 1
    static let headerLength = 17 // 4 + 1 + 8 + 4
    static let trailerLength = 4
    static let maxFramePayloadBytes = 32 * 1024 * 1024

    public struct ReplayResult: Sendable {
        public let operations: [HistoryWALOperation]
        public let lastSequence: UInt64
        public let hadTruncatedTail: Bool
        public let hadEncryptedFrames: Bool
    }

    public static func encodeFrame(
        _ op: HistoryWALOperation,
        sequence: UInt64,
        encryptingWith key: SymmetricKey?
    ) throws -> Data {
        let json = try JSONEncoder().encode(op)
        var flags: UInt8 = 0
        var plainBody = json
        if json.count >= 128,
           let compressed = try? (json as NSData).compressed(using: .lzfse) as Data,
           compressed.count + 16 < json.count {
            plainBody = compressed
            flags |= flagCompressed
        }
        if key != nil {
            flags |= flagEncrypted
        }

        // Compute payload first so header carries exact encoded length (and serves as AES-GCM AAD).
        let headerPrefix = makeHeaderPrefix(flags: flags, sequence: sequence)
        let payload: Data
        if let key {
            // Seal with AAD binding flags + sequence (prevents frame reordering/downgrade).
            let sealed = try AES.GCM.seal(plainBody, using: key, authenticating: headerPrefix)
            guard let combined = sealed.combined else { throw HistoryEnvelopeError.corruptedFormat }
            payload = combined
        } else {
            payload = plainBody
        }

        var header = Data(capacity: headerLength)
        header.append(headerPrefix)
        var lenBE = UInt32(payload.count).bigEndian
        withUnsafeBytes(of: &lenBE) { header.append(contentsOf: $0) }

        let trailer = computeTrailer(header: header, payload: payload)
        var frame = Data(capacity: header.count + payload.count + trailerLength)
        frame.append(header)
        frame.append(payload)
        frame.append(trailer)
        return frame
    }

    public static func decodeFrames(from data: Data, key: SymmetricKey?) throws -> ReplayResult {
        var offset = 0
        var ops: [HistoryWALOperation] = []
        var lastSeq: UInt64 = 0
        var hadTruncatedTail = false
        var hadEncrypted = false
        let decoder = JSONDecoder()

        while offset < data.count {
            guard offset + headerLength + trailerLength <= data.count else {
                hadTruncatedTail = true
                break
            }
            let frameMagic = data.subdata(in: offset..<(offset + 4))
            guard frameMagic == magic else {
                hadTruncatedTail = true
                break
            }
            let flags = data[offset + 4]
            let seq = readUInt64BE(data, at: offset + 5)
            let payloadLen = Int(readUInt32BE(data, at: offset + 13))
            guard payloadLen > 0, payloadLen <= maxFramePayloadBytes else {
                hadTruncatedTail = true
                break
            }
            let payloadStart = offset + headerLength
            let payloadEnd = payloadStart + payloadLen
            let frameEnd = payloadEnd + trailerLength
            guard frameEnd <= data.count else {
                hadTruncatedTail = true
                break
            }

            let header = data.subdata(in: offset..<payloadStart)
            let payload = data.subdata(in: payloadStart..<payloadEnd)
            let storedTrailer = data.subdata(in: payloadEnd..<frameEnd)
            let expectedTrailer = computeTrailer(header: header, payload: payload)
            guard storedTrailer == expectedTrailer else {
                // Corrupt or partially flushed trailing frame: stop cleanly before it.
                hadTruncatedTail = true
                break
            }

            let isEncrypted = (flags & flagEncrypted) != 0
            let bodyData: Data
            if isEncrypted {
                hadEncrypted = true
                guard let key else { throw HistoryEnvelopeError.keyUnavailable }
                let headerPrefix = header.prefix(13) // magic(4) + flags(1) + seq(8)
                do {
                    let box = try AES.GCM.SealedBox(combined: payload)
                    bodyData = try AES.GCM.open(box, using: key, authenticating: headerPrefix)
                } catch {
                    throw HistoryEnvelopeError.wrongKeyOrTampered
                }
            } else {
                bodyData = payload
            }

            let jsonData: Data
            if (flags & flagCompressed) != 0 {
                guard let decompressed = try? (bodyData as NSData).decompressed(using: .lzfse) as Data else {
                    hadTruncatedTail = true
                    break
                }
                jsonData = decompressed
            } else {
                jsonData = bodyData
            }

            guard let op = try? decoder.decode(HistoryWALOperation.self, from: jsonData) else {
                hadTruncatedTail = true
                break
            }
            ops.append(op)
            lastSeq = max(lastSeq, seq)
            offset = frameEnd
        }

        return ReplayResult(
            operations: ops,
            lastSequence: lastSeq,
            hadTruncatedTail: hadTruncatedTail,
            hadEncryptedFrames: hadEncrypted
        )
    }

    private static func makeHeaderPrefix(flags: UInt8, sequence: UInt64) -> Data {
        var prefix = Data(capacity: 13)
        prefix.append(magic)
        prefix.append(flags)
        var seqBE = sequence.bigEndian
        withUnsafeBytes(of: &seqBE) { prefix.append(contentsOf: $0) }
        return prefix
    }

    private static func computeTrailer(header: Data, payload: Data) -> Data {
        var hasher = SHA256()
        hasher.update(data: header)
        hasher.update(data: payload)
        return Data(hasher.finalize()).prefix(trailerLength)
    }

    private static func readUInt64BE(_ data: Data, at index: Int) -> UInt64 {
        var value: UInt64 = 0
        for i in 0..<8 {
            value = (value << 8) | UInt64(data[index + i])
        }
        return value
    }

    private static func readUInt32BE(_ data: Data, at index: Int) -> UInt32 {
        var value: UInt32 = 0
        for i in 0..<4 {
            value = (value << 8) | UInt32(data[index + i])
        }
        return value
    }
}

// MARK: - Crash-Safe Serial Storage Engine (Snapshot + Rotating .bak + Immediate WAL)

/// Owns all disk I/O for local history persistence on a dedicated serial background queue.
/// Guarantees zero main-thread disk stalls, immediate WAL durability via `F_BARRIERFSYNC`,
/// rotating `.bak` last-known-good snapshots, and fail-closed handling when Keychain is locked.
public final class HistoryStorageEngine: @unchecked Sendable {
    public enum LoadResult: Sendable {
        case empty
        case loaded(
            snapshot: PersistedHistorySnapshot,
            recoveredFromBackup: Bool,
            replayedWALCount: Int,
            needsRewrite: Bool
        )
        case keyUnavailable
        case corrupted
    }

    public static let walCompactionOpThreshold = 32
    public static let walCompactionBytesThreshold = 512 * 1024

    public let baseDirectory: URL
    public let primaryURL: URL
    public let backupURL: URL
    public let walURL: URL

    private let ioQueue = DispatchQueue(label: "com.popallinone.history.storage.io", qos: .utility)
    private let stateLock = NSLock()
    private var generation: UInt64 = 0
    private var walSequence: UInt64 = 0
    private var pendingWALOps: Int = 0
    private var pendingWALBytes: Int = 0

    public init(baseDirectory: URL) {
        self.baseDirectory = baseDirectory
        self.primaryURL = baseDirectory.appendingPathComponent("capture_history.json")
        self.backupURL = baseDirectory.appendingPathComponent("capture_history.bak")
        self.walURL = baseDirectory.appendingPathComponent("capture_history.wal")
    }

    public func currentGeneration() -> UInt64 {
        stateLock.withLock { generation }
    }

    public func bumpGeneration() -> UInt64 {
        stateLock.withLock {
            generation &+= 1
            return generation
        }
    }

    /// Whether any file `load` could read from is encrypted.
    func hasEncryptedData() -> Bool {
        ioQueue.sync {
            if [primaryURL, backupURL].contains(where: { (try? Data(contentsOf: $0)).map(HistoryEnvelope.looksEncrypted) ?? false }) { return true }
            guard let log = try? Data(contentsOf: walURL) else { return false }
            do { return try HistoryWALCodec.decodeFrames(from: log, key: nil).hadEncryptedFrames } catch { return true }
        }
    }

    /// Loads primary snapshot (falling back to `.bak` on corruption, never on locked Keychain) and replays `.wal`.
    public func load(key: SymmetricKey?, targetEncryptionEnabled: Bool) -> LoadResult {
        ioQueue.sync {
            let fm = FileManager.default
            let primaryExists = fm.fileExists(atPath: primaryURL.path)
            let backupExists = fm.fileExists(atPath: backupURL.path)
            let walExists = fm.fileExists(atPath: walURL.path)

            guard primaryExists || backupExists || walExists else {
                return .empty
            }

            var baseSnapshot: PersistedHistorySnapshot?
            var recoveredFromBackup = false
            var needsRewrite = false

            // 1. Attempt primary snapshot first.
            if primaryExists {
                switch readSnapshotFile(at: primaryURL, key: key) {
                case .success(let snapshot, let wasEncrypted, let wasLegacyFormat):
                    baseSnapshot = snapshot
                    if wasEncrypted != targetEncryptionEnabled || wasLegacyFormat {
                        needsRewrite = true
                    }
                case .keyUnavailable:
                    // Encrypted file exists and Keychain refused: NEVER fall back, NEVER overwrite!
                    return .keyUnavailable
                case .corrupted:
                    // Primary damaged: try `.bak` below.
                    break
                }
            }

            // 2. Fallback to last-known-good `.bak` when primary was missing or corrupted.
            if baseSnapshot == nil, backupExists {
                switch readSnapshotFile(at: backupURL, key: key) {
                case .success(let snapshot, _, _):
                    baseSnapshot = snapshot
                    recoveredFromBackup = true
                    needsRewrite = true
                case .keyUnavailable:
                    return .keyUnavailable
                case .corrupted:
                    break
                }
            }

            // 3. Replay WAL records on top of base snapshot (or from an empty snapshot if crash occurred before first checkpoint).
            var replayedCount = 0
            if walExists {
                if let walData = try? Data(contentsOf: walURL), !walData.isEmpty {
                    do {
                        let replay = try HistoryWALCodec.decodeFrames(from: walData, key: key)
                        if baseSnapshot == nil && !replay.operations.isEmpty {
                            baseSnapshot = PersistedHistorySnapshot(entries: [], starredIDs: [])
                            recoveredFromBackup = primaryExists || backupExists
                        }
                        if var snap = baseSnapshot {
                            for op in replay.operations {
                                op.apply(to: &snap)
                            }
                            baseSnapshot = snap
                            replayedCount = replay.operations.count
                            stateLock.withLock {
                                walSequence = replay.lastSequence
                                pendingWALOps = replay.operations.count
                                pendingWALBytes = walData.count
                            }
                            if replay.hadTruncatedTail || replay.hadEncryptedFrames != targetEncryptionEnabled || replayedCount > 0 {
                                needsRewrite = true
                            }
                        }
                    } catch HistoryEnvelopeError.keyUnavailable, HistoryEnvelopeError.wrongKeyOrTampered {
                        return .keyUnavailable
                    } catch {
                        // Ignore unreadable WAL if we already have a valid snapshot; otherwise report corrupted.
                    }
                }
            }

            guard let finalSnapshot = baseSnapshot else {
                return .corrupted
            }
            return .loaded(
                snapshot: finalSnapshot,
                recoveredFromBackup: recoveredFromBackup,
                replayedWALCount: replayedCount,
                needsRewrite: needsRewrite
            )
        }
    }

    /// Appends a single WAL frame asynchronously on the serial background I/O queue with `F_BARRIERFSYNC`.
    /// Calls `completion` with `(succeeded, shouldCompact)` on the I/O queue.
    public func appendWALAsync(
        _ operation: HistoryWALOperation,
        encryptionEnabled: Bool,
        key: SymmetricKey?,
        expectedGeneration: UInt64,
        completion: (@Sendable (Bool, Bool) -> Void)? = nil
    ) {
        ioQueue.async { [weak self] in
            guard let self else { return }
            guard self.stateLock.withLock({ self.generation == expectedGeneration }) else { return }
            if encryptionEnabled && key == nil {
                completion?(false, false)
                return
            }
            let seq = self.stateLock.withLock { () -> UInt64 in
                self.walSequence &+= 1
                return self.walSequence
            }
            guard let frame = try? HistoryWALCodec.encodeFrame(
                operation,
                sequence: seq,
                encryptingWith: encryptionEnabled ? key : nil
            ) else {
                completion?(false, false)
                return
            }
            let ok = self.appendBytesDurably(frame, to: self.walURL)
            if ok {
                let shouldCompact = self.stateLock.withLock { () -> Bool in
                    self.pendingWALOps += 1
                    self.pendingWALBytes += frame.count
                    return self.pendingWALOps >= Self.walCompactionOpThreshold
                        || self.pendingWALBytes >= Self.walCompactionBytesThreshold
                }
                completion?(true, shouldCompact)
            } else {
                completion?(false, false)
            }
        }
    }

    /// Writes an atomic checkpoint snapshot, rotates the previous valid primary into `.bak`, fsyncs directory, and clears `.wal`.
    /// When `overwriteBackup == true` (e.g. after redaction, deletion, or encryption toggle), `.bak` is atomically replaced
    /// with the newly sealed snapshot AFTER primary succeeds, so there is never a window without a valid copy and no stale
    /// pre-redaction / plaintext data lingers in `.bak`.
    @discardableResult
    public func checkpoint(
        _ snapshot: PersistedHistorySnapshot,
        encryptionEnabled: Bool,
        key: SymmetricKey?,
        expectedGeneration: UInt64,
        synchronous: Bool,
        overwriteBackup: Bool = false,
        onFinished: (@Sendable (Bool) -> Void)? = nil
    ) -> Bool {
        if encryptionEnabled && key == nil {
            onFinished?(false)
            return false
        }
        let work: () -> Bool = { [weak self] in
            guard let self else { return false }
            guard self.stateLock.withLock({ self.generation == expectedGeneration }) else { return false }
            let ok = self.performCheckpointOnIOQueue(
                snapshot,
                encryptionEnabled: encryptionEnabled,
                key: key,
                overwriteBackup: overwriteBackup
            )
            onFinished?(ok)
            return ok
        }
        if synchronous {
            return ioQueue.sync(execute: work)
        } else {
            ioQueue.async { _ = work() }
            return true
        }
    }

    /// Flushes all pending background I/O synchronously.
    public func flushSync() {
        ioQueue.sync {}
    }

    /// Drains earlier writes and removes primary, `.bak`, and `.wal` cleanly (used for `.session` mode or full wipe).
    public func removeAllIndexFiles() {
        _ = bumpGeneration()
        ioQueue.sync {
            let fm = FileManager.default
            try? fm.removeItem(at: primaryURL)
            try? fm.removeItem(at: backupURL)
            try? fm.removeItem(at: walURL)
            stateLock.withLock {
                walSequence = 0
                pendingWALOps = 0
                pendingWALBytes = 0
            }
        }
    }

    /// Returns whether a last-known-good `.bak` file currently exists on disk.
    public var hasBackupSnapshot: Bool {
        FileManager.default.fileExists(atPath: backupURL.path)
    }

    /// Calculates total bytes used by index, backup, WAL, and capture images.
    public func computeLocalStorageBytes(capturesDirectory: URL) -> Int64 {
        ioQueue.sync {
            let fm = FileManager.default
            var total: Int64 = 0
            for url in [primaryURL, backupURL, walURL] {
                if let size = (try? fm.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value {
                    total += size
                }
            }
            if let files = try? fm.contentsOfDirectory(at: capturesDirectory, includingPropertiesForKeys: [.fileSizeKey]) {
                for file in files {
                    if let vals = try? file.resourceValues(forKeys: [.fileSizeKey]), let sz = vals.fileSize {
                        total += Int64(sz)
                    }
                }
            }
            return total
        }
    }

    // MARK: - Private I/O Helpers

    private enum FileDecodeOutcome {
        case success(snapshot: PersistedHistorySnapshot, wasEncrypted: Bool, wasLegacyFormat: Bool)
        case keyUnavailable
        case corrupted
    }

    private func readSnapshotFile(at url: URL, key: SymmetricKey?) -> FileDecodeOutcome {
        guard let data = try? Data(contentsOf: url), !data.isEmpty else {
            return .corrupted
        }
        do {
            let opened = try HistoryEnvelope.open(data, key: key)
            guard let snapshot = try? JSONDecoder().decode(PersistedHistorySnapshot.self, from: opened.plaintext) else {
                return .corrupted
            }
            return .success(snapshot: snapshot, wasEncrypted: opened.wasEncrypted, wasLegacyFormat: opened.wasLegacyFormat)
        } catch HistoryEnvelopeError.keyUnavailable, HistoryEnvelopeError.wrongKeyOrTampered {
            return .keyUnavailable
        } catch {
            return .corrupted
        }
    }

    private func performCheckpointOnIOQueue(
        _ snapshot: PersistedHistorySnapshot,
        encryptionEnabled: Bool,
        key: SymmetricKey?,
        overwriteBackup: Bool
    ) -> Bool {
        if encryptionEnabled && key == nil { return false }
        let encoder = JSONEncoder()
        guard let json = try? encoder.encode(snapshot),
              let sealed = try? HistoryEnvelope.seal(json, encryptingWith: encryptionEnabled ? key : nil) else {
            return false
        }

        try? FileManager.default.createDirectory(
            at: baseDirectory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )

        // Rotate existing primary snapshot into `.bak` BEFORE replacing primary so a crash leaves a valid copy.
        // Never leave a plaintext `.bak` behind when encryption is ON, nor stale pre-redaction/deleted items when overwriteBackup is set.
        if !overwriteBackup,
           FileManager.default.fileExists(atPath: primaryURL.path),
           let existingPrimary = try? Data(contentsOf: primaryURL),
           !existingPrimary.isEmpty,
           HistoryEnvelope.looksEncrypted(existingPrimary) == encryptionEnabled {
            _ = CaptureImageCodec.writeAtomicPrivateFile(existingPrimary, to: backupURL)
        }

        guard CaptureImageCodec.writeAtomicPrivateFile(sealed, to: primaryURL) else {
            return false
        }

        if overwriteBackup || (FileManager.default.fileExists(atPath: backupURL.path)
                               && (try? Data(contentsOf: backupURL)).map({ HistoryEnvelope.looksEncrypted($0) != encryptionEnabled }) == true) {
            _ = CaptureImageCodec.writeAtomicPrivateFile(sealed, to: backupURL)
        }

        fsyncDirectory(baseDirectory)

        // WAL has been fully folded into primary snapshot; clear it safely.
        try? FileManager.default.removeItem(at: walURL)
        stateLock.withLock {
            pendingWALOps = 0
            pendingWALBytes = 0
        }
        return true
    }

    private func appendBytesDurably(_ bytes: Data, to url: URL) -> Bool {
        try? FileManager.default.createDirectory(
            at: baseDirectory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        let fd = open(url.path, O_WRONLY | O_CREAT | O_APPEND, S_IRUSR | S_IWUSR)
        guard fd >= 0 else { return false }
        defer { close(fd) }

        let ok: Bool = bytes.withUnsafeBytes { rawPtr in
            guard let base = rawPtr.baseAddress else { return bytes.isEmpty }
            var written = 0
            while written < bytes.count {
                let n = Darwin.write(fd, base.advanced(by: written), bytes.count - written)
                if n <= 0 {
                    if errno == EINTR { continue }
                    return false
                }
                written += n
            }
            return true
        }
        guard ok else { return false }
        _ = fcntl(fd, F_BARRIERFSYNC)
        return true
    }

    private func fsyncDirectory(_ url: URL) {
        let fd = open(url.path, O_RDONLY)
        guard fd >= 0 else { return }
        _ = fcntl(fd, F_BARRIERFSYNC)
        close(fd)
    }
}
