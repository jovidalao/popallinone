import Foundation
import CryptoKit

// MARK: - Sync Categories & Per-Section Payloads

public enum CloudSyncCategory: String, Codable, CaseIterable, Identifiable, Sendable {
    case aiConfig = "ai"
    case serviceProviders = "services"
    case actionsAndSmart = "actions"
    case preferences = "preferences"
    case shortcuts = "shortcuts"
    case plugins = "plugins"
    case apiKeys = "secrets"

    public var id: String { rawValue }

    public var fileName: String { "\(rawValue).section" }

    public var displayName: String {
        switch self {
        case .aiConfig: return L("AI Settings", "AI 配置")
        case .serviceProviders: return L("Translation, OCR & Services", "翻译、OCR 与其他服务")
        case .actionsAndSmart: return L("Action Bar & Smart Detection", "动作栏与智能识别")
        case .preferences: return L("Selection, Brush & Appearance", "划词、画笔与外观")
        case .shortcuts: return L("Global Shortcuts", "全局快捷键")
        case .plugins: return L("Custom Plugins", "自定义插件")
        case .apiKeys: return L("Service API Keys", "服务商 API 密钥")
        }
    }
}

public protocol ThreeWaySyncMergeable: Codable, Equatable {
    static func mergeThreeWay(base: Self?, local: Self, remote: Self, preferRemoteOnConflict: Bool) -> Self
}

public struct SyncedAIConfig: ThreeWaySyncMergeable, @unchecked Sendable {
    public var preferredAIRoute: PreferredAIDefaultRoute
    public var preferredDesktopAIAppID: String
    public var aiPromptOverrides: [String: String]
    public var enabledDesktopAIAppBundleIDs: [String]
    public var customDesktopAITargets: [CustomDesktopAITargetConfig]
    /// `sendsToAIDirectly`. Keeps the name from 1.2.0, which cannot read a config without it.
    public var desktopAIAutoSubmit: Bool
    public var magpieRemovedByUser: Bool
    public var preferredTerminalBundleID: String
    public var cliConfigs: [CLIToolConfig]
    public var apiProviders: [APIProviderConfig]
    public var activeAPIProviderID: String
    public var promptActions: [CustomPromptAction]

    public init(from data: AppSettings.PersistedData) {
        self.preferredAIRoute = data.preferredAIRoute
        self.preferredDesktopAIAppID = data.preferredDesktopAIAppID
        self.aiPromptOverrides = data.aiPromptOverrides
        self.enabledDesktopAIAppBundleIDs = Array(Set(data.enabledDesktopAIAppBundleIDs)).sorted()
        self.customDesktopAITargets = data.customDesktopAITargets
        self.desktopAIAutoSubmit = data.sendsToAIDirectly
        self.magpieRemovedByUser = data.magpieRemovedByUser
        self.preferredTerminalBundleID = data.preferredTerminalBundleID
        self.cliConfigs = data.cliConfigs
        self.apiProviders = data.apiProviders
        self.activeAPIProviderID = data.activeAPIProviderID
        self.promptActions = data.promptActions
    }

    public static func mergeThreeWay(base: Self?, local: Self, remote: Self, preferRemoteOnConflict: Bool) -> Self {
        let mergedAPIs = ThreeWayMerge.mergeIdentifiableArray(
            base: base?.apiProviders,
            local: local.apiProviders,
            remote: remote.apiProviders,
            preferRemoteOnConflict: preferRemoteOnConflict
        )
        var mergedActiveAPI = ThreeWayMerge.mergeScalar(
            base: base?.activeAPIProviderID,
            local: local.activeAPIProviderID,
            remote: remote.activeAPIProviderID,
            preferRemoteOnConflict: preferRemoteOnConflict
        )
        if !mergedAPIs.contains(where: { $0.id == mergedActiveAPI }), let first = mergedAPIs.first {
            mergedActiveAPI = first.id
        }
        return SyncedAIConfig(
            preferredAIRoute: ThreeWayMerge.mergeScalar(base: base?.preferredAIRoute, local: local.preferredAIRoute, remote: remote.preferredAIRoute, preferRemoteOnConflict: preferRemoteOnConflict),
            preferredDesktopAIAppID: ThreeWayMerge.mergeScalar(base: base?.preferredDesktopAIAppID, local: local.preferredDesktopAIAppID, remote: remote.preferredDesktopAIAppID, preferRemoteOnConflict: preferRemoteOnConflict),
            aiPromptOverrides: ThreeWayMerge.mergeDictionary(base: base?.aiPromptOverrides, local: local.aiPromptOverrides, remote: remote.aiPromptOverrides, preferRemoteOnConflict: preferRemoteOnConflict),
            enabledDesktopAIAppBundleIDs: ThreeWayMerge.mergeSortedSet(base: base?.enabledDesktopAIAppBundleIDs, local: local.enabledDesktopAIAppBundleIDs, remote: remote.enabledDesktopAIAppBundleIDs),
            customDesktopAITargets: ThreeWayMerge.mergeIdentifiableArray(base: base?.customDesktopAITargets, local: local.customDesktopAITargets, remote: remote.customDesktopAITargets, preferRemoteOnConflict: preferRemoteOnConflict),
            desktopAIAutoSubmit: ThreeWayMerge.mergeScalar(base: base?.desktopAIAutoSubmit, local: local.desktopAIAutoSubmit, remote: remote.desktopAIAutoSubmit, preferRemoteOnConflict: preferRemoteOnConflict),
            magpieRemovedByUser: ThreeWayMerge.mergeScalar(base: base?.magpieRemovedByUser, local: local.magpieRemovedByUser, remote: remote.magpieRemovedByUser, preferRemoteOnConflict: preferRemoteOnConflict),
            preferredTerminalBundleID: ThreeWayMerge.mergeScalar(base: base?.preferredTerminalBundleID, local: local.preferredTerminalBundleID, remote: remote.preferredTerminalBundleID, preferRemoteOnConflict: preferRemoteOnConflict),
            cliConfigs: ThreeWayMerge.mergeIdentifiableArray(base: base?.cliConfigs, local: local.cliConfigs, remote: remote.cliConfigs, preferRemoteOnConflict: preferRemoteOnConflict),
            apiProviders: mergedAPIs,
            activeAPIProviderID: mergedActiveAPI,
            promptActions: ThreeWayMerge.mergeIdentifiableArray(base: base?.promptActions, local: local.promptActions, remote: remote.promptActions, preferRemoteOnConflict: preferRemoteOnConflict)
        )
    }

    private init(
        preferredAIRoute: PreferredAIDefaultRoute,
        preferredDesktopAIAppID: String,
        aiPromptOverrides: [String: String],
        enabledDesktopAIAppBundleIDs: [String],
        customDesktopAITargets: [CustomDesktopAITargetConfig],
        desktopAIAutoSubmit: Bool,
        magpieRemovedByUser: Bool,
        preferredTerminalBundleID: String,
        cliConfigs: [CLIToolConfig],
        apiProviders: [APIProviderConfig],
        activeAPIProviderID: String,
        promptActions: [CustomPromptAction]
    ) {
        self.preferredAIRoute = preferredAIRoute
        self.preferredDesktopAIAppID = preferredDesktopAIAppID
        self.aiPromptOverrides = aiPromptOverrides
        self.enabledDesktopAIAppBundleIDs = enabledDesktopAIAppBundleIDs
        self.customDesktopAITargets = customDesktopAITargets
        self.desktopAIAutoSubmit = desktopAIAutoSubmit
        self.magpieRemovedByUser = magpieRemovedByUser
        self.preferredTerminalBundleID = preferredTerminalBundleID
        self.cliConfigs = cliConfigs
        self.apiProviders = apiProviders
        self.activeAPIProviderID = activeAPIProviderID
        self.promptActions = promptActions
    }
}

public struct SyncedServiceProvidersConfig: ThreeWaySyncMergeable, @unchecked Sendable {
    public var ocrProviders: [OCRProviderConfig]
    public var activeOCRProviderID: String
    public var translationProviders: [TranslationProviderConfig]
    public var activeTranslationProviderID: String
    public var defaultTranslationTarget: TranslationLanguage
    /// nil = automatic, or written by a version without it. Omitted from the JSON then, so older records keep their hash.
    public var secondTranslationLanguage: TranslationLanguage?
    public var searchEngines: [SearchEngineConfig]
    public var activeSearchEngineID: String
    public var ttsProviders: [TTSProviderConfig]
    public var activeTTSProviderID: String
    public var noteTargets: [NoteTargetConfig]
    public var activeNoteTargetID: String
    public var includeSourceMetadataInNotes: Bool

    public init(from data: AppSettings.PersistedData) {
        self.ocrProviders = data.ocrProviders
        self.activeOCRProviderID = data.activeOCRProviderID
        self.translationProviders = data.translationProviders
        self.activeTranslationProviderID = data.activeTranslationProviderID
        self.defaultTranslationTarget = data.defaultTranslationTarget
        self.secondTranslationLanguage = data.secondTranslationLanguage == .auto ? nil : data.secondTranslationLanguage
        self.searchEngines = data.searchEngines
        self.activeSearchEngineID = data.activeSearchEngineID
        self.ttsProviders = data.ttsProviders
        self.activeTTSProviderID = data.activeTTSProviderID
        self.noteTargets = data.noteTargets
        self.activeNoteTargetID = data.activeNoteTargetID
        self.includeSourceMetadataInNotes = data.includeSourceMetadataInNotes
    }

    public static func mergeThreeWay(base: Self?, local: Self, remote: Self, preferRemoteOnConflict: Bool) -> Self {
        let ocr = ThreeWayMerge.mergeIdentifiableArray(base: base?.ocrProviders, local: local.ocrProviders, remote: remote.ocrProviders, preferRemoteOnConflict: preferRemoteOnConflict)
        let trans = ThreeWayMerge.mergeIdentifiableArray(base: base?.translationProviders, local: local.translationProviders, remote: remote.translationProviders, preferRemoteOnConflict: preferRemoteOnConflict)
        let search = ThreeWayMerge.mergeIdentifiableArray(base: base?.searchEngines, local: local.searchEngines, remote: remote.searchEngines, preferRemoteOnConflict: preferRemoteOnConflict)
        let tts = ThreeWayMerge.mergeIdentifiableArray(base: base?.ttsProviders, local: local.ttsProviders, remote: remote.ttsProviders, preferRemoteOnConflict: preferRemoteOnConflict)
        let notes = ThreeWayMerge.mergeIdentifiableArray(base: base?.noteTargets, local: local.noteTargets, remote: remote.noteTargets, preferRemoteOnConflict: preferRemoteOnConflict)

        var activeOCR = ThreeWayMerge.mergeScalar(base: base?.activeOCRProviderID, local: local.activeOCRProviderID, remote: remote.activeOCRProviderID, preferRemoteOnConflict: preferRemoteOnConflict)
        if !ocr.contains(where: { $0.id == activeOCR }), let first = ocr.first { activeOCR = first.id }
        var activeTrans = ThreeWayMerge.mergeScalar(base: base?.activeTranslationProviderID, local: local.activeTranslationProviderID, remote: remote.activeTranslationProviderID, preferRemoteOnConflict: preferRemoteOnConflict)
        if !trans.contains(where: { $0.id == activeTrans }), let first = trans.first { activeTrans = first.id }
        var activeSearch = ThreeWayMerge.mergeScalar(base: base?.activeSearchEngineID, local: local.activeSearchEngineID, remote: remote.activeSearchEngineID, preferRemoteOnConflict: preferRemoteOnConflict)
        if !search.contains(where: { $0.id == activeSearch }), let first = search.first { activeSearch = first.id }
        var activeTTS = ThreeWayMerge.mergeScalar(base: base?.activeTTSProviderID, local: local.activeTTSProviderID, remote: remote.activeTTSProviderID, preferRemoteOnConflict: preferRemoteOnConflict)
        if !tts.contains(where: { $0.id == activeTTS }), let first = tts.first { activeTTS = first.id }
        var activeNote = ThreeWayMerge.mergeScalar(base: base?.activeNoteTargetID, local: local.activeNoteTargetID, remote: remote.activeNoteTargetID, preferRemoteOnConflict: preferRemoteOnConflict)
        if !notes.contains(where: { $0.id == activeNote }), let first = notes.first { activeNote = first.id }

        return SyncedServiceProvidersConfig(
            ocrProviders: ocr,
            activeOCRProviderID: activeOCR,
            translationProviders: trans,
            activeTranslationProviderID: activeTrans,
            defaultTranslationTarget: ThreeWayMerge.mergeScalar(base: base?.defaultTranslationTarget, local: local.defaultTranslationTarget, remote: remote.defaultTranslationTarget, preferRemoteOnConflict: preferRemoteOnConflict),
            secondTranslationLanguage: ThreeWayMerge.mergeScalar(base: base?.secondTranslationLanguage, local: local.secondTranslationLanguage, remote: remote.secondTranslationLanguage, preferRemoteOnConflict: preferRemoteOnConflict),
            searchEngines: search,
            activeSearchEngineID: activeSearch,
            ttsProviders: tts,
            activeTTSProviderID: activeTTS,
            noteTargets: notes,
            activeNoteTargetID: activeNote,
            includeSourceMetadataInNotes: ThreeWayMerge.mergeScalar(base: base?.includeSourceMetadataInNotes, local: local.includeSourceMetadataInNotes, remote: remote.includeSourceMetadataInNotes, preferRemoteOnConflict: preferRemoteOnConflict)
        )
    }

    private init(
        ocrProviders: [OCRProviderConfig],
        activeOCRProviderID: String,
        translationProviders: [TranslationProviderConfig],
        activeTranslationProviderID: String,
        defaultTranslationTarget: TranslationLanguage,
        secondTranslationLanguage: TranslationLanguage?,
        searchEngines: [SearchEngineConfig],
        activeSearchEngineID: String,
        ttsProviders: [TTSProviderConfig],
        activeTTSProviderID: String,
        noteTargets: [NoteTargetConfig],
        activeNoteTargetID: String,
        includeSourceMetadataInNotes: Bool
    ) {
        self.ocrProviders = ocrProviders
        self.activeOCRProviderID = activeOCRProviderID
        self.translationProviders = translationProviders
        self.activeTranslationProviderID = activeTranslationProviderID
        self.defaultTranslationTarget = defaultTranslationTarget
        self.secondTranslationLanguage = secondTranslationLanguage
        self.searchEngines = searchEngines
        self.activeSearchEngineID = activeSearchEngineID
        self.ttsProviders = ttsProviders
        self.activeTTSProviderID = activeTTSProviderID
        self.noteTargets = noteTargets
        self.activeNoteTargetID = activeNoteTargetID
        self.includeSourceMetadataInNotes = includeSourceMetadataInNotes
    }
}

