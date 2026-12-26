import AppKit
import PopAllInOneAgentWire
import SwiftUI

// MARK: - Tab 8: 外部 AI

struct AgentAccessSettingsTab: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var service: AgentAccessService

    private let setup = AgentSetup()
    @State private var isInstalled = false
    @State private var installError: String?
    @State private var showsRules = false

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            PopPageHeader(
                title: L("AI Agents", "AI 助手接入"),
                subtitle: L(
                    "Let local AI agents like Claude Code, Codex, and Grok call PopAllInOne, sharing only the capabilities you enable below.",
                    "让 Claude Code、Codex、Grok 等本机 AI 助手调用 PopAllInOne，只交出这里打开的内容。"
                )
            )
            masterSwitch
            // Off means nothing here applies, except removing a Skill that is still installed.
            if settings.agentAccessEnabled {
                readableData
                manageableContent
            }
            if settings.agentAccessEnabled || isInstalled {
                agents
            }
            if settings.agentAccessEnabled {
                rules
                recentCalls
            }
        }
        .onAppear { isInstalled = setup.isInstalled }
    }

    // MARK: Permissions

    private var masterSwitch: some View {
        PopSettingsGroup {
            PopSettingsRow(
                L("Allow Local AI Agents to Connect", "允许本机 AI 助手接入"),
                subtitle: settings.agentAccessEnabled
                    ? L("Programs running under your macOS user account can call the capabilities enabled below.", "这台 Mac 上以你的账户运行的程序，都能调用下面打开的项目。")
                    : L("When off, all incoming calls are rejected. Turn on to choose what agents can use and to connect them.", "关闭时不接受任何调用。打开后可选择开放的内容并接入助手。"),
                showDivider: service.listenError != nil
            ) {
                toggle(L("Allow Local AI Agents to Connect", "允许本机 AI 助手接入"), $settings.agentAccessEnabled)
            }
            if let error = service.listenError {
                PopSettingsRow(L("Cannot Accept Connections Right Now", "暂时无法接受调用"), subtitle: error, showDivider: false) {
                    PopStatusPill(L("Not Running", "未运行"), tone: .warning, showDot: true)
                }
            }
        }
    }

    private var readableData: some View {
        PopSettingsGroup(
            L("Readable Data", "可以读取的数据"),
            subtitle: L(
                "Detected API keys, passwords, verification codes, ID numbers, and bank card numbers are redacted before handoff, though detection is best-effort.",
                "交出前会遮盖识别出的密钥、密码、验证码、身份证号和银行卡号，但不保证找全。"
            )
        ) {
            if let until = service.historyAllowedUntil, until > Date() {
                let time = until.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: settings.effectiveLocale))
                PopSettingsRow(
                    L("AI Agents Can Read History Now", "AI 助手正可读取历史记录"),
                    subtitle: L("Until \(time), then they have to ask again", "到 \(time) 为止，之后要重新询问你")
                ) {
                    Button(L("Stop Now", "立即停止")) { service.stopSharingHistory() }
                        .buttonStyle(PopSecondaryButtonStyle())
                        .controlSize(.small)
                }
            }
            capability(.requestCapture, L("Agent states why and summons Screen Brush; nothing is sent until you circle and click Send", "助手说明原因并唤起屏幕画笔，你圈好、点「发送」后才交出"))
            capability(.historyText, L("Search and read text items in History, after asking you once an hour", "搜索和读取历史记录里的文字，每小时先问你一次"))
            capability(.historyImages, L("Search and read screenshots in History, after asking you once an hour", "搜索和读取历史记录里的截图，每小时先问你一次"))
            PopSettingsRow(
                L("Pinned Items Only", "只开放置顶记录"),
                subtitle: L("AI agents can only see items you pinned in History", "AI 助手只能看到你在历史记录里置顶的条目"),
                showDivider: false
            ) {
                toggle(L("Pinned Items Only", "只开放置顶记录"), $settings.agentStarredOnly)
            }
        }
    }

    private var manageableContent: some View {
        PopSettingsGroup(L("Manageable Content", "可以管理的内容")) {
            capability(.plugins, L("Inspect installed plugins and test new ones in a sandbox; adding, editing, deleting, and any access to folders or the network require your confirmation in a dialog", "查看已安装的插件，在沙盒中试跑新插件；新增、修改、删除，以及试跑时联网或访问文件夹，都要你在窗口里确认"), isLast: true)
        }
    }

    private func capability(_ capability: AgentCapability, _ subtitle: String, isLast: Bool = false) -> some View {
        PopSettingsRow(capability.title, subtitle: subtitle, showDivider: !isLast) {
            toggle(capability.title, Binding(
                get: { settings.agentCapabilities.contains(capability) },
                set: { isOn in
                    if isOn { settings.agentCapabilities.insert(capability) } else { settings.agentCapabilities.remove(capability) }
                }
            ))
        }
    }

    private func toggle(_ title: String, _ isOn: Binding<Bool>) -> some View {
        Toggle(title, isOn: isOn).labelsHidden().toggleStyle(PopSwitchToggleStyle())
    }

    // MARK: Agents

    private var agents: some View {
        PopSettingsGroup(
            L("Connect AI Assistants", "接入 AI 助手"),
            subtitle: L("Cloud-only assistants cannot connect to this Mac.", "只在云端运行的助手连不到这台 Mac。")
        ) {
            PopSettingsRow(
                L("Local Coding Agents", "本机 AI 助手"),
                subtitle: installError
                    ?? L(
                        "Installs a universal Skill usable by Claude Code, Codex, Grok, Cursor, and other agents without per-tool setup. Writes to ~/.agents/skills and links ~/.claude/skills.",
                        "安装一份通用 Skill，Claude Code、Codex、Grok、Cursor 等助手都能用，不用逐个设置。写入 ~/.agents/skills，并链接到 ~/.claude/skills。"
                    )
            ) {
                HStack(spacing: 8) {
                    if installError != nil {
                        PopStatusPill(L("Failed", "没有成功"), tone: .warning, showDot: true)
                    } else if isInstalled {
                        PopStatusPill(L("Installed", "已安装"), tone: .success, showDot: true)
                    }
                    if isInstalled {
                        Button(L("Remove", "移除")) { change { try setup.remove() } }.buttonStyle(PopSecondaryButtonStyle())
                    } else {
                        Button(L("Install", "安装")) { change { try setup.install() } }.buttonStyle(PopPrimaryButtonStyle())
                    }
                }
                .controlSize(.small)
            }
            PopSettingsRow(
                L("Apps Without Shell Access", "没有终端的应用"),
                subtitle: L("For example, Claude Desktop: paste this snippet into its MCP configuration.", "例如 Claude 桌面版：把这份配置粘贴到它的 MCP 设置里。"),
                showDivider: false
            ) {
                Button(L("Copy MCP Config", "复制 MCP 配置")) {
                    copy(setup.mcpConfig, message: L("Copied MCP configuration", "已复制 MCP 配置"))
                }
                    .buttonStyle(PopSecondaryButtonStyle())
                    .controlSize(.small)
            }
        }
    }

    private func change(_ work: () throws -> Void) {
        do {
            try work()
            installError = nil
        } catch {
            installError = error.localizedDescription
        }
        isInstalled = setup.isInstalled
        if installError == nil {
            ToastHUDController.shared.show(
                message: isInstalled
                    ? L("Installed — active in new agent sessions", "已安装，新开的对话里生效")
                    : L("Removed", "已移除"),
                symbol: "checkmark.circle.fill",
                duration: 2.8
            )
        }
    }

    // MARK: Rules

    private var rules: some View {
        PopSettingsGroup(
            L("Usage Rules", "使用规则"),
            subtitle: L("Tell AI agents when and how to use PopAllInOne.", "告诉 AI 助手什么时候该用 PopAllInOne、怎么用。")
        ) {
            PopSettingsRow(
                L("Write to Project AGENTS.md", "写入项目的 AGENTS.md"),
                subtitle: L("Choose a project folder to append (or update) the PopAllInOne rule block in its AGENTS.md.", "选择项目文件夹，在它的 AGENTS.md 末尾加上规则；已经加过就更新。")
            ) {
                Button(L("Choose Folder…", "选择文件夹…"), action: writeProjectRules)
                    .buttonStyle(PopPrimaryButtonStyle())
                    .controlSize(.small)
            }
            PopSettingsRow(
                L("Rule Block", "规则内容"),
                subtitle: L("Wrapped between two popallinone marker comments; deleting that block removes it cleanly.", "规则夹在两行 popallinone 标记之间，删掉这一段就等于移除。"),
                showDivider: showsRules
            ) {
                HStack(spacing: 8) {
                    Button(showsRules ? L("Hide", "收起") : L("View", "查看")) { showsRules.toggle() }
                    Button(L("Copy", "复制")) { copy(ruleBlock, message: L("Copied rules", "已复制规则")) }
                }
                .buttonStyle(PopSecondaryButtonStyle())
                .controlSize(.small)
            }
            if showsRules {
                Text(ruleBlock)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
            }
        }
    }

    private var ruleBlock: String { AgentRuleFile.block(helperPath: setup.helperPath) }

    private func writeProjectRules() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.message = L("Choose a project folder to write AGENTS.md", "选择要写入 AGENTS.md 的项目文件夹")
        panel.prompt = L("Write", "写入")
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        do {
            try AgentRuleFile.write(ruleBlock, to: folder.appendingPathComponent("AGENTS.md"))
            ToastHUDController.shared.show(
                message: L("Wrote to \(folder.lastPathComponent)/AGENTS.md", "已写入 \(folder.lastPathComponent)/AGENTS.md"),
                symbol: "checkmark.circle.fill",
                duration: 2.8
            )
        } catch {
            ToastHUDController.shared.show(message: error.localizedDescription, symbol: "exclamationmark.triangle", duration: 5)
        }
    }

    private func copy(_ text: String, message: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        ToastHUDController.shared.show(message: message, symbol: "checkmark.circle.fill")
    }

    // MARK: Recent Calls

    private var recentCalls: some View {
        PopSettingsGroup(
            L("Recent Calls", "最近调用"),
            subtitle: L("Caller names are self-reported for reference only. Cleared when PopAllInOne quits.", "名称由调用方自己填写，仅供参考。退出应用后清空。")
        ) {
            let entries = Array(service.log.prefix(20))
            if entries.isEmpty {
                PopSettingsRow(L("No calls yet", "还没有调用"), showDivider: false) { EmptyView() }
            }
            ForEach(entries) { entry in
                PopSettingsRow(
                    "\(entry.client) · \(AgentTool.named(entry.tool)?.title ?? L("Unknown Tool", "未知工具"))",
                    subtitle: entry.detail.isEmpty ? nil : entry.detail,
                    showDivider: entry.id != entries.last?.id
                ) {
                    HStack(spacing: 8) {
                        if entry.isError { PopStatusPill(L("Incomplete", "未完成")) }
                        Text(entry.date, style: .time)
                            .font(.system(size: 11))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}
