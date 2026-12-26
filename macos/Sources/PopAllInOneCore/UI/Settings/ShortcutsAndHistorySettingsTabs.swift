import SwiftUI
import AppKit
import Carbon

// MARK: - Tab 7: 快捷键

struct ShortcutsSettingsTab: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var hotKeys: HotKeyManager
    @State private var showsLocalShortcuts = false

    private var shortcutSections: [(title: String, subtitle: String?, actions: [AppShortcutAction])] {
        [
            (L("Selection & Action Bar", "划词与动作栏"), L("Summon the Action Bar via keyboard or toggle auto-popup in any app.", "在任意应用中通过快捷键呼出动作栏或临时暂停自动弹窗。"), [.keyboardSummon, .toggleSelectionPopup]),
            (L("Translation", "翻译"), L("No shortcut is set at first, so none of your keys is taken.", "默认没有设置快捷键，不占用你的按键。"), [.translate, .translateReplace]),
            (L("AI", "AI"), nil, [.askQuestion, .proofreadReplace]),
            (L("Screen Brush", "屏幕画笔"), L("Press once to summon Screen Brush — no need to hold.", "按一下唤醒屏幕画笔，无需长按。"), [.smartBrush, .forceScreenshot, .forceOCR, .repeatLastOCR]),
            (L("History & Windows", "历史与窗口"), nil, [.showHistory, .reopenLastCapture, .openSettings])
        ]
    }

    /// In-panel keys are fixed (they only act while our own panel is key), so they are documented, not bindable.
    private var localShortcuts: [(scope: String, icon: String, keys: [(String, String)])] {
        [
            (L("Action Bar (Keyboard Summon)", "动作栏（快捷键唤起时）"), "capsule", [
                ("1–9", L("Trigger button", "执行对应按钮")),
                ("← →", L("Navigate", "切换")),
                ("↩", L("Run", "执行")),
                ("Esc", L("Dismiss", "关闭"))
            ]),
            (L("Translation Window", "翻译窗"), "character.bubble", [
                ("↩", L("Translate the original again after editing it", "修改原文后重新翻译")),
                ("⇧↩", L("New line", "换行")),
                ("⌘↩", L("Replace the original", "替换原文")),
                ("⌘R", L("Translate again", "重新翻译")),
                ("⌘P", L("Pin", "固定")),
                ("⌘S", L("Save to Notes", "收藏到笔记")),
                ("⌘+ ⌘−", L("Text size, ⌘0 resets it", "调整字号，⌘0 恢复")),
                ("Esc / ⌘W", L("Hide / Close", "收起 / 关闭"))
            ]),
            (L("History Panel", "历史记录面板"), "clock.arrow.circlepath", [
                ("↑ ↓", L("Move", "移动")),
                ("⇧↑ ⇧↓", L("Extend selection", "连选")),
                ("↩ / ⌘O", L("Open", "打开")),
                ("⌘C", L("Copy / Merge & Copy", "复制 / 合并复制")),
                ("⌘A", L("Select all", "全选")),
                ("⌘P", L("Pin", "置顶")),
                ("⌘R", L("Open link in browser", "在浏览器打开链接")),
                ("⌘S", L("Save to Notes", "收藏到笔记")),
                ("⌘⌫", L("Delete", "删除")),
                ("⌘1–⌘5", L("Switch filter", "切换筛选")),
                (L("Space", "空格"), L("Expand / Compact (when search is empty)", "展开 / 收起（搜索框为空时）")),
                ("⌘F", L("Search", "搜索")),
                ("Esc", L("Clear selection / Close", "取消选择 / 关闭"))
            ]),
            (L("History List Mouse Actions", "历史列表鼠标操作"), "cursorarrow.click", [
                (L("Click", "单击"), L("Preview", "预览")),
                (L("Double-click", "双击"), L("Open", "打开")),
                (L("⌘-Click", "⌘-单击"), L("Toggle check", "勾选")),
                (L("⇧-Click", "⇧-单击"), L("Range check", "范围勾选")),
                (L("Drag", "拖动"), L("Drag into another app", "拖到其他应用")),
                (L("Right-click", "右键"), L("More actions", "更多操作"))
            ]),
            (L("Screen Brush Overlay", "屏幕画笔就绪态"), "hand.draw", [
                (L("Esc / Right-click", "Esc / 右键"), L("Cancel", "取消")),
                (L("Press brush hotkey again", "再按画笔快捷键"), L("Cancel", "取消"))
            ]),
            (L("After Circling", "画圈截图后"), "crop", [
                (L("Arrow keys", "方向键"), L("Move the frame", "移动选区")),
                (L("⇧-Arrow keys", "⇧-方向键"), L("Move further", "大步移动")),
                ("↩", L("Done", "完成")),
                ("⌘C", L("Copy", "复制"))
            ]),
            (L("Annotating a Screenshot", "标注截图"), "pencil", [
                ("↩", L("Done", "完成")),
                ("⌘C", L("Copy and finish", "复制并完成")),
                ("⌘Z", L("Undo", "撤销")),
                ("Esc", L("Cancel", "取消"))
            ]),
            (L("Asking AI", "向 AI 提问"), "questionmark.bubble", [
                ("↩", L("Send", "发送")),
                ("⇧↩", L("New line", "换行")),
                ("Esc", L("Close", "关闭"))
            ]),
            (L("Settings Window", "设置窗口"), "gearshape", [
                ("⌘F", L("Search settings", "搜索设置")),
                ("⌘W", L("Close window", "关闭窗口"))
            ])
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(alignment: .top) {
                PopPageHeader(
                    title: L("Shortcuts", "快捷键"),
                    subtitle: L(
                        "Configure all global shortcuts in one place. Click a keycap to record, ⌫ to clear, ↺ to reset to default; shortcuts must include ⌘, ⌥, or ⌃.",
                        "所有全局快捷键统一在此配置。点击按键录制新组合，⌫ 清除，↺ 恢复默认；需包含 ⌘ / ⌥ / ⌃ 之一。"
                    )
                )
                Spacer(minLength: 12)
                if !settings.hotKeyOverrides.isEmpty {
                    Button(L("Reset All to Defaults", "全部恢复默认")) {
                        settings.hotKeyOverrides = [:]
                    }
                    .buttonStyle(PopSecondaryButtonStyle())
                    .controlSize(.small)
                    .padding(.top, 2)
                }
            }

            ForEach(Array(shortcutSections.enumerated()), id: \.offset) { _, section in
                PopSettingsGroup(section.title, subtitle: section.subtitle) {
                    ForEach(Array(section.actions.enumerated()), id: \.element) { index, action in
                        PopSettingsRow(
                            action.title,
                            subtitle: action.subtitle,
                            icon: action.icon,
                            showDivider: index < section.actions.count - 1
                        ) {
                            HotKeyRecorderButton(action: action, settings: settings, hotKeys: hotKeys)
                        }
                    }
                }
            }

            PopSettingsGroup(
                L("In-Panel Shortcuts", "面板内快捷键"),
                subtitle: L("Active only while the corresponding panel is focused; never interferes with other apps.", "仅在对应面板处于前台时生效，不会影响其他应用。")
            ) {
                PopSettingsRow(
                    L("Fixed In-Panel Shortcuts", "查看面板内固定快捷键"),
                    subtitle: L("Keys for the Action Bar, translation, History, Screen Brush, annotating, asking AI, and Settings", "包含动作栏、翻译窗、历史记录、屏幕画笔、标注、提问与设置窗口"),
                    icon: "command",
                    showDivider: showsLocalShortcuts
                ) {
                    Button(showsLocalShortcuts ? L("Hide", "收起") : L("Show", "展开")) {
                        showsLocalShortcuts.toggle()
                    }
                    .buttonStyle(PopInlineButtonStyle(tint: .popAccent))
                    .font(.system(size: 12, weight: .medium))
                }

                if showsLocalShortcuts {
                    ForEach(Array(localShortcuts.enumerated()), id: \.offset) { index, group in
                        PopSettingsRow(group.scope, icon: group.icon, showDivider: index < localShortcuts.count - 1) {
                            KeyHintFlow(keys: group.keys)
                        }
                    }
                }
            }
        }
    }
}

