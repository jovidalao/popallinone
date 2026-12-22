import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: - Tab 3: Plugins (install or create -> installed list -> studio sheet)

struct PluginWorkshopTab: View {
    @Environment(\.colorScheme) private var scheme
    @ObservedObject var controller: SettingsWindowController
    @ObservedObject var settings: AppSettings
    @ObservedObject var pluginStore: PluginStore

    @State private var searchQuery: String = ""
    @State private var newPluginRequirement: String = ""
    @State private var studioSession: PluginStudioSession?
    @State private var isShowingGuide = false
    @State private var isDropTargeted = false

    private var visiblePlugins: [PluginDefinition] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return pluginStore.plugins }
        return pluginStore.plugins.filter { plugin in
            [plugin.name, plugin.displaySubtitle, plugin.id, plugin.author ?? "", plugin.execution.shortBadgeTitle]
                .contains { $0.localizedCaseInsensitiveContains(q) }
        }
    }

    var body: some View {
        let palette = PopPalette(colorScheme: scheme)

        VStack(alignment: .leading, spacing: 22) {
            PopPageHeader(title: L("Plugins", "插件"), subtitle: L("Extend the Action Bar: install community plugins or build your own.", "扩展动作栏功能：安装现成插件，或自己动手新建。"))

            startPanel(palette: palette)

            if pluginStore.plugins.isEmpty {
                examplesSection(palette: palette)
            } else {
                installedSection(palette: palette)
            }

            PopSettingsGroup {
                PopSettingsRow(
                    L("Connect Translation, OCR, Search, Speech, or AI", "接入翻译、OCR、搜索、朗读或 AI"),
                    subtitle: L("Service providers live in AI & Services rather than Plugins", "服务接口请在「AI 与服务」中统一管理"),
                    showDivider: false
                ) {
                    WorkshopProviderMenu(settings: settings)
                }
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted, perform: handleDroppedFileProviders)
        .sheet(item: $studioSession) { session in
            PluginStudioSheet(session: session, onDismiss: { studioSession = nil })
        }
        .sheet(isPresented: $isShowingGuide) {
            PluginGuideSheet(onDismiss: { isShowingGuide = false })
        }
        .onAppear(perform: consumePreloadedDraftIfNeeded)
        .onChange(of: controller.preloadedPluginDraft) { _, _ in consumePreloadedDraftIfNeeded() }
    }

    // MARK: - Start: Install or Create

    private func startPanel(palette: PopPalette) -> some View {
        PopSettingsGroup {
            HStack(alignment: .top, spacing: 0) {
                installPanel(palette: palette)
                    .padding(16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                Rectangle().fill(palette.subtleDivider).frame(width: 0.6)
                createPanel(palette: palette)
                    .padding(16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func panelTitle(_ title: String, icon: String, palette: PopPalette) -> some View {
        HStack(spacing: 7) {
            PopIconView(icon, size: 16, color: .accentColor)
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(palette.primaryText)
        }
    }

    private func installPanel(palette: PopPalette) -> some View {
        let shape = RoundedRectangle(cornerRadius: PopRadius.sm, style: .continuous)
        return VStack(alignment: .leading, spacing: 12) {
            panelTitle(L("Install Plugin", "安装插件"), icon: "download", palette: palette)

            VStack(spacing: 9) {
                Text(isDropTargeted ? L("Drop to Install", "松开即可安装") : L("Drag .paio files here", "拖入 .paio 插件文件"))
                    .font(.system(size: 12))
                    .foregroundStyle(isDropTargeted ? Color.accentColor : palette.secondaryText)
                HStack(spacing: 8) {
                    Button(L("Choose File…", "选择文件…"), action: pickPluginFiles)
                        .buttonStyle(PopSecondaryButtonStyle())
                    if let catalogURL = PluginPackageIO.officialCatalogURL {
                        Button(L("Browse Directory", "浏览插件库")) { NSWorkspace.shared.open(catalogURL) }
                            .buttonStyle(PopPrimaryButtonStyle())
                    }
                }
            }
            .frame(maxWidth: .infinity, minHeight: 74, maxHeight: .infinity)
            .background(shape.fill(isDropTargeted ? Color.accentColor.opacity(0.10) : .clear))
            .overlay(shape.strokeBorder(
                isDropTargeted ? Color.accentColor : palette.mutedText.opacity(0.6),
                style: StrokeStyle(lineWidth: 1, dash: [5, 4])
            ))

            Text(L("You can also double-click a .paio file in Finder. Every plugin shows a code review before installing.", "也可在访达中双击 .paio 文件安装；所有插件安装前都会展示完整源码与权限确认。"))
                .font(.system(size: 11))
                .foregroundStyle(palette.mutedText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func createPanel(palette: PopPalette) -> some View {
        let canGenerate = !newPluginRequirement.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return VStack(alignment: .leading, spacing: 12) {
            panelTitle(L("New Plugin", "新建插件"), icon: "wand", palette: palette)

            HStack(alignment: .bottom, spacing: 8) {
                TextField(L("Describe what you want, e.g., Look up selected word in Bing Dictionary", "描述想要的功能，例如：用必应词典查询选中的单词"), text: $newPluginRequirement, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .lineLimit(2...3)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .onSubmit { if canGenerate { startAIStudio() } }
                Button(L("Generate with AI", "AI 生成"), action: startAIStudio)
                    .buttonStyle(PopPrimaryButtonStyle())
                    .controlSize(.small)
                    .disabled(!canGenerate)
            }
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: 74, maxHeight: .infinity)
            .background(palette.elevatedSurface, in: RoundedRectangle(cornerRadius: PopRadius.sm, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: PopRadius.sm, style: .continuous)
                    .strokeBorder(palette.hairlineBorder, lineWidth: 0.8)
            )

            HStack(spacing: 16) {
                Menu {
                    ForEach(PluginPackageIO.starterTemplates) { template in
                        Button("\(template.title)\(L(": ", "："))\(template.subtitle)") { openStudio(code: template.source) }
                    }
                } label: {
                    HStack(spacing: 3) {
                        Text(L("From Template", "从模板开始"))
                        PopIconView("chevron-down", size: 11, color: .accentColor)
                    }
                }
                .menuStyle(.button)
                .buttonStyle(PopInlineButtonStyle(tint: .accentColor))
                .fixedSize()
                Button(L("Blank Plugin", "空白插件")) { openStudio(code: PluginStudioSession.blankSource) }
                    .buttonStyle(PopInlineButtonStyle(tint: .accentColor))
                Spacer(minLength: 0)
                Button(L("Developer Guide", "开发文档")) { isShowingGuide = true }
                    .buttonStyle(PopInlineButtonStyle(tint: .accentColor))
            }
            .font(.system(size: 12, weight: .medium))
        }
    }

    // MARK: - Examples (nothing installed yet)

    private func examplesSection(palette: PopPalette) -> some View {
        PopSettingsGroup(L("No plugins installed yet — try a starter example", "暂未安装插件，可以从示例开始")) {
            ForEach(Array(PluginPackageIO.starterTemplates.enumerated()), id: \.element.id) { idx, template in
                HStack(spacing: 12) {
                    iconTile("kubai:\(template.iconKey)", color: palette.primaryText, palette: palette)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(template.title)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(palette.primaryText)
                        Text(template.subtitle)
                            .font(.system(size: 12))
                            .foregroundStyle(palette.secondaryText)
                    }
                    Spacer(minLength: 10)
                    Button(L("Open", "打开")) { openStudio(code: template.source) }
                        .buttonStyle(PopSecondaryButtonStyle())
                        .controlSize(.small)
                        .accessibilityLabel(L("Open example: \(template.title)", "打开示例：\(template.title)"))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                if idx < PluginPackageIO.starterTemplates.count - 1 { rowDivider(palette) }
            }
        }
    }

    // MARK: - Installed

    private func installedSection(palette: PopPalette) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center) {
                PopSectionHeader(L("Installed (\(pluginStore.plugins.count))", "已安装 \(pluginStore.plugins.count) 个"))
                Spacer()
                if pluginStore.plugins.count >= 6 {
                    TextField(L("Search plugins", "搜索插件"), text: $searchQuery)
                        .textFieldStyle(.pop)
                        .font(.system(size: 12))
                        .frame(width: 180)
                }
            }
            PopSettingsGroup {
                let visible = visiblePlugins
                if visible.isEmpty {
                    Text(L("No plugins matching \"\(searchQuery)\"", "未找到匹配的插件「\(searchQuery)」"))
                        .font(.system(size: 12))
                        .foregroundStyle(palette.secondaryText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                }
                ForEach(Array(visible.enumerated()), id: \.element.id) { idx, plugin in
                    installedRow(plugin, palette: palette)
                    if idx < visible.count - 1 { rowDivider(palette) }
                }
            }
        }
    }

    private func installedRow(_ plugin: PluginDefinition, palette: PopPalette) -> some View {
        let isEnabled = !settings.disabledActionIDs.contains(plugin.actionID)
        return HStack(spacing: 12) {
            iconTile(plugin.iconRaw, color: isEnabled ? palette.primaryText : palette.mutedText, palette: palette)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(plugin.name)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(isEnabled ? palette.primaryText : palette.mutedText)
                        .lineLimit(1)
                    if plugin.isOfficiallyReviewed {
                        PopIconView("shield-check", size: 12, color: .green)
                            .help(L("Officially Reviewed", "官方已签名审核"))
                            .accessibilityLabel(L("Officially Reviewed", "官方已签名审核"))
                    }
                    if plugin.isScriptPlugin {
                        PopStatusPill(plugin.hasFullAccess ? L("Full Access", "完全访问") : L("Script", "脚本"), tone: plugin.hasFullAccess ? .warning : .neutral)
                            .help(plugin.capabilities.map(\.text).joined(separator: "\n"))
                    }
                }
                Text(plugin.displaySubtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(isEnabled ? palette.secondaryText : palette.mutedText)
                    .lineLimit(1)
            }

            Spacer(minLength: 10)

            HStack(spacing: 12) {
                Button(L("Edit", "编辑")) { openStudio(code: plugin.rawSource, editing: plugin.id) }
                    .buttonStyle(PopInlineButtonStyle(tint: .accentColor))
                    .font(.system(size: 12, weight: .medium))
                    .accessibilityLabel(L("Edit \(plugin.name)", "编辑 \(plugin.name)"))

                Menu {
                    Button(L("Test…", "测试…")) { openStudio(code: plugin.rawSource, editing: plugin.id, runTest: true) }
                    Button(L("Export…", "导出…")) { exportPluginFile(plugin) }
                    Button(L("Copy Source", "复制源码")) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(plugin.rawSource, forType: .string)
                        ToastHUDController.shared.show(message: L("Copied source for \"\(plugin.name)\"", "已复制「\(plugin.name)」的源码"))
                    }
                    Divider()
                    Button(L("Reorder on Action Bar", "调整动作栏顺序")) { controller.selectedTab = SettingsWindowController.actionsTab }
                    Button(L("Show in Finder", "在访达中显示")) {
                        NSWorkspace.shared.activateFileViewerSelecting([pluginStore.fileURL(for: plugin.id)])
                    }
                    if let homepageURL = plugin.homepageURL {
                        Button(L("Open Homepage", "打开主页")) { NSWorkspace.shared.open(homepageURL) }
                    }
                    Divider()
                    Button(L("Delete…", "删除…"), role: .destructive) { confirmDeletePlugin(plugin) }
                } label: {
                    PopIconView("more-horizontal", size: 13, color: palette.secondaryText)
                        .frame(width: 24, height: 24)
                }
                .menuStyle(.button)
                .buttonStyle(PopTactileButtonStyle())
                .menuIndicator(.hidden)
                .fixedSize()
                .help(L("More actions: test, export, or delete", "更多操作：测试、导出或删除"))
                .accessibilityLabel(L("More actions for \(plugin.name)", "\(plugin.name) 的更多操作"))

                Toggle(L("Enable \(plugin.name)", "启用 \(plugin.name)"), isOn: Binding(
                    get: { isEnabled },
                    set: { enabled in
                        if enabled {
                            settings.disabledActionIDs.remove(plugin.actionID)
                        } else {
                            settings.disabledActionIDs.insert(plugin.actionID)
                        }
                    }
                ))
                .labelsHidden()
                .toggleStyle(PopSwitchToggleStyle())
                .controlSize(.mini)
                .help(isEnabled ? L("Hide from Action Bar", "从动作栏隐藏") : L("Show on Action Bar", "在动作栏显示"))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func iconTile(_ raw: String, color: Color, palette: PopPalette) -> some View {
        PopActionIconView(raw: raw, size: 15, color: color)
            .frame(width: 32, height: 32)
            .background(palette.elevatedSurface, in: RoundedRectangle(cornerRadius: PopRadius.sm, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: PopRadius.sm, style: .continuous)
                    .strokeBorder(palette.hairlineBorder, lineWidth: 0.6)
            )
    }

    private func rowDivider(_ palette: PopPalette) -> some View {
        Rectangle().fill(palette.subtleDivider).frame(height: 0.6).padding(.leading, 60)
    }

    // MARK: - Actions

    private func consumePreloadedDraftIfNeeded() {
        guard let draft = controller.preloadedPluginDraft else { return }
        controller.preloadedPluginDraft = nil
        openStudio(code: draft, mode: .source)
    }

    private func openStudio(
        code: String,
        editing pluginID: String? = nil,
        mode: PluginStudioMode = .visual,
        runTest: Bool = false,
        requirement: String = ""
    ) {
        studioSession = PluginStudioSession(
            editingPluginID: pluginID,
            initialCode: PluginSignature.stripped(code),
            initialMode: mode,
            autoFocusTest: runTest,
            aiRequirement: requirement
        )
    }

    private func startAIStudio() {
        openStudio(code: PluginStudioSession.blankSource, requirement: newPluginRequirement)
        newPluginRequirement = ""
    }

    private func pickPluginFiles() {
        let panel = NSOpenPanel()
        panel.title = L("Select Plugins to Install", "选择要安装的插件")
        panel.allowedContentTypes = [PluginPackageIO.packageUTType]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        if panel.runModal() == .OK {
            AppCoordinator.shared.importPluginPackageFiles(panel.urls)
        }
    }

    private func handleDroppedFileProviders(_ providers: [NSItemProvider]) -> Bool {
        let matching = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !matching.isEmpty else { return false }

        let group = DispatchGroup()
        let box = LockedURLCollector()
        for provider in matching {
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                defer { group.leave() }
                if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                    box.append(url)
                } else if let url = item as? URL {
                    box.append(url)
                }
            }
        }
        group.notify(queue: .main) {
            AppCoordinator.shared.importPluginPackageFiles(box.urls)
        }
        return true
    }

    private func confirmDeletePlugin(_ plugin: PluginDefinition) {
        pluginStore.confirmDelete(plugin, settings: settings)
    }
}

extension PluginStore {
    /// Asks, then deletes. Shared by the workshop and external AI agents (`requestedBy`).
    func confirmDelete(_ plugin: PluginDefinition, settings: AppSettings, requestedBy client: String? = nil) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = client.map { L("\($0) wants to delete plugin \"\(plugin.name)\"", "\($0) 请求删除插件「\(plugin.name)」") } ?? L("Delete plugin \"\(plugin.name)\"?", "删除插件「\(plugin.name)」？")
        alert.informativeText = L("The plugin file will be removed from this Mac and its button will disappear from the Action Bar.", "插件文件将从本机移除，动作栏中的对应按钮也会一并移除。")
        alert.addButton(withTitle: L("Delete", "删除"))
        alert.addButton(withTitle: L("Cancel", "取消"))
        if client != nil {
            // The user may be typing somewhere else when this appears: Return must not delete.
            alert.buttons[0].keyEquivalent = ""
            alert.buttons[1].keyEquivalent = "\r"
            NSApp.activate(ignoringOtherApps: true)
        }
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        deletePlugin(id: plugin.id)
        settings.disabledActionIDs.remove(plugin.actionID)
        settings.actionOrder.removeAll { $0 == plugin.actionID }
        ToastHUDController.shared.show(message: L("Deleted \"\(plugin.name)\"", "已删除「\(plugin.name)」"))
    }
}

@MainActor
private func exportPluginFile(_ plugin: PluginDefinition) {
    let panel = NSSavePanel()
    panel.title = L("Export Plugin", "导出插件")
    panel.allowedContentTypes = [PluginPackageIO.packageUTType]
    panel.nameFieldStringValue = PluginPackageIO.suggestedFilename(for: plugin)
    guard panel.runModal() == .OK, let dest = panel.url else { return }
    do {
        try PluginPackageIO.fileData(for: plugin).write(to: dest, options: .atomic)
        ToastHUDController.shared.show(message: L("Exported \"\(dest.lastPathComponent)\" — double-click to install on any Mac", "已导出「\(dest.lastPathComponent)」，双击即可安装"))
    } catch {
        ToastHUDController.shared.show(message: L("Export failed: \(error.localizedDescription)", "导出失败：\(error.localizedDescription)"), symbol: "exclamationmark.triangle")
    }
}

// MARK: - Developer Guide Sheet

struct PluginGuideSheet: View {
    @Environment(\.colorScheme) private var scheme
    let onDismiss: () -> Void

    var body: some View {
        let palette = PopPalette(colorScheme: scheme)
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(L("Plugin Developer Guide", "插件开发文档"))
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(palette.primaryText)
                Spacer()
                Button(L("Copy Prompt for External AI", "复制提示词给外部 AI")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(PluginDeveloperGuide.buildExternalAIPrompt(), forType: .string)
                    ToastHUDController.shared.show(message: L("Copied format spec — paste into any AI and describe your plugin", "已复制插件规范提示词，粘贴给任意 AI 并补充需求即可"))
                }
                .buttonStyle(PopSecondaryButtonStyle())
                .controlSize(.small)
                Button(L("Close", "关闭"), action: onDismiss)
                    .buttonStyle(PopSecondaryButtonStyle())
                    .controlSize(.small)
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 13)
            .background(palette.cardSurface)
            Rectangle().fill(palette.subtleDivider).frame(height: 0.7)
            ScrollView {
                MarkdownBlockView(text: PluginDeveloperGuide.markdown, foregroundColor: palette.primaryText)
                    .equatable()
                    .padding(24)
            }
            .background(palette.windowCanvas)
        }
        .frame(width: 700, height: 610)
    }
}

private final class LockedURLCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [URL] = []

    func append(_ url: URL) {
        lock.lock()
        storage.append(url)
        lock.unlock()
    }

    var urls: [URL] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }
}