public struct SyncedActionsAndSmartConfig: ThreeWaySyncMergeable, @unchecked Sendable {
    public var maxPrimaryActions: Int
    public var showsWordCountBadge: Bool
    public var smartDetection: SmartDetectionPreferences
    public var actionOrder: [String]
    public var disabledActionIDs: [String]
    public var actionFolders: [ActionFolder]
    /// Nil from a Mac with an older version: it says nothing about icons, so it must not clear them.
    public var actionIcons: [String: String]?

    public init(from data: AppSettings.PersistedData) {
        self.maxPrimaryActions = data.maxPrimaryActions
        self.showsWordCountBadge = data.showsWordCountBadge
        self.smartDetection = data.smartDetection
        self.actionOrder = data.actionOrder
        self.disabledActionIDs = Array(Set(data.disabledActionIDs)).sorted()
        self.actionFolders = data.actionFolders
        self.actionIcons = data.actionIcons
    }

    public static func mergeThreeWay(base: Self?, local: Self, remote: Self, preferRemoteOnConflict: Bool) -> Self {
        var sd = SmartDetectionPreferences()
        let bsd = base?.smartDetection
        let lsd = local.smartDetection
        let rsd = remote.smartDetection
        sd.isEnabled = ThreeWayMerge.mergeScalar(base: bsd?.isEnabled, local: lsd.isEnabled, remote: rsd.isEnabled, preferRemoteOnConflict: preferRemoteOnConflict)
        sd.detectURLs = ThreeWayMerge.mergeScalar(base: bsd?.detectURLs, local: lsd.detectURLs, remote: rsd.detectURLs, preferRemoteOnConflict: preferRemoteOnConflict)
        sd.detectEmails = ThreeWayMerge.mergeScalar(base: bsd?.detectEmails, local: lsd.detectEmails, remote: rsd.detectEmails, preferRemoteOnConflict: preferRemoteOnConflict)
        sd.detectPhones = ThreeWayMerge.mergeScalar(base: bsd?.detectPhones, local: lsd.detectPhones, remote: rsd.detectPhones, preferRemoteOnConflict: preferRemoteOnConflict)
        sd.detectLocalPaths = ThreeWayMerge.mergeScalar(base: bsd?.detectLocalPaths, local: lsd.detectLocalPaths, remote: rsd.detectLocalPaths, preferRemoteOnConflict: preferRemoteOnConflict)
        sd.detectColors = ThreeWayMerge.mergeScalar(base: bsd?.detectColors, local: lsd.detectColors, remote: rsd.detectColors, preferRemoteOnConflict: preferRemoteOnConflict)
        sd.detectTimestamps = ThreeWayMerge.mergeScalar(base: bsd?.detectTimestamps, local: lsd.detectTimestamps, remote: rsd.detectTimestamps, preferRemoteOnConflict: preferRemoteOnConflict)
        sd.detectMath = ThreeWayMerge.mergeScalar(base: bsd?.detectMath, local: lsd.detectMath, remote: rsd.detectMath, preferRemoteOnConflict: preferRemoteOnConflict)
        sd.detectJSON = ThreeWayMerge.mergeScalar(base: bsd?.detectJSON, local: lsd.detectJSON, remote: rsd.detectJSON, preferRemoteOnConflict: preferRemoteOnConflict)
        sd.detectJWT = ThreeWayMerge.mergeScalar(base: bsd?.detectJWT, local: lsd.detectJWT, remote: rsd.detectJWT, preferRemoteOnConflict: preferRemoteOnConflict)
        sd.detectEncodedText = ThreeWayMerge.mergeScalar(base: bsd?.detectEncodedText, local: lsd.detectEncodedText, remote: rsd.detectEncodedText, preferRemoteOnConflict: preferRemoteOnConflict)
        sd.detectCron = ThreeWayMerge.mergeScalar(base: bsd?.detectCron, local: lsd.detectCron, remote: rsd.detectCron, preferRemoteOnConflict: preferRemoteOnConflict)
        sd.detectCodeSnippets = ThreeWayMerge.mergeScalar(base: bsd?.detectCodeSnippets, local: lsd.detectCodeSnippets, remote: rsd.detectCodeSnippets, preferRemoteOnConflict: preferRemoteOnConflict)
        sd.detectsEntities = ThreeWayMerge.mergeScalar(base: bsd?.detectsEntities, local: lsd.detectsEntities, remote: rsd.detectsEntities, preferRemoteOnConflict: preferRemoteOnConflict)
        sd.aiEngine = ThreeWayMerge.mergeScalar(base: bsd?.aiEngine, local: lsd.aiEngine, remote: rsd.aiEngine, preferRemoteOnConflict: preferRemoteOnConflict)

        return SyncedActionsAndSmartConfig(
            maxPrimaryActions: ThreeWayMerge.mergeScalar(base: base?.maxPrimaryActions, local: local.maxPrimaryActions, remote: remote.maxPrimaryActions, preferRemoteOnConflict: preferRemoteOnConflict),
            showsWordCountBadge: ThreeWayMerge.mergeScalar(base: base?.showsWordCountBadge, local: local.showsWordCountBadge, remote: remote.showsWordCountBadge, preferRemoteOnConflict: preferRemoteOnConflict),
            smartDetection: sd,
            actionOrder: ThreeWayMerge.mergeScalar(base: base?.actionOrder, local: local.actionOrder, remote: remote.actionOrder, preferRemoteOnConflict: preferRemoteOnConflict),
            disabledActionIDs: ThreeWayMerge.mergeSortedSet(base: base?.disabledActionIDs, local: local.disabledActionIDs, remote: remote.disabledActionIDs),
            actionFolders: ThreeWayMerge.mergeIdentifiableArray(base: base?.actionFolders, local: local.actionFolders, remote: remote.actionFolders, preferRemoteOnConflict: preferRemoteOnConflict),
            actionIcons: remote.actionIcons.map { ThreeWayMerge.mergeDictionary(base: base?.actionIcons, local: local.actionIcons ?? [:], remote: $0, preferRemoteOnConflict: preferRemoteOnConflict) } ?? local.actionIcons
        )
    }

    private init(
        maxPrimaryActions: Int,
        showsWordCountBadge: Bool,
        smartDetection: SmartDetectionPreferences,
        actionOrder: [String],
        disabledActionIDs: [String],
        actionFolders: [ActionFolder],
        actionIcons: [String: String]?
    ) {
        self.maxPrimaryActions = maxPrimaryActions
        self.showsWordCountBadge = showsWordCountBadge
        self.smartDetection = smartDetection
        self.actionOrder = actionOrder
        self.disabledActionIDs = disabledActionIDs
        self.actionFolders = actionFolders
        self.actionIcons = actionIcons
    }
}

public struct SyncedPreferencesConfig: ThreeWaySyncMergeable, @unchecked Sendable {
    public var appearancePreset: AppearancePreset
    public var appLanguage: AppLanguage?
    public var isSelectionEnabled: Bool
    public var suppressModifier: SuppressModifier
    public var globalAllowSimulatedCopy: Bool
    public var appRules: [AppRule]
    public var doubleCopySummonEnabled: Bool
    public var keepPastedTextOnClipboard: Bool
    public var imageCardAnchor: ImageCardAnchor
    public var autoCopyAfterOCR: Bool
    public var showsHistoryInMenuBar: Bool

    public init(from data: AppSettings.PersistedData) {
        self.appearancePreset = data.appearancePreset
        self.appLanguage = data.appLanguage == .system ? nil : data.appLanguage
        self.isSelectionEnabled = data.isSelectionEnabled
        self.suppressModifier = data.suppressModifier
        self.globalAllowSimulatedCopy = data.globalAllowSimulatedCopy
        self.appRules = data.appRules
        self.doubleCopySummonEnabled = data.doubleCopySummonEnabled
        self.keepPastedTextOnClipboard = data.keepPastedTextOnClipboard
        self.imageCardAnchor = data.imageCardAnchor
        self.autoCopyAfterOCR = data.autoCopyAfterOCR
        self.showsHistoryInMenuBar = data.showsHistoryInMenuBar
    }

    public static func mergeThreeWay(base: Self?, local: Self, remote: Self, preferRemoteOnConflict: Bool) -> Self {
        let mergedLang = ThreeWayMerge.mergeScalar(
            base: base.map { $0.appLanguage ?? .system },
            local: local.appLanguage ?? .system,
            remote: remote.appLanguage ?? .system,
            preferRemoteOnConflict: preferRemoteOnConflict
        )
        return SyncedPreferencesConfig(
            appearancePreset: ThreeWayMerge.mergeScalar(base: base?.appearancePreset, local: local.appearancePreset, remote: remote.appearancePreset, preferRemoteOnConflict: preferRemoteOnConflict),
            appLanguage: mergedLang == .system ? nil : mergedLang,
            isSelectionEnabled: ThreeWayMerge.mergeScalar(base: base?.isSelectionEnabled, local: local.isSelectionEnabled, remote: remote.isSelectionEnabled, preferRemoteOnConflict: preferRemoteOnConflict),
            suppressModifier: ThreeWayMerge.mergeScalar(base: base?.suppressModifier, local: local.suppressModifier, remote: remote.suppressModifier, preferRemoteOnConflict: preferRemoteOnConflict),
            globalAllowSimulatedCopy: ThreeWayMerge.mergeScalar(base: base?.globalAllowSimulatedCopy, local: local.globalAllowSimulatedCopy, remote: remote.globalAllowSimulatedCopy, preferRemoteOnConflict: preferRemoteOnConflict),
            appRules: ThreeWayMerge.mergeIdentifiableArray(base: base?.appRules, local: local.appRules, remote: remote.appRules, preferRemoteOnConflict: preferRemoteOnConflict),
            doubleCopySummonEnabled: ThreeWayMerge.mergeScalar(base: base?.doubleCopySummonEnabled, local: local.doubleCopySummonEnabled, remote: remote.doubleCopySummonEnabled, preferRemoteOnConflict: preferRemoteOnConflict),
            keepPastedTextOnClipboard: ThreeWayMerge.mergeScalar(base: base?.keepPastedTextOnClipboard, local: local.keepPastedTextOnClipboard, remote: remote.keepPastedTextOnClipboard, preferRemoteOnConflict: preferRemoteOnConflict),
            imageCardAnchor: ThreeWayMerge.mergeScalar(base: base?.imageCardAnchor, local: local.imageCardAnchor, remote: remote.imageCardAnchor, preferRemoteOnConflict: preferRemoteOnConflict),
            autoCopyAfterOCR: ThreeWayMerge.mergeScalar(base: base?.autoCopyAfterOCR, local: local.autoCopyAfterOCR, remote: remote.autoCopyAfterOCR, preferRemoteOnConflict: preferRemoteOnConflict),
            showsHistoryInMenuBar: ThreeWayMerge.mergeScalar(base: base?.showsHistoryInMenuBar, local: local.showsHistoryInMenuBar, remote: remote.showsHistoryInMenuBar, preferRemoteOnConflict: preferRemoteOnConflict)
        )
    }

    private init(
        appearancePreset: AppearancePreset,
        appLanguage: AppLanguage?,
        isSelectionEnabled: Bool,
        suppressModifier: SuppressModifier,
        globalAllowSimulatedCopy: Bool,
        appRules: [AppRule],
        doubleCopySummonEnabled: Bool,
        keepPastedTextOnClipboard: Bool,
        imageCardAnchor: ImageCardAnchor,
        autoCopyAfterOCR: Bool,
        showsHistoryInMenuBar: Bool
    ) {
        self.appearancePreset = appearancePreset
        self.appLanguage = appLanguage
        self.isSelectionEnabled = isSelectionEnabled
        self.suppressModifier = suppressModifier
        self.globalAllowSimulatedCopy = globalAllowSimulatedCopy
        self.appRules = appRules
        self.doubleCopySummonEnabled = doubleCopySummonEnabled
        self.keepPastedTextOnClipboard = keepPastedTextOnClipboard
        self.imageCardAnchor = imageCardAnchor
        self.autoCopyAfterOCR = autoCopyAfterOCR
        self.showsHistoryInMenuBar = showsHistoryInMenuBar
    }
}

public struct SyncedShortcutsConfig: ThreeWaySyncMergeable, @unchecked Sendable {
    public var hotKeyOverrides: [String: HotKeyShortcut?]

    public init(from data: AppSettings.PersistedData) {
        self.hotKeyOverrides = data.hotKeyOverrides
    }

    public static func mergeThreeWay(base: Self?, local: Self, remote: Self, preferRemoteOnConflict: Bool) -> Self {
        SyncedShortcutsConfig(
            hotKeyOverrides: ThreeWayMerge.mergeOptionalValueDictionary(
                base: base?.hotKeyOverrides,
                local: local.hotKeyOverrides,
                remote: remote.hotKeyOverrides,
                preferRemoteOnConflict: preferRemoteOnConflict
            )
        )
    }

    private init(hotKeyOverrides: [String: HotKeyShortcut?]) {
        self.hotKeyOverrides = hotKeyOverrides
    }
}

// MARK: - Deterministic 3-Way Field, Dictionary, Set & Identifiable-Collection Merger

public enum ThreeWayMerge {
    private enum DictSlot<V: Equatable>: Equatable {
        case absent
        case present(V)
    }

    public static func mergeScalar<T: Equatable>(
        base: T?,
        local: T,
        remote: T,
        preferRemoteOnConflict: Bool
    ) -> T {
        if local == remote { return local }
        if let base {
            if local == base && remote != base { return remote }
            if local != base && remote == base { return local }
        }
        return preferRemoteOnConflict ? remote : local
    }

    public static func mergeDictionary<K: Hashable, V: Equatable>(
        base: [K: V]?,
        local: [K: V],
        remote: [K: V],
        preferRemoteOnConflict: Bool
    ) -> [K: V] {
        var allKeys = Set(local.keys).union(remote.keys)
        if let base { allKeys.formUnion(base.keys) }
        var out: [K: V] = [:]
        for k in allKeys {
            let l = local[k]
            let r = remote[k]
            if l == r {
                if let val = l { out[k] = val }
                continue
            }
            if let base {
                let b = base[k]
                if l == b && r != b {
                    if let val = r { out[k] = val }
                } else if l != b && r == b {
                    if let val = l { out[k] = val }
                } else {
                    if let val = (preferRemoteOnConflict ? r : l) { out[k] = val }
                }
            } else {
                // Base-less initial union: preserve keys added on either Mac!
                if let l, r == nil {
                    out[k] = l
                } else if l == nil, let r {
                    out[k] = r
                } else if let val = (preferRemoteOnConflict ? r : l) {
                    out[k] = val
                }
            }
        }
        return out
    }

