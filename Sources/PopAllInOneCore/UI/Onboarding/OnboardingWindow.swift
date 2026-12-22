import SwiftUI
import AppKit

// MARK: - Mandatory Full-Code Security Review Window for Plugin Installation

@MainActor
public final class PluginReviewWindowController: NSObject, NSWindowDelegate {
    public static let shared = PluginReviewWindowController()
    private struct QueuedReview {
        let plugin: PluginDefinition
        let source: PluginInstallSource
        let onApproved: () -> Void
        let onDeclined: () -> Void
    }

    private var window: NSWindow?
    private var pendingReviews: [QueuedReview] = []
    private var batchInstalledCount = 0
    private var batchSkippedCount = 0
    private var batchMalformedCount = 0
    private var batchActive = false
    private var pendingCloseDeclineHandler: (() -> Void)?

    public var isPresentingReview: Bool { window != nil }
    public var pendingQueueCount: Int { pendingReviews.count }

    public func isPointInsideWindow(_ pt: CGPoint) -> Bool {
        window?.isFrontmostHit(at: pt) ?? false
    }

    private override init() {
        super.init()
    }

    public func windowWillClose(_ notification: Notification) {
        // If user closed the review window via the red traffic-light button, advance sequential queue cleanly!
        if let handler = pendingCloseDeclineHandler {
            pendingCloseDeclineHandler = nil
            window = nil
            handler()
        }
    }

    /// Presents a sequential code-review queue for multiple plugins (e.g. backup import) so ZERO plugins bypass review!
    public func presentSequentialReview(
        for plugins: [PluginDefinition],
        malformedCount: Int = 0,
        source: PluginInstallSource = .backupImport
    ) {
        if !batchActive {
            batchInstalledCount = 0
            batchSkippedCount = 0
            batchMalformedCount = malformedCount
            batchActive = true
        } else {
            batchMalformedCount += malformedCount
        }
        for plugin in plugins {
            pendingReviews.append(QueuedReview(
                plugin: plugin,
                source: source,
                onApproved: { [weak self] in self?.batchInstalledCount += 1 },
                onDeclined: { [weak self] in self?.batchSkippedCount += 1 }
            ))
        }
        if window == nil {
            presentNextQueuedReview()
        }
    }

    public func presentReview(
        for plugin: PluginDefinition,
        source: PluginInstallSource = .workshop,
        onApproved: @escaping () -> Void = {},
        onDeclined: @escaping () -> Void = {}
    ) {
        // Never overwrite an active review window or drop its pending queue callback — enqueue cleanly!
        let item = QueuedReview(plugin: plugin, source: source, onApproved: onApproved, onDeclined: onDeclined)
        if window != nil {
            pendingReviews.append(item)
            return
        }
        showReviewWindow(for: item)
    }

    private func presentNextQueuedReview() {
        guard !pendingReviews.isEmpty else {
            if batchActive {
                let installed = batchInstalledCount
                let skipped = batchSkippedCount
                let malformed = batchMalformedCount
                batchActive = false
                batchInstalledCount = 0
                batchSkippedCount = 0
                batchMalformedCount = 0
                if installed > 0 || skipped > 0 || malformed > 0 {
                    var parts: [String] = []
                    if installed > 0 { parts.append(L("\(installed) installed", "已安装 \(installed) 个")) }
                    if skipped > 0 { parts.append(L("\(skipped) skipped", "跳过 \(skipped) 个")) }
                    if malformed > 0 { parts.append(L("\(malformed) invalid", "无效格式 \(malformed) 个")) }
                    let sep = L(", ", "，")
                    ToastHUDController.shared.show(
                        message: L("Plugin review complete: \(parts.joined(separator: sep))", "插件审查完成：\(parts.joined(separator: sep))"),
                        duration: 3.4
                    )
                }
            }
            return
        }
        let next = pendingReviews.removeFirst()
        showReviewWindow(for: next)
    }