// MARK: - Plugin Studio Sheet (Visual Builder + Raw Source + Unified AI Bar + Playground)

private enum PluginStudioMode: String, CaseIterable {
    case visual
    case source

    var title: String {
        switch self {
        case .visual: return L("Form", "表单")
        case .source: return L("Code", "代码")
        }
    }
}

private enum PluginActionKindOption: String, CaseIterable, Identifiable {
    case openURL
    case aiPrompt
    case shell
    case python
    case appleScript
    case javaScript

    var id: String { rawValue }

    var title: String {
        switch self {
        case .openURL: return L("Open Web URL", "打开网页链接")
        case .aiPrompt: return L("Ask AI", "发送给 AI")
        case .shell: return L("Run Shell Script", "运行 Shell 脚本")
        case .python: return L("Run Python Script", "运行 Python 脚本")
        case .appleScript: return L("Run AppleScript", "运行 AppleScript")
        case .javaScript: return L("Run JavaScript (JXA)", "运行 JavaScript (JXA)")
        }
    }

    var isScript: Bool {
        switch self {
        case .openURL, .aiPrompt: return false
        case .shell, .python, .appleScript, .javaScript: return true
        }
    }

    var envHint: String {
        switch self {
        case .shell: return L("Read text: $POP_TEXT or stdin · Read image path: $POP_IMAGE_PATH or $1", "读取文本：$POP_TEXT 或 stdin；读取截图路径：$POP_IMAGE_PATH 或 $1")
        case .python: return L("Read text: os.environ.get(\"POP_TEXT\") · Read image path: os.environ.get(\"POP_IMAGE_PATH\")", "读取文本：os.environ.get(\"POP_TEXT\")；读取截图路径：os.environ.get(\"POP_IMAGE_PATH\")")
        case .appleScript: return L("Read input via `on run argv` or `system attribute \"POP_TEXT\"`", "通过 on run argv 或 system attribute \"POP_TEXT\" 获取输入内容")
        case .javaScript: return L("Read POP_TEXT and POP_IMAGE_PATH via $.NSProcessInfo.processInfo.environment", "通过 $.NSProcessInfo.processInfo.environment 获取 POP_TEXT 与 POP_IMAGE_PATH")
        case .openURL, .aiPrompt: return ""
        }
    }
}

