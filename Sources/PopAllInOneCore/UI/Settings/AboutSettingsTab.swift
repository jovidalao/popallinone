import SwiftUI
import AppKit

/// Version, updates, help (welcome guide, diagnostics) and where the project lives.
struct AboutSettingsTab: View {
    @Environment(\.colorScheme) private var scheme
    @ObservedObject private var updater = AppUpdater.shared
    @ObservedObject private var coordinator = AppCoordinator.shared
    @State private var showsDiagnostics = false
    @State private var showsDiagnosticPreview = false

    private static let repository = "https://github.com/jovidalao/popallinone"

    private var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "dev") (\(info?["CFBundleVersion"] as? String ?? "-"))"
    }

    var body: some View {
        let palette = PopPalette(colorScheme: scheme)

        VStack(alignment: .leading, spacing: 22) {
            PopPageHeader(
                title: L("About", "关于"),
                subtitle: L("Version, updates, help, and project links.", "版本、软件更新、使用帮助与项目链接。")
            )

            HStack(spacing: 16) {
                PopAppIcon(side: 64)
                VStack(alignment: .leading, spacing: 5) {
                    PopWordmark(size: 22)
                        .foregroundStyle(palette.primaryText)
                    Text(L("Version \(version)", "版本 \(version)"))
                        .font(.system(size: 12))
                        .foregroundStyle(palette.secondaryText)
                        .textSelection(.enabled)
                    Text(L("Free and open source under GPL-3.0", "免费开源，采用 GPL-3.0 许可证"))
                        .font(.system(size: 12))
                        .foregroundStyle(palette.mutedText)
                }
            }

            PopSettingsGroup(L("Updates", "软件更新")) {
                if let version = updater.availableVersion {
                    PopSettingsRow(L("Version \(version) Is Available", "有新版本 \(version)"), icon: "sparkles") {
                        Button(L("Update…", "更新…")) { updater.checkNow() }
                            .buttonStyle(PopPrimaryButtonStyle())
                            .controlSize(.small)
                    }
                }
                if updater.isAvailable {
                    PopSettingsRow(
                        L("Check for Updates Automatically", "自动检查更新"),
                        subtitle: L("Once a day, from the project's GitHub releases", "每天检查一次，来源为本项目的 GitHub 发布页"),
                        icon: "square.and.arrow.down"
                    ) {
                        HStack(spacing: 10) {
                            Button(L("Check Now", "立即检查")) { updater.checkNow() }
                                .buttonStyle(PopSecondaryButtonStyle())
                                .controlSize(.small)
                            Toggle(L("Check for Updates Automatically", "自动检查更新"), isOn: $updater.checksAutomatically)
                                .labelsHidden()
                                .toggleStyle(PopSwitchToggleStyle())
                        }
                    }
                } else {
                    linkRow(
                        L("Download the Latest Version", "下载最新版本"),
                        subtitle: L("This copy was built locally and does not update itself", "当前是本地构建的版本，不会自动更新"),
                        icon: "square.and.arrow.down",
                        url: "\(Self.repository)/releases/latest"
                    )
                }
                linkRow(
                    L("What's New", "更新日志"),
                    icon: "list.bullet",
                    url: "\(Self.repository)/blob/main/" + L("CHANGELOG.md", "CHANGELOG.zh-CN.md"),
                    showDivider: false
                )
            }

            PopSettingsGroup(L("Help", "帮助")) {
                PopSettingsRow(L("Welcome Guide", "新手引导"), subtitle: L("Watch how text selection and Screen Brush work", "再看一遍划词与屏幕画笔的演示"), icon: "book") {
                    Button(L("Open Guide", "打开引导")) {
                        OnboardingWindowController.shared.show()
                    }
                    .buttonStyle(PopSecondaryButtonStyle())
                    .controlSize(.small)
                }

                PopSettingsRow(
                    L("Selection Diagnostics", "取词诊断"),
                    subtitle: coordinator.lastDiagnostic.map { L("Latest: \($0.appName) · \($0.latencyMs) ms", "最近一次：\($0.appName) · \($0.latencyMs) ms") } ?? L("Inspect latency, editability, and detected content tags from your latest capture", "查看最近一次取词耗时、可编辑状态与内容识别标签"),
                    icon: "stethoscope"
                ) {
                    Button(showsDiagnostics ? L("Hide", "收起") : L("Inspect", "查看")) {
                        showsDiagnostics.toggle()
                    }
                    .buttonStyle(PopInlineButtonStyle(tint: .popAccent))
                    .font(.system(size: 12, weight: .medium))
                }

                if showsDiagnostics {
                    if let diag = coordinator.lastDiagnostic {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                Text(diag.appName).font(.system(size: 13, weight: .semibold)).foregroundStyle(palette.primaryText)
                                Text(diag.bundleID).font(.system(size: 11, design: .monospaced)).foregroundStyle(palette.mutedText)
                                Spacer()
                                PopStatusPill("\(diag.latencyMs) ms", tone: diag.latencyMs < 120 ? .success : .warning)
                                PopStatusPill(diag.isEditable ? L("Editable", "可编辑框") : L("Read-Only", "只读选区"), tone: diag.isEditable ? .accent : .neutral)
                            }
                            HStack(spacing: 8) {
                                Text(L("Detected:", "识别类型：")).font(.system(size: 12)).foregroundStyle(palette.secondaryText)
                                Text(diag.detectedTagSummary).font(.system(size: 12, weight: .medium)).foregroundStyle(Color.popAccent)
                            }
                            HStack(spacing: 12) {
                                Button(showsDiagnosticPreview ? L("Hide Text Snippet", "隐藏内容片段") : L("Show Text Snippet", "显示内容片段")) {
                                    showsDiagnosticPreview.toggle()
                                }
                                .buttonStyle(PopInlineButtonStyle(tint: .popAccent))
                                .font(.system(size: 12))

                                Button(L("Copy Diagnostics (No Content)", "复制诊断信息（不含内容）")) {
                                    let pb = NSPasteboard.general
                                    pb.clearContents()
                                    pb.setString(coordinator.contentFreeDiagnosticsReport(), forType: .string)
                                    ToastHUDController.shared.show(message: L("Copied diagnostics without selected text, OCR output, or screenshots", "已复制诊断信息（不含选中文字、OCR 结果或截图）"), symbol: "stethoscope")
                                }
                                .buttonStyle(PopInlineButtonStyle(tint: .popAccent))
                                .font(.system(size: 12))
                            }
                            if showsDiagnosticPreview {
                                Text(L("Snippet: \(diag.textPreview)", "内容片段：\(diag.textPreview)"))
                                    .font(.system(size: 12))
                                    .foregroundStyle(palette.secondaryText)
                                    .lineLimit(2)
                                    .textSelection(.enabled)
                            }
                        }
                        .padding(16)
                    } else {
                        Text(L("Select text in any app or use Screen Brush to inspect capture latency and content detection details here.", "在任意应用中划选文字或使用屏幕画笔后，这里会展示取词耗时与内容识别详情。"))
                            .font(.system(size: 12))
                            .foregroundStyle(palette.mutedText)
                            .padding(16)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Rectangle().fill(palette.subtleDivider).frame(height: 0.6)
                }
                linkRow(L("Report a Problem or Suggest a Feature", "反馈问题与建议"), icon: "bubble.left", url: "\(Self.repository)/issues/new/choose", showDivider: false)
            }

            PopSettingsGroup(L("Project", "项目")) {
                linkRow(L("Website", "官网"), icon: "globe", url: L("https://popallin.one", "https://popallin.one/zh/"))
                linkRow(L("Source Code", "源代码"), icon: "chevron.left.forwardslash.chevron.right", url: Self.repository)
                linkRow(L("Third-Party Licenses", "第三方许可"), icon: "doc.text", url: "\(Self.repository)/blob/main/THIRD_PARTY_NOTICES.md", showDivider: false)
            }
        }
    }

    private func linkRow(_ title: String, subtitle: String? = nil, icon: String, url: String, showDivider: Bool = true) -> some View {
        PopSettingsRow(title, subtitle: subtitle, icon: icon, showDivider: showDivider) {
            Button(L("Open", "打开")) {
                if let url = URL(string: url) { NSWorkspace.shared.open(url) }
            }
            .buttonStyle(PopSecondaryButtonStyle())
            .controlSize(.small)
            .accessibilityLabel(L("Open \(title)", "打开\(title)"))
        }
    }
}
