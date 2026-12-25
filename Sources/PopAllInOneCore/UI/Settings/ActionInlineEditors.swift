import SwiftUI

// Inline editors that open under the「AI 动作」and「收藏」rows of 动作栏. They bind to the same settings as the
// 服务商 tab, so either place shows the same state; adding services and keys stays there, one link away.

/// The default a row's chip shows: the AI route the capsule would use now, or the 收藏 target.
@MainActor
enum ActionEditorSummary {
    static let probePayload = CapturePayload(source: .mouseSelection, text: "PopAllInOne", anchorRectOnScreen: .zero, screenFrame: .zero)

    static func aiRoutes() -> [AIRouteMenuItem] {
        AppCoordinator.shared.buildAIRouteMenuItems(for: probePayload)
    }

    static func shortName(of route: AIRouteMenuItem, settings: AppSettings) -> String {
        guard route.id.hasPrefix("route.api.") else { return route.title }
        let id = String(route.id.dropFirst("route.api.".count))
        return settings.apiProviders.first { $0.id == id }?.displayName ?? route.title
    }

    static func text(for actionID: String, settings: AppSettings) -> String {
        if actionID == "builtin.ask_ai" {
            return settings.defaultAIRoute(in: aiRoutes()).map { shortName(of: $0, settings: settings) } ?? L("Not Set", "未设置")
        }
        return settings.activeNoteTarget.displayName
    }
}

/// One line of an editor list: icon, name, optional detail, then a trailing control or status.
private struct EditorLine<Trailing: View>: View {
    @Environment(\.colorScheme) private var scheme
    let icon: String
    let title: String
    var detail: String?
    var isDefault = false
    var dimmed = false
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        let palette = PopPalette(colorScheme: scheme)
        HStack(spacing: 10) {
            PopIconView(icon, size: 13, color: dimmed ? palette.mutedText : palette.secondaryText)
                .frame(width: 18)
            Text(title)
                .font(.system(size: 13))
                .foregroundStyle(dimmed ? palette.mutedText : palette.primaryText)
                .lineLimit(1)
            if let detail, !detail.isEmpty {
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(palette.mutedText)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            if isDefault {
                PopStatusPill(L("Default", "默认"), tone: .accent)
            }
            Spacer(minLength: 8)
            trailing()
        }
        .frame(minHeight: 28)
    }
}

private struct EditorGroupLabel: View {
    @Environment(\.colorScheme) private var scheme
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(PopPalette(colorScheme: scheme).mutedText)
            .padding(.top, 6)
            .padding(.bottom, 2)
    }
}

/// Footer shared by both editors: what lives elsewhere, and the link there.
private struct EditorFooter: View {
    @Environment(\.colorScheme) private var scheme
    let note: String
    let link: String
    let subTab: ServiceProvidersSettingsTab.SubTab

    var body: some View {
        HStack(spacing: 8) {
            Text(note)
                .font(.system(size: 11))
                .foregroundStyle(PopPalette(colorScheme: scheme).mutedText)
            Spacer(minLength: 8)
            Button(link) {
                SettingsWindowController.shared.open(tab: SettingsWindowController.providersTab, providerSubTab: subTab)
            }
            .buttonStyle(PopInlineButtonStyle(tint: .popAccent))
            .font(.system(size: 12, weight: .medium))
        }
    }
}

private struct EditorHeaderRow<Control: View>: View {
    @Environment(\.colorScheme) private var scheme
    let title: String
    var detail: String?
    @ViewBuilder let control: () -> Control

    var body: some View {
        let palette = PopPalette(colorScheme: scheme)
        HStack(spacing: 10) {
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(palette.primaryText)
            if let detail {
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(palette.mutedText)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            control()
        }
    }
}

// MARK: - AI Actions

struct AIActionEditor: View {
    @Environment(\.colorScheme) private var scheme
    @ObservedObject var settings: AppSettings
    @State private var pane: Pane = .services
    @State private var openPromptID: String?

    enum Pane: CaseIterable {
        case services, prompts
        var title: String { self == .services ? L("Available Services", "可用服务") : L("Prompts", "提示词") }
    }