    private func showReviewWindow(for item: QueuedReview) {
        let plugin = item.plugin
        let finishApproved: () -> Void = { [weak self] in
            item.onApproved()
            self?.presentNextQueuedReview()
        }
        let finishDeclined: () -> Void = { [weak self] in
            item.onDeclined()
            self?.presentNextQueuedReview()
        }

        let existing = PluginStore.shared.plugin(id: plugin.id)
        if let existing, existing.rawSource == plugin.rawSource {
            ToastHUDController.shared.show(message: L("Plugin \"\(plugin.name)\" is already installed with identical content", "插件「\(plugin.name)」已安装，内容没有变化"))
            finishDeclined()
            return
        }
        let view = PluginReviewDialogView(
            plugin: plugin,
            source: item.source,
            replacing: existing,
            onOpenInWorkshop: item.source == .workshop ? nil : { [weak self] in
                self?.pendingCloseDeclineHandler = nil
                self?.window?.delegate = nil
                self?.window?.close()
                self?.window = nil
                finishDeclined()
                SettingsWindowController.shared.open(tab: SettingsWindowController.workshopTab, pluginDraft: plugin.rawSource)
            },
            onConfirmInstall: { [weak self] in
                self?.pendingCloseDeclineHandler = nil
                do {
                    try PluginStore.shared.saveApprovedPlugin(plugin, replacingExisting: existing != nil)
                    if existing == nil {
                        AppSettings.shared.disabledActionIDs.remove(plugin.actionID)
                    }
                    ToastHUDController.shared.show(
                        message: existing != nil
                            ? L("Updated plugin \"\(plugin.name)\"", "插件「\(plugin.name)」已更新")
                            : L("Installed \"\(plugin.name)\" — select content to use it", "已安装「\(plugin.name)」，选中内容就能用")
                    )
                    self?.window?.delegate = nil
                    self?.window?.close()
                    self?.window = nil
                    finishApproved()
                } catch {
                    ToastHUDController.shared.show(message: L("Failed to save: \(error.localizedDescription)", "保存失败：\(error.localizedDescription)"), symbol: "xmark.octagon", tint: .red)
                    self?.window?.delegate = nil
                    self?.window?.close()
                    self?.window = nil
                    finishDeclined()
                }
            },
            onCancel: { [weak self] in
                self?.pendingCloseDeclineHandler = nil
                self?.window?.delegate = nil
                self?.window?.close()
                self?.window = nil
                finishDeclined()
            }
        )

        let win = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 560, height: 620),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.contentViewController = NSHostingController(rootView: view)
        win.delegate = self
        self.pendingCloseDeclineHandler = finishDeclined
        win.center()
        win.isReleasedWhenClosed = false
        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
        self.window = win
    }

    /// Test helper: simulates clicking the macOS red traffic-light close button on the active review window.
    public func closeActiveWindowForTesting() {
        window?.performClose(nil)
    }
}

private struct PluginReviewDialogView: View {
    @Environment(\.colorScheme) private var scheme
    let plugin: PluginDefinition
    let source: PluginInstallSource
    let replacing: PluginDefinition?
    let onOpenInWorkshop: (() -> Void)?
    let onConfirmInstall: () -> Void
    let onCancel: () -> Void

    @State private var copiedSource = false

    private var versionTransitionLabel: String? {
        if let oldVer = replacing?.version, let newVer = plugin.version, oldVer != newVer {
            return "v\(oldVer) → v\(newVer)"
        }
        if let ver = plugin.version {
            return ver.hasPrefix("v") ? ver : "v\(ver)"
        }
        return nil
    }

    /// Permissions the installed version did not have. An update must not gain access quietly.
    private var addedPermissions: [PluginPermission] {
        guard let replacing else { return [] }
        return plugin.permissions.filter { !replacing.permissions.contains($0) }
    }

