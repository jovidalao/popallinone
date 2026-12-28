import SwiftUI
import KubaiIcons

// What opens under a row of 动作栏: every action can change its icon, folder and place; prompts, folders, plugins and
// the actions with a service of their own add what else belongs to them.

// MARK: - Icons to pick from

/// Only line icons of the built-in set are offered, so a picked icon always matches the rest of the bar.
enum IconCatalog {
    struct Entry: Sendable {
        let name: String
        let category: String
        /// Lowercase name, search words and category, in both languages.
        let words: String
    }

    /// Also listed in the plugin guides (a test keeps them the same).
    static let suggested = """
    search globe sparkles bot brain terminal code braces file-text image languages pencil wand quote link mail calendar clock \
    calculator ruler palette map-pin phone music mic video book-open bookmark clipboard-list download send share database server \
    cpu key lock shield-check zap package puzzle lightbulb star heart circle-check trash
    """.split(separator: " ").map(String.init)

    /// Reads the whole set once, off the main thread.
    static let all = Task.detached(priority: .userInitiated) { KubaiLineInfo.all().map(entry) }

    static func entry(_ info: KubaiLineInfo) -> Entry {
        let english = Set(info.name.split(separator: "-").map(String.init) + info.tags.map { $0.lowercased() })
        let chinese = chineseWords.filter { !english.isDisjoint(with: $0.value) }.keys.sorted()
        let category = categories.first { $0.id == info.category }
        return Entry(name: info.name, category: info.category, words: ([info.name] + info.tags + chinese + [info.category, category?.zh ?? ""]).joined(separator: " ").lowercased())
    }

    /// Best first: the name itself, names that begin with the query, the rest.
    static func search(_ query: String, category: String, in entries: [Entry]) -> [String] {
        let terms = query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        guard !terms.isEmpty || !category.isEmpty else { return suggested }
        let whole = terms.joined(separator: "-")
        func rank(_ name: String) -> Int { name == whole ? 0 : !whole.isEmpty && name.hasPrefix(whole) ? 1 : 2 }
        return entries
            .filter { entry in (category.isEmpty || entry.category == category) && terms.allSatisfy(entry.words.contains) }
            .enumerated()
            .sorted { (rank($0.element.name), $0.offset) < (rank($1.element.name), $1.offset) }
            .map(\.element.name)
    }

    static let categories: [(id: String, en: String, zh: String)] = [
        ("interface", "Interface", "界面"), ("text", "Text", "文字"), ("files", "Files", "文件"), ("communication", "Communication", "沟通"),
        ("development", "Development", "开发"), ("media", "Media", "媒体"), ("arrows", "Arrows", "箭头"), ("layout", "Layout", "布局"),
        ("tools", "Tools", "工具"), ("time", "Time", "时间"), ("security", "Security", "安全"), ("people", "People", "人物"),
        ("devices", "Devices", "设备"), ("commerce", "Shopping & Money", "购物与金钱"), ("charts", "Charts", "图表"), ("education", "Education", "教育"),
        ("science", "Science", "科学"), ("home", "Home", "家居"), ("travel", "Travel", "旅行"), ("transport", "Transport", "交通"),
        ("weather", "Weather", "天气"), ("nature", "Nature", "自然"), ("food", "Food", "食物"), ("health", "Health", "健康"),
        ("sports", "Sports", "运动"), ("shapes", "Shapes", "形状")
    ]

