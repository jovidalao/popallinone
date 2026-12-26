import Foundation
import Security
import CryptoKit

public enum KeychainStore {
    private static let serviceName = "com.popallinone.apikeys"
    private static let revisionLock = NSLock()
    nonisolated(unsafe) private static var _revision = 0
    /// Bumped on every save/delete, so callers that cache key presence know when to look again.
    public static var revision: Int { revisionLock.withLock { _revision } }
    nonisolated(unsafe) private static var _onAPIKeyMutated: (@Sendable (String, Bool) -> Void)?
    /// Optional observer notified when a user saves (`isDeleted == false`) or deletes (`isDeleted == true`) a Keychain API key.
    public static var onAPIKeyMutated: (@Sendable (String, Bool) -> Void)? {
        get { revisionLock.withLock { _onAPIKeyMutated } }
        set { revisionLock.withLock { _onAPIKeyMutated = newValue } }
    }
    private static func bumpRevision() { revisionLock.withLock { _revision += 1 } }

    /// `scheme://host[:port]`, lowercased; "" when the address has no host (CLI, local tools). A saved key is bound to
    /// this, so editing a provider's Base URL / Endpoint to another server never sends the old key there.
    public static func destinationHost(_ raw: String) -> String {
        guard let comps = URLComponents(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
              let host = comps.host?.lowercased(), !host.isEmpty else { return "" }
        let scheme = comps.scheme?.lowercased() ?? ""
        return "\(scheme)://\(host)" + (comps.port.map { ":\($0)" } ?? "")
    }

    public static func saveAPIKey(_ key: String, for providerID: String, destination: String = "", notifySync: Bool = true) throws {
        defer { bumpRevision() }
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw NSError(
                domain: "PopAllInOne.Keychain",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: L("API Key cannot be empty. Click Clear to remove it.", "API Key 不能为空；如需删除请点「清除」")]
            )
        }
        guard let data = trimmed.data(using: .utf8) else { return }

        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: providerID
        ]

        let attributesToUpdate: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrComment as String: destinationHost(destination)
        ]

        let updateStatus = SecItemUpdate(baseQuery as CFDictionary, attributesToUpdate as CFDictionary)
        if updateStatus == errSecItemNotFound {
            var addQuery = baseQuery
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrComment as String] = destinationHost(destination)
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            if addStatus != errSecSuccess {
                throw NSError(domain: NSOSStatusErrorDomain, code: Int(addStatus))
            }
        } else if updateStatus != errSecSuccess {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(updateStatus))
        }
        if notifySync {
            onAPIKeyMutated?(providerID, false)
        }
    }

    public enum KeychainLookupStatus: Equatable, Sendable {
        case present
        case notFound
        case unavailable(OSStatus)
    }

    nonisolated(unsafe) private static var statusCache: [String: (status: KeychainLookupStatus, boundHost: String)] = [:]
    nonisolated(unsafe) private static var statusCacheRevision = -1

    /// Presence check without decrypting the secret; definite answers are cached until the next save/delete, so
    /// SwiftUI bodies and the capsule menu can ask freely.
    public static func apiKeyStatus(for providerID: String) -> KeychainLookupStatus {
        lookup(providerID).status
    }

    /// The server a saved key is bound to, when `destination` points elsewhere; nil when they match or the key is
    /// unbound/absent. Settings show this instead of 「已就绪」.
    public static func boundHostMismatch(for providerID: String, destination: String) -> String? {
        let entry = lookup(providerID)
        guard entry.status == .present, !entry.boundHost.isEmpty else { return nil }
        let host = destinationHost(destination)
        return host.isEmpty || host == entry.boundHost ? nil : entry.boundHost
    }

    private static func lookup(_ providerID: String) -> (status: KeychainLookupStatus, boundHost: String) {
        let rev = revision
        if let cached = revisionLock.withLock({ statusCacheRevision == rev ? statusCache[providerID] : nil }) {
            return cached
        }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: providerID,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let entry: (status: KeychainLookupStatus, boundHost: String)
        switch SecItemCopyMatching(query as CFDictionary, &result) {
        case errSecSuccess:
            entry = (.present, ((result as? [String: Any])?[kSecAttrComment as String] as? String) ?? "")
        case errSecItemNotFound:
            entry = (.notFound, "")
        case let other:
            return (.unavailable(other), "")
        }
        revisionLock.withLock {
            if statusCacheRevision != rev { statusCache = [:]; statusCacheRevision = rev }
            statusCache[providerID] = entry
        }
        return entry
    }

    /// Returns nil when the key is bound to a different server than `destination`. A key saved before binding existed
    /// is bound to the first destination it is read for.
    public static func readAPIKey(for providerID: String, destination: String? = nil) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: providerID,
            kSecReturnData as String: true,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess,
              let item = result as? [String: Any],
              let data = item[kSecValueData as String] as? Data,
              let key = String(data: data, encoding: .utf8),
              !key.isEmpty else {
            return nil
        }
        guard let destination else { return key }
        let host = destinationHost(destination)
        let bound = (item[kSecAttrComment as String] as? String) ?? ""
        if host.isEmpty || bound == host { return key }
        if !bound.isEmpty { return nil }
        let bindQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: providerID
        ]
        if SecItemUpdate(bindQuery as CFDictionary, [kSecAttrComment as String: host] as CFDictionary) == errSecSuccess {
            bumpRevision()
        }
        return key
    }

    /// Reads the saved API key together with its bound destination host (`scheme://host[:port]`, or `""` if unbound).
    public static func readAPIKeyWithBoundHost(for providerID: String) -> (key: String, boundHost: String)? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: providerID,
            kSecReturnData as String: true,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess,
              let item = result as? [String: Any],
              let data = item[kSecValueData as String] as? Data,
              let key = String(data: data, encoding: .utf8),
              !key.isEmpty else {
            return nil
        }
        let bound = (item[kSecAttrComment as String] as? String) ?? ""
        return (key, bound)
    }

    public static func hasAPIKey(for providerID: String) -> Bool {
        apiKeyStatus(for: providerID) == .present
    }

    /// Throws unless the item is gone afterwards (deleted now, or was never there).
    public static func deleteAPIKey(for providerID: String, notifySync: Bool = true) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: providerID
        ]
        let status = SecItemDelete(query as CFDictionary)
        bumpRevision()
        guard status == errSecSuccess || status == errSecItemNotFound else {
            let reason = (SecCopyErrorMessageString(status, nil) as String?) ?? "OSStatus \(status)"
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status),
                          userInfo: [NSLocalizedDescriptionKey: L("Keychain refused to delete item: \(reason)", "钥匙串拒绝删除：\(reason)")])
        }
        if notifySync {
            onAPIKeyMutated?(providerID, true)
        }
    }
}

