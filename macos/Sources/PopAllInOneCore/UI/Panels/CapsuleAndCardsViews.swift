import SwiftUI
import AppKit
import CoreImage
import UniformTypeIdentifiers

// MARK: - AI Quick Route Option Shown under "Send to"

public struct AIRouteMenuItem: Identifiable {
    public let id: String
    public let title: String
    public let subtitle: String
    public let symbolName: String
    public let trustBadge: AITrustBadge
    /// What this send carries (e.g. "文字 120 字 · 截图 1 张"); same for every route built for one payload.
    public let material: String
    /// The answer comes back to us (API, headless CLI), so it can fill a panel or replace the selection. False when another app or a terminal takes over.
    public let answersHere: Bool
    /// An AI app on this Mac, as opposed to its website.
    public let isInstalledApp: Bool
    /// The answer to the plugin's `ask:`, for a route that runs a plugin's program.
    var pluginAnswer: String?
    static let pluginPrefix = "route.plugin."
    /// The plugin that this route runs.
    var pluginID: String? { id.hasPrefix(Self.pluginPrefix) ? String(id.dropFirst(Self.pluginPrefix.count)) : nil }
    var isPlugin: Bool { pluginID != nil }

    public init(id: String, title: String, subtitle: String, symbolName: String, trustBadge: AITrustBadge, material: String = "", answersHere: Bool = false, isInstalledApp: Bool = false) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.symbolName = symbolName
        self.trustBadge = trustBadge
        self.material = material
        self.answersHere = answersHere
        self.isInstalledApp = isInstalledApp
    }
}

// MARK: - Native NSMenu Presenter Helper (Immune to Non-Activating NSPanel Dismissal!)

@MainActor
public final class NativeFloatingMenuHelper: NSObject {
    public static let shared = NativeFloatingMenuHelper()
    private var handlers: [() -> Void] = []
    private weak var openMenu: NSMenu?
    private var anchorRow: CGRect = .null
    private var anchorBar: CGRect = .null

    public struct MenuEntry {
        public let title: String
        public let subtitle: String?
        public let symbol: String?
        /// Used instead of `symbol`.
        public var image: NSImage?
        public let isSeparator: Bool
        public var isHeader = false
        public var children: [MenuEntry] = []
        public let action: () -> Void

        public init(title: String, subtitle: String? = nil, symbol: String? = nil, image: NSImage? = nil, action: @escaping () -> Void) {
            self.image = image
            self.title = title
            self.subtitle = subtitle
            self.symbol = symbol
            self.isSeparator = false
            self.action = action
        }

        public static var separator: MenuEntry {
            MenuEntry(isSeparator: true)
        }

        /// An item that opens a nested menu.
        public static func submenu(_ title: String, symbol: String? = nil, _ children: [MenuEntry]) -> MenuEntry {
            var entry = MenuEntry(title: title, symbol: symbol, action: {})
            entry.children = children
            return entry
        }

        /// A non-clickable caption line.
        public static func header(_ title: String) -> MenuEntry {
            var entry = MenuEntry(title: title, action: {})
            entry.isHeader = true
            return entry
        }

        private init(isSeparator: Bool) {
            self.title = ""
            self.subtitle = nil
            self.symbol = nil
            self.isSeparator = isSeparator
            self.action = {}
        }
    }

    /// With `anchor`, the menu drops below it (above when the screen ends) and closes once the pointer slides
    /// sideways onto a neighbouring capsule button, like a menu bar; without, it opens at the pointer.
    public func presentEntries(_ entries: [MenuEntry], below anchor: NSView? = nil) {
        handlers.removeAll()
        let menu = buildMenu(entries)
        guard let anchor, let window = anchor.window else {
            menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
            return
        }
        let row = window.convertToScreen(anchor.convert(anchor.bounds, to: nil))
        let floor = window.screen?.visibleFrame.minY ?? -.greatestFiniteMagnitude
        let fitsBelow = row.minY - 4 - menu.size.height >= floor
        let origin = NSPoint(x: row.minX, y: fitsBelow ? row.minY - 4 : row.maxY + 4 + menu.size.height)

        openMenu = menu
        anchorRow = row
        anchorBar = window.frame
        // `.common` includes the event-tracking mode the open menu runs in.
        let watcher = Timer(timeInterval: 0.08, target: self, selector: #selector(closeIfPointerSlidSideways), userInfo: nil, repeats: true)
        RunLoop.main.add(watcher, forMode: .common)
        menu.popUp(positioning: nil, at: origin, in: nil)
        watcher.invalidate()
    }

    @objc private func closeIfPointerSlidSideways() {
        let p = NSEvent.mouseLocation
        if p.y >= anchorRow.minY, p.y <= anchorRow.maxY, p.x >= anchorBar.minX, p.x <= anchorBar.maxX, !anchorRow.contains(p) {
            openMenu?.cancelTracking()
        }
    }

    private func buildMenu(_ entries: [MenuEntry]) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for entry in entries {
            if entry.isSeparator {
                menu.addItem(.separator())
                continue
            }
            if entry.isHeader {
                menu.addItem(.sectionHeader(title: entry.title))
                continue
            }
            let mi = NSMenuItem(title: entry.title, action: nil, keyEquivalent: "")
            if let subtitle = entry.subtitle, !subtitle.isEmpty {
                if #available(macOS 14.4, *) {
                    mi.subtitle = subtitle
                } else {
                    mi.title = "\(entry.title) · \(subtitle)"
                }
            }
            if let image = entry.image {
                mi.image = image
            } else if let symbol = entry.symbol,
               let img = NSImage(systemSymbolName: symbol, accessibilityDescription: entry.title) ?? ActionIcon.parse(symbol).menuImage {
                img.isTemplate = true
                mi.image = img
            }
            if entry.children.isEmpty {
                mi.action = #selector(handleMenuSelection(_:))
                mi.target = self
                mi.tag = handlers.count
                handlers.append(entry.action)
            } else {
                mi.submenu = buildMenu(entry.children)
            }
            menu.addItem(mi)
        }
        return menu
    }

    public func presentMenu(items: [(title: String, subtitle: String?, symbol: String?, action: () -> Void)]) {
        presentEntries(items.map { MenuEntry(title: $0.title, subtitle: $0.subtitle, symbol: $0.symbol, action: $0.action) })
    }

    @objc private func handleMenuSelection(_ sender: NSMenuItem) {
        guard handlers.indices.contains(sender.tag) else { return }
        handlers[sender.tag]()
    }
}

// MARK: - Capsule Action Bar View (Floating Capsule OR Embedded Integrated Toolbar)

/// "Title · hint · hint" → bold title, hints on a quieter second line.
private struct CapsuleTooltipBubble: View {
    let text: String
    let appearance: AppearancePreset

    var body: some View {
        let parts = text.components(separatedBy: " · ")
        let foreground = popForegroundColor(for: appearance)
        VStack(alignment: .leading, spacing: 1) {
            Text(parts[0])
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(foreground.opacity(0.92))
            if parts.count > 1 {
                Text(parts.dropFirst().joined(separator: " · "))
                    .font(.system(size: 11))
                    .foregroundStyle(foreground.opacity(0.56))
            }
        }
        .lineLimit(2)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .popNativeSurface(preset: appearance, shape: .roundedCard(8))
    }
}

/// Hover tips live in their own borderless window at the system help level, placed in screen
/// coordinates and clamped to the screen: never clipped by the card / capsule window, never behind it.
/// System `.help` is no substitute: these panels belong to a background app, which AppKit won't show tips for.
@MainActor
final class HoverTipController {
    static let shared = HoverTipController()
    private static let pad: CGFloat = 8 // room for the bubble's shadow
    private static let maxWidth: CGFloat = 280

    private let panel: FadingPanel
    private let hosting = NSHostingController(rootView: AnyView(EmptyView()))
    private weak var owner: NSView?
    private var monitors: [Any] = []

    private init() {
        panel = FadingPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = NSWindow.Level(Int(CGWindowLevelForKey(.helpWindow)))
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.isReleasedWhenClosed = false
        panel.contentView = hosting.view
    }

    func show(_ text: String, appearance: AppearancePreset, from view: NSView, above: Bool) {
        guard let window = view.window, window.isVisible else { return }
        ChannelHoverMenu.shared.hide()
        owner = view
        hosting.rootView = AnyView(CapsuleTooltipBubble(text: text, appearance: appearance).padding(Self.pad))
        panel.appearance = window.effectiveAppearance
        let size = hosting.sizeThatFits(in: CGSize(width: Self.maxWidth + Self.pad * 2, height: 400))
        let anchor = window.convertToScreen(view.convert(view.bounds, to: nil))
        let screen = window.screen ?? NSScreen.main
        panel.setFrame(Self.frame(size: size, anchor: anchor, above: above, visible: screen?.visibleFrame ?? .infinite), display: true)
        panel.orderFrontRegardless()
        if monitors.isEmpty {
            // Like system tooltips: any click, scroll or key press dismisses, even if the owner never sees mouse-exit.
            let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel, .keyDown]
            monitors.append(NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
                self?.hide()
                return event
            } as Any)
            monitors.append(NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]) { [weak self] _ in
                MainActor.assumeIsolated { self?.hide() }
            } as Any)
        }
    }

    /// With `from`, hides only that view's tip: entering the next button can arrive before leaving the last.
    func hide(from view: NSView? = nil) {
        if let view, view !== owner { return }
        owner = nil
        panel.orderOut(nil)
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
    }

    /// Centered on the anchor, on the preferred side unless that runs off screen, then clamped inside `visible`.
    static func frame(size: CGSize, anchor: CGRect, above: Bool, visible: CGRect) -> CGRect {
        let gap: CGFloat = 4 - pad
        let aboveY = anchor.maxY + gap, belowY = anchor.minY - gap - size.height
        var y = above ? aboveY : belowY
        if above, y + size.height > visible.maxY { y = belowY }
        if !above, y < visible.minY { y = aboveY }
        let x = anchor.midX - size.width / 2
        return CGRect(origin: CGPoint(x: x, y: y), size: size).shifted(into: visible)
    }
}

/// Tracking-area anchor: knows its own screen rect and gets enter / exit even in non-activating panels.
private struct HoverTipAnchor: NSViewRepresentable {
    let text: String
    let appearance: AppearancePreset
    let above: Bool

    final class TipView: NSView {
        var text = ""
        var preset: AppearancePreset = .light
        var above = false

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        }
        override func mouseEntered(with event: NSEvent) {
            HoverTipController.shared.show(text, appearance: preset, from: self, above: above)
        }
        override func mouseExited(with event: NSEvent) { HoverTipController.shared.hide(from: self) }
        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if newWindow == nil { HoverTipController.shared.hide(from: self) }
            super.viewWillMove(toWindow: newWindow)
        }
    }

    func makeNSView(context: Context) -> TipView { TipView() }
    func updateNSView(_ view: TipView, context: Context) {
        view.text = text
        view.preset = appearance
        view.above = above
    }
    static func dismantleNSView(_ view: TipView, coordinator: ()) {
        HoverTipController.shared.hide(from: view)
    }
}

