import SwiftUI
import AppKit
import AVFoundation
import UniformTypeIdentifiers

// MARK: - Shared Custom CLI Confirmation Guard (Used by both AI & Services and Action Studio)

@MainActor
internal func confirmEnableCustomCLI(_ cli: CLIToolConfig) -> Bool {
    let alert = NSAlert()
    alert.alertStyle = .warning
    alert.messageText = L("Enable Custom AI CLI: \"\(cli.name)\"?", "确认启用自定义 AI CLI：「\(cli.name)」")
    let trimmedTemplate = cli.customCommandTemplate.trimmingCharacters(in: .whitespacesAndNewlines)
    let modeDesc = cli.displayMode == .terminalSession
        ? L("Terminal Window (runs executable directly: \(cli.executableNameOrPath))", "终端窗口模式（直接运行可执行文件：\(cli.executableNameOrPath)）")
        : L("Inline Headless (runs command: \(trimmedTemplate.isEmpty ? cli.executableNameOrPath : trimmedTemplate))", "原位无头模式（执行命令：\(trimmedTemplate.isEmpty ? cli.executableNameOrPath : trimmedTemplate)）")
    let templateLine = trimmedTemplate.isEmpty
        ? L("Command Template: (not set — invokes executable directly)", "命令模板：（未配置，直接调用可执行文件）")
        : (cli.displayMode == .terminalSession
            ? L("Command Template: \(trimmedTemplate) (unused in Terminal mode)", "命令模板：\(trimmedTemplate)（终端模式下不生效）")
            : L("Command Template: \(trimmedTemplate)", "命令模板：\(trimmedTemplate)"))
    alert.informativeText = L(
        "Mode: \(modeDesc)\nExecutable: \(cli.executableNameOrPath)\n\(templateLine)\n\nOnly enable CLI tools you trust. Changing the executable, mode, or command automatically revokes approval.",
        "执行方式：\(modeDesc)\n可执行程序：\(cli.executableNameOrPath)\n\(templateLine)\n\n请确认来源可信后再启用（修改程序、模式或命令后将自动撤销授权）："
    )
    alert.addButton(withTitle: L("Enable", "确认启用"))
    alert.addButton(withTitle: L("Cancel", "取消"))
    return alert.runModal() == .alertFirstButtonReturn
}

// MARK: - Unified AI & Services Settings Tab (Overview + Inline Drill-Down)

public struct ServiceProvidersSettingsTab: View {
    @Environment(\.colorScheme) private var scheme
    @ObservedObject public var settings: AppSettings
    @Binding public var requestedSubTab: SubTab?

    public enum SubTab: Int, CaseIterable, Identifiable {
        case ocr = 0
        case translation = 1
        case search = 2
        case ai = 3
        case tts = 4
        case notes = 5

        public var id: Int { rawValue }

        public var title: String {
            switch self {
            case .ocr: return L("OCR", "OCR 识别")
            case .translation: return L("Translation", "翻译引擎")
            case .search: return L("Search", "搜索引擎")
            case .ai: return L("AI Connections", "AI 连接")
            case .tts: return L("Speech (TTS)", "朗读语音")
            case .notes: return L("Notes", "笔记同步")
            }
        }

        public var icon: String {
            switch self {
            case .ocr: return "text.viewfinder"
            case .translation: return "character.bubble"
            case .search: return "magnifyingglass"
            case .ai: return "sparkles"
            case .tts: return "speaker.wave.2"
            case .notes: return "note.text"
            }
        }

        public var cardSummary: String {
            switch self {
            case .ocr: return L("Used for Screen Brush OCR and Extract Text on screenshots", "用于屏幕画笔涂抹取字与截图「提取文字」")
            case .translation: return L("Used for the Translate popover, back-translation, and engine comparison", "用于动作栏「翻译」浮窗、回译与多引擎对比")
            case .search: return L("Used for Search on the Action Bar: web engines and inline Search APIs", "用于动作栏「搜索」，支持网页直达与搜索 API 浮窗")
            case .ai: return L("Used for AI actions and quick prompts", "用于 AI 动作和快捷指令")
            case .tts: return L("Used for Read Aloud on the Action Bar and pronunciation in Translate", "用于动作栏「朗读」与翻译浮窗发音")
            case .notes: return L("Used for Save to Notes: excerpts, screenshots, and full-page web clips", "用于动作栏「收藏」，支持摘录、截图与整页剪藏")
            }
        }

        public var detailSubtitle: String {
            switch self {
            case .ocr: return L("Configure local or cloud OCR engines and test recognition in one click.", "配置本地或云端文字识别引擎，支持一键识别测试。")
            case .translation: return L("Configure default translation engines and target languages with instant latency tests.", "配置原位翻译浮窗的默认引擎与目标语言，支持即时测速验证。")
            case .search: return L("Manage web search templates and Search APIs (Firecrawl, Tavily, Exa). Click for default, hover to switch.", "管理网页搜索与 Firecrawl、Tavily、Exa 等搜索 API；点击走默认，悬停切换。")
            case .ai: return L("Manage desktop AI apps, local CLI tools, direct APIs, and quick prompts.", "统一管理桌面 AI 客户端、命令行工具、直连 API 与快捷指令。")
            case .tts: return L("Choose offline macOS voices or OpenAI-compatible speech APIs with instant preview.", "选择离线系统语音或 OpenAI 兼容语音 API，支持即时试听。")
            case .notes: return L("Save selected text, screenshots, or full web articles to your favorite notes app.", "一键归档选中段落、截图或网页正文到常用笔记工具。")
            }
        }
    }

    @State private var activeSubTab: SubTab?
    @State private var pathRevision: Int = LoginShellPathResolver.shared.revision

    public init(settings: AppSettings, requestedSubTab: Binding<SubTab?> = .constant(nil)) {
        self.settings = settings
        self._requestedSubTab = requestedSubTab
    }

    private struct CardStatus {
        let currentLabel: String
        let secondaryCount: String?
        let badgeText: String
        let ok: Bool
    }

    private func navigate(to tab: SubTab?) {
        activeSubTab = tab
        if requestedSubTab != tab {
            requestedSubTab = tab
        }
    }

    private func status(for tab: SubTab) -> CardStatus {
        _ = pathRevision
        switch tab {
        case .ocr:
            let usableCount = settings.ocrProviders.filter(settings.isOCRProviderUsable).count
            let active = settings.activeOCRProvider
            let displayName = active.displayName
            let requestedMissing = settings.activeOCRProviderID != active.id
            return CardStatus(
                currentLabel: displayName,
                secondaryCount: L("\(usableCount) available", "\(usableCount) 个可用"),
                badgeText: requestedMissing ? L("Fallback (Local)", "已回退本地") : L("Ready", "已就绪"),
                ok: !requestedMissing
            )

        case .translation:
            let usable = settings.translationProviders.filter(settings.isTranslationProviderUsable)
            if let current = settings.translationProviders.first(where: { $0.id == settings.activeTranslationProviderID }) {
                let ok = settings.isTranslationProviderUsable(current)
                return CardStatus(
                    currentLabel: current.displayName,
                    secondaryCount: L("\(usable.count) available", "\(usable.count) 个可用"),
                    badgeText: ok ? L("Ready", "已就绪") : (current.isEnabled ? L("Needs Setup", "待配置") : L("Disabled", "已停用")),
                    ok: ok
                )
            }
            return CardStatus(currentLabel: L("None Selected", "未选择引擎"), secondaryCount: L("\(usable.count) available", "\(usable.count) 个可用"), badgeText: L("Select One", "需选择"), ok: false)

        case .search:
            let usable = settings.searchEngines.filter(\.isUsable)
            let active = settings.activeSearchEngine
            let ok = active.isUsable
            return CardStatus(
                currentLabel: ok ? active.displayName : L("No Active Engine", "无可用引擎"),
                secondaryCount: L("\(usable.count) available", "\(usable.count) 个可用"),
                badgeText: ok ? L("Ready", "已就绪") : L("Needs Setup", "需配置"),
                ok: ok
            )

        case .ai:
            let routes = ActionEditorSummary.aiRoutes()
            let resolved = settings.defaultAIRoute(in: routes)
            let totalReady = routes.count
            switch settings.aiRoute {
            case .plugin:
                return CardStatus(
                    currentLabel: resolved?.title ?? L("Plugin Not Installed", "插件未安装"),
                    secondaryCount: L("\(totalReady) route(s) ready", "\(totalReady) 条通道可用"),
                    badgeText: resolved == nil ? L("Needs Setup", "待配置") : L("Ready", "已就绪"),
                    ok: resolved != nil
                )
            case .autoCLI:
                if let resolved {
                    let isFallbackAPI = resolved.id.hasPrefix("route.api.")
                    return CardStatus(
                        currentLabel: ActionEditorSummary.shortName(of: resolved, settings: settings),
                        secondaryCount: L("\(totalReady) route(s) ready", "\(totalReady) 条通道可用"),
                        badgeText: isFallbackAPI ? L("API Fallback", "走 API 兜底") : L("Ready", "已就绪"),
                        ok: true
                    )
                }
                return CardStatus(currentLabel: L("CLI Not Ready", "命令行未就绪"), secondaryCount: L("\(totalReady) other ready", "\(totalReady) 条其他可用"), badgeText: L("Needs Setup", "待配置"), ok: false)
            case .directAPI:
                if let api = settings.apiProviders.first(where: { $0.id == settings.activeAPIProviderID }) {
                    let ok = api.isConfigured
                    let badge = ok ? L("Ready", "已就绪") : (KeychainStore.boundHostMismatch(for: api.id, destination: api.baseURL) != nil ? L("Re-save Key", "密钥需重存") : L("Needs Setup", "待配置"))
                    return CardStatus(
                        currentLabel: api.displayName,
                        secondaryCount: L("\(totalReady) route(s) ready", "\(totalReady) 条通道可用"),
                        badgeText: badge,
                        ok: ok
                    )
                }
                return CardStatus(currentLabel: L("No API Selected", "未选择 API"), secondaryCount: L("\(totalReady) route(s) ready", "\(totalReady) 条通道可用"), badgeText: L("Needs Setup", "待配置"), ok: false)
            case .desktopApp:
                if let resolved {
                    return CardStatus(
                        currentLabel: ActionEditorSummary.shortName(of: resolved, settings: settings),
                        secondaryCount: L("\(totalReady) route(s) ready", "\(totalReady) 条通道可用"),
                        badgeText: L("Ready", "已就绪"),
                        ok: true
                    )
                }
                return CardStatus(currentLabel: L("No Desktop AI Added", "未添加桌面 AI"), secondaryCount: L("\(totalReady) other ready", "\(totalReady) 条其他可用"), badgeText: L("Add Target", "待添加"), ok: false)
            }

        case .tts:
            let current = settings.activeTTSProvider
            let ok = current.isConfigured
            let usableCount = settings.ttsProviders.filter(\.isConfigured).count
            return CardStatus(
                currentLabel: current.displayName,
                secondaryCount: L("\(usableCount) available", "\(usableCount) 个可用"),
                badgeText: ok ? L("Ready", "已就绪") : L("Needs Setup", "待配置"),
                ok: ok
            )

        case .notes:
            let enabled = settings.noteTargets.filter(\.isEnabled)
            guard !enabled.isEmpty else {
                return CardStatus(currentLabel: L("All Disabled", "全部已停用"), secondaryCount: L("0 available", "0 个可用"), badgeText: L("Enable One", "需启用"), ok: false)
            }
            let readyCount = enabled.filter(\.isReadyToUse).count
            let current = settings.activeNoteTarget
            let ok = current.isReadyToUse
            return CardStatus(
                currentLabel: current.displayName,
                secondaryCount: L("\(readyCount) available", "\(readyCount) 个可用"),
                badgeText: ok ? L("Ready", "已就绪") : current.statusLabel,
                ok: ok
            )
        }
    }

    public var body: some View {
        let palette = PopPalette(colorScheme: scheme)
        Group {
            if let tab = activeSubTab {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 10) {
                        Button {
                            navigate(to: nil)
                        } label: {
                            HStack(spacing: 4) {
                                PopIconView("chevron-left", size: 12, color: .popAccent)
                                Text(L("AI & Services", "AI 与服务"))
                                    .font(.system(size: 13, weight: .medium))
                            }
                        }
                        .buttonStyle(PopInlineButtonStyle(tint: .popAccent))
                        .keyboardShortcut(.escape, modifiers: [])

                        Spacer()
                    }

                    PopPageHeader(title: tab.title, subtitle: tab.detailSubtitle)

                    switch tab {
                    case .ocr:
                        OCRProvidersSection(settings: settings, onJumpToSubTab: { navigate(to: $0) })
                    case .translation:
                        TranslationProvidersSection(settings: settings, onJumpToSubTab: { navigate(to: $0) })
                    case .search:
                        SearchEnginesSection(settings: settings)
                    case .ai:
                        AIProvidersSection(settings: settings, pathRevision: $pathRevision)
                    case .tts:
                        TTSProvidersSection(settings: settings)
                    case .notes:
                        NoteIntegrationsSection(settings: settings)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 20) {
                    PopPageHeader(
                        title: L("AI & Services", "AI 与服务"),
                        subtitle: L("See active providers at a glance. Click any card to configure credentials, switch defaults, or run a live test.", "查看各项能力当前使用的服务，点击卡片即可配置密钥、切换默认项或一键测试。")
                    )

                    LazyVGrid(
                        columns: [
                            GridItem(.flexible(), spacing: 12),
                            GridItem(.flexible(), spacing: 12)
                        ],
                        spacing: 12
                    ) {
                        ForEach(SubTab.allCases) { tab in
                            let st = status(for: tab)
                            Button {
                                navigate(to: tab)
                            } label: {
                                VStack(alignment: .leading, spacing: 10) {
                                    HStack(spacing: 8) {
                                        PopIconView(tab.icon, size: 16, color: .popAccent)
                                        Text(tab.title)
                                            .font(.system(size: 14, weight: .semibold))
                                            .foregroundStyle(palette.primaryText)
                                        Spacer(minLength: 6)
                                        PopStatusPill(st.badgeText, tone: st.ok ? .success : (["密钥需重存", "目录不存在", "Re-save Key", "Folder Missing"].contains(st.badgeText) ? .warning : .neutral), showDot: true)
                                    }

                                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                                        Text(st.currentLabel)
                                            .font(.system(size: 13, weight: .medium))
                                            .foregroundStyle(palette.primaryText)
                                            .lineLimit(1)
                                            .truncationMode(.tail)
                                        if let count = st.secondaryCount {
                                            Text("· \(count)")
                                                .font(.system(size: 11))
                                                .foregroundStyle(palette.mutedText)
                                                .lineLimit(1)
                                                .fixedSize()
                                        }
                                        Spacer(minLength: 4)
                                    }

                                    HStack(spacing: 6) {
                                        Text(tab.cardSummary)
                                            .font(.system(size: 12))
                                            .foregroundStyle(palette.secondaryText)
                                            .lineLimit(2)
                                            .fixedSize(horizontal: false, vertical: true)
                                        Spacer(minLength: 4)
                                        PopIconView("chevron-right", size: 12, color: palette.mutedText)
                                    }
                                }
                                .padding(14)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                                .background(
                                    RoundedRectangle(cornerRadius: PopRadius.lg, style: .continuous)
                                        .fill(palette.cardSurface)
                                        .shadow(color: Color.black.opacity(scheme == .dark ? 0.0 : 0.05), radius: 6, x: 0, y: 2)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: PopRadius.lg, style: .continuous)
                                        .strokeBorder(palette.hairlineBorder, lineWidth: 0.75)
                                )
                                .contentShape(RoundedRectangle(cornerRadius: PopRadius.lg, style: .continuous))
                            }
                            .buttonStyle(PopTactileButtonStyle(pressedScale: 0.99, hoverShape: AnyShape(RoundedRectangle(cornerRadius: PopRadius.lg, style: .continuous))))
                            .accessibilityLabel(L("\(tab.title), active: \(st.currentLabel), \(st.badgeText), click to configure", "\(tab.title)，当前 \(st.currentLabel)，\(st.badgeText)，点按配置"))
                        }
                    }

                    HStack(spacing: 8) {
                        PopIconView("shield", size: 14, color: palette.secondaryText)
                        Text(L("All API keys are encrypted in the macOS Keychain and bound to their server host — changing an endpoint never sends your existing key to a new host.", "所有 API 密钥均加密保存在 macOS 钥匙串，并绑定保存时的服务器域名；修改地址后不会自动携带旧密钥。"))
                            .font(.system(size: 12))
                            .foregroundStyle(palette.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 4)
                }
            }
        }
        .background(PageEntrance(page: activeSubTab))
        .onAppear {
            if let req = requestedSubTab {
                activeSubTab = req
            }
            Task { @MainActor in
                _ = await LoginShellPathResolver.shared.ensureResolved()
                pathRevision = LoginShellPathResolver.shared.revision
            }
        }
        .onChange(of: requestedSubTab) { _, newValue in
            if activeSubTab != newValue {
                withAnimation(PopMotion.surfaceReveal) {
                    activeSubTab = newValue
                }
            }
        }
    }
}

// MARK: - Workshop shortcuts to the shared provider editors

struct WorkshopProviderMenu: View {
    @ObservedObject var settings: AppSettings
    @State private var destination: Destination?

    private enum Destination: String, Identifiable {
        case api
        case cli
        case webAI
        case ocr
        case translation
        case webSearch
        case searchAPI
        case speech

        var id: Self { self }

        var title: String {
            switch self {
            case .api: return L("Direct API", "直连 API")
            case .cli: return L("CLI AI Tool", "命令行 AI")
            case .webAI: return L("Web AI", "网页 AI")
            case .ocr: return L("OCR Engine", "OCR 识别")
            case .translation: return L("Translation Engine", "翻译引擎")
            case .webSearch: return L("Web Search", "网页搜索")
            case .searchAPI: return L("Search API", "搜索 API")
            case .speech: return L("Speech (TTS)", "朗读语音")
            }
        }
    }

    var body: some View {
        Menu {
            Section(L("AI Providers", "AI 服务商")) {
                item(.api)
                item(.cli)
                item(.webAI)
                Button(L("Choose Local App…", "选择本机 App…")) {
                    AIProvidersSection.pickApp(settings: settings, discovered: DesktopAppAIRunner.discoverTargets())
                }
            }
            Section(L("Custom Services", "自定义服务")) {
                item(.ocr)
                item(.translation)
                item(.webSearch)
                item(.searchAPI)
                item(.speech)
            }
        } label: {
            Label(L("Add Service / AI", "添加服务 / AI"), systemImage: "plus")
        }
        .menuStyle(.button)
        .buttonStyle(PopSecondaryButtonStyle())
        .controlSize(.small)
        .sheet(item: $destination) { target in
            VStack(spacing: 0) {
                HStack {
                    Text(target.title).font(.headline)
                    Spacer()
                    Button(L("Close", "关闭")) { destination = nil }
                        .keyboardShortcut(.cancelAction)
                }
                .padding(16)
                Divider()
                ScrollView {
                    editor(for: target).padding(16)
                }
                // The shared sections append their creation form below existing providers.
                .defaultScrollAnchor(.bottom)
            }
            .frame(width: 750, height: 510)
        }
    }

    private func item(_ target: Destination) -> some View {
        Button(target.title + "…") { destination = target }
    }

    @State private var pathRevision = LoginShellPathResolver.shared.revision

    @ViewBuilder
    private func editor(for target: Destination) -> some View {
        switch target {
        case .api, .cli, .webAI:
            AIProvidersSection(settings: settings, pathRevision: $pathRevision,
                               pane: target == .api ? .api : target == .cli ? .cli : .apps, adding: true)
        case .ocr:
            OCRProvidersSection(settings: settings, onJumpToSubTab: { _ in destination = .api }, adding: true)
        case .translation:
            TranslationProvidersSection(settings: settings, onJumpToSubTab: { _ in destination = .api }, adding: true)
        case .webSearch:
            SearchEnginesSection(settings: settings, adding: true)
        case .searchAPI:
            SearchEnginesSection(settings: settings, pane: .api, adding: true,
                                 newAPIKind: .customHTTP, newAPIEndpoint: "", newAPIRequiresKey: false)
        case .speech:
            TTSProvidersSection(settings: settings, adding: true)
        }
    }
}

// MARK: - Shared Form & Status Helpers

private struct ProviderLabeledField<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    let label: String
    let labelWidth: CGFloat
    @ViewBuilder let content: () -> Content

    init(_ label: String, labelWidth: CGFloat = 86, @ViewBuilder content: @escaping () -> Content) {
        self.label = label
        self.labelWidth = labelWidth
        self.content = content
    }

    var body: some View {
        let palette = PopPalette(colorScheme: scheme)
        HStack(alignment: .center, spacing: 10) {
            Text(label)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(palette.secondaryText)
                .frame(width: labelWidth, alignment: .trailing)
            content()
        }
    }
}

private func isValidHeadersJSON(_ raw: String) -> Bool {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty { return true }
    guard let data = trimmed.data(using: .utf8),
          let obj = try? JSONSerialization.jsonObject(with: data) as? [String: String] else {
        return false
    }
    return !obj.isEmpty || trimmed == "{}"
}

private struct ProviderTestBanner: View {
    @Environment(\.colorScheme) private var scheme
    let text: String
    let isSuccess: Bool
    let isRunning: Bool

    var body: some View {
        let palette = PopPalette(colorScheme: scheme)
        HStack(alignment: .top, spacing: 6) {
            if isRunning {
                ProgressView()
                    .controlSize(.mini)
                    .padding(.top, 2)
            } else {
                Image(systemName: isSuccess ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(isSuccess ? Color.green : Color.orange)
                    .padding(.top, 1)
            }
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(isRunning ? palette.secondaryText : (isSuccess ? Color.green : Color.orange))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: PopRadius.xs, style: .continuous)
                .fill(isRunning ? Color.primary.opacity(0.04) : (isSuccess ? Color.green.opacity(0.10) : Color.orange.opacity(0.10)))
        )
    }
}

/// "Not set up yet" is a normal state, so it stays gray. Only a saved key that no longer matches its address needs a warning.
private func needsKeyResave(_ reason: String?) -> Bool {
    reason?.contains("密钥只发往") == true || reason?.contains("bound to ") == true
}

extension NoteTargetConfig {
    /// A chosen folder that disappeared is a real problem; everything else just isn't set up yet.
    var setupTone: PopStatusPill.Tone { (statusLabel == "目录不存在" || statusLabel == "Folder Missing") ? .warning : .neutral }
}

private struct ProviderSetupPill: View {
    let reason: String?

    var body: some View {
        needsKeyResave(reason) ? PopStatusPill(L("Re-save Key", "密钥需重存"), tone: .warning) : PopStatusPill(L("Needs Setup", "待配置"), tone: .neutral)
    }
}

private struct ProviderHintBox: View {
    @Environment(\.colorScheme) private var scheme
    let text: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        let palette = PopPalette(colorScheme: scheme)
        HStack(spacing: 8) {
            Image(systemName: "info.circle")
                .font(.system(size: 12))
                .foregroundStyle(palette.secondaryText)
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(palette.primaryText)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(PopInlineButtonStyle(tint: .popAccent))
                    .font(.system(size: 12, weight: .medium))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: PopRadius.xs, style: .continuous))
    }
}

