import Foundation
import AppKit
import Carbon
import SwiftUI
import Combine
import AVFoundation
import NaturalLanguage
import PopAllInOneAgentWire

enum DictionaryLookup {
    static func singleWord(in selection: String) -> String? {
        let edges = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".,!?;:()[]‘’“”«»，。！？；：（）「」《》'\""))
        let word = selection.trimmingCharacters(in: edges)
        guard !word.isEmpty, word.utf8.count <= 256, word.contains(where: \.isLetter) else { return nil }
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = word
        let range = word.startIndex..<word.endIndex
        return tokenizer.tokenRange(at: range.lowerBound) == range ? word : nil
    }
}

@MainActor
public final class AppCoordinator: ObservableObject {
    public static let shared = AppCoordinator()

    public let settings = AppSettings.shared
    public let permissions = PermissionManager.shared
    public let recentCaptures = RecentCapturesStore.shared
    public let cloudSync = CloudSyncManager.shared
    public let pluginStore = PluginStore.shared
    public let hotKeys = HotKeyManager.shared

    private let inputMonitor = GlobalInputMonitor()
    private let brushController = BrushOverlayController()

    // Floating Windows
    private var selectionPanel: FloatingTransientPanel?
    private var reusableCapsulePanel: FloatingTransientPanel?
    /// The bar that was closed by one of its buttons last, and what it was for: it tells how that went (`succeed`).
    private var pressedBar: (payload: UUID, pulse: BarPulse)?
    private var lookupPanel: FloatingTransientPanel?
    private var topImagePanel: FloatingPersistentPanel?
    private var searchPanel: FloatingTransientPanel?
    private var searchSession: SearchSession?
    private var streamingPanel: FloatingTransientPanel?
    private var translationPanel: FloatingTransientPanel?
    /// Shown instead of `translationPanel` while 「翻译并替换」 runs.
    private var replaceStripPanel: FloatingTransientPanel? {
        didSet {
            hotKeys.onEscape = replaceStripPanel == nil ? nil : { [weak self] in self?.cancelReplacement() }
        }
    }
    /// The AI rewriting the selection behind that strip; nil when the strip belongs to a translation.
    private var rewriteSession: StreamingSessionViewModel?
    /// Plugin scripts that show nothing by themselves, by plugin ID. Those that take a moment get a strip like the one above.
    private var scriptRuns: [String: (vm: StreamingSessionViewModel, strip: FloatingTransientPanel?)] = [:]
    private var speechPanel: FloatingTransientPanel?
    private var speechEnd: AnyCancellable?
    private var askPanel: FloatingTransientPanel?
    private var askSession: AskQuestionSession?

    @Published public private(set) var activeStreamingVM: StreamingSessionViewModel?
    @Published public private(set) var activeTranslationVM: TranslationSessionViewModel?
    @Published public private(set) var lastDiagnostic: SelectionDiagnosticRecord?

    private var lastStreamingAnchorPayload: CapturePayload?
    private var lastTranslationAnchorPayload: CapturePayload?

    // Extraction & Presentation lifecycle tracking (strictly separated epochs prevent stale capsules or OCR races!)
    private var activeExtractionTask: Task<Void, Never>?
    private var activeSmartAnalysisTask: Task<Void, Never>?
    private var activeAIRecognitionTask: Task<Void, Never>?
    /// Plugins that write at the end of the bar. They end with it.
    private var badgeRuns: [Task<Void, Never>] = []
    private let extractionEpochBox = AtomicEpochBox()
    private var presentationEpoch: UInt64 = 0
    private var ocrExtractGenerationID: UInt64 = 0
    private var translatingImages: Set<URL> = []

    // Transient Selection State + Smart Analysis + Keyboard Navigation
    private var currentTransientPayload: CapturePayload?
    private var currentSmartAnalysis: SmartContentAnalysis = SmartContentAnalysis()
    private var currentPrecomputedStatistics: TextStatistics?
    private var currentPrimaryActions: [ActionDescriptor] = []
    private(set) var capsuleKeyNavState = CapsuleKeyboardNavState()
    private var freeSides: [String: Bool] = [:]
    /// The last bar's window, a good guess for the next one's.
    private var barSize = CGSize(width: 320, height: 58)
    /// What the app in front shows near the bar; tests put their own answer here.
    var popupWindows: (pid_t, CGPoint) async -> [CGRect] = { await AXService.shared.popupWindows(over: $0, at: $1) }
    var popupControls: (pid_t, CGPoint, [CGRect], @escaping @Sendable () -> Bool) async -> PopupControls? = { await AXService.shared.popupControls(pid: $0, at: $1, in: $2, isStillCurrent: $3) }
    /// How long the bar waits for that before it comes up.
    var popupPatience = Duration.milliseconds(30)
    /// The buttons of the page when the mouse was let go, for the bar that comes up next.
    private var pageBefore: Task<PopupControls?, Never>?
    private var barWatch: Task<Void, Never>?
    private let barSlide = WindowSlide()
    private var capsuleKeyboardMonitor: Any?

    // Multi-screenshot persistent stack for Top Image Card (closes strictly on explicit ✕)
    private var topImageStack: [CapturePayload] = []
    /// The editor takes the place of its card. One at a time.
    private var annotationPanel: FloatingTransientPanel?
    private var annotatingID: UUID?
    private var activeTopImageIndex: Int = 0
    private var historyPolicySubscription: AnyCancellable?
    /// Up while an external AI waits for the user to circle something (`captureForAgent`).
    private var agentCapturePrompt: AgentCapturePrompt?

    // Auxiliary Window Callbacks
    public var onOpenSettingsTab: ((Int, String?) -> Void)?
    public var onShowPluginReviewDialog: ((PluginDefinition, PluginInstallSource) -> Void)?
    public var onShowOnboarding: (() -> Void)?

    private init() {}

    // MARK: - Startup & Lifecycle

