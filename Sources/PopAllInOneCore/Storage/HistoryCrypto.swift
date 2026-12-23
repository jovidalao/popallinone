import Foundation
import AppKit
import CryptoKit
import CommonCrypto
import ImageIO
import UniformTypeIdentifiers

// MARK: - Self-Describing Authenticated Envelopes (AES-256-GCM / Integrity-Checked Plaintext)

public enum HistoryEnvelopeError: LocalizedError, Equatable {
    case keyUnavailable
    case wrongKeyOrTampered
    case corruptedFormat
    case compressionFailed

    public var errorDescription: String? {
        switch self {
        case .keyUnavailable: return L("Encryption key unavailable (Keychain is locked or sync key not entered)", "加密密钥不可用（钥匙串未解锁或尚未输入同步密钥）")
        case .wrongKeyOrTampered: return L("Decryption failed: key mismatch or corrupted file", "解密失败：密钥不匹配或文件已损坏")
        case .corruptedFormat: return L("History file format is corrupted", "历史记录文件格式已损坏")
        case .compressionFailed: return L("Failed to compress or decompress history data", "历史数据压缩或解压失败")
        }
    }
}

/// Self-describing binary envelope used by local snapshots, backups, and iCloud records.
/// - Encrypted format: `PAIOHIST` (8B) | version (1B) | flags (1B) | AES-GCM combined (AAD = 10B header)
/// - Plaintext format: `PAIOPLN1` (8B) | version (1B) | flags (1B) | SHA-256 (32B) | payload
/// Also reads legacy v0 AES-GCM blobs (raw `combined` without header) and legacy plaintext JSON (`{...}`).
public enum HistoryEnvelope {
    static let encryptedMagic = Data("PAIOHIST".utf8) // 8 bytes
    static let plaintextMagic = Data("PAIOPLN1".utf8) // 8 bytes
    static let currentVersion: UInt8 = 1
    static let flagCompressed: UInt8 = 1 << 0
    static let headerLength = 10 // 8B magic + 1B version + 1B flags

    public struct OpenedPayload: Sendable {
        public let plaintext: Data
        public let wasEncrypted: Bool
        public let wasLegacyFormat: Bool
    }

    /// Compresses when it actually shrinks the payload (LZFSE), then seals with AES-256-GCM or SHA-256 tag.
    public static func seal(_ plaintext: Data, encryptingWith key: SymmetricKey?) throws -> Data {
        var flags: UInt8 = 0
        var body = plaintext
        if plaintext.count >= 128,
           let compressed = try? (plaintext as NSData).compressed(using: .lzfse) as Data,
           compressed.count + 16 < plaintext.count {
            body = compressed
            flags |= flagCompressed
        }

        if let key {
            var header = encryptedMagic
            header.append(currentVersion)
            header.append(flags)
            let box = try AES.GCM.seal(body, using: key, authenticating: header)
            guard let combined = box.combined else { throw HistoryEnvelopeError.corruptedFormat }
            var out = Data(capacity: header.count + combined.count)
            out.append(header)
            out.append(combined)
            return out
        } else {
            var header = plaintextMagic
            header.append(currentVersion)
            header.append(flags)
            var hasher = SHA256()
            hasher.update(data: header)
            hasher.update(data: body)
            let digest = Data(hasher.finalize())
            var out = Data(capacity: header.count + digest.count + body.count)
            out.append(header)
            out.append(digest)
            out.append(body)
            return out
        }
    }

    /// Inspects the envelope header without decrypting.
    public static func looksEncrypted(_ data: Data) -> Bool {
        if data.starts(with: encryptedMagic) { return true }
        if data.starts(with: plaintextMagic) { return false }
        // Legacy plaintext JSON starts with whitespace + '{'.
        for byte in data.prefix(16) {
            if byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D { continue }
            return byte != 0x7B // '{'
        }
        return false
    }