private struct KeyHintFlow: View {
    let keys: [(String, String)]

    var body: some View {
        // Two columns keep long lists (history panel) readable without a flow layout.
        let rows = stride(from: 0, to: keys.count, by: 2).map { Array(keys[$0..<min($0 + 2, keys.count)]) }
        VStack(alignment: .trailing, spacing: 5) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 12) {
                    ForEach(Array(row.enumerated()), id: \.offset) { _, pair in
                        HStack(spacing: 5) {
                            PopKeycapBadge(pair.0)
                            Text(pair.1)
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }
}

/// Records a global shortcut for one action. Global hotkeys are suspended while recording so combos we
/// already own (e.g. ⌥S) reach the recorder instead of firing the brush.
struct HotKeyRecorderButton: View {
    @Environment(\.colorScheme) private var scheme
    let action: AppShortcutAction
    @ObservedObject var settings: AppSettings
    @ObservedObject var hotKeys: HotKeyManager

    @State private var localMonitor: Any?
    @State private var recordError: String?

    private var isRecording: Bool { hotKeys.recordingAction == action }

    var body: some View {
        let palette = PopPalette(colorScheme: scheme)
        let current = settings.shortcut(for: action)
        let isOverridden = settings.hotKeyOverrides[action.rawValue] != nil
        let warning = recordError ?? (isRecording ? nil : hotKeys.conflicts[action])

        VStack(alignment: .trailing, spacing: 3) {
            HStack(spacing: 4) {
                Button {
                    toggleRecording()
                } label: {
                    Text(isRecording ? L("Press keys…", "按下组合键…") : (current?.displayString ?? L("None", "未设置")))
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(isRecording ? Color.popAccent : (current == nil ? palette.mutedText : palette.primaryText))
                        .frame(minWidth: 72)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: PopRadius.xs + 1, style: .continuous)
                                .fill(isRecording ? Color.popAccent.opacity(0.16) : palette.elevatedSurface)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: PopRadius.xs + 1, style: .continuous)
                                .strokeBorder(
                                    isRecording ? Color.popAccent : (warning != nil ? Color.orange.opacity(0.7) : palette.hairlineBorder),
                                    lineWidth: isRecording ? 1.2 : 0.8
                                )
                        )
                }
                .buttonStyle(PopTactileButtonStyle(pressedScale: 1, hoverShape: AnyShape(RoundedRectangle(cornerRadius: PopRadius.xs + 1, style: .continuous))))
                .help(isRecording ? L("Esc to cancel · ⌫ to clear", "Esc 取消 · ⌫ 清除") : L("Record New Shortcut", "录制新快捷键"))

                // Fixed-width slot keeps every keycap aligned whether or not ×/↺ are shown.
                HStack(spacing: 2) {
                    if current != nil && !isRecording {
                        iconButton("circle-x", help: L("Clear (Unbind)", "清除（不绑定）")) {
                            settings.setShortcut(nil, for: action)
                        }
                    }
                    if isOverridden && !isRecording {
                        let defaultLabel = action.defaultShortcut?.displayString ?? L("None", "未设置")
                        iconButton("rotate-ccw", help: L("Reset to Default (\(defaultLabel))", "恢复默认（\(defaultLabel)）")) {
                            settings.resetShortcut(for: action)
                        }
                    }
                }
                .frame(width: 40, alignment: .leading)
            }

            if let warning {
                Text(warning)
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 260, alignment: .trailing)
            }
        }
        .onDisappear {
            stopRecording()
        }
        .onChange(of: hotKeys.recordingAction) { _, now in
            // Another recorder took over: drop our key monitor, and leave hotkeys suspended for that recorder.
            if now != action { removeMonitor() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            // Don't leave global hotkeys suspended while the user is off in another app.
            if isRecording { stopRecording() }
        }
    }

    private func iconButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            PopIconView(symbol, size: 13, color: .secondary)
                .frame(width: 18, height: 18)
                .contentShape(Rectangle())
        }
        .buttonStyle(PopInlineButtonStyle(hInset: 3, vInset: 3))
        .help(help)
    }

    private func toggleRecording() {
        if isRecording {
            stopRecording()
            return
        }
        recordError = nil
        hotKeys.recordingAction = action
        if !hotKeys.isSuspended { hotKeys.suspend() }
        removeMonitor()
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let mods = HotKeyShortcut.carbonModifiers(from: event.modifierFlags)
            if event.keyCode == UInt16(kVK_Escape) && mods == 0 {
                stopRecording()
                return nil
            }
            if (event.keyCode == UInt16(kVK_Delete) || event.keyCode == UInt16(kVK_ForwardDelete)) && mods == 0 {
                settings.setShortcut(nil, for: action)
                stopRecording()
                return nil
            }
            let candidate = HotKeyShortcut(keyCode: UInt32(event.keyCode), carbonModifiers: mods)
            if let error = candidate.validationError {
                // Keep recording so the user can immediately try another combo.
                recordError = L("\(candidate.displayString): \(error)", "\(candidate.displayString)：\(error)")
                return nil
            }
            recordError = nil
            settings.setShortcut(candidate, for: action)
            stopRecording()
            return nil
        }
    }

    private func removeMonitor() {
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
            self.localMonitor = nil
        }
    }

    /// Only the active recorder restores the global hotkeys.
    private func stopRecording() {
        removeMonitor()
        guard isRecording else { return }
        hotKeys.recordingAction = nil
        hotKeys.installAndRegister(from: settings)
    }
}

