import SwiftUI
import AppKit

// MARK: - Dedicated Bob-Style In-Place Translation ViewModel & Floating Card

@MainActor
public final class TranslationSessionViewModel: ObservableObject {
    @Published public var sourceText: String
    @Published public var translatedText: String = ""
    @Published public var detectedSourceCode: String = ""
    @Published public var effectiveTargetLanguage: TranslationLanguage = .en
    @Published public var targetLanguage: TranslationLanguage
    @Published public var selectedProviderID: String
    @Published public var isTranslating: Bool = false
    @Published public var errorMessage: String?
    /// Set with `errorMessage` when Apple Translation only lacks its languages: the error then offers to download them.
    @Published var missingLanguages: AppleTranslation.LanguagePair?
    @Published public var isPinned: Bool = false
    @Published public var showSourceExpanded: Bool = false
    /// Back-translation check (Easydict 2.23): the result translated back into the source language.
    @Published public var backTranslation: String?
    @Published public var isBackTranslating = false
    /// Optional second engine shown under the main result (Bob-style compare, off by default).
    @Published public var compareProviderID: String?
    @Published public var compareText: String?
    @Published public var compareError: String?
    /// Each side request carries its own ID, so a closed or superseded one can't write back later.
    private var backRequestID: UUID?
    private var compareRequestID: UUID?
    var isComparing: Bool { compareRequestID != nil }

    public let payload: CapturePayload
    private var activeTask: Task<Void, Never>?
    private(set) var activeRequestID: UUID?
    private var lastPartialAt: TimeInterval = 0

    public init(payload: CapturePayload, settings: AppSettings) {
        self.payload = payload
        self.sourceText = payload.text ?? ""
        self.targetLanguage = settings.defaultTranslationTarget
        // Keep the user's explicit configured translator ID; never silently substitute another cloud provider!
        self.selectedProviderID = settings.activeTranslationProviderID
        let resolved = TranslationServiceRouter.resolveEffectiveTarget(for: self.sourceText, requestedTarget: self.targetLanguage)
        self.detectedSourceCode = resolved.detectedCode
        self.effectiveTargetLanguage = resolved.target
    }