    /// Opens a v1 envelope (encrypted or integrity-checked plaintext), a legacy v0 AES-GCM blob, or legacy raw JSON.
    public static func open(_ data: Data, key: SymmetricKey?) throws -> OpenedPayload {
        guard !data.isEmpty else { throw HistoryEnvelopeError.corruptedFormat }

        // 1. Versioned AES-256-GCM envelope
        if data.starts(with: encryptedMagic) {
            guard data.count > headerLength + 28 else { throw HistoryEnvelopeError.corruptedFormat }
            let header = data.subdata(in: 0..<headerLength)
            let version = data[8]
            let flags = data[9]
            guard version == currentVersion else { throw HistoryEnvelopeError.corruptedFormat }
            guard let key else { throw HistoryEnvelopeError.keyUnavailable }
            let sealedBytes = data.subdata(in: headerLength..<data.count)
            do {
                let box = try AES.GCM.SealedBox(combined: sealedBytes)
                let body = try AES.GCM.open(box, using: key, authenticating: header)
                let raw = try decompressIfNeeded(body, flags: flags)
                return OpenedPayload(plaintext: raw, wasEncrypted: true, wasLegacyFormat: false)
            } catch {
                throw HistoryEnvelopeError.wrongKeyOrTampered
            }
        }

        // 2. Versioned integrity-checked plaintext envelope
        if data.starts(with: plaintextMagic) {
            guard data.count >= headerLength + 32 else { throw HistoryEnvelopeError.corruptedFormat }
            let header = data.subdata(in: 0..<headerLength)
            let version = data[8]
            let flags = data[9]
            guard version == currentVersion else { throw HistoryEnvelopeError.corruptedFormat }
            let storedDigest = data.subdata(in: headerLength..<(headerLength + 32))
            let body = data.subdata(in: (headerLength + 32)..<data.count)
            var hasher = SHA256()
            hasher.update(data: header)
            hasher.update(data: body)
            let computed = Data(hasher.finalize())
            guard computed == storedDigest else { throw HistoryEnvelopeError.corruptedFormat }
            let raw = try decompressIfNeeded(body, flags: flags)
            return OpenedPayload(plaintext: raw, wasEncrypted: false, wasLegacyFormat: false)
        }

        // 3. Legacy plaintext JSON (pre-encryption builds)
        if !looksEncrypted(data) {
            return OpenedPayload(plaintext: data, wasEncrypted: false, wasLegacyFormat: true)
        }

        // 4. Legacy v0 AES-GCM combined blob (no magic header)
        guard let key else { throw HistoryEnvelopeError.keyUnavailable }
        do {
            let box = try AES.GCM.SealedBox(combined: data)
            let plain = try AES.GCM.open(box, using: key)
            return OpenedPayload(plaintext: plain, wasEncrypted: true, wasLegacyFormat: true)
        } catch {
            throw HistoryEnvelopeError.wrongKeyOrTampered
        }
    }

    private static func decompressIfNeeded(_ body: Data, flags: UInt8) throws -> Data {
        guard (flags & flagCompressed) != 0 else { return body }
        guard let out = try? (body as NSData).decompressed(using: .lzfse) as Data else {
            throw HistoryEnvelopeError.compressionFailed
        }
        return out
    }
}

// MARK: - Envelope Key Management for E2EE iCloud Sync (DEK + PBKDF2 KEK + Recovery Key)

public enum HistorySyncCrypto {
    /// OWASP's figure for PBKDF2-SHA256. Each manifest stores its own count, so older passphrases still open.
    public static let defaultPBKDF2Iterations: UInt32 = 600_000
    private static let fingerprintDomain = Data("POP-HISTORY-DEK-FINGERPRINT-V1:".utf8)
    private static let wrapAAD = Data("POP-HISTORY-DEK-WRAP-V1".utf8)
    private static let base32Alphabet = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ") // Crockford Base32

    public static func generateDEK() -> SymmetricKey {
        SymmetricKey(size: .bits256)
    }

