import SwiftUI
import AppKit
import CryptoKit
import ImageIO
import UniformTypeIdentifiers

// MARK: - Floating Panel (global shortcut, Spotlight-style)

/// Non-activating key panel: it takes keyboard focus for search/navigation without activating the app,
/// so the app the user was in stays frontmost and regains focus when the panel closes.
@MainActor
public final class CaptureHistoryPanelController {
    public static let shared = CaptureHistoryPanelController()

    private var panel: CaptureHistoryPanel?
    private static let contentSize = CGSize(width: 800, height: 520)
    nonisolated private static let shadowMargin: CGFloat = 10

    private init() {}

    public var isVisible: Bool { panel?.isVisible ?? false }

    public var windowID: CGWindowID? {
        guard let panel, panel.isVisible else { return nil }
        return CGWindowID(panel.windowNumber)
    }

    public func containsPoint(_ pt: CGPoint) -> Bool {
        guard let panel, panel.isVisible else { return false }
        return NSMouseInRect(pt, panel.frame, false)
    }

    public func toggle() {
        isVisible ? close() : show()
    }

    public func show(centeredOn anchorWindow: NSWindow? = nil) {
        let store = RecentCapturesStore.shared
        store.enforcePolicy()
        if store.iCloudSyncEnabled {
            store.syncNow()
        }

        let panel = self.panel ?? CaptureHistoryPanel()
        self.panel = panel
        // Fresh model per open: search, focus and selection always start clean.
        panel.contentView = NSHostingView(rootView: CaptureHistoryBrowserView(
            store: store,
            settings: AppSettings.shared,
            chrome: .floating,
            onClose: { [weak self] in self?.close() }
        ))

        let size = CGSize(
            width: Self.contentSize.width + Self.shadowMargin * 2,
            height: Self.contentSize.height + Self.shadowMargin * 2
        )
        let frame: CGRect
        if let anchorWindow, anchorWindow.isVisible {
            let anchorFrame = anchorWindow.frame
            let screen = anchorWindow.screen
                ?? AXService.screenContaining(appKitPoint: CGPoint(x: anchorFrame.midX, y: anchorFrame.midY))
                ?? NSScreen.main ?? NSScreen.screens.first
            let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
            frame = Self.frameCentered(over: anchorFrame, size: size, visible: visible)
        } else {
            let mouse = NSEvent.mouseLocation
            let screen = AXService.screenContaining(appKitPoint: mouse) ?? NSScreen.main ?? NSScreen.screens.first
            let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
            frame = Self.frameAtCursor(mouse: mouse, size: size, visible: visible)
        }
        panel.setFrame(frame, display: true)
        panel.makeKeyAndOrderFront(nil)
    }

    /// Opens centered over an explicit host window (e.g. when launched from Settings), clamped inside the screen.
    nonisolated static func frameCentered(over anchor: CGRect, size: CGSize, visible: CGRect) -> CGRect {
        let origin = CGPoint(x: anchor.midX - size.width * 0.5, y: anchor.midY - size.height * 0.5)
        return CGRect(origin: origin, size: size).shifted(into: visible)
    }

    /// Opens where the eyes already are (Paco-style): the newest row sits right under the pointer,
    /// then the frame slides back inside the visible area near screen edges.
    nonisolated static func frameAtCursor(mouse: CGPoint, size: CGSize, visible: CGRect) -> CGRect {
        let firstRowCenter = CGPoint(x: shadowMargin + 150, y: shadowMargin + 78) // from the top-left: list column, below the search header
        let origin = CGPoint(x: mouse.x - firstRowCenter.x, y: mouse.y + firstRowCenter.y - size.height)
        return CGRect(origin: origin, size: size).shifted(into: visible)
    }

    public func close() {
        panel?.orderOut(nil)
        panel?.contentView = nil
    }
}