    public func start() {
        permissions.refreshPermissions()
        // The diagnostics page can show a snippet of the last selection; never leave it there behind a locked screen.
        DistributedNotificationCenter.default().addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.lastDiagnostic = nil }
        }

        Task {
            await LoginShellPathResolver.shared.refreshAsync()
        }
        // Prewarm the KubaiIcons line table off the main thread so the first capsule renders with zero decode stutter.
        Task.detached(priority: .utility) {
            PopIconRegistry.prewarm()
        }
        BrushOverlayController.compileOCRModels()

        // Recognition history: load per retention/encryption/iCloud policy, then follow live policy edits from Settings.
        recentCaptures.restore(
            retention: settings.historyRetention,
            maxItems: settings.maxHistoryItems,
            encryptionEnabled: settings.historyEncryptionEnabled,
            iCloudSyncEnabled: settings.historyICloudSyncEnabled,
            cloudEncryptionEnabled: settings.iCloudSyncEncryptionEnabled,
            iCloudSyncImages: settings.historyICloudSyncImages
        )
        if recentCaptures.encryptionEnabled, !settings.historyEncryptionEnabled {
            settings.historyEncryptionEnabled = true
            ToastHUDController.shared.show(
                message: L("History stays encrypted. To turn encryption off, use Settings.", "历史记录仍保持加密。如需关闭加密，请在设置中操作。"),
                symbol: "lock.shield",
                duration: 5
            )
        }
        if recentCaptures.didRecoverFromBackup {
            ToastHUDController.shared.show(
                message: L("Restored history from automatic backup without data loss", "已从自动备份恢复历史记录，未丢失数据"),
                symbol: "checkmark.shield.fill",
                duration: 4.5
            )
        }
        if let note = settings.startupRecoveryNote {
            ToastHUDController.shared.show(message: note, symbol: "exclamationmark.triangle", duration: 8)
        }
        let historySyncStream = Publishers.CombineLatest3(
            settings.$historyICloudSyncEnabled,
            settings.$iCloudSyncEncryptionEnabled,
            settings.$historyICloudSyncImages
        )
        historyPolicySubscription = Publishers.CombineLatest4(
            settings.$historyRetention,
            settings.$maxHistoryItems,
            settings.$historyEncryptionEnabled,
            historySyncStream
        )
        .dropFirst()
        .sink { [weak self] retention, maxItems, encryptionEnabled, syncTriple in
            self?.recentCaptures.applyPolicy(
                retention: retention,
                maxItems: maxItems,
                encryptionEnabled: encryptionEnabled,
                iCloudSyncEnabled: syncTriple.0,
                cloudEncryptionEnabled: syncTriple.1,
                iCloudSyncImages: syncTriple.2
            )
        }
        cloudSync.start()
        AgentAccessService.shared.start()
        DispatchQueue.global(qos: .utility).async { AgentSetup().refreshIfInstalled() }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.cloudSync.syncNow()
            }
        }

        // Unified global shortcut registry (see AppShortcutAction)
        hotKeys.installAndRegister(from: settings)
        settings.onHotKeysChanged = { [weak self] in
            guard let self, !self.hotKeys.isSuspended else { return }
            self.hotKeys.installAndRegister(from: self.settings)
        }
        hotKeys.onPressed = { [weak self] action in
            self?.handleShortcut(action)
        }
        hotKeys.onReleased = { [weak self] action in
            if let mode = action.brushMode {
                self?.brushController.handleHotKeyReleased(mode: mode)
            }
        }

        // Exclude ONLY our floating overlays/panels/stickers from ScreenCaptureKit — keep OnboardingWindow visible for guided practice!
        brushController.excludedOverlayWindowIDsProvider = { [weak self] in
            var ids = PinnedImageManager.shared.activeWindowIDs
            if let self {
                if let p = self.selectionPanel, p.isVisible { ids.insert(CGWindowID(p.windowNumber)) }
                if let p = self.topImagePanel, p.isVisible { ids.insert(CGWindowID(p.windowNumber)) }
                if let p = self.annotationPanel { ids.insert(CGWindowID(p.windowNumber)) }
                if let p = self.searchPanel, p.isVisible { ids.insert(CGWindowID(p.windowNumber)) }
                if let p = self.askPanel, p.isVisible { ids.insert(CGWindowID(p.windowNumber)) }
                if let p = self.speechPanel, p.isVisible { ids.insert(CGWindowID(p.windowNumber)) }
                if let p = self.streamingPanel, p.isVisible { ids.insert(CGWindowID(p.windowNumber)) }
                if let p = self.translationPanel, p.isVisible { ids.insert(CGWindowID(p.windowNumber)) }
                if let p = self.replaceStripPanel, p.isVisible { ids.insert(CGWindowID(p.windowNumber)) }
                for case let p? in self.scriptRuns.values.map(\.strip) where p.isVisible { ids.insert(CGWindowID(p.windowNumber)) }
                if let id = self.agentCapturePrompt?.windowID { ids.insert(id) }
            }
            if let toastID = ToastHUDController.shared.currentWindowID {
                ids.insert(toastID)
            }
            // Just closed, still fading: must not end up in the picture.
            for case let panel as FadingPanel in NSApp.windows where panel.isLeaving { ids.insert(CGWindowID(panel.windowNumber)) }
            return ids
        }

        // Bind Brush Callbacks
        brushController.onCaptureCompleted = { [weak self] payload, image in
            self?.presentCapturedPayload(payload, image: image)
            self?.offerToAgent(payload.id)
        }
        brushController.onCaptureAdjusted = { [weak self] id, payload, image in
            self?.replaceTopImageCardCapture(id: id, with: payload, image: image)
        }
        brushController.onOCRAdjusted = { [weak self] old, new in
            self?.replaceBrushOCRCapture(old, with: new)
            self?.offerToAgent(new.id)
        }
        brushController.onCopyRequested = { [weak self] id in
            guard let self else { return }
            if let image = self.topImageStack.first(where: { $0.id == id }), let copy = ActionDescriptor.standardBuiltinActions.first(where: { $0.id == "builtin.copy_image" }) {
                self.executeAction(copy, on: image, isFromPersistentImageCard: true)
            } else if let text = self.currentTransientPayload, text.id == id, let copy = ActionDescriptor.standardBuiltinActions.first(where: { $0.id == "builtin.copy" }) {
                self.executeAction(copy, on: text, isFromPersistentImageCard: false)
            }
            self.brushController.finishAdjusting()
        }
        brushController.onCaptureQRDetected = { [weak self] url, qr in
            self?.applyLateQRCode(qr, forImageAt: url)
        }
        brushController.onSessionEnded = { [weak self] in
            self?.topImagePanel?.level = .floating
            self?.selectionPanel?.level = .popUpMenu
        }
        brushController.onCaptureError = { [weak self] message in
            ToastHUDController.shared.show(
                message: message,
                symbol: "exclamationmark.triangle.fill",
                duration: 3.4,
                aboveBrushOverlay: self?.brushController.isSessionActive == true
            )
        }

        // Bind Global Mouse Selection Monitor
        inputMonitor.isPointInsideIgnoredPopWindow = { [weak self] pt in
            guard let self else { return false }
            if let sel = self.selectionPanel, sel.isVisible, NSMouseInRect(pt, sel.frame, false) { return true }
            if let top = self.topImagePanel, top.isVisible, NSMouseInRect(pt, top.frame, false) { return true }
            if let p = self.annotationPanel, NSMouseInRect(pt, p.frame, false) { return true }
            if let p = self.searchPanel, p.isVisible, p.frame.contains(pt) { return true }
            if let p = self.askPanel, p.isVisible, p.frame.contains(pt) { return true }
            if let p = self.speechPanel, p.isVisible, p.frame.contains(pt) { return true }
            if let stream = self.streamingPanel, stream.isVisible, NSMouseInRect(pt, stream.frame, false) { return true }
            if let trans = self.translationPanel, trans.isVisible, NSMouseInRect(pt, trans.frame, false) { return true }
            if let strip = self.replaceStripPanel, strip.isVisible, NSMouseInRect(pt, strip.frame, false) { return true }
            if self.scriptRuns.values.contains(where: { $0.strip.map { $0.isVisible && NSMouseInRect(pt, $0.frame, false) } ?? false }) { return true }
            if ChannelHoverMenu.shared.contains(pt) { return true }
            if self.agentCapturePrompt?.contains(pt) == true { return true }
            if PinnedImageManager.shared.containsPoint(pt) { return true }
            if CaptureHistoryPanelController.shared.containsPoint(pt) { return true }
            if SettingsWindowController.shared.isPointInsideWindow(pt) { return true }
            if PluginReviewWindowController.shared.isPointInsideWindow(pt) { return true }
            for win in NSApp.windows where win.isVisible {
                let className = NSStringFromClass(type(of: win))
                // A sheet (such as the language download) can be larger than the panel it belongs to.
                if win.isSheet || className.contains("Popover") || className.contains("StatusBar") || className.contains("Share") {
                    if NSMouseInRect(pt, win.frame, false) {
                        return true
                    }
                }
            }
            return false
        }

        inputMonitor.isPointInsideOwnAppWindow = { pt in
            SettingsWindowController.shared.isPointInsideWindow(pt)
                || CaptureHistoryPanelController.shared.containsPoint(pt)
                || PluginReviewWindowController.shared.isPointInsideWindow(pt)
        }

        inputMonitor.onOutsideInteractionForTransientDismiss = { [weak self] point in
            // Clicks and Esc on the brush overlay belong to it: refining a recognised stroke keeps its card up.
            guard let self, !self.brushController.isSessionActive else { return }
            self.cancelPendingExtractionAndDismissSelection()
            if self.searchSession?.isPinned == false { self.dismissSearchPanel() }
            // A question half typed stays: the user may be looking something up for it.
            if self.askSession?.isOwnWording == false { self.dismissAskPanel() }
            if let vm = self.activeStreamingVM, !vm.isPinned {
                self.streamingPanel?.orderOut(nil)
            }
            // Esc while an input method is composing belongs to the input method.
            let isComposing = point == nil && (self.translationPanel?.firstResponder as? NSTextView)?.hasMarkedText() == true
            if let tvm = self.activeTranslationVM, !tvm.isPinned, !isComposing {
                self.translationPanel?.orderOut(nil)
            }
            // A running replacement goes on (only Esc or ✕ stops it); a failed one has nothing more to say.
            if (self.rewriteSession == nil ? self.activeTranslationVM?.errorMessage : self.rewriteSession?.errorMessage) != nil { self.dismissReplaceStrip() }
            for (id, run) in self.scriptRuns where run.vm.errorMessage != nil { self.endScript(id) }
            // IMPORTANT: `topImagePanel` NEVER dismisses on outside click — it closes ONLY when user clicks `✕`!
        }

        inputMonitor.onPotentialSelectionGesture = { [weak self] gesture in
            self?.scheduleSelectionExtraction(for: gesture)
        }
        inputMonitor.onDoubleCopy = { [weak self] changeCount in
            self?.handleDoubleCopy(changeCountAtFirstCopy: changeCount)
        }
        inputMonitor.start()
        // Open the AX connection to the current app now (25–46 ms once per app); AXService warms each app switched to.
        AXService.shared.prewarmConnection(pid: NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0)
        // Build the reusable capsule window right after launch so even the first selection skips the NSPanel setup.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.reusableCapsulePanel == nil else { return }
            self.reusableCapsulePanel = FloatingTransientPanel(contentRect: CGRect(x: 0, y: 0, width: 320, height: 60))
        }

        if !settings.hasCompletedOnboarding {
            onShowOnboarding?()
        }
    }

    public func shutdown() {
        AgentAccessService.shared.stop()
        activeExtractionTask?.cancel()
        activeExtractionTask = nil
        activeSmartAnalysisTask?.cancel()
        activeSmartAnalysisTask = nil
        removeCapsuleKeyboardMonitor()
        inputMonitor.stop()
        hotKeys.unregisterAll()
        brushController.cancelSession()
        activeStreamingVM?.stopStreaming()
        PluginRunner.endAll()
        activeTranslationVM?.cancel()
        TTSServicePlayer.shared.stop()
        PinnedImageManager.shared.closeAll()
        cloudSync.prepareForTermination()
        recentCaptures.prepareForTermination()
        settings.saveImmediately()
    }

    public func triggerBrushManually(mode: BrushInvocationMode = .smart) {
        cancelPendingExtractionAndDismissSelection()
        brushController.beginBrushSession(mode: mode)
    }

    // MARK: - External AI Requests

    private func offerToAgent(_ id: UUID) {
        agentCapturePrompt?.captured(id, avoiding: [selectionPanel, topImagePanel].compactMap { $0 }.filter(\.isVisible).map(\.frame))
    }

    /// Asks the user to circle something for an external AI. Nothing is handed over until they press 发送 on the prompt,
    /// so the selection can still be adjusted, redacted or dropped after the stroke.
    func captureForAgent(client: String, reason: String, mode: BrushInvocationMode, timeout: TimeInterval) async throws -> CapturePayload {
        guard agentCapturePrompt == nil, !brushController.isSessionActive else {
            throw AgentSocketError(L("The user is currently using Screen Brush. Try again shortly.", "用户正在使用屏幕画笔，稍后再试"))
        }
        let prompt = AgentCapturePrompt(client: client, reason: reason)
        agentCapturePrompt = prompt
        defer {
            prompt.close()
            agentCapturePrompt = nil
        }
        CaptureHistoryPanelController.shared.close()
        triggerBrushManually(mode: mode)
        guard brushController.isSessionActive else {
            throw AgentSocketError(L("Screen Brush could not start.", "屏幕画笔没能启动"))
        }
        prompt.show()

        // A person is on the other end: checking a few times a second is plenty and leaves no callback to lose.
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            try? await Task.sleep(for: .milliseconds(120))
            // Esc, right-click or a capture error before anything was recognised.
            if prompt.capturedID == nil, !brushController.isSessionActive { prompt.decision = .cancel }
            let isLate = Date() > deadline
            guard prompt.decision != nil || isLate else { continue }

            guard prompt.decision == .send, let id = prompt.capturedID else {
                if brushController.isSessionActive { brushController.cancelSessionAnimated() }
                throw AgentSocketError(
                    isLate && prompt.decision == nil
                        ? L("Waited \(Int(timeout))s with no response from the user.", "等了 \(Int(timeout)) 秒，用户没有回应")
                        : L("The user chose not to send. Do not retry automatically; ask the user how they would like to proceed.", "用户没有发送。不要重复请求，直接问用户想怎么做。")
                )
            }
            // The stored record, not the first crop: adjusting and redacting both replace the image there.
            guard let item = recentCaptures.items.first(where: { $0.id == id }) else {
                throw AgentSocketError(L("The user deleted this capture.", "用户删除了这条内容"))
            }
            if recentCaptures.refuseIfRedactionLocked([item]) {
                prompt.decision = nil
                continue
            }
            brushController.finishAdjusting()
            ToastHUDController.shared.show(message: L("Sent to \(client)", "已发给 \(client)"), symbol: "paperplane.fill")
            return item
        }
    }

    // MARK: - Global Shortcut Dispatch

    public func handleShortcut(_ action: AppShortcutAction) {
        if let mode = action.brushMode {
            CaptureHistoryPanelController.shared.close()
            cancelPendingExtractionAndDismissSelection()
            brushController.beginBrushSession(mode: mode, triggeredByHotKey: true)
            return
        }
        switch action {
        case .keyboardSummon:
            triggerKeyboardSelectionCapture()
        case .showHistory:
            CaptureHistoryPanelController.shared.toggle()
        case .reopenLastCapture:
            if let latest = recentCaptures.items.first {
                replayHistoryItem(latest)
            } else {
                ToastHUDController.shared.show(message: L("No history yet", "暂无历史记录"), symbol: "clock")
            }
        case .toggleSelectionPopup:
            settings.isSelectionEnabled.toggle()
            ToastHUDController.shared.show(
                message: settings.isSelectionEnabled
                    ? L("Action Bar auto-popup resumed", "已恢复划词动作栏")
                    : L("Action Bar auto-popup paused", "已暂停划词动作栏"),
                symbol: settings.isSelectionEnabled ? "cursorarrow.click.2" : "pause.circle.fill"
            )
        case .openSettings:
            SettingsWindowController.shared.open(tab: 0)
        case .repeatLastOCR:
            repeatLastOCRRegion()
        case .translate:
            if let panel = translationPanel, panel.isKeyWindow { // pressed again: put it away
                panel.orderOut(nil)
                return
            }
            withKeyboardSelection { [weak self] payload, _ in
                self?.recentCaptures.record(payload)
                self?.presentTranslationPanel(for: payload, takesFocus: true)
            } orElse: { [weak self] in
                self?.presentInputTranslation()
            }
        case .translateReplace:
            withKeyboardSelection { [weak self] payload, _ in
                self?.recentCaptures.record(payload) // the original stays findable after it is replaced
                self?.translateAndReplace(payload)
            }
        case .askQuestion:
            withKeyboardSelection { [weak self] payload, _ in
                self?.recentCaptures.record(payload)
                self?.presentAskPanel(for: payload)
            }
        case .proofreadReplace:
            withKeyboardSelection { [weak self] payload, _ in
                guard let self, let proofread = self.settings.aiOperation("ai.proofread") else { return }
                self.recentCaptures.record(payload)
                self.runAIOperation(proofread, on: payload)
            }
        case .smartBrush, .forceScreenshot, .forceOCR:
            break
        }
    }

    // MARK: - Recognition History Replay

    /// Re-presents a history item next to the mouse: text/OCR reopens the capsule (OCR keeps its editor),
    /// screenshots reopen the persistent top card. Never re-records, never re-runs OCR auto-copy.
    public func replayHistoryItem(_ item: CapturePayload) {
        var replay = item
        replay.source = item.source == .brushOCR ? .brushOCR : (item.primaryKind == .image ? .brushLasso : .historyReplay)
        let mouse = NSEvent.mouseLocation
        let screen = AXService.screenContaining(appKitPoint: mouse) ?? NSScreen.main ?? NSScreen.screens.first
        let screenFrame = screen?.frame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        if replay.screenFrame == .zero || !NSScreen.screens.contains(where: { $0.frame == replay.screenFrame }) {
            replay.screenFrame = screenFrame
            replay.anchorRectOnScreen = CGRect(x: mouse.x - 110, y: mouse.y - 14, width: 220, height: 28)
        }
        presentCapturedPayload(replay, isReplay: true)
    }

    /// Saves history items to the active note target one by one (images keep their attachment).
    public func saveHistoryItemsToNote(_ items: [CapturePayload]) {
        guard !items.isEmpty, !recentCaptures.refuseIfRedactionLocked(items) else { return }
        let target = settings.activeNoteTarget
        guard target.isEnabled else {
            showAllNoteTargetsDisabledToast()
            return
        }
        let includeMeta = settings.includeSourceMetadataInNotes
        Task { @MainActor in
            var saved = 0
            var lastError: String?
            for item in items {
                do {
                    _ = try await NoteIntegrationService.save(payload: item, to: target, includeSourceMetadata: includeMeta)
                    saved += 1
                } catch {
                    lastError = error.localizedDescription
                }
            }
            if let lastError, saved < items.count {
                ToastHUDController.shared.show(
                    message: L("Saved \(saved)/\(items.count) items: \(lastError)", "已存入 \(saved)/\(items.count) 条：\(lastError)"),
                    symbol: "exclamationmark.triangle.fill",
                    tint: .orange,
                    duration: 3.6
                )
            } else {
                ToastHUDController.shared.show(
                    message: L("Saved \(saved) items to \"\(target.displayName)\"", "已存入「\(target.displayName)」\(saved) 条"),
                    symbol: "checkmark.circle.fill"
                )
            }
        }
    }

    public func reopenActiveStreamingSession() {
        guard let vm = activeStreamingVM else { return }
        if let panel = streamingPanel {
            panel.orderFrontRegardless()
        } else if let anchor = lastStreamingAnchorPayload {
            presentStreamingPanel(vm: vm, near: anchor)
        }
    }

    public func reopenActiveTranslationSession() {
        guard let vm = activeTranslationVM else { return }
        dismissReplaceStrip()
        vm.onFinish = nil // from here on the user decides what happens with the result
        if let panel = translationPanel {
            panel.orderFrontRegardless()
        } else if let anchor = lastTranslationAnchorPayload {
            presentTranslationPanel(vm: vm, near: anchor)
        }
    }

    // MARK: - Diagnostics Export

    /// Paste-able support report: versions, permissions, modes and the last capture's timing. Never selected text,
    /// OCR results, screenshots, URLs or history entries.
    /// Tags like `Color #FF0000` / `色值 #FF0000` or `Math = 42` / `计算 = 42` carry the selection's value: strip value suffixes while keeping multi-word kind names intact.
    static func contentFreeTagSummary(_ summary: String) -> String {
        let valuePrefixes = ["Color ", "Time ", "Math ", "Cron ", "色值 ", "时间 ", "计算 "]
        return summary.components(separatedBy: " · ")
            .map { tag in
                for prefix in valuePrefixes where tag.hasPrefix(prefix) {
                    return String(prefix.dropLast())
                }
                return tag
            }
            .joined(separator: " · ")
    }

    public func contentFreeDiagnosticsReport() -> String {
        let info = Bundle.main.infoDictionary
        let granted = L("Granted", "已授权")
        let notGranted = L("Not Granted", "未授权")
        let onLabel = L("On", "开")
        let offLabel = L("Off", "关")
        let pausedSuffix = settings.isSelectionPaused ? L(" (Paused)", "（暂停中）") : ""
        let encryptionLabel: String
        if settings.historyEncryptionEnabled {
            encryptionLabel = recentCaptures.isPersistenceBlocked
                ? L("On (Keychain unavailable, memory-only)", "开（钥匙串不可用，仅内存）")
                : L("On (AES-256)", "开（AES-256）")
        } else {
            encryptionLabel = L("Off (Plaintext 0600)", "关（明文 0600）")
        }

        var lines = [
            "PopAllInOne \(info?["CFBundleShortVersionString"] as? String ?? "dev") (\(info?["CFBundleVersion"] as? String ?? "-"))",
            "macOS \(ProcessInfo.processInfo.operatingSystemVersionString)",
            L(
                "Accessibility: \(permissions.isAccessibilityGranted ? granted : notGranted) · Screen Recording: \(permissions.isScreenRecordingGranted ? granted : notGranted)",
                "辅助功能: \(permissions.isAccessibilityGranted ? granted : notGranted) · 屏幕录制: \(permissions.isScreenRecordingGranted ? granted : notGranted)"
            ),
            L(
                "Auto-Popup: \(settings.isSelectionEnabled ? onLabel : offLabel)\(pausedSuffix) · ⌘C⌘C: \(settings.doubleCopySummonEnabled ? onLabel : offLabel)",
                "自动弹出: \(settings.isSelectionEnabled ? onLabel : offLabel)\(pausedSuffix) · ⌘C⌘C: \(settings.doubleCopySummonEnabled ? onLabel : offLabel)"
            ),
            L(
                "History: \(settings.historyRetention.title) · Max \(settings.maxHistoryItems) items · Encryption: \(encryptionLabel) · iCloud Sync: \(recentCaptures.iCloudSyncState.shortLabel)",
                "历史记录: \(settings.historyRetention.title) · 上限 \(settings.maxHistoryItems) 条 · 加密: \(encryptionLabel) · iCloud 同步: \(recentCaptures.iCloudSyncState.shortLabel)"
            ),
            L("Per-App Rules: \(settings.appRules.count)", "按应用规则: \(settings.appRules.count) 条")
        ]
        if let d = lastDiagnostic {
            let editLabel = d.isEditable ? L("Editable", "可编辑") : L("Read-Only", "只读")
            let kindSummary = Self.contentFreeTagSummary(d.detectedTagSummary)
            lines.append(
                L(
                    "Last Capture: \(d.source.rawValue) · \(d.appName) (\(d.bundleID)) · \(d.latencyMs) ms · \(editLabel) · Kind \(kindSummary)",
                    "最近一次捕获: \(d.source.rawValue) · \(d.appName) (\(d.bundleID)) · \(d.latencyMs) ms · \(editLabel) · 类型 \(kindSummary)"
                )
            )
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - PopClip-Style Keyboard Summon (`⌥⌘P`)

    public func triggerKeyboardSelectionCapture() {
        withKeyboardSelection { [weak self] payload, latencyMs in
            self?.presentCapturedPayload(payload, latencyMs: latencyMs, enableKeyboardNavigation: true)
        }
    }

    /// Reads the selection of the app in front for a shortcut. Without one, `orElse` runs in place of the hint that nothing is selected.
    private func withKeyboardSelection(_ use: @escaping (CapturePayload, _ latencyMs: Int) -> Void, orElse: (() -> Void)? = nil) {
        cancelPendingExtractionAndDismissSelection()
        guard !brushController.isSessionActive else { return }

        let myEpoch = extractionEpochBox.next()
        let startTime = ProcessInfo.processInfo.systemUptime
        activeExtractionTask = Task { @MainActor [weak self] in
            guard let self else { return }
            if !AXIsProcessTrusted() {
                self.permissions.refreshPermissions()
                ToastHUDController.shared.show(
                    message: L("Turn on \(PermissionManager.accessibilityName()) to open the action bar with the shortcut", "需要先开启「\(PermissionManager.accessibilityName())」，才能用快捷键唤起动作栏"),
                    symbol: "exclamationmark.shield",
                    tint: .orange
                )
                orElse?()
                return
            }

            let frontApp = NSWorkspace.shared.frontmostApplication
            // Disabled / password managers are a hard mute: explicit triggers honour it too (Shortcut-Only does not block).
            if self.settings.isSelectionDisabled(for: frontApp?.bundleIdentifier) {
                if let orElse { return orElse() }
                let appLabel = frontApp?.localizedName ?? L("Current App", "当前应用")
                ToastHUDController.shared.show(
                    message: L("Selection is disabled in \"\(appLabel)\"", "已在「\(appLabel)」停用取词"),
                    symbol: "hand.raised.slash"
                )
                return
            }
            let allowCopy = self.settings.isSimulatedCopyAllowed(for: frontApp?.bundleIdentifier)
            let epochBox = self.extractionEpochBox
            guard let payload = await AXService.shared.extractKeyboardSelection(
                allowSimulatedCopy: allowCopy,
                isStillCurrent: { epochBox.current == myEpoch }
            ) else {
                guard self.extractionEpochBox.current == myEpoch else { return }
                if let orElse { return orElse() }
                ToastHUDController.shared.show(
                    message: L("No selected text detected in the current app", "当前应用未检测到已选中文字"),
                    symbol: "text.cursor"
                )
                return
            }
            guard !Task.isCancelled, self.extractionEpochBox.current == myEpoch else { return }
            use(payload, Int((ProcessInfo.processInfo.systemUptime - startTime) * 1000))
        }
    }

    // MARK: - ⌘C ⌘C Summon (the user's own copy, no simulated keystrokes)

    /// The user copied twice: pop the capsule for what they copied. We never post ⌘C or restore the clipboard here,
    /// so this works in terminals and apps where AX finds nothing. Write-back is offered only when AX confirms the
    /// focused selection is the same text (that gives a real origin token); otherwise the capsule is copy-only.
    private func handleDoubleCopy(changeCountAtFirstCopy: Int) {
        guard settings.doubleCopySummonEnabled, !brushController.isSessionActive else { return }
        let front = NSWorkspace.shared.frontmostApplication
        guard let front, front.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        // Hard mute (password managers by default) also covers this trigger; pause and shortcut-only do not.
        guard !settings.isSelectionDisabled(for: front.bundleIdentifier), !IsSecureEventInputEnabled() else { return }

        cancelPendingExtractionAndDismissSelection()
        let myEpoch = extractionEpochBox.next()
        let startTime = ProcessInfo.processInfo.systemUptime
        activeExtractionTask = Task { @MainActor [weak self] in
            guard let self else { return }
            // The app writes its copy asynchronously; wait (≤ 300 ms) for the second ⌘C to land.
            var landed = false
            for _ in 0..<15 {
                try? await Task.sleep(nanoseconds: 20_000_000)
                guard !Task.isCancelled, self.extractionEpochBox.current == myEpoch else { return }
                if NSPasteboard.general.changeCount > changeCountAtFirstCopy { landed = true; break }
            }
            let pb = NSPasteboard.general
            guard landed,
                  !(pb.types?.contains(PasteboardMarkers.concealed) ?? false),
                  let copied = AXService.copiedText(on: pb, ignoringFiles: false),
                  !copied.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }

            let epochBox = self.extractionEpochBox
            let axPayload = await AXService.shared.extractKeyboardSelection(
                allowSimulatedCopy: false,
                isStillCurrent: { epochBox.current == myEpoch }
            )
            guard !Task.isCancelled, self.extractionEpochBox.current == myEpoch else { return }
            var payload: CapturePayload
            if let axPayload, axPayload.text == copied || axPayload.originToken?.originalText == copied {
                payload = axPayload
            } else {
                let mouse = NSEvent.mouseLocation
                let screen = AXService.screenContaining(appKitPoint: mouse) ?? NSScreen.main ?? NSScreen.screens.first
                payload = CapturePayload(
                    source: .keyboardSelection,
                    text: copied,
                    isEditable: false,
                    sourceBundleID: front.bundleIdentifier,
                    sourceAppName: front.localizedName,
                    anchorRectOnScreen: CGRect(x: mouse.x - 40, y: mouse.y, width: 80, height: 22),
                    screenFrame: screen?.frame ?? .zero
                )
            }
            payload.source = .keyboardSelection
            let latencyMs = Int((ProcessInfo.processInfo.systemUptime - startTime) * 1000)
            self.presentCapturedPayload(payload, latencyMs: latencyMs, enableKeyboardNavigation: true)
        }
    }

    // MARK: - Mouse Selection Pipeline (Owned, Cancellable Extraction Task)

    private func cancelPendingExtractionAndDismissSelection() {
        _ = extractionEpochBox.next()
        presentationEpoch &+= 1
        activeExtractionTask?.cancel()
        activeExtractionTask = nil
        activeSmartAnalysisTask?.cancel()
        activeSmartAnalysisTask = nil
        dismissSelectionPanel()
    }

    private func scheduleSelectionExtraction(for gesture: SelectionGestureEvent) {
        activeExtractionTask?.cancel()
        let myEpoch = extractionEpochBox.next()
        let startTime = ProcessInfo.processInfo.systemUptime
        // In the pause below, before the page has drawn a popup of its own. This also wakes a page that is asleep.
        pageBefore = settings.isAutoPopupSuppressed(for: gesture.originBundleID) || !settings.isSelectionEnabled ? nil : Task { [popupControls, box = extractionEpochBox] in
            await popupControls(gesture.originPID, gesture.upPoint, []) { box.current == myEpoch }
        }

        activeExtractionTask = Task { @MainActor [weak self] in
            // Fast 25ms settle delay so native apps pop in <35ms
            try? await Task.sleep(nanoseconds: 25_000_000)
            guard let self, !Task.isCancelled, self.extractionEpochBox.current == myEpoch else { return }

            self.inputMonitor.refreshKeyMonitorIfTrusted()
            guard self.settings.isSelectionEnabled else { return }
            guard !self.brushController.isSessionActive else { return }

            let frontApp = NSWorkspace.shared.frontmostApplication
            let frontBundleID = frontApp?.bundleIdentifier ?? gesture.originBundleID
            if self.settings.isAutoPopupSuppressed(for: frontBundleID) {
                return
            }

            if !AXIsProcessTrusted() {
                self.permissions.refreshPermissions()
                return
            }

            let allowCopy = self.settings.isSimulatedCopyAllowed(for: frontBundleID)
            let epochBox = self.extractionEpochBox
            var resolvedPayload = await AXService.shared.extractSelection(
                mouseUpAppKitLocation: gesture.upPoint,
                mouseDownAppKitLocation: gesture.downPoint,
                originPID: gesture.originPID,
                windowFrameAtDown: gesture.windowFrameAtDown,
                allowSimulatedCopy: allowCopy,
                isStillCurrent: { epochBox.current == myEpoch }
            )

            // Non-invasive late-commit AX retry (~75ms later) for slow PDF/Terminal/WebKit/Electron views that commit AX range asynchronously
            if resolvedPayload == nil,
               !Task.isCancelled,
               self.extractionEpochBox.current == myEpoch,
               (!allowCopy || gesture.clickCount >= 2 || gesture.dragDistance >= 10.0) {
                try? await Task.sleep(nanoseconds: 75_000_000)
                guard !Task.isCancelled, self.extractionEpochBox.current == myEpoch else { return }
                resolvedPayload = await AXService.shared.extractSelection(
                    mouseUpAppKitLocation: gesture.upPoint,
                    mouseDownAppKitLocation: gesture.downPoint,
                    originPID: gesture.originPID,
                    windowFrameAtDown: gesture.windowFrameAtDown,
                    allowSimulatedCopy: false,
                    isStillCurrent: { epochBox.current == myEpoch }
                )
            }

            guard let payload = resolvedPayload,
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == gesture.originPID,
                  !Task.isCancelled,
                  self.extractionEpochBox.current == myEpoch else {
                return
            }
            if self.settings.hasWebsiteRules {
                let host = await AXService.shared.sourceReference(for: payload.originToken)?.url?.host
                guard !Task.isCancelled, self.extractionEpochBox.current == myEpoch else { return }
                if let host, self.settings.isWebsiteQuiet(host) { return }
            }
            let latencyMs = Int((ProcessInfo.processInfo.systemUptime - startTime) * 1000)
            self.presentCapturedPayload(payload, latencyMs: latencyMs, enableKeyboardNavigation: false)
        }
    }

    // MARK: - Presenting Payloads

    /// `image`: a fresh screenshot's pixels. Reading the PNG back decodes a full screen on the main thread (~42 ms).
    public func presentCapturedPayload(
        _ payload: CapturePayload,
        image: NSImage? = nil,
        latencyMs: Int = 0,
        enableKeyboardNavigation: Bool = false,
        isReplay: Bool = false
    ) {
        if !isReplay {
            recentCaptures.record(payload)
        }

        if payload.primaryKind == .image, let imgURL = payload.imageURL, let nsImage = image ?? recentCaptures.loadNSImage(at: imgURL) {
            lastDiagnostic = SelectionDiagnosticRecord(
                source: payload.source,
                appName: payload.sourceAppName ?? L("Screen Brush", "屏幕画笔"),
                bundleID: payload.sourceBundleID ?? "com.popallinone.brush",
                textPreview: payload.summaryTitle,
                detectedTagSummary: payload.detectedQRCode != nil ? L("Image · QR Code", "图片 · 含二维码") : L("Image", "图片"),
                isEditable: false,
                latencyMs: latencyMs
            )
            pushTopImageCard(payload: payload, nsImage: nsImage)
        } else {
            if payload.source == .brushOCR,
               !isReplay,
               settings.autoCopyAfterOCR,
               let text = payload.text,
               !text.isEmpty {
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(text, forType: .string)
                ToastHUDController.shared.show(
                    message: L("Copied OCR text to clipboard", "已自动复制 OCR 识别文字"),
                    aboveBrushOverlay: brushController.isSessionActive
                )
            }
            presentSelectionOrOCRCapsule(
                payload: payload,
                latencyMs: latencyMs,
                enableKeyboardNavigation: enableKeyboardNavigation
            )
        }
    }

    /// The user trimmed or redrew the highlighter stroke on the overlay: the new text replaces the old excerpt.
    private func replaceBrushOCRCapture(_ old: CapturePayload, with new: CapturePayload) {
        recentCaptures.deleteItem(id: old.id)
        presentCapturedPayload(new)
    }

    private func presentSelectionOrOCRCapsule(
        payload: CapturePayload,
        latencyMs: Int = 0,
        enableKeyboardNavigation: Bool = false,
        requiredOCRGeneration: UInt64? = nil
    ) {
        activeSmartAnalysisTask?.cancel()
        presentationEpoch &+= 1
        let myPresentationEpoch = presentationEpoch
        let prefs = settings.smartDetection
        let textSnapshot = payload.text
        let wantsStats = settings.showsWordCountBadge
        let category = SourceAppCategory.classify(bundleID: payload.sourceBundleID)
        let websiteMatters = category == .browserOrReader && (Array(settings.barPlacements.keys) + freeSides.keys).contains { $0.hasPrefix(AppRule.websitePrefix) }
        let checksSpelling = prefs.isEnabled && payload.isEditable && payload.originToken != nil && category != .ideOrCodeEditor && category != .terminal

        // What the app shows around the selection, seen before the bar is on the screen. The website comes first on the AX
        // queue, because the place of the bar depends on it.
        let host = Task { websiteMatters ? await AXService.shared.sourceReference(for: payload.originToken)?.url?.host : nil }
        let look = Task { [weak self] in
            let host = await host.value
            return await self?.firstPopupLook(payload, host: host) ?? PopupLook()
        }
        let before = payload.source == .mouseSelection ? pageBefore : nil
        pageBefore = nil

        // Off-Main-Actor smart semantic analysis AND text statistics (never stalls MainActor on large selections or network paths!)
        activeSmartAnalysisTask = Task { @MainActor [weak self] in
            let computed: (SmartContentAnalysis, TextStatistics?) = await Task.detached(priority: .userInitiated) {
                // Both grow with the selection (several ms each at 200 KB), so they run side by side.
                // Only the word-count badge needs them up front; 「统计」 computes on demand otherwise.
                async let stats: TextStatistics? = {
                    guard wantsStats, let t = textSnapshot?.trimmingCharacters(in: .whitespacesAndNewlines), t.count >= 8 else { return nil }
                    return TextStatistics(text: t)
                }()
                async let spelling = checksSpelling ? SpellingSuggestion.guesses(for: textSnapshot) : []
                var analysis = await SmartContentDetector.analyzeFully(text: textSnapshot, preferences: prefs)
                analysis.spellingGuesses = await spelling
                return (analysis, await stats)
            }.value
            let websiteHost = await host.value
            var seen = await look.value(within: self?.popupPatience ?? .zero)
            if seen == nil, let self, let pid = payload.originToken?.pid, pid != getpid() { // slow to answer: the bar does not wait
                seen = PopupLook(windows: await self.popupWindows(pid, payload.anchorRectOnScreen.centre))
            }
            guard let self, !Task.isCancelled, self.presentationEpoch == myPresentationEpoch else { return }
            if let reqGen = requiredOCRGeneration, self.ocrExtractGenerationID != reqGen {
                return
            }
            self.renderSelectionOrOCRCapsule(
                payload: payload,
                analysis: computed.0,
                precomputedStats: computed.1,
                websiteHost: websiteHost,
                popup: seen ?? PopupLook(),
                watch: PopupWatch(before: seen?.controls == nil ? nil : await before?.value),
                latencyMs: latencyMs,
                enableKeyboardNavigation: enableKeyboardNavigation
            )
        }
    }

    private func renderSelectionOrOCRCapsule(
        payload: CapturePayload,
        analysis: SmartContentAnalysis,
        precomputedStats: TextStatistics?,
        websiteHost: String?,
        popup: PopupLook,
        watch: PopupWatch,
        latencyMs: Int,
        enableKeyboardNavigation: Bool
    ) {
        dismissSelectionPanel()
        self.currentTransientPayload = payload
        self.currentSmartAnalysis = analysis
        self.currentPrecomputedStatistics = precomputedStats

        let tags = analysis.summaryTags
        self.lastDiagnostic = SelectionDiagnosticRecord(
            source: payload.source,
            appName: payload.sourceAppName ?? L("Unknown App", "未知应用"),
            bundleID: payload.sourceBundleID ?? "-",
            textPreview: payload.summaryTitle,
            detectedTagSummary: tags.isEmpty ? L("Plain Text", "普通文本") : tags.joined(separator: " · "),
            isEditable: payload.isEditable,
            latencyMs: latencyMs
        )

        let matchingActions = buildOrderedActions(for: payload, analysis: analysis)
        if matchingActions.isEmpty && payload.source != .brushOCR {
            return
        }
        self.currentPrimaryActions = ActionDescriptor.primarySplit(matchingActions, maxPrimaryCount: settings.maxPrimaryActions).primary

        let aiRoutes = buildAIRouteMenuItems(for: payload)
        let aiOperations = buildAIOperationMenu(for: payload, analysis: analysis)
        let stats = precomputedStats

        self.capsuleKeyNavState = CapsuleKeyboardNavState(highlightedIndex: enableKeyboardNavigation ? 0 : nil)
        capsuleKeyNavState.sourceApp = payload.sourceBundleID ?? payload.sourceAppName
        if let host = websiteHost {
            capsuleKeyNavState.sourceWebsite = .init(host: AppRule.normalizedHost(host), isQuiet: settings.isWebsiteQuiet(host))
        } else if SourceAppCategory.classify(bundleID: payload.sourceBundleID) == .browserOrReader, let token = payload.originToken {
            Task { [settings, state = capsuleKeyNavState] in
                guard let host = await AXService.shared.sourceReference(for: token)?.url?.host else { return }
                state.sourceWebsite = .init(host: AppRule.normalizedHost(host), isQuiet: settings.isWebsiteQuiet(host))
            }
        }
        self.capsuleKeyNavState.allActions = matchingActions

        let visible = Self.visibleFrame(for: payload)
        let isSelection = payload.source == .mouseSelection || payload.source == .keyboardSelection
        let place = isSelection ? barPlace(for: capsuleKeyNavState.places) : CapsulePlace()

        // Reused: a new NSPanel costs 7–21 ms (WindowServer round trip), about half of the capsule latency.
        let panel = reusableCapsulePanel ?? FloatingTransientPanel(contentRect: CGRect(x: 0, y: 0, width: 320, height: 60))
        reusableCapsulePanel = panel
        // The panel outlives this presentation, so late callbacks from an older capsule must not move or focus it.
        let ownEpoch = presentationEpoch
        let rootView = SelectionAndOCRPopupView(
            payload: payload,
            actions: matchingActions,
            aiRoutes: aiRoutes,
            aiOperations: aiOperations,
            wordCountBadge: (stats?.isWorthInlineBadge == true) ? stats?.compactBadgeLabel : nil,
            statsSummary: stats?.compactBadgeLabel,
            showKeyboardHints: enableKeyboardNavigation,
            keyboardNavState: capsuleKeyNavState,
            settings: settings,
            onUpdateOCRText: { [weak self] edited in
                self?.currentTransientPayload?.text = edited
                self?.currentPrecomputedStatistics = nil
                self?.recentCaptures.updateText(for: payload.id, newText: edited)
            },
            onSwitchOCRToImageMode: { [weak self] in
                guard let self,
                      let current = self.currentTransientPayload,
                      let fallbackURL = current.fallbackImageURL,
                      let img = self.recentCaptures.loadNSImage(at: fallbackURL) else { return }
                self.dismissSelectionPanel()
                let imgPayload = CapturePayload(
                    source: .brushLasso,
                    imageURL: fallbackURL,
                    imageSize: current.fallbackImageSize ?? img.size,
                    isEditable: false,
                    sourceBundleID: current.sourceBundleID,
                    sourceAppName: current.sourceAppName,
                    anchorRectOnScreen: current.anchorRectOnScreen,
                    screenFrame: current.screenFrame
                )
                self.pushTopImageCard(payload: imgPayload, nsImage: img)
            },
            onRequestPanelKeyFocus: { [weak self, weak panel] in
                guard self?.presentationEpoch == ownEpoch else { return }
                panel?.makeKeyAndOrderFront(nil)
            },
            onRequestPanelResize: { [weak self, weak panel] in
                DispatchQueue.main.async {
                    guard self?.presentationEpoch == ownEpoch, let panel, let content = panel.contentView else { return }
                    content.layoutSubtreeIfNeeded()
                    let newSize = content.fittingSize
                    var frame = panel.frame
                    // Keep the edge closest to the selected text pinned based on ACTUAL final placement!
                    if place.isAbove {
                        let oldMinY = frame.minY
                        frame.size = newSize
                        frame.origin.y = oldMinY
                    } else {
                        let oldMaxY = frame.maxY
                        frame.size = newSize
                        frame.origin.y = oldMaxY - newSize.height
                    }
                    // Clamp cleanly within visible screen bounds
                    frame.origin.x = min(max(frame.origin.x, visible.minX + 8), max(visible.minX + 8, visible.maxX - frame.width - 8))
                    frame.origin.y = min(max(frame.origin.y, visible.minY + 8), max(visible.minY + 8, visible.maxY - frame.height - 8))
                    panel.setFrame(frame, display: true)
                }
            },
            onTriggerAction: { [weak self] action in
                guard let self, let active = self.currentTransientPayload else { return }
                self.executeAction(action, on: active, isFromPersistentImageCard: false)
            },
            onTriggerAIRoute: { [weak self] route in
                guard let self, let active = self.currentTransientPayload else { return }
                self.closeBar(pressedFor: active)
                self.sendToAI(route, about: active)
            },
            onTriggerSearchEngine: { [weak self] engine in
                guard let self, let active = self.currentTransientPayload else { return }
                self.closeBar(pressedFor: active)
                self.executeSearch(with: engine, on: active)
            },
            onTriggerNoteTarget: { [weak self] target in
                guard let self, let active = self.currentTransientPayload else { return }
                self.closeBar(pressedFor: active)
                self.executeSaveToNote(target: target, on: active)
            },
            onTriggerTextTransform: { [weak self] op in
                guard let self, let active = self.currentTransientPayload else { return }
                self.closeBar(pressedFor: active)
                self.executeTextTransform(op, on: active)
            },
            onCopyWordCountStats: { [weak self] in
                guard let self, let text = self.currentTransientPayload?.text else { return }
                if let cached = self.currentPrecomputedStatistics {
                    let report = cached.detailedReport
                    let pb = NSPasteboard.general
                    pb.clearContents()
                    pb.setString(report, forType: .string)
                    ToastHUDController.shared.show(message: report, symbol: "number.circle.fill", duration: 3.0)
                } else {
                    Task { @MainActor in
                        let report = await Task.detached(priority: .userInitiated) {
                            TextStatistics(text: text).detailedReport
                        }.value
                        let pb = NSPasteboard.general
                        pb.clearContents()
                        pb.setString(report, forType: .string)
                        ToastHUDController.shared.show(message: report, symbol: "number.circle.fill", duration: 3.0)
                    }
                }
            },
            onDisableForSourceApp: { [weak self, weak panel] option in
                guard let self else { return }
                if let panel, [.resetPlace, .usePlaceEverywhere].contains(option) {
                    self.changeBarPlace(option, panel: panel, anchor: payload.anchorRectOnScreen, visible: visible, place: place)
                    return
                }
                self.closeBar(pressedFor: self.currentTransientPayload ?? payload)
                if option == .openSettings {
                    SettingsWindowController.shared.open()
                    return
                }
                let summon = self.settings.shortcutDisplay(for: .keyboardSummon)
                if option == .pause15Minutes {
                    self.settings.pauseSelection(minutes: 15)
                    ToastHUDController.shared.show(
                        message: L(
                            "Auto-popup paused for 15 minutes; \(summon) still summons (resume anytime from menu bar)",
                            "自动弹出已暂停 15 分钟，\(summon) 仍可唤起（菜单栏可提前恢复）"
                        ),
                        symbol: "pause.circle",
                        duration: 3.2
                    )
                    return
                }
                if case .toggleWebsite(let host) = option {
                    let quiet = !self.settings.isWebsiteQuiet(host)
                    self.settings.setWebsiteQuiet(quiet, host: host)
                    ToastHUDController.shared.show(
                        message: quiet
                            ? L("Auto-popup disabled on \(host); press \(summon) to summon, and resume from its ••• menu", "已在 \(host) 停用自动弹出，按 \(summon) 仍可唤起，在 ••• 菜单里可恢复")
                            : L("Auto-popup resumed on \(host)", "已在 \(host) 恢复自动弹出"),
                        symbol: quiet ? "hand.raised.slash" : "globe",
                        duration: 3.2
                    )
                    return
                }
                guard let bundleID = payload.sourceBundleID, !bundleID.isEmpty else { return }
                let appName = payload.sourceAppName ?? bundleID
                self.settings.setShortcutOnly(true, bundleID: bundleID, appName: appName)
                ToastHUDController.shared.show(
                    message: L(
                        "Auto-popup disabled in \"\(appName)\"; press \(summon) to summon (resume from menu bar)",
                        "已在「\(appName)」中停用自动弹出，按 \(summon) 仍可唤起（菜单栏可恢复）"
                    ),
                    symbol: "hand.raised.slash",
                    duration: 3.2
                )
            },
            onMoved: { [weak self, weak panel] start in
                guard let self, let panel, self.presentationEpoch == ownEpoch else { return }
                self.keepDraggedBar(panel, from: start, payload: payload, visible: visible, place: place)
            },
            onCopyBadge: { badge in
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(badge.output, forType: .string)
                let shown = badge.output.count > 120 ? badge.output.prefix(120) + "…" : badge.output
                ToastHUDController.shared.show(message: L("Copied: \(shown)", "已复制：\(shown)"))
            },
            onClose: { [weak self] in
                guard let self, self.presentationEpoch == ownEpoch else { return }
                self.dismissSelectionPanel()
            }
        )
        panel.onCloseRequest = { [weak self] in
            guard let self, self.presentationEpoch == ownEpoch else { return }
            self.dismissSelectionPanel()
        }

        let hosting = FirstMouseHostingView(rootView: rootView)
        hosting.layoutSubtreeIfNeeded()
        let size = hosting.fittingSize

        // Clear of the popup from its first frame: a bar that comes up and then jumps looks like two.
        var watch = watch
        let expected = place.frame(size: size, anchor: payload.anchorRectOnScreen, visible: visible, avoiding: popup.windows)
        let obstacles = watch.obstacles(popup, bar: BarPlacement.reach(of: expected), across: place.across(expected, anchor: payload.anchorRectOnScreen, visible: visible))
        let frame = place.frame(size: size, anchor: payload.anchorRectOnScreen, visible: visible, avoiding: obstacles)
        place.isAbove = frame.midY > payload.anchorRectOnScreen.midY
        if isSelection { barSize = size }
        panel.setFrame(frame, display: true)
        panel.contentView = hosting
        // Same as the image card: above the brush overlay while the recognised stroke can still be refined there,
        // and touching the card ends that phase so its menus/popovers are not hidden behind the overlay.
        panel.level = brushController.isAdjustingCapture ? NSWindow.Level(NSWindow.Level.screenSaver.rawValue + 1) : .popUpMenu
        panel.onMouseDown = { [weak self] in
            self?.barSlide.cancel()
            self?.brushController.finishAdjusting()
        }
        if enableKeyboardNavigation {
            // Make keyboard-summoned capsule key & consume navigation keystrokes locally so ZERO keys leak to the source document!
            panel.makeKeyAndOrderFront(nil)
            installCapsuleKeyboardMonitor()
        } else {
            panel.orderFrontRegardless()
        }
        self.selectionPanel = panel
        if isSelection { keepBarClear(panel, payload: payload, visible: visible, place: place, watch: watch) }
        startAIRecognition(payload: payload, analysis: analysis, shown: matchingActions)
        runBadges(for: payload, analysis: analysis, on: panel, visible: visible)
    }

    // MARK: - Badges of Plugins

    /// The plugins that say something about this selection by themselves. Two at most, so the bar stays short; one made for
    /// this kind of text comes before one for any text.
    func badgePlugins(for payload: CapturePayload, analysis: SmartContentAnalysis) -> [PluginDefinition] {
        // The bar of a recognised text is in a card, which has no room for them.
        guard payload.primaryKind == .text, payload.source != .brushOCR else { return [] }
        let fitting = pluginStore.plugins.filter {
            $0.outputHandling == .badge && !settings.disabledActionIDs.contains($0.actionID) && (payload.isEditable || !$0.requiresEditable)
                && $0.belongs(inApp: payload.sourceBundleID) && $0.matches(payload.text, analysis: analysis)
        }
        return Array((fitting.filter(\.isContentSpecific) + fitting.filter { !$0.isContentSpecific }).prefix(2))
    }

    /// The bar never waits for them, and one that fails says nothing: the user did not ask. Its test in Settings shows why.
    private func runBadges(for payload: CapturePayload, analysis: SmartContentAnalysis, on panel: NSPanel, visible: CGRect) {
        let chosen = badgePlugins(for: payload, analysis: analysis), state = capsuleKeyNavState
        badgeRuns = chosen.map { plugin in
            let inputs = pluginStore.inputs(for: plugin)
            return Task { [weak self, weak panel] in
                guard let output = try? await PluginRunner.run(plugin, payload: payload, inputs: inputs), !Task.isCancelled,
                      let self, let panel, let badge = PluginBadge(plugin, output: output.text) else { return }
                // At the edge of the screen the bar has to move to make room, which it never does under the pointer.
                guard panel.frame.maxX + badge.width <= visible.maxX || !self.isBarInUse(panel) else { return }
                state.badges = chosen.compactMap { one in one.id == plugin.id ? badge : state.badges.first { $0.id == one.actionID } }
            }
        }
    }

    // MARK: - Place of the Bar

    private static func visibleFrame(for payload: CapturePayload) -> CGRect {
        (AXService.screenContaining(appKitPoint: payload.anchorRectOnScreen.centre) ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? payload.screenFrame
    }

    /// Where the bar belongs for a selection there: where the user put it, else above, or below where that was in the way.
    private func barPlace(for places: [String]) -> CapsulePlace {
        let (key, placement) = settings.barPlacement(for: places)
        let place = CapsulePlace()
        place.isFixed = key != nil && key != AppSettings.everywhere
        place.placement = placement
        if !place.isFixed, let below = places.first.flatMap({ freeSides[$0] }), below != placement.isBelow {
            place.placement = BarPlacement(isBelow: below, shift: placement.shift)
        }
        return place
    }

    /// The look before the bar is there. How large the bar will be is a guess, so what it finds is measured again then.
    private func firstPopupLook(_ payload: CapturePayload, host: String?) async -> PopupLook {
        guard payload.source == .mouseSelection || payload.source == .keyboardSelection, let pid = payload.originToken?.pid, pid != getpid() else { return PopupLook() }
        let anchor = payload.anchorRectOnScreen, visible = Self.visibleFrame(for: payload)
        let place = barPlace(for: [host.map { AppRule.websitePrefix + AppRule.normalizedHost($0) }, payload.sourceBundleID ?? payload.sourceAppName].compactMap { $0 })
        let windows = await popupWindows(pid, anchor.centre)
        let bar = place.frame(size: barSize, anchor: anchor, visible: visible, avoiding: windows)
        guard !(place.isFixed && (bar.midY < anchor.midY) == place.placement.isBelow) else { return PopupLook() }
        return PopupLook(windows: windows, controls: await controls(of: pid, around: anchor, in: [BarPlacement.reach(of: bar), place.across(bar, anchor: anchor, visible: visible)]))
    }

    private func controls(of pid: pid_t, around anchor: CGRect, in areas: [CGRect]) async -> PopupControls? {
        let epochBox = extractionEpochBox, epoch = epochBox.current
        return await popupControls(pid, anchor.centre, areas) { epochBox.current == epoch }
    }

    /// Moves the bar off an app's own selection popup that comes after it, when the page has drawn it. The user sees the bar
    /// move once at most; next time it starts there.
    private func keepBarClear(_ panel: FloatingTransientPanel, payload: CapturePayload, visible: CGRect, place: CapsulePlace, watch: PopupWatch) {
        // Where the user put it, it stays; if that is off the screen here, it is on the other side and has to look too.
        guard let pid = payload.originToken?.pid, pid != getpid(), !(place.isFixed && place.isAbove != place.placement.isBelow) else { return }
        let anchor = payload.anchorRectOnScreen, shown = ContinuousClock.now
        barWatch = Task { [weak self, weak panel] in
            var watch = watch
            for due in [60, 120, 190, 270, 370, 500, 700, 1000] {
                try? await Task.sleep(until: shown + .milliseconds(due), clock: .continuous)
                guard !Task.isCancelled, let self, let bar = panel?.frame else { return }
                let isFirst = !watch.hasLooked, across = place.across(bar, anchor: anchor, visible: visible)
                var look = PopupLook(windows: await self.popupWindows(pid, anchor.centre))
                if watch.readsControls {
                    look.controls = await self.controls(of: pid, around: anchor, in: [BarPlacement.reach(of: bar)] + (isFirst ? [across] : []))
                    if look.controls == nil { watch.gotNoAnswer() }
                }
                guard !Task.isCancelled, let panel else { return }
                let obstacles = watch.obstacles(look, bar: BarPlacement.reach(of: bar), across: across)
                guard BarPlacement.collides(panel.frame, with: obstacles) else { continue }
                let target = place.frame(size: panel.frame.size, anchor: anchor, visible: visible, avoiding: obstacles)
                let isAbove = target.midY > anchor.midY
                // Only what came after the bar is surely a popup. What was there first can be a toolbar of the page.
                if isAbove != place.isAbove, !isFirst || BarPlacement.collides(panel.frame, with: look.windows), let key = self.capsuleKeyNavState.places.first {
                    self.freeSides[key] = !isAbove
                }
                if self.isBarInUse(panel) { return } // never slide away from under the pointer
                place.isAbove = isAbove
                self.slideBar(panel, to: target.origin)
                return
            }
        }
    }

    /// For tests: as if no app had been in the way yet.
    func forgetFreeSides() { freeSides = [:] }

    private func isBarInUse(_ panel: NSPanel) -> Bool {
        let pointer = NSEvent.mouseLocation
        return panel.frame.contains(pointer) || ChannelHoverMenu.shared.contains(pointer) || NSEvent.pressedMouseButtons != 0 || RunLoop.main.currentMode == .eventTracking
    }

    private func slideBar(_ panel: NSPanel, to target: CGPoint) {
        ChannelHoverMenu.shared.hide()
        HoverTipController.shared.hide()
        barSlide.move(panel, to: target)
    }

    /// The user dragged the bar: from now on it comes up there in this app, or on this website.
    func keepDraggedBar(_ panel: NSPanel, from start: CGRect, payload: CapturePayload, visible: CGRect, place: CapsulePlace) {
        barWatch?.cancel()
        place.placement = place.placement.dragged(from: start, to: panel.frame, anchor: payload.anchorRectOnScreen)
        place.isFixed = true
        moveBar(panel, anchor: payload.anchorRectOnScreen, visible: visible, place: place)
        guard let key = capsuleKeyNavState.places.first else { return }
        let isFirst = settings.barPlacements[key] == nil
        settings.barPlacements[key] = place.placement
        freeSides[key] = nil
        guard isFirst else { return }
        let name = capsuleKeyNavState.sourceWebsite?.host ?? payload.sourceAppName ?? key
        ToastHUDController.shared.show(
            message: L("The bar will show here in \"\(name)\"; reset it from its ••• menu", "以后在「\(name)」里就显示在这个位置，可在 ••• 菜单恢复"),
            symbol: "pin", duration: 3.2
        )
    }

    private func changeBarPlace(_ option: CapsuleQuietOption, panel: NSPanel, anchor: CGRect, visible: CGRect, place: CapsulePlace) {
        let places = capsuleKeyNavState.places
        if option == .usePlaceEverywhere {
            settings.barPlacements = [AppSettings.everywhere: settings.barPlacement(for: places).placement]
            freeSides = [:]
            ToastHUDController.shared.show(message: L("The bar now shows here in every app", "所有 App 都会用这个位置"), symbol: "pin")
        } else if let key = settings.barPlacement(for: places).key {
            settings.barPlacements[key] = nil
            places.forEach { freeSides[$0] = nil }
        }
        let next = barPlace(for: places)
        place.placement = next.placement
        place.isFixed = next.isFixed
        moveBar(panel, anchor: anchor, visible: visible, place: place)
    }

    private func moveBar(_ panel: NSPanel, anchor: CGRect, visible: CGRect, place: CapsulePlace) {
        let frame = place.frame(size: panel.frame.size, anchor: anchor, visible: visible)
        place.isAbove = frame.midY > anchor.midY
        slideBar(panel, to: frame.origin)
    }

    private func installCapsuleKeyboardMonitor() {
        removeCapsuleKeyboardMonitor()
        inputMonitor.suppressKeyDownDismiss = true
        capsuleKeyboardMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return self.handleCapsuleKeyboardNavigation(event) ? nil : event
        }
    }

    private func removeCapsuleKeyboardMonitor() {
        inputMonitor.suppressKeyDownDismiss = false
        if let mon = capsuleKeyboardMonitor {
            NSEvent.removeMonitor(mon)
            capsuleKeyboardMonitor = nil
        }
    }

    /// Returns `true` when keystroke was consumed by capsule navigation (preventing leakage into source document!).
    private func handleCapsuleKeyboardNavigation(_ event: NSEvent) -> Bool {
        guard selectionPanel != nil, let payload = currentTransientPayload else {
            removeCapsuleKeyboardMonitor()
            return false
        }
        if handleCapsuleFilterKey(event, payload: payload) {
            return true
        }
        if event.keyCode == 53 { // Escape always dismisses even if primary actions list is empty!
            dismissSelectionPanel()
            return true
        }
        guard !currentPrimaryActions.isEmpty else { return false }
        if event.keyCode == 123 { // Left arrow
            let cur = capsuleKeyNavState.highlightedIndex ?? 0
            capsuleKeyNavState.highlightedIndex = (cur - 1 + currentPrimaryActions.count) % currentPrimaryActions.count
            return true
        }
        if event.keyCode == 124 { // Right arrow
            let cur = capsuleKeyNavState.highlightedIndex ?? 0
            capsuleKeyNavState.highlightedIndex = (cur + 1) % currentPrimaryActions.count
            return true
        }
        if event.keyCode == 36 || event.keyCode == 76 { // Return / Enter
            let idx = capsuleKeyNavState.highlightedIndex ?? 0
            if idx >= 0 && idx < currentPrimaryActions.count {
                executeAction(currentPrimaryActions[idx], on: payload, isFromPersistentImageCard: false)
            }
            return true
        }
        if event.modifierFlags.intersection([.command, .option, .control]).isEmpty,
           let ch = event.charactersIgnoringModifiers,
           let num = Int(ch),
           num >= 1 && num <= min(9, currentPrimaryActions.count) {
            executeAction(currentPrimaryActions[num - 1], on: payload, isFromPersistentImageCard: false)
            return true
        }
        return false
    }

    /// Raycast-style instant filter over ALL actions: a letter or `/` starts it, ↑↓ move, ↩ runs, Esc / ⌫ on empty leave it.
    private func handleCapsuleFilterKey(_ event: NSEvent, payload: CapturePayload) -> Bool {
        let nav = capsuleKeyNavState
        let plainKey = event.modifierFlags.intersection([.command, .control, .option]).isEmpty
        guard let query = nav.filterQuery else {
            guard plainKey, let ch = event.charactersIgnoringModifiers, ch == "/" || ch.first?.isLetter == true else {
                return false
            }
            nav.filterQuery = ch == "/" ? "" : ch
            nav.filterIndex = 0
            return true
        }
        let results = nav.filteredActions
        switch event.keyCode {
        case 53: // Esc
            nav.filterQuery = nil
        case 51: // Delete
            nav.filterQuery = query.isEmpty ? nil : String(query.dropLast())
            nav.filterIndex = 0
        case 125: // Down
            nav.filterIndex = min(nav.filterIndex + 1, max(0, results.count - 1))
        case 126: // Up
            nav.filterIndex = max(0, nav.filterIndex - 1)
        case 36, 76: // Return
            if results.indices.contains(nav.filterIndex) {
                nav.pulse.press(BarPulse.more)
                executeAction(results[nav.filterIndex], on: payload, isFromPersistentImageCard: false)
            }
        default:
            if plainKey, let ch = event.characters, !ch.isEmpty,
               ch.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) {
                nav.filterQuery = query + ch
                nav.filterIndex = 0
            }
        }
        return true
    }

    // MARK: - Navigable Persistent Top Image Stack (Closes strictly on ✕)

    private static let maxTopImageCards = 30

    private func pushTopImageCard(payload: CapturePayload, nsImage: NSImage) {
        topImageStack.removeAll(where: { $0.id == payload.id })
        topImageStack.append(payload)
        // Cards only hold a payload (the PNG loads when shown), so the stack can be long; past the cap the oldest
        // card leaves, and the user is told where it went instead of it silently vanishing.
        if topImageStack.count > Self.maxTopImageCards {
            topImageStack.removeFirst()
            ToastHUDController.shared.show(
                message: L(
                    "Screenshot stack reached \(Self.maxTopImageCards) cards; oldest moved to History (\(settings.shortcutDisplay(for: .showHistory)))",
                    "截图卡已满 \(Self.maxTopImageCards) 张，最早一张已收进历史记录（\(settings.shortcutDisplay(for: .showHistory)) 查看）"
                ),
                symbol: "clock.arrow.circlepath",
                duration: 3.2
            )
        }
        activeTopImageIndex = topImageStack.count - 1
        syncTopCardActiveURLs()
        renderActiveTopImageCard(preferredImage: nsImage)
    }

    private func navigateTopImageStack(delta: Int) {
        let next = activeTopImageIndex + delta
        guard next >= 0 && next < topImageStack.count else { return }
        activeTopImageIndex = next
        renderActiveTopImageCard(preferredImage: nil)
    }

    private func renderActiveTopImageCard(preferredImage: NSImage?) {
        guard activeTopImageIndex >= 0 && activeTopImageIndex < topImageStack.count else {
            closeTopImageCardExplicitly()
            return
        }
        let payload = topImageStack[activeTopImageIndex]
        if let editor = annotationPanel, payload.id == annotatingID {
            // Its card would let the original out while it is being covered.
            topImagePanel?.orderOut(nil)
            editor.makeKeyAndOrderFront(nil)
            return
        }
        guard let url = payload.imageURL,
              let nsImage = preferredImage ?? recentCaptures.loadNSImage(at: url) else {
            closeCurrentTopImageCardItem()
            return
        }

        let existingPanel = topImagePanel
        let matchingActions = buildOrderedActions(for: payload, analysis: SmartContentAnalysis())
        let aiRoutes = buildAIRouteMenuItems(for: payload)

        let panel = existingPanel ?? FloatingPersistentPanel(contentRect: CGRect(x: 0, y: 0, width: 340, height: 240))
        panel.onCloseRequest = { [weak self, weak panel] in // ⌘W = the card's ✕: closes the image on top of the stack
            guard let self, self.topImagePanel === panel else { return }
            self.closeCurrentTopImageCardItem()
        }
        let rootView = TopImageFloatingCardView(
            payload: payload,
            nsImage: nsImage,
            stackIndex: activeTopImageIndex,
            stackCount: topImageStack.count,
            actions: matchingActions,
            aiRoutes: aiRoutes,
            aiOperations: buildAIOperationMenu(for: payload, analysis: SmartContentAnalysis()),
            settings: settings,
            onNavigateStack: { [weak self] delta in
                self?.navigateTopImageStack(delta: delta)
            },
            onPinToDesktop: { [weak self, weak panel] in
                guard let self, let imgURL = payload.imageURL else { return }
                let pt = panel.map { CGPoint(x: $0.frame.minX, y: $0.frame.minY) }
                PinnedImageManager.shared.pinImage(at: imgURL, initialScreenPoint: pt)
                self.closeCurrentTopImageCardItem()
            },
            onExplicitClose: { [weak self] in
                self?.closeCurrentTopImageCardItem()
            },
            onAnnotate: { [weak self] detected in
                self?.openAnnotationEditor(for: payload, image: nsImage, detected: detected)
            },
            onTriggerAction: { [weak self] action in
                guard let self,
                      self.activeTopImageIndex >= 0,
                      self.activeTopImageIndex < self.topImageStack.count else { return }
                self.executeAction(action, on: self.topImageStack[self.activeTopImageIndex], isFromPersistentImageCard: true)
            },
            onTriggerAIRoute: { [weak self] route in
                guard let self,
                      self.activeTopImageIndex >= 0,
                      self.activeTopImageIndex < self.topImageStack.count else { return }
                let active = self.topImageStack[self.activeTopImageIndex]
                self.sendToAI(route, about: active)
            },
            onTriggerNoteTarget: { [weak self] target in
                guard let self,
                      self.activeTopImageIndex >= 0,
                      self.activeTopImageIndex < self.topImageStack.count else { return }
                self.executeSaveToNote(target: target, on: self.topImageStack[self.activeTopImageIndex])
            }
        )

        let hosting = FirstMouseHostingView(rootView: rootView)
        hosting.layoutSubtreeIfNeeded()
        let size = hosting.fittingSize

        let strokeCenter = CGPoint(x: payload.anchorRectOnScreen.midX, y: payload.anchorRectOnScreen.midY)
        let screen = AXService.screenContaining(appKitPoint: strokeCenter) ?? NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? payload.screenFrame

        var origin: CGPoint
        switch settings.imageCardAnchor {
        case .topCenter:
            origin = CGPoint(
                x: visible.midX - size.width * 0.5,
                y: visible.maxY - size.height - 10
            )
        case .bottomLeft:
            origin = CGPoint(x: visible.minX + 16, y: visible.minY + 16)
        case .bottomRight:
            origin = CGPoint(x: visible.maxX - size.width - 16, y: visible.minY + 16)
        case .followSelection:
            let x = min(max(payload.anchorRectOnScreen.midX - size.width * 0.5, visible.minX + 10), visible.maxX - size.width - 10)
            var y = payload.anchorRectOnScreen.maxY + 8
            if y + size.height > visible.maxY - 8 {
                y = max(visible.minY + 10, payload.anchorRectOnScreen.minY - size.height - 8)
            }
            origin = CGPoint(x: x, y: y)
        }
        if let existingPanel, existingPanel.isVisible { // re-render (stack nav, redaction) keeps where the user dragged it
            origin = CGPoint(x: existingPanel.frame.minX, y: existingPanel.frame.maxY - size.height)
        }

        panel.replaceContent(with: hosting, frame: CGRect(origin: origin, size: size))
        // While the brush overlay (.screenSaver) still lets the user adjust the selection, the card must sit above it;
        // touching the card ends that phase so its menus/popovers (lower levels) are not hidden behind the overlay.
        panel.level = brushController.isAdjustingCapture ? NSWindow.Level(NSWindow.Level.screenSaver.rawValue + 1) : .floating
        panel.onMouseDown = { [weak self] in self?.brushController.finishAdjusting() }
        panel.orderFrontRegardless()
        self.topImagePanel = panel
    }

    // MARK: - Screenshot Annotation

    func openAnnotationEditor(for payload: CapturePayload, image: NSImage, detected: [DetectedSensitiveRegion]?) {
        if let annotationPanel {
            annotationPanel.makeKeyAndOrderFront(nil)
            ToastHUDController.shared.show(message: L("Finish the screenshot you are annotating first", "请先完成正在标注的截图"), symbol: "pencil")
            return
        }
        guard let url = payload.imageURL else { return }
        let model = ImageAnnotationEditorModel(image: image, detected: detected) { [weak self] rendered, copies in
            self?.closeAnnotationEditor(payload, original: image, rendered: rendered, copies: copies) ?? false
        }
        let screen = (topImagePanel?.screen ?? AXService.screenContaining(appKitPoint: NSEvent.mouseLocation)) ?? NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? payload.screenFrame, scale = screen?.backingScaleFactor ?? 2
        // As large as on the screen, small captures up to twice that, and everything within the screen.
        let natural = CGSize(width: max(model.pixelSize.width / scale, 1), height: max(model.pixelSize.height / scale, 1))
        let zoom = min(visible.width * 0.9 / natural.width, (visible.height * 0.92 - 130) / natural.height, max(1, min(2, 560 / natural.width)))
        let panel = FloatingTransientPanel(contentRect: .zero)
        panel.isMovableByWindowBackground = false // drags draw; the strip on top moves it
        panel.onCloseRequest = { [weak model] in model?.cancel() }
        panel.onKeyDown = { [weak model, weak panel] event in
            if (panel?.firstResponder as? NSTextView)?.hasMarkedText() == true { return false }
            return model?.handleKey(event) ?? false
        }
        let hosting = FirstMouseHostingView(rootView: ImageAnnotationEditorView(
            model: model, settings: settings, imageSize: CGSize(width: natural.width * zoom, height: natural.height * zoom)
        ))
        hosting.layoutSubtreeIfNeeded()
        let size = hosting.fittingSize
        panel.contentView = hosting
        panel.setFrame(CGRect(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2, width: size.width, height: size.height), display: true)

        recentCaptures.redactionEditingURL = url
        annotatingID = payload.id
        annotationPanel = panel
        topImagePanel?.orderOut(nil)
        panel.makeKeyAndOrderFront(nil)
    }

    /// `rendered` nil: nothing was changed. False when the new picture could not be saved: the original stays locked.
    private func closeAnnotationEditor(_ payload: CapturePayload, original: NSImage, rendered: CGImage?, copies: Bool) -> Bool {
        var payload = payload, image = original
        if let rendered {
            guard let newURL = replaceImage(of: payload, with: rendered), let new = recentCaptures.loadNSImage(at: newURL) else { return false }
            payload.imageURL = newURL
            image = new
        }
        recentCaptures.redactionEditingURL = nil
        annotatingID = nil
        annotationPanel?.orderOut(nil)
        annotationPanel = nil
        if let index = topImageStack.firstIndex(where: { $0.id == payload.id }) {
            activeTopImageIndex = index
            renderActiveTopImageCard(preferredImage: image)
        }
        if copies, let copy = ActionDescriptor.standardBuiltinActions.first(where: { $0.id == "builtin.copy_image" }) {
            executeAction(copy, on: payload, isFromPersistentImageCard: true)
        } else if rendered != nil {
            ToastHUDController.shared.show(message: L("Annotations saved", "标注已保存"), symbol: "checkmark.circle.fill")
        }
        return true
    }

    /// Saves the edited picture and puts it in place of the original everywhere: cards, pins and history.
    private func replaceImage(of payload: CapturePayload, with cgImage: CGImage) -> URL? {
        guard let newURL = recentCaptures.saveCGImage(cgImage, prefix: "redacted") else { return nil }
        // Drop the pre-redaction QR payload now (a masked code must never keep it) and re-scan the redacted
        // image off the main thread: the Vision helper can take seconds and would freeze every panel.
        Task { @MainActor [weak self] in
            let qr = await Task.detached(priority: .userInitiated) { VisionOCRService.detectQRCode(in: cgImage) }.value
            if let qr { self?.applyLateQRCode(qr, forImageAt: newURL) }
        }
        // Invalidate any in-flight pre-redaction OCR job & pending detached analysis!
        ocrExtractGenerationID &+= 1
        activeSmartAnalysisTask?.cancel()
        activeSmartAnalysisTask = nil
        for idx in topImageStack.indices where topImageStack[idx].id == payload.id || topImageStack[idx].imageURL == payload.imageURL {
            topImageStack[idx].imageURL = newURL
            topImageStack[idx].detectedQRCode = nil
        }
        if let oldURL = payload.imageURL { PinnedImageManager.shared.replaceImage(at: oldURL, with: newURL) }
        // Replace unredacted image & QR in recent history and purge unreferenced original temp PNG immediately!
        recentCaptures.replaceImageAfterRedaction(for: payload.id, oldImageURL: payload.imageURL, newImageURL: newURL, newDetectedQRCode: nil)
        syncTopCardActiveURLs()
        return newURL
    }

    /// A QR code that came back after its screenshot card was shown: add the QR action without moving the card
    /// or discarding marks the user is placing.
    private func applyLateQRCode(_ qr: String, forImageAt url: URL) {
        var activeChanged = false
        for idx in topImageStack.indices where topImageStack[idx].imageURL == url {
            topImageStack[idx].detectedQRCode = qr
            if idx == activeTopImageIndex { activeChanged = true }
        }
        recentCaptures.setDetectedQRCode(qr, forImageAt: url)
        guard activeChanged, let panel = topImagePanel, panel.isVisible else { return }
        let topLeft = CGPoint(x: panel.frame.minX, y: panel.frame.maxY)
        renderActiveTopImageCard(preferredImage: nil)
        topImagePanel?.setFrameTopLeftPoint(topLeft)
    }

    /// The brush screenshot selection was resized: swap the card's (and history's) image for the new crop.
    private func replaceTopImageCardCapture(id: UUID, with new: CapturePayload, image: NSImage?) {
        guard let idx = topImageStack.firstIndex(where: { $0.id == id }),
              let newURL = new.imageURL,
              let nsImage = image ?? recentCaptures.loadNSImage(at: newURL) else {
            if let url = new.imageURL { try? FileManager.default.removeItem(at: url) }
            return
        }
        let oldURL = topImageStack[idx].imageURL
        topImageStack[idx].imageURL = newURL
        topImageStack[idx].imageSize = new.imageSize
        topImageStack[idx].detectedQRCode = new.detectedQRCode
        topImageStack[idx].anchorRectOnScreen = new.anchorRectOnScreen
        syncTopCardActiveURLs()
        recentCaptures.replaceImageAfterRedaction(for: id, oldImageURL: oldURL, newImageURL: newURL, newDetectedQRCode: new.detectedQRCode, newImageSize: new.imageSize)
        if idx == activeTopImageIndex {
            renderActiveTopImageCard(preferredImage: nsImage)
        }
    }

    private func closeCurrentTopImageCardItem() {
        guard activeTopImageIndex >= 0 && activeTopImageIndex < topImageStack.count else {
            closeTopImageCardExplicitly()
            return
        }
        topImageStack.remove(at: activeTopImageIndex)
        syncTopCardActiveURLs()
        if topImageStack.isEmpty {
            closeTopImageCardExplicitly()
        } else {
            activeTopImageIndex = min(activeTopImageIndex, topImageStack.count - 1)
            renderActiveTopImageCard(preferredImage: nil)
        }
    }

    public func closeTopImageCardExplicitly() {
        topImageStack.removeAll()
        activeTopImageIndex = 0
        topImagePanel?.orderOut(nil)
        topImagePanel = nil
        syncTopCardActiveURLs()
    }

    private func syncTopCardActiveURLs() {
        let urls = Set(topImageStack.compactMap(\.imageURL))
        recentCaptures.setActiveTopCardImageURLs(urls)
    }

    public func dismissSelectionPanel() { dismissSelectionPanel(after: 0) }

    private func dismissSelectionPanel(after delay: Double) {
        barWatch?.cancel()
        barSlide.cancel()
        activeAIRecognitionTask?.cancel()
        activeAIRecognitionTask = nil
        badgeRuns.forEach { $0.cancel() }
        badgeRuns = []
        removeCapsuleKeyboardMonitor()
        lookupPanel?.orderOut(nil)
        lookupPanel = nil
        selectionPanel?.orderOutReleasingContent(after: delay)
        selectionPanel = nil
        currentTransientPayload = nil
        currentPrecomputedStatistics = nil
        currentPrimaryActions.removeAll()
    }

    // MARK: - Answer to a Click

    /// Closes the bar because one of its buttons was pressed. It is gone at once for everybody else, as always, but its
    /// picture shows which button that was.
    private func closeBar(pressedFor payload: CapturePayload) {
        guard selectionPanel != nil, currentTransientPayload?.id == payload.id else { return dismissSelectionPanel() }
        pressedBar = (payload.id, capsuleKeyNavState.pulse)
        capsuleKeyNavState.pulse.play()
        dismissSelectionPanel(after: BarPulse.glance)
    }

    /// Something was begun that ends in `succeed` or in an error: the bar stays a moment longer for the answer.
    private func awaitSuccess(of payload: CapturePayload) {
        if let pressedBar, pressedBar.payload == payload.id { pressedBar.pulse.wait() }
    }

    /// Says that an action went well: with a tick on the button that was pressed while the bar can still be seen, else with
    /// a message. `tellsMore`: the message holds what a tick cannot say, such as the result, and is shown in any case.
    private func succeed(_ payload: CapturePayload, _ message: String?, symbol: String = "checkmark.circle.fill", duration: TimeInterval = 2.4, tellsMore: Bool = false) {
        let isTicked = pressedBar?.payload == payload.id && pressedBar?.pulse.tick() == true
        if let message, tellsMore || !isTicked { ToastHUDController.shared.show(message: message, symbol: symbol, duration: duration) }
    }

    public func dismissStreamingPanel() {
        activeStreamingVM?.stopStreaming()
        activeStreamingVM = nil
        lastStreamingAnchorPayload = nil
        streamingPanel?.orderOut(nil)
        streamingPanel = nil
    }

    public func dismissTranslationPanel() {
        dismissReplaceStrip()
        activeTranslationVM?.cancel()
        activeTranslationVM = nil
        lastTranslationAnchorPayload = nil
        translationPanel?.orderOut(nil)
        translationPanel = nil
    }

    /// Stops whatever is about to write into the selection: a translation left running would still do so, unseen.
    private func cancelReplacement() {
        if replaceStripPanel != nil, rewriteSession == nil { dismissTranslationPanel() } else { dismissReplaceStrip() }
    }

    private func dismissReplaceStrip() {
        rewriteSession?.stopStreaming()
        rewriteSession = nil
        replaceStripPanel?.orderOut(nil)
        replaceStripPanel = nil
    }

    // MARK: - Action Filtering, Smart Semantic Injection & Ordering

    public func buildAllConfigurableActions(using targetSettings: AppSettings? = nil) -> [ActionDescriptor] {
        let s = targetSettings ?? settings
        var list = ActionDescriptor.standardBuiltinActions
        for prompt in s.promptActions {
            list.append(ActionDescriptor(
                id: prompt.id,
                title: prompt.title,
                icon: .sfSymbol(prompt.symbolName),
                category: .aiPrompt,
                supportedKinds: Set(prompt.supportedKinds)
            ))
        }
        for plugin in pluginStore.plugins where plugin.outputHandling != .badge { // it has no button
            list.append(plugin.toActionDescriptor())
        }
        for folder in s.actionFolders {
            list.append(ActionDescriptor(
                id: folder.id,
                title: folder.title,
                icon: .sfSymbol(folder.symbol),
                category: .folder,
                supportedKinds: [.text, .image],
                hasSubmenu: true
            ))
        }
        if !s.actionIcons.isEmpty {
            for i in list.indices { if let icon = s.actionIcons[list[i].id] { list[i].icon = ActionIcon.parse(icon) } }
        }
        return sortActionsByUserOrder(list, using: s)
    }

    /// 3-Principle Local Smart Contextual Action Bar Builder (100% On-Device, Zero AI Latency on Selection!):
    /// 1) High-frequency core buttons (like Copy) keep rock-solid stable positions (`0 ..< stableCoreCount`).
    /// 2) Reserves 1 dedicated Smart Slot right after the stable core buttons for the single highest-value contextual action.
    /// 3) Controls the primary bar to 5-6 buttons by default (`settings.maxPrimaryActions == 6`) while strictly respecting `actionOrder`.
    /// Unified smart-slot precedence: deterministic local semantics (incl. plugin `regex:`) > AI recognition (`aiPicks`)
    /// > soft local heuristics > the user's usage habits > the user's order. `aiPicks` arrive after the capsule is shown.
    public func buildOrderedActions(
        for payload: CapturePayload,
        analysis: SmartContentAnalysis? = nil,
        using targetSettings: AppSettings? = nil,
        aiPicks: [String] = []
    ) -> [ActionDescriptor] {
        let s = targetSettings ?? settings
        let smart = analysis ?? SmartContentDetector.analyze(text: payload.text, preferences: s.smartDetection)
        let appCategory = SourceAppCategory.classify(bundleID: payload.sourceBundleID)

        let eligible = eligibleActions(for: payload, analysis: smart, using: s)
        let eligibleByID = Dictionary(eligible.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }) // an imported duplicate ID must not trap

        var primaryEligible: [ActionDescriptor] = []
        var overflowPrompts: [ActionDescriptor] = []
        for action in eligible {
            if action.category == .aiPrompt,
               let promptCfg = s.promptActions.first(where: { $0.id == action.id }),
               !promptCfg.pinToPrimaryBar {
                overflowPrompts.append(action)
            } else {
                primaryEligible.append(action)
            }
        }

        // Build scored local contextual candidates combining Content Semantics + Source App + Editability + Language + Usage
        struct ScoredCandidate {
            let action: ActionDescriptor
            let score: Int
        }
        var candidates: [ScoredCandidate] = []

        if payload.primaryKind == .text {
            if PluginParser.looksLikePluginSnippet(payload.text) {
                candidates.append(ScoredCandidate(
                    action: ActionDescriptor(
                        id: "special.install_plugin",
                        title: L("Install Plugin", "安装此插件"),
                        icon: .sfSymbol("plus.circle.fill"),
                        category: .builtin,
                        supportedKinds: [.text],
                        isContextualSpecial: true
                    ),
                    score: 100
                ))
            }
            if let color = smart.color {
                candidates.append(ScoredCandidate(
                    action: ActionDescriptor(
                        id: "special.color",
                        title: color.hexString,
                        icon: .sfSymbol("paintpalette"),
                        category: .builtin,
                        supportedKinds: [.text],
                        isContextualSpecial: true,
                        hasSubmenu: true,
                        swatchColorHex: color.hexString
                    ),
                    score: appCategory == .designOrMedia ? 99 : 98
                ))
            }
            if let mathRes = smart.mathFormattedResult {
                candidates.append(ScoredCandidate(
                    action: ActionDescriptor(
                        id: "special.math",
                        title: "= \(mathRes)",
                        icon: .sfSymbol("equal.square"),
                        category: .builtin,
                        supportedKinds: [.text],
                        isContextualSpecial: true
                    ),
                    score: 97
                ))
            }
            if smart.url != nil {
                candidates.append(ScoredCandidate(
                    action: ActionDescriptor(
                        id: "special.open_url",
                        title: L("Open Link", "打开链接"),
                        icon: .sfSymbol("safari"),
                        category: .builtin,
                        supportedKinds: [.text],
                        isContextualSpecial: true
                    ),
                    score: 96
                ))
            }
            if !smart.links.isEmpty {
                candidates.append(ScoredCandidate(
                    action: ActionDescriptor(
                        id: "special.open_links",
                        title: L("Open \(smart.links.count) Links", "打开 \(smart.links.count) 个链接"),
                        icon: .sfSymbol("safari"),
                        category: .builtin,
                        supportedKinds: [.text],
                        isContextualSpecial: true
                    ),
                    score: 89
                ))
            }
            if smart.existingLocalFileURL != nil {
                // In Finder it is in sight already.
                let reveal = payload.sourceBundleID == "com.apple.finder" ? nil : ActionDescriptor(
                    id: "special.reveal_file",
                    title: L("Reveal in Finder", "在访达中显示"),
                    icon: .sfSymbol("folder"),
                    category: .builtin,
                    supportedKinds: [.text],
                    isContextualSpecial: true
                )
                let openers = FolderOpener.installed(cliTools: s.cliConfigs)
                let open = FolderOpener.action(
                    for: openers,
                    first: FolderOpener.preferred(in: openers, terminal: s.preferredTerminalBundleID),
                    isFolder: smart.isLocalFolder,
                    more: smart.isLocalFolder ? reveal : nil
                )
                if let reveal, !smart.isLocalFolder || open == nil { candidates.append(ScoredCandidate(action: reveal, score: 95)) }
                if let open { candidates.append(ScoredCandidate(action: open, score: 94)) }
            }
            if smart.decodedJWTMarkdown != nil {
                candidates.append(ScoredCandidate(
                    action: ActionDescriptor(
                        id: "special.decode_jwt",
                        title: L("Decode JWT", "解析 JWT"),
                        icon: .sfSymbol("key.horizontal"),
                        category: .builtin,
                        supportedKinds: [.text],
                        isContextualSpecial: true
                    ),
                    score: 94
                ))
            }
            if smart.prettyJSON != nil {
                candidates.append(ScoredCandidate(
                    action: ActionDescriptor(
                        id: "special.format_json",
                        title: L("Format JSON", "格式化 JSON"),
                        icon: .sfSymbol("curlybraces"),
                        category: .builtin,
                        supportedKinds: [.text],
                        isContextualSpecial: true
                    ),
                    score: 93
                ))
            }
            if let tsText = smart.timestampFormatted {
                candidates.append(ScoredCandidate(
                    action: ActionDescriptor(
                        id: "special.timestamp",
                        title: tsText,
                        icon: .sfSymbol("clock"),
                        category: .builtin,
                        supportedKinds: [.text],
                        isContextualSpecial: true
                    ),
                    score: 92
                ))
            }
            if let cronDesc = smart.cronDescription {
                candidates.append(ScoredCandidate(
                    action: ActionDescriptor(
                        id: "special.cron",
                        title: cronDesc,
                        icon: .sfSymbol("clock"),
                        category: .builtin,
                        supportedKinds: [.text],
                        isContextualSpecial: true
                    ),
                    score: 91
                ))
            }
            if smart.decodedURLText != nil {
                candidates.append(ScoredCandidate(
                    action: ActionDescriptor(
                        id: "special.decode_url",
                        title: L("URL Decode", "URL 解码"),
                        icon: .sfSymbol("lock.open"),
                        category: .builtin,
                        supportedKinds: [.text],
                        isContextualSpecial: true
                    ),
                    score: 90
                ))
            }
            if smart.decodedBase64 != nil {
                candidates.append(ScoredCandidate(
                    action: ActionDescriptor(
                        id: "special.decode_base64",
                        title: L("Base64 Decode", "Base64 解码"),
                        icon: .sfSymbol("lock.open"),
                        category: .builtin,
                        supportedKinds: [.text],
                        isContextualSpecial: true
                    ),
                    score: 90
                ))
            }
            if smart.email != nil {
                candidates.append(ScoredCandidate(
                    action: ActionDescriptor(
                        id: "special.compose_email",
                        title: L("Compose Email", "写邮件"),
                        icon: .sfSymbol("envelope"),
                        category: .builtin,
                        supportedKinds: [.text],
                        isContextualSpecial: true
                    ),
                    score: 89
                ))
            }
            if smart.phoneNumber != nil {
                candidates.append(ScoredCandidate(
                    action: ActionDescriptor(
                        id: "special.call_phone",
                        title: L("Call", "呼叫电话"),
                        icon: .sfSymbol("phone"),
                        category: .builtin,
                        supportedKinds: [.text],
                        isContextualSpecial: true
                    ),
                    score: 88
                ))
            }
            if let entity = smart.entity {
                candidates.append(ScoredCandidate(
                    action: ActionDescriptor(
                        id: entity.actionID,
                        title: entity.title,
                        icon: .sfSymbol(entity.icon),
                        category: .builtin,
                        supportedKinds: [.text],
                        isContextualSpecial: true
                    ),
                    score: 88
                ))
            }
            for (i, guess) in smart.spellingGuesses.enumerated() {
                candidates.append(ScoredCandidate(
                    action: ActionDescriptor(
                        id: "special.spelling.\(i)",
                        title: guess,
                        icon: .kubai("spell-check"),
                        category: .builtin,
                        supportedKinds: [.text],
                        isContextualSpecial: true
                    ),
                    score: 88 - i // the best guess on the bar, the others first in •••
                ))
            }
            if smart.cleanShellCommand != nil {
                candidates.append(ScoredCandidate(
                    action: ActionDescriptor(
                        id: "special.copy_clean_command",
                        title: L("Copy Command", "去 $ 复制"),
                        icon: .sfSymbol("terminal"),
                        category: .builtin,
                        supportedKinds: [.text],
                        isContextualSpecial: true
                    ),
                    score: 87
                ))
            }
            if let ident = smart.identifierTransform,
               (appCategory == .ideOrCodeEditor || payload.isEditable) {
                candidates.append(ScoredCandidate(
                    action: ActionDescriptor(
                        id: "special.toggle_identifier_case",
                        title: ident.title,
                        icon: .sfSymbol("textformat"),
                        category: .builtin,
                        supportedKinds: [.text],
                        isContextualSpecial: true
                    ),
                    score: appCategory == .ideOrCodeEditor ? 87 : 80
                ))
            }

            // Plugins extend semantic recognition: one limited to specific content (eligibility already checked it) is a deterministic hit.
            let specificPluginIDs = Set(pluginStore.plugins.filter(\.isContentSpecific).map(\.actionID))
            for action in eligible where specificPluginIDs.contains(action.id) {
                var hit = action
                hit.isContextualSpecial = true
                candidates.append(ScoredCandidate(action: hit, score: 87))
            }

            // AI recognition sits below every deterministic hit (≥ 87) and above the soft heuristics below; appended
            // before them so the stable sort lets it win the tie with 「合并断行复制」 in readers.
            if !aiPicks.isEmpty {
                let pool = Dictionary(aiRecognitionPool(for: payload, eligible: eligible, using: s).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
                for (rank, id) in aiPicks.prefix(2).enumerated() {
                    guard var pick = pool[id] else { continue }
                    pick.isContextualSpecial = true
                    candidates.append(ScoredCandidate(action: pick, score: Self.aiPickScore - rank))
                }
            }

            if !payload.isEditable, !smart.isCodeOrError, TextTransformations.looksHardWrapped(String((payload.text ?? "").prefix(4000))) {
                candidates.append(ScoredCandidate(
                    action: ActionDescriptor(
                        id: "special.join_lines_copy",
                        title: L("Copy Joined Lines", "合并断行复制"),
                        icon: .sfSymbol("text.justify.leading"),
                        category: .builtin,
                        supportedKinds: [.text],
                        isContextualSpecial: true
                    ),
                    score: (appCategory == .browserOrReader || payload.source == .brushOCR) ? 86 : 81
                ))
            }

            // App + Content + Language + Editability Promotions of Built-In / Prompt Actions (Zero AI Latency!)
            if smart.singleLookupWord != nil, var lookup = eligibleByID["builtin.lookup"] {
                lookup.isContextualSpecial = true
                candidates.append(ScoredCandidate(action: lookup, score: smart.isForeignToSystemLocale ? 85 : 83))
            }
            if smart.isForeignToSystemLocale, var translate = eligibleByID["builtin.translate"] {
                translate.isContextualSpecial = true
                candidates.append(ScoredCandidate(action: translate, score: 84))
            }
            if payload.isEditable {
                if smart.needsPanguSpacing {
                    candidates.append(ScoredCandidate(
                        action: ActionDescriptor(
                            id: "special.pangu_spacing",
                            title: L("Add CJK Spacing", "中英加空格"),
                            icon: .sfSymbol("textformat"),
                            category: .builtin,
                            supportedKinds: [.text],
                            isContextualSpecial: true
                        ),
                        score: 83
                    ))
                }
                let textLen = payload.text?.trimmingCharacters(in: .whitespacesAndNewlines).count ?? 0
                if textLen >= 10, !smart.isCodeOrError, var polish = eligibleByID["prompt.polish"] {
                    polish.isContextualSpecial = true
                    let appBoost = (appCategory == .chatOrMail || appCategory == .notesOrWriting) ? 4 : 0
                    candidates.append(ScoredCandidate(action: polish, score: 79 + appBoost))
                } else if var cut = eligibleByID["builtin.cut"] {
                    cut.isContextualSpecial = false
                    candidates.append(ScoredCandidate(action: cut, score: 74))
                }
            } else {
                // Read-only context: reading excerpts in Browser / PDF / Chat / OCR suggest 收藏 unless already inside the target note app!
                let activeNoteBundles = s.activeNoteTarget.kind.associatedBundleIDs
                let alreadyInsideActiveNoteApp = payload.sourceBundleID.map { activeNoteBundles.contains($0) } ?? false
                if !alreadyInsideActiveNoteApp,
                   (smart.isReadingExcerpt || payload.source == .brushOCR),
                   var saveNote = eligibleByID["builtin.save_to_note"] {
                    saveNote.isContextualSpecial = true
                    let appBoost = (appCategory == .browserOrReader || appCategory == .chatOrMail || payload.source == .brushOCR) ? 4 : 0
                    candidates.append(ScoredCandidate(action: saveNote, score: 78 + appBoost))
                }
                if appCategory == .terminal, var search = eligibleByID["builtin.search"] {
                    search.isContextualSpecial = false
                    candidates.append(ScoredCandidate(action: search, score: 75))
                }
            }
        } else if payload.primaryKind == .image {
            if payload.detectedQRCode != nil {
                candidates.append(ScoredCandidate(
                    action: ActionDescriptor(
                        id: "special.qr_code",
                        title: L("Read QR Code", "识别二维码"),
                        icon: .sfSymbol("qrcode.viewfinder"),
                        category: .builtin,
                        supportedKinds: [.image],
                        isContextualSpecial: true
                    ),
                    score: 99
                ))
            }
            if var saveNote = eligibleByID["builtin.save_to_note"] {
                saveNote.isContextualSpecial = false
                candidates.append(ScoredCandidate(action: saveNote, score: 76))
            }
        }

        // Stable: equal scores keep insertion order, so ties resolve the same way every time.
        candidates = candidates.enumerated()
            .sorted { $0.element.score != $1.element.score ? $0.element.score > $1.element.score : $0.offset < $1.offset }
            .map(\.element)

        // Enforce the 3 Design Principles:
        // - `maxPrimary` (default 6) means `visibleActionSlots = maxPrimary - 1` (5 action slots + 1 `•••` = 6 primary items).
        // - First `stableCoreCount = visibleActionSlots - 1` (4 slots, AI included) are LOCKED to the user's top custom-ordered actions (Copy stays at Slot 0!).
        // - The slot between them and AI is the dedicated Smart Contextual Slot!
        // AI always sits last on the bar, right before •••, so it never shifts the buttons to its left.
        let aiAction = primaryEligible.first { $0.id == "builtin.ask_ai" }
        primaryEligible.removeAll { $0.id == "builtin.ask_ai" }
        if aiAction != nil { // what the AI button does needs no second button
            primaryEligible.removeAll { $0.id == AIOperationMenu.suggestedID(kind: payload.primaryKind) }
        }
        let coreSlots = Self.stableCoreCount(maxPrimaryActions: s.maxPrimaryActions) - (aiAction == nil ? 0 : 1)
        let stableCoreCount = min(primaryEligible.count, max(1, coreSlots))
        let aiMenu = AIOperationMenu.build(
            kind: payload.primaryKind, text: payload.text, isEditable: payload.isEditable,
            appCategory: appCategory, analysis: smart, userPrompts: s.promptActions
        )

        let stableCoreActions = Array(primaryEligible.prefix(stableCoreCount))
        var placedIDs = Set(stableCoreActions.map(\.id))
        if let aiAction { placedIDs.insert(aiAction.id) }

        // Pick the single best Smart Slot action not already visible in `stableCoreActions`
        var smartSlotAction: ActionDescriptor?
        for cand in candidates where !placedIDs.contains(cand.action.id) {
            smartSlotAction = cand.action
            placedIDs.insert(cand.action.id)
            break
        }

        // Nothing clearly matched: the slot simply holds the user's next action, so the bar looks the same every time.
        // (Usage habits and AI guesses no longer fill it; the AI button already names its content-picked operation.)
        // When that next action is a seldom needed one, the slot stays empty instead of moving on to an even rarer one.
        if smartSlotAction == nil,
           let nextInUserOrder = primaryEligible.dropFirst(stableCoreCount).first(where: { !placedIDs.contains($0.id) }),
           payload.primaryKind != .text || !ActionDescriptor.neverFillsSmartSlot.contains(nextInUserOrder.id) {
            smartSlotAction = nextInUserOrder
            placedIDs.insert(nextInUserOrder.id)
        }

        var orderedResult = stableCoreActions
        if let smartSlotAction {
            orderedResult.append(smartSlotAction)
        }

        // Overflow menu (`•••`): secondary `special.*` contextual actions first, then remaining user-ordered actions
        for cand in candidates where cand.action.id.hasPrefix("special.") && !placedIDs.contains(cand.action.id) {
            orderedResult.append(cand.action)
            placedIDs.insert(cand.action.id)
        }
        for action in primaryEligible where !placedIDs.contains(action.id) {
            orderedResult.append(action)
            placedIDs.insert(action.id)
        }
        for action in overflowPrompts where !placedIDs.contains(action.id) {
            orderedResult.append(action)
            placedIDs.insert(action.id)
        }
        let slotIsEmpty = smartSlotAction == nil && orderedResult.count > stableCoreActions.count
        if slotIsEmpty { orderedResult[stableCoreActions.count].startsOverflow = true }
        if let aiAction {
            // Last visible button: after everything when it all fits, else right before what folds into •••.
            let fitsWithoutOverflow = orderedResult.count + 1 <= s.maxPrimaryActions
            let lastVisibleIndex = max(0, s.maxPrimaryActions - 2) // `primarySplit` shows maxPrimary − 1 before •••
            orderedResult.insert(aiAction, at: slotIsEmpty ? stableCoreActions.count : fitsWithoutOverflow ? orderedResult.count : min(lastVisibleIndex, orderedResult.count))
        }

        // The AI button names what it will do. Carried in `children` so the click (mouse or number key) runs exactly what the label says.
        if let suggested = aiMenu.suggested, let i = orderedResult.firstIndex(where: { $0.id == "builtin.ask_ai" }) {
            orderedResult[i].title = suggested.title
            if s.actionIcons["builtin.ask_ai"] == nil { orderedResult[i].icon = suggested.icon }
            orderedResult[i].children = [suggested]
        }
        return orderedResult
    }

    static let aiPickScore = 86

    nonisolated static func stableCoreCount(maxPrimaryActions: Int) -> Int {
        max(1, max(2, max(3, maxPrimaryActions) - 1) - 1)
    }

    /// Safety filters, global disables, editability and plugin `when:` / `match:` / `apps:` first; folders then take one slot each.
    private func eligibleActions(for payload: CapturePayload, analysis: SmartContentAnalysis, using s: AppSettings) -> [ActionDescriptor] {
        let pluginsByID = Dictionary(pluginStore.plugins.map { ($0.actionID, $0) }, uniquingKeysWith: { a, _ in a })
        let isText = payload.primaryKind == .text
        let unfoldered = buildAllConfigurableActions(using: s).filter { action in
            guard !s.disabledActionIDs.contains(action.id) else { return false }
            guard action.supportedKinds.contains(payload.primaryKind) else { return false }
            if action.requiresEditable && !payload.isEditable {
                return false
            }
            if action.id == "builtin.copy_plain", formattedCopySource(of: payload) == nil { return false } // Copy is plain already
            guard let plugin = pluginsByID[action.id] else { return true }
            return plugin.belongs(inApp: payload.sourceBundleID) && plugin.matches(isText ? payload.text : nil, analysis: isText ? analysis : nil)
        }
        return Self.resolveFolders(unfoldered, folders: s.actionFolders)
    }

    /// What AI recognition may pick: top-level eligible actions (folder members stay in their folder) plus the AI
    /// operations when the AI button is enabled. New plugins and prompts join automatically.
    private func aiRecognitionPool(for payload: CapturePayload, eligible: [ActionDescriptor], using s: AppSettings) -> [ActionDescriptor] {
        var pool = eligible.filter { $0.category != .folder && $0.category != .aiMenu }
        if eligible.contains(where: { $0.id == "builtin.ask_ai" }) {
            let ops = AIOperationMenu.build(
                kind: payload.primaryKind, text: nil, isEditable: payload.isEditable,
                appCategory: .general, analysis: SmartContentAnalysis(), userPrompts: s.promptActions
            )
            pool += ops.common + ops.custom
        }
        var seen = Set<String>()
        return pool.filter { seen.insert($0.id).inserted }
    }

    /// nil when AI recognition should not run: local semantics already recognized the content, or nothing is left to pick.
    func aiRecognitionRequest(for payload: CapturePayload, analysis: SmartContentAnalysis, shown actions: [ActionDescriptor], using s: AppSettings) -> AIActionRecognizer.Request? {
        guard payload.primaryKind == .text, let text = payload.text, analysis.singleLookupWord == nil,
              !actions.contains(where: { $0.isContextualSpecial && ($0.id.hasPrefix("special.") || $0.id.hasPrefix("plugin.")) }) else { return nil }
        let visible = Set(actions.prefix(Self.stableCoreCount(maxPrimaryActions: s.maxPrimaryActions)).map(\.id))
        let pool = aiRecognitionPool(for: payload, eligible: eligibleActions(for: payload, analysis: analysis, using: s), using: s)
            .filter { !visible.contains($0.id) }
        let habits = pool
            .map { ($0.title, s.localUsageScore(for: $0.id, sourceBundleID: payload.sourceBundleID)) }
            .filter { $0.1 >= 2 }
            .sorted { $0.1 > $1.1 }
            .prefix(3)
            .map(\.0)
        return AIActionRecognizer.makeRequest(
            text: text,
            appCategory: SourceAppCategory.classify(bundleID: payload.sourceBundleID),
            isEditable: payload.isEditable,
            semanticTags: analysis.summaryTags,
            habits: Array(habits),
            candidates: pool.map { .init(id: $0.id, title: $0.title) }
        )
    }

    /// Runs after the capsule is shown and only refines the smart slot, so the capsule never waits on a model.
    private func startAIRecognition(payload: CapturePayload, analysis: SmartContentAnalysis, shown actions: [ActionDescriptor]) {
        activeAIRecognitionTask?.cancel()
        let engine = settings.smartDetection.aiEngine
        guard engine != .off, settings.smartDetection.isEnabled,
              let request = aiRecognitionRequest(for: payload, analysis: analysis, shown: actions, using: settings) else { return }
        let provider = settings.apiProviders.first { $0.id == settings.activeAPIProviderID }
        activeAIRecognitionTask = Task { @MainActor [weak self] in
            // A capsule dismissed within this pause never reaches the model.
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            let picks = await AIActionRecognizer.recognize(request, engine: engine, provider: provider)
            guard let self, !Task.isCancelled, !picks.isEmpty else { return }
            self.applyAIPicks(picks, payload: payload, analysis: analysis)
        }
    }

    private func applyAIPicks(_ picks: [String], payload: CapturePayload, analysis: SmartContentAnalysis) {
        guard let panel = selectionPanel, panel.isVisible, currentTransientPayload?.id == payload.id,
              !panel.frame.contains(NSEvent.mouseLocation), // never swap a button under the pointer
              capsuleKeyNavState.filterQuery == nil,
              (capsuleKeyNavState.highlightedIndex ?? 0) == 0 else { return }
        let updated = buildOrderedActions(for: payload, analysis: analysis, aiPicks: picks)
        guard updated != capsuleKeyNavState.allActions else { return }
        capsuleKeyNavState.allActions = updated
        currentPrimaryActions = ActionDescriptor.primarySplit(updated, maxPrimaryCount: settings.maxPrimaryActions).primary
    }

    /// A folder takes one slot holding its eligible members; members leave the top level; empty folders vanish.
    nonisolated static func resolveFolders(_ actions: [ActionDescriptor], folders: [ActionFolder]) -> [ActionDescriptor] {
        guard !folders.isEmpty else { return actions }
        let memberIDs = Set(folders.flatMap(\.actionIDs))
        let byID = Dictionary(actions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return actions.compactMap { action in
            guard action.category == .folder else {
                return memberIDs.contains(action.id) ? nil : action
            }
            var folder = action
            folder.children = folders.first { $0.id == action.id }?.actionIDs.compactMap { byID[$0] } ?? []
            return folder.children.isEmpty ? nil : folder
        }
    }

    private func sortActionsByUserOrder(_ actions: [ActionDescriptor], using targetSettings: AppSettings? = nil) -> [ActionDescriptor] {
        let s = targetSettings ?? settings
        let orderMap = Dictionary(
            s.actionOrder.enumerated().map { ($1, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        return actions.enumerated().sorted { lhs, rhs in
            let lRank = orderMap[lhs.element.id] ?? (10_000 + lhs.offset)
            let rRank = orderMap[rhs.element.id] ?? (10_000 + rhs.offset)
            return lRank < rRank
        }.map(\.element)
    }

    // MARK: - AI Routes Construction (Strictly Respects Explicit User Enablement + Custom Targets)

    /// Keychain, LaunchServices and $PATH lookups for the AI menu, reused for a few seconds: every capsule builds the
    /// menu, and these cost 10–35 ms of main-thread IPC. Settings edits change the keys; key edits bump the revision.
    private struct AIRouteLookups {
        var createdAt: TimeInterval
        var keychainRevision: Int
        var pathRevision: Int
        var executables: [String: Bool] = [:]
        var apiConfigured: [String: Bool] = [:]
        var targetsInput: [CustomDesktopAITargetConfig]?
        var targets: [DesktopAIAppTarget] = []
    }
    private var aiRouteLookups: AIRouteLookups?

    public func buildAIRouteMenuItems(for payload: CapturePayload) -> [AIRouteMenuItem] {
        var routes: [AIRouteMenuItem] = []
        let material = AIRecipient.material(text: payload.text, hasImage: payload.imageURL != nil)
        let now = ProcessInfo.processInfo.systemUptime
        let pathRev = LoginShellPathResolver.shared.revision
        var lookups = aiRouteLookups ?? AIRouteLookups(createdAt: now, keychainRevision: KeychainStore.revision, pathRevision: pathRev)
        if now - lookups.createdAt > 20 || lookups.keychainRevision != KeychainStore.revision || lookups.pathRevision != pathRev {
            lookups = AIRouteLookups(createdAt: now, keychainRevision: KeychainStore.revision, pathRevision: pathRev)
        }
        defer { aiRouteLookups = lookups }

        for cli in settings.cliConfigs where cli.isEnabled {
            let path = cli.executableNameOrPath
            let isResolved = lookups.executables[path] ?? {
                let found = LoginShellPathResolver.shared.resolveExecutable(path) != nil
                lookups.executables[path] = found
                return found
            }()
            if isResolved || cli.kind == .custom {
                routes.append(AIRouteMenuItem(
                    id: "route.cli.\(cli.id)",
                    title: cli.name,
                    subtitle: "\(cli.displayMode.title) · \(AIRecipient.cli(cli.executableNameOrPath))",
                    symbolName: cli.displayMode == .terminalSession ? "terminal.fill" : "apple.terminal",
                    trustBadge: cli.trustBadge,
                    material: material,
                    answersHere: cli.displayMode != .terminalSession
                ))
            }
        }

        for api in settings.apiProviders {
            if payload.primaryKind == .image && !api.supportsVision { continue }
            let cacheKey = "\(api.id)|\(api.baseURL)|\(api.model)|\(api.requiresAPIKey)"
            let ready = lookups.apiConfigured[cacheKey] ?? {
                let ok = api.isConfigured
                lookups.apiConfigured[cacheKey] = ok
                return ok
            }()
            if ready {
                routes.append(AIRouteMenuItem(
                    id: "route.api.\(api.id)",
                    title: "\(api.displayName) (\(api.model))",
                    subtitle: L("Inline streaming · \(AIRecipient.endpoint(api.baseURL))", "原位流式回复 · \(AIRecipient.endpoint(api.baseURL))"),
                    symbolName: "bolt.horizontal.circle",
                    trustBadge: .isolatedPureQA,
                    material: material,
                    answersHere: true
                ))
            }
        }

        if lookups.targetsInput != settings.customDesktopAITargets {
            lookups.targets = DesktopAppAIRunner.discoverTargets(customTargets: settings.customDesktopAITargets)
            lookups.targetsInput = settings.customDesktopAITargets
        }
        for appTarget in lookups.targets {
            let isCustom = settings.customDesktopAITargets.contains(where: { $0.id == appTarget.id })
            guard isCustom || settings.enabledDesktopAIAppBundleIDs.contains(appTarget.bundleID) else { continue }
            let webHost = appTarget.webFallbackURL?.host ?? appTarget.name
            routes.append(AIRouteMenuItem(
                id: "route.app.\(appTarget.id)",
                title: appTarget.name,
                subtitle: !appTarget.isInstalledLocally
                    ? L("Open \(webHost) in browser", "打开网页 \(webHost)")
                    : DesktopAppAIRunner.newChatEntry(bundleID: appTarget.bundleID) == .clipboardOnly
                        ? L("Copy and open \(appTarget.name)", "复制后唤起 \(appTarget.name)")
                        : L("Open \(appTarget.name), start chat & send", "打开 \(appTarget.name) 新开对话并发送"),
                symbolName: "arrow.up.forward.app",
                trustBadge: .externalApp,
                material: material,
                isInstalledApp: appTarget.isInstalledLocally
            ))
        }

        for plugin in pluginStore.plugins where plugin.providesAI {
            if payload.primaryKind == .image, !plugin.answersImages { continue }
            routes.append(pluginRoute(plugin, material: material))
        }
        return routes
    }

    /// A plugin's script or the program in its `command`, as an AI to send to.
    private func pluginRoute(_ plugin: PluginDefinition, material: String, answer: String? = nil) -> AIRouteMenuItem {
        let program = plugin.programName ?? plugin.execution.shortBadgeTitle
        let opensTerminal = plugin.outputHandling == .terminal
        var route = AIRouteMenuItem(
            id: AIRouteMenuItem.pluginPrefix + plugin.id,
            title: plugin.name,
            subtitle: opensTerminal
                ? L("Plugin · opens \(program) in Terminal", "插件 · 在终端中打开 \(program)")
                : L("Plugin · runs \(program) on this Mac", "插件 · 在本机运行 \(program)"),
            symbolName: "puzzlepiece.extension",
            trustBadge: .plugin,
            material: material,
            answersHere: !opensTerminal
        )
        route.pluginAnswer = answer
        return route
    }

    public func buildAIOperationMenu(for payload: CapturePayload, analysis: SmartContentAnalysis) -> AIOperationMenu {
        AIOperationMenu.build(
            kind: payload.primaryKind,
            text: payload.text,
            isEditable: payload.isEditable,
            appCategory: SourceAppCategory.classify(bundleID: payload.sourceBundleID),
            analysis: analysis,
            userPrompts: settings.promptActions,
            inPlaceEngine: inPlaceRoute(for: payload)?.title
        )
    }

    /// The AI that can rewrite this selection where it is; nil when it cannot be edited or no AI answers here.
    private func inPlaceRoute(for payload: CapturePayload) -> AIRouteMenuItem? {
        guard payload.primaryKind == .text, payload.isEditable, payload.originToken != nil else { return nil }
        return settings.inPlaceRoute(in: buildAIRouteMenuItems(for: payload))
    }

    /// Why the last `pickDefaultAIRoute` returned nil, when there is something more specific to say than "no route".
    private var aiRouteUnavailableNote: String?

    /// The user's preferred route; if it is unavailable, the first other route, announced so the switch is never silent.
    /// A local model (Ollama on localhost) is never swapped for a cloud route: the text would leave the Mac.
    private func pickDefaultAIRoute(for payload: CapturePayload) -> AIRouteMenuItem? {
        aiRouteUnavailableNote = nil
        let all = buildAIRouteMenuItems(for: payload)
        if let preferred = settings.defaultAIRoute(in: all) { return preferred }
        let preferredName: String
        switch settings.aiRoute {
        case .plugin:
            aiRouteUnavailableNote = pluginStore.plugin(id: settings.defaultPluginAI).map {
                L("Your default AI \"\($0.name)\" does not take pictures. Pick another one from the AI menu.", "默认 AI「\($0.name)」不支持图片，请在 AI 菜单中选择其他 AI")
            } ?? L("The plugin that was your default AI is not installed. Choose another AI in Settings.", "作为默认 AI 的插件未安装，请在设置中选择其他 AI")
            return nil
        case .autoCLI:
            preferredName = L("AI CLI", "命令行 AI")
        case .directAPI:
            let provider = settings.apiProviders.first(where: { $0.id == settings.activeAPIProviderID })
            preferredName = provider?.displayName ?? L("Direct API", "直连 API")
            if let provider, Self.isLoopbackAddress(provider.baseURL) {
                aiRouteUnavailableNote = L(
                    "Local model \"\(provider.displayName)\" is unreachable. To keep your content off the cloud, PopAllInOne did not switch channels. Start the local service or change the default channel in Settings.",
                    "本地模型「\(provider.displayName)」不可用；为不把内容发到云端，没有改用其他通道。请先启动它，或在设置里换默认通道"
                )
                return nil
            }
        case .desktopApp:
            preferredName = L("Desktop AI App", "桌面 AI 客户端")
        }
        guard let fallback = all.first(where: { !$0.isPlugin }) else { return nil }
        ToastHUDController.shared.show(
            message: L("\(preferredName) is unavailable; using \"\(fallback.title)\" this time", "\(preferredName) 当前不可用，本次改用「\(fallback.title)」"),
            symbol: "arrow.triangle.branch",
            tint: .orange,
            duration: 3.2
        )
        return fallback
    }

    fileprivate static func isLoopbackAddress(_ raw: String) -> Bool {
        guard let host = URLComponents(string: raw.trimmingCharacters(in: .whitespacesAndNewlines))?.host?.lowercased() else { return false }
        return host == "localhost" || host == "::1" || host == "[::1]" || host.hasPrefix("127.")
    }

    // MARK: - Action Execution Dispatcher

    public func executeAction(_ action: ActionDescriptor, on payload: CapturePayload, isFromPersistentImageCard: Bool) {
        settings.recordLocalActionUsage(actionID: action.id, sourceBundleID: payload.sourceBundleID)
        if !isFromPersistentImageCard { capsuleKeyNavState.pulse.press(action.id) }

        // Color converter and native share sheet pop menus/sheets before dismissing panel cleanly
        if action.id == "special.color", let color = currentSmartAnalysis.color {
            presentColorFormatMenu(color: color, of: payload)
            return
        }
        if action.id == "builtin.share" {
            presentNativeShareSheet(for: payload, fromPersistentCard: isFromPersistentImageCard)
            return
        }
        if action.category == .textTransformMenu, let text = payload.text {
            NativeFloatingMenuHelper.shared.presentEntries(textTransformMenuEntries(isMultiline: text.contains("\n")) { [weak self] op in
                if !isFromPersistentImageCard { self?.closeBar(pressedFor: payload) }
                self?.executeTextTransform(op, on: payload)
            })
            return
        }
        if action.category == .folder {
            NativeFloatingMenuHelper.shared.presentEntries(action.children.map { child in
                .init(title: child.title, image: child.icon.menuImage) { [weak self] in
                    self?.executeAction(child, on: payload, isFromPersistentImageCard: isFromPersistentImageCard)
                }
            })
            return
        }

        if !isFromPersistentImageCard {
            closeBar(pressedFor: payload)
        }

        switch action.id {
        case "special.install_plugin":
            handleSelectionPluginInstallAttempt(rawText: payload.text ?? "")
            return

        case "special.open_url":
            if let url = currentSmartAnalysis.url ?? payload.detectedURL {
                openRespectingModifiers(url, from: payload)
            }
            return

        case "special.open_links":
            openRespectingModifiers(currentSmartAnalysis.links, from: payload)
            return

        case "special.compose_email":
            if let email = currentSmartAnalysis.email, let url = URL(string: "mailto:\(email)") {
                NSWorkspace.shared.open(url)
            }
            return

        case "special.call_phone":
            if let phone = currentSmartAnalysis.phoneNumber {
                let digits = phone.filter { $0.isNumber || $0 == "+" }
                if let url = URL(string: "tel:\(digits)") {
                    NSWorkspace.shared.open(url)
                }
            }
            return

        case "special.add_event", "special.open_map", "special.flight", "special.track_parcel", "special.convert_unit":
            if let entity = currentSmartAnalysis.entity { runEntityAction(entity, on: payload) }
            return

        case "special.reveal_file":
            if let fileURL = currentSmartAnalysis.existingLocalFileURL {
                NSWorkspace.shared.activateFileViewerSelecting([fileURL])
            }
            return

        case let id where id.hasPrefix(FolderOpener.prefix):
            guard let folder = currentSmartAnalysis.localFolderURL else { return }
            let openers = FolderOpener.installed(cliTools: settings.cliConfigs)
            guard let opener = openers.first(where: { FolderOpener.prefix + $0.id == id }) else {
                ToastHUDController.shared.show(message: L("This app is no longer installed", "这个应用已经不在这台 Mac 上了"), symbol: "exclamationmark.triangle", tint: .orange)
                return
            }
            opener.open(folder, terminal: settings.preferredTerminalBundleID)
            if opener != FolderOpener.preferred(in: openers, terminal: settings.preferredTerminalBundleID) { opener.becomeLast() }
            return

        case "special.timestamp":
            if let date = currentSmartAnalysis.timestampDate, let formatted = currentSmartAnalysis.timestampFormatted {
                let output = currentSmartAnalysis.timestampIsISOInput
                    ? "\(Int(date.timeIntervalSince1970))"
                    : formatted
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(output, forType: .string)
                succeed(payload, L("Copied converted time: \(output)", "已复制转换时间：\(output)"), symbol: "clock.fill", tellsMore: true)
            }
            return

        case "special.math":
            if let result = currentSmartAnalysis.mathFormattedResult {
                applyTransformedOrCopy(result, on: payload, toastPrefix: L("Result", "计算结果"))
            }
            return

        case "special.format_json":
            if let pretty = currentSmartAnalysis.prettyJSON {
                if payload.isEditable && payload.originToken != nil {
                    applyTransformedOrCopy(pretty, on: payload, toastPrefix: L("Format JSON", "格式化 JSON"))
                } else {
                    presentStaticResultInStreamingPanel(title: L("Formatted JSON", "JSON 格式化"), text: "```json\n\(pretty)\n```", payload: payload)
                }
            }
            return

        case "special.decode_jwt":
            if let md = currentSmartAnalysis.decodedJWTMarkdown {
                presentStaticResultInStreamingPanel(title: L("Decoded JWT (Offline)", "JWT 离线解析"), text: md, payload: payload)
            }
            return

        case "special.decode_url":
            if let decoded = currentSmartAnalysis.decodedURLText {
                applyTransformedOrCopy(decoded, on: payload, toastPrefix: L("URL Decode", "URL 解码"))
            }
            return

        case "special.decode_base64":
            if let decoded = currentSmartAnalysis.decodedBase64 {
                if decoded.count > 90 || decoded.contains("\n") {
                    presentStaticResultInStreamingPanel(title: L("Base64 Decode", "Base64 解码"), text: "```\n\(decoded)\n```", payload: payload)
                } else {
                    applyTransformedOrCopy(decoded, on: payload, toastPrefix: L("Base64 Decode", "Base64 解码"))
                }
            }
            return

        case "special.cron":
            if let cronDesc = currentSmartAnalysis.cronDescription {
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(cronDesc, forType: .string)
                succeed(payload, L("Copied Cron schedule: \(cronDesc)", "已复制 Cron 周期说明：\(cronDesc)"), symbol: "clock.fill", tellsMore: true)
            }
            return

        case "special.copy_clean_command":
            if let cleanCmd = currentSmartAnalysis.cleanShellCommand {
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(cleanCmd, forType: .string)
                succeed(payload, L("Copied command without prompt: \(cleanCmd.prefix(40))", "已去提示符复制命令：\(cleanCmd.prefix(40))"), symbol: "terminal.fill", tellsMore: true)
            }
            return

        case "special.join_lines_copy":
            let joined = TextTransformations.joinWrappedLines(payload.text ?? "")
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(joined, forType: .string)
            succeed(payload, L("Copied with line breaks joined (use Copy for raw lines)", "已合并断行并复制（原文仍可用「复制」）"), symbol: "text.justify.leading", tellsMore: true)
            return

        case "special.toggle_identifier_case":
            if let ident = currentSmartAnalysis.identifierTransform {
                applyTransformedOrCopy(ident.result, on: payload, toastPrefix: ident.title)
            }
            return

        case "special.pangu_spacing":
            if let raw = payload.text {
                let spaced = TextTransformations.apply(.panguSpacing, to: raw)
                applyTransformedOrCopy(spaced, on: payload, toastPrefix: L("Add CJK Spacing", "中英加空格"))
            }
            return

        case "special.qr_code":
            if let qr = payload.detectedQRCode {
                if let url = URL(string: qr), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme) {
                    openRespectingModifiers(url, from: payload)
                    ToastHUDController.shared.show(message: L("Opened QR code link", "已打开二维码链接"))
                } else {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(qr, forType: .string)
                    succeed(payload, L("Copied QR code text: \(qr.prefix(36))", "已复制二维码内容：\(qr.prefix(36))"), tellsMore: true)
                }
            }
            return

        case "builtin.copy":
            if let text = payload.text {
                if !NSEvent.modifierFlags.contains(.option), let token = formattedCopySource(of: payload) {
                    awaitSuccess(of: payload)
                    Task { @MainActor in
                        let isFormatted = await AXService.shared.copyKeepingFormat(text, from: token)
                        succeed(payload, isFormatted == true ? L("Copied with formatting", "已复制（保留格式）") : L("Copied text", "已复制文本"))
                    }
                } else {
                    copyPlain(text, of: payload)
                }
            }
            return

        case "builtin.copy_plain":
            copyPlain(payload.text ?? "", of: payload)
            return

        case "builtin.copy_quote":
            guard let text = payload.text, !text.isEmpty else { return }
            let plain = NSEvent.modifierFlags.contains(.option)
            awaitSuccess(of: payload)
            Task { @MainActor in
                let source = await AXService.shared.sourceReference(for: payload.originToken)
                let quote = plain ? QuoteFormatter.plain(text, source: source) : QuoteFormatter.markdown(text, source: source)
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(quote, forType: .string)
                succeed(
                    payload,
                    source == nil
                        ? L("No source URL found; copied quoted text only", "未找到可靠来源，已只复制引用正文")
                        : (plain
                            ? L("Copied plain-text quote with source", "已复制带来源的纯文本引用")
                            : L("Copied Markdown quote (⌥-click for plain text)", "已复制 Markdown 引用（⌥ 点击为纯文本）")),
                    symbol: "quote.opening", tellsMore: true
                )
            }
            return

        case "builtin.cut":
            if let text = payload.text {
                let pb = NSPasteboard.general
                pb.clearContents()
                guard pb.setString(text, forType: .string) else {
                    ToastHUDController.shared.show(message: L("Copy failed; original text was not deleted", "复制失败，未删除原文"), symbol: "exclamationmark.circle")
                    return
                }
                awaitSuccess(of: payload)
                Task { @MainActor in
                    let outcome = await AXService.shared.safelyDeleteOriginalSelectionForCut(token: payload.originToken)
                    if case .failedPreservingClipboard(let reason) = outcome {
                        ToastHUDController.shared.show(message: reason, symbol: "exclamationmark.circle")
                    } else {
                        succeed(payload, nil) // no message: the text has visibly changed
                    }
                }
            }
            return

        case "builtin.paste":
            if let clip = NSPasteboard.general.string(forType: .string), !clip.isEmpty {
                awaitSuccess(of: payload)
                Task { @MainActor in
                    let res = await AXService.shared.safelyReplaceOriginalSelection(token: payload.originToken, with: clip)
                    if case .copiedBecauseContextChanged(let msg) = res {
                        ToastHUDController.shared.show(message: msg, symbol: "exclamationmark.circle")
                    } else {
                        succeed(payload, nil)
                    }
                }
            }
            return

        case "builtin.copy_image":
            if let url = payload.imageURL, let img = recentCaptures.loadNSImage(at: url) {
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.writeObjects([img])
                succeed(payload, L("Copied image to clipboard", "图片已复制到剪贴板"))
            }
            return

        case "builtin.extract_ocr":
            if let url = payload.imageURL,
               let nsImage = recentCaptures.loadNSImage(at: url),
               let cgImage = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                let ocrProvider = settings.activeOCRProvider
                let apiProviders = settings.apiProviders
                let activeAPIID = settings.activeAPIProviderID
                let targetPayloadID = payload.id
                let expectedImageURL = url
                let expectedAnchor = self.topImagePanel?.frame ?? payload.anchorRectOnScreen
                ocrExtractGenerationID &+= 1
                let myGenID = ocrExtractGenerationID

                Task { @MainActor in
                    do {
                        let extracted = try await OCRServiceRouter.recognizeFullImage(
                            cgImage: cgImage,
                            provider: ocrProvider,
                            apiProviders: apiProviders,
                            activeAPIProviderID: activeAPIID
                        )
                        // Discard obsolete completion if user navigated, closed top card, applied redaction (imageURL changed), or started another extraction!
                        guard self.ocrExtractGenerationID == myGenID else { return }
                        if isFromPersistentImageCard {
                            let stillShowingSameRevision = self.activeTopImageIndex >= 0
                                && self.activeTopImageIndex < self.topImageStack.count
                                && self.topImageStack[self.activeTopImageIndex].id == targetPayloadID
                                && self.topImageStack[self.activeTopImageIndex].imageURL == expectedImageURL
                            guard stillShowingSameRevision else { return }
                        }
                        if extracted.isEmpty {
                            ToastHUDController.shared.show(message: L("No text detected in image", "图片中未识别到文字"), symbol: "text.magnifyingglass")
                        } else {
                            let anchor = self.topImagePanel?.frame ?? expectedAnchor
                            let ocrPayload = CapturePayload(
                                source: .brushOCR,
                                text: extracted,
                                fallbackImageURL: url,
                                fallbackImageSize: payload.imageSize,
                                isEditable: false,
                                sourceBundleID: payload.sourceBundleID,
                                sourceAppName: payload.sourceAppName,
                                anchorRectOnScreen: anchor,
                                screenFrame: payload.screenFrame
                            )
                            self.presentSelectionOrOCRCapsule(payload: ocrPayload, requiredOCRGeneration: myGenID)
                        }
                    } catch {
                        guard self.ocrExtractGenerationID == myGenID else { return }
                        ToastHUDController.shared.show(
                            message: L("OCR failed: \(error.localizedDescription)", "OCR 提取失败：\(error.localizedDescription)"),
                            symbol: "exclamationmark.triangle",
                            tint: .orange,
                            duration: 3.2
                        )
                    }
                }
            }
            return

        case "builtin.translate":
            presentTranslationPanel(for: payload)
            return

        case "builtin.translate_image":
            translateImage(payload, isFromPersistentImageCard: isFromPersistentImageCard)
            return

        case "builtin.pin_image":
            if let url = payload.imageURL {
                let pt = topImagePanel.map { CGPoint(x: $0.frame.minX, y: $0.frame.minY) }
                PinnedImageManager.shared.pinImage(at: url, initialScreenPoint: pt)
                if isFromPersistentImageCard {
                    closeCurrentTopImageCardItem()
                }
            }
            return

        case "builtin.save_image":
            if let url = payload.imageURL {
                saveImageWithPanel(from: url)
            }
            return

        case "builtin.search":
            executeSearch(with: settings.activeSearchEngine, on: payload)
            return

        case "builtin.save_to_note":
            executeSaveToNote(target: settings.activeNoteTarget, on: payload)
            return

        case "builtin.lookup":
            guard let text = payload.text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return }
            if let word = DictionaryLookup.singleWord(in: text) {
                showDictionaryOverlay(word, near: payload.anchorRectOnScreen)
            } else if let encoded = text.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
               let url = URL(string: "dict://\(encoded)") {
                NSWorkspace.shared.open(url)
            }
            return

        case "builtin.speak":
            if let text = payload.text, !text.isEmpty { speak(text, near: payload) }
            return

        case let id where id.hasPrefix("special.spelling."):
            applyTransformedOrCopy(payload.originToken?.keepingOuterBlanks(action.title) ?? action.title, on: payload, toastPrefix: action.title)
            return

        case "special.ask_question":
            presentAskPanel(for: payload, draft: isFromPersistentImageCard ? "" : capsuleKeyNavState.filterQuery ?? "")
            return

        case "special.manage_ai_prompts":
            SettingsWindowController.shared.open(tab: SettingsWindowController.providersTab, providerSubTab: .ai)
            return

        case "builtin.ask_ai":
            if let route = pickDefaultAIRoute(for: payload) {
                startAI(mainAIAction(for: payload), on: payload, with: route)
            } else {
                ToastHUDController.shared.show(
                    message: aiRouteUnavailableNote ?? L("No AI channel enabled yet. Configure one in Settings › AI & Services › AI Connections.", "尚未启用可用 AI 通道，请在「设置 › AI 与服务 › AI 连接」中配置"),
                    symbol: "sparkles"
                )
                SettingsWindowController.shared.open(tab: SettingsWindowController.providersTab, providerSubTab: .ai)
            }
            return

        default:
            break
        }

        // Custom Prompt Action Buttons and the AI hover menu's shipped operations
        if let promptAction = settings.aiOperation(action.id) {
            runAIOperation(promptAction, on: payload)
            return
        }

        // Installed Custom Plugins
        if action.id.hasPrefix("plugin.") {
            let pid = String(action.id.dropFirst("plugin.".count))
            if let plugin = pluginStore.plugins.first(where: { $0.id == pid }) {
                runInstalledPlugin(plugin, on: payload)
            }
        }
    }

    private func runAIOperation(_ operation: CustomPromptAction, on payload: CapturePayload) {
        if AIOperationMenu.rewriteIDs.contains(operation.id), let route = inPlaceRoute(for: payload) {
            rewriteInPlace(operation, on: payload, with: route)
        } else if let route = pickDefaultAIRoute(for: payload) {
            startAI(operation, on: payload, with: route)
        } else {
            ToastHUDController.shared.show(
                message: aiRouteUnavailableNote ?? L("No AI channel enabled yet.", "尚未启用可用 AI 通道"),
                symbol: "exclamationmark.triangle"
            )
        }
    }

    private func copyPlain(_ text: String, of payload: CapturePayload) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        succeed(payload, L("Copied text", "已复制文本"))
    }

    /// The selection a real ⌘C can still copy from its app with formatting; nil for recognised text, history, and apps where the
    /// simulated ⌘C is off (terminals, password managers, the user's own rules).
    private func formattedCopySource(of payload: CapturePayload) -> SelectionOriginToken? {
        guard payload.source == .mouseSelection || payload.source == .keyboardSelection,
              settings.isSimulatedCopyAllowed(for: payload.sourceBundleID) else { return nil }
        return payload.originToken
    }

    private func runEntityAction(_ entity: DetectedEntity, on payload: CapturePayload) {
        switch entity {
        case .event(let title, let start, let end, let allDay):
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("PopAllInOne-\(UUID().uuidString).ics")
            let event = EntityDetector.iCalendar(title: title, notes: payload.text ?? "", start: start, end: end, allDay: allDay)
            do {
                try Data(event.utf8).write(to: file, options: .atomic)
                guard NSWorkspace.shared.open(file) else { throw CocoaError(.fileReadUnknown) }
            } catch {
                ToastHUDController.shared.show(message: L("Couldn't open your calendar app", "无法打开日历应用"), symbol: "calendar", tint: .orange)
            }
        case .address(let address):
            var link = URLComponents(string: "maps://")!
            link.queryItems = [URLQueryItem(name: "q", value: address)]
            if let url = link.url { openRespectingModifiers(url, from: payload) }
        case .flight(let code):
            var query = payload
            query.text = L("\(code) flight status", "\(code) 航班动态")
            executeSearch(with: settings.activeSearchEngine, on: query)
        case .parcel(_, let tracking):
            openRespectingModifiers(tracking, from: payload)
        case .measurement(let converted):
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(converted, forType: .string)
            succeed(payload, L("Copied: \(converted)", "已复制：\(converted)"), symbol: "ruler", tellsMore: true)
        }
    }

    // MARK: - Search, Text Transform, Color Menu & Native Share Helpers

    /// Modifier clicks (PopClip 2024.3): ⌥ wraps the query in quotes for an exact-phrase search; ⇧ opens web searches in the background.
    /// Search APIs (Firecrawl / Tavily / Exa / Brave / Serper / Custom REST) run in-place and render native results in a floating panel.
    private func executeSearch(with engine: SearchEngineConfig, on payload: CapturePayload) {
        // `activeSearchEngine` only hands back an unusable engine when no engine is both enabled and configured.
        guard engine.isUsable else {
            ToastHUDController.shared.show(
                message: L("No search engine available. Enable and configure one in Settings › AI & Services › Search.", "没有可用的搜索引擎，请在「设置 › AI 与服务 › 搜索引擎」里启用并完成配置"),
                symbol: "magnifyingglass",
                tint: .orange,
                duration: 3.2
            )
            return
        }
        guard let raw = payload.text else { return }
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        let text = NSEvent.modifierFlags.contains(.option) ? "\"\(cleaned)\"" : cleaned

        if engine.isAPI {
            presentSearchPanel(query: text, engine: engine, near: payload)
            return
        }

        guard let url = engine.buildURL(for: text) else { return }
        openRespectingModifiers(url, from: payload)
    }

    /// The browser the user is reading in, for web links: a click there must not bring up another one.
    static func sourceBrowser(of payload: CapturePayload, for url: URL) -> URL? {
        guard ["http", "https"].contains(url.scheme?.lowercased()), let id = payload.sourceBundleID,
              SourceAppCategory.classify(bundleID: id) == .browserOrReader else { return nil }
        return NSWorkspace.shared.urlsForApplications(toOpen: url).first { Bundle(url: $0)?.bundleIdentifier == id }
    }

    /// ⇧-click opens links and searches without stealing focus, so reading is not interrupted.
    private func openRespectingModifiers(_ url: URL, from payload: CapturePayload) {
        openRespectingModifiers([url], from: payload)
    }

    private func openRespectingModifiers(_ urls: [URL], from payload: CapturePayload) {
        guard let first = urls.first else { return }
        let inBackground = NSEvent.modifierFlags.contains(.shift)
        let config = NSWorkspace.OpenConfiguration()
        config.activates = !inBackground
        if let browser = Self.sourceBrowser(of: payload, for: first) {
            NSWorkspace.shared.open(urls, withApplicationAt: browser, configuration: config)
        } else {
            for url in urls { NSWorkspace.shared.open(url, configuration: config) }
        }
        guard inBackground else { return }
        ToastHUDController.shared.show(message: L("Opened in background (⇧-click)", "已在后台打开（⇧ 点击）"), symbol: "arrow.up.forward.square")
    }

    private func showAllNoteTargetsDisabledToast() {
        ToastHUDController.shared.show(
            message: L("All note targets are disabled. Enable one in Settings › AI & Services › Notes.", "所有笔记工具都已关闭，请在「设置 › AI 与服务 › 笔记同步」里启用一个"),
            symbol: "note.text",
            tint: .orange,
            duration: 3.2
        )
    }

    private func showNoteSaveError(_ error: Error) {
        guard let err = error as? NoteIntegrationError else {
            ToastHUDController.shared.show(
                message: L("Save failed: \(error.localizedDescription)", "收藏失败：\(error.localizedDescription)"),
                symbol: "exclamationmark.triangle.fill",
                tint: .orange,
                duration: 3.4
            )
            return
        }
        ToastHUDController.shared.show(message: err.localizedDescription, symbol: "exclamationmark.triangle.fill", tint: .orange, duration: 3.6)
        switch err {
        case .missingLocalDirectory, .missingNotionCredentials, .invalidNotionTargetID:
            SettingsWindowController.shared.open(tab: SettingsWindowController.providersTab, providerSubTab: .notes)
        default:
            break
        }
    }

    private func executeSaveToNote(target: NoteTargetConfig, on payload: CapturePayload) {
        guard target.isEnabled else {
            showAllNoteTargetsDisabledToast()
            return
        }
        settings.recordLocalActionUsage(actionID: "builtin.save_to_note", sourceBundleID: payload.sourceBundleID)
        let includeMeta = settings.includeSourceMetadataInNotes
        awaitSuccess(of: payload)
        Task { @MainActor in
            do {
                let msg: String
                // A selection that is only a link: save that whole page as its own note (source in its frontmatter).
                if let pageURL = WebClipService.clipURL(fromSelection: payload.text),
                   WebClipService.supportedKinds.contains(target.kind) {
                    let hostLabel = pageURL.host ?? L("webpage", "网页")
                    ToastHUDController.shared.show(
                        message: L("Clipping article from \"\(hostLabel)\"…", "正在抓取「\(hostLabel)」正文…"),
                        symbol: "bookmark",
                        duration: 2.4
                    )
                    let article = try await WebClipService.fetch(pageURL)
                    msg = try await NoteIntegrationService.saveWebClip(article, to: target)
                } else {
                    // Anything else: the passage itself, with the page it came from as its source line.
                    let source = includeMeta ? await AXService.shared.sourceReference(for: payload.originToken) : nil
                    msg = try await NoteIntegrationService.save(payload: payload, to: target, includeSourceMetadata: includeMeta, source: source)
                }
                succeed(payload, msg, duration: 2.8, tellsMore: true)
            } catch {
                self.showNoteSaveError(error)
            }
        }
    }

    private func executeTextTransform(_ op: TextTransformOperation, on payload: CapturePayload) {
        guard let raw = payload.text else { return }
        awaitSuccess(of: payload)
        Task { @MainActor in
            // Sorting, regex and Pangu passes over a long log can take a while: keep them off the main thread.
            let transformed = await Task.detached(priority: .userInitiated) { TextTransformations.apply(op, to: raw) }.value
            // Guard against erasing non-empty selections with empty or no-op identifier transforms (e.g. emoji/punctuation -> snake_case)
            if !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               transformed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                ToastHUDController.shared.show(
                    message: L("Selection has no characters convertible to \"\(op.title)\"", "选中内容不包含可转换为「\(op.title)」的有效字符"),
                    symbol: "info.circle"
                )
                return
            }
            self.applyTransformedOrCopy(transformed, on: payload, toastPrefix: op.title)
        }
    }

    private func applyTransformedOrCopy(_ output: String, on payload: CapturePayload, toastPrefix: String) {
        if payload.isEditable, let token = payload.originToken {
            awaitSuccess(of: payload)
            Task { @MainActor in
                let outcome = await AXService.shared.safelyReplaceOriginalSelection(token: token, with: output)
                switch outcome {
                case .replacedInPlace:
                    succeed(payload, L("Replaced in place (\(toastPrefix))", "已原地替换（\(toastPrefix)）"))
                case .copiedBecauseContextChanged(let msg):
                    ToastHUDController.shared.show(message: msg, symbol: "shield.lefthalf.filled")
                }
            }
        } else {
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(output, forType: .string)
            let preview = output.count > 36 ? String(output.prefix(36)) + "…" : output
            succeed(payload, L("Copied \(toastPrefix): \(preview)", "已复制 \(toastPrefix)：\(preview)"), tellsMore: true)
        }
    }

    func showDictionaryOverlay(_ word: String, near anchor: CGRect) {
        // AppKit closes the overlay when its host is ordered out. Keep a click-through
        // host at the selection after the action bar and its keyboard monitor are gone.
        let font = NSFont.systemFont(ofSize: 14)
        let text = NSAttributedString(string: word, attributes: [.font: font])
        let size = text.size()
        let center = CGPoint(x: anchor.midX, y: anchor.midY)
        let visible = AXService.screenContaining(appKitPoint: center)?.visibleFrame ?? NSScreen.main?.visibleFrame ?? anchor
        let frame = CGRect(
            x: max(visible.minX, min(center.x - size.width / 2, visible.maxX - size.width)),
            y: max(visible.minY, min(center.y - size.height / 2, visible.maxY - size.height)),
            width: size.width, height: size.height
        )
        let panel = FloatingTransientPanel(contentRect: frame)
        panel.animationBehavior = .none
        panel.ignoresMouseEvents = true
        lookupPanel = panel
        panel.orderFrontRegardless()
        panel.contentView?.showDefinition(
            for: text, range: NSRange(location: 0, length: text.length),
            options: [.presentationType: NSView.DefinitionPresentationType.overlay]
        ) { _ in NSPoint(x: 0, y: -font.descender) }
    }

    /// Lists every action this payload may show; picking one pins or unpins it for the source app.
    /// NSMenu type-select doubles as the search box.
    /// 「在句中解释」: sends only the containing sentence and the term to the user's default AI route.
    public func explainInSentence(term: String, source: TranslationSessionViewModel) {
        let word = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let sentence = SentenceContext.sentence(containing: word, in: source.sourceText) else {
            // Only a bare word: keep the system dictionary, never guess a context or read the page.
            if let encoded = word.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed), !word.isEmpty,
               let url = URL(string: "dict://\(encoded)") {
                NSWorkspace.shared.open(url)
            }
            return
        }
        var payload = source.payload
        payload.text = sentence
        payload.imageURL = nil
        payload.isEditable = false
        payload.originToken = nil
        guard let route = pickDefaultAIRoute(for: payload) else {
            ToastHUDController.shared.show(
                message: aiRouteUnavailableNote ?? L("No AI channel enabled yet. Enable one in Settings first.", "还没有可用的 AI 通道，请先在设置中启用"),
                symbol: "exclamationmark.triangle.fill",
                tint: .orange
            )
            return
        }
        startAI(CustomPromptAction(
            title: L("Explain in Context", "句中解释"), symbolName: "", supportedKinds: [.text],
            promptTemplate: SentenceContext.prompt(term: word, language: settings.answerLanguage)
        ), on: payload, with: route)
    }

    public func repeatLastOCRRegion() {
        Task { await brushController.rerunLastOCRRegion() }
    }

    private func presentColorFormatMenu(color: DetectedColorValue, of payload: CapturePayload) {
        let copyVal: (String, String) -> Void = { [weak self] label, value in
            self?.closeBar(pressedFor: payload)
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(value, forType: .string)
            self?.succeed(payload, L("Copied \(label): \(value)", "已复制 \(label)：\(value)"), symbol: "paintpalette.fill", tellsMore: true)
        }
        NativeFloatingMenuHelper.shared.presentEntries([
            .init(title: L("Copy HEX", "复制 HEX"), subtitle: color.hexString, symbol: "number") { copyVal("HEX", color.hexString) },
            .init(title: L("Copy RGB", "复制 RGB"), subtitle: color.rgbString, symbol: "paintpalette") { copyVal("RGB", color.rgbString) },
            .init(title: L("Copy HSL", "复制 HSL"), subtitle: color.hslString, symbol: "circle.lefthalf.filled") { copyVal("HSL", color.hslString) },
            .init(title: L("Copy OKLCH", "复制 OKLCH"), subtitle: color.oklchString, symbol: "circle.hexagongrid") { copyVal("OKLCH", color.oklchString) },
            .init(title: L("Copy SwiftUI Color", "复制 SwiftUI Color"), subtitle: color.swiftUIString, symbol: "swift") { copyVal("SwiftUI", color.swiftUIString) }
        ])
    }

    private func presentNativeShareSheet(for payload: CapturePayload, fromPersistentCard: Bool) {
        var items: [Any] = []
        if payload.primaryKind == .image, let url = payload.imageURL, let img = recentCaptures.loadNSImage(at: url) {
            items.append(img)
        } else if let text = payload.text, !text.isEmpty {
            items.append(text)
        }
        guard !items.isEmpty else { return }

        let anchorWindow = fromPersistentCard ? topImagePanel : selectionPanel
        guard let view = anchorWindow?.contentView else {
            if let text = payload.text {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }
            return
        }
        let picker = NSSharingServicePicker(items: items)
        let localRect = CGRect(x: view.bounds.midX - 10, y: view.bounds.midY - 10, width: 20, height: 20)
        picker.show(relativeTo: localRect, of: view, preferredEdge: .minY)
    }

    // MARK: - Dedicated Bob-Style Translation Window

    /// `takesFocus`: opened from the keyboard, so ⌘↩, ⌘R and Esc work without a click first.
    private func presentTranslationPanel(for payload: CapturePayload, takesFocus: Bool = false) {
        dismissTranslationPanel()
        let vm = TranslationSessionViewModel(payload: payload, settings: settings)
        self.activeTranslationVM = vm
        self.lastTranslationAnchorPayload = payload
        presentTranslationPanel(vm: vm, near: payload)
        if takesFocus { translationPanel?.makeKeyAndOrderFront(nil) }
        vm.runTranslation(settings: settings)
    }

    /// An empty translation window to type in. The last one comes back with its text, so hiding it never loses a draft.
    public func presentInputTranslation() {
        if activeTranslationVM?.isInput == true {
            reopenActiveTranslationSession()
        } else {
            let screen = AXService.screenContaining(appKitPoint: NSEvent.mouseLocation) ?? NSScreen.main ?? NSScreen.screens.first
            let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
            presentTranslationPanel(for: CapturePayload(
                source: .keyboardSelection, text: "",
                anchorRectOnScreen: CGRect(x: visible.midX, y: visible.maxY - visible.height * 0.2, width: 1, height: 1),
                screenFrame: screen?.frame ?? visible
            ))
        }
        translationPanel?.makeKeyAndOrderFront(nil)
    }

    /// 「翻译并替换」: no window, only a strip under the selection. The write goes through the same check as every other
    /// replacement, so a selection that changed meanwhile gets the translation on the clipboard instead.
    private func translateAndReplace(_ payload: CapturePayload) {
        guard payload.isEditable, payload.originToken != nil else { // nothing to replace: show it instead
            presentTranslationPanel(for: payload, takesFocus: true)
            return
        }
        dismissTranslationPanel()
        let vm = TranslationSessionViewModel(payload: payload, settings: settings)
        activeTranslationVM = vm
        lastTranslationAnchorPayload = payload
        let panel = FloatingTransientPanel(contentRect: .zero)
        replaceStripPanel = panel
        installResultView(in: panel, near: payload) { _ in
            TranslationReplaceStrip(vm: vm, settings: settings, onOpen: { [weak self] in
                self?.reopenActiveTranslationSession()
            }, onCancel: { [weak self] in
                self?.dismissTranslationPanel()
            })
        }
        panel.orderFrontRegardless()
        vm.onFinish = { [weak self, weak vm] in
            guard let self, let vm, vm.canActOnTranslation else { return } // an error stays on the strip
            self.dismissReplaceStrip()
            self.applyTransformedOrCopy(vm.replacementText, on: payload, toastPrefix: L("Translate", "翻译"))
        }
        vm.runTranslation(settings: settings)
    }

    /// Puts a copy of the screenshot with its text translated on top of the card stack; ‹ › goes back to the original.
    private func translateImage(_ payload: CapturePayload, isFromPersistentImageCard: Bool) {
        guard let url = payload.imageURL, !translatingImages.contains(url),
              let image = recentCaptures.loadNSImage(at: url)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        translatingImages.insert(url)
        let progress = L("Translating the image…", "正在翻译图片…")
        ToastHUDController.shared.show(message: progress, symbol: "character.bubble", duration: 120)
        Task { @MainActor in
            defer {
                translatingImages.remove(url)
                ToastHUDController.shared.dismiss(ifShowing: progress)
            }
            do {
                let lines = try await Task.detached(priority: .userInitiated) {
                    let options = VisionOCRService.fullImageOptions(languages: ["zh-Hans", "zh-Hant", "en-US", "ja-JP", "ko-KR"], accurate: true, tables: false)
                    return try VisionHelperClient.perform(text: options, on: image).lines
                }.value
                let blocks = ImageTranslation.blocks(from: lines, width: image.width, height: image.height)
                guard !blocks.isEmpty else {
                    ToastHUDController.shared.show(message: L("No text detected in image", "图片中未识别到文字"), symbol: "text.magnifyingglass")
                    return
                }
                let texts = blocks.map(\.text), s = settings
                // One direction for the whole picture: a single word in another language must not turn around by itself.
                let target = TranslationServiceRouter.resolveEffectiveTarget(for: texts.joined(separator: "\n"), requestedTarget: .auto, pair: s.translationPair).target
                let translations = try await ImageTranslation.translate(texts) { text in
                    try await TranslationServiceRouter.translate(
                        text: text, targetLanguage: target, pair: s.translationPair, provider: s.activeTranslationProvider, preferredAIRoute: s.aiRoute,
                        cliConfigs: s.cliConfigs, apiProviders: s.apiProviders, activeAPIProviderID: s.activeAPIProviderID
                    ).translatedText
                }
                let result = try await Task.detached(priority: .userInitiated) {
                    try ImageTranslation.render(image, blocks: blocks, translations: translations)
                }.value
                guard let newURL = await recentCaptures.saveCGImageInBackground(result, prefix: "translated") else { throw ImageTranslation.DrawingError() }
                // Closed or redacted meanwhile: a copy of the old picture must not come back.
                if isFromPersistentImageCard, !topImageStack.contains(where: { $0.id == payload.id && $0.imageURL == url }) {
                    try? FileManager.default.removeItem(at: newURL)
                    return
                }
                presentCapturedPayload(CapturePayload(
                    source: payload.source, imageURL: newURL, imageSize: payload.imageSize, sourceBundleID: payload.sourceBundleID, sourceAppName: payload.sourceAppName,
                    anchorRectOnScreen: payload.anchorRectOnScreen, screenFrame: payload.screenFrame
                ), image: NSImage(cgImage: result, size: payload.imageSize ?? CGSize(width: result.width, height: result.height)))
            } catch {
                ToastHUDController.shared.show(
                    message: L("Could not translate the image: \(error.localizedDescription)", "图片翻译失败：\(error.localizedDescription)"),
                    symbol: "exclamationmark.triangle", tint: .orange, duration: 3.2
                )
            }
        }
    }

    private func saveTranslationToNote(_ vm: TranslationSessionViewModel) {
        guard vm.canActOnTranslation else { return }
        var note = vm.payload
        note.text = vm.sourceText + "\n\n" + vm.translatedText
        executeSaveToNote(target: settings.activeNoteTarget, on: note)
    }

    /// ⌘ shortcuts of the translation window. Text editing keys (⌘C, ⌘A…) stay with the field.
    private func handleTranslationKey(_ event: NSEvent, vm: TranslationSessionViewModel) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        let isReturn = event.keyCode == 36 || event.keyCode == 76
        if isReturn, flags.isEmpty || flags == .shift, let field = translationPanel?.firstResponder as? NSTextView, field.isEditable, !field.hasMarkedText() {
            if flags.isEmpty {
                vm.runTranslation(settings: settings) // the field itself would select everything, and the next letter would erase it
            } else {
                field.insertNewlineIgnoringFieldEditor(nil)
            }
            return true
        }
        if isReturn, flags == .command, vm.hasUntranslatedEdit { // ⌘↩ replaces; after an edit the new text comes first
            vm.runTranslation(settings: settings)
            return true
        }
        guard flags.subtracting(.shift) == .command else { return false }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "r": vm.runTranslation(settings: settings)
        case "p": vm.isPinned.toggle()
        case "s": saveTranslationToNote(vm)
        case "+", "=": TranslationPopoverView.changeFontSize(by: 1)
        case "-": TranslationPopoverView.changeFontSize(by: -1)
        case "0": TranslationPopoverView.changeFontSize(by: 0)
        default: return false
        }
        return true
    }

    public func presentPreviewTranslation(payload: CapturePayload) {
        dismissTranslationPanel()
        let vm = TranslationSessionViewModel(payload: payload, settings: settings)
        vm.setPreviewResult(
            translated: "PopAllInOne is a native macOS productivity tool featuring Liquid Glass aesthetics, single-stroke desktop brush OCR, and customizable service providers.",
            detectedCode: "zh-Hans"
        )
        self.activeTranslationVM = vm
        self.lastTranslationAnchorPayload = payload
        presentTranslationPanel(vm: vm, near: payload)
    }

    private func presentTranslationPanel(vm: TranslationSessionViewModel, near payload: CapturePayload) {
        let panel = FloatingTransientPanel(contentRect: CGRect(x: 0, y: 0, width: 450, height: 260))
        panel.becomesKeyOnlyIfNeeded = false // a click anywhere on it makes its ⌘ keys work
        panel.onCloseRequest = { [weak self, weak panel] in
            guard let self, self.translationPanel === panel else { return }
            self.dismissTranslationPanel()
        }
        panel.onKeyDown = { [weak self, weak vm] event in
            guard let self, let vm else { return false }
            return self.handleTranslationKey(event, vm: vm)
        }
        let view = TranslationPopoverView(
            vm: vm,
            settings: settings,
            onClose: { [weak self] in
                self?.dismissTranslationPanel()
            },
            onSaveToNote: { [weak self] in self?.saveTranslationToNote(vm) }
        )
        let hosting = FirstMouseHostingView(rootView: view)
        hosting.layoutSubtreeIfNeeded()
        let size = hosting.fittingSize

        let screen = AXService.screenContaining(appKitPoint: CGPoint(x: payload.anchorRectOnScreen.midX, y: payload.anchorRectOnScreen.midY))
            ?? NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? payload.screenFrame

        let x = min(max(payload.anchorRectOnScreen.midX - size.width * 0.5, visible.minX + 10), visible.maxX - size.width - 10)
        var y = payload.anchorRectOnScreen.minY - size.height - 6
        if y < visible.minY + 12 {
            y = min(visible.maxY - size.height - 12, payload.anchorRectOnScreen.maxY + 8)
        }

        panel.setFrame(CGRect(origin: CGPoint(x: x, y: y), size: size), display: true)
        panel.contentView = hosting
        panel.orderFrontRegardless()
        self.translationPanel = panel
    }

    // MARK: - Security-Graded Plugin Selection & Package Install

    /// Opens `.paio` files from Finder, a browser download, drag-and-drop, or the Workshop picker.
    /// Every plugin goes through the mandatory full-source review window before it is saved.
    public func importPluginPackageFiles(_ urls: [URL]) {
        var errors: [String] = []
        for url in urls where url.isFileURL {
            do {
                let file = try PluginPackageIO.load(from: url)
                PluginReviewWindowController.shared.presentReview(for: file.plugin, source: file.source)
            } catch {
                errors.append(L("\(url.lastPathComponent): \(error.localizedDescription)", "\(url.lastPathComponent)：\(error.localizedDescription)"))
            }
        }
        if let firstError = errors.first {
            let suffix = errors.count > 1
                ? L(" (\(errors.count - 1) more failed)", "（另有 \(errors.count - 1) 个文件失败）")
                : ""
            ToastHUDController.shared.show(
                message: L("Cannot install \(firstError)\(suffix)", "无法安装 \(firstError)\(suffix)"),
                symbol: "exclamationmark.triangle.fill",
                tint: .orange,
                duration: 4.0
            )
        }
    }

    private func handleSelectionPluginInstallAttempt(rawText: String) {
        do {
            let declarativePlugin = try PluginParser.parseForSelectionInstall(rawText)
            if let onShowPluginReviewDialog {
                onShowPluginReviewDialog(declarativePlugin, .selectionSnippet)
            } else {
                PluginReviewWindowController.shared.presentReview(for: declarativePlugin, source: .selectionSnippet)
            }
        } catch let PluginParseError.scriptBlockedFromSelectionInstall(scriptPlugin) {
            ToastHUDController.shared.show(
                message: L(
                    "Script plugins cannot be installed directly from selection; opened in Plugins so you can inspect the code before saving",
                    "含脚本的插件不能划选安装，已在插件页打开，看过代码后可以保存"
                ),
                symbol: "lock.shield.fill",
                duration: 3.8
            )
            onOpenSettingsTab?(SettingsWindowController.workshopTab, scriptPlugin.rawSource)
        } catch {
            ToastHUDController.shared.show(
                message: error.localizedDescription,
                symbol: "exclamationmark.triangle.fill",
                duration: 3.2
            )
        }
    }

    /// Collects what the plugin still needs from the user, then runs it.
    private func runInstalledPlugin(_ plugin: PluginDefinition, on payload: CapturePayload) {
        withOptions(of: plugin) { [weak self] in
            guard let self, let question = plugin.question else {
                self?.runInstalledPlugin(plugin, on: payload, answer: nil)
                return
            }
            if question.kind == .choice {
                NativeFloatingMenuHelper.shared.presentEntries([.header(question.label)] + question.choices.map { choice in
                    .init(title: choice.label) { [weak self] in self?.runInstalledPlugin(plugin, on: payload, answer: choice.value) }
                })
            } else {
                let session = AskQuestionSession(question: question.defaultValue, hint: question.label, canBeEmpty: question.isOptional)
                self.presentAskPanel(for: payload, session: session) { [weak self] session in
                    self?.runInstalledPlugin(plugin, on: payload, answer: session.trimmedQuestion)
                }
            }
        }
    }

    /// Goes on once every required option of the plugin has a value, and asks for what is missing first.
    private func withOptions(of plugin: PluginDefinition?, _ goOn: @escaping () -> Void) {
        guard let plugin, let missing = pluginStore.missingOption(of: plugin) else { return goOn() }
        ToastHUDController.shared.show(message: L("\"\(plugin.name)\" needs \(missing.label) first", "「\(plugin.name)」需要先填写\(missing.label)"), symbol: "slider.horizontal.3")
        PluginOptionsWindowController.shared.present(plugin, onSaved: { [weak self] in self?.withOptions(of: plugin, goOn) })
    }

    private func runInstalledPlugin(_ plugin: PluginDefinition, on payload: CapturePayload, answer: String?) {
        let inputs = pluginStore.inputs(for: plugin, answer: answer)
        let values = inputs.values(for: plugin, payload: payload)
        if let template = plugin.promptTemplate {
            askWithPlugin(plugin, template: template, values: values, on: payload, answer: answer)
            return
        }
        switch plugin.execution {
        case .openURL(let template):
            if let url = PluginRunner.renderURLTemplate(template, text: payload.text ?? "", values: values) {
                NSWorkspace.shared.open(url)
            } else {
                ToastHUDController.shared.show(message: L("Invalid URL template", "无效的 URL 模板"), symbol: "exclamationmark.triangle")
            }

        case .aiPrompt:
            break // has a `promptTemplate`

        case .shell, .python, .appleScript, .javaScript:
            guard plugin.permissions.contains(.ai) else { // the review window said what else it can reach
                runScript(plugin, on: payload, inputs: inputs, sendsSecrets: false)
                return
            }
            reviewSecrets(in: payload, recipient: L("your default AI", "你的默认 AI"), detail: plugin.name) { [weak self] reviewed, sendsSecrets in
                self?.runScript(plugin, on: reviewed, inputs: inputs, sendsSecrets: sendsSecrets)
            }
        }
    }

    /// Runs a script for its result. It goes on after the bar is gone, so it always has something on screen that stops it.
    private func runScript(_ plugin: PluginDefinition, on payload: CapturePayload, inputs: PluginInputs, sendsSecrets: Bool) {
        let vm = StreamingSessionViewModel(channelTitle: plugin.name, trustBadge: .plugin, payload: payload)
        vm.isOneShot = true
        vm.answerer = plugin.name
        let host = pluginHost(for: vm, sendsSecrets: sendsSecrets)
        if plugin.outputHandling == .panel {
            vm.runnerClosure = { _, onChunk in
                _ = try await PluginRunner.run(plugin, payload: payload, inputs: inputs, host: host, onChunk: onChunk)
            }
            presentStreamingPanel(vm: vm, near: payload)
            vm.startInitialPrompt("")
            return
        }
        guard scriptRuns[plugin.id]?.vm.isStreaming != true else { // a double click must not do everything twice
            ToastHUDController.shared.show(message: L("\"\(plugin.name)\" is still running", "「\(plugin.name)」还在运行"), symbol: "hourglass")
            return
        }
        endScript(plugin.id)
        awaitSuccess(of: payload)
        scriptRuns[plugin.id] = (vm, nil)
        var output = PluginRunner.Output()
        vm.runnerClosure = { _, onChunk in output = try await PluginRunner.run(plugin, payload: payload, inputs: inputs, host: host, onChunk: onChunk) }
        vm.onFinish = { [weak self, weak vm] in
            guard let self, let vm else { return }
            if let error = vm.errorMessage {
                guard self.scriptRuns[plugin.id]?.strip == nil else { return } // stays on the strip, where a click shows all of it
                self.endScript(plugin.id)
                ToastHUDController.shared.show(message: error, symbol: "xmark.octagon.fill", duration: 3.5)
                return
            }
            self.endScript(plugin.id)
            if self.activeStreamingVM === vm, vm.latestAssistantResponse.isEmpty { self.dismissStreamingPanel() } // opened from the strip, and nothing to read
            Task { await self.handlePluginOutput(output, of: plugin, payload: payload) }
        }
        vm.startInitialPrompt("")
        // Most scripts are done by then, and nothing flashes up.
        DispatchQueue.main.asyncAfter(deadline: .now() + BarPulse.patience) { [weak self, weak vm] in
            guard let self, let vm, vm.isStreaming, self.scriptRuns[plugin.id]?.vm === vm else { return }
            self.showScriptStrip(vm, pluginID: plugin.id)
        }
    }

    private func showScriptStrip(_ vm: StreamingSessionViewModel, pluginID: String) {
        let panel = FloatingTransientPanel(contentRect: .zero)
        installResultView(in: panel, near: vm.payload) { _ in
            RewriteStrip(vm: vm, settings: settings, cancelHelp: L("Stop", "停止"), onOpen: { [weak self] in
                self?.scriptRuns[pluginID]?.strip?.orderOut(nil)
                self?.scriptRuns[pluginID]?.strip = nil
                self?.presentStreamingPanel(vm: vm, near: vm.payload)
            }, onCancel: { [weak self] in
                vm.stopStreaming()
                self?.endScript(pluginID)
            })
        }
        panel.orderFrontRegardless()
        scriptRuns[pluginID]?.strip = panel
    }

    private func endScript(_ pluginID: String) {
        scriptRuns.removeValue(forKey: pluginID)?.strip?.orderOut(nil)
    }

    /// Answers the `pop` command of a running script. `sendsSecrets`: the user saw that the selection holds some, and sends it as it is.
    private func pluginHost(for vm: StreamingSessionViewModel, sendsSecrets: Bool) -> PluginHost {
        var host = PluginHost()
        host.status = { [weak vm] text in Task { @MainActor in vm?.activity = text } }
        host.open = { url in _ = await MainActor.run { NSWorkspace.shared.open(url) } }
        host.ask = { [weak self, weak vm] prompt, image in
            guard let self, let vm else { throw CancellationError() }
            return try await self.answerPlugin(prompt, image: image, sendsSecrets: sendsSecrets, for: vm)
        }
        return host
    }

    /// `pop ask`: one answer from the AI that also rewrites text in place. Shown while it takes, unless the script says something itself.
    func answerPlugin(_ prompt: String, image: Data?, sendsSecrets: Bool, for vm: StreamingSessionViewModel) async throws -> String {
        let text = sendsSecrets ? prompt : await Task.detached { SensitiveImageDetector.maskSecrets(in: prompt).masked }.value
        var asked = CapturePayload(source: image == nil ? .historyReplay : .brushLasso, text: text, anchorRectOnScreen: .zero, screenFrame: .zero)
        if let image {
            guard NSBitmapImageRep(data: image) != nil else { throw AgentSocketError(L("The picture cannot be read", "图片无法读取")) }
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("PopAsk_\(UUID().uuidString)")
            guard CaptureImageCodec.writeAtomicPrivateFile(image, to: file) else { throw AgentSocketError(L("The picture cannot be read", "图片无法读取")) }
            asked.imageURL = file
        }
        defer { if let file = asked.imageURL { try? FileManager.default.removeItem(at: file) } }
        guard let route = settings.inPlaceRoute(in: buildAIRouteMenuItems(for: asked)) else {
            throw AgentSocketError(L(
                "None of your AIs can answer this in the background. Connect a command-line AI or an API in Settings › AI & Services.",
                "没有可在后台回答的 AI，请在「设置 › AI 与服务」中连接命令行 AI 或 API"
            ))
        }
        let waiting = L("Asking \(route.title)…", "正在询问 \(route.title)…")
        if vm.activity.isEmpty { vm.activity = waiting }
        defer { if vm.activity == waiting { vm.activity = "" } }
        let answer = ProviderStringCollector()
        try await stream(text, about: asked, from: route) { answer.append($0) }
        return answer.value
    }

    /// The default AI, when that is a plugin, for work without a window such as translation.
    func askDefaultPluginAI(_ prompt: String, onChunk: @escaping @Sendable (String) -> Void) async throws {
        let payload = CapturePayload(source: .historyReplay, text: prompt, anchorRectOnScreen: .zero, screenFrame: .zero)
        guard let route = settings.defaultAIRoute(in: buildAIRouteMenuItems(for: payload)), route.answersHere else {
            throw AgentSocketError(L("The plugin that is your default AI is not installed, or opens in Terminal. Choose another AI in Settings.", "作为默认 AI 的插件未安装，或只能在终端中打开，请在设置中选择其他 AI"))
        }
        try await stream(prompt, about: payload, from: route, onChunk: onChunk)
    }

    private func stream(_ prompt: String, about payload: CapturePayload, from route: AIRouteMenuItem, onChunk: @escaping @Sendable (String) -> Void) async throws {
        let vm = StreamingSessionViewModel(channelTitle: "", trustBadge: .isolatedPureQA, payload: payload)
        guard connect(vm, to: route, title: nil), let run = vm.runnerClosure else {
            throw AgentSocketError(L("\"\(route.title)\" is unavailable", "「\(route.title)」当前不可用"))
        }
        try await run([("user", prompt)], onChunk)
    }

    /// Sends a plugin's prompt to the AI it names, or to the default one.
    private func askWithPlugin(_ plugin: PluginDefinition, template: String, values: [String: String], on payload: CapturePayload, answer: String?) {
        // The selection goes in last, after secrets were looked for, so nothing in it is ever read as a placeholder.
        var prompt: String? = PluginTemplate.render(template, values.merging(["text": "{{input}}"]) { $1 })
        if plugin.execution.isScriptSubprocess, payload.primaryKind == .image { prompt = nil } // the usual question about a screenshot
        let canReplace = plugin.outputHandling == .replace && payload.isEditable && payload.originToken != nil && payload.primaryKind == .text
        let route: AIRouteMenuItem?
        if plugin.isScriptPlugin {
            route = pluginRoute(plugin, material: AIRecipient.material(text: payload.text, hasImage: payload.imageURL != nil), answer: answer)
            if prompt == nil { prompt = mainAIAction(for: payload).promptTemplate }
        } else if let app = plugin.appBundleID {
            route = desktopAppRoute(bundleID: app, for: payload)
            guard route != nil else { return }
        } else {
            route = (canReplace ? inPlaceRoute(for: payload) : nil) ?? pickDefaultAIRoute(for: payload)
        }
        guard let route else {
            ToastHUDController.shared.show(
                message: aiRouteUnavailableNote ?? L("No AI channel enabled yet. Enable one in Settings first.", "还没有可用的 AI 通道，请先在设置中启用"),
                symbol: "exclamationmark.triangle.fill",
                tint: .orange
            )
            return
        }
        let action = CustomPromptAction(title: plugin.name, symbolName: "", supportedKinds: [.text], promptTemplate: prompt ?? "{{input}}")
        if canReplace, route.answersHere {
            rewriteInPlace(action, on: payload, with: route)
        } else if answer != nil { // the user has just been asked
            executeAIRoute(route, on: payload, customPromptTemplate: action.promptTemplate, customTitle: plugin.name)
        } else {
            startAI(action, on: payload, with: route)
        }
    }

    /// Only an AI app the app knows how to fill in, or one the user added in Settings: the prompt is pasted and Return is
    /// pressed, which in any other app could do anything. Nil after saying what is wrong.
    private func desktopAppRoute(bundleID: String, for payload: CapturePayload) -> AIRouteMenuItem? {
        let known = DesktopAppAIRunner.discoverTargets(customTargets: settings.customDesktopAITargets)
            .first { $0.bundleID.caseInsensitiveCompare(bundleID) == .orderedSame }
        guard let known, known.isInstalledLocally else {
            ToastHUDController.shared.show(
                message: known.map { L("\($0.name) is not installed on this Mac", "当前 Mac 未安装 \($0.name)") }
                    ?? L("\(bundleID) is not one of your AI apps. Add it in Settings › AI & Services › AI first.", "\(bundleID) 不在你的 AI 应用中，请先在「设置 › AI 与服务 › AI 连接」中添加"),
                symbol: "exclamationmark.triangle.fill", tint: .orange, duration: 3.5
            )
            return nil
        }
        return AIRouteMenuItem(id: "route.app.\(known.id)", title: known.name, subtitle: "", symbolName: "arrow.up.forward.app", trustBadge: .externalApp, isInstalledApp: true)
    }

    private func handlePluginOutput(_ result: PluginRunner.Output, of plugin: PluginDefinition, payload: CapturePayload) async {
        let output = result.text, pluginName = plugin.name
        switch plugin.outputHandling {
        case .none, .terminal, .badge: // a badge has no button that could lead here
            succeed(payload, L("\"\(pluginName)\" finished", "「\(pluginName)」执行完成"))
        case .copy:
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(output, forType: .string)
            succeed(payload, L("\"\(pluginName)\" output copied to clipboard", "「\(pluginName)」输出已复制到剪贴板"))
        case .replace:
            let outcome = await AXService.shared.safelyReplaceOriginalSelection(token: payload.originToken, with: output)
            if case .copiedBecauseContextChanged(let reason) = outcome {
                ToastHUDController.shared.show(message: reason, symbol: "shield.lefthalf.filled")
            } else {
                succeed(payload, L("Replaced original text", "已替换原文"))
            }
        case .toast:
            let msg = output.isEmpty ? L("\"\(pluginName)\" finished", "「\(pluginName)」执行完成") : String(output.prefix(120))
            succeed(payload, msg, tellsMore: !output.isEmpty)
        case .panel:
            presentStaticResultInStreamingPanel(title: pluginName, text: output, payload: payload)
        case .ai:
            guard !output.isEmpty else {
                ToastHUDController.shared.show(message: L("\"\(pluginName)\" printed nothing to send", "「\(pluginName)」没有输出可发送的内容"), symbol: "exclamationmark.triangle")
                return
            }
            // As the text, not the template: what a script prints is checked for secrets like a selection. Only that is sent.
            var asked = payload
            asked.text = output
            asked.imageURL = nil
            asked.originToken = nil
            guard let route = pickDefaultAIRoute(for: asked) else {
                ToastHUDController.shared.show(
                    message: aiRouteUnavailableNote ?? L("No AI channel enabled yet. Enable one in Settings first.", "还没有可用的 AI 通道，请先在设置中启用"),
                    symbol: "exclamationmark.triangle.fill", tint: .orange
                )
                return
            }
            guard !settings.sendsToAIDirectly else {
                return executeAIRoute(route, on: asked, customPromptTemplate: "{{input}}", customTitle: pluginName)
            }
            // The script wrote the whole request, so all of it is in the field; nothing else goes along.
            var alone = asked
            alone.text = nil
            presentAskPanel(for: payload, session: AskQuestionSession(
                action: CustomPromptAction(title: pluginName, symbolName: "", supportedKinds: [.text], promptTemplate: output),
                route: route, routes: buildAIRouteMenuItems(for: alone)
            )) { [weak self] session in
                guard let route = session.route else { return }
                asked.text = session.trimmedQuestion
                self?.executeAIRoute(route, on: asked, customPromptTemplate: "{{input}}", customTitle: pluginName)
            }
        case .image:
            await presentPluginImage(result.image, of: plugin, payload: payload)
        }
    }

    /// Shows a picture a plugin made as a screenshot card, with everything a card can do.
    private func presentPluginImage(_ data: Data?, of plugin: PluginDefinition, payload: CapturePayload) async {
        let image = await Task.detached(priority: .userInitiated) { () -> CGImage? in
            guard let data, let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = info[kCGImagePropertyPixelWidth] as? Int, let height = info[kCGImagePropertyPixelHeight] as? Int,
                  (1...16_384).contains(width), (1...16_384).contains(height) else { return nil } // a tiny file can claim a huge size
            return CGImageSourceCreateImageAtIndex(source, 0, nil)
        }.value
        guard let image, let url = await recentCaptures.saveCGImageInBackground(image, prefix: "plugin") else {
            ToastHUDController.shared.show(message: L("\"\(plugin.name)\" did not create a readable picture", "「\(plugin.name)」生成的图片无法读取"), symbol: "exclamationmark.triangle.fill", tint: .orange)
            return
        }
        let size = CGSize(width: image.width, height: image.height)
        presentCapturedPayload(CapturePayload(
            source: payload.source, imageURL: url, imageSize: size, sourceBundleID: payload.sourceBundleID, sourceAppName: payload.sourceAppName,
            anchorRectOnScreen: payload.anchorRectOnScreen, screenFrame: payload.screenFrame
        ), image: NSImage(cgImage: image, size: size))
    }

    // MARK: - AI Route Execution

    /// Suspected keys / tokens / passwords never leave silently: mask (default) or send as is, by explicit choice.
    private func reviewSecrets(in payload: CapturePayload, recipient: String, detail: String, then send: @escaping (_ reviewed: CapturePayload, _ sendsSecrets: Bool) -> Void) {
        let (masked, count) = SensitiveImageDetector.maskSecrets(in: payload.text ?? "")
        guard count > 0 else { return send(payload, false) }
        let maskToken = SensitiveImageDetector.maskPlaceholder
        NativeFloatingMenuHelper.shared.presentEntries([
            .header(L("Selection contains \(count) suspected secret(s)", "选中内容含 \(count) 处疑似密钥或密码")),
            .init(
                title: L("Redact and Send", "遮盖后发送"),
                subtitle: L("Replace with \(maskToken) and send to \(recipient)", "替换为 \(maskToken)，发给 \(recipient)"),
                symbol: "eye.slash"
            ) {
                var safe = payload
                safe.text = masked
                safe.isEditable = false // an answer to the redacted text would write "\(maskToken)" over the user's secret
                safe.originToken = nil
                send(safe, false)
            },
            .init(title: L("Send Unmodified", "仍然原样发送"), subtitle: detail, symbol: "exclamationmark.triangle") { send(payload, true) }
        ])
    }

    private func plugin(of route: AIRouteMenuItem) -> PluginDefinition? { route.pluginID.flatMap(pluginStore.plugin(id:)) }

    public func executeAIRoute(
        _ route: AIRouteMenuItem,
        on payload: CapturePayload,
        customPromptTemplate: String,
        customTitle: String? = nil,
        question: String? = nil,
        submits: Bool = true, // false: only fills an AI app's input field, for the user to go on there
        secretsReviewed: Bool = false
    ) {
        if !secretsReviewed {
            reviewSecrets(in: payload, recipient: route.title, detail: route.subtitle) { [weak self] reviewed, _ in
                self?.executeAIRoute(route, on: reviewed, customPromptTemplate: customPromptTemplate, customTitle: customTitle, question: question, submits: submits, secretsReviewed: true)
            }
            return
        }
        if let plugin = plugin(of: route), pluginStore.missingOption(of: plugin) != nil {
            withOptions(of: plugin) { [weak self] in
                self?.executeAIRoute(route, on: payload, customPromptTemplate: customPromptTemplate, customTitle: customTitle, question: question, submits: submits, secretsReviewed: true)
            }
            return
        }
        let initialPrompt = composePrompt(payload: payload, template: customPromptTemplate)

        if route.id.hasPrefix("route.app.") {
            let targetID = String(route.id.dropFirst("route.app.".count))
            if let target = DesktopAppAIRunner.discoverTargets(customTargets: settings.customDesktopAITargets).first(where: { $0.id == targetID }) {
                DesktopAppAIRunner.send(
                    text: initialPrompt, imageURL: payload.imageURL,
                    autoSubmit: submits, to: target
                )
            }
            return
        }

        if route.id.hasPrefix("route.cli."),
           let cli = settings.cliConfigs.first(where: { "route.cli.\($0.id)" == route.id && $0.isEnabled }), cli.displayMode == .terminalSession {
            do {
                try CLIAIRunner.launchInTerminal(
                    cli: cli,
                    prompt: initialPrompt,
                    imageURL: payload.imageURL,
                    preferredTerminalBundleID: settings.preferredTerminalBundleID
                )
            } catch {
                ToastHUDController.shared.show(message: error.localizedDescription, symbol: "exclamationmark.triangle")
            }
            return
        }

        if route.isPlugin, !route.answersHere {
            openPluginInTerminal(route, prompt: initialPrompt, payload: payload)
            return
        }

        guard let vm = makeAISession(with: route, on: payload, template: customPromptTemplate, title: customTitle, question: question) else { return }
        presentStreamingPanel(vm: vm, near: payload)
        vm.startInitialPrompt(initialPrompt)
    }

    /// A conversation with an AI whose answers come back here, able to move to another AI later. Nil (and a hint) when that AI is gone.
    private func makeAISession(with route: AIRouteMenuItem, on payload: CapturePayload, template: String, title: String?, question: String? = nil) -> StreamingSessionViewModel? {
        let vm = StreamingSessionViewModel(channelTitle: "", trustBadge: .isolatedPureQA, payload: payload)
        vm.question = question
        guard connect(vm, to: route, title: title) else { return nil }
        vm.onSwitchRoute = { [weak self, weak vm] other in
            guard let self, let vm else { return }
            vm.stopStreaming()
            // Another recipient is another decision about keys and passwords, so with some of those it starts over and asks again.
            let hasSecrets = SensitiveImageDetector.maskSecrets(in: vm.turns.map(\.text).joined(separator: "\n")).count > 0
            if other.answersHere, !hasSecrets {
                self.withOptions(of: self.plugin(of: other)) { [weak self, weak vm] in
                    if let self, let vm, self.connect(vm, to: other, title: title) { vm.regenerate() }
                }
            } else {
                self.executeAIRoute(other, on: payload, customPromptTemplate: template, customTitle: title, question: question)
            }
        }
        return vm
    }

    /// `output: terminal`, which the parser accepts only together with `permissions: full`.
    private func openPluginInTerminal(_ route: AIRouteMenuItem, prompt: String, payload: CapturePayload) {
        guard let plugin = plugin(of: route), plugin.hasFullAccess, let command = plugin.command else { return }
        do {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("PopAllInOneTerm_\(UUID().uuidString.prefix(8))", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var imagePath: String?
            if let png = try AIImageAttachment.read(payload.imageURL) {
                let file = folder.appendingPathComponent("capture.png")
                try png.write(to: file)
                imagePath = file.path
            }
            let values = pluginStore.inputs(for: plugin, answer: route.pluginAnswer).values(for: plugin, payload: payload)
            var words = try PluginCommand.arguments(command, values: values, prompt: prompt, imagePath: imagePath).words
            words[0] = try PluginRunner.executable(words[0], for: plugin)
            try CLIAIRunner.launchInTerminal(words: words, in: folder, preferredTerminalBundleID: settings.preferredTerminalBundleID)
        } catch {
            ToastHUDController.shared.show(message: error.localizedDescription, symbol: "exclamationmark.triangle")
        }
    }

    private func connect(_ vm: StreamingSessionViewModel, to route: AIRouteMenuItem, title customTitle: String?) -> Bool {
        let payload = vm.payload
        if route.id.hasPrefix("route.cli.") {
            let cliID = String(route.id.dropFirst("route.cli.".count))
            guard let cli = settings.cliConfigs.first(where: { $0.id == cliID && $0.isEnabled }) else {
                ToastHUDController.shared.show(
                    message: L("Selected AI CLI tool is disabled or missing. Enable it in Settings first.", "所选 AI CLI 工具已停用或不存在，请在设置中确认后启用"),
                    symbol: "exclamationmark.triangle.fill",
                    tint: .orange
                )
                return false
            }
            let expectedExec = cli.executableNameOrPath
            let expectedTemplate = cli.customCommandTemplate
            let expectedMode = cli.displayMode
            vm.channelTitle = customTitle.map { "\($0) · \(cli.name)" } ?? cli.name
            vm.answerer = cli.name
            vm.trustBadge = cli.trustBadge
            vm.runnerClosure = { [weak self] messages, onChunk in
                // Re-validate LIVE CLI configuration before EVERY turn (including follow-ups!) so disabling or editing revokes execution immediately!
                let liveCLI: CLIToolConfig = try await MainActor.run {
                    guard let self,
                          let current = self.settings.cliConfigs.first(where: { $0.id == cliID }),
                          current.isEnabled,
                          current.executableNameOrPath == expectedExec,
                          current.customCommandTemplate == expectedTemplate,
                          current.displayMode == expectedMode else {
                        throw NSError(
                            domain: "PopAllInOne.CLI",
                            code: 403,
                            userInfo: [NSLocalizedDescriptionKey: L("CLI tool \"\(cli.name)\" was disabled, deleted, or modified. Start a new session to continue.", "CLI 工具「\(cli.name)」已被停用、删除或修改，已阻止继续执行。请重新发起对话。")]
                        )
                    }
                    return current
                }
                let fullConversationPrompt = Self.flattenConversationForCLI(messages)
                try await CLIAIRunner.streamHeadless(
                    cli: liveCLI,
                    prompt: fullConversationPrompt,
                    imageURL: payload.imageURL,
                    onChunk: onChunk
                )
            }
        } else if route.id.hasPrefix("route.api.") {
            let apiID = String(route.id.dropFirst("route.api.".count))
            guard let provider = settings.apiProviders.first(where: { $0.id == apiID }) else { return false }
            vm.channelTitle = customTitle.map { "\($0) · \(provider.displayName)" } ?? "\(provider.displayName) (\(provider.model))"
            vm.answerer = provider.displayName
            vm.trustBadge = .isolatedPureQA
            vm.runnerClosure = { messages, onChunk in
                try await DirectAPIAIRunner.stream(
                    provider: provider,
                    messages: messages,
                    imageURL: payload.imageURL,
                    onChunk: onChunk
                )
            }
        } else if let plugin = plugin(of: route) {
            let program = plugin.programName ?? plugin.name
            let answer = route.pluginAnswer
            vm.channelTitle = customTitle.map { "\($0) · \($0 == plugin.name ? program : plugin.name)" } ?? plugin.name
            if vm.channelTitle == "\(plugin.name) · \(plugin.name)" { vm.channelTitle = plugin.name }
            vm.answerer = program
            vm.trustBadge = .plugin
            let host = pluginHost(for: vm, sendsSecrets: false)
            var conversation = PluginConversation()
            vm.runnerClosure = { [weak self] messages, onChunk in
                // Checked before every turn: a plugin deleted or changed meanwhile must not run on under an old approval.
                let inputs: PluginInputs = try await MainActor.run {
                    guard let self, self.pluginStore.plugin(id: plugin.id)?.rawSource == plugin.rawSource else {
                        throw NSError(domain: "PopAllInOne.Plugin", code: 403, userInfo: [NSLocalizedDescriptionKey: L(
                            "The plugin \"\(plugin.name)\" was changed or deleted. Start again to use the current version.",
                            "插件「\(plugin.name)」已被修改或删除，请重新发起"
                        )])
                    }
                    if let missing = self.pluginStore.missingOption(of: plugin) {
                        throw AgentSocketError(L("\"\(plugin.name)\" needs \(missing.label). Fill it in under Settings › Plugins › Options.", "「\(plugin.name)」需要\(missing.label)，请在「设置 › 插件 › 选项」中填写"))
                    }
                    return self.pluginStore.inputs(for: plugin, answer: answer)
                }
                conversation.willAsk(messages.count)
                _ = try await PluginRunner.run(
                    plugin, payload: payload, inputs: inputs, prompt: Self.flattenConversationForCLI(messages), messages: messages,
                    session: conversation.session, turn: conversation.turn, host: host, onChunk: onChunk
                )
                conversation.didAnswer(messages.count)
            }
        } else {
            return false
        }
        vm.otherRoutes = buildAIRouteMenuItems(for: payload).filter { $0.id != route.id }
        return true
    }

    /// Rewrites the selection where it is: a strip under it, then the new text in its place, through the same check as
    /// every other replacement. A changed amount, date or link is not something to slip in unseen: that opens the comparison instead.
    private func rewriteInPlace(_ prompt: CustomPromptAction, on payload: CapturePayload, with route: AIRouteMenuItem) {
        let original = payload.text ?? ""
        guard SensitiveImageDetector.maskSecrets(in: original).count == 0 else { // asks first, and a masked text must not be written back unseen
            executeAIRoute(route, on: payload, customPromptTemplate: prompt.promptTemplate, customTitle: prompt.displayTitle)
            return
        }
        if let plugin = plugin(of: route), pluginStore.missingOption(of: plugin) != nil {
            withOptions(of: plugin) { [weak self] in self?.rewriteInPlace(prompt, on: payload, with: route) }
            return
        }
        guard let vm = makeAISession(with: route, on: payload, template: prompt.promptTemplate, title: prompt.displayTitle) else { return }
        cancelReplacement()
        rewriteSession = vm
        let panel = FloatingTransientPanel(contentRect: .zero)
        replaceStripPanel = panel
        installResultView(in: panel, near: payload) { _ in
            RewriteStrip(vm: vm, settings: settings, onOpen: { [weak self] in
                self?.openRewriteSession()
            }, onCancel: { [weak self] in
                self?.dismissReplaceStrip()
            })
        }
        panel.orderFrontRegardless()
        vm.onFinish = { [weak self, weak vm] in
            guard let self, let vm, vm.errorMessage == nil else { return } // an error stays on the strip
            let rewritten = vm.latestAssistantResponse.trimmingCharacters(in: .whitespacesAndNewlines)
            let changes = RewriteReview.factChanges(old: original, new: rewritten)
            guard !rewritten.isEmpty, changes.missing.isEmpty, changes.added.isEmpty else {
                vm.showsRewriteDiff = true
                self.openRewriteSession()
                return
            }
            self.dismissReplaceStrip()
            if rewritten == original.trimmingCharacters(in: .whitespacesAndNewlines) {
                ToastHUDController.shared.show(message: L("Nothing to change", "没有需要改的地方"), symbol: "checkmark.circle.fill")
            } else {
                self.applyTransformedOrCopy(payload.originToken?.keepingOuterBlanks(rewritten) ?? rewritten, on: payload, toastPrefix: prompt.displayTitle)
            }
        }
        vm.startInitialPrompt(composePrompt(payload: payload, template: prompt.promptTemplate))
    }

    /// From the strip to the full reply window; from there on the user decides what happens with the result.
    private func openRewriteSession() {
        guard let vm = rewriteSession else { return }
        rewriteSession = nil
        vm.onFinish = nil
        dismissReplaceStrip()
        presentStreamingPanel(vm: vm, near: vm.payload)
    }

    // MARK: - Reading Aloud

    /// Reads `text` and keeps a small strip with the controls up while it does. The same text again stops it.
    public func speak(_ text: String, near payload: CapturePayload) {
        let player = TTSServicePlayer.shared
        player.speak(text: text, provider: settings.activeTTSProvider, withStrip: true)
        guard player.isPlaying else { return } // stopped, or it could not start and said why
        let panel = FloatingTransientPanel(contentRect: .zero)
        panel.isMovableByWindowBackground = true
        panel.onCloseRequest = { player.stop() }
        let window = translationPanel.flatMap { $0.isVisible && activeTranslationVM?.payload.id == payload.id ? $0.frame : nil }
        installResultView(in: panel, near: payload, reference: window) { _ in SpeechStrip(player: player, settings: settings) }
        panel.orderFrontRegardless()
        speechPanel = panel
        speechEnd = player.$activeProviderID.dropFirst().filter { $0 == nil }.sink { [weak self] _ in
            self?.speechPanel?.orderOut(nil)
            self?.speechPanel = nil
            self?.speechEnd = nil
        }
    }

    // MARK: - Asking a Question

    private static let askRouteKey = "ask.route"

    /// What the AI button does for this content; its label says the same.
    func mainAIAction(for payload: CapturePayload) -> CustomPromptAction {
        settings.aiOperation(AIOperationMenu.suggestedID(kind: payload.primaryKind))!
    }

    /// Every AI action goes through here. Its instruction is shown first, so that the user sees what will be asked and can change it.
    private func startAI(_ action: CustomPromptAction, on payload: CapturePayload, with route: AIRouteMenuItem) {
        guard !settings.sendsToAIDirectly else {
            return executeAIRoute(route, on: payload, customPromptTemplate: action.promptTemplate, customTitle: action.displayTitle)
        }
        // A plugin's own program answers only that plugin's prompt, and only a listed action has others to switch to.
        let isListed = settings.aiOperation(action.id) != nil
        presentAskPanel(for: payload, session: AskQuestionSession(
            action: action, actions: isListed ? offeredAIActions(for: payload) : [],
            route: route, routes: route.isPlugin && !isListed ? [route] : buildAIRouteMenuItems(for: payload), about: payload
        ), onSend: { [weak self] in self?.send($0, about: payload) })
    }

    /// An AI picked from the list, with nothing said yet about what it should do.
    private func sendToAI(_ route: AIRouteMenuItem, about payload: CapturePayload) {
        guard !settings.sendsToAIDirectly else { return startAI(mainAIAction(for: payload), on: payload, with: route) }
        presentAskPanel(for: payload, session: AskQuestionSession(
            actions: offeredAIActions(for: payload), route: route, routes: buildAIRouteMenuItems(for: payload), about: payload
        ), onSend: { [weak self] in self?.send($0, about: payload) })
    }

    private func offeredAIActions(for payload: CapturePayload) -> [CustomPromptAction] {
        let main = mainAIAction(for: payload)
        let menu = buildAIOperationMenu(for: payload, analysis: payload.primaryKind == .text ? SmartContentDetector.analyze(text: payload.text) : SmartContentAnalysis())
        let others = (menu.recommended + menu.common + menu.inPlace + menu.custom).filter { $0.id != main.id }.compactMap { settings.aiOperation($0.id) }
        return [main] + others
    }

    private func send(_ session: AskQuestionSession, about payload: CapturePayload) {
        guard let route = session.route else { return }
        executeAIRoute(
            route, on: payload, customPromptTemplate: session.template,
            customTitle: session.action?.displayTitle,
            question: session.isOwnWording && !session.trimmedQuestion.isEmpty ? session.trimmedQuestion : nil,
            submits: !session.onlyFillsIn
        )
    }

    private func presentAskPanel(for payload: CapturePayload, draft: String = "") {
        dismissAskPanel()
        let routes = buildAIRouteMenuItems(for: payload)
        guard let route = settings.askRoute(in: routes, lastUsed: UserDefaults.standard.string(forKey: Self.askRouteKey)) else {
            ToastHUDController.shared.show(
                message: L("No AI yet: install an AI app such as Claude or ChatGPT, or connect one in Settings", "还没有可用的 AI：装一个 AI 应用（如豆包、ChatGPT、Claude），或在设置里连接"),
                symbol: "sparkles", duration: 3.4
            )
            SettingsWindowController.shared.open(tab: SettingsWindowController.providersTab, providerSubTab: .ai)
            return
        }
        presentAskPanel(for: payload, session: AskQuestionSession(question: draft, actions: offeredAIActions(for: payload), route: route, routes: routes, about: payload)) { [weak self] in
            self?.send($0, about: payload)
        }
    }

    private func presentAskPanel(for payload: CapturePayload, session: AskQuestionSession, onSend: @escaping (AskQuestionSession) -> Void) {
        dismissAskPanel()
        let send: () -> Void = { [weak self, weak session] in
            guard let self, let session, session.canSend else { return }
            self.dismissAskPanel()
            onSend(session)
        }
        let panel = FloatingTransientPanel(contentRect: .zero)
        panel.onCloseRequest = { [weak self] in self?.dismissAskPanel() }
        panel.onKeyDown = { [weak self, weak panel] event in
            guard let editor = panel?.firstResponder as? NSTextView, !editor.hasMarkedText() else { return false }
            switch event.keyCode {
            case 53: self?.dismissAskPanel()
            case 36, 76:
                guard event.modifierFlags.intersection([.shift, .option]).isEmpty else {
                    editor.insertNewlineIgnoringFieldEditor(nil)
                    return true
                }
                send()
            default: return false
            }
            return true
        }
        askPanel = panel
        askSession = session
        installResultView(in: panel, near: payload) { _ in
            AskQuestionPanel(session: session, settings: settings, onPickRoute: { [weak panel] route in
                session.route = route
                if session.action == nil { UserDefaults.standard.set(route.id, forKey: Self.askRouteKey) }
                panel?.makeKeyAndOrderFront(nil)
            }, onSend: send)
        }
        panel.makeKeyAndOrderFront(nil)
        // What was typed in the keyboard list may be pinyin letters: selected, so that typing on replaces it.
        // An action's instruction gets the cursor at its end.
        let selects = session.action == nil
        if !session.question.isEmpty {
            DispatchQueue.main.async { [weak panel] in
                guard let editor = panel?.firstResponder as? NSTextView else { return }
                if selects { editor.selectAll(nil) } else { editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0)) }
            }
        }
    }

    private func dismissAskPanel() {
        askSession = nil
        askPanel?.orderOut(nil)
        askPanel = nil
    }

    // MARK: - Streaming Panel Presentation Helpers

    private func presentStreamingPanel(vm: StreamingSessionViewModel, near payload: CapturePayload) {
        activeStreamingVM?.stopStreaming()
        streamingPanel?.orderOut(nil)
        self.activeStreamingVM = vm
        self.lastStreamingAnchorPayload = payload

        let panel = FloatingTransientPanel(contentRect: CGRect(x: 0, y: 0, width: 450, height: 320))
        panel.onCloseRequest = { [weak self, weak panel] in
            guard let self, self.streamingPanel === panel else { return }
            self.dismissStreamingPanel()
        }
        let view = StreamingResultPopoverView(
            vm: vm,
            settings: settings,
            onRequestKeyWindow: { [weak panel] in
                panel?.makeKeyAndOrderFront(nil)
            },
            onClose: { [weak self] in
                self?.dismissStreamingPanel()
            }
        )

        installResultView(in: panel, near: payload) { _ in view }
        panel.orderFrontRegardless()
        self.streamingPanel = panel
    }

    private func dismissSearchPanel() {
        searchSession?.cancel()
        searchSession = nil
        searchPanel?.orderOut(nil)
        searchPanel = nil
    }

    private func presentSearchPanel(query: String, engine: SearchEngineConfig, near payload: CapturePayload) {
        dismissSearchPanel()
        let session = SearchSession(query: query, engine: engine)
        let panel = FloatingTransientPanel(contentRect: .zero)
        searchPanel = panel
        searchSession = session
        panel.onCloseRequest = { [weak self, weak panel] in
            guard let self, self.searchPanel === panel else { return }
            self.dismissSearchPanel()
        }
        let open: (URL) -> Void = { [weak self] url in self?.openRespectingModifiers(url, from: payload) }
        panel.onKeyDown = { [weak session, weak panel] event in
            guard let session, (panel?.firstResponder as? NSTextView)?.hasMarkedText() != true,
                  event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return false }
            switch event.keyCode {
            case 53: panel?.onCloseRequest?()
            case 125, 126: session.move(event.keyCode == 125 ? 1 : -1)
            case 36, 76:
                guard let url = session.selectedURL else { return false }
                open(url)
            default: return false
            }
            return true
        }
        installResultView(in: panel, near: payload) { available in
            SearchResultsPanel(session: session, settings: settings, available: available,
                               open: open, close: { [weak panel] in panel?.onCloseRequest?() })
        }
        panel.makeKeyAndOrderFront(nil)
        session.submit()
    }

    private func installResultView<V: View>(in panel: FloatingTransientPanel, near payload: CapturePayload, reference: CGRect? = nil,
                                            content: (CGSize) -> V) {
        let referenceRect: CGRect
        if let reference {
            referenceRect = reference
        } else if payload.primaryKind == .image, let topPanel = topImagePanel, topPanel.isVisible {
            referenceRect = topPanel.frame
        } else {
            referenceRect = payload.anchorRectOnScreen
        }

        let screen = AXService.screenContaining(appKitPoint: CGPoint(x: referenceRect.midX, y: referenceRect.midY))
            ?? NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? payload.screenFrame

        let hosting = FirstMouseHostingView(rootView: content(visible.size))
        hosting.layoutSubtreeIfNeeded()
        let size = hosting.fittingSize

        let x = min(max(referenceRect.midX - size.width * 0.5, visible.minX + 10), visible.maxX - size.width - 10)
        var y = referenceRect.minY - size.height - 6
        if y < visible.minY + 12 {
            y = min(visible.maxY - size.height - 12, referenceRect.maxY + 8)
        }

        panel.setFrame(CGRect(origin: CGPoint(x: x, y: y), size: size), display: true)
        panel.contentView = hosting
    }

    private func presentStaticResultInStreamingPanel(title: String, text: String, payload: CapturePayload) {
        let vm = StreamingSessionViewModel(channelTitle: title, trustBadge: .isolatedPureQA, payload: payload)
        vm.setStaticResult(text)
        presentStreamingPanel(vm: vm, near: payload)
    }

    public func presentPreviewStreamingMarkdown(payload: CapturePayload) {
        let vm = StreamingSessionViewModel(channelTitle: "Claude Code CLI", trustBadge: .isolatedPureQA, payload: payload)
        vm.runnerClosure = { _, onChunk in
            onChunk(L("Follow-up received. This is a simulated streaming response.", "收到追问，这是模拟流式回复。"))
        }
        vm.setStaticResult(L(
            """
            ### Key Benefits of NSEvent Global Monitoring

            - **No Input Monitoring permission required**: Mouse drag and click events work immediately on launch and are never silently disabled by WindowServer.
            - **Zero cursor lag**: Never blocks the HID event dispatch pipeline.

            ```swift
            let monitor = NSEvent.addGlobalMonitorForEvents(
                matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]
            ) { event in
                // Read pointer coordinates and modifier flags synchronously
            }
            ```
            """,
            """
            ### NSEvent 全局监听的核心优势

            - **无需输入监控权限**：鼠标拖拽与点击事件在应用启动瞬间即生效，不会被 WindowServer 静默禁用。
            - **零系统鼠标卡顿**：不会阻塞 HID 事件派发管线。

            ```swift
            let monitor = NSEvent.addGlobalMonitorForEvents(
                matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]
            ) { event in
                // 同步读取坐标与修饰键状态
            }
            ```
            """
        ))
        presentStreamingPanel(vm: vm, near: payload)
    }

    func composePrompt(payload: CapturePayload, template: String) -> String {
        let content = payload.text ?? ""
        if template.contains("{{input}}") || template.contains("{{text}}") {
            // In one go, so that a selection with these words in it stays as it is.
            return template.components(separatedBy: "{{input}}").map { $0.replacingOccurrences(of: "{{text}}", with: content) }.joined(separator: content)
        }
        return content.isEmpty ? template : "\(template)\n\n\(content)"
    }

    private static func flattenConversationForCLI(_ messages: [(role: String, text: String)]) -> String {
        if messages.count == 1 {
            return messages[0].text
        }
        return messages.map { msg in
            let tag = msg.role == "assistant"
                ? L("Previous Assistant Reply", "助手先前回复")
                : L("User Request", "用户请求")
            return "[\(tag)]\n\(msg.text)"
        }.joined(separator: "\n\n")
    }

    private func saveImageWithPanel(from sourceURL: URL) {
        let savePanel = NSSavePanel()
        savePanel.allowedContentTypes = [.png]
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        savePanel.nameFieldStringValue = "PopAllInOne_\(formatter.string(from: Date())).png"
        NSApp.activate(ignoringOtherApps: true)
        let decryptKey = recentCaptures.imageDecryptionKey(for: sourceURL)
        savePanel.begin { response in
            guard response == .OK, let dest = savePanel.url else { return }
            try? FileManager.default.removeItem(at: dest)
            if let pngBytes = try? CaptureImageCodec.readPNGData(at: sourceURL, key: decryptKey) {
                try? pngBytes.write(to: dest, options: .atomic)
            } else {
                try? FileManager.default.copyItem(at: sourceURL, to: dest)
            }
            Task { @MainActor in
                ToastHUDController.shared.show(message: L("Image saved", "图片已保存"))
            }
        }
    }
}