    var body: some View {
        let palette = PopPalette(colorScheme: scheme)
        let isReviewed = plugin.isOfficiallyReviewed
        let cautions = isReviewed ? [] : PluginLinter.cautions(for: plugin)

        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                PopActionIconView(raw: plugin.iconRaw, size: 20, color: palette.primaryText)
                    .frame(width: 42, height: 42)
                    .background(palette.elevatedSurface, in: RoundedRectangle(cornerRadius: PopRadius.md, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: PopRadius.md, style: .continuous).strokeBorder(palette.hairlineBorder, lineWidth: 0.8))

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(replacing != nil ? L("Update \"\(plugin.name)\"", "更新「\(plugin.name)」") : L("Install \"\(plugin.name)\"", "安装「\(plugin.name)」"))
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(palette.primaryText)
                            .lineLimit(1)
                        PopStatusPill(isReviewed ? L("Official", "官方已审核") : L("Unverified", "未经官方审核"), tone: isReviewed ? .success : .neutral)
                    }
                    HStack(spacing: 6) {
                        Text([plugin.author.map { L("By \($0)", "作者 \($0)") }, versionTransitionLabel, L("From \(source.badgeTitle)", "来自\(source.badgeTitle)")]
                            .compactMap { $0 }.joined(separator: " · "))
                            .font(.system(size: 12))
                            .foregroundStyle(palette.secondaryText)
                            .lineLimit(1)
                        if let homepageURL = plugin.homepageURL {
                            Button(L("Homepage", "项目主页")) { NSWorkspace.shared.open(homepageURL) }
                                .buttonStyle(PopInlineButtonStyle(tint: .accentColor))
                                .font(.system(size: 12, weight: .medium))
                                .help(homepageURL.absoluteString)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.top, 14)

            // What it does, derived from the code (not from the author's description)
            VStack(alignment: .leading, spacing: 8) {
                Text(L("What It Does", "它会做什么"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.secondaryText)
                ForEach(plugin.capabilities) { item in
                    HStack(alignment: .top, spacing: 8) {
                        PopIconView(item.iconKey, size: 14, color: item.isRisky ? .orange : palette.secondaryText)
                            .frame(width: 16)
                        Text(item.text)
                            .font(.system(size: 13))
                            .foregroundStyle(palette.primaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: PopRadius.md, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: PopRadius.md, style: .continuous).strokeBorder(palette.hairlineBorder, lineWidth: 0.8))

            if !cautions.isEmpty {
                reviewBanner(
                    icon: "exclamationmark.triangle.fill",
                    text: L("Points to review in this plugin:\n", "代码里有需要留意的地方：\n") + cautions.map { "• \($0.message)" }.joined(separator: "\n")
                )
            }
            if let compatWarning = PluginPackageIO.compatibilityWarning(for: plugin) {
                reviewBanner(icon: "exclamationmark.triangle.fill", text: compatWarning)
            }
            if let replacing {
                let permSep = L(", ", "、")
                reviewBanner(
                    icon: "arrow.triangle.2.circlepath",
                    text: [
                        L("Overwrites installed \"\(replacing.name)\"; the previous code will not be kept.", "会覆盖已安装的「\(replacing.name)」，旧代码不会保留。"),
                        addedPermissions.isEmpty ? nil : L(" New permissions requested: \(addedPermissions.map(\.title).joined(separator: permSep)).", "新版本多要了权限：\(addedPermissions.map(\.title).joined(separator: permSep))。"),
                        replacing.isOfficiallyReviewed && !isReviewed ? L(" The installed version is officially verified; this update is not.", "已安装的是官方审核版，这个不是。") : nil
                    ].compactMap { $0 }.joined()
                )
            }

            // Full Source Code Box (Mandatory Review)
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(L("Source Code", "完整代码"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(palette.secondaryText)
                    Spacer()
                    Text("ID: \(plugin.id)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(palette.mutedText)
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(plugin.rawSource, forType: .string)
                        copiedSource = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { copiedSource = false }
                    } label: {
                        HStack(spacing: 4) {
                            PopIconView(copiedSource ? "check" : "copy", size: 12, color: copiedSource ? .green : palette.secondaryText)
                            Text(copiedSource ? L("Copied", "已复制") : L("Copy", "复制"))
                                .font(.system(size: 11, weight: .medium))
                        }
                        .foregroundStyle(copiedSource ? .green : palette.secondaryText)
                    }
                    .buttonStyle(PopInlineButtonStyle(hInset: 5, vInset: 2))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Color.primary.opacity(0.04))

                Rectangle().fill(palette.subtleDivider).frame(height: 0.6)

                ScrollView {
                    Text(plugin.rawSource)
                        .font(.system(size: 12, design: .monospaced))
                        .lineSpacing(3)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                }
                .frame(minHeight: 120)
            }
            .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: PopRadius.md, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: PopRadius.md, style: .continuous).strokeBorder(palette.hairlineBorder, lineWidth: 0.8))

            // Footer Actions
            HStack(spacing: 10) {
                if let onOpenInWorkshop {
                    Button {
                        onOpenInWorkshop()
                    } label: {
                        Label(L("Test or Edit First", "先测试或修改"), kubai: "sliders", size: 12, color: .accentColor)
                            .font(.system(size: 12, weight: .medium))
                    }
                    .buttonStyle(PopInlineButtonStyle(tint: .accentColor))
                }
                Spacer()
                Button(L("Cancel", "取消"), action: onCancel)
                    .buttonStyle(PopSecondaryButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Button(replacing != nil ? L("Update", "更新") : L("Install", "安装"), action: onConfirmInstall)
                    .buttonStyle(PopPrimaryButtonStyle())
                    // Scripts need a deliberate click: a stray Return must not install code.
                    .keyboardShortcut(plugin.isScriptPlugin ? nil : .defaultAction)
            }
        }
        .padding(22)
        .frame(width: 560, height: 620)
        .background(palette.windowCanvas)
    }

    private func reviewBanner(icon: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 13))
                .foregroundStyle(.orange)
                .padding(.top, 1)
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(PopPalette(colorScheme: scheme).primaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.11), in: RoundedRectangle(cornerRadius: PopRadius.md, style: .continuous))
    }
}

