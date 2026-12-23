import SwiftUI
import AppKit

// MARK: - Dedicated Bob-Style In-Place Translation ViewModel & Floating Card

@MainActor
public final class TranslationSessionViewModel: ObservableObject {
    @Published public var sourceText: String
    @Published public var translatedText: String = ""
    @Published public var detectedSourceCode: String = ""
    @Published public var effectiveTargetLanguage: TranslationLanguage = .en
    /// `.auto` = first ⇄ second language from Settings.
    @Published public var targetLanguage: TranslationLanguage = .auto
    /// What the user says the original is in; `.auto` = detected.
    @Published public var sourceLanguage: TranslationLanguage = .auto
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
    /// What the other engines answered, by engine ID, for the text and languages in `comparisonKey`.
    @Published private(set) var comparisons: [String: Comparison] = [:]
    @Published private(set) var openComparisons: Set<String> = []
    struct Comparison {
        /// Each side request carries its own ID, so a closed or superseded one can't write back later.
        var requestID: UUID?
        var text: String?
        var error: String?
    }
    private var comparisonKey = ""
    private var backRequestID: UUID?
    /// The original that `translatedText` belongs to: after an edit the shown result must not be used for the new text.
    @Published private(set) var translatedSource = ""
    /// Called once per request that ran to its end, with or without an error.
    var onFinish: (() -> Void)?

    public let payload: CapturePayload
    /// Opened empty, to type in.
    let isInput: Bool
    private var activeTask: Task<Void, Never>?
    private(set) var activeRequestID: UUID?
    private var lastPartialAt: TimeInterval = 0

    public init(payload: CapturePayload, settings: AppSettings) {
        self.payload = payload
        let text = payload.text ?? ""
        self.sourceText = payload.isEditable ? text : TextTransformations.cleanedForTranslation(text)
        self.isInput = text.isEmpty
        self.showSourceExpanded = text.isEmpty
        self.openComparisons = Set(settings.translationProviders.filter { $0.comparison == .always }.map(\.id))
        // Keep the user's explicit configured translator ID; never silently substitute another cloud provider!
        self.selectedProviderID = settings.activeTranslationProviderID
        let resolved = TranslationServiceRouter.resolveEffectiveTarget(for: self.sourceText, requestedTarget: .auto, pair: settings.translationPair)
        self.detectedSourceCode = text.isEmpty ? "" : resolved.detectedCode
        self.effectiveTargetLanguage = resolved.target
    }