// MARK: - Helpers & Native Non-Activating Panels

/// The bar on screen: the place it was given, and the side it is really on.
@MainActor
final class CapsulePlace {
    var placement = BarPlacement()
    /// The user put it there in this very app, so nothing moves it away.
    var isFixed = false
    var isAbove = true

    func frame(size: CGSize, anchor: CGRect, visible: CGRect, avoiding obstacles: [CGRect] = []) -> CGRect {
        placement.frame(size: size, anchor: anchor, visible: visible, avoiding: obstacles, isFixed: isFixed)
    }

    /// The same area on the other side of the selection.
    func across(_ bar: CGRect, anchor: CGRect, visible: CGRect) -> CGRect {
        BarPlacement.reach(of: BarPlacement(isBelow: bar.midY > anchor.midY, shift: placement.shift).frame(size: bar.size, anchor: anchor, visible: visible))
    }
}

private extension CGRect {
    var centre: CGPoint { CGPoint(x: midX, y: midY) }
}

private extension Task where Failure == Never {
    /// Its value, or nil when that takes longer. The task goes on: an AX call cannot be stopped, and a task group would wait for it.
    @MainActor
    func value(within limit: Duration) async -> Success? {
        await withCheckedContinuation { continuation in
            var waiting: CheckedContinuation<Success?, Never>? = continuation
            func finish(_ value: Success?) {
                waiting?.resume(returning: value)
                waiting = nil
            }
            _Concurrency.Task { @MainActor in finish(await value) }
            _Concurrency.Task { @MainActor in
                try? await _Concurrency.Task.sleep(for: limit)
                finish(nil)
            }
        }
    }
}

