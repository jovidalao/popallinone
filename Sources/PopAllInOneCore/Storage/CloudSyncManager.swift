import Foundation
import AppKit
import Combine

// MARK: - Rolling Pre-Sync Local Safety Backup (Zero-Data-Loss Rollback Net)

public struct PreSyncBackupSnapshot: Codable, @unchecked Sendable {
    public var schemaVersion: Int = 1
    public var createdAt: Date
    public var changedCategories: [String]
    public var settings: AppSettings.PersistedData
    /// Raw sources of locally installed plugins that were about to be removed by a remote tombstone (never auto-saved without review).
    public var removedPluginSources: [String: String]

    public init(
        createdAt: Date = Date(),
        changedCategories: [String],
        settings: AppSettings.PersistedData,
        removedPluginSources: [String: String] = [:]
    ) {
        self.createdAt = createdAt
        self.changedCategories = changedCategories
        self.settings = settings
        self.removedPluginSources = removedPluginSources
    }
}

public struct PreSyncRestoreResult: @unchecked Sendable {
    public let didRestoreSettings: Bool
    public let backupDate: Date?
    public let recoverablePlugins: [PluginDefinition]
}

/// Unified iCloud multi-Mac synchronization coordinator covering:
/// - AI configuration (route, API providers, CLI configs, desktop apps, custom prompts)
/// - Service providers (translation, OCR, search engines, TTS, notes)
/// - Action bar layout, folders & smart detection
/// - Selection, brush & appearance preferences
/// - Global shortcuts
/// - Custom plugins (incoming plugins ALWAYS pass through mandatory full-source review!)
/// - Service API keys (opt-in, strictly E2EE-only, host-bound)
/// - Recognition history (delegated to `RecentCapturesStore` over the same shared vault)
@MainActor
public final class CloudSyncManager: ObservableObject {
    public static let shared = CloudSyncManager(
        settings: AppSettings.shared,
        pluginStore: PluginStore.shared,
        historyStore: RecentCapturesStore.shared,
        vaultEngine: HistoryICloudSyncEngine.shared,
        apiKeyBridge: .live,
        stateDirectory: AppSettings.defaultSupportDirectory
    )

    public static let maxRetainedPreSyncBackups = 10

    @Published public private(set) var syncState: HistoryICloudSyncState = .disabled
    @Published public private(set) var pendingPlugins: [PendingSyncedPlugin] = []
    @Published public private(set) var lastSyncedAt: Date?
    @Published public private(set) var lastSyncedSectionsCount: Int = 0
    @Published public private(set) var lastSyncNotice: String?
    @Published public private(set) var latestPreSyncBackupAt: Date?
    @Published public private(set) var preSyncBackupCount: Int = 0
    /// Monotonic bump so Settings refreshes key fingerprint / passphrase status after key mutations.
    @Published public private(set) var vaultRevision: UInt64 = 0

    private let settings: AppSettings
    private let pluginStore: PluginStore
    private let historyStore: RecentCapturesStore
    private let vaultEngine: HistoryICloudSyncEngine
    private let apiKeyBridge: APIKeySyncBridge
    private let stateFileURL: URL
    private let stateBackupFileURL: URL
    private let backupsDirectoryURL: URL

    private var localState: CloudConfigLocalSyncState
    /// Changes made on this Mac while a pass runs, nil otherwise. See `record`.
    private var changesDuringPass: [(inout CloudConfigLocalSyncState) -> Void]?
    private var isStarted = false
    private var remoteWatchToken: UUID?
    private var settingsToggleSubscription: AnyCancellable?
    private var historyStateSubscription: AnyCancellable?
    private var pendingMutationCheck: DispatchWorkItem?
    private var pendingSyncWork: DispatchWorkItem?
    private var activeSyncTask: Task<HistoryICloudSyncState, Never>?
    private var queuedSyncAfterCurrent = false
    private var queuedForceRewrite = false
    private var lastObservedEncryptionEnabled: Bool

    public init(
        settings: AppSettings,
        pluginStore: PluginStore,
        historyStore: RecentCapturesStore,
        vaultEngine: HistoryICloudSyncEngine,
        apiKeyBridge: APIKeySyncBridge = .live,
        stateDirectory: URL
    ) {
        self.settings = settings
        self.pluginStore = pluginStore
        self.historyStore = historyStore
        self.vaultEngine = vaultEngine
        self.apiKeyBridge = apiKeyBridge
        self.stateFileURL = stateDirectory.appendingPathComponent("cloud_sync_state.json")
        self.stateBackupFileURL = stateDirectory.appendingPathComponent("cloud_sync_state.json.bak")
        self.backupsDirectoryURL = stateDirectory.appendingPathComponent("SyncBackups", isDirectory: true)
        self.lastObservedEncryptionEnabled = settings.iCloudSyncEncryptionEnabled
        self.localState = Self.loadLocalState(
            primaryURL: stateFileURL,
            backupURL: stateBackupFileURL,
            supportDirectory: stateDirectory
        )
        refreshPreSyncBackupMetadata()
    }