// MARK: - Tab 6: 识别历史

struct CaptureHistorySettingsTab: View {
    @ObservedObject var controller: SettingsWindowController
    @ObservedObject var settings: AppSettings
    @ObservedObject var store: RecentCapturesStore
    @ObservedObject var cloudSync: CloudSyncManager
    @State private var isClearAllArmed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            PopPageHeader(
                title: L("History", "历史记录"),
                subtitle: L(
                    "Manage retention policies and local encryption. Search, preview, and batch-edit items in the standalone History panel.",
                    "管理历史记录的保留策略与本地加密保护；历史内容统一在独立的历史记录弹窗中搜索、预览与批量操作。"
                )
            )

            PopSettingsGroup(
                L("History Panel", "历史记录窗口"),
                subtitle: L(
                    "Selections, Screen Brush OCR, and screenshots are recorded automatically; muted apps and password managers are never recorded.",
                    "划词、画笔取字与圈选截图会自动记录；停用取词的应用与密码管理器不记录。"
                )
            ) {
                PopSettingsRow(
                    L("Browse History", "查看历史记录"),
                    subtitle: openHistoryRowSubtitle,
                    icon: "clock.arrow.circlepath",
                    showDivider: false
                ) {
                    HStack(spacing: 8) {
                        if let shortcut = settings.shortcut(for: .showHistory) {
                            PopKeycapBadge(shortcut.displayString)
                        }
                        Button {
                            openStandaloneHistoryPanel()
                        } label: {
                            HStack(spacing: 5) {
                                PopIconView("history", size: 13, color: .white)
                                Text(L("Open History", "打开历史记录"))
                            }
                        }
                        .buttonStyle(PopPrimaryButtonStyle())
                        .controlSize(.small)
                    }
                }
            }