private struct PluginStudioSession: Identifiable {
    let id = UUID()
    let editingPluginID: String?
    let initialCode: String
    let initialMode: PluginStudioMode
    let autoFocusTest: Bool
    /// Non-empty: the studio opens and starts generating right away.
    let aiRequirement: String

    static let blankSource = "\(PluginParser.header)\nname: \nicon: kubai:puzzle\nwhen: text\n\n--- open\n"
}

private struct PluginStudioSheet: View {
    @Environment(\.colorScheme) private var scheme
    let session: PluginStudioSession
    let onDismiss: () -> Void

    @State private var mode: PluginStudioMode
    @State private var editorCode: String

    // Structured Visual Builder State
    @State private var pluginID: String = ""
    @State private var name: String = ""
    @State private var summary: String = ""
    @State private var author: String = ""
    @State private var version: String = ""
    @State private var homepage: String = ""
    @State private var minAppVersion: String = ""
    @State private var iconRaw: String = "kubai:puzzle"
    @State private var actionKind: PluginActionKindOption = .openURL
    @State private var urlTemplate: String = ""
    @State private var promptOrScriptBody: String = ""
    @State private var supportsText: Bool = true
    @State private var supportsImage: Bool = false
    @State private var requiresEditable: Bool = false
    @State private var outputHandling: PluginOutputHandling = .toast
    @State private var permissions: Set<PluginPermission> = []
    @State private var matchRegex: String = ""
    @State private var contentTypes: Set<PluginContentType> = []

    // Disclosures
    @State private var showAdvancedTrigger: Bool = false
    @State private var showPackageMeta: Bool = false

    // Unified AI Draft State
    @State private var aiRequirement: String
    @State private var isGeneratingAI: Bool = false
    @State private var aiStatusMessage: String?

    // Playground Test State
    @State private var showPlayground: Bool
    @State private var testInputText: String = L("PopAllInOne Plugin Test", "PopAllInOne 插件测试")
    @State private var testImageURL: URL?
    @State private var testOutputMessage: String = ""
    @State private var testPreviewURL: URL?
    @State private var isRunningTest: Bool = false

    @State private var copiedSource = false
    @State private var isShowingGuide = false
    @State private var modeSwitchNotice: String?

    private static let curatedIcons: [String] = [
        "search", "globe", "sparkles", "code", "languages", "bookmark",
        "terminal", "wand", "zap", "file-code", "braces", "package",
        "image", "ruler", "link", "send"
    ]