// MARK: - 1. OCR Providers Editor

private struct OCRProvidersSection: View {
    @Environment(\.colorScheme) private var scheme
    @ObservedObject var settings: AppSettings
    let onJumpToSubTab: (ServiceProvidersSettingsTab.SubTab) -> Void

    @State private var keyDrafts: [String: String] = [:]
    @State private var expandedProviderID: String? = nil
    @State private var testingIDs: Set<String> = []
    @State private var testStatusByID: [String: (text: String, ok: Bool)] = [:]
    @State var adding = false
    @State private var pathRev = LoginShellPathResolver.shared.revision

    @State private var newName: String = ""
    @State private var newKind: OCRProviderKind = .customHTTP
    @State private var newEndpointOrCmd: String = ""
    @State private var newResponsePath: String = "data.text"

    var body: some View {
        let palette = PopPalette(colorScheme: scheme)
        let usable = settings.ocrProviders.filter(settings.isOCRProviderUsable)
        let missingDefaults = OCRProviderConfig.defaultProviders.filter { def in
            !settings.ocrProviders.contains { $0.id == def.id }
        }
        let _ = pathRev

        VStack(alignment: .leading, spacing: 18) {
            let activeEffective = settings.activeOCRProvider
            let didFallback = settings.activeOCRProviderID != activeEffective.id
            PopSettingsGroup(L("Default OCR Engine", "默认识别引擎"), subtitle: L("Apple Vision runs offline and fastest; switch to Multimodal AI or cloud OCR for complex tables, formulas, or handwriting.", "Apple Vision 本地离线速度最快；需要识别复杂表格、公式或手写体时可切换多模态 AI 或云端 OCR。")) {
                PopSettingsRow(L("Default OCR Engine", "默认 OCR 引擎"), icon: "text.viewfinder", showDivider: didFallback) {
                    PopMenuPicker(
                        selection: Binding(get: { activeEffective.id }, set: { settings.activeOCRProviderID = $0 }),
                        options: usable.map(\.id),
                        width: 250
                    ) { id in
                        settings.ocrProviders.first { $0.id == id }?.displayName ?? id
                    }
                }
                if didFallback {
                    let chosen = settings.ocrProviders.first(where: { $0.id == settings.activeOCRProviderID })
                    let chosenIsConfigured = chosen?.isConfigured(apiProviders: settings.apiProviders, activeAPIProviderID: settings.activeAPIProviderID) ?? true
                    let chosenName = chosen?.displayName ?? L("Previous engine", "原引擎")
                    ProviderHintBox(
                        text: L("\"\(chosenName)\" is \(chosenIsConfigured ? "disabled" : "not configured yet") — temporarily using Apple Vision.", "「\(chosenName)」\(chosenIsConfigured ? "未启用" : "尚未完成配置")，暂时使用 Apple Vision。"),
                        actionTitle: L("Switch to Apple Vision", "改用 Apple Vision")
                    ) {
                        settings.activeOCRProviderID = activeEffective.id
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                }
            }

            PopSettingsGroup(L("OCR Providers (\(settings.ocrProviders.count))", "OCR 服务列表 (\(settings.ocrProviders.count))"), subtitle: L("Enable a provider to use or set it as default. Click Test to verify recognition against a sample image.", "勾选启用后可设为默认，点「测试」会用测试图片即时验证识别效果。")) {
                ForEach($settings.ocrProviders) { $provider in
                    let isActive = settings.activeOCRProvider.id == provider.id
                    let isExpanded = expandedProviderID == provider.id
                    let isConfigured = provider.isConfigured(apiProviders: settings.apiProviders, activeAPIProviderID: settings.activeAPIProviderID)
                    let unconfiguredMsg = provider.unconfiguredReason(apiProviders: settings.apiProviders, activeAPIProviderID: settings.activeAPIProviderID)
                    let isTesting = testingIDs.contains(provider.id)
                    let cliBinaryMissing = provider.kind == .customCLI && provider.resolvedCLIExecutablePath == nil

                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            Toggle(provider.displayName, isOn: Binding(
                                get: { provider.isEnabled && isConfigured },
                                set: { wantEnable in
                                    if wantEnable && !isConfigured {
                                        withAnimation(PopMotion.surfaceReveal) { expandedProviderID = provider.id }
                                        ToastHUDController.shared.show(message: unconfiguredMsg ?? L("Finish configuring \"\(provider.displayName)\" first", "请先完成「\(provider.displayName)」的配置"), symbol: "exclamationmark.triangle")
                                    } else if wantEnable && provider.kind == .customCLI {
                                        let alert = NSAlert()
                                        alert.alertStyle = .warning
                                        alert.messageText = L("Enable CLI OCR: \"\(provider.displayName)\"?", "确认启用命令行 OCR：「\(provider.displayName)」")
                                        alert.informativeText = L("This provider will execute the following local command as a subprocess. Verify that you trust it before enabling:\n\n\(provider.cliCommandTemplate)", "该服务商将以子进程运行以下本地命令，请核对来源可信后再启用：\n\n\(provider.cliCommandTemplate)")
                                        alert.addButton(withTitle: L("Enable Command", "已核对命令，确认启用"))
                                        alert.addButton(withTitle: L("Cancel", "取消"))
                                        if alert.runModal() == .alertFirstButtonReturn {
                                            provider.isEnabled = true
                                        }
                                    } else {
                                        provider.isEnabled = wantEnable
                                        if !wantEnable && settings.activeOCRProviderID == provider.id {
                                            settings.activeOCRProviderID = "ocr.apple_vision"
                                        }
                                    }
                                }
                            ))
                            .labelsHidden()
                            .toggleStyle(PopCheckboxToggleStyle(showsLabel: false))
                            .disabled(provider.id == "ocr.apple_vision")

                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(provider.displayName)
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(provider.isEnabled && isConfigured ? palette.primaryText : palette.mutedText)
                                        .lineLimit(1)
                                    PopStatusPill(provider.kind.shortLabel, tone: .neutral)
                                    if isActive {
                                        PopStatusPill(L("Default", "默认"), tone: .accent, showDot: true)
                                    } else if !isConfigured {
                                        ProviderSetupPill(reason: unconfiguredMsg)
                                    } else if !provider.isEnabled {
                                        PopStatusPill(L("Disabled", "已停用"), tone: .neutral)
                                    }
                                }
                                if let subtitle = ocrRowSubtitle(for: provider, unconfiguredMsg: unconfiguredMsg),
                                   isConfigured || isExpanded || needsKeyResave(unconfiguredMsg) {
                                    Text(subtitle)
                                        .font(.system(size: 11))
                                        .foregroundStyle(needsKeyResave(unconfiguredMsg) ? Color.orange : palette.secondaryText)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                            }

                            Spacer(minLength: 8)

                            Button {
                                runOCRTest(provider: provider)
                            } label: {
                                if isTesting {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Text(L("Test", "测试"))
                                }
                            }
                            .buttonStyle(PopSecondaryButtonStyle())
                            .controlSize(.small)
                            .disabled(isTesting || !provider.isEnabled || !isConfigured)

                            if !isActive && provider.isEnabled && isConfigured && !cliBinaryMissing {
                                Button(L("Set Default", "设为默认")) {
                                    settings.activeOCRProviderID = provider.id
                                }
                                .buttonStyle(PopSecondaryButtonStyle())
                                .controlSize(.small)
                            }

                            Button {
                                withAnimation(PopMotion.surfaceReveal) {
                                    expandedProviderID = isExpanded ? nil : provider.id
                                }
                            } label: {
                                HStack(spacing: 3) {
                                    Text(isExpanded ? L("Hide", "收起") : L("Configure", "配置"))
                                    PopIconView(isExpanded ? "chevron-up" : "chevron-down", size: 11, color: .primary)
                                }
                            }
                            .buttonStyle(PopSecondaryButtonStyle())
                            .controlSize(.small)

                            if provider.id != "ocr.apple_vision" {
                                Button {
                                    if settings.activeOCRProviderID == provider.id {
                                        settings.activeOCRProviderID = "ocr.apple_vision"
                                    }
                                    try? KeychainStore.deleteAPIKey(for: provider.id)
                                    settings.ocrProviders.removeAll(where: { $0.id == provider.id })
                                } label: {
                                    PopIconView("trash", size: 13, color: palette.secondaryText)
                                }
                                .buttonStyle(PopInlineButtonStyle(hInset: 5, vInset: 4))
                                .help(L("Delete this OCR provider", "删除此 OCR 服务"))
                                .accessibilityLabel(L("Delete this OCR provider", "删除此 OCR 服务"))
                            }
                        }

                        if isExpanded {
                            ocrDetailEditor(provider: $provider, palette: palette, unconfiguredMsg: unconfiguredMsg)
                        }

                        if isTesting {
                            ProviderTestBanner(text: L("Testing \"\(provider.displayName)\" with sample image…", "正在使用测试图片验证「\(provider.displayName)」…"), isSuccess: true, isRunning: true)
                        } else if let res = testStatusByID[provider.id] {
                            ProviderTestBanner(text: res.text, isSuccess: res.ok, isRunning: false)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 11)

                    if provider.id != settings.ocrProviders.last?.id {
                        Rectangle().fill(palette.subtleDivider).frame(height: 0.6).padding(.leading, 16)
                    }
                }

                Rectangle().fill(palette.subtleDivider).frame(height: 0.6)

                HStack(spacing: 8) {
                    Button {
                        withAnimation(PopMotion.surfaceReveal) { adding.toggle() }
                    } label: {
                        Label(adding ? L("Cancel", "取消") : L("Add OCR Provider", "添加 OCR 服务"), systemImage: adding ? "xmark" : "plus")
                    }
                    .buttonStyle(PopSecondaryButtonStyle())
                    .controlSize(.small)

                    if !missingDefaults.isEmpty {
                        Button(L("Restore Built-ins", "恢复内置")) {
                            settings.ocrProviders.append(contentsOf: missingDefaults)
                        }
                        .buttonStyle(PopSecondaryButtonStyle())
                        .controlSize(.small)
                    }
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                if adding {
                    addOCRForm(palette: palette)
                }
            }
        }
    }

    private func ocrRowSubtitle(for provider: OCRProviderConfig, unconfiguredMsg: String?) -> String? {
        if let unconfiguredMsg { return unconfiguredMsg }
        switch provider.kind {
        case .appleVision:
            return L("Offline on-device · \(provider.useAccurateLevel ? "Accurate" : "Fast")", "本地离线运行 · \(provider.useAccurateLevel ? "高精度" : "快速模式")")
        case .visionAI:
            let apiID = provider.linkedAPIProviderID.isEmpty ? settings.activeAPIProviderID : provider.linkedAPIProviderID
            if let api = settings.apiProviders.first(where: { $0.id == apiID }) {
                return L("Model: \(api.displayName) (\(api.model))", "复用模型：\(api.displayName) (\(api.model))")
            }
            return nil
        case .baiduOCR, .customHTTP:
            return URL(string: provider.endpointURL)?.host ?? provider.endpointURL
        case .customCLI:
            if let resolved = provider.resolvedCLIExecutablePath {
                return L("Executable: \(resolved)", "可执行文件：\(resolved)")
            }
            let tok = provider.cliExecutableToken ?? L("command", "命令")
            return L("\"\(tok)\" not found in PATH — install it or click Configure to rescan", "未在 PATH 中找到 \(tok)，请先安装或点击配置重新检测")
        }
    }

    @ViewBuilder
    private func ocrDetailEditor(provider: Binding<OCRProviderConfig>, palette: PopPalette, unconfiguredMsg: String?) -> some View {
        let p = provider.wrappedValue
        VStack(alignment: .leading, spacing: 9) {
            ProviderLabeledField(L("Display Name", "显示名称")) {
                TextField(L("e.g., Mathpix / Baidu Accurate OCR", "例如：Mathpix / 百度高精度 OCR"), text: provider.name)
                    .textFieldStyle(.pop)
            }

            switch p.kind {
            case .appleVision:
                ProviderLabeledField(L("Languages", "识别语言")) {
                    VStack(alignment: .leading, spacing: 6) {
                        TextField("zh-Hans,zh-Hant,en-US,ja-JP,ko-KR", text: provider.languages)
                            .textFieldStyle(.pop)
                        HStack(spacing: 6) {
                            ForEach([
                                (L("CJK + EN", "中英日韩"), "zh-Hans,zh-Hant,en-US,ja-JP,ko-KR"),
                                (L("ZH + EN", "仅中英"), "zh-Hans,zh-Hant,en-US"),
                                (L("EN Only", "仅英文"), "en-US")
                            ], id: \.1) { label, value in
                                Button(label) { provider.languages.wrappedValue = value }
                                    .buttonStyle(PopSecondaryButtonStyle())
                                    .controlSize(.mini)
                            }
                            Spacer()
                            Toggle(L("High Accuracy", "高精度模式"), isOn: provider.useAccurateLevel)
                                .toggleStyle(PopCheckboxToggleStyle())
                                .controlSize(.small)
                        }
                    }
                }

            case .visionAI:
                let visionAPIs = settings.apiProviders.filter(\.supportsVision)
                ProviderLabeledField(L("Vision Model", "视觉模型")) {
                    PopMenuPicker(selection: provider.linkedAPIProviderID, options: [""] + visionAPIs.map(\.id), width: 320) { id in
                        if id.isEmpty {
                            let active = settings.apiProviders.first { $0.id == settings.activeAPIProviderID }
                            return L("Follow Default API (\(active?.displayName ?? "Not set"))", "跟随默认 API（\(active?.displayName ?? "未设置")）")
                        }
                        return settings.apiProviders.first { $0.id == id }.map { "\($0.displayName) (\($0.model))" } ?? id
                    }
                }
                if let unconfiguredMsg {
                    ProviderHintBox(text: unconfiguredMsg, actionTitle: L("Open AI Connections ›", "前往 AI 连接 ›")) {
                        onJumpToSubTab(.ai)
                    }
                }
                ProviderLabeledField(L("OCR Prompt", "识别指令")) {
                    TextField(L("OCR system instructions", "OCR 提示词"), text: provider.ocrPrompt, axis: .vertical)
                        .textFieldStyle(.pop)
                        .lineLimit(2...4)
                }

            case .baiduOCR:
                ProviderLabeledField(L("Endpoint URL", "接口地址")) {
                    TextField("https://aip.baidubce.com/rest/2.0/ocr/v1/accurate_basic", text: provider.endpointURL)
                        .textFieldStyle(.pop)
                }
                ProviderLabeledField(L("JSON Path", "响应路径")) {
                    TextField("words_result[].words", text: provider.responseJSONPath)
                        .textFieldStyle(.pop)
                }
                ProviderLabeledField(L("Baidu Secret", "百度密钥")) {
                    keychainSecretRow(
                        providerID: p.id,
                        destination: p.endpointURL,
                        label: p.displayName,
                        placeholder: L("Enter API_KEY:SECRET_KEY or access_token…", "填写 API_KEY:SECRET_KEY 或直接填 access_token…"),
                        drafts: $keyDrafts,
                        settings: settings
                    )
                }

            case .customHTTP:
                ProviderLabeledField(L("Endpoint URL", "接口地址")) {
                    TextField("https://api.example.com/v1/ocr", text: provider.endpointURL)
                        .textFieldStyle(.pop)
                }
                ProviderLabeledField(L("JSON Path", "响应路径")) {
                    TextField(L("e.g., data.text or words_result[].words", "例如 data.text 或 words_result[].words"), text: provider.responseJSONPath)
                        .textFieldStyle(.pop)
                }
                ProviderLabeledField(L("Headers JSON", "请求头 JSON")) {
                    VStack(alignment: .leading, spacing: 4) {
                        TextField("{\"Authorization\": \"Bearer {{api_key}}\"}", text: provider.headersJSON)
                            .textFieldStyle(.pop)
                            .font(.system(size: 12, design: .monospaced))
                        if !isValidHeadersJSON(p.headersJSON) {
                            Text(L("Headers must be a valid JSON string map, e.g. {\"Authorization\": \"Bearer {{api_key}}\"}", "请求头需为有效的 JSON 字符串键值对象，如 {\"Authorization\": \"Bearer {{api_key}}\"}"))
                                .font(.system(size: 11))
                                .foregroundStyle(.orange)
                        }
                    }
                }
                ProviderLabeledField(L("Body Template", "请求体模板")) {
                    VStack(alignment: .leading, spacing: 4) {
                        TextField("{\"image\": \"{{image_base64}}\"}", text: provider.bodyTemplate)
                            .textFieldStyle(.pop)
                            .font(.system(size: 12, design: .monospaced))
                        Text(L("Variables: {{image_base64}} (PNG Base64), {{api_key}} (Keychain secret below)", "可用变量：{{image_base64}}（PNG Base64）、{{api_key}}（下方保存的密钥）"))
                            .font(.system(size: 11))
                            .foregroundStyle(palette.mutedText)
                    }
                }
                ProviderLabeledField("API Key") {
                    keychainSecretRow(
                        providerID: p.id,
                        destination: p.endpointURL,
                        label: p.displayName,
                        placeholder: L("Optional — referenced via {{api_key}} in templates…", "可选，模板中用 {{api_key}} 引用…"),
                        drafts: $keyDrafts,
                        settings: settings
                    )
                }

            case .customCLI:
                ProviderLabeledField(L("Command", "命令模板")) {
                    VStack(alignment: .leading, spacing: 4) {
                        TextField("tesseract {{image_path}} stdout -l chi_sim+eng", text: Binding(
                            get: { provider.wrappedValue.cliCommandTemplate },
                            set: { newVal in
                                if newVal != provider.wrappedValue.cliCommandTemplate && provider.wrappedValue.isEnabled {
                                    provider.wrappedValue.isEnabled = false
                                    if settings.activeOCRProviderID == provider.wrappedValue.id {
                                        settings.activeOCRProviderID = "ocr.apple_vision"
                                    }
                                }
                                provider.wrappedValue.cliCommandTemplate = newVal
                            }
                        ))
                        .textFieldStyle(.pop)
                        .font(.system(size: 12, design: .monospaced))

                        HStack(spacing: 8) {
                            Text(L("Use {{image_path}} or $POP_IMAGE_PATH for the temporary image; editing disables the command until re-approved.", "用 {{image_path}} 或 $POP_IMAGE_PATH 引用临时图片；修改命令后需重新勾选确认。"))
                                .font(.system(size: 11))
                                .foregroundStyle(palette.mutedText)
                            Spacer()
                            Button(L("Rescan PATH", "重新检测 PATH")) {
                                Task { @MainActor in
                                    _ = await LoginShellPathResolver.shared.refreshAsync()
                                    pathRev = LoginShellPathResolver.shared.revision
                                }
                            }
                            .buttonStyle(PopInlineButtonStyle(tint: .popAccent))
                            .font(.system(size: 11, weight: .medium))
                        }
                    }
                }
            }
        }
        .padding(12)
        .background(palette.elevatedSurface.opacity(0.65), in: RoundedRectangle(cornerRadius: PopRadius.sm, style: .continuous))
    }

    private func addOCRForm(palette: PopPalette) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                TextField(L("Name (e.g., Mathpix / PaddleOCR)", "名称（如：Mathpix / PaddleOCR）"), text: $newName)
                    .textFieldStyle(.pop)
                PopMenuPicker(selection: $newKind, options: [OCRProviderKind.customHTTP, .customCLI, .baiduOCR, .visionAI], width: 185) { kind in
                    [
                        OCRProviderKind.customHTTP: L("Custom HTTP REST", "自定义 HTTP REST"),
                        .customCLI: L("Local CLI Tool", "本地命令行 CLI"),
                        .baiduOCR: L("Baidu Cloud OCR", "百度智能云 OCR"),
                        .visionAI: L("Multimodal Vision AI", "多模态视觉模型")
                    ][kind] ?? ""
                }
                .onChange(of: newKind) { _, kind in
                    switch kind {
                    case .baiduOCR:
                        if newEndpointOrCmd.isEmpty { newEndpointOrCmd = "https://aip.baidubce.com/rest/2.0/ocr/v1/accurate_basic" }
                        newResponsePath = "words_result[].words"
                    case .customCLI:
                        if newEndpointOrCmd.hasPrefix("http") || newEndpointOrCmd.isEmpty {
                            newEndpointOrCmd = "tesseract {{image_path}} stdout -l chi_sim+eng"
                        }
                    case .customHTTP:
                        if newEndpointOrCmd.contains("tesseract") { newEndpointOrCmd = "" }
                        if newResponsePath == "words_result[].words" { newResponsePath = "data.text" }
                    default:
                        break
                    }
                }
            }

            if newKind != .visionAI {
                HStack(spacing: 8) {
                    TextField(
                        newKind == .customCLI
                            ? L("Command template, e.g., paddleocr --image_dir {{image_path}}", "命令模板，如 paddleocr --image_dir {{image_path}}")
                            : L("Endpoint URL, e.g., https://api.example.com/v1/ocr", "接口地址，如 https://api.example.com/v1/ocr"),
                        text: $newEndpointOrCmd
                    )
                    .textFieldStyle(.pop)

                    if newKind == .customHTTP || newKind == .baiduOCR {
                        TextField(L("Response JSON path", "响应 JSON 路径"), text: $newResponsePath)
                            .textFieldStyle(.pop)
                            .frame(width: 150)
                    }
                }
            }

            HStack {
                Text(
                    newKind == .visionAI
                        ? L("After adding, expand the row above to choose which vision model to use.", "添加后可在上方展开指定要复用的视觉大模型。")
                        : (newKind == .customCLI
                            ? L("CLI OCR providers start disabled and prompt for command approval when checked.", "命令行 OCR 添加后默认停用，启用前会弹出命令确认。")
                            : L("Expands automatically after adding so you can configure headers or Keychain keys.", "添加后会自动展开，方便继续填写请求头或钥匙串密钥。"))
                )
                    .font(.system(size: 11))
                    .foregroundStyle(palette.mutedText)
                Spacer()
                Button(L("Add", "添加")) {
                    let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !name.isEmpty else { return }
                    let item = OCRProviderConfig(
                        name: name,
                        kind: newKind,
                        isEnabled: newKind != .customCLI,
                        endpointURL: (newKind == .customCLI || newKind == .visionAI) ? "" : newEndpointOrCmd.trimmingCharacters(in: .whitespacesAndNewlines),
                        responseJSONPath: newResponsePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? (newKind == .baiduOCR ? "words_result[].words" : "data.text") : newResponsePath.trimmingCharacters(in: .whitespacesAndNewlines),
                        cliCommandTemplate: newKind == .customCLI ? newEndpointOrCmd.trimmingCharacters(in: .whitespacesAndNewlines) : ""
                    )
                    settings.ocrProviders.append(item)
                    expandedProviderID = item.id
                    newName = ""
                    newEndpointOrCmd = ""
                    adding = false
                    ToastHUDController.shared.show(message: newKind == .customCLI ? L("Added \"\(name)\" — check the box to review and enable", "已添加「\(name)」，勾选确认后启用") : L("Added OCR provider \"\(name)\"", "已添加 OCR 服务「\(name)」"))
                }
                .buttonStyle(PopPrimaryButtonStyle())
                .controlSize(.small)
                .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
    }

    private func runOCRTest(provider: OCRProviderConfig) {
        guard let testImage = OCRServiceRouter.makeSelfTestImage() else {
            testStatusByID[provider.id] = (L("Failed to generate sample test image", "无法生成测试图片"), false)
            return
        }
        testingIDs.insert(provider.id)
        testStatusByID.removeValue(forKey: provider.id)
        let apis = settings.apiProviders
        let activeAPI = settings.activeAPIProviderID
        Task { @MainActor in
            defer { testingIDs.remove(provider.id) }
            let start = ProcessInfo.processInfo.systemUptime
            do {
                let recognized = try await OCRServiceRouter.recognizeFullImage(
                    cgImage: testImage,
                    provider: provider,
                    apiProviders: apis,
                    activeAPIProviderID: activeAPI
                )
                let ms = Int((ProcessInfo.processInfo.systemUptime - start) * 1000)
                let cleaned = recognized.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
                if cleaned.isEmpty {
                    testStatusByID[provider.id] = (L("Completed (\(ms) ms), but no text was recognized", "已完成 (\(ms) ms)，但未识别到测试文字"), false)
                } else {
                    testStatusByID[provider.id] = (L("Recognized (\(ms) ms): \(cleaned)", "识别成功 (\(ms) ms)：\(cleaned)"), true)
                }
            } catch {
                testStatusByID[provider.id] = (L("OCR failed: \(error.localizedDescription)", "识别失败：\(error.localizedDescription)"), false)
            }
        }
    }
}

