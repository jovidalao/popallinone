import SwiftUI
import ServiceManagement
import AppKit
import Carbon
import UniformTypeIdentifiers

@MainActor
public final class SettingsWindowController: ObservableObject {
    public static let shared = SettingsWindowController()

    @Published public var selectedTab: Int = SettingsWindowController.generalTab
    @Published public var preloadedPluginDraft: String?
    @Published public var requestedProviderSubTab: ServiceProvidersSettingsTab.SubTab?

    private var window: NSWindow?
    private var closeObserver: NSObjectProtocol?

    public var isPointInsideWindow: ((CGPoint) -> Bool) {
        { [weak self] pt in
            self?.window?.isFrontmostHit(at: pt) ?? false
        }
    }

    public var windowID: CGWindowID? {
        guard let window, window.isVisible else { return nil }
        return CGWindowID(window.windowNumber)
    }

    // Stable deep-link IDs (popallinone://settings?tab=N)
    public nonisolated static let generalTab = 0
    public nonisolated static let actionsTab = 1
    public nonisolated static let providersTab = 2
    public nonisolated static let workshopTab = 3
    public nonisolated static let selectionTab = 4
    public nonisolated static let brushTab = 5
    public nonisolated static let historyTab = 6
    public nonisolated static let shortcutsTab = 7
    public nonisolated static let agentsTab = 8
    public nonisolated static let lastTab = 8

    private init() {}

    public func closeIfOpen() {
        window?.close()
    }

    /// Drops the whole SwiftUI tree on close. An ordered-out NSHostingController keeps observing
    /// AppSettings & co. and re-rendering in the background (CleanShot X 5.0.3 / Snapzy #849); reopening rebuilds it.
    private func releaseWindow() {
        if let closeObserver {
            NotificationCenter.default.removeObserver(closeObserver)
        }
        closeObserver = nil
        window?.contentViewController = nil
        window = nil
    }

    public func open(
        tab: Int = SettingsWindowController.generalTab,
        pluginDraft: String? = nil,
        providerSubTab: ServiceProvidersSettingsTab.SubTab? = nil
    ) {
        self.selectedTab = max(0, min(Self.lastTab, tab))
        if let pluginDraft {
            self.preloadedPluginDraft = pluginDraft
        }
        if let providerSubTab {
            self.requestedProviderSubTab = providerSubTab
        }

        if let window {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            return
        }

        let rootView = SettingsMainView(
            controller: self,
            settings: AppSettings.shared,
            permissions: PermissionManager.shared,
            pluginStore: PluginStore.shared,
            hotKeys: HotKeyManager.shared,
            coordinator: AppCoordinator.shared
        )

        // Frameless unified titlebar hosted via NSHostingController
        // Avoids the macOS 27 NavigationSplitView + List flipped-row rendering defect completely!
        let win = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 920, height: 660),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.title = "PopAllInOne"
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        // Empty compact toolbar: traffic lights move from (9, 9) jammed in the corner to (12, 13), flush with the
        // sidebar's 12pt column. Clicks in the 40pt title band still reach the SwiftUI content.
        win.toolbar = NSToolbar()
        win.toolbarStyle = .unifiedCompact
        win.isMovableByWindowBackground = true
        win.minSize = CGSize(width: 840, height: 580)
        win.contentViewController = NSHostingController(rootView: rootView)
        win.setContentSize(NSSize(width: 920, height: 660))
        win.center()
        win.isReleasedWhenClosed = false
        closeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: win,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.releaseWindow() }
        }
        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
        self.window = win
    }
}

extension NSWindow {
    /// Standard titled windows (Settings, onboarding, plugin review) need a Dock icon and ⌘Tab entry
    /// so they can be found again once buried behind other apps; panels and popovers must not flash one.
    public var keepsDockIconVisible: Bool {
        !(self is NSPanel) && styleMask.contains(.titled) && (isVisible || isMiniaturized)
    }

    /// True only when this window is the topmost one (across all apps) under `pt`.
    /// A plain frame check would swallow text selections in other apps covering a backgrounded Settings window.
    func isFrontmostHit(at pt: CGPoint) -> Bool {
        isVisible && NSMouseInRect(pt, frame, false)
            && NSWindow.windowNumber(at: pt, belowWindowWithWindowNumber: 0) == windowNumber
    }
}

// MARK: - Frameless Unified Sidebar Shell

internal struct SettingsMainView: View {
    @Environment(\.colorScheme) private var scheme
    @ObservedObject var controller: SettingsWindowController
    @ObservedObject var settings: AppSettings
    @ObservedObject var permissions: PermissionManager
    @ObservedObject var pluginStore: PluginStore
    @ObservedObject var hotKeys: HotKeyManager
    @ObservedObject var coordinator: AppCoordinator

    private struct SidebarItem: Identifiable {
        let index: Int
        let title: String
        let iconKey: String
        var id: Int { index }
    }

    // Grouped by user mental model: General / Core Features / Services & Extensibility.
    private var sidebarSections: [[SidebarItem]] {
        [
            [
                SidebarItem(index: SettingsWindowController.generalTab, title: L("General", "通用"), iconKey: "gearshape")
            ],
            [
                SidebarItem(index: SettingsWindowController.selectionTab, title: L("Selection", "划词"), iconKey: "mouse-pointer-click"),
                SidebarItem(index: SettingsWindowController.brushTab, title: L("Screen Brush", "屏幕画笔"), iconKey: "pen-tool"),
                SidebarItem(index: SettingsWindowController.actionsTab, title: L("Action Bar", "动作栏"), iconKey: "sliders"),
                SidebarItem(index: SettingsWindowController.shortcutsTab, title: L("Shortcuts", "快捷键"), iconKey: "keyboard")
            ],
            [
                SidebarItem(index: SettingsWindowController.providersTab, title: L("AI & Services", "AI 与服务"), iconKey: "providers"),
                SidebarItem(index: SettingsWindowController.historyTab, title: L("History", "历史记录"), iconKey: "history"),
                SidebarItem(index: SettingsWindowController.workshopTab, title: L("Plugins", "插件"), iconKey: "puzzle"),
                SidebarItem(index: SettingsWindowController.agentsTab, title: L("AI Agents", "AI 助手接入"), iconKey: "bot")
            ]
        ]
    }

    /// ⌘F settings search: every setting a user might hunt for, mapped to its authoritative tab.
    private var searchIndex: [(title: String, keywords: String, tab: Int, sub: ServiceProvidersSettingsTab.SubTab?)] {
        (AppUpdater.shared.isAvailable ? [(L("Updates", "软件更新"), "升级 新版本 update version", SettingsWindowController.generalTab, nil)] : []) + [
            (L("Launch at Login", "登录时自动启动"), "开机 自启 login startup", SettingsWindowController.generalTab, nil),
            (L("Language", "界面语言"), "language english chinese 中文 英文 语言 i18n locale", SettingsWindowController.generalTab, nil),
            (L("Floating Panel Theme", "悬浮窗主题"), "主题 外观 浅色 深色 跟随系统 theme appearance light dark system", SettingsWindowController.generalTab, nil),
            (L("System Permissions", "系统权限"), "辅助功能 系统与App保护覆盖 设备控制和数据访问 屏幕录制 录屏 accessibility system app protection override device control screen recording", SettingsWindowController.generalTab, nil),
            (L("iCloud Sync", "iCloud 同步"), "icloud sync 同步 云盘 多设备 AI 配置 API 密钥 服务商 动作栏 快捷键 划词 画笔 外观 插件 历史 密钥 口令 端到端", SettingsWindowController.generalTab, nil),
            (L("Configuration & Plugin Backup", "配置与插件备份"), "backup json export import 迁移 导入 导出", SettingsWindowController.generalTab, nil),
            (L("Selection Diagnostics", "取词诊断"), "耗时 捕获诊断 diagnostics latency debug 调试", SettingsWindowController.generalTab, nil),
            (L("Show Action Bar on Text Selection", "划选文字自动弹出动作栏"), "划词 动作栏 胶囊 popup selection action bar", SettingsWindowController.selectionTab, nil),
            (L("Double-Press ⌘C to Show Action Bar", "连按两次 ⌘C 弹出动作栏"), "copy double ⌘C 划词 动作栏", SettingsWindowController.selectionTab, nil),
            (L("Hold Key to Suppress Popup", "按住修饰键暂停弹出"), "suppress modifier hold 抑制 修饰键", SettingsWindowController.selectionTab, nil),
            (L("Per-App Rules", "按应用规则"), "黑名单 禁用 静音 app rules mute", SettingsWindowController.selectionTab, nil),
            (L("Read Selection via Simulated Copy (⌘C)", "兼容取词（模拟 ⌘C）"), "⌘C simulated copy fallback 模拟复制 兜底 划词", SettingsWindowController.selectionTab, nil),
            (L("Keep Replaced Text on Clipboard", "替换原文后保留剪贴板"), "paste clipboard replace 写回 剪贴板", SettingsWindowController.selectionTab, nil),
            (L("Auto-Copy Text After OCR", "涂抹取字后自动复制"), "画笔 涂抹 剪贴板 copy ocr brush", SettingsWindowController.brushTab, nil),
            (L("Default OCR Engine", "默认 OCR 识别引擎"), "画笔 文字识别 ocr engine vision", SettingsWindowController.brushTab, nil),
            (L("Screenshot Card Position", "截图卡片停靠位置"), "圈选 画圈 浮窗 screenshot image card anchor", SettingsWindowController.brushTab, nil),
            (L("Action Order & Fold Line", "动作排序与折叠线"), "按钮数 排序 动作栏 胶囊 order fold action bar", SettingsWindowController.actionsTab, nil),
            (L("Action Folders", "动作文件夹"), "folder group 分组 文件夹", SettingsWindowController.actionsTab, nil),
            (L("Word Count Badge", "字数统计徽标"), "word count badge 字数 词数", SettingsWindowController.actionsTab, nil),
            (L("Smart Content Detection", "智能内容识别"), "链接 JSON JWT 时间戳 语义识别 日期 日历 地址 地图 航班 快递 单位 换算 smart detection date address flight parcel unit", SettingsWindowController.actionsTab, nil),
            (L("Global Shortcuts", "全局快捷键"), "hotkey shortcut 唤醒画笔 键盘唤起 历史", SettingsWindowController.shortcutsTab, nil),
            (L("OCR Providers", "OCR 服务配置"), "文字识别 vision 百度 tesseract 多模态 ocr", SettingsWindowController.providersTab, .ocr),
            (L("Translation Engines", "翻译引擎"), "DeepL Google translate AI 翻译 互译 对比 compare", SettingsWindowController.providersTab, .translation),
            (L("Translation Languages", "翻译语言"), "first second target language 第一语言 第二语言 目标语言 互译 方向", SettingsWindowController.providersTab, .translation),
            (L("Search Engines", "搜索引擎"), "search google bing perplexity github youtube reddit x twitter 小红书 bilibili 百度 维基 学术 firecrawl tavily exa brave serper API", SettingsWindowController.providersTab, .search),
            (L("AI Connections", "AI 连接"), "API Key CLI Claude Codex OpenAI Gemini DeepSeek Ollama magpie 模型 Prompt 提示词 桌面 App", SettingsWindowController.providersTab, .ai),
            (L("Text-to-Speech", "朗读语音"), "TTS speech voice 发音 音色 语速 试听 OpenAI", SettingsWindowController.providersTab, .tts),
            (L("Notes Integration", "笔记同步"), "Obsidian Notion Apple Notes 备忘录 Logseq Bear Markdown 收藏 剪藏", SettingsWindowController.providersTab, .notes),
            (L("History & Retention", "历史记录与保留时长"), "history retention 历史记录 清除 菜单栏 状态栏 最近记录 备份 WAL", SettingsWindowController.historyTab, nil),
            (L("History Encryption", "历史记录加密"), "history encrypt 加密 AES 钥匙串 隐私 安全 截图加密", SettingsWindowController.historyTab, nil),
            (L("Plugins", "插件"), "plugin workshop 插件工坊 PopClip 扩展 paio 安装 导入 导出 开发文档 发布 权限 沙盒 脚本", SettingsWindowController.workshopTab, nil),
            (L("Allow Local AI Agents to Connect", "允许本机 AI 助手接入"), "agent MCP 外部 AI 接口 权限 隐私 数据 popagent 命令行 开放", SettingsWindowController.agentsTab, nil),
            (L("Connect AI Coding Agents", "一键接入 AI 编程助手"), "agent skill MCP Claude Code Codex Grok Antigravity Gemini Muse Cursor", SettingsWindowController.agentsTab, nil),
            (L("Add Instructions to AGENTS.md", "把用法写入项目 AGENTS.md"), "agent CLAUDE.md 规则 rules 项目", SettingsWindowController.agentsTab, nil)
        ]
    }

