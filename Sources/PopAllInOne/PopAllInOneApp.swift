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
        case "preview":
            presentLivePreview(kind: query["kind"]?.lowercased() ?? "ocr")
        default:
            break
        }
    }

    private func presentLivePreview(kind: String) {
        let screen = NSScreen.main?.frame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        switch kind {
        case "text":
            let payload = CapturePayload(
                source: .mouseSelection,
                text: L("PopAllInOne native selection action bar preview", "PopAllInOne 原生划词动作栏预览"),
                isEditable: true,
                anchorRectOnScreen: CGRect(x: screen.midX - 110, y: screen.midY, width: 220, height: 28),
                screenFrame: screen
            )
            AppCoordinator.shared.presentCapturedPayload(payload)

        case "ocr":
            let payload = CapturePayload(
                source: .brushOCR,
                text: L(
                    "PopAllInOne on-device character-level OCR preview. Edit text inline and run any action below.",
                    "今天去公园看樱花 · PopAllInOne 离线字符级文字提取，支持直接微调文本并执行下方动作。"
                ),
                isEditable: false,
                anchorRectOnScreen: CGRect(x: screen.midX - 140, y: screen.midY, width: 280, height: 32),
                screenFrame: screen
            )
            AppCoordinator.shared.presentCapturedPayload(payload)

        case "image":
            let imgSize = CGSize(width: 560, height: 320)
            let img = NSImage(size: imgSize, flipped: false) { rect in
                NSColor(calibratedRed: 0.13, green: 0.15, blue: 0.19, alpha: 1).setFill()
                NSBezierPath(roundedRect: rect, xRadius: 16, yRadius: 16).fill()
                let titleAttrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: 26, weight: .bold),
                    .foregroundColor: NSColor.white
                ]
                let subAttrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.monospacedSystemFont(ofSize: 15, weight: .medium),
                    .foregroundColor: NSColor.systemTeal
                ]
                (L("PopAllInOne Screenshot Preview", "PopAllInOne 圈选截图示例") as NSString).draw(at: CGPoint(x: 42, y: 180), withAttributes: titleAttrs)
                ("swift test -> 8/8 passed in 1.01s" as NSString).draw(at: CGPoint(x: 42, y: 120), withAttributes: subAttrs)
                return true
            }
            if let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil),
               let saved = RecentCapturesStore.shared.saveCGImage(cg, prefix: "preview") {
                let payload = CapturePayload(
                    source: .brushLasso,
                    imageURL: saved,
                    imageSize: imgSize,
                    isEditable: false,
                    anchorRectOnScreen: CGRect(x: screen.midX - 140, y: screen.midY - 80, width: 280, height: 160),
                    screenFrame: screen
                )
                AppCoordinator.shared.presentCapturedPayload(payload)
            }

        case "streaming":
            let payload = CapturePayload(
                source: .mouseSelection,
                text: L("Summarize the advantages of NSEvent global monitors in Swift with a short example.", "请总结 Swift 中 NSEvent 全局监听的优势并给出示例。"),
                isEditable: true,
                anchorRectOnScreen: CGRect(x: screen.midX - 140, y: screen.midY + 120, width: 280, height: 32),
                screenFrame: screen
            )
            AppCoordinator.shared.presentPreviewStreamingMarkdown(payload: payload)

        case "translate":
            let payload = CapturePayload(
                source: .mouseSelection,
                text: L(
                    "PopAllInOne is a native macOS utility for instant selection actions, single-stroke Screen Brush OCR, and customizable AI & service providers.",
                    "PopAllInOne 是一款原生 macOS 工具，选中文字或用屏幕画笔圈选内容，动作即刻出现在手边。"
                ),
                isEditable: true,
                anchorRectOnScreen: CGRect(x: screen.midX - 140, y: screen.midY + 110, width: 280, height: 32),
                screenFrame: screen
            )
            AppCoordinator.shared.presentPreviewTranslation(payload: payload)

        case "smart_color":
            let payload = CapturePayload(
                source: .mouseSelection,
                text: "#5393FF",
                isEditable: true,
                anchorRectOnScreen: CGRect(x: screen.midX - 110, y: screen.midY, width: 220, height: 28),
                screenFrame: screen
            )
            AppCoordinator.shared.presentCapturedPayload(payload)

        case "smart_math":
            let payload = CapturePayload(
                source: .mouseSelection,
                text: "(1920 - 120) / 4 + 42",
                isEditable: true,
                anchorRectOnScreen: CGRect(x: screen.midX - 110, y: screen.midY, width: 220, height: 28),
                screenFrame: screen
            )
            AppCoordinator.shared.presentCapturedPayload(payload)

        case "smart_url":
            let payload = CapturePayload(
                source: .mouseSelection,
                text: "icons.kubai.design/icons",
                isEditable: false,
                anchorRectOnScreen: CGRect(x: screen.midX - 110, y: screen.midY, width: 220, height: 28),
                screenFrame: screen
            )
            AppCoordinator.shared.presentCapturedPayload(payload)

        case "keyboard":
            let payload = CapturePayload(
                source: .keyboardSelection,
                text: L("Press ⌥⌘P to summon the Action Bar from the keyboard; use 1–9 and arrow keys.", "按 ⌥⌘P 通过键盘唤起动作栏，支持数字键 1–9 与方向键直达"),
                isEditable: true,
                anchorRectOnScreen: CGRect(x: screen.midX - 140, y: screen.midY, width: 280, height: 28),
                screenFrame: screen
            )
            AppCoordinator.shared.presentCapturedPayload(payload, enableKeyboardNavigation: true)

        case "closeall":
            AppCoordinator.shared.dismissSelectionPanel()
            AppCoordinator.shared.closeTopImageCardExplicitly()
            AppCoordinator.shared.dismissStreamingPanel()
            AppCoordinator.shared.dismissTranslationPanel()
            SettingsWindowController.shared.closeIfOpen()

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

    // Keep the app icon's folded speech bubble and cut the three action dots into its right face.
    private func makeStatusIcon() -> NSImage {
        let icon = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            let path = NSBezierPath()
            let top = NSPoint(x: 9, y: 0.7)
            let right = NSPoint(x: 17, y: 5.1)
            let bottomRight = NSPoint(x: 17, y: 12.7)
            let bottom = NSPoint(x: 9, y: 17.1)
            let notch = NSPoint(x: 5.15, y: 15)
            let tail = NSPoint(x: 1, y: 17.3)
            let left = NSPoint(x: 1, y: 5.1)
            path.move(to: notch)
            path.appendArc(from: tail, to: left, radius: 0.7)
            path.appendArc(from: left, to: top, radius: 1.55)
            path.appendArc(from: top, to: right, radius: 1.55)
            path.appendArc(from: right, to: bottomRight, radius: 1.55)
            path.appendArc(from: bottomRight, to: bottom, radius: 1.55)
            path.appendArc(from: bottom, to: notch, radius: 1.55)
            path.close()

            path.windingRule = .evenOdd
            path.move(to: NSPoint(x: 3.55, y: 5.6))
            path.line(to: NSPoint(x: 9, y: 2.65))
            path.line(to: NSPoint(x: 14.45, y: 5.6))
            path.line(to: NSPoint(x: 9, y: 8.55))
            path.close()
            for i in -1...1 {
                let x = 13 + CGFloat(i) * 2.4
                let y = 10.95 - CGFloat(i) * 1.3
                path.appendOval(in: NSRect(x: x - 0.9, y: y - 0.9, width: 1.8, height: 1.8))
            }
            NSColor.black.setFill()
            path.fill()
            return true
        }
        icon.isTemplate = true
        icon.accessibilityDescription = "PopAllInOne"
        return icon
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.image = makeStatusIcon()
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