    public var canActOnTranslation: Bool {
        !isTranslating && errorMessage == nil && !translatedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public func runTranslation(settings: AppSettings) {
        activeTask?.cancel()
        let text = sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }

        // Invalidate previous result immediately so stale output can NEVER replace original text!
        let requestID = UUID()
        self.activeRequestID = requestID
        self.translatedText = ""
        self.errorMessage = nil
        self.missingLanguages = nil
        self.backTranslation = nil
        self.isBackTranslating = false
        self.backRequestID = nil
        self.compareProviderID = nil
        self.compareRequestID = nil

        guard let provider = settings.translationProviders.first(where: { $0.id == selectedProviderID }) else {
            self.isTranslating = false
            self.errorMessage = L("Selected translation engine not found. Choose one in Settings.", "未找到所选翻译引擎，请在设置中重新选择")
            return
        }
        guard provider.isEnabled else {
            self.isTranslating = false
            self.errorMessage = L("Translation engine \"\(provider.displayName)\" is disabled. Enable it or switch engines.", "翻译引擎「\(provider.displayName)」当前已停用，请先启用或切换其他引擎")
            return
        }
        guard settings.isTranslationProviderUsable(provider) else {
            self.isTranslating = false
            self.errorMessage = L("Translation engine \"\(provider.displayName)\" is not configured. Set its endpoint, API key, or AI channel in Settings.", "翻译引擎「\(provider.displayName)」尚未完成配置，请先在设置中填写接口地址、密钥或 AI 通道")
            return
        }

        let resolved = TranslationServiceRouter.resolveEffectiveTarget(for: text, requestedTarget: targetLanguage)
        self.detectedSourceCode = resolved.detectedCode
        self.effectiveTargetLanguage = resolved.target
        self.isTranslating = true

        let preferredRoute = settings.preferredAIRoute
        let cliSnapshot = settings.cliConfigs
        let apiSnapshot = settings.apiProviders
        let activeAPI = settings.activeAPIProviderID
        let target = targetLanguage

        activeTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let res = try await TranslationServiceRouter.translate(
                    text: text,
                    targetLanguage: target,
                    provider: provider,
                    preferredAIRoute: preferredRoute,
                    cliConfigs: cliSnapshot,
                    apiProviders: apiSnapshot,
                    activeAPIProviderID: activeAPI,
                    onPartial: { [weak self] text in
                        Task { @MainActor in self?.showPartial(text, requestID: requestID) }
                    }
                )
                guard !Task.isCancelled, self.activeRequestID == requestID else { return }
                self.translatedText = res.translatedText
                self.detectedSourceCode = res.detectedSourceCode
                self.effectiveTargetLanguage = res.effectiveTarget
                self.isTranslating = false
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, self.activeRequestID == requestID else { return }
                self.translatedText = ""
                self.isTranslating = false
                self.missingLanguages = (error as? AppleTranslation.LanguagesMissing)?.pair
                self.errorMessage = error.localizedDescription
            }
        }
    }

    /// Shows an AI translation while it is still being written, ~30 times a second at most. `isTranslating` stays on, so
    /// copy, replace, speak and save wait for the whole text.
    func showPartial(_ text: String, requestID: UUID) {
        guard activeRequestID == requestID, isTranslating, let next = nextPartial(text, after: translatedText) else { return }
        translatedText = next
    }

    private func nextPartial(_ text: String, after shown: String?) -> String? {
        let now = ProcessInfo.processInfo.systemUptime
        let next = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard now - lastPartialAt > 0.033, next.utf8.count > (shown ?? "").utf8.count else { return nil }
        lastPartialAt = now
        return next
    }

    private func translateOnce(
        _ text: String,
        to target: TranslationLanguage,
        providerID: String,
        settings: AppSettings,
        onPartial: @escaping @MainActor (String) -> Void
    ) async throws -> TranslationResult {
        guard let provider = settings.translationProviders.first(where: { $0.id == providerID && $0.isEnabled }) else {
            throw NSError(domain: "PopAllInOne.Translate", code: 404, userInfo: [NSLocalizedDescriptionKey: L("Selected translation engine is unavailable.", "所选翻译引擎不可用")])
        }
        return try await TranslationServiceRouter.translate(
            text: text,
            targetLanguage: target,
            provider: provider,
            preferredAIRoute: settings.preferredAIRoute,
            cliConfigs: settings.cliConfigs,
            apiProviders: settings.apiProviders,
            activeAPIProviderID: settings.activeAPIProviderID,
            onPartial: { text in Task { @MainActor in onPartial(text) } }
        )
    }

    public func runBackTranslation(settings: AppSettings) {
        let text = translatedText
        guard !text.isEmpty else { return }
        isBackTranslating = true
        backTranslation = nil
        let target = TranslationLanguage.fromDetected(detectedSourceCode)
        let providerID = selectedProviderID
        let requestID = UUID()
        backRequestID = requestID
        Task { @MainActor [weak self] in
            guard let self else { return }
            let result = try? await self.translateOnce(text, to: target, providerID: providerID, settings: settings) { [weak self] partial in
                guard let self, self.backRequestID == requestID, self.isBackTranslating, self.translatedText == text,
                      let next = self.nextPartial(partial, after: self.backTranslation) else { return }
                self.backTranslation = next
            }
            // Closed, re-run, or a newer translation replaced it.
            guard self.backRequestID == requestID, self.translatedText == text else { return }
            self.backTranslation = result?.translatedText ?? L("Back-translation failed. Try again shortly.", "回译失败，请稍后重试")
            self.isBackTranslating = false
        }
    }

    public func runComparison(providerID: String, settings: AppSettings) {
        compareProviderID = providerID
        compareText = nil
        compareError = nil
        let text = sourceText
        let target = effectiveTargetLanguage
        let requestID = UUID()
        compareRequestID = requestID
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let result = try await self.translateOnce(text, to: target, providerID: providerID, settings: settings) { [weak self] partial in
                    guard let self, self.compareRequestID == requestID, self.compareProviderID == providerID,
                          let next = self.nextPartial(partial, after: self.compareText) else { return }
                    self.compareText = next
                }
                guard self.compareRequestID == requestID, self.compareProviderID == providerID else { return }
                self.compareRequestID = nil
                self.compareText = result.translatedText
            } catch {
                guard self.compareRequestID == requestID, self.compareProviderID == providerID else { return }
                self.compareRequestID = nil
                self.compareError = error.localizedDescription
            }
        }
    }

    public func closeBackTranslation() {
        backRequestID = nil
        backTranslation = nil
        isBackTranslating = false
    }

    public func cancel() {
        activeRequestID = nil
        activeTask?.cancel()
        activeTask = nil
        if isTranslating { translatedText = "" } // half a translation must never look finished
        isTranslating = false
    }

    public func setPreviewResult(translated: String, detectedCode: String, target: TranslationLanguage = .en) {
        self.translatedText = translated
        self.detectedSourceCode = detectedCode
        self.effectiveTargetLanguage = target
        self.isTranslating = false
        self.errorMessage = nil
    }
}