    public var canActOnTranslation: Bool {
        !isTranslating && errorMessage == nil && !hasUntranslatedEdit && !translatedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var hasUntranslatedEdit: Bool { sourceText.trimmingCharacters(in: .whitespacesAndNewlines) != translatedSource }

    /// The translation with the spaces and line breaks the user had selected around the original.
    var replacementText: String {
        payload.originToken?.keepingOuterBlanks(translatedText) ?? translatedText
    }

    /// Engines shown under the main result, in the order of Settings.
    func comparisonEngines(settings: AppSettings) -> [TranslationProviderConfig] {
        settings.translationProviders.filter { $0.comparison != nil && $0.id != selectedProviderID && settings.isTranslationProviderUsable($0) }
    }

    public func runTranslation(settings: AppSettings) {
        activeTask?.cancel()
        let text = sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            cancel()
            translatedText = ""
            translatedSource = ""
            errorMessage = nil
            detectedSourceCode = ""
            comparisons = [:]
            return
        }

        // Invalidate previous result immediately so stale output can NEVER replace original text!
        let requestID = UUID()
        self.activeRequestID = requestID
        self.translatedText = ""
        self.translatedSource = text
        self.errorMessage = nil
        self.missingLanguages = nil
        self.backTranslation = nil
        self.isBackTranslating = false
        self.backRequestID = nil

        let pair = settings.translationPair, source = sourceLanguage
        let resolved = TranslationServiceRouter.resolveEffectiveTarget(for: text, requestedTarget: targetLanguage, pair: pair, source: source)
        self.detectedSourceCode = resolved.detectedCode
        self.effectiveTargetLanguage = resolved.target

        // Only the main engine changed: the others' answers still hold, so nobody pays for them twice.
        let key = [text, resolved.detectedCode, resolved.target.rawValue].joined(separator: "\n")
        comparisons = key == comparisonKey ? comparisons.filter { $0.value.error == nil } : [:]
        comparisonKey = key
        for engine in comparisonEngines(settings: settings) where openComparisons.contains(engine.id) && comparisons[engine.id] == nil {
            runComparison(providerID: engine.id, settings: settings)
        }

        guard let provider = settings.translationProviders.first(where: { $0.id == selectedProviderID }) else {
            self.isTranslating = false
            self.errorMessage = L("Selected translation engine not found. Choose one in Settings.", "未找到所选翻译引擎，请在设置中重新选择")
            onFinish?()
            return
        }
        guard provider.isEnabled else {
            self.isTranslating = false
            self.errorMessage = L("Translation engine \"\(provider.displayName)\" is disabled. Enable it or switch engines.", "翻译引擎「\(provider.displayName)」当前已停用，请先启用或切换其他引擎")
            onFinish?()
            return
        }
        guard settings.isTranslationProviderUsable(provider) else {
            self.isTranslating = false
            self.errorMessage = L("Translation engine \"\(provider.displayName)\" is not configured. Set its endpoint, API key, or AI channel in Settings.", "翻译引擎「\(provider.displayName)」尚未完成配置，请先在设置中填写接口地址、密钥或 AI 通道")
            onFinish?()
            return
        }

        self.isTranslating = true

        let preferredRoute = settings.preferredAIRoute
        let cliSnapshot = settings.cliConfigs
        let apiSnapshot = settings.apiProviders
        let activeAPI = settings.activeAPIProviderID

        activeTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let res = try await TranslationServiceRouter.translate(
                    text: text,
                    targetLanguage: resolved.target,
                    pair: pair,
                    source: source,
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
                self.onFinish?()
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, self.activeRequestID == requestID else { return }
                self.translatedText = ""
                self.isTranslating = false
                self.missingLanguages = (error as? AppleTranslation.LanguagesMissing)?.pair
                self.errorMessage = error.localizedDescription
                self.onFinish?()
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
        from source: TranslationLanguage = .auto,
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
            pair: settings.translationPair,
            source: source,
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

    func toggleComparison(providerID: String, settings: AppSettings) {
        if openComparisons.remove(providerID) != nil { return }
        openComparisons.insert(providerID)
        if comparisons[providerID]?.text == nil { runComparison(providerID: providerID, settings: settings) }
    }

    private func runComparison(providerID: String, settings: AppSettings) {
        let text = translatedSource
        guard !text.isEmpty, comparisons[providerID]?.requestID == nil else { return }
        let source = sourceLanguage, target = effectiveTargetLanguage, requestID = UUID()
        comparisons[providerID] = Comparison(requestID: requestID)
        Task { @MainActor [weak self] in
            guard let self else { return }
            var done = Comparison()
            do {
                done.text = try await self.translateOnce(text, from: source, to: target, providerID: providerID, settings: settings) { [weak self] partial in
                    guard let self, self.comparisons[providerID]?.requestID == requestID,
                          let next = self.nextPartial(partial, after: self.comparisons[providerID]?.text) else { return }
                    self.comparisons[providerID]?.text = next
                }.translatedText
            } catch {
                done.error = error.localizedDescription
            }
            guard self.comparisons[providerID]?.requestID == requestID else { return }
            self.comparisons[providerID] = done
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
        self.translatedSource = sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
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
    public let onSaveToNote: (() -> Void)?

    /// "main" or the ID of the engine whose text was just copied.
    @State private var copiedID: String?
    @State private var languageDownload: AppleTranslation.LanguagePair?
    @FocusState private var isEditingSource: Bool
    @AppStorage(Self.fontSizeKey) private var fontSize = Self.defaultFontSize

    private static let fontSizeKey = "translation.fontSize"
    private static let defaultFontSize = 14.0
    private static let fontSizes = [12.0, 13, 14, 15, 16, 17, 20, 22]

    /// ⌘+ and ⌘−; `step` 0 (⌘0) goes back to the default.
    static func changeFontSize(by step: Int) {
        let now = UserDefaults.standard.object(forKey: fontSizeKey) as? Double ?? defaultFontSize
        let index = (fontSizes.firstIndex(of: now) ?? 2) + step
        UserDefaults.standard.set(step == 0 ? defaultFontSize : fontSizes[min(max(index, 0), fontSizes.count - 1)], forKey: fontSizeKey)
    }

    public init(
        vm: TranslationSessionViewModel,
        settings: AppSettings,
        onClose: @escaping () -> Void,
        onSaveToNote: (() -> Void)? = nil
    ) {
        self.vm = vm
        self.settings = settings
        self.onClose = onClose
        self.onSaveToNote = onSaveToNote
    }

    /// Borderless chip menu (replaces the bordered system Pickers so the glass surface stays clean).
    private func chip<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        // `.button` + a ButtonStyle lets SwiftUI draw the label; the borderless style hands it to AppKit,
        // which ignores `.font` and `.foregroundStyle`.
        Menu(content: content) {
            Text(title + " ▾")
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Color.primary.opacity(0.06), in: Capsule())
                .contentShape(Capsule())
        }
        .menuStyle(.button)
        .buttonStyle(PopTactileButtonStyle(pressedScale: 1, hoverShape: AnyShape(Capsule())))
        .menuIndicator(.hidden)
    }

    /// A chip that picks one language and translates again.
    private func languageChip(
        _ title: String, selection: ReferenceWritableKeyPath<TranslationSessionViewModel, TranslationLanguage>, automatic: String, help: String
    ) -> some View {
        chip(title) {
            Picker("", selection: Binding(get: { vm[keyPath: selection] }, set: {
                vm[keyPath: selection] = $0
                vm.runTranslation(settings: settings)
            })) {
                ForEach(TranslationLanguage.allCases) { Text($0 == .auto ? automatic : $0.title).tag($0) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        }
        .fixedSize()
        .help(help)
    }

    /// Footer helper: a Kubai icon, or a short word when no icon reads clearly (e.g. 回译).
    private func footerIcon(_ key: String? = nil, text: String? = nil, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { footerLabel(key, text: text) }
            .buttonStyle(PopTactileButtonStyle())
            .disabled(!vm.canActOnTranslation)
            .accessibilityLabel(help)
            .help(help)
    }

    private func footerLabel(_ key: String? = nil, text: String? = nil, isEnabled: Bool? = nil) -> some View {
        let fg = popForegroundColor(for: settings.appearancePreset)
        return Group {
            if let key {
                PopIconView(key, size: 13, color: fg)
            } else {
                Text(text ?? "")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(fg.opacity(isEnabled ?? vm.canActOnTranslation ? 0.85 : 0.35))
                    .padding(.horizontal, 3)
            }
        }
        .frame(minWidth: 26, minHeight: 24)
        .contentShape(Rectangle())
    }

    public var body: some View {
        let _ = settings.appLanguage
        let fg = popForegroundColor(for: settings.appearancePreset)

        VStack(alignment: .leading, spacing: 10) {
            topBar(fg: fg)
            sourceSection(fg: fg)

            // An empty input window is only the field: nothing to show, nothing to press.
            if !vm.translatedSource.isEmpty {
                mainResult(fg: fg)
                    .padding(.horizontal, 2)

                if vm.isBackTranslating || vm.backTranslation != nil {
                    backTranslationBox(fg: fg)
                }

                ForEach(vm.comparisonEngines(settings: settings)) { engine in
                    comparisonRow(engine, fg: fg)
                }

                Rectangle()
                    .fill(Color.primary.opacity(0.08))
                    .frame(height: 0.7)

                footer(fg: fg)
            }
        }
        .padding(14)
        .frame(width: 420)
        .foregroundStyle(fg)
        .popNativeSurface(preset: settings.appearancePreset, shape: .roundedCard(PopRadius.xl))
        .padding(10)
        .environment(\.locale, settings.effectiveLocale)
        .onAppear { isEditingSource = vm.isInput }
    }

    /// [Source] → [Target] … [Engine] [📌] [✕]
    private func topBar(fg: Color) -> some View {
        HStack(spacing: 4) {
            languageChip(
                vm.sourceLanguage == .auto ? TranslationLanguage.localizedDisplayName(forDetectedCode: vm.detectedSourceCode) : vm.sourceLanguage.title,
                selection: \.sourceLanguage, automatic: L("Auto-Detect", "自动检测"),
                help: L("Language of the original. Choose it here if it was detected wrong.", "原文语言，识别错了可在这里更正")
            )
            .foregroundStyle(fg.opacity(0.88))

            PopIconView("arrow-right", size: 11, color: fg.opacity(0.45))
                .accessibilityHidden(true)

            let pair = settings.translationPair
            languageChip(
                vm.targetLanguage == .auto && vm.translatedSource.isEmpty ? L("Auto", "自动") : vm.effectiveTargetLanguage.title,
                selection: \.targetLanguage, automatic: L("Auto (\(pair.first.title) ⇄ \(pair.second.title))", "自动（\(pair.first.title) ⇄ \(pair.second.title)）"),
                help: L("Translate into", "翻译成")
            )
            .foregroundStyle(fg.opacity(0.88))

            Spacer(minLength: 0)

            let engines = settings.translationProviders.filter(settings.isTranslationProviderUsable)
            if !engines.isEmpty {
                chip(settings.translationProviders.first(where: { $0.id == vm.selectedProviderID })?.displayName ?? L("Engine", "引擎")) {
                    // Keep engine switching scoped to this session; never overwrite the global default.
                    Picker("", selection: Binding(get: { vm.selectedProviderID }, set: {
                        vm.selectedProviderID = $0
                        vm.runTranslation(settings: settings)
                    })) {
                        ForEach(engines) { Text($0.displayName).tag($0.id) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
                .foregroundStyle(Color.accentColor)
                .help(L("Switch Engine · ⌘R translates again", "切换引擎 · ⌘R 重新翻译"))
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
            .help(vm.isPinned ? L("Unpin (⌘P)", "取消固定（⌘P）") : L("Pin: stays open when you click elsewhere (⌘P)", "固定：点击别处不收起（⌘P）"))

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
            .help(L("Close (⌘W)", "关闭（⌘W）"))
        }
    }

    /// The original: one collapsed line for a selection, a field for typed text. Editable in both, Return translates again.
    private func sourceSection(fg: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            if !vm.isInput {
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
                .help(vm.showSourceExpanded ? L("Collapse Original", "收起原文") : L("Show and Edit Original", "展开并修改原文"))
            }

            if vm.showSourceExpanded {
                TextField(L("Type or paste text to translate", "输入或粘贴要翻译的文字"), text: $vm.sourceText, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: vm.isInput ? fontSize : 12))
                    .lineSpacing(3)
                    .foregroundStyle(fg.opacity(vm.isInput ? 0.95 : 0.72))
                    .lineLimit(vm.isInput ? 3...9 : 1...6)
                    .focused($isEditingSource) // ↩ and ⇧↩: AppCoordinator.handleTranslationKey

                if vm.isInput || vm.hasUntranslatedEdit {
                    let canTranslate = vm.hasUntranslatedEdit && !vm.sourceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    HStack {
                        Text(L("⇧↩ New Line", "⇧↩ 换行"))
                            .font(.system(size: 11))
                            .foregroundStyle(fg.opacity(0.38))
                        Spacer()
                        Button(L("Translate ↩", "翻译 ↩")) { vm.runTranslation(settings: settings) }
                            .buttonStyle(PopInlineButtonStyle(tint: .accentColor))
                            .font(.system(size: 12, weight: .medium))
                            .disabled(!canTranslate)
                            .opacity(canTranslate ? 1 : 0.4)
                    }
                }
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, vm.isInput ? 9 : 6)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: PopRadius.sm, style: .continuous))
    }

    /// Primary translation (content-driven height, no wasted black void!)
    @ViewBuilder
    private func mainResult(fg: Color) -> some View {
        if let err = vm.errorMessage {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Text(err)
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Group {
                    if let pair = vm.missingLanguages {
                        Button(L("Download…", "下载…")) { languageDownload = pair }
                    } else {
                        Button(L("Retry", "重试")) { vm.runTranslation(settings: settings) }
                            .help(L("Translate Again (⌘R)", "重新翻译（⌘R）"))
                    }
                }
                .buttonStyle(PopSecondaryButtonStyle())
                .controlSize(.small)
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
            resultText(vm.translatedText, size: fontSize, color: fg, scrollsAbove: 260, height: 168)
                .padding(.vertical, 4)
                .opacity(vm.hasUntranslatedEdit ? 0.45 : 1) // belongs to the text before the edit
        }
    }

    /// Long results scroll in a fixed box instead of being cut.
    @ViewBuilder
    private func resultText(_ text: String, size: Double, color: Color, scrollsAbove limit: Int, height: CGFloat) -> some View {
        let body = Text(text)
            .font(.system(size: size))
            .lineSpacing(size * 0.32)
            .foregroundStyle(color)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        if text.count > limit || text.filter({ $0 == "\n" }).count > 6 {
            ScrollView { body }.frame(height: height * size / Self.defaultFontSize)
        } else {
            body
        }
    }

    private func box<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4, content: content)
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: PopRadius.sm, style: .continuous))
    }

    private func smallIcon(_ key: String, _ label: String, fg: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            PopIconView(key, size: 11, color: fg.opacity(0.5))
                .frame(width: 18, height: 18)
        }
        .buttonStyle(PopTactileButtonStyle())
        .accessibilityLabel(label)
        .help(label)
    }