    public static func mergeOptionalValueDictionary<K: Hashable, V: Equatable>(
        base: [K: V?]?,
        local: [K: V?],
        remote: [K: V?],
        preferRemoteOnConflict: Bool
    ) -> [K: V?] {
        func slot(_ dict: [K: V?], _ key: K) -> DictSlot<V?> {
            if let idx = dict.index(forKey: key) {
                return .present(dict.values[idx])
            }
            return .absent
        }
        var allKeys = Set(local.keys).union(remote.keys)
        if let base { allKeys.formUnion(base.keys) }
        var out: [K: V?] = [:]
        for k in allKeys {
            let l = slot(local, k)
            let r = slot(remote, k)
            let chosen: DictSlot<V?>
            if l == r {
                chosen = l
            } else if let base {
                let b = slot(base, k)
                if l == b && r != b {
                    chosen = r
                } else if l != b && r == b {
                    chosen = l
                } else {
                    chosen = preferRemoteOnConflict ? r : l
                }
            } else {
                // Base-less initial union: preserve shortcuts customized on either Mac!
                switch (l, r) {
                case (.present, .absent): chosen = l
                case (.absent, .present): chosen = r
                default: chosen = preferRemoteOnConflict ? r : l
                }
            }
            if case .present(let optVal) = chosen {
                out.updateValue(optVal, forKey: k)
            }
        }
        return out
    }

    public static func mergeSortedSet(base: [String]?, local: [String], remote: [String]) -> [String] {
        let lSet = Set(local)
        let rSet = Set(remote)
        if lSet == rSet { return Array(lSet).sorted() }
        guard let base else {
            return Array(lSet.union(rSet)).sorted()
        }
        let bSet = Set(base)
        let all = bSet.union(lSet).union(rSet)
        var out: [String] = []
        for item in all {
            let inB = bSet.contains(item)
            let inL = lSet.contains(item)
            let inR = rSet.contains(item)
            if inL == inR {
                if inL { out.append(item) }
            } else if inL == inB {
                if inR { out.append(item) }
            } else if inR == inB {
                if inL { out.append(item) }
            }
        }
        return out.sorted()
    }

    public static func mergeIdentifiableArray<Item: Identifiable & Equatable>(
        base: [Item]?,
        local: [Item],
        remote: [Item],
        preferRemoteOnConflict: Bool
    ) -> [Item] where Item.ID: Hashable {
        if local == remote { return local }
        let baseByID = base.map { Dictionary($0.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }) }
        let localByID = Dictionary(local.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let remoteByID = Dictionary(remote.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        // Deterministic ordering: follow the preferred side's list order, then append any unique additions from the other side.
        var orderedIDs: [Item.ID] = []
        var seen: Set<Item.ID> = []
        let primaryOrder = preferRemoteOnConflict ? remote.map(\.id) : local.map(\.id)
        let secondaryOrder = preferRemoteOnConflict ? local.map(\.id) : remote.map(\.id)
        for id in primaryOrder where seen.insert(id).inserted { orderedIDs.append(id) }
        for id in secondaryOrder where seen.insert(id).inserted { orderedIDs.append(id) }

        var out: [Item] = []
        for id in orderedIDs {
            let l = localByID[id]
            let r = remoteByID[id]
            if l == r {
                if let item = l { out.append(item) }
                continue
            }
            if let baseByID {
                let b = baseByID[id]
                if l == b && r != b {
                    // Only remote changed (or deleted) this item.
                    if let item = r { out.append(item) }
                } else if l != b && r == b {
                    // Only local changed (or deleted) this item.
                    if let item = l { out.append(item) }
                } else {
                    // Concurrent conflict on the exact same item ID.
                    if let item = (preferRemoteOnConflict ? r : l) { out.append(item) }
                }
            } else {
                // Base-less initial union: keep unique custom items added on BOTH Macs!
                if let l, r == nil {
                    out.append(l)
                } else if l == nil, let r {
                    out.append(r)
                } else if let item = (preferRemoteOnConflict ? r : l) {
                    out.append(item)
                }
            }
        }
        return out
    }
}

// MARK: - Plugins & API Keys Payloads

public struct SyncedPluginRecord: Codable, Equatable, Sendable {
    public var id: String
    public var rawSource: String
    public var sourceSHA256: String
    public var updatedAt: Date
    public var originDeviceID: String

    public init(id: String, rawSource: String, sourceSHA256: String, updatedAt: Date, originDeviceID: String) {
        self.id = id
        self.rawSource = rawSource
        self.sourceSHA256 = sourceSHA256
        self.updatedAt = updatedAt
        self.originDeviceID = originDeviceID
    }
}

public struct SyncedPluginsPayload: Codable, Equatable, Sendable {
    public var plugins: [String: SyncedPluginRecord]
    public var tombstones: [String: Date]

    public init(plugins: [String: SyncedPluginRecord] = [:], tombstones: [String: Date] = [:]) {
        self.plugins = plugins
        self.tombstones = tombstones
    }

    /// Conflict-free union of two versions (used to merge NSFileVersion conflict copies without dropping any plugin or deletion).
    public static func union(_ a: Self, _ b: Self) -> Self {
        var tombstones = a.tombstones
        for (id, date) in b.tombstones {
            tombstones[id] = max(tombstones[id] ?? .distantPast, date)
        }
        var plugins = a.plugins
        for (id, recB) in b.plugins {
            if let recA = plugins[id] {
                if recB.updatedAt > recA.updatedAt
                    || (recB.updatedAt == recA.updatedAt && recB.originDeviceID < recA.originDeviceID) {
                    plugins[id] = recB
                }
            } else {
                plugins[id] = recB
            }
        }
        return SyncedPluginsPayload(plugins: plugins, tombstones: tombstones)
    }
}

public struct PendingSyncedPlugin: Identifiable, Equatable, @unchecked Sendable {
    public let id: String
    public let plugin: PluginDefinition
    public let sourceSHA256: String
    public let updatedAt: Date
    public let isUpdateToExisting: Bool

    public init(id: String, plugin: PluginDefinition, sourceSHA256: String, updatedAt: Date, isUpdateToExisting: Bool) {
        self.id = id
        self.plugin = plugin
        self.sourceSHA256 = sourceSHA256
        self.updatedAt = updatedAt
        self.isUpdateToExisting = isUpdateToExisting
    }
}

public struct SyncedAPIKeyEntry: Codable, Equatable, Sendable {
    public var providerID: String
    public var apiKey: String
    public var boundHost: String
    public var updatedAt: Date
    public var originDeviceID: String

    public init(providerID: String, apiKey: String, boundHost: String, updatedAt: Date, originDeviceID: String) {
        self.providerID = providerID
        self.apiKey = apiKey
        self.boundHost = boundHost
        self.updatedAt = updatedAt
        self.originDeviceID = originDeviceID
    }
}

public struct SyncedAPIKeysPayload: Codable, Equatable, Sendable {
    public var entries: [String: SyncedAPIKeyEntry]
    public var tombstones: [String: Date]

    public init(entries: [String: SyncedAPIKeyEntry] = [:], tombstones: [String: Date] = [:]) {
        self.entries = entries
        self.tombstones = tombstones
    }

    public static func union(_ a: Self, _ b: Self) -> Self {
        var tombstones = a.tombstones
        for (id, date) in b.tombstones {
            tombstones[id] = max(tombstones[id] ?? .distantPast, date)
        }
        var entries = a.entries
        for (id, entryB) in b.entries {
            if let entryA = entries[id] {
                if entryB.updatedAt > entryA.updatedAt
                    || (entryB.updatedAt == entryA.updatedAt && entryB.originDeviceID < entryA.originDeviceID) {
                    entries[id] = entryB
                }
            } else {
                entries[id] = entryB
            }
        }
        return SyncedAPIKeysPayload(entries: entries, tombstones: tombstones)
    }
}

// MARK: - Versioned Section Envelope with Header Pre-Check & Lamport Clock

private struct CloudSectionEnvelopeHeader: Codable {
    let schemaVersion: Int
    let category: CloudSyncCategory
}

public struct CloudConfigSectionEnvelope<Payload: Codable & Equatable>: Codable, Equatable {
    public static var supportedSchemaVersion: Int { 1 }

    public var schemaVersion: Int
    public var category: CloudSyncCategory
    public var updatedAt: Date
    public var logicalClock: UInt64
    public var originDeviceID: String
    public var contentHash: String
    public var payload: Payload

    public init(
        schemaVersion: Int = 1,
        category: CloudSyncCategory,
        updatedAt: Date,
        logicalClock: UInt64 = 1,
        originDeviceID: String,
        contentHash: String,
        payload: Payload
    ) {
        self.schemaVersion = schemaVersion
        self.category = category
        self.updatedAt = updatedAt
        self.logicalClock = logicalClock
        self.originDeviceID = originDeviceID
        self.contentHash = contentHash
        self.payload = payload
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decode(Int.self, forKey: .schemaVersion)
        category = try c.decode(CloudSyncCategory.self, forKey: .category)
        updatedAt = try c.decode(Date.self, forKey: .updatedAt)
        logicalClock = (try? c.decodeIfPresent(UInt64.self, forKey: .logicalClock)) ?? 0
        originDeviceID = try c.decode(String.self, forKey: .originDeviceID)
        contentHash = try c.decode(String.self, forKey: .contentHash)
        payload = try c.decode(Payload.self, forKey: .payload)
    }
}

// MARK: - Local Baseline State (3-Way Base Snapshot + Lamport Clock + Vault ID Tracking)

public struct SectionLocalSyncMeta: Codable, Equatable, Sendable {
    public var lastLocalContentHash: String
    public var lastSyncedRemoteHash: String?
    public var localModifiedAt: Date
    public var lastSyncedLogicalClock: UInt64
    /// Canonical JSON of the last synced common ancestor payload (enables true 3-way field & item-level merge!).
    public var lastSyncedBasePayload: Data?

    public init(
        lastLocalContentHash: String,
        lastSyncedRemoteHash: String?,
        localModifiedAt: Date,
        lastSyncedLogicalClock: UInt64 = 0,
        lastSyncedBasePayload: Data? = nil
    ) {
        self.lastLocalContentHash = lastLocalContentHash
        self.lastSyncedRemoteHash = lastSyncedRemoteHash
        self.localModifiedAt = localModifiedAt
        self.lastSyncedLogicalClock = lastSyncedLogicalClock
        self.lastSyncedBasePayload = lastSyncedBasePayload
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        lastLocalContentHash = try c.decode(String.self, forKey: .lastLocalContentHash)
        lastSyncedRemoteHash = try? c.decodeIfPresent(String.self, forKey: .lastSyncedRemoteHash)
        localModifiedAt = try c.decode(Date.self, forKey: .localModifiedAt)
        lastSyncedLogicalClock = (try? c.decodeIfPresent(UInt64.self, forKey: .lastSyncedLogicalClock)) ?? 0
        lastSyncedBasePayload = try? c.decodeIfPresent(Data.self, forKey: .lastSyncedBasePayload)
    }
}

public struct CloudConfigLocalSyncState: Codable, Equatable, Sendable {
    public var schemaVersion: Int = 1
    public var deviceID: String
    public var lastVaultID: UUID?
    public var logicalClock: UInt64 = 0
    public var sections: [String: SectionLocalSyncMeta] = [:]

    public var pluginTimestamps: [String: Date] = [:]
    public var pluginTombstones: [String: Date] = [:]
    public var pluginSyncedHashes: [String: String] = [:]
    public var dismissedRemotePlugins: [String: String] = [:]

    public var apiKeyTimestamps: [String: Date] = [:]
    public var apiKeyTombstones: [String: Date] = [:]
    public var apiKeySyncedHashes: [String: String] = [:]

    public init(deviceID: String = UUID().uuidString) {
        self.deviceID = deviceID
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = (try? c.decodeIfPresent(Int.self, forKey: .schemaVersion)) ?? 1
        deviceID = (try? c.decodeIfPresent(String.self, forKey: .deviceID)) ?? UUID().uuidString
        lastVaultID = try? c.decodeIfPresent(UUID.self, forKey: .lastVaultID)
        logicalClock = (try? c.decodeIfPresent(UInt64.self, forKey: .logicalClock)) ?? 0
        sections = (try? c.decodeIfPresent([String: SectionLocalSyncMeta].self, forKey: .sections)) ?? [:]
        pluginTimestamps = (try? c.decodeIfPresent([String: Date].self, forKey: .pluginTimestamps)) ?? [:]
        pluginTombstones = (try? c.decodeIfPresent([String: Date].self, forKey: .pluginTombstones)) ?? [:]
        pluginSyncedHashes = (try? c.decodeIfPresent([String: String].self, forKey: .pluginSyncedHashes)) ?? [:]
        dismissedRemotePlugins = (try? c.decodeIfPresent([String: String].self, forKey: .dismissedRemotePlugins)) ?? [:]
        apiKeyTimestamps = (try? c.decodeIfPresent([String: Date].self, forKey: .apiKeyTimestamps)) ?? [:]
        apiKeyTombstones = (try? c.decodeIfPresent([String: Date].self, forKey: .apiKeyTombstones)) ?? [:]
        apiKeySyncedHashes = (try? c.decodeIfPresent([String: String].self, forKey: .apiKeySyncedHashes)) ?? [:]
    }
}

// MARK: - Injectable Keychain Bridge (Real Keychain in App, In-Memory Mock in Unit Tests)

public struct APIKeySyncBridge: Sendable {
    public let status: @Sendable (String) -> KeychainStore.KeychainLookupStatus
    public let readWithHost: @Sendable (String) -> (key: String, boundHost: String)?
    public let saveSilently: @Sendable (_ key: String, _ providerID: String, _ destination: String) -> Bool
    public let deleteSilently: @Sendable (_ providerID: String) -> Bool

    public init(
        status: @escaping @Sendable (String) -> KeychainStore.KeychainLookupStatus,
        readWithHost: @escaping @Sendable (String) -> (key: String, boundHost: String)?,
        saveSilently: @escaping @Sendable (_ key: String, _ providerID: String, _ destination: String) -> Bool,
        deleteSilently: @escaping @Sendable (_ providerID: String) -> Bool
    ) {
        self.status = status
        self.readWithHost = readWithHost
        self.saveSilently = saveSilently
        self.deleteSilently = deleteSilently
    }

    public static let live = APIKeySyncBridge(
        status: { KeychainStore.apiKeyStatus(for: $0) },
        readWithHost: { KeychainStore.readAPIKeyWithBoundHost(for: $0) },
        saveSilently: { key, providerID, destination in
            (try? KeychainStore.saveAPIKey(key, for: providerID, destination: destination, notifySync: false)) != nil
        },
        deleteSilently: { providerID in
            (try? KeychainStore.deleteAPIKey(for: providerID, notifySync: false)) != nil
        }
    )
}

// MARK: - Config Sync Snapshot & Plan Results

public struct ConfigSyncScope: Equatable, Sendable {
    public var aiConfig: Bool
    public var serviceProviders: Bool
    public var actionsAndSmart: Bool
    public var preferences: Bool
    public var shortcuts: Bool
    public var plugins: Bool
    public var apiKeys: Bool