private final class CaptureHistoryPanel: CommandWClosablePanel {
    init() {
        super.init(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .floating
        isMovableByWindowBackground = true
        hidesOnDeactivate = false
        allowsToolTipsWhenApplicationIsInactive = true // non-activating: `.help` stays hidden otherwise
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        isReleasedWhenClosed = false
        onCloseRequest = { CaptureHistoryPanelController.shared.close() } // ⌘W = the panel's ✕
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// Clicking anywhere else dismisses the panel (it is a transient picker, not a document window).
    override func resignKey() {
        super.resignKey()
        if attachedSheet == nil {
            CaptureHistoryPanelController.shared.close()
        }
    }
}

// MARK: - Browser Model (Revision-Memoized Fast Search & Filter)

@MainActor
final class CaptureHistoryBrowserModel: ObservableObject {
    enum Filter: String, CaseIterable, Identifiable {
        case all
        case text
        case image
        case link
        case pinned
        var id: String { rawValue }

        var title: String {
            switch self {
            case .all: return L("All", "全部")
            case .text: return L("Text", "文字")
            case .image: return L("Images", "图片")
            case .link: return L("Links", "链接")
            case .pinned: return L("Pinned", "置顶")
            }
        }
    }

    @Published var query = ""
    @Published var filter: Filter = .all
    @Published var focusedID: UUID?
    @Published var selection: Set<UUID> = []
    /// Two-step batch delete: first click arms, second confirms (no modal sheet, which would steal key focus).
    @Published var isBatchDeleteArmed = false
    @Published var focusSearchRequest = 0
    private var rangeAnchorID: UUID?

    // Memoization cache: avoids re-scanning and re-filtering all rows on focus/selection/unrelated redraws.
    private var cachedStoreID: ObjectIdentifier?
    private var cachedRevision: UInt64 = .max
    private var cachedQuery: String = ""
    private var cachedFilter: Filter = .all
    private var cachedVisible: [CapturePayload] = []

    /// Pinned rows first, then the rest; each group newest first.
    /// Uses precomputed case-folded search index and revision memoization for O(1) repeated body passes.
    func visibleItems(in store: RecentCapturesStore) -> [CapturePayload] {
        let storeID = ObjectIdentifier(store)
        let q = trimmedQuery
        if cachedStoreID == storeID,
           cachedRevision == store.revision,
           cachedQuery == q,
           cachedFilter == filter {
            return cachedVisible
        }

        let foldedTokens: [String] = q.isEmpty
            ? []
            : q.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
                .split(whereSeparator: \.isWhitespace)
                .map(String.init)

        let matches = HistoryItemIndex.matcher(for: foldedTokens)
        var pinned: [CapturePayload] = []
        var recent: [CapturePayload] = []
        pinned.reserveCapacity(min(store.starredIDs.count, store.items.count))
        recent.reserveCapacity(store.items.count)

        for item in store.items {
            let isPinned = store.isStarred(item.id)
            switch filter {
            case .all: break
            case .text: guard item.primaryKind == .text else { continue }
            case .image: guard item.primaryKind == .image else { continue }
            case .link: guard store.indexEntry(for: item).linkURL != nil else { continue }
            case .pinned: guard isPinned else { continue }
            }
            if !foldedTokens.isEmpty && !matches(store.indexEntry(for: item)) {
                continue
            }
            if isPinned {
                pinned.append(item)
            } else {
                recent.append(item)
            }
        }

        let result = pinned + recent
        cachedStoreID = storeID
        cachedRevision = store.revision
        cachedQuery = q
        cachedFilter = filter
        cachedVisible = result
        return result
    }

    var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// The screenshot line the search hit, shown in place of the meta line so a match inside an image explains itself.
    func imageTextMatch(for item: CapturePayload, in store: RecentCapturesStore) -> String? {
        let q = trimmedQuery
        guard !q.isEmpty, item.primaryKind == .image, let text = store.imageTexts[item.id] else { return nil }
        let tokens = q.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !tokens.isEmpty else { return nil }
        let lines = text.split(whereSeparator: \.isNewline)
        if let allMatch = lines.first(where: { line in tokens.allSatisfy { line.localizedCaseInsensitiveContains($0) } }) {
            return String(allMatch.trimmingCharacters(in: .whitespaces).prefix(80))
        }
        return lines.first(where: { line in tokens.contains { line.localizedCaseInsensitiveContains($0) } })
            .map { String($0.trimmingCharacters(in: .whitespaces).prefix(80)) }
    }

    /// 1, 2, 3… on checked rows in the order 合并复制 joins them (list order); empty unless two or more are checked.
    func selectionNumbers(in visible: [CapturePayload]) -> [UUID: Int] {
        guard selection.count > 1 else { return [:] }
        let checked = visible.filter { selection.contains($0.id) }
        return Dictionary(uniqueKeysWithValues: checked.enumerated().map { ($1.id, $0 + 1) })
    }

    /// The focused row, falling back to the first visible row when a search hides the previous focus.
    func effectiveFocus(in visible: [CapturePayload]) -> CapturePayload? {
        visible.first(where: { $0.id == focusedID }) ?? visible.first
    }

    /// Items an action applies to: the checked set if any, otherwise the focused row.
    func targets(in visible: [CapturePayload], store: RecentCapturesStore) -> [CapturePayload] {
        if !selection.isEmpty {
            // Only rows still on screen: a search or filter change must not let a batch act on hidden items.
            return visible.filter { selection.contains($0.id) }
        }
        return effectiveFocus(in: visible).map { [$0] } ?? []
    }

    func click(_ id: UUID, visible: [CapturePayload], command: Bool, shift: Bool) {
        isBatchDeleteArmed = false
        if shift, let anchor = rangeAnchorID ?? focusedID {
            selection.formUnion(Self.range(from: anchor, to: id, in: visible.map(\.id)))
        } else if command {
            toggleCheck(id)
        }
        focusedID = id
        if !shift { rangeAnchorID = id }
    }

    func toggleCheck(_ id: UUID) {
        isBatchDeleteArmed = false
        if selection.contains(id) {
            selection.remove(id)
        } else {
            selection.insert(id)
        }
        rangeAnchorID = id
    }

    func moveFocus(by delta: Int, extendSelection: Bool, visible: [CapturePayload]) {
        guard !visible.isEmpty else { return }
        let current = visible.firstIndex(where: { $0.id == focusedID }) ?? -1
        let next = max(0, min(visible.count - 1, current + delta))
        let nextID = visible[next].id
        if extendSelection {
            if let currentID = focusedID ?? visible.first?.id { selection.insert(currentID) }
            selection.insert(nextID)
        }
        focusedID = nextID
    }

    /// Inclusive id range between two rows of the visible list (order-independent).
    static func range(from a: UUID, to b: UUID, in ids: [UUID]) -> [UUID] {
        guard let i = ids.firstIndex(of: a), let j = ids.firstIndex(of: b) else { return [b] }
        return Array(ids[min(i, j)...max(i, j)])
    }
}

// MARK: - Actions (shared by row hover buttons, context menu, preview footer, batch bar and keyboard)

@MainActor
enum CaptureHistoryActions {
    static func copy(_ items: [CapturePayload], store: RecentCapturesStore? = nil) {
        let store = store ?? .shared
        guard !items.isEmpty, !store.refuseIfRedactionLocked(items) else { return }
        let pb = NSPasteboard.general
        let texts = items.filter { $0.primaryKind == .text }.compactMap(\.text).filter { !$0.isEmpty }
        let images = items.filter { $0.primaryKind == .image }.compactMap { item -> NSImage? in
            guard let url = item.imageURL else { return nil }
            return store.loadNSImage(at: url) ?? CaptureImageCodec.readNSImage(at: url)
        }
        pb.clearContents()
        if texts.isEmpty, !images.isEmpty {
            pb.writeObjects(images)
            ToastHUDController.shared.show(
                message: images.count == 1
                    ? L("Copied image", "已复制图片")
                    : L("Copied \(images.count) images", "已复制 \(images.count) 张图片")
            )
            return
        }
        guard !texts.isEmpty else { return }
        pb.setString(texts.joined(separator: "\n\n"), forType: .string)
        let skipped = items.count - texts.count
        let message: String
        if texts.count == 1 && skipped == 0 {
            message = L("Copied", "已复制")
        } else if skipped > 0 {
            message = L(
                "Merged and copied \(texts.count) text items (skipped \(skipped) image(s))",
                "已合并复制 \(texts.count) 条文字（跳过 \(skipped) 张图片）"
            )
        } else {
            message = L("Merged and copied \(texts.count) text items", "已合并复制 \(texts.count) 条文字")
        }
        ToastHUDController.shared.show(message: message)
    }

    static func open(_ item: CapturePayload, store: RecentCapturesStore? = nil) {
        let store = store ?? .shared
        guard !store.refuseIfRedactionLocked([item]) else { return }
        CaptureHistoryPanelController.shared.close()
        AppCoordinator.shared.replayHistoryItem(item)
    }

    static func pinToDesktop(_ item: CapturePayload, store: RecentCapturesStore? = nil) {
        let store = store ?? .shared
        guard let url = item.imageURL ?? item.fallbackImageURL,
              !store.refuseIfRedactionLocked([item]) else { return }
        CaptureHistoryPanelController.shared.close()
        PinnedImageManager.shared.pinImage(at: url, initialScreenPoint: nil)
    }

    static func saveToNote(_ items: [CapturePayload]) {
        AppCoordinator.shared.saveHistoryItemsToNote(items)
    }

    static func openLink(_ item: CapturePayload) {
        guard let url = item.historyLinkURL else { return }
        CaptureHistoryPanelController.shared.close()
        NSWorkspace.shared.open(url)
    }

    /// Drag a row into another app: the text, or the screenshot file (decrypted lazily when encrypted).
    static func dragProvider(_ item: CapturePayload, store: RecentCapturesStore? = nil) -> NSItemProvider {
        (store ?? .shared).makeDragItemProvider(for: item)
    }

    /// Plaintext screenshots reveal in Finder; encrypted screenshots open a Save Panel so plaintext isn't left in Captures/.
    static func revealOrExportImage(_ item: CapturePayload, store: RecentCapturesStore? = nil) {
        let store = store ?? .shared
        guard let url = item.imageURL ?? item.fallbackImageURL,
              !store.refuseIfRedactionLocked([item]) else { return }
        if !CaptureImageCodec.isEncryptedImage(at: url) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
            return
        }
        let key = store.imageDecryptionKey(for: url)
        let savePanel = NSSavePanel()
        savePanel.allowedContentTypes = [.png]
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        savePanel.nameFieldStringValue = "PopAllInOne_\(formatter.string(from: item.timestamp)).png"
        NSApp.activate(ignoringOtherApps: true)
        savePanel.begin { response in
            guard response == .OK, let dest = savePanel.url else { return }
            try? FileManager.default.removeItem(at: dest)
            if let pngBytes = try? CaptureImageCodec.readPNGData(at: url, key: key) {
                try? pngBytes.write(to: dest, options: .atomic)
                Task { @MainActor in
                    ToastHUDController.shared.show(message: L("Exported decrypted screenshot", "已导出解密截图"))
                }
            }
        }
    }
}

// MARK: - Browser View

public struct CaptureHistoryBrowserView: View {
    public enum Chrome {
        /// Standalone floating history popup window: native surface, Esc / ⌘W closes.
        case floating
    }