    @State private var searchQuery = ""
    /// Which capsule the Action Studio previews and lists: text selections or captured images.
    @State private var actionStudioKind: PayloadKind = .text
    @FocusState private var isSearchFocused: Bool

    private var searchResults: [(title: String, keywords: String, tab: Int, sub: ServiceProvidersSettingsTab.SubTab?)] {
        searchIndex.filter {
            ActionSearch.matches($0.title, query: searchQuery) || $0.keywords.localizedCaseInsensitiveContains(searchQuery)
        }
    }

    private func tabTitle(_ index: Int) -> String {
        sidebarSections.flatMap { $0 }.first { $0.index == index }?.title ?? ""
    }

    var body: some View {
        let _ = settings.appLanguage
        let palette = PopPalette(colorScheme: scheme)

        HStack(spacing: 0) {
            // Left Translucent Navigation Rail
            VStack(alignment: .leading, spacing: 4) {
                // Brand Mark below macOS traffic lights
                HStack(spacing: 9) {
                    PopAppIcon()
                    PopWordmark(size: 16)
                        .foregroundStyle(palette.primaryText)
                }
                .padding(.horizontal, 10)
                .padding(.top, 38)
                .padding(.bottom, 8)

                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(palette.mutedText)
                    TextField(L("Search Settings  ⌘F", "搜索设置  ⌘F"), text: $searchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .focused($isSearchFocused)
                        .onSubmit {
                            if let first = searchResults.first { openSearchResult(first) }
                        }
                    if !searchQuery.isEmpty {
                        Button {
                            searchQuery = ""
                        } label: {
                            PopIconView("circle-x", size: 13, color: palette.mutedText)
                        }
                        .buttonStyle(PopInlineButtonStyle(hInset: 4, vInset: 4))
                        .accessibilityLabel(L("Clear Search", "清除搜索"))
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: PopRadius.sm, style: .continuous))
                .padding(.bottom, 8)
                .background(
                    Button("") { isSearchFocused = true }
                        .keyboardShortcut("f", modifiers: .command)
                        .opacity(0)
                        .accessibilityHidden(true)
                )

                if searchQuery.isEmpty {
                    ForEach(Array(sidebarSections.enumerated()), id: \.offset) { sectionIdx, section in
                        if sectionIdx > 0 {
                            Rectangle()
                                .fill(palette.subtleDivider)
                                .frame(height: 0.6)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                        }
                        ForEach(section) { tab in
                            SidebarTabButton(
                                title: tab.title,
                                iconKey: tab.iconKey,
                                isSelected: controller.selectedTab == tab.index,
                                palette: palette
                            ) {
                                if tab.index == SettingsWindowController.providersTab && controller.selectedTab == tab.index {
                                    controller.requestedProviderSubTab = nil
                                }
                                controller.selectedTab = tab.index
                            }
                        }
                    }
                } else {
                    let results = searchResults
                    if results.isEmpty {
                        Text(L("No matching settings", "没有匹配的设置"))
                            .font(.system(size: 12))
                            .foregroundStyle(palette.mutedText)
                            .padding(.horizontal, 11)
                    }
                    ForEach(results, id: \.title) { entry in
                        Button {
                            openSearchResult(entry)
                        } label: {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(entry.title)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(palette.primaryText)
                                Text(tabTitle(entry.tab))
                                    .font(.system(size: 11))
                                    .foregroundStyle(palette.mutedText)
                            }
                            .padding(.horizontal, 11)
                            .padding(.vertical, 5)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PopTactileButtonStyle(pressedScale: 1, hoverShape: AnyShape(RoundedRectangle(cornerRadius: PopRadius.sm + 1, style: .continuous))))
                    }
                }

                Spacer()

                // Actionable permission prompt ONLY when Accessibility is missing
                if !permissions.isAccessibilityGranted {
                    Button {
                        controller.selectedTab = SettingsWindowController.generalTab
                    } label: {
                        HStack(spacing: 7) {
                            Circle()
                                .fill(Color.orange)
                                .frame(width: 6.5, height: 6.5)
                            Text(L("Permission Required", "需开启权限"))
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(palette.primaryText)
                            Spacer()
                            PopIconView("chevron-right", size: 12, color: palette.mutedText)
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 9)
                        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: PopRadius.md, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: PopRadius.md, style: .continuous).strokeBorder(Color.orange.opacity(0.28), lineWidth: 0.7))
                    }
                    .buttonStyle(PopTactileButtonStyle(pressedScale: 0.99, hoverShape: AnyShape(RoundedRectangle(cornerRadius: PopRadius.md, style: .continuous))))
                    .padding(.bottom, 8)
                }

                // The menu bar icon can be swallowed by the notch or Bartender/Ice, so Settings must offer Quit too.
                Button(L("Quit PopAllInOne", "退出 PopAllInOne")) {
                    NSApp.terminate(nil)
                }
                .buttonStyle(PopInlineButtonStyle())
                .font(.system(size: 12))
                .foregroundStyle(palette.mutedText)
                .padding(.horizontal, 11)
                .padding(.bottom, 14)
            }
            .padding(.horizontal, 12)
            .frame(width: 204)
            .frame(maxHeight: .infinity)
            .background(palette.sidebarSurface)

            Rectangle()
                .fill(scheme == .dark ? Color(white: 0.16) : Color(white: 0.86))
                .frame(width: 1.0)

            // Right Detail Canvas (the Action Studio keeps its live preview pinned above the scrolling list)
            VStack(spacing: 0) {
                if controller.selectedTab == SettingsWindowController.actionsTab {
                    ActionStudioPreview(settings: settings, kind: $actionStudioKind)
                }
                ScrollView(.vertical, showsIndicators: true) {
                    Group {
                        switch controller.selectedTab {
                        case SettingsWindowController.generalTab:
                            GeneralSettingsTab(
                                settings: settings,
                                permissions: permissions,
                                pluginStore: pluginStore,
                                coordinator: coordinator,
                                cloudSync: CloudSyncManager.shared
                            )
                        case SettingsWindowController.selectionTab:
                            SelectionSettingsTab(settings: settings)
                        case SettingsWindowController.brushTab:
                            BrushSettingsTab(
                                controller: controller,
                                settings: settings,
                                permissions: permissions
                            )
                        case SettingsWindowController.actionsTab:
                            SmartAndActionsSettingsTab(settings: settings, pluginStore: pluginStore, kind: actionStudioKind)
                        case SettingsWindowController.providersTab:
                            ServiceProvidersSettingsTab(settings: settings, requestedSubTab: $controller.requestedProviderSubTab)
                        case SettingsWindowController.workshopTab:
                            PluginWorkshopTab(controller: controller, settings: settings, pluginStore: pluginStore)
                        case SettingsWindowController.agentsTab:
                            AgentAccessSettingsTab(settings: settings, service: AgentAccessService.shared)
                        case SettingsWindowController.historyTab:
                            CaptureHistorySettingsTab(
                                controller: controller,
                                settings: settings,
                                store: RecentCapturesStore.shared,
                                cloudSync: CloudSyncManager.shared
                            )
                        case SettingsWindowController.shortcutsTab:
                            ShortcutsSettingsTab(settings: settings, hotKeys: hotKeys)
                        default:
                            GeneralSettingsTab(
                                settings: settings,
                                permissions: permissions,
                                pluginStore: pluginStore,
                                coordinator: coordinator,
                                cloudSync: CloudSyncManager.shared
                            )
                        }
                    }
                    .padding(.horizontal, 28)
                    .padding(.top, controller.selectedTab == SettingsWindowController.actionsTab ? 18 : 30)
                    .padding(.bottom, 32)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .background(PageEntrance(page: controller.selectedTab))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(palette.windowCanvas)
        }
        .frame(minWidth: 840, idealWidth: 920, minHeight: 580, idealHeight: 660)
        .environment(\.locale, settings.effectiveLocale)
        .ignoresSafeArea(.all, edges: .top)
        .onAppear {
            permissions.refreshPermissions()
        }
    }

    private func openSearchResult(_ entry: (title: String, keywords: String, tab: Int, sub: ServiceProvidersSettingsTab.SubTab?)) {
        controller.selectedTab = entry.tab
        if let sub = entry.sub {
            controller.requestedProviderSubTab = sub
        }
        searchQuery = ""
    }
}