    public init(
        aiConfig: Bool = true,
        serviceProviders: Bool = true,
        actionsAndSmart: Bool = true,
        preferences: Bool = true,
        shortcuts: Bool = true,
        plugins: Bool = true,
        apiKeys: Bool = false
    ) {
        self.aiConfig = aiConfig
        self.serviceProviders = serviceProviders
        self.actionsAndSmart = actionsAndSmart
        self.preferences = preferences
        self.shortcuts = shortcuts
        self.plugins = plugins
        self.apiKeys = apiKeys
    }

    public var hasAnyConfigCategory: Bool {
        aiConfig || serviceProviders || actionsAndSmart || preferences || shortcuts || plugins || apiKeys
    }

    public var enabledCoreCategoryCount: Int {
        [aiConfig, serviceProviders, actionsAndSmart, preferences, shortcuts, plugins].filter { $0 }.count
    }
}

public struct LocalAPIKeySnapshot: Sendable {
    public let providerID: String
    public let expectedDestinationHost: String
    public let key: String?
    public let boundHost: String

    public init(providerID: String, expectedDestinationHost: String, key: String?, boundHost: String) {
        self.providerID = providerID
        self.expectedDestinationHost = expectedDestinationHost
        self.key = key
        self.boundHost = boundHost
    }
}

public struct ConfigSyncContext: @unchecked Sendable {
    public let scope: ConfigSyncScope
    public let cloudEncryptionEnabled: Bool
    public let localSettings: AppSettings.PersistedData
    public let localPlugins: [String: String] // pluginID -> rawSource
    public let localAPIKeys: [String: LocalAPIKeySnapshot] // providerID -> snapshot (for eligible providers)
    public let localState: CloudConfigLocalSyncState
    public let now: Date

    public init(
        scope: ConfigSyncScope,
        cloudEncryptionEnabled: Bool,
        localSettings: AppSettings.PersistedData,
        localPlugins: [String: String],
        localAPIKeys: [String: LocalAPIKeySnapshot],
        localState: CloudConfigLocalSyncState,
        now: Date = Date()
    ) {
        self.scope = scope
        self.cloudEncryptionEnabled = cloudEncryptionEnabled
        self.localSettings = localSettings
        self.localPlugins = localPlugins
        self.localAPIKeys = localAPIKeys
        self.localState = localState
        self.now = now
    }
}

public struct PulledConfigChanges: @unchecked Sendable {
    public var aiConfig: SyncedAIConfig?
    public var serviceProviders: SyncedServiceProvidersConfig?
    public var actionsAndSmart: SyncedActionsAndSmartConfig?
    public var preferences: SyncedPreferencesConfig?
    public var shortcuts: SyncedShortcutsConfig?
    public var pendingPlugins: [PendingSyncedPlugin] = []
    public var pluginIDsToDelete: Set<String> = []
    public var apiKeysToSave: [SyncedAPIKeyEntry] = []
    public var apiKeysToDelete: Set<String> = []
    public var isCloudEncrypted: Bool = true
    public var syncedRemoteHashes: [CloudSyncCategory: String] = [:]
    public var syncedBasePayloads: [CloudSyncCategory: Data] = [:]
    public var warnings: [String] = []
    public var hasPendingDownloads: Bool = false

    public var hasSettingsMutations: Bool {
        aiConfig != nil || serviceProviders != nil || actionsAndSmart != nil || preferences != nil || shortcuts != nil
    }
}

public struct ConfigSyncResult: @unchecked Sendable {
    public let state: HistoryICloudSyncState
    public let pulled: PulledConfigChanges?
    public let updatedLocalState: CloudConfigLocalSyncState?
    public let syncedSectionCount: Int
    public let vaultManifest: HistoryCloudVaultManifest?
}

// MARK: - Config iCloud Sync Engine

public enum ConfigICloudSyncEngine {
    public static let tombstoneMaxAge: TimeInterval = 60 * 86_400
    /// Any wall-clock timestamp more than 24h in the future is treated as clock skew and clamped for LWW comparisons.
    private static let maxAllowedFutureSkew: TimeInterval = 24 * 3600

    private static let defaultPersistedData: AppSettings.PersistedData = {
        var data = AppSettings.PersistedData()
        AppSettings.canonicalizeAppleVisionOCRForSync(&data.ocrProviders)
        return data
    }()
    private static let defaultPersistedDataWithMagpie: AppSettings.PersistedData = {
        var data = defaultPersistedData
        if !data.apiProviders.contains(where: { $0.id == APIProviderConfig.magpieGateway.id }) {
            data.apiProviders.append(.magpieGateway)
        }
        return data
    }()

    private static func defaultHashes(for category: CloudSyncCategory) -> Set<String> {
        switch category {
        case .aiConfig:
            return [
                canonicalHash(SyncedAIConfig(from: defaultPersistedData)),
                canonicalHash(SyncedAIConfig(from: defaultPersistedDataWithMagpie))
            ]
        case .serviceProviders:
            return [canonicalHash(SyncedServiceProvidersConfig(from: defaultPersistedData))]
        case .actionsAndSmart:
            return [canonicalHash(SyncedActionsAndSmartConfig(from: defaultPersistedData))]
        case .preferences:
            return [canonicalHash(SyncedPreferencesConfig(from: defaultPersistedData))]
        case .shortcuts:
            return [canonicalHash(SyncedShortcutsConfig(from: defaultPersistedData))]
        case .plugins, .apiKeys:
            return []
        }
    }

    public static func canonicalJSONEncoder() -> JSONEncoder {
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        return enc
    }

    public static func canonicalJSONDecoder() -> JSONDecoder {
        JSONDecoder()
    }

    public static func canonicalJSONData<T: Encodable>(_ value: T) -> Data? {
        try? canonicalJSONEncoder().encode(value)
    }

    public static func canonicalHash<T: Encodable>(_ value: T) -> String {
        guard let data = canonicalJSONData(value) else { return "" }
        return HistorySyncCrypto.sha256Hex(data)
    }

    public static func apiKeyEntryHash(apiKey: String, boundHost: String) -> String {
        HistorySyncCrypto.sha256Hex(Data("\(boundHost)\u{0}\(apiKey)".utf8))
    }

    public static func pluginSourceHash(_ rawSource: String) -> String {
        HistorySyncCrypto.sha256Hex(Data(rawSource.utf8))
    }

    /// Computes canonical content hashes for the five AppSettings-backed sections.
    public static func sectionHashes(for data: AppSettings.PersistedData) -> [CloudSyncCategory: String] {
        [
            .aiConfig: canonicalHash(SyncedAIConfig(from: data)),
            .serviceProviders: canonicalHash(SyncedServiceProvidersConfig(from: data)),
            .actionsAndSmart: canonicalHash(SyncedActionsAndSmartConfig(from: data)),
            .preferences: canonicalHash(SyncedPreferencesConfig(from: data)),
            .shortcuts: canonicalHash(SyncedShortcutsConfig(from: data))
        ]
    }

    /// Runs one complete two-way config sync pass on the shared vault engine's serial queue.
    public static func performSync(
        using vaultEngine: HistoryICloudSyncEngine,
        context: ConfigSyncContext,
        forceRewriteEncryptionMode: Bool = false
    ) async -> ConfigSyncResult {
        await vaultEngine.runVaultOperationAsync(
            encryptionEnabled: context.cloudEncryptionEnabled,
            forceRewriteEncryptionMode: forceRewriteEncryptionMode
        ) { access in
            executeOnQueue(vaultEngine: vaultEngine, access: access, context: context)
        }
    }

    /// Bounded synchronous push used on app termination.
    @discardableResult
    public static func pushSyncForTermination(
        using vaultEngine: HistoryICloudSyncEngine,
        context: ConfigSyncContext
    ) -> ConfigSyncResult {
        vaultEngine.runVaultOperationSync(
            encryptionEnabled: context.cloudEncryptionEnabled,
            forceRewriteEncryptionMode: false
        ) { access in
            executeOnQueue(vaultEngine: vaultEngine, access: access, context: context)
        }
    }

    private static func executeOnQueue(
        vaultEngine: HistoryICloudSyncEngine,
        access: VaultSyncAccess,
        context: ConfigSyncContext
    ) -> ConfigSyncResult {
        let backend: HistoryICloudBackend
        let manifest: HistoryCloudVaultManifest
        let cloudKey: SymmetricKey?
        let rewriteAllRemote: Bool

        switch access {
        case .ready(let b, let m, let k, let rewrite):
            backend = b
            manifest = m
            cloudKey = k
            rewriteAllRemote = rewrite
        case .unavailable(let reason):
            return ConfigSyncResult(state: .unavailable(reason: reason), pulled: nil, updatedLocalState: nil, syncedSectionCount: 0, vaultManifest: nil)
        case .downloading:
            return ConfigSyncResult(state: .downloading, pulled: nil, updatedLocalState: nil, syncedSectionCount: 0, vaultManifest: vaultEngine.currentVaultManifest())
        case .needsUnlock(let fp, let hasPass):
            return ConfigSyncResult(
                state: .needsUnlock(vaultFingerprint: fp, hasPassphrase: hasPass),
                pulled: nil,
                updatedLocalState: nil,
                syncedSectionCount: 0,
                vaultManifest: vaultEngine.currentVaultManifest()
            )
        case .encryptionModeMismatch(let cloudIsEncrypted):
            return ConfigSyncResult(
                state: .encryptionModeMismatch(cloudIsEncrypted: cloudIsEncrypted),
                pulled: nil,
                updatedLocalState: nil,
                syncedSectionCount: 0,
                vaultManifest: vaultEngine.currentVaultManifest()
            )
        case .incompatibleVersion(let remoteVersion):
            return ConfigSyncResult(
                state: .incompatibleVersion(remoteVersion: remoteVersion),
                pulled: nil,
                updatedLocalState: nil,
                syncedSectionCount: 0,
                vaultManifest: vaultEngine.currentVaultManifest()
            )
        case .error(let msg):
            return ConfigSyncResult(state: .error(msg), pulled: nil, updatedLocalState: nil, syncedSectionCount: 0, vaultManifest: vaultEngine.currentVaultManifest())
        }

        let configDir = backend.syncDirectory.appendingPathComponent("config", isDirectory: true)
        try? FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

        var nextState = context.localState
        // Detect if the cloud vault was reset/recreated on another Mac -> drop stale remote baselines cleanly so we union-merge!
        if let prevVaultID = nextState.lastVaultID, prevVaultID != manifest.vaultID {
            for key in nextState.sections.keys {
                nextState.sections[key]?.lastSyncedRemoteHash = nil
                nextState.sections[key]?.lastSyncedBasePayload = nil
            }
            nextState.pluginSyncedHashes.removeAll()
            nextState.apiKeySyncedHashes.removeAll()
            nextState.dismissedRemotePlugins.removeAll()
        }
        nextState.lastVaultID = manifest.vaultID

        var pulled = PulledConfigChanges()
        pulled.isCloudEncrypted = manifest.encryptionEnabled && cloudKey != nil
        var syncedCount = 0

        // 1. AI Configuration
        if context.scope.aiConfig {
            let res = syncSection(
                category: .aiConfig,
                localPayload: SyncedAIConfig(from: context.localSettings),
                defaultPayload: SyncedAIConfig(from: defaultPersistedData),
                state: &nextState,
                configDir: configDir,
                vaultEngine: vaultEngine,
                cloudKey: cloudKey,
                rewriteAllRemote: rewriteAllRemote,
                now: context.now
            )
            if let remotePayload = res.pulledPayload {
                pulled.aiConfig = remotePayload
                if let rHash = res.remoteHash { pulled.syncedRemoteHashes[.aiConfig] = rHash }
                if let baseData = res.basePayloadData { pulled.syncedBasePayloads[.aiConfig] = baseData }
            }
            if let w = res.warning { pulled.warnings.append(w) }
            if res.isPendingDownload { pulled.hasPendingDownloads = true }
            if res.didSync { syncedCount += 1 }
        }

        // 2. Translation, OCR, Search, TTS & Notes Service Providers
        if context.scope.serviceProviders {
            let res = syncSection(
                category: .serviceProviders,
                localPayload: SyncedServiceProvidersConfig(from: context.localSettings),
                defaultPayload: SyncedServiceProvidersConfig(from: defaultPersistedData),
                state: &nextState,
                configDir: configDir,
                vaultEngine: vaultEngine,
                cloudKey: cloudKey,
                rewriteAllRemote: rewriteAllRemote,
                now: context.now
            )
            if let remotePayload = res.pulledPayload {
                pulled.serviceProviders = remotePayload
                if let rHash = res.remoteHash { pulled.syncedRemoteHashes[.serviceProviders] = rHash }
                if let baseData = res.basePayloadData { pulled.syncedBasePayloads[.serviceProviders] = baseData }
            }
            if let w = res.warning { pulled.warnings.append(w) }
            if res.isPendingDownload { pulled.hasPendingDownloads = true }
            if res.didSync { syncedCount += 1 }
        }

        // 3. Action Bar & Smart Detection
        if context.scope.actionsAndSmart {
            let res = syncSection(
                category: .actionsAndSmart,
                localPayload: SyncedActionsAndSmartConfig(from: context.localSettings),
                defaultPayload: SyncedActionsAndSmartConfig(from: defaultPersistedData),
                state: &nextState,
                configDir: configDir,
                vaultEngine: vaultEngine,
                cloudKey: cloudKey,
                rewriteAllRemote: rewriteAllRemote,
                now: context.now
            )
            if let remotePayload = res.pulledPayload {
                pulled.actionsAndSmart = remotePayload
                if let rHash = res.remoteHash { pulled.syncedRemoteHashes[.actionsAndSmart] = rHash }
                if let baseData = res.basePayloadData { pulled.syncedBasePayloads[.actionsAndSmart] = baseData }
            }
            if let w = res.warning { pulled.warnings.append(w) }
            if res.isPendingDownload { pulled.hasPendingDownloads = true }
            if res.didSync { syncedCount += 1 }
        }

        // 4. Selection, Brush & Appearance Preferences
        if context.scope.preferences {
            let res = syncSection(
                category: .preferences,
                localPayload: SyncedPreferencesConfig(from: context.localSettings),
                defaultPayload: SyncedPreferencesConfig(from: defaultPersistedData),
                state: &nextState,
                configDir: configDir,
                vaultEngine: vaultEngine,
                cloudKey: cloudKey,
                rewriteAllRemote: rewriteAllRemote,
                now: context.now
            )
            if let remotePayload = res.pulledPayload {
                pulled.preferences = remotePayload
                if let rHash = res.remoteHash { pulled.syncedRemoteHashes[.preferences] = rHash }
                if let baseData = res.basePayloadData { pulled.syncedBasePayloads[.preferences] = baseData }
            }
            if let w = res.warning { pulled.warnings.append(w) }
            if res.isPendingDownload { pulled.hasPendingDownloads = true }
            if res.didSync { syncedCount += 1 }
        }

        // 5. Global Shortcuts
        if context.scope.shortcuts {
            let res = syncSection(
                category: .shortcuts,
                localPayload: SyncedShortcutsConfig(from: context.localSettings),
                defaultPayload: SyncedShortcutsConfig(from: defaultPersistedData),
                state: &nextState,
                configDir: configDir,
                vaultEngine: vaultEngine,
                cloudKey: cloudKey,
                rewriteAllRemote: rewriteAllRemote,
                now: context.now
            )
            if let remotePayload = res.pulledPayload {
                pulled.shortcuts = remotePayload
                if let rHash = res.remoteHash { pulled.syncedRemoteHashes[.shortcuts] = rHash }
                if let baseData = res.basePayloadData { pulled.syncedBasePayloads[.shortcuts] = baseData }
            }
            if let w = res.warning { pulled.warnings.append(w) }
            if res.isPendingDownload { pulled.hasPendingDownloads = true }
            if res.didSync { syncedCount += 1 }
        }

        // 6. Custom Plugins (Item-level conflict-free merge; incoming plugins ALWAYS require code review!)
        if context.scope.plugins {
            let pluginSync = syncPluginsSection(
                localPlugins: context.localPlugins,
                state: &nextState,
                configDir: configDir,
                vaultEngine: vaultEngine,
                cloudKey: cloudKey,
                rewriteAllRemote: rewriteAllRemote,
                now: context.now
            )
            pulled.pendingPlugins = pluginSync.pendingReview
            pulled.pluginIDsToDelete = pluginSync.localIDsToDelete
            if let w = pluginSync.warning { pulled.warnings.append(w) }
            if pluginSync.isPendingDownload { pulled.hasPendingDownloads = true }
            if pluginSync.didSync { syncedCount += 1 }
        }

        // 7. Service API Keys (STRICTLY E2EE ONLY — fail-closed when cloudKey == nil!)
        let secretsURL = configDir.appendingPathComponent(CloudSyncCategory.apiKeys.fileName)
        if !manifest.encryptionEnabled || cloudKey == nil {
            // Encryption disabled: never write secrets, and remove any stale remote secrets file when rewriting mode.
            if rewriteAllRemote {
                vaultEngine.coordinatedDelete(at: secretsURL)
            }
        } else if context.scope.apiKeys, let strongCloudKey = cloudKey {
            // Include any providers newly pulled in steps 1–2 so their API keys arrive on the very first sync pass!
            var effectiveLocalKeys = context.localAPIKeys
            if let pulledAI = pulled.aiConfig {
                for p in pulledAI.apiProviders where p.requiresAPIKey {
                    let id = p.id.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !id.isEmpty else { continue }
                    let host = KeychainStore.destinationHost(p.baseURL)
                    if let existing = effectiveLocalKeys[id] {
                        effectiveLocalKeys[id] = LocalAPIKeySnapshot(
                            providerID: id,
                            expectedDestinationHost: host,
                            key: existing.key,
                            boundHost: existing.boundHost
                        )
                    } else {
                        effectiveLocalKeys[id] = LocalAPIKeySnapshot(
                            providerID: id,
                            expectedDestinationHost: host,
                            key: nil,
                            boundHost: ""
                        )
                    }
                }
            }
            if let pulledSvc = pulled.serviceProviders {
                func registerPulledProvider(id rawID: String, destination: String) {
                    let id = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !id.isEmpty else { return }
                    let host = KeychainStore.destinationHost(destination)
                    if let existing = effectiveLocalKeys[id] {
                        effectiveLocalKeys[id] = LocalAPIKeySnapshot(
                            providerID: id,
                            expectedDestinationHost: host,
                            key: existing.key,
                            boundHost: existing.boundHost
                        )
                    } else {
                        effectiveLocalKeys[id] = LocalAPIKeySnapshot(
                            providerID: id,
                            expectedDestinationHost: host,
                            key: nil,
                            boundHost: ""
                        )
                    }
                }
                for p in pulledSvc.ocrProviders where p.requiresKeychainSecret {
                    registerPulledProvider(id: p.id, destination: p.endpointURL)
                }
                for p in pulledSvc.translationProviders {
                    registerPulledProvider(id: p.id, destination: p.endpointURL)
                }
                for p in pulledSvc.searchEngines {
                    registerPulledProvider(id: p.id, destination: p.urlTemplate)
                }
                for p in pulledSvc.ttsProviders {
                    registerPulledProvider(id: p.id, destination: p.endpointURL)
                }
                for p in pulledSvc.noteTargets where p.kind == .notion {
                    registerPulledProvider(id: p.id, destination: "")
                }
            }

            let keySync = syncAPIKeysSection(
                localKeys: effectiveLocalKeys,
                state: &nextState,
                secretsURL: secretsURL,
                vaultEngine: vaultEngine,
                cloudKey: strongCloudKey,
                rewriteAllRemote: rewriteAllRemote,
                now: context.now
            )
            pulled.apiKeysToSave = keySync.keysToSaveLocally
            pulled.apiKeysToDelete = keySync.keysToDeleteLocally
            if let w = keySync.warning { pulled.warnings.append(w) }
            if keySync.isPendingDownload { pulled.hasPendingDownloads = true }
            if keySync.didSync { syncedCount += 1 }
        }

        let finalState: HistoryICloudSyncState = (pulled.hasPendingDownloads && syncedCount == 0)
            ? .downloading
            : .synced(lastSyncedAt: Date(), remoteItemCount: syncedCount)

        return ConfigSyncResult(
            state: finalState,
            pulled: pulled,
            updatedLocalState: nextState,
            syncedSectionCount: syncedCount,
            vaultManifest: manifest
        )
    }