    /// The set has English search words only. Enough Chinese for what a button on the bar may do; the categories cover the rest.
    private static let chineseWords: [String: Set<String>] = [
        "翻译 语言": ["languages", "translate"], "搜索 查找": ["search", "find"], "发送": ["send"], "分享": ["share"], "复制": ["copy", "duplicate"],
        "剪切 剪刀": ["scissors"], "粘贴 剪贴板": ["clipboard", "paste"], "保存": ["save"], "收藏 书签": ["bookmark"], "下载": ["download"], "上传": ["upload"],
        "删除 垃圾桶": ["trash", "delete"], "编辑 铅笔 写": ["pencil", "pen", "edit"], "笔记 便签": ["note", "sticky", "notebook"], "文档": ["document"],
        "文件夹": ["folder"], "图片 照片": ["image", "photo"], "相机 截图": ["camera", "screenshot"], "视频": ["video"], "音乐": ["music"],
        "声音 朗读": ["volume", "speaker"], "麦克风 语音": ["mic", "microphone"], "链接": ["link"], "网页 地球 网络": ["globe", "web", "network"],
        "邮件": ["mail", "email"], "电话": ["phone", "call"], "聊天 消息 对话": ["message", "chat"], "机器人 人工智能": ["bot", "robot", "ai"],
        "魔法 闪光": ["sparkles", "wand", "magic"], "大脑 思考": ["brain"], "灯泡 想法": ["lightbulb", "idea"], "代码": ["code"], "终端 命令行": ["terminal"],
        "数据库": ["database"], "服务器": ["server"], "日历 日期": ["calendar"], "时钟 时间": ["clock"], "闹钟 提醒": ["alarm", "reminder", "bell"],
        "计算器": ["calculator"], "尺子 测量": ["ruler", "measure"], "颜色 调色板": ["palette", "color"], "地图 位置": ["map", "location"], "书 阅读": ["book", "read"],
        "词典": ["dictionary"], "引用": ["quote"], "列表": ["list"], "待办 任务": ["todo", "task", "checklist"], "表格": ["table", "spreadsheet"], "图表": ["chart"],
        "钥匙 密钥": ["key"], "锁": ["lock"], "盾牌": ["shield"], "闪电": ["zap", "lightning"], "包裹 快递": ["package", "parcel"], "插件 拼图": ["puzzle", "plugin"],
        "星星": ["star"], "爱心 喜欢": ["heart"], "对勾 完成": ["check", "done"], "设置": ["settings"], "打印": ["printer"], "二维码": ["qr"], "眼睛 查看": ["eye"],
        "用户": ["user"], "购物": ["cart", "shopping"], "钱": ["money"], "飞机": ["plane", "airplane"], "火箭": ["rocket"], "火": ["flame", "fire"], "礼物": ["gift"],
        "旗": ["flag"], "图钉 固定": ["pin"], "刷新": ["refresh"], "撤销": ["undo"], "替换": ["replace"], "放大": ["zoom", "maximize"], "缩小": ["shrink", "minimize"], "裁剪": ["crop"]
    ]
}

extension AppSettings {
    /// A prompt or a folder keeps the icon in its own entry, so its other lists show it too. Nil goes back to the original one.
    func setIcon(_ name: String?, for actionID: String) {
        if let i = actionFolders.firstIndex(where: { $0.id == actionID }) {
            actionFolders[i].symbol = name ?? "folder"
        } else if let i = promptActions.firstIndex(where: { $0.id == actionID }) {
            promptActions[i].symbolName = name ?? Self.originalPromptSymbol(actionID)
        } else {
            actionIcons[actionID] = name.map { "kubai:\($0)" }
        }
    }

    func hasPickedIcon(for actionID: String) -> Bool {
        if let folder = actionFolders.first(where: { $0.id == actionID }) { return folder.symbol != "folder" }
        if let prompt = promptActions.first(where: { $0.id == actionID }) { return prompt.symbolName != Self.originalPromptSymbol(actionID) }
        return actionIcons[actionID] != nil
    }

    private static func originalPromptSymbol(_ id: String) -> String {
        (CustomPromptAction.defaultPrompts + CustomPromptAction.builtinAIOperations).first { $0.id == id }?.symbolName ?? "sparkles"
    }
}

struct ActionIconPicker: View {
    @Environment(\.colorScheme) private var scheme
    let selected: String?
    let onPick: (String) -> Void
    /// Nil while the action has its original icon.
    let onReset: (() -> Void)?
    @State private var query = ""
    @State private var category = ""
    @State private var entries: [IconCatalog.Entry] = []

