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