/// 256-bit key that encrypts the recognition-history index, WAL, and capture images at rest (AES-256-GCM).
/// It is a Keychain item of this signed app, so other processes of the same user (AI agents with Full Disk Access
/// included) cannot open the history store.
public enum HistoryIndexKey {
    private static let service = "com.popallinone.history"
    private static let account = "index-key-v1"
    private static let appBundleID = "com.popallinone.app"

    /// Tests and unsigned dev runs get a per-process key, so they never create a Keychain item the signed app
    /// would later have to prompt for. Nil means the Keychain refused: the caller must not write plaintext instead.
    public static func loadOrCreate() -> SymmetricKey? {
        guard Bundle.main.bundleIdentifier == appBundleID else { return processKey }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecSuccess, let data = result as? Data, data.count == 32 {
            return SymmetricKey(data: data)
        }
        guard status == errSecItemNotFound else { return nil }
        let key = SymmetricKey(size: .bits256)
        let add: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: key.withUnsafeBytes { Data($0) },
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess ? key : nil
    }

    static let processKey = SymmetricKey(size: .bits256)
}

/// 256-bit Data Encryption Key (DEK) for end-to-end encrypted iCloud sync.
/// This Mac's copy is in the login Keychain. In a build signed with a provisioning profile, iCloud Keychain carries
/// another copy to the user's other Macs, so nobody has to move the key by hand.
public enum HistorySyncKeychain {
    private static let service = "com.popallinone.history.sync"
    private static let account = "icloud-sync-dek-v1"
    private static let appBundleID = "com.popallinone.app"
    private static let testLock = NSLock()
    nonisolated(unsafe) private static var testMemoryKey: SymmetricKey?