private struct SidebarTabButton: View {
    let title: String
    let iconKey: String
    let isSelected: Bool
    let palette: PopPalette
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                PopIconView(iconKey, size: 14, color: isSelected ? .popAccent : palette.secondaryText)
                    .frame(width: 20)
                Text(title)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(palette.primaryText)
                Spacer()
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 7.5)
            .background(
                RoundedRectangle(cornerRadius: PopRadius.sm + 1, style: .continuous)
                    .fill(isSelected ? Color.accentColor.opacity(0.18) : (isHovered ? Color.primary.opacity(0.06) : Color.clear))
            )
            .contentShape(RoundedRectangle(cornerRadius: PopRadius.sm + 1))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

// MARK: - Appearance thumbnail (Claude-style color mode card showing the capsule popup)

private struct AppearancePresetThumbnail: View {
    let preset: AppearancePreset
    let isSelected: Bool
    let action: () -> Void
    @State private var isHovered = false

    private static let size = CGSize(width: 80, height: 58)
    private static let shape = RoundedRectangle(cornerRadius: PopRadius.md, style: .continuous)

    var body: some View {
        Button(action: action) {
            Group {
                switch preset {
                case .light: mock(.light)
                case .dark: mock(.dark)
                case .system:
                    mock(.light).overlay(alignment: .trailing) {
                        mock(.dark).frame(width: Self.size.width / 2, alignment: .trailing).clipped()
                    }
                }
            }
            .clipShape(Self.shape)
            .overlay(
                Self.shape.strokeBorder(
                    isSelected ? Color.accentColor : Color.primary.opacity(isHovered ? 0.28 : 0.14),
                    lineWidth: isSelected ? 2 : 1
                )
            )
            .contentShape(Self.shape)
            .animation(PopMotion.hoverFeedback, value: isHovered)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(preset.title)
        .accessibilityLabel(preset.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// A page of text with the capsule popup floating over the selected line, drawn with the real capsule surface.
    private func mock(_ scheme: ColorScheme) -> some View {
        let palette = PopPalette(colorScheme: scheme)
        let surface: AppearancePreset = scheme == .dark ? .dark : .light
        let ink = palette.primaryText.opacity(0.2)
        func line(_ width: CGFloat) -> some View { Capsule().fill(ink).frame(width: width, height: 2.5) }

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 2) {
                ForEach(["doc.on.doc", "character.bubble", "sparkles", "magnifyingglass", "ellipsis"], id: \.self) {
                    Image(systemName: $0)
                        .font(.system(size: 6.5, weight: .medium))
                        .frame(width: 9, height: 9)
                }
            }
            .foregroundStyle(popForegroundColor(for: surface).opacity(0.8))
            .padding(2.5)
            .modifier(PopSurfaceModifier(preset: surface, shapeStyle: .roundedCard(4.5)))
            .padding(.bottom, 2)

            line(36)
                .padding(.vertical, 1.5)
                .padding(.horizontal, 2)
                .background(RoundedRectangle(cornerRadius: 1.5).fill(Color.accentColor.opacity(0.3)))
                .padding(.leading, -2)
            line(56)
            line(40)
        }
        .padding(.leading, 10)
        .padding(.top, 9)
        .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
        .background(palette.windowCanvas)
    }
}

// MARK: - Tab 0: 通用 (General, Appearance, Permissions & Maintenance)

private struct GeneralSettingsTab: View {
    @Environment(\.colorScheme) private var scheme
    @ObservedObject var settings: AppSettings
    @ObservedObject private var updater = AppUpdater.shared
    @ObservedObject var permissions: PermissionManager
    @ObservedObject var pluginStore: PluginStore
    @ObservedObject var coordinator: AppCoordinator
    @ObservedObject var cloudSync: CloudSyncManager

    @State private var showsDiagnostics = false
    @State private var showsDiagnosticPreview = false