// MARK: - 3-Step Progressive Onboarding Window

@MainActor
public final class OnboardingWindowController {
    public static let shared = OnboardingWindowController()
    private var window: NSWindow?
    private var closeObserver: NSObjectProtocol?

    private init() {}

    public func show() {
        if let window {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            return
        }

        let view = OnboardingFlowView(
            settings: AppSettings.shared,
            permissions: PermissionManager.shared,
            onFinish: { [weak self] in
                AppSettings.shared.hasCompletedOnboarding = true
                self?.window?.close()
                self?.window = nil
            }
        )

        let win = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 580, height: 460),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.contentViewController = NSHostingController(rootView: view)
        win.center()
        win.isReleasedWhenClosed = false
        // Closing with the red button: done if selection already works (it can be reopened from Settings → 通用);
        // without Accessibility nothing works yet, so it comes back next launch.
        closeObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: win, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                if PermissionManager.shared.isAccessibilityGranted || AXIsProcessTrusted() {
                    AppSettings.shared.hasCompletedOnboarding = true
                }
                if let token = self?.closeObserver { NotificationCenter.default.removeObserver(token) }
                self?.closeObserver = nil
                self?.window = nil
            }
        }
        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
        self.window = win
    }
}

private struct OnboardingFlowView: View {
    @Environment(\.colorScheme) private var scheme
    @ObservedObject var settings: AppSettings
    @ObservedObject var permissions: PermissionManager
    let onFinish: () -> Void

    @State private var step: Int = 0
    @State private var sampleText: String = L(
        "Select this sentence with your mouse and release to summon the Action Bar.",
        "试试直接用鼠标划选这句话，松开左键即可弹出动作栏。"
    )