    // MARK: - Vault Metadata Helpers

    public var iCloudBackend: HistoryICloudBackend? {
        if case .available(let backend) = vaultEngine.resolveBackend() { return backend }
        return nil
    }

    public var recoveryKey: String? {
        vaultEngine.currentRecoveryKeyString()
    }

    public var keyFingerprint: String? {
        vaultEngine.currentKeyShortFingerprint()
    }

    public var vaultHasPassphrase: Bool {
        vaultEngine.currentVaultManifest()?.hasPassphrase ?? false
    }

    public var currentScope: ConfigSyncScope {
        ConfigSyncScope(
            aiConfig: settings.iCloudSyncAIConfig,
            serviceProviders: settings.iCloudSyncServiceProviders,
            actionsAndSmart: settings.iCloudSyncActionsAndSmart,
            preferences: settings.iCloudSyncPreferences,
            shortcuts: settings.iCloudSyncShortcuts,
            plugins: settings.iCloudSyncPlugins,
            apiKeys: settings.iCloudSyncAPIKeys && settings.iCloudSyncEncryptionEnabled
                && (settings.iCloudSyncAIConfig || settings.iCloudSyncServiceProviders)
        )
    }

    public var enabledCategorySummary: String {
        var names: [String] = []
        if settings.iCloudSyncAIConfig { names.append(L("AI", "AI 配置")) }
        if settings.iCloudSyncServiceProviders { names.append(L("Services", "服务商")) }
        if settings.iCloudSyncActionsAndSmart { names.append(L("Action Bar", "动作栏")) }
        if settings.iCloudSyncPreferences { names.append(L("Preferences", "偏好与外观")) }
        if settings.iCloudSyncShortcuts { names.append(L("Shortcuts", "快捷键")) }
        if settings.iCloudSyncPlugins { names.append(L("Plugins", "插件")) }
        if settings.iCloudSyncHistory && settings.historyRetention.persistsAcrossLaunch { names.append(L("History", "历史记录")) }
        if currentScope.apiKeys { names.append(L("API Keys", "API 密钥")) }
        if names.isEmpty { return L("No categories selected", "尚未勾选同步项") }
        return names.joined(separator: PopLocalization.isChinese ? "、" : ", ")
    }

    // MARK: - Lifecycle

    public func start() {
        guard !isStarted else { return }
        isStarted = true

        settings.onSettingsMutated = { [weak self] in
            self?.handleLocalSettingsMutated()
        }
        pluginStore.onPluginSaved = { [weak self] plugin in
            self?.handleLocalPluginSaved(plugin)
        }
        pluginStore.onPluginDeleted = { [weak self] pluginID in
            self?.handleLocalPluginDeleted(pluginID)
        }
        if settings === AppSettings.shared {
            KeychainStore.onAPIKeyMutated = { [weak self] providerID, isDeleted in
                Task { @MainActor [weak self] in
                    self?.handleLocalAPIKeyMutated(providerID: providerID, isDeleted: isDeleted)
                }
            }
        }

        // Observe sync toggle changes cleanly via Combine.
        let toggleStreamA = Publishers.CombineLatest4(
            settings.$iCloudSyncEnabled,
            settings.$iCloudSyncEncryptionEnabled,
            settings.$iCloudSyncAIConfig,
            settings.$iCloudSyncServiceProviders
        )
        let toggleStreamB = Publishers.CombineLatest4(
            settings.$iCloudSyncActionsAndSmart,
            settings.$iCloudSyncPreferences,
            settings.$iCloudSyncShortcuts,
            settings.$iCloudSyncPlugins
        )
        let toggleStreamC = Publishers.CombineLatest(
            settings.$iCloudSyncHistory,
            settings.$iCloudSyncAPIKeys
        )

        settingsToggleSubscription = Publishers.CombineLatest3(toggleStreamA, toggleStreamB, toggleStreamC)
            .dropFirst()
            .sink { [weak self] a, _, _ in
                guard let self else { return }
                let encryptionChanged = (a.1 != self.lastObservedEncryptionEnabled)
                self.lastObservedEncryptionEnabled = a.1
                self.reconfigureWatcherAndSync(
                    triggerImmediate: a.0,
                    forceRewriteEncryptionMode: encryptionChanged && a.0
                )
            }

        historyStateSubscription = historyStore.$iCloudSyncState
            .dropFirst()
            .sink { [weak self] _ in
                self?.refreshAggregatedStateIfIdle()
            }

        reconfigureWatcherAndSync(triggerImmediate: settings.iCloudSyncEnabled, forceRewriteEncryptionMode: false)
    }