extension View {
    /// Custom hover tip for views inside PopAllInOne's floating panels (see `HoverTipController`).
    func popHoverTip(_ text: String, appearance: AppearancePreset, above: Bool = false) -> some View {
        background(HoverTipAnchor(text: text, appearance: appearance, above: above))
    }
}

public enum CapsuleTooltipPlacement {
    case top
    case bottom
}

/// Per-app options from the capsule's own `•••` menu.
public enum CapsuleQuietOption: Equatable {
    case pause15Minutes
    /// Stops auto-popup in this app; the summon shortcut still works.
    case disableHere
    /// The same for the website the selection is on, or back on.
    case toggleWebsite(String)
    /// The bar goes back to its usual place here.
    case resetPlace
    /// Every app gets the place the user gave the bar here.
    case usePlaceEverywhere
    case openSettings
}

public struct CapsuleActionBarView: View {
    public let actions: [ActionDescriptor]
    public let maxPrimaryCount: Int
    public let appearance: AppearancePreset
    public let tooltipPlacement: CapsuleTooltipPlacement
    public let embeddedInCard: Bool
    public let aiRoutes: [AIRouteMenuItem]
    public let aiOperations: AIOperationMenu
    public let searchEngines: [SearchEngineConfig]
    public let noteTargets: [NoteTargetConfig]
    public let activeNoteTargetName: String?
    public let activeSearchEngineName: String?
    public let wordCountBadge: String?
    /// Full stats line shown at the top of the `•••` menu (inline badge only appears for longer selections).
    public let statsSummary: String?
    public let showKeyboardIndexBadges: Bool
    public let highlightedIndex: Int?
    public let onTriggerAction: (ActionDescriptor) -> Void
    public let onTriggerAIRoute: (AIRouteMenuItem) -> Void
    public let onTriggerSearchEngine: (SearchEngineConfig) -> Void
    public let onTriggerNoteTarget: (NoteTargetConfig) -> Void
    public let onTriggerTextTransform: (TextTransformOperation) -> Void
    public let onCopyWordCountStats: (() -> Void)?
    let badges: [PluginBadge]
    let onCopyBadge: (PluginBadge) -> Void
    public let disableSourceAppTitle: String?
    public let onDisableForSourceApp: ((CapsuleQuietOption) -> Void)?
    /// Asked when the menu opens: the address is read after the capsule is up.
    public let sourceWebsite: () -> CapsuleKeyboardNavState.Website?
    /// Line operations (join / sort / dedupe) are only offered for multi-line text.
    public let isMultilineText: Bool
    /// Set where `•••` is also the handle that moves the bar: called with the window's frame before the drag.
    public let onMoved: ((CGRect) -> Void)?
    /// Asked when the menu opens: whose place the bar has here, nil for the usual one.
    public let placeKey: () -> String?
    private let pulse: BarPulse

    /// Window-like corners instead of a pill: outer radius = button radius + inset, so both curves stay concentric.
    static let barInset: CGFloat = 3
    static let buttonRadius: CGFloat = 10
    /// One fixed size, icon-only buttons (names show as a hover tooltip; smart-slot buttons keep their label).
    static let buttonHeight: CGFloat = 30
    static let iconSize: CGFloat = 17
    static let buttonHPadding: CGFloat = 7
    static var buttonShape: RoundedRectangle { RoundedRectangle(cornerRadius: buttonRadius, style: .continuous) }

    public init(
        actions: [ActionDescriptor],
        maxPrimaryCount: Int,
        appearance: AppearancePreset,
        tooltipPlacement: CapsuleTooltipPlacement = .top,
        embeddedInCard: Bool = false,
        aiRoutes: [AIRouteMenuItem],
        aiOperations: AIOperationMenu = AIOperationMenu(),
        searchEngines: [SearchEngineConfig] = [],
        noteTargets: [NoteTargetConfig] = [],
        activeNoteTargetName: String? = nil,
        activeSearchEngineName: String? = nil,
        wordCountBadge: String? = nil,
        statsSummary: String? = nil,
        showKeyboardIndexBadges: Bool = false,
        highlightedIndex: Int? = nil,
        onTriggerAction: @escaping (ActionDescriptor) -> Void,
        onTriggerAIRoute: @escaping (AIRouteMenuItem) -> Void,
        onTriggerSearchEngine: @escaping (SearchEngineConfig) -> Void = { _ in },
        onTriggerNoteTarget: @escaping (NoteTargetConfig) -> Void = { _ in },
        onTriggerTextTransform: @escaping (TextTransformOperation) -> Void = { _ in },
        onCopyWordCountStats: (() -> Void)? = nil,
        disableSourceAppTitle: String? = nil,
        onDisableForSourceApp: ((CapsuleQuietOption) -> Void)? = nil,
        sourceWebsite: @escaping () -> CapsuleKeyboardNavState.Website? = { nil },
        isMultilineText: Bool = true,
        onMoved: ((CGRect) -> Void)? = nil,
        placeKey: @escaping () -> String? = { nil },
        pulse: BarPulse? = nil,
        badges: [PluginBadge] = [],
        onCopyBadge: @escaping (PluginBadge) -> Void = { _ in }
    ) {
        self.badges = badges
        self.onCopyBadge = onCopyBadge
        self.pulse = pulse ?? BarPulse()
        self.onMoved = onMoved
        self.placeKey = placeKey
        self.sourceWebsite = sourceWebsite
        self.isMultilineText = isMultilineText
        self.actions = actions
        self.maxPrimaryCount = maxPrimaryCount
        self.appearance = appearance
        self.tooltipPlacement = tooltipPlacement
        self.embeddedInCard = embeddedInCard
        self.aiRoutes = aiRoutes
        self.aiOperations = aiOperations
        self.searchEngines = searchEngines
        self.noteTargets = noteTargets
        self.activeNoteTargetName = activeNoteTargetName
        self.activeSearchEngineName = activeSearchEngineName
        self.wordCountBadge = wordCountBadge
        self.statsSummary = statsSummary
        self.showKeyboardIndexBadges = showKeyboardIndexBadges
        self.highlightedIndex = highlightedIndex
        self.onTriggerAction = onTriggerAction
        self.onTriggerAIRoute = onTriggerAIRoute
        self.onTriggerSearchEngine = onTriggerSearchEngine
        self.onTriggerNoteTarget = onTriggerNoteTarget
        self.onTriggerTextTransform = onTriggerTextTransform
        self.onCopyWordCountStats = onCopyWordCountStats
        self.disableSourceAppTitle = disableSourceAppTitle
        self.onDisableForSourceApp = onDisableForSourceApp
    }

    private var primaryActions: [ActionDescriptor] {
        ActionDescriptor.primarySplit(actions, maxPrimaryCount: maxPrimaryCount).primary
    }

    private var overflowActions: [ActionDescriptor] {
        ActionDescriptor.primarySplit(actions, maxPrimaryCount: maxPrimaryCount).overflow
    }