// MARK: - 2. Translation Providers Editor

private struct TranslationProvidersSection: View {
    @Environment(\.colorScheme) private var scheme
    @ObservedObject var settings: AppSettings
    let onJumpToSubTab: (ServiceProvidersSettingsTab.SubTab) -> Void

    @State private var keyDrafts: [String: String] = [:]
    @State private var testingIDs: Set<String> = []
    @State private var testStatusByID: [String: (text: String, ok: Bool)] = [:]
    @State private var expandedProviderID: String? = nil
    @State var adding = false

    @State private var newName: String = ""
    @State private var newKind: TranslationProviderKind = .customHTTP
    @State private var newEndpoint: String = ""
    @State private var newPath: String = "data.text"
    @State private var languageDownload: AppleTranslation.LanguagePair?

    var body: some View {
        let palette = PopPalette(colorScheme: scheme)
        let usable = settings.translationProviders.filter(settings.isTranslationProviderUsable)
        let activeUsable = settings.isTranslationProviderUsable(settings.activeTranslationProvider)
        let missingDefaults = TranslationProviderConfig.defaultProviders.filter { def in
            !settings.translationProviders.contains { $0.id == def.id }
        }

        VStack(alignment: .leading, spacing: 18) {
            PopSettingsGroup(L("Default Translation", "默认翻译配置"), subtitle: L("Translate on the Action Bar opens a window at the selection.", "动作栏的「翻译」会在选中文字旁打开翻译窗。")) {
                PopSettingsRow(L("Default Engine", "默认翻译引擎"), icon: "character.bubble") {
                    PopMenuPicker(selection: $settings.activeTranslationProviderID, options: usable.map(\.id), width: 220) { id in
                        settings.translationProviders.first { $0.id == id }?.displayName ?? id
                    }
                }

                if !activeUsable {
                    ProviderHintBox(
                        text: L("Default engine \"\(settings.activeTranslationProvider.displayName)\" is unavailable — finish setup below or choose another engine above.", "当前默认引擎「\(settings.activeTranslationProvider.displayName)」不可用，请完成下方配置或在上方切换其他可用引擎。")
                    )
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    Rectangle().fill(palette.subtleDivider).frame(height: 0.6).padding(.leading, 16)
                }

                PopSettingsRow(L("First Language", "第一语言"), subtitle: L("Text in any other language is translated into this one", "其他语言的文字都翻译成它"), icon: "globe") {
                    PopMenuPicker(selection: $settings.defaultTranslationTarget, options: TranslationLanguage.allCases, width: 220) {
                        $0 == .auto ? L("Same as This Mac (\(TranslationPair().first.title))", "跟随系统（\(TranslationPair().first.title)）") : $0.title
                    }
                }

                let automaticSecond = TranslationPair(first: settings.defaultTranslationTarget).second
                PopSettingsRow(L("Second Language", "第二语言"), subtitle: L("Text already in the first language is translated into this one", "原文已是第一语言时，翻译成它"), icon: "arrow.left.arrow.right", showDivider: false) {
                    PopMenuPicker(
                        selection: Binding(get: { settings.secondTranslationLanguage == settings.defaultTranslationTarget ? .auto : settings.secondTranslationLanguage },
                                           set: { settings.secondTranslationLanguage = $0 }),
                        options: TranslationLanguage.allCases.filter { $0 == .auto || $0 != settings.translationPair.first }, width: 220
                    ) {
                        $0 == .auto ? L("Automatic (\(automaticSecond.title))", "自动（\(automaticSecond.title)）") : $0.title
                    }
                }
            }

            PopSettingsGroup(L("Translation Engines (\(settings.translationProviders.count))", "翻译引擎列表 (\(settings.translationProviders.count))"), subtitle: L("Ticked engines all appear in the translation window: the default one on top, the others below. Click one there to see its translation; it stays open next time.", "勾选的引擎都会出现在翻译窗：默认引擎在最上面，其他排在下面。点开就能看到它的译文，下次也会自动展开。")) {
                ForEach($settings.translationProviders) { $provider in
                    let isActive = settings.activeTranslationProvider.id == provider.id
                    let isExpanded = expandedProviderID == provider.id
                    let isConfigured = provider.isConfigured(
                        preferredAIRoute: settings.aiRoute,
                        cliConfigs: settings.cliConfigs,
                        apiProviders: settings.apiProviders,
                        activeAPIProviderID: settings.activeAPIProviderID
                    )
                    let unconfiguredMsg = provider.unconfiguredReason(
                        preferredAIRoute: settings.aiRoute,
                        cliConfigs: settings.cliConfigs,
                        apiProviders: settings.apiProviders,
                        activeAPIProviderID: settings.activeAPIProviderID
                    )
                    let isTesting = testingIDs.contains(provider.id)

                    VStack(alignment: .leading, spacing: 9) {
                        HStack(spacing: 8) {
                            Toggle(provider.displayName, isOn: Binding(
                                get: { provider.isEnabled && isConfigured },
                                set: { wantEnable in
                                    if wantEnable && !isConfigured {
                                        withAnimation(PopMotion.surfaceReveal) { expandedProviderID = provider.id }
                                        ToastHUDController.shared.show(message: unconfiguredMsg ?? L("Finish configuring \"\(provider.displayName)\" first", "请先完成「\(provider.displayName)」的配置"), symbol: "exclamationmark.triangle")
                                    } else {
                                        provider.isEnabled = wantEnable
                                        if !wantEnable && settings.activeTranslationProviderID == provider.id,
                                           let fallback = settings.translationProviders.first(where: { $0.id != provider.id && settings.isTranslationProviderUsable($0) }) {
                                            settings.activeTranslationProviderID = fallback.id
                                        }
                                    }
                                }
                            ))
                            .labelsHidden()
                            .toggleStyle(PopCheckboxToggleStyle(showsLabel: false))

                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(provider.displayName)
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(provider.isEnabled && isConfigured ? palette.primaryText : palette.mutedText)
                                        .lineLimit(1)

                                    if isConfigured {
                                        PopStatusPill(isActive ? L("Default", "默认") : (provider.isEnabled ? L("Enabled", "已启用") : L("Disabled", "已停用")), tone: isActive ? .accent : .neutral, showDot: isActive)
                                    } else {
                                        ProviderSetupPill(reason: unconfiguredMsg)
                                    }
                                }
                                if let sub = translationRowSubtitle(for: provider, unconfiguredMsg: unconfiguredMsg),
                                   isConfigured || isExpanded || needsKeyResave(unconfiguredMsg) {
                                    Text(sub)
                                        .font(.system(size: 11))
                                        .foregroundStyle(needsKeyResave(unconfiguredMsg) ? Color.orange : palette.secondaryText)
                                        .lineLimit(1)
                                        .truncationMode(.tail)
                                }
                            }

                            Spacer(minLength: 8)

                            Button {
                                runTranslationTest(provider: provider)
                            } label: {
                                if isTesting {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Text(L("Test", "测试"))
                                }
                            }
                            .buttonStyle(PopSecondaryButtonStyle())
                            .controlSize(.small)
                            .disabled(isTesting || !provider.isEnabled || !isConfigured)

                            if !isActive && provider.isEnabled && isConfigured {
                                Button(L("Set Default", "设为默认")) {
                                    settings.activeTranslationProviderID = provider.id
                                }
                                .buttonStyle(PopSecondaryButtonStyle())
                                .controlSize(.small)
                            }

                            Button {
                                withAnimation(PopMotion.surfaceReveal) {
                                    expandedProviderID = isExpanded ? nil : provider.id
                                }
                            } label: {
                                HStack(spacing: 3) {
                                    Text(isExpanded ? L("Hide", "收起") : L("Configure", "配置"))
                                    PopIconView(isExpanded ? "chevron-up" : "chevron-down", size: 11, color: .primary)
                                }
                            }
                            .buttonStyle(PopSecondaryButtonStyle())
                            .controlSize(.small)

                            if !["trans.google", "trans.apple", "trans.ai"].contains(provider.id) {
                                Button {
                                    try? KeychainStore.deleteAPIKey(for: provider.id)
                                    settings.translationProviders.removeAll(where: { $0.id == provider.id })
                                    if settings.activeTranslationProviderID == provider.id {
                                        settings.activeTranslationProviderID = settings.translationProviders.first(where: settings.isTranslationProviderUsable)?.id ?? "trans.google"
                                    }
                                } label: {
                                    PopIconView("trash", size: 13, color: palette.secondaryText)
                                }
                                .buttonStyle(PopInlineButtonStyle(hInset: 5, vInset: 4))
                                .help(L("Delete this translation engine", "删除此翻译引擎"))
                                .accessibilityLabel(L("Delete this translation engine", "删除此翻译引擎"))
                            }
                        }

                        if isExpanded {
                            translationDetailEditor(provider: $provider, palette: palette, unconfiguredMsg: unconfiguredMsg)
                        }

                        if isTesting {
                            ProviderTestBanner(text: L("Translating \"Hello macOS\"…", "正在试译 \"Hello macOS\"…"), isSuccess: true, isRunning: true)
                        } else if let res = testStatusByID[provider.id] {
                            ProviderTestBanner(text: res.text, isSuccess: res.ok, isRunning: false)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 11)

                    if provider.id != settings.translationProviders.last?.id {
                        Rectangle().fill(palette.subtleDivider).frame(height: 0.6).padding(.leading, 16)
                    }
                }

                Rectangle().fill(palette.subtleDivider).frame(height: 0.6)

                HStack(spacing: 8) {
                    Button {
                        withAnimation(PopMotion.surfaceReveal) { adding.toggle() }
                    } label: {
                        Label(adding ? L("Cancel", "取消") : L("Add Translation Engine", "添加翻译引擎"), systemImage: adding ? "xmark" : "plus")
                    }
                    .buttonStyle(PopSecondaryButtonStyle())
                    .controlSize(.small)

                    if !missingDefaults.isEmpty {
                        Button(L("Restore Built-ins", "恢复内置")) {
                            settings.translationProviders.append(contentsOf: missingDefaults)
                        }
                        .buttonStyle(PopSecondaryButtonStyle())
                        .controlSize(.small)
                    }
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                if adding {
                    addTranslationForm(palette: palette)
                }
            }
        }
        .appleLanguageDownload($languageDownload) {
            if let apple = settings.translationProviders.first(where: { $0.kind == .apple }) { runTranslationTest(provider: apple) }
        }
    }

    private func translationRowSubtitle(for provider: TranslationProviderConfig, unconfiguredMsg: String?) -> String? {
        if let unconfiguredMsg { return unconfiguredMsg }
        switch provider.kind {
        case .googleWeb:
            return L("Ready out of the box — no API key required", "免密钥直连，开箱即用")
        case .apple:
            return L("On this Mac, no key · works offline once languages are downloaded", "在本机翻译，免密钥 · 下载语言包后可离线使用")
        case .deepL:
            return L("Official REST API · Auto-routes Free and Pro keys", "官方 REST API · 自动区分 Free 与 Pro 密钥节点")
        case .customHTTP:
            return URL(string: provider.endpointURL)?.host ?? provider.endpointURL
        case .aiChannel:
            if let api = provider.linkedAPI(in: settings.apiProviders) {
                return L("Always uses \(api.displayName) (\(api.model))", "固定使用 \(api.displayName) (\(api.model))")
            }
            switch settings.aiRoute {
            case .plugin:
                return PluginStore.shared.plugin(id: settings.defaultPluginAI).map { L("Uses Plugin: \($0.name)", "复用插件：\($0.name)") }
            case .directAPI:
                if let api = settings.apiProviders.first(where: { $0.id == settings.activeAPIProviderID }) {
                    return L("Uses Direct API: \(api.displayName) (\(api.model))", "复用直连 API：\(api.displayName) (\(api.model))")
                }
                return nil
            case .autoCLI:
                if let cli = settings.cliConfigs.first(where: { $0.isEnabled && LoginShellPathResolver.shared.resolveExecutable($0.executableNameOrPath) != nil }) {
                    return L("Uses Local CLI: \(cli.name)", "复用本机 CLI：\(cli.name)")
                }
                return nil
            case .desktopApp:
                return nil
            }
        }
    }

    @ViewBuilder
    private func translationDetailEditor(provider: Binding<TranslationProviderConfig>, palette: PopPalette, unconfiguredMsg: String?) -> some View {
        let p = provider.wrappedValue
        VStack(alignment: .leading, spacing: 9) {
            ProviderLabeledField(L("Engine Name", "引擎名称")) {
                TextField(L("Engine Name", "引擎名称"), text: provider.name)
                    .textFieldStyle(.pop)
            }

            if p.kind == .apple {
                ProviderHintBox(text: unconfiguredMsg ?? L(
                    "macOS asks to download a language the first time you need it. Click Test to download English and Simplified Chinese now.",
                    "首次用到某种语言时，macOS 会询问是否下载。点击「测试」可现在下载英语和简体中文。"
                ))
            } else if p.kind == .aiChannel {
                if let unconfiguredMsg {
                    ProviderHintBox(text: unconfiguredMsg, actionTitle: L("Open AI Connections ›", "前往 AI 连接 ›")) {
                        onJumpToSubTab(.ai)
                    }
                }
                if p.linkedModel == TranslationProviderConfig.hyMTModel {
                    let command = "ollama pull \(TranslationProviderConfig.hyMTModel)"
                    ProviderHintBox(
                        text: L("A small open translation model from Tencent (1.3 GB) that runs on this Mac. Install Ollama, then run in Terminal: \(command)", "腾讯开源的小型翻译模型（1.3 GB），在本机运行。安装 Ollama 后，在终端运行：\(command)"),
                        actionTitle: L("Copy Command", "复制命令")
                    ) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(command, forType: .string)
                        ToastHUDController.shared.show(message: L("Command copied", "已复制命令"))
                    }
                }
                ProviderLabeledField(L("AI Connection", "AI 连接")) {
                    PopMenuPicker(
                        selection: Binding(
                            get: { p.linkedAPIProviderID ?? "" },
                            set: {
                                provider.linkedAPIProviderID.wrappedValue = $0.isEmpty ? nil : $0
                                provider.linkedModel.wrappedValue = nil // model names belong to one service
                            }
                        ),
                        options: [""] + settings.apiProviders.map(\.id), width: 320
                    ) { id in
                        if id.isEmpty { return L("Follow Default AI Connection", "跟随默认 AI 连接") }
                        return settings.apiProviders.first { $0.id == id }?.displayName ?? id
                    }
                }
                if let linked = settings.apiProviders.first(where: { $0.id == p.linkedAPIProviderID }) {
                    ProviderLabeledField(L("Model", "模型")) {
                        TextField(L("Same as the connection: \(linked.model)", "与该连接相同：\(linked.model)"), text: Binding(
                            get: { p.linkedModel ?? "" },
                            set: { provider.linkedModel.wrappedValue = $0.isEmpty ? nil : $0 }
                        ))
                        .textFieldStyle(.pop)
                    }
                }
                ProviderLabeledField(L("Prompt", "翻译指令")) {
                    VStack(alignment: .leading, spacing: 4) {
                        TextField(L("Use {{target_lang}} and {{text}}", "可用 {{target_lang}} 与 {{text}}"), text: provider.customPrompt, axis: .vertical)
                            .textFieldStyle(.pop)
                            .lineLimit(2...5)
                        HStack {
                            Text(L("Variables: {{target_lang}} target language, {{text}} source text", "变量：{{target_lang}} 目标语言、{{text}} 原文"))
                                .font(.system(size: 11))
                                .foregroundStyle(palette.mutedText)
                            Spacer()
                            Button(L("Reset Prompt", "恢复默认指令")) {
                                provider.customPrompt.wrappedValue = p.linkedModel == TranslationProviderConfig.hyMTModel
                                    ? TranslationProviderConfig.hyMTPrompt : TranslationProviderConfig.defaultCustomPrompt
                            }
                            .buttonStyle(PopInlineButtonStyle(tint: .popAccent))
                            .font(.system(size: 11, weight: .medium))
                        }
                    }
                }
            } else {
                ProviderLabeledField(L("Endpoint URL", "接口地址")) {
                    HStack(spacing: 8) {
                        TextField("Endpoint URL", text: provider.endpointURL)
                            .textFieldStyle(.pop)
                        if p.kind == .googleWeb && p.endpointURL != TranslationServiceRouter.googleEndpoint {
                            Button(L("Reset", "恢复默认")) {
                                provider.endpointURL.wrappedValue = TranslationServiceRouter.googleEndpoint
                            }
                            .buttonStyle(PopSecondaryButtonStyle())
                            .controlSize(.small)
                        }
                    }
                }

                if p.kind != .googleWeb {
                    ProviderLabeledField(L("JSON Path", "响应路径")) {
                        TextField(p.kind == .deepL ? "translations[0].text" : L("e.g., data.text", "例如 data.text"), text: provider.responseJSONPath)
                            .textFieldStyle(.pop)
                    }
                }

                if p.kind == .customHTTP {
                    ProviderLabeledField(L("Headers JSON", "请求头 JSON")) {
                        VStack(alignment: .leading, spacing: 4) {
                            TextField("{\"Content-Type\": \"application/json\"}", text: provider.headersJSON)
                                .textFieldStyle(.pop)
                                .font(.system(size: 12, design: .monospaced))
                            if !isValidHeadersJSON(p.headersJSON) {
                                Text(L("Headers must be a valid JSON string map", "请求头需为有效的 JSON 字符串键值对象"))
                                    .font(.system(size: 11))
                                    .foregroundStyle(.orange)
                            }
                        }
                    }
                    ProviderLabeledField(L("Body Template", "请求体模板")) {
                        VStack(alignment: .leading, spacing: 4) {
                            TextField("{\"text\": \"{{text}}\", \"source\": \"{{from}}\", \"target\": \"{{to}}\"}", text: provider.bodyTemplate)
                                .textFieldStyle(.pop)
                                .font(.system(size: 12, design: .monospaced))
                            Text(L("Variables: {{text}}, {{from}}, {{to}}, {{api_key}}", "可用变量：{{text}}、{{from}}、{{to}}、{{api_key}}"))
                                .font(.system(size: 11))
                                .foregroundStyle(palette.mutedText)
                        }
                    }
                }

                if p.requiresKeychainSecret {
                    ProviderLabeledField(p.kind == .deepL ? "Auth Key" : "API Key") {
                        VStack(alignment: .leading, spacing: 4) {
                            keychainSecretRow(
                                providerID: p.id,
                                destination: p.endpointURL,
                                label: p.displayName,
                                placeholder: p.kind == .deepL ? L("Enter DeepL Auth Key to store in Keychain…", "输入 DeepL Auth Key 存入钥匙串…") : L("Optional — referenced via {{api_key}}…", "可选，模板用 {{api_key}} 引用…"),
                                drafts: $keyDrafts,
                                settings: settings
                            )
                            if p.kind == .deepL {
                                Text(L("Free keys end with :fx; Pro keys automatically route to api.deepl.com.", "免费版密钥以 :fx 结尾；正式版密钥会自动切换至 api.deepl.com 节点。"))
                                    .font(.system(size: 11))
                                    .foregroundStyle(palette.mutedText)
                            }
                        }
                    }
                }
            }
        }
        .padding(12)
        .background(palette.elevatedSurface.opacity(0.65), in: RoundedRectangle(cornerRadius: PopRadius.sm, style: .continuous))
    }

    private func addTranslationForm(palette: PopPalette) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                TextField(L("Name (e.g., LibreTranslate / Academic AI)", "名称（如：小牛翻译 / 彩云小译 / LibreTranslate）"), text: $newName)
                    .textFieldStyle(.pop)
                PopMenuPicker(selection: $newKind, options: [TranslationProviderKind.customHTTP, .deepL, .aiChannel], width: 185) { kind in
                    [
                        TranslationProviderKind.customHTTP: L("Custom HTTP REST", "自定义 HTTP REST"),
                        .deepL: "DeepL API",
                        .aiChannel: L("Custom AI Prompt", "AI 定制指令翻译")
                    ][kind] ?? ""
                }
                .onChange(of: newKind) { _, kind in
                    switch kind {
                    case .deepL:
                        if newEndpoint.isEmpty { newEndpoint = "https://api-free.deepl.com/v2/translate" }
                        newPath = "translations[0].text"
                    case .customHTTP:
                        if newEndpoint == "https://api-free.deepl.com/v2/translate" { newEndpoint = "" }
                        if newPath == "translations[0].text" { newPath = "data.text" }
                    default:
                        break
                    }
                }
            }

            if newKind != .aiChannel {
                HStack(spacing: 8) {
                    TextField(L("Endpoint URL, e.g., https://api.example.com/translate", "Endpoint URL，如 https://api.example.com/translate"), text: $newEndpoint)
                        .textFieldStyle(.pop)
                    TextField(L("Response JSON path", "响应 JSON 路径"), text: $newPath)
                        .textFieldStyle(.pop)
                        .frame(width: 155)
                }
            }

            HStack {
                Text(newKind == .aiChannel
                    ? L("Set its own prompt after adding, and its own AI connection and model if you like.", "添加后可单独设置翻译指令，也可指定专用的 AI 连接和模型。")
                    : L("Expands automatically after adding so you can fill in API keys or body templates.", "添加后会自动展开，方便继续填写密钥或请求体模板。"))
                    .font(.system(size: 11))
                    .foregroundStyle(palette.mutedText)
                Spacer()
                Button(L("Add", "添加")) {
                    let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !name.isEmpty else { return }
                    let defaultPath = newKind == .deepL ? "translations[0].text" : "data.text"
                    let cleanPath = newPath.trimmingCharacters(in: .whitespacesAndNewlines)
                    let item = TranslationProviderConfig(
                        name: name,
                        kind: newKind,
                        endpointURL: newKind == .aiChannel ? "" : newEndpoint.trimmingCharacters(in: .whitespacesAndNewlines),
                        responseJSONPath: cleanPath.isEmpty ? defaultPath : cleanPath
                    )
                    settings.translationProviders.append(item)
                    expandedProviderID = item.id
                    newName = ""
                    newEndpoint = ""
                    adding = false
                    ToastHUDController.shared.show(message: L("Added translation engine \"\(name)\"", "已添加翻译引擎「\(name)」"))
                }
                .buttonStyle(PopPrimaryButtonStyle())
                .controlSize(.small)
                .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
    }

    private func runTranslationTest(provider: TranslationProviderConfig) {
        testingIDs.insert(provider.id)
        testStatusByID.removeValue(forKey: provider.id)
        let preferredRoute = settings.aiRoute
        let clis = settings.cliConfigs
        let apis = settings.apiProviders
        let activeAPI = settings.activeAPIProviderID
        Task { @MainActor in
            defer { testingIDs.remove(provider.id) }
            let start = ProcessInfo.processInfo.systemUptime
            do {
                let res = try await TranslationServiceRouter.translate(
                    text: "Hello macOS",
                    targetLanguage: .zhHans,
                    provider: provider,
                    preferredAIRoute: preferredRoute,
                    cliConfigs: clis,
                    apiProviders: apis,
                    activeAPIProviderID: activeAPI
                )
                let ms = Int((ProcessInfo.processInfo.systemUptime - start) * 1000)
                testStatusByID[provider.id] = (L("Translated (\(ms) ms): \(res.translatedText)", "翻译成功 (\(ms) ms)：\(res.translatedText)"), true)
            } catch {
                testStatusByID[provider.id] = (L("Translation failed: \(error.localizedDescription)", "翻译失败：\(error.localizedDescription)"), false)
                if let missing = error as? AppleTranslation.LanguagesMissing { languageDownload = missing.pair }
            }
        }
    }
}