    public func prepareForTermination() {
        pendingMutationCheck?.cancel()
        pendingMutationCheck = nil
        pendingSyncWork?.cancel()
        pendingSyncWork = nil
        activeSyncTask?.cancel()
        activeSyncTask = nil
        stopRemoteWatcher()
        guard settings.iCloudSyncEnabled, currentScope.hasAnyConfigCategory else { return }
        switch syncState {
        case .needsUnlock, .unavailable, .encryptionModeMismatch, .incompatibleVersion, .downloading:
            return
        default:
            break
        }
        refreshLocalSectionChangeTimestamps()
        let ctx = buildConfigSyncContext()
        let result = ConfigICloudSyncEngine.pushSyncForTermination(using: vaultEngine, context: ctx)
        if let updated = result.updatedLocalState {
            localState = updated
            saveLocalState()
        }
    }

    public func revealICloudFolderInFinder() {
        guard let dir = iCloudBackend?.syncDirectory else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([dir])
    }

    // MARK: - Sync Triggers (Strictly Serialized!)

    public func syncNow(forceRewriteEncryptionMode: Bool = false) {
        guard settings.iCloudSyncEnabled else {
            syncState = .disabled
            return
        }
        scheduleSync(immediate: true, forceRewriteEncryptionMode: forceRewriteEncryptionMode)
    }

    @discardableResult
    public func syncNowAndWait(forceRewriteEncryptionMode: Bool = false) async -> HistoryICloudSyncState {
        guard settings.iCloudSyncEnabled else {
            syncState = .disabled
            pendingPlugins = []
            return .disabled
        }
        pendingMutationCheck?.cancel()
        pendingMutationCheck = nil
        pendingSyncWork?.cancel()
        pendingSyncWork = nil

        // Serialize behind any in-flight sync pass so `localState` can NEVER be raced!
        // In a loop, because a queued pass can start the moment this one ends.
        while let inFlight = activeSyncTask {
            _ = await inFlight.value
            if activeSyncTask == inFlight { activeSyncTask = nil }
        }

        refreshLocalSectionChangeTimestamps()
        let task = Task { @MainActor [weak self] () -> HistoryICloudSyncState in
            guard let self else { return .disabled }
            return await self.runCoordinatedSyncPass(forceRewriteEncryptionMode: forceRewriteEncryptionMode)
        }
        activeSyncTask = task
        let result = await task.value
        if activeSyncTask == task {
            activeSyncTask = nil
        }
        return result
    }

    /// Explicitly upgrades a plaintext cloud vault to end-to-end AES-256-GCM encryption (resolves `.encryptionModeMismatch`).
    @discardableResult
    public func upgradeCloudVaultToEncrypted() async -> HistoryICloudSyncState {
        settings.iCloudSyncEncryptionEnabled = true
        return await syncNowAndWait(forceRewriteEncryptionMode: true)
    }

    // MARK: - Vault Key Actions (Unified for Config + History!)

    public func unlockVault(secret: String) async -> Result<Void, HistoryEnvelopeError> {
        let engine = vaultEngine
        let res = await Task.detached(priority: .userInitiated) {
            engine.unlockVault(secretInput: secret)
        }.value
        switch res {
        case .success:
            vaultRevision &+= 1
            _ = await syncNowAndWait()
            return .success(())
        case .failure(let err):
            return .failure(err)
        }
    }

    public func setSyncPassphrase(_ passphrase: String) async -> Result<Void, HistoryEnvelopeError> {
        let engine = vaultEngine
        let res = await Task.detached(priority: .userInitiated) {
            engine.setSyncPassphrase(passphrase)
        }.value
        switch res {
        case .success:
            vaultRevision &+= 1
            return .success(())
        case .failure(let err):
            return .failure(err)
        }
    }

    public func resetCloudVault() async -> Result<Void, HistoryEnvelopeError> {
        let engine = vaultEngine
        let enc = settings.iCloudSyncEncryptionEnabled
        let res = await Task.detached(priority: .userInitiated) {
            engine.resetCloudVault(encryptionEnabled: enc)
        }.value
        switch res {
        case .success:
            // Clear remote baseline hashes so every enabled section pushes freshly into the new vault.
            record { state in
                for key in state.sections.keys {
                    state.sections[key]?.lastSyncedRemoteHash = nil
                    state.sections[key]?.lastSyncedBasePayload = nil
                }
                state.lastVaultID = nil
                state.pluginSyncedHashes.removeAll()
                state.apiKeySyncedHashes.removeAll()
                state.dismissedRemotePlugins.removeAll()
            }
            pendingPlugins = []
            vaultRevision &+= 1
            _ = await syncNowAndWait(forceRewriteEncryptionMode: true)
            return .success(())
        case .failure(let err):
            return .failure(err)
        }
    }

    // MARK: - Pre-Sync Local Safety Backup & One-Click Rollback