    public var body: some View {
        let barContent = HStack(spacing: 2) {
            ForEach(Array(primaryActions.enumerated()), id: \.element.id) { idx, action in
                let keyHint = (showKeyboardIndexBadges && idx < 9) ? "\(idx + 1)" : nil
                let isFocused = (highlightedIndex == idx)

                // Subtle hairline divider marking the dedicated contextual Smart Slot after stable high-frequency buttons
                if idx > 0 && action.isContextualSpecial && !primaryActions[idx - 1].isContextualSpecial {
                    Rectangle()
                        .fill(popForegroundColor(for: appearance).opacity(0.14))
                        .frame(width: 0.7, height: CapsuleActionBarView.buttonHeight * 0.45)
                        .padding(.horizontal, 1.5)
                }

                switch action.category {
                case .aiMenu:
                    let hasMenu = !aiOperations.isEmpty || !aiRoutes.isEmpty
                    channelButton(
                        action: action,
                        keyHint: keyHint,
                        isFocused: isFocused,
                        fallback: action.title,
                        entries: hasMenu ? aiMenuEntries() : []
                    )

                case .searchMenu:
                    let engines = searchEngines.filter(\.isUsable)
                    let name = activeSearchEngineName ?? engines.first?.displayName ?? L("Default Engine", "默认引擎")
                    channelButton(
                        action: action, keyHint: keyHint, isFocused: isFocused,
                        fallback: L("Search with \(name)", "\(name) 搜索"),
                        entries: engines.count > 1 ? engines.map { engine in
                            .init(title: engine.displayName, subtitle: engine.isAPI ? L("Inline API", "API 浮窗") : nil, symbol: engine.symbolName) {
                                onTriggerSearchEngine(engine)
                            }
                        } : []
                    )

                case .noteMenu:
                    let targets = noteTargets.filter(\.isEnabled)
                    let name = activeNoteTargetName ?? targets.first?.displayName ?? L("Apple Notes", "Apple 备忘录")
                    channelButton(
                        action: action, keyHint: keyHint, isFocused: isFocused,
                        fallback: L("Save to \(name)", "收藏到 \(name)"),
                        entries: targets.count > 1 ? targets.map { target in
                            .init(title: target.displayName, symbol: target.kind.symbolName) { onTriggerNoteTarget(target) }
                        } : []
                    )

                case .folderMenu:
                    channelButton(action: action, keyHint: keyHint, isFocused: isFocused, fallback: action.title, entries: folderOpenerEntries(action))

                case .textTransformMenu:
                    plainButton(
                        action: action,
                        keyHint: keyHint,
                        isFocused: isFocused,
                        tooltip: L("Text Transform: case, script conversion, line joins & formatting", "文本变换：大小写、简繁、合并断行与排版")
                    ) {
                        pulse.press(action.id)
                        presentTextTransformMenu()
                    }

                case .folder:
                    plainButton(
                        action: action,
                        keyHint: keyHint,
                        isFocused: isFocused,
                        tooltip: L("\(action.title) (\(action.children.count) actions)", "\(action.title)（\(action.children.count) 个动作）")
                    ) {
                        presentFolderMenu(action)
                    }

                default:
                    plainButton(action: action, keyHint: keyHint, isFocused: isFocused, tooltip: action.title) {
                        onTriggerAction(action)
                    }
                }
            }

            // Keep ••• when nothing overflows too: pause / per-app quieting / settings live there and must stay reachable.
            if !overflowActions.isEmpty || onDisableForSourceApp != nil {
                OverflowCapsuleButton(
                    appearance: appearance,
                    pulse: pulse,
                    onMoved: onMoved,
                    onTap: {
                        pulse.press(BarPulse.more)
                        var entries: [NativeFloatingMenuHelper.MenuEntry] = []
                        if let statsSummary, let onCopyWordCountStats {
                            entries.append(.init(title: statsSummary, symbol: "number") {
                                onCopyWordCountStats()
                            })
                            entries.append(.separator)
                        }
                        let enabledNotes = noteTargets.filter(\.isEnabled)
                        for item in overflowActions {
                            let sym = item.icon.registryKey, image = item.icon.menuImage
                            if item.category == .folder {
                                entries.append(.init(title: "\(item.title)…", symbol: sym, image: image) {
                                    DispatchQueue.main.async { presentFolderMenu(item) }
                                })
                            } else if item.category == .textTransformMenu {
                                entries.append(.init(title: "\(item.title)…", symbol: sym, image: image) {
                                    DispatchQueue.main.async { presentTextTransformMenu() }
                                })
                            } else if item.category == .folderMenu, case let openers = folderOpenerEntries(item), !openers.isEmpty {
                                entries.append(.submenu(L("Open Folder", "打开文件夹"), symbol: sym, openers))
                            } else if item.category == .noteMenu && enabledNotes.count > 1 {
                                let defaultName = activeNoteTargetName ?? enabledNotes.first?.displayName ?? L("Notes", "笔记")
                                entries.append(.init(title: L("Save to \(defaultName)", "收藏到 \(defaultName)"), symbol: sym, image: image) {
                                    onTriggerAction(item)
                                })
                                for target in enabledNotes where target.displayName != defaultName {
                                    entries.append(.init(title: L("Save to \(target.displayName)", "收藏到 \(target.displayName)"), symbol: target.kind.symbolName) {
                                        onTriggerNoteTarget(target)
                                    })
                                }
                            } else {
                                entries.append(.init(title: item.title, symbol: sym, image: image) {
                                    onTriggerAction(item)
                                })
                            }
                        }
                        if let appTitle = disableSourceAppTitle, let onQuiet = onDisableForSourceApp {
                            if !entries.isEmpty { entries.append(.separator) }
                            if let key = placeKey() {
                                if key != AppSettings.everywhere {
                                    entries.append(.init(title: L("Use This Position in All Apps", "所有 App 都用这个位置"), symbol: "square.on.square") {
                                        onQuiet(.usePlaceEverywhere)
                                    })
                                }
                                entries.append(.init(title: L("Reset Bar Position", "动作栏恢复默认位置"), symbol: "arrow.uturn.backward") {
                                    onQuiet(.resetPlace)
                                })
                                entries.append(.separator)
                            }
                            entries.append(.init(title: L("Pause Auto-Popup for 15 Minutes", "暂停自动弹出 15 分钟"), symbol: "pause.circle") {
                                onQuiet(.pause15Minutes)
                            })
                            if let site = sourceWebsite() {
                                entries.append(.init(
                                    title: site.isQuiet
                                        ? L("Resume Auto-Popup on \(site.host)", "在 \(site.host) 恢复自动弹出")
                                        : L("Disable Auto-Popup on \(site.host)", "在 \(site.host) 停用自动弹出"),
                                    symbol: site.isQuiet ? "globe" : "hand.raised.slash"
                                ) {
                                    onQuiet(.toggleWebsite(site.host))
                                })
                            }
                            entries.append(.init(title: L("Disable Auto-Popup in \"\(appTitle)\"", "在「\(appTitle)」中停用自动弹出"), symbol: "hand.raised.slash") {
                                onQuiet(.disableHere)
                            })
                        }
                        if let onQuiet = onDisableForSourceApp {
                            if !entries.isEmpty { entries.append(.separator) }
                            entries.append(.init(title: L("PopAllInOne Settings…", "PopAllInOne 设置…"), symbol: "gearshape") {
                                onQuiet(.openSettings)
                            })
                        }
                        NativeFloatingMenuHelper.shared.presentEntries(entries)
                    }
                )
                .popHoverTip(onMoved == nil ? L("More Actions", "更多动作") : L("More Actions · Drag to move the bar", "更多动作 · 按住可拖动位置"), appearance: appearance, above: tooltipPlacement == .top)
                .pulses(BarPulse.more, in: pulse)
            }

            if let wordCountBadge, !wordCountBadge.isEmpty {
                badge(BarPulse.count, wordCountBadge, name: L("Word Count: \(wordCountBadge)", "字数统计：\(wordCountBadge)"), help: L("Copy Detailed Word Count", "复制详细字数统计")) {
                    onCopyWordCountStats?()
                }
            }
            // After everything else, because they come when the bar is already there: nothing in it moves.
            ForEach(badges) { item in
                badge(item.id, item.label, name: L("\(item.name): \(item.label)", "\(item.name)：\(item.label)"), help: L("\(item.name) · Click to Copy", "\(item.name) · 点击复制")) {
                    onCopyBadge(item)
                }
            }
        }

        Group {
            if embeddedInCard {
                barContent
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                    .overlay(BarPulseLayer(pulse: pulse, radius: Self.buttonRadius).allowsHitTesting(false))
                    .coordinateSpace(.named(BarPulse.space))
            } else {
                barContent
                    .padding(Self.barInset)
                    .overlay(BarPulseLayer(pulse: pulse, radius: Self.buttonRadius + Self.barInset).allowsHitTesting(false))
                    .coordinateSpace(.named(BarPulse.space))
                    .popNativeSurface(preset: appearance, shape: .roundedCard(Self.buttonRadius + Self.barInset), hoverAim: true)
            }
        }
    }

    /// Says something about the selection at the end of the bar. A click copies all of it, and the bar stays.
    @ViewBuilder
    private func badge(_ id: String, _ label: String, name: String, help: String, onCopy: @escaping () -> Void) -> some View {
        Rectangle()
            .fill(popForegroundColor(for: appearance).opacity(0.16))
            .frame(width: 0.7, height: CapsuleActionBarView.buttonHeight * 0.45)
            .padding(.horizontal, 2)

        Button {
            pulse.press(id)
            pulse.play(staysOpen: true)
            onCopy()
        } label: {
            Text(label)
                .font(.system(size: 12, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(popForegroundColor(for: appearance).opacity(0.64))
                .padding(.horizontal, 6)
                .frame(height: CapsuleActionBarView.buttonHeight)
                .contentShape(Self.buttonShape)
        }
        .buttonStyle(PopTactileButtonStyle(hoverShape: AnyShape(Self.buttonShape)))
        .accessibilityLabel(name)
        .accessibilityHint(help)
        .popHoverTip(help, appearance: appearance, above: tooltipPlacement == .top)
        .pulses(id, in: pulse)
    }

    private func plainButton(
        action: ActionDescriptor,
        keyHint: String?,
        isFocused: Bool,
        tooltip: String,
        onTap: @escaping () -> Void
    ) -> some View {
        CapsuleActionButton(
            action: action,
            appearance: appearance,
            keyHint: keyHint,
            isKeyboardFocused: isFocused,
            pulse: pulse,
            onTap: onTap
        )
        .popHoverTip(tooltip, appearance: appearance, above: tooltipPlacement == .top)
        .pulses(action.id, in: pulse)
    }

    @ViewBuilder
    private func channelButton(
        action: ActionDescriptor,
        keyHint: String?,
        isFocused: Bool,
        fallback: String,
        entries: [NativeFloatingMenuHelper.MenuEntry]
    ) -> some View {
        if entries.isEmpty {
            plainButton(action: action, keyHint: keyHint, isFocused: isFocused, tooltip: fallback) {
                onTriggerAction(action)
            }
        } else {
            CapsuleActionButton(action: action, appearance: appearance, keyHint: keyHint, isKeyboardFocused: isFocused, pulse: pulse) {
                ChannelHoverMenu.shared.hide()
                onTriggerAction(action)
            }
            .overlay(alignment: .bottomTrailing) {
                Circle()
                    .fill(popForegroundColor(for: appearance).opacity(0.38))
                    .frame(width: 3, height: 3)
                    .offset(x: -5, y: -5)
                    .allowsHitTesting(false)
            }
            .overlay {
                ChannelHoverAnchor { anchor in
                    pulse.press(action.id)
                    ChannelHoverMenu.shared.show(entries, from: anchor, appearance: appearance)
                }
            }
            .accessibilityAction(named: L("Show More Options", "显示更多选项")) {
                pulse.press(action.id)
                NativeFloatingMenuHelper.shared.presentEntries(entries)
            }
            .pulses(action.id, in: pulse)
        }
    }

    /// The operations run on the preferred route, best first; the routes themselves sit in "Send to".
    private func aiMenuEntries() -> [NativeFloatingMenuHelper.MenuEntry] {
        var entries: [NativeFloatingMenuHelper.MenuEntry] = []
        func section(_ title: String?, _ items: [ActionDescriptor]) {
            guard !items.isEmpty else { return }
            entries.append(title.map { .header($0) } ?? .separator)
            entries += items.map { item in .init(title: item.title, symbol: item.icon.registryKey) { onTriggerAction(item) } }
        }
        let ask = ActionDescriptor.askQuestion()
        entries.append(.init(title: ask.title, symbol: ask.icon.registryKey) { onTriggerAction(ask) })
        section(L("Edit in Place · \(aiOperations.inPlaceEngine ?? "")", "直接改原文 · \(aiOperations.inPlaceEngine ?? "")"), aiOperations.inPlace)
        section(aiOperations.inPlace.isEmpty ? nil : L("Answer Separately", "另外回答"), aiOperations.recommended + aiOperations.common)
        section(nil, aiOperations.custom)
        entries.append(.separator)
        let manage = ActionDescriptor.manageAIPrompts
        entries.append(.init(title: manage.title, symbol: manage.icon.registryKey) { onTriggerAction(manage) })
        if !aiRoutes.isEmpty {
            let material = aiRoutes.first?.material ?? ""
            let header: [NativeFloatingMenuHelper.MenuEntry] = material.isEmpty
                ? []
                : [.header(L("Sending: \(material)", "本次发送：\(material)"))]
            entries.append(.submenu(L("Send to", "发送到"), symbol: "paperplane", header + aiRoutes.map { route in
                .init(title: route.title, subtitle: "\(route.trustBadge.label) · \(route.subtitle)", symbol: route.symbolName) { onTriggerAIRoute(route) }
            }))
        }
        return entries
    }

    /// Empty when there is nothing to choose.
    private func folderOpenerEntries(_ action: ActionDescriptor) -> [NativeFloatingMenuHelper.MenuEntry] {
        guard action.children.count > 1 else { return [] }
        return action.children.flatMap { child -> [NativeFloatingMenuHelper.MenuEntry] in
            let entry = NativeFloatingMenuHelper.MenuEntry(title: child.title, symbol: child.icon.registryKey) { onTriggerAction(child) }
            return child.category == .folderMenu ? [entry] : [.separator, entry]
        }
    }

    private func presentFolderMenu(_ folder: ActionDescriptor) {
        pulse.press(folder.id)
        NativeFloatingMenuHelper.shared.presentEntries(folder.children.map { child in
            .init(title: child.title, symbol: child.icon.registryKey, image: child.icon.menuImage) { onTriggerAction(child) }
        })
    }

    private func presentTextTransformMenu() {
        NativeFloatingMenuHelper.shared.presentEntries(textTransformMenuEntries(isMultiline: isMultilineText, onPick: onTriggerTextTransform))
    }
}

/// One menu for the mouse button, the keyboard (Return on a filtered capsule) and folders, so they can't drift apart.
@MainActor
func textTransformMenuEntries(isMultiline: Bool, onPick: @escaping (TextTransformOperation) -> Void) -> [NativeFloatingMenuHelper.MenuEntry] {
    var entries: [NativeFloatingMenuHelper.MenuEntry] = []
    let groups: [[TextTransformOperation]] = [
        [.uppercase, .lowercase, .titleCase, .camelCase, .snakeCase, .kebabCase],
        [.panguSpacing, .toTraditionalChinese, .toSimplifiedChinese],
        [.joinLines, .collapseWhitespace, .sortLines, .deduplicateLines],
        [.wrapMarkdownBold, .wrapInlineCode, .wrapCodeBlock, .wrapChineseQuotes, .wrapCornerBrackets]
    ]
    // Line operations only mean something on multi-line text.
    let lineOps: Set<TextTransformOperation> = [.joinLines, .sortLines, .deduplicateLines]
    for (gIdx, group) in groups.enumerated() {
        for op in group where isMultiline || !lineOps.contains(op) {
            entries.append(.init(title: op.title, symbol: op.symbolName) { onPick(op) })
        }
        if gIdx < groups.count - 1 {
            entries.append(.separator)
        }
    }
    return entries
}

private struct OverflowCapsuleButton: View {
    let appearance: AppearancePreset
    @ObservedObject var pulse: BarPulse
    var onMoved: ((CGRect) -> Void)?
    let onTap: () -> Void
    @State private var isHovered = false

    var body: some View {
        let fg = popForegroundColor(for: appearance)
        Button(action: onTap) {
            PopIconView("ellipsis", size: CapsuleActionBarView.iconSize, color: fg, bold: true)
                .makesRoomForTick(BarPulse.more, in: pulse)
                .frame(height: CapsuleActionBarView.buttonHeight)
                .padding(.horizontal, CapsuleActionBarView.buttonHPadding)
                .background(CapsuleActionBarView.buttonShape.fill(isHovered ? Color.primary.opacity(0.12) : Color.clear))
                .contentShape(CapsuleActionBarView.buttonShape)
        }
        .buttonStyle(PopTactileButtonStyle(hoverShape: nil))
        .accessibilityLabel(L("More Actions", "更多动作"))
        .onHover { isHovered = $0 }
        .overlay { if let onMoved { WindowHandle(onClick: onTap, onMoved: onMoved) } }
    }
}

/// Moves its window with the pointer; a press that goes nowhere is a click. The button below stays for VoiceOver.
struct WindowHandle: NSViewRepresentable {
    /// Tests move this one instead of the user's pointer.
    @MainActor static var pointer: () -> CGPoint = { NSEvent.mouseLocation }

    let onClick: () -> Void
    let onMoved: (CGRect) -> Void

    final class HandleView: NSView {
        var onClick: () -> Void = {}
        var onMoved: (CGRect) -> Void = { _ in }

        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            guard let window else { return }
            // Where it was pressed, not where the pointer is by now: a quick drag has already moved on.
            let start = window.frame, grip = window.convertPoint(toScreen: event.locationInWindow)
            var isDrag = false
            while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
                let point = WindowHandle.pointer(), dx = point.x - grip.x, dy = point.y - grip.y
                // A hand that is not quite still while clicking must not move the bar for good.
                isDrag = isDrag || hypot(dx, dy) > 5
                if isDrag { window.setFrame(start.offsetBy(dx: dx, dy: dy), display: true) }
                if next.type == .leftMouseUp { break }
            }
            if isDrag { onMoved(start) } else { onClick() }
        }
    }