// MARK: - 3. Search Engines Editor (Web URL Templates + Search APIs)

private struct SearchEnginesSection: View {
    @Environment(\.colorScheme) private var scheme
    @ObservedObject var settings: AppSettings

    enum Pane: CaseIterable {
        case web, api
        var title: String { self == .web ? L("Web Search", "网页搜索") : L("Search APIs", "搜索 API") }
    }

    @State var pane: Pane = .web
    @State private var expandedID: String? = nil
    @State var adding = false
    @State private var keyDrafts: [String: String] = [:]
    @State private var testingIDs: Set<String> = []
    @State private var testStatusByID: [String: (text: String, ok: Bool)] = [:]

    // New Web engine drafts
    @State private var newWebName: String = ""
    @State private var newWebTemplate: String = ""

    // New Search API drafts
    @State private var newAPIName: String = ""
    @State var newAPIKind: SearchEngineKind = .firecrawl
    @State var newAPIEndpoint: String = SearchEngineKind.firecrawl.defaultEndpoint
    @State var newAPIRequiresKey: Bool = true
    @State private var newAPIResponsePath: String = "results"

    private let apiKinds: [SearchEngineKind] = [.firecrawl, .tavily, .exa, .braveAPI, .serper, .customHTTP]

    var body: some View {
        let palette = PopPalette(colorScheme: scheme)
        let usable = settings.searchEngines.filter(\.isUsable)
        let activeEffective = settings.activeSearchEngine

        VStack(alignment: .leading, spacing: 16) {
            PopSettingsGroup(L("Default Search Engine", "默认搜索引擎"), subtitle: L("Click Search for your default engine, or hover to switch. Web search supports ⇧ for background tab and ⌥ for exact phrase.", "点击「搜索」走默认引擎，悬停可切换；网页搜索支持 ⇧ 后台打开、⌥ 精确搜索。")) {
                PopSettingsRow(L("Default Engine", "默认引擎"), icon: "magnifyingglass", showDivider: false) {
                    PopMenuPicker(
                        selection: Binding(get: { activeEffective.id }, set: { settings.activeSearchEngineID = $0 }),
                        options: usable.map(\.id),
                        width: 240
                    ) { id in
                        guard let eng = settings.searchEngines.first(where: { $0.id == id }) else { return id }
                        return eng.isAPI ? L("\(eng.displayName) (Inline API)", "\(eng.displayName)（API 浮窗）") : eng.displayName
                    }
                }
            }

            PopSegmentedPicker(selection: $pane, options: Pane.allCases, title: \.title)

            switch pane {
            case .web:
                webEnginesPane(palette: palette)
            case .api:
                apiEnginesPane(palette: palette)
            }
        }
        .onChange(of: pane) { _, _ in adding = false }
    }

    // MARK: Web URL Engines Pane