    init(session: PluginStudioSession, onDismiss: @escaping () -> Void) {
        self.session = session
        self.onDismiss = onDismiss
        _mode = State(initialValue: session.initialMode)
        _editorCode = State(initialValue: session.initialCode)
        _showPlayground = State(initialValue: session.autoFocusTest)
        _aiRequirement = State(initialValue: session.aiRequirement)

        if let parsed = try? PluginParser.parse(session.initialCode) {
            let resolvedID = (session.editingPluginID != nil || !parsed.id.hasPrefix("ext_")) ? parsed.id : ""
            _pluginID = State(initialValue: resolvedID)
            _name = State(initialValue: parsed.name)
            _summary = State(initialValue: parsed.summary ?? "")
            _author = State(initialValue: parsed.author ?? "")
            _version = State(initialValue: parsed.version ?? "")
            _homepage = State(initialValue: parsed.homepage ?? "")
            _minAppVersion = State(initialValue: parsed.minAppVersion ?? "")
            _iconRaw = State(initialValue: parsed.iconRaw)
            _supportsText = State(initialValue: parsed.supportedKinds.contains(.text))
            _supportsImage = State(initialValue: parsed.supportedKinds.contains(.image))
            _requiresEditable = State(initialValue: parsed.requiresEditable)
            _outputHandling = State(initialValue: parsed.outputHandling)
            _permissions = State(initialValue: Set(parsed.permissions))
            _matchRegex = State(initialValue: parsed.matchRegex ?? "")
            _contentTypes = State(initialValue: Set(parsed.contentTypes))
            _showAdvancedTrigger = State(initialValue: parsed.requiresEditable || parsed.isContentSpecific)
            _showPackageMeta = State(initialValue:
                !(parsed.author ?? "").isEmpty
                || !(parsed.version ?? "").isEmpty
                || !(parsed.homepage ?? "").isEmpty
                || !(parsed.minAppVersion ?? "").isEmpty
            )
            switch parsed.execution {
            case .openURL(let tpl):
                _actionKind = State(initialValue: .openURL)
                _urlTemplate = State(initialValue: tpl)
            case .aiPrompt(let tpl):
                _actionKind = State(initialValue: .aiPrompt)
                _promptOrScriptBody = State(initialValue: tpl)
            case .shell(let script):
                _actionKind = State(initialValue: .shell)
                _promptOrScriptBody = State(initialValue: script)
            case .python(let script):
                _actionKind = State(initialValue: .python)
                _promptOrScriptBody = State(initialValue: script)
            case .appleScript(let script):
                _actionKind = State(initialValue: .appleScript)
                _promptOrScriptBody = State(initialValue: script)
            case .javaScript(let script):
                _actionKind = State(initialValue: .javaScript)
                _promptOrScriptBody = State(initialValue: script)
            }
        }
    }

    private var parsedResult: Result<PluginDefinition, Error> {
        Result { try PluginParser.parse(editorCode) }
    }

    private var contentTypesTitle: String {
        guard supportsText, !contentTypes.isEmpty else { return L("Any Text", "任意文本") }
        return PluginContentType.allCases.filter(contentTypes.contains).map(\.title).joined(separator: L(", ", "、"))
    }

    private var parsedPlugin: PluginDefinition? {
        try? parsedResult.get()
    }

    var body: some View {
        let palette = PopPalette(colorScheme: scheme)

        VStack(spacing: 0) {
            // Top Sheet Header + Live Capsule Preview + Mode Switch
            sheetHeader(palette: palette)

            Rectangle().fill(palette.subtleDivider).frame(height: 0.7)

            // Unified AI Assistant Strip
            aiAssistantBar(palette: palette)

            Rectangle().fill(palette.subtleDivider).frame(height: 0.7)

            // Main Editor Canvas
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let modeSwitchNotice {
                        inlineNotice(modeSwitchNotice, tint: .orange)
                    }

                    if mode == .visual {
                        visualBuilderForm(palette: palette)
                    } else {
                        sourceCodeEditor(palette: palette)
                    }
                }
                .padding(20)
            }
            .background(palette.windowCanvas)

            Rectangle().fill(palette.subtleDivider).frame(height: 0.7)

            // Playground Test Bar + Output
            playgroundDock(palette: palette)

            Rectangle().fill(palette.subtleDivider).frame(height: 0.7)