    /// Restores the most recent automatic pre-sync local safety snapshot.
    /// Any removed plugins captured in the snapshot are returned for mandatory code review (AGENTS.md Rule 5).
    @discardableResult
    public func restoreLatestPreSyncBackup(presentPluginReview: Bool = false) -> PreSyncRestoreResult {
        guard let latestURL = sortedPreSyncBackupURLs().first,
              let data = try? Data(contentsOf: latestURL),
              let snap = try? ConfigICloudSyncEngine.canonicalJSONDecoder().decode(PreSyncBackupSnapshot.self, from: data) else {
            return PreSyncRestoreResult(didRestoreSettings: false, backupDate: nil, recoverablePlugins: [])
        }

        // Restore all synced config domains back to their pre-sync values without altering sync toggles or local history retention.
        var restored = PulledConfigChanges()
        restored.isCloudEncrypted = true
        restored.aiConfig = SyncedAIConfig(from: snap.settings)
        restored.serviceProviders = SyncedServiceProvidersConfig(from: snap.settings)
        restored.actionsAndSmart = SyncedActionsAndSmartConfig(from: snap.settings)
        restored.preferences = SyncedPreferencesConfig(from: snap.settings)
        restored.shortcuts = SyncedShortcutsConfig(from: snap.settings)
        _ = settings.applySyncedSections(restored, keychainStatusProvider: apiKeyBridge.status)

        // Bump local modification timestamps so if sync remains ON, the user's deliberate rollback is treated as a fresh local edit.
        let now = Date()
        let newHashes = ConfigICloudSyncEngine.sectionHashes(for: settings.makeSnapshot())
        record { state in
            state.logicalClock += 1
            for (cat, hash) in newHashes {
                if var meta = state.sections[cat.rawValue] {
                    if meta.lastLocalContentHash != hash {
                        meta.localModifiedAt = now
                        state.sections[cat.rawValue] = meta
                    }
                }
            }
        }

        var recoverable: [PluginDefinition] = []
        for (_, raw) in snap.removedPluginSources.sorted(by: { $0.key < $1.key }) {
            if let parsed = try? PluginParser.parse(raw) {
                recoverable.append(parsed)
            }
        }
        if presentPluginReview && !recoverable.isEmpty {
            PluginReviewWindowController.shared.presentSequentialReview(for: recoverable, source: .backupImport)
        }

        if settings.iCloudSyncEnabled {
            scheduleSync(immediate: false)
        }
        return PreSyncRestoreResult(didRestoreSettings: true, backupDate: snap.createdAt, recoverablePlugins: recoverable)
    }

    // MARK: - Pending Synced Plugins Review (AGENTS.md Rule 5)

    public func presentPendingPluginReviews() {
        let items = pendingPlugins.map(\.plugin)
        guard !items.isEmpty else { return }
        PluginReviewWindowController.shared.presentSequentialReview(for: items, source: .iCloudSync)
    }

    public func dismissPendingPlugins() {
        let dismissed = pendingPlugins
        record { state in
            for item in dismissed { state.dismissedRemotePlugins[item.id] = item.sourceSHA256 }
        }
        pendingPlugins = []
    }

    // MARK: - Local Mutation Tracking

    /// Changes `localState` for something done on this Mac. A pass works on a copy and puts its result in place of
    /// `localState`, so what changed meanwhile is made once more on that result. Without it a deletion was forgotten, and
    /// a deleted API key came back from iCloud. (Section timestamps need no such care: the next hash comparison finds them.)
    private func record(_ change: @escaping (inout CloudConfigLocalSyncState) -> Void) {
        change(&localState)
        changesDuringPass?.append(change)
        saveLocalState()
    }

    private func handleLocalSettingsMutated() {
        guard settings.iCloudSyncEnabled else { return }
        pendingMutationCheck?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.settings.iCloudSyncEnabled else { return }
            if self.refreshLocalSectionChangeTimestamps() {
                self.scheduleSync(immediate: false)
            }
        }
        pendingMutationCheck = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    private func handleLocalPluginSaved(_ plugin: PluginDefinition) {
        let now = Date()
        let sha = ConfigICloudSyncEngine.pluginSourceHash(plugin.rawSource)
        record { state in
            state.pluginTimestamps[plugin.id] = now
            state.pluginTombstones.removeValue(forKey: plugin.id)
            state.dismissedRemotePlugins.removeValue(forKey: plugin.id)
        }
        pendingPlugins.removeAll { $0.id == plugin.id && $0.sourceSHA256 == sha }
        if settings.iCloudSyncEnabled && settings.iCloudSyncPlugins {
            scheduleSync(immediate: false)
        }
    }

    private func handleLocalPluginDeleted(_ pluginID: String) {
        let now = Date()
        record { state in
            state.pluginTombstones[pluginID] = now
            state.pluginTimestamps.removeValue(forKey: pluginID)
            state.pluginSyncedHashes.removeValue(forKey: pluginID)
        }
        pendingPlugins.removeAll { $0.id == pluginID }
        if settings.iCloudSyncEnabled && settings.iCloudSyncPlugins {
            scheduleSync(immediate: false)
        }
    }