    // MARK: - Fail-Closed Section Envelope Reader (Handles Eviction, Future Schemas, Integrity & NSFileVersion Conflicts)

    private enum RemoteSectionReadOutcome<Payload: Codable & Equatable> {
        case absent
        case pendingDownload
        case newerSchema(Int)
        case corrupted(String)
        case loaded(primary: CloudConfigSectionEnvelope<Payload>, conflicts: [CloudConfigSectionEnvelope<Payload>])
    }

    private static func decodeVerifiedEnvelope<Payload: Codable & Equatable>(
        raw: Data,
        expectedCategory: CloudSyncCategory,
        cloudKey: SymmetricKey?,
        requireEncrypted: Bool
    ) -> Result<CloudConfigSectionEnvelope<Payload>, SectionDecodeFailure> {
        let opened: HistoryEnvelope.OpenedPayload
        do {
            opened = try HistoryEnvelope.open(raw, key: cloudKey)
        } catch {
            return .failure(.corrupted(L("Decryption or integrity check failed", "解密或完整性校验失败")))
        }
        if requireEncrypted && !opened.wasEncrypted {
            return .failure(.corrupted(L("Refused to load unencrypted secrets file", "密钥文件未加密，已拒绝加载")))
        }
        let decoder = canonicalJSONDecoder()
        if let header = try? decoder.decode(CloudSectionEnvelopeHeader.self, from: opened.plaintext) {
            if header.schemaVersion > CloudConfigSectionEnvelope<Payload>.supportedSchemaVersion {
                return .failure(.newerSchema(header.schemaVersion))
            }
            if header.category != expectedCategory {
                return .failure(.corrupted(L("Category mismatch", "分类标识不匹配")))
            }
        }
        guard let decoded = try? decoder.decode(CloudConfigSectionEnvelope<Payload>.self, from: opened.plaintext) else {
            return .failure(.corrupted(L("Corrupted or unreadable section payload", "数据结构损坏或无法解析")))
        }
        if decoded.schemaVersion > CloudConfigSectionEnvelope<Payload>.supportedSchemaVersion {
            return .failure(.newerSchema(decoded.schemaVersion))
        }
        guard decoded.category == expectedCategory else {
            return .failure(.corrupted(L("Category mismatch", "分类标识不匹配")))
        }
        guard decoded.contentHash == canonicalHash(decoded.payload) else {
            return .failure(.corrupted(L("Content hash mismatch", "内容哈希校验不匹配")))
        }
        return .success(decoded)
    }

    private enum SectionDecodeFailure: Error {
        case newerSchema(Int)
        case corrupted(String)
    }

    private static func readRemoteSection<Payload: Codable & Equatable>(
        at fileURL: URL,
        expectedCategory: CloudSyncCategory,
        vaultEngine: HistoryICloudSyncEngine,
        cloudKey: SymmetricKey?,
        requireEncrypted: Bool = false
    ) -> RemoteSectionReadOutcome<Payload> {
        let maxBytes = (expectedCategory == .apiKeys) ? HistoryICloudSyncEngine.maxManifestBytes : HistoryICloudSyncEngine.maxConfigFileBytes
        switch vaultEngine.coordinatedReadStatus(at: fileURL, maxBytes: maxBytes) {
        case .absent:
            return .absent
        case .pendingDownload:
            return .pendingDownload
        case .unreadable(let reason):
            return .corrupted(reason)
        case .data(let raw):
            switch decodeVerifiedEnvelope(raw: raw, expectedCategory: expectedCategory, cloudKey: cloudKey, requireEncrypted: requireEncrypted) as Result<CloudConfigSectionEnvelope<Payload>, SectionDecodeFailure> {
            case .failure(.newerSchema(let ver)):
                return .newerSchema(ver)
            case .failure(.corrupted(let reason)):
                return .corrupted(reason)
            case .success(let primary):
                var validConflicts: [CloudConfigSectionEnvelope<Payload>] = []
                for cRaw in vaultEngine.unresolvedConflictDatas(at: fileURL, maxBytes: maxBytes) {
                    switch decodeVerifiedEnvelope(raw: cRaw, expectedCategory: expectedCategory, cloudKey: cloudKey, requireEncrypted: requireEncrypted) as Result<CloudConfigSectionEnvelope<Payload>, SectionDecodeFailure> {
                    case .success(let cEnv):
                        validConflicts.append(cEnv)
                    case .failure(.newerSchema(let ver)):
                        return .newerSchema(ver)
                    case .failure(.corrupted):
                        // Ignore an unreadable conflict fragment while preserving the valid primary.
                        continue
                    }
                }
                return .loaded(primary: primary, conflicts: validConflicts)
            }
        }
    }

    /// Clamps pathological future wall-clock timestamps (>24h ahead) so a wrong system clock cannot freeze sync.
    private static func clampedTimestamp(_ date: Date, now: Date) -> Date {
        let ceiling = now.addingTimeInterval(maxAllowedFutureSkew)
        return date > ceiling ? now : date
    }

    private static func remotePrecedesLocal(
        remoteClock: UInt64,
        remoteUpdatedAt: Date,
        remoteDeviceID: String,
        localClock: UInt64,
        localUpdatedAt: Date,
        localDeviceID: String,
        now: Date
    ) -> Bool {
        if remoteClock != localClock {
            return remoteClock > localClock
        }
        let rTime = clampedTimestamp(remoteUpdatedAt, now: now)
        let lTime = clampedTimestamp(localUpdatedAt, now: now)
        if rTime != lTime {
            return rTime > lTime
        }
        return remoteDeviceID < localDeviceID
    }

    // MARK: - Generic Per-Section 3-Way Reconciler

    private struct SectionSyncOutcome<Payload> {
        var pulledPayload: Payload?
        var remoteHash: String?
        var basePayloadData: Data?
        var warning: String?
        var isPendingDownload: Bool = false
        var didSync: Bool = true
    }

    private enum SectionSyncDecision {
        case pullRemote
        case pushLocal
        case mergeBoth
        case noop
    }