    @ObservedObject var store: RecentCapturesStore
    @ObservedObject var settings: AppSettings
    let chrome: Chrome
    let onClose: () -> Void

    @StateObject private var model = CaptureHistoryBrowserModel()
    @FocusState private var searchFocused: Bool
    /// Space toggles it (Paco-style clearer view): several lines per row and bigger thumbnails.
    @AppStorage("captureHistory.expandedRows") private var expandedRows = false

    public init(store: RecentCapturesStore, settings: AppSettings, chrome: Chrome = .floating, onClose: @escaping () -> Void = {}) {
        self.store = store
        self.settings = settings
        self.chrome = chrome
        self.onClose = onClose
    }

    public var body: some View {
        let _ = settings.appLanguage
        let visible = model.visibleItems(in: store)
        let focused = model.effectiveFocus(in: visible)

        VStack(spacing: 0) {
            header(visibleCount: visible.count)
            Divider().opacity(0.6)
            HStack(spacing: 0) {
                list(visible: visible, focusedID: focused?.id, numbers: model.selectionNumbers(in: visible))
                    .frame(width: 340)
                Divider().opacity(0.6)
                preview(focused)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider().opacity(0.6)
            footer(visible: visible)
        }
        .environment(\.locale, settings.effectiveLocale)
        .background(
            HistoryKeyEventMonitor { event in
                handleKey(event, visible: visible)
            }
        )
        .modifier(HistoryChromeModifier(chrome: chrome, preset: settings.appearancePreset))
        .onAppear {
            searchFocused = true
            store.indexImageTexts() // backfill screenshots recorded before text search existed
        }
        .onChange(of: model.focusSearchRequest) { _, _ in
            searchFocused = true
        }
        .onChange(of: model.query) { _, _ in model.isBatchDeleteArmed = false }
        .onChange(of: model.filter) { _, _ in model.isBatchDeleteArmed = false }
        .onChange(of: store.revision) { _, _ in
            // Drop checks for rows that expired or were deleted elsewhere.
            let validIDs = Set(store.items.map(\.id))
            model.selection.formIntersection(validIDs)
        }
    }

    // MARK: Header

    private func header(visibleCount: Int) -> some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField(L("Search text, text in screenshots, source app…", "搜索文字、截图里的字、来源应用…"), text: $model.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14))
                    .focused($searchFocused)
                if !model.query.isEmpty {
                    Button {
                        model.query = ""
                    } label: {
                        PopIconView("circle-x", size: 13, color: .secondary)
                            .frame(width: 20, height: 20)
                    }
                    .buttonStyle(PopTactileButtonStyle(hoverShape: AnyShape(Circle())))
                    .accessibilityLabel(L("Clear Search", "清除搜索"))
                    .help(L("Clear Search", "清除搜索"))
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: PopRadius.sm, style: .continuous))
            .frame(minWidth: 160, maxWidth: 300) // gives way first in the narrower Settings page

            Spacer(minLength: 0) // empty header space drags the panel

            PopSegmentedPicker(selection: $model.filter, options: CaptureHistoryBrowserModel.Filter.allCases, title: \.title)
                .help(L("⌘1–⌘5 to switch filter", "⌘1–⌘5 切换筛选"))

            Button {
                expandedRows.toggle()
            } label: {
                PopIconView(expandedRows ? "chevrons-down-up" : "chevrons-up-down", size: 14, color: .secondary)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PopTactileButtonStyle())
            .accessibilityLabel(expandedRows ? L("Compact Rows", "收起为单行") : L("Expand Rows", "展开每条多行内容"))
            .help(expandedRows ? L("Compact Rows (Space)", "收起为单行（空格）") : L("Expand Rows (Space)", "展开每条多行内容（空格）"))

            Button {
                onClose()
                SettingsWindowController.shared.open(tab: SettingsWindowController.historyTab)
            } label: {
                PopIconView("settings", size: 14, color: .secondary)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PopTactileButtonStyle())
            .accessibilityLabel(L("History Settings", "历史记录设置"))
            .help(L("History Settings", "历史记录设置"))