    var body: some View {
        let palette = PopPalette(colorScheme: scheme)
        let names = IconCatalog.search(query, category: category, in: entries)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                TextField(L("Search Icons", "搜索图标"), text: $query)
                    .textFieldStyle(.pop)
                    .font(.system(size: 13))
                PopMenuPicker(selection: $category, options: [""] + IconCatalog.categories.map(\.id), width: 128) { id in
                    IconCatalog.categories.first { $0.id == id }.map { L($0.en, $0.zh) } ?? (query.isEmpty ? L("Suggested", "推荐") : L("All", "全部"))
                }
            }
            ScrollView {
                if names.isEmpty {
                    Text(L("No icons found", "没有找到图标"))
                        .font(.system(size: 12))
                        .foregroundStyle(palette.mutedText)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 80)
                }
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(34), spacing: 4), count: 9), spacing: 4) {
                    ForEach(names, id: \.self) { name in
                        let shape = RoundedRectangle(cornerRadius: PopRadius.xs, style: .continuous)
                        Button { onPick(name) } label: {
                            PopIconView(name, size: 17, color: palette.primaryText, bold: true)
                                .frame(width: 34, height: 34)
                                .background(shape.fill(name == selected ? Color.accentColor.opacity(0.2) : .clear))
                        }
                        .buttonStyle(PopTactileButtonStyle(hoverShape: AnyShape(shape)))
                        .help(name)
                        .accessibilityLabel(name.replacingOccurrences(of: "-", with: " "))
                        .accessibilityAddTraits(name == selected ? .isSelected : [])
                    }
                }
            }
            .frame(height: 228)
            if let onReset {
                Button(L("Use Original Icon", "恢复原图标"), action: onReset)
                    .buttonStyle(PopInlineButtonStyle(tint: .popAccent))
                    .font(.system(size: 12, weight: .medium))
            }
        }
        .padding(14)
        .frame(width: 370)
        .task { entries = await IconCatalog.all.value }
    }
}

/// The icon of an action; a click opens the picker. Changes show in the preview at once, so the picker stays open.
struct ActionIconButton: View {
    @Environment(\.colorScheme) private var scheme
    let item: ActionDescriptor
    @ObservedObject var settings: AppSettings
    var isDimmed = false
    var showsLabel = false
    @State private var isPicking = false

    var body: some View {
        let palette = PopPalette(colorScheme: scheme)
        let picker = Button { isPicking = true } label: {
            HStack(spacing: 6) {
                PopActionIconView(item.drawnIcon, size: showsLabel ? 14 : 15, color: isDimmed ? palette.mutedText : palette.primaryText)
                if showsLabel { Text(L("Change…", "更换…")) }
            }
            .frame(minWidth: showsLabel ? nil : 28, minHeight: showsLabel ? nil : 28)
            .contentShape(Rectangle())
        }
        .help(L("Change Icon", "更换图标"))
        .accessibilityLabel(L("Change the icon of \(item.title)", "更换「\(item.title)」的图标"))
        .popover(isPresented: $isPicking, arrowEdge: .bottom) {
            ActionIconPicker(
                selected: item.drawnIcon.lineName,
                onPick: { settings.setIcon($0, for: item.id) },
                onReset: settings.hasPickedIcon(for: item.id) ? { settings.setIcon(nil, for: item.id) } : nil
            )
        }
        if showsLabel {
            picker.buttonStyle(PopSecondaryButtonStyle()).controlSize(.small)
        } else {
            picker
                .buttonStyle(PopTactileButtonStyle())
                .background(palette.elevatedSurface, in: RoundedRectangle(cornerRadius: PopRadius.xs, style: .continuous))
        }
    }
}

// MARK: - Editor

struct ActionItemEditor: View {
    @Environment(\.colorScheme) private var scheme
    let item: ActionDescriptor
    @ObservedObject var settings: AppSettings
    /// Everything that can be put into a folder.
    let allActions: [ActionDescriptor]
    let canMoveUp: Bool
    let canMoveDown: Bool
    let onMove: (Int) -> Void

    static let noFolder = ""