    func makeNSView(context: Context) -> HandleView { HandleView() }
    func updateNSView(_ view: HandleView, context: Context) {
        view.onClick = onClick
        view.onMoved = onMoved
    }
}

/// Tracking areas receive hover events even though clicks pass through to the button.
struct ChannelHoverAnchor: NSViewRepresentable {
    let action: (NSView) -> Void

    func makeNSView(context: Context) -> CatcherView { CatcherView(action: action) }
    func updateNSView(_ view: CatcherView, context: Context) { view.action = action }

    final class CatcherView: NSView {
        /// Close to the system submenu delay: long enough that sweeping across the bar or a quick click never opens it.
        static let hoverDelay: TimeInterval = 0.22
        var action: (NSView) -> Void
        private var hoverWork: DispatchWorkItem?

        init(action: @escaping (NSView) -> Void) {
            self.action = action
            super.init(frame: .zero)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        }
        required init?(coder: NSCoder) { nil }

        override func mouseEntered(with event: NSEvent) {
            guard ChannelHoverMenu.shared.prepareHover(from: self) else { return }
            hoverWork?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.window?.isVisible == true else { return }
                self.action(self)
            }
            hoverWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.hoverDelay, execute: work)
        }
        override func mouseExited(with event: NSEvent) { hoverWork?.cancel() }
        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if newWindow == nil {
                hoverWork?.cancel()
                ChannelHoverMenu.shared.hide(from: self)
            }
            super.viewWillMove(toWindow: newWindow)
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            if NSApp.currentEvent?.type == .leftMouseDown { hoverWork?.cancel() }
            return nil
        }
    }
}