    var body: some View {
        let _ = settings.appLanguage
        let palette = PopPalette(colorScheme: scheme)

        VStack(alignment: .leading, spacing: 18) {
            // Top Step Rail
            HStack(spacing: 8) {
                ForEach(0..<3, id: \.self) { idx in
                    Capsule()
                        .fill(idx <= step ? Color.accentColor : Color.primary.opacity(0.14))
                        .frame(width: idx == step ? 34 : 16, height: 5)
                        .animation(PopMotion.surfaceReveal, value: step)
                }
                Spacer()
                Text(L("Step \(step + 1) of 3", "引导 \(step + 1) / 3"))
                    .font(.system(size: 12, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(palette.secondaryText)
            }
            .padding(.top, 18)

            Group {
                switch step {
                case 0:
                    step1Accessibility(palette: palette)
                case 1:
                    step2BrushExperience(palette: palette)
                default:
                    step3AIChannels(palette: palette)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            Rectangle()
                .fill(palette.subtleDivider)
                .frame(height: 0.7)

            HStack {
                if step > 0 {
                    Button(L("Back", "上一步")) { step -= 1 }
                }
                Spacer()
                if step < 2 {
                    Button(L("Next", "下一步")) { step += 1 }
                        .buttonStyle(PopPrimaryButtonStyle())
                } else {
                    Button(L("Start Using PopAllInOne", "开始使用 PopAllInOne"), action: onFinish)
                        .buttonStyle(PopPrimaryButtonStyle())
                }
            }
        }
        .padding(24)
        .frame(width: 580, height: 460)
        .background(palette.windowCanvas)
        .environment(\.locale, settings.effectiveLocale)
        .onAppear {
            permissions.refreshPermissions()
        }
    }

    private func step1Accessibility(palette: PopPalette) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            PopPageHeader(
                title: L("Enable Action Bar on Text Selection", "开启划词动作栏"),
                subtitle: L(
                    "Only Accessibility permission is needed to pop up the Action Bar when selecting text in any app. Other permissions are requested only when needed.",
                    "仅需授予「辅助功能」即可在任意应用中划选文字弹出动作栏，其他权限均按需触发。"
                )
            )

            PopSettingsGroup {
                PopSettingsRow(
                    permissions.isAccessibilityGranted
                        ? L("Accessibility Permission Ready", "辅助功能权限已就绪")
                        : L("Accessibility Permission Required", "等待开启辅助功能权限"),
                    subtitle: L("Reads selected text and safely replaces edits inside editable text fields", "用于读取选区文字并在可编辑框内安全替换内容"),
                    icon: permissions.isAccessibilityGranted ? "checkmark.circle.fill" : "accessibility",
                    showDivider: false
                ) {
                    if permissions.isAccessibilityGranted {
                        PopStatusPill(L("Granted", "已授权"), tone: .success, showDot: true)
                    } else {
                        Button(L("Grant Access", "前往授权")) {
                            permissions.requestAccessibilityPermission()
                        }
                        .buttonStyle(PopPrimaryButtonStyle())
                        .controlSize(.small)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(L("Try it here (select the text below after granting access):", "现场试一试（授权后直接划选下方文字）："))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(palette.secondaryText)
                TextEditor(text: $sampleText)
                    .font(.system(size: 14))
                    .lineSpacing(4)
                    .scrollContentBackground(.hidden)
                    .frame(height: 82)
                    .padding(10)
                    .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: PopRadius.md, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: PopRadius.md, style: .continuous).strokeBorder(palette.hairlineBorder, lineWidth: 0.8))
            }
        }
    }

    private func step2BrushExperience(palette: PopPalette) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            PopPageHeader(
                title: L("Screen Brush: Highlight Text & Circle Screenshots", "屏幕画笔：单笔涂抹取字 & 圈选截图"),
                subtitle: L(
                    "Press \(settings.shortcutDisplay(for: .smartBrush)) to freeze the screen for one stroke: highlight across text for instant offline OCR, or circle a region to float a clean screenshot card on top.",
                    "按一下 \(settings.shortcutDisplay(for: .smartBrush)) 即可定格画面等待你画一笔：涂抹文字精准离线提取，画圈截取规整图片悬停在屏幕上方（点 ✕ 关闭）。"
                )
            )

            PopSettingsGroup {
                PopSettingsRow(
                    permissions.isScreenRecordingGranted
                        ? L("Screen Recording Permission Ready", "屏幕录制权限已就绪")
                        : L("Screen Recording Requested When Using Screen Brush", "使用屏幕画笔时按需申请屏幕录制"),
                    subtitle: L("Freezes the screen frame when summoning Screen Brush for local offline OCR and screenshots", "用于在唤醒屏幕画笔时定格画面并本地离线识别内容"),
                    icon: "camera.viewfinder",
                    showDivider: false
                ) {
                    if permissions.isScreenRecordingGranted {
                        PopStatusPill(L("Granted", "已授权"), tone: .success, showDot: true)
                    } else {
                        Button(L("Grant Now", "现在授权")) {
                            permissions.requestScreenRecordingPermission()
                        }
                        .buttonStyle(PopSecondaryButtonStyle())
                        .controlSize(.small)
                    }
                }
            }

            // Sample visual area — explicitly preserved in ScreenCaptureKit so user can practice `⌥S` right here!
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Text(L("Press", "按一下"))
                            .font(.system(size: 12))
                            .foregroundStyle(palette.secondaryText)
                        PopKeycapBadge(settings.shortcutDisplay(for: .smartBrush))
                        Text(L("and highlight or circle the non-selectable text below", "在下方不可选文字上单笔涂抹或画圈体验"))
                            .font(.system(size: 12))
                            .foregroundStyle(palette.secondaryText)
                    }
                    Text(L("Cherry blossoms in the park · PopAllInOne Offline OCR Test", "今天去公园看樱花 · PopAllInOne 离线识字测试"))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(palette.primaryText)
                        .textSelection(.disabled)
                }
                Spacer()
                Image(systemName: "qrcode")
                    .font(.system(size: 32))
                    .foregroundStyle(Color.accentColor)
            }
            .padding(14)
            .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: PopRadius.lg, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: PopRadius.lg, style: .continuous).strokeBorder(Color.accentColor.opacity(0.32), lineWidth: 1))
        }
    }

    private func step3AIChannels(palette: PopPalette) -> some View {
        let discoveredApps = DesktopAppAIRunner.discoverTargets().filter(\.isInstalledLocally)
        let claudePath = LoginShellPathResolver.shared.resolveExecutable("claude")
        let codexPath = LoginShellPathResolver.shared.resolveExecutable("codex")
        let appListSep = L(", ", "、")

        return VStack(alignment: .leading, spacing: 14) {
            PopPageHeader(
                title: L("Connected to Local AI Automatically", "已自动连接本机可用 AI"),
                subtitle: L(
                    "Reuse signed-in local CLI subscriptions and desktop AI apps with zero setup, or connect Direct APIs and Ollama anytime in Settings.",
                    "零配置复用本机已登录的 CLI 订阅与桌面 AI 客户端，也可随时在设置中接入直连 API 或 Ollama。"
                )
            )

            PopSettingsGroup {
                PopSettingsRow(
                    "Claude Code CLI",
                    subtitle: claudePath ?? L("Not detected; install anytime and rescan", "未检测到，可随时安装后重新扫描"),
                    icon: "apple.terminal"
                ) {
                    PopStatusPill(claudePath != nil ? L("Pure Q&A", "纯问答隔离") : L("Not Found", "未发现"), tone: claudePath != nil ? .success : .neutral, showDot: claudePath != nil)
                }

                PopSettingsRow(
                    "Codex CLI",
                    subtitle: codexPath ?? L("Not detected; install anytime and rescan", "未检测到，可随时安装后重新扫描"),
                    icon: "terminal"
                ) {
                    PopStatusPill(codexPath != nil ? L("Read-Only", "受限只读") : L("Not Found", "未发现"), tone: codexPath != nil ? .warning : .neutral, showDot: codexPath != nil)
                }

                PopSettingsRow(
                    L("Installed Desktop AI Apps", "已安装的桌面 AI 客户端"),
                    subtitle: discoveredApps.isEmpty
                        ? L("No local desktop apps found; web fallback available", "未发现本地客户端，可使用网页直达")
                        : discoveredApps.map(\.name).joined(separator: appListSep),
                    icon: "arrow.up.forward.app",
                    showDivider: false
                ) {
                    PopStatusPill(
                        discoveredApps.isEmpty ? "0" : L("\(discoveredApps.count) Ready", "\(discoveredApps.count) 个就绪"),
                        tone: discoveredApps.isEmpty ? .neutral : .accent
                    )
                }
            }
        }
    }
}