public struct TranslationPopoverView: View {
    @ObservedObject public var vm: TranslationSessionViewModel
    @ObservedObject public var settings: AppSettings
    public let onClose: () -> Void
    public let onSaveToNote: ((String) -> Void)?

    @State private var didCopy = false
    @State private var languageDownload: AppleTranslation.LanguagePair?

    public init(
        vm: TranslationSessionViewModel,
        settings: AppSettings,
        onClose: @escaping () -> Void,
        onSaveToNote: ((String) -> Void)? = nil
    ) {
        self.vm = vm
        self.settings = settings
        self.onClose = onClose
        self.onSaveToNote = onSaveToNote
    }

    private var targetTitle: String {
        vm.targetLanguage == .auto ? vm.effectiveTargetLanguage.title : vm.targetLanguage.title
    }

    /// Borderless chip menu (replaces the bordered system Pickers so the glass surface stays clean).
    private func chip<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        // `.button` + a ButtonStyle lets SwiftUI draw the label; the borderless style hands it to AppKit,
        // which ignores `.font` and `.foregroundStyle`.
        Menu(content: content) {
            Text(title + " ▾")
                .font(.system(size: 12, weight: .semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.primary.opacity(0.06), in: Capsule())
                .contentShape(Capsule())
        }
        .menuStyle(.button)
        .buttonStyle(PopTactileButtonStyle(pressedScale: 1, hoverShape: AnyShape(Capsule())))
        .menuIndicator(.hidden)
        .fixedSize()
    }

    /// Footer helper: a Kubai icon, or a short word when no icon reads clearly (e.g. 回译).
    private func footerIcon(_ key: String? = nil, text: String? = nil, help: String, action: @escaping () -> Void) -> some View {
        let fg = popForegroundColor(for: settings.appearancePreset)
        return Button(action: action) {
            Group {
                if let key {
                    PopIconView(key, size: 13, color: fg)
                } else {
                    Text(text ?? "")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(fg.opacity(vm.canActOnTranslation ? 0.85 : 0.35))
                        .padding(.horizontal, 3)
                }
            }
            .frame(minWidth: 26, minHeight: 24)
            .contentShape(Rectangle())
        }
        .buttonStyle(PopTactileButtonStyle())
        .disabled(!vm.canActOnTranslation)
        .accessibilityLabel(help)
        .help(help)
    }