    private static func syncSection<Payload: ThreeWaySyncMergeable>(
        category: CloudSyncCategory,
        localPayload: Payload,
        defaultPayload: Payload,
        state: inout CloudConfigLocalSyncState,
        configDir: URL,
        vaultEngine: HistoryICloudSyncEngine,
        cloudKey: SymmetricKey?,
        rewriteAllRemote: Bool,
        now: Date
    ) -> SectionSyncOutcome<Payload> {
        let fileURL = configDir.appendingPathComponent(category.fileName)
        let remote: CloudConfigSectionEnvelope<Payload>?
        let hadFileVersionConflicts: Bool

        switch readRemoteSection(at: fileURL, expectedCategory: category, vaultEngine: vaultEngine, cloudKey: cloudKey) as RemoteSectionReadOutcome<Payload> {
        case .pendingDownload:
            // FAIL-CLOSED: iCloud placeholder is downloading; NEVER overwrite!
            return SectionSyncOutcome(warning: L("\(category.displayName) is downloading from iCloud", "\(category.displayName)正在从 iCloud 下载"), isPendingDownload: true, didSync: false)
        case .newerSchema(let ver):
            // FAIL-CLOSED: newer app version wrote this section; NEVER overwrite!
            return SectionSyncOutcome(warning: L("\(category.displayName) is from a newer version (v\(ver)); skipped to avoid overwriting", "\(category.displayName)来自更新版本（v\(ver)），已跳过以免覆盖"), didSync: false)
        case .corrupted(let reason):
            // FAIL-CLOSED: file exists but failed integrity/decrypt/parse; preserve untouched!
            return SectionSyncOutcome(warning: L("\(category.displayName) failed cloud verification (\(reason)); kept remote file untouched", "\(category.displayName)云端校验异常（\(reason)），已保留原文件未覆盖"), didSync: false)
        case .absent:
            remote = nil
            hadFileVersionConflicts = false
        case .loaded(let primary, let conflicts):
            hadFileVersionConflicts = !conflicts.isEmpty
            if conflicts.isEmpty {
                remote = primary
            } else {
                // Merge ALL unresolved iCloud NSFileVersion conflict copies deterministically before comparing with local!
                let basePayload: Payload? = state.sections[category.rawValue]?.lastSyncedBasePayload
                    .flatMap { try? canonicalJSONDecoder().decode(Payload.self, from: $0) }
                var all = [primary] + conflicts
                all.sort { a, b in
                    if a.logicalClock != b.logicalClock { return a.logicalClock < b.logicalClock }
                    let ta = clampedTimestamp(a.updatedAt, now: now)
                    let tb = clampedTimestamp(b.updatedAt, now: now)
                    if ta != tb { return ta < tb }
                    return a.originDeviceID > b.originDeviceID
                }
                var combined = all[0]
                for next in all.dropFirst() {
                    let mergedPayload = Payload.mergeThreeWay(
                        base: basePayload,
                        local: combined.payload,
                        remote: next.payload,
                        preferRemoteOnConflict: true
                    )
                    combined = CloudConfigSectionEnvelope(
                        category: category,
                        updatedAt: max(combined.updatedAt, next.updatedAt),
                        logicalClock: max(combined.logicalClock, next.logicalClock),
                        originDeviceID: next.originDeviceID,
                        contentHash: canonicalHash(mergedPayload),
                        payload: mergedPayload
                    )
                }
                remote = combined
            }
        }

        let localHash = canonicalHash(localPayload)
        let defaultHashSet = defaultHashes(for: category).union([canonicalHash(defaultPayload)])
        let existingMeta = state.sections[category.rawValue]
        let isLocalDefault = defaultHashSet.contains(localHash)
        let basePayload: Payload? = existingMeta?.lastSyncedBasePayload
            .flatMap { try? canonicalJSONDecoder().decode(Payload.self, from: $0) }

        let localDirty: Bool
        let effectiveLocalModAt: Date
        let localLogicalClock: UInt64
        if let meta = existingMeta {
            localDirty = (localHash != meta.lastLocalContentHash)
            effectiveLocalModAt = localDirty ? max(now, meta.localModifiedAt) : meta.localModifiedAt
            localLogicalClock = localDirty ? max(state.logicalClock, meta.lastSyncedLogicalClock) + 1 : meta.lastSyncedLogicalClock
        } else {
            localDirty = !isLocalDefault
            effectiveLocalModAt = isLocalDefault ? .distantPast : now
            localLogicalClock = isLocalDefault ? 0 : max(state.logicalClock, 1)
        }

        guard let remote else {
            // Confirmed absent on cloud: upload local (untouched defaults get clock 0 & epoch-1 so real edits always win).
            let isUntouched = isLocalDefault && effectiveLocalModAt == .distantPast
            let pushClock: UInt64 = isUntouched ? 0 : max(state.logicalClock + 1, localLogicalClock)
            let stamp = isUntouched ? Date(timeIntervalSince1970: 1) : max(effectiveLocalModAt, now)
            if pushClock > state.logicalClock { state.logicalClock = pushClock }
            let env = CloudConfigSectionEnvelope(
                category: category,
                updatedAt: stamp,
                logicalClock: pushClock,
                originDeviceID: state.deviceID,
                contentHash: localHash,
                payload: localPayload
            )
            if writeSectionEnvelope(env, to: fileURL, vaultEngine: vaultEngine, cloudKey: cloudKey) {
                state.sections[category.rawValue] = SectionLocalSyncMeta(
                    lastLocalContentHash: localHash,
                    lastSyncedRemoteHash: localHash,
                    localModifiedAt: effectiveLocalModAt,
                    lastSyncedLogicalClock: pushClock,
                    lastSyncedBasePayload: canonicalJSONData(localPayload)
                )
            }
            return SectionSyncOutcome(pulledPayload: nil, remoteHash: localHash)
        }

        // Advance Lamport clock upon observing remote.
        if remote.logicalClock > state.logicalClock {
            state.logicalClock = remote.logicalClock
        }

        let remoteDirty: Bool = {
            if hadFileVersionConflicts { return true }
            guard let syncedRemote = existingMeta?.lastSyncedRemoteHash else { return true }
            return remote.contentHash != syncedRemote
        }()

        if localHash == remote.contentHash {
            if rewriteAllRemote || hadFileVersionConflicts {
                if writeSectionEnvelope(remote, to: fileURL, vaultEngine: vaultEngine, cloudKey: cloudKey) && hadFileVersionConflicts {
                    vaultEngine.markConflictVersionsResolved(at: fileURL)
                }
            }
            state.sections[category.rawValue] = SectionLocalSyncMeta(
                lastLocalContentHash: localHash,
                lastSyncedRemoteHash: remote.contentHash,
                localModifiedAt: max(effectiveLocalModAt, clampedTimestamp(remote.updatedAt, now: now)),
                lastSyncedLogicalClock: max(localLogicalClock, remote.logicalClock),
                lastSyncedBasePayload: canonicalJSONData(localPayload)
            )
            return SectionSyncOutcome(pulledPayload: nil, remoteHash: remote.contentHash)
        }

        let decision: SectionSyncDecision
        if !localDirty && remoteDirty {
            decision = .pullRemote
        } else if localDirty && !remoteDirty {
            decision = .pushLocal
        } else if !localDirty && !remoteDirty {
            // Local sanitized a previously pulled remote config: keep quiet until either side changes again!
            decision = .noop
        } else {
            // Both dirty (concurrent offline edits OR initial join where both Macs have customizations).
            if isLocalDefault && !defaultHashSet.contains(remote.contentHash) {
                decision = .pullRemote
            } else if defaultHashSet.contains(remote.contentHash) && !isLocalDefault {
                decision = .pushLocal
            } else {
                // Perform true 3-way field & item-level merge so NEITHER Mac's non-overlapping edits are lost!
                decision = .mergeBoth
            }
        }

        switch decision {
        case .pullRemote:
            if rewriteAllRemote || hadFileVersionConflicts {
                if writeSectionEnvelope(remote, to: fileURL, vaultEngine: vaultEngine, cloudKey: cloudKey) && hadFileVersionConflicts {
                    vaultEngine.markConflictVersionsResolved(at: fileURL)
                }
            }
            let baseData = canonicalJSONData(remote.payload)
            state.sections[category.rawValue] = SectionLocalSyncMeta(
                lastLocalContentHash: remote.contentHash,
                lastSyncedRemoteHash: remote.contentHash,
                localModifiedAt: clampedTimestamp(remote.updatedAt, now: now),
                lastSyncedLogicalClock: remote.logicalClock,
                lastSyncedBasePayload: baseData
            )
            return SectionSyncOutcome(pulledPayload: remote.payload, remoteHash: remote.contentHash, basePayloadData: baseData)

        case .pushLocal:
            let nextClock = max(state.logicalClock, remote.logicalClock, localLogicalClock) + 1
            state.logicalClock = nextClock
            let safeRemoteTime = clampedTimestamp(remote.updatedAt, now: now)
            let stamp = max(now, effectiveLocalModAt, safeRemoteTime.addingTimeInterval(0.001))
            let env = CloudConfigSectionEnvelope(
                category: category,
                updatedAt: stamp,
                logicalClock: nextClock,
                originDeviceID: state.deviceID,
                contentHash: localHash,
                payload: localPayload
            )
            if writeSectionEnvelope(env, to: fileURL, vaultEngine: vaultEngine, cloudKey: cloudKey) {
                if hadFileVersionConflicts {
                    vaultEngine.markConflictVersionsResolved(at: fileURL)
                }
                state.sections[category.rawValue] = SectionLocalSyncMeta(
                    lastLocalContentHash: localHash,
                    lastSyncedRemoteHash: localHash,
                    localModifiedAt: stamp,
                    lastSyncedLogicalClock: nextClock,
                    lastSyncedBasePayload: canonicalJSONData(localPayload)
                )
            }
            return SectionSyncOutcome(pulledPayload: nil, remoteHash: localHash)

        case .mergeBoth:
            let preferRemote = remotePrecedesLocal(
                remoteClock: remote.logicalClock,
                remoteUpdatedAt: remote.updatedAt,
                remoteDeviceID: remote.originDeviceID,
                localClock: localLogicalClock,
                localUpdatedAt: effectiveLocalModAt,
                localDeviceID: state.deviceID,
                now: now
            )
            let mergedPayload = Payload.mergeThreeWay(
                base: basePayload,
                local: localPayload,
                remote: remote.payload,
                preferRemoteOnConflict: preferRemote
            )
            let mergedHash = canonicalHash(mergedPayload)
            let mergedBaseData = canonicalJSONData(mergedPayload)

            let needPush = (mergedHash != remote.contentHash) || rewriteAllRemote || hadFileVersionConflicts
            let nextClock: UInt64
            let finalRemoteHash: String
            let finalStamp: Date
            if needPush {
                nextClock = max(state.logicalClock, remote.logicalClock, localLogicalClock) + 1
                state.logicalClock = nextClock
                let safeRemoteTime = clampedTimestamp(remote.updatedAt, now: now)
                finalStamp = max(now, effectiveLocalModAt, safeRemoteTime.addingTimeInterval(0.001))
                let env = CloudConfigSectionEnvelope(
                    category: category,
                    updatedAt: finalStamp,
                    logicalClock: nextClock,
                    originDeviceID: state.deviceID,
                    contentHash: mergedHash,
                    payload: mergedPayload
                )
                if writeSectionEnvelope(env, to: fileURL, vaultEngine: vaultEngine, cloudKey: cloudKey) {
                    if hadFileVersionConflicts {
                        vaultEngine.markConflictVersionsResolved(at: fileURL)
                    }
                    finalRemoteHash = mergedHash
                } else {
                    finalRemoteHash = remote.contentHash
                }
            } else {
                nextClock = max(localLogicalClock, remote.logicalClock)
                finalStamp = max(effectiveLocalModAt, clampedTimestamp(remote.updatedAt, now: now))
                finalRemoteHash = remote.contentHash
            }

            state.sections[category.rawValue] = SectionLocalSyncMeta(
                lastLocalContentHash: mergedHash,
                lastSyncedRemoteHash: finalRemoteHash,
                localModifiedAt: finalStamp,
                lastSyncedLogicalClock: nextClock,
                lastSyncedBasePayload: mergedBaseData
            )
            let pulledOut: Payload? = (mergedHash != localHash) ? mergedPayload : nil
            return SectionSyncOutcome(
                pulledPayload: pulledOut,
                remoteHash: finalRemoteHash,
                basePayloadData: mergedBaseData
            )

        case .noop:
            if rewriteAllRemote {
                _ = writeSectionEnvelope(remote, to: fileURL, vaultEngine: vaultEngine, cloudKey: cloudKey)
            }
            return SectionSyncOutcome(pulledPayload: nil, remoteHash: remote.contentHash)
        }
    }

    // MARK: - Plugins Item-Level Merge (Fail-Closed + NSFileVersion Union + Mandatory Code Review Gate!)

    private struct PluginsSyncOutcome {
        var pendingReview: [PendingSyncedPlugin] = []
        var localIDsToDelete: Set<String> = []
        var warning: String?
        var isPendingDownload: Bool = false
        var didSync: Bool = true
    }

    private static func syncPluginsSection(
        localPlugins: [String: String],
        state: inout CloudConfigLocalSyncState,
        configDir: URL,
        vaultEngine: HistoryICloudSyncEngine,
        cloudKey: SymmetricKey?,
        rewriteAllRemote: Bool,
        now: Date
    ) -> PluginsSyncOutcome {
        let fileURL = configDir.appendingPathComponent(CloudSyncCategory.plugins.fileName)
        let remotePayload: SyncedPluginsPayload
        let remoteClock: UInt64
        let hadFileVersionConflicts: Bool

        switch readRemoteSection(at: fileURL, expectedCategory: .plugins, vaultEngine: vaultEngine, cloudKey: cloudKey) as RemoteSectionReadOutcome<SyncedPluginsPayload> {
        case .pendingDownload:
            return PluginsSyncOutcome(warning: L("Custom Plugins are downloading from iCloud", "自定义插件正在从 iCloud 下载"), isPendingDownload: true, didSync: false)
        case .newerSchema(let ver):
            return PluginsSyncOutcome(warning: L("Custom Plugins data is from a newer version (v\(ver)); skipped to avoid overwriting", "自定义插件同步数据来自更新版本（v\(ver)），已跳过以免覆盖"), didSync: false)
        case .corrupted(let reason):
            return PluginsSyncOutcome(warning: L("Custom Plugins failed cloud verification (\(reason)); kept remote file untouched", "自定义插件云端校验异常（\(reason)），已保留原文件未覆盖"), didSync: false)
        case .absent:
            remotePayload = SyncedPluginsPayload()
            remoteClock = 0
            hadFileVersionConflicts = false
        case .loaded(let primary, let conflicts):
            hadFileVersionConflicts = !conflicts.isEmpty
            var merged = primary.payload
            var maxClock = primary.logicalClock
            for c in conflicts {
                merged = SyncedPluginsPayload.union(merged, c.payload)
                maxClock = max(maxClock, c.logicalClock)
            }
            remotePayload = merged
            remoteClock = maxClock
        }

        if remoteClock > state.logicalClock { state.logicalClock = remoteClock }

        let cutoff = now.addingTimeInterval(-tombstoneMaxAge)
        var mergedTombstones: [String: Date] = [:]
        for (id, date) in state.pluginTombstones where date >= cutoff {
            mergedTombstones[id] = max(mergedTombstones[id] ?? .distantPast, date)
        }
        for (id, date) in remotePayload.tombstones where date >= cutoff {
            let safeDate = clampedTimestamp(date, now: now)
            mergedTombstones[id] = max(mergedTombstones[id] ?? .distantPast, safeDate)
        }

        let allIDs = Set(localPlugins.keys).union(remotePayload.plugins.keys)
        var mergedRemote: [String: SyncedPluginRecord] = [:]
        var pendingReview: [PendingSyncedPlugin] = []
        var localIDsToDelete: Set<String> = []

        for id in allIDs.sorted() {
            let localRaw = localPlugins[id]
            let localSHA = localRaw.map(pluginSourceHash)
            let localSyncedSHA = state.pluginSyncedHashes[id]
            let localModAt: Date = {
                if let localSHA, localSHA != localSyncedSHA {
                    return max(state.pluginTimestamps[id] ?? now, now)
                }
                return state.pluginTimestamps[id] ?? .distantPast
            }()
            let remoteRec = remotePayload.plugins[id]
            let remoteModAt = remoteRec.map { clampedTimestamp($0.updatedAt, now: now) } ?? .distantPast
            let deletedAt = mergedTombstones[id]

            let latestLiveMod = max(localRaw != nil ? localModAt : .distantPast, remoteModAt)
            if let deletedAt, deletedAt >= latestLiveMod {
                if let localSHA, localSyncedSHA == localSHA || localModAt <= deletedAt {
                    localIDsToDelete.insert(id)
                    state.pluginSyncedHashes.removeValue(forKey: id)
                    state.pluginTimestamps.removeValue(forKey: id)
                }
                continue
            }

            switch (localRaw, localSHA, remoteRec) {
            case (let raw?, let sha?, nil):
                let stamp = state.pluginTimestamps[id] ?? now
                let rec = SyncedPluginRecord(id: id, rawSource: raw, sourceSHA256: sha, updatedAt: stamp, originDeviceID: state.deviceID)
                mergedRemote[id] = rec
                state.pluginTimestamps[id] = stamp
                state.pluginSyncedHashes[id] = sha

            case (nil, nil, let remote?):
                mergedRemote[id] = remote
                // AGENTS.md Rule 5: NEVER silently save remote plugins to disk! Queue for mandatory code review.
                if state.dismissedRemotePlugins[id] != remote.sourceSHA256,
                   let parsed = try? PluginParser.parse(remote.rawSource) {
                    pendingReview.append(PendingSyncedPlugin(
                        id: id,
                        plugin: parsed,
                        sourceSHA256: remote.sourceSHA256,
                        updatedAt: remote.updatedAt,
                        isUpdateToExisting: false
                    ))
                }

            case (let raw?, let sha?, let remote?):
                if sha == remote.sourceSHA256 {
                    mergedRemote[id] = remote
                    state.pluginSyncedHashes[id] = sha
                    state.pluginTimestamps[id] = max(state.pluginTimestamps[id] ?? .distantPast, remoteModAt)
                    state.dismissedRemotePlugins.removeValue(forKey: id)
                } else {
                    let localChanged = (sha != localSyncedSHA)
                    let remoteChanged = (remote.sourceSHA256 != localSyncedSHA)
                    let preferLocal: Bool
                    if localChanged && !remoteChanged {
                        preferLocal = true
                    } else if !localChanged && remoteChanged {
                        preferLocal = false
                    } else {
                        preferLocal = localModAt >= remoteModAt
                    }

                    if preferLocal {
                        let stamp = max(now, localModAt, remoteModAt.addingTimeInterval(0.001))
                        let rec = SyncedPluginRecord(id: id, rawSource: raw, sourceSHA256: sha, updatedAt: stamp, originDeviceID: state.deviceID)
                        mergedRemote[id] = rec
                        state.pluginTimestamps[id] = stamp
                        state.pluginSyncedHashes[id] = sha
                    } else {
                        mergedRemote[id] = remote
                        if state.dismissedRemotePlugins[id] != remote.sourceSHA256,
                           let parsed = try? PluginParser.parse(remote.rawSource) {
                            pendingReview.append(PendingSyncedPlugin(
                                id: id,
                                plugin: parsed,
                                sourceSHA256: remote.sourceSHA256,
                                updatedAt: remote.updatedAt,
                                isUpdateToExisting: true
                            ))
                        }
                    }
                }

            default:
                break
            }
        }

        state.pluginTombstones = mergedTombstones
        let nextPayload = SyncedPluginsPayload(plugins: mergedRemote, tombstones: mergedTombstones)
        let shouldWrite = rewriteAllRemote || hadFileVersionConflicts || nextPayload != remotePayload || (!mergedRemote.isEmpty && !FileManager.default.fileExists(atPath: fileURL.path))
        if shouldWrite {
            let nextClock = max(state.logicalClock, remoteClock) + 1
            state.logicalClock = nextClock
            let env = CloudConfigSectionEnvelope(
                category: .plugins,
                updatedAt: now,
                logicalClock: nextClock,
                originDeviceID: state.deviceID,
                contentHash: canonicalHash(nextPayload),
                payload: nextPayload
            )
            if writeSectionEnvelope(env, to: fileURL, vaultEngine: vaultEngine, cloudKey: cloudKey) && hadFileVersionConflicts {
                vaultEngine.markConflictVersionsResolved(at: fileURL)
            }
        }

        return PluginsSyncOutcome(pendingReview: pendingReview, localIDsToDelete: localIDsToDelete)
    }