            PopCloseButton(label: L("Close", "关闭"), action: onClose)
            .help(L("Close (Esc / ⌘W)", "关闭（Esc / ⌘W）"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    // MARK: List

    private func list(visible: [CapturePayload], focusedID: UUID?, numbers: [UUID: Int]) -> some View {
        let pinnedCount = model.filter == .pinned ? 0 : visible.prefix(while: { store.isStarred($0.id) }).count
        let hasAnySelection = !model.selection.isEmpty
        return Group {
            if visible.isEmpty {
                emptyState
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(visible.enumerated()), id: \.element.id) { index, item in
                                if pinnedCount > 0, index == 0 {
                                    sectionLabel(L("Pinned", "置顶"))
                                } else if pinnedCount > 0, index == pinnedCount {
                                    sectionLabel(L("Recent", "最近")).padding(.top, 4)
                                }
                                HistoryRowView(
                                    item: item,
                                    indexEntry: store.indexEntry(for: item),
                                    imageMatch: model.imageTextMatch(for: item, in: store),
                                    imageKey: item.imageURL.flatMap { store.imageDecryptionKey(for: $0) },
                                    isFocused: item.id == focusedID,
                                    isChecked: model.selection.contains(item.id),
                                    isPinned: store.isStarred(item.id),
                                    hasAnySelection: hasAnySelection,
                                    expandedRows: expandedRows,
                                    selectionNumber: numbers[item.id],
                                    onToggleCheck: { model.toggleCheck(item.id) },
                                    onClick: { cmd, shift in
                                        model.click(item.id, visible: visible, command: cmd, shift: shift)
                                    },
                                    onOpen: { CaptureHistoryActions.open(item, store: store) },
                                    onCopy: { CaptureHistoryActions.copy([item], store: store) },
                                    onTogglePin: { store.setStarred(!store.isStarred(item.id), ids: [item.id]) },
                                    onDelete: { store.deleteItem(id: item.id) },
                                    onOpenLink: { CaptureHistoryActions.openLink(item) },
                                    onSaveToNote: { CaptureHistoryActions.saveToNote([item]) },
                                    onPinToDesktop: { CaptureHistoryActions.pinToDesktop(item, store: store) },
                                    onRevealOrExport: { CaptureHistoryActions.revealOrExportImage(item, store: store) },
                                    onDragProvider: { CaptureHistoryActions.dragProvider(item, store: store) }
                                )
                                .id(item.id)
                            }
                        }
                        .padding(6)
                    }
                    .onChange(of: model.focusedID) { _, id in
                        guard let id else { return }
                        withAnimation(.easeOut(duration: 0.12)) {
                            proxy.scrollTo(id, anchor: nil)
                        }
                    }
                }
            }
        }
    }

    private func sectionLabel(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.tertiary)
            .padding(.horizontal, 10)
            .padding(.top, 2)
            .padding(.bottom, 1)
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: store.items.isEmpty ? "clock.arrow.circlepath" : "magnifyingglass")
                .font(.system(size: 26, weight: .light))
                .foregroundStyle(.tertiary)
            Text(store.items.isEmpty ? L("No History Yet", "还没有历史记录") : L("No Matching Items", "没有匹配的记录"))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
            if store.items.isEmpty {
                Text(
                    L(
                        "Select text to open the Action Bar, or press \(settings.shortcutDisplay(for: .smartBrush)) to capture text or screenshots with Screen Brush.",
                        "划词弹出动作栏，或按 \(settings.shortcutDisplay(for: .smartBrush)) 用屏幕画笔取字、圈选截图后，内容会出现在这里"
                    )
                )
                    .font(.system(size: 12))
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
                Text(store.retention.persistsAcrossLaunch
                     ? L("Keeping items for \(store.retention.title); change anytime under Keep in the bottom-right.", "当前保留 \(store.retention.title)，可在右下角「保留」修改")
                     : L("Set to \"This Session Only\": history clears on quit. Change Keep in the bottom-right to persist across launches.", "当前为「仅本次运行」：退出应用后历史清空。想跨重启保留，可在右下角「保留」切换时长"))
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Preview

    @ViewBuilder
    private func preview(_ item: CapturePayload?) -> some View {
        if let item {
            let isStarred = store.isStarred(item.id)
            let entry = store.indexEntry(for: item)
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    PopStatusPill(item.historyKindLabel, tone: .accent)
                    if isStarred {
                        PopStatusPill(L("Pinned", "置顶"), tone: .warning)
                    }
                    Spacer()
                    Text(
                        item.timestamp.formatted(
                            Date.FormatStyle(date: .abbreviated, time: .standard)
                                .locale(settings.effectiveLocale)
                        )
                    )
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }

                previewBody(item)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

                if let qr = item.detectedQRCode, !qr.isEmpty {
                    HStack(spacing: 6) {
                        Image(systemName: "qrcode")
                            .foregroundStyle(.secondary)
                        Text(qr)
                            .font(.system(size: 12, design: .monospaced))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                    }
                }

                Text(entry.detailLine)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)

                HStack(spacing: 6) {
                    previewButton(L("Open", "打开"), symbol: "external-link") { CaptureHistoryActions.open(item, store: store) }
                    previewButton(L("Copy", "复制"), symbol: "copy") { CaptureHistoryActions.copy([item], store: store) }
                    previewIcon(isStarred ? L("Unpin", "取消置顶") : L("Pin", "置顶"), symbol: isStarred ? "pin-off" : "pin") {
                        store.setStarred(!isStarred, ids: [item.id])
                    }
                    if entry.linkURL != nil {
                        previewButton(L("Open Link", "打开链接"), symbol: "link-2") { CaptureHistoryActions.openLink(item) }
                    }
                    previewIcon(L("Save to Notes", "收藏到笔记"), symbol: "builtin.save_to_note") { CaptureHistoryActions.saveToNote([item]) }
                    if item.imageURL != nil || item.fallbackImageURL != nil {
                        previewIcon(L("Float on Desktop", "钉在桌面"), symbol: "picture-in-picture") { CaptureHistoryActions.pinToDesktop(item, store: store) }
                    }
                    Spacer(minLength: 0)
                    previewIcon(L("Delete", "删除"), symbol: "trash", role: .destructive) { store.deleteItem(id: item.id) }
                }
            }
            .padding(14)
        } else {
            Color.clear
        }
    }

    @ViewBuilder
    private func previewBody(_ item: CapturePayload) -> some View {
        if item.primaryKind == .image, let url = item.imageURL {
            VStack(alignment: .leading, spacing: 8) {
                HistoryPreviewImageView(url: url, key: store.imageDecryptionKey(for: url))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: PopRadius.md, style: .continuous))
                    .clipShape(RoundedRectangle(cornerRadius: PopRadius.md, style: .continuous))
                    .onDrag { CaptureHistoryActions.dragProvider(item, store: store) }

                // What search reads in the screenshot, selectable so a line can be copied without OCR again.
                if let text = store.imageTexts[item.id], !text.isEmpty {
                    ScrollView(.vertical) {
                        Text(text)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                            .padding(8)
                    }
                    .frame(maxHeight: 72)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: PopRadius.sm, style: .continuous))
                    .help(L("Recognized text in screenshot (used for search)", "截图里识别到的文字（用于搜索）"))
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                ScrollView(.vertical) {
                    Text(item.text ?? "")
                        .font(.system(size: 14))
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .padding(.vertical, 10)
                        .padding(.horizontal, 14)
                }
                // Marked the way it was picked: blue for a selection, highlighter for Screen Brush.
                .background((item.source == .brushOCR ? PopMarkedText.highlighter : Color.accentColor).opacity(0.1))
                .overlay(alignment: .leading) {
                    Rectangle().fill(item.source == .brushOCR ? PopMarkedText.highlighter : Color.accentColor).frame(width: 3)
                }
                .clipShape(RoundedRectangle(cornerRadius: PopRadius.xs, style: .continuous))

                // OCR results keep the smeared region so the user can verify what was read.
                if let fallback = item.fallbackImageURL {
                    HistoryPreviewImageView(url: fallback, key: store.imageDecryptionKey(for: fallback))
                        .frame(maxHeight: 80, alignment: .leading)
                        .clipShape(RoundedRectangle(cornerRadius: PopRadius.xs, style: .continuous))
                        .help(L("Original captured OCR region", "识别区域原图"))
                }
            }
        }
    }

    private func previewButton(_ title: String, symbol: String, role: ButtonRole? = nil, action: @escaping () -> Void) -> some View {
        Button(role: role, action: action) {
            Label(title, kubai: symbol, size: 13)
                .font(.system(size: 12, weight: .medium))
        }
        .buttonStyle(PopSecondaryButtonStyle())
        .controlSize(.small)
    }

    /// Icon only: five labels do not fit under the picture, and cut-off words say less than an icon with a tip.
    private func previewIcon(_ title: String, symbol: String, role: ButtonRole? = nil, action: @escaping () -> Void) -> some View {
        Button(role: role, action: action) {
            PopIconView(symbol, size: 14, color: role == .destructive ? .red : .primary)
        }
        .buttonStyle(PopSecondaryButtonStyle())
        .controlSize(.small)
        .help(title)
        .accessibilityLabel(title)
    }

    // MARK: Footer (hints / status / batch bar)

    @ViewBuilder
    private func footer(visible: [CapturePayload]) -> some View {
        HStack(spacing: 8) {
            if model.selection.isEmpty {
                Group {
                    keyHint("↑↓", L("Select", "选择"))
                    keyHint("↩", L("Open", "打开"))
                    keyHint("⌘P", L("Pin", "置顶"))
                    keyHint("Esc", L("Close", "关闭"))
                }
                Spacer()
                if store.isPersistenceBlocked {
                    Text(L("Keychain unavailable; memory-only", "钥匙串不可用，仅存内存"))
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                } else if store.retention.persistsAcrossLaunch {
                    encryptionBadge
                }
                if store.iCloudSyncEnabled {
                    iCloudSyncFooterIndicator
                }
                Text(L("Keep", "保留"))
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                PopMenuPicker(selection: $settings.historyRetention, options: retentionChoices) { retention in
                    let doomed = store.expiringCount(under: retention)
                    return doomed > 0
                        ? L("\(retention.title) (deletes \(doomed))", "\(retention.title)（将删除 \(doomed) 条）")
                        : retention.title
                }
                .help(L("How long history is kept; pinned items never expire", "历史保存多久；置顶的记录不会过期"))
                Text(L("\(store.items.count) items", "共 \(store.items.count) 条"))
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
            } else {
                batchBar(visible: visible)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
    }

    private var encryptionBadge: some View {
        Image(systemName: store.encryptionEnabled ? "lock.fill" : "lock.open")
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(store.encryptionEnabled ? Color.secondary : Color.orange)
            .help(store.encryptionEnabled
                  ? L("History and screenshots are encrypted with AES-256, with WAL and automatic backup protection", "历史记录与截图已开启 AES-256 加密，并启用 WAL 与自动备份防丢失")
                  : L("History encryption is currently off (saved as 0600 plaintext); enable in Settings", "当前未开启历史加密（0600 权限明文保存），可在设置中开启"))
    }

    @ViewBuilder
    private var iCloudSyncFooterIndicator: some View {
        switch store.iCloudSyncState {
        case .syncing, .downloading:
            HStack(spacing: 4) {
                ProgressView().controlSize(.mini)
                Text(store.iCloudSyncState == .downloading ? L("Downloading", "等待下载") : L("Syncing", "同步中"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        case .synced(let date, _):
            let timeStr = date.formatted(
                Date.FormatStyle(date: .omitted, time: .shortened)
                    .locale(settings.effectiveLocale)
            )
            Image(systemName: "icloud.and.arrow.up")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .help(L("iCloud synced (\(timeStr))", "iCloud 已同步（\(timeStr)）"))
        case .needsUnlock:
            Button {
                onClose()
                SettingsWindowController.shared.open(tab: SettingsWindowController.generalTab)
            } label: {
                Text(L("iCloud Locked", "iCloud 待解锁"))
                    .font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(PopInlineButtonStyle(tint: .orange))
            .help(L("Open Settings › General › iCloud Sync to enter your sync key or passphrase", "前往「设置 › 通用 › iCloud 同步」输入同步密钥或口令"))
        case .encryptionModeMismatch:
            Button {
                onClose()
                SettingsWindowController.shared.open(tab: SettingsWindowController.generalTab)
            } label: {
                Text(L("Encryption Mismatch", "加密模式不一致"))
                    .font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(PopInlineButtonStyle(tint: .orange))
            .help(L("Open Settings › General › iCloud Sync to resolve the encryption mode mismatch", "前往「设置 › 通用 › iCloud 同步」处理加密模式冲突"))
        case .incompatibleVersion(let v):
            Button {
                onClose()
                SettingsWindowController.shared.open(tab: SettingsWindowController.generalTab)
            } label: {
                Text(L("Update Needed (v\(v))", "同步需升级 (v\(v))"))
                    .font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(PopInlineButtonStyle(tint: .orange))
            .help(L("Cloud vault was written by a newer version of PopAllInOne; sync paused safely", "云端同步库来自更新版本的 PopAllInOne，已安全暂停"))
        case .unavailable(let reason), .error(let reason):
            Image(systemName: "exclamationmark.icloud")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.orange)
                .help(L("iCloud Sync: \(reason)", "iCloud 同步：\(reason)"))
        case .disabled:
            EmptyView()
        }
    }

    /// The four lengths offered in the panel; an older choice (This Session Only / 1 Hour) stays listed while it is current.
    private var retentionChoices: [HistoryRetention] {
        let offered: [HistoryRetention] = [.oneDay, .oneWeek, .oneMonth, .forever]
        return offered.contains(settings.historyRetention) ? offered : [settings.historyRetention] + offered
    }

    private func batchBar(visible: [CapturePayload]) -> some View {
        let selected = visible.filter { model.selection.contains($0.id) } // hidden checked rows are left alone
        let selectedIDs = Set(selected.map(\.id))
        let allStarred = !selected.isEmpty && selected.allSatisfy { store.isStarred($0.id) }
        return HStack(spacing: 6) {
            Text(L("\(selected.count) selected", "已选 \(selected.count) 项"))
                .font(.system(size: 12, weight: .semibold))
                .monospacedDigit()
            Button(L("Select All", "全选")) {
                model.selection.formUnion(visible.map(\.id))
            }
            .buttonStyle(PopSecondaryButtonStyle())
            .controlSize(.small)
            .disabled(visible.allSatisfy { model.selection.contains($0.id) })
            Spacer()
            previewButton(L("Merge & Copy", "合并复制"), symbol: "copy") { CaptureHistoryActions.copy(selected, store: store) }
            previewButton(L("Save to Notes", "收藏到笔记"), symbol: "builtin.save_to_note") { CaptureHistoryActions.saveToNote(selected) }
            previewButton(allStarred ? L("Unpin", "取消置顶") : L("Pin", "置顶"), symbol: allStarred ? "pin-off" : "pin") {
                store.setStarred(!allStarred, ids: selectedIDs)
            }
            Button(role: .destructive) {
                if model.isBatchDeleteArmed {
                    store.deleteItems(ids: selectedIDs)
                    model.selection.subtract(selectedIDs)
                    model.isBatchDeleteArmed = false
                } else {
                    model.isBatchDeleteArmed = true
                }
            } label: {
                Label(
                    model.isBatchDeleteArmed
                        ? L("Confirm Delete (\(selected.count))", "确认删除 \(selected.count) 项")
                        : L("Delete", "删除"),
                    kubai: "trash",
                    size: 13,
                    color: model.isBatchDeleteArmed ? .red : .primary
                )
                    .font(.system(size: 12, weight: model.isBatchDeleteArmed ? .bold : .medium))
                    .foregroundStyle(model.isBatchDeleteArmed ? Color.red : Color.primary)
            }
            .buttonStyle(PopSecondaryButtonStyle())
            .controlSize(.small)
            Button(L("Cancel", "取消")) {
                model.selection.removeAll()
                model.isBatchDeleteArmed = false
            }
            .buttonStyle(PopSecondaryButtonStyle())
            .controlSize(.small)
            .keyboardShortcut(.cancelAction)
        }
    }

    private func keyHint(_ key: String, _ label: String) -> some View {
        HStack(spacing: 4) {
            Text(key)
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .padding(.horizontal, 5)
                .padding(.vertical, 1.5)
                .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            Text(label)
                .font(.system(size: 11))
        }
        .foregroundStyle(.secondary)
    }

    // MARK: Keyboard

    /// Returns true when consumed. Plain typing (and ⌫ without ⌘) always flows into the search field.
    private func handleKey(_ event: NSEvent, visible: [CapturePayload]) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        let targets = model.targets(in: visible, store: store)
        // While the search field holds text and nothing is explicitly selected, text-editing shortcuts
        // (⌘⌫ delete to line start, ⌘A, ⌘C on a field selection) belong to the field, not to the history list.
        let fieldEditor = event.window?.firstResponder as? NSTextView
        let editingQuery = fieldEditor != nil && !model.query.isEmpty && model.selection.isEmpty
        if editingQuery, flags == .command, [51, 117].contains(event.keyCode) { return false }
        if let fieldEditor, flags == .command, ["a", "c"].contains(key), fieldEditor.selectedRange().length > 0 {
            return false
        }

        switch event.keyCode {
        case 49: // Space: a leading space is never a useful search, so an empty field lets it toggle the clearer view
            // Never steal a space typed into another field of the Settings window.
            guard flags.isEmpty, model.query.isEmpty, searchFocused || fieldEditor == nil else { return false }
            expandedRows.toggle()
            return true
        case 125, 126: // ↓ ↑
            guard !flags.contains(.command) else { return false }
            model.moveFocus(by: event.keyCode == 125 ? 1 : -1, extendSelection: flags.contains(.shift), visible: visible)
            return true
        case 36, 76: // ↩
            if let item = model.effectiveFocus(in: visible) { CaptureHistoryActions.open(item, store: store) }
            return true
        case 53: // Esc
            if model.isBatchDeleteArmed {
                model.isBatchDeleteArmed = false
            } else if !model.selection.isEmpty {
                model.selection.removeAll()
            } else if !model.query.isEmpty {
                model.query = ""
            } else {
                onClose()
            }
            return true
        case 51, 117: // ⌘⌫ / ⌘⌦
            guard flags == .command, !targets.isEmpty else { return false }
            if targets.count == 1 {
                store.deleteItem(id: targets[0].id)
                model.selection.removeAll()
            } else if model.isBatchDeleteArmed {
                store.deleteItems(ids: Set(targets.map(\.id)))
                model.selection.removeAll()
                model.isBatchDeleteArmed = false
            } else {
                model.isBatchDeleteArmed = true
            }
            return true
        default:
            break
        }

        guard flags == .command else { return false }
        switch key {
        case "c":
            CaptureHistoryActions.copy(targets, store: store)
        case "a":
            model.selection.formUnion(visible.map(\.id))
        case "p":
            let allPinned = !targets.isEmpty && targets.allSatisfy { store.isStarred($0.id) }
            store.setStarred(!allPinned, ids: Set(targets.map(\.id)))
        case "r":
            if let item = model.effectiveFocus(in: visible) { CaptureHistoryActions.openLink(item) }
        case "1", "2", "3", "4", "5":
            let filters = CaptureHistoryBrowserModel.Filter.allCases
            model.filter = filters[min(filters.count, Int(key) ?? 1) - 1]
        case "s":
            CaptureHistoryActions.saveToNote(targets)
        case "f":
            model.focusSearchRequest += 1
        case "o":
            if let item = model.effectiveFocus(in: visible) { CaptureHistoryActions.open(item, store: store) }
        default:
            return false
        }
        return true
    }
}

// MARK: - Isolated Row View (Hover Never Re-Renders Sibling Rows)

private struct HistoryRowView: View {
    let item: CapturePayload
    let indexEntry: HistoryItemIndex
    let imageMatch: String?
    let imageKey: SymmetricKey?
    let isFocused: Bool
    let isChecked: Bool
    let isPinned: Bool
    let hasAnySelection: Bool
    let expandedRows: Bool
    let selectionNumber: Int?
    let onToggleCheck: () -> Void
    let onClick: (Bool, Bool) -> Void
    let onOpen: () -> Void
    let onCopy: () -> Void
    let onTogglePin: () -> Void
    let onDelete: () -> Void
    let onOpenLink: () -> Void
    let onSaveToNote: () -> Void
    let onPinToDesktop: () -> Void
    let onRevealOrExport: () -> Void
    let onDragProvider: () -> NSItemProvider

    @State private var isHovered = false

    var body: some View {
        let secondary = Color.secondary

        HStack(alignment: expandedRows ? .top : .center, spacing: 10) {
            HistoryThumbnail(item: item, imageKey: imageKey, side: expandedRows ? 56 : 36)
                // On the picture's corner, and only when it is of use: a column of empty circles reads as a to-do list.
                .overlay(alignment: .topLeading) {
                    if isHovered || hasAnySelection { checkbox.offset(x: -7, y: -7) }
                }

            VStack(alignment: .leading, spacing: 3) {
                Text(expandedRows ? indexEntry.expandedTitle : indexEntry.listTitle)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(expandedRows ? 6 : 2)
                    .accessibilityAction(named: L("Select", "选择"), onToggleCheck)
                Text(imageMatch.map { L("Text in image: \($0)", "图中文字：\($0)") } ?? indexEntry.metaLine)
                    .font(.system(size: 11))
                    .foregroundStyle(secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if isHovered {
                HStack(spacing: 2) {
                    rowIconButton("copy", help: L("Copy (⌘C)", "复制（⌘C）"), tint: secondary, action: onCopy)
                    rowIconButton("external-link", help: L("Open (↩)", "打开（↩）"), tint: secondary, action: onOpen)
                    rowIconButton(
                        isPinned ? "pin-off" : "pin",
                        help: isPinned
                            ? L("Unpin (⌘P)", "取消置顶（⌘P）")
                            : L("Pin (⌘P): pinned items stay at the top and never expire", "置顶（⌘P）：置顶的记录排在最前，不会过期"),
                        tint: secondary,
                        action: onTogglePin
                    )
                    rowIconButton("trash", help: L("Delete (⌘⌫)", "删除（⌘⌫）"), tint: secondary, action: onDelete)
                }
                .transition(.opacity)
            } else {
                Text(item.timestamp.historyRelativeLabel)
                    .font(.system(size: 11))
                    .foregroundStyle(secondary.opacity(0.8))
                    .monospacedDigit()
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, expandedRows ? 8 : 6)
        .background(
            RoundedRectangle(cornerRadius: PopRadius.sm, style: .continuous)
                .fill(rowFill)
        )
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onTapGesture {
            let flags = NSEvent.modifierFlags
            if NSApp.currentEvent?.clickCount == 2, !flags.contains(.command), !flags.contains(.shift) {
                onOpen()
                return
            }
            onClick(flags.contains(.command), flags.contains(.shift))
        }
        .onDrag { onDragProvider() }
        .contextMenu {
            Button(L("Open", "打开"), action: onOpen)
            Button(L("Copy", "复制"), action: onCopy)
            Button(isPinned ? L("Unpin", "取消置顶") : L("Pin (Never Expires)", "置顶（不会过期）"), action: onTogglePin)
            if indexEntry.linkURL != nil {
                Button(L("Open Link in Browser", "在浏览器打开链接"), action: onOpenLink)
            }
            Button(L("Save to Notes", "收藏到笔记"), action: onSaveToNote)
            if let imgURL = item.imageURL ?? item.fallbackImageURL {
                Divider()
                Button(L("Float on Desktop", "钉在桌面"), action: onPinToDesktop)
                Button(
                    CaptureImageCodec.isEncryptedImage(at: imgURL)
                        ? L("Export Screenshot…", "导出截图…")
                        : L("Reveal Screenshot in Finder", "在访达中显示截图"),
                    action: onRevealOrExport
                )
            }
            Divider()
            Button(isChecked ? L("Uncheck", "取消勾选") : L("Check", "勾选"), action: onToggleCheck)
            Button(L("Delete", "删除"), role: .destructive, action: onDelete)
        }
    }

    private var checkbox: some View {
        Button(action: onToggleCheck) {
            Group {
                if let number = selectionNumber {
                    Text("\(number)")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .frame(width: 16, height: 16)
                        .background(Color.accentColor, in: Circle())
                } else {
                    PopIconView(isChecked ? "circle-check" : "circle", size: 15, color: isChecked ? .popAccent : Color.primary.opacity(0.55))
                        .background(Color(nsColor: .windowBackgroundColor), in: Circle())
                }
            }
            .frame(width: 22, height: 22)
            .contentShape(Circle())
        }
        .buttonStyle(PopTactileButtonStyle(hoverShape: AnyShape(Circle())))
        .accessibilityLabel(L("Select", "选择"))
        .help(L("Select (⌘-click to multi-select · ⇧-click for range)", "选择（⌘ 点击多选 · ⇧ 点击连选）"))
    }

    /// Same tint as selected text, like the other lists: the picture and the app icon keep their own colours.
    private var rowFill: Color {
        if isFocused { return Color.accentColor.opacity(0.2) }
        if isChecked { return Color.accentColor.opacity(0.10) }
        if isHovered { return Color.primary.opacity(0.06) }
        return .clear
    }

    private func rowIconButton(_ key: String, help: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            PopIconView(key, size: 13, color: tint)
                .frame(width: 22, height: 22)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(PopTactileButtonStyle(hoverShape: AnyShape(RoundedRectangle(cornerRadius: 5, style: .continuous))))
        .accessibilityLabel(help)
        .help(help)
    }
}

// MARK: - Chrome

private struct HistoryChromeModifier: ViewModifier {
    let chrome: CaptureHistoryBrowserView.Chrome
    let preset: AppearancePreset

    func body(content: Content) -> some View {
        switch chrome {
        case .floating:
            content
                .popNativeSurface(preset: preset, shape: .roundedCard(PopRadius.xl))
                .padding(10)
        }
    }
}

// MARK: - Async Thumbnails & Previews (Zero Main-Thread Image Decode + Transparent Decryption)

struct HistoryThumbnail: View {
    let item: CapturePayload
    let imageKey: SymmetricKey?
    var side: CGFloat = 36
    @State private var image: NSImage?

    /// What was captured, seen at a glance: the picture, the colour itself, or the app the words came from.
    var body: some View {
        let url = item.primaryKind == .image ? item.imageURL : nil
        ZStack {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else if url == nil, let color = item.historyColor {
                Rectangle().fill(color)
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.primary.opacity(0.14)))
            } else if url == nil, let icon = PopSourceAppIcon.image(for: item.sourceBundleID) {
                Image(nsImage: icon).resizable().interpolation(.high).frame(width: 32, height: 32)
            } else {
                Rectangle().fill(Color.primary.opacity(0.06))
                Image(systemName: item.historyKindSymbol)
                    .font(.system(size: 13))
                    .foregroundStyle(Color.secondary)
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .task(id: url) {
            if let url {
                image = await HistoryThumbnailCache.shared.thumbnail(for: url, key: imageKey)
            } else {
                image = nil
            }
        }
    }
}

/// Asynchronous high-res preview: instant cache hit or thumbnail placeholder while decoding off main thread.
private struct HistoryPreviewImageView: View {
    let url: URL
    let key: SymmetricKey?
    @State private var image: NSImage?

    var body: some View {
        let displayImage = image ?? HistoryThumbnailCache.shared.cachedPreview(for: url) ?? HistoryThumbnailCache.shared.cachedThumbnail(for: url)
        Group {
            if let displayImage {
                Image(nsImage: displayImage)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
            } else {
                ZStack {
                    Color.clear
                    ProgressView().controlSize(.small)
                }
            }
        }
        .task(id: url) {
            image = await HistoryThumbnailCache.shared.preview(for: url, key: key)
        }
    }
}

@MainActor
final class HistoryThumbnailCache {
    static let shared = HistoryThumbnailCache()

    private let cache: NSCache<NSURL, NSImage> = {
        let c = NSCache<NSURL, NSImage>()
        c.countLimit = 400
        c.totalCostLimit = 20 * 1024 * 1024 // ~20 MB cap
        return c
    }()

    private let previews: NSCache<NSURL, NSImage> = {
        let c = NSCache<NSURL, NSImage>()
        c.countLimit = 8
        c.totalCostLimit = 32 * 1024 * 1024 // ~32 MB cap
        return c
    }()

    func invalidate(url: URL) {
        let key = url as NSURL
        cache.removeObject(forKey: key)
        previews.removeObject(forKey: key)
    }

    func invalidateAll() {
        cache.removeAllObjects()
        previews.removeAllObjects()
    }

    func cachedThumbnail(for url: URL) -> NSImage? {
        cache.object(forKey: url as NSURL)
    }

    func cachedPreview(for url: URL) -> NSImage? {
        previews.object(forKey: url as NSURL)
    }

    /// Async off-main-thread preview decode (downsampled to 1600px max edge for crisp Retina display without OOM).
    func preview(for url: URL, key: SymmetricKey? = nil) async -> NSImage? {
        if let hit = previews.object(forKey: url as NSURL) { return hit }
        let resolvedKey = key ?? RecentCapturesStore.shared.imageDecryptionKey(for: url)
        let cgImage = await Task.detached(priority: .userInitiated) { () -> CGImage? in
            CaptureImageCodec.readThumbnail(at: url, maxPixelSize: 1600, key: resolvedKey)
        }.value
        guard let cgImage else { return nil }
        let image = NSImage(cgImage: cgImage, size: .zero)
        let cost = cgImage.bytesPerRow * cgImage.height
        previews.setObject(image, forKey: url as NSURL, cost: cost)
        return image
    }

    func thumbnail(for url: URL, key: SymmetricKey? = nil) async -> NSImage? {
        if let hit = cache.object(forKey: url as NSURL) { return hit }
        let resolvedKey = key ?? RecentCapturesStore.shared.imageDecryptionKey(for: url)
        let cgImage = await Task.detached(priority: .userInitiated) { () -> CGImage? in
            CaptureImageCodec.readThumbnail(at: url, maxPixelSize: 128, key: resolvedKey)
        }.value
        guard let cgImage else { return nil }
        let image = NSImage(cgImage: cgImage, size: .zero)
        let cost = cgImage.bytesPerRow * cgImage.height
        cache.setObject(image, forKey: url as NSURL, cost: cost)
        return image
    }
}

// MARK: - Window-Scoped Key Monitor

/// Local keyDown monitor limited to the hosting window, so the embedded Settings page never
/// intercepts keys typed into other Settings tabs or other windows.
private struct HistoryKeyEventMonitor: NSViewRepresentable {
    let handler: (NSEvent) -> Bool

    func makeNSView(context: Context) -> MonitorView {
        let view = MonitorView()
        view.handler = handler
        return view
    }

    func updateNSView(_ nsView: MonitorView, context: Context) {
        nsView.handler = handler
    }

    static func dismantleNSView(_ nsView: MonitorView, coordinator: ()) {
        nsView.stopMonitoring()
    }

    final class MonitorView: NSView {
        var handler: ((NSEvent) -> Bool)?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopMonitoring()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let window = self.window, event.window === window, window.isKeyWindow,
                      window.attachedSheet == nil else { return event }
                return (self.handler?(event) ?? false) ? nil : event
            }
        }

        // Keyboard-only: let clicks fall through to the window-drag background beneath.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func stopMonitoring() {
            if let monitor {
                NSEvent.removeMonitor(monitor)
            }
            monitor = nil
        }
    }
}

// MARK: - Display Helpers

extension CapturePayload {
    var historyKindLabel: String {
        HistoryItemIndex.kindLabel(for: self)
    }

    /// The colour, when the whole text is one colour value.
    var historyColor: Color? {
        guard primaryKind == .text, let text, text.utf8.count <= 64, let c = SmartContentDetector.detectColor(text) else { return nil }
        return Color(.sRGB, red: c.r, green: c.g, blue: c.b, opacity: c.a)
    }

    var historyKindSymbol: String {
        switch source {
        case .brushOCR: return "text.viewfinder"
        case .brushLasso: return "photo"
        case .mouseSelection: return "cursorarrow.click.2"
        case .keyboardSelection: return "keyboard"
        case .historyReplay: return "clock"
        }
    }

    var historyListTitle: String {
        HistoryItemIndex.buildListTitle(for: self)
    }

    /// Expanded rows keep the line breaks so a list or address reads as it was.
    var historyExpandedTitle: String {
        HistoryItemIndex.buildExpandedTitle(for: self, listTitle: historyListTitle)
    }

    /// A text item that is one link, or a screenshot whose QR code is a web link.
    var historyLinkURL: URL? {
        HistoryItemIndex.buildLinkURL(for: self)
    }

    var historyMetaLine: String {
        var parts = [historyKindLabel]
        if let app = sourceAppName, !app.isEmpty { parts.append(app) }
        if primaryKind == .text, let text { parts.append(L("\(text.count) chars", "\(text.count) 字")) }
        return parts.joined(separator: " · ")
    }

    var historyDetailLine: String {
        var parts: [String] = []
        if let app = sourceAppName, !app.isEmpty { parts.append(L("From: \(app)", "来源：\(app)")) }
        if primaryKind != .image, let text {
            let lines = max(1, text.split(whereSeparator: \.isNewline).count)
            parts.append(L("\(text.count) chars · \(lines) lines", "\(text.count) 字 · \(lines) 行"))
        }
        return parts.joined(separator: L("  ·  ", "　"))
    }
}

extension Date {
    /// "Just now / 5m ago / 14:32 / Yesterday / Dec 3" — compact enough for a list row.
    var historyRelativeLabel: String {
        let elapsed = Date().timeIntervalSince(self)
        if elapsed < 60 { return L("Just now", "刚刚") }
        if elapsed < 3600 {
            let mins = Int(elapsed / 60)
            return L("\(mins)m ago", "\(mins) 分钟前")
        }
        let calendar = Calendar.current
        let loc = PopLocalization.isChinese ? Locale(identifier: "zh-Hans") : Locale(identifier: "en_US")
        if calendar.isDateInToday(self) {
            return formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(loc))
        }
        if calendar.isDateInYesterday(self) { return L("Yesterday", "昨天") }
        return formatted(Date.FormatStyle.dateTime.month().day().locale(loc))
    }
}