    var body: some View {
        let palette = PopPalette(colorScheme: scheme)

        VStack(alignment: .leading, spacing: 22) {
            PopPageHeader(
                title: L("General", "通用"),
                subtitle: L("Startup, language, appearance, macOS permissions, iCloud sync, and backups.", "启动项、界面语言、悬浮窗外观、系统权限、iCloud 同步与配置备份。")
            )

            PopSettingsGroup(L("Startup", "启动")) {
                PopSettingsRow(L("Launch at Login", "登录 macOS 时自动启动"), icon: "power", showDivider: false) {
                    HStack(spacing: 8) {
                        if settings.launchAtLoginNeedsApproval {
                            Button(L("Approval Needed · Open Login Items", "等待系统批准 · 打开登录项")) { SMAppService.openSystemSettingsLoginItems() }
                                .buttonStyle(PopSecondaryButtonStyle())
                                .controlSize(.small)
                        }
                        Toggle(L("Launch at Login", "登录 macOS 时自动启动"), isOn: Binding(
                            get: { settings.launchAtLoginEnabled },
                            set: { settings.launchAtLoginEnabled = $0 }
                        ))
                        .labelsHidden()
                        .toggleStyle(PopSwitchToggleStyle())
                    }
                }
            }

            if updater.isAvailable {
                PopSettingsGroup(L("Updates", "软件更新")) {
                    PopSettingsRow(
                        L("Check for Updates Automatically", "自动检查更新"),
                        subtitle: L("Once a day, from the project's GitHub releases", "每天检查一次，来源为本项目的 GitHub 发布页"),
                        icon: "square.and.arrow.down",
                        showDivider: false
                    ) {
                        HStack(spacing: 10) {
                            Button(L("Check Now", "立即检查")) { updater.checkNow() }
                                .buttonStyle(PopSecondaryButtonStyle())
                                .controlSize(.small)
                            Toggle(L("Check for Updates Automatically", "自动检查更新"), isOn: $updater.checksAutomatically)
                                .labelsHidden()
                                .toggleStyle(PopSwitchToggleStyle())
                        }
                    }
                }
            }

            PopSettingsGroup(L("Language & Appearance", "语言与外观")) {
                PopSettingsRow(
                    L("Language", "界面语言"),
                    subtitle: L("Follows macOS language by default, falling back to English", "默认跟随 macOS 系统语言，其他语种自动回退英文"),
                    icon: "globe"
                ) {
                    PopMenuPicker(selection: $settings.appLanguage, options: AppLanguage.allCases, width: 170, title: \.title)
                }

                PopSettingsRow(L("Floating Panel Theme", "悬浮窗主题"), subtitle: L("Color scheme for the Action Bar and result panels", "动作栏与结果浮窗的浅色 / 深色外观"), icon: "paintpalette", showDivider: false) {
                    HStack(spacing: 10) {
                        ForEach(AppearancePreset.allCases) { preset in
                            AppearancePresetThumbnail(preset: preset, isSelected: settings.appearancePreset == preset) {
                                settings.appearancePreset = preset
                            }
                        }
                    }
                }
            }

            PopSettingsGroup(L("System Permissions", "系统权限"), subtitle: L("Requested only when needed. Text selection works without Screen Recording.", "按需申请权限，未开启屏幕录制不影响划词使用。")) {
                PopSettingsRow(
                    PermissionManager.accessibilityName(),
                    subtitle: L("Reads selected text and safely replaces text in editable fields. Never logs keystrokes or reads password fields.", "用于读取选中文字并在可编辑框内安全替换；不记录键盘输入，不读取密码框。"),
                    icon: "accessibility"
                ) {
                    HStack(spacing: 8) {
                        PopStatusPill(permissions.isAccessibilityGranted ? L("Granted", "已授权") : L("Not Granted", "未授权"), tone: permissions.isAccessibilityGranted ? .success : .warning, showDot: true)
                        Button(permissions.isAccessibilityGranted ? L("System Settings", "系统设置") : L("Grant Access", "前往授权")) {
                            if permissions.isAccessibilityGranted {
                                permissions.openSystemSettings(pane: "Privacy_Accessibility")
                            } else {
                                permissions.requestAccessibilityPermission()
                            }
                        }
                        .buttonStyle(PopSecondaryButtonStyle())
                        .controlSize(.small)
                    }
                }

                PopSettingsRow(
                    L("Screen Recording", "屏幕录制"),
                    subtitle: L("Captures a single still frame only when Screen Brush is summoned. Never records video or audio.", "仅在唤起屏幕画笔时截取单帧静态画面用于识别；不录像、不录音。"),
                    icon: "camera.viewfinder",
                    showDivider: false
                ) {
                    HStack(spacing: 8) {
                        PopStatusPill(permissions.isScreenRecordingGranted ? L("Granted", "已授权") : L("On Demand", "按需授权"), tone: permissions.isScreenRecordingGranted ? .success : .neutral, showDot: permissions.isScreenRecordingGranted)
                        Button(permissions.isScreenRecordingGranted ? L("System Settings", "系统设置") : L("Grant Access", "前往授权")) {
                            if permissions.isScreenRecordingGranted {
                                permissions.openSystemSettings(pane: "Privacy_ScreenCapture")
                            } else {
                                permissions.requestScreenRecordingPermission()
                            }
                        }
                        .buttonStyle(PopSecondaryButtonStyle())
                        .controlSize(.small)
                    }
                }
            }

            CloudSyncSettingsSection(settings: settings, cloudSync: cloudSync)

            PopSettingsGroup(L("Data & Maintenance", "数据与维护")) {
                PopSettingsRow(
                    L("Configuration & Plugin Backup", "配置与插件备份"),
                    subtitle: L("Export or import settings as JSON. Keychain API keys are never exported in plaintext.", "导出或导入 JSON 配置；钥匙串中的 API 密钥不会明文导出")
                ) {
                    HStack(spacing: 8) {
                        Button(L("Export Backup…", "导出备份…")) { exportBackup() }
                            .buttonStyle(PopSecondaryButtonStyle())
                            .controlSize(.small)
                        Button(L("Import Backup…", "导入备份…")) { importBackup() }
                            .buttonStyle(PopSecondaryButtonStyle())
                            .controlSize(.small)
                    }
                }

                PopSettingsRow(L("Welcome Guide", "新手引导"), subtitle: L("Replay the interactive walkthrough for text selection and Screen Brush", "重新体验划词与屏幕画笔交互引导")) {
                    Button(L("Open Guide", "打开引导")) {
                        OnboardingWindowController.shared.show()
                    }
                    .buttonStyle(PopSecondaryButtonStyle())
                    .controlSize(.small)
                }

                PopSettingsRow(
                    L("Selection Diagnostics", "取词诊断"),
                    subtitle: coordinator.lastDiagnostic.map { L("Latest: \($0.appName) · \($0.latencyMs) ms", "最近一次：\($0.appName) · \($0.latencyMs) ms") } ?? L("Inspect latency, editability, and detected content tags from your latest capture", "查看最近一次取词耗时、可编辑状态与内容识别标签"),
                    showDivider: showsDiagnostics
                ) {
                    Button(showsDiagnostics ? L("Hide", "收起") : L("Inspect", "查看")) {
                        showsDiagnostics.toggle()
                    }
                    .buttonStyle(PopInlineButtonStyle(tint: .popAccent))
                    .font(.system(size: 12, weight: .medium))
                }

                if showsDiagnostics {
                    if let diag = coordinator.lastDiagnostic {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                Text(diag.appName).font(.system(size: 13, weight: .semibold)).foregroundStyle(palette.primaryText)
                                Text(diag.bundleID).font(.system(size: 11, design: .monospaced)).foregroundStyle(palette.mutedText)
                                Spacer()
                                PopStatusPill("\(diag.latencyMs) ms", tone: diag.latencyMs < 120 ? .success : .warning)
                                PopStatusPill(diag.isEditable ? L("Editable", "可编辑框") : L("Read-Only", "只读选区"), tone: diag.isEditable ? .accent : .neutral)
                            }
                            HStack(spacing: 8) {
                                Text(L("Detected:", "识别类型：")).font(.system(size: 12)).foregroundStyle(palette.secondaryText)
                                Text(diag.detectedTagSummary).font(.system(size: 12, weight: .medium)).foregroundStyle(Color.popAccent)
                            }
                            HStack(spacing: 12) {
                                Button(showsDiagnosticPreview ? L("Hide Text Snippet", "隐藏内容片段") : L("Show Text Snippet", "显示内容片段")) {
                                    showsDiagnosticPreview.toggle()
                                }
                                .buttonStyle(PopInlineButtonStyle(tint: .popAccent))
                                .font(.system(size: 12))

                                Button(L("Copy Diagnostics (No Content)", "复制诊断信息（不含内容）")) {
                                    let pb = NSPasteboard.general
                                    pb.clearContents()
                                    pb.setString(coordinator.contentFreeDiagnosticsReport(), forType: .string)
                                    ToastHUDController.shared.show(message: L("Copied diagnostics without selected text, OCR output, or screenshots", "已复制诊断信息（不含选中文字、OCR 结果或截图）"), symbol: "stethoscope")
                                }
                                .buttonStyle(PopInlineButtonStyle(tint: .popAccent))
                                .font(.system(size: 12))
                            }
                            if showsDiagnosticPreview {
                                Text(L("Snippet: \(diag.textPreview)", "内容片段：\(diag.textPreview)"))
                                    .font(.system(size: 12))
                                    .foregroundStyle(palette.secondaryText)
                                    .lineLimit(2)
                                    .textSelection(.enabled)
                            }
                        }
                        .padding(16)
                    } else {
                        Text(L("Select text in any app or use Screen Brush to inspect capture latency and content detection details here.", "在任意应用中划选文字或使用屏幕画笔后，这里会展示取词耗时与内容识别详情。"))
                            .font(.system(size: 12))
                            .foregroundStyle(palette.mutedText)
                            .padding(16)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
    }

    private func exportBackup() {
        do {
            let data = try settings.exportBackupData(plugins: pluginStore.plugins)
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.json]
            let df = DateFormatter()
            df.dateFormat = "yyyyMMdd"
            panel.nameFieldStringValue = "PopAllInOne_Backup_\(df.string(from: Date())).json"
            if panel.runModal() == .OK, let dest = panel.url {
                try data.write(to: dest, options: .atomic)
                ToastHUDController.shared.show(message: L("Exported full configuration backup (excluding Keychain API keys)", "已导出完整配置备份（不含钥匙串密钥）"))
            }
        } catch {
            ToastHUDController.shared.show(message: L("Export failed: \(error.localizedDescription)", "导出失败：\(error.localizedDescription)"), symbol: "exclamationmark.triangle")
        }
    }

    private func importBackup() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let src = panel.url {
            do {
                let data = try Data(contentsOf: src)
                let decoder = JSONDecoder()
                decoder.dateDecodingStrategy = .iso8601
                let bundle = try decoder.decode(AppSettings.BackupBundle.self, from: data)
                guard bundle.schemaVersion <= AppSettings.supportedBackupSchemaVersion else {
                    ToastHUDController.shared.show(
                        message: L("This backup requires a newer version of PopAllInOne (format v\(bundle.schemaVersion)). Please update before importing.", "该备份来自新版本 PopAllInOne（格式 v\(bundle.schemaVersion)），请升级后再导入；当前设置未改动"),
                        symbol: "exclamationmark.triangle",
                        tint: .orange,
                        duration: 4.0
                    )
                    return
                }
                let report = settings.applyImportedSettings(bundle.settings)
                if report.abortedDueToKeychainUnavailable {
                    ToastHUDController.shared.show(
                        message: L("Keychain is currently unavailable; import aborted to preserve credential isolation", "钥匙串当前不可用，无法校验凭证隔离边界，已中止配置导入"),
                        symbol: "lock.trianglebadge.exclamationmark.fill",
                        tint: .orange,
                        duration: 4.0
                    )
                    return
                }
                // Parse ALL plugins and route every valid plugin through sequential mandatory code review!
                var pendingPlugins: [PluginDefinition] = []
                var malformedCount = 0
                for raw in bundle.pluginSources {
                    if let parsed = try? PluginParser.parse(raw) {
                        pendingPlugins.append(parsed)
                    } else {
                        malformedCount += 1
                    }
                }

                var securityNotes: [String] = []
                if !report.savedToDisk {
                    securityNotes.append(L("applied for this session only (disk write failed)", "配置仅在本次运行生效，写入磁盘失败"))
                }
                if report.disabledExecutableProvidersCount > 0 {
                    securityNotes.append(L("\(report.disabledExecutableProvidersCount) CLI provider(s) disabled pending review", "\(report.disabledExecutableProvidersCount) 个命令行服务已默认停用待核对"))
                }
                if report.rekeyedCredentialProvidersCount > 0 {
                    securityNotes.append(L("\(report.rekeyedCredentialProvidersCount) changed-endpoint credential(s) isolated", "\(report.rekeyedCredentialProvidersCount) 个变更地址的服务已隔离钥匙串密钥"))
                }
                let joiner = L(", ", "，")

                if !pendingPlugins.isEmpty {
                    let prefix = securityNotes.isEmpty
                        ? L("Imported settings", "已导入基础配置")
                        : L("Safely imported settings (\(securityNotes.joined(separator: joiner)))", "已安全导入配置（\(securityNotes.joined(separator: joiner))）")
                    ToastHUDController.shared.show(
                        message: L("\(prefix); reviewing \(pendingPlugins.count) plugin(s) next", "\(prefix)；接下来将逐一审核 \(pendingPlugins.count) 个插件源码"),
                        symbol: "checkmark.shield",
                        duration: 3.6
                    )
                    PluginReviewWindowController.shared.presentSequentialReview(for: pendingPlugins, malformedCount: malformedCount)
                } else {
                    let msg = securityNotes.isEmpty
                        ? (malformedCount > 0
                            ? L("Imported settings (skipped \(malformedCount) invalid plugin(s))", "已导入配置（跳过 \(malformedCount) 个无效插件）")
                            : L("Imported all service and appearance settings", "已导入全部服务与外观配置"))
                        : L("Safely imported settings: \(securityNotes.joined(separator: joiner))", "已安全导入配置：\(securityNotes.joined(separator: joiner))")
                    ToastHUDController.shared.show(message: msg, duration: 3.8)
                }
            } catch {
                ToastHUDController.shared.show(message: L("Import failed: \(error.localizedDescription)", "导入失败：\(error.localizedDescription)"), symbol: "exclamationmark.triangle")
            }
        }
    }
}

// MARK: - Tab 4: Selection (Text Selection, Per-App Rules & Extraction Behavior)

private enum AppRuleMode: String, Identifiable {
    case disabled
    case shortcutOnly
    case noSimulatedCopy
    case shortcutOnlyNoCopy
    case pinnedOnly