    var body: some View {
        let routes = ActionEditorSummary.aiRoutes()
        let defaultID = settings.defaultAIRoute(in: routes)?.id
        VStack(alignment: .leading, spacing: 12) {
            EditorHeaderRow(title: L("Default Channel", "默认发送到")) {
                if routes.isEmpty {
                    PopStatusPill(L("No services available yet", "还没有可用的服务"), tone: .warning)
                } else {
                    PopMenuPicker(
                        selection: Binding(get: { defaultID ?? "" }, set: { settings.setDefaultAIRoute($0) }),
                        options: routes.map(\.id),
                        width: 220
                    ) { id in routes.first { $0.id == id }.map { ActionEditorSummary.shortName(of: $0, settings: settings) } ?? id }
                }
            }

            PopSegmentedPicker(selection: $pane, options: Pane.allCases, title: \.title)

            switch pane {
            case .services:
                services(available: Set(routes.map(\.id)), defaultID: defaultID)
                EditorFooter(
                    note: L("Enabled services appear in the AI button's hover menu", "打开的服务出现在 AI 按钮的悬停菜单里"),
                    link: L("Add Services or Keys…", "添加服务或密钥…"),
                    subTab: .ai
                )
            case .prompts:
                prompts
                EditorFooter(
                    note: L("{{input}} is the selected content, {{language}} your language", "{{input}} 代表选中的内容，{{language}} 代表你的语言"),
                    link: L("More AI Settings…", "更多 AI 设置…"),
                    subTab: .ai
                )
            }
        }
    }

    // MARK: Services

    @ViewBuilder
    private func services(available: Set<String>, defaultID: String?) -> some View {
        let desktopTargets = DesktopAppAIRunner.discoverTargets(customTargets: settings.customDesktopAITargets)
        VStack(alignment: .leading, spacing: 2) {
            if !settings.cliConfigs.isEmpty {
                EditorGroupLabel(L("CLI Tools", "命令行"))
                ForEach(settings.cliConfigs, id: \.id) { cli in
                    let routeID = "route.cli.\(cli.id)"
                    EditorLine(
                        icon: "terminal",
                        title: cli.name,
                        detail: cli.executableNameOrPath,
                        isDefault: routeID == defaultID,
                        dimmed: !cli.isEnabled
                    ) {
                        if cli.isEnabled && !available.contains(routeID) {
                            PopStatusPill(L("Not Found", "未检测到"), tone: .neutral)
                        }
                        Toggle(cli.name, isOn: Binding(
                            get: { settings.cliConfigs.first { $0.id == cli.id }?.isEnabled ?? false },
                            set: { on in
                                guard let index = settings.cliConfigs.firstIndex(where: { $0.id == cli.id }) else { return }
                                if on && settings.cliConfigs[index].kind == .custom {
                                    if confirmEnableCustomCLI(settings.cliConfigs[index]) {
                                        settings.cliConfigs[index].isEnabled = true
                                    }
                                } else {
                                    settings.cliConfigs[index].isEnabled = on
                                }
                            }
                        ))
                        .labelsHidden()
                        .toggleStyle(PopSwitchToggleStyle())
                        .controlSize(.mini)
                    }
                }
            }

            if !settings.apiProviders.isEmpty {
                EditorGroupLabel("API")
                ForEach(settings.apiProviders, id: \.id) { api in
                    let routeID = "route.api.\(api.id)"
                    let ready = available.contains(routeID)
                    let isRebindNeeded = !ready && api.requiresAPIKey && KeychainStore.boundHostMismatch(for: api.id, destination: api.baseURL) != nil
                    let statusText: String = {
                        if ready { return L("Ready", "已就绪") }
                        if isRebindNeeded { return L("Re-save Key", "密钥需重存") }
                        return L("Needs Setup", "待配置")
                    }()
                    EditorLine(icon: "bolt.horizontal.circle", title: api.displayName, detail: api.model, isDefault: routeID == defaultID, dimmed: !ready) {
                        PopStatusPill(statusText, tone: ready ? .success : (isRebindNeeded ? .warning : .neutral))
                    }
                }
            }

            let plugins = PluginStore.shared.plugins.filter(\.providesAI)
            if !plugins.isEmpty {
                EditorGroupLabel(L("Plugins", "插件"))
                ForEach(plugins) { plugin in
                    EditorLine(icon: "puzzle", title: plugin.name, detail: plugin.programName, isDefault: AIRouteMenuItem.pluginPrefix + plugin.id == defaultID) { EmptyView() }
                }
            }

            if !desktopTargets.isEmpty {
                EditorGroupLabel(L("Desktop Apps", "桌面客户端"))
                ForEach(desktopTargets) { target in
                    let isCustom = settings.customDesktopAITargets.contains { $0.id == target.id }
                    let isOn = isCustom || settings.enabledDesktopAIAppBundleIDs.contains(target.bundleID)
                    EditorLine(
                        icon: "arrow.up.forward.app",
                        title: target.name,
                        detail: target.isInstalledLocally || target.name.contains("网页") || target.name.localizedCaseInsensitiveContains("web") ? nil : L("Web", "网页"),
                        isDefault: "route.app.\(target.id)" == defaultID,
                        dimmed: !isOn
                    ) {
                        if isCustom {
                            PopStatusPill(L("Custom", "自定义"), tone: .neutral)
                        } else {
                            Toggle(target.name, isOn: Binding(
                                get: { settings.enabledDesktopAIAppBundleIDs.contains(target.bundleID) },
                                set: { on in
                                    if on { settings.enabledDesktopAIAppBundleIDs.insert(target.bundleID) }
                                    else { settings.enabledDesktopAIAppBundleIDs.remove(target.bundleID) }
                                }
                            ))
                            .labelsHidden()
                            .toggleStyle(PopSwitchToggleStyle())
                            .controlSize(.mini)
                        }
                    }
                }
            }
        }
    }

