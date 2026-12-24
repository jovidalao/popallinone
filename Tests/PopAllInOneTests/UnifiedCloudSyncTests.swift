import XCTest
import CryptoKit
import Carbon
@testable import PopAllInOneCore

final class UnifiedCloudSyncTests: XCTestCase {

    // MARK: - Isolated Test Doubles (Zero Real Keychain / Real iCloud Access)

    private final class KeyBox: @unchecked Sendable {
        private let lock = NSLock()
        var key: SymmetricKey?
        func load() -> SymmetricKey? { lock.withLock { key } }
        func save(_ k: SymmetricKey) -> Bool { lock.withLock { key = k; return true } }
        func delete() { lock.withLock { key = nil } }
    }

    private final class MemoryAPIKeyStore: @unchecked Sendable {
        private let lock = NSLock()
        private var store: [String: (key: String, boundHost: String)] = [:]

        func set(_ key: String, for id: String, destination: String = "") {
            lock.withLock { store[id] = (key, KeychainStore.destinationHost(destination)) }
        }

        func remove(_ id: String) {
            lock.withLock { _ = store.removeValue(forKey: id) }
        }

        func get(_ id: String) -> (key: String, boundHost: String)? {
            lock.withLock { store[id] }
        }

        var bridge: APIKeySyncBridge {
            APIKeySyncBridge(
                status: { [weak self] id in
                    guard let self else { return .notFound }
                    return self.get(id) != nil ? .present : .notFound
                },
                readWithHost: { [weak self] id in
                    self?.get(id)
                },
                saveSilently: { [weak self] key, id, destination in
                    self?.set(key, for: id, destination: destination)
                    return true
                },
                deleteSilently: { [weak self] id in
                    self?.remove(id)
                    return true
                }
            )
        }
    }

    @MainActor
    private struct SimulatedMac {
        let dir: URL
        let settings: AppSettings
        let plugins: PluginStore
        let history: RecentCapturesStore
        let vaultEngine: HistoryICloudSyncEngine
        let apiKeys: MemoryAPIKeyStore
        let sync: CloudSyncManager
    }

    @MainActor
    private func makeMac(name: String, root: URL, cloudDir: URL, iCloudKeychain: ICloudKeychainBox? = nil) -> SimulatedMac {
        let dir = root.appendingPathComponent(name, isDirectory: true)
        let settings = AppSettings(customDirectory: dir)
        let plugins = PluginStore(directoryURL: dir.appendingPathComponent("Plugins", isDirectory: true))
        let dekBox = KeyBox()
        let localHistoryKey = SymmetricKey(size: .bits256)
        let vault = HistoryICloudSyncEngine(
            customSyncDirectory: cloudDir,
            syncKeyLoader: { dekBox.load() },
            syncKeySaver: { iCloudKeychain?.add($0); return dekBox.save($0) },
            syncKeyDeleter: { dekBox.delete() },
            iCloudKeyLoader: { iCloudKeychain?.key($0) }
        )
        let history = RecentCapturesStore(baseDirectory: dir, indexKeyProvider: { localHistoryKey }, syncEngine: vault)
        let apiKeys = MemoryAPIKeyStore()
        let sync = CloudSyncManager(
            settings: settings,
            pluginStore: plugins,
            historyStore: history,
            vaultEngine: vault,
            apiKeyBridge: apiKeys.bridge,
            stateDirectory: dir
        )
        return SimulatedMac(dir: dir, settings: settings, plugins: plugins, history: history, vaultEngine: vault, apiKeys: apiKeys, sync: sync)
    }

    /// Stands in for iCloud Keychain: what one Mac saves reaches the others once `hasArrived` is set.
    private final class ICloudKeychainBox: @unchecked Sendable {
        private let lock = NSLock()
        private var keys: [String: SymmetricKey] = [:]
        private var arrived = false

        var hasArrived: Bool {
            get { lock.withLock { arrived } }
            set { lock.withLock { arrived = newValue } }
        }

        func add(_ key: SymmetricKey) {
            lock.withLock { keys[HistorySyncCrypto.keyFingerprint(for: key)] = key }
        }

        func key(_ fingerprint: String) -> SymmetricKey? {
            lock.withLock { arrived ? keys[fingerprint] : nil }
        }
    }

    // MARK: - 0. The Sync Key Travels by iCloud Keychain

    @MainActor
    func testSecondMacUnlocksByItselfOnceICloudKeychainBringsTheKey() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("PopSyncKeychain_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let cloudDir = root.appendingPathComponent("Cloud", isDirectory: true)
        let keychain = ICloudKeychainBox()
        let macA = makeMac(name: "MacA", root: root, cloudDir: cloudDir, iCloudKeychain: keychain)
        let macB = makeMac(name: "MacB", root: root, cloudDir: cloudDir, iCloudKeychain: keychain)

        macA.settings.iCloudSyncEnabled = true
        macA.settings.maxPrimaryActions = 7
        _ = await macA.sync.syncNowAndWait()

        // The key has not arrived: wait, and leave the cloud alone.
        let vaultFile = cloudDir.appendingPathComponent("vault.json")
        let vaultBefore = try Data(contentsOf: vaultFile)
        macB.settings.iCloudSyncEnabled = true
        guard case .needsUnlock = await macB.sync.syncNowAndWait() else { return XCTFail("Expected Mac B to wait for the key") }
        XCTAssertNotEqual(macB.settings.maxPrimaryActions, 7)
        XCTAssertEqual(try Data(contentsOf: vaultFile), vaultBefore)

        // It arrives: the next pass syncs without anybody typing anything.
        keychain.hasArrived = true
        guard case .synced = await macB.sync.syncNowAndWait() else { return XCTFail("Expected Mac B to sync") }
        XCTAssertEqual(macB.settings.maxPrimaryActions, 7)
        XCTAssertEqual(macB.sync.recoveryKey, macA.sync.recoveryKey)

        // Mac A starts a new vault: Mac B holds the old key and has to take the new one.
        let oldKey = macB.sync.recoveryKey
        if case .failure(let error) = await macA.sync.resetCloudVault() { XCTFail("Reset failed: \(error)") }
        guard case .synced = await macB.sync.syncNowAndWait() else { return XCTFail("Expected Mac B to follow the new vault") }
        XCTAssertNotEqual(macB.sync.recoveryKey, oldKey)
        XCTAssertEqual(macB.sync.recoveryKey, macA.sync.recoveryKey)
    }

