import AppKit
import SwiftUI
import PopAllInOneCore

@main
struct PopAllInOneMain {
    static func main() {
        let app = NSApplication.shared
        let delegate = PopAllInOneAppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

@MainActor
final class PopAllInOneAppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private var statusItem: NSStatusItem?
    private let popover = NSPopover()
    private var lastExternalApp: (bundleID: String, name: String)?
    private var workspaceObserver: NSObjectProtocol?
    private var windowObservers: [NSObjectProtocol] = []
    private var hasFinishedLaunching = false
    private var pendingOpenURLs: [URL] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMainMenu()
        setupStatusItem()
        observeActiveExternalApplication()
        observeStandardWindows()

        let coordinator = AppCoordinator.shared
        coordinator.onOpenSettingsTab = { tab, pluginDraft in
            SettingsWindowController.shared.open(tab: tab, pluginDraft: pluginDraft)
        }
        coordinator.onShowPluginReviewDialog = { plugin, source in
            PluginReviewWindowController.shared.presentReview(for: plugin, source: source)
        }
        coordinator.onShowOnboarding = {
            OnboardingWindowController.shared.show()
        }
        coordinator.start()
        AppUpdater.shared.start()

        hasFinishedLaunching = true
        if !pendingOpenURLs.isEmpty {
            let queued = pendingOpenURLs
            pendingOpenURLs.removeAll()
            handleOpenURLs(queued)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let workspaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(workspaceObserver)
        }
        AppCoordinator.shared.shutdown()
    }