    var id: String { rawValue }

    var title: String {
        switch self {
        case .disabled: return L("Disable Popup", "禁用弹出")
        case .shortcutOnly: return L("Shortcut Only", "仅快捷键唤起")
        case .noSimulatedCopy: return L("Disable ⌘C Copy", "禁用模拟 ⌘C")
        case .shortcutOnlyNoCopy: return L("Shortcut Only (No ⌘C)", "仅快捷键（禁 ⌘C）")
        case .pinnedOnly: return L("Always Allow", "正常弹出")
        }
    }

    static func from(_ rule: AppRule) -> AppRuleMode {
        if rule.disableSelectionPopup { return .disabled }
        if rule.shortcutOnly && rule.disableSimulatedCopy { return .shortcutOnlyNoCopy }
        if rule.shortcutOnly { return .shortcutOnly }
        if rule.disableSimulatedCopy { return .noSimulatedCopy }
        return .pinnedOnly
    }

    func apply(to rule: inout AppRule) {
        switch self {
        case .disabled:
            rule.disableSelectionPopup = true
            rule.shortcutOnly = false
            rule.disableSimulatedCopy = true
        case .shortcutOnly:
            rule.disableSelectionPopup = false
            rule.shortcutOnly = true
            rule.disableSimulatedCopy = false
        case .noSimulatedCopy:
            rule.disableSelectionPopup = false
            rule.shortcutOnly = false
            rule.disableSimulatedCopy = true
        case .shortcutOnlyNoCopy:
            rule.disableSelectionPopup = false
            rule.shortcutOnly = true
            rule.disableSimulatedCopy = true
        case .pinnedOnly:
            rule.disableSelectionPopup = false
            rule.shortcutOnly = false
            rule.disableSimulatedCopy = false
        }
    }
}

private struct SelectionSettingsTab: View {
    @Environment(\.colorScheme) private var scheme
    @ObservedObject var settings: AppSettings

    private var hasCustomExtractionTweaks: Bool {
        !settings.globalAllowSimulatedCopy || settings.keepPastedTextOnClipboard
    }

    var body: some View {
        let palette = PopPalette(colorScheme: scheme)

        VStack(alignment: .leading, spacing: 22) {
            PopPageHeader(
                title: L("Selection", "划词"),
                subtitle: L("Configure mouse selection triggers, per-app rules, and text extraction behavior. Configure hotkeys in Shortcuts.", "配置鼠标划选触发方式、按应用启用规则以及取词与写回方式。快捷键可在「快捷键」页调整。")
            )

            GestureStage(gesture: .selection, settings: settings)

            PopSettingsGroup(L("Triggers", "触发方式")) {
                PopSettingsRow(L("Show Action Bar on Text Selection", "划选文字自动弹出动作栏"), subtitle: L("Works with drag-select, double-click word, triple-click paragraph, and Shift-extend", "支持鼠标拖拽、双击选词、三击选段与 Shift 扩选")) {
                    Toggle(L("Show Action Bar on Text Selection", "划选文字自动弹出动作栏"), isOn: $settings.isSelectionEnabled)
                        .labelsHidden()
                        .toggleStyle(PopSwitchToggleStyle())
                }

                PopSettingsRow(L("Double-Press ⌘C to Show Action Bar", "连按两次 ⌘C 弹出动作栏"), subtitle: L("Act on copied text immediately, including in terminals, without altering your clipboard", "直接处理刚复制的内容，终端内也能用，不改动剪贴板")) {
                    Toggle(L("Double-Press ⌘C to Show Action Bar", "连按两次 ⌘C 弹出动作栏"), isOn: $settings.doubleCopySummonEnabled)
                        .labelsHidden()
                        .toggleStyle(PopSwitchToggleStyle())
                }

                PopSettingsRow(L("Hold Key to Suppress Popup", "按住修饰键暂停弹出"), subtitle: L("Hold this key while selecting text to temporarily skip the Action Bar", "鼠标划选时按住该键可暂时不弹出动作栏"), showDivider: false) {
                    PopMenuPicker(selection: $settings.suppressModifier, options: SuppressModifier.allCases, width: 170, title: \.title)
                }
            }

            PopSettingsGroup(
                L("Per-App Rules", "按应用规则"),
                subtitle: L("Shows apps and websites you've muted or customized. Password managers and terminals are protected automatically.", "显示你单独设置或静音的应用和网站。密码管理器与终端已内置安全保护，无需手动添加。")
            ) {
                if settings.appRules.isEmpty {
                    Text(L("No app rules yet. Add an app below, or mute the current app directly from the menu bar.", "暂未添加应用规则。点击下方按钮添加，或在菜单栏中对当前应用一键静音。"))
                        .font(.system(size: 12))
                        .foregroundStyle(palette.mutedText)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    ForEach($settings.appRules) { $rule in
                        let currentMode = AppRuleMode.from(rule)
                        let choices: [AppRuleMode] = {
                            var base: [AppRuleMode] = [.disabled, .shortcutOnly, .noSimulatedCopy]
                            if currentMode == .shortcutOnlyNoCopy { base.append(.shortcutOnlyNoCopy) }
                            if currentMode == .pinnedOnly { base.append(.pinnedOnly) }
                            return base
                        }()

                        VStack(spacing: 0) {
                            HStack(spacing: 12) {
                                if rule.websiteHost != nil {
                                    Image(systemName: "globe").font(.system(size: 16)).foregroundStyle(.secondary).frame(width: 24, height: 24)
                                } else {
                                    AppRuleIconView(bundleID: rule.bundleIdentifier)
                                }

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(rule.appName)
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(palette.primaryText)
                                    Text(rule.websiteHost == nil ? rule.bundleIdentifier : L("Website · no auto-popup, shortcut still works", "网站 · 不自动弹出，快捷键仍可唤起"))
                                        .font(.system(size: 11, design: rule.websiteHost == nil ? .monospaced : .default))
                                        .foregroundStyle(palette.mutedText)
                                }

                                Spacer()

                                if rule.websiteHost == nil {
                                    PopMenuPicker(selection: Binding(
                                        get: { currentMode },
                                        set: { newMode in
                                            var updated = rule
                                            newMode.apply(to: &updated)
                                            rule = updated
                                        }
                                    ), options: choices, width: 176, title: \.title)
                                }

                                Button {
                                    settings.appRules.removeAll(where: { $0.id == rule.id })
                                } label: {
                                    PopIconView("trash", size: 13, color: palette.secondaryText)
                                }
                                .buttonStyle(PopInlineButtonStyle(hInset: 5, vInset: 4))
                                .accessibilityLabel(L("Remove rule for \(rule.appName)", "移除 \(rule.appName) 规则"))
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)

                            if rule.id != settings.appRules.last?.id {
                                Rectangle().fill(palette.subtleDivider).frame(height: 0.6).padding(.leading, 52)
                            }
                        }
                    }
                }

                Rectangle().fill(palette.subtleDivider).frame(height: 0.6)

                HStack {
                    Button {
                        pickApplicationForRule()
                    } label: {
                        Label(L("Add Application…", "添加应用程序…"), kubai: "plus", color: .popAccent)
                            .font(.system(size: 12, weight: .medium))
                    }
                    .buttonStyle(PopInlineButtonStyle())
                    .foregroundStyle(Color.popAccent)
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }

            PopSettingsGroup(L("Extraction & Replacement", "取词与写回"), subtitle: L("Default settings work well across most macOS apps.", "默认设置适合绝大多数应用，一般无需调整。")) {
                PopSettingsRow(
                    L("Read Selection via Simulated Copy (⌘C)", "兼容取词（模拟 ⌘C）"),
                    subtitle: L("Simulates ⌘C and restores your clipboard when apps don't expose Accessibility text. Always off in terminals and password apps.", "应用未开放无障碍文本时模拟 ⌘C 取词并立即还原剪贴板；终端与密码软件始终禁用")
                ) {
                    Toggle(L("Read Selection via Simulated Copy (⌘C)", "兼容取词（模拟 ⌘C）"), isOn: $settings.globalAllowSimulatedCopy)
                        .labelsHidden()
                        .toggleStyle(PopSwitchToggleStyle())
                }

                PopSettingsRow(
                    L("Keep Replaced Text on Clipboard", "替换原文后保留新文本在剪贴板"),
                    subtitle: L("Restores your previous clipboard by default; turn on to paste the new text elsewhere too", "默认替换后立即还原原剪贴板；开启后可将新文本继续粘贴到别处"),
                    showDivider: hasCustomExtractionTweaks
                ) {
                    Toggle(L("Keep Replaced Text on Clipboard", "替换原文后保留新文本在剪贴板"), isOn: $settings.keepPastedTextOnClipboard)
                        .labelsHidden()
                        .toggleStyle(PopSwitchToggleStyle())
                }

                if hasCustomExtractionTweaks {
                    HStack {
                        Spacer()
                        Button(L("Restore Defaults", "恢复默认")) { settings.resetTweaks() }
                            .buttonStyle(PopSecondaryButtonStyle())
                            .controlSize(.small)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                }
            }
        }
    }

    private func pickApplicationForRule() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK,
           let url = panel.url,
           let bundle = Bundle(url: url),
           let bid = bundle.bundleIdentifier {
            if AppRule.builtInPasswordManagerBundleIDs.contains(bid) {
                ToastHUDController.shared.show(message: L("This password manager is already protected automatically", "该密码管理器已内置安全保护，无需手动添加"))
                return
            }
            let name = FileManager.default.displayName(atPath: url.path)
            if !settings.appRules.contains(where: { $0.bundleIdentifier == bid }) {
                settings.appRules.append(AppRule(bundleIdentifier: bid, appName: name, disableSelectionPopup: true, disableSimulatedCopy: true))
            }
        }
    }
}

private struct AppRuleIconView: View {
    let bundleID: String