private struct CapsuleActionButton: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let action: ActionDescriptor
    let appearance: AppearancePreset
    let keyHint: String?
    let isKeyboardFocused: Bool
    @ObservedObject var pulse: BarPulse
    let onTap: () -> Void

    @State private var isHovered = false

    var body: some View {
        let fg = action.isContextualSpecial ? Color.popAccent : popForegroundColor(for: appearance)

        Button(action: onTap) {
            HStack(spacing: 5) {
                Group {
                    if let swatchHex = action.swatchColorHex, let nsColor = NSColor.fromHex(swatchHex) {
                        Circle()
                            .fill(Color(nsColor: nsColor))
                            .frame(width: 16, height: 16)
                            .overlay(Circle().stroke(Color.white.opacity(0.65), lineWidth: 1))
                            .shadow(color: Color.black.opacity(0.18), radius: 1, x: 0, y: 0.5)
                    } else {
                        actionIconView(action: action, size: CapsuleActionBarView.iconSize, color: fg)
                    }
                }
                .makesRoomForTick(action.id, in: pulse)

                if action.isContextualSpecial || action.category == .aiMenu {
                    Text(action.title)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                }
            }
            .foregroundStyle(fg)
            .frame(height: CapsuleActionBarView.buttonHeight)
            .padding(.leading, CapsuleActionBarView.buttonHPadding)
            .padding(.trailing, CapsuleActionBarView.buttonHPadding)
            .background(
                CapsuleActionBarView.buttonShape
                    .fill(
                        isKeyboardFocused
                            ? Color.accentColor.opacity(0.20)
                            : (isHovered ? Color.primary.opacity(0.12) : Color.clear)
                    )
            )
            .overlay(
                CapsuleActionBarView.buttonShape
                    .inset(by: 0.5)
                    .stroke(isKeyboardFocused ? Color.accentColor.opacity(0.75) : Color.clear, lineWidth: 1)
            )
            // Compact transient corner keycap overlay in keyboard mode (preserves exact capsule width!)
            .overlay(alignment: .topTrailing) {
                if let keyHint {
                    Text(keyHint)
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(isKeyboardFocused ? Color.white : fg.opacity(0.78))
                        .frame(minWidth: 12, minHeight: 12)
                        .background(
                            RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                                .fill(isKeyboardFocused ? Color.accentColor : Color.primary.opacity(0.16))
                        )
                        // Sits on the corner (into the bar inset), not over the icon or the smart-slot label.
                        .offset(x: 3, y: -3)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(CapsuleActionBarView.buttonShape)
        }
        .buttonStyle(PopTactileButtonStyle(hoverShape: nil))
        .accessibilityLabel(action.title)
        .accessibilityHint(L("Click to run \(action.title)", "点击执行\(action.title)"))
        .animation(reduceMotion ? nil : PopMotion.hoverFeedback, value: isHovered)
        .onHover { isHovered = $0 }
    }
}

@ViewBuilder
private func actionIconView(action: ActionDescriptor, size: CGFloat, color: Color) -> some View {
    switch action.drawnIcon {
    case .sfSymbol(let key), .kubai(let key):
        PopIconView(key, size: size, color: color, bold: true)
    case .textBadge(let text):
        Text(text)
            .font(.system(size: size - 1, weight: .bold, design: .rounded))
    case .app, .svg:
        PopActionIconView(action.icon, size: size, color: color)
    }
}

// MARK: - Selection + Bob-Style Adjacent OCR Result Mini-Window

public struct SelectionAndOCRPopupView: View {
    public let payload: CapturePayload
    public let actions: [ActionDescriptor]
    public let aiRoutes: [AIRouteMenuItem]
    public let aiOperations: AIOperationMenu
    public let wordCountBadge: String?
    public let statsSummary: String?
    public let showKeyboardHints: Bool
    @ObservedObject public var keyboardNavState: CapsuleKeyboardNavState
    @ObservedObject public var settings: AppSettings
    public let onUpdateOCRText: (String) -> Void
    public let onSwitchOCRToImageMode: () -> Void
    public let onRequestPanelKeyFocus: () -> Void
    public let onRequestPanelResize: () -> Void
    public let onTriggerAction: (ActionDescriptor) -> Void
    public let onTriggerAIRoute: (AIRouteMenuItem) -> Void
    public let onTriggerSearchEngine: (SearchEngineConfig) -> Void
    public let onTriggerNoteTarget: (NoteTargetConfig) -> Void
    public let onTriggerTextTransform: (TextTransformOperation) -> Void
    public let onCopyWordCountStats: () -> Void
    public let onDisableForSourceApp: ((CapsuleQuietOption) -> Void)?
    /// The user dragged the bar; called with its window's frame from before.
    public let onMoved: ((CGRect) -> Void)?
    let onCopyBadge: (PluginBadge) -> Void
    public let onClose: () -> Void

    @State private var editableOCRText: String
    @State private var isEditingOCR: Bool = false
    @FocusState private var isEditorFocused: Bool

    private static let ocrFont = NSFont.systemFont(ofSize: 13)
    private static let ocrLineSpacing: CGFloat = 3.5

    public init(
        payload: CapturePayload,
        actions: [ActionDescriptor],
        aiRoutes: [AIRouteMenuItem],
        aiOperations: AIOperationMenu = AIOperationMenu(),
        wordCountBadge: String?,
        statsSummary: String? = nil,
        showKeyboardHints: Bool,
        keyboardNavState: CapsuleKeyboardNavState,
        settings: AppSettings,
        onUpdateOCRText: @escaping (String) -> Void,
        onSwitchOCRToImageMode: @escaping () -> Void,
        onRequestPanelKeyFocus: @escaping () -> Void,
        onRequestPanelResize: @escaping () -> Void,
        onTriggerAction: @escaping (ActionDescriptor) -> Void,
        onTriggerAIRoute: @escaping (AIRouteMenuItem) -> Void,
        onTriggerSearchEngine: @escaping (SearchEngineConfig) -> Void,
        onTriggerNoteTarget: @escaping (NoteTargetConfig) -> Void = { _ in },
        onTriggerTextTransform: @escaping (TextTransformOperation) -> Void,
        onCopyWordCountStats: @escaping () -> Void,
        onDisableForSourceApp: ((CapsuleQuietOption) -> Void)? = nil,
        onMoved: ((CGRect) -> Void)? = nil,
        onCopyBadge: @escaping (PluginBadge) -> Void = { _ in },
        onClose: @escaping () -> Void = {}
    ) {
        self.onCopyBadge = onCopyBadge
        self.onMoved = onMoved
        self.onClose = onClose
        self.payload = payload
        self.actions = actions
        self.aiRoutes = aiRoutes
        self.aiOperations = aiOperations
        self.wordCountBadge = wordCountBadge
        self.statsSummary = statsSummary
        self.showKeyboardHints = showKeyboardHints
        self.keyboardNavState = keyboardNavState
        self.settings = settings
        self.onUpdateOCRText = onUpdateOCRText
        self.onSwitchOCRToImageMode = onSwitchOCRToImageMode
        self.onRequestPanelKeyFocus = onRequestPanelKeyFocus
        self.onRequestPanelResize = onRequestPanelResize
        self.onTriggerAction = onTriggerAction
        self.onTriggerAIRoute = onTriggerAIRoute
        self.onTriggerSearchEngine = onTriggerSearchEngine
        self.onTriggerNoteTarget = onTriggerNoteTarget
        self.onTriggerTextTransform = onTriggerTextTransform
        self.onCopyWordCountStats = onCopyWordCountStats
        self.onDisableForSourceApp = onDisableForSourceApp
        self._editableOCRText = State(initialValue: payload.text ?? "")
    }

    private var isOCR: Bool { payload.source == .brushOCR }
    private var isSelection: Bool { payload.source == .mouseSelection || payload.source == .keyboardSelection }
    /// The coordinator's live list (AI recognition may update it); previews pass `actions` only.
    private var liveActions: [ActionDescriptor] { keyboardNavState.allActions.isEmpty ? actions : keyboardNavState.allActions }

    public var body: some View {
        let _ = settings.appLanguage
        VStack(alignment: .center, spacing: 6) {
            if isOCR {
                ocrCard
            } else if !liveActions.isEmpty {
                actionBar(embedded: false)
            }

            if showKeyboardHints {
                if let query = keyboardNavState.filterQuery {
                    ActionFilterListView(
                        query: query,
                        results: keyboardNavState.filteredActions,
                        highlighted: keyboardNavState.filterIndex,
                        settings: settings,
                        onPick: {
                            keyboardNavState.pulse.press(BarPulse.more)
                            onTriggerAction($0)
                        }
                    )
                } else {
                    Text(L("1–9 Direct · ←→ Navigate · Type letters or / to search all actions", "1–9 直达 · ←→ 选择 · 输入字母、拼音或 / 搜索全部动作"))
                        .font(.system(size: 11))
                        .foregroundStyle(popForegroundColor(for: settings.appearancePreset).opacity(0.65))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .popNativeSurface(preset: settings.appearancePreset, shape: .capsule)
                }
            }
        }
        .padding(BarPlacement.margin)
        .environment(\.locale, settings.effectiveLocale)
        .onChange(of: keyboardNavState.allActions) { onRequestPanelResize() }
        .onChange(of: keyboardNavState.badges) { onRequestPanelResize() }
    }

    private func actionBar(embedded: Bool) -> some View {
        CapsuleActionBarView(
            actions: liveActions,
            maxPrimaryCount: settings.maxPrimaryActions,
            appearance: settings.appearancePreset,
            tooltipPlacement: .top,
            embeddedInCard: embedded,
            aiRoutes: aiRoutes,
            aiOperations: aiOperations,
            searchEngines: settings.searchEngines,
            noteTargets: settings.noteTargets,
            activeNoteTargetName: settings.activeNoteTarget.displayName,
            activeSearchEngineName: settings.activeSearchEngine.displayName,
            wordCountBadge: settings.showsWordCountBadge && !embedded ? wordCountBadge : nil,
            statsSummary: statsSummary,
            showKeyboardIndexBadges: showKeyboardHints,
            highlightedIndex: keyboardNavState.highlightedIndex,
            onTriggerAction: onTriggerAction,
            onTriggerAIRoute: onTriggerAIRoute,
            onTriggerSearchEngine: onTriggerSearchEngine,
            onTriggerNoteTarget: onTriggerNoteTarget,
            onTriggerTextTransform: onTriggerTextTransform,
            onCopyWordCountStats: onCopyWordCountStats,
            disableSourceAppTitle: isSelection ? payload.sourceAppName : nil,
            onDisableForSourceApp: isSelection ? onDisableForSourceApp : nil,
            sourceWebsite: { [keyboardNavState] in keyboardNavState.sourceWebsite },
            isMultilineText: (payload.text ?? "").contains("\n"),
            onMoved: isSelection ? onMoved : nil,
            placeKey: { [keyboardNavState, settings] in settings.barPlacement(for: keyboardNavState.places).key },
            pulse: keyboardNavState.pulse,
            badges: embedded ? [] : keyboardNavState.badges,
            onCopyBadge: onCopyBadge
        )
    }

    /// The width the text wants: 330pt for short codes, up to 360pt for paragraphs (measured, not guessed). A longer bar widens the card.
    private var cardWidth: CGFloat {
        let sample = String(editableOCRText.prefix(2000)) as NSString
        let longestLine = sample.size(withAttributes: [.font: Self.ocrFont]).width
        return min(360, max(330, ceil(longestLine) + 38)) // 24 card padding + 5 text inset + editor slack
    }

    /// Same height in read and edit mode, so tapping into the text never makes the card jump.
    private func bodyHeight(width: CGFloat) -> CGFloat {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = Self.ocrLineSpacing
        let rect = (editableOCRText.isEmpty ? " " : editableOCRText as NSString).boundingRect(
            with: CGSize(width: width - 10, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: Self.ocrFont, .paragraphStyle: style]
        )
        return min(120, max(22, ceil(rect.height) + 6))
    }

    private var ocrCard: some View {
        let fg = popForegroundColor(for: settings.appearancePreset)
        let textWidth = cardWidth - 24
        let height = bodyHeight(width: textWidth)

        return VStack(alignment: .leading, spacing: 0) {
            // Only what this card adds; everything for text in general is on the bar below, the same one a selection gets.
            HStack(spacing: 6) {
                if settings.activeOCRProvider.kind != .appleVision {
                    Text(settings.activeOCRProvider.kind.shortLabel)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Color.popAccent.opacity(0.85))
                }

                Spacer(minLength: 4)

                if isEditingOCR {
                    headerButton("check", help: L("Done Editing (⌘↩)", "完成修改（⌘↩）"), tint: .popAccent) { finishEditing() }
                        .keyboardShortcut(.return, modifiers: .command)
                } else {
                    headerButton("pencil", help: L("Edit Recognized Text", "修改识别文字"), tint: fg.opacity(0.75)) { beginEditing() }
                }
                if payload.fallbackImageURL != nil {
                    headerButton("image", help: L("Switch to Screenshot Card", "转为图片卡处理该区域"), tint: fg.opacity(0.75), action: onSwitchOCRToImageMode)
                }
                PopCloseButton(label: L("Close OCR Result (⌘W)", "关闭识别结果（⌘W）"), action: onClose)
                    .popHoverTip(L("Close OCR Result (⌘W)", "关闭识别结果（⌘W）"), appearance: settings.appearancePreset)
            }
            .padding(.horizontal, 12)
            .padding(.top, 9)
            .padding(.bottom, 6)
            .zIndex(1) // hover tips hang below the header, over the content

            Group {
                if isEditingOCR {
                    TextEditor(text: $editableOCRText)
                        .font(.system(size: 13))
                        .lineSpacing(Self.ocrLineSpacing)
                        .focused($isEditorFocused)
                        .scrollContentBackground(.hidden)
                        // Its NSScrollView keeps a non-hiding legacy scroller (a blank white bar) unless told otherwise.
                        .scrollIndicators(height >= 120 ? .automatic : .never)
                        .onChange(of: editableOCRText) { _, newValue in
                            onUpdateOCRText(newValue)
                        }
                } else {
                    ScrollView(.vertical, showsIndicators: height >= 120) {
                        Text(editableOCRText)
                            .font(.system(size: 13))
                            .lineSpacing(Self.ocrLineSpacing)
                            .foregroundStyle(fg)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.leading, 5)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { beginEditing() }
                    .popHoverTip(L("Click to edit recognized text directly", "可直接在这里改正识别错字"), appearance: settings.appearancePreset)
                }
            }
            .frame(minWidth: textWidth, idealWidth: textWidth, maxWidth: .infinity)
            .frame(height: height)
            .padding(.horizontal, 12)
            .padding(.bottom, 8)

            if !liveActions.isEmpty {
                Rectangle()
                    .fill(Color.primary.opacity(0.08))
                    .frame(height: 0.5)
                actionBar(embedded: true)
                    .padding(.vertical, 2)
                    .frame(maxWidth: .infinity)
            }
        }
        // As wide as the text wants or the bar needs, so the bar's labels are never cut off.
        .fixedSize(horizontal: true, vertical: false)
        .popNativeSurface(preset: settings.appearancePreset, shape: .roundedCard(PopRadius.lg))
    }

    private func headerButton(_ key: String, help: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            PopIconView(key, size: 13, color: tint)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(PopTactileButtonStyle())
        .accessibilityLabel(help)
        .popHoverTip(help, appearance: settings.appearancePreset)
    }

    private func beginEditing() {
        isEditingOCR = true
        onRequestPanelKeyFocus()
        DispatchQueue.main.async { isEditorFocused = true }
    }

    private func finishEditing() {
        onUpdateOCRText(editableOCRText)
        isEditingOCR = false
        isEditorFocused = false
        onRequestPanelResize()
    }
}