/// Lock-protected monotonic epoch counter readable off-MainActor with zero `DispatchQueue.main.sync` deadlock risk!
private final class AtomicEpochBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: UInt64 = 0

    var current: UInt64 {
        lock.withLock { value }
    }

    @discardableResult
    func next() -> UInt64 {
        lock.withLock {
            value &+= 1
            return value
        }
    }
}

final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }
}

/// Base for every borderless floating panel. With no close button, NSWindow disables File › 关闭窗口 for them,
/// so ⌘W only beeped; here it runs the same path as the panel's own ✕ (`onCloseRequest`, else plain hide).
class CommandWClosablePanel: FadingPanel {
    var onCloseRequest: (() -> Void)?
    var onMouseDown: (() -> Void)?

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown || event.type == .rightMouseDown { onMouseDown?() }
        super.sendEvent(event)
    }

    override func performClose(_ sender: Any?) {
        if let onCloseRequest { onCloseRequest() } else { orderOut(nil) }
    }

    override func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        menuItem.action == #selector(performClose(_:)) || super.validateMenuItem(menuItem)
    }
}

final class FloatingTransientPanel: CommandWClosablePanel {
    var onKeyDown: ((NSEvent) -> Bool)?

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, onKeyDown?(event) == true { return }
        super.sendEvent(event)
    }

    /// ⌘ keys come here first; the main menu would otherwise take some of them.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        event.type == .keyDown && onKeyDown?(event) == true || super.performKeyEquivalent(with: event)
    }

    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = false
        self.level = .popUpMenu
        self.becomesKeyOnlyIfNeeded = true
        // The app stays inactive behind these panels; AppKit hides `.help` tooltips of inactive apps by default.
        self.allowsToolTipsWhenApplicationIsInactive = true
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        self.isReleasedWhenClosed = false
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// Bottom-clamped growth: when SwiftUI content grows (streamed AI reply, expanded translation source),
    /// Auto Layout resizes the window through here with its TOP edge pinned, pushing the footer below the Dock.
    /// Shift every frame back into the visible area (Easydict #1434 / #1445).
    override func setFrame(_ frameRect: NSRect, display flag: Bool) {
        func overlap(_ s: NSScreen) -> CGFloat {
            let i = s.frame.intersection(frameRect)
            return i.width * i.height
        }
        let screen = NSScreen.screens.max { overlap($0) < overlap($1) }
        let target = screen.map { frameRect.shifted(into: $0.visibleFrame.insetBy(dx: 6, dy: 6)) } ?? frameRect
        super.setFrame(target, display: flag)
    }
}