    public func handleLocalAPIKeyMutated(providerID: String, isDeleted: Bool) {
        let cleanID = providerID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanID.isEmpty else { return }
        let now = Date()
        record { state in
            if isDeleted {
                state.apiKeyTombstones[cleanID] = now
                state.apiKeyTimestamps.removeValue(forKey: cleanID)
                state.apiKeySyncedHashes.removeValue(forKey: cleanID)
            } else {
                state.apiKeyTimestamps[cleanID] = now
                state.apiKeyTombstones.removeValue(forKey: cleanID)
            }
        }
        if settings.iCloudSyncEnabled && currentScope.apiKeys {
            scheduleSync(immediate: false)
        }
    }

    /// Compares current section hashes against stored baselines; returns true if any enabled section changed locally.
    @discardableResult
    private func refreshLocalSectionChangeTimestamps(now: Date = Date()) -> Bool {
        let hashes = ConfigICloudSyncEngine.sectionHashes(for: settings.makeSnapshot())
        let scope = currentScope
        let enabledMap: [(CloudSyncCategory, Bool)] = [
            (.aiConfig, scope.aiConfig),
            (.serviceProviders, scope.serviceProviders),
            (.actionsAndSmart, scope.actionsAndSmart),
            (.preferences, scope.preferences),
            (.shortcuts, scope.shortcuts)
        ]
        var anyDirty = false
        for (cat, isEnabled) in enabledMap where isEnabled {
            guard let hash = hashes[cat] else { continue }
            if var meta = localState.sections[cat.rawValue] {
                if meta.lastLocalContentHash != hash {
                    meta.localModifiedAt = now
                    localState.sections[cat.rawValue] = meta
                    anyDirty = true
                }
            } else {
                anyDirty = true
            }
        }
        if anyDirty {
            saveLocalState()
        }
        return anyDirty
    }

    // MARK: - Internal Watcher & Coordinated Execution

    private func stopRemoteWatcher() {
        if let token = remoteWatchToken {
            vaultEngine.removeRemoteChangeObserver(token)
            remoteWatchToken = nil
        }
    }

    private func reconfigureWatcherAndSync(triggerImmediate: Bool, forceRewriteEncryptionMode: Bool) {
        pendingSyncWork?.cancel()
        pendingSyncWork = nil
        guard settings.iCloudSyncEnabled else {
            stopRemoteWatcher()
            syncState = .disabled
            pendingPlugins = []
            lastSyncNotice = nil
            return
        }
        switch vaultEngine.resolveBackend() {
        case .unavailable(let reason):
            stopRemoteWatcher()
            syncState = .unavailable(reason: reason)
            return
        case .available:
            break
        }
        if remoteWatchToken == nil {
            remoteWatchToken = vaultEngine.addRemoteChangeObserver { [weak self] in
                Task { @MainActor [weak self] in
                    self?.scheduleSync(immediate: false)
                }
            }
        }
        if triggerImmediate {
            scheduleSync(immediate: true, forceRewriteEncryptionMode: forceRewriteEncryptionMode)
        }
    }

    private func scheduleSync(immediate: Bool, forceRewriteEncryptionMode: Bool = false, delay: TimeInterval = 1.2) {
        guard settings.iCloudSyncEnabled else { return }
        if activeSyncTask != nil {
            queuedSyncAfterCurrent = true
            if forceRewriteEncryptionMode { queuedForceRewrite = true }
            return
        }
        pendingSyncWork?.cancel()
        if immediate {
            pendingSyncWork = nil
            let task = Task { @MainActor [weak self] () -> HistoryICloudSyncState in
                guard let self else { return .disabled }
                let state = await self.runCoordinatedSyncPass(forceRewriteEncryptionMode: forceRewriteEncryptionMode)
                return state
            }
            activeSyncTask = task
            Task { @MainActor [weak self] in
                let finalState = await task.value
                guard let self else { return }
                if self.activeSyncTask == task {
                    self.activeSyncTask = nil
                }
                if self.queuedSyncAfterCurrent {
                    let nextForce = self.queuedForceRewrite
                    self.queuedSyncAfterCurrent = false
                    self.queuedForceRewrite = false
                    self.scheduleSync(immediate: true, forceRewriteEncryptionMode: nextForce)
                } else if finalState == .downloading {
                    // Gently re-check once iCloud Drive finishes materializing evicted `.icloud` files.
                    self.scheduleSync(immediate: false, delay: 4.0)
                }
            }
        } else {
            let work = DispatchWorkItem { [weak self] in
                self?.scheduleSync(immediate: true, forceRewriteEncryptionMode: forceRewriteEncryptionMode)
            }
            pendingSyncWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        }
    }