/// Raycast-style result list under a keyboard-summoned capsule (↑↓ move, ↩ run, Esc clears).
private struct ActionFilterListView: View {
    let query: String
    let results: [ActionDescriptor]
    let highlighted: Int
    @ObservedObject var settings: AppSettings
    let onPick: (ActionDescriptor) -> Void

    var body: some View {
        let fg = popForegroundColor(for: settings.appearancePreset)
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11, weight: .semibold))
                Text(query.isEmpty ? L("Type action name…", "输入名称或拼音首字母…") : query)
                    .font(.system(size: 13, weight: .medium))
                    .opacity(query.isEmpty ? 0.5 : 1)
                Spacer()
                Text("↑↓ ↩ · Esc")
                    .font(.system(size: 10))
                    .opacity(0.5)
            }
            .foregroundStyle(fg)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)

            if results.isEmpty {
                Text(L("No matching actions", "没有匹配的动作"))
                    .font(.system(size: 12))
                    .foregroundStyle(fg.opacity(0.5))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
            }
            ForEach(Array(results.enumerated()), id: \.element.id) { idx, action in
                HStack(spacing: 8) {
                    actionIconView(action: action, size: 13, color: fg)
                        .frame(width: 18)
                    Text(action.title)
                        .font(.system(size: 13))
                        .lineLimit(1)
                    Spacer()
                }
                .foregroundStyle(fg)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(idx == highlighted ? Color.accentColor.opacity(0.22) : Color.clear)
                )
                .contentShape(Rectangle())
                .onTapGesture { onPick(action) }
            }
        }
        .padding(6)
        .frame(width: 270)
        .popNativeSurface(preset: settings.appearancePreset, shape: .roundedCard(PopRadius.md))
    }
}

/// What a plugin with `output: badge` says about the selection.
public struct PluginBadge: Identifiable, Equatable {
    static let maxLength = 24

    /// The action ID of the plugin.
    public let id: String
    let name: String
    let output: String
    /// The first line; the bar has room for a few words.
    let label: String

    /// Nil when the plugin has nothing to say.
    init?(_ plugin: PluginDefinition, output: String) {
        let output = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let line = output.split(whereSeparator: \.isNewline).first?.trimmingCharacters(in: .whitespaces), !line.isEmpty else { return nil }
        (id, name, self.output) = (plugin.actionID, plugin.name, output)
        label = line.count > Self.maxLength ? line.prefix(Self.maxLength - 1) + "…" : line
    }

    /// How much longer it makes the bar.
    var width: CGFloat { (label as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12, weight: .semibold)]).width + 22 }
}

@MainActor
public final class CapsuleKeyboardNavState: ObservableObject {
    /// Published: a plugin's script says it after the capsule is already on screen.
    @Published var badges: [PluginBadge] = []
    public static let maxFilterResults = 8

    @Published public var highlightedIndex: Int?
    /// Non-nil while the keyboard-summoned capsule is filtering ALL actions (typed letters or `/`, Raycast-style).
    @Published public var filterQuery: String?
    @Published public var filterIndex = 0
    /// Published: AI recognition replaces the smart slot after the capsule is already on screen.
    @Published public var allActions: [ActionDescriptor] = []

    public struct Website {
        public let host: String
        /// The automatic popup is off there.
        public let isQuiet: Bool
    }
    /// The page the selection is on, once it has been read.
    public var sourceWebsite: Website?
    /// Bundle ID, or the name of a program that has none.
    public var sourceApp: String?
    /// Where the selection is, for the place of the bar: the website before its browser.
    var places: [String] { [sourceWebsite.map { AppRule.websitePrefix + $0.host }, sourceApp].compactMap { $0 } }

    /// Answers to the buttons of this bar.
    let pulse = BarPulse()

    public init(highlightedIndex: Int? = nil) {
        self.highlightedIndex = highlightedIndex
    }

    public var filteredActions: [ActionDescriptor] {
        guard let filterQuery else { return [] }
        let found = ActionSearch.filter(allActions, query: filterQuery)
        guard !filterQuery.isEmpty, allActions.contains(where: { $0.id == "builtin.ask_ai" }) else { return Array(found.prefix(Self.maxFilterResults)) }
        return found.prefix(Self.maxFilterResults - 1) + [.askQuestion(filterQuery)]
    }
}

// MARK: - Fail-Closed Image Privacy Redaction & Highlight Annotation Engine

public enum ImageAnnotationTool: String, CaseIterable, Identifiable {
    case arrow
    case highlightBox
    case text
    case number
    case mosaic
    case opaqueMask

    public var id: String { rawValue }
    public var shortTitle: String {
        switch self {
        case .arrow: return L("Arrow", "箭头")
        case .highlightBox: return L("Box", "方框")
        case .text: return L("Text", "文字")
        case .number: return L("Number", "序号")
        case .mosaic: return L("Mosaic", "马赛克")
        case .opaqueMask: return L("Mask", "遮盖")
        }
    }
    public var title: String {
        switch self {
        case .arrow: return L("Arrow", "箭头")
        case .highlightBox: return L("Red Box Highlight", "红框标注")
        case .text: return L("Text Label", "文字标注")
        case .number: return L("Numbered Step", "步骤序号")
        case .mosaic: return L("Mosaic", "马赛克")
        case .opaqueMask: return L("Solid Mask", "纯色遮盖")
        }
    }
    var symbol: String {
        switch self {
        case .arrow: return "arrow.up.right"
        case .highlightBox: return "rectangle"
        case .text: return "textformat"
        case .number: return "1.circle"
        case .mosaic: return "checkerboard.rectangle"
        case .opaqueMask: return "rectangle.fill"
        }
    }
    /// The others are drawn by dragging.
    var isPlacedByClick: Bool { self == .text || self == .number }
}

public struct NormalizedImageAnnotation: Identifiable, Equatable {
    public private(set) var id = UUID()
    public let tool: ImageAnnotationTool
    /// Normalized 0...1 top-left origin, strictly relative to the actual displayed image content! An arrow points at `to`;
    /// a label or number sits at `from`.
    public let from: CGPoint
    public let to: CGPoint
    public let text: String

    public var normalizedRect: CGRect {
        CGRect(x: min(from.x, to.x), y: min(from.y, to.y), width: abs(to.x - from.x), height: abs(to.y - from.y))
    }

    public init(tool: ImageAnnotationTool, from: CGPoint, to: CGPoint, text: String = "") {
        self.tool = tool
        self.from = from
        self.to = to
        self.text = text
    }

    public init(tool: ImageAnnotationTool, normalizedRect: CGRect) {
        self.init(tool: tool, from: normalizedRect.origin, to: CGPoint(x: normalizedRect.maxX, y: normalizedRect.maxY))
    }

    func rect(in size: CGSize) -> CGRect {
        let r = normalizedRect
        return CGRect(x: r.minX * size.width, y: r.minY * size.height, width: r.width * size.width, height: r.height * size.height)
    }

    func moved(by d: CGSize) -> Self {
        func shifted(_ p: CGPoint) -> CGPoint { CGPoint(x: min(max(p.x + d.width, 0), 1), y: min(max(p.y + d.height, 0), 1)) }
        var copy = Self(tool: tool, from: shifted(from), to: shifted(to), text: text)
        copy.id = id
        return copy
    }
}

public enum ImageRedactionError: LocalizedError, Equatable {
    case invalidSourceImage
    case contextCreationFailed
    case redactionFilterFailed
    case maskTooSmall

    public var errorDescription: String? {
        switch self {
        case .invalidSourceImage:
            return L("Cannot read source image for redaction; aborted to prevent leaking unredacted pixels.", "无法读取待脱敏的原图，已中止操作以防泄露未脱敏画面")
        case .contextCreationFailed:
            return L("Failed to create redaction rendering context; aborted.", "脱敏渲染上下文创建失败，已中止操作")
        case .redactionFilterFailed:
            return L("Mosaic filter rendering failed; aborted saving to guarantee unredacted pixels never leave.", "马赛克滤镜渲染失败，已中止保存以确保未脱敏图像不会流出")
        case .maskTooSmall:
            return L("One or more redaction boxes are too small to cover content reliably. Drag a larger box and apply again.", "存在尺寸过小无法有效遮盖的选区，请重新框选后再应用脱敏")
        }
    }
}