            // Bottom Action Bar
            sheetFooter(palette: palette)
        }
        .frame(width: 700, height: 610)
        .onAppear {
            if session.autoFocusTest {
                runPlaygroundTest()
            }
            if !session.aiRequirement.isEmpty {
                generateDraftWithBuiltinAI()
            }
        }
        .sheet(isPresented: $isShowingGuide) {
            PluginGuideSheet(onDismiss: { isShowingGuide = false })
        }
    }

    // MARK: - Header & Unified AI Bar

    private func sheetHeader(palette: PopPalette) -> some View {
        let previewName = parsedPlugin?.name ?? (name.isEmpty ? L("Untitled Plugin", "未命名插件") : name)
        let previewIcon = parsedPlugin?.iconRaw ?? iconRaw

        return HStack(spacing: 12) {
            // Live Capsule Button Preview
            HStack(spacing: 6) {
                PopActionIconView(raw: previewIcon, size: 15, color: palette.primaryText)
                    .frame(width: 28, height: 28)
                    .background(palette.elevatedSurface, in: RoundedRectangle(cornerRadius: PopRadius.sm, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: PopRadius.sm, style: .continuous)
                            .strokeBorder(palette.hairlineBorder, lineWidth: 0.8)
                    )
                    .help(L("Action Bar button preview: \(previewName)", "动作栏按钮预览：\(previewName)"))
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 7) {
                    Text(session.editingPluginID != nil ? L("Edit Plugin", "编辑插件") : L("New Plugin", "新建插件"))
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(palette.primaryText)

                    switch parsedResult {
                    case .success(let parsed):
                        PopStatusPill(
                            parsed.hasFullAccess ? L("Full Access", "完全访问") : L("Ready", "格式有效"),
                            tone: parsed.hasFullAccess ? .warning : .success,
                            showDot: true
                        )
                    case .failure:
                        PopStatusPill(L("Incomplete", "待补全"), tone: .neutral)
                    }
                }
                Text(previewName)
                    .font(.system(size: 12))
                    .foregroundStyle(palette.secondaryText)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            PopSegmentedPicker(
                selection: Binding(
                    get: { mode },
                    set: { targetMode in switchMode(to: targetMode) }
                ),
                options: PluginStudioMode.allCases,
                title: \.title
            )
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 13)
        .background(palette.cardSurface)
    }

    private func aiAssistantBar(palette: PopPalette) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                PopIconView("sparkles", size: 14, color: .accentColor)

                TextField(L("Describe what you want in one sentence to draft with AI", "用一句话描述需求，让 AI 生成插件草稿"), text: $aiRequirement)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .onSubmit {
                        generateDraftWithBuiltinAI()
                    }

                Button {
                    generateDraftWithBuiltinAI()
                } label: {
                    if isGeneratingAI {
                        ProgressView().controlSize(.small)
                    } else {
                        Label(L("Generate", "AI 生成"), kubai: "wand", size: 12)
                    }
                }
                .buttonStyle(PopSecondaryButtonStyle())
                .controlSize(.small)
                .disabled(aiRequirement.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isGeneratingAI)

                Button(L("Copy for External AI", "复制给外部 AI")) {
                    let prompt = PluginDeveloperGuide.buildExternalAIPrompt(userRequirement: aiRequirement)
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(prompt, forType: .string)
                    ToastHUDController.shared.show(message: L("Copied requirement and plugin spec — paste into any AI", "已复制需求与插件规范，粘贴给任意 AI 即可"))
                }
                .buttonStyle(PopInlineButtonStyle(tint: .accentColor))
                .font(.system(size: 12, weight: .medium))
                .help(L("Copy requirement and format spec to paste into ChatGPT, Claude, etc.", "复制需求与格式说明，可粘贴给 ChatGPT、Claude 等外部 AI"))
            }

            if let aiStatusMessage {
                Text(aiStatusMessage)
                    .font(.system(size: 11))
                    .foregroundStyle(palette.secondaryText)
                    .padding(.leading, 24)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(palette.elevatedSurface.opacity(0.55))
    }

    // MARK: - Mode 1: Visual Builder Form

    private func visualBuilderForm(palette: PopPalette) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            PopSettingsGroup(L("Basics", "基本信息")) {
                formRow(L("Name", "名称"), palette: palette) {
                    TextField(L("e.g., GitHub Search", "例如：GitHub 搜索"), text: $name)
                        .textFieldStyle(.pop)
                        .font(.system(size: 13))
                        .onChange(of: name) { _, _ in syncCodeFromFields() }
                }
                divider(palette)
                formRow(L("Summary", "简介"), palette: palette) {
                    TextField(L("Optional one-line description", "可选：一句话说明插件用途"), text: $summary)
                        .textFieldStyle(.pop)
                        .font(.system(size: 13))
                        .onChange(of: summary) { _, _ in syncCodeFromFields() }
                }
                divider(palette)
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        Text(L("Icon", "图标"))
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(palette.primaryText)
                            .frame(width: 68, alignment: .leading)

                        PopActionIconView(raw: iconRaw, size: 15, color: palette.primaryText)
                            .frame(width: 28, height: 28)
                            .background(palette.elevatedSurface, in: RoundedRectangle(cornerRadius: PopRadius.xs, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: PopRadius.xs, style: .continuous)
                                    .strokeBorder(palette.hairlineBorder, lineWidth: 0.6)
                            )

                        TextField(L("kubai:search, symbol:globe, or 1-2 character monogram", "kubai:search、symbol:globe 或 1~2 字缩写"), text: $iconRaw)
                            .textFieldStyle(.pop)
                            .font(.system(size: 12, design: .monospaced))
                            .onChange(of: iconRaw) { _, _ in syncCodeFromFields() }
                    }

                    // Curated Kubai Icon Strip
                    HStack(spacing: 5) {
                        ForEach(Self.curatedIcons, id: \.self) { key in
                            let token = "kubai:\(key)"
                            let selected = iconRaw.trimmingCharacters(in: .whitespaces) == token
                            Button {
                                iconRaw = token
                                syncCodeFromFields()
                            } label: {
                                PopIconView(key, size: 13, color: selected ? .white : palette.secondaryText)
                                    .frame(width: 26, height: 26)
                                    .background(
                                        RoundedRectangle(cornerRadius: PopRadius.xs, style: .continuous)
                                            .fill(selected ? Color.accentColor : palette.elevatedSurface.opacity(0.8))
                                    )
                            }
                            .buttonStyle(PopTactileButtonStyle(hoverShape: AnyShape(RoundedRectangle(cornerRadius: PopRadius.xs, style: .continuous))))
                            .help(token)
                            .accessibilityLabel(L("Icon \(key)", "图标 \(key)"))
                        }
                    }
                    .padding(.leading, 80)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 11)
            }

            PopSettingsGroup(L("Action Behavior", "点击后执行")) {
                formRow(L("Action", "动作"), palette: palette) {
                    PopMenuPicker(selection: $actionKind, options: PluginActionKindOption.allCases, width: 250, title: \.title)
                        .onChange(of: actionKind) { _, newKind in
                            if newKind == .openURL {
                                supportsText = true
                                supportsImage = false
                            } else if newKind == .aiPrompt {
                                outputHandling = .panel
                            } else if outputHandling == .none {
                                outputHandling = .toast
                            }
                            syncCodeFromFields()
                        }
                    Spacer()
                }
                divider(palette)

                // Type-Specific Configuration
                if actionKind == .openURL {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 12) {
                            Text(L("URL", "链接模板"))
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(palette.primaryText)
                                .frame(width: 68, alignment: .leading)
                            TextField("https://github.com/search?q={text}", text: $urlTemplate)
                                .textFieldStyle(.pop)
                                .font(.system(size: 12, design: .monospaced))
                                .onChange(of: urlTemplate) { _, _ in syncCodeFromFields() }
                        }
                        HStack {
                            Spacer().frame(width: 80)
                            if let blocked = PluginRunner.blockedURLScheme(in: urlTemplate) {
                                Text(L("URLs starting with \(blocked): are blocked for safety", "不允许打开 \(blocked): 协议链接"))
                                    .font(.system(size: 11))
                                    .foregroundStyle(.red)
                            } else {
                                Text(L("{text} is replaced with the selected text (URL-encoded)", "{text} 会自动替换为选中的文字"))
                                    .font(.system(size: 11))
                                    .foregroundStyle(palette.mutedText)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 11)
                } else if actionKind == .aiPrompt {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(L("AI Prompt", "AI 提示词"))
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(palette.primaryText)
                            Spacer()
                            Text(L("{text} is replaced with the selected content", "{text} 会替换为选中的内容"))
                                .font(.system(size: 11))
                                .foregroundStyle(palette.mutedText)
                        }
                        TextEditor(text: $promptOrScriptBody)
                            .font(.system(size: 13))
                            .lineSpacing(3)
                            .scrollContentBackground(.hidden)
                            .frame(height: 108)
                            .padding(8)
                            .background(palette.elevatedSurface.opacity(0.65), in: RoundedRectangle(cornerRadius: PopRadius.sm, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: PopRadius.sm, style: .continuous)
                                    .strokeBorder(palette.hairlineBorder, lineWidth: 0.7)
                            )
                            .onChange(of: promptOrScriptBody) { _, _ in syncCodeFromFields() }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 12) {
                            Text(L("Output", "输出处理"))
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(palette.primaryText)
                                .frame(width: 68, alignment: .leading)
                            PopMenuPicker(selection: $outputHandling, options: PluginOutputHandling.allCases, width: 290, title: \.title)
                                .onChange(of: outputHandling) { _, _ in syncCodeFromFields() }
                            Spacer()
                        }

                        permissionPicker(palette: palette)

                        VStack(alignment: .leading, spacing: 5) {
                            Text(actionKind.envHint)
                                .font(.system(size: 11))
                                .foregroundStyle(palette.mutedText)
                            TextEditor(text: $promptOrScriptBody)
                                .font(.system(size: 12, design: .monospaced))
                                .lineSpacing(3)
                                .scrollContentBackground(.hidden)
                                .frame(height: 136)
                                .padding(8)
                                .background(palette.codeBlockBackground, in: RoundedRectangle(cornerRadius: PopRadius.sm, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: PopRadius.sm, style: .continuous)
                                        .strokeBorder(palette.hairlineBorder, lineWidth: 0.7)
                                )
                                .onChange(of: promptOrScriptBody) { _, _ in syncCodeFromFields() }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }

                divider(palette)

                // Supported Inputs
                formRow(L("Input", "适用输入"), palette: palette) {
                    HStack(spacing: 16) {
                        Toggle(L("Selected Text", "选中的文字"), isOn: Binding(
                            get: { supportsText },
                            set: { newVal in
                                supportsText = newVal
                                if !supportsText && !supportsImage { supportsText = true }
                                syncCodeFromFields()
                            }
                        ))
                        .toggleStyle(PopCheckboxToggleStyle())
                        .disabled(actionKind == .openURL)

                        Toggle(L("Captured Image", "圈选的图片"), isOn: Binding(
                            get: { supportsImage },
                            set: { newVal in
                                supportsImage = newVal
                                if !supportsText && !supportsImage { supportsText = true }
                                syncCodeFromFields()
                            }
                        ))
                        .toggleStyle(PopCheckboxToggleStyle())
                        .disabled(actionKind == .openURL)
                    }
                    Spacer()
                }
            }

            // Advanced Trigger Conditions (Collapsible)
            PopSettingsGroup {
                PopSettingsRow(
                    L("When to Show", "触发条件"),
                    subtitle: matchRegex.isEmpty && !requiresEditable && contentTypes.isEmpty
                        ? L("Shown on every selection by default; optionally restrict to specific content or editable fields", "默认每次都显示；可限定仅在特定内容或可编辑框中出现")
                        : [contentTypes.isEmpty ? nil : contentTypesTitle, requiresEditable ? L("Editable fields only", "仅可编辑框") : nil, matchRegex.isEmpty ? nil : L("Regex: \(matchRegex)", "正则：\(matchRegex)")].compactMap { $0 }.joined(separator: " · "),
                    showDivider: showAdvancedTrigger
                ) {
                    Button(showAdvancedTrigger ? L("Hide", "收起") : L("Expand", "展开")) {
                        showAdvancedTrigger.toggle()
                    }
                    .buttonStyle(PopInlineButtonStyle(tint: .accentColor))
                    .font(.system(size: 12, weight: .medium))
                }

                if showAdvancedTrigger {
                    PopSettingsRow(L("Detected Content Types", "识别到特定内容时出现"), subtitle: L("Matched locally by Smart Content Detection — no regex needed", "由本机智能内容识别自动判断，无需编写正则")) {
                        Menu {
                            ForEach(PluginContentType.allCases) { type in
                                Toggle(type.title, isOn: Binding(
                                    get: { contentTypes.contains(type) },
                                    set: { isOn in
                                        if isOn { contentTypes.insert(type) } else { contentTypes.remove(type) }
                                        syncCodeFromFields()
                                    }
                                ))
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text(contentTypesTitle).lineLimit(1)
                                PopIconView("chevron-down", size: 11, color: palette.secondaryText)
                            }
                            .frame(maxWidth: 220)
                        }
                        .menuStyle(.button)
                        .buttonStyle(PopSecondaryButtonStyle())
                        .fixedSize()
                        .disabled(!supportsText)
                        .accessibilityLabel(L("Show when content matches: \(contentTypesTitle)", "识别到这些内容时出现：\(contentTypesTitle)"))
                    }

                    PopSettingsRow(L("Editable Text Fields Only", "仅在可编辑输入框中出现"), subtitle: L("Best for plugins that replace selected text in place", "适合需要原地替换原文的插件")) {
                        Toggle(L("Editable Text Fields Only", "仅在可编辑输入框中出现"), isOn: $requiresEditable)
                            .labelsHidden()
                            .toggleStyle(PopSwitchToggleStyle())
                            .onChange(of: requiresEditable) { _, _ in syncCodeFromFields() }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 12) {
                            Text(L("Regex", "正则匹配"))
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(palette.primaryText)
                                .frame(width: 68, alignment: .leading)
                            TextField(L("Optional, e.g., ^PROJ-\\d+$", "可选，例如 ^PROJ-\\d+$"), text: $matchRegex)
                                .textFieldStyle(.pop)
                                .font(.system(size: 12, design: .monospaced))
                                .onChange(of: matchRegex) { _, _ in syncCodeFromFields() }
                        }
                        HStack {
                            Spacer().frame(width: 80)
                            if !matchRegex.isEmpty, (try? NSRegularExpression(pattern: matchRegex)) == nil {
                                Text(L("Invalid regular expression — ignored when saved", "正则表达式语法有误，保存后将被忽略"))
                                    .font(.system(size: 11))
                                    .foregroundStyle(.orange)
                            } else {
                                Text(L("Only appears when selected text matches, taking priority in the Smart slot", "仅在选中文本匹配时出现，并优先进入智能推荐位"))
                                    .font(.system(size: 11))
                                    .foregroundStyle(palette.mutedText)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 11)
                }
            }

            // Package Metadata (Collapsible — for sharing & future Official Plugin Library)
            PopSettingsGroup {
                PopSettingsRow(
                    L("Sharing & Publishing", "分享与发布"),
                    subtitle: [pluginID.isEmpty ? nil : "ID: \(pluginID)", version.isEmpty ? nil : "v\(version)", author.isEmpty ? nil : author].compactMap { $0 }.joined(separator: " · ").isEmpty
                        ? L("Add author, version, and ID before sharing or publishing", "分享给他人或提交发布前，建议补充作者、版本号与插件 ID")
                        : [pluginID.isEmpty ? nil : "ID: \(pluginID)", version.isEmpty ? nil : "v\(version)", author.isEmpty ? nil : author].compactMap { $0 }.joined(separator: " · "),
                    showDivider: showPackageMeta
                ) {
                    Button(showPackageMeta ? L("Hide", "收起") : L("Expand", "展开")) {
                        showPackageMeta.toggle()
                    }
                    .buttonStyle(PopInlineButtonStyle(tint: .accentColor))
                    .font(.system(size: 12, weight: .medium))
                }

                if showPackageMeta {
                    formRow(L("Plugin ID", "插件 ID"), palette: palette) {
                        TextField(L("e.g., github-search (auto-generated if blank)", "例如 github-search（留空则按名称生成）"), text: $pluginID)
                            .textFieldStyle(.pop)
                            .font(.system(size: 12, design: .monospaced))
                            .onChange(of: pluginID) { _, _ in syncCodeFromFields() }
                    }
                    divider(palette)
                    HStack(spacing: 12) {
                        Text(L("Ver / Author", "版本 / 作者"))
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(palette.primaryText)
                            .frame(width: 68, alignment: .leading)
                        TextField("1.0.0", text: $version)
                            .textFieldStyle(.pop)
                            .font(.system(size: 12, design: .monospaced))
                            .frame(width: 110)
                            .onChange(of: version) { _, _ in syncCodeFromFields() }
                        TextField(L("Author name or @handle", "作者名或 @handle"), text: $author)
                            .textFieldStyle(.pop)
                            .font(.system(size: 13))
                            .onChange(of: author) { _, _ in syncCodeFromFields() }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    divider(palette)
                    HStack(spacing: 12) {
                        Text(L("Web / App", "主页 / 兼容"))
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(palette.primaryText)
                            .frame(width: 68, alignment: .leading)
                        TextField(L("https://... (optional homepage)", "https://...（可选项目主页）"), text: $homepage)
                            .textFieldStyle(.pop)
                            .font(.system(size: 12))
                            .onChange(of: homepage) { _, _ in syncCodeFromFields() }
                        TextField(L("Min app 1.2.0", "最低版本 1.2.0"), text: $minAppVersion)
                            .textFieldStyle(.pop)
                            .font(.system(size: 12, design: .monospaced))
                            .frame(width: 124)
                            .onChange(of: minAppVersion) { _, _ in syncCodeFromFields() }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    divider(palette)
                    publishChecklist(palette: palette)
                }
            }
        }
    }

    private func permissionPicker(palette: PopPalette) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(L("Permissions", "运行权限"))
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(palette.primaryText)
                .frame(width: 68, alignment: .leading)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 16) {
                    ForEach(PluginPermission.allCases) { permission in
                        Toggle(permission.title, isOn: Binding(
                            get: { permissions.contains(permission) },
                            set: { isOn in
                                if isOn { permissions.insert(permission) } else { permissions.remove(permission) }
                                syncCodeFromFields()
                            }
                        ))
                        .toggleStyle(PopCheckboxToggleStyle())
                        .disabled(permission != .full && permissions.contains(.full))
                        .help(permission.detail)
                    }
                }
                Text(permissions.contains(.full)
                    ? L("Runs unsandboxed with your full macOS user privileges", "不进入沙盒，拥有与你当前登录账户相同的系统权限")
                    : L("Runs in a macOS sandbox; anything unchecked is blocked by the OS", "脚本在系统沙盒中运行，未勾选的权限会被系统直接拦截"))
                    .font(.system(size: 11))
                    .foregroundStyle(permissions.contains(.full) ? Color.orange : palette.mutedText)
            }
            Spacer(minLength: 0)
        }
    }

    /// Live result of the same checks a reviewer runs (`paio check`).
    @ViewBuilder
    private func publishChecklist(palette: PopPalette) -> some View {
        let issues = PluginLinter.issues(in: editorCode)
        VStack(alignment: .leading, spacing: 6) {
            Text(issues.contains { $0.severity == .error }
                 ? L("Works locally — resolve these items before publishing:", "本地使用不受影响，发布前需完善以下项目：")
                 : L("Check for Publishing passed", "已满足发布格式检查") + (issues.isEmpty ? "" : L(" — items for manual review:", "，发布审核需留意：")))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(palette.secondaryText)
            ForEach(issues) { issue in
                HStack(alignment: .top, spacing: 7) {
                    PopIconView(issue.severity == .error ? "circle" : "shield-alert", size: 12,
                                color: issue.severity == .error ? palette.secondaryText : .orange)
                        .padding(.top, 1)
                    Text(issue.message)
                        .font(.system(size: 12))
                        .foregroundStyle(palette.primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    // MARK: - Mode 2: Full Raw Source Editor

    private func sourceCodeEditor(palette: PopPalette) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    Button(L("Format Reference", "格式说明")) { isShowingGuide = true }
                        .buttonStyle(PopInlineButtonStyle(tint: .accentColor))
                        .font(.system(size: 11, weight: .medium))
                    Spacer()
                    Button(L("Paste from Clipboard", "从剪贴板粘贴")) {
                        if let raw = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
                           !raw.isEmpty {
                            editorCode = PluginSignature.stripped(raw)
                            hydrateFieldsFromCode(raw)
                            modeSwitchNotice = nil
                        }
                    }
                    .buttonStyle(PopInlineButtonStyle(tint: .accentColor))
                    .font(.system(size: 11, weight: .medium))

                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(editorCode, forType: .string)
                        copiedSource = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { copiedSource = false }
                    } label: {
                        HStack(spacing: 4) {
                            PopIconView(copiedSource ? "check" : "copy", size: 12, color: copiedSource ? .green : palette.secondaryText)
                            Text(copiedSource ? L("Copied", "已复制") : L("Copy Code", "复制源码"))
                                .font(.system(size: 11, weight: .medium))
                        }
                        .foregroundStyle(copiedSource ? .green : palette.secondaryText)
                    }
                    .buttonStyle(PopInlineButtonStyle(hInset: 5, vInset: 2))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color.primary.opacity(0.04))

                Rectangle().fill(palette.subtleDivider).frame(height: 0.6)

                TextEditor(text: $editorCode)
                    .font(.system(size: 12, design: .monospaced))
                    .lineSpacing(3)
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 270)
                    .padding(10)
            }
            .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: PopRadius.md, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: PopRadius.md, style: .continuous)
                    .strokeBorder(palette.hairlineBorder, lineWidth: 0.8)
            )

            switch parsedResult {
            case .success(let parsed):
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(parsed.capabilities) { item in
                        HStack(alignment: .top, spacing: 8) {
                            PopIconView(item.iconKey, size: 14, color: item.isRisky ? .orange : palette.secondaryText)
                                .frame(width: 16)
                            Text(item.text)
                                .font(.system(size: 12))
                                .foregroundStyle(palette.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            case .failure(let error):
                inlineNotice(error.localizedDescription, tint: .red)
            }
        }
    }

    // MARK: - Playground Test Dock

    private func playgroundDock(palette: PopPalette) -> some View {
        let imageOnly = parsedPlugin.map { $0.supportedKinds == [.image] } ?? (!supportsText && supportsImage)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Button {
                    withAnimation(PopMotion.surfaceReveal) { showPlayground.toggle() }
                } label: {
                    HStack(spacing: 5) {
                        PopIconView("play", size: 12, color: palette.secondaryText)
                        Text(L("Test", "测试"))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(palette.primaryText)
                        PopIconView(showPlayground ? "chevron-down" : "chevron-right", size: 11, color: palette.mutedText)
                    }
                }
                .buttonStyle(PopInlineButtonStyle(hInset: 4, vInset: 3))

                if showPlayground {
                    if imageOnly {
                        PopStatusPill(testImageURL?.lastPathComponent ?? L("Sample Image (240×120)", "内置示例图片 (240×120)"), tone: .neutral)
                        Button(L("Choose Image…", "选择图片…")) {
                            pickTestImage()
                        }
                        .buttonStyle(PopInlineButtonStyle(tint: .accentColor))
                        .font(.system(size: 12))
                        Spacer()
                    } else {
                        TextField(L("Sample selected text", "输入测试文本"), text: $testInputText)
                            .textFieldStyle(.pop)
                            .font(.system(size: 12))
                            .onSubmit { runPlaygroundTest() }
                    }

                    Button {
                        runPlaygroundTest()
                    } label: {
                        if isRunningTest {
                            ProgressView().controlSize(.small)
                        } else {
                            Label(L("Run", "运行"), kubai: "play", size: 12)
                        }
                    }
                    .buttonStyle(PopSecondaryButtonStyle())
                    .controlSize(.small)
                    .disabled(isRunningTest || parsedPlugin == nil)
                } else {
                    Text(L("Preview output before saving", "保存前测试运行效果"))
                        .font(.system(size: 11))
                        .foregroundStyle(palette.mutedText)
                    Spacer()
                }
            }

            if showPlayground && !testOutputMessage.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ScrollView {
                        Text(testOutputMessage)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(palette.primaryText)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 88)

                    HStack(spacing: 12) {
                        if let previewURL = testPreviewURL {
                            Button {
                                NSWorkspace.shared.open(previewURL)
                            } label: {
                                Label(L("Open in Browser", "在浏览器中打开"), kubai: "external-link", size: 12, color: .accentColor)
                                    .font(.system(size: 12, weight: .medium))
                            }
                            .buttonStyle(PopInlineButtonStyle(tint: .accentColor))
                        }
                        Spacer()
                        Button(L("Clear Output", "清空输出")) {
                            testOutputMessage = ""
                            testPreviewURL = nil
                        }
                        .buttonStyle(PopInlineButtonStyle(tint: palette.mutedText))
                        .font(.system(size: 11))
                    }
                }
                .padding(10)
                .background(palette.codeBlockBackground, in: RoundedRectangle(cornerRadius: PopRadius.sm, style: .continuous))
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(palette.cardSurface)
    }

    // MARK: - Bottom Action Footer

    private func sheetFooter(palette: PopPalette) -> some View {
        HStack(spacing: 10) {
            Button(L("Export…", "导出…")) {
                if let plugin = parsedPlugin { exportPluginFile(plugin) }
            }
            .buttonStyle(PopSecondaryButtonStyle())
            .disabled(parsedPlugin == nil)

            Spacer()

            Button(L("Cancel", "取消"), action: onDismiss)
                .buttonStyle(PopSecondaryButtonStyle())
                .keyboardShortcut(.cancelAction)

            Button {
                reviewAndSavePlugin()
            } label: {
                Text(L("Save…", "保存…"))
            }
            .help(L("Review permissions and source before saving", "先确认源码与权限说明，再保存安装"))
            .buttonStyle(PopPrimaryButtonStyle())
            .keyboardShortcut(.defaultAction)
            .disabled(parsedPlugin == nil)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 13)
        .background(palette.cardSurface)
    }

    // MARK: - Small UI Helpers

    private func formRow<Content: View>(_ label: String, palette: PopPalette, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 12) {
            Text(label)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(palette.primaryText)
                .frame(width: 68, alignment: .leading)
            content()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func divider(_ palette: PopPalette) -> some View {
        Rectangle().fill(palette.subtleDivider).frame(height: 0.6).padding(.leading, 16)
    }

    private func inlineNotice(_ text: String, tint: Color) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: tint == .red ? "xmark.octagon.fill" : "exclamationmark.shield.fill")
                .font(.system(size: 12))
                .foregroundStyle(tint)
                .padding(.top, 1)
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(tint)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.11), in: RoundedRectangle(cornerRadius: PopRadius.sm, style: .continuous))
    }

    // MARK: - Sync & Execution Logic

    @State private var suppressSync = false

    private func switchMode(to target: PluginStudioMode) {
        guard target != mode else { return }
        modeSwitchNotice = nil
        if target == .visual {
            do {
                let parsed = try PluginParser.parse(editorCode)
                suppressSync = true
                applyParsedToFields(parsed)
                mode = .visual
                DispatchQueue.main.async { suppressSync = false }
            } catch {
                modeSwitchNotice = L("\(error.localizedDescription). Fix the syntax error before switching back to Form.", "\(error.localizedDescription)。修正格式错误后即可切回表单。")
            }
        } else {
            mode = .source
        }
    }

    private func hydrateFieldsFromCode(_ raw: String) {
        if let parsed = try? PluginParser.parse(raw) {
            suppressSync = true
            applyParsedToFields(parsed)
            DispatchQueue.main.async { suppressSync = false }
        }
    }

    private func applyParsedToFields(_ parsed: PluginDefinition) {
        // Only preserve explicit custom IDs (not auto-generated `ext_xxxxxxxx` hashes unless editing an existing plugin)
        if session.editingPluginID != nil || !parsed.id.hasPrefix("ext_") {
            pluginID = parsed.id
        } else {
            pluginID = ""
        }
        name = parsed.name
        summary = parsed.summary ?? ""
        author = parsed.author ?? ""
        version = parsed.version ?? ""
        homepage = parsed.homepage ?? ""
        minAppVersion = parsed.minAppVersion ?? ""
        iconRaw = parsed.iconRaw
        supportsText = parsed.supportedKinds.contains(.text)
        supportsImage = parsed.supportedKinds.contains(.image)
        requiresEditable = parsed.requiresEditable
        outputHandling = parsed.outputHandling
        permissions = Set(parsed.permissions)
        matchRegex = parsed.matchRegex ?? ""
        contentTypes = Set(parsed.contentTypes)
        showAdvancedTrigger = parsed.requiresEditable || parsed.isContentSpecific
        showPackageMeta = !author.isEmpty || !version.isEmpty || !homepage.isEmpty || !minAppVersion.isEmpty

        switch parsed.execution {
        case .openURL(let tpl):
            actionKind = .openURL
            urlTemplate = tpl
            promptOrScriptBody = ""
        case .aiPrompt(let tpl):
            actionKind = .aiPrompt
            urlTemplate = ""
            promptOrScriptBody = tpl
        case .shell(let script):
            actionKind = .shell
            urlTemplate = ""
            promptOrScriptBody = script
        case .python(let script):
            actionKind = .python
            urlTemplate = ""
            promptOrScriptBody = script
        case .appleScript(let script):
            actionKind = .appleScript
            urlTemplate = ""
            promptOrScriptBody = script
        case .javaScript(let script):
            actionKind = .javaScript
            urlTemplate = ""
            promptOrScriptBody = script
        }
    }

    private func syncCodeFromFields() {
        guard mode == .visual, !suppressSync else { return }
        let execution: PluginExecutionBody
        switch actionKind {
        case .openURL:
            execution = .openURL(template: urlTemplate)
        case .aiPrompt:
            execution = .aiPrompt(template: promptOrScriptBody)
        case .shell:
            execution = .shell(script: promptOrScriptBody)
        case .python:
            execution = .python(script: promptOrScriptBody)
        case .appleScript:
            execution = .appleScript(script: promptOrScriptBody)
        case .javaScript:
            execution = .javaScript(script: promptOrScriptBody)
        }
        var kinds: [PayloadKind] = []
        if supportsText { kinds.append(.text) }
        if supportsImage { kinds.append(.image) }
        if kinds.isEmpty { kinds = [.text] }

        editorCode = PluginSerializer.serialize(
            id: pluginID.isEmpty ? nil : pluginID,
            name: name,
            summary: summary.isEmpty ? nil : summary,
            author: author.isEmpty ? nil : author,
            version: version.isEmpty ? nil : version,
            homepage: homepage.isEmpty ? nil : homepage,
            minAppVersion: minAppVersion.isEmpty ? nil : minAppVersion,
            iconRaw: iconRaw,
            supportedKinds: kinds,
            contentTypes: Array(contentTypes),
            requiresEditable: requiresEditable,
            outputHandling: outputHandling,
            permissions: Array(permissions),
            matchRegex: matchRegex.isEmpty ? nil : matchRegex,
            execution: execution
        )
    }

    private func generateDraftWithBuiltinAI() {
        let req = aiRequirement.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !req.isEmpty, !isGeneratingAI else { return }
        isGeneratingAI = true
        aiStatusMessage = L("Drafting plugin with default AI…", "正在使用默认 AI 生成草稿…")
        Task { @MainActor in
            do {
                let code = try await AppCoordinator.shared.generatePluginDraftViaAI(requirement: req)
                editorCode = code
                if let parsed = try? PluginParser.parse(code) {
                    applyParsedToFields(parsed)
                    if parsed.isScriptPlugin {
                        mode = .source
                    }
                    aiStatusMessage = L("Draft ready — test it below and save when ready.", "草稿已生成，建议先在下方测试效果后再保存。")
                } else {
                    mode = .source
                    aiStatusMessage = L("The AI response had a format issue — edit in Code or rephrase your prompt.", "AI 生成的格式有误，请在代码中调整或换一种描述再试。")
                }
            } catch {
                aiStatusMessage = L("Generation failed: \(error.localizedDescription)", "生成失败：\(error.localizedDescription)")
            }
            isGeneratingAI = false
        }
    }

    private func pickTestImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            testImageURL = url
        }
    }

    private func makeSampleTestImageURL() -> URL? {
        if let testImageURL, FileManager.default.fileExists(atPath: testImageURL.path) {
            return testImageURL
        }
        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent("PopPluginSampleTest.png")
        if FileManager.default.fileExists(atPath: tempURL.path) {
            return tempURL
        }
        let img = NSImage(size: NSSize(width: 240, height: 120), flipped: false) { rect in
            NSColor(calibratedRed: 0.14, green: 0.36, blue: 0.85, alpha: 1).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 12, yRadius: 12).fill()
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 16, weight: .semibold),
                .foregroundColor: NSColor.white
            ]
            ("PopAllInOne Sample" as NSString).draw(at: NSPoint(x: 34, y: 50), withAttributes: attrs)
            return true
        }
        guard let tiff = img.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else {
            return nil
        }
        try? png.write(to: tempURL, options: .atomic)
        return tempURL
    }

    private func runPlaygroundTest() {
        showPlayground = true
        testPreviewURL = nil
        do {
            let plugin = try PluginParser.parse(editorCode)
            switch plugin.execution {
            case .openURL(let tpl):
                if let url = PluginRunner.renderURLTemplate(tpl, text: testInputText) {
                    testPreviewURL = url
                    testOutputMessage = L("Will open:\n\(url.absoluteString)", "将打开链接：\n\(url.absoluteString)")
                } else {
                    testOutputMessage = L("Invalid URL template or disallowed URL scheme", "链接模板无效，或使用了不允许的协议")
                }
            case .aiPrompt(let tpl):
                let rendered = tpl.contains(PluginParser.placeholder)
                    ? tpl.replacingOccurrences(of: PluginParser.placeholder, with: testInputText)
                    : "\(tpl)\n\n\(testInputText)"
                testOutputMessage = L("Will send to default AI:\n\(rendered)", "将发送给默认 AI：\n\(rendered)")
            case .shell, .python, .appleScript, .javaScript:
                isRunningTest = true
                let imgURL = plugin.supportedKinds.contains(.image) ? makeSampleTestImageURL() : nil
                let samplePayload = CapturePayload(
                    source: imgURL != nil && !plugin.supportedKinds.contains(.text) ? .brushLasso : .mouseSelection,
                    text: plugin.supportedKinds.contains(.text) ? testInputText : nil,
                    imageURL: imgURL,
                    anchorRectOnScreen: .zero,
                    screenFrame: .zero
                )
                let startedAt = Date()
                Task { @MainActor in
                    do {
                        let out = try await PluginRunner.executeSubprocessScript(plugin: plugin, payload: samplePayload, timeoutSeconds: 15)
                        let ms = Int(Date().timeIntervalSince(startedAt) * 1000)
                        let body = out.isEmpty ? L("(no output)", "（无输出）") : out
                        testOutputMessage = L("Succeeded in \(ms) ms (\(plugin.outputHandling.shortLabel)):\n\(body)", "运行成功，耗时 \(ms) ms（\(plugin.outputHandling.shortLabel)）：\n\(body)")
                    } catch {
                        testOutputMessage = L("Failed: \(error.localizedDescription)", "运行失败：\(error.localizedDescription)")
                    }
                    isRunningTest = false
                }
            }
        } catch {
            testOutputMessage = error.localizedDescription
        }
    }

    private func reviewAndSavePlugin() {
        do {
            let plugin = try PluginParser.parse(editorCode)
            // Always through the mandatory full-source confirmation window (AGENTS.md rule 5).
            PluginReviewWindowController.shared.presentReview(
                for: plugin,
                source: .workshop,
                onApproved: {
                    onDismiss()
                }
            )
        } catch {
            showPlayground = true
            testOutputMessage = L("Cannot save: \(error.localizedDescription)", "无法保存：\(error.localizedDescription)")
        }
    }
}