    var body: some View {
        if let icon = PopSourceAppIcon.image(for: bundleID) {
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .frame(width: 24, height: 24)
        } else {
            Image(systemName: "app.dashed")
                .font(.system(size: 16))
                .foregroundStyle(.secondary)
                .frame(width: 24, height: 24)
        }
    }
}

// MARK: - Tab 5: Screen Brush (Brush OCR & Circle Screenshot)

private struct BrushSettingsTab: View {
    @ObservedObject var controller: SettingsWindowController
    @ObservedObject var settings: AppSettings
    @ObservedObject var permissions: PermissionManager

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            PopPageHeader(
                title: L("Screen Brush", "屏幕画笔"),
                subtitle: L("Highlight or underline text on screen for instant OCR, or circle any region to capture a screenshot. Configure hotkeys in Shortcuts.", "单笔涂抹或下划线即时取字，单笔画圈框选截图。快捷键可在「快捷键」页调整。")
            )

            GestureStage(gesture: .brush, settings: settings)

            if !permissions.isScreenRecordingGranted {
                PopSettingsGroup {
                    PopSettingsRow(
                        L("Screen Recording Permission Required", "需要屏幕录制权限以使用屏幕画笔"),
                        subtitle: L("Captures a single still frame only when you press the Screen Brush shortcut. Never records video or audio.", "仅在按下屏幕画笔快捷键时截取单帧静态画面，不录像、不录音。"),
                        icon: "camera.viewfinder",
                        showDivider: false
                    ) {
                        Button(L("Grant Access", "前往授权")) {
                            permissions.requestScreenRecordingPermission()
                        }
                        .buttonStyle(PopPrimaryButtonStyle())
                        .controlSize(.small)
                    }
                }
            }

            PopSettingsGroup(L("Highlight Text (OCR)", "涂抹取字 (OCR)")) {
                PopSettingsRow(
                    L("Auto-Copy Text After OCR", "涂抹取字后自动复制"),
                    subtitle: L("Copies recognized text straight to the clipboard when you release the mouse", "松手识别成功后自动写入系统剪贴板，方便直接粘贴")
                ) {
                    Toggle(L("Auto-Copy Text After OCR", "涂抹取字后自动复制"), isOn: $settings.autoCopyAfterOCR)
                        .labelsHidden()
                        .toggleStyle(PopSwitchToggleStyle())
                }

                PopSettingsRow(
                    L("Default OCR Engine", "默认 OCR 识别引擎"),
                    subtitle: L("Apple Vision runs offline and fastest; manage cloud or CLI engines in AI & Services", "Apple Vision 本地离线最快；云端或命令行引擎可在「AI 与服务」中管理"),
                    showDivider: false
                ) {
                    HStack(spacing: 8) {
                        PopMenuPicker(
                            selection: Binding(get: { settings.activeOCRProvider.id }, set: { settings.activeOCRProviderID = $0 }),
                            options: settings.ocrProviders.filter(settings.isOCRProviderUsable).map(\.id),
                            width: 220
                        ) { id in
                            settings.ocrProviders.first { $0.id == id }?.displayName ?? id
                        }

                        Button(L("Configure…", "配置…")) {
                            controller.requestedProviderSubTab = .ocr
                            controller.selectedTab = SettingsWindowController.providersTab
                        }
                        .buttonStyle(PopInlineButtonStyle(tint: .popAccent))
                        .font(.system(size: 12, weight: .medium))
                    }
                }
            }

            PopSettingsGroup(L("Circle Screenshot", "圈选截图")) {
                PopSettingsRow(
                    L("Screenshot Card Position", "截图卡片停靠位置"),
                    subtitle: L("Stays on screen until closed; drag anywhere, pin on top, or reopen from the menu bar", "点击关闭前持续保留，可拖动或置顶钉在桌面；误关可在菜单栏找回"),
                    showDivider: false
                ) {
                    PopMenuPicker(selection: $settings.imageCardAnchor, options: ImageCardAnchor.allCases, width: 225, title: \.title)
                }
            }
        }
    }
}

// MARK: - Tab 1: Action Bar (Action Bar Studio)

/// Sticky preview above the Studio list: the real capsule for a sample text selection or captured image.
/// The kind switch also filters the list below, so both show the same capsule.
private struct ActionStudioPreview: View {
    @Environment(\.colorScheme) private var scheme
    @ObservedObject var settings: AppSettings
    @Binding var kind: PayloadKind

    private var samplePayload: CapturePayload {
        CapturePayload(
            source: kind == .image ? .brushLasso : .mouseSelection,
            text: kind == .image ? nil : L("PopAllInOne puts selection actions, OCR, and AI at your fingertips.", "PopAllInOne 让划词、识图与 AI 触手可及。"),
            imageURL: kind == .image ? URL(fileURLWithPath: "/dev/null") : nil,
            isEditable: false,
            anchorRectOnScreen: .zero,
            screenFrame: .zero
        )
    }

    var body: some View {
        let palette = PopPalette(colorScheme: scheme)
        let actions = AppCoordinator.shared.buildOrderedActions(for: samplePayload, using: settings)
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Text(L("Previewing", "预览类型"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(palette.mutedText)
                PopSegmentedPicker(selection: $kind, options: PayloadKind.allCases) { $0 == .text ? L("Text", "文字") : L("Image", "图片") }
            }
            CapsuleActionBarView(
                actions: actions,
                maxPrimaryCount: settings.maxPrimaryActions,
                appearance: settings.appearancePreset.solid(in: scheme),
                tooltipPlacement: .bottom,
                aiRoutes: [],
                searchEngines: settings.searchEngines,
                noteTargets: settings.noteTargets,
                activeNoteTargetName: settings.activeNoteTarget.displayName,
                wordCountBadge: nil,
                onTriggerAction: { _ in },
                onTriggerAIRoute: { _ in },
                onTriggerSearchEngine: { _ in },
                onTriggerTextTransform: { _ in },
                onCopyWordCountStats: {}
            )
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
        }
        .padding(.horizontal, 28)
        .padding(.top, 34)
        .padding(.bottom, 12)
        .background(palette.windowCanvas)
        .overlay(alignment: .bottom) {
            Rectangle().fill(palette.subtleDivider).frame(height: 0.6)
        }
    }
}

private struct SmartAndActionsSettingsTab: View {
    @Environment(\.colorScheme) private var scheme
    @ObservedObject var settings: AppSettings
    @ObservedObject var pluginStore: PluginStore
    /// Lists only actions for this kind, so the fold line matches that capsule.
    let kind: PayloadKind
    @State private var showSmartDetails = false
    /// The row whose inline editor is open (Ask AI or Save to Notes); one at a time.
    @State private var openEditorID: String?

    private static let foldToken = "__fold_line__"
    private static let editableActionIDs: Set<String> = ["builtin.ask_ai", "builtin.save_to_note"]

    private var aiPinned: Bool { !settings.disabledActionIDs.contains("builtin.ask_ai") }