    /// False in builds without a provisioning profile (contributors): the system then refuses iCloud Keychain (-34018).
    /// Whether the user has iCloud Keychain turned on cannot be asked.
    public static let usesICloudKeychain: Bool = {
        guard Bundle.main.bundleIdentifier == appBundleID, let task = SecTaskCreateFromSelf(nil) else { return false }
        let groups = SecTaskCopyValueForEntitlement(task, "keychain-access-groups" as CFString, nil) as? [String]
        return groups?.isEmpty == false
    }()

    public static func load() -> SymmetricKey? {
        guard Bundle.main.bundleIdentifier == appBundleID else {
            return testLock.withLock { testMemoryKey }
        }
        guard let local = read(localQuery) else { return nil }
        // Keys made before the app could use iCloud Keychain are only on this Mac.
        writeToICloud(local)
        return local
    }

    /// The key of one particular vault, if iCloud Keychain has brought it to this Mac.
    public static func loadFromICloud(fingerprint: String) -> SymmetricKey? {
        guard usesICloudKeychain else { return nil }
        return read(iCloudQuery(fingerprint))
    }

    @discardableResult
    public static func save(_ key: SymmetricKey) -> Bool {
        guard Bundle.main.bundleIdentifier == appBundleID else {
            testLock.withLock { testMemoryKey = key }
            return true
        }
        writeToICloud(key)
        return write(key, to: localQuery)
    }

    /// This Mac's copy only. Other Macs may still need the one in iCloud Keychain.
    public static func delete() {
        guard Bundle.main.bundleIdentifier == appBundleID else {
            testLock.withLock { testMemoryKey = nil }
            return
        }
        SecItemDelete(localQuery as CFDictionary)
    }

    private static func writeToICloud(_ key: SymmetricKey) {
        guard usesICloudKeychain else { return }
        // Named after the key itself, so an item that exists already is the same one.
        add(key, to: iCloudQuery(HistorySyncCrypto.keyFingerprint(for: key)))
    }

    private static var localQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }

    /// One item per key, so a Mac that starts a new vault never overwrites the key other Macs still use.
    private static func iCloudQuery(_ fingerprint: String) -> [String: Any] {
        var query = localQuery
        query[kSecAttrAccount as String] = "\(account).\(fingerprint)"
        query[kSecAttrSynchronizable as String] = true
        query[kSecUseDataProtectionKeychain as String] = true
        return query
    }

    private static func read(_ base: [String: Any]) -> SymmetricKey? {
        var query = base
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data, data.count == 32 else { return nil }
        return SymmetricKey(data: data)
    }

    @discardableResult
    private static func write(_ key: SymmetricKey, to base: [String: Any]) -> Bool {
        let raw = key.withUnsafeBytes { Data($0) }
        let status = SecItemUpdate(base as CFDictionary, [kSecValueData as String: raw] as CFDictionary)
        guard status == errSecItemNotFound else { return status == errSecSuccess }
        return add(key, to: base)
    }

    @discardableResult
    private static func add(_ key: SymmetricKey, to base: [String: Any]) -> Bool {
        var item = base
        item[kSecValueData as String] = key.withUnsafeBytes { Data($0) }
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }
}