    public static func randomBytes(_ count: Int) -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        let status = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        if status == errSecSuccess {
            return Data(bytes)
        }
        // Cryptographic fallback using CryptoKit SymmetricKey CSPRNG
        var out = Data()
        while out.count < count {
            let k = SymmetricKey(size: .bits256)
            out.append(k.withUnsafeBytes { Data($0) })
        }
        return out.prefix(count)
    }

    /// Non-secret 16-hex-char fingerprint of a DEK so devices can instantly verify key match without storing the key.
    public static func keyFingerprint(for key: SymmetricKey) -> String {
        var hasher = SHA256()
        hasher.update(data: fingerprintDomain)
        key.withUnsafeBytes { hasher.update(bufferPointer: $0) }
        return Data(hasher.finalize()).prefix(8).map { String(format: "%02X", $0) }.joined()
    }

    /// Short display form of fingerprint: `A3F9·81C2`.
    public static func shortFingerprint(for key: SymmetricKey) -> String {
        let fp = keyFingerprint(for: key)
        guard fp.count >= 8 else { return fp }
        return "\(fp.prefix(4))·\(fp.dropFirst(4).prefix(4))"
    }

    /// Formats a 256-bit DEK as a human-copyable recovery key with 16-bit integrity checksum: `POP1-XXXX-XXXX-...`.
    public static func formatRecoveryKey(_ key: SymmetricKey) -> String {
        let raw = key.withUnsafeBytes { Data($0) }
        let check = Data(SHA256.hash(data: raw)).prefix(2)
        var payload = Data(capacity: raw.count + 2)
        payload.append(raw)
        payload.append(check) // 34 bytes = 272 bits -> 55 Base32 chars
        let encoded = encodeCrockfordBase32(payload)
        var groups: [String] = ["POP1"]
        var idx = encoded.startIndex
        while idx < encoded.endIndex {
            let end = encoded.index(idx, offsetBy: 4, limitedBy: encoded.endIndex) ?? encoded.endIndex
            groups.append(String(encoded[idx..<end]))
            idx = end
        }
        return groups.joined(separator: "-")
    }

    /// Parses a `POP1-...` recovery key back to its 256-bit `SymmetricKey`, verifying the embedded checksum.
    public static func parseRecoveryKey(_ rawString: String) -> SymmetricKey? {
        let normalized = rawString
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: " ", with: "")
        guard normalized.hasPrefix("POP1") else { return nil }
        let body = String(normalized.dropFirst(4))
        guard let decoded = decodeCrockfordBase32(body), decoded.count == 34 else { return nil }
        let keyBytes = decoded.prefix(32)
        let checkBytes = decoded.suffix(2)
        let expected = Data(SHA256.hash(data: keyBytes)).prefix(2)
        guard checkBytes == expected else { return nil }
        return SymmetricKey(data: keyBytes)
    }

    /// Derives a 256-bit Key Encryption Key (KEK) from a user passphrase using PBKDF2-HMAC-SHA256.
    public static func deriveKEK(passphrase: String, salt: Data, iterations: UInt32 = defaultPBKDF2Iterations) throws -> SymmetricKey {
        let pwData = Data(passphrase.utf8)
        guard !pwData.isEmpty, !salt.isEmpty, iterations >= 10_000 else {
            throw HistoryEnvelopeError.wrongKeyOrTampered
        }
        var derived = [UInt8](repeating: 0, count: 32)
        let status: Int32 = pwData.withUnsafeBytes { pwPtr in
            salt.withUnsafeBytes { saltPtr in
                CCKeyDerivationPBKDF(
                    CCPBKDFAlgorithm(kCCPBKDF2),
                    pwPtr.baseAddress?.assumingMemoryBound(to: Int8.self),
                    pwData.count,
                    saltPtr.baseAddress?.assumingMemoryBound(to: UInt8.self),
                    salt.count,
                    CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                    iterations,
                    &derived,
                    derived.count
                )
            }
        }
        guard status == kCCSuccess else { throw HistoryEnvelopeError.wrongKeyOrTampered }
        return SymmetricKey(data: derived)
    }

    /// Wraps the vault's DEK using a passphrase-derived KEK so the passphrase can be changed without re-encrypting items.
    public static func wrapDEK(_ dek: SymmetricKey, passphrase: String, iterations: UInt32 = defaultPBKDF2Iterations) throws -> (wrappedDEK: Data, salt: Data, iterations: UInt32) {
        let salt = randomBytes(32)
        let kek = try deriveKEK(passphrase: passphrase, salt: salt, iterations: iterations)
        let rawDEK = dek.withUnsafeBytes { Data($0) }
        let sealed = try AES.GCM.seal(rawDEK, using: kek, authenticating: wrapAAD)
        guard let combined = sealed.combined else { throw HistoryEnvelopeError.corruptedFormat }
        return (combined, salt, iterations)
    }

    /// Unwraps the vault's DEK using a passphrase.
    public static func unwrapDEK(wrappedDEK: Data, passphrase: String, salt: Data, iterations: UInt32) throws -> SymmetricKey {
        let kek = try deriveKEK(passphrase: passphrase, salt: salt, iterations: iterations)
        let box = try AES.GCM.SealedBox(combined: wrappedDEK)
        let rawDEK = try AES.GCM.open(box, using: kek, authenticating: wrapAAD)
        guard rawDEK.count == 32 else { throw HistoryEnvelopeError.wrongKeyOrTampered }
        return SymmetricKey(data: rawDEK)
    }

    public static func sha256Hex(_ data: Data) -> String {
        Data(SHA256.hash(data: data)).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Crockford Base32

    private static func encodeCrockfordBase32(_ data: Data) -> String {
        var result = ""
        result.reserveCapacity((data.count * 8 + 4) / 5)
        var buffer: UInt32 = 0
        var bitsLeft = 0
        for byte in data {
            buffer = (buffer << 8) | UInt32(byte)
            bitsLeft += 8
            while bitsLeft >= 5 {
                let index = Int((buffer >> (bitsLeft - 5)) & 0x1F)
                result.append(base32Alphabet[index])
                bitsLeft -= 5
            }
        }
        if bitsLeft > 0 {
            let index = Int((buffer << (5 - bitsLeft)) & 0x1F)
            result.append(base32Alphabet[index])
        }
        return result
    }

    private static func decodeCrockfordBase32(_ text: String) -> Data? {
        var decodeMap: [Character: UInt32] = [:]
        for (i, ch) in base32Alphabet.enumerated() { decodeMap[ch] = UInt32(i) }
        decodeMap["O"] = 0
        decodeMap["I"] = 1
        decodeMap["L"] = 1

        var out = Data()
        out.reserveCapacity((text.count * 5) / 8)
        var buffer: UInt32 = 0
        var bitsLeft = 0
        for ch in text {
            guard let val = decodeMap[ch] else { return nil }
            buffer = (buffer << 5) | val
            bitsLeft += 5
            if bitsLeft >= 8 {
                out.append(UInt8((buffer >> (bitsLeft - 8)) & 0xFF))
                bitsLeft -= 8
            }
        }
        if bitsLeft > 0 {
            // Canonical Base32 requires unused trailing padding bits to be zero so every character is verified.
            let mask: UInt32 = (1 << bitsLeft) - 1
            if (buffer & mask) != 0 { return nil }
        }
        return out
    }
}