    private func webEnginesPane(palette: PopPalette) -> some View {
        let webIndices = settings.searchEngines.indices.filter { !settings.searchEngines[$0].isAPI }
        let missingDefaults = SearchEngineConfig.defaultWebEngines.filter { def in
            !settings.searchEngines.contains { $0.id == def.id }
        }
        let candidateValid = SearchEngineConfig(name: newWebName, kind: .webURL, urlTemplate: newWebTemplate.trimmingCharacters(in: .whitespacesAndNewlines)).isConfigured

        return PopSettingsGroup(L("Web Search Engines (\(webIndices.count))", "网页搜索引擎 (\(webIndices.count))"), subtitle: L("Checked engines appear in the Action Bar hover menu. Click Test to open a sample search in your browser.", "勾选后即出现在动作栏悬停菜单中；点「测试」在浏览器打开示例搜索。")) {
            ForEach(webIndices, id: \.self) { idx in
                let binding = $settings.searchEngines[idx]
                let eng = settings.searchEngines[idx]
                let isDefault = settings.activeSearchEngine.id == eng.id && eng.isUsable
                let isExpanded = expandedID == eng.id

                VStack(alignment: .leading, spacing: 9) {
                    HStack(spacing: 8) {
                        Toggle(eng.displayName, isOn: Binding(
                            get: { eng.isUsable },
                            set: { wantEnable in
                                if wantEnable && !eng.isConfigured {
                                    withAnimation(PopMotion.surfaceReveal) { expandedID = eng.id }
                                    ToastHUDController.shared.show(message: L("URL template for \"\(eng.displayName)\" must start with http(s):// and include {{query}}", "「\(eng.displayName)」的 URL 模板需以 http(s):// 开头并包含 {{query}}"), symbol: "exclamationmark.triangle")
                                } else {
                                    settings.searchEngines[idx].isEnabled = wantEnable
                                    if !wantEnable && settings.activeSearchEngineID == eng.id,
                                       let fallback = settings.searchEngines.first(where: { $0.id != eng.id && $0.isUsable }) {
                                        settings.activeSearchEngineID = fallback.id
                                    }
                                }
                            }
                        ))
                        .labelsHidden()
                        .toggleStyle(PopCheckboxToggleStyle(showsLabel: false))

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(eng.name.isEmpty ? L("Untitled Engine", "未命名引擎") : eng.displayName)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(eng.isUsable ? palette.primaryText : palette.mutedText)
                                    .lineLimit(1)
                                if isDefault {
                                    PopStatusPill(L("Default", "默认"), tone: .accent, showDot: true)
                                } else if !eng.isConfigured {
                                    PopStatusPill(L("Invalid URL", "模板无效"), tone: .warning)
                                } else if !eng.isEnabled {
                                    PopStatusPill(L("Disabled", "已停用"), tone: .neutral)
                                }
                            }
                            Text(eng.urlTemplate)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(eng.isConfigured ? palette.secondaryText : Color.orange)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }

                        Spacer(minLength: 8)

                        Button(L("Test", "测试")) {
                            if let url = eng.buildURL(for: "PopAllInOne") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        .buttonStyle(PopSecondaryButtonStyle())
                        .controlSize(.small)
                        .disabled(!eng.isConfigured)
                        .help(L("Test this search engine in your default browser", "在默认浏览器中测试此搜索引擎"))

                        if !isDefault && eng.isUsable {
                            Button(L("Set Default", "设为默认")) {
                                settings.activeSearchEngineID = eng.id
                            }
                            .buttonStyle(PopSecondaryButtonStyle())
                            .controlSize(.small)
                        }

                        Button {
                            withAnimation(PopMotion.surfaceReveal) {
                                expandedID = isExpanded ? nil : eng.id
                            }
                        } label: {
                            HStack(spacing: 3) {
                                Text(isExpanded ? L("Hide", "收起") : L("Edit", "编辑"))
                                PopIconView(isExpanded ? "chevron-up" : "chevron-down", size: 11, color: .primary)
                            }
                        }
                        .buttonStyle(PopSecondaryButtonStyle())
                        .controlSize(.small)

                        Button {
                            deleteSearchEngine(eng)
                        } label: {
                            PopIconView("trash", size: 13, color: palette.secondaryText)
                        }
                        .buttonStyle(PopInlineButtonStyle(hInset: 5, vInset: 4))
                        .help(L("Delete this search engine", "删除此搜索引擎"))
                        .accessibilityLabel(L("Delete this search engine", "删除此搜索引擎"))
                        .disabled(settings.searchEngines.count <= 1)
                    }

                    if isExpanded {
                        VStack(alignment: .leading, spacing: 8) {
                            ProviderLabeledField(L("Display Name", "显示名称"), labelWidth: 82) {
                                TextField(L("e.g., Google / GitHub", "例如：Google / GitHub"), text: binding.name)
                                    .textFieldStyle(.pop)
                            }
                            ProviderLabeledField(L("URL Template", "URL 模板"), labelWidth: 82) {
                                VStack(alignment: .leading, spacing: 4) {
                                    TextField("https://example.com/search?q={{query}}", text: binding.urlTemplate)
                                        .textFieldStyle(.pop)
                                        .font(.system(size: 12, design: .monospaced))
                                    if eng.isConfigured, let sample = eng.buildURL(for: "PopAllInOne")?.absoluteString {
                                        Text(L("Sample: \(sample)", "示例链接：\(sample)"))
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundStyle(palette.mutedText)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                    } else {
                                        Text(L("Must start with http:// or https:// and include {{query}}.", "需以 http:// 或 https:// 开头，并包含 {{query}} 占位符。"))
                                            .font(.system(size: 11))
                                            .foregroundStyle(.orange)
                                    }
                                }
                            }
                        }
                        .padding(12)
                        .background(palette.elevatedSurface.opacity(0.65), in: RoundedRectangle(cornerRadius: PopRadius.sm, style: .continuous))
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                if idx != webIndices.last {
                    Rectangle().fill(palette.subtleDivider).frame(height: 0.6).padding(.leading, 16)
                }
            }

            Rectangle().fill(palette.subtleDivider).frame(height: 0.6)

            HStack(spacing: 8) {
                Button {
                    withAnimation(PopMotion.surfaceReveal) { adding.toggle() }
                } label: {
                    Label(adding ? L("Cancel", "取消") : L("Add Web Engine", "添加网页引擎"), systemImage: adding ? "xmark" : "plus")
                }
                .buttonStyle(PopSecondaryButtonStyle())
                .controlSize(.small)

                if !missingDefaults.isEmpty {
                    Button(L("Restore Built-ins", "恢复内置")) {
                        settings.searchEngines.append(contentsOf: missingDefaults)
                    }
                    .buttonStyle(PopSecondaryButtonStyle())
                    .controlSize(.small)
                }
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            if adding {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        TextField(L("Name (e.g., npm / MDN)", "名称（如：npm / MDN）"), text: $newWebName)
                            .textFieldStyle(.pop)
                            .frame(width: 170)
                        TextField("https://example.com/search?q={{query}}", text: $newWebTemplate)
                            .textFieldStyle(.pop)
                            .font(.system(size: 12, design: .monospaced))
                        Button(L("Add", "添加")) {
                            let n = newWebName.trimmingCharacters(in: .whitespacesAndNewlines)
                            let t = newWebTemplate.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !n.isEmpty, SearchEngineConfig(name: n, kind: .webURL, urlTemplate: t).isConfigured else { return }
                            settings.searchEngines.append(SearchEngineConfig(name: n, kind: .webURL, urlTemplate: t))
                            newWebName = ""
                            newWebTemplate = ""
                            adding = false
                            ToastHUDController.shared.show(message: L("Added search engine \"\(n)\"", "已添加搜索引擎「\(n)」"))
                        }
                        .buttonStyle(PopPrimaryButtonStyle())
                        .controlSize(.small)
                        .disabled(newWebName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !candidateValid)
                    }
                    if !newWebTemplate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !candidateValid {
                        Text(L("URL template must start with http:// or https:// and include {{query}}.", "URL 模板需以 http:// 或 https:// 开头，并包含 {{query}} 代表搜索词。"))
                            .font(.system(size: 11))
                            .foregroundStyle(.orange)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
            }
        }
    }

    // MARK: Search APIs Pane

    private func apiEnginesPane(palette: PopPalette) -> some View {
        let apiIndices = settings.searchEngines.indices.filter { settings.searchEngines[$0].isAPI }
        let missingDefaults = SearchEngineConfig.defaultAPIEngines.filter { def in
            !settings.searchEngines.contains { $0.id == def.id }
        }

        return PopSettingsGroup(L("Search APIs (\(apiIndices.count))", "搜索 API (\(apiIndices.count))"), subtitle: L("Displays structured results and clickable links directly in an inline panel with follow-up search. Keys are stored in Keychain.", "在原位浮窗直接展示结构化搜索结果与链接，支持连续追搜；密钥加密存于 macOS 钥匙串。")) {
            if apiIndices.isEmpty {
                Text(L("No Search APIs yet — add one below or restore built-in providers.", "暂未配置搜索 API，点击下方添加或恢复内置服务。"))
                    .font(.system(size: 12))
                    .foregroundStyle(palette.mutedText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
            }

            ForEach(apiIndices, id: \.self) { idx in
                let binding = $settings.searchEngines[idx]
                let eng = settings.searchEngines[idx]
                let isDefault = settings.activeSearchEngine.id == eng.id && eng.isUsable
                let isExpanded = expandedID == eng.id
                let isConfigured = eng.isConfigured
                let unconfiguredMsg = eng.unconfiguredReason
                let isTesting = testingIDs.contains(eng.id)

                VStack(alignment: .leading, spacing: 9) {
                    HStack(spacing: 8) {
                        Toggle(eng.displayName, isOn: Binding(
                            get: { eng.isUsable },
                            set: { wantEnable in
                                if wantEnable && !isConfigured {
                                    withAnimation(PopMotion.surfaceReveal) { expandedID = eng.id }
                                    ToastHUDController.shared.show(message: unconfiguredMsg ?? L("Finish configuring \"\(eng.displayName)\" first", "请先完成「\(eng.displayName)」的配置"), symbol: "exclamationmark.triangle")
                                } else {
                                    settings.searchEngines[idx].isEnabled = wantEnable
                                    if !wantEnable && settings.activeSearchEngineID == eng.id,
                                       let fallback = settings.searchEngines.first(where: { $0.id != eng.id && $0.isUsable }) {
                                        settings.activeSearchEngineID = fallback.id
                                    }
                                }
                            }
                        ))
                        .labelsHidden()
                        .toggleStyle(PopCheckboxToggleStyle(showsLabel: false))

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(eng.name.isEmpty ? L("Untitled API", "未命名 API") : eng.displayName)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(eng.isUsable ? palette.primaryText : palette.mutedText)
                                    .lineLimit(1)
                                PopStatusPill(eng.kind.shortLabel, tone: .neutral)
                                if isDefault {
                                    PopStatusPill(L("Default", "默认"), tone: .accent, showDot: true)
                                } else if !isConfigured {
                                    ProviderSetupPill(reason: unconfiguredMsg)
                                } else if !eng.isEnabled {
                                    PopStatusPill(L("Disabled", "已停用"), tone: .neutral)
                                } else {
                                    PopStatusPill(L("Enabled", "已启用"), tone: .success)
                                }
                            }
                            if isConfigured || isExpanded || needsKeyResave(unconfiguredMsg) {
                                let hostLabel = URL(string: eng.urlTemplate)?.host ?? eng.urlTemplate
                                Text(unconfiguredMsg ?? L("\(hostLabel) · up to \(eng.maxResults) results", "\(hostLabel) · 最多 \(eng.maxResults) 条结果"))
                                    .font(.system(size: 11))
                                    .foregroundStyle(needsKeyResave(unconfiguredMsg) ? Color.orange : palette.secondaryText)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }

                        Spacer(minLength: 8)

                        Button {
                            runAPISearchTest(engine: eng)
                        } label: {
                            if isTesting {
                                ProgressView().controlSize(.mini)
                            } else {
                                Text(L("Test", "测试"))
                            }
                        }
                        .buttonStyle(PopSecondaryButtonStyle())
                        .controlSize(.small)
                        .disabled(isTesting || !isConfigured)

                        if !isDefault && eng.isUsable {
                            Button(L("Set Default", "设为默认")) {
                                settings.activeSearchEngineID = eng.id
                            }
                            .buttonStyle(PopSecondaryButtonStyle())
                            .controlSize(.small)
                        }

                        Button {
                            withAnimation(PopMotion.surfaceReveal) {
                                expandedID = isExpanded ? nil : eng.id
                            }
                        } label: {
                            HStack(spacing: 3) {
                                Text(isExpanded ? L("Hide", "收起") : L("Configure", "配置"))
                                PopIconView(isExpanded ? "chevron-up" : "chevron-down", size: 11, color: .primary)
                            }
                        }
                        .buttonStyle(PopSecondaryButtonStyle())
                        .controlSize(.small)

                        Button {
                            deleteSearchEngine(eng)
                        } label: {
                            PopIconView("trash", size: 13, color: palette.secondaryText)
                        }
                        .buttonStyle(PopInlineButtonStyle(hInset: 5, vInset: 4))
                        .help(L("Delete \(eng.displayName) and its Keychain key", "删除 \(eng.displayName) 及其钥匙串密钥"))
                        .accessibilityLabel(L("Delete \(eng.displayName)", "删除 \(eng.displayName)"))
                    }

                    if isExpanded {
                        apiEngineDetailEditor(binding: binding, palette: palette)
                    }

                    if isTesting {
                        ProviderTestBanner(text: L("Searching \"Swift macOS\" via \"\(eng.displayName)\"…", "正在通过「\(eng.displayName)」试搜 \"Swift macOS\"…"), isSuccess: true, isRunning: true)
                    } else if let res = testStatusByID[eng.id] {
                        ProviderTestBanner(text: res.text, isSuccess: res.ok, isRunning: false)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 11)

                if idx != apiIndices.last {
                    Rectangle().fill(palette.subtleDivider).frame(height: 0.6).padding(.leading, 16)
                }
            }

            Rectangle().fill(palette.subtleDivider).frame(height: 0.6)

            HStack(spacing: 8) {
                Button {
                    withAnimation(PopMotion.surfaceReveal) { adding.toggle() }
                } label: {
                    Label(adding ? L("Cancel", "取消") : L("Add Search API", "添加搜索 API"), systemImage: adding ? "xmark" : "plus")
                }
                .buttonStyle(PopSecondaryButtonStyle())
                .controlSize(.small)

                if !missingDefaults.isEmpty {
                    Button(L("Restore Built-ins", "恢复内置")) {
                        settings.searchEngines.append(contentsOf: missingDefaults)
                    }
                    .buttonStyle(PopSecondaryButtonStyle())
                    .controlSize(.small)
                }
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            if adding {
                addSearchAPIForm(palette: palette)
            }
        }
    }

    @ViewBuilder
    private func apiEngineDetailEditor(binding: Binding<SearchEngineConfig>, palette: PopPalette) -> some View {
        let eng = binding.wrappedValue
        VStack(alignment: .leading, spacing: 9) {
            Text(eng.kind.descriptionNote)
                .font(.system(size: 11))
                .foregroundStyle(palette.secondaryText)
                .fixedSize(horizontal: false, vertical: true)

            ProviderLabeledField(L("Display Name", "显示名称"), labelWidth: 82) {
                TextField(L("Display Name", "显示名称"), text: binding.name)
                    .textFieldStyle(.pop)
            }

            ProviderLabeledField(L("Endpoint URL", "接口地址"), labelWidth: 82) {
                HStack(spacing: 8) {
                    TextField(eng.kind == .customHTTP ? L("https://example.com/search (GET may include {{query}})", "https://example.com/search（GET 可含 {{query}}）") : eng.kind.defaultEndpoint, text: binding.urlTemplate)
                        .textFieldStyle(.pop)
                        .font(.system(size: 12, design: .monospaced))
                    if !eng.kind.defaultEndpoint.isEmpty && eng.urlTemplate != eng.kind.defaultEndpoint {
                        Button(L("Reset", "恢复默认")) {
                            binding.urlTemplate.wrappedValue = eng.kind.defaultEndpoint
                        }
                        .buttonStyle(PopSecondaryButtonStyle())
                        .controlSize(.small)
                    }
                }
            }

            ProviderLabeledField(L("Options", "搜索选项"), labelWidth: 82) {
                HStack(spacing: 12) {
                    PopMenuPicker(selection: binding.maxResults, options: [3, 5, 8, 10], width: 125) { n in
                        L("Up to \(n) results", "最多 \(n) 条")
                    }
                    Toggle(L("Requires API Key", "需要 API Key"), isOn: binding.requiresAPIKey)
                        .toggleStyle(PopCheckboxToggleStyle())
                        .controlSize(.small)
                    Spacer()
                }
            }

            if eng.kind == .customHTTP {
                ProviderLabeledField(L("Headers JSON", "请求头 JSON"), labelWidth: 82) {
                    VStack(alignment: .leading, spacing: 4) {
                        TextField("{\"Authorization\": \"Bearer {{api_key}}\"}", text: binding.headersJSON)
                            .textFieldStyle(.pop)
                            .font(.system(size: 12, design: .monospaced))
                        if !isValidHeadersJSON(eng.headersJSON) {
                            Text(L("Headers must be a valid JSON string map", "请求头需为有效的 JSON 字符串键值对象"))
                                .font(.system(size: 11))
                                .foregroundStyle(.orange)
                        }
                    }
                }
                ProviderLabeledField(L("Body Template", "请求体模板"), labelWidth: 82) {
                    VStack(alignment: .leading, spacing: 4) {
                        TextField(L("Leave blank for GET; enter JSON for POST (supports {{query}} / {{api_key}})", "留空自动走 GET；POST 填 JSON（支持 {{query}} / {{api_key}}）"), text: binding.bodyTemplate)
                            .textFieldStyle(.pop)
                            .font(.system(size: 12, design: .monospaced))
                        Text(L("Tip: For self-hosted SearXNG, set URL to http://127.0.0.1:8080/search?q={{query}}&format=json, leave body blank, and set JSON path to results.", "例：自建 SearXNG 可填地址 http://127.0.0.1:8080/search?q={{query}}&format=json，请求体留空，结果路径填 results。"))
                            .font(.system(size: 11))
                            .foregroundStyle(palette.mutedText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                ProviderLabeledField(L("Results Path", "结果路径"), labelWidth: 82) {
                    TextField(L("results or data.web", "results 或 data.web"), text: binding.responseJSONPath)
                        .textFieldStyle(.pop)
                        .font(.system(size: 12, design: .monospaced))
                }
            }

            if eng.requiresAPIKey || eng.kind == .customHTTP {
                ProviderLabeledField("API Key", labelWidth: 82) {
                    let dest = eng.urlTemplate
                        .replacingOccurrences(of: "{{query}}", with: "test")
                        .replacingOccurrences(of: "{{api_key}}", with: "k")
                    keychainSecretRow(
                        providerID: eng.id,
                        destination: dest,
                        label: eng.displayName,
                        placeholder: eng.kind.apiKeyPlaceholder,
                        drafts: $keyDrafts,
                        settings: settings
                    )
                }
            }
        }
        .padding(12)
        .background(palette.elevatedSurface.opacity(0.65), in: RoundedRectangle(cornerRadius: PopRadius.sm, style: .continuous))
    }

    private func addSearchAPIForm(palette: PopPalette) -> some View {
        let cleanEndpoint = newAPIEndpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        let sampleURL = cleanEndpoint.replacingOccurrences(of: "{{query}}", with: "test").replacingOccurrences(of: "{{api_key}}", with: "k")
        let validEndpoint = isHTTPURLString(sampleURL)

        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                TextField(L("Name (e.g., Self-hosted SearXNG)", "名称（如：自建 Firecrawl / SearXNG）"), text: $newAPIName)
                    .textFieldStyle(.pop)
                    .frame(width: 210)
                PopMenuPicker(selection: $newAPIKind, options: apiKinds, width: 150, title: \.shortLabel)
                    .onChange(of: newAPIKind) { oldKind, newKind in
                        if cleanEndpoint.isEmpty || cleanEndpoint == oldKind.defaultEndpoint {
                            newAPIEndpoint = newKind.defaultEndpoint
                        }
                        if newKind == .customHTTP {
                            newAPIRequiresKey = false
                        } else {
                            newAPIRequiresKey = true
                        }
                    }
                TextField(L("Endpoint URL", "接口 URL"), text: $newAPIEndpoint)
                    .textFieldStyle(.pop)
                    .font(.system(size: 12, design: .monospaced))
            }
            HStack(spacing: 10) {
                if newAPIKind == .customHTTP {
                    TextField(L("Results JSON path (e.g., results)", "结果 JSON 路径（如 results）"), text: $newAPIResponsePath)
                        .textFieldStyle(.pop)
                        .font(.system(size: 12, design: .monospaced))
                        .frame(width: 190)
                }
                Toggle(L("Requires API Key", "需要 API Key"), isOn: $newAPIRequiresKey)
                    .toggleStyle(PopCheckboxToggleStyle())
                    .controlSize(.small)
                Spacer()
                Button(L("Add", "添加")) {
                    let name = newAPIName.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !name.isEmpty, validEndpoint else { return }
                    let item = SearchEngineConfig(
                        id: "search.api." + UUID().uuidString.prefix(8),
                        name: name,
                        kind: newAPIKind,
                        urlTemplate: cleanEndpoint,
                        symbolName: "sparkles",
                        isEnabled: !newAPIRequiresKey,
                        maxResults: 5,
                        requiresAPIKey: newAPIRequiresKey,
                        bodyTemplate: newAPIKind == .customHTTP && cleanEndpoint.contains("{{query}}") ? "" : "{\"query\": \"{{query}}\", \"limit\": 5}",
                        responseJSONPath: newAPIResponsePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "results" : newAPIResponsePath.trimmingCharacters(in: .whitespacesAndNewlines)
                    )
                    settings.searchEngines.append(item)
                    expandedID = item.id
                    newAPIName = ""
                    adding = false
                    ToastHUDController.shared.show(message: L("Added Search API \"\(name)\"", "已添加搜索 API「\(name)」"))
                }
                .buttonStyle(PopPrimaryButtonStyle())
                .controlSize(.small)
                .disabled(newAPIName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !validEndpoint)
            }
            if !cleanEndpoint.isEmpty && !validEndpoint {
                Text(L("Endpoint URL must start with http:// or https://.", "接口地址需以 http:// 或 https:// 开头。"))
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
    }

    private func deleteSearchEngine(_ eng: SearchEngineConfig) {
        if eng.isAPI {
            do {
                try KeychainStore.deleteAPIKey(for: eng.id)
            } catch {
                ToastHUDController.shared.show(message: L("Could not delete search provider: \(error.localizedDescription)", "未删除搜索服务：\(error.localizedDescription)"), symbol: "exclamationmark.triangle")
                return
            }
        }
        settings.searchEngines.removeAll(where: { $0.id == eng.id })
        if settings.activeSearchEngineID == eng.id {
            settings.activeSearchEngineID = settings.searchEngines.first(where: \.isUsable)?.id
                ?? settings.searchEngines.first?.id ?? ""
        }
    }

    private func runAPISearchTest(engine: SearchEngineConfig) {
        testingIDs.insert(engine.id)
        testStatusByID.removeValue(forKey: engine.id)
        Task { @MainActor in
            defer { testingIDs.remove(engine.id) }
            let result = await SearchServiceRouter.testConnection(engine: engine)
            switch result {
            case .success(let msg):
                testStatusByID[engine.id] = (msg, true)
            case .failure(let err):
                testStatusByID[engine.id] = (L("Test failed: \(err.localizedDescription)", "测试失败：\(err.localizedDescription)"), false)
            }
        }
    }
}

// MARK: - 4. AI Connections Editor (Desktop Apps / CLI / API / Custom Prompts)

private struct AIProvidersSection: View {
    @Environment(\.colorScheme) private var scheme
    @ObservedObject var settings: AppSettings
    @Binding var pathRevision: Int

    enum Pane: CaseIterable {
        case apps, cli, api, prompts
        var title: String {
            switch self {
            case .apps: return L("Desktop Apps", "桌面 App")
            case .cli: return L("CLI Tools", "命令行")
            case .api: return "API"
            case .prompts: return L("Quick Prompts", "快捷指令")
            }
        }
    }

    @State var pane: Pane = .apps
    @State var adding = false

    @State private var pathScanSummary: String = ""
    @State private var keyDrafts: [String: String] = [:]
    @State private var apiTestingIDs: Set<String> = []
    @State private var apiTestStatus: [String: (text: String, ok: Bool)] = [:]
    @State private var expandedAPIProviderID: String? = nil

    @State private var cliTestingIDs: Set<String> = []
    @State private var cliTestStatus: [String: (text: String, ok: Bool)] = [:]
    @State private var expandedCLIID: String? = nil

    @State private var expandedPromptID: String? = nil

    @State private var newCLIName: String = ""
    @State private var newCLIExec: String = ""
    @State private var newCLITemplate: String = ""

    @State private var newAppName: String = ""
    @State private var newAppWebURL: String = ""

    @State private var newAPIName: String = ""
    @State private var newAPIProtocol: APIProtocolKind = .openAICompatible
    @State private var newAPIBaseURL: String = APIProtocolKind.openAICompatible.defaultBaseURL
    @State private var newAPIModel: String = ""
    @State private var newAPIVision: Bool = true
    @State private var newAPIRequiresKey: Bool = true

    @State private var newPromptTitle: String = ""
    @State private var newPromptSupportsText: Bool = true
    @State private var newPromptSupportsImage: Bool = false
    @State private var newPromptTemplate: String = ""

    private var palette: PopPalette { PopPalette(colorScheme: scheme) }

    var body: some View {
        let _ = pathRevision
        let routes = ActionEditorSummary.aiRoutes()
        let effectiveRoute = settings.defaultAIRoute(in: routes)

        VStack(alignment: .leading, spacing: 16) {
            PopSettingsGroup(L("Default AI Route", "默认执行通道"), subtitle: L("AI actions, Quick Prompts, and AI Translation use this route.", "AI 动作、快捷指令与 AI 翻译使用此通道。")) {
                PopSettingsRow(L("Preferred Route", "默认通道策略")) {
                    let plugins = PluginStore.shared.plugins.filter(\.providesAI)
                    PopMenuPicker(
                        selection: preferredRoute,
                        options: [PreferredAIDefaultRoute.autoCLI, .directAPI, .desktopApp].map(\.rawValue) + plugins.map { AIRouteMenuItem.pluginPrefix + $0.id },
                        width: 260
                    ) { choice in
                        PreferredAIDefaultRoute(rawValue: choice)?.title
                            ?? plugins.first { AIRouteMenuItem.pluginPrefix + $0.id == choice }.map { L("Plugin: \($0.name)", "插件：\($0.name)") } ?? choice
                    }
                }

                PopSettingsRow(L("Active Route", "当前实际生效")) {
                    if let effectiveRoute {
                        HStack(spacing: 6) {
                            Text(ActionEditorSummary.shortName(of: effectiveRoute, settings: settings))
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(palette.primaryText)
                            PopStatusPill(L("Ready", "已就绪"), tone: .success, showDot: true)
                        }
                    } else {
                        PopStatusPill(L("Needs Setup", "待配置"), tone: .neutral)
                    }
                }

                PopSettingsRow(
                    L("Edit Before Sending", "发送前先编辑"),
                    subtitle: settings.sendsToAIDirectly
                        ? L("AI actions are sent as soon as you click them.", "点击 AI 动作后立即发送。")
                        : L("AI actions show their prompt first, so you can change it. Edit in Place still runs right away; ⌘Z undoes it.", "点击 AI 动作后先显示提示词，改好再发送。「直接改原文」仍会立即执行，可按 ⌘Z 撤销。"),
                    showDivider: false
                ) {
                    Toggle(L("Edit Before Sending", "发送前先编辑"), isOn: Binding(get: { !settings.sendsToAIDirectly }, set: { settings.sendsToAIDirectly = !$0 }))
                        .labelsHidden()
                        .toggleStyle(PopSwitchToggleStyle())
                }
            }

            PopSegmentedPicker(selection: $pane, options: Pane.allCases, title: \.title)

            switch pane {
            case .apps: appsPane
            case .cli: cliPane
            case .api: apiPane
            case .prompts: promptsPane
            }
        }
        .onAppear {
            guard !adding else { return }
            switch settings.preferredAIRoute {
            case .desktopApp: pane = .apps
            case .autoCLI, .plugin: pane = .cli
            case .directAPI: pane = .api
            }
        }
        .onChange(of: pane) { _, _ in adding = false }
    }

    /// One of the three rules, or a plugin.
    private var preferredRoute: Binding<String> {
        Binding(
            get: { settings.defaultPluginAI.isEmpty ? settings.preferredAIRoute.rawValue : AIRouteMenuItem.pluginPrefix + settings.defaultPluginAI },
            set: { choice in
                settings.setDefaultAIRoute(choice)
                if let rule = PreferredAIDefaultRoute(rawValue: choice) { settings.preferredAIRoute = rule }
            }
        )
    }

    // MARK: Shared row pieces

    private var rowDivider: some View {
        Rectangle().fill(palette.subtleDivider).frame(height: 0.6).padding(.leading, 16)
    }

    private var fullDivider: some View {
        Rectangle().fill(palette.subtleDivider).frame(height: 0.6)
    }

    private func deleteButton(_ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            PopIconView("trash", size: 13, color: palette.secondaryText)
        }
        .buttonStyle(PopInlineButtonStyle(hInset: 5, vInset: 4))
        .help(help)
        .accessibilityLabel(help)
    }

    private func addToggle(_ title: String) -> some View {
        Button {
            withAnimation(PopMotion.surfaceReveal) { adding.toggle() }
        } label: {
            Label(adding ? L("Cancel", "取消") : title, systemImage: adding ? "xmark" : "plus")
        }
        .buttonStyle(PopSecondaryButtonStyle())
        .controlSize(.small)
    }

    private func emptyRow(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(palette.mutedText)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
    }

    // MARK: Desktop apps

    private struct AppRowModel: Identifiable {
        let id: String
        let name: String
        let detail: String
        let appURL: URL?
        let webURL: URL?
        let isEnabled: Bool
        let isMissingApp: Bool
        let remove: () -> Void
        let enable: () -> Void
    }

    private var appsPane: some View {
        let discovered = DesktopAppAIRunner.discoverTargets()
        let enabledIDs = settings.enabledDesktopAIAppBundleIDs
        var rows: [AppRowModel] = discovered.filter { enabledIDs.contains($0.bundleID) }.map { target in
            let entry = DesktopAppAIRunner.newChatEntry(bundleID: target.bundleID)
            let detail: String
            if target.isInstalledLocally {
                switch entry {
                case .clipboardOnly: detail = L("Code Editor · Copies & focuses without auto-pasting", "代码编辑器 · 仅复制并唤起，不自动粘贴")
                case .deepLink, .shortcut: detail = L("Local App · Opens a new chat automatically", "本机 App · 支持自动新建对话")
                case .none: detail = L("Local App · Focuses and pastes into active input", "本机 App · 唤起后自动粘贴到当前输入框")
                }
            } else {
                detail = L("Web · \(target.webFallbackURL?.host ?? "") (copies & opens in browser)", "网页版 · \(target.webFallbackURL?.host ?? "")（复制后在浏览器打开）")
            }
            return AppRowModel(
                id: target.id,
                name: target.name,
                detail: detail,
                appURL: target.appURL,
                webURL: target.webFallbackURL,
                isEnabled: true,
                isMissingApp: false,
                remove: {
                    settings.enabledDesktopAIAppBundleIDs.remove(target.bundleID)
                    if settings.preferredDesktopAIAppID == target.id {
                        settings.preferredDesktopAIAppID = ""
                    }
                },
                enable: {}
            )
        }
        rows += settings.customDesktopAITargets.map { custom in
            let bid = custom.bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
            let appURL = bid.isEmpty ? nil : NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid)
            let webURL = isHTTPURLString(custom.webURL) ? URL(string: custom.webURL.trimmingCharacters(in: .whitespacesAndNewlines)) : nil
            let host = webURL?.host ?? custom.webURL
            let missing = appURL == nil && webURL == nil
            let disabledSuffix = custom.isEnabled ? "" : L(" · Disabled", " · 已停用")
            let detail: String = {
                if appURL != nil { return L("Local App · \(bid)", "本机 App · \(bid)") + disabledSuffix }
                if webURL != nil { return L("Web · \(host)", "网页版 · \(host)") + disabledSuffix }
                return L("Application missing or invalid URL", "未找到应用或网址无效")
            }()
            return AppRowModel(
                id: custom.id,
                name: custom.name,
                detail: detail,
                appURL: appURL,
                webURL: webURL,
                isEnabled: custom.isEnabled,
                isMissingApp: missing,
                remove: {
                    settings.customDesktopAITargets.removeAll { $0.id == custom.id }
                    if settings.preferredDesktopAIAppID == custom.id {
                        settings.preferredDesktopAIAppID = ""
                    }
                },
                enable: {
                    if let i = settings.customDesktopAITargets.firstIndex(where: { $0.id == custom.id }) {
                        settings.customDesktopAITargets[i].isEnabled = true
                    }
                }
            )
        }
        let available = discovered.filter { !enabledIDs.contains($0.bundleID) }
        let enabledRows = rows.filter { $0.isEnabled && !$0.isMissingApp }
        let preferredAppID: String? = {
            if let hit = enabledRows.first(where: { $0.id == settings.preferredDesktopAIAppID }) { return hit.id }
            return enabledRows.first?.id
        }()

        return VStack(alignment: .leading, spacing: 16) {
            PopSettingsGroup(L("Enabled Desktop AI Targets (\(rows.count))", "已启用的桌面 AI (\(rows.count))"), subtitle: L("Shown under Send to in the AI button's hover menu. With Desktop App as the preferred route, AI actions go to the Primary app.", "出现在 AI 按钮悬停菜单的「发送到」里。默认通道选「桌面应用」时，AI 动作会交给标为「优先」的应用。")) {
                if rows.isEmpty {
                    emptyRow(L("No desktop AI targets yet — click Add below to pick a local app or web AI.", "暂未添加发送目标，点击下方「添加」选择本机 AI 应用或网页。"))
                }
                ForEach(rows) { row in
                    let isPreferred = row.id == preferredAppID
                    HStack(spacing: 12) {
                        appIcon(row.appURL)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(row.name)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(palette.primaryText)
                                if isPreferred {
                                    PopStatusPill(L("Primary", "优先"), tone: .accent, showDot: true)
                                } else if row.isMissingApp {
                                    PopStatusPill(L("Unavailable", "不可用"), tone: .warning)
                                }
                            }
                            Text(row.detail)
                                .font(.system(size: 11))
                                .foregroundStyle(row.isMissingApp ? Color.orange : palette.secondaryText)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer(minLength: 8)
                        if !row.isEnabled {
                            Button(L("Enable", "启用"), action: row.enable)
                                .buttonStyle(PopSecondaryButtonStyle())
                                .controlSize(.small)
                        } else if !row.isMissingApp {
                            Button(L("Open", "打开")) {
                                if let appURL = row.appURL {
                                    NSWorkspace.shared.openApplication(at: appURL, configuration: NSWorkspace.OpenConfiguration())
                                } else if let webURL = row.webURL {
                                    NSWorkspace.shared.open(webURL)
                                }
                            }
                            .buttonStyle(PopSecondaryButtonStyle())
                            .controlSize(.small)
                            .help(L("Launch \(row.name)", "测试启动 \(row.name)"))

                            if !isPreferred && enabledRows.count > 1 {
                                Button(L("Set Primary", "设为优先")) {
                                    settings.preferredDesktopAIAppID = row.id
                                }
                                .buttonStyle(PopSecondaryButtonStyle())
                                .controlSize(.small)
                            }
                        }
                        deleteButton(L("Remove \(row.name)", "移除 \(row.name)"), action: row.remove)
                    }
                    .opacity(row.isEnabled ? 1 : 0.6)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    if row.id != rows.last?.id { rowDivider }
                }

                fullDivider

                HStack {
                    Menu {
                        if !available.isEmpty {
                            Section(L("Detected AI Apps", "已检测到的 AI")) {
                                ForEach(available) { target in
                                    Button(target.name) { settings.enabledDesktopAIAppBundleIDs.insert(target.bundleID) }
                                }
                            }
                        }
                        Button(L("Choose Local App…", "选择本机 App…")) { Self.pickApp(settings: settings, discovered: discovered) }
                        Button(L("Add Web AI…", "添加网页 AI…")) { withAnimation(PopMotion.surfaceReveal) { adding = true } }
                    } label: {
                        Label(L("Add", "添加"), systemImage: "plus")
                    }
                    .menuStyle(.button)
                    .buttonStyle(PopSecondaryButtonStyle())
                    .menuIndicator(.hidden)
                    .controlSize(.small)
                    .fixedSize()
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                if adding {
                    let cleanURL = newAppWebURL.trimmingCharacters(in: .whitespacesAndNewlines)
                    let urlValid = isHTTPURLString(cleanURL)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            TextField(L("Name (e.g., Perplexity / Kimi)", "名称（如 Kimi / Perplexity）"), text: $newAppName)
                                .textFieldStyle(.pop)
                                .frame(width: 180)
                            TextField("https://www.perplexity.ai/", text: $newAppWebURL)
                                .textFieldStyle(.pop)
                            Button(L("Add", "添加")) {
                                let name = newAppName.trimmingCharacters(in: .whitespacesAndNewlines)
                                guard !name.isEmpty, urlValid else { return }
                                settings.customDesktopAITargets.append(CustomDesktopAITargetConfig(name: name, webURL: cleanURL))
                                newAppName = ""
                                newAppWebURL = ""
                                adding = false
                            }
                            .buttonStyle(PopPrimaryButtonStyle())
                            .controlSize(.small)
                            .disabled(newAppName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !urlValid)
                            Button(L("Cancel", "取消")) { adding = false }
                                .buttonStyle(PopSecondaryButtonStyle())
                                .controlSize(.small)
                        }
                        if !cleanURL.isEmpty && !urlValid {
                            Text(L("Enter a valid URL starting with http:// or https://.", "请输入以 http:// 或 https:// 开头的有效网页地址。"))
                                .font(.system(size: 11))
                                .foregroundStyle(.orange)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 12)
                }
            }
        }
    }

    @ViewBuilder
    private func appIcon(_ appURL: URL?) -> some View {
        if let appURL {
            Image(nsImage: NSWorkspace.shared.icon(forFile: appURL.path))
                .resizable()
                .frame(width: 24, height: 24)
        } else {
            Image(systemName: "globe")
                .font(.system(size: 15))
                .foregroundStyle(palette.secondaryText)
                .frame(width: 24, height: 24)
        }
    }

    static func pickApp(settings: AppSettings, discovered: [DesktopAIAppTarget]) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = L("Add", "添加")
        guard panel.runModal() == .OK, let url = panel.url,
              let bid = Bundle(url: url)?.bundleIdentifier else { return }
        if discovered.contains(where: { $0.bundleID == bid }) {
            settings.enabledDesktopAIAppBundleIDs.insert(bid)
        } else if let i = settings.customDesktopAITargets.firstIndex(where: { $0.bundleID == bid }) {
            settings.customDesktopAITargets[i].isEnabled = true
        } else {
            let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
            settings.customDesktopAITargets.append(CustomDesktopAITargetConfig(name: name, bundleID: bid))
        }
    }

    // MARK: CLI

    private var cliPane: some View {
        let missingDefaults = CLIToolConfig.defaultConfigs.filter { d in !settings.cliConfigs.contains { $0.id == d.id } }
        let primaryCLIID = settings.cliConfigs.first(where: { $0.isEnabled && LoginShellPathResolver.shared.resolveExecutable($0.executableNameOrPath) != nil })?.id
        let enabledResolvedCount = settings.cliConfigs.filter { $0.isEnabled && LoginShellPathResolver.shared.resolveExecutable($0.executableNameOrPath) != nil }.count

        return VStack(alignment: .leading, spacing: 16) {
            PopSettingsGroup(L("Local CLI Tools", "本机命令行工具"), subtitle: L("Reuses your signed-in Claude Code or Codex terminal subscriptions. Uses the first enabled tool found on your Mac.", "直接复用终端里已登录的 Claude Code / Codex 订阅；按列表顺序优先使用第一个已启用且已安装的工具。")) {
                if settings.cliConfigs.isEmpty {
                    emptyRow(L("No CLI tools configured — restore built-ins or add a custom CLI.", "暂无命令行工具，可恢复内置列表或添加自定义 CLI。"))
                }
                ForEach($settings.cliConfigs) { $cli in
                    cliRow($cli, isPrimary: cli.id == primaryCLIID, canPromote: enabledResolvedCount > 1)
                    if cli.id != settings.cliConfigs.last?.id { rowDivider }
                }

                fullDivider

                HStack(spacing: 8) {
                    addToggle(L("Add Custom CLI", "添加自定义 CLI"))
                    if !missingDefaults.isEmpty {
                        Button(L("Restore Built-ins", "恢复内置")) { settings.cliConfigs.append(contentsOf: missingDefaults) }
                            .buttonStyle(PopSecondaryButtonStyle())
                            .controlSize(.small)
                    }
                    Spacer()
                    if !pathScanSummary.isEmpty {
                        Text(pathScanSummary).font(.system(size: 11)).foregroundStyle(palette.secondaryText)
                    }
                    Button(L("Rescan PATH", "重新检测 PATH")) {
                        Task { @MainActor in
                            let path = await LoginShellPathResolver.shared.refreshAsync()
                            pathRevision = LoginShellPathResolver.shared.revision
                            let count = path.split(separator: ":").count
                            pathScanSummary = L("Scanned \(count) directories", "已扫描 \(count) 个目录")
                        }
                    }
                    .buttonStyle(PopSecondaryButtonStyle())
                    .controlSize(.small)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                if adding {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            TextField(L("Name (e.g., Gemini CLI)", "名称（如 Gemini CLI）"), text: $newCLIName)
                                .textFieldStyle(.pop)
                                .frame(width: 150)
                            TextField(L("Command or path (gemini)", "命令名或路径（gemini）"), text: $newCLIExec)
                                .textFieldStyle(.pop)
                                .frame(width: 160)
                            TextField(L("Template (e.g., gemini -p {{prompt}})", "命令模板（如 gemini -p {{prompt}}）"), text: $newCLITemplate)
                                .textFieldStyle(.pop)
                                .font(.system(size: 12, design: .monospaced))
                            Button(L("Add", "添加")) {
                                let name = newCLIName.trimmingCharacters(in: .whitespacesAndNewlines)
                                let exec = newCLIExec.trimmingCharacters(in: .whitespacesAndNewlines)
                                guard !name.isEmpty && !exec.isEmpty else { return }
                                let item = CLIToolConfig(
                                    id: "cli.custom." + UUID().uuidString.prefix(8),
                                    name: name,
                                    kind: .custom,
                                    executableNameOrPath: exec,
                                    isEnabled: false,
                                    displayMode: .floatingCard,
                                    customCommandTemplate: newCLITemplate.trimmingCharacters(in: .whitespacesAndNewlines)
                                )
                                settings.cliConfigs.append(item)
                                expandedCLIID = item.id
                                newCLIName = ""
                                newCLIExec = ""
                                newCLITemplate = ""
                                adding = false
                                ToastHUDController.shared.show(message: L("Added \"\(name)\" — check the box to review and enable", "已添加「\(name)」，勾选确认后启用"))
                            }
                            .buttonStyle(PopPrimaryButtonStyle())
                            .controlSize(.small)
                            .disabled(newCLIName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || newCLIExec.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                        Text(L("Variables: {{prompt}} (query), {{image_path}} (screenshot path). Starts disabled and asks for command approval when checked.", "可用变量：{{prompt}}（提问内容）、{{image_path}}（截图路径）；添加后默认停用，勾选时会弹出完整命令确认。"))
                            .font(.system(size: 11))
                            .foregroundStyle(palette.mutedText)
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 12)
                }
            }

            if settings.cliConfigs.contains(where: { $0.displayMode == .terminalSession }) {
                let terminals: [(id: String, name: String)] = [
                    ("com.mitchellh.ghostty", "Ghostty"),
                    ("com.apple.Terminal", L("Terminal", "系统终端")),
                    ("com.googlecode.iterm2", "iTerm2"),
                    ("dev.warp.Warp-Stable", "Warp")
                ]
                PopSettingsGroup {
                    PopSettingsRow(L("Terminal App", "终端 App"), subtitle: L("Used for Interactive Terminal Session mode; falls back to macOS Terminal if not installed", "「打开终端会话」模式将在此终端打开；若所选终端未安装则退回系统终端"), showDivider: false) {
                        PopMenuPicker(selection: $settings.preferredTerminalBundleID, options: terminals.map(\.id), width: 185) { id in
                            let base = terminals.first { $0.id == id }?.name ?? id
                            let installed = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) != nil
                            return installed ? base : L("\(base) (Not Installed)", "\(base)（未安装）")
                        }
                    }
                }
            }
        }
    }

    private func cliRow(_ cli: Binding<CLIToolConfig>, isPrimary: Bool, canPromote: Bool) -> some View {
        let c = cli.wrappedValue
        let resolved = LoginShellPathResolver.shared.resolveExecutable(c.executableNameOrPath)
        let isTesting = cliTestingIDs.contains(c.id)
        let isExpanded = expandedCLIID == c.id

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Toggle(c.name, isOn: cliEnabledBinding(cli))
                    .labelsHidden()
                    .toggleStyle(PopCheckboxToggleStyle(showsLabel: false))

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(c.name)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(c.isEnabled ? palette.primaryText : palette.mutedText)
                        if isPrimary {
                            PopStatusPill(L("Primary", "优先"), tone: .accent, showDot: true)
                        }
                        PopStatusPill(c.trustBadge.label, tone: c.trustBadge == .isolatedPureQA ? .success : .warning)
                            .help(c.trustBadge.detailNote)
                    }
                    Text(resolved ?? L("\(c.executableNameOrPath) not found", "未检测到 \(c.executableNameOrPath)"))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(palette.secondaryText)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 8)

                if c.displayMode == .floatingCard {
                    Button {
                        runCLITest(cli: c)
                    } label: {
                        if isTesting {
                            ProgressView().controlSize(.mini)
                        } else {
                            Text(L("Test", "测试"))
                        }
                    }
                    .buttonStyle(PopSecondaryButtonStyle())
                    .controlSize(.small)
                    .disabled(isTesting || !c.isEnabled || resolved == nil)
                }

                if !isPrimary && canPromote && c.isEnabled && resolved != nil {
                    Button(L("Set Primary", "设为优先")) {
                        if let idx = settings.cliConfigs.firstIndex(where: { $0.id == c.id }), idx > 0 {
                            var copy = settings.cliConfigs
                            copy.insert(copy.remove(at: idx), at: 0)
                            settings.cliConfigs = copy
                        }
                    }
                    .buttonStyle(PopSecondaryButtonStyle())
                    .controlSize(.small)
                }

                PopMenuPicker(selection: Binding(
                    get: { cli.wrappedValue.displayMode },
                    set: { newMode in
                        if newMode != cli.wrappedValue.displayMode && cli.wrappedValue.kind == .custom && cli.wrappedValue.isEnabled {
                            cli.wrappedValue.isEnabled = false
                        }
                        cli.wrappedValue.displayMode = newMode
                    }
                ), options: CLIExecutionDisplayMode.allCases, width: 165, title: \.title)

                if c.kind == .custom {
                    Button {
                        withAnimation(PopMotion.surfaceReveal) {
                            expandedCLIID = isExpanded ? nil : c.id
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Text(isExpanded ? L("Hide", "收起") : L("Edit", "编辑"))
                            PopIconView(isExpanded ? "chevron-up" : "chevron-down", size: 11, color: .primary)
                        }
                    }
                    .buttonStyle(PopSecondaryButtonStyle())
                    .controlSize(.small)
                }

                deleteButton(L("Delete \(c.name)", "删除 \(c.name)")) {
                    settings.cliConfigs.removeAll { $0.id == c.id }
                }
            }

            if c.kind == .custom && isExpanded {
                VStack(alignment: .leading, spacing: 8) {
                    ProviderLabeledField(L("Display Name", "显示名称"), labelWidth: 82) {
                        TextField(L("Name", "名称"), text: cli.name)
                            .textFieldStyle(.pop)
                    }
                    ProviderLabeledField(L("Executable", "可执行程序"), labelWidth: 82) {
                        TextField(L("Command name or absolute path", "命令名或绝对路径"), text: Binding(
                            get: { cli.wrappedValue.executableNameOrPath },
                            set: { newVal in
                                if newVal != cli.wrappedValue.executableNameOrPath && cli.wrappedValue.isEnabled {
                                    cli.wrappedValue.isEnabled = false
                                }
                                cli.wrappedValue.executableNameOrPath = newVal
                            }
                        ))
                        .textFieldStyle(.pop)
                        .font(.system(size: 12, design: .monospaced))
                    }
                    ProviderLabeledField(L("Template", "命令模板"), labelWidth: 82) {
                        VStack(alignment: .leading, spacing: 4) {
                            TextField(L("Blank passes prompt directly as argument (supports {{prompt}} / {{image_path}})", "留空则直接将提问作为参数传给可执行程序（可用 {{prompt}} / {{image_path}}）"), text: Binding(
                                get: { cli.wrappedValue.customCommandTemplate },
                                set: { newVal in
                                    if newVal != cli.wrappedValue.customCommandTemplate && cli.wrappedValue.isEnabled {
                                        cli.wrappedValue.isEnabled = false
                                    }
                                    cli.wrappedValue.customCommandTemplate = newVal
                                }
                            ))
                            .textFieldStyle(.pop)
                            .font(.system(size: 12, design: .monospaced))
                            Text(L("Editing executable, mode, or template automatically disables this tool until re-approved.", "修改可执行程序、模式或命令模板后会自动停用，需重新勾选确认。"))
                                .font(.system(size: 11))
                                .foregroundStyle(palette.mutedText)
                        }
                    }
                }
                .padding(12)
                .background(palette.elevatedSurface.opacity(0.65), in: RoundedRectangle(cornerRadius: PopRadius.sm, style: .continuous))
            }

            if isTesting {
                ProviderTestBanner(text: L("Verifying \"\(c.name)\" connectivity and login status…", "正在验证「\(c.name)」连通性与登录态…"), isSuccess: true, isRunning: true)
            } else if let res = cliTestStatus[c.id] {
                ProviderTestBanner(text: res.text, isSuccess: res.ok, isRunning: false)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func cliEnabledBinding(_ cli: Binding<CLIToolConfig>) -> Binding<Bool> {
        Binding(
            get: { cli.wrappedValue.isEnabled },
            set: { wantEnable in
                let c = cli.wrappedValue
                guard wantEnable && c.kind == .custom else {
                    cli.wrappedValue.isEnabled = wantEnable
                    return
                }
                if confirmEnableCustomCLI(c) {
                    cli.wrappedValue.isEnabled = true
                }
            }
        )
    }

    private func runCLITest(cli: CLIToolConfig) {
        cliTestingIDs.insert(cli.id)
        cliTestStatus.removeValue(forKey: cli.id)
        Task { @MainActor in
            defer { cliTestingIDs.remove(cli.id) }
            let result = await CLIAIRunner.testConnection(cli: cli)
            switch result {
            case .success(let msg):
                cliTestStatus[cli.id] = (msg, true)
            case .failure(let err):
                cliTestStatus[cli.id] = (L("Test failed: \(err.localizedDescription)", "测试失败：\(err.localizedDescription)"), false)
            }
        }
    }

    // MARK: API

    private var apiPane: some View {
        let magpieInstalled = NSWorkspace.shared.urlForApplication(withBundleIdentifier: APIProviderConfig.magpieBundleID) != nil
        let missingDefaults = (APIProviderConfig.defaultProviders + (magpieInstalled ? [.magpieGateway] : []))
            .filter { d in !settings.apiProviders.contains { $0.id == d.id } }

        return VStack(alignment: .leading, spacing: 16) {
            PopSettingsGroup(L("Direct APIs & Local Models", "直连 API 与本地模型"), subtitle: L("Pure Q&A with no tool access — powers inline streaming replies, Multimodal OCR, and AI Translation. Keys are encrypted in Keychain.", "纯问答隔离，支持原位流式回复、多模态 OCR 与 AI 翻译；密钥加密保存在 macOS 钥匙串。")) {
                if !settings.apiProviders.isEmpty {
                    PopSettingsRow(L("Default API Provider", "默认 API 服务商")) {
                        PopMenuPicker(selection: $settings.activeAPIProviderID, options: settings.apiProviders.map(\.id), width: 220) { id in
                            settings.apiProviders.first { $0.id == id }?.displayName ?? id
                        }
                    }
                } else {
                    emptyRow(L("No API providers configured — add a custom endpoint or restore built-ins.", "暂无 API 服务商，可添加自定义接口或恢复内置列表。"))
                }

                ForEach($settings.apiProviders) { $provider in
                    apiRow($provider)
                    if provider.id != settings.apiProviders.last?.id { rowDivider }
                }

                fullDivider

                HStack(spacing: 8) {
                    addToggle(L("Add API Provider", "添加 API 服务商"))
                    if !missingDefaults.isEmpty {
                        Button(L("Restore Built-ins", "恢复内置")) {
                            settings.apiProviders.append(contentsOf: missingDefaults)
                            settings.magpieRemovedByUser = false
                            if settings.activeAPIProviderID.isEmpty, let first = settings.apiProviders.first {
                                settings.activeAPIProviderID = first.id
                            }
                        }
                        .buttonStyle(PopSecondaryButtonStyle())
                        .controlSize(.small)
                    }
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                if adding {
                    addAPIForm
                }
            }
        }
    }

    private var addAPIForm: some View {
        let cleanURL = newAPIBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let urlValid = isHTTPURLString(cleanURL)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                TextField(L("Name (e.g., OpenRouter / SiliconFlow)", "名称（如 OpenRouter / 硅基流动）"), text: $newAPIName)
                    .textFieldStyle(.pop)
                    .frame(width: 205)
                PopMenuPicker(selection: $newAPIProtocol, options: APIProtocolKind.allCases, width: 125, title: \.shortLabel)
                    .onChange(of: newAPIProtocol) { oldKind, newKind in
                        if cleanURL.isEmpty || cleanURL == oldKind.defaultBaseURL {
                            newAPIBaseURL = newKind.defaultBaseURL
                        }
                    }
                TextField("Base URL", text: $newAPIBaseURL)
                    .textFieldStyle(.pop)
            }
            HStack(spacing: 8) {
                TextField(L("Model ID (e.g., gpt-6-luna / qwen-vl-max)", "模型名（如 qwen-vl-max / gpt-6-luna）"), text: $newAPIModel)
                    .textFieldStyle(.pop)
                Toggle(L("Vision", "支持识图"), isOn: $newAPIVision)
                    .toggleStyle(PopCheckboxToggleStyle())
                    .controlSize(.small)
                Toggle(L("Requires Key", "需要密钥"), isOn: $newAPIRequiresKey)
                    .toggleStyle(PopCheckboxToggleStyle())
                    .controlSize(.small)
                Button(L("Add", "添加")) {
                    let n = newAPIName.trimmingCharacters(in: .whitespacesAndNewlines)
                    let m = newAPIModel.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !n.isEmpty && !m.isEmpty && urlValid else { return }
                    let id = "api.custom." + UUID().uuidString.prefix(8)
                    settings.apiProviders.append(APIProviderConfig(
                        id: id,
                        name: n,
                        protocolKind: newAPIProtocol,
                        baseURL: cleanURL,
                        model: m,
                        supportsVision: newAPIVision,
                        requiresAPIKey: newAPIRequiresKey
                    ))
                    if settings.activeAPIProviderID.isEmpty {
                        settings.activeAPIProviderID = id
                    }
                    newAPIName = ""
                    newAPIModel = ""
                    adding = false
                    expandedAPIProviderID = id
                }
                .buttonStyle(PopPrimaryButtonStyle())
                .controlSize(.small)
                .disabled(newAPIName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || newAPIModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !urlValid)
            }
            if !cleanURL.isEmpty && !urlValid {
                Text(L("Base URL must start with http:// or https://.", "Base URL 需以 http:// 或 https:// 开头。"))
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
    }

    private func apiRow(_ binding: Binding<APIProviderConfig>) -> some View {
        let provider = binding.wrappedValue
        let isDefault = settings.activeAPIProviderID == provider.id
        let keyMovedFrom = provider.requiresAPIKey ? KeychainStore.boundHostMismatch(for: provider.id, destination: provider.baseURL) : nil
        let isReady = provider.isConfigured
        let isExpanded = expandedAPIProviderID == provider.id
        let isTesting = apiTestingIDs.contains(provider.id)

        let badgeText: String = {
            if isReady { return L("Ready", "已就绪") }
            if keyMovedFrom != nil { return L("Re-save Key", "密钥需重存") }
            return L("Needs Setup", "待配置")
        }()

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(provider.displayName)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(palette.primaryText)
                        if isDefault {
                            PopStatusPill(L("Default", "默认"), tone: .accent, showDot: true)
                        }
                        PopStatusPill(badgeText, tone: isReady ? .success : (keyMovedFrom != nil ? .warning : .neutral), showDot: isReady && !isDefault)
                    }
                    let modelLabel = provider.model.isEmpty ? L("No model set", "未填模型") : provider.model
                    let visionSuffix = provider.supportsVision ? L(" · Vision", " · 识图") : ""
                    Text("\(modelLabel) · \(provider.protocolKind.shortLabel)\(visionSuffix)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(palette.secondaryText)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Spacer(minLength: 8)

                Button {
                    runAPIConnectionTest(provider: provider)
                } label: {
                    if isTesting {
                        ProgressView().controlSize(.mini)
                    } else {
                        Text(L("Test", "测试"))
                    }
                }
                .buttonStyle(PopSecondaryButtonStyle())
                .controlSize(.small)
                .disabled(isTesting || !isReady)

                if !isDefault {
                    Button(L("Set Default", "设为默认")) {
                        settings.activeAPIProviderID = provider.id
                    }
                    .buttonStyle(PopSecondaryButtonStyle())
                    .controlSize(.small)
                }

                Button {
                    withAnimation(PopMotion.surfaceReveal) { expandedAPIProviderID = isExpanded ? nil : provider.id }
                } label: {
                    HStack(spacing: 3) {
                        Text(isExpanded ? L("Hide", "收起") : L("Edit", "编辑"))
                        PopIconView(isExpanded ? "chevron-up" : "chevron-down", size: 11, color: .primary)
                    }
                }
                .buttonStyle(PopSecondaryButtonStyle())
                .controlSize(.small)

                deleteButton(L("Delete \(provider.displayName) and its Keychain key", "删除 \(provider.displayName) 及其钥匙串密钥")) { deleteAPIProvider(provider) }
            }

            if isExpanded {
                VStack(alignment: .leading, spacing: 8) {
                    ProviderLabeledField(L("Display Name", "显示名称"), labelWidth: 82) {
                        HStack(spacing: 8) {
                            TextField(L("Name", "名称"), text: binding.name)
                                .textFieldStyle(.pop)
                            PopMenuPicker(selection: binding.protocolKind, options: APIProtocolKind.allCases, width: 130, title: \.shortLabel)
                        }
                    }
                    ProviderLabeledField("Base URL", labelWidth: 82) {
                        TextField("https://api.openai.com/v1", text: binding.baseURL)
                            .textFieldStyle(.pop)
                            .font(.system(size: 12, design: .monospaced))
                    }
                    ProviderLabeledField(L("Model ID", "模型名称"), labelWidth: 82) {
                        HStack(spacing: 8) {
                            TextField(L("Model ID", "模型名称"), text: binding.model)
                                .textFieldStyle(.pop)
                                .font(.system(size: 12, design: .monospaced))
                            Button(L("Choose…", "选择…")) { pickModel(for: provider) }
                                .buttonStyle(PopSecondaryButtonStyle())
                                .controlSize(.small)
                                .disabled(isTesting)
                                .help(L("Fetch available models from the provider's /models endpoint", "从服务商的 /models 接口拉取模型列表"))
                        }
                    }
                    ProviderLabeledField(L("Capabilities", "能力选项"), labelWidth: 82) {
                        HStack(spacing: 14) {
                            Toggle(L("Vision (Multimodal)", "支持识图（多模态）"), isOn: binding.supportsVision)
                                .toggleStyle(PopCheckboxToggleStyle())
                                .controlSize(.small)
                            Toggle(L("Requires API Key", "需要 API Key"), isOn: binding.requiresAPIKey)
                                .toggleStyle(PopCheckboxToggleStyle())
                                .controlSize(.small)
                            Spacer()
                        }
                    }
                    if provider.requiresAPIKey {
                        ProviderLabeledField("API Key", labelWidth: 82) {
                            keychainSecretRow(
                                providerID: provider.id,
                                destination: provider.baseURL,
                                label: provider.displayName,
                                placeholder: L("Enter API Key to store in Keychain…", "输入 API Key 存入钥匙串…"),
                                drafts: $keyDrafts,
                                settings: settings
                            )
                        }
                    }
                }
                .padding(12)
                .background(palette.elevatedSurface.opacity(0.65), in: RoundedRectangle(cornerRadius: PopRadius.sm, style: .continuous))
            }

            if isTesting {
                ProviderTestBanner(text: L("Connecting to \"\(provider.displayName)\"…", "正在连接「\(provider.displayName)」…"), isSuccess: true, isRunning: true)
            } else if let status = apiTestStatus[provider.id] {
                ProviderTestBanner(text: status.text, isSuccess: status.ok, isRunning: false)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func deleteAPIProvider(_ provider: APIProviderConfig) {
        do {
            try KeychainStore.deleteAPIKey(for: provider.id)
        } catch {
            ToastHUDController.shared.show(message: L("Could not delete provider: \(error.localizedDescription)", "未删除服务商：\(error.localizedDescription)"), symbol: "exclamationmark.triangle")
            return
        }
        settings.apiProviders.removeAll { $0.id == provider.id }
        if provider.id == APIProviderConfig.magpieGateway.id {
            settings.magpieRemovedByUser = true
        }
        if settings.activeAPIProviderID == provider.id {
            settings.activeAPIProviderID = settings.apiProviders.first?.id ?? ""
        }
    }

    // MARK: Prompts

    private var promptsPane: some View {
        let missingDefaults = CustomPromptAction.defaultPrompts.filter { def in
            !settings.promptActions.contains { $0.id == def.id }
        }
        return PopSettingsGroup(
            L("Quick Prompts (\(settings.promptActions.count))", "快捷指令 (\(settings.promptActions.count))"),
            subtitle: L("Check Pin to place a prompt directly on the Action Bar; otherwise it lives in ••• and the AI button's hover menu. Built-in AI actions (Explain, Summarize, etc.) can be customized in Action Bar › AI Actions.", "勾选「固定」直接显示在动作栏主栏，否则收纳在「•••」与 AI 按钮的悬停菜单中。内置动作（解释、总结等）可在「动作栏 › AI 动作」中修改。")
        ) {
            if settings.promptActions.isEmpty {
                emptyRow(L("No quick prompts yet — add a reusable instruction below.", "暂无快捷指令，点击下方添加一条常用指令。"))
            }
            ForEach($settings.promptActions) { $prompt in
                let isExpanded = expandedPromptID == prompt.id
                let shipped = CustomPromptAction.defaultPrompts.first { $0.id == prompt.id }
                let supportsText = prompt.supportedKinds.contains(.text)
                let supportsImage = prompt.supportedKinds.contains(.image)
                let scopeLabel = supportsText && supportsImage
                    ? L("Text & Image", "文字与图片")
                    : (supportsImage ? L("Image Only", "仅图片") : L("Text Only", "仅文字"))

                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        PopIconView(prompt.symbolName, size: 14, color: .popAccent)
                            .frame(width: 20)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(prompt.title.isEmpty ? L("Untitled Prompt", "未命名指令") : prompt.displayTitle)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(palette.primaryText)
                                PopStatusPill(scopeLabel, tone: .neutral)
                            }
                            Text(prompt.promptTemplate.replacingOccurrences(of: "\n", with: " "))
                                .font(.system(size: 11))
                                .foregroundStyle(palette.secondaryText)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                        Spacer(minLength: 8)

                        Toggle(L("Pin", "固定"), isOn: $prompt.pinToPrimaryBar)
                            .toggleStyle(PopCheckboxToggleStyle())
                            .controlSize(.small)
                            .help(L("Pin directly onto the Action Bar", "直接固定在动作栏主栏"))

                        Button {
                            withAnimation(PopMotion.surfaceReveal) {
                                expandedPromptID = isExpanded ? nil : prompt.id
                            }
                        } label: {
                            HStack(spacing: 3) {
                                Text(isExpanded ? L("Hide", "收起") : L("Edit", "编辑"))
                                PopIconView(isExpanded ? "chevron-up" : "chevron-down", size: 11, color: .primary)
                            }
                        }
                        .buttonStyle(PopSecondaryButtonStyle())
                        .controlSize(.small)

                        deleteButton(L("Delete \(prompt.displayTitle)", "删除 \(prompt.displayTitle)")) {
                            settings.promptActions.removeAll { $0.id == prompt.id }
                        }
                    }

                    if isExpanded {
                        VStack(alignment: .leading, spacing: 8) {
                            ProviderLabeledField(L("Button Label", "按钮名称"), labelWidth: 82) {
                                TextField(L("e.g., Extract Action Items", "例如：提炼待办"), text: $prompt.title)
                                    .textFieldStyle(.pop)
                            }
                            ProviderLabeledField(L("Prompt", "指令模板"), labelWidth: 82) {
                                VStack(alignment: .leading, spacing: 4) {
                                    TextField(L("Use {{input}} for selected content", "用 {{input}} 代表选中内容"), text: $prompt.promptTemplate, axis: .vertical)
                                        .textFieldStyle(.pop)
                                        .lineLimit(3...7)
                                    HStack {
                                        Text(L("Use {{input}} for selected text; if omitted, the selection is appended at the end.", "用 {{input}} 代表选中的文字；如未写占位符，原文会自动附在末尾。"))
                                            .font(.system(size: 11))
                                            .foregroundStyle(palette.mutedText)
                                        Spacer()
                                        if let shipped, prompt.promptTemplate != shipped.promptTemplate {
                                            Button(L("Reset", "恢复默认")) {
                                                prompt.promptTemplate = shipped.promptTemplate
                                            }
                                            .buttonStyle(PopInlineButtonStyle(tint: .popAccent))
                                            .font(.system(size: 11, weight: .medium))
                                        }
                                    }
                                }
                            }
                            ProviderLabeledField(L("Applies To", "适用内容"), labelWidth: 82) {
                                HStack(spacing: 14) {
                                    Toggle(L("Selected Text / OCR", "文字选区 / OCR"), isOn: Binding(
                                        get: { prompt.supportedKinds.contains(.text) },
                                        set: { on in
                                            var kinds = prompt.supportedKinds
                                            if on { if !kinds.contains(.text) { kinds.append(.text) } }
                                            else if kinds.contains(.image) { kinds.removeAll { $0 == .text } }
                                            prompt.supportedKinds = kinds
                                        }
                                    ))
                                    .toggleStyle(PopCheckboxToggleStyle())
                                    .controlSize(.small)

                                    Toggle(L("Circle Screenshot", "圈选截图"), isOn: Binding(
                                        get: { prompt.supportedKinds.contains(.image) },
                                        set: { on in
                                            var kinds = prompt.supportedKinds
                                            if on { if !kinds.contains(.image) { kinds.append(.image) } }
                                            else if kinds.contains(.text) { kinds.removeAll { $0 == .image } }
                                            prompt.supportedKinds = kinds
                                        }
                                    ))
                                    .toggleStyle(PopCheckboxToggleStyle())
                                    .controlSize(.small)
                                    Spacer()
                                }
                            }
                        }
                        .padding(12)
                        .background(palette.elevatedSurface.opacity(0.65), in: RoundedRectangle(cornerRadius: PopRadius.sm, style: .continuous))
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                if prompt.id != settings.promptActions.last?.id { rowDivider }
            }

            fullDivider

            HStack(spacing: 8) {
                addToggle(L("Add Quick Prompt", "添加快捷指令"))
                if !missingDefaults.isEmpty {
                    Button(L("Restore Built-ins", "恢复内置")) {
                        settings.promptActions.append(contentsOf: missingDefaults)
                    }
                    .buttonStyle(PopSecondaryButtonStyle())
                    .controlSize(.small)
                }
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            if adding {
                VStack(alignment: .leading, spacing: 8) {
                    TextField(L("Button label (e.g., Extract Action Items / Explain Error)", "按钮名称（如：提炼待办 / 解释报错）"), text: $newPromptTitle)
                        .textFieldStyle(.pop)
                    TextField(L("Prompt template (use {{input}} for selected content)", "指令模板（用 {{input}} 代表选中内容）"), text: $newPromptTemplate, axis: .vertical)
                        .textFieldStyle(.pop)
                        .lineLimit(2...5)
                    HStack(spacing: 12) {
                        Toggle(L("Text", "文字"), isOn: Binding(
                            get: { newPromptSupportsText },
                            set: { if $0 || newPromptSupportsImage { newPromptSupportsText = $0 } }
                        ))
                        .toggleStyle(PopCheckboxToggleStyle())
                        .controlSize(.small)

                        Toggle(L("Screenshot", "截图"), isOn: Binding(
                            get: { newPromptSupportsImage },
                            set: { if $0 || newPromptSupportsText { newPromptSupportsImage = $0 } }
                        ))
                        .toggleStyle(PopCheckboxToggleStyle())
                        .controlSize(.small)

                        Spacer()
                        Button(L("Add", "添加")) {
                            let t = newPromptTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                            let p = newPromptTemplate.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !t.isEmpty && !p.isEmpty else { return }
                            var kinds: [PayloadKind] = []
                            if newPromptSupportsText { kinds.append(.text) }
                            if newPromptSupportsImage { kinds.append(.image) }
                            let item = CustomPromptAction(
                                title: t,
                                symbolName: "sparkles",
                                supportedKinds: kinds.isEmpty ? [.text] : kinds,
                                promptTemplate: p,
                                pinToPrimaryBar: true
                            )
                            settings.promptActions.append(item)
                            newPromptTitle = ""
                            newPromptTemplate = ""
                            adding = false
                        }
                        .buttonStyle(PopPrimaryButtonStyle())
                        .controlSize(.small)
                        .disabled(newPromptTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || newPromptTemplate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
            }
        }
    }

    private func pickModel(for snapshot: APIProviderConfig) {
        apiTestingIDs.insert(snapshot.id)
        apiTestStatus.removeValue(forKey: snapshot.id)
        Task { @MainActor in
            defer { apiTestingIDs.remove(snapshot.id) }
            do {
                let models = try await DirectAPIAIRunner.listModels(provider: snapshot)
                guard !models.isEmpty else {
                    apiTestStatus[snapshot.id] = (L("Provider returned no available models", "服务商未返回可用模型"), false)
                    return
                }
                NativeFloatingMenuHelper.shared.presentEntries(models.map { id in
                    .init(title: id, symbol: id == snapshot.model ? "checkmark" : nil) {
                        if let i = settings.apiProviders.firstIndex(where: { $0.id == snapshot.id }) {
                            settings.apiProviders[i].model = id
                        }
                    }
                })
            } catch {
                apiTestStatus[snapshot.id] = (L("Failed to fetch models: \(error.localizedDescription)", "拉取模型失败：\(error.localizedDescription)"), false)
            }
        }
    }

    private func runAPIConnectionTest(provider: APIProviderConfig) {
        apiTestingIDs.insert(provider.id)
        apiTestStatus.removeValue(forKey: provider.id)
        Task { @MainActor in
            defer { apiTestingIDs.remove(provider.id) }
            let res = await DirectAPIAIRunner.testConnection(provider: provider)
            switch res {
            case .success(let msg):
                apiTestStatus[provider.id] = (msg, true)
            case .failure(let err):
                apiTestStatus[provider.id] = (L("Connection failed: \(err.localizedDescription)", "连接失败：\(err.localizedDescription)"), false)
            }
        }
    }
}

// MARK: - 5. TTS / Speech Providers Editor

private struct TTSProvidersSection: View {
    @Environment(\.colorScheme) private var scheme
    @ObservedObject var settings: AppSettings
    @ObservedObject private var player = TTSServicePlayer.shared

    @State private var keyDrafts: [String: String] = [:]
    @State private var availableVoices: [AVSpeechSynthesisVoice] = []
    @State private var expandedID: String? = "tts.system"
    @State private var errorByID: [String: String] = [:]
    @State var adding = false

    @State private var newName: String = ""
    @State private var newEndpoint: String = ""
    @State private var newModel: String = ""
    @State private var newVoice: String = ""
    @State private var newRequiresKey: Bool = true

    var body: some View {
        let palette = PopPalette(colorScheme: scheme)
        let usable = settings.ttsProviders.filter(\.isConfigured)
        let activeConfigured = settings.activeTTSProvider.isConfigured
        let missingDefaults = TTSProviderConfig.defaultProviders.filter { def in
            !settings.ttsProviders.contains { $0.id == def.id }
        }

        VStack(alignment: .leading, spacing: 18) {
            PopSettingsGroup(L("Default Speech Engine", "默认朗读引擎"), subtitle: L("Used when clicking Read Aloud on the Action Bar or the speaker icon in Translate.", "点击动作栏「朗读」或翻译浮窗的喇叭按钮时使用。")) {
                PopSettingsRow(L("Active Engine", "当前朗读引擎"), icon: "speaker.wave.2", showDivider: !activeConfigured) {
                    HStack(spacing: 8) {
                        PopMenuPicker(selection: $settings.activeTTSProviderID, options: usable.map(\.id), width: 215) { id in
                            settings.ttsProviders.first { $0.id == id }?.displayName ?? id
                        }

                        let activeID = settings.activeTTSProvider.id
                        let isPlayingThis = player.activeProviderID == activeID
                        Button {
                            playSample(settings.activeTTSProvider)
                        } label: {
                            if isPlayingThis && player.isLoading {
                                ProgressView().controlSize(.mini)
                            } else {
                                Text(isPlayingThis ? L("Stop", "停止") : L("Preview", "试听"))
                            }
                        }
                        .buttonStyle(PopSecondaryButtonStyle())
                        .controlSize(.small)
                        .disabled(!activeConfigured)
                    }
                }
                if !activeConfigured {
                    let reason = settings.activeTTSProvider.unconfiguredReason ?? L("is not configured yet", "尚未配置")
                    ProviderHintBox(text: L("Default speech engine \"\(settings.activeTTSProvider.displayName)\": \(reason).", "当前默认朗读引擎「\(settings.activeTTSProvider.displayName)」\(reason)。"))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                }
            }

            PopSettingsGroup(L("Speech Engines (\(settings.ttsProviders.count))", "朗读引擎列表 (\(settings.ttsProviders.count))"), subtitle: L("System Voice works offline; you can also connect OpenAI TTS or compatible local servers (e.g., Kokoro / Edge-TTS).", "系统语音无需联网；也可接入 OpenAI TTS 或本地兼容服务（如 Kokoro / Edge-TTS 网关）。")) {
                ForEach($settings.ttsProviders) { $provider in
                    let isDefault = settings.activeTTSProvider.id == provider.id
                    let isExpanded = expandedID == provider.id
                    let isConfigured = provider.isConfigured
                    let isPlayingThis = player.activeProviderID == provider.id

                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(provider.displayName)
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(palette.primaryText)
                                    PopStatusPill(provider.kind == .systemVoice ? L("macOS System Voice", "本地系统语音") : L("HTTP Speech API", "HTTP 语音 API"), tone: .neutral)
                                    if isDefault && isConfigured {
                                        PopStatusPill(L("Default", "默认"), tone: .accent, showDot: true)
                                    } else if !isConfigured {
                                        ProviderSetupPill(reason: provider.unconfiguredReason)
                                    } else if provider.id == "tts.kokoro" {
                                        PopStatusPill(L("Local Server", "本地服务"), tone: .neutral) // may not be running
                                    } else {
                                        PopStatusPill(L("Ready", "已就绪"), tone: .success)
                                    }
                                }
                                if isConfigured || isExpanded || needsKeyResave(provider.unconfiguredReason) {
                                    Text(ttsSubtitle(for: provider))
                                        .font(.system(size: 11))
                                        .foregroundStyle(needsKeyResave(provider.unconfiguredReason) ? Color.orange : palette.secondaryText)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                            }
                            Spacer(minLength: 8)

                            Button {
                                playSample(provider)
                            } label: {
                                if isPlayingThis && player.isLoading {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Text(isPlayingThis ? L("Stop", "停止") : L("Preview", "试听"))
                                }
                            }
                            .buttonStyle(PopSecondaryButtonStyle())
                            .controlSize(.small)
                            .disabled(!isConfigured)

                            if !isDefault && isConfigured {
                                Button(L("Set Default", "设为默认")) {
                                    settings.activeTTSProviderID = provider.id
                                }
                                .buttonStyle(PopSecondaryButtonStyle())
                                .controlSize(.small)
                            }

                            Button {
                                withAnimation(PopMotion.surfaceReveal) {
                                    expandedID = isExpanded ? nil : provider.id
                                }
                            } label: {
                                HStack(spacing: 3) {
                                    Text(isExpanded ? L("Hide", "收起") : L("Configure", "配置"))
                                    PopIconView(isExpanded ? "chevron-up" : "chevron-down", size: 11, color: .primary)
                                }
                            }
                            .buttonStyle(PopSecondaryButtonStyle())
                            .controlSize(.small)

                            if provider.id != "tts.system" {
                                Button {
                                    if player.activeProviderID == provider.id { player.stop() }
                                    try? KeychainStore.deleteAPIKey(for: provider.id)
                                    settings.ttsProviders.removeAll { $0.id == provider.id }
                                    if settings.activeTTSProviderID == provider.id {
                                        settings.activeTTSProviderID = settings.ttsProviders.first(where: \.isConfigured)?.id ?? "tts.system"
                                    }
                                } label: {
                                    PopIconView("trash", size: 13, color: palette.secondaryText)
                                }
                                .buttonStyle(PopInlineButtonStyle(hInset: 5, vInset: 4))
                                .help(L("Delete this speech provider", "删除此朗读服务"))
                                .accessibilityLabel(L("Delete this speech provider", "删除此朗读服务"))
                            }
                        }

                        if isExpanded {
                            ttsDetailEditor(provider: $provider, palette: palette)
                        }

                        if let err = errorByID[provider.id], !err.isEmpty {
                            ProviderTestBanner(text: L("Preview failed: \(err)", "试听失败：\(err)"), isSuccess: false, isRunning: false)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 11)

                    if provider.id != settings.ttsProviders.last?.id {
                        Rectangle().fill(palette.subtleDivider).frame(height: 0.6).padding(.leading, 16)
                    }
                }

                Rectangle().fill(palette.subtleDivider).frame(height: 0.6)

                HStack(spacing: 8) {
                    Button {
                        withAnimation(PopMotion.surfaceReveal) { adding.toggle() }
                    } label: {
                        Label(adding ? L("Cancel", "取消") : L("Add Speech Provider", "添加语音服务"), systemImage: adding ? "xmark" : "plus")
                    }
                    .buttonStyle(PopSecondaryButtonStyle())
                    .controlSize(.small)

                    if !missingDefaults.isEmpty {
                        Button(L("Restore Built-ins", "恢复内置")) {
                            settings.ttsProviders.append(contentsOf: missingDefaults)
                        }
                        .buttonStyle(PopSecondaryButtonStyle())
                        .controlSize(.small)
                    }
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                if adding {
                    let cleanURL = newEndpoint.trimmingCharacters(in: .whitespacesAndNewlines)
                    let validURL = isHTTPURLString(cleanURL)
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            TextField(L("Name (e.g., Kokoro Local TTS)", "名称（如 Kokoro 本地语音）"), text: $newName)
                                .textFieldStyle(.pop)
                                .frame(width: 190)
                            TextField("Endpoint URL (/audio/speech)", text: $newEndpoint)
                                .textFieldStyle(.pop)
                                .font(.system(size: 12, design: .monospaced))
                        }
                        HStack(spacing: 8) {
                            TextField(L("Model ID", "模型名"), text: $newModel)
                                .textFieldStyle(.pop)
                            TextField(L("Voice (e.g., alloy)", "音色名（如 alloy）"), text: $newVoice)
                                .textFieldStyle(.pop)
                                .frame(width: 140)
                            Toggle(L("Requires Key", "需要密钥"), isOn: $newRequiresKey)
                                .toggleStyle(PopCheckboxToggleStyle())
                                .controlSize(.small)
                            Button(L("Add", "添加")) {
                                let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                                let model = newModel.trimmingCharacters(in: .whitespacesAndNewlines)
                                guard !name.isEmpty, !model.isEmpty, validURL else { return }
                                let item = TTSProviderConfig(
                                    name: name,
                                    kind: .openAICompatible,
                                    endpointURL: cleanURL,
                                    model: model,
                                    voiceName: newVoice.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "alloy" : newVoice.trimmingCharacters(in: .whitespacesAndNewlines),
                                    requiresAPIKey: newRequiresKey
                                )
                                settings.ttsProviders.append(item)
                                expandedID = item.id
                                newName = ""
                                adding = false
                                ToastHUDController.shared.show(message: L("Added speech provider \"\(name)\"", "已添加朗读服务「\(name)」"))
                            }
                            .buttonStyle(PopPrimaryButtonStyle())
                            .controlSize(.small)
                            .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || newModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !validURL)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 12)
                }
            }
        }
        .onAppear {
            loadSortedVoices()
        }
    }

    private func ttsSubtitle(for provider: TTSProviderConfig) -> String {
        if let reason = provider.unconfiguredReason { return reason }
        if provider.kind == .systemVoice {
            let voiceLabel: String = {
                if provider.voiceIdentifier.isEmpty { return L("Auto-detect language", "自动检测语种") }
                if let v = availableVoices.first(where: { $0.identifier == provider.voiceIdentifier })
                    ?? AVSpeechSynthesisVoice(identifier: provider.voiceIdentifier) {
                    return "\(v.name) (\(v.language))"
                }
                return L("System default voice", "系统默认音色")
            }()
            let speedStr = String(format: "%.2fx", provider.speechRate * 2.0)
            return L("\(voiceLabel) · Speed \(speedStr)", "\(voiceLabel) · 语速 \(speedStr)")
        }
        return L("\(provider.model) · Voice \(provider.voiceName)", "\(provider.model) · 音色 \(provider.voiceName)")
    }

    @ViewBuilder
    private func ttsDetailEditor(provider: Binding<TTSProviderConfig>, palette: PopPalette) -> some View {
        let p = provider.wrappedValue
        VStack(alignment: .leading, spacing: 9) {
            if p.kind == .systemVoice {
                let options: [String] = {
                    var ids = [""] + availableVoices.map(\.identifier)
                    if !p.voiceIdentifier.isEmpty && !ids.contains(p.voiceIdentifier) {
                        ids.append(p.voiceIdentifier)
                    }
                    return ids
                }()
                ProviderLabeledField(L("System Voice", "系统音色"), labelWidth: 82) {
                    PopMenuPicker(selection: provider.voiceIdentifier, options: options, width: 290) { id in
                        if id.isEmpty { return L("Auto-detect language", "跟随系统自动检测语种") }
                        if let v = availableVoices.first(where: { $0.identifier == id }) ?? AVSpeechSynthesisVoice(identifier: id) {
                            let qualityTag = v.quality == .premium ? L(" · Premium", " · 优质") : (v.quality == .enhanced ? L(" · Enhanced", " · 增强") : "")
                            return "\(v.name) (\(v.language)\(qualityTag))"
                        }
                        return id
                    }
                }
                ProviderHintBox(
                    text: L("Enhanced and Premium voices sound far more natural. Download them in System Settings › Accessibility › Spoken Content; auto-detect then uses them.", "「增强」和「优质」音色自然得多。可在「系统设置 › 辅助功能 › 朗读内容」中下载，下载后自动检测会优先使用。"),
                    actionTitle: L("Open System Settings ›", "打开系统设置 ›")
                ) {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.Accessibility-Settings.extension?SpokenContent") { NSWorkspace.shared.open(url) }
                }
                ProviderLabeledField(L("Speed", "语速"), labelWidth: 82) {
                    HStack(spacing: 10) {
                        Slider(value: provider.speechRate, in: 0.30...0.68)
                            .frame(width: 220)
                        Text(String(format: "%.2fx", p.speechRate * 2.0))
                            .font(.system(size: 12, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(palette.secondaryText)
                            .frame(width: 44, alignment: .leading)
                        if abs(p.speechRate - 0.50) > 0.01 {
                            Button(L("Reset 1.0x", "重置 1.0x")) { provider.speechRate.wrappedValue = 0.50 }
                                .buttonStyle(PopInlineButtonStyle(tint: .popAccent))
                                .font(.system(size: 11, weight: .medium))
                        }
                        Spacer()
                    }
                }
            } else {
                if p.id == "tts.kokoro" {
                    ProviderHintBox(
                        text: L("Kokoro is a free, open speech model. Start Kokoro-FastAPI on this Mac first; no key needed.", "Kokoro 是免费开源的语音模型。请先在本机启动 Kokoro-FastAPI，无需密钥。"),
                        actionTitle: L("Setup Guide ›", "安装说明 ›")
                    ) {
                        if let url = URL(string: "https://github.com/remsky/Kokoro-FastAPI") { NSWorkspace.shared.open(url) }
                    }
                }
                ProviderLabeledField(L("Display Name", "显示名称"), labelWidth: 82) {
                    TextField(L("Display Name", "显示名称"), text: provider.name)
                        .textFieldStyle(.pop)
                }
                ProviderLabeledField(L("Endpoint URL", "接口地址"), labelWidth: 82) {
                    TextField("https://example.com/v1/audio/speech", text: provider.endpointURL)
                        .textFieldStyle(.pop)
                        .font(.system(size: 12, design: .monospaced))
                }
                ProviderLabeledField(L("Model & Voice", "模型与音色"), labelWidth: 82) {
                    HStack(spacing: 8) {
                        TextField(L("Model ID (e.g., kokoro)", "模型名（如 kokoro）"), text: provider.model)
                            .textFieldStyle(.pop)
                        TextField(L("Voice (alloy / nova)", "音色（alloy / nova）"), text: provider.voiceName)
                            .textFieldStyle(.pop)
                            .frame(width: 140)
                            .help(L("One voice, or one per language: af_heart, zh=zf_xiaobei", "可填一个音色，也可按语种分别指定：af_heart, zh=zf_xiaobei"))
                        Toggle(L("Requires Key", "需要密钥"), isOn: provider.requiresAPIKey)
                            .toggleStyle(PopCheckboxToggleStyle())
                            .controlSize(.small)
                    }
                }
                if p.requiresAPIKey {
                    ProviderLabeledField("API Key", labelWidth: 82) {
                        keychainSecretRow(
                            providerID: p.id,
                            destination: p.endpointURL,
                            label: p.displayName,
                            placeholder: L("Enter TTS API Key to store in Keychain…", "输入 TTS API Key 存入钥匙串…"),
                            drafts: $keyDrafts,
                            settings: settings
                        )
                    }
                }
            }
        }
        .padding(12)
        .background(palette.elevatedSurface.opacity(0.65), in: RoundedRectangle(cornerRadius: PopRadius.sm, style: .continuous))
    }

    private func playSample(_ provider: TTSProviderConfig) {
        errorByID.removeValue(forKey: provider.id)
        TTSServicePlayer.shared.speak(
            text: L("Hello, PopAllInOne text-to-speech is ready.", "你好，PopAllInOne 语音朗读已就绪。"),
            provider: provider
        ) { errMsg in
            errorByID[provider.id] = errMsg
        }
    }

    private func loadSortedVoices() {
        let langOrder = ["zh", "en", "ja", "ko"]
        let rank: (String) -> Int = { lang in
            let lower = lang.lowercased()
            return langOrder.firstIndex(where: { lower.hasPrefix($0) }) ?? 99
        }
        availableVoices = AVSpeechSynthesisVoice.speechVoices()
            .filter { rank($0.language) < 99 }
            .sorted { a, b in
                let ra = rank(a.language), rb = rank(b.language)
                if ra != rb { return ra < rb }
                if a.quality.rawValue != b.quality.rawValue { return a.quality.rawValue > b.quality.rawValue }
                if a.language != b.language { return a.language < b.language }
                return a.name < b.name
            }
    }
}

// MARK: - Shared Keychain Secret Row Helper

@ViewBuilder
@MainActor
private func keychainSecretRow(
    providerID: String,
    destination: String = "",
    label: String,
    placeholder: String,
    drafts: Binding<[String: String]>,
    settings: AppSettings
) -> some View {
    let draft = drafts.wrappedValue[providerID] ?? ""
    let blank = draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    VStack(alignment: .leading, spacing: 4) {
        HStack(spacing: 8) {
            SecureField(placeholder, text: Binding(
                get: { drafts.wrappedValue[providerID] ?? "" },
                set: { drafts.wrappedValue[providerID] = $0 }
            ))
            .textFieldStyle(.pop)

            Button(L("Save Key", "保存密钥")) {
                do {
                    try KeychainStore.saveAPIKey(draft, for: providerID, destination: destination)
                    drafts.wrappedValue[providerID] = ""
                    settings.objectWillChange.send()
                    ToastHUDController.shared.show(message: L("\(label) key encrypted and saved to Keychain", "\(label) 密钥已加密存入钥匙串"))
                } catch {
                    ToastHUDController.shared.show(message: L("Save failed: \(error.localizedDescription)", "保存失败：\(error.localizedDescription)"), symbol: "exclamationmark.triangle")
                }
            }
            .buttonStyle(PopSecondaryButtonStyle())
            .controlSize(.small)
            .disabled(blank)

            if KeychainStore.hasAPIKey(for: providerID) {
                Button(L("Clear", "清除")) {
                    do {
                        try KeychainStore.deleteAPIKey(for: providerID)
                        drafts.wrappedValue[providerID] = ""
                        ToastHUDController.shared.show(message: L("Cleared \(label) key", "已清除 \(label) 密钥"))
                    } catch {
                        ToastHUDController.shared.show(message: L("Clear failed: \(error.localizedDescription)", "清除失败：\(error.localizedDescription)"), symbol: "exclamationmark.triangle")
                    }
                    settings.objectWillChange.send()
                }
                .buttonStyle(PopSecondaryButtonStyle())
                .controlSize(.small)
            }
        }
        if let bound = KeychainStore.boundHostMismatch(for: providerID, destination: destination) {
            Text(L("The saved key is bound to \(bound). Because the endpoint changed to another server, the existing key will not be sent — re-save a key for the new host or revert the URL.", "已保存的密钥只发往 \(bound)。当前地址已改为其他服务器，为防泄露不会携带旧密钥：请重新保存密钥，或改回原地址。"))
                .font(.system(size: 11))
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - 6. Popular Note Tools Integration Section

private struct NoteIntegrationsSection: View {
    @Environment(\.colorScheme) private var scheme
    @ObservedObject var settings: AppSettings

    @State private var expandedID: String? = nil
    @State private var keyDrafts: [String: String] = [:]
    @State private var testingTargetID: String? = nil
    @State private var testResultByID: [String: (text: String, ok: Bool)] = [:]

    var body: some View {
        let palette = PopPalette(colorScheme: scheme)
        let enabledCount = settings.noteTargets.filter(\.isEnabled).count

        VStack(alignment: .leading, spacing: 18) {
            PopSettingsGroup(L("Default Notes Behavior", "默认收藏策略"), subtitle: L("Click Save to Notes for your default app, or hover to switch. Selecting a standalone URL automatically clips the full article.", "点击「收藏」直达默认笔记应用，悬停可切换；单独选中网址时会自动剪藏整页正文。")) {
                PopSettingsRow(L("Default Notes App", "默认笔记工具")) {
                    PopMenuPicker(selection: $settings.activeNoteTargetID, options: settings.enabledNoteTargets.map(\.id), width: 220) { id in
                        settings.enabledNoteTargets.first { $0.id == id }?.displayName ?? id
                    }
                }

                PopSettingsRow(
                    L("Append Source App & Timestamp", "附带来源应用与时间落款"),
                    subtitle: L("Appends page title/URL, source app, and timestamp at the end of excerpts for easy reference", "在摘录末尾附加网页标题/链接、来源应用与时间，便于日后回溯出处"),
                    showDivider: false
                ) {
                    Toggle(L("Append Source App & Timestamp", "附带来源应用与时间落款"), isOn: $settings.includeSourceMetadataInNotes)
                        .labelsHidden()
                        .toggleStyle(PopSwitchToggleStyle())
                }
            }

            PopSettingsGroup(L("Notes Integrations (\(settings.noteTargets.count))", "笔记工具列表 (\(settings.noteTargets.count))"), subtitle: L("Supports selected text, Screen Brush OCR, and circle screenshots. Click Test to verify your folder path or integration.", "支持划选文字、画笔取字与圈选截图归档；点击「测试」即可验证写入路径或接口。")) {
                ForEach($settings.noteTargets) { $target in
                    let isDefault = settings.activeNoteTarget.id == target.id && target.isEnabled
                    let isExpanded = expandedID == target.id
                    let isLastEnabled = target.isEnabled && enabledCount <= 1
                    let isTesting = testingTargetID == target.id

                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            Toggle(target.displayName, isOn: Binding(
                                get: { target.isEnabled },
                                set: { enabled in
                                    if !enabled && isLastEnabled {
                                        ToastHUDController.shared.show(message: L("Keep at least one notes integration enabled", "至少保留一个启用的笔记工具"), symbol: "info.circle")
                                        return
                                    }
                                    target.isEnabled = enabled
                                    if enabled && target.needsSetup {
                                        withAnimation(PopMotion.surfaceReveal) { expandedID = target.id }
                                    }
                                    if !enabled && settings.activeNoteTargetID == target.id {
                                        settings.activeNoteTargetID = settings.enabledNoteTargets.first?.id ?? "note.apple_notes"
                                    }
                                }
                            ))
                            .labelsHidden()
                            .toggleStyle(PopCheckboxToggleStyle(showsLabel: false))
                            .disabled(isLastEnabled)
                            .help(isLastEnabled ? L("Keep at least one notes integration enabled", "至少保留一个启用的笔记工具") : "")

                            Image(systemName: target.kind.symbolName)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(target.isEnabled ? Color.popAccent : palette.mutedText)
                                .frame(width: 18)

                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(target.displayName)
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(target.isEnabled ? palette.primaryText : palette.mutedText)
                                    if isDefault {
                                        PopStatusPill(L("Default", "默认"), tone: .accent, showDot: true)
                                    }
                                    PopStatusPill(
                                        target.statusLabel,
                                        tone: target.setupTone
                                    )
                                }
                                if let detail = noteRowSubtitle(for: target) {
                                    Text(detail)
                                        .font(.system(size: 11))
                                        .foregroundStyle(target.setupTone == .warning ? Color.orange : palette.secondaryText)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                            }

                            Spacer(minLength: 8)

                            if !isDefault && target.isEnabled && target.isReadyToUse {
                                Button(L("Set Default", "设为默认")) {
                                    settings.activeNoteTargetID = target.id
                                }
                                .buttonStyle(PopSecondaryButtonStyle())
                                .controlSize(.small)
                            }

                            Button {
                                runTestForTarget(target)
                            } label: {
                                if isTesting {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Text(target.kind == .notion ? L("Test Connection", "测试连接") : L("Test Write", "测试写入"))
                                }
                            }
                            .buttonStyle(PopSecondaryButtonStyle())
                            .controlSize(.small)
                            .disabled(testingTargetID != nil || target.needsSetup)

                            Button {
                                withAnimation(PopMotion.surfaceReveal) {
                                    expandedID = isExpanded ? nil : target.id
                                }
                            } label: {
                                HStack(spacing: 3) {
                                    Text(isExpanded ? L("Hide", "收起") : L("Configure", "配置"))
                                    PopIconView(isExpanded ? "chevron-up" : "chevron-down", size: 11, color: .primary)
                                }
                            }
                            .buttonStyle(PopSecondaryButtonStyle())
                            .controlSize(.small)
                        }

                        if isExpanded {
                            noteTargetDetailEditor(target: $target, palette: palette)
                                .padding(12)
                                .background(palette.elevatedSurface.opacity(0.65), in: RoundedRectangle(cornerRadius: PopRadius.sm, style: .continuous))
                        }

                        if isTesting {
                            ProviderTestBanner(
                                text: target.kind == .notion
                                    ? L("Verifying Notion page permissions…", "正在验证 Notion 页面权限…")
                                    : L("Writing test note to \"\(target.displayName)\"…", "正在向「\(target.displayName)」写入测试摘录…"),
                                isSuccess: true,
                                isRunning: true
                            )
                        } else if let res = testResultByID[target.id] {
                            ProviderTestBanner(text: res.text, isSuccess: res.ok, isRunning: false)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 11)

                    if target.id != settings.noteTargets.last?.id {
                        Rectangle().fill(palette.subtleDivider).frame(height: 0.6).padding(.leading, 16)
                    }
                }
            }
        }
    }

    private func noteRowSubtitle(for target: NoteTargetConfig) -> String? {
        switch target.kind {
        case .appleNotes:
            let folder = target.appleNotesFolderName.trimmingCharacters(in: .whitespacesAndNewlines)
            let mode = target.appleNotesMode == .appendDailyDigest ? L("Append to daily digest", "追加到今日摘录") : L("New note each time", "每次新建备忘录")
            return folder.isEmpty ? L("\(mode) · Default folder", "\(mode) · 默认文件夹") : L("\(mode) · Folder \"\(folder)\"", "\(mode) · 文件夹「\(folder)」")
        case .obsidian:
            let dir = target.localDirectoryPath.trimmingCharacters(in: .whitespacesAndNewlines)
            if target.obsidianWriteMode == .localVaultFile && !dir.isEmpty {
                return L("\(dir) · Text, screenshots & web clips", "\(dir) · 支持文字、截图与整页剪藏")
            }
            return target.isAppInstalled
                ? L("Writes via obsidian:// URL (choose a local Vault folder for silent background writes)", "通过 obsidian:// 协议写入（选定 Vault 目录可后台静默直写）")
                : L("Choose a local Vault folder or install Obsidian", "请先选择本地 Vault 目录或安装 Obsidian")
        case .notion:
            if let uuid = NoteIntegrationService.extractNotionUUID(from: target.notionTargetIDOrURL) {
                return (target.notionTargetMode == .databaseCreate ? L("Database", "数据库") : L("Page", "页面")) + " · \(uuid.prefix(8))…"
            }
            return L("Enter Integration Token and Page/Database link to connect", "填入 Integration Token 与页面/数据库链接即可直连")
        case .logseq:
            let dir = target.localDirectoryPath.trimmingCharacters(in: .whitespacesAndNewlines)
            if !dir.isEmpty { return L("\(dir) · Appends outline blocks", "\(dir) · 大纲块追加") }
            return target.isAppInstalled
                ? L("Quick capture via logseq:// URL", "通过 logseq:// 协议快速收集")
                : L("Choose a local Graph folder for offline direct writes", "选择本地 Graph 目录后即可离线直写")
        case .bear:
            return target.isAppInstalled
                ? L("Creates notes silently via bear:// URL", "通过 bear:// 协议静默新建笔记")
                : L("Bear.app not detected on this Mac", "未检测到 Bear.app 客户端")
        case .localMarkdown:
            let dir = target.localDirectoryPath.trimmingCharacters(in: .whitespacesAndNewlines)
            return dir.isEmpty ? L("Choose any local folder to save Markdown files (supports full web clips)", "选择任意本地文件夹即可保存为 Markdown（支持整页剪藏）") : dir
        }
    }

    @ViewBuilder
    private func noteTargetDetailEditor(target: Binding<NoteTargetConfig>, palette: PopPalette) -> some View {
        let t = target.wrappedValue
        VStack(alignment: .leading, spacing: 10) {
            switch t.kind {
            case .appleNotes:
                ProviderLabeledField(L("Capture Mode", "归档方式"), labelWidth: 92) {
                    PopMenuPicker(selection: target.appleNotesMode, options: AppleNotesCaptureMode.allCases, width: 270, title: \.title)
                }
                ProviderLabeledField(L("Target Folder", "指定文件夹"), labelWidth: 92) {
                    TextField(L("Leave blank for default folder; enter a name (e.g., PopAllInOne) to auto-create", "留空存入默认文件夹；填写名称（如 PopAllInOne）将自动新建"), text: target.appleNotesFolderName)
                        .textFieldStyle(.pop)
                }
                Text(L("macOS will prompt for Automation access to Notes on your first save. Supports full web clips and inline images.", "首次写入时 macOS 会弹出控制「备忘录」的自动化授权提示，允许即可。支持整页网页剪藏与内嵌图片。"))
                    .font(.system(size: 11))
                    .foregroundStyle(palette.mutedText)

            case .obsidian:
                ProviderLabeledField(L("Write Mode", "写入模式"), labelWidth: 92) {
                    PopMenuPicker(selection: target.obsidianWriteMode, options: ObsidianWriteMode.allCases, width: 280, title: \.title)
                }
                if t.obsidianWriteMode == .localVaultFile {
                    localFolderPickerRow(
                        label: L("Vault Folder", "Vault 目录"),
                        path: target.localDirectoryPath,
                        placeholder: L("Choose local Obsidian Vault root (writes silently in background)…", "选择本地 Obsidian Vault 根目录（后台直写不切窗口）…")
                    )
                } else {
                    ProviderLabeledField(L("Vault Name", "Vault 名称"), labelWidth: 92) {
                        TextField(L("Optional — blank writes to the currently open Vault", "可选，留空自动写入当前打开的 Vault"), text: target.obsidianVaultName)
                            .textFieldStyle(.pop)
                    }
                }
                relativePathTemplateRow(label: L("Note Path", "笔记路径"), template: target.relativeNotePathTemplate, placeholder: "Daily/{{date}}.md", palette: palette)
                ProviderLabeledField(L("Auto Tag", "自动标签"), labelWidth: 92) {
                    TextField(L("e.g., clip (blank for no #tag)", "例如 clip（留空不加 #标签）"), text: target.defaultTag)
                        .textFieldStyle(.pop)
                        .frame(width: 220)
                }

            case .notion:
                ProviderLabeledField(L("Sync Mode", "同步方式"), labelWidth: 92) {
                    PopMenuPicker(selection: target.notionTargetMode, options: NotionTargetMode.allCases, width: 270, title: \.title)
                }
                ProviderLabeledField(L("Page / DB URL", "页面/库链接"), labelWidth: 92) {
                    VStack(alignment: .leading, spacing: 4) {
                        TextField(L("Paste https://www.notion.so/... link or 32-char ID", "直接粘贴 https://www.notion.so/... 链接或 32 位 ID"), text: target.notionTargetIDOrURL)
                            .textFieldStyle(.pop)
                            .help(L("A database link saves to its first data source. For another one, paste that data source's ID.", "数据库链接会存入它的第一个数据源；要存到其他数据源，请粘贴该数据源的 ID。"))
                        let raw = t.notionTargetIDOrURL.trimmingCharacters(in: .whitespacesAndNewlines)
                        if let parsedUUID = NoteIntegrationService.extractNotionUUID(from: raw) {
                            Text(L("Detected UUID: \(parsedUUID)", "已识别 UUID：\(parsedUUID)"))
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.green)
                        } else if !raw.isEmpty {
                            Text(L("No valid 32-char Notion ID found — copy link from your Notion page and paste here.", "未识别到有效的 32 位 Notion ID，请从 Notion 页面「复制链接」粘贴。"))
                                .font(.system(size: 11))
                                .foregroundStyle(.orange)
                        }
                    }
                }
                ProviderLabeledField("Integration Key", labelWidth: 92) {
                    VStack(alignment: .leading, spacing: 5) {
                        keychainSecretRow(
                            providerID: t.id,
                            label: "Notion",
                            placeholder: L("Enter ntn_... or secret_... to store in Keychain", "输入 ntn_... 或 secret_... 存入 macOS 钥匙串"),
                            drafts: $keyDrafts,
                            settings: settings
                        )
                        Text(L("Setup: 1. Create an internal integration at notion.so/profile/integrations and copy its secret; 2. Open your target Notion page › ••• › Connections and connect the integration.", "配置步骤：1. 在 notion.so/profile/integrations 创建内部集成并复制密钥；2. 打开目标页面右上角「••• › Connections」关联该集成。"))
                            .font(.system(size: 11))
                            .foregroundStyle(palette.mutedText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

            case .logseq:
                localFolderPickerRow(
                    label: L("Graph Folder", "Graph 目录"),
                    path: target.localDirectoryPath,
                    placeholder: L("Choose local Logseq Graph folder (blank uses logseq:// URL)", "选择本地 Logseq Graph 目录（留空则走 logseq:// 协议）")
                )
                relativePathTemplateRow(label: L("Journal Path", "日记路径"), template: target.relativeNotePathTemplate, placeholder: "journals/{{date_underscore}}.md", palette: palette)
                ProviderLabeledField(L("Auto Tag", "自动标签"), labelWidth: 92) {
                    TextField(L("e.g., clip (blank for no #tag)", "例如 clip（留空不加 #标签）"), text: target.defaultTag)
                        .textFieldStyle(.pop)
                        .frame(width: 220)
                }

            case .bear:
                if !t.isAppInstalled {
                    ProviderHintBox(text: L("Bear is not installed on this Mac — install Bear to save notes silently via bear://.", "当前 Mac 未检测到 Bear 熊掌记，安装后即可通过 bear:// 协议静默存入。"))
                }
                ProviderLabeledField(L("Tag", "归档标签"), labelWidth: 92) {
                    TextField(L("popallinone (blank for no tag)", "popallinone（留空不加标签）"), text: target.defaultTag)
                        .textFieldStyle(.pop)
                        .frame(width: 220)
                }

            case .localMarkdown:
                localFolderPickerRow(
                    label: L("Root Folder", "存储目录"),
                    path: target.localDirectoryPath,
                    placeholder: L("Choose local folder for Markdown files…", "选择本地 Markdown 存放根目录…")
                )
                relativePathTemplateRow(label: L("File Path", "文件路径"), template: target.relativeNotePathTemplate, placeholder: "PopAllInOne/{{date}}.md", palette: palette)
                ProviderLabeledField(L("Auto Tag", "自动标签"), labelWidth: 92) {
                    TextField(L("e.g., clip (blank for no #tag)", "例如 clip（留空不加 #标签）"), text: target.defaultTag)
                        .textFieldStyle(.pop)
                        .frame(width: 220)
                }
            }
        }
    }

    private func relativePathTemplateRow(label: String, template: Binding<String>, placeholder: String, palette: PopPalette) -> some View {
        ProviderLabeledField(label, labelWidth: 92) {
            VStack(alignment: .leading, spacing: 4) {
                TextField(placeholder, text: template)
                    .textFieldStyle(.pop)
                    .font(.system(size: 12, design: .monospaced))
                switch NoteIntegrationService.previewRelativePath(template: template.wrappedValue) {
                case .success(let rendered):
                    Text(L("Writes today to: \(rendered) (supports {{date}} / {{date_underscore}} / {{year}} / {{month}})", "今天将写入：\(rendered)（支持 {{date}} / {{date_underscore}} / {{year}} / {{month}}）"))
                        .font(.system(size: 11))
                        .foregroundStyle(palette.mutedText)
                case .failure(let err):
                    Text(err.localizedDescription)
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                }
            }
        }
    }

    private func localFolderPickerRow(label: String, path: Binding<String>, placeholder: String) -> some View {
        ProviderLabeledField(label, labelWidth: 92) {
            HStack(spacing: 8) {
                TextField(placeholder, text: path)
                    .textFieldStyle(.pop)
                Button(L("Choose Folder…", "选择目录…")) {
                    let panel = NSOpenPanel()
                    panel.canChooseDirectories = true
                    panel.canChooseFiles = false
                    panel.allowsMultipleSelection = false
                    panel.canCreateDirectories = true
                    if panel.runModal() == .OK, let url = panel.url {
                        path.wrappedValue = url.path
                    }
                }
                .buttonStyle(PopSecondaryButtonStyle())
                .controlSize(.small)
            }
        }
    }

    private func runTestForTarget(_ target: NoteTargetConfig) {
        testingTargetID = target.id
        testResultByID.removeValue(forKey: target.id)
        Task { @MainActor in
            defer { testingTargetID = nil }
            do {
                if target.kind == .notion {
                    let msg = try await NoteIntegrationService.testNotionConnection(target: target)
                    testResultByID[target.id] = (msg, true)
                } else {
                    let sample = CapturePayload(
                        source: .mouseSelection,
                        text: L("PopAllInOne notes integration test succeeded.", "PopAllInOne 笔记同步连通性测试成功。"),
                        sourceBundleID: "com.popallinone.app",
                        sourceAppName: L("PopAllInOne Settings", "PopAllInOne 设置"),
                        anchorRectOnScreen: .zero,
                        screenFrame: .zero
                    )
                    let msg = try await NoteIntegrationService.save(
                        payload: sample,
                        to: target,
                        includeSourceMetadata: settings.includeSourceMetadataInNotes
                    )
                    testResultByID[target.id] = (msg, true)
                }
            } catch {
                testResultByID[target.id] = (error.localizedDescription, false)
            }
        }
    }
}
