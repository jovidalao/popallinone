import SwiftUI
import AppKit

/// Unified multi-Mac iCloud Sync settings card hosted in「通用」.
struct CloudSyncSettingsSection: View {
    @Environment(\.colorScheme) private var scheme
    @ObservedObject var settings: AppSettings
    @ObservedObject var cloudSync: CloudSyncManager
    /// Folded by default. Anything that needs the user (locked, paused, plugins to review) shows either way.
    @Binding var showsDetails: Bool
    /// With iCloud Keychain the key travels by itself, and everything about it is tucked away.
    var usesICloudKeychain = HistorySyncKeychain.usesICloudKeychain

    @State private var showKeyDetails = false
    @State private var isResetCloudArmed = false
    @State private var isRestoreBackupArmed = false
    @State private var showPassphraseEditor = false
    @State private var newPassphrase = ""
    @State private var confirmPassphrase = ""
    @State private var passphraseError: String?
    @State private var unlockSecretInput = ""
    @State private var unlockError: String?
    @State private var isProcessingKeyAction = false

    private var selectedCoreCount: Int {
        [
            settings.iCloudSyncAIConfig,
            settings.iCloudSyncServiceProviders,
            settings.iCloudSyncActionsAndSmart,
            settings.iCloudSyncPreferences,
            settings.iCloudSyncShortcuts,
            settings.iCloudSyncPlugins,
            settings.iCloudSyncHistory
        ].filter { $0 }.count
    }

    /// Sync cannot run until the user settles something; that row takes the place of the details.
    private var isBlocked: Bool {
        switch cloudSync.syncState {
        case .unavailable, .incompatibleVersion, .encryptionModeMismatch, .needsUnlock: return true
        default: return false
        }
    }

    private var showsRowsBelowSwitch: Bool {
        guard settings.iCloudSyncEnabled else { return false }
        if case .error = cloudSync.syncState { return true }
        return isBlocked || showsDetails || !cloudSync.pendingPlugins.isEmpty
    }