    // MARK: - API Keys Item-Level E2EE Sync (Fail-Closed + NSFileVersion Union + Strictly Encrypted!)

    private struct APIKeysSyncOutcome {
        var keysToSaveLocally: [SyncedAPIKeyEntry] = []
        var keysToDeleteLocally: Set<String> = []
        var warning: String?
        var isPendingDownload: Bool = false
        var didSync: Bool = true
    }

    private static func syncAPIKeysSection(
        localKeys: [String: LocalAPIKeySnapshot],
        state: inout CloudConfigLocalSyncState,
        secretsURL: URL,
        vaultEngine: HistoryICloudSyncEngine,
        cloudKey: SymmetricKey, // Non-optional: impossible to write plaintext secrets!
        rewriteAllRemote: Bool,
        now: Date
    ) -> APIKeysSyncOutcome {
        let remotePayload: SyncedAPIKeysPayload
        let remoteClock: UInt64
        let hadFileVersionConflicts: Bool

        switch readRemoteSection(
            at: secretsURL,
            expectedCategory: .apiKeys,
            vaultEngine: vaultEngine,
            cloudKey: cloudKey,
            requireEncrypted: true
        ) as RemoteSectionReadOutcome<SyncedAPIKeysPayload> {
        case .pendingDownload:
            return APIKeysSyncOutcome(warning: L("API Keys are downloading from iCloud", "API 密钥正在从 iCloud 下载"), isPendingDownload: true, didSync: false)
        case .newerSchema(let ver):
            return APIKeysSyncOutcome(warning: L("API Keys data is from a newer version (v\(ver)); skipped to avoid overwriting", "API 密钥同步格式来自更新版本（v\(ver)），已跳过以免覆盖"), didSync: false)
        case .corrupted(let reason):
            return APIKeysSyncOutcome(warning: L("API Keys failed cloud verification (\(reason)); kept remote file untouched", "API 密钥云端校验异常（\(reason)），已保留原文件未覆盖"), didSync: false)
        case .absent:
            remotePayload = SyncedAPIKeysPayload()
            remoteClock = 0
            hadFileVersionConflicts = false
        case .loaded(let primary, let conflicts):
            hadFileVersionConflicts = !conflicts.isEmpty
            var merged = primary.payload
            var maxClock = primary.logicalClock
            for c in conflicts {
                merged = SyncedAPIKeysPayload.union(merged, c.payload)
                maxClock = max(maxClock, c.logicalClock)
            }
            remotePayload = merged
            remoteClock = maxClock
        }

        if remoteClock > state.logicalClock { state.logicalClock = remoteClock }

        let cutoff = now.addingTimeInterval(-tombstoneMaxAge)
        var mergedTombstones: [String: Date] = [:]
        for (id, date) in state.apiKeyTombstones where date >= cutoff {
            mergedTombstones[id] = max(mergedTombstones[id] ?? .distantPast, date)
        }
        for (id, date) in remotePayload.tombstones where date >= cutoff {
            let safeDate = clampedTimestamp(date, now: now)
            mergedTombstones[id] = max(mergedTombstones[id] ?? .distantPast, safeDate)
        }

        let allIDs = Set(localKeys.keys).union(remotePayload.entries.keys)
        var mergedEntries: [String: SyncedAPIKeyEntry] = [:]
        var toSaveLocally: [SyncedAPIKeyEntry] = []
        var toDeleteLocally: Set<String> = []

        for id in allIDs.sorted() {
            let localSnap = localKeys[id]
            let localKeyVal = localSnap?.key
            let localHost = (localSnap?.boundHost.isEmpty == false ? localSnap?.boundHost : localSnap?.expectedDestinationHost) ?? ""
            let localHash = localKeyVal.map { apiKeyEntryHash(apiKey: $0, boundHost: localHost) }
            let syncedHash = state.apiKeySyncedHashes[id]
            let localModAt: Date = {
                if let localHash, localHash != syncedHash {
                    return max(state.apiKeyTimestamps[id] ?? now, now)
                }
                return state.apiKeyTimestamps[id] ?? .distantPast
            }()
            let remoteEntry = remotePayload.entries[id]
            let remoteModAt = remoteEntry.map { clampedTimestamp($0.updatedAt, now: now) } ?? .distantPast
            let deletedAt = mergedTombstones[id]

            let latestLive = max(localKeyVal != nil ? localModAt : .distantPast, remoteModAt)
            if let deletedAt, deletedAt >= latestLive {
                if localKeyVal != nil, syncedHash == localHash || localModAt <= deletedAt {
                    toDeleteLocally.insert(id)
                    state.apiKeySyncedHashes.removeValue(forKey: id)
                    state.apiKeyTimestamps.removeValue(forKey: id)
                }
                continue
            }

            switch (localKeyVal, localHash, remoteEntry) {
            case (let key?, let hash?, nil):
                let stamp = state.apiKeyTimestamps[id] ?? now
                let entry = SyncedAPIKeyEntry(
                    providerID: id,
                    apiKey: key,
                    boundHost: localHost,
                    updatedAt: stamp,
                    originDeviceID: state.deviceID
                )
                mergedEntries[id] = entry
                state.apiKeyTimestamps[id] = stamp
                state.apiKeySyncedHashes[id] = hash

            case (nil, nil, let remote?):
                mergedEntries[id] = remote
                // Only apply locally if this provider is eligible on this Mac and host-binding matches!
                if let snap = localSnap {
                    let hostMatches = remote.boundHost.isEmpty
                        || snap.expectedDestinationHost.isEmpty
                        || remote.boundHost == snap.expectedDestinationHost
                    if hostMatches {
                        toSaveLocally.append(remote)
                        let rHash = apiKeyEntryHash(apiKey: remote.apiKey, boundHost: remote.boundHost)
                        state.apiKeyTimestamps[id] = remoteModAt
                        state.apiKeySyncedHashes[id] = rHash
                    }
                }

            case (let key?, let hash?, let remote?):
                let rHash = apiKeyEntryHash(apiKey: remote.apiKey, boundHost: remote.boundHost)
                if hash == rHash {
                    mergedEntries[id] = remote
                    state.apiKeySyncedHashes[id] = hash
                    state.apiKeyTimestamps[id] = max(state.apiKeyTimestamps[id] ?? .distantPast, remoteModAt)
                } else {
                    let localChanged = (hash != syncedHash)
                    let remoteChanged = (rHash != syncedHash)
                    let preferLocal: Bool
                    if localChanged && !remoteChanged {
                        preferLocal = true
                    } else if !localChanged && remoteChanged {
                        preferLocal = false
                    } else {
                        preferLocal = localModAt >= remoteModAt
                    }

                    if preferLocal {
                        let stamp = max(now, localModAt, remoteModAt.addingTimeInterval(0.001))
                        let entry = SyncedAPIKeyEntry(
                            providerID: id,
                            apiKey: key,
                            boundHost: localHost,
                            updatedAt: stamp,
                            originDeviceID: state.deviceID
                        )
                        mergedEntries[id] = entry
                        state.apiKeyTimestamps[id] = stamp
                        state.apiKeySyncedHashes[id] = hash
                    } else {
                        mergedEntries[id] = remote
                        let expectedHost = localSnap?.expectedDestinationHost ?? ""
                        let hostMatches = remote.boundHost.isEmpty
                            || expectedHost.isEmpty
                            || remote.boundHost == expectedHost
                        if hostMatches {
                            toSaveLocally.append(remote)
                            state.apiKeyTimestamps[id] = remoteModAt
                            state.apiKeySyncedHashes[id] = rHash
                        }
                    }
                }

            default:
                break
            }
        }

        state.apiKeyTombstones = mergedTombstones
        let nextPayload = SyncedAPIKeysPayload(entries: mergedEntries, tombstones: mergedTombstones)
        let shouldWrite = rewriteAllRemote || hadFileVersionConflicts || nextPayload != remotePayload || (!mergedEntries.isEmpty && !FileManager.default.fileExists(atPath: secretsURL.path))
        if shouldWrite {
            let nextClock = max(state.logicalClock, remoteClock) + 1
            state.logicalClock = nextClock
            let env = CloudConfigSectionEnvelope(
                category: .apiKeys,
                updatedAt: now,
                logicalClock: nextClock,
                originDeviceID: state.deviceID,
                contentHash: canonicalHash(nextPayload),
                payload: nextPayload
            )
            if writeSectionEnvelope(env, to: secretsURL, vaultEngine: vaultEngine, cloudKey: cloudKey) && hadFileVersionConflicts {
                vaultEngine.markConflictVersionsResolved(at: secretsURL)
            }
        }

        return APIKeysSyncOutcome(keysToSaveLocally: toSaveLocally, keysToDeleteLocally: toDeleteLocally)
    }