            PopSettingsGroup(
                L("Retention Policy", "保存策略"),
                subtitle: L(
                    "Backed by a background Write-Ahead Log (WAL) and dual snapshots for sub-millisecond writes and crash safety. Pinned items never expire.",
                    "采用后台 WAL 预写日志与双副本快照，兼顾毫秒级写入性能与异常断电防丢；置顶记录不受保留时长与条数上限影响。"
                )
            ) {
                PopSettingsRow(
                    L("Keep History For", "保留时长"),
                    subtitle: settings.historyRetention.persistsAcrossLaunch
                        ? L("Items and screenshots are stored in Application Support (0600 permissions) and persist across restarts", "记录与截图保存在本机「应用支持」目录（仅当前用户可读），重启后仍在")
                        : L("Items stay in memory only; screenshots live as 0600 temporary files and are wiped when PopAllInOne quits", "记录只在内存中；截图以临时文件（仅当前用户可读）存在，退出应用时连同记录一起删除"),
                    icon: "clock.arrow.circlepath"
                ) {
                    PopMenuPicker(selection: $settings.historyRetention, options: HistoryRetention.allCases, width: 210, title: \.title)
                }

                PopSettingsRow(
                    L("Maximum Items", "最多保留条数"),
                    subtitle: L("Oldest unpinned items are evicted automatically past this limit", "超出后自动淘汰最旧的未置顶记录"),
                    icon: "list.number"
                ) {
                    PopMenuPicker(selection: $settings.maxHistoryItems, options: limitChoices, width: 110) { L("\($0) items", "\($0) 条") }
                }

                PopSettingsRow(
                    L("Local Storage & Backup", "本机存储与备份"),
                    subtitle: storageSummaryLine,
                    icon: "externaldrive"
                ) {
                    HStack(spacing: 6) {
                        if settings.historyRetention.persistsAcrossLaunch {
                            Button(L("Compact & Backup", "立即整理备份")) {
                                if store.compactAndBackupNow() {
                                    ToastHUDController.shared.show(message: L("Compacted snapshot and updated backup", "已完成快照整理与备份更新"), symbol: "checkmark.shield.fill")
                                } else {
                                    ToastHUDController.shared.show(message: L("Backup failed: check Keychain or disk space", "备份失败：请检查钥匙串或磁盘空间"), symbol: "exclamationmark.triangle", tint: .orange)
                                }
                            }
                            .buttonStyle(PopSecondaryButtonStyle())
                            .controlSize(.small)
                            .disabled(store.isPersistenceBlocked)
                        }
                        Button(role: .destructive) {
                            if isClearAllArmed {
                                store.clearHistory(includeStarred: true)
                                isClearAllArmed = false
                            } else {
                                isClearAllArmed = true
                            }
                        } label: {
                            Text(isClearAllArmed ? L("Confirm Clear (\(store.items.count))", "确认清空 \(store.items.count) 条") : L("Clear…", "清空…"))
                        }
                        .buttonStyle(PopSecondaryButtonStyle())
                        .controlSize(.small)
                        .disabled(store.items.isEmpty)
                    }
                }

                PopSettingsRow(
                    L("Show Latest Item in Menu Bar", "在菜单栏显示最近记录"),
                    subtitle: L("Shows only the latest item for one-click reopen; use the History panel for full search and batch actions", "只显示最新一条，点击即可重新打开；完整浏览、搜索与批量操作请在独立历史弹窗中完成"),
                    icon: "menubar.rectangle",
                    showDivider: false
                ) {
                    Toggle(L("Show Latest Item in Menu Bar", "在菜单栏显示最近记录"), isOn: $settings.showsHistoryInMenuBar)
                        .labelsHidden()
                        .toggleStyle(PopSwitchToggleStyle())
                }
            }