    /// The status item can be hidden by the notch or Bartender/Ice: launching the running app again
    /// (Spotlight / Raycast / Finder) opens Settings so it is never unreachable (PopClip 2025.9, Snapzy #674).
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        let settings = SettingsWindowController.shared
        settings.open(tab: settings.selectedTab)
        return false
    }

    /// Drop the popover's SwiftUI tree once closed so it stops observing stores in the background.
    func popoverDidClose(_ notification: Notification) {
        popover.contentViewController = nil
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard hasFinishedLaunching else {
            pendingOpenURLs.append(contentsOf: urls)
            return
        }
        handleOpenURLs(urls)
    }

    private func handleOpenURLs(_ urls: [URL]) {
        var pluginFileURLs: [URL] = []
        for url in urls {
            if url.scheme?.lowercased() == "popallinone" {
                handleDeepLink(url)
            } else if url.isFileURL {
                pluginFileURLs.append(url)
            }
        }
        if !pluginFileURLs.isEmpty {
            AppCoordinator.shared.importPluginPackageFiles(pluginFileURLs)
        }
    }

    private func handleDeepLink(_ url: URL) {
        let host = (url.host ?? "").lowercased()
        let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let query = Dictionary(
            (comps?.queryItems ?? []).map { ($0.name.lowercased(), $0.value ?? "") },
            uniquingKeysWith: { _, new in new }
        )

        switch host {
        case "settings":
            let tab = Int(query["tab"] ?? "0") ?? 0
            let subTab: ServiceProvidersSettingsTab.SubTab? = {
                switch query["sub"]?.lowercased() {
                case "ocr": return .ocr
                case "translation", "translate": return .translation
                case "search": return .search
                case "ai": return .ai
                case "tts", "speech": return .tts
                case "notes", "note": return .notes
                default: return nil
                }
            }()
            SettingsWindowController.shared.open(tab: tab, providerSubTab: subTab)
        case "history":
            CaptureHistoryPanelController.shared.toggle()
        case "plugin":
            PluginDirectory.install(id: query["id"] ?? "")
        case "repeatocr":
            AppCoordinator.shared.repeatLastOCRRegion()
        case "onboarding":
            OnboardingWindowController.shared.show()
        case "menubar":
            toggleStatusPopover(nil)
        case "brush":
            let mode: BrushInvocationMode
            switch query["mode"]?.lowercased() {
            case "screenshot": mode = .forceScreenshot
            case "ocr": mode = .forceOCR
            default: mode = .smart
            }
            AppCoordinator.shared.triggerBrushManually(mode: mode)
        case "appearance":
            if let raw = query["preset"], let preset = AppearancePreset(rawValue: raw) {
                AppSettings.shared.appearancePreset = preset
            }
        default:
            break
        }
    }

    /// Stay a menu bar tool, but show a Dock icon and ⌘Tab entry while a standard window is open,
    /// otherwise Settings gets buried behind other apps with no way back.
    private func observeStandardWindows() {
        windowObservers = [NSWindow.didBecomeKeyNotification, NSWindow.willCloseNotification].map {
            NotificationCenter.default.addObserver(forName: $0, object: nil, queue: .main) { _ in
                // Deferred: on willClose the closing window is still visible.
                Task { @MainActor in PopAllInOneAppDelegate.syncDockIcon() }
            }
        }
    }

    private static func syncDockIcon() {
        let policy: NSApplication.ActivationPolicy = NSApp.windows.contains(where: \.keepsDockIconVisible) ? .regular : .accessory
        if policy == .regular {
            (NSApp.delegate as? PopAllInOneAppDelegate)?.setupMainMenu()
        }
        guard NSApp.activationPolicy() != policy else { return }
        NSApp.setActivationPolicy(policy)
    }

    /// Accessory apps show no menu bar, but `mainMenu` key equivalents still fire while our window is key:
    /// ⌘W closes Settings / review windows, ⌘C/⌘V/⌘A/⌘Z work inside Settings text fields.
    private func setupMainMenu() {
        // First item is always the app menu; it only shows while a window gives us a Dock icon.
        let appMenu = NSMenu(title: "PopAllInOne")
        appMenu.addItem(withTitle: L("Hide PopAllInOne", "隐藏 PopAllInOne"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: L("Quit PopAllInOne", "退出 PopAllInOne"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        let fileMenu = NSMenu(title: L("File", "文件"))
        fileMenu.addItem(withTitle: L("Close Window", "关闭窗口"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        // ⌘Q only closes our window: a background tool quit by habit would silently stop selection popups.
        // Quitting stays one click away in the menu bar popover.
        fileMenu.addItem(withTitle: L("Close Window (Keep Running)", "关闭窗口（保持后台运行）"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "q")
        let editMenu = NSMenu(title: L("Edit", "编辑"))
        editMenu.addItem(withTitle: L("Undo", "撤销"), action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: L("Redo", "重做"), action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(withTitle: L("Cut", "剪切"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: L("Copy", "拷贝"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: L("Paste", "粘贴"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: L("Select All", "全选"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let mainMenu = NSMenu()
        for submenu in [appMenu, fileMenu, editMenu] {
            let item = NSMenuItem()
            item.submenu = submenu
            mainMenu.addItem(item)
        }
        NSApp.mainMenu = mainMenu
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.image = .popStatusIcon()
            button.action = #selector(toggleStatusPopover(_:))
            button.target = self
        }
        self.statusItem = item

        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
    }

    private func observeActiveExternalApplication() {
        let ownBundleID = Bundle.main.bundleIdentifier ?? "com.popallinone.app"
        if let current = NSWorkspace.shared.frontmostApplication,
           let bid = current.bundleIdentifier,
           bid != ownBundleID {
            lastExternalApp = (bid, current.localizedName ?? bid)
        }

        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  let bid = app.bundleIdentifier,
                  bid != ownBundleID else {
                return
            }
            let name = app.localizedName ?? bid
            Task { @MainActor in
                self?.lastExternalApp = (bid, name)
            }
        }
    }

    @objc private func toggleStatusPopover(_ sender: AnyObject?) {
        if popover.isShown {
            popover.performClose(sender)
            return
        }
        PermissionManager.shared.refreshPermissions()
        let content = MenuBarPopoverView(
            settings: AppSettings.shared,
            permissions: PermissionManager.shared,
            recentCaptures: RecentCapturesStore.shared,
            coordinator: AppCoordinator.shared,
            lastExternalApp: lastExternalApp,
            onClosePopover: { [weak self] in
                self?.popover.performClose(nil)
            },
            onOpenSettings: { tab in
                SettingsWindowController.shared.open(tab: tab)
            }
        )
        popover.contentViewController = NSHostingController(rootView: content)
        if let button = statusItem?.button {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }
}