public enum ImageAnnotationRenderer {
    /// Computes exact aspect-fit content frame inside a bounding container so portrait/panoramic gestures never drift!
    public static func aspectFitRect(imageSize: CGSize, in containerSize: CGSize) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0, containerSize.width > 0, containerSize.height > 0 else {
            return CGRect(origin: .zero, size: containerSize)
        }
        let scale = min(containerSize.width / imageSize.width, containerSize.height / imageSize.height)
        let w = imageSize.width * scale
        let h = imageSize.height * scale
        return CGRect(
            x: (containerSize.width - w) * 0.5,
            y: (containerSize.height - h) * 0.5,
            width: w,
            height: h
        )
    }

    /// Fail-closed renderer: throws on ANY rendering failure rather than silently returning an unredacted image!
    public static func render(
        baseImage: NSImage,
        annotations: [NormalizedImageAnnotation],
        forceFilterFailureForTesting: Bool = false
    ) throws -> CGImage {
        guard let cgBase = baseImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            throw ImageRedactionError.invalidSourceImage
        }
        guard !annotations.isEmpty else { return cgBase }

        let width = cgBase.width
        let height = cgBase.height
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            throw ImageRedactionError.contextCreationFailed
        }

        ctx.draw(cgBase, in: CGRect(x: 0, y: 0, width: width, height: height))

        let ciContext = CIContext(options: [.useSoftwareRenderer: false])
        let ciFull = CIImage(cgImage: cgBase)
        let fullBounds = CGRect(x: 0, y: 0, width: width, height: height)

        // Masks go over mosaics: the mosaic is made from the original, and would show through where the two overlap.
        for item in annotations where item.tool == .mosaic {
            let pxRect = try redactedPixels(item, width: width, height: height)
            if forceFilterFailureForTesting { throw ImageRedactionError.redactionFilterFailed }
            guard let output = pixellated(ciFull.cropped(to: pxRect), imageSize: fullBounds.size)?.cropped(to: pxRect),
                  let mosaicCG = ciContext.createCGImage(output, from: pxRect) else {
                throw ImageRedactionError.redactionFilterFailed
            }
            ctx.draw(mosaicCG, in: pxRect)
        }
        for item in annotations where item.tool == .opaqueMask { _ = try redactedPixels(item, width: width, height: height) }

        // From here on y grows downwards, as on the screen.
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1, y: -1)
        drawMasks(annotations, in: ctx, size: fullBounds.size)
        drawMarks(annotations, in: ctx, size: fullBounds.size, unit: unit(for: fullBounds.size))

        guard let result = ctx.makeImage() else {
            throw ImageRedactionError.contextCreationFailed
        }
        return result
    }

    /// The pixels to hide, from the bottom. Fail closed: never silently skip a requested privacy mask!
    private static func redactedPixels(_ item: NormalizedImageAnnotation, width: Int, height: Int) throws -> CGRect {
        let nr = item.normalizedRect
        let pxRect = CGRect(
            x: nr.minX * CGFloat(width),
            y: (1.0 - nr.maxY) * CGFloat(height),
            width: nr.width * CGFloat(width),
            height: nr.height * CGFloat(height)
        ).integral.intersection(CGRect(x: 0, y: 0, width: width, height: height))
        guard pxRect.width >= 4 && pxRect.height >= 4 else { throw ImageRedactionError.maskTooSmall }
        return pxRect
    }

    private static func pixellated(_ image: CIImage, imageSize: CGSize) -> CIImage? {
        guard let filter = CIFilter(name: "CIPixellate") else { return nil }
        filter.setValue(image, forKey: kCIInputImageKey)
        filter.setValue(max(12.0, min(imageSize.width, imageSize.height) * 0.036), forKey: kCIInputScaleKey)
        return filter.outputImage
    }

    /// The whole image as a mosaic, for the editor to show through the boxes.
    static func pixellated(_ image: CGImage) -> CGImage? {
        let full = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        return pixellated(CIImage(cgImage: image), imageSize: full.size).flatMap { CIContext().createCGImage($0, from: full) }
    }

    // MARK: Marks (shared by the saved image and the editor's preview, so both look the same)

    static let red = NSColor(srgbRed: 0.93, green: 0.22, blue: 0.20, alpha: 1)
    static let fontUnits: CGFloat = 5.5

    /// Stroke width in pixels; everything else is a multiple of it, so marks keep their weight on small and full-screen captures.
    static func unit(for pixelSize: CGSize) -> CGFloat { max(3.5, sqrt(pixelSize.width * pixelSize.height) * 0.0065) }

    static func inDrawingOrder(_ annotations: [NormalizedImageAnnotation]) -> [NormalizedImageAnnotation] {
        [ImageAnnotationTool.mosaic, .opaqueMask, .highlightBox, .arrow, .text, .number].flatMap { tool in annotations.filter { $0.tool == tool } }
    }

    /// Irreversible opaque privacy blocks (zero underlying pixel leakage!). `ctx`: y grows downwards.
    static func drawMasks(_ annotations: [NormalizedImageAnnotation], in ctx: CGContext, size: CGSize, isPreview: Bool = false) {
        for mask in annotations where mask.tool == .opaqueMask {
            let path = CGPath(rect: isPreview ? mask.rect(in: size) : mask.rect(in: size).integral, transform: nil)
            ctx.addPath(path)
            ctx.setFillColor(NSColor(srgbRed: 0.08, green: 0.09, blue: 0.11, alpha: 1.0).cgColor)
            ctx.fillPath()
            guard isPreview else { continue }
            ctx.addPath(path) // on a dark screenshot a mask would otherwise be invisible while editing
            ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.35).cgColor)
            ctx.setLineWidth(1)
            ctx.strokePath()
        }
    }

    /// Boxes, arrows, labels and numbers. `ctx`: y grows downwards.
    static func drawMarks(_ annotations: [NormalizedImageAnnotation], in ctx: CGContext, size: CGSize, unit: CGFloat) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: unit * 0.8, color: NSColor.black.withAlphaComponent(0.35).cgColor)
        defer {
            ctx.restoreGState()
            NSGraphicsContext.restoreGraphicsState()
        }
        for mark in inDrawingOrder(annotations) {
            switch mark.tool {
            case .mosaic, .opaqueMask: break
            case .highlightBox:
                let rect = mark.rect(in: size), corner = min(unit * 1.4, rect.width / 2, rect.height / 2)
                ctx.addPath(CGPath(roundedRect: rect, cornerWidth: corner, cornerHeight: corner, transform: nil))
                ctx.setStrokeColor(red.cgColor)
                ctx.setLineWidth(unit)
                ctx.strokePath()
            case .arrow:
                ctx.addPath(arrow(from: CGPoint(x: mark.from.x * size.width, y: mark.from.y * size.height),
                                  to: CGPoint(x: mark.to.x * size.width, y: mark.to.y * size.height), unit: unit))
                ctx.setFillColor(red.cgColor)
                ctx.fillPath()
            case .text, .number:
                let rect = labelRect(mark, size: size, unit: unit)
                let corner = mark.tool == .number ? rect.height / 2 : min(unit * 1.4, rect.height / 2)
                ctx.addPath(CGPath(roundedRect: rect, cornerWidth: corner, cornerHeight: corner, transform: nil))
                ctx.setFillColor(red.cgColor)
                ctx.fillPath()
                // Numbers follow their order, so taking one away leaves no gap.
                let index = annotations.filter { $0.tool == .number }.firstIndex { $0.id == mark.id } ?? 0
                let label = attributed(mark.tool == .number ? "\(index + 1)" : mark.text, unit: unit)
                let box = label.boundingRect(with: CGSize(width: rect.width, height: .greatestFiniteMagnitude), options: .usesLineFragmentOrigin)
                ctx.saveGState()
                ctx.setShadow(offset: .zero, blur: 0, color: nil)
                label.draw(with: CGRect(x: rect.midX - box.width / 2, y: rect.midY - box.height / 2, width: ceil(box.width), height: ceil(box.height)), options: .usesLineFragmentOrigin)
                ctx.restoreGState()
            }
        }
    }

    private static func attributed(_ text: String, unit: CGFloat) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: unit * fontUnits, weight: .semibold), .foregroundColor: NSColor.white])
    }

    /// A label starts at the place it was put and stays inside the image; a number is centred on it.
    static func labelRect(_ mark: NormalizedImageAnnotation, size: CGSize, unit: CGFloat) -> CGRect {
        let at = CGPoint(x: mark.from.x * size.width, y: mark.from.y * size.height)
        if mark.tool == .number {
            let d = unit * 7.6
            return CGRect(x: at.x - d / 2, y: at.y - d / 2, width: d, height: d)
        }
        let pad = CGSize(width: unit * 1.6, height: unit * 0.8)
        let text = attributed(mark.text, unit: unit).boundingRect(with: CGSize(width: max(size.width - pad.width * 2, 1), height: .greatestFiniteMagnitude), options: .usesLineFragmentOrigin)
        let w = ceil(text.width) + pad.width * 2, h = ceil(text.height) + pad.height * 2
        return CGRect(x: max(0, min(at.x, size.width - w)), y: max(0, min(at.y - h / 2, size.height - h)), width: w, height: h)
    }

    private static func arrow(from a: CGPoint, to b: CGPoint, unit: CGFloat) -> CGPath {
        let length = max(hypot(b.x - a.x, b.y - a.y), 1)
        let along = CGVector(dx: (b.x - a.x) / length, dy: (b.y - a.y) / length)
        let head = min(unit * 5, length * 0.6), half = head * 0.52, shaft = head * 0.17
        func p(_ t: CGFloat, _ side: CGFloat) -> CGPoint { CGPoint(x: a.x + along.dx * t - along.dy * side, y: a.y + along.dy * t + along.dx * side) }
        let path = CGMutablePath()
        path.addLines(between: [p(0, shaft * 0.5), p(length - head * 0.86, shaft), p(length - head, half), p(length, 0), p(length - head, -half), p(length - head * 0.86, -shaft), p(0, -shaft * 0.5)])
        path.closeSubpath()
        return path
    }

    /// Outlines only count near their line, so that something can still be put inside a box.
    static func hits(_ mark: NormalizedImageAnnotation, at p: CGPoint, size: CGSize, unit: CGFloat) -> Bool {
        let slop = max(6, unit)
        switch mark.tool {
        case .mosaic, .opaqueMask: return mark.rect(in: size).insetBy(dx: -4, dy: -4).contains(p)
        case .text, .number: return labelRect(mark, size: size, unit: unit).insetBy(dx: -2, dy: -2).contains(p)
        case .highlightBox:
            let rect = mark.rect(in: size)
            return rect.insetBy(dx: -slop, dy: -slop).contains(p) && !rect.insetBy(dx: slop, dy: slop).contains(p)
        case .arrow:
            let a = CGPoint(x: mark.from.x * size.width, y: mark.from.y * size.height), b = CGPoint(x: mark.to.x * size.width, y: mark.to.y * size.height)
            let d = CGVector(dx: b.x - a.x, dy: b.y - a.y), squared = max(d.dx * d.dx + d.dy * d.dy, 1)
            let t = max(0, min(1, ((p.x - a.x) * d.dx + (p.y - a.y) * d.dy) / squared))
            return hypot(p.x - a.x - t * d.dx, p.y - a.y - t * d.dy) <= slop * 1.5
        }
    }
}

// MARK: - Unified Single-Surface Persistent Top Image Card (Closes ONLY on ✕)

public struct TopImageFloatingCardView: View {
    public let payload: CapturePayload
    public let nsImage: NSImage
    public let stackIndex: Int
    public let stackCount: Int
    public let actions: [ActionDescriptor]
    public let aiRoutes: [AIRouteMenuItem]
    public let aiOperations: AIOperationMenu
    @ObservedObject public var settings: AppSettings
    public let onNavigateStack: (Int) -> Void
    public let onPinToDesktop: () -> Void
    public let onExplicitClose: () -> Void
    /// Opens the editor, with what was found so far (nil: still looking).
    let onAnnotate: ([DetectedSensitiveRegion]?) -> Void
    public let onTriggerAction: (ActionDescriptor) -> Void
    public let onTriggerAIRoute: (AIRouteMenuItem) -> Void
    public let onTriggerNoteTarget: (NoteTargetConfig) -> Void

    @State private var showLargePreview = false
    /// Background on-device scan result for the current image; `nil` while scanning.
    @State private var detectedRegions: [DetectedSensitiveRegion]?
    @State private var isHoveringImage = false

    private static let cardWidth: CGFloat = 308

    public init(
        payload: CapturePayload,
        nsImage: NSImage,
        stackIndex: Int,
        stackCount: Int,
        actions: [ActionDescriptor],
        aiRoutes: [AIRouteMenuItem],
        aiOperations: AIOperationMenu = AIOperationMenu(),
        settings: AppSettings,
        onNavigateStack: @escaping (Int) -> Void,
        onPinToDesktop: @escaping () -> Void,
        onExplicitClose: @escaping () -> Void,
        onAnnotate: @escaping ([DetectedSensitiveRegion]?) -> Void = { _ in },
        onTriggerAction: @escaping (ActionDescriptor) -> Void,
        onTriggerAIRoute: @escaping (AIRouteMenuItem) -> Void,
        onTriggerNoteTarget: @escaping (NoteTargetConfig) -> Void = { _ in }
    ) {
        self.payload = payload
        self.nsImage = nsImage
        self.stackIndex = stackIndex
        self.stackCount = stackCount
        self.actions = actions
        self.aiRoutes = aiRoutes
        self.aiOperations = aiOperations
        self.settings = settings
        self.onNavigateStack = onNavigateStack
        self.onPinToDesktop = onPinToDesktop
        self.onExplicitClose = onExplicitClose
        self.onAnnotate = onAnnotate
        self.onTriggerAction = onTriggerAction
        self.onTriggerAIRoute = onTriggerAIRoute
        self.onTriggerNoteTarget = onTriggerNoteTarget
    }