    var body: some View {
        let palette = PopPalette(colorScheme: scheme)

        PopSettingsGroup(
            L("iCloud Sync", "iCloud 同步"),
            subtitle: L(
                "Incrementally sync AI configs, service providers, Action Bar, shortcuts, plugins, and history across Macs without conflicts; end-to-end encrypted by default.",
                "在多台 Mac 间按模块无冲突增量同步 AI 配置、服务商、动作栏、快捷键、插件与历史记录；默认启用端到端加密。"
            )
        ) {
            PopSettingsRow(
                L("Enable iCloud Sync", "启用 iCloud 同步"),
                subtitle: masterToggleSubtitle,
                icon: "icloud",
                showDivider: showsRowsBelowSwitch
            ) {
                HStack(spacing: 10) {
                    if settings.iCloudSyncEnabled && !isBlocked {
                        Button(showsDetails ? L("Hide", "收起") : L("Customize", "详细设置")) {
                            withAnimation(PopMotion.surfaceReveal) { showsDetails.toggle() }
                        }
                        .buttonStyle(PopInlineButtonStyle(tint: .popAccent))
                        .font(.system(size: 12, weight: .medium))
                    }
                    syncStatusPill
                    Toggle(L("Enable iCloud Sync", "启用 iCloud 同步"), isOn: $settings.iCloudSyncEnabled)
                        .labelsHidden()
                        .toggleStyle(PopSwitchToggleStyle())
                }
            }

            if settings.iCloudSyncEnabled {
                if case .unavailable(let reason) = cloudSync.syncState {
                    PopSettingsRow(
                        L("iCloud Drive Not Ready", "iCloud 云盘未就绪"),
                        subtitle: reason,
                        icon: "exclamationmark.icloud",
                        showDivider: false
                    ) {
                        Button(L("Recheck", "重新检测")) {
                            cloudSync.syncNow()
                        }
                        .buttonStyle(PopSecondaryButtonStyle())
                        .controlSize(.small)
                    }
                } else if case .incompatibleVersion(let remoteVer) = cloudSync.syncState {
                    PopSettingsRow(
                        L("Update PopAllInOne Required (Cloud Format v\(remoteVer))", "需要升级 PopAllInOne（云端格式 v\(remoteVer)）"),
                        subtitle: L(
                            "This cloud vault was created by a newer version (this Mac supports up to v\(HistoryCloudVaultManifest.supportedSchemaVersion)). Sync is safely paused to prevent corrupting or overwriting cloud data.",
                            "云端同步库由更新版本创建（本机支持最高 v\(HistoryCloudVaultManifest.supportedSchemaVersion)）。为防止损坏或覆盖云端数据，已安全暂停同步。"
                        ),
                        icon: "arrow.up.circle",
                        showDivider: false
                    ) {
                        Button(L("Recheck", "重新检测")) {
                            cloudSync.syncNow()
                        }
                        .buttonStyle(PopSecondaryButtonStyle())
                        .controlSize(.small)
                    }
                } else if case .encryptionModeMismatch = cloudSync.syncState {
                    PopSettingsRow(
                        L("Cloud Vault Is Currently Unencrypted", "云端同步库当前未启用加密"),
                        subtitle: L(
                            "End-to-End Encrypted Sync is enabled on this Mac, so sync is paused to avoid uploading plaintext settings and history. Upgrade the cloud vault to AES-256 encryption, or turn off local encryption to match.",
                            "本机已开启「端到端加密同步」，为避免明文上传配置与历史已安全暂停。您可以将云端升级为 AES-256 加密，或关闭本机加密以兼容。"
                        ),
                        icon: "lock.trianglebadge.exclamationmark",
                        showDivider: false
                    ) {
                        HStack(spacing: 6) {
                            Button(L("Turn Off Encryption", "关闭本机加密")) {
                                settings.iCloudSyncEncryptionEnabled = false
                            }
                            .buttonStyle(PopSecondaryButtonStyle())
                            .controlSize(.small)
                            Button(L("Encrypt Cloud Vault", "升级云端加密")) {
                                Task {
                                    _ = await cloudSync.upgradeCloudVaultToEncrypted()
                                }
                            }
                            .buttonStyle(PopPrimaryButtonStyle())
                            .controlSize(.small)
                        }
                    }
                } else if case .needsUnlock(let fp, let hasPassphrase) = cloudSync.syncState {
                    if usesICloudKeychain {
                        waitingForKeyRow
                    }
                    if !usesICloudKeychain || showKeyDetails {
                        unlockVaultSection(fingerprint: fp, hasPassphrase: hasPassphrase)
                    }
                } else {
                    if case .error(let errMsg) = cloudSync.syncState {
                        PopSettingsRow(
                            L("Sync Safely Paused", "同步已安全暂停"),
                            subtitle: errMsg,
                            icon: "exclamationmark.triangle",
                            showDivider: showsDetails || !cloudSync.pendingPlugins.isEmpty
                        ) {
                            Button(L("Retry", "重试")) {
                                cloudSync.syncNow()
                            }
                            .buttonStyle(PopSecondaryButtonStyle())
                            .controlSize(.small)
                        }
                    }

                    if !cloudSync.pendingPlugins.isEmpty {
                        pendingPluginsRow(palette: palette)
                    }

                    if showsDetails {
                        syncOptionsGrid(palette: palette)

                        Rectangle()
                            .fill(palette.subtleDivider)
                            .frame(height: 0.6)
                            .padding(.leading, 16)

                        if settings.iCloudSyncHistory {
                            PopSettingsRow(
                                L("Sync History Screenshots", "同步历史截图图片"),
                                subtitle: L(
                                    "Content-deduplicated upload (16 MB max per image); when off, only text, OCR text, and links sync",
                                    "内容去重上传（单张上限 16 MB）；关闭后仅同步文字、OCR 文本与链接"
                                ),
                                icon: "photo.on.rectangle"
                            ) {
                                Toggle(L("Sync History Screenshots", "同步历史截图图片"), isOn: $settings.historyICloudSyncImages)
                                    .labelsHidden()
                                    .toggleStyle(PopSwitchToggleStyle())
                            }
                        }

                        if settings.iCloudSyncAIConfig || settings.iCloudSyncServiceProviders {
                            PopSettingsRow(
                                L("Sync Provider API Keys", "同步服务商 API 密钥"),
                                subtitle: settings.iCloudSyncEncryptionEnabled
                                    ? L("Sync Keychain secrets for synced AI & service providers with AES-256-GCM end-to-end encryption (off by default)", "将已同步 AI 与服务商的钥匙串密钥经 AES-256-GCM 端到端加密同步（默认关闭）")
                                    : L("Enable End-to-End Encrypted Sync below before syncing API keys", "需开启下方「端到端加密同步」后才可安全同步 API 密钥"),
                                icon: "key.horizontal"
                            ) {
                                HStack(spacing: 8) {
                                    if settings.iCloudSyncAPIKeys && settings.iCloudSyncEncryptionEnabled {
                                        PopStatusPill(L("Ciphertext Only", "仅密文"), tone: .accent)
                                    }
                                    Toggle(L("Sync Provider API Keys", "同步服务商 API 密钥"), isOn: $settings.iCloudSyncAPIKeys)
                                        .labelsHidden()
                                        .toggleStyle(PopSwitchToggleStyle())
                                        .disabled(!settings.iCloudSyncEncryptionEnabled)
                                }
                            }
                        }

                        PopSettingsRow(
                            L("End-to-End Encrypted Sync", "端到端加密同步"),
                            subtitle: settings.iCloudSyncEncryptionEnabled
                                ? L("All synced configs, keys, and history are encrypted with AES-256-GCM before leaving this Mac; iCloud cannot read plaintext", "所有同步配置、密钥与历史离开本机前均使用 AES-256-GCM 加密，云端无法读取明文")
                                : L("Encryption off: configs and history are stored in iCloud as integrity-checked plaintext (API keys are never synced)", "已关闭加密：云端将以仅校验完整性的明文保存配置与历史（不会同步 API 密钥）"),
                            icon: settings.iCloudSyncEncryptionEnabled ? "lock.shield" : "lock.open"
                        ) {
                            HStack(spacing: 10) {
                                PopStatusPill(
                                    settings.iCloudSyncEncryptionEnabled ? L("AES-256 Protected", "AES-256 已保护") : L("Unencrypted", "未加密"),
                                    tone: settings.iCloudSyncEncryptionEnabled ? .success : .neutral,
                                    showDot: settings.iCloudSyncEncryptionEnabled
                                )
                                Toggle(L("End-to-End Encrypted Sync", "端到端加密同步"), isOn: $settings.iCloudSyncEncryptionEnabled)
                                    .labelsHidden()
                                    .toggleStyle(PopSwitchToggleStyle())
                            }
                        }

                        if settings.iCloudSyncEncryptionEnabled {
                            if usesICloudKeychain {
                                automaticKeyRow
                            }
                            if !usesICloudKeychain || showKeyDetails {
                                e2eeKeyManagementRows
                            }
                        }

                        if let backupAt = cloudSync.latestPreSyncBackupAt, cloudSync.preSyncBackupCount > 0 {
                            let backupTime = backupAt.formatted(
                                Date.FormatStyle(date: .abbreviated, time: .shortened)
                                    .locale(settings.effectiveLocale)
                            )
                            PopSettingsRow(
                                L("Pre-Sync Local Snapshots", "同步前自动快照"),
                                subtitle: L(
                                    "Automatically snapshots local settings before applying remote changes (latest: \(backupTime), \(cloudSync.preSyncBackupCount) saved, excludes API keys)",
                                    "每次应用远端配置前自动保留本机快照（最近：\(backupTime)，共 \(cloudSync.preSyncBackupCount) 份，不含 API 密钥）"
                                ),
                                icon: "clock.arrow.circlepath"
                            ) {
                                Button(isRestoreBackupArmed ? L("Confirm Local Restore", "确认恢复本机配置") : L("Restore Pre-Sync Settings…", "恢复同步前配置…")) {
                                    if isRestoreBackupArmed {
                                        let res = cloudSync.restoreLatestPreSyncBackup(presentPluginReview: true)
                                        isRestoreBackupArmed = false
                                        if res.didRestoreSettings {
                                            let extra = res.recoverablePlugins.isEmpty
                                                ? ""
                                                : L(" (\(res.recoverablePlugins.count) plugin(s) queued for review)", "（另有 \(res.recoverablePlugins.count) 个插件待审查恢复）")
                                            ToastHUDController.shared.show(
                                                message: L("Restored pre-sync local settings\(extra)", "已恢复同步前的本地配置\(extra)"),
                                                symbol: "checkmark.shield.fill",
                                                duration: 3.4
                                            )
                                        }
                                    } else {
                                        isRestoreBackupArmed = true
                                    }
                                }
                                .buttonStyle(PopSecondaryButtonStyle())
                                .controlSize(.small)
                            }
                        }

                        PopSettingsRow(
                            L("Sync Management", "同步管理"),
                            subtitle: managementSubtitle,
                            icon: "arrow.triangle.2.circlepath",
                            showDivider: false
                        ) {
                            HStack(spacing: 6) {
                                Button(L("Reveal in Finder", "在访达中显示")) {
                                    cloudSync.revealICloudFolderInFinder()
                                }
                                .buttonStyle(PopSecondaryButtonStyle())
                                .controlSize(.small)
                                Button(L("Sync Now", "立即同步")) {
                                    cloudSync.syncNow()
                                }
                                .buttonStyle(PopPrimaryButtonStyle())
                                .controlSize(.small)
                                .disabled(cloudSync.syncState == .syncing)
                            }
                        }
                    }
                }
            }
        }
        .onDisappear {
            showsDetails = false
            showKeyDetails = false
            isResetCloudArmed = false
            isRestoreBackupArmed = false
            showPassphraseEditor = false
            newPassphrase = ""
            confirmPassphrase = ""
            passphraseError = nil
            unlockSecretInput = ""
            unlockError = nil
        }
    }