    private func backTranslationBox(fg: Color) -> some View {
        box {
            HStack(spacing: 5) {
                Text(L("Back-Translation Check", "回译校验"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(fg.opacity(0.55))
                if vm.isBackTranslating { ProgressView().controlSize(.mini) }
                Spacer()
                smallIcon("x", L("Dismiss Back-Translation", "收起回译"), fg: fg) { vm.closeBackTranslation() }
            }
            if let text = vm.backTranslation {
                resultText(text, size: fontSize - 1, color: fg.opacity(0.78), scrollsAbove: 360, height: 160)
            }
        }
    }

    /// Another engine under the main result: a closed row until it is opened, unless Settings says it always translates.
    private func comparisonRow(_ engine: TranslationProviderConfig, fg: Color) -> some View {
        let answer = vm.comparisons[engine.id]
        let isOpen = vm.openComparisons.contains(engine.id)
        return box {
            HStack(spacing: 5) {
                Button {
                    vm.toggleComparison(providerID: engine.id, settings: settings)
                } label: {
                    HStack(spacing: 5) {
                        PopIconView(isOpen ? "chevron-down" : "chevron-right", size: 11, color: fg.opacity(0.45))
                        Text(engine.displayName)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(fg.opacity(0.55))
                        if answer?.requestID != nil { ProgressView().controlSize(.mini) }
                        Spacer()
                    }
                    .padding(.horizontal, 4)
                    .padding(.vertical, 2)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PopTactileButtonStyle(pressedScale: 1))
                .padding(.leading, -4)
                .help(isOpen ? L("Collapse", "收起") : L("Translate with \(engine.displayName)", "用 \(engine.displayName) 翻译"))

                if isOpen, answer?.requestID == nil, let text = answer?.text {
                    smallIcon(copiedID == engine.id ? "check" : "copy", L("Copy", "复制"), fg: fg) { copy(text, id: engine.id) }
                }
            }
            if isOpen, let error = answer?.error {
                Text(error)
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            } else if isOpen, let text = answer?.text {
                resultText(text, size: fontSize - 1, color: fg.opacity(vm.hasUntranslatedEdit ? 0.4 : 0.78), scrollsAbove: 360, height: 160)
            }
        }
    }

    /// Ticked engines stay under the result in every later translation; a new one also translates right away.
    private func comparisonMenu(_ engines: [TranslationProviderConfig]) -> some View {
        Menu {
            Section(L("Show Below the Translation", "显示在译文下方")) {
                ForEach(engines) { engine in
                    Toggle(engine.displayName, isOn: Binding(get: { engine.comparison != nil }, set: { isOn in
                        guard let i = settings.translationProviders.firstIndex(where: { $0.id == engine.id }) else { return }
                        settings.translationProviders[i].comparison = isOn ? .onDemand : nil
                        if isOn != vm.openComparisons.contains(engine.id) { vm.toggleComparison(providerID: engine.id, settings: settings) }
                    }))
                }
            }
        } label: {
            footerLabel(text: L("Compare", "对比"), isEnabled: true)
        }
        .menuStyle(.button)
        .buttonStyle(PopTactileButtonStyle())
        .menuIndicator(.hidden)
        .fixedSize()
        .help(L("Compare: choose engines to show below this translation", "对比：选择要一起显示在译文下方的引擎"))
    }

    private func copy(_ text: String, id: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copiedID = id
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { if copiedID == id { copiedID = nil } }
    }

    /// Helpers on the left, copy + guarded Replace on the right (⌘↩ only once the panel is key: keys never leak to the source app)
    private func footer(fg: Color) -> some View {
        HStack(spacing: 4) {
            footerIcon("builtin.speak", help: L("Read Translation Aloud", "朗读译文")) {
                AppCoordinator.shared.speak(vm.translatedText, near: vm.payload)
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
                footerIcon("builtin.save_to_note", help: L("Save Original & Translation to \(settings.activeNoteTarget.displayName) (⌘S)", "原文与译文收藏到 \(settings.activeNoteTarget.displayName)（⌘S）"), action: onSaveToNote)
            }
            let others = settings.translationProviders.filter { $0.id != vm.selectedProviderID && settings.isTranslationProviderUsable($0) }
            if !others.isEmpty { comparisonMenu(others) }

            Spacer(minLength: 4)

            let didCopy = copiedID == "main"
            Button {
                copy(vm.translatedText, id: "main")
            } label: {
                Label(didCopy ? L("Copied", "已复制") : L("Copy", "复制"), kubai: didCopy ? "check" : "copy", size: 13)
                    .font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(PopSecondaryButtonStyle())
            .controlSize(.small)
            .fixedSize()
            .disabled(!vm.canActOnTranslation)

            if vm.payload.isEditable && vm.payload.originToken != nil {
                Button {
                    Task { @MainActor in
                        switch await AXService.shared.safelyReplaceOriginalSelection(token: vm.payload.originToken, with: vm.replacementText) {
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
                .fixedSize()
                .padding(.leading, 4)
                .disabled(!vm.canActOnTranslation)
                .keyboardShortcut(.return, modifiers: .command)
                .help(L("Replace Original: verifies source app and selection have not changed (⌘↩ when panel is focused)", "替换原文：先核对原应用和选中文字没变，防止写错地方（点过翻译窗后也可按 ⌘↩）"))
            }
        }
    }
}

/// What 「翻译并替换」 shows instead of the window.
struct TranslationReplaceStrip: View {
    @ObservedObject var vm: TranslationSessionViewModel
    @ObservedObject var settings: AppSettings
    let onOpen: () -> Void
    let onCancel: () -> Void

    var body: some View {
        ReplaceStrip(
            status: L("Translating into \(vm.effectiveTargetLanguage.title)…", "正在翻译成\(vm.effectiveTargetLanguage.title)…"),
            error: vm.errorMessage, count: vm.translatedText.count,
            openHelp: L("Open the Translation Window", "打开翻译窗"),
            settings: settings, onOpen: onOpen, onCancel: onCancel
        )
    }
}

/// The same strip while an AI rewrites the selection where it is.
struct RewriteStrip: View {
    @ObservedObject var vm: StreamingSessionViewModel
    @ObservedObject var settings: AppSettings
    let onOpen: () -> Void
    let onCancel: () -> Void

    var body: some View {
        ReplaceStrip(
            status: vm.channelTitle, error: vm.errorMessage, count: vm.latestAssistantResponse.count,
            openHelp: L("Open the Reply Window", "打开回复窗"),
            settings: settings, onOpen: onOpen, onCancel: onCancel
        )
    }
}

/// Under a selection that is about to be replaced: how far it is, a way to stop it, and a click that opens the full window.
private struct ReplaceStrip: View {
    let status: String
    let error: String?
    let count: Int
    let openHelp: String
    @ObservedObject var settings: AppSettings
    let onOpen: () -> Void
    let onCancel: () -> Void

    var body: some View {
        let fg = popForegroundColor(for: settings.appearancePreset)
        HStack(spacing: 4) {
            Button(action: onCancel) {
                PopIconView("x", size: 11, color: fg.opacity(0.6))
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(PopTactileButtonStyle(hoverShape: AnyShape(Circle())))
            .accessibilityLabel(L("Cancel", "取消"))
            .help(L("Cancel (Esc)", "取消（Esc）"))

            Button(action: onOpen) {
                HStack(spacing: 6) {
                    if error != nil {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.orange)
                    } else {
                        ProgressView().controlSize(.mini)
                    }
                    Text(error ?? status)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if error != nil {
                        PopIconView("chevron-right", size: 11, color: fg.opacity(0.5))
                    } else if count > 0 {
                        Text("\(count)")
                            .font(.system(size: 11, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(fg.opacity(0.55))
                            .accessibilityLabel(L("\(count) characters", "\(count) 个字符"))
                    }
                }
                .padding(.horizontal, 6)
                .frame(height: 22)
                .contentShape(Capsule())
            }
            .buttonStyle(PopTactileButtonStyle(pressedScale: 1, hoverShape: AnyShape(Capsule())))
            .help(error ?? openHelp)
        }
        .padding(5)
        .frame(width: 300)
        .foregroundStyle(fg)
        .popNativeSurface(preset: settings.appearancePreset, shape: .capsule)
        .padding(10)
        .environment(\.locale, settings.effectiveLocale)
    }
}
