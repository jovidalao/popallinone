import SwiftUI
import AppKit

// MARK: - Mandatory Full-Code Security Review Window for Plugin Installation

@MainActor
public final class PluginReviewWindowController: NSObject, NSWindowDelegate {
    public static let shared = PluginReviewWindowController()
    private struct QueuedReview {
        let plugin: PluginDefinition
        let source: PluginInstallSource
        /// A new version of an installed plugin from the user's own hands: what they entered in its options is meant for it.
        var isOwnEdit = false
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
        isOwnEdit: Bool = false,
        onApproved: @escaping () -> Void = {},
        onDeclined: @escaping () -> Void = {}
    ) {
        // Never overwrite an active review window or drop its pending queue callback — enqueue cleanly!
        let item = QueuedReview(plugin: plugin, source: source, isOwnEdit: isOwnEdit, onApproved: onApproved, onDeclined: onDeclined)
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
        let settings = AppSettings.shared
        let wasDefaultAI = settings.defaultPluginAI == plugin.id
        let staysDefaultAI = existing.map(plugin.canReplaceDefaultAI) ?? false
        // From the directory both times: the same author. Otherwise the user says whether it is.
        let isSameAuthor = plugin.isOfficiallyReviewed && existing?.isOfficiallyReviewed == true
        let isOwn: Bool = switch item.source {
        case .externalAgent, .iCloudSync: true
        default: item.isOwnEdit
        }
        let view = PluginReviewDialogView(
            plugin: plugin,
            source: item.source,
            replacing: existing,
            defaultAINote: !wasDefaultAI ? nil : staysDefaultAI
                ? L("It is your default AI, and stays it.", "它是你的默认 AI，更新后保持不变。")
                : existing == nil ? L("It was your default AI. Choose it again after installing it.", "它曾是你的默认 AI，安装后需要重新选择。")
                : L("It is your default AI now. Because its access or its program changes, you will have to choose it again.", "它是你目前的默认 AI。由于权限或调用的程序有变化，更新后需要重新选择。"),
            // Without an installed version: left by a file that was changed or deleted outside the app.
            asksAboutUserData: !isSameAuthor && PluginStore.shared.hasUserData(existing ?? plugin),
            keepsUserData: isSameAuthor || (isOwn && existing != nil),
            onOpenInWorkshop: item.source == .workshop ? nil : { [weak self] in
                self?.pendingCloseDeclineHandler = nil
                self?.window?.delegate = nil
                self?.window?.close()
                self?.window = nil
                finishDeclined()
                SettingsWindowController.shared.open(tab: SettingsWindowController.workshopTab, pluginDraft: plugin.rawSource)
            },
            onConfirmInstall: { [weak self] keepsUserData in
                self?.pendingCloseDeclineHandler = nil
                do {
                    try PluginStore.shared.saveApprovedPlugin(plugin, replacingExisting: existing != nil, keepsUserData: keepsUserData)
                    if existing == nil { settings.disabledActionIDs.remove(plugin.actionID) }
                    if wasDefaultAI, !staysDefaultAI { settings.defaultPluginAI = "" }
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
            contentRect: CGRect(x: 0, y: 0, width: 560, height: 680),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        let host = NSHostingController(rootView: view)
        host.safeAreaRegions = [] // or the title bar pushes the buttons to the edge
        win.contentViewController = host
        win.setContentSize(NSSize(width: 560, height: 680)) // still zero here, and then `center` puts a corner in the middle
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

/// What an update changes in the source, for the person who has to approve it.
struct PluginSourceChanges {
    /// The new source, with the lines that the old one does not have marked.
    let source: AttributedString
    let summary: String

    init(from old: String, to new: String) {
        let lines = new.components(separatedBy: "\n")
        var added = Set<Int>(), removed = 0
        for change in lines.difference(from: old.components(separatedBy: "\n")) {
            switch change {
            case .insert(_, let line, _) where line.hasPrefix(PluginSignature.linePrefix), .remove(_, let line, _) where line.hasPrefix(PluginSignature.linePrefix): break
            case .insert(let index, _, _): added.insert(index)
            case .remove: removed += 1
            }
        }
        var text = AttributedString()
        for (index, line) in lines.enumerated() {
            var part = AttributedString(line)
            if added.contains(index) { part.backgroundColor = Color.green.opacity(0.22) }
            text += part
            if index < lines.count - 1 { text += AttributedString("\n") }
        }
        source = text
        summary = L(
            "New or changed lines, marked below: \(added.count). Old lines removed or rewritten: \(removed).",
            "新增或改动 \(added.count) 行，已在下方标出；旧版有 \(removed) 行被删除或改写。"
        )
    }
}

private struct PluginReviewDialogView: View {
    @Environment(\.colorScheme) private var scheme
    let plugin: PluginDefinition
    let source: PluginInstallSource
    let replacing: PluginDefinition?
    let defaultAINote: String?
    let asksAboutUserData: Bool
    @State var keepsUserData: Bool
    let onOpenInWorkshop: (() -> Void)?
    let onConfirmInstall: (_ keepsUserData: Bool) -> Void
    let onCancel: () -> Void

    @State private var copiedSource = false
    @State private var changes: PluginSourceChanges?

    private var versionTransitionLabel: String? {
        if let oldVer = replacing?.version, let newVer = plugin.version, oldVer != newVer {
            return "v\(oldVer) → v\(newVer)"
        }
        if let ver = plugin.version {
            return ver.hasPrefix("v") ? ver : "v\(ver)"
        }
        return nil
    }

    var body: some View {
        let palette = PopPalette(colorScheme: scheme)
        let isReviewed = plugin.isOfficiallyReviewed
        let cautions = isReviewed ? [] : PluginLinter.cautions(for: plugin)
        // An update must not gain anything quietly. What the sandbox still blocks is no news.
        let known = replacing.map { Set($0.capabilities.map(\.text)) }

        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                PopActionIconView(plugin.actionIcon, size: 20, color: palette.primaryText)
                    .frame(width: 42, height: 42)
                    .background(palette.elevatedSurface, in: RoundedRectangle(cornerRadius: PopRadius.md, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: PopRadius.md, style: .continuous).strokeBorder(palette.hairlineBorder, lineWidth: 0.8))

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(replacing != nil ? L("Update \"\(plugin.name)\"", "更新「\(plugin.name)」") : L("Install \"\(plugin.name)\"", "安装「\(plugin.name)」"))
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(palette.primaryText)
                            .lineLimit(1)
                        PopStatusPill(isReviewed ? L("Officially Reviewed", "官方已审核") : L("Unverified", "未经官方审核"), tone: isReviewed ? .success : .neutral)
                    }
                    HStack(spacing: 6) {
                        Text([plugin.author.map { L("By \($0)", "作者 \($0)") }, versionTransitionLabel, L("From \(source.badgeTitle)", "来源：\(source.badgeTitle)")]
                            .compactMap { $0 }.joined(separator: " · "))
                            .font(.system(size: 12))
                            .foregroundStyle(palette.secondaryText)
                            .lineLimit(1)
                        if let homepageURL = plugin.homepageURL {
                            Button(L("Homepage", "项目主页")) { NSWorkspace.shared.open(homepageURL) }
                                .buttonStyle(PopInlineButtonStyle(tint: .popAccent))
                                .font(.system(size: 12, weight: .medium))
                                .help(homepageURL.absoluteString)
                        }
                    }
                }
                Spacer(minLength: 0)
            }

            // One scroll area for all of it: however much there is to say, the buttons stay in view.
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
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
                                if let known, !known.contains(item.text), item.iconKey != "shield-check" {
                                    PopStatusPill(L("New", "新增"), tone: .warning)
                                }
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
                    if let replacing {
                        reviewBanner(
                            icon: "arrow.triangle.2.circlepath",
                            text: [
                                L("Overwrites installed \"\(replacing.name)\"; the previous code will not be kept.", "会覆盖已安装的「\(replacing.name)」，旧代码不会保留。"),
                                changes?.summary,
                                replacing.isOfficiallyReviewed && !isReviewed ? L("The installed version is officially reviewed; this one is not.", "已安装的是官方审核版，这个不是。") : nil,
                                defaultAINote
                            ].compactMap { $0 }.joined(separator: PopLocalization.isChinese ? "" : " ")
                        )
                    } else if let defaultAINote {
                        reviewBanner(icon: "arrow.triangle.2.circlepath", text: defaultAINote)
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

                        Text(changes?.source ?? AttributedString(plugin.rawSource))
                            .font(.system(size: 12, design: .monospaced))
                            .lineSpacing(3)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                    }
                    .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: PopRadius.md, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: PopRadius.md, style: .continuous).strokeBorder(palette.hairlineBorder, lineWidth: 0.8))
                }
            }

            if asksAboutUserData {
                Toggle(isOn: $keepsUserData) {
                    Text(L("Keep my options, keys and its saved data for this version. Otherwise they are deleted.", "新版本继续使用我填写的选项、密钥和已保存的数据，不勾选则删除"))
                        .font(.system(size: 12))
                        .foregroundStyle(palette.primaryText)
                }
                .toggleStyle(PopCheckboxToggleStyle())
                .help(L("Turn this off if someone else made the new version", "如果新版本出自其他作者，请不要勾选"))
            }

            // Footer Actions
            HStack(spacing: 10) {
                if let onOpenInWorkshop {
                    Button {
                        onOpenInWorkshop()
                    } label: {
                        Label(L("Test or Edit First", "先测试或修改"), kubai: "sliders", size: 12, color: .popAccent)
                            .font(.system(size: 12, weight: .medium))
                    }
                    .buttonStyle(PopInlineButtonStyle(tint: .popAccent))
                }
                Spacer()
                Button(L("Cancel", "取消"), action: onCancel)
                    .buttonStyle(PopSecondaryButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Button(replacing != nil ? L("Update", "更新") : L("Install", "安装")) { onConfirmInstall(keepsUserData) }
                    .buttonStyle(PopPrimaryButtonStyle())
                    // Scripts need a deliberate click: a stray Return must not install code.
                    .keyboardShortcut(plugin.isScriptPlugin ? nil : .defaultAction)
            }
        }
        .padding(22)
        .padding(.top, 16) // the close button
        .frame(width: 560, height: 680)
        .background(palette.windowCanvas)
        .task { changes = replacing.map { PluginSourceChanges(from: $0.rawSource, to: plugin.rawSource) } }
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
