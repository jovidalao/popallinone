import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: - Tab 3: Plugins (install, or have an AI make one -> installed list -> source sheet)

struct PluginWorkshopTab: View {
    @Environment(\.colorScheme) private var scheme
    @ObservedObject var controller: SettingsWindowController
    @ObservedObject var settings: AppSettings
    @ObservedObject var pluginStore: PluginStore
    @ObservedObject private var updates = PluginUpdates.shared

    @State private var searchQuery: String = ""
    @State private var sourceSession: PluginSourceSession?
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
            PopPageHeader(title: L("Plugins", "插件"), subtitle: L("Add actions for selected text and screenshots.", "为选中文字和截图添加动作。"))

            installPanel(palette: palette)
            creationSection(palette: palette)
            if !pluginStore.unreadableFiles.isEmpty {
                unreadableSection(palette: palette)
            }
            if !pluginStore.plugins.isEmpty {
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
        .sheet(item: $sourceSession) { session in
            PluginSourceSheet(session: session, onDismiss: { sourceSession = nil })
        }
        .onAppear {
            consumePreloadedDraftIfNeeded()
            updates.check(ifOlderThan: 600)
        }
        .onChange(of: controller.preloadedPluginDraft) { _, _ in consumePreloadedDraftIfNeeded() }
    }

    // MARK: - Install or create