    var body: some View {
        let palette = PopPalette(colorScheme: scheme)
        let allActions = AppCoordinator.shared.buildAllConfigurableActions().filter { $0.supportedKinds.contains(kind) }
        // Bar: (max − 2 − AI) fixed actions, one smart slot, AI pinned last, then •••. AI's row position doesn't count.
        let fixedCount = max(1, settings.maxPrimaryActions - 2 - (aiPinned ? 1 : 0))
        let foldAfterIndex = foldIndex(allActions: allActions, fixedCount: fixedCount)

        VStack(alignment: .leading, spacing: 22) {
            PopPageHeader(
                title: L("Action Bar", "动作栏"),
                subtitle: L("Left to right: Pinned actions (in order below) › 1 Smart slot › AI (pinned right) › •••. Drag rows to reorder, or drag the blue fold line to set how many stay pinned.", "从左到右：固定动作（按下方顺序） › 1 个智能推荐位 › AI（固定最右） › •••。拖动行调整顺序，拖动蓝色折叠线设置固定按钮数量。")
            )

            PopSettingsGroup(L("All Actions (Drag to Reorder)", "全部动作（拖动排序）")) {
                ForEach(Array(allActions.enumerated()), id: \.element.id) { idx, item in
                    VStack(spacing: 0) {
                        actionRow(item, index: idx, allActions: allActions, palette: palette)
                        if openEditorID == item.id {
                            inlineEditor(for: item.id, palette: palette)
                        }
                        if idx == foldAfterIndex {
                            foldLine(fixedCount: fixedCount, palette: palette)
                        } else if idx < allActions.count - 1 {
                            Rectangle().fill(palette.subtleDivider).frame(height: 0.6).padding(.leading, 16)
                        }
                    }
                }
                if foldAfterIndex == nil {
                    foldLine(fixedCount: fixedCount, palette: palette)
                }

                Rectangle().fill(palette.subtleDivider).frame(height: 0.6)
                HStack {
                    Button {
                        settings.actionFolders.append(ActionFolder(title: L("New Folder", "新建文件夹")))
                    } label: {
                        Label(L("New Folder", "新建文件夹"), kubai: "folder-plus", color: .popAccent)
                            .font(.system(size: 12, weight: .medium))
                    }
                    .buttonStyle(PopInlineButtonStyle())
                    .foregroundStyle(Color.popAccent)
                    Text(L("A folder takes a single slot on the Action Bar and opens a menu of its actions", "文件夹在动作栏只占一个位置，点开展开内部动作"))
                        .font(.system(size: 11))
                        .foregroundStyle(palette.mutedText)
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }

            // Word count and semantic detection only apply to text.
            if kind == .text {
                PopSettingsGroup(L("Additional Options", "附加显示")) {
                    PopSettingsRow(L("Show Word / Character Count Badge", "在动作栏右侧显示字数统计徽标"), subtitle: L("Shown for multi-line selections or 20+ characters; full counts are always in •••", "仅多行或 20 字以上的选区显示；••• 菜单首项始终可复制详细统计"), icon: "number", showDivider: false) {
                        Toggle(L("Show Word / Character Count Badge", "在动作栏右侧显示字数统计徽标"), isOn: $settings.showsWordCountBadge)
                            .labelsHidden()
                            .toggleStyle(PopSwitchToggleStyle())
                    }
                }

                smartDetectionGroup(palette: palette)
            }
        }
    }

    // MARK: Rows

    private func actionRow(_ item: ActionDescriptor, index idx: Int, allActions: [ActionDescriptor], palette: PopPalette) -> some View {
        let isEnabled = !settings.disabledActionIDs.contains(item.id)
        let folderIndex = settings.actionFolders.firstIndex { $0.id == item.id }
        let parentFolder = settings.actionFolders.first { $0.actionIDs.contains(item.id) }
        let hasMenu = item.category == .folder || !settings.actionFolders.isEmpty
        return HStack(spacing: 10) {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(palette.mutedText)
                .help(L("Drag to reorder", "拖动排序"))

            Toggle(item.title, isOn: Binding(
                get: { isEnabled },
                set: { enabled in
                    if enabled { settings.disabledActionIDs.remove(item.id) }
                    else { settings.disabledActionIDs.insert(item.id) }
                }
            ))
            .labelsHidden()
            .toggleStyle(PopCheckboxToggleStyle(showsLabel: false))

            Group {
                if item.id.hasPrefix("builtin.") {
                    PopIconView(item.id, size: 14, color: isEnabled ? palette.primaryText : palette.mutedText)
                } else {
                    PopActionIconView(item.icon, size: 14, color: isEnabled ? palette.primaryText : palette.mutedText)
                }
            }
            .frame(width: 20)

            if let folderIndex {
                TextField(L("Folder Name", "文件夹名称"), text: $settings.actionFolders[folderIndex].title)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13, weight: .semibold))
                    .frame(maxWidth: 160)
                let count = settings.actionFolders[folderIndex].actionIDs.count
                PopStatusPill(L("\(count) items", "\(count) 项"), tone: .neutral)
            } else {
                Text(item.title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(isEnabled ? palette.primaryText : palette.mutedText)
                HStack(spacing: 4) {
                    ForEach(Array(item.supportedKinds).sorted(by: { $0.rawValue < $1.rawValue }), id: \.rawValue) { kind in
                        PopStatusPill(kind == .text ? L("Text", "文字") : L("Image", "图片"), tone: kind == .text ? .accent : .success)
                    }
                    if !Self.editableActionIDs.contains(item.id) {
                        PopStatusPill(categoryLabel(item.category), tone: item.category == .scriptPlugin ? .warning : .neutral)
                    }
                    if let parentFolder {
                        PopStatusPill("📁 \(parentFolder.title)", tone: .accent)
                    }
                    if item.id == "builtin.ask_ai" {
                        PopStatusPill(L("Pinned Right", "固定最右"), tone: .accent)
                    }
                }
            }

            Spacer()

            if Self.editableActionIDs.contains(item.id) {
                editorChip(for: item.id, palette: palette)
            }

            if hasMenu {
                Menu {
                    rowMenu(for: item)
                } label: {
                    PopIconView("more-horizontal", size: 15, color: palette.secondaryText)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(item.category == .folder ? L("Folder Actions", "文件夹操作") : L("Move to Folder", "放入文件夹"))
            }

            HStack(spacing: 4) {
                moveButton("chevron-up", disabled: idx == 0, palette: palette) {
                    moveAction(allActions: allActions, from: idx, to: idx - 1)
                }
                moveButton("chevron-down", disabled: idx == allActions.count - 1, palette: palette) {
                    moveAction(allActions: allActions, from: idx, to: idx + 1)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .contentShape(Rectangle())
        .contextMenu {
            if hasMenu {
                rowMenu(for: item)
            }
        }
        .draggable(item.id)
        .dropDestination(for: String.self) { ids, _ in
            guard let id = ids.first else { return false }
            handleDrop(id, onto: idx, allActions: allActions)
            return true
        }
    }

    /// Shows the row's current default; opens the inline editor below the row.
    private func editorChip(for actionID: String, palette: PopPalette) -> some View {
        let isOpen = openEditorID == actionID
        return Button {
            openEditorID = isOpen ? nil : actionID
        } label: {
            HStack(spacing: 5) {
                Text(ActionEditorSummary.text(for: actionID, settings: settings))
                    .lineLimit(1)
                Image(systemName: isOpen ? "chevron.up" : "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(palette.secondaryText)
            }
        }
        .buttonStyle(PopSecondaryButtonStyle())
        .controlSize(.small)
        .help(actionID == "builtin.ask_ai" ? L("Default AI, enabled services, and prompts", "默认 AI、启用服务与快捷指令") : L("Default notes app and enabled targets", "默认笔记应用与启用项"))
    }

    private func inlineEditor(for actionID: String, palette: PopPalette) -> some View {
        Group {
            if actionID == "builtin.ask_ai" {
                AIActionEditor(settings: settings)
            } else {
                NoteActionEditor(settings: settings)
            }
        }
        .padding(14)
        .background(palette.elevatedSurface.opacity(0.65), in: RoundedRectangle(cornerRadius: PopRadius.md, style: .continuous))
        .padding(.leading, 64)
        .padding(.trailing, 16)
        .padding(.bottom, 12)
    }

    @ViewBuilder
    private func rowMenu(for item: ActionDescriptor) -> some View {
        if item.category == .folder {
            Button(L("Delete Folder (Keep Actions)", "删除文件夹（保留内部动作）"), role: .destructive) {
                settings.actionFolders.removeAll { $0.id == item.id }
            }
        } else {
            if !settings.actionFolders.isEmpty {
                Section(L("Folders", "文件夹")) {
                    ForEach(settings.actionFolders) { folder in
                        let inside = folder.actionIDs.contains(item.id)
                        Button((inside ? "✓ " : "") + L("Move to \"\(folder.title)\"", "放入「\(folder.title)」")) {
                            setFolder(of: item.id, to: inside ? nil : folder.id)
                        }
                    }
                }
            }
        }
    }

    private func moveButton(_ symbol: String, disabled: Bool, palette: PopPalette, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            PopIconView(symbol, size: 13, color: palette.primaryText)
                .frame(width: 24, height: 22)
                .background(palette.elevatedSurface, in: RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(PopTactileButtonStyle(hoverShape: AnyShape(RoundedRectangle(cornerRadius: 5))))
        .disabled(disabled)
    }

    /// Visual page break replacing the old "max buttons" stepper: drag it onto a row, or nudge with −/+.
    private func foldLine(fixedCount: Int, palette: PopPalette) -> some View {
        HStack(spacing: 8) {
            Rectangle().fill(Color.accentColor.opacity(0.6)).frame(height: 1.2)
            Text(L("Above: \(fixedCount) pinned + 1 Smart slot\(aiPinned ? " + AI" : "") · Below: tucked into •••", "以上 \(fixedCount) 个固定 + 1 个智能推荐位\(aiPinned ? " + AI" : "") · 以下收进 •••"))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.popAccent)
                .fixedSize()
            Button { settings.maxPrimaryActions = max(3, settings.maxPrimaryActions - 1) } label: { PopIconView("circle-minus", size: 14, color: .popAccent) }
                .buttonStyle(PopInlineButtonStyle(hInset: 3, vInset: 3))
                .accessibilityLabel(L("Show one fewer action", "少显示一个按钮"))
            Button { settings.maxPrimaryActions = min(12, settings.maxPrimaryActions + 1) } label: { PopIconView("circle-plus", size: 14, color: .popAccent) }
                .buttonStyle(PopInlineButtonStyle(hInset: 3, vInset: 3))
                .accessibilityLabel(L("Show one more action", "多显示一个按钮"))
            Rectangle().fill(Color.accentColor.opacity(0.6)).frame(height: 1.2)
        }
        .foregroundStyle(Color.popAccent)
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .draggable(Self.foldToken)
        .help(L("Drag onto a row to show that row and everything above on the Action Bar", "拖到某一行：该行及以上直接显示在动作栏上"))
    }

    // MARK: Logic

    /// Row index after which the fold line sits (nil = after the last row). Folder members and disabled rows don't count.
    private func foldIndex(allActions: [ActionDescriptor], fixedCount: Int) -> Int? {
        let members = Set(settings.actionFolders.flatMap(\.actionIDs))
        var shown = 0
        for (idx, action) in allActions.enumerated()
        where !settings.disabledActionIDs.contains(action.id) && !members.contains(action.id) && action.id != "builtin.ask_ai" {
            shown += 1
            if shown == fixedCount { return idx < allActions.count - 1 ? idx : nil }
        }
        return nil
    }

    private func handleDrop(_ id: String, onto target: Int, allActions: [ActionDescriptor]) {
        if id == Self.foldToken {
            let members = Set(settings.actionFolders.flatMap(\.actionIDs))
            let shown = allActions.prefix(target + 1).filter {
                !settings.disabledActionIDs.contains($0.id) && !members.contains($0.id) && $0.id != "builtin.ask_ai"
            }.count
            settings.maxPrimaryActions = max(3, min(12, shown + 2 + (aiPinned ? 1 : 0)))
            return
        }
        guard let from = allActions.firstIndex(where: { $0.id == id }) else { return }
        moveAction(allActions: allActions, from: from, to: target)
    }

    private func moveAction(allActions: [ActionDescriptor], from: Int, to target: Int) {
        guard from != target, allActions.indices.contains(from), allActions.indices.contains(target) else { return }
        // `allActions` is filtered to one kind: reorder in the full list so the other kind's actions keep their places.
        var ids = AppCoordinator.shared.buildAllConfigurableActions().map(\.id)
        guard let src = ids.firstIndex(of: allActions[from].id) else { return }
        let moved = ids.remove(at: src)
        guard let dst = ids.firstIndex(of: allActions[target].id) else { return }
        ids.insert(moved, at: target > from ? dst + 1 : dst)
        settings.actionOrder = ids
    }

    private func setFolder(of actionID: String, to folderID: String?) {
        for idx in settings.actionFolders.indices {
            settings.actionFolders[idx].actionIDs.removeAll { $0 == actionID }
            if settings.actionFolders[idx].id == folderID {
                settings.actionFolders[idx].actionIDs.append(actionID)
            }
        }
    }

    // MARK: Smart detection (master switch -> subordinate checklist)

    private func smartDetectionGroup(palette: PopPalette) -> some View {
        let d = settings.smartDetection
        let flags = [d.detectURLs, d.detectEmails, d.detectPhones, d.detectLocalPaths, d.detectColors, d.detectMath,
                     d.detectTimestamps, d.detectJSON, d.detectJWT, d.detectEncodedText, d.detectCron, d.detectCodeSnippets]
            + (EntityDetector.isAvailable ? [d.detectsEntities] : [])
        let enabledCount = flags.filter { $0 }.count
        return PopSettingsGroup(L("Smart Content Detection", "智能内容识别"), subtitle: L("Detects links, JSON, errors, and more locally in real time. When nothing specific matches, the Smart slot fills based on your app usage habits or optional AI recognition without delaying the Action Bar.", "在本地即时识别链接、JSON、报错等内容并给出快捷动作；未命中特定格式时，按该应用中的常用动作或可选 AI 补上智能推荐位，动作栏弹出不等待 AI。")) {
            PopSettingsRow(
                L("Enable Smart Content Detection", "启用智能内容识别"),
                subtitle: d.isEnabled ? L("\(enabledCount) of \(flags.count) detectors active", "已开启 \(enabledCount) / \(flags.count) 项识别") : L("Off — Smart slot uses usage frequency and row order", "已关闭，智能推荐位按使用频率与排序填充"),
                icon: "sparkles",
                showDivider: d.isEnabled
            ) {
                HStack(spacing: 10) {
                    if d.isEnabled {
                        Button(showSmartDetails ? L("Hide", "收起") : L("Customize", "逐项调整")) { showSmartDetails.toggle() }
                            .buttonStyle(PopInlineButtonStyle(tint: .popAccent))
                            .font(.system(size: 12, weight: .medium))
                    }
                    Toggle(L("Enable Smart Content Detection", "启用智能内容识别"), isOn: $settings.smartDetection.isEnabled)
                        .labelsHidden()
                        .toggleStyle(PopSwitchToggleStyle())
                }
            }

            if d.isEnabled {
                PopSettingsRow(
                    L("AI Intent Recognition", "AI 意图识别"),
                    subtitle: {
                        switch d.aiEngine {
                        case .off: return L("Uses local content detectors and usage habits only", "仅使用本地内容识别与使用习惯")
                        case .onDevice: return AIActionRecognizer.onDeviceUnavailableReason.map { L("Unavailable: \($0)", "暂不可用：\($0)") } ?? L("Runs on-device; selected text never leaves this Mac", "在本机离线运行，选中内容不离开这台 Mac")
                        case .defaultAPI: return L("Sends selected text to your default AI API on each selection (suspected secrets are skipped)", "每次划词将选中内容发给默认 AI 服务判断推荐动作（疑似密钥自动跳过）")
                        }
                    }(),
                    icon: "sparkles",
                    showDivider: showSmartDetails
                ) {
                    PopMenuPicker(selection: $settings.smartDetection.aiEngine, options: AIRecognitionEngine.allCases, width: 170, title: \.title)
                }
            }

            if d.isEnabled && showSmartDetails {
                VStack(alignment: .leading, spacing: 12) {
                    Text(L("Common Content Types", "常用内容类型"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(palette.mutedText)
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 8) {
                        smartCheckbox(L("Web Links & Domains", "网页链接 / 裸域名"), subtitle: L("Open directly in browser", "一键在浏览器中打开"), isOn: $settings.smartDetection.detectURLs, palette: palette)
                        smartCheckbox(L("Email Addresses", "邮箱地址"), subtitle: L("Compose email in one click", "一键唤起邮件撰写"), isOn: $settings.smartDetection.detectEmails, palette: palette)
                        smartCheckbox(L("Phone Numbers", "电话号码"), subtitle: L("Call or FaceTime", "一键拨号或 FaceTime"), isOn: $settings.smartDetection.detectPhones, palette: palette)
                        smartCheckbox(L("Local File & Folder Paths", "本地文件 / 目录路径"), subtitle: L("Reveal in Finder", "在访达中定位显示"), isOn: $settings.smartDetection.detectLocalPaths, palette: palette)
                        smartCheckbox(L("Color Values (#HEX / RGB / HSL)", "颜色色值 (#HEX / RGB / HSL)"), subtitle: L("Inline color swatch & conversion", "动作栏显色与格式转换"), isOn: $settings.smartDetection.detectColors, palette: palette)
                        smartCheckbox(L("Math Expressions", "数学算式求值"), subtitle: L("Show result right on the Action Bar", "直接在动作栏显示计算结果"), isOn: $settings.smartDetection.detectMath, palette: palette)
                        if EntityDetector.isAvailable {
                            smartCheckbox(L("Dates, Places & Units", "日期、地点与单位"), subtitle: L("Calendar, Maps, flights, parcels, conversion", "加日历、看地图、查航班快递、换算"), isOn: $settings.smartDetection.detectsEntities, palette: palette)
                        }
                    }

                    Rectangle().fill(palette.subtleDivider).frame(height: 0.6)

                    Text(L("Developer & Productivity", "开发者与效率工具"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(palette.mutedText)
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 8) {
                        smartCheckbox(L("Unix Timestamps & ISO Dates", "时间戳 / ISO 日期"), subtitle: L("Convert to local readable time", "原位换算可读本地时间"), isOn: $settings.smartDetection.detectTimestamps, palette: palette)
                        smartCheckbox(L("JSON Formatting", "JSON 格式化"), subtitle: L("Pretty-print or format in place", "缩进美化或原地替换"), isOn: $settings.smartDetection.detectJSON, palette: palette)
                        smartCheckbox(L("Offline JWT Inspector", "JWT 离线解析"), subtitle: L("Inspect Header, Payload, and expiry", "查看 Header / Payload 与过期时间"), isOn: $settings.smartDetection.detectJWT, palette: palette)
                        smartCheckbox(L("Base64 & URL Encoding", "Base64 / URL 编码"), subtitle: L("Decode offline in one click", "一键离线解码还原"), isOn: $settings.smartDetection.detectEncodedText, palette: palette)
                        smartCheckbox(L("Cron Expressions", "Cron 定时表达式"), subtitle: L("Translate schedule into plain language", "转换为自然语言执行周期"), isOn: $settings.smartDetection.detectCron, palette: palette)
                        smartCheckbox(L("Code Snippets", "代码片段"), subtitle: L("Recommends Explain instead of Polish", "优先推荐「解释说明」而非润色"), isOn: $settings.smartDetection.detectCodeSnippets, palette: palette)
                    }
                }
                .padding(14)
            }
        }
    }

    private func smartCheckbox(_ title: String, subtitle: String, isOn: Binding<Bool>, palette: PopPalette) -> some View {
        Button {
            isOn.wrappedValue.toggle()
        } label: {
            HStack(spacing: 10) {
                Toggle(title, isOn: isOn)
                    .labelsHidden()
                    .toggleStyle(PopCheckboxToggleStyle(showsLabel: false))
                    .allowsHitTesting(false)
                VStack(alignment: .leading, spacing: 1.5) {
                    Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(palette.primaryText)
                    Text(subtitle).font(.system(size: 11)).foregroundStyle(palette.mutedText)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(palette.elevatedSurface.opacity(0.6), in: RoundedRectangle(cornerRadius: PopRadius.sm, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: PopRadius.sm, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func categoryLabel(_ cat: ActionCategory) -> String {
        switch cat {
        case .builtin: return L("Built-in", "内置")
        case .aiMenu: return L("AI", "AI 入口")
        case .searchMenu: return L("Search", "搜索组")
        case .noteMenu: return L("Notes", "笔记组")
        case .textTransformMenu: return L("Transform", "变换组")
        case .aiPrompt: return L("AI Prompt", "快捷指令")
        case .declarativePlugin: return L("Plugin", "声明式插件")
        case .scriptPlugin: return L("Script Plugin", "脚本插件")
        case .folder: return L("Folder", "文件夹")
        }
    }
}