            PopSettingsGroup(
                L("Security & Encryption", "安全与加密"),
                subtitle: L("Enabled by default. Encrypts local history indexes, WAL logs, automatic backups, and all saved screenshots.", "默认开启。加密覆盖本地历史索引、WAL 日志、自动备份及全部历史截图。")
            ) {
                PopSettingsRow(
                    L("Encrypt Local History & Screenshots", "加密本地历史记录与截图"),
                    subtitle: settings.historyEncryptionEnabled
                        ? L("Encrypted with AES-256-GCM; the key lives only in your macOS Keychain and cannot be read by other processes", "使用 AES-256-GCM 加密本地历史与截图，密钥仅保存在本机钥匙串，其他进程无法读取")
                        : L("Encryption off: local history is saved in plaintext (readable only by your user account, mode 0600)", "已关闭加密：本地历史将以明文保存（仅当前用户 0600 权限可读）"),
                    icon: settings.historyEncryptionEnabled ? "lock.shield" : "lock.open",
                    showDivider: false
                ) {
                    HStack(spacing: 10) {
                        encryptionStatusPill
                        Toggle(L("Encrypt Local History & Screenshots", "加密本地历史记录与截图"), isOn: $settings.historyEncryptionEnabled)
                            .labelsHidden()
                            .toggleStyle(PopSwitchToggleStyle())
                            .disabled(store.isMigratingEncryption)
                    }
                }
            }