extension CGRect {
    /// Moves (never resizes) the rect inside `bounds`. When it is larger, the top-left wins so the header stays reachable.
    func shifted(into bounds: CGRect) -> CGRect {
        var r = self
        r.origin.x = max(bounds.minX, min(r.origin.x, bounds.maxX - r.width))
        r.origin.y = min(bounds.maxY - r.height, max(r.origin.y, bounds.minY))
        return r
    }
}

private final class FloatingPersistentPanel: CommandWClosablePanel {
    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = false
        self.level = .floating
        self.isMovableByWindowBackground = true
        // A click on the card takes keyboard focus (the user chose this), so ⌘W and Esc reach it; still non-activating.
        self.becomesKeyOnlyIfNeeded = false
        // The app stays inactive behind these panels; AppKit hides `.help` tooltips of inactive apps by default.
        self.allowsToolTipsWhenApplicationIsInactive = true
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        self.isReleasedWhenClosed = false
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

// MARK: - Default AI route (shared by the capsule and the 动作栏 settings)

extension AppSettings {
    /// What `preferredAIRoute` says, unless the user made a plugin the default.
    public var aiRoute: PreferredAIDefaultRoute { defaultPluginAI.isEmpty ? preferredAIRoute : .plugin }

    /// The route these settings make the default among the available `routes`; nil when it is not among them.
    public func defaultAIRoute(in routes: [AIRouteMenuItem]) -> AIRouteMenuItem? {
        let activeAPI = routes.first { $0.id == "route.api.\(activeAPIProviderID)" }
        switch aiRoute {
        case .plugin:
            return routes.first { $0.pluginID == defaultPluginAI }
        case .autoCLI:
            let firstCLI = cliConfigs.lazy.compactMap { cli in routes.first { $0.id == "route.cli.\(cli.id)" } }.first
            return firstCLI ?? activeAPI ?? desktopAIRoute(in: routes) // "first", not "only": an AI app alone is no fault to warn about
        case .directAPI:
            return activeAPI
        case .desktopApp:
            return desktopAIRoute(in: routes)
        }
    }