    // MARK: - Sync Scope Grid

    private func syncOptionsGrid(palette: PopPalette) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L("Synced Categories (\(selectedCoreCount) of 7 selected)", "同步内容（已选 \(selectedCoreCount) / 7 项）"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.secondaryText)
                Spacer()
                if selectedCoreCount < 7 {
                    Button(L("Select All", "全部勾选")) {
                        selectAllSyncItems()
                    }
                    .buttonStyle(PopInlineButtonStyle(tint: .popAccent))
                    .font(.system(size: 12, weight: .medium))
                } else {
                    Button(L("Settings Only", "仅同步配置")) {
                        settings.iCloudSyncHistory = false
                    }
                    .buttonStyle(PopInlineButtonStyle(tint: .popAccent))
                    .font(.system(size: 12, weight: .medium))
                }
            }

            LazyVGrid(
                columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
                spacing: 8
            ) {
                syncOptionCard(
                    L("AI Settings", "AI 配置"),
                    subtitle: L("Default route, API models, CLIs, desktop apps & prompts", "默认路由、API 模型、CLI、桌面客户端与 Prompt"),
                    icon: "sparkles",
                    isOn: $settings.iCloudSyncAIConfig,
                    palette: palette
                )
                syncOptionCard(
                    L("Translation, OCR & Services", "翻译、OCR 与其他服务"),
                    subtitle: L("Translation engines, OCR, search, speech & note targets", "翻译引擎、OCR、搜索、朗读与笔记目标"),
                    icon: "server.rack",
                    isOn: $settings.iCloudSyncServiceProviders,
                    palette: palette
                )
                syncOptionCard(
                    L("Action Bar & Smart Detection", "动作栏与智能识别"),
                    subtitle: L("Action order, fold line, folders & semantic rules", "按钮排序、折叠线、文件夹与智能语义规则"),
                    icon: "slider.horizontal.3",
                    isOn: $settings.iCloudSyncActionsAndSmart,
                    palette: palette
                )
                syncOptionCard(
                    L("Selection, Brush & Appearance", "划词、画笔与外观"),
                    subtitle: L("Theme, per-app rules, triggers & Screen Brush options", "悬浮窗主题、按应用规则、触发方式与画笔偏好"),
                    icon: "paintbrush.pointed",
                    isOn: $settings.iCloudSyncPreferences,
                    palette: palette
                )
                syncOptionCard(
                    L("Global Shortcuts", "全局快捷键"),
                    subtitle: L("Screen Brush, Action Bar summon & History hotkeys", "屏幕画笔、快捷键唤起动作栏与历史面板等热键"),
                    icon: "keyboard",
                    isOn: $settings.iCloudSyncShortcuts,
                    palette: palette
                )
                syncOptionCard(
                    L("Custom Plugins", "自定义插件"),
                    subtitle: L("Installed plugins (source review required on new Macs)", "自定义插件（拉取到新设备需源码确认）"),
                    icon: "puzzlepiece.extension",
                    isOn: $settings.iCloudSyncPlugins,
                    palette: palette
                )
                syncOptionCard(
                    L("History", "历史记录"),
                    subtitle: settings.historyRetention.persistsAcrossLaunch
                        ? L("Sync items, pins, deletions & redactions across Macs", "跨设备同步记录、置顶、删除与截图打码状态")
                        : L("Enabling switches local retention to \"30 Days\" automatically", "勾选后自动将本地保留时长切为「30 天」"),
                    icon: "clock.arrow.circlepath",
                    isOn: historySyncBinding,
                    palette: palette
                )
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private func syncOptionCard(
        _ title: String,
        subtitle: String,
        icon: String,
        isOn: Binding<Bool>,
        palette: PopPalette
    ) -> some View {
        Button {
            isOn.wrappedValue.toggle()
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Toggle(title, isOn: isOn)
                    .labelsHidden()
                    .toggleStyle(PopCheckboxToggleStyle(showsLabel: false))
                    .allowsHitTesting(false)
                    .padding(.top, 1)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        PopIconView(icon, size: 12, color: isOn.wrappedValue ? .popAccent : palette.mutedText)
                        Text(title)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(palette.primaryText)
                            .lineLimit(1)
                    }
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(palette.mutedText)
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: PopRadius.sm, style: .continuous)
                    .fill(isOn.wrappedValue ? Color.accentColor.opacity(scheme == .dark ? 0.11 : 0.06) : palette.elevatedSurface.opacity(0.6))
            )
            .overlay(
                RoundedRectangle(cornerRadius: PopRadius.sm, style: .continuous)
                    .strokeBorder(isOn.wrappedValue ? Color.accentColor.opacity(0.28) : palette.hairlineBorder, lineWidth: 0.7)
            )
            .contentShape(RoundedRectangle(cornerRadius: PopRadius.sm, style: .continuous))
        }
        .buttonStyle(PopTactileButtonStyle(pressedScale: 0.99, hoverShape: AnyShape(RoundedRectangle(cornerRadius: PopRadius.sm, style: .continuous))))
    }

    private func pendingPluginsRow(palette: PopPalette) -> some View {
        let count = cloudSync.pendingPlugins.count
        let sep = L(", ", "、")
        let names = cloudSync.pendingPlugins.prefix(3).map(\.plugin.name).joined(separator: sep)
        let suffix = count > 3 ? L(" and \(count - 3) more", " 等 \(count) 个") : ""
        return PopSettingsRow(
            L("Synced Plugins Awaiting Review (\(count))", "待审查的同步插件（\(count) 个）"),
            subtitle: L(
                "\(names)\(suffix) · Plugins synced from other Macs require source review before activation",
                "\(names)\(suffix) · 为防未授权脚本执行，来自其他 Mac 的插件需确认源码后启用"
            ),
            icon: "exclamationmark.shield",
            showDivider: showsDetails
        ) {
            HStack(spacing: 6) {
                Button(L("Not Now", "暂不安装")) {
                    cloudSync.dismissPendingPlugins()
                }
                .buttonStyle(PopSecondaryButtonStyle())
                .controlSize(.small)
                Button(L("Review Now", "立即审查")) {
                    cloudSync.presentPendingPluginReviews()
                }
                .buttonStyle(PopPrimaryButtonStyle())
                .controlSize(.small)
            }
        }
    }

    // MARK: - Bindings & Copy

    private var historySyncBinding: Binding<Bool> {
        Binding(
            get: { settings.iCloudSyncHistory },
            set: { newValue in
                let wasSession = !settings.historyRetention.persistsAcrossLaunch
                settings.iCloudSyncHistory = newValue
                if newValue && wasSession {
                    ToastHUDController.shared.show(
                        message: L("Switched history retention to \"30 Days\" to enable history sync", "已自动将历史保留时长切换为「30 天」以启用历史同步"),
                        symbol: "icloud",
                        duration: 3.4
                    )
                }
            }
        )
    }

    private func selectAllSyncItems() {
        let wasSession = !settings.historyRetention.persistsAcrossLaunch
        settings.iCloudSyncAIConfig = true
        settings.iCloudSyncServiceProviders = true
        settings.iCloudSyncActionsAndSmart = true
        settings.iCloudSyncPreferences = true
        settings.iCloudSyncShortcuts = true
        settings.iCloudSyncPlugins = true
        settings.iCloudSyncHistory = true
        if wasSession {
            ToastHUDController.shared.show(
                message: L("Selected all sync categories and set history retention to \"30 Days\"", "已勾选全部同步项，并将历史保留时长切换为「30 天」"),
                symbol: "icloud",
                duration: 3.4
            )
        }
    }

    private var masterToggleSubtitle: String {
        if !settings.iCloudSyncEnabled {
            return L("Automatically sync selected settings, plugins, and history across your Macs", "开启后可在多台 Mac 间自动同步所选配置、插件与历史记录")
        }
        return L("Syncing: \(cloudSync.enabledCategorySummary)", "正在同步：\(cloudSync.enabledCategorySummary)")
    }

    private var managementSubtitle: String {
        let backend = cloudSync.iCloudBackend?.displayName ?? L("iCloud Drive", "iCloud 云盘")
        var parts = [
            L("Storage: \(backend)", "载体：\(backend)"),
            L("Syncs automatically on change and checks on wake", "配置修改后自动同步，唤醒时检查更新")
        ]
        if let notice = cloudSync.lastSyncNotice, !notice.isEmpty {
            parts.append(notice)
        }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var syncStatusPill: some View {
        switch cloudSync.syncState {
        case .disabled:
            PopStatusPill(L("Off", "未开启"), tone: .neutral)
        case .syncing, .downloading:
            PopStatusPill(cloudSync.syncState.shortLabel, tone: .accent, showDot: true)
        case .synced:
            PopStatusPill(cloudSync.syncState.shortLabel, tone: .success, showDot: true)
        case .needsUnlock:
            PopStatusPill(usesICloudKeychain ? L("Waiting for Key", "等待密钥") : L("Locked", "等待解锁"), tone: .warning, showDot: true)
        case .unavailable, .error, .encryptionModeMismatch, .incompatibleVersion:
            PopStatusPill(cloudSync.syncState.shortLabel, tone: .warning, showDot: true)
        }
    }

    // MARK: - E2EE Key Management & Vault Unlock

    private var automaticKeyRow: some View {
        PopSettingsRow(
            L("Sync Key", "同步密钥"),
            subtitle: L("iCloud Keychain takes it to your other Macs. Nothing to write down or type in.", "由 iCloud 钥匙串自动带到你的其他 Mac，无需记录或输入"),
            icon: "key"
        ) {
            Button(showKeyDetails ? L("Hide", "收起") : L("Advanced", "高级")) {
                showKeyDetails.toggle()
                showPassphraseEditor = false
            }
            .buttonStyle(PopSecondaryButtonStyle())
            .controlSize(.small)
        }
    }

    private var waitingForKeyRow: some View {
        PopSettingsRow(
            L("Waiting for iCloud Keychain", "正在等待 iCloud 钥匙串"),
            subtitle: L(
                "Sync starts by itself once the key arrives, usually within minutes. If it does not, open the latest PopAllInOne on your other Mac once, and check on both Macs that iCloud › Passwords is on.",
                "密钥送达后会自动开始同步，通常只需几分钟。若一直没有，请在另一台 Mac 上打开一次最新版 PopAllInOne，并确认两台 Mac 的「iCloud › 密码」均已开启。"
            ),
            icon: "key",
            showDivider: showKeyDetails
        ) {
            HStack(spacing: 6) {
                Button(showKeyDetails ? L("Hide", "收起") : L("Unlock Manually", "手动解锁")) {
                    showKeyDetails.toggle()
                }
                .buttonStyle(PopSecondaryButtonStyle())
                .controlSize(.small)
                Button(L("Check Now", "立即检查")) {
                    cloudSync.syncNow()
                }
                .buttonStyle(PopPrimaryButtonStyle())
                .controlSize(.small)
            }
        }
    }

    @ViewBuilder
    private var e2eeKeyManagementRows: some View {
        let _ = cloudSync.vaultRevision
        let fp = cloudSync.keyFingerprint
        let hasPass = cloudSync.vaultHasPassphrase
        PopSettingsRow(
            L("End-to-End Sync Key", "端到端同步密钥"),
            subtitle: {
                var parts: [String] = []
                if let fp { parts.append(L("Fingerprint \(fp)", "密钥指纹 \(fp)")) }
                parts.append(hasPass
                             ? L("Sync passphrase set; unlock on a new Mac with your passphrase or sync key", "已设置同步口令，在新 Mac 上可用口令或同步密钥解锁")
                             : usesICloudKeychain
                                ? L("Only needed on a Mac without iCloud Keychain", "仅在未开启 iCloud 钥匙串的 Mac 上需要")
                                : L("Paste your sync key when enabling sync on a new Mac, or set a custom passphrase", "在新 Mac 上启用同步时粘贴同步密钥即可解锁，也可设置自定义同步口令"))
                return parts.joined(separator: " · ")
            }(),
            icon: "key",
            showDivider: !showPassphraseEditor
        ) {
            HStack(spacing: 6) {
                if let recoveryKey = cloudSync.recoveryKey {
                    Button(L("Copy Sync Key", "复制同步密钥")) {
                        let pb = NSPasteboard.general
                        pb.clearContents()
                        pb.setString(recoveryKey, forType: .string)
                        ToastHUDController.shared.show(
                            message: L("Copied sync key — store it somewhere safe (such as your password manager)", "已复制同步密钥，请妥善保存（如存入密码管理器）"),
                            symbol: "key.fill",
                            duration: 3.4
                        )
                    }
                    .buttonStyle(PopSecondaryButtonStyle())
                    .controlSize(.small)
                }
                Button(showPassphraseEditor ? L("Hide", "收起") : (hasPass ? L("Change Passphrase", "修改口令") : L("Set Passphrase", "设置口令"))) {
                    showPassphraseEditor.toggle()
                    passphraseError = nil
                }
                .buttonStyle(PopSecondaryButtonStyle())
                .controlSize(.small)
            }
        }

        if showPassphraseEditor {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    SecureField(L("Enter sync passphrase (at least 6 characters)", "输入同步口令（至少 6 位）"), text: $newPassphrase)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 13))
                    SecureField(L("Confirm passphrase", "再次确认口令"), text: $confirmPassphrase)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 13))
                    Button(isProcessingKeyAction ? L("Saving…", "保存中…") : L("Save Passphrase", "保存口令")) {
                        savePassphrase()
                    }
                    .buttonStyle(PopPrimaryButtonStyle())
                    .controlSize(.small)
                    .disabled(isProcessingKeyAction || newPassphrase.count < 6)
                }
                if let passphraseError {
                    Text(passphraseError)
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                } else {
                    Text(L("Uses envelope encryption (PBKDF2-SHA256, 600,000 iterations). Changing the passphrase does not re-upload data, and your sync key remains valid.", "采用信封加密（PBKDF2-SHA256 60 万次迭代），修改口令不会重传数据，原有同步密钥依然有效。"))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
        }
    }

    private func unlockVaultSection(fingerprint: String, hasPassphrase: Bool) -> some View {
        let shortFP = fingerprint.count >= 8 ? "\(fingerprint.prefix(4))·\(fingerprint.dropFirst(4).prefix(4))" : fingerprint
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "lock.icloud")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Existing Encrypted iCloud Vault Found (Fingerprint \(shortFP))", "检测到已有的 iCloud 加密同步库（指纹 \(shortFP)）"))
                        .font(.system(size: 13, weight: .semibold))
                    Text(hasPassphrase
                         ? L("Enter the sync passphrase from your other Mac, or paste your POP1- sync key to unlock and merge settings and history. Cloud data will not be overwritten before unlocking.", "请输入在其他 Mac 设置的同步口令，或粘贴 POP1- 同步密钥以解锁并合并配置与历史；本机未解锁前不会覆盖云端数据。")
                         : L("Paste the POP1- sync key copied from your other Mac to unlock and merge settings and history. Cloud data will not be overwritten before unlocking.", "请粘贴另一台 Mac 复制的 POP1- 同步密钥以解锁并合并配置与历史；本机未解锁前不会覆盖云端数据。"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 8) {
                SecureField(
                    hasPassphrase
                        ? L("Enter sync passphrase or POP1- sync key", "输入同步口令或 POP1- 同步密钥")
                        : L("Paste POP1- sync key", "粘贴 POP1- 同步密钥"),
                    text: $unlockSecretInput
                )
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 13))
                Button(isProcessingKeyAction ? L("Verifying…", "验证中…") : L("Unlock & Sync", "解锁并同步")) {
                    submitUnlock()
                }
                .buttonStyle(PopPrimaryButtonStyle())
                .controlSize(.small)
                .disabled(isProcessingKeyAction || unlockSecretInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                Button(role: .destructive) {
                    if isResetCloudArmed {
                        resetCloudVault()
                    } else {
                        isResetCloudArmed = true
                    }
                } label: {
                    Text(isResetCloudArmed ? L("Confirm Overwrite Cloud Vault", "确认覆盖云端旧库") : L("Forgot Key, Reset Cloud…", "忘记密钥，重置云端…"))
                }
                .buttonStyle(PopSecondaryButtonStyle())
                .controlSize(.small)
                .disabled(isProcessingKeyAction)
            }

            if let unlockError {
                Text(unlockError)
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
            }
        }
        .padding(16)
    }

    // MARK: - Actions

    private func savePassphrase() {
        let p1 = newPassphrase.trimmingCharacters(in: .whitespacesAndNewlines)
        let p2 = confirmPassphrase.trimmingCharacters(in: .whitespacesAndNewlines)
        guard p1.count >= 6 else {
            passphraseError = L("Passphrase must be at least 6 characters", "同步口令至少需要 6 个字符")
            return
        }
        guard p1 == p2 else {
            passphraseError = L("Passphrases do not match", "两次输入的口令不一致")
            return
        }
        isProcessingKeyAction = true
        passphraseError = nil
        Task {
            let result = await cloudSync.setSyncPassphrase(p1)
            isProcessingKeyAction = false
            switch result {
            case .success:
                newPassphrase = ""
                confirmPassphrase = ""
                showPassphraseEditor = false
                ToastHUDController.shared.show(message: L("Updated iCloud sync passphrase", "已更新 iCloud 同步口令"), symbol: "checkmark.shield.fill")
            case .failure(let err):
                passphraseError = err.localizedDescription
            }
        }
    }

    private func submitUnlock() {
        let input = unlockSecretInput
        isProcessingKeyAction = true
        unlockError = nil
        Task {
            let result = await cloudSync.unlockVault(secret: input)
            isProcessingKeyAction = false
            switch result {
            case .success:
                unlockSecretInput = ""
                isResetCloudArmed = false
                ToastHUDController.shared.show(message: L("Unlocked iCloud vault and completed sync", "iCloud 加密同步库已解锁并同步完成"), symbol: "checkmark.icloud.fill")
            case .failure:
                unlockError = L("Sync key or passphrase did not match. Check and try again.", "密钥或口令不匹配，请检查后重试")
            }
        }
    }

    private func resetCloudVault() {
        isProcessingKeyAction = true
        unlockError = nil
        Task {
            let result = await cloudSync.resetCloudVault()
            isProcessingKeyAction = false
            isResetCloudArmed = false
            switch result {
            case .success:
                ToastHUDController.shared.show(message: L("Rebuilt iCloud vault and uploaded selected local data", "已重建 iCloud 同步库并上传本机已选内容"), symbol: "checkmark.icloud.fill")
            case .failure(let err):
                unlockError = err.localizedDescription
            }
        }
    }
}