    private static func writeSectionEnvelope<Payload: Codable & Equatable>(
        _ envelope: CloudConfigSectionEnvelope<Payload>,
        to url: URL,
        vaultEngine: HistoryICloudSyncEngine,
        cloudKey: SymmetricKey?
    ) -> Bool {
        guard let json = try? canonicalJSONEncoder().encode(envelope),
              let sealed = try? HistoryEnvelope.seal(json, encryptingWith: cloudKey) else {
            return false
        }
        return vaultEngine.coordinatedWrite(sealed, to: url)
    }
}

// MARK: - Safe Application of Pulled Sections onto AppSettings

public struct SyncedSettingsApplyReport: Equatable, Sendable {
    public var disabledExecutableProvidersCount: Int = 0
    public var rekeyedCredentialProvidersCount: Int = 0
    public var hotKeysChanged: Bool = false
}

extension AppSettings {
    /// Applies pulled remote config sections safely onto this Mac, enforcing AGENTS.md security boundaries:
    /// - Built-in CLI executables always keep canonical names (`claude`, `codex`).
    /// - Custom CLI commands (`CLIToolConfig.custom` / `OCRProviderConfig.customCLI`) that are new or changed arrive disabled for review.
    /// - Unencrypted cloud payloads additionally enforce full `applyImportedSettings`-grade executable & Keychain isolation.
    /// - Preserves machine-local Obsidian / Markdown folder paths when the remote Mac's path doesn't exist locally.
    @discardableResult
    public func applySyncedSections(
        _ pulled: PulledConfigChanges,
        keychainStatusProvider: (String) -> KeychainStore.KeychainLookupStatus = KeychainStore.apiKeyStatus(for:)
    ) -> SyncedSettingsApplyReport {
        var report = SyncedSettingsApplyReport()
        guard pulled.hasSettingsMutations else { return report }
        let isEncrypted = pulled.isCloudEncrypted

        func canonicalID(_ raw: String) -> String {
            raw.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        func normalizeDestination(_ raw: String) -> String {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return "" }
            guard var comps = URLComponents(string: trimmed) else { return trimmed }
            let origPath = comps.percentEncodedPath
            let origQuery = comps.percentEncodedQuery
            let origFrag = comps.percentEncodedFragment
            comps.scheme = comps.scheme?.lowercased()
            comps.host = comps.host?.lowercased()
            comps.percentEncodedPath = origPath
            comps.percentEncodedQuery = origQuery
            comps.percentEncodedFragment = origFrag
            return comps.string ?? trimmed
        }

        // Known owners map used for Keychain credential isolation when cloud payload is unencrypted.
        var knownOwners: [String: (category: String, dest: String)] = [:]
        var reservedIDs: Set<String> = []
        if !isEncrypted {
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
        }

        func mustIsolateUnencrypted(_ id: String, category: String, dest: String) -> Bool {
            guard !isEncrypted else { return false }
            if id.isEmpty || reservedIDs.contains(id) { return true }
            if let existing = knownOwners[id] {
                if existing.category != category { return true }
                if !existing.dest.isEmpty && dest != existing.dest { return true }
                if existing.dest.isEmpty && !dest.isEmpty { return true }
                return false
            }
            return keychainStatusProvider(id) != .notFound
        }

        func makeIsolatedID(base: String) -> String {
            let clean = base.isEmpty ? "provider" : base
            for _ in 0..<8 {
                let candidate = "\(clean).sync.\(UUID().uuidString.prefix(8))"
                if !reservedIDs.contains(candidate), knownOwners[candidate] == nil, keychainStatusProvider(candidate) == .notFound {
                    return candidate
                }
            }
            return "\(clean).sync.\(UUID().uuidString.prefix(12))"
        }

        // Prepare AI Config
        var nextAI: (
            route: PreferredAIDefaultRoute,
            desktopAppID: String,
            promptOverrides: [String: String],
            enabledDesktopApps: Set<String>,
            customDesktopTargets: [CustomDesktopAITargetConfig],
            desktopAutoSubmit: Bool,
            magpieRemoved: Bool,
            terminalBundleID: String,
            clis: [CLIToolConfig],
            apis: [APIProviderConfig],
            activeAPI: String,
            prompts: [CustomPromptAction]
        )?

        if let ai = pulled.aiConfig {
            let localCLIsByID = Dictionary(uniqueKeysWithValues: self.cliConfigs.map { (canonicalID($0.id), $0) })
            var sanitizedCLIs: [CLIToolConfig] = []
            var seenCLIIDs: Set<String> = []
            for var cli in ai.cliConfigs {
                cli.id = canonicalID(cli.id)
                if cli.id.isEmpty || seenCLIIDs.contains(cli.id) {
                    cli.id = "\(cli.id.isEmpty ? "cli" : cli.id).dup.\(UUID().uuidString.prefix(6))"
                    if cli.isEnabled {
                        cli.isEnabled = false
                        report.disabledExecutableProvidersCount += 1
                    }
                }
                seenCLIIDs.insert(cli.id)
                switch cli.kind {
                case .claudeCode: cli.executableNameOrPath = "claude"
                case .codexCLI: cli.executableNameOrPath = "codex"
                case .custom: break
                }

                let existingLocal = localCLIsByID[cli.id]
                let customCommandChanged = cli.kind == .custom && (
                    existingLocal == nil
                    || existingLocal?.kind != .custom
                    || existingLocal?.executableNameOrPath != cli.executableNameOrPath
                    || existingLocal?.customCommandTemplate != cli.customCommandTemplate
                    || existingLocal?.displayMode != cli.displayMode
                )
                let unencryptedNewlyEnabled = !isEncrypted && cli.isEnabled && (existingLocal?.isEnabled != true)
                if cli.isEnabled && (customCommandChanged || unencryptedNewlyEnabled) {
                    cli.isEnabled = false
                    report.disabledExecutableProvidersCount += 1
                }
                sanitizedCLIs.append(cli)
            }

            var sanitizedAPIs: [APIProviderConfig] = []
            var seenAPIIDs: Set<String> = []
            var activeAPI = canonicalID(ai.activeAPIProviderID)
            for var p in (ai.apiProviders.isEmpty ? APIProviderConfig.defaultProviders : ai.apiProviders) {
                let origID = canonicalID(p.id)
                p.id = origID
                if seenAPIIDs.contains(p.id) { continue }
                if mustIsolateUnencrypted(p.id, category: "api", dest: normalizeDestination(p.baseURL)) {
                    let freshID = makeIsolatedID(base: p.id)
                    if activeAPI == origID { activeAPI = freshID }
                    p.id = freshID
                    report.rekeyedCredentialProvidersCount += 1
                }
                seenAPIIDs.insert(p.id)
                reservedIDs.insert(p.id)
                sanitizedAPIs.append(p)
            }

            nextAI = (
                ai.preferredAIRoute,
                ai.preferredDesktopAIAppID,
                ai.aiPromptOverrides,
                Set(ai.enabledDesktopAIAppBundleIDs),
                ai.customDesktopAITargets,
                ai.desktopAIAutoSubmit,
                ai.magpieRemovedByUser,
                ai.preferredTerminalBundleID,
                sanitizedCLIs,
                sanitizedAPIs,
                activeAPI,
                CustomPromptAction.cleaned(ai.promptActions)
            )
        }

        // Prepare Service Providers
        var nextServices: (
            ocr: [OCRProviderConfig],
            activeOCR: String,
            trans: [TranslationProviderConfig],
            activeTrans: String,
            defaultTarget: TranslationLanguage,
            secondLanguage: TranslationLanguage,
            search: [SearchEngineConfig],
            activeSearch: String,
            tts: [TTSProviderConfig],
            activeTTS: String,
            notes: [NoteTargetConfig],
            activeNote: String,
            includeMeta: Bool
        )?

        if let svc = pulled.serviceProviders {
            let localOCRByID = Dictionary(uniqueKeysWithValues: self.ocrProviders.map { (canonicalID($0.id), $0) })
            var sanitizedOCR: [OCRProviderConfig] = []
            var activeOCR = canonicalID(svc.activeOCRProviderID)
            for var p in (svc.ocrProviders.isEmpty ? OCRProviderConfig.defaultProviders : svc.ocrProviders) {
                let origID = canonicalID(p.id)
                p.id = origID
                if p.id == "ocr.apple_vision" {
                    p.kind = .appleVision
                    p.endpointURL = ""
                    p.cliCommandTemplate = ""
                    p.isEnabled = true
                }
                if p.kind == .customCLI && p.isEnabled {
                    let existing = localOCRByID[origID]
                    let commandChanged = existing == nil
                        || existing?.kind != .customCLI
                        || existing?.cliCommandTemplate != p.cliCommandTemplate
                    if !isEncrypted || commandChanged {
                        p.isEnabled = false
                        report.disabledExecutableProvidersCount += 1
                    }
                }
                if mustIsolateUnencrypted(p.id, category: "ocr", dest: normalizeDestination(p.endpointURL)) {
                    let freshID = makeIsolatedID(base: p.id)
                    if activeOCR == origID { activeOCR = freshID }
                    p.id = freshID
                    report.rekeyedCredentialProvidersCount += 1
                }
                reservedIDs.insert(p.id)
                sanitizedOCR.append(p)
            }
            Self.canonicalizeAppleVisionOCRForSync(&sanitizedOCR)
            if !isEncrypted, let activeObj = sanitizedOCR.first(where: { $0.id == activeOCR }), activeObj.kind != .appleVision {
                activeOCR = "ocr.apple_vision"
            }

            var sanitizedTrans: [TranslationProviderConfig] = []
            var activeTrans = canonicalID(svc.activeTranslationProviderID)
            for var p in (svc.translationProviders.isEmpty ? TranslationProviderConfig.defaultProviders : svc.translationProviders) {
                let origID = canonicalID(p.id)
                p.id = origID
                if p.kind == .googleWeb && p.endpointURL == TranslationServiceRouter.legacyGoogleEndpoint {
                    p.endpointURL = TranslationServiceRouter.googleEndpoint
                }
                if mustIsolateUnencrypted(p.id, category: "trans", dest: normalizeDestination(p.endpointURL)) {
                    let freshID = makeIsolatedID(base: p.id)
                    if activeTrans == origID { activeTrans = freshID }
                    p.id = freshID
                    report.rekeyedCredentialProvidersCount += 1
                }
                reservedIDs.insert(p.id)
                sanitizedTrans.append(p)
            }

            var sanitizedSearch: [SearchEngineConfig] = []
            var activeSearch = canonicalID(svc.activeSearchEngineID)
            for var p in (svc.searchEngines.isEmpty ? SearchEngineConfig.defaultEngines : svc.searchEngines) {
                let origID = canonicalID(p.id)
                p.id = origID
                if mustIsolateUnencrypted(p.id, category: "search", dest: normalizeDestination(p.urlTemplate)) {
                    let freshID = makeIsolatedID(base: p.id)
                    if activeSearch == origID { activeSearch = freshID }
                    p.id = freshID
                    report.rekeyedCredentialProvidersCount += 1
                }
                reservedIDs.insert(p.id)
                sanitizedSearch.append(p)
            }

            var sanitizedTTS: [TTSProviderConfig] = []
            var activeTTS = canonicalID(svc.activeTTSProviderID)
            for var p in (svc.ttsProviders.isEmpty ? TTSProviderConfig.defaultProviders : svc.ttsProviders) {
                let origID = canonicalID(p.id)
                p.id = origID
                if mustIsolateUnencrypted(p.id, category: "tts", dest: normalizeDestination(p.endpointURL)) {
                    let freshID = makeIsolatedID(base: p.id)
                    if activeTTS == origID { activeTTS = freshID }
                    p.id = freshID
                    report.rekeyedCredentialProvidersCount += 1
                }
                reservedIDs.insert(p.id)
                sanitizedTTS.append(p)
            }

            let localDirsByID = Dictionary(
                uniqueKeysWithValues: self.noteTargets.map { (canonicalID($0.id), $0.localDirectoryPath.trimmingCharacters(in: .whitespacesAndNewlines)) }
            )
            var sanitizedNotes: [NoteTargetConfig] = []
            var activeNote = canonicalID(svc.activeNoteTargetID)
            for var p in (svc.noteTargets.isEmpty ? NoteTargetConfig.defaultTargets : svc.noteTargets) {
                let origID = canonicalID(p.id)
                p.id = origID
                let incomingDir = p.localDirectoryPath.trimmingCharacters(in: .whitespacesAndNewlines)
                let existingDir = localDirsByID[origID] ?? ""
                if !isEncrypted {
                    if !incomingDir.isEmpty && existingDir != incomingDir {
                        p.localDirectoryPath = existingDir
                    }
                } else if !incomingDir.isEmpty && existingDir != incomingDir {
                    let expandedIncoming = (incomingDir as NSString).expandingTildeInPath
                    if !FileManager.default.fileExists(atPath: expandedIncoming) && !existingDir.isEmpty {
                        // Preserve this Mac's valid local Obsidian/Markdown directory when the other Mac uses a different path.
                        p.localDirectoryPath = existingDir
                    }
                }
                if mustIsolateUnencrypted(p.id, category: "note", dest: normalizeDestination(p.credentialDestinationFingerprint)) {
                    let freshID = makeIsolatedID(base: p.id)
                    if activeNote == origID { activeNote = freshID }
                    p.id = freshID
                    report.rekeyedCredentialProvidersCount += 1
                }
                reservedIDs.insert(p.id)
                sanitizedNotes.append(p)
            }

            nextServices = (
                sanitizedOCR, activeOCR,
                sanitizedTrans, activeTrans, svc.defaultTranslationTarget, svc.secondTranslationLanguage ?? .auto,
                sanitizedSearch, activeSearch,
                sanitizedTTS, activeTTS,
                sanitizedNotes, activeNote, svc.includeSourceMetadataInNotes
            )
        }

        let hotKeysChanged = pulled.shortcuts != nil
        report.hotKeysChanged = hotKeysChanged

        performRemoteSyncUpdate(hotKeysChanged: hotKeysChanged) {
            if let ai = nextAI {
                self.preferredAIRoute = ai.route
                self.preferredDesktopAIAppID = ai.desktopAppID
                self.aiPromptOverrides = ai.promptOverrides
                self.enabledDesktopAIAppBundleIDs = ai.enabledDesktopApps
                self.customDesktopAITargets = ai.customDesktopTargets
                self.sendsToAIDirectly = ai.desktopAutoSubmit
                self.magpieRemovedByUser = ai.magpieRemoved
                self.preferredTerminalBundleID = ai.terminalBundleID
                self.cliConfigs = ai.clis
                self.apiProviders = ai.apis
                self.activeAPIProviderID = ai.activeAPI
                self.promptActions = ai.prompts
            }
            if let svc = nextServices {
                self.ocrProviders = svc.ocr
                self.activeOCRProviderID = svc.activeOCR
                self.translationProviders = TranslationProviderConfig.addingAppleEngine(to: svc.trans)
                self.activeTranslationProviderID = svc.activeTrans
                self.defaultTranslationTarget = svc.defaultTarget
                self.secondTranslationLanguage = svc.secondLanguage
                self.searchEngines = svc.search
                self.activeSearchEngineID = svc.activeSearch
                self.ttsProviders = svc.tts
                self.activeTTSProviderID = svc.activeTTS
                self.noteTargets = svc.notes
                self.activeNoteTargetID = svc.activeNote
                self.includeSourceMetadataInNotes = svc.includeMeta
            }
            if let act = pulled.actionsAndSmart {
                self.maxPrimaryActions = max(3, min(12, act.maxPrimaryActions))
                self.showsWordCountBadge = act.showsWordCountBadge
                var sd = act.smartDetection
                if !isEncrypted && sd.aiEngine == .defaultAPI {
                    sd.aiEngine = .onDevice
                }
                self.smartDetection = sd
                var seenOrder: Set<String> = []
                self.actionOrder = act.actionOrder.filter { seenOrder.insert($0).inserted }
                self.disabledActionIDs = Set(act.disabledActionIDs)
                var seenFolders: Set<String> = []
                self.actionFolders = act.actionFolders.filter { seenFolders.insert($0.id).inserted }
                if let icons = act.actionIcons { self.actionIcons = icons }
            }
            if let pref = pulled.preferences {
                self.appearancePreset = pref.appearancePreset
                self.appLanguage = pref.appLanguage ?? .system
                if self.isSharedInstance {
                    PopLocalization.setAppLanguage(self.appLanguage)
                    RecentCapturesStore.shared.rebuildDisplayIndex()
                }
                self.isSelectionEnabled = pref.isSelectionEnabled
                self.suppressModifier = pref.suppressModifier
                self.globalAllowSimulatedCopy = pref.globalAllowSimulatedCopy
                self.appRules = Self.sanitizeAppRulesForSync(pref.appRules)
                self.doubleCopySummonEnabled = pref.doubleCopySummonEnabled
                self.keepPastedTextOnClipboard = pref.keepPastedTextOnClipboard
                self.imageCardAnchor = pref.imageCardAnchor
                self.autoCopyAfterOCR = pref.autoCopyAfterOCR
                self.showsHistoryInMenuBar = pref.showsHistoryInMenuBar
            }
            if let sc = pulled.shortcuts {
                self.hotKeyOverrides = sc.hotKeyOverrides.filter { AppShortcutAction(rawValue: $0.key) != nil }
            }
        }

        return report
    }
}