    public var body: some View {
        let _ = settings.appLanguage
        let fg = popForegroundColor(for: settings.appearancePreset)
        let enabledProviders = settings.translationProviders.filter(settings.isTranslationProviderUsable)

        VStack(alignment: .leading, spacing: 10) {
            // Clean semantic top bar: [Source ⇄ Target] ... [Engine ▾] [📌] [✕]
            HStack(spacing: 6) {
                PopIconView("builtin.translate", size: 14, color: .accentColor)

                chip("\(TranslationLanguage.localizedDisplayName(forDetectedCode: vm.detectedSourceCode)) ⇄ \(targetTitle)") {
                    ForEach(TranslationLanguage.allCases) { lang in
                        Button(lang.title) {
                            vm.targetLanguage = lang
                        }
                    }
                }
                .foregroundStyle(fg.opacity(0.88))
                .onChange(of: vm.targetLanguage) { _, _ in
                    vm.runTranslation(settings: settings)
                }

                Spacer(minLength: 6)

                if !enabledProviders.isEmpty {
                    let currentName = settings.translationProviders.first(where: { $0.id == vm.selectedProviderID })?.displayName ?? L("Engine", "引擎")
                    chip(currentName) {
                        ForEach(enabledProviders) { p in
                            Button(p.displayName) {
                                vm.selectedProviderID = p.id
                            }
                        }
                    }
                    .foregroundStyle(Color.accentColor)
                    // Keep engine switching scoped to this session; never overwrite the global default.
                    .onChange(of: vm.selectedProviderID) { _, _ in
                        vm.runTranslation(settings: settings)
                    }
                }

                Button {
                    vm.isPinned.toggle()
                } label: {
                    PopIconView("pin", size: 13, color: vm.isPinned ? Color.accentColor : fg.opacity(0.55))
                        .frame(width: 24, height: 24)
                        .background(vm.isPinned ? Color.accentColor.opacity(0.14) : Color.clear, in: Circle())
                }
                .buttonStyle(PopTactileButtonStyle(hoverShape: AnyShape(Circle())))
                .accessibilityLabel(vm.isPinned ? L("Unpin Translation Panel", "取消固定翻译窗") : L("Pin Translation Panel", "固定翻译窗"))
                .help(vm.isPinned ? L("Unpin", "取消固定") : L("Pin Translation Panel: stays open when clicking elsewhere", "固定翻译窗：点击别处不收起"))

                Button {
                    vm.cancel()
                    onClose()
                } label: {
                    PopIconView("x", size: 13, color: fg.opacity(0.55))
                        .frame(width: 24, height: 24)
                        .background(Color.primary.opacity(0.06), in: Circle())
                }
                .buttonStyle(PopTactileButtonStyle(hoverShape: AnyShape(Circle())))
                .accessibilityLabel(L("Close Translation Panel", "关闭翻译窗"))
                .help(L("Close Translation Panel", "关闭翻译窗"))
            }

            // Lightweight collapsible source disclosure (zero nested card clutter, full scroll when expanded!)
            VStack(alignment: .leading, spacing: 5) {
                Button {
                    vm.showSourceExpanded.toggle()
                } label: {
                    HStack(spacing: 5) {
                        PopIconView(vm.showSourceExpanded ? "chevron-down" : "chevron-right", size: 11, color: fg.opacity(0.45))
                        Text(L("Original", "原文"))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(fg.opacity(0.55))
                        if !vm.showSourceExpanded {
                            Text(vm.sourceText.replacingOccurrences(of: "\n", with: " "))
                                .font(.system(size: 12))
                                .foregroundStyle(fg.opacity(0.48))
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                        Spacer()
                    }
                    .padding(.horizontal, 4)
                    .padding(.vertical, 2)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PopTactileButtonStyle(pressedScale: 1))
                .padding(.horizontal, -4)

                if vm.showSourceExpanded {
                    let longSource = vm.sourceText.count > 160 || vm.sourceText.components(separatedBy: .newlines).count > 4
                    if longSource {
                        ScrollView(.vertical, showsIndicators: true) {
                            Text(vm.sourceText)
                                .font(.system(size: 12))
                                .lineSpacing(3)
                                .foregroundStyle(fg.opacity(0.72))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(height: 88)
                    } else {
                        Text(vm.sourceText)
                            .font(.system(size: 12))
                            .lineSpacing(3)
                            .foregroundStyle(fg.opacity(0.72))
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: PopRadius.sm, style: .continuous))

            // Primary Translation Content (content-driven height, no wasted black void!)
            Group {
                if let err = vm.errorMessage {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text(err)
                            .font(.system(size: 12))
                            .foregroundStyle(.orange)
                            .textSelection(.enabled)
                        if let pair = vm.missingLanguages {
                            Spacer(minLength: 4)
                            Button(L("Download…", "下载…")) { languageDownload = pair }
                                .buttonStyle(PopSecondaryButtonStyle())
                                .controlSize(.small)
                        }
                    }
                    .appleLanguageDownload($languageDownload) { vm.runTranslation(settings: settings) }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: PopRadius.sm))
                } else if vm.isTranslating && vm.translatedText.isEmpty {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(L("Translating…", "正在翻译…"))
                            .font(.system(size: 13))
                            .foregroundStyle(fg.opacity(0.6))
                    }
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    let needsScroll = vm.translatedText.count > 260 || vm.translatedText.components(separatedBy: .newlines).count > 6
                    if needsScroll {
                        ScrollView(.vertical, showsIndicators: true) {
                            Text(vm.translatedText)
                                .font(.system(size: 14, weight: .regular))
                                .lineSpacing(4.5)
                                .foregroundStyle(fg)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(height: 168)
                    } else {
                        Text(vm.translatedText)
                            .font(.system(size: 14, weight: .regular))
                            .lineSpacing(4.5)
                            .foregroundStyle(fg)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 4)
                    }
                }
            }
            .padding(.horizontal, 2)

            if vm.isBackTranslating || vm.backTranslation != nil {
                extraBox(title: L("Back-Translation Check", "回译校验"), text: vm.backTranslation, isLoading: vm.isBackTranslating, fg: fg) {
                    vm.closeBackTranslation()
                }
            }

            if let compareID = vm.compareProviderID {
                let name = settings.translationProviders.first(where: { $0.id == compareID })?.displayName ?? L("Comparison Engine", "对比引擎")
                extraBox(title: name, text: vm.compareError ?? vm.compareText, isLoading: vm.isComparing, fg: fg) {
                    vm.compareProviderID = nil
                }
            }

            Rectangle()
                .fill(Color.primary.opacity(0.08))
                .frame(height: 0.7)

            // Footer: helpers on the left, copy + guarded Replace on the right (⌘↩ only once the panel is key: keys never leak to the source app)
            HStack(spacing: 8) {
                footerIcon("builtin.speak", help: L("Read Translation Aloud", "朗读译文")) {
                    TTSServicePlayer.shared.speak(text: vm.translatedText, provider: settings.activeTTSProvider)
                }
                footerIcon(text: L("Back", "回译"), help: L("Back-Translate: translate back into the source language to verify accuracy", "回译：把译文翻回原语言，确认没有曲解原意")) {
                    vm.runBackTranslation(settings: settings)
                }
                footerIcon("text-search", help: L("Explain in Context: expand Original, select a word, and send just that sentence and word to AI", "在句中解释：先展开原文并选中一个词，只把这一句和这个词发给 AI")) {
                    guard let picked = AXService.shared.readOwnWindowSelection(), vm.sourceText.contains(picked) else {
                        vm.showSourceExpanded = true
                        ToastHUDController.shared.show(message: L("Select a word inside Original first", "先在原文里选中要解释的词"), symbol: "text.cursor")
                        return
                    }
                    AppCoordinator.shared.explainInSentence(term: picked, source: vm)
                }
                if let onSaveToNote {
                    footerIcon("builtin.save_to_note", help: L("Save Original & Translation to \(settings.activeNoteTarget.displayName)", "原文与译文收藏到 \(settings.activeNoteTarget.displayName)")) {
                        onSaveToNote(vm.sourceText + "\n\n" + vm.translatedText)
                    }
                }
                let otherEngines = enabledProviders.filter { $0.id != vm.selectedProviderID }
                if !otherEngines.isEmpty {
                    footerIcon(text: L("Compare", "对比"), help: L("Compare: translate with a second engine below", "对比：再用一个引擎翻译，显示在当前译文下方")) {
                        NativeFloatingMenuHelper.shared.presentMenu(items: otherEngines.map { p in
                            (p.displayName, nil, nil, { vm.runComparison(providerID: p.id, settings: settings) })
                        })
                    }
                }

                Spacer()

                Button {
                    let pb = NSPasteboard.general
                    pb.clearContents()
                    pb.setString(vm.translatedText, forType: .string)
                    didCopy = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { didCopy = false }
                } label: {
                    Label(didCopy ? L("Copied", "已复制") : L("Copy", "复制"), kubai: didCopy ? "check" : "copy", size: 13)
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(PopSecondaryButtonStyle())
                .controlSize(.small)
                .disabled(!vm.canActOnTranslation)

                if vm.payload.isEditable && vm.payload.originToken != nil {
                    Button {
                        let txt = vm.translatedText.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !txt.isEmpty else { return }
                        Task { @MainActor in
                            let outcome = await AXService.shared.safelyReplaceOriginalSelection(token: vm.payload.originToken, with: txt)
                            switch outcome {
                            case .replacedInPlace:
                                ToastHUDController.shared.show(message: L("Replaced original text with translation", "已将译文安全替换至原输入框"))
                                if !vm.isPinned { onClose() }
                            case .copiedBecauseContextChanged(let reason):
                                ToastHUDController.shared.show(message: reason, symbol: "shield.lefthalf.filled")
                            }
                        }
                    } label: {
                        Label(L("Replace", "替换原文"), kubai: "replace", size: 13, color: .white)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Color.accentColor.opacity(vm.canActOnTranslation ? 1.0 : 0.4), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(PopTactileButtonStyle())
                    .disabled(!vm.canActOnTranslation)
                    .keyboardShortcut(.return, modifiers: .command)
                    .help(L("Replace Original: verifies source app and selection have not changed (⌘↩ when panel is focused)", "替换原文：先核对原应用和选中文字没变，防止写错地方（点过翻译窗后也可按 ⌘↩）"))
                }
            }
        }
        .padding(14)
        .frame(width: 420)
        .foregroundStyle(fg)
        .popNativeSurface(preset: settings.appearancePreset, shape: .roundedCard(PopRadius.xl))
        .padding(10)
        .environment(\.locale, settings.effectiveLocale)
    }

    private func extraBox(title: String, text: String?, isLoading: Bool, fg: Color, onDismiss: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(fg.opacity(0.55))
                if isLoading {
                    ProgressView().controlSize(.mini)
                }
                Spacer()
                Button(action: onDismiss) {
                    PopIconView("x", size: 11, color: fg.opacity(0.45))
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(PopTactileButtonStyle())
                .accessibilityLabel(L("Dismiss \(title)", "收起\(title)"))
            }
            if let text {
                let body = Text(text)
                    .font(.system(size: 13))
                    .lineSpacing(3)
                    .foregroundStyle(fg.opacity(0.78))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                // Long results scroll in a fixed box instead of being cut at 8 lines.
                if text.count > 360 || text.filter({ $0 == "\n" }).count > 7 {
                    ScrollView { body }.frame(height: 160)
                } else {
                    body
                }
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: PopRadius.sm, style: .continuous))
    }
}