    func aiOperation(_ id: String) -> CustomPromptAction? {
        var action = AIOperationMenu.prompt(id: id, userPrompts: promptActions, overrides: aiPromptOverrides)
        action?.promptTemplate.replace("{{language}}", with: answerLanguage)
        return action
    }

    /// Who gets a typed question: the AI picked last time, else an AI app on this Mac (the user is signed in there), else what else there is.
    func askRoute(in routes: [AIRouteMenuItem], lastUsed: String?) -> AIRouteMenuItem? {
        if let last = routes.first(where: { $0.id == lastUsed }) { return last }
        if aiRoute == .plugin { return defaultAIRoute(in: routes) }
        if let app = desktopAIRoute(in: routes), app.isInstalledApp { return app }
        return defaultAIRoute(in: routes) ?? routes.first { !$0.isPlugin }
    }

    /// The AI that rewrites a selection in place: the default one when its answer comes back here, else the first that does.
    /// A chosen API or plugin that cannot be used is not swapped for another one: it may be what keeps the text on this Mac.
    /// A plugin is used only where the user picks it, or as the default they made it.
    func inPlaceRoute(in routes: [AIRouteMenuItem]) -> AIRouteMenuItem? {
        if let preferred = defaultAIRoute(in: routes), preferred.answersHere { return preferred }
        return [.directAPI, .plugin].contains(aiRoute) ? nil : routes.first { $0.answersHere && !isUnchosenLocalModel($0) && !$0.isPlugin }
    }