    private func runCoordinatedSyncPass(forceRewriteEncryptionMode: Bool) async -> HistoryICloudSyncState {
        guard settings.iCloudSyncEnabled else {
            syncState = .disabled
            return .disabled
        }
        let scope = currentScope
        let syncHistory = settings.historyICloudSyncEnabled && settings.historyRetention.persistsAcrossLaunch

        if !scope.hasAnyConfigCategory && !syncHistory {
            syncState = .synced(lastSyncedAt: Date(), remoteItemCount: 0)
            lastSyncedAt = Date()
            lastSyncedSectionsCount = 0
            pendingPlugins = []
            return syncState
        }

        // Every retry would otherwise swap the unlock form out from under someone typing in it.
        if case .needsUnlock = syncState {} else { syncState = .syncing }

        // 1. Sync Config, Plugins & (E2EE-only) API Keys first so vault.json + DEK are resolved cleanly.
        var configState: HistoryICloudSyncState?
        var configSectionCount = 0
        var shouldRetryDownload = false
        if scope.hasAnyConfigCategory || forceRewriteEncryptionMode {
            let ctx = buildConfigSyncContext()
            changesDuringPass = []
            let res = await ConfigICloudSyncEngine.performSync(
                using: vaultEngine,
                context: ctx,
                forceRewriteEncryptionMode: forceRewriteEncryptionMode
            )
            let changes = changesDuringPass ?? []
            changesDuringPass = nil
            guard settings.iCloudSyncEnabled else {
                syncState = .disabled
                return .disabled
            }
            configState = res.state
            configSectionCount = res.syncedSectionCount
            if var updatedState = res.updatedLocalState {
                if let pulled = res.pulled {
                    if pulled.hasPendingDownloads { shouldRetryDownload = true }
                    applyPulledConfig(pulled, updating: &updatedState)
                }
                for change in changes { change(&updatedState) }
                localState = updatedState
                saveLocalState()
            }
            vaultRevision &+= 1
        }

        // If vault is unavailable, downloading, locked, mismatched, or incompatible version -> stop cleanly without touching history!
        if let cs = configState {
            switch cs {
            case .unavailable, .downloading, .needsUnlock, .encryptionModeMismatch, .incompatibleVersion, .error:
                syncState = cs
                return cs
            default:
                break
            }
        }

        // 2. Sync History if enabled.
        var historyState: HistoryICloudSyncState?
        if syncHistory {
            historyState = await historyStore.syncNowAndWait(forceRewriteEncryptionMode: forceRewriteEncryptionMode)
            vaultRevision &+= 1
        }

        let finalState = combineStates(configState: configState, historyState: historyState, configSectionCount: configSectionCount)
        syncState = finalState
        if case .synced(let ts, _) = finalState {
            lastSyncedAt = ts
            lastSyncedSectionsCount = configSectionCount
        }
        if shouldRetryDownload && activeSyncTask == nil {
            scheduleSync(immediate: false, delay: 4.0)
        }
        return finalState
    }

    private func applyPulledConfig(_ pulled: PulledConfigChanges, updating state: inout CloudConfigLocalSyncState) {
        var notices: [String] = pulled.warnings

        // Before mutating local settings or deleting local plugins, save a rolling pre-sync safety snapshot!
        let willDeleteLocalPlugins = settings.iCloudSyncPlugins
            && pulled.pluginIDsToDelete.contains(where: { pluginStore.plugin(id: $0) != nil })
        if pulled.hasSettingsMutations || willDeleteLocalPlugins {
            savePreSyncBackupSnapshot(pulled: pulled)
        }

        if pulled.hasSettingsMutations {
            let report = settings.applySyncedSections(pulled, keychainStatusProvider: apiKeyBridge.status)
            // Record post-sanitization local hashes alongside remote hashes & common ancestor base so local safety clamps never loop!
            let postHashes = ConfigICloudSyncEngine.sectionHashes(for: settings.makeSnapshot())
            for (cat, remoteHash) in pulled.syncedRemoteHashes {
                if let postHash = postHashes[cat] {
                    let prevMeta = state.sections[cat.rawValue]
                    state.sections[cat.rawValue] = SectionLocalSyncMeta(
                        lastLocalContentHash: postHash,
                        lastSyncedRemoteHash: remoteHash,
                        localModifiedAt: prevMeta?.localModifiedAt ?? Date(),
                        lastSyncedLogicalClock: prevMeta?.lastSyncedLogicalClock ?? state.logicalClock,
                        lastSyncedBasePayload: pulled.syncedBasePayloads[cat] ?? prevMeta?.lastSyncedBasePayload
                    )
                }
            }
            if report.disabledExecutableProvidersCount > 0 {
                let n = report.disabledExecutableProvidersCount
                notices.append(L(
                    "\(n) new or updated custom CLI provider\(n == 1 ? " was" : "s were") disabled pending review",
                    "\(n) 个新增或变更的自定义 CLI 已默认停用待确认"
                ))
            }
            if report.rekeyedCredentialProvidersCount > 0 {
                let n = report.rekeyedCredentialProvidersCount
                notices.append(L(
                    "\(n) provider\(n == 1 ? "" : "s") with changed endpoints isolated local Keychain keys",
                    "\(n) 个地址变更的服务商已隔离本机钥匙串密钥"
                ))
            }
        }

        if settings.iCloudSyncPlugins {
            for deadID in pulled.pluginIDsToDelete {
                pluginStore.deletePlugin(id: deadID, notifySync: false)
            }
            pendingPlugins = pulled.pendingPlugins
        } else {
            pendingPlugins = []
        }

        if currentScope.apiKeys && pulled.isCloudEncrypted {
            for entry in pulled.apiKeysToSave {
                _ = apiKeyBridge.saveSilently(entry.apiKey, entry.providerID, entry.boundHost)
            }
            for deadID in pulled.apiKeysToDelete {
                _ = apiKeyBridge.deleteSilently(deadID)
            }
        }

        lastSyncNotice = notices.isEmpty ? nil : notices.joined(separator: L("; ", "；"))
    }

