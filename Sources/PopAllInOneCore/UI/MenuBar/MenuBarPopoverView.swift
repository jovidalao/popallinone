import SwiftUI
import AppKit

public struct MenuBarPopoverView: View {
    @Environment(\.colorScheme) private var scheme
    @ObservedObject public var settings: AppSettings
    @ObservedObject public var permissions: PermissionManager
    @ObservedObject public var recentCaptures: RecentCapturesStore
    @ObservedObject public var coordinator: AppCoordinator
    @ObservedObject private var pluginUpdates = PluginUpdates.shared
    public let lastExternalApp: (bundleID: String, name: String)?
    public let onClosePopover: () -> Void
    public let onOpenSettings: (Int) -> Void

    public init(
        settings: AppSettings,
        permissions: PermissionManager,
        recentCaptures: RecentCapturesStore,
        coordinator: AppCoordinator,
        lastExternalApp: (bundleID: String, name: String)?,
        onClosePopover: @escaping () -> Void,
        onOpenSettings: @escaping (Int) -> Void
    ) {
        self.settings = settings
        self.permissions = permissions
        self.recentCaptures = recentCaptures
        self.coordinator = coordinator
        self.lastExternalApp = lastExternalApp
        self.onClosePopover = onClosePopover
        self.onOpenSettings = onOpenSettings
    }

    private var palette: PopPalette { PopPalette(colorScheme: scheme) }