    /// A local model needs no key, so it is on the list even when nothing runs there. Only the user can choose one.
    private func isUnchosenLocalModel(_ route: AIRouteMenuItem) -> Bool {
        guard let api = apiProviders.first(where: { "route.api.\($0.id)" == route.id }) else { return false }
        return AppCoordinator.isLoopbackAddress(api.baseURL) && (aiRoute != .directAPI || activeAPIProviderID != api.id)
    }

    /// The AI app to hand content to: the one the user chose, else one that is on this Mac, else a website.
    func desktopAIRoute(in routes: [AIRouteMenuItem]) -> AIRouteMenuItem? {
        routes.first { $0.id == "route.app.\(preferredDesktopAIAppID)" } ?? routes.first(where: \.isInstalledApp) ?? routes.first { $0.id.hasPrefix("route.app.") }
    }

    /// Makes one route the default. A CLI moves to the top of the list, so every「first enabled CLI」reader
    /// (capsule, AI translation) agrees; an API becomes the active provider; a desktop app is pinned.
    public func setDefaultAIRoute(_ routeID: String) {
        defaultPluginAI = routeID.hasPrefix(AIRouteMenuItem.pluginPrefix) ? String(routeID.dropFirst(AIRouteMenuItem.pluginPrefix.count)) : ""
        if routeID.hasPrefix("route.cli.") {
            let id = String(routeID.dropFirst("route.cli.".count))
            var configs = cliConfigs
            if let index = configs.firstIndex(where: { $0.id == id }) {
                configs.insert(configs.remove(at: index), at: 0)
                cliConfigs = configs
            }
            preferredAIRoute = .autoCLI
        } else if routeID.hasPrefix("route.api.") {
            activeAPIProviderID = String(routeID.dropFirst("route.api.".count))
            preferredAIRoute = .directAPI
        } else if routeID.hasPrefix("route.app.") {
            preferredDesktopAIAppID = String(routeID.dropFirst("route.app.".count))
            preferredAIRoute = .desktopApp
        }
    }
}