    // MARK: - Rolling Pre-Sync Backup Helpers

    private func savePreSyncBackupSnapshot(pulled: PulledConfigChanges) {
        let fm = FileManager.default
        try? fm.createDirectory(at: backupsDirectoryURL, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

        var changed: [String] = []
        if pulled.aiConfig != nil { changed.append(CloudSyncCategory.aiConfig.displayName) }
        if pulled.serviceProviders != nil { changed.append(CloudSyncCategory.serviceProviders.displayName) }
        if pulled.actionsAndSmart != nil { changed.append(CloudSyncCategory.actionsAndSmart.displayName) }
        if pulled.preferences != nil { changed.append(CloudSyncCategory.preferences.displayName) }
        if pulled.shortcuts != nil { changed.append(CloudSyncCategory.shortcuts.displayName) }

        var removedSources: [String: String] = [:]
        if settings.iCloudSyncPlugins {
            for deadID in pulled.pluginIDsToDelete {
                if let existing = pluginStore.plugin(id: deadID) {
                    removedSources[deadID] = existing.rawSource
                }
            }
            if !removedSources.isEmpty { changed.append(CloudSyncCategory.plugins.displayName) }
        }

        let snap = PreSyncBackupSnapshot(
            createdAt: Date(),
            changedCategories: changed,
            settings: settings.makeSnapshot(),
            removedPluginSources: removedSources
        )
        guard let encoded = ConfigICloudSyncEngine.canonicalJSONData(snap) else { return }
        let stamp = Int64(snap.createdAt.timeIntervalSince1970 * 1000)
        let url = backupsDirectoryURL.appendingPathComponent("presync_\(stamp)_\(UUID().uuidString.prefix(6)).json")
        if CaptureImageCodec.writeAtomicPrivateFile(encoded, to: url) {
            pruneOldPreSyncBackups()
            refreshPreSyncBackupMetadata()
        }
    }

    private func sortedPreSyncBackupURLs() -> [URL] {
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: backupsDirectoryURL,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        return files
            .filter { $0.pathExtension == "json" && $0.lastPathComponent.hasPrefix("presync_") }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    private func pruneOldPreSyncBackups() {
        let urls = sortedPreSyncBackupURLs()
        guard urls.count > Self.maxRetainedPreSyncBackups else { return }
        for stale in urls.dropFirst(Self.maxRetainedPreSyncBackups) {
            try? FileManager.default.removeItem(at: stale)
        }
    }

    private func refreshPreSyncBackupMetadata() {
        let urls = sortedPreSyncBackupURLs()
        preSyncBackupCount = urls.count
        if let first = urls.first,
           let data = try? Data(contentsOf: first),
           let snap = try? ConfigICloudSyncEngine.canonicalJSONDecoder().decode(PreSyncBackupSnapshot.self, from: data) {
            latestPreSyncBackupAt = snap.createdAt
        } else {
            latestPreSyncBackupAt = nil
        }
    }

    // MARK: - Context Building & State Aggregation

    private func buildConfigSyncContext() -> ConfigSyncContext {
        let snapshot = settings.makeSnapshot()
        let scope = currentScope

        var pluginMap: [String: String] = [:]
        if scope.plugins {
            for plugin in pluginStore.plugins {
                pluginMap[plugin.id] = plugin.rawSource
            }
        }

        var apiKeyMap: [String: LocalAPIKeySnapshot] = [:]
        if scope.apiKeys {
            let eligible = collectEligibleAPIKeyProviders(from: snapshot, scope: scope)
            for (providerID, expectedHost) in eligible {
                let stored = apiKeyBridge.readWithHost(providerID)
                apiKeyMap[providerID] = LocalAPIKeySnapshot(
                    providerID: providerID,
                    expectedDestinationHost: expectedHost,
                    key: stored?.key,
                    boundHost: stored?.boundHost ?? ""
                )
            }
        }

        return ConfigSyncContext(
            scope: scope,
            cloudEncryptionEnabled: settings.iCloudSyncEncryptionEnabled,
            localSettings: snapshot,
            localPlugins: pluginMap,
            localAPIKeys: apiKeyMap,
            localState: localState,
            now: Date()
        )
    }

    private func collectEligibleAPIKeyProviders(
        from data: AppSettings.PersistedData,
        scope: ConfigSyncScope
    ) -> [String: String] {
        var result: [String: String] = [:]
        if scope.aiConfig {
            for p in data.apiProviders where p.requiresAPIKey {
                let id = p.id.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !id.isEmpty else { continue }
                result[id] = KeychainStore.destinationHost(p.baseURL)
            }
        }
        if scope.serviceProviders {
            for p in data.ocrProviders where p.requiresKeychainSecret {
                let id = p.id.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !id.isEmpty else { continue }
                result[id] = KeychainStore.destinationHost(p.endpointURL)
            }
            for p in data.translationProviders {
                let id = p.id.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !id.isEmpty else { continue }
                result[id] = KeychainStore.destinationHost(p.endpointURL)
            }
            for p in data.searchEngines {
                let id = p.id.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !id.isEmpty else { continue }
                result[id] = KeychainStore.destinationHost(p.urlTemplate)
            }
            for p in data.ttsProviders {
                let id = p.id.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !id.isEmpty else { continue }
                result[id] = KeychainStore.destinationHost(p.endpointURL)
            }
            for p in data.noteTargets where p.kind == .notion {
                let id = p.id.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !id.isEmpty else { continue }
                result[id] = ""
            }
        }
        return result
    }

    private func combineStates(
        configState: HistoryICloudSyncState?,
        historyState: HistoryICloudSyncState?,
        configSectionCount: Int
    ) -> HistoryICloudSyncState {
        let states = [configState, historyState].compactMap { $0 }
        for s in states { if case .unavailable = s { return s } }
        for s in states { if case .incompatibleVersion = s { return s } }
        for s in states { if case .encryptionModeMismatch = s { return s } }
        for s in states { if case .needsUnlock = s { return s } }
        for s in states { if case .error = s { return s } }
        for s in states { if case .downloading = s { return s } }
        for s in states { if case .syncing = s { return s } }

        var latestDate = Date()
        var totalItems = configSectionCount
        for s in states {
            if case .synced(let d, let c) = s {
                latestDate = max(latestDate, d)
                totalItems = max(totalItems, c)
            }
        }
        return .synced(lastSyncedAt: latestDate, remoteItemCount: totalItems)
    }

    private func refreshAggregatedStateIfIdle() {
        guard settings.iCloudSyncEnabled, activeSyncTask == nil else { return }
        if settings.historyICloudSyncEnabled {
            switch historyStore.iCloudSyncState {
            case .needsUnlock, .unavailable, .encryptionModeMismatch, .incompatibleVersion, .error, .downloading:
                syncState = historyStore.iCloudSyncState
            case .synced(let d, _):
                if case .synced(_, let count) = syncState {
                    syncState = .synced(lastSyncedAt: d, remoteItemCount: count)
                    lastSyncedAt = d
                }
            default:
                break
            }
        }
    }

    // MARK: - Local Sync State Persistence (Dual-Copy Atomic `.bak` Recovery!)

    private static func loadLocalState(
        primaryURL: URL,
        backupURL: URL,
        supportDirectory: URL
    ) -> CloudConfigLocalSyncState {
        let decoder = ConfigICloudSyncEngine.canonicalJSONDecoder()
        if let data = try? Data(contentsOf: primaryURL),
           let decoded = try? decoder.decode(CloudConfigLocalSyncState.self, from: data) {
            return decoded
        }
        if let bakData = try? Data(contentsOf: backupURL),
           let recovered = try? decoder.decode(CloudConfigLocalSyncState.self, from: bakData) {
            // Heal primary from last-known-good backup.
            _ = CaptureImageCodec.writeAtomicPrivateFile(bakData, to: primaryURL)
            return recovered
        }
        // Reuse existing `.device_id` if present so history & config share one device identifier.
        let deviceFile = supportDirectory.appendingPathComponent(".device_id")
        if let existingID = try? String(contentsOf: deviceFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
           !existingID.isEmpty {
            return CloudConfigLocalSyncState(deviceID: existingID)
        }
        return CloudConfigLocalSyncState(deviceID: UUID().uuidString)
    }

    private func saveLocalState() {
        guard let data = ConfigICloudSyncEngine.canonicalJSONData(localState) else { return }
        if let existing = try? Data(contentsOf: stateFileURL), !existing.isEmpty {
            _ = CaptureImageCodec.writeAtomicPrivateFile(existing, to: stateBackupFileURL)
        }
        _ = CaptureImageCodec.writeAtomicPrivateFile(data, to: stateFileURL)
    }
}