    private func installPanel(palette: PopPalette) -> some View {
        PopSettingsGroup {
            HStack(spacing: 12) {
                iconTile(.kubai("download"), color: .popAccent, palette: palette)
                VStack(alignment: .leading, spacing: 4) {
                    Text(isDropTargeted ? L("Drop to Review", "松开以审查插件") : L("Install Plugin", "安装插件"))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(palette.primaryText)
                    Text(L("Drop a .paio file here to review its source and permissions.", "拖入 .paio 文件，安装前可查看源码与权限。"))
                        .font(.system(size: 12))
                        .foregroundStyle(palette.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Button(L("Choose File…", "选择文件…"), action: pickPluginFiles)
                    .buttonStyle(PopSecondaryButtonStyle())
                Button(L("Browse Directory", "浏览插件商店")) { NSWorkspace.shared.open(PluginDirectory.pageURL) }
                    .buttonStyle(PopPrimaryButtonStyle())
            }
            .padding(16)
            .background(isDropTargeted ? Color.accentColor.opacity(0.10) : .clear, in: RoundedRectangle(cornerRadius: PopRadius.lg))
            .overlay {
                if isDropTargeted {
                    RoundedRectangle(cornerRadius: PopRadius.lg)
                        .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                }
            }
        }
    }

    private func creationSection(palette: PopPalette) -> some View {
        PopSettingsGroup(L("Make a Plugin with AI", "让 AI 做插件")) {
            resourceRow("sparkles", L("Copy Instructions for Your AI", "复制说明给 AI"),
                        L("Paste them into any AI, then say what the plugin should do", "粘贴给任意 AI，再说出你想要的功能"),
                        palette: palette) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(PluginDeveloperGuide.instructionsForAI(), forType: .string)
                ToastHUDController.shared.show(message: L("Copied. Paste it into an AI and say what you want.", "已复制。粘贴给 AI，再说出你想要的功能"))
            }
            rowDivider(palette)
            resourceRow("doc.on.clipboard", L("Paste the AI's Answer", "粘贴 AI 的回答"),
                        L("Test the plugin and see what it can access, then install it", "先测试并查看它能访问什么，再安装"),
                        palette: palette) {
                if let source = pluginOnClipboard() { openSource(source) }
            }
            rowDivider(palette)
            resourceRow("terminal", L("Let an AI Agent Do It All", "交给 AI 助手全程完成"),
                        L("Claude Code, Codex and others can add and change plugins; you approve each one", "接入 Claude Code、Codex 等后可直接新增和修改插件，每次由你确认"),
                        palette: palette) { controller.selectedTab = SettingsWindowController.agentsTab }
            rowDivider(palette)
            resourceRow("book", L("Developer Guide", "开发文档"),
                        L("On popallin.one: everything a plugin can do, with complete examples", "在官网查看插件的全部能力与完整示例"),
                        palette: palette) { NSWorkspace.shared.open(PluginDirectory.guideURL) }
        }
    }

    private func resourceRow(_ symbol: String, _ title: String, _ detail: String, palette: PopPalette, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 16)).foregroundStyle(Color.popAccent)
                    .frame(width: 32, height: 32)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(palette.primaryText)
                    Text(detail).font(.system(size: 12)).foregroundStyle(palette.secondaryText)
                }
                Spacer()
                PopIconView("chevron-right", size: 12, color: palette.secondaryText)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(PopTactileButtonStyle(pressedScale: 0.99))
    }

    // MARK: - Installed

    private func unreadableSection(palette: PopPalette) -> some View {
        PopSettingsGroup(L("Not Loaded (\(pluginStore.unreadableFiles.count))", "未加载 \(pluginStore.unreadableFiles.count) 个")) {
            ForEach(Array(pluginStore.unreadableFiles.enumerated()), id: \.element.name) { index, file in
                let url = pluginStore.fileURL(named: file.name)
                HStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 14)).foregroundStyle(.orange)
                        .frame(width: 32)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(file.name).font(.system(size: 13, weight: .medium)).foregroundStyle(palette.primaryText)
                        Text(file.reason).font(.system(size: 12)).foregroundStyle(palette.secondaryText)
                            .lineLimit(4)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 10)
                    if let plugin = file.plugin {
                        Button(L("Review…", "审核…")) { PluginReviewWindowController.shared.presentReview(for: plugin, source: .file(name: file.name, isDownloaded: false)) }
                            .buttonStyle(PopSecondaryButtonStyle())
                            .controlSize(.small)
                    } else if let source = try? String(contentsOf: url, encoding: .utf8) {
                        Button(L("Repair…", "修复…")) { openSource(source) }
                            .buttonStyle(PopSecondaryButtonStyle())
                            .controlSize(.small)
                            .help(L("Shows the source, which you can hand to an AI", "查看源码，可复制给 AI 修改"))
                    }
                    Button(L("Show in Finder", "在访达中显示")) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                        .buttonStyle(PopInlineButtonStyle(tint: .popAccent))
                        .font(.system(size: 12, weight: .medium))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                if index < pluginStore.unreadableFiles.count - 1 { rowDivider(palette) }
            }
        }
    }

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
        let notice = updates.notice(for: plugin)
        return HStack(spacing: 12) {
            iconTile(plugin.actionIcon, color: isEnabled ? palette.primaryText : palette.mutedText, palette: palette)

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
                        PopStatusPill(plugin.hasFullAccess ? L("Full Access", "完全访问") : plugin.command != nil ? L("Local Program", "本机程序") : L("Script", "脚本"), tone: plugin.hasFullAccess ? .warning : .neutral)
                            .help(plugin.capabilities.map(\.text).joined(separator: "\n"))
                    }
                    if settings.defaultPluginAI == plugin.id { PopStatusPill(L("Default AI", "默认 AI"), tone: .accent) }
                }
                if case .removed(let reason) = notice {
                    Text(L("Taken down from the directory", "已从插件商店下架") + (reason.isEmpty ? "" : L(": ", "：") + reason))
                        .font(.system(size: 12))
                        .foregroundStyle(.orange)
                        .lineLimit(2)
                } else {
                    Text(plugin.displaySubtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(isEnabled ? palette.secondaryText : palette.mutedText)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 10)

            HStack(spacing: 12) {
                if case .update(let version) = notice {
                    Button(L("Update to \(version)", "更新到 \(version)")) { PluginDirectory.install(id: plugin.id) }
                        .buttonStyle(PopSecondaryButtonStyle())
                        .controlSize(.small)
                        .help(L("Shows the new source and permissions before anything changes", "更新前会先显示新版源码与权限"))
                }
                if !plugin.options.isEmpty {
                    Button(L("Options", "选项")) { PluginOptionsWindowController.shared.present(plugin) }
                        .buttonStyle(PopInlineButtonStyle(tint: .popAccent))
                        .font(.system(size: 12, weight: .medium))
                        .accessibilityLabel(L("Options for \(plugin.name)", "「\(plugin.name)」的选项"))
                }
                Button(L("Edit", "编辑")) { openSource(plugin.rawSource, editing: plugin.id) }
                    .buttonStyle(PopInlineButtonStyle(tint: .popAccent))
                    .font(.system(size: 12, weight: .medium))
                    .accessibilityLabel(L("Edit \(plugin.name)", "编辑 \(plugin.name)"))

                Menu {
                    Button(L("Test…", "测试…")) { openSource(plugin.rawSource, editing: plugin.id, runTest: true) }
                    if !plugin.isOfficiallyReviewed {
                        Button(L("Publish to the Directory…", "发布到插件商店…")) {
                            guard PluginLinter.issues(in: plugin.rawSource).contains(where: { $0.severity == .error }) else { return publishPlugin(plugin.rawSource) }
                            openSource(plugin.rawSource, editing: plugin.id) // lists what is missing, and has the button too
                            ToastHUDController.shared.show(message: L("A few details are missing. An AI can add them: Copy for AI to Change.", "发布前还缺几项信息，可点「复制给 AI 修改」让 AI 补上"), symbol: "list.bullet", duration: 3.5)
                        }
                    }
                    Button(L("Export…", "导出…")) { exportPluginFile(plugin) }
                    Button(L("Copy Source", "复制源码")) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(plugin.rawSource, forType: .string)
                        ToastHUDController.shared.show(message: L("Copied source for \"\(plugin.name)\"", "已复制「\(plugin.name)」的源码"))
                    }
                    Divider()
                    if plugin.providesAI {
                        let isDefault = settings.defaultPluginAI == plugin.id
                        Button(isDefault ? L("Stop Using as Default AI", "不再作为默认 AI") : L("Use as Default AI", "设为默认 AI")) {
                            settings.defaultPluginAI = isDefault ? "" : plugin.id
                        }
                    }
                    if plugin.outputHandling != .badge {
                        Button(L("Icon and Order…", "图标与顺序…")) { controller.editAction(plugin.actionID) }
                    }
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
                .help(L("More actions: test, publish, export, or delete", "更多操作：测试、发布、导出或删除"))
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

    private func iconTile(_ icon: ActionIcon, color: Color, palette: PopPalette) -> some View {
        PopActionIconView(icon, size: 15, color: color)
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
        openSource(draft)
    }

    private func openSource(_ code: String, editing pluginID: String? = nil, runTest: Bool = false) {
        sourceSession = PluginSourceSession(editingPluginID: pluginID, code: PluginSignature.stripped(code), runsTest: runTest)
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
        let isDefaultAI = settings.defaultPluginAI == plugin.id
        alert.informativeText = L("The plugin file will be removed from this Mac and its button will disappear from the Action Bar.", "插件文件将从本机移除，动作栏中的对应按钮也会一并移除。")
            + (isDefaultAI ? "\n" + L("It is also your default AI. Afterwards this applies again: \(settings.preferredAIRoute.title).", "它也是你的默认 AI，删除后恢复为「\(settings.preferredAIRoute.title)」。") : "")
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
        if isDefaultAI { settings.defaultPluginAI = "" }
        settings.disabledActionIDs.remove(plugin.actionID)
        settings.actionOrder.removeAll { $0 == plugin.actionID }
        settings.actionIcons[plugin.actionID] = nil
        ToastHUDController.shared.show(message: L("Deleted \"\(plugin.name)\"", "已删除「\(plugin.name)」"))
    }
}

/// The plugin in the text on the clipboard, or nil after saying that there is none. One with mistakes is still returned.
@MainActor
private func pluginOnClipboard() -> String? {
    let source = PluginParser.source(inReply: NSPasteboard.general.string(forType: .string) ?? "")
    do {
        _ = try PluginParser.parse(source)
    } catch PluginParseError.missingHeaderMarker {
        ToastHUDController.shared.show(message: L("There is no plugin on the clipboard. Copy the AI's whole answer first.", "剪贴板中没有插件，请先复制 AI 的完整回答"), symbol: "exclamationmark.triangle")
        return nil
    } catch {}
    return PluginSignature.stripped(source)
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

/// Hands the source to the directory's submit page, where the user signs in, sees it checked and submits it.
@MainActor
private func publishPlugin(_ source: String) {
    let source = PluginSignature.stripped(source)
    if SensitiveImageDetector.maskSecrets(in: source).count > 0 {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L("This plugin seems to contain a key or password", "这个插件里似乎有密钥或密码")
        alert.informativeText = L("Everyone can read a published plugin. Have an AI turn the key into an option instead: each user then enters their own, and it stays in the Keychain.", "发布后任何人都能看到源码。建议让 AI 把密钥改成选项，由每位用户自己填写，并保存在钥匙串中。")
        alert.addButton(withTitle: L("Cancel", "取消"))
        alert.addButton(withTitle: L("Publish Anyway", "仍然发布"))
        guard alert.runModal() == .alertSecondButtonReturn else { return }
    }
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(source, forType: .string)
    NSWorkspace.shared.open(PluginDirectory.submitURL(source: source))
    ToastHUDController.shared.show(message: L("Check it on the page, then submit. The source is on the clipboard too.", "请在网页上确认后提交。源码也已复制，网页没有自动填入时可直接粘贴"), symbol: "square.and.arrow.up", duration: 4)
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

// MARK: - Plugin Source Sheet (what an AI wrote: read, test, hand back or save)

private struct PluginSourceSession: Identifiable {
    let id = UUID()
    let editingPluginID: String?
    let code: String
    let runsTest: Bool
}

private struct PluginSourceSheet: View {
    @Environment(\.colorScheme) private var scheme
    let session: PluginSourceSession
    let onDismiss: () -> Void

    @State private var editorCode: String
    @State private var showPlayground = true
    @State private var testKind = PayloadKind.text
    @State private var testInputText: String = L("PopAllInOne Plugin Test", "PopAllInOne 插件测试")
    @State private var testImageURL: URL?
    /// Entered here for a version that is not installed. Kept once the user approves it, else gone with this sheet.
    @State private var draftOptions: [String: String] = [:]
    /// Shows what a script says while it runs.
    @StateObject private var testStatus = StreamingSessionViewModel(channelTitle: "", trustBadge: .plugin, payload: ActionEditorSummary.probePayload)
    @State private var testOutputMessage: String = ""
    @State private var testPreviewURL: URL?
    @State private var testOutputImage: NSImage?
    @State private var testTask: Task<Void, Never>?
    private var isRunningTest: Bool { testTask != nil }

    init(session: PluginSourceSession, onDismiss: @escaping () -> Void) {
        self.session = session
        self.onDismiss = onDismiss
        _editorCode = State(initialValue: session.code)
    }

    private var parsedResult: Result<PluginDefinition, Error> {
        Result { try PluginParser.parse(editorCode) }
    }

    private var parsedPlugin: PluginDefinition? {
        try? parsedResult.get()
    }

    var body: some View {
        let palette = PopPalette(colorScheme: scheme)

        VStack(spacing: 0) {
            sheetHeader(palette: palette)
            Rectangle().fill(palette.subtleDivider).frame(height: 0.7)
            ScrollView {
                sourceEditor(palette: palette).padding(20)
            }
            .background(palette.windowCanvas)
            Rectangle().fill(palette.subtleDivider).frame(height: 0.7)
            playgroundDock(palette: palette)
            Rectangle().fill(palette.subtleDivider).frame(height: 0.7)
            sheetFooter(palette: palette)
        }
        .frame(width: 700, height: 610)
        .onAppear {
            if session.runsTest { runPlaygroundTest() }
        }
        .onDisappear {
            testTask?.cancel()
            if let plugin = parsedPlugin, !isInstalled(plugin) { PluginStore.shared.forget(testCopy(of: plugin)) }
        }
    }

    private func sheetHeader(palette: PopPalette) -> some View {
        HStack(spacing: 12) {
            PopActionIconView(parsedPlugin?.actionIcon ?? .kubai("puzzle"), size: 15, color: palette.primaryText)
                .frame(width: 32, height: 32)
                .background(palette.elevatedSurface, in: RoundedRectangle(cornerRadius: PopRadius.sm, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(parsedPlugin?.name ?? L("Plugin", "插件"))
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(palette.primaryText)
                    .lineLimit(1)
                if let plugin = parsedPlugin {
                    Text(plugin.displaySubtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(palette.secondaryText)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 12)
            Button(action: copyForAI) {
                Label(L("Copy for AI to Change", "复制给 AI 修改"), kubai: "sparkles", size: 12)
            }
            .help(L("Copies the guide, this source and the last test result. Paste them into any AI and say what to change.", "复制开发文档、当前源码和上次测试结果。粘贴给任意 AI，再说明要改什么。"))
            Button(L("Paste New Version", "粘贴新版本")) {
                guard let source = pluginOnClipboard() else { return }
                let id = parsedPlugin?.id
                editorCode = source
                if parsedPlugin?.id != id { draftOptions = [:] } // another plugin has no business with these
            }
        }
        .buttonStyle(PopSecondaryButtonStyle())
        .controlSize(.small)
        .padding(.horizontal, 20)
        .padding(.vertical, 13)
        .background(palette.cardSurface)
    }

    private func copyForAI() {
        var notes: [String]
        switch parsedResult {
        case .success(let plugin):
            notes = [plugin.iconProblem].compactMap { $0 } + PluginLinter.issues(in: editorCode).filter { $0.severity == .error }.map(\.message)
            notes.append(testOutputMessage)
        case .failure(let error): notes = [error.localizedDescription]
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(PluginDeveloperGuide.instructionsForAI(changing: editorCode, result: notes.joined(separator: "\n")), forType: .string)
        ToastHUDController.shared.show(message: L("Copied. Paste it into an AI and say what to change.", "已复制。粘贴给 AI，再说明要改什么"))
    }

    private func sourceEditor(palette: PopPalette) -> some View {
        VStack(alignment: .leading, spacing: 14) {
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
                if let problem = parsed.iconProblem { inlineNotice(problem, tint: .orange) }
            case .failure(let error):
                inlineNotice(error.localizedDescription, tint: .red)
            }

            TextEditor(text: $editorCode)
                .font(.system(size: 12, design: .monospaced))
                .lineSpacing(3)
                .scrollContentBackground(.hidden)
                .frame(minHeight: 250)
                .padding(10)
                .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: PopRadius.md, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: PopRadius.md, style: .continuous)
                        .strokeBorder(palette.hairlineBorder, lineWidth: 0.8)
                )
                .accessibilityLabel(L("Plugin source", "插件源码"))

            if parsedPlugin != nil { publishChecklist(palette: palette) }
        }
    }

    private func publishChecklist(palette: PopPalette) -> some View {
        let issues = PluginLinter.issues(in: editorCode)
        return VStack(alignment: .leading, spacing: 6) {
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
    }

    // MARK: - Playground Test Dock

    private func playgroundDock(palette: PopPalette) -> some View {
        let kinds = parsedPlugin?.supportedKinds ?? [.text]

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
                    if kinds.count > 1 {
                        PopSegmentedPicker(selection: $testKind, options: kinds) { $0 == .text ? L("Text", "文字") : L("Screenshot", "截图") }
                    }
                    if kind(for: parsedPlugin) == .image {
                        PopStatusPill(testImageURL?.lastPathComponent ?? L("Sample Image (240×120)", "内置示例图片 (240×120)"), tone: .neutral)
                        Button(L("Choose Image…", "选择图片…")) {
                            pickTestImage()
                        }
                        .buttonStyle(PopInlineButtonStyle(tint: .popAccent))
                        .font(.system(size: 12))
                        Spacer()
                    } else {
                        TextField(L("Sample selected text", "输入测试文本"), text: $testInputText)
                            .textFieldStyle(.pop)
                            .font(.system(size: 12))
                            .onSubmit { runPlaygroundTest() }
                    }

                    if let plugin = parsedPlugin, !plugin.options.isEmpty {
                        Button(L("Options…", "选项…")) { editOptions(of: plugin) }
                            .buttonStyle(PopSecondaryButtonStyle())
                            .controlSize(.small)
                    }
                    if isRunningTest {
                        ProgressView().controlSize(.small)
                        if !testStatus.activity.isEmpty {
                            Text(testStatus.activity).font(.system(size: 12)).foregroundStyle(palette.secondaryText).lineLimit(1)
                        }
                    }
                    Button {
                        if isRunningTest { testTask?.cancel() } else { runPlaygroundTest() }
                    } label: {
                        Label(isRunningTest ? L("Stop", "停止") : L("Run", "运行"), kubai: isRunningTest ? "x" : "play", size: 12)
                    }
                    .buttonStyle(PopSecondaryButtonStyle())
                    .controlSize(.small)
                    .disabled(!isRunningTest && parsedPlugin == nil)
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
                    if let testOutputImage {
                        Image(nsImage: testOutputImage).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: 120, alignment: .leading)
                            .accessibilityLabel(L("The picture the plugin made", "插件生成的图片"))
                    }

                    HStack(spacing: 12) {
                        if let previewURL = testPreviewURL {
                            Button {
                                NSWorkspace.shared.open(previewURL)
                            } label: {
                                Label(L("Open in Browser", "在浏览器中打开"), kubai: "external-link", size: 12, color: .popAccent)
                                    .font(.system(size: 12, weight: .medium))
                            }
                            .buttonStyle(PopInlineButtonStyle(tint: .popAccent))
                        }
                        Spacer()
                        Button(L("Clear Output", "清空输出")) {
                            testOutputMessage = ""
                            testOutputImage = nil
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
            Button(L("Developer Guide", "开发文档")) { NSWorkspace.shared.open(PluginDirectory.guideURL) }
                .buttonStyle(PopInlineButtonStyle(tint: .popAccent))

            Button(L("Export…", "导出…")) {
                if let plugin = parsedPlugin { exportPluginFile(plugin) }
            }
            .buttonStyle(PopSecondaryButtonStyle())
            .disabled(parsedPlugin == nil)

            Button(L("Publish…", "发布…")) { publishPlugin(editorCode) }
                .buttonStyle(PopSecondaryButtonStyle())
                .disabled(PluginLinter.issues(in: editorCode).contains { $0.severity == .error })
                .help(L("Opens the submit page of the plugin directory with this source. What is missing is listed under the source.", "打开插件商店的投稿页并带上这份源码；还缺什么会列在源码下方"))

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

    // MARK: - Test and Save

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

    private func isInstalled(_ plugin: PluginDefinition) -> Bool {
        PluginStore.shared.plugin(id: plugin.id).map { PluginSignature.stripped($0.rawSource) == PluginSignature.stripped(plugin.rawSource) } ?? false
    }

    /// Any other version is tested under a name of its own: the saved keys and data are not meant for it before it is approved.
    private func testCopy(of plugin: PluginDefinition) -> PluginDefinition {
        guard !isInstalled(plugin) else { return plugin }
        var copy = plugin
        copy.id = PluginStore.draftPrefix + session.id.uuidString.lowercased()
        return copy
    }

    private func testInputs(for plugin: PluginDefinition) -> PluginInputs {
        // The question is not asked here: its default, or its first choice, stands in.
        let answer = plugin.question.map { $0.defaultValue.isEmpty && !$0.isOptional ? L("(your answer)", "（你的回答）") : $0.defaultValue }
        guard !isInstalled(plugin) else { return PluginStore.shared.inputs(for: plugin, answer: answer) }
        return PluginInputs(options: Dictionary(plugin.options.map { option in
            let value = draftOptions[option.key] ?? ""
            let isValid = !value.isEmpty && (option.kind != .choice || option.choices.contains { $0.value == value })
            return (option.key, isValid ? value : option.defaultValue)
        }) { $1 }, answer: answer)
    }

    private func editOptions(of plugin: PluginDefinition, then goOn: @escaping () -> Void = {}) {
        if isInstalled(plugin) {
            PluginOptionsWindowController.shared.present(plugin, onSaved: goOn)
        } else {
            PluginOptionsWindowController.shared.present(plugin, values: testInputs(for: plugin).options, save: { draftOptions = $0 }, onSaved: goOn)
        }
    }

    private func kind(for plugin: PluginDefinition?) -> PayloadKind {
        guard let kinds = plugin?.supportedKinds, !kinds.contains(testKind) else { return testKind }
        return kinds.first ?? .text
    }

    private func runPlaygroundTest() {
        showPlayground = true
        testPreviewURL = nil
        testOutputImage = nil
        do {
            let parsed = try PluginParser.parse(editorCode), inputs = testInputs(for: parsed)
            if parsed.options.contains(where: { $0.isRequired && (inputs.options[$0.key] ?? "").isEmpty }) {
                editOptions(of: parsed, then: runPlaygroundTest)
                return
            }
            let plugin = testCopy(of: parsed), isText = kind(for: parsed) == .text
            let imageURL = isText ? nil : makeSampleTestImageURL()
            let sample = CapturePayload(
                source: isText ? .mouseSelection : .brushLasso,
                text: isText ? testInputText : nil,
                imageURL: imageURL,
                anchorRectOnScreen: .zero,
                screenFrame: .zero
            )
            // Everything works, and then the button never shows up: say it here.
            let isShown = plugin.matches(sample.text, analysis: isText ? SmartContentDetector.analyze(text: testInputText, preferences: AppSettings.shared.smartDetection) : nil)
            let note = isShown ? "" : "\n\n" + L("The plugin does not show up for this text, because of `when` or `match`.", "由于 when 或 match 的限制，选中这段文字时不会出现该插件。")
            var prompt = ""
            switch try PluginRunner.preview(plugin, text: sample.text ?? "", inputs: inputs, imagePath: imageURL?.path) {
            case .opens(let url):
                testPreviewURL = url
                testOutputMessage = L("Will open:\n\(url.absoluteString)", "将打开链接：\n\(url.absoluteString)") + note
                return
            case .asks(let prompt):
                testOutputMessage = L("Prompt preview (not sent):\n\(prompt)", "提示词预览（未发送）：\n\(prompt)") + note
                return
            case .terminal(let words):
                testOutputMessage = L("Will run in Terminal:\n\(words.joined(separator: " "))", "将在终端中运行：\n\(words.joined(separator: " "))") + note
                return
            case .runs(let question):
                prompt = question
                if plugin.execution.isScriptSubprocess, plugin.providesAI, !isText { prompt = AppCoordinator.shared.mainAIAction(for: sample).promptTemplate }
            }
            guard confirmUnsandboxedTest(of: parsed) else { return }
            let links = ProviderStringCollector(), status = testStatus
            var host = PluginHost()
            host.status = { text in Task { @MainActor in status.activity = text } }
            host.open = { links.append("\n\($0.absoluteString)") }
            host.ask = { prompt, image in try await AppCoordinator.shared.answerPlugin(prompt, image: image, sendsSecrets: false, for: status) }
            status.activity = ""
            let startedAt = Date()
            testOutputMessage = L("Running…", "正在运行…")
            testTask = Task { @MainActor in
                do {
                    let out = try await PluginRunner.run(plugin, payload: sample, inputs: inputs, prompt: prompt, host: host)
                    let ms = Int(Date().timeIntervalSince(startedAt) * 1000)
                    var body = out.text.isEmpty ? L("(no output)", "（无输出）") : out.text
                    if !links.value.isEmpty { body += "\n\n" + L("Would open:", "将打开的网页：") + links.value }
                    testOutputImage = out.image.flatMap(NSImage.init(data:))
                    testOutputMessage = L("Succeeded in \(ms) ms (\(plugin.outputHandling.shortLabel)):\n\(body)", "运行成功，耗时 \(ms) ms（\(plugin.outputHandling.shortLabel)）：\n\(body)") + note
                } catch is CancellationError {
                    testOutputMessage = L("Stopped", "已停止")
                } catch {
                    testOutputMessage = L("Failed: \(error.localizedDescription)", "运行失败：\(error.localizedDescription)")
                }
                // This text is shown, and copied for an AI.
                for case let secret? in plugin.options.filter({ $0.kind == .secret }).map({ inputs.options[$0.key] }) where secret.count > 3 {
                    testOutputMessage = testOutputMessage.replacingOccurrences(of: secret, with: "•••")
                }
                testTask = nil
            }
        } catch {
            testOutputMessage = error.localizedDescription
        }
    }

    /// Without a sandbox a test can do as much harm as the installed plugin, and nobody has approved this source yet.
    private func confirmUnsandboxedTest(of plugin: PluginDefinition) -> Bool {
        guard plugin.hasFullAccess, !isInstalled(plugin) else { return true }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L("Run \"\(plugin.name)\" without a sandbox?", "不使用沙盒运行「\(plugin.name)」？")
        alert.informativeText = L("This plugin asks for full access. The test can read and change your files and control other apps. Read the source first.", "该插件要求完全访问。测试时可读写你的文件并控制其他 App，请先阅读源码。")
        alert.addButton(withTitle: L("Cancel", "取消"))
        alert.addButton(withTitle: L("Run", "运行"))
        return alert.runModal() == .alertSecondButtonReturn
    }

    private func reviewAndSavePlugin() {
        do {
            let plugin = try PluginParser.parse(editorCode)
            // Always through the mandatory full-source confirmation window (AGENTS.md rule 5).
            PluginReviewWindowController.shared.presentReview(
                for: plugin,
                source: .workshop,
                isOwnEdit: session.editingPluginID == plugin.id,
                onApproved: {
                    let store = PluginStore.shared
                    if !draftOptions.isEmpty { try? store.saveOptions(store.inputs(for: plugin).options.merging(draftOptions) { $1 }, for: plugin) }
                    onDismiss()
                }
            )
        } catch {
            showPlayground = true
            testOutputMessage = L("Cannot save: \(error.localizedDescription)", "无法保存：\(error.localizedDescription)")
        }
    }
}