            PopSettingsGroup(
                L("Multi-Device Sync", "多设备同步"),
                subtitle: L("iCloud Sync is managed centrally in General, where you can choose AI settings, providers, shortcuts, plugins, and History.", "iCloud 同步已统一整合至「通用」，可按需勾选 AI 配置、服务商、快捷键、插件与历史记录。")
            ) {
                PopSettingsRow(
                    L("iCloud History Sync", "iCloud 历史同步"),
                    subtitle: settings.historyICloudSyncEnabled
                        ? L("On (\(cloudSync.syncState.shortLabel)) · Adjust sync scope, screenshot uploads, and sync key in General › iCloud Sync", "已开启（\(cloudSync.syncState.shortLabel)）· 可在「通用 › iCloud 同步」调整同步范围、截图选项与同步密钥")
                        : L("Off · Enable in General › iCloud Sync to sync history incrementally across your Macs", "未开启 · 前往「通用 › iCloud 同步」开启后即可在多台 Mac 间增量同步历史记录"),
                    icon: "icloud",
                    showDivider: false
                ) {
                    HStack(spacing: 8) {
                        if settings.historyICloudSyncEnabled {
                            PopStatusPill(cloudSync.syncState.shortLabel, tone: historySyncTone, showDot: true)
                        } else {
                            PopStatusPill(L("Off", "未开启"), tone: .neutral)
                        }
                        Button(L("Open General Settings", "前往「通用」设置")) {
                            controller.showsCloudSyncDetails = true
                            controller.selectedTab = SettingsWindowController.generalTab
                        }
                        .buttonStyle(PopSecondaryButtonStyle())
                        .controlSize(.small)
                    }
                }
            }
        }
        .onDisappear {
            isClearAllArmed = false
        }
    }

    // MARK: - Bindings & Status Subviews

    private var openHistoryRowSubtitle: String {
        let countText = store.items.isEmpty
            ? L("No items yet", "当前暂无记录")
            : L("\(store.items.count) items (\(store.starredIDs.count) pinned)", "当前共 \(store.items.count) 条（置顶 \(store.starredIDs.count) 条）")
        return L(
            "\(countText) · Supports searching text inside screenshots (on-device, never uploaded), pinning, batch actions, and drag-out",
            "\(countText) · 支持搜图内文字（本机识别，不上传）、置顶、多选批量操作与拖拽"
        )
    }

    private func openStandaloneHistoryPanel() {
        let hostWindow = NSApp.keyWindow
        // Defer past the button's mouseUp so the Settings window does not immediately reclaim key focus and dismiss the panel.
        DispatchQueue.main.async {
            CaptureHistoryPanelController.shared.show(centeredOn: hostWindow)
        }
    }

    private var storageSummaryLine: String {
        let count = store.items.count
        let pinned = store.starredIDs.count
        if !settings.historyRetention.persistsAcrossLaunch {
            return L("\(count) items (\(pinned) pinned) · Memory-only, cleared on quit", "当前 \(count) 条（置顶 \(pinned) 条）· 仅内存保存，退出即清空")
        }
        let sizeStr = ByteCountFormatter.string(fromByteCount: store.localStorageBytes, countStyle: .file)
        let backupLabel = store.hasBackupCopy ? L("Dual snapshot ready", "双副本已就绪") : L("WAL crash protection active", "已启用 WAL 防丢")
        return L("\(count) items (\(pinned) pinned) · \(sizeStr) on disk · \(backupLabel)", "共 \(count) 条（置顶 \(pinned) 条）· 本地占用 \(sizeStr) · \(backupLabel)")
    }

    private var historySyncTone: PopStatusPill.Tone {
        switch cloudSync.syncState {
        case .synced: return .success
        case .syncing, .downloading: return .accent
        case .needsUnlock, .unavailable, .error, .encryptionModeMismatch, .incompatibleVersion: return .warning
        case .disabled: return .neutral
        }
    }

    @ViewBuilder
    private var encryptionStatusPill: some View {
        if store.isMigratingEncryption {
            PopStatusPill(L("Migrating…", "正在转换…"), tone: .accent, showDot: true)
        } else if !settings.historyEncryptionEnabled {
            PopStatusPill(L("Unencrypted", "未加密"), tone: .neutral)
        } else if store.isPersistenceBlocked {
            PopStatusPill(L("Keychain Unavailable", "钥匙串不可用"), tone: .warning, showDot: true)
        } else {
            PopStatusPill(L("AES-256 Protected", "AES-256 已保护"), tone: .success, showDot: true)
        }
    }

    /// Keeps a legacy custom value (e.g. 10 from older versions) selectable.
    private var limitChoices: [Int] {
        Array(Set(AppSettings.historyLimitChoices + [settings.maxHistoryItems])).sorted()
    }
}