// MARK: - Capture Image Codec (Transparent Encrypted / Plaintext PNG Storage & Safe Export)

/// Unified image reader/writer for `Captures/*.png`.
/// - When `key` is provided: stores `PAIOIMG1` (8B magic) + AES-256-GCM combined envelope (owner-only 0600, F_BARRIERFSYNC).
/// - When `key` is nil: stores standard PNG bytes (owner-only 0600, F_BARRIERFSYNC).
/// - Readers transparently detect `PAIOIMG1` vs raw PNG so encrypted and legacy plaintext images work seamlessly.
public enum CaptureImageCodec {
    public static let encryptedImageMagic = Data("PAIOIMG1".utf8) // 8 bytes
    private static let dragStagingDirectory: URL = {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PopAllInOneDrag_\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return dir
    }()

    /// Encodes a `CGImage` into PNG bytes in memory.
    public static func encodePNGData(_ cgImage: CGImage) -> Data? {
        let mutable = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(mutable as CFMutableData, UTType.png.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(dest, cgImage, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return mutable as Data
    }

    /// Seals raw PNG bytes into `PAIOIMG1` AES-256-GCM envelope when `key != nil`, or returns raw PNG bytes when `key == nil`.
    public static func encodeStoredImageBytes(pngData: Data, encryptingWith key: SymmetricKey?) throws -> Data {
        guard let key else { return pngData }
        let sealed = try AES.GCM.seal(pngData, using: key, authenticating: encryptedImageMagic)
        guard let combined = sealed.combined else { throw HistoryEnvelopeError.corruptedFormat }
        var out = Data(capacity: encryptedImageMagic.count + combined.count)
        out.append(encryptedImageMagic)
        out.append(combined)
        return out
    }

    /// Decodes stored image bytes (auto-detecting `PAIOIMG1` vs raw PNG).
    public static func decodeStoredImageBytes(_ data: Data, key: SymmetricKey?) throws -> Data {
        if data.starts(with: encryptedImageMagic) {
            guard data.count > encryptedImageMagic.count + 28 else { throw HistoryEnvelopeError.corruptedFormat }
            guard let key else { throw HistoryEnvelopeError.keyUnavailable }
            let sealed = data.subdata(in: encryptedImageMagic.count..<data.count)
            do {
                let box = try AES.GCM.SealedBox(combined: sealed)
                return try AES.GCM.open(box, using: key, authenticating: encryptedImageMagic)
            } catch {
                throw HistoryEnvelopeError.wrongKeyOrTampered
            }
        }
        return data
    }

    /// Fast 8-byte header check without reading the entire image.
    public static func isEncryptedImage(at url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let prefix = try? handle.read(upToCount: encryptedImageMagic.count) else { return false }
        return prefix == encryptedImageMagic
    }

    /// Atomically writes a `CGImage` (optionally encrypted) with 0600 permissions and barrier fsync.
    public static func writeImage(_ cgImage: CGImage, to url: URL, encryptingWith key: SymmetricKey?) -> Bool {
        guard let png = encodePNGData(cgImage) else { return false }
        return writePNGData(png, to: url, encryptingWith: key)
    }

    /// Atomically writes raw PNG bytes (optionally encrypted) with 0600 permissions and barrier fsync.
    public static func writePNGData(_ pngData: Data, to url: URL, encryptingWith key: SymmetricKey?) -> Bool {
        guard let bytes = try? encodeStoredImageBytes(pngData: pngData, encryptingWith: key) else {
            return false
        }
        return writeAtomicPrivateFile(bytes, to: url)
    }

    /// Reads decrypted PNG bytes from disk. Falls back to `HistoryIndexKey.loadOrCreate()` when `key` is omitted.
    public static func readPNGData(at url: URL, key: SymmetricKey? = nil) throws -> Data {
        let raw = try Data(contentsOf: url)
        if !raw.starts(with: encryptedImageMagic) {
            return raw
        }
        let resolvedKey = key ?? HistoryIndexKey.loadOrCreate()
        return try decodeStoredImageBytes(raw, key: resolvedKey)
    }

    /// Loads an `NSImage` transparently from either an encrypted or plaintext capture file.
    public static func readNSImage(at url: URL, key: SymmetricKey? = nil) -> NSImage? {
        guard let pngData = try? readPNGData(at: url, key: key) else { return nil }
        return NSImage(data: pngData)
    }

    /// Loads a `CGImage` transparently from either an encrypted or plaintext capture file.
    public static func readCGImage(at url: URL, key: SymmetricKey? = nil) -> CGImage? {
        guard let pngData = try? readPNGData(at: url, key: key),
              let source = CGImageSourceCreateWithData(pngData as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    /// Loads a downsampled `CGImage` thumbnail off the main thread for encrypted or plaintext capture files.
    public static func readThumbnail(at url: URL, maxPixelSize: Int, key: SymmetricKey? = nil) -> CGImage? {
        guard let pngData = try? readPNGData(at: url, key: key),
              let source = CGImageSourceCreateWithData(pngData as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// Atomically converts an image file on disk between plaintext and encrypted (or re-keys it).
    @discardableResult
    public static func convertFile(at url: URL, readKey: SymmetricKey?, writeKey: SymmetricKey?) -> Bool {
        let encrypted = isEncryptedImage(at: url)
        if encrypted && writeKey != nil && readKey == nil { return false }
        if !encrypted && writeKey == nil { return true } // already plaintext
        guard let pngData = try? readPNGData(at: url, key: readKey) else { return false }
        return writePNGData(pngData, to: url, encryptingWith: writeKey)
    }

    /// Builds an `NSItemProvider` for Drag & Drop: plaintext files drag directly, encrypted files decrypt lazily on drop.
    public static func makeDragItemProvider(for url: URL, key: SymmetricKey? = nil) -> NSItemProvider {
        if !isEncryptedImage(at: url) {
            return NSItemProvider(contentsOf: url) ?? NSItemProvider()
        }
        let provider = NSItemProvider()
        provider.suggestedName = url.deletingPathExtension().lastPathComponent
        let resolvedKey = key ?? HistoryIndexKey.loadOrCreate()
        provider.registerFileRepresentation(forTypeIdentifier: UTType.png.identifier, fileOptions: [], visibility: .all) { completion in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let pngData = try readPNGData(at: url, key: resolvedKey)
                    let stagingURL = dragStagingDirectory.appendingPathComponent("drag_\(UUID().uuidString).png")
                    guard writeAtomicPrivateFile(pngData, to: stagingURL) else {
                        completion(nil, false, HistoryEnvelopeError.corruptedFormat)
                        return
                    }
                    completion(stagingURL, false, nil)
                } catch {
                    completion(nil, false, error)
                }
            }
            return nil
        }
        provider.registerDataRepresentation(forTypeIdentifier: UTType.png.identifier, visibility: .all) { completion in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let pngData = try readPNGData(at: url, key: resolvedKey)
                    completion(pngData, nil)
                } catch {
                    completion(nil, error)
                }
            }
            return nil
        }
        return provider
    }

    /// Materializes a temporary decrypted `.png` inside a caller-owned scratch directory (e.g. script plugin execution).
    public static func materializeTemporaryPlaintextPNG(from url: URL, in directory: URL, key: SymmetricKey? = nil) throws -> URL {
        if !isEncryptedImage(at: url) { return url }
        let pngData = try readPNGData(at: url, key: key)
        let dest = directory.appendingPathComponent("image_\(UUID().uuidString).png")
        guard writeAtomicPrivateFile(pngData, to: dest) else {
            throw HistoryEnvelopeError.corruptedFormat
        }
        return dest
    }

    /// Removes any temporary plaintext files created during Drag & Drop operations.
    public static func cleanupDragStagingFiles() {
        try? FileManager.default.removeItem(at: dragStagingDirectory)
    }

    /// Writes `data` atomically with `0o600` permissions and `F_BARRIERFSYNC` so readers never observe half-written files.
    public static func writeAtomicPrivateFile(_ data: Data, to url: URL) -> Bool {
        let dir = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let tmp = dir.appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).tmp")
        let fd = open(tmp.path, O_WRONLY | O_CREAT | O_TRUNC, S_IRUSR | S_IWUSR)
        guard fd >= 0 else { return false }
        let writtenOK: Bool = data.withUnsafeBytes { rawPtr in
            guard let base = rawPtr.baseAddress else { return data.isEmpty }
            var total = 0
            while total < data.count {
                let n = Darwin.write(fd, base.advanced(by: total), data.count - total)
                if n <= 0 {
                    if errno == EINTR { continue }
                    return false
                }
                total += n
            }
            return true
        }
        guard writtenOK else {
            close(fd)
            try? FileManager.default.removeItem(at: tmp)
            return false
        }
        _ = fcntl(fd, F_BARRIERFSYNC)
        close(fd)
        // POSIX rename atomically replaces existing destination on the same volume.
        if Darwin.rename(tmp.path, url.path) == 0 {
            return true
        }
        try? FileManager.default.removeItem(at: tmp)
        return false
    }
}