    var body: some View {
        let palette = PopPalette(colorScheme: scheme)
        let isPrompt = settings.promptActions.contains { $0.id == item.id }
        VStack(alignment: .leading, spacing: 12) {
            if let note { Text(note).font(.system(size: 11)).foregroundStyle(palette.mutedText).fixedSize(horizontal: false, vertical: true) }

            if isPrompt || item.category == .folder {
                EditorHeaderRow(title: L("Name", "名称")) {
                    TextField(L("Name", "名称"), text: isPrompt ? promptTitle : folderTitle)
                        .textFieldStyle(.pop)
                        .font(.system(size: 13))
                        .frame(width: 220)
                }
            }

            EditorHeaderRow(title: L("Icon", "图标")) {
                if settings.hasPickedIcon(for: item.id) {
                    Button(L("Use Original Icon", "恢复原图标")) { settings.setIcon(nil, for: item.id) }
                        .buttonStyle(PopInlineButtonStyle(tint: .popAccent))
                        .font(.system(size: 12))
                }
                ActionIconButton(item: item, settings: settings, showsLabel: true)
            }

            if item.category != .folder, !settings.actionFolders.isEmpty {
                EditorHeaderRow(title: L("Folder", "文件夹")) {
                    PopMenuPicker(selection: folder, options: [Self.noFolder] + settings.actionFolders.map(\.id), width: 220) { id in
                        settings.actionFolders.first { $0.id == id }?.title ?? L("None", "不放入文件夹")
                    }
                }
            }

            EditorHeaderRow(title: L("Order", "顺序")) {
                Button(L("Move Up", "上移")) { onMove(-1) }.disabled(!canMoveUp)
                    .buttonStyle(PopSecondaryButtonStyle()).controlSize(.small)
                Button(L("Move Down", "下移")) { onMove(1) }.disabled(!canMoveDown)
                    .buttonStyle(PopSecondaryButtonStyle()).controlSize(.small)
            }

            details(isPrompt: isPrompt, palette: palette)
        }
    }

    private var note: String? {
        if item.requiresEditable { return L("Shown only when the selected text can be edited", "只在选中的文字可以编辑时出现") }
        if let plugin { return plugin.displaySubtitle }
        return item.id == "builtin.ask_ai" ? L("Always the last button on the Action Bar", "始终是动作栏上的最后一个按钮") : nil
    }

    private var plugin: PluginDefinition? { PluginStore.shared.plugins.first { $0.actionID == item.id } }

    @ViewBuilder
    private func details(isPrompt: Bool, palette: PopPalette) -> some View {
        let divider = Rectangle().fill(palette.subtleDivider).frame(height: 0.6)
        if item.id == "builtin.ask_ai" {
            divider
            AIActionEditor(settings: settings)
        } else if item.id == "builtin.save_to_note" {
            divider
            NoteActionEditor(settings: settings)
        } else if isPrompt {
            promptDetails(palette: palette)
        } else if item.category == .folder {
            divider
            folderDetails(palette: palette)
        } else if let plugin {
            HStack(spacing: 14) {
                Spacer()
                if !plugin.options.isEmpty {
                    Button(L("Options…", "选项…")) { PluginOptionsWindowController.shared.present(plugin) }
                }
                Button(L("Manage in Plugins…", "在「插件」中管理…")) { SettingsWindowController.shared.open(tab: SettingsWindowController.workshopTab) }
            }
            .buttonStyle(PopInlineButtonStyle(tint: .popAccent))
            .font(.system(size: 12, weight: .medium))
        } else if let service {
            EditorFooter(note: "", link: service.link, subTab: service.tab)
        }
    }

    private var service: (link: String, tab: ServiceProvidersSettingsTab.SubTab)? {
        switch item.id {
        case "builtin.translate", "builtin.translate_image": return (L("Translation Settings…", "翻译设置…"), .translation)
        case "builtin.search": return (L("Search Engine Settings…", "搜索引擎设置…"), .search)
        case "builtin.speak": return (L("Speech Settings…", "朗读设置…"), .tts)
        case "builtin.extract_ocr": return (L("OCR Settings…", "文字识别设置…"), .ocr)
        default: return nil
        }
    }

    // MARK: Prompt

    @ViewBuilder
    private func promptDetails(palette: PopPalette) -> some View {
        let shipped = CustomPromptAction.builtinAIOperations.first { $0.id == item.id }
        let template = prompt(\.promptTemplate, "")
        EditorHeaderRow(title: L("Show on Action Bar", "直接显示在动作栏"), detail: L("Off: always in •••", "关闭后始终收进 •••")) {
            Toggle(L("Show on Action Bar", "直接显示在动作栏"), isOn: prompt(\.pinToPrimaryBar, false))
                .labelsHidden()
                .toggleStyle(PopSwitchToggleStyle())
                .controlSize(.mini)
        }
        TextField(L("Prompt Template", "提示词"), text: template, axis: .vertical)
            .textFieldStyle(.pop)
            .font(.system(size: 12))
            .lineLimit(3...10)
        HStack(spacing: 14) {
            Text(L("{{input}} is the selected content, {{language}} your language", "{{input}} 代表选中的内容，{{language}} 代表你的语言"))
                .foregroundStyle(palette.mutedText)
                .font(.system(size: 11))
            Spacer(minLength: 8)
            if let shipped {
                if template.wrappedValue != shipped.promptTemplate {
                    Button(L("Reset to Default", "恢复默认")) { template.wrappedValue = shipped.promptTemplate }
                        .buttonStyle(PopInlineButtonStyle(tint: .popAccent))
                }
            } else {
                Button(L("Delete Prompt", "删除提示词"), role: .destructive) { settings.promptActions.removeAll { $0.id == item.id } }
                    .buttonStyle(PopInlineButtonStyle(tint: .red))
            }
        }
        .font(.system(size: 12))
    }

