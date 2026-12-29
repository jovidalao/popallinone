import Foundation
import AppKit
import ServiceManagement
import Combine
import PopAllInOneAgentWire

@MainActor
public final class AppSettings: ObservableObject {
    public static let shared = AppSettings()

    // MARK: - Persisted Snapshot (Backward-Compatible Decoding)

    public struct PersistedData: Codable {
        public var hasCompletedOnboarding: Bool = false
        public var isSelectionEnabled: Bool = true
        public var suppressModifier: SuppressModifier = .option
        public var globalAllowSimulatedCopy: Bool = true
        public var appRules: [AppRule] = []
        public var hasMigratedBuiltInAppRulesV1: Bool = true

        /// Key = `AppShortcutAction.rawValue`. Absent → action default; `nil` value → user cleared it.
        public var hotKeyOverrides: [String: HotKeyShortcut?] = [:]
        public var imageCardAnchor: ImageCardAnchor = .topCenter
        public var autoCopyAfterOCR: Bool = false
        public var doubleCopySummonEnabled: Bool = true

        public var maxHistoryItems: Int = 50
        public var historyRetention: HistoryRetention = .session
        public var historyEncryptionEnabled: Bool = true
        public var iCloudSyncEnabled: Bool = false
        public var iCloudSyncEncryptionEnabled: Bool = true
        public var iCloudSyncAIConfig: Bool = true
        public var iCloudSyncServiceProviders: Bool = true
        public var iCloudSyncActionsAndSmart: Bool = true
        public var iCloudSyncPreferences: Bool = true
        public var iCloudSyncShortcuts: Bool = true
        public var iCloudSyncPlugins: Bool = true
        public var iCloudSyncHistory: Bool = false
        public var iCloudSyncAPIKeys: Bool = false
        public var historyICloudSyncEnabled: Bool = false
        public var historyICloudSyncImages: Bool = true
        public var showsHistoryInMenuBar: Bool = true

        public var appearancePreset: AppearancePreset = .system
        public var appLanguage: AppLanguage = .system
        /// Copy, Translate, Search, the Smart slot, AI and •••.
        public var maxPrimaryActions: Int = 6
        public var hasMigratedToCompactSmartBarV2: Bool = true
        /// A 5 saved without this is the default from before Search was on the bar, not a choice. The Windows app reads it too.
        public var hasSearchOnBar: Bool = true
        /// Hidden by default. Renamed from `showWordCountBadge` so earlier saved `true` values fall back to off.
        public var showsWordCountBadge: Bool = false
        public var smartDetection: SmartDetectionPreferences = SmartDetectionPreferences()

        public var actionOrder: [String] = []
        public var disabledActionIDs: [String] = []
        /// Icons the user picked for built-in actions and plugins, written as in a plugin file (`kubai:send`). Prompts and folders keep theirs in their own entry.
        public var actionIcons: [String: String] = [:]
        public var localActionUsageCounts: [String: Int] = [:]

        // Service Providers (All Editable & Extensible)
        public var ocrProviders: [OCRProviderConfig] = OCRProviderConfig.defaultProviders
        public var activeOCRProviderID: String = "ocr.apple_vision"

        public var translationProviders: [TranslationProviderConfig] = TranslationProviderConfig.defaultProviders
        public var activeTranslationProviderID: String = "trans.google"
        /// The user's first language; the key predates the second one. `.auto` follows the Mac's preferred languages.
        public var defaultTranslationTarget: TranslationLanguage = .auto
        public var secondTranslationLanguage: TranslationLanguage = .auto

        public var searchEngines: [SearchEngineConfig] = SearchEngineConfig.defaultEngines
        public var activeSearchEngineID: String = "search.google"
        public var hasMigratedSearchEnginesV2: Bool = true

        public var ttsProviders: [TTSProviderConfig] = TTSProviderConfig.defaultProviders
        public var activeTTSProviderID: String = "tts.system"

        public var noteTargets: [NoteTargetConfig] = NoteTargetConfig.defaultTargets
        public var activeNoteTargetID: String = "note.apple_notes"
        public var includeSourceMetadataInNotes: Bool = true

        public var preferredAIRoute: PreferredAIDefaultRoute = .autoCLI
        public var preferredDesktopAIAppID: String = ""
        public var aiPromptOverrides: [String: String] = [:]
        public var enabledDesktopAIAppBundleIDs: [String] = [
            "com.openai.chat",
            "com.openai.codex",
            "com.anthropic.claudefordesktop",
            "com.google.GeminiMacOS",
            "com.yetone.alma",
            "com.alma.app",
            "app.alma.desktop",
            "com.bot.pc.doubao"
        ]
        public var hasAddedDoubaoV1: Bool = true
        public var customDesktopAITargets: [CustomDesktopAITargetConfig] = []
        /// Off: an AI action first opens its instruction for editing. (`desktopAIAutoSubmit` of 1.2.0 is not carried over: it was about desktop apps only.)
        public var sendsToAIDirectly: Bool = false
        /// 用户删过 magpie 网关后不再自动加回
        public var magpieRemovedByUser: Bool = false
        public var preferredTerminalBundleID: String = "com.mitchellh.ghostty"
        public var cliConfigs: [CLIToolConfig] = CLIToolConfig.defaultConfigs
        public var apiProviders: [APIProviderConfig] = APIProviderConfig.defaultProviders
        public var activeAPIProviderID: String = "api.openai"
        public var promptActions: [CustomPromptAction] = CustomPromptAction.defaultPrompts

        // Action Bar Studio & Tweaks
        public var actionFolders: [ActionFolder] = []
        public var keepPastedTextOnClipboard: Bool = false
        /// Where the user dragged the action bar to, by app or website (`AppRule` IDs), or `everywhere`. This Mac only, not synced.
        public var barPlacements: [String: BarPlacement] = [:]

        // External AI access: this Mac only, never taken from a backup or iCloud
        public var agentAccessEnabled: Bool = false
        /// Raw values, so a capability removed later never makes the whole file unreadable.
        public var agentCapabilities: [String] = AgentCapability.defaults.map(\.rawValue).sorted()
        public var agentStarredOnly: Bool = false
        /// ID of the plugin the user made the default AI. This Mac only as well: it is another program that gets everything.
        public var defaultPluginAI: String = ""