    @MainActor
    func testKeyWithTheWrongFingerprintIsRefused() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("PopSyncWrongKey_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let cloudDir = root.appendingPathComponent("Cloud", isDirectory: true)
        let macA = makeMac(name: "MacA", root: root, cloudDir: cloudDir)
        macA.settings.iCloudSyncEnabled = true
        _ = await macA.sync.syncNowAndWait()

        let saved = KeyBox()
        let engine = HistoryICloudSyncEngine(
            customSyncDirectory: cloudDir,
            syncKeyLoader: { saved.load() },
            syncKeySaver: { saved.save($0) },
            syncKeyDeleter: {},
            iCloudKeyLoader: { _ in SymmetricKey(size: .bits256) }
        )
        let locked = engine.runVaultOperationSync(encryptionEnabled: true) { access in
            if case .needsUnlock = access { return true } else { return false }
        }
        XCTAssertTrue(locked)
        XCTAssertNil(saved.load(), "A key that does not open the vault must not replace this Mac's own")
    }

    // MARK: - 1. Settings Migration, Toggle Coherence & Backup Import Isolation

    @MainActor
    func testSyncSettingsMigrationCoherenceAndBackupIsolation() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PopSyncMigr_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        // Legacy settings.json without new unified `iCloudSync*` keys (history sync ON, local encryption OFF).
        let legacyJSON = """
        {
          "historyRetention": "30d",
          "historyEncryptionEnabled": false,
          "historyICloudSyncEnabled": true,
          "historyICloudSyncImages": false
        }
        """
        try Data(legacyJSON.utf8).write(to: dir.appendingPathComponent("settings.json"))

        let migrated = AppSettings(customDirectory: dir)
        XCTAssertTrue(migrated.iCloudSyncEnabled, "Legacy history sync ON must migrate master sync ON")
        XCTAssertTrue(migrated.iCloudSyncHistory, "Legacy history sync ON must migrate history sync item ON")
        XCTAssertTrue(migrated.historyICloudSyncEnabled)
        XCTAssertFalse(migrated.iCloudSyncEncryptionEnabled, "Legacy encryption OFF must be preserved to avoid vault mismatch")
        XCTAssertFalse(migrated.iCloudSyncAPIKeys, "API keys sync must stay OFF by default and cannot be ON without E2EE")
        XCTAssertFalse(migrated.historyICloudSyncImages)
        XCTAssertTrue(migrated.iCloudSyncAIConfig)

        // Fresh settings: enabling master sync must NOT force history retention out of .session!
        let freshDir = dir.appendingPathComponent("Fresh", isDirectory: true)
        let fresh = AppSettings(customDirectory: freshDir)
        XCTAssertEqual(fresh.historyRetention, .session)
        XCTAssertFalse(fresh.iCloudSyncEnabled)
        XCTAssertTrue(fresh.iCloudSyncEncryptionEnabled)
        XCTAssertFalse(fresh.iCloudSyncHistory)
        XCTAssertFalse(fresh.iCloudSyncAPIKeys)

        fresh.iCloudSyncEnabled = true
        XCTAssertEqual(fresh.historyRetention, .session, "Turning on config sync alone must keep history session-only")
        XCTAssertFalse(fresh.historyICloudSyncEnabled)

        // Enabling history sync upgrades retention to .oneMonth; returning to .session disables ONLY history sync!
        fresh.iCloudSyncHistory = true
        XCTAssertEqual(fresh.historyRetention, .oneMonth)
        XCTAssertTrue(fresh.historyICloudSyncEnabled)

        fresh.historyRetention = .session
        XCTAssertFalse(fresh.iCloudSyncHistory)
        XCTAssertFalse(fresh.historyICloudSyncEnabled)
        XCTAssertTrue(fresh.iCloudSyncEnabled, "Returning history to session-only must keep config sync enabled")

        // Turning off cloud encryption must force API key sync OFF and block re-enabling it.
        fresh.iCloudSyncAPIKeys = true
        XCTAssertTrue(fresh.iCloudSyncAPIKeys)
        fresh.iCloudSyncEncryptionEnabled = false
        XCTAssertFalse(fresh.iCloudSyncAPIKeys, "Disabling E2EE must immediately disable API key sync")
        fresh.iCloudSyncAPIKeys = true
        XCTAssertFalse(fresh.iCloudSyncAPIKeys, "API key sync must be rejected while E2EE is OFF")