    public var body: some View {
        let _ = settings.appLanguage
        let fg = popForegroundColor(for: settings.appearancePreset)

        VStack(spacing: 0) {
            // Single clean header strip above image (never obscures captured content!)
            HStack(spacing: 6) {
                if stackCount > 1 {
                    HStack(spacing: 3) {
                        Button {
                            onNavigateStack(-1)
                        } label: {
                            PopIconView("chevron-left", size: 12, color: fg.opacity(0.85))
                                .frame(width: 18, height: 20)
                        }
                        .buttonStyle(PopTactileButtonStyle())
                        .disabled(stackIndex <= 0)
                        .accessibilityLabel(L("Previous Screenshot", "上一张截图"))

                        Text("\(stackIndex + 1)/\(stackCount)")
                            .font(.system(size: 11, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(fg.opacity(0.75))

                        Button {
                            onNavigateStack(1)
                        } label: {
                            PopIconView("chevron-right", size: 12, color: fg.opacity(0.85))
                                .frame(width: 18, height: 20)
                        }
                        .buttonStyle(PopTactileButtonStyle())
                        .disabled(stackIndex >= stackCount - 1)
                        .accessibilityLabel(L("Next Screenshot", "下一张截图"))
                    }
                }

                // Empty header space is the card's drag handle (the image itself drags out as a file).
                Color.clear
                    .frame(minWidth: 8, maxWidth: .infinity, minHeight: 22, maxHeight: 22)
                    .overlay(WindowDragArea())

                Button { onAnnotate(detectedRegions) } label: {
                    let detected = detectedRegions?.count ?? 0
                    HStack(spacing: 3.5) {
                        PopIconView(detected > 0 ? "shield-alert" : "pencil", size: 12, color: detected > 0 ? .orange : fg.opacity(0.82))
                        Text(detected > 0 ? L("\(detected) Found · Redact", "检出 \(detected) 处 · 打码") : L("Annotate", "标注"))
                            .fixedSize()
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(detected > 0 ? Color.orange : fg.opacity(0.84))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(detected > 0 ? Color.orange.opacity(0.14) : Color.primary.opacity(0.07), in: Capsule())
                }
                .buttonStyle(PopTactileButtonStyle(hoverShape: AnyShape(Capsule())))
                .accessibilityLabel(detectedCountLabel.map { L("Annotate & Redact, \($0)", "标注与打码，\($0)") } ?? L("Annotate & Redact", "标注与打码"))
                .popHoverTip(
                    detectedCountLabel.map { L("\($0). Click to cover them, then check", "\($0)，点击自动遮盖后逐个核对") }
                        ?? L("Arrows, boxes, text, numbers, mosaic and masks", "箭头、方框、文字、序号、马赛克、遮盖"),
                    appearance: settings.appearancePreset
                )

                Button(action: onPinToDesktop) {
                    PopIconView("pin", size: 13, color: fg.opacity(0.72))
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(PopTactileButtonStyle())
                .accessibilityLabel(L("Float on Desktop", "钉在桌面"))
                .popHoverTip(L("Float on Desktop: always-on-top reference image, draggable and translucent", "钉在桌面：置顶贴图，可拖动、半透明对照"), appearance: settings.appearancePreset)

                PopCloseButton(label: L("Close Screenshot Card", "关闭截图卡片"), action: onExplicitClose)
                .popHoverTip(L("Close Screenshot Card", "关闭截图卡片"), appearance: settings.appearancePreset)
            }
            .padding(.horizontal, 11)
            .padding(.top, 9)
            .padding(.bottom, 6)
            .zIndex(1) // hover tips hang below the header, over the content

            // Clean unobstructed screenshot canvas with exact aspect-fit gesture normalization!
            GeometryReader { geo in
                let contentRect = ImageAnnotationRenderer.aspectFitRect(imageSize: nsImage.size, in: geo.size)
                ZStack(alignment: .topLeading) {
                    Image(nsImage: nsImage)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: contentRect.width, height: contentRect.height)
                        .clipShape(RoundedRectangle(cornerRadius: PopRadius.sm, style: .continuous))
                        .position(x: contentRect.midX, y: contentRect.midY)

                }
                .overlay(alignment: .bottomTrailing) {
                    if isHoveringImage {
                        Text(L("↖ Drag to any app · Click to zoom", "↖ 拖到任意应用 · 点击放大"))
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.black.opacity(0.55), in: Capsule())
                            .padding(6)
                            .allowsHitTesting(false)
                    }
                }
                .onHover { isHoveringImage = $0 }
                .onDrag {
                    if let url = payload.imageURL {
                        return CaptureImageCodec.makeDragItemProvider(
                            for: url,
                            key: RecentCapturesStore.shared.imageDecryptionKey(for: url)
                        )
                    }
                    return NSItemProvider(object: nsImage)
                }
                .onTapGesture {
                    showLargePreview.toggle()
                }
            }
            .frame(width: Self.cardWidth, height: previewHeight(targetWidth: Self.cardWidth))
            .padding(.horizontal, 10)
            .padding(.bottom, 8)

            Rectangle()
                .fill(Color.primary.opacity(0.08))
                .frame(height: 0.7)

            CapsuleActionBarView(
                actions: actions,
                maxPrimaryCount: settings.maxPrimaryActions,
                appearance: settings.appearancePreset,
                tooltipPlacement: .top,
                embeddedInCard: true,
                aiRoutes: aiRoutes,
                aiOperations: aiOperations,
                noteTargets: settings.noteTargets,
                activeNoteTargetName: settings.activeNoteTarget.displayName,
                onTriggerAction: onTriggerAction,
                onTriggerAIRoute: onTriggerAIRoute,
                onTriggerNoteTarget: onTriggerNoteTarget
            )
            .padding(.vertical, 3)
        }
        .popNativeSurface(preset: settings.appearancePreset, shape: .roundedCard(PopRadius.xl))
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .padding(.bottom, 16)
        .environment(\.locale, settings.effectiveLocale)
        .popover(isPresented: $showLargePreview, arrowEdge: .bottom) {
            Image(nsImage: nsImage)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(maxWidth: 640, maxHeight: 500)
                .padding(10)
                // The card's app stays in the background, so the popover's click-outside dismissal never fires.
                .contentShape(Rectangle())
                .onTapGesture { showLargePreview = false }
                .onExitCommand { showLargePreview = false }
                .overlay(alignment: .topTrailing) {
                    Button { showLargePreview = false } label: {
                        PopIconView("x", size: 13, color: .white)
                            .frame(width: 24, height: 24)
                            .background(Color.black.opacity(0.55), in: Circle())
                    }
                    .buttonStyle(PopTactileButtonStyle(hoverShape: AnyShape(Circle())))
                    .accessibilityLabel(L("Close Preview", "关闭预览"))
                    .padding(16)
                }
        }
        // Pre-scan as soon as the card shows (cancelled automatically on image change / close), so the editor opens with them covered.
        .task(id: payload.imageURL) {
            detectedRegions = nil
            let found = await SensitiveImageDetector.scan(nsImage)
            if !Task.isCancelled { detectedRegions = found }
        }
    }

    private var detectedCountLabel: String? {
        guard let regions = detectedRegions, !regions.isEmpty else { return nil }
        var seen = Set<String>()
        let sep = L(", ", "、")
        let categories = regions.map(\.category).filter { seen.insert($0).inserted }.joined(separator: sep)
        return L("Detected \(regions.count) sensitive item(s) (\(categories))", "检测到 \(regions.count) 处敏感信息（\(categories)）")
    }

    private func previewHeight(targetWidth: CGFloat) -> CGFloat {
        let aspect = max(0.35, min(2.4, nsImage.size.height / max(nsImage.size.width, 1)))
        return min(max(targetWidth * aspect, 110), 200)
    }

}

// MARK: - Lightweight Toast Notification HUD

@MainActor
public final class ToastHUDController {
    public static let shared = ToastHUDController()

    private var panel: FadingPanel?
    private var dismissWorkItem: DispatchWorkItem?
    private var lastMessage: String?

    public var currentWindowID: CGWindowID? {
        guard let panel, panel.isVisible else { return nil }
        return CGWindowID(panel.windowNumber)
    }

    private init() {}

    public func show(
        message: String,
        symbol: String = "checkmark.circle.fill",
        tint: Color = .popAccent,
        duration: TimeInterval = 2.4,
        aboveBrushOverlay: Bool = false
    ) {
        dismissWorkItem?.cancel()
        panel?.orderOut(nil)
        lastMessage = message

        let view = HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(tint)
            Text(message)
                .font(.system(size: 13, weight: .medium))
                .lineLimit(2)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .popNativeSurface(preset: AppSettings.shared.appearancePreset, shape: .capsule)
        .padding(10)

        let hosting = NSHostingView(rootView: view)
        hosting.layoutSubtreeIfNeeded()
        let fitting = hosting.fittingSize
        let screen = AXService.screenContaining(appKitPoint: NSEvent.mouseLocation) ?? NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let frame = CGRect(
            x: visible.midX - fitting.width * 0.5,
            y: visible.minY + 48,
            width: fitting.width,
            height: fitting.height
        )

        // One panel for every toast: a new NSPanel costs a WindowServer round trip (7–21 ms) per toast.
        let hud = reusablePanel
        hud.setFrame(frame, display: false)
        // The brush overlay sits at .screenSaver: a hint shown while it is up must go above it.
        hud.level = aboveBrushOverlay ? NSWindow.Level(NSWindow.Level.screenSaver.rawValue + 1) : .statusBar
        hud.contentView = hosting
        hud.orderFrontRegardless()
        self.panel = hud

        let work = DispatchWorkItem { [weak self] in
            self?.hide()
        }
        self.dismissWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }

    /// Hides the toast now if it still shows `message` (a newer toast is left alone).
    public func dismiss(ifShowing message: String) {
        guard panel != nil, lastMessage == message else { return }
        dismissWorkItem?.cancel()
        hide()
    }

    private func hide() {
        panel?.orderOutReleasingContent()
        panel = nil
    }

    private lazy var reusablePanel: FadingPanel = {
        let hud = FadingPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        hud.isOpaque = false
        hud.backgroundColor = .clear
        hud.hasShadow = false
        hud.ignoresMouseEvents = true
        hud.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        hud.isReleasedWhenClosed = false
        return hud
    }()
}