        public init() {}

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let d = PersistedData()
            hasCompletedOnboarding = (try? c.decodeIfPresent(Bool.self, forKey: .hasCompletedOnboarding)) ?? d.hasCompletedOnboarding
            isSelectionEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .isSelectionEnabled)) ?? d.isSelectionEnabled
            suppressModifier = (try? c.decodeIfPresent(SuppressModifier.self, forKey: .suppressModifier)) ?? d.suppressModifier
            globalAllowSimulatedCopy = (try? c.decodeIfPresent(Bool.self, forKey: .globalAllowSimulatedCopy)) ?? d.globalAllowSimulatedCopy
            let migratedRules = (try? c.decodeIfPresent(Bool.self, forKey: .hasMigratedBuiltInAppRulesV1)) ?? false
            var decodedRules = (try? c.decodeIfPresent([AppRule].self, forKey: .appRules)) ?? []
            if !migratedRules {
                // One-time cleanup: strip untouched pre-populated sensitive defaults now enforced directly in code.
                let legacyDefaults = Dictionary(uniqueKeysWithValues: AppRule.defaultSensitiveAppRules.map { ($0.bundleIdentifier, $0) })
                decodedRules.removeAll { rule in
                    guard let shipped = legacyDefaults[rule.bundleIdentifier] else { return false }
                    return rule.disableSelectionPopup == shipped.disableSelectionPopup
                        && rule.disableSimulatedCopy == shipped.disableSimulatedCopy
                        && rule.shortcutOnly == shipped.shortcutOnly
                }
            }
            appRules = decodedRules
            hasMigratedBuiltInAppRulesV1 = true

            if let overrides = try? c.decodeIfPresent([String: HotKeyShortcut?].self, forKey: .hotKeyOverrides) {
                // Drops bindings of removed actions (e.g. the old screen color picker).
                hotKeyOverrides = overrides.filter { AppShortcutAction(rawValue: $0.key) != nil }
            } else if let legacy = try? decoder.container(keyedBy: LegacyHotKeyKeys.self) {
                // Pre-registry settings stored two live hotkeys as fixed fields; keep any customized value.
                for (key, action) in [(LegacyHotKeyKeys.smartBrushHotKey, AppShortcutAction.smartBrush),
                                      (.keyboardTriggerHotKey, .keyboardSummon)] {
                    if let old = try? legacy.decodeIfPresent(HotKeyShortcut.self, forKey: key),
                       old != action.defaultShortcut {
                        hotKeyOverrides.updateValue(old, forKey: action.rawValue)
                    }
                }
            }
            imageCardAnchor = (try? c.decodeIfPresent(ImageCardAnchor.self, forKey: .imageCardAnchor)) ?? d.imageCardAnchor
            autoCopyAfterOCR = (try? c.decodeIfPresent(Bool.self, forKey: .autoCopyAfterOCR)) ?? d.autoCopyAfterOCR
            doubleCopySummonEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .doubleCopySummonEnabled)) ?? d.doubleCopySummonEnabled

            maxHistoryItems = (try? c.decodeIfPresent(Int.self, forKey: .maxHistoryItems)) ?? d.maxHistoryItems
            historyRetention = (try? c.decodeIfPresent(HistoryRetention.self, forKey: .historyRetention)) ?? d.historyRetention
            historyEncryptionEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .historyEncryptionEnabled)) ?? d.historyEncryptionEnabled
            let legacyHistorySync = (try? c.decodeIfPresent(Bool.self, forKey: .historyICloudSyncEnabled)) ?? d.historyICloudSyncEnabled
            iCloudSyncEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .iCloudSyncEnabled)) ?? legacyHistorySync
            iCloudSyncEncryptionEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .iCloudSyncEncryptionEnabled)) ?? historyEncryptionEnabled
            iCloudSyncAIConfig = (try? c.decodeIfPresent(Bool.self, forKey: .iCloudSyncAIConfig)) ?? d.iCloudSyncAIConfig
            iCloudSyncServiceProviders = (try? c.decodeIfPresent(Bool.self, forKey: .iCloudSyncServiceProviders)) ?? d.iCloudSyncServiceProviders
            iCloudSyncActionsAndSmart = (try? c.decodeIfPresent(Bool.self, forKey: .iCloudSyncActionsAndSmart)) ?? d.iCloudSyncActionsAndSmart
            iCloudSyncPreferences = (try? c.decodeIfPresent(Bool.self, forKey: .iCloudSyncPreferences)) ?? d.iCloudSyncPreferences
            iCloudSyncShortcuts = (try? c.decodeIfPresent(Bool.self, forKey: .iCloudSyncShortcuts)) ?? d.iCloudSyncShortcuts
            iCloudSyncPlugins = (try? c.decodeIfPresent(Bool.self, forKey: .iCloudSyncPlugins)) ?? d.iCloudSyncPlugins
            iCloudSyncHistory = ((try? c.decodeIfPresent(Bool.self, forKey: .iCloudSyncHistory)) ?? legacyHistorySync) && historyRetention.persistsAcrossLaunch
            iCloudSyncAPIKeys = ((try? c.decodeIfPresent(Bool.self, forKey: .iCloudSyncAPIKeys)) ?? d.iCloudSyncAPIKeys) && iCloudSyncEncryptionEnabled
            historyICloudSyncEnabled = iCloudSyncEnabled && iCloudSyncHistory
            historyICloudSyncImages = (try? c.decodeIfPresent(Bool.self, forKey: .historyICloudSyncImages)) ?? d.historyICloudSyncImages
            showsHistoryInMenuBar = (try? c.decodeIfPresent(Bool.self, forKey: .showsHistoryInMenuBar)) ?? d.showsHistoryInMenuBar

            appearancePreset = (try? c.decodeIfPresent(AppearancePreset.self, forKey: .appearancePreset)) ?? d.appearancePreset
            appLanguage = (try? c.decodeIfPresent(AppLanguage.self, forKey: .appLanguage)) ?? d.appLanguage
            let migratedV2 = (try? c.decodeIfPresent(Bool.self, forKey: .hasMigratedToCompactSmartBarV2)) ?? false
            let decodedMaxPrimary = (try? c.decodeIfPresent(Int.self, forKey: .maxPrimaryActions)) ?? d.maxPrimaryActions
            if !migratedV2 && decodedMaxPrimary == 7 {
                maxPrimaryActions = 5
            } else {
                maxPrimaryActions = decodedMaxPrimary
            }
            hasMigratedToCompactSmartBarV2 = true
            let hadSearchOnBar = (try? c.decodeIfPresent(Bool.self, forKey: .hasSearchOnBar)) ?? false
            hasSearchOnBar = true
            showsWordCountBadge = (try? c.decodeIfPresent(Bool.self, forKey: .showsWordCountBadge)) ?? d.showsWordCountBadge
            smartDetection = (try? c.decodeIfPresent(SmartDetectionPreferences.self, forKey: .smartDetection)) ?? d.smartDetection

            actionOrder = (try? c.decodeIfPresent([String].self, forKey: .actionOrder)) ?? d.actionOrder
            if !hadSearchOnBar, maxPrimaryActions == 5, actionOrder.isEmpty { maxPrimaryActions = 6 }
            disabledActionIDs = (try? c.decodeIfPresent([String].self, forKey: .disabledActionIDs)) ?? d.disabledActionIDs
            actionIcons = (try? c.decodeIfPresent([String: String].self, forKey: .actionIcons)) ?? d.actionIcons
            localActionUsageCounts = (try? c.decodeIfPresent([String: Int].self, forKey: .localActionUsageCounts)) ?? d.localActionUsageCounts

            ocrProviders = (try? c.decodeIfPresent([OCRProviderConfig].self, forKey: .ocrProviders)) ?? d.ocrProviders
            activeOCRProviderID = (try? c.decodeIfPresent(String.self, forKey: .activeOCRProviderID)) ?? d.activeOCRProviderID
            translationProviders = (try? c.decodeIfPresent([TranslationProviderConfig].self, forKey: .translationProviders)) ?? d.translationProviders
            activeTranslationProviderID = (try? c.decodeIfPresent(String.self, forKey: .activeTranslationProviderID)) ?? d.activeTranslationProviderID
            defaultTranslationTarget = (try? c.decodeIfPresent(TranslationLanguage.self, forKey: .defaultTranslationTarget)) ?? d.defaultTranslationTarget
            secondTranslationLanguage = (try? c.decodeIfPresent(TranslationLanguage.self, forKey: .secondTranslationLanguage)) ?? d.secondTranslationLanguage
            let migratedSearchV2 = (try? c.decodeIfPresent(Bool.self, forKey: .hasMigratedSearchEnginesV2)) ?? false
            var decodedSearch = (try? c.decodeIfPresent([SearchEngineConfig].self, forKey: .searchEngines)) ?? d.searchEngines
            var decodedActiveSearch = (try? c.decodeIfPresent(String.self, forKey: .activeSearchEngineID)) ?? d.activeSearchEngineID
            if !migratedSearchV2 {
                decodedSearch.removeAll { $0.id == "search.zhihu" }
                if decodedActiveSearch == "search.zhihu" {
                    decodedActiveSearch = "search.google"
                }
                for def in SearchEngineConfig.defaultEngines where !decodedSearch.contains(where: { $0.id == def.id }) {
                    decodedSearch.append(def)
                }
            }
            searchEngines = decodedSearch
            activeSearchEngineID = decodedActiveSearch
            hasMigratedSearchEnginesV2 = true
            ttsProviders = (try? c.decodeIfPresent([TTSProviderConfig].self, forKey: .ttsProviders)) ?? d.ttsProviders
            activeTTSProviderID = (try? c.decodeIfPresent(String.self, forKey: .activeTTSProviderID)) ?? d.activeTTSProviderID
            noteTargets = (try? c.decodeIfPresent([NoteTargetConfig].self, forKey: .noteTargets)) ?? d.noteTargets
            activeNoteTargetID = (try? c.decodeIfPresent(String.self, forKey: .activeNoteTargetID)) ?? d.activeNoteTargetID
            includeSourceMetadataInNotes = (try? c.decodeIfPresent(Bool.self, forKey: .includeSourceMetadataInNotes)) ?? d.includeSourceMetadataInNotes

            preferredAIRoute = (try? c.decodeIfPresent(PreferredAIDefaultRoute.self, forKey: .preferredAIRoute)) ?? d.preferredAIRoute
            preferredDesktopAIAppID = (try? c.decodeIfPresent(String.self, forKey: .preferredDesktopAIAppID)) ?? d.preferredDesktopAIAppID
            aiPromptOverrides = (try? c.decodeIfPresent([String: String].self, forKey: .aiPromptOverrides)) ?? d.aiPromptOverrides
            enabledDesktopAIAppBundleIDs = (try? c.decodeIfPresent([String].self, forKey: .enabledDesktopAIAppBundleIDs)) ?? d.enabledDesktopAIAppBundleIDs
            // Known since this version; once only, so switching it off stays off.
            if (try? c.decodeIfPresent(Bool.self, forKey: .hasAddedDoubaoV1)) != true, !enabledDesktopAIAppBundleIDs.contains("com.bot.pc.doubao") {
                enabledDesktopAIAppBundleIDs.append("com.bot.pc.doubao")
            }
            customDesktopAITargets = (try? c.decodeIfPresent([CustomDesktopAITargetConfig].self, forKey: .customDesktopAITargets)) ?? d.customDesktopAITargets
            sendsToAIDirectly = (try? c.decodeIfPresent(Bool.self, forKey: .sendsToAIDirectly)) ?? d.sendsToAIDirectly
            magpieRemovedByUser = (try? c.decodeIfPresent(Bool.self, forKey: .magpieRemovedByUser)) ?? d.magpieRemovedByUser
            preferredTerminalBundleID = (try? c.decodeIfPresent(String.self, forKey: .preferredTerminalBundleID)) ?? d.preferredTerminalBundleID
            cliConfigs = (try? c.decodeIfPresent([CLIToolConfig].self, forKey: .cliConfigs)) ?? d.cliConfigs
            apiProviders = (try? c.decodeIfPresent([APIProviderConfig].self, forKey: .apiProviders)) ?? d.apiProviders
            activeAPIProviderID = (try? c.decodeIfPresent(String.self, forKey: .activeAPIProviderID)) ?? d.activeAPIProviderID
            promptActions = (try? c.decodeIfPresent([CustomPromptAction].self, forKey: .promptActions)) ?? d.promptActions
            actionFolders = (try? c.decodeIfPresent([ActionFolder].self, forKey: .actionFolders)) ?? d.actionFolders
            keepPastedTextOnClipboard = (try? c.decodeIfPresent(Bool.self, forKey: .keepPastedTextOnClipboard)) ?? d.keepPastedTextOnClipboard
            barPlacements = (try? c.decodeIfPresent([String: BarPlacement].self, forKey: .barPlacements)) ?? d.barPlacements
            agentAccessEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .agentAccessEnabled)) ?? d.agentAccessEnabled
            agentCapabilities = (try? c.decodeIfPresent([String].self, forKey: .agentCapabilities)) ?? d.agentCapabilities
            agentStarredOnly = (try? c.decodeIfPresent(Bool.self, forKey: .agentStarredOnly)) ?? d.agentStarredOnly
            defaultPluginAI = (try? c.decodeIfPresent(String.self, forKey: .defaultPluginAI)) ?? d.defaultPluginAI
        }

        private enum LegacyHotKeyKeys: String, CodingKey {
            case smartBrushHotKey, keyboardTriggerHotKey
        }
    }

    // MARK: - Published Properties

    @Published public var hasCompletedOnboarding: Bool { didSet { save() } }
    @Published public var isSelectionEnabled: Bool { didSet { save() } }
    /// Runtime only, never persisted: auto popups stay off until then. Keyboard summon and the brush keep working.
    @Published public var selectionPausedUntil: Date? { didSet { scheduleResumeTimer() } }
    private var resumeTimer: Timer?
    @Published public var suppressModifier: SuppressModifier { didSet { save() } }
    @Published public var globalAllowSimulatedCopy: Bool { didSet { save() } }
    @Published public var appRules: [AppRule] { didSet { save() } }

    @Published public var hotKeyOverrides: [String: HotKeyShortcut?] { didSet { save(); onHotKeysChanged?() } }
    @Published public var imageCardAnchor: ImageCardAnchor { didSet { save() } }
    @Published public var autoCopyAfterOCR: Bool { didSet { save() } }
    /// 连按两次 ⌘C 在鼠标处弹出胶囊（内容来自用户自己的复制，无需模拟 ⌘C）。
    @Published public var doubleCopySummonEnabled: Bool { didSet { save() } }

    @Published public var maxHistoryItems: Int { didSet { save() } }
    @Published public var historyRetention: HistoryRetention {
        didSet {
            withSyncFlagGuard {
                if !historyRetention.persistsAcrossLaunch {
                    if iCloudSyncHistory { iCloudSyncHistory = false }
                    if historyICloudSyncEnabled { historyICloudSyncEnabled = false }
                }
            }
            save()
        }
    }
    /// Default ON: encrypts local snapshot, WAL, backup, and capture images (AES-256-GCM).
    @Published public var historyEncryptionEnabled: Bool { didSet { save() } }

    // Unified iCloud Sync Preferences (device-local; never overwritten by backup import or remote config sync)
    @Published public var iCloudSyncEnabled: Bool {
        didSet {
            withSyncFlagGuard {
                let effectiveHistory = iCloudSyncEnabled && iCloudSyncHistory && historyRetention.persistsAcrossLaunch
                if historyICloudSyncEnabled != effectiveHistory {
                    historyICloudSyncEnabled = effectiveHistory
                }
            }
            save()
        }
    }
    /// Default ON: end-to-end encrypts all synced cloud config, API keys (if enabled), and history with AES-256-GCM.
    @Published public var iCloudSyncEncryptionEnabled: Bool {
        didSet {
            withSyncFlagGuard {
                if !iCloudSyncEncryptionEnabled && iCloudSyncAPIKeys {
                    iCloudSyncAPIKeys = false
                }
            }
            save()
        }
    }
    @Published public var iCloudSyncAIConfig: Bool { didSet { save() } }
    @Published public var iCloudSyncServiceProviders: Bool { didSet { save() } }
    @Published public var iCloudSyncActionsAndSmart: Bool { didSet { save() } }
    @Published public var iCloudSyncPreferences: Bool { didSet { save() } }
    @Published public var iCloudSyncShortcuts: Bool { didSet { save() } }
    @Published public var iCloudSyncPlugins: Bool { didSet { save() } }
    @Published public var iCloudSyncHistory: Bool {
        didSet {
            withSyncFlagGuard {
                if iCloudSyncHistory && !historyRetention.persistsAcrossLaunch {
                    historyRetention = .oneMonth
                }
                let effectiveHistory = iCloudSyncEnabled && iCloudSyncHistory && historyRetention.persistsAcrossLaunch
                if historyICloudSyncEnabled != effectiveHistory {
                    historyICloudSyncEnabled = effectiveHistory
                }
            }
            save()
        }
    }
    /// Opt-in (default OFF): syncs Keychain API keys for synced providers strictly inside E2EE envelopes.
    @Published public var iCloudSyncAPIKeys: Bool {
        didSet {
            withSyncFlagGuard {
                if iCloudSyncAPIKeys && !iCloudSyncEncryptionEnabled {
                    iCloudSyncAPIKeys = false
                }
            }
            save()
        }
    }
    /// Backward-compatible combined flag (`iCloudSyncEnabled && iCloudSyncHistory`).
    @Published public var historyICloudSyncEnabled: Bool {
        didSet {
            withSyncFlagGuard {
                if historyICloudSyncEnabled {
                    if !historyRetention.persistsAcrossLaunch {
                        historyRetention = .oneMonth
                    }
                    if !iCloudSyncEnabled { iCloudSyncEnabled = true }
                    if !iCloudSyncHistory { iCloudSyncHistory = true }
                } else {
                    if iCloudSyncHistory { iCloudSyncHistory = false }
                }
            }
            save()
        }
    }
    @Published public var historyICloudSyncImages: Bool { didSet { save() } }
    @Published public var showsHistoryInMenuBar: Bool { didSet { save() } }

    @Published public var appearancePreset: AppearancePreset { didSet { save() } }
    @Published public var appLanguage: AppLanguage {
        didSet {
            if isSharedInstance {
                PopLocalization.setAppLanguage(appLanguage)
                if !isRestoring {
                    RecentCapturesStore.shared.rebuildDisplayIndex()
                }
            }
            save()
        }
    }

    public var effectiveLanguage: ResolvedLanguage { appLanguage.resolved() }
    public var effectiveLocale: Locale { effectiveLanguage.locale }
    @Published public var maxPrimaryActions: Int { didSet { save() } }
    @Published public var showsWordCountBadge: Bool { didSet { save() } }
    @Published public var smartDetection: SmartDetectionPreferences { didSet { save() } }

    @Published public var actionOrder: [String] { didSet { save() } }
    @Published public var disabledActionIDs: Set<String> { didSet { save() } }
    @Published public var actionIcons: [String: String] { didSet { save() } }
    /// Not @Published: bumped on every action click and shown by no view, so it must not redraw every open window.
    public var localActionUsageCounts: [String: Int] { didSet { save() } }

    // Pluggable Service Providers
    @Published public var ocrProviders: [OCRProviderConfig] { didSet { save() } }
    @Published public var activeOCRProviderID: String { didSet { save() } }

    @Published public var translationProviders: [TranslationProviderConfig] { didSet { save() } }
    @Published public var activeTranslationProviderID: String { didSet { save() } }
    @Published public var defaultTranslationTarget: TranslationLanguage { didSet { save() } }
    @Published public var secondTranslationLanguage: TranslationLanguage { didSet { save() } }

    @Published public var searchEngines: [SearchEngineConfig] { didSet { save() } }
    @Published public var activeSearchEngineID: String { didSet { save() } }

    @Published public var ttsProviders: [TTSProviderConfig] { didSet { save() } }
    @Published public var activeTTSProviderID: String { didSet { save() } }

    @Published public var noteTargets: [NoteTargetConfig] { didSet { save() } }
    @Published public var activeNoteTargetID: String { didSet { save() } }
    @Published public var includeSourceMetadataInNotes: Bool { didSet { save() } }

    @Published public var preferredAIRoute: PreferredAIDefaultRoute { didSet { save() } }
    /// Which desktop AI app the「桌面客户端」route opens first; empty → the first enabled one.
    @Published public var preferredDesktopAIAppID: String { didSet { save() } }
    /// Edited templates of the shipped AI operations, by operation id; a missing id runs the shipped template.
    @Published public var aiPromptOverrides: [String: String] { didSet { save() } }
    @Published public var enabledDesktopAIAppBundleIDs: Set<String> { didSet { save() } }
    @Published public var customDesktopAITargets: [CustomDesktopAITargetConfig] { didSet { save() } }
    @Published public var sendsToAIDirectly: Bool { didSet { save() } }
    @Published public var magpieRemovedByUser: Bool { didSet { save() } }
    @Published public var preferredTerminalBundleID: String { didSet { save() } }
    @Published public var cliConfigs: [CLIToolConfig] { didSet { save() } }
    @Published public var apiProviders: [APIProviderConfig] { didSet { save() } }
    @Published public var activeAPIProviderID: String { didSet { save() } }
    @Published public var promptActions: [CustomPromptAction] { didSet { save() } }

    @Published public var actionFolders: [ActionFolder] { didSet { save() } }
    @Published public var keepPastedTextOnClipboard: Bool { didSet { save() } }
    @Published public var barPlacements: [String: BarPlacement] { didSet { save() } }

    /// Default OFF. While off, nothing listens for external AI agents at all.
    @Published public var agentAccessEnabled: Bool { didSet { save() } }
    @Published public var agentCapabilities: Set<AgentCapability> { didSet { save() } }
    @Published public var agentStarredOnly: Bool { didSet { save() } }
    /// Goes before `preferredAIRoute` unless empty. Only the user sets it.
    @Published public var defaultPluginAI: String { didSet { save() } }

    public var onHotKeysChanged: (() -> Void)?
    /// Fired whenever a local user edit modifies settings (never fired during initial restore or remote iCloud apply).
    public var onSettingsMutated: (() -> Void)?
    private var isRestoring = false
    internal let isSharedInstance: Bool
    private var isUpdatingSyncFlags = false
    private var pendingSaveWorkItem: DispatchWorkItem?

    private func withSyncFlagGuard(_ body: () -> Void) {
        guard !isRestoring, !isUpdatingSyncFlags else { return }
        isUpdatingSyncFlags = true
        defer { isUpdatingSyncFlags = false }
        body()
    }

    public let supportDirectoryURL: URL
    public let pluginsDirectoryURL: URL
    private let settingsFileURL: URL

    /// Root of every `.shared` store. Under XCTest it is a throwaway folder, so no test can touch the user's real
    /// settings, history or plugins.
    public nonisolated static var defaultSupportDirectory: URL {
        if NSClassFromString("XCTestCase") != nil {
            return FileManager.default.temporaryDirectory.appendingPathComponent("PopAllInOneTests-\(getpid())", isDirectory: true)
        }
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return appSupport.appendingPathComponent("PopAllInOne", isDirectory: true)
    }

    /// Set when settings.json existed but could not be read: what was moved aside, for a toast at launch.
    public let startupRecoveryNote: String?

    /// Defaults are about to replace an unreadable settings.json, and the default history policy (session-only)
    /// would delete the persisted history. Move both aside first so neither is lost.
    private static func setAsideUnreadableSettings(in baseDir: URL, settingsFile: URL) -> String {
        let fm = FileManager.default
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let folder = baseDir.appendingPathComponent("Recovered-\(stamp)", isDirectory: true)
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try? fm.copyItem(at: settingsFile, to: folder.appendingPathComponent("settings.json"))
        var movedHistory = false
        for name in ["capture_history.json", "capture_history.bak", "capture_history.wal", "Captures"] {
            let src = baseDir.appendingPathComponent(name)
            if fm.fileExists(atPath: src.path), (try? fm.moveItem(at: src, to: folder.appendingPathComponent(name))) != nil {
                movedHistory = true
            }
        }
        return L(
            "Settings file could not be read and was reset to defaults. Your previous settings\(movedHistory ? " and history" : "") were saved to \(folder.path)",
            "设置文件无法读取，已恢复默认设置。原设置\(movedHistory ? "和历史记录" : "")已另存到 \(folder.path)"
        )
    }

    public init(customDirectory: URL? = nil) {
        let baseDir = customDirectory ?? Self.defaultSupportDirectory
        self.isSharedInstance = (customDirectory == nil)
        self.supportDirectoryURL = baseDir
        self.pluginsDirectoryURL = baseDir.appendingPathComponent("Plugins", isDirectory: true)
        self.settingsFileURL = baseDir.appendingPathComponent("settings.json")

        try? FileManager.default.createDirectory(at: baseDir, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: pluginsDirectoryURL, withIntermediateDirectories: true)

        let loaded: PersistedData
        var recoveryNote: String?
        if let data = try? Data(contentsOf: settingsFileURL),
           let decoded = try? JSONDecoder().decode(PersistedData.self, from: data) {
            loaded = decoded
        } else {
            loaded = PersistedData()
            if FileManager.default.fileExists(atPath: settingsFileURL.path) {
                recoveryNote = Self.setAsideUnreadableSettings(in: baseDir, settingsFile: settingsFileURL)
            }
        }
        self.startupRecoveryNote = recoveryNote

        self.isRestoring = true
        self.hasCompletedOnboarding = loaded.hasCompletedOnboarding
        self.isSelectionEnabled = loaded.isSelectionEnabled
        self.suppressModifier = loaded.suppressModifier
        self.globalAllowSimulatedCopy = loaded.globalAllowSimulatedCopy
        self.appRules = Self.sanitizeAppRules(loaded.appRules)
        self.hotKeyOverrides = loaded.hotKeyOverrides
        self.imageCardAnchor = loaded.imageCardAnchor
        self.autoCopyAfterOCR = loaded.autoCopyAfterOCR
        self.doubleCopySummonEnabled = loaded.doubleCopySummonEnabled
        self.maxHistoryItems = Self.clampHistoryLimit(loaded.maxHistoryItems)
        self.historyRetention = loaded.historyRetention
        self.historyEncryptionEnabled = loaded.historyEncryptionEnabled
        self.iCloudSyncEnabled = loaded.iCloudSyncEnabled
        self.iCloudSyncEncryptionEnabled = loaded.iCloudSyncEncryptionEnabled
        self.iCloudSyncAIConfig = loaded.iCloudSyncAIConfig
        self.iCloudSyncServiceProviders = loaded.iCloudSyncServiceProviders
        self.iCloudSyncActionsAndSmart = loaded.iCloudSyncActionsAndSmart
        self.iCloudSyncPreferences = loaded.iCloudSyncPreferences
        self.iCloudSyncShortcuts = loaded.iCloudSyncShortcuts
        self.iCloudSyncPlugins = loaded.iCloudSyncPlugins
        let effectiveSyncHistory = loaded.iCloudSyncHistory && loaded.historyRetention.persistsAcrossLaunch
        self.iCloudSyncHistory = effectiveSyncHistory
        self.iCloudSyncAPIKeys = loaded.iCloudSyncAPIKeys && loaded.iCloudSyncEncryptionEnabled
        self.historyICloudSyncEnabled = loaded.iCloudSyncEnabled && effectiveSyncHistory
        self.historyICloudSyncImages = loaded.historyICloudSyncImages
        self.showsHistoryInMenuBar = loaded.showsHistoryInMenuBar
        self.appearancePreset = loaded.appearancePreset
        self.appLanguage = loaded.appLanguage
        if self.isSharedInstance {
            PopLocalization.setAppLanguage(loaded.appLanguage)
        }
        self.maxPrimaryActions = max(3, min(12, loaded.maxPrimaryActions))
        self.showsWordCountBadge = loaded.showsWordCountBadge
        self.smartDetection = loaded.smartDetection
        var seenLoadedActions: Set<String> = []
        var loadedOrder = loaded.actionOrder.filter { seenLoadedActions.insert($0).inserted }
        // The short-lived separate 收藏 (`builtin.web_clip`) merged into 收藏 (`builtin.save_to_note`): keep its spot.
        if loadedOrder.contains("builtin.web_clip") {
            loadedOrder.removeAll { $0 == "builtin.save_to_note" }
            loadedOrder = loadedOrder.map { $0 == "builtin.web_clip" ? "builtin.save_to_note" : $0 }
        }
        self.actionOrder = loadedOrder
        self.disabledActionIDs = Set(loaded.disabledActionIDs)
        self.actionIcons = loaded.actionIcons
        self.localActionUsageCounts = loaded.localActionUsageCounts

        var loadedOCR = loaded.ocrProviders.isEmpty ? OCRProviderConfig.defaultProviders : loaded.ocrProviders
        Self.canonicalizeAppleVisionOCR(&loadedOCR)
        self.ocrProviders = loadedOCR
        self.activeOCRProviderID = loaded.activeOCRProviderID
        var loadedTrans = loaded.translationProviders.isEmpty ? TranslationProviderConfig.defaultProviders : loaded.translationProviders
        for idx in loadedTrans.indices where loadedTrans[idx].kind == .googleWeb && loadedTrans[idx].endpointURL == TranslationServiceRouter.legacyGoogleEndpoint {
            loadedTrans[idx].endpointURL = TranslationServiceRouter.googleEndpoint
        }
        self.translationProviders = TranslationProviderConfig.addingAppleEngine(to: loadedTrans)
        self.activeTranslationProviderID = loaded.activeTranslationProviderID
        self.defaultTranslationTarget = loaded.defaultTranslationTarget
        self.secondTranslationLanguage = loaded.secondTranslationLanguage
        self.searchEngines = loaded.searchEngines.isEmpty ? SearchEngineConfig.defaultEngines : loaded.searchEngines
        self.activeSearchEngineID = loaded.activeSearchEngineID
        let speech = loaded.ttsProviders.droppingRetiredOpenAIPreset(activeID: loaded.activeTTSProviderID)
        self.ttsProviders = speech.isEmpty ? TTSProviderConfig.defaultProviders : speech
        self.activeTTSProviderID = loaded.activeTTSProviderID
        self.noteTargets = loaded.noteTargets.isEmpty ? NoteTargetConfig.defaultTargets : loaded.noteTargets
        self.activeNoteTargetID = loaded.activeNoteTargetID
        self.includeSourceMetadataInNotes = loaded.includeSourceMetadataInNotes

        self.preferredAIRoute = loaded.preferredAIRoute
        self.preferredDesktopAIAppID = loaded.preferredDesktopAIAppID
        self.aiPromptOverrides = loaded.aiPromptOverrides
        var enabledApps = Set(loaded.enabledDesktopAIAppBundleIDs)
        if enabledApps.contains("com.openai.chat") && !enabledApps.contains("com.openai.codex") {
            enabledApps.insert("com.openai.codex")
        }
        if enabledApps.contains("com.alma.app") && !enabledApps.contains("com.yetone.alma") {
            enabledApps.insert("com.yetone.alma")
        }
        self.enabledDesktopAIAppBundleIDs = enabledApps
        self.customDesktopAITargets = loaded.customDesktopAITargets
        self.sendsToAIDirectly = loaded.sendsToAIDirectly
        self.magpieRemovedByUser = loaded.magpieRemovedByUser
        self.preferredTerminalBundleID = loaded.preferredTerminalBundleID
        self.cliConfigs = loaded.cliConfigs
        var apis = loaded.apiProviders
        // Like desktop AI apps: an installed magpie is picked up with zero config (it is not made the default route).
        if !loaded.magpieRemovedByUser, !apis.contains(where: { $0.id == APIProviderConfig.magpieGateway.id }),
           NSWorkspace.shared.urlForApplication(withBundleIdentifier: APIProviderConfig.magpieBundleID) != nil {
            apis.append(.magpieGateway)
        }
        self.apiProviders = apis
        self.activeAPIProviderID = loaded.activeAPIProviderID
        self.promptActions = CustomPromptAction.cleaned(loaded.promptActions)
        var seenFolderIDs: Set<String> = []
        self.actionFolders = loaded.actionFolders.filter { seenFolderIDs.insert($0.id).inserted }
        self.keepPastedTextOnClipboard = loaded.keepPastedTextOnClipboard
        self.barPlacements = loaded.barPlacements
        self.agentAccessEnabled = loaded.agentAccessEnabled
        self.agentCapabilities = Set(loaded.agentCapabilities.compactMap(AgentCapability.init(rawValue:)))
        self.agentStarredOnly = loaded.agentStarredOnly
        self.defaultPluginAI = loaded.defaultPluginAI
        self.isRestoring = false
        if isSharedInstance {
            refreshLoginItemStatus()
            // Opening Settings activates the app, and so does coming back after approving the item in System Settings.
            NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshLoginItemStatus() }
            }
        }
    }

    // MARK: - Active Provider Helpers

    /// Enabled and configured: the only OCR providers that may be selected or run.
    public func isOCRProviderUsable(_ provider: OCRProviderConfig) -> Bool {
        provider.isEnabled && provider.isConfigured(apiProviders: apiProviders, activeAPIProviderID: activeAPIProviderID)
    }

    public var activeOCRProvider: OCRProviderConfig {
        if let selected = ocrProviders.first(where: { $0.id == activeOCRProviderID && isOCRProviderUsable($0) }) {
            return selected
        }
        if let appleVision = ocrProviders.first(where: { $0.id == "ocr.apple_vision" && $0.kind == .appleVision && $0.isEnabled }) {
            return appleVision
        }
        return OCRProviderConfig.defaultProviders[0]
    }

    private nonisolated static func canonicalizeAppleVisionOCR(_ providers: inout [OCRProviderConfig]) {
        if let idx = providers.firstIndex(where: { $0.id.trimmingCharacters(in: .whitespacesAndNewlines) == "ocr.apple_vision" }) {
            providers[idx].id = "ocr.apple_vision"
            providers[idx].kind = .appleVision
            providers[idx].endpointURL = ""
            providers[idx].cliCommandTemplate = ""
            providers[idx].isEnabled = true
        } else {
            providers.insert(OCRProviderConfig.defaultProviders[0], at: 0)
        }
    }

    private static func sanitizeAppRules(_ rules: [AppRule]) -> [AppRule] {
        var seen: Set<String> = []
        var deduped: [AppRule] = []
        for var rule in rules {
            let bid = rule.bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !bid.isEmpty, seen.insert(bid).inserted else { continue }
            rule.bundleIdentifier = bid
            // Password managers are always hard-protected in code; no need to inject or keep unadded entries.
            if AppRule.builtInPasswordManagerBundleIDs.contains(bid) {
                continue
            }
            if !rule.isInert {
                deduped.append(rule)
            }
        }
        return deduped
    }

    /// Enabled and configured: the only translation engines that may be selected or run.
    public func isTranslationProviderUsable(_ provider: TranslationProviderConfig) -> Bool {
        provider.isEnabled && provider.isConfigured(preferredAIRoute: aiRoute, cliConfigs: cliConfigs, apiProviders: apiProviders, activeAPIProviderID: activeAPIProviderID)
    }

    public var translationPair: TranslationPair {
        TranslationPair(first: defaultTranslationTarget, second: secondTranslationLanguage)
    }

    /// What `{{language}}` in a prompt stands for: the language chosen for translations, else the one chosen for this app, else the Mac's.
    public var answerLanguage: String {
        switch appLanguage {
        case .simplifiedChinese where defaultTranslationTarget == .auto: TranslationLanguage.zhHans.promptName
        case .english where defaultTranslationTarget == .auto: TranslationLanguage.en.promptName
        default: translationPair.first.promptName
        }
    }

    public var activeTranslationProvider: TranslationProviderConfig {
        // Never silently swap in another cloud translator; an unusable selection fails loudly when run.
        translationProviders.first(where: { $0.id == activeTranslationProviderID })
            ?? translationProviders.first
            ?? TranslationProviderConfig.defaultProviders[0]
    }

    public var activeSearchEngine: SearchEngineConfig {
        searchEngines.first(where: { $0.id == activeSearchEngineID && $0.isUsable })
            ?? searchEngines.first(where: \.isUsable)
            ?? searchEngines.first
            ?? SearchEngineConfig.defaultEngines[0]
    }

    public func isTTSProviderUsable(_ provider: TTSProviderConfig) -> Bool {
        provider.isConfigured
    }

    public var activeTTSProvider: TTSProviderConfig {
        ttsProviders.first(where: { $0.id == activeTTSProviderID })
            ?? ttsProviders.first
            ?? TTSProviderConfig.defaultProviders[0]
    }

    public var activeNoteTarget: NoteTargetConfig {
        noteTargets.first(where: { $0.id == activeNoteTargetID && $0.isEnabled })
            ?? noteTargets.first(where: \.isEnabled)
            ?? noteTargets.first
            ?? NoteTargetConfig.defaultTargets[0]
    }

    public var enabledNoteTargets: [NoteTargetConfig] {
        let enabled = noteTargets.filter(\.isEnabled)
        return enabled.isEmpty ? [NoteTargetConfig.defaultTargets[0]] : enabled
    }

    public func recordLocalActionUsage(actionID: String, sourceBundleID: String?) {
        guard !actionID.hasPrefix("special.") else { return }
        let cat = SourceAppCategory.classify(bundleID: sourceBundleID).rawValue
        let key = "\(cat)::\(actionID)"
        var map = localActionUsageCounts
        map[key, default: 0] = min(10_000, (map[key] ?? 0) + 1)
        if map.count > 96 {
            let sorted = map.sorted { $0.value > $1.value }.prefix(72)
            map = Dictionary(uniqueKeysWithValues: sorted.map { ($0.key, $0.value) })
        }
        localActionUsageCounts = map
    }

    public func localUsageScore(for actionID: String, sourceBundleID: String?) -> Int {
        let cat = SourceAppCategory.classify(bundleID: sourceBundleID).rawValue
        return localActionUsageCounts["\(cat)::\(actionID)"] ?? 0
    }

    public func makeSnapshot() -> PersistedData {
        var snapshot = PersistedData()
        snapshot.hasCompletedOnboarding = hasCompletedOnboarding
        snapshot.isSelectionEnabled = isSelectionEnabled
        snapshot.suppressModifier = suppressModifier
        snapshot.globalAllowSimulatedCopy = globalAllowSimulatedCopy
        snapshot.appRules = appRules
        snapshot.hasMigratedBuiltInAppRulesV1 = true
        snapshot.hotKeyOverrides = hotKeyOverrides
        snapshot.imageCardAnchor = imageCardAnchor
        snapshot.autoCopyAfterOCR = autoCopyAfterOCR
        snapshot.doubleCopySummonEnabled = doubleCopySummonEnabled
        snapshot.maxHistoryItems = maxHistoryItems
        snapshot.historyRetention = historyRetention
        snapshot.historyEncryptionEnabled = historyEncryptionEnabled
        snapshot.iCloudSyncEnabled = iCloudSyncEnabled
        snapshot.iCloudSyncEncryptionEnabled = iCloudSyncEncryptionEnabled
        snapshot.iCloudSyncAIConfig = iCloudSyncAIConfig
        snapshot.iCloudSyncServiceProviders = iCloudSyncServiceProviders
        snapshot.iCloudSyncActionsAndSmart = iCloudSyncActionsAndSmart
        snapshot.iCloudSyncPreferences = iCloudSyncPreferences
        snapshot.iCloudSyncShortcuts = iCloudSyncShortcuts
        snapshot.iCloudSyncPlugins = iCloudSyncPlugins
        snapshot.iCloudSyncHistory = iCloudSyncHistory
        snapshot.iCloudSyncAPIKeys = iCloudSyncAPIKeys
        snapshot.historyICloudSyncEnabled = historyICloudSyncEnabled
        snapshot.historyICloudSyncImages = historyICloudSyncImages
        snapshot.showsHistoryInMenuBar = showsHistoryInMenuBar
        snapshot.appearancePreset = appearancePreset
        snapshot.appLanguage = appLanguage
        snapshot.maxPrimaryActions = maxPrimaryActions
        snapshot.hasMigratedToCompactSmartBarV2 = true
        snapshot.showsWordCountBadge = showsWordCountBadge
        snapshot.smartDetection = smartDetection
        snapshot.actionOrder = actionOrder
        snapshot.disabledActionIDs = Array(disabledActionIDs).sorted()
        snapshot.actionIcons = actionIcons
        snapshot.localActionUsageCounts = localActionUsageCounts
        snapshot.ocrProviders = ocrProviders
        snapshot.activeOCRProviderID = activeOCRProviderID
        snapshot.translationProviders = translationProviders
        snapshot.activeTranslationProviderID = activeTranslationProviderID
        snapshot.defaultTranslationTarget = defaultTranslationTarget
        snapshot.secondTranslationLanguage = secondTranslationLanguage
        snapshot.searchEngines = searchEngines
        snapshot.activeSearchEngineID = activeSearchEngineID
        snapshot.hasMigratedSearchEnginesV2 = true
        snapshot.ttsProviders = ttsProviders
        snapshot.activeTTSProviderID = activeTTSProviderID
        snapshot.noteTargets = noteTargets
        snapshot.activeNoteTargetID = activeNoteTargetID
        snapshot.includeSourceMetadataInNotes = includeSourceMetadataInNotes
        snapshot.preferredAIRoute = preferredAIRoute
        snapshot.preferredDesktopAIAppID = preferredDesktopAIAppID
        snapshot.aiPromptOverrides = aiPromptOverrides
        snapshot.enabledDesktopAIAppBundleIDs = Array(enabledDesktopAIAppBundleIDs).sorted()
        snapshot.customDesktopAITargets = customDesktopAITargets
        snapshot.sendsToAIDirectly = sendsToAIDirectly
        snapshot.magpieRemovedByUser = magpieRemovedByUser
        snapshot.preferredTerminalBundleID = preferredTerminalBundleID
        snapshot.cliConfigs = cliConfigs
        snapshot.apiProviders = apiProviders
        snapshot.activeAPIProviderID = activeAPIProviderID
        snapshot.promptActions = promptActions
        snapshot.actionFolders = actionFolders
        snapshot.keepPastedTextOnClipboard = keepPastedTextOnClipboard
        snapshot.barPlacements = barPlacements
        snapshot.agentAccessEnabled = agentAccessEnabled
        snapshot.agentCapabilities = agentCapabilities.map(\.rawValue).sorted()
        snapshot.agentStarredOnly = agentStarredOnly
        snapshot.defaultPluginAI = defaultPluginAI
        return snapshot
    }

    /// Debounced disk persistence so rapid typing in Settings never stalls the main thread with repeated atomic JSON writes.
    public func save() {
        guard !isRestoring else { return }
        onSettingsMutated?()
        pendingSaveWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.isRestoring else { return }
            self.pendingSaveWorkItem = nil
            self.writeSnapshot(waitUntilWritten: false)
        }
        pendingSaveWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    /// Flushes current settings to disk synchronously (used on backup import and app termination).
    /// Returns false when the settings could not be encoded or written.
    @discardableResult
    public func saveImmediately() -> Bool {
        guard !isRestoring else { return false }
        pendingSaveWorkItem?.cancel()
        pendingSaveWorkItem = nil
        return writeSnapshot(waitUntilWritten: true)
    }

    /// Settings writes go through one serial queue: debounced saves don't block the main thread on the disk, and a
    /// synchronous flush (termination, import) still lands after every earlier write.
    nonisolated private static let ioQueue = DispatchQueue(label: "com.popallinone.settings.io", qos: .utility)

    @discardableResult
    private func writeSnapshot(waitUntilWritten: Bool) -> Bool {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(makeSnapshot()) else { return false }
        let url = settingsFileURL
        guard waitUntilWritten else {
            Self.ioQueue.async { try? data.write(to: url, options: .atomic) }
            return true
        }
        return Self.ioQueue.sync { (try? data.write(to: url, options: .atomic)) != nil }
    }

    /// Newest backup `schemaVersion` this build understands; newer files are refused instead of half-imported.
    public static let supportedBackupSchemaVersion = 2

    // MARK: - Config & Plugin Backup Import / Export (Keychain Secrets Intentionally Excluded)

    public struct BackupBundle: Codable {
        public var schemaVersion: Int = 2
        public var exportedAt: Date = Date()
        public var settings: PersistedData
        public var pluginSources: [String]
    }

    public func exportBackupData(plugins: [PluginDefinition]) throws -> Data {
        let bundle = BackupBundle(
            schemaVersion: Self.supportedBackupSchemaVersion,
            exportedAt: Date(),
            settings: makeSnapshot(),
            pluginSources: plugins.map(\.rawSource)
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(bundle)
    }

    public struct BackupImportSecurityReport: Equatable {
        public var disabledExecutableProvidersCount: Int = 0
        public var rekeyedCredentialProvidersCount: Int = 0
        public var abortedDueToKeychainUnavailable: Bool = false
        public var savedToDisk: Bool = true
    }

    /// Safely imports settings while enforcing strict P0 trust boundaries:
    /// 1) Executable CLI providers (custom OCR CLI / custom AI CLI) are imported disabled; built-in CLI executable paths are validated against canonical names; duplicate/whitespace-padded CLI IDs are canonicalized, re-keyed and disabled.
    /// 2) Cross-category & duplicate-ID Keychain isolation using canonical trimmed IDs, exact percent-encoded path/query preservation (lowercasing ONLY scheme+host), and bounded fail-closed Keychain retries (aborting cleanly without mutating state if Keychain is persistently unavailable!).
    @discardableResult
    public func applyImportedSettings(
        _ loaded: PersistedData,
        keychainStatusProvider: (String) -> KeychainStore.KeychainLookupStatus = KeychainStore.apiKeyStatus(for:)
    ) -> BackupImportSecurityReport {
        var report = BackupImportSecurityReport()

        func canonicalID(_ raw: String) -> String {
            raw.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        /// Normalizes ONLY scheme & host to lowercase while preserving exact percent-encoded path, trailing slashes, and query!
        func normalizeDestination(_ raw: String) -> String {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return "" }
            guard var comps = URLComponents(string: trimmed) else { return trimmed }
            let origEncodedPath = comps.percentEncodedPath
            let origEncodedQuery = comps.percentEncodedQuery
            let origEncodedFragment = comps.percentEncodedFragment
            comps.scheme = comps.scheme?.lowercased()
            comps.host = comps.host?.lowercased()
            comps.percentEncodedPath = origEncodedPath
            comps.percentEncodedQuery = origEncodedQuery
            comps.percentEncodedFragment = origEncodedFragment
            return comps.string ?? trimmed
        }

        // Unified global ownership + destination map across ALL provider categories sharing KeychainStore namespace!
        var knownOwners: [String: (category: String, dest: String)] = [:]
        for p in APIProviderConfig.defaultProviders { knownOwners[canonicalID(p.id)] = ("api", normalizeDestination(p.baseURL)) }
        for p in OCRProviderConfig.defaultProviders { knownOwners[canonicalID(p.id)] = ("ocr", normalizeDestination(p.endpointURL)) }
        for p in TranslationProviderConfig.defaultProviders { knownOwners[canonicalID(p.id)] = ("trans", normalizeDestination(p.endpointURL)) }
        for p in SearchEngineConfig.defaultEngines { knownOwners[canonicalID(p.id)] = ("search", normalizeDestination(p.urlTemplate)) }
        for p in TTSProviderConfig.defaultProviders { knownOwners[canonicalID(p.id)] = ("tts", normalizeDestination(p.endpointURL)) }
        for p in NoteTargetConfig.defaultTargets { knownOwners[canonicalID(p.id)] = ("note", normalizeDestination(p.credentialDestinationFingerprint)) }

        for p in self.apiProviders { knownOwners[canonicalID(p.id)] = ("api", normalizeDestination(p.baseURL)) }
        for p in self.ocrProviders { knownOwners[canonicalID(p.id)] = ("ocr", normalizeDestination(p.endpointURL)) }
        for p in self.translationProviders { knownOwners[canonicalID(p.id)] = ("trans", normalizeDestination(p.endpointURL)) }
        for p in self.searchEngines { knownOwners[canonicalID(p.id)] = ("search", normalizeDestination(p.urlTemplate)) }
        for p in self.ttsProviders { knownOwners[canonicalID(p.id)] = ("tts", normalizeDestination(p.endpointURL)) }
        for p in self.noteTargets { knownOwners[canonicalID(p.id)] = ("note", normalizeDestination(p.credentialDestinationFingerprint)) }

        // Reserve EVERY canonical provider ID across all 4 categories so two newly imported providers can NEVER share a Keychain slot!
        var reservedIDs: Set<String> = []

        func mustIsolateID(_ id: String, category: String, importedDest: String) -> Bool {
            if id.isEmpty || reservedIDs.contains(id) {
                return true
            }
            if let existing = knownOwners[id] {
                if existing.category != category { return true }
                if !existing.dest.isEmpty && importedDest != existing.dest { return true }
                if existing.dest.isEmpty && !importedDest.isEmpty { return true }
                return false
            }
            // Unknown ID in current settings: fail-closed if Keychain reports .present OR .unavailable(_)
            if keychainStatusProvider(id) != .notFound {
                return true
            }
            return false
        }

        /// Bounded retry generator (max 8 attempts): returns `nil` if Keychain is persistently unavailable so import aborts safely instead of hanging!
        func makeIsolatedID(base: String) -> String? {
            let cleanBase = base.isEmpty ? "provider" : base
            for _ in 0..<8 {
                let candidate = "\(cleanBase).imp.\(UUID().uuidString.prefix(8))"
                if !reservedIDs.contains(candidate),
                   knownOwners[candidate] == nil,
                   keychainStatusProvider(candidate) == .notFound {
                    return candidate
                }
            }
            return nil
        }

        // Sanitize API Providers
        var sanitizedAPIs: [APIProviderConfig] = []
        var activeAPI = canonicalID(loaded.activeAPIProviderID)
        for var p in loaded.apiProviders {
            let origID = canonicalID(p.id)
            p.id = origID
            if mustIsolateID(p.id, category: "api", importedDest: normalizeDestination(p.baseURL)) {
                guard let freshID = makeIsolatedID(base: p.id) else {
                    report.abortedDueToKeychainUnavailable = true
                    return report
                }
                if activeAPI == origID { activeAPI = freshID }
                p.id = freshID
                report.rekeyedCredentialProvidersCount += 1
            }
            reservedIDs.insert(p.id)
            sanitizedAPIs.append(p)
        }

        // Sanitize OCR Providers (disable imported CLI commands + cross-category & duplicate credential isolation)
        var sanitizedOCR: [OCRProviderConfig] = []
        var activeOCR = canonicalID(loaded.activeOCRProviderID)
        for var p in (loaded.ocrProviders.isEmpty ? OCRProviderConfig.defaultProviders : loaded.ocrProviders) {
            let origID = canonicalID(p.id)
            p.id = origID
            if p.id == "ocr.apple_vision" {
                p.kind = .appleVision
                p.endpointURL = ""
                p.cliCommandTemplate = ""
                p.isEnabled = true
            }
            if p.kind == .customCLI && p.isEnabled {
                p.isEnabled = false
                report.disabledExecutableProvidersCount += 1
            }
            if mustIsolateID(p.id, category: "ocr", importedDest: normalizeDestination(p.endpointURL)) {
                guard let freshID = makeIsolatedID(base: p.id) else {
                    report.abortedDueToKeychainUnavailable = true
                    return report
                }
                if activeOCR == origID { activeOCR = freshID }
                p.id = freshID
                report.rekeyedCredentialProvidersCount += 1
            }
            reservedIDs.insert(p.id)
            sanitizedOCR.append(p)
        }
        Self.canonicalizeAppleVisionOCR(&sanitizedOCR)
        reservedIDs.insert("ocr.apple_vision")
        if let activeObj = sanitizedOCR.first(where: { $0.id == activeOCR }) {
            // A backup must not silently turn the brush from on-device OCR into sending screen crops to a server.
            if activeObj.kind != .appleVision || !activeObj.isEnabled {
                activeOCR = "ocr.apple_vision"
            }
        } else {
            activeOCR = "ocr.apple_vision"
        }

        // Sanitize Translation Providers
        var sanitizedTrans: [TranslationProviderConfig] = []
        var activeTrans = canonicalID(loaded.activeTranslationProviderID)
        for var p in (loaded.translationProviders.isEmpty ? TranslationProviderConfig.defaultProviders : loaded.translationProviders) {
            let origID = canonicalID(p.id)
            p.id = origID
            if p.kind == .googleWeb && p.endpointURL == TranslationServiceRouter.legacyGoogleEndpoint {
                p.endpointURL = TranslationServiceRouter.googleEndpoint
            }
            if mustIsolateID(p.id, category: "trans", importedDest: normalizeDestination(p.endpointURL)) {
                guard let freshID = makeIsolatedID(base: p.id) else {
                    report.abortedDueToKeychainUnavailable = true
                    return report
                }
                if activeTrans == origID { activeTrans = freshID }
                p.id = freshID
                report.rekeyedCredentialProvidersCount += 1
            }
            reservedIDs.insert(p.id)
            sanitizedTrans.append(p)
        }

        // Sanitize Search Engines (Web templates + Search APIs sharing Keychain namespace)
        var sanitizedSearch: [SearchEngineConfig] = []
        var activeSearch = canonicalID(loaded.activeSearchEngineID)
        for var p in (loaded.searchEngines.isEmpty ? SearchEngineConfig.defaultEngines : loaded.searchEngines) {
            let origID = canonicalID(p.id)
            p.id = origID
            if mustIsolateID(p.id, category: "search", importedDest: normalizeDestination(p.urlTemplate)) {
                guard let freshID = makeIsolatedID(base: p.id) else {
                    report.abortedDueToKeychainUnavailable = true
                    return report
                }
                if activeSearch == origID { activeSearch = freshID }
                p.id = freshID
                report.rekeyedCredentialProvidersCount += 1
            }
            reservedIDs.insert(p.id)
            sanitizedSearch.append(p)
        }

        // Sanitize TTS Providers
        var sanitizedTTS: [TTSProviderConfig] = []
        var activeTTS = canonicalID(loaded.activeTTSProviderID)
        for var p in (loaded.ttsProviders.isEmpty ? TTSProviderConfig.defaultProviders : loaded.ttsProviders) {
            let origID = canonicalID(p.id)
            p.id = origID
            if mustIsolateID(p.id, category: "tts", importedDest: normalizeDestination(p.endpointURL)) {
                guard let freshID = makeIsolatedID(base: p.id) else {
                    report.abortedDueToKeychainUnavailable = true
                    return report
                }
                if activeTTS == origID { activeTTS = freshID }
                p.id = freshID
                report.rekeyedCredentialProvidersCount += 1
            }
            reservedIDs.insert(p.id)
            sanitizedTTS.append(p)
        }

        // Sanitize Note Targets: isolate Keychain IDs on changed Notion targets AND clear untrusted external local directory paths!
        var sanitizedNotes: [NoteTargetConfig] = []
        var activeNote = canonicalID(loaded.activeNoteTargetID)
        let currentLocalDirsByID = Dictionary(
            uniqueKeysWithValues: self.noteTargets.map { (canonicalID($0.id), $0.localDirectoryPath.trimmingCharacters(in: .whitespacesAndNewlines)) }
        )
        for var p in (loaded.noteTargets.isEmpty ? NoteTargetConfig.defaultTargets : loaded.noteTargets) {
            let origID = canonicalID(p.id)
            p.id = origID
            let importedDir = p.localDirectoryPath.trimmingCharacters(in: .whitespacesAndNewlines)
            if !importedDir.isEmpty, currentLocalDirsByID[origID] != importedDir {
                // Prevent an imported backup from silently redirecting local file appends to arbitrary directories on disk
                p.localDirectoryPath = ""
            }
            if mustIsolateID(p.id, category: "note", importedDest: normalizeDestination(p.credentialDestinationFingerprint)) {
                guard let freshID = makeIsolatedID(base: p.id) else {
                    report.abortedDueToKeychainUnavailable = true
                    return report
                }
                if activeNote == origID { activeNote = freshID }
                p.id = freshID
                report.rekeyedCredentialProvidersCount += 1
            }
            reservedIDs.insert(p.id)
            sanitizedNotes.append(p)
        }

        // Sanitize ALL CLI AI Tools: canonicalize & enforce unique IDs, validate canonical executables for built-in kinds, AND disable custom/tampered/duplicate entries!
        var sanitizedCLIs: [CLIToolConfig] = []
        var seenCLIIDs: Set<String> = []
        for var cli in loaded.cliConfigs {
            var disabledHere = false
            cli.id = canonicalID(cli.id)
            if cli.id.isEmpty || seenCLIIDs.contains(cli.id) {
                let base = cli.id.isEmpty ? "cli" : cli.id
                var uniqueID = "\(base).dup.\(UUID().uuidString.prefix(6))"
                while seenCLIIDs.contains(uniqueID) {
                    uniqueID = "\(base).dup.\(UUID().uuidString.prefix(6))"
                }
                cli.id = uniqueID
                if cli.isEnabled {
                    cli.isEnabled = false
                    disabledHere = true
                }
            }
            seenCLIIDs.insert(cli.id)

            // AGENTS.md rule 5: every executable CLI arrives disabled, built-in kinds included; the user re-enables
            // it after seeing it. Built-in kinds also get their canonical executable back.
            switch cli.kind {
            case .claudeCode: cli.executableNameOrPath = "claude"
            case .codexCLI: cli.executableNameOrPath = "codex"
            case .custom: break
            }
            if cli.isEnabled {
                cli.isEnabled = false
                disabledHere = true
            }
            if disabledHere {
                report.disabledExecutableProvidersCount += 1
            }
            sanitizedCLIs.append(cli)
        }

        var seenImportedActions: Set<String> = []
        let dedupedActionOrder = loaded.actionOrder.filter { seenImportedActions.insert($0).inserted }
        let sanitizedRules = Self.sanitizeAppRules(loaded.appRules)

        self.isRestoring = true
        self.isSelectionEnabled = loaded.isSelectionEnabled
        self.suppressModifier = loaded.suppressModifier
        self.globalAllowSimulatedCopy = loaded.globalAllowSimulatedCopy
        self.appRules = sanitizedRules
        self.hotKeyOverrides = loaded.hotKeyOverrides
        self.imageCardAnchor = loaded.imageCardAnchor
        self.autoCopyAfterOCR = loaded.autoCopyAfterOCR
        self.doubleCopySummonEnabled = loaded.doubleCopySummonEnabled
        // External AI access stays this Mac's own: a backup must never open history to other programs.
        // History retention / limit / encryption / iCloud sync stay this Mac's own: importing a backup must never prune local history or weaken encryption.
        self.showsHistoryInMenuBar = loaded.showsHistoryInMenuBar
        self.appearancePreset = loaded.appearancePreset
        self.appLanguage = loaded.appLanguage
        if self.isSharedInstance {
            PopLocalization.setAppLanguage(loaded.appLanguage)
            RecentCapturesStore.shared.rebuildDisplayIndex()
        }
        self.maxPrimaryActions = max(3, min(12, loaded.maxPrimaryActions))
        self.showsWordCountBadge = loaded.showsWordCountBadge
        var importedDetection = loaded.smartDetection
        // A backup must not switch on sending every selection to a cloud provider: that stays this Mac's own choice.
        if importedDetection.aiEngine == .defaultAPI { importedDetection.aiEngine = .onDevice }
        self.smartDetection = importedDetection
        self.actionOrder = dedupedActionOrder
        self.disabledActionIDs = Set(loaded.disabledActionIDs)
        self.actionIcons = loaded.actionIcons
        self.ocrProviders = sanitizedOCR
        self.activeOCRProviderID = activeOCR
        self.translationProviders = TranslationProviderConfig.addingAppleEngine(to: sanitizedTrans)
        self.activeTranslationProviderID = activeTrans
        self.defaultTranslationTarget = loaded.defaultTranslationTarget
        self.secondTranslationLanguage = loaded.secondTranslationLanguage
        self.searchEngines = sanitizedSearch
        self.activeSearchEngineID = activeSearch
        self.ttsProviders = sanitizedTTS
        self.activeTTSProviderID = activeTTS
        self.noteTargets = sanitizedNotes
        self.activeNoteTargetID = activeNote
        self.includeSourceMetadataInNotes = loaded.includeSourceMetadataInNotes
        self.preferredAIRoute = loaded.preferredAIRoute
        self.preferredDesktopAIAppID = loaded.preferredDesktopAIAppID
        self.aiPromptOverrides = loaded.aiPromptOverrides
        self.enabledDesktopAIAppBundleIDs = Set(loaded.enabledDesktopAIAppBundleIDs)
        self.customDesktopAITargets = loaded.customDesktopAITargets
        self.sendsToAIDirectly = loaded.sendsToAIDirectly
        self.magpieRemovedByUser = loaded.magpieRemovedByUser
        self.preferredTerminalBundleID = loaded.preferredTerminalBundleID
        self.cliConfigs = sanitizedCLIs
        self.apiProviders = sanitizedAPIs
        self.activeAPIProviderID = activeAPI
        self.promptActions = CustomPromptAction.cleaned(loaded.promptActions)
        var seenFolderIDs: Set<String> = []
        self.actionFolders = loaded.actionFolders.filter { seenFolderIDs.insert($0.id).inserted }
        self.keepPastedTextOnClipboard = loaded.keepPastedTextOnClipboard
        self.barPlacements = loaded.barPlacements
        self.isRestoring = false
        report.savedToDisk = saveImmediately()
        onHotKeysChanged?()
        onSettingsMutated?()
        return report
    }

    /// Runs a batch of mutations from iCloud sync without triggering `onSettingsMutated` echo pushes,
    /// then flushes cleanly to disk.
    internal func performRemoteSyncUpdate(hotKeysChanged: Bool, _ mutations: () -> Void) {
        isRestoring = true
        mutations()
        isRestoring = false
        _ = saveImmediately()
        if hotKeysChanged {
            onHotKeysChanged?()
        }
    }

    internal nonisolated static func canonicalizeAppleVisionOCRForSync(_ providers: inout [OCRProviderConfig]) {
        canonicalizeAppleVisionOCR(&providers)
    }

    internal static func sanitizeAppRulesForSync(_ rules: [AppRule]) -> [AppRule] {
        sanitizeAppRules(rules)
    }

    // MARK: - Shortcut Registry Helpers

    public static let historyLimitChoices = [20, 50, 100, 200, 500, 1000, 2000]

    static func clampHistoryLimit(_ value: Int) -> Int {
        max(10, min(2000, value))
    }

    /// Restores every Tweaks value (advanced tuning card) to its shipped default.
    public func resetTweaks() {
        let d = PersistedData()
        keepPastedTextOnClipboard = d.keepPastedTextOnClipboard
        globalAllowSimulatedCopy = d.globalAllowSimulatedCopy
    }

    public func shortcut(for action: AppShortcutAction) -> HotKeyShortcut? {
        if let override = hotKeyOverrides[action.rawValue] {
            return override
        }
        return action.defaultShortcut
    }

    /// Pass nil to unbind the action (distinct from resetting it to its default).
    public func setShortcut(_ shortcut: HotKeyShortcut?, for action: AppShortcutAction) {
        hotKeyOverrides.updateValue(shortcut, forKey: action.rawValue)
    }

    public func resetShortcut(for action: AppShortcutAction) {
        hotKeyOverrides.removeValue(forKey: action.rawValue)
    }

    public func shortcutDisplay(for action: AppShortcutAction) -> String {
        shortcut(for: action)?.displayString ?? L("Not Set", "未设置")
    }

    // MARK: - App Policy Helpers

    public func isSelectionDisabled(for bundleID: String?) -> Bool {
        guard let bundleID else { return false }
        if AppRule.builtInPasswordManagerBundleIDs.contains(bundleID) {
            return true
        }
        return appRules.first(where: { $0.bundleIdentifier == bundleID })?.disableSelectionPopup ?? false
    }

    public func isShortcutOnly(for bundleID: String?) -> Bool {
        guard let bundleID else { return false }
        return appRules.first(where: { $0.bundleIdentifier == bundleID })?.shortcutOnly ?? false
    }

    public var hasWebsiteRules: Bool { appRules.contains { $0.websiteHost != nil } }

    public func isWebsiteQuiet(_ host: String) -> Bool { appRules.contains { $0.covers(host: host) } }

    /// Stops the automatic popup on a website; the summon shortcut still works there.
    public func setWebsiteQuiet(_ on: Bool, host: String) {
        appRules.removeAll { $0.covers(host: host) }
        if on { appRules.append(.website(host)) }
    }

    // MARK: Place of the Action Bar

    /// The key of a placement for every app that has none of its own.
    static let everywhere = "*"

    /// `places` are the IDs of where the selection is, most exact first. The key is nil while the user has not moved the bar.
    func barPlacement(for places: [String]) -> (key: String?, placement: BarPlacement) {
        for key in places + [Self.everywhere] {
            if let placement = barPlacements[key] { return (key, placement) }
        }
        return (nil, BarPlacement())
    }

    public var isSelectionPaused: Bool {
        (selectionPausedUntil ?? .distantPast) > Date()
    }

    /// Whether a mouse selection may pop the capsule by itself here. Explicit triggers (⌥⌘P, ⌘C⌘C) only honour the hard mute.
    public func isAutoPopupSuppressed(for bundleID: String?) -> Bool {
        isSelectionPaused || isSelectionDisabled(for: bundleID) || isShortcutOnly(for: bundleID)
    }

    public func pauseSelection(minutes: Int) {
        selectionPausedUntil = Date().addingTimeInterval(TimeInterval(minutes * 60))
    }

    private func scheduleResumeTimer() {
        resumeTimer?.invalidate()
        resumeTimer = nil
        guard let until = selectionPausedUntil else { return }
        let delay = until.timeIntervalSinceNow
        guard delay > 0 else {
            selectionPausedUntil = nil
            return
        }
        resumeTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.selectionPausedUntil = nil }
        }
    }

    public func setShortcutOnly(_ on: Bool, bundleID: String, appName: String) {
        if let idx = appRules.firstIndex(where: { $0.bundleIdentifier == bundleID }) {
            appRules[idx].shortcutOnly = on
            if appRules[idx].isInert {
                appRules.remove(at: idx)
            }
        } else if on {
            appRules.append(AppRule(bundleIdentifier: bundleID, appName: appName, shortcutOnly: true))
        }
    }

    public func isSimulatedCopyAllowed(for bundleID: String?) -> Bool {
        guard globalAllowSimulatedCopy else { return false }
        guard let bundleID else { return true }
        if AppRule.builtInPasswordManagerBundleIDs.contains(bundleID)
            || AppRule.builtInTerminalBundleIDs.contains(bundleID) {
            return false
        }
        if let rule = appRules.first(where: { $0.bundleIdentifier == bundleID }) {
            return !rule.disableSimulatedCopy && !rule.disableSelectionPopup
        }
        return true
    }

    public func toggleCurrentAppSelectionBlacklist(bundleID: String, appName: String) {
        if let idx = appRules.firstIndex(where: { $0.bundleIdentifier == bundleID }) {
            appRules[idx].disableSelectionPopup.toggle()
            if appRules[idx].isInert {
                appRules.remove(at: idx)
            }
        } else {
            // Only disable popup — leave `disableSimulatedCopy` untouched so re-enabling from Menu Bar cleanly restores Electron/web apps!
            appRules.append(AppRule(
                bundleIdentifier: bundleID,
                appName: appName,
                disableSelectionPopup: true,
                disableSimulatedCopy: false
            ))
        }
    }

    // MARK: - Launch at Login

    /// Cached: the system takes ~10 ms per query, and the 通用 page reads it several times for every redraw.
    @Published private var loginItemStatus: SMAppService.Status = .notRegistered

    private func refreshLoginItemStatus() {
        Task { [weak self] in
            let status = await Task.detached(priority: .userInitiated) { SMAppService.mainApp.status }.value
            if let self, self.loginItemStatus != status { self.loginItemStatus = status }
        }
    }

    /// On while registered, including while macOS still waits for the user to approve the login item.
    public var launchAtLoginEnabled: Bool {
        get { [.enabled, .requiresApproval].contains(loginItemStatus) }
        set {
            do {
                if newValue {
                    try SMAppService.mainApp.register()
                } else {
                    try SMAppService.mainApp.unregister()
                }
            } catch {
                ToastHUDController.shared.show(
                    message: L(
                        "Could not \(newValue ? "enable" : "disable") Launch at Login: \(error.localizedDescription)",
                        "无法\(newValue ? "开启" : "关闭")登录时自动启动：\(error.localizedDescription)"
                    ),
                    symbol: "exclamationmark.triangle",
                    tint: .orange,
                    duration: 4
                )
            }
            loginItemStatus = SMAppService.mainApp.status
            if newValue && launchAtLoginNeedsApproval {
                ToastHUDController.shared.show(
                    message: L(
                        "Allow PopAllInOne in System Settings › General › Login Items",
                        "请在「系统设置 › 通用 › 登录项」中允许 PopAllInOne"
                    ),
                    symbol: "hand.raised",
                    duration: 4
                )
                SMAppService.openSystemSettingsLoginItems()
            }
            objectWillChange.send()
        }
    }

    public var launchAtLoginNeedsApproval: Bool { loginItemStatus == .requiresApproval }
}

extension NSColor {
    public static func fromHex(_ hex: String) -> NSColor? {
        var cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("#") {
            cleaned.removeFirst()
        }
        guard cleaned.count == 6, let value = UInt64(cleaned, radix: 16) else { return nil }
        let r = CGFloat((value >> 16) & 0xFF) / 255.0
        let g = CGFloat((value >> 8) & 0xFF) / 255.0
        let b = CGFloat(value & 0xFF) / 255.0
        return NSColor(srgbRed: r, green: g, blue: b, alpha: 1.0)
    }
}