    public var body: some View {
        let _ = settings.appLanguage
        VStack(alignment: .leading, spacing: 12) {
            header

            if !permissions.isAccessibilityGranted {
                accessibilityBanner
            }

            actionList

            if settings.showsHistoryInMenuBar {
                historySection
            }
        }
        .padding(12)
        .frame(width: 320)
        .background(palette.windowCanvas)
        .environment(\.locale, settings.effectiveLocale)
        .onAppear {
            // Only for those who let the app look for its own updates.
            if AppUpdater.shared.checksAutomatically { pluginUpdates.check(ifOlderThan: 86_400) }
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 8) {
            PopAppIcon()

            VStack(alignment: .leading, spacing: 1) {
                PopWordmark(size: 14)
                    .foregroundStyle(palette.primaryText)
                HStack(spacing: 5) {
                    Circle()
                        .fill(permissions.isAccessibilityGranted ? Color.green : Color.orange)
                        .frame(width: 6, height: 6)
                    Text(statusLine)
                        .font(.system(size: 11))
                        .foregroundStyle(palette.secondaryText)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 6)

            Toggle(L("Show Action Bar on Selection", "划选自动弹出动作栏"), isOn: $settings.isSelectionEnabled)
                .labelsHidden()
                .toggleStyle(PopSwitchToggleStyle())
                .controlSize(.small)
                .help(L("Automatically show Action Bar when selecting text (shortcuts and Screen Brush remain active)", "划选自动弹出动作栏（快捷键唤起与屏幕画笔始终可用）"))

            headerIcon("settings", help: L("Settings", "设置")) {
                onClosePopover()
                onOpenSettings(0)
            }
            headerIcon("power", help: L("Quit PopAllInOne", "退出 PopAllInOne")) {
                AppCoordinator.shared.shutdown()
                NSApp.terminate(nil)
            }
        }
    }

    private var statusLine: String {
        guard permissions.isAccessibilityGranted else { return L("Permission needed", "等待开启权限") }
        if settings.isSelectionPaused { return L("Auto-popup paused · Shortcuts active", "自动弹出暂停中 · 热键常开") }
        return settings.isSelectionEnabled
            ? L("Auto-popup on · Shortcuts active", "划选自动弹出 · 热键常开")
            : L("Auto-popup off · Shortcuts active", "自动弹出已关 · 热键常开")
    }

    private var accessibilityBanner: some View {
        Button {
            onClosePopover()
            permissions.requestAccessibilityPermission()
        } label: {
            HStack(spacing: 8) {
                PopIconView("shield-alert", size: 15, color: .orange)
                Text(L("Turn on access to read selected text", "开启权限以启用划词动作栏"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(palette.primaryText)
                Spacer()
                PopIconView("chevron-right", size: 12, color: palette.secondaryText)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: PopRadius.md, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: PopRadius.md, style: .continuous).strokeBorder(Color.orange.opacity(0.28), lineWidth: 0.7))
        }
        .buttonStyle(PopTactileButtonStyle(hoverShape: AnyShape(RoundedRectangle(cornerRadius: PopRadius.md, style: .continuous))))
    }

    // MARK: - Actions

    /// One grouped list, menu-style: each row is one click, state shows as accent tint plus a trailing hint.
    private var actionList: some View {
        VStack(spacing: 0) {
            if let vm = coordinator.activeStreamingVM {
                actionRow(
                    "sparkles",
                    vm.isStreaming ? L("AI is replying…", "AI 正在回复") : L("Resume last AI session", "继续上次 AI 对话"),
                    trailing: vm.channelTitle,
                    isActive: true,
                    isBusy: vm.isStreaming
                ) {
                    onClosePopover()
                    coordinator.reopenActiveStreamingSession()
                }
            }

            if let tvm = coordinator.activeTranslationVM {
                actionRow(
                    "builtin.translate",
                    tvm.isTranslating ? L("Translating…", "正在翻译") : L("Resume last translation", "继续上次翻译"),
                    trailing: tvm.effectiveTargetLanguage.shortLabel,
                    isActive: true,
                    isBusy: tvm.isTranslating
                ) {
                    onClosePopover()
                    coordinator.reopenActiveTranslationSession()
                }
            }

            if pluginUpdates.pendingCount > 0 {
                actionRow("puzzle", L("Plugin Updates", "插件有更新"), trailing: "\(pluginUpdates.pendingCount)", isActive: true) {
                    onClosePopover()
                    onOpenSettings(SettingsWindowController.workshopTab)
                }
            }

            actionRow("brush", L("Screen Brush", "屏幕画笔"), trailing: settings.shortcut(for: .smartBrush)?.displayString) {
                onClosePopover()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                    AppCoordinator.shared.triggerBrushManually(mode: .smart)
                }
            }

            actionRow("builtin.translate", L("Translate Text…", "输入文字翻译"), trailing: settings.shortcut(for: .translate)?.displayString) {
                onClosePopover()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                    AppCoordinator.shared.presentInputTranslation()
                }
            }

            if settings.isSelectionPaused, let until = settings.selectionPausedUntil {
                let timeStr = until.formatted(
                    Date.FormatStyle(date: .omitted, time: .shortened)
                        .locale(settings.effectiveLocale)
                )
                actionRow(
                    "circle-pause",
                    L("Paused until \(timeStr)", "自动弹出暂停至 \(timeStr)"),
                    trailing: L("Resume", "恢复"),
                    isActive: true
                ) {
                    settings.selectionPausedUntil = nil
                }
            } else {
                actionRow("circle-pause", L("Pause Auto-Popup for 15 Minutes", "暂停自动弹出 15 分钟")) {
                    settings.pauseSelection(minutes: 15)
                }
            }

            if let extApp = lastExternalApp, AppRule.builtInPasswordManagerBundleIDs.contains(extApp.bundleID) {
                // Built-in protection, not a user rule: a Resume action here could never take effect.
                actionRow("lock", L("Protected in \"\(extApp.name)\" (muted)", "「\(extApp.name)」受密码保护，不取词"), isActive: true) {}
            } else if let extApp = lastExternalApp {
                let isMuted = settings.isSelectionDisabled(for: extApp.bundleID)
                let isShortcutOnly = settings.isShortcutOnly(for: extApp.bundleID)
                actionRow(
                    "mouse-off",
                    (isMuted || isShortcutOnly)
                        ? L("Paused in \"\(extApp.name)\"", "已在「\(extApp.name)」暂停取词")
                        : L("Pause in \"\(extApp.name)\"", "在「\(extApp.name)」暂停取词"),
                    trailing: (isMuted || isShortcutOnly) ? L("Resume", "恢复") : nil,
                    isActive: isMuted || isShortcutOnly
                ) {
                    // Pausing here only stops auto-popup; the summon shortcut keeps working.
                    if isMuted {
                        settings.toggleCurrentAppSelectionBlacklist(bundleID: extApp.bundleID, appName: extApp.name)
                    }
                    settings.setShortcutOnly(!(isMuted || isShortcutOnly), bundleID: extApp.bundleID, appName: extApp.name)
                }
            }
        }
        .padding(4)
        .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: PopRadius.md, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: PopRadius.md, style: .continuous).strokeBorder(palette.hairlineBorder, lineWidth: 0.7))
    }

    private func actionRow(
        _ icon: String,
        _ title: String,
        trailing: String? = nil,
        isActive: Bool = false,
        isBusy: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Group {
                    if isBusy {
                        ProgressView().controlSize(.mini)
                    } else {
                        PopIconView(icon, size: 14, color: isActive ? .accentColor : palette.secondaryText)
                    }
                }
                .frame(width: 18)

                Text(title)
                    .font(.system(size: 13, weight: isActive ? .medium : .regular))
                    .foregroundStyle(palette.primaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer(minLength: 8)

                if let trailing {
                    Text(trailing)
                        .font(.system(size: 11, weight: isActive ? .medium : .regular))
                        .foregroundStyle(isActive ? Color.accentColor : palette.mutedText)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 30)
            .contentShape(Rectangle())
        }
        .buttonStyle(PopTactileButtonStyle(pressedScale: 0.99, hoverShape: AnyShape(RoundedRectangle(cornerRadius: PopRadius.sm, style: .continuous))))
    }

    // MARK: - History (latest item only; clearing and bulk work live in the history panel)

    private var historySection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(L("Recent", "最近"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(palette.secondaryText)
                Spacer()
                Button {
                    onClosePopover()
                    CaptureHistoryPanelController.shared.show()
                } label: {
                    HStack(spacing: 4) {
                        Text(recentCaptures.items.isEmpty ? L("All History", "全部记录") : L("All \(recentCaptures.items.count)", "全部 \(recentCaptures.items.count) 条"))
                            .monospacedDigit()
                        if let shortcut = settings.shortcut(for: .showHistory) {
                            Text(shortcut.displayString)
                                .foregroundStyle(palette.mutedText)
                        }
                        PopIconView("chevron-right", size: 10, color: palette.mutedText)
                    }
                    .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(PopInlineButtonStyle(tint: .accentColor))
            }

            if let latest = recentCaptures.items.first {
                latestCard(latest)
            } else {
                Text(L("Screen Brush screenshots and OCR clips appear here", "屏幕画笔截图与取字记录会显示在这里"))
                    .font(.system(size: 12))
                    .foregroundStyle(palette.mutedText)
                    .padding(.vertical, 4)
            }
        }
    }

    private func latestCard(_ item: CapturePayload) -> some View {
        let shape = RoundedRectangle(cornerRadius: PopRadius.md, style: .continuous)
        let meta = [item.historyKindLabel, item.sourceAppName, item.timestamp.historyRelativeLabel]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")

        return Button {
            onClosePopover()
            coordinator.replayHistoryItem(item)
        } label: {
            HStack(spacing: 10) {
                thumbnail(for: item)

                VStack(alignment: .leading, spacing: 3) {
                    Text(item.historyListTitle)
                        .font(.system(size: 13))
                        .foregroundStyle(palette.primaryText)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text(meta)
                        .font(.system(size: 11))
                        .foregroundStyle(palette.secondaryText)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.cardSurface, in: shape)
            .overlay(shape.strokeBorder(palette.hairlineBorder, lineWidth: 0.7))
            .contentShape(shape)
        }
        .buttonStyle(PopTactileButtonStyle(pressedScale: 0.98, hoverShape: AnyShape(shape)))
        .help(L("Click to reopen · Drag into any app", "点击重新打开 · 可直接拖进其他应用"))
        .onDrag {
            recentCaptures.makeDragItemProvider(for: item)
        }
    }

    @ViewBuilder
    private func thumbnail(for item: CapturePayload) -> some View {
        let shape = RoundedRectangle(cornerRadius: PopRadius.xs, style: .continuous)
        if item.primaryKind == .image, let url = item.imageURL {
            // 96 px downsampled off the main thread: a full-screen capture would otherwise decode ~24 MB for 44 pt.
            MenuThumbnailImage(url: url)
                .frame(width: 44, height: 44)
                .clipShape(shape)
                .overlay(shape.strokeBorder(palette.hairlineBorder, lineWidth: 0.7))
        } else {
            Image(systemName: item.historyKindSymbol)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(palette.secondaryText)
                .frame(width: 44, height: 44)
                .background(Color.primary.opacity(0.05), in: shape)
        }
    }

    private func headerIcon(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            PopIconView(symbol, size: 14, color: .primary)
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(PopTactileButtonStyle())
        .accessibilityLabel(help)
        .help(help)
    }
}

private struct MenuThumbnailImage: View {
    let url: URL
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            Color.primary.opacity(0.05)
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            }
        }
        .task(id: url) { image = await HistoryThumbnailCache.shared.thumbnail(for: url) }
    }
}