    private var promptTitle: Binding<String> {
        let title = prompt(\.title, "")
        return Binding(get: { settings.promptActions.first { $0.id == item.id }?.displayTitle ?? "" }, set: { title.wrappedValue = $0 })
    }

    private func prompt<T>(_ path: WritableKeyPath<CustomPromptAction, T>, _ fallback: T) -> Binding<T> {
        Binding(
            get: { settings.promptActions.first { $0.id == item.id }?[keyPath: path] ?? fallback },
            set: { value in
                if let i = settings.promptActions.firstIndex(where: { $0.id == item.id }) { settings.promptActions[i][keyPath: path] = value }
            }
        )
    }

    // MARK: Folder

    private var folderTitle: Binding<String> {
        Binding(
            get: { settings.actionFolders.first { $0.id == item.id }?.title ?? "" },
            set: { title in
                if let i = settings.actionFolders.firstIndex(where: { $0.id == item.id }) { settings.actionFolders[i].title = title }
            }
        )
    }

    private var folder: Binding<String> {
        Binding(
            get: { settings.actionFolders.first { $0.actionIDs.contains(item.id) }?.id ?? Self.noFolder },
            set: { settings.moveAction(item.id, toFolder: $0) }
        )
    }

    @ViewBuilder
    private func folderDetails(palette: PopPalette) -> some View {
        let ids = settings.actionFolders.first { $0.id == item.id }?.actionIDs ?? []
        let members = ids.compactMap { id in allActions.first { $0.id == id } }
        let others = allActions.filter { $0.category != .folder && $0.category != .aiMenu && !ids.contains($0.id) }
        VStack(alignment: .leading, spacing: 2) {
            if members.isEmpty {
                Text(L("Empty folders are not shown on the Action Bar", "空文件夹不会显示在动作栏"))
                    .font(.system(size: 11))
                    .foregroundStyle(palette.mutedText)
            }
            ForEach(members) { member in
                HStack(spacing: 10) {
                    PopActionIconView(member.drawnIcon, size: 13, color: palette.secondaryText).frame(width: 18)
                    Text(member.title).font(.system(size: 13)).foregroundStyle(palette.primaryText)
                    Spacer(minLength: 8)
                    Button(L("Take Out", "移出")) { settings.moveAction(member.id, toFolder: Self.noFolder) }
                        .buttonStyle(PopInlineButtonStyle(tint: .popAccent))
                        .font(.system(size: 12))
                        .accessibilityLabel(L("Take \(member.title) out of the folder", "把「\(member.title)」移出文件夹"))
                }
                .frame(minHeight: 28)
            }
        }
        HStack(spacing: 14) {
            Menu {
                ForEach(others) { other in Button(other.title) { settings.moveAction(other.id, toFolder: item.id) } }
            } label: {
                Label(L("Add Action", "添加动作"), kubai: "plus", size: 12, color: .popAccent)
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(PopInlineButtonStyle(tint: .popAccent))
            .fixedSize()
            Spacer()
            Button(L("Delete Folder (Keep Actions)", "删除文件夹（保留内部动作）"), role: .destructive) { settings.actionFolders.removeAll { $0.id == item.id } }
                .buttonStyle(PopInlineButtonStyle(tint: .red))
        }
        .font(.system(size: 12, weight: .medium))
    }
}

extension AppSettings {
    /// An action is in one folder at most; an unknown or empty ID takes it out.
    func moveAction(_ actionID: String, toFolder folderID: String) {
        var folders = actionFolders
        for i in folders.indices {
            folders[i].actionIDs.removeAll { $0 == actionID }
            if folders[i].id == folderID { folders[i].actionIDs.append(actionID) }
        }
        actionFolders = folders
    }
}