    // MARK: Prompts

    private var prompts: some View {
        let builtinIDs = Set(CustomPromptAction.builtinAIOperations.map(\.id))
        let custom = settings.promptActions.filter { !builtinIDs.contains($0.id) }
        return VStack(alignment: .leading, spacing: 2) {
            ForEach(situationGroups, id: \.title) { group in
                EditorGroupLabel(group.title)
                ForEach(group.items, id: \.shipped.id) { item in
                    promptLine(id: item.shipped.id, shipped: item.shipped, when: item.when)
                }
            }
            EditorGroupLabel(L("Custom · Also listed in Action Bar above", "自定义 · 也会出现在上面的动作列表"))
            ForEach(custom, id: \.id) { prompt in
                promptLine(id: prompt.id, shipped: nil, when: nil)
            }
            Button {
                let prompt = CustomPromptAction(
                    title: L("New Prompt", "新提示词"),
                    symbolName: "sparkles",
                    supportedKinds: [.text],
                    promptTemplate: "{{input}}",
                    pinToPrimaryBar: false
                )
                settings.promptActions.append(prompt)
                openPromptID = prompt.id
            } label: {
                Label(L("New Prompt", "新建提示词"), systemImage: "plus")
                    .font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(PopInlineButtonStyle(tint: .popAccent))
            .padding(.top, 4)
        }
    }

    /// The shipped operations by situation; any the table misses land under 手动选用.
    private var situationGroups: [(title: String, items: [(shipped: CustomPromptAction, when: String?)])] {
        let shipped = CustomPromptAction.builtinAIOperations
        var groups = AIOperationMenu.situationGroups.map { group in
            (title: group.title, items: group.items.compactMap { item in shipped.first { $0.id == item.id }.map { (shipped: $0, when: item.when) } })
        }
        let listed = Set(AIOperationMenu.situationGroups.flatMap { $0.items.map(\.id) })
        let rest = shipped.filter { !listed.contains($0.id) }.map { (shipped: $0, when: String?.none) }
        if !rest.isEmpty, !groups.isEmpty { groups[groups.count - 1].items += rest }
        return groups
    }

    /// The prompt as it runs now: the user's own entry, else the shipped one with its edited template.
    private func effective(_ id: String) -> CustomPromptAction? {
        AIOperationMenu.prompt(id: id, userPrompts: settings.promptActions, overrides: settings.aiPromptOverrides)
    }

    @ViewBuilder
    private func promptLine(id: String, shipped: CustomPromptAction?, when: String?) -> some View {
        let palette = PopPalette(colorScheme: scheme)
        if let prompt = effective(id) {
            let isOpen = openPromptID == id
            let isEdited = shipped.map { prompt.promptTemplate != $0.promptTemplate } ?? false
            Button {
                openPromptID = isOpen ? nil : id
            } label: {
                EditorLine(icon: prompt.symbolName, title: prompt.displayTitle, detail: when) {
                    if isEdited {
                        PopStatusPill(L("Modified", "已修改"), tone: .accent)
                    }
                    Image(systemName: isOpen ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(palette.mutedText)
                        .frame(width: 16)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(isOpen ? L("Collapse Prompt", "收起提示词") : L("Edit Prompt", "编辑提示词"))

            if isOpen {
                VStack(alignment: .leading, spacing: 8) {
                    if shipped == nil {
                        TextField(L("Name", "名称"), text: titleBinding(id))
                            .textFieldStyle(.pop)
                            .font(.system(size: 13))
                    }
                    TextField(L("Prompt Template", "提示词"), text: templateBinding(id, shipped: shipped), axis: .vertical)
                        .textFieldStyle(.pop)
                        .font(.system(size: 12))
                        .lineLimit(3...10)
                    HStack {
                        Spacer()
                        if let shipped, isEdited {
                            Button(L("Reset to Default", "恢复默认")) { restore(shipped) }
                                .buttonStyle(PopInlineButtonStyle(tint: .popAccent))
                                .font(.system(size: 12))
                        }
                        if shipped == nil {
                            Button(L("Delete", "删除"), role: .destructive) {
                                settings.promptActions.removeAll { $0.id == id }
                                openPromptID = nil
                            }
                            .buttonStyle(PopInlineButtonStyle(tint: .red))
                            .font(.system(size: 12))
                        }
                    }
                }
                .padding(.leading, 28)
                .padding(.bottom, 8)
            }
        }
    }

    private func titleBinding(_ id: String) -> Binding<String> {
        Binding(
            get: { settings.promptActions.first { $0.id == id }?.title ?? "" },
            set: { title in
                if let index = settings.promptActions.firstIndex(where: { $0.id == id }) {
                    settings.promptActions[index].title = title
                }
            }
        )
    }

    /// Edits land where the prompt lives: the user's own entry (the three shipped as capsule buttons), else an override.
    private func templateBinding(_ id: String, shipped: CustomPromptAction?) -> Binding<String> {
        Binding(
            get: { effective(id)?.promptTemplate ?? "" },
            set: { template in
                if let index = settings.promptActions.firstIndex(where: { $0.id == id }) {
                    settings.promptActions[index].promptTemplate = template
                } else if let shipped {
                    settings.aiPromptOverrides[id] = template == shipped.promptTemplate ? nil : template
                }
            }
        )
    }

    private func restore(_ shipped: CustomPromptAction) {
        if let index = settings.promptActions.firstIndex(where: { $0.id == shipped.id }) {
            settings.promptActions[index].promptTemplate = shipped.promptTemplate
        }
        settings.aiPromptOverrides[shipped.id] = nil
    }
}

// MARK: - 收藏

struct NoteActionEditor: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        let enabled = settings.enabledNoteTargets
        let defaultID = settings.activeNoteTarget.id
        VStack(alignment: .leading, spacing: 12) {
            EditorHeaderRow(title: L("Default Note App", "默认收藏到")) {
                PopMenuPicker(
                    selection: Binding(get: { defaultID }, set: { settings.activeNoteTargetID = $0 }),
                    options: enabled.map(\.id),
                    width: 220
                ) { id in enabled.first { $0.id == id }?.displayName ?? id }
            }

            VStack(alignment: .leading, spacing: 2) {
                EditorGroupLabel(L("Enabled Note Apps · Hover Save to Note to pick another", "启用的笔记工具 · 悬停在「收藏」上可临时换用"))
                ForEach(settings.noteTargets, id: \.id) { target in
                    let isLastEnabled = target.isEnabled && settings.noteTargets.filter(\.isEnabled).count == 1
                    EditorLine(
                        icon: target.kind.symbolName,
                        title: target.displayName,
                        isDefault: target.id == defaultID,
                        dimmed: !target.isEnabled
                    ) {
                        if target.needsSetup {
                            PopStatusPill(target.statusLabel, tone: target.setupTone)
                        }
                        Toggle(target.displayName, isOn: Binding(
                            get: { settings.noteTargets.first { $0.id == target.id }?.isEnabled ?? false },
                            set: { on in
                                if let index = settings.noteTargets.firstIndex(where: { $0.id == target.id }) {
                                    settings.noteTargets[index].isEnabled = on
                                }
                            }
                        ))
                        .labelsHidden()
                        .toggleStyle(PopSwitchToggleStyle())
                        .controlSize(.mini)
                        .disabled(isLastEnabled)
                        .help(isLastEnabled ? L("Keep at least one note app enabled", "至少保留一个笔记工具") : "")
                    }
                }
            }

            EditorHeaderRow(title: L("Include Source Metadata", "附带来源"), detail: L("Webpage title & URL, source app, and timestamp", "网页标题与链接、App 和时间")) {
                Toggle(L("Include Source Metadata", "附带来源"), isOn: $settings.includeSourceMetadataInNotes)
                    .labelsHidden()
                    .toggleStyle(PopSwitchToggleStyle())
                    .controlSize(.mini)
            }

            EditorFooter(
                note: L("Selected passages save the excerpt; selecting a single URL clips the full article", "选中段落存原文；单独选中一个网址时存整页正文"),
                link: L("Note App Settings…", "笔记工具设置…"),
                subTab: .notes
            )
        }
    }
}