        // External backup import must NEVER alter local iCloud sync flags!
        var imported = fresh.makeSnapshot()
        imported.iCloudSyncEnabled = false
        imported.iCloudSyncEncryptionEnabled = true
        imported.iCloudSyncAIConfig = false
        imported.iCloudSyncAPIKeys = true
        imported.iCloudSyncHistory = true
        _ = fresh.applyImportedSettings(imported) { _ in .notFound }
        XCTAssertTrue(fresh.iCloudSyncEnabled)
        XCTAssertFalse(fresh.iCloudSyncEncryptionEnabled)
        XCTAssertTrue(fresh.iCloudSyncAIConfig)
        XCTAssertFalse(fresh.iCloudSyncAPIKeys)
        XCTAssertFalse(fresh.iCloudSyncHistory)
    }

    // MARK: - 2. Multi-Mac E2EE Unified Sync: AI, Services, Actions, Preferences, Shortcuts & Conflict-Free Merge

    @MainActor
    func testUnifiedE2EESyncAcrossTwoMacsAndConflictFreePerSectionMerge() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("PopUnifiedSync_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let cloudDir = root.appendingPathComponent("iCloudDrive", isDirectory: true)

        let macA = makeMac(name: "MacA", root: root, cloudDir: cloudDir)
        let macB = makeMac(name: "MacB", root: root, cloudDir: cloudDir)

        // Mac A configures AI, Services, Actions, Preferences, Shortcuts, and History.
        macA.settings.preferredAIRoute = .directAPI
        let openRouter = APIProviderConfig(
            id: "api.openrouter",
            name: "OpenRouter",
            protocolKind: .openAICompatible,
            baseURL: "https://openrouter.ai/api/v1",
            model: "anthropic/claude-sonnet-4",
            supportsVision: true,
            requiresAPIKey: true
        )
        macA.settings.apiProviders.append(openRouter)
        macA.settings.activeAPIProviderID = "api.openrouter"
        macA.settings.aiPromptOverrides["ai.summarize"] = "用三条要点极简总结：{{input}}"
        macA.settings.promptActions.append(CustomPromptAction(
            id: "prompt.code_review",
            title: "代码审查",
            symbolName: "ladybug",
            supportedKinds: [.text],
            promptTemplate: "审查以下代码潜在 Bug：\n{{input}}",
            pinToPrimaryBar: true
        ))
        // Add an enabled custom CLI on Mac A to verify AGENTS.md rule 5 disables it on Mac B.
        macA.settings.cliConfigs.append(CLIToolConfig(
            id: "cli.custom.helper",
            name: "Custom CLI",
            kind: .custom,
            executableNameOrPath: "/usr/local/bin/my-ai",
            isEnabled: true,
            displayMode: .floatingCard,
            customCommandTemplate: "my-ai --ask"
        ))

        macA.settings.defaultTranslationTarget = .en
        macA.settings.searchEngines.append(SearchEngineConfig(
            id: "search.kagi",
            name: "Kagi",
            urlTemplate: "https://kagi.com/search?q={{query}}"
        ))
        macA.settings.activeSearchEngineID = "search.kagi"

        macA.settings.maxPrimaryActions = 7
        macA.settings.showsWordCountBadge = true
        macA.settings.actionFolders = [ActionFolder(id: "folder.dev", title: "开发工具", actionIDs: ["builtin.copy_plain"])]
        macA.settings.smartDetection.detectCron = false

        macA.settings.appearancePreset = .dark
        macA.settings.autoCopyAfterOCR = true
        macA.settings.imageCardAnchor = .bottomRight
        macA.settings.appRules = [AppRule(bundleIdentifier: "com.example.reader", appName: "Reader", shortcutOnly: true)]

        let customBrushKey = HotKeyShortcut(keyCode: UInt32(kVK_ANSI_B), carbonModifiers: UInt32(optionKey | shiftKey))
        macA.settings.setShortcut(customBrushKey, for: .smartBrush)

        macA.settings.iCloudSyncEnabled = true
        macA.settings.iCloudSyncHistory = true
        macA.history.restore(
            retention: .forever,
            maxItems: 100,
            encryptionEnabled: true,
            iCloudSyncEnabled: true,
            cloudEncryptionEnabled: true,
            iCloudSyncImages: true
        )
        macA.history.record(CapturePayload(source: .brushOCR, text: "来自 Mac A 的同步历史", anchorRectOnScreen: .zero, screenFrame: .zero))

        let stateA = await macA.sync.syncNowAndWait()
        if case .synced = stateA {} else {
            XCTFail("Expected Mac A synced, got \(stateA)")
        }

        // Verify all cloud section files are truly E2EE encrypted (zero plaintext leakage!).
        let aiSectionBytes = try Data(contentsOf: cloudDir.appendingPathComponent("config/ai.section"))
        XCTAssertTrue(HistoryEnvelope.looksEncrypted(aiSectionBytes))
        XCTAssertNil(aiSectionBytes.range(of: Data("openrouter.ai".utf8)), "AI config in cloud must be encrypted")
        XCTAssertNil(aiSectionBytes.range(of: Data("代码审查".utf8)), "Prompt templates in cloud must be encrypted")

        let passRes = await macA.sync.setSyncPassphrase("UnifiedPassphrase2026!")
        if case .failure(let err) = passRes { XCTFail("Set passphrase failed: \(err)") }

        // Fresh Mac B turns on sync WITHOUT key -> must block in .needsUnlock and NEVER overwrite Mac A's config!
        macB.settings.iCloudSyncEnabled = true
        macB.settings.iCloudSyncHistory = true
        macB.history.restore(
            retention: .forever,
            maxItems: 100,
            encryptionEnabled: true,
            iCloudSyncEnabled: true,
            cloudEncryptionEnabled: true,
            iCloudSyncImages: true
        )
        let blockedB = await macB.sync.syncNowAndWait()
        if case .needsUnlock(_, let hasPass) = blockedB {
            XCTAssertTrue(hasPass)
        } else {
            XCTFail("Expected Mac B .needsUnlock, got \(blockedB)")
        }

        // Mac B unlocks with passphrase -> pulls ALL config categories + history!
        let unlockB = await macB.sync.unlockVault(secret: "UnifiedPassphrase2026!")
        if case .failure(let err) = unlockB { XCTFail("Unlock failed: \(err)") }

        XCTAssertEqual(macB.settings.preferredAIRoute, .directAPI)
        XCTAssertEqual(macB.settings.activeAPIProviderID, "api.openrouter")
        XCTAssertTrue(macB.settings.apiProviders.contains(where: { $0.id == "api.openrouter" }))
        XCTAssertEqual(macB.settings.aiPromptOverrides["ai.summarize"], "用三条要点极简总结：{{input}}")
        XCTAssertTrue(macB.settings.promptActions.contains(where: { $0.id == "prompt.code_review" }))

        // Security invariant: Mac A's new custom CLI arrives DISABLED on Mac B!
        let customCLIB = try XCTUnwrap(macB.settings.cliConfigs.first(where: { $0.id == "cli.custom.helper" }))
        XCTAssertFalse(customCLIB.isEnabled, "New custom CLI synced from another Mac must arrive disabled until confirmed")
        XCTAssertNotNil(macB.sync.lastSyncNotice)

        // Services, Actions, Preferences, Shortcuts & History all arrived!
        XCTAssertEqual(macB.settings.defaultTranslationTarget, .en)
        XCTAssertEqual(macB.settings.activeSearchEngineID, "search.kagi")
        XCTAssertEqual(macB.settings.maxPrimaryActions, 7)
        XCTAssertTrue(macB.settings.showsWordCountBadge)
        XCTAssertEqual(macB.settings.actionFolders.map(\.id), ["folder.dev"])
        XCTAssertFalse(macB.settings.smartDetection.detectCron)
        XCTAssertEqual(macB.settings.appearancePreset, .dark)
        XCTAssertTrue(macB.settings.autoCopyAfterOCR)
        XCTAssertEqual(macB.settings.imageCardAnchor, .bottomRight)
        XCTAssertEqual(macB.settings.appRules.map(\.bundleIdentifier), ["com.example.reader"])
        XCTAssertEqual(macB.settings.shortcut(for: .smartBrush), customBrushKey)
        XCTAssertEqual(macB.history.items.first?.text, "来自 Mac A 的同步历史")

        // No ping-pong loop: subsequent syncs on Mac B then Mac A must NOT disable Mac A's custom CLI!
        _ = await macB.sync.syncNowAndWait()
        _ = await macA.sync.syncNowAndWait()
        XCTAssertEqual(macA.settings.cliConfigs.first(where: { $0.id == "cli.custom.helper" })?.isEnabled, true,
                       "Local sanitization on Mac B must never bounce back and disable Mac A's CLI")

        // Conflict-free concurrent edits on DIFFERENT sections:
        // Mac A changes a shortcut while Mac B edits AI prompt override!
        let newHistoryKey = HotKeyShortcut(keyCode: UInt32(kVK_ANSI_Y), carbonModifiers: UInt32(optionKey | cmdKey))
        macA.settings.setShortcut(newHistoryKey, for: .showHistory)
        macB.settings.aiPromptOverrides["ai.explain"] = "面向资深工程师简洁解释：{{input}}"

        _ = await macA.sync.syncNowAndWait()
        _ = await macB.sync.syncNowAndWait()
        _ = await macA.sync.syncNowAndWait()

        // Both Macs converge with BOTH changes intact!
        XCTAssertEqual(macA.settings.shortcut(for: .showHistory), newHistoryKey)
        XCTAssertEqual(macB.settings.shortcut(for: .showHistory), newHistoryKey)
        XCTAssertEqual(macA.settings.aiPromptOverrides["ai.explain"], "面向资深工程师简洁解释：{{input}}")
        XCTAssertEqual(macB.settings.aiPromptOverrides["ai.explain"], "面向资深工程师简洁解释：{{input}}")
    }

    // MARK: - 3. Selective Sync Scope Isolation (Per-Category Checkboxes)

    @MainActor
    func testSelectiveSyncScopeRespectsDisabledCategories() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("PopScope_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let cloudDir = root.appendingPathComponent("iCloudDrive", isDirectory: true)

        let macA = makeMac(name: "MacA", root: root, cloudDir: cloudDir)
        let macB = makeMac(name: "MacB", root: root, cloudDir: cloudDir)

        macA.settings.iCloudSyncEnabled = true
        macA.settings.iCloudSyncEncryptionEnabled = false // Plaintext mode for quick scope test
        macA.settings.appearancePreset = .dark
        macA.settings.activeAPIProviderID = "api.deepseek"
        _ = await macA.sync.syncNowAndWait()

        // Mac B opts OUT of preferences sync (wants .light locally) but opts IN to AI config sync.
        macB.settings.appearancePreset = .light
        macB.settings.iCloudSyncPreferences = false
        macB.settings.iCloudSyncAIConfig = true
        macB.settings.iCloudSyncEncryptionEnabled = false
        macB.settings.iCloudSyncEnabled = true
        _ = await macB.sync.syncNowAndWait()

        XCTAssertEqual(macB.settings.activeAPIProviderID, "api.deepseek", "Enabled AI config category must sync")
        XCTAssertEqual(macB.settings.appearancePreset, .light, "Unchecked preferences category must NOT be overwritten")
    }

    // MARK: - 4. Plugin Sync Mandatory Full-Source Code Review Gate (AGENTS.md Rule 5)

    @MainActor
    func testSyncedPluginsAlwaysRequireReviewBeforeSavingLocally() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("PopPluginSync_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let cloudDir = root.appendingPathComponent("iCloudDrive", isDirectory: true)

        let macA = makeMac(name: "MacA", root: root, cloudDir: cloudDir)
        let macB = makeMac(name: "MacB", root: root, cloudDir: cloudDir)

        let urlSource = """
        # popallinone-plugin
        id: github-code-search
        name: GitHub 搜索
        icon: kubai:search
        inputs: text
        url: https://github.com/search?q=***
        """
        let scriptSource = """
        # popallinone-plugin
        id: word-upper
        name: 脚本转大写
        icon: kubai:code
        inputs: text
        output: copy
        shell: |
          echo "$POP_TEXT" | tr '[:lower:]' '[:upper:]'
        """
        try macA.plugins.saveApprovedPlugin(try PluginParser.parse(urlSource))
        try macA.plugins.saveApprovedPlugin(try PluginParser.parse(scriptSource))

        macA.settings.iCloudSyncEnabled = true
        _ = await macA.sync.syncNowAndWait()
        let key = try XCTUnwrap(macA.sync.recoveryKey)

        macB.settings.iCloudSyncEnabled = true
        _ = await macB.sync.syncNowAndWait() // hits .needsUnlock
        let unlock = await macB.sync.unlockVault(secret: key)
        if case .failure(let err) = unlock { XCTFail("Unlock failed: \(err)") }

        // ZERO plugins may be written silently to disk on Mac B!
        XCTAssertTrue(macB.plugins.plugins.isEmpty, "AGENTS.md rule 5: synced plugins must NEVER bypass full-source review")
        XCTAssertEqual(Set(macB.sync.pendingPlugins.map(\.id)), Set(["github-code-search", "word-upper"]))

        // Simulate user approving `github-code-search` through review and dismissing `word-upper`.
        let approved = try XCTUnwrap(macB.sync.pendingPlugins.first(where: { $0.id == "github-code-search" })?.plugin)
        try macB.plugins.saveApprovedPlugin(approved)
        macB.sync.dismissPendingPlugins()

        _ = await macB.sync.syncNowAndWait()
        XCTAssertEqual(macB.plugins.plugins.map(\.id), ["github-code-search"])
        XCTAssertTrue(macB.sync.pendingPlugins.isEmpty, "Approved and dismissed plugins should not re-prompt for identical source")

        // Mac A deletes `github-code-search` -> tombstone deletes synced copy on Mac B!
        macA.sync.start()
        try await Task.sleep(nanoseconds: 20_000_000)
        macA.plugins.deletePlugin(id: "github-code-search")
        _ = await macA.sync.syncNowAndWait()
        _ = await macB.sync.syncNowAndWait()
        XCTAssertNil(macB.plugins.plugin(id: "github-code-search"), "Plugin deletion tombstone must propagate to Mac B")
    }

    /// A pass works on a copy of the sync state. What was deleted here while it ran used to be forgotten with that copy, so the
    /// plugin stayed on the other Mac and the API key even came back on this one.
    @MainActor
    func testDeletionsDuringASyncPassAreKept() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("PopSyncRace_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let cloudDir = root.appendingPathComponent("iCloudDrive", isDirectory: true)
        let macA = makeMac(name: "MacA", root: root, cloudDir: cloudDir), macB = makeMac(name: "MacB", root: root, cloudDir: cloudDir)
        let plugin = try PluginParser.parse("""
        # popallinone-plugin
        id: github-code-search
        name: GitHub
        icon: kubai:search
        inputs: text
        url: https://github.com/search?q=***
        """)
        try macA.plugins.saveApprovedPlugin(plugin)
        macA.apiKeys.set("sk-test", for: "api.openai", destination: "https://api.openai.com/v1")
        for mac in [macA, macB] {
            mac.settings.iCloudSyncEncryptionEnabled = true
            mac.settings.iCloudSyncAPIKeys = true
            mac.settings.iCloudSyncEnabled = true
            _ = await mac.sync.syncNowAndWait()
        }
        if case .failure(let error) = await macB.sync.unlockVault(secret: try XCTUnwrap(macA.sync.recoveryKey)) { XCTFail("\(error)") }
        try macB.plugins.saveApprovedPlugin(plugin)
        _ = await macB.sync.syncNowAndWait()
        XCTAssertNotNil(macB.apiKeys.get("api.openai"))

        macA.sync.start() // begins a pass of its own
        while macA.sync.syncState != .syncing { await Task.yield() }
        // The pass is away from the main actor now and cannot end before this lets go of it.
        macA.plugins.deletePlugin(id: plugin.id)
        macA.apiKeys.remove("api.openai")
        macA.sync.handleLocalAPIKeyMutated(providerID: "api.openai", isDeleted: true)

        _ = await macA.sync.syncNowAndWait()
        XCTAssertTrue(macA.sync.pendingPlugins.isEmpty, "a deleted plugin must not be offered again")
        XCTAssertNil(macA.apiKeys.get("api.openai"), "a deleted key must not come back")
        _ = await macB.sync.syncNowAndWait()
        XCTAssertNil(macB.plugins.plugin(id: plugin.id))
        XCTAssertNil(macB.apiKeys.get("api.openai"))
    }

    // MARK: - 5. E2EE-Only Host-Bound API Keys Sync & Fail-Closed Deletion When E2EE Turned Off

    @MainActor
    func testE2EEOnlyAPIKeySyncHostBindingAndFailClosedOnEncryptionOff() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("PopKeySync_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let cloudDir = root.appendingPathComponent("iCloudDrive", isDirectory: true)

        let macA = makeMac(name: "MacA", root: root, cloudDir: cloudDir)
        let macB = makeMac(name: "MacB", root: root, cloudDir: cloudDir)

        // Mac A adds a brand-new provider + saves API keys for both OpenAI and the new provider.
        let openRouter = APIProviderConfig(
            id: "api.openrouter",
            name: "OpenRouter",
            protocolKind: .openAICompatible,
            baseURL: "https://openrouter.ai/api/v1",
            model: "openai/gpt-4.1-mini",
            supportsVision: true,
            requiresAPIKey: true
        )
        macA.settings.apiProviders.append(openRouter)
        macA.apiKeys.set("sk-secret-openai-999", for: "api.openai", destination: "https://api.openai.com/v1")
        macA.apiKeys.set("sk-or-v1-secret-777", for: "api.openrouter", destination: "https://openrouter.ai/api/v1")

        macA.settings.iCloudSyncEncryptionEnabled = true
        macA.settings.iCloudSyncAPIKeys = true
        macA.settings.iCloudSyncEnabled = true
        _ = await macA.sync.syncNowAndWait()

        // Cloud secrets file MUST be encrypted (never plaintext!).
        let secretsURL = cloudDir.appendingPathComponent("config/secrets.section")
        let rawSecrets = try Data(contentsOf: secretsURL)
        XCTAssertTrue(HistoryEnvelope.looksEncrypted(rawSecrets))
        XCTAssertNil(rawSecrets.range(of: Data("sk-secret-openai-999".utf8)))
        XCTAssertNil(rawSecrets.range(of: Data("sk-or-v1-secret-777".utf8)))

        let recoveryKey = try XCTUnwrap(macA.sync.recoveryKey)

        // Mac B enables sync + API key sync, unlocks -> receives BOTH keys (including brand-new api.openrouter!) on FIRST pass!
        macB.settings.iCloudSyncEncryptionEnabled = true
        macB.settings.iCloudSyncAPIKeys = true
        macB.settings.iCloudSyncEnabled = true
        _ = await macB.sync.syncNowAndWait()
        let unlock = await macB.sync.unlockVault(secret: recoveryKey)
        if case .failure(let err) = unlock { XCTFail("Unlock failed: \(err)") }

        let openaiB = try XCTUnwrap(macB.apiKeys.get("api.openai"))
        XCTAssertEqual(openaiB.key, "sk-secret-openai-999")
        XCTAssertEqual(openaiB.boundHost, "https://api.openai.com")

        let orB = try XCTUnwrap(macB.apiKeys.get("api.openrouter"))
        XCTAssertEqual(orB.key, "sk-or-v1-secret-777")
        XCTAssertEqual(orB.boundHost, "https://openrouter.ai")

        // Concurrent per-key merge: Mac A adds DeepSeek key while Mac B rotates OpenAI key!
        try await Task.sleep(nanoseconds: 20_000_000)
        macA.apiKeys.set("sk-deepseek-111", for: "api.deepseek", destination: "https://api.deepseek.com/v1")
        macA.sync.handleLocalAPIKeyMutated(providerID: "api.deepseek", isDeleted: false)
        macB.apiKeys.set("sk-openai-rotated-222", for: "api.openai", destination: "https://api.openai.com/v1")
        macB.sync.handleLocalAPIKeyMutated(providerID: "api.openai", isDeleted: false)

        _ = await macA.sync.syncNowAndWait()
        _ = await macB.sync.syncNowAndWait()
        _ = await macA.sync.syncNowAndWait()

        XCTAssertEqual(macA.apiKeys.get("api.openai")?.key, "sk-openai-rotated-222")
        XCTAssertEqual(macB.apiKeys.get("api.deepseek")?.key, "sk-deepseek-111")

        // Deletion tombstone propagation for API keys!
        try await Task.sleep(nanoseconds: 20_000_000)
        macB.apiKeys.remove("api.openrouter")
        macB.sync.handleLocalAPIKeyMutated(providerID: "api.openrouter", isDeleted: true)
        _ = await macB.sync.syncNowAndWait()
        _ = await macA.sync.syncNowAndWait()
        XCTAssertNil(macA.apiKeys.get("api.openrouter"), "Deleted API key tombstone must propagate to Mac A")

        // Turning OFF E2EE must disable API key sync AND delete cloud secrets.section (fail-closed)!
        macA.settings.iCloudSyncEncryptionEnabled = false
        XCTAssertFalse(macA.settings.iCloudSyncAPIKeys)
        _ = await macA.sync.syncNowAndWait(forceRewriteEncryptionMode: true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: secretsURL.path),
                       "Turning OFF E2EE must delete secrets.section from iCloud so keys are never stored unencrypted")
    }

    // MARK: - 6. Corner Cases: Evicted `.icloud` Placeholders Must NEVER Overwrite Vault or Config

    @MainActor
    func testEvictedICloudPlaceholdersNeverOverwriteVaultOrSections() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("PopEvicted_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let cloudDir = root.appendingPathComponent("iCloudDrive", isDirectory: true)
        try FileManager.default.createDirectory(at: cloudDir, withIntermediateDirectories: true)

        // Case A: `.vault.json.icloud` exists while `vault.json` is not downloaded yet.
        let vaultPlaceholder = cloudDir.appendingPathComponent(".vault.json.icloud")
        try Data("evicted-placeholder".utf8).write(to: vaultPlaceholder)

        let macA = makeMac(name: "MacA", root: root, cloudDir: cloudDir)
        macA.settings.iCloudSyncEnabled = true
        let stateVaultPending = await macA.sync.syncNowAndWait()
        XCTAssertEqual(stateVaultPending, .downloading, "Evicted .vault.json.icloud must pause in .downloading")
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: cloudDir.appendingPathComponent("vault.json").path),
            "Must NEVER initialize a brand new vault.json while .vault.json.icloud is pending download!"
        )

        // Remove vault placeholder so vault initializes, then simulate evicted `.ai.section.icloud`.
        try FileManager.default.removeItem(at: vaultPlaceholder)
        let configDir = cloudDir.appendingPathComponent("config", isDirectory: true)
        try FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true)
        let aiPlaceholder = configDir.appendingPathComponent(".ai.section.icloud")
        try Data("evicted-ai".utf8).write(to: aiPlaceholder)

        macA.settings.activeAPIProviderID = "api.deepseek"
        _ = await macA.sync.syncNowAndWait()
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: configDir.appendingPathComponent("ai.section").path),
            "Must NEVER overwrite an evicted .ai.section.icloud placeholder!"
        )
        XCTAssertTrue(
            macA.sync.lastSyncNotice?.contains("downloading from iCloud") == true
                || macA.sync.lastSyncNotice?.contains("正在从 iCloud 下载") == true
        )
    }

    // MARK: - 7. Corner Cases: Future Schema Version & Corrupted/Tampered Cloud Files Fail Closed

    @MainActor
    func testFutureSchemaVersionsAndCorruptedCloudFilesNeverGetOverwritten() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("PopSchemaGuard_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let cloudDir = root.appendingPathComponent("iCloudDrive", isDirectory: true)
        try FileManager.default.createDirectory(at: cloudDir, withIntermediateDirectories: true)

        // 1) Future v99 `vault.json` -> MUST fail closed with `.incompatibleVersion(99)` and preserve bytes!
        let futureVaultJSON = """
        {
          "schemaVersion": 99,
          "vaultID": "\(UUID().uuidString)",
          "encryptionEnabled": true,
          "createdAt": 1760000000,
          "updatedAt": 1760000000,
          "futureField": "v99-quantum-kdf"
        }
        """
        let vaultURL = cloudDir.appendingPathComponent("vault.json")
        try Data(futureVaultJSON.utf8).write(to: vaultURL)

        let macA = makeMac(name: "MacA", root: root, cloudDir: cloudDir)
        macA.settings.iCloudSyncEnabled = true
        let stateV99 = await macA.sync.syncNowAndWait()
        XCTAssertEqual(stateV99, .incompatibleVersion(remoteVersion: 99))
        XCTAssertEqual(try Data(contentsOf: vaultURL), Data(futureVaultJSON.utf8), "Future vault.json must remain untouched")

        // 2) Corrupted `vault.json` -> MUST fail closed with `.error` and NEVER overwrite!
        let badVault = Data("{corrupted-vault-json!!!".utf8)
        try badVault.write(to: vaultURL)
        let stateCorrupt = await macA.sync.syncNowAndWait()
        if case .error = stateCorrupt {} else {
            XCTFail("Expected .error for corrupted vault.json, got \(stateCorrupt)")
        }
        XCTAssertEqual(try Data(contentsOf: vaultURL), badVault, "Corrupted vault.json must NOT be overwritten")

        // 3) Future v99 `config/ai.section` & corrupted `config/shortcuts.section` inside a valid vault!
        try FileManager.default.removeItem(at: vaultURL)
        macA.settings.iCloudSyncEncryptionEnabled = true
        _ = await macA.sync.syncNowAndWait()
        let activeDEK = try XCTUnwrap(macA.vaultEngine.currentActiveDEK())

        let aiURL = cloudDir.appendingPathComponent("config/ai.section")
        let futureAISectionJSON = """
        {
          "schemaVersion": 99,
          "category": "ai",
          "updatedAt": 1760000000,
          "logicalClock": 50,
          "originDeviceID": "future-mac",
          "contentHash": "deadbeef",
          "payload": { "brandNewRequiredFieldOnlyInV99": true }
        }
        """
        let sealedFutureAI = try HistoryEnvelope.seal(Data(futureAISectionJSON.utf8), encryptingWith: activeDEK)
        try sealedFutureAI.write(to: aiURL)

        let shortcutsURL = cloudDir.appendingPathComponent("config/shortcuts.section")
        let tamperedShortcuts = Data("PAIOHIST\u{01}\u{00}".utf8) + Data(repeating: 0xCC, count: 48)
        try tamperedShortcuts.write(to: shortcutsURL)

        macA.settings.activeAPIProviderID = "api.gemini"
        _ = await macA.sync.syncNowAndWait()

        XCTAssertEqual(try Data(contentsOf: aiURL), sealedFutureAI, "Newer v99 ai.section must NOT be overwritten by v1 client")
        XCTAssertEqual(try Data(contentsOf: shortcutsURL), tamperedShortcuts, "Corrupted shortcuts.section must NOT be overwritten")
        XCTAssertTrue(
            macA.sync.lastSyncNotice?.contains("newer version (v99)") == true
                || macA.sync.lastSyncNotice?.contains("更新版本（v99）") == true
        )
        XCTAssertTrue(
            macA.sync.lastSyncNotice?.contains("failed cloud verification") == true
                || macA.sync.lastSyncNotice?.contains("云端校验异常") == true
        )
    }

    // MARK: - 8. Corner Case: Fail-Closed Against Silent Encryption Downgrade

    @MainActor
    func testEncryptionDowngradeProtectionAndExplicitUpgrade() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("PopDowngrade_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let cloudDir = root.appendingPathComponent("iCloudDrive", isDirectory: true)

        let macA = makeMac(name: "MacA", root: root, cloudDir: cloudDir)
        let macB = makeMac(name: "MacB", root: root, cloudDir: cloudDir)

        // Mac A creates an UNENCRYPTED cloud vault.
        macA.settings.iCloudSyncEncryptionEnabled = false
        macA.settings.iCloudSyncEnabled = true
        macA.settings.activeAPIProviderID = "api.deepseek"
        _ = await macA.sync.syncNowAndWait()

        // Mac B has E2EE ON (default!) and sensitive data: MUST NOT silently downgrade to plaintext!
        macB.settings.iCloudSyncEncryptionEnabled = true
        macB.settings.iCloudSyncEnabled = true
        macB.settings.promptActions.append(CustomPromptAction(
            id: "prompt.confidential",
            title: "机密提示词",
            symbolName: "lock",
            supportedKinds: [.text],
            promptTemplate: "SUPER-SECRET-PROMPT-CONTENT",
            pinToPrimaryBar: true
        ))
        let stateB = await macB.sync.syncNowAndWait()
        XCTAssertEqual(stateB, .encryptionModeMismatch(cloudIsEncrypted: false))

        // Verify Mac B's secret prompt was NEVER uploaded in plaintext!
        let aiBytesBefore = try Data(contentsOf: cloudDir.appendingPathComponent("config/ai.section"))
        XCTAssertNil(aiBytesBefore.range(of: Data("SUPER-SECRET-PROMPT-CONTENT".utf8)))

        // User explicitly chooses "升级云端为端到端加密" -> vault & all files are now AES-256-GCM encrypted!
        let upgraded = await macB.sync.upgradeCloudVaultToEncrypted()
        if case .synced = upgraded {} else {
            XCTFail("Expected .synced after explicit encryption upgrade, got \(upgraded)")
        }
        let aiBytesAfter = try Data(contentsOf: cloudDir.appendingPathComponent("config/ai.section"))
        XCTAssertTrue(HistoryEnvelope.looksEncrypted(aiBytesAfter))
        XCTAssertNil(aiBytesAfter.range(of: Data("SUPER-SECRET-PROMPT-CONTENT".utf8)))
    }

    // MARK: - 9. Corner Case: True 3-Way Offline Concurrent Merge Inside the SAME Section + Deletion Propagation

    @MainActor
    func testTrueThreeWayOfflineConcurrentMergeInsideSameSectionAndDeletion() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Pop3Way_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let cloudDir = root.appendingPathComponent("iCloudDrive", isDirectory: true)

        let macA = makeMac(name: "MacA", root: root, cloudDir: cloudDir)
        let macB = makeMac(name: "MacB", root: root, cloudDir: cloudDir)

        // Establish common synced baseline on both Macs with a shared custom prompt `prompt.shared_delete`.
        let sharedPrompt = CustomPromptAction(
            id: "prompt.shared_delete",
            title: "待删除模板",
            symbolName: "trash",
            supportedKinds: [.text],
            promptTemplate: "old",
            pinToPrimaryBar: false
        )
        macA.settings.promptActions.append(sharedPrompt)
        macA.settings.iCloudSyncEnabled = true
        _ = await macA.sync.syncNowAndWait()
        let key = try XCTUnwrap(macA.sync.recoveryKey)

        macB.settings.iCloudSyncEnabled = true
        _ = await macB.sync.syncNowAndWait()
        _ = await macB.sync.unlockVault(secret: key)
        XCTAssertTrue(macB.settings.promptActions.contains(where: { $0.id == "prompt.shared_delete" }))

        // NOW BOTH MACS GO OFFLINE AND EDIT THE EXACT SAME SECTIONS CONCURRENTLY!
        // Mac A edits:
        macA.settings.apiProviders.append(APIProviderConfig(
            id: "api.openrouter", name: "OpenRouter", protocolKind: .openAICompatible,
            baseURL: "https://openrouter.ai/api/v1", model: "openai/gpt-4.1", supportsVision: true, requiresAPIKey: true
        ))
        macA.settings.promptActions.removeAll { $0.id == "prompt.shared_delete" } // Explicit deletion!
        macA.settings.promptActions.append(CustomPromptAction(
            id: "prompt.macA", title: "论文润色", symbolName: "sparkles",
            supportedKinds: [.text], promptTemplate: "A: {{input}}", pinToPrimaryBar: true
        ))
        macA.settings.aiPromptOverrides["ai.summarize"] = "Mac A summary"
        macA.settings.searchEngines.append(SearchEngineConfig(id: "search.kagi", name: "Kagi", urlTemplate: "https://kagi.com/search?q={{query}}"))
        macA.settings.smartDetection.detectCron = false
        macA.settings.appRules.append(AppRule(bundleIdentifier: "com.app.alpha", appName: "Alpha", shortcutOnly: true))
        let keyA = HotKeyShortcut(keyCode: UInt32(kVK_ANSI_H), carbonModifiers: UInt32(controlKey | optionKey))
        macA.settings.setShortcut(keyA, for: .showHistory)

        // Mac B edits (SAME sections concurrently while offline!):
        macB.settings.apiProviders.append(APIProviderConfig(
            id: "api.groq", name: "Groq", protocolKind: .openAICompatible,
            baseURL: "https://api.groq.com/openai/v1", model: "llama-3.3-70b", supportsVision: false, requiresAPIKey: true
        ))
        macB.settings.promptActions.append(CustomPromptAction(
            id: "prompt.macB", title: "SQL 优化", symbolName: "cylinder",
            supportedKinds: [.text], promptTemplate: "B: {{input}}", pinToPrimaryBar: false
        ))
        macB.settings.aiPromptOverrides["ai.explain"] = "Mac B explain"
        macB.settings.searchEngines.append(SearchEngineConfig(id: "search.brave_custom", name: "Brave Web", urlTemplate: "https://search.brave.com/search?q={{query}}"))
        macB.settings.smartDetection.detectPhones = false
        macB.settings.appRules.append(AppRule(bundleIdentifier: "com.app.beta", appName: "Beta", disableSelectionPopup: true))
        let keyB = HotKeyShortcut(keyCode: UInt32(kVK_ANSI_D), carbonModifiers: UInt32(optionKey | shiftKey))
        macB.settings.setShortcut(keyB, for: .smartBrush)

        // Reconnect: Mac A pushes, Mac B performs 3-way merge & pushes unified result, Mac A pulls unified result!
        _ = await macA.sync.syncNowAndWait()
        _ = await macB.sync.syncNowAndWait()
        _ = await macA.sync.syncNowAndWait()

        // Verify BOTH Macs converge with EVERY SINGLE non-overlapping edit preserved AND deletion honored!
        for mac in [macA, macB] {
            let apiIDs = Set(mac.settings.apiProviders.map(\.id))
            XCTAssertTrue(apiIDs.contains("api.openrouter"), "Mac A's API provider must survive 3-way merge")
            XCTAssertTrue(apiIDs.contains("api.groq"), "Mac B's API provider must survive 3-way merge")

            let promptIDs = Set(mac.settings.promptActions.map(\.id))
            XCTAssertTrue(promptIDs.contains("prompt.macA"))
            XCTAssertTrue(promptIDs.contains("prompt.macB"))
            XCTAssertFalse(promptIDs.contains("prompt.shared_delete"), "Mac A's explicit deletion must NOT be resurrected")

            XCTAssertEqual(mac.settings.aiPromptOverrides["ai.summarize"], "Mac A summary")
            XCTAssertEqual(mac.settings.aiPromptOverrides["ai.explain"], "Mac B explain")

            let searchIDs = Set(mac.settings.searchEngines.map(\.id))
            XCTAssertTrue(searchIDs.contains("search.kagi"))
            XCTAssertTrue(searchIDs.contains("search.brave_custom"))

            XCTAssertFalse(mac.settings.smartDetection.detectCron)
            XCTAssertFalse(mac.settings.smartDetection.detectPhones)

            let ruleIDs = Set(mac.settings.appRules.map(\.bundleIdentifier))
            XCTAssertTrue(ruleIDs.contains("com.app.alpha"))
            XCTAssertTrue(ruleIDs.contains("com.app.beta"))

            XCTAssertEqual(mac.settings.shortcut(for: .showHistory), keyA)
            XCTAssertEqual(mac.settings.shortcut(for: .smartBrush), keyB)
        }
    }

    // MARK: - 10. Corner Case: Pre-Sync Rolling Backup Rollback, State `.bak` Recovery, Clock Skew & Blob GC Guard

    @MainActor
    func testPreSyncBackupRollbackStateRecoveryClockSkewAndPendingBlobGCGuard() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("PopSafetyNet_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let cloudDir = root.appendingPathComponent("iCloudDrive", isDirectory: true)

        let macA = makeMac(name: "MacA", root: root, cloudDir: cloudDir)
        let macB = makeMac(name: "MacB", root: root, cloudDir: cloudDir)

        // Mac B has its own local appearance (.light) and custom prompt BEFORE joining sync.
        macB.settings.appearancePreset = .light
        macA.settings.appearancePreset = .dark
        macA.settings.iCloudSyncEnabled = true
        _ = await macA.sync.syncNowAndWait()
        let key = try XCTUnwrap(macA.sync.recoveryKey)

        // Even if cloud `preferences.section` has an absurd +72h future wall-clock skew (at logicalClock 2),
        // Mac B pulls it cleanly (creating a pre-sync backup of `.light`) and can STILL override it later via Lamport clock 3!
        let prefURL = cloudDir.appendingPathComponent("config/preferences.section")
        let dek = try XCTUnwrap(macA.vaultEngine.currentActiveDEK())
        let skewedPref = SyncedPreferencesConfig(from: macA.settings.makeSnapshot())
        let skewedEnv = CloudConfigSectionEnvelope(
            category: .preferences,
            updatedAt: Date().addingTimeInterval(72 * 3600), // Broken future clock (+72h)!
            logicalClock: 2,
            originDeviceID: "skewed-mac",
            contentHash: ConfigICloudSyncEngine.canonicalHash(skewedPref),
            payload: skewedPref
        )
        let sealedSkewed = try HistoryEnvelope.seal(
            try ConfigICloudSyncEngine.canonicalJSONEncoder().encode(skewedEnv),
            encryptingWith: dek
        )
        try sealedSkewed.write(to: prefURL)

        macB.settings.iCloudSyncEnabled = true
        _ = await macB.sync.syncNowAndWait()
        _ = await macB.sync.unlockVault(secret: key)

        XCTAssertEqual(macB.settings.appearancePreset, .dark)
        XCTAssertGreaterThanOrEqual(macB.sync.preSyncBackupCount, 1, "Applying remote settings must auto-create a pre-sync safety snapshot")

        // One-click rollback restores Mac B's exact pre-sync local appearance (.light)!
        let restore = macB.sync.restoreLatestPreSyncBackup()
        XCTAssertTrue(restore.didRestoreSettings)
        XCTAssertEqual(macB.settings.appearancePreset, .light)

        // Push Mac B's rollback -> Lamport clock 2 beats skewed clock 1 even though Mac A had +72h future wall-clock!
        _ = await macB.sync.syncNowAndWait()
        _ = await macA.sync.syncNowAndWait()
        XCTAssertEqual(macA.settings.appearancePreset, .light, "Lamport logical clock must override +72h wall-clock skew")

        // State `.bak` recovery: corrupt primary `cloud_sync_state.json`, verify new manager recovers from `.bak`!
        let stateURL = macB.dir.appendingPathComponent("cloud_sync_state.json")
        let stateBakURL = macB.dir.appendingPathComponent("cloud_sync_state.json.bak")
        XCTAssertTrue(FileManager.default.fileExists(atPath: stateBakURL.path), "Updating state must rotate .bak copy")
        try Data("CORRUPTED-STATE!!!".utf8).write(to: stateURL)

        let recoveredManager = CloudSyncManager(
            settings: macB.settings,
            pluginStore: macB.plugins,
            historyStore: macB.history,
            vaultEngine: macB.vaultEngine,
            apiKeyBridge: macB.apiKeys.bridge,
            stateDirectory: macB.dir
        )
        let recoveredData = try Data(contentsOf: stateURL)
        XCTAssertNotNil(
            try? ConfigICloudSyncEngine.canonicalJSONDecoder().decode(CloudConfigLocalSyncState.self, from: recoveredData),
            "Corrupted cloud_sync_state.json must auto-heal from .bak on init"
        )
        _ = recoveredManager

        // History Blob GC Guard: an evicted `.record.icloud` placeholder MUST prevent orphaned blob deletion!
        let blobsDir = cloudDir.appendingPathComponent("blobs", isDirectory: true)
        let itemsDir = cloudDir.appendingPathComponent("items", isDirectory: true)
        try FileManager.default.createDirectory(at: blobsDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: itemsDir, withIntermediateDirectories: true)

        let oldBlobURL = blobsDir.appendingPathComponent("deadbeef12345678.blob")
        try Data("precious-image-blob".utf8).write(to: oldBlobURL)
        let thirtyMinAgo = Date().addingTimeInterval(-1800)
        try FileManager.default.setAttributes([.modificationDate: thirtyMinAgo], ofItemAtPath: oldBlobURL.path)

        let pendingRecordPlaceholder = itemsDir.appendingPathComponent(".\(UUID().uuidString).record.icloud")
        try Data("evicted-record".utf8).write(to: pendingRecordPlaceholder)

        macA.history.restore(retention: .forever, maxItems: 50, encryptionEnabled: true, iCloudSyncEnabled: true, cloudEncryptionEnabled: true)
        _ = await macA.history.syncNowAndWait()
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: oldBlobURL.path),
            "Blob GC MUST NOT delete remote blobs while any .record.icloud placeholder is still pending download!"
        )
    }
}
