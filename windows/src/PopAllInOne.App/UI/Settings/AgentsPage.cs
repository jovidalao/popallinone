using Microsoft.Win32;
using System.Windows;
using System.Windows.Controls;

namespace PopAllInOne.App;

internal sealed class AgentsPage : SettingsView, IDisposable
{
    private readonly AgentSetup setup = AgentSetup.OfUser;
    private bool showsRules;
    private readonly System.Windows.Threading.DispatcherTimer timer = new() { Interval = TimeSpan.FromSeconds(10) };

    public AgentsPage(Coordinator app) : base(app)
    {
        Header(L("AI Agents", "AI 助手接入"), L("Choose what local coding assistants can request through popagent. No network port is opened.", "选择本机编程助手可通过 popagent 请求的内容。不会开放网络端口。"));
        SwitchRow(Group(), L("Allow Local AI Agents to Connect", "允许本机 AI 助手接入"), L("Applies to every program running as you. Client names are unverified.", "对本账户下的所有程序生效。请求方名称未经验证。"), "bot", s => s.AgentAccessEnabled, (s, on) => s.AgentAccessEnabled = on);
        var rights = Group(L("Access", "允许访问"));
        rights.Children.Add(Live(() => app.Agents.HistoryAllowedUntil is { } until && until > DateTime.Now ? until : (DateTime?)null, () =>
            app.Agents.HistoryAllowedUntil is { } until && until > DateTime.Now
                ? Ui.Column(0, Row(L($"Sharing history until {until:t}", $"历史记录共享至 {until:t}"), null, "clock", Small(L("Stop Now", "立即停止"), app.Agents.StopSharingHistory)), Ui.Line().With(l => l.Margin = new(16, 0, 0, 0))) : null));
        var firstCap = true;
        foreach (var cap in Enum.GetValues<AgentCapability>())
        {
            var note = cap switch
            {
                AgentCapability.RequestCapture => L("You draw the region and decide whether to send it.", "由你框选范围并确认发送。"),
                AgentCapability.Plugins => L("Every save and deletion needs your approval.", "每次保存和删除都需你确认。"),
                _ => L("Requires your consent for one hour at a time.", "需你在弹窗中授权，每次有效一小时。")
            };
            Add(rights, Row(cap.Title(), note, null, SwitchFor(cap.Title(), s => s.AgentCapabilities.Contains(cap.Raw()), (s, on) =>
                s.AgentCapabilities = on ? [.. s.AgentCapabilities.Append(cap.Raw()).Distinct()] : [.. s.AgentCapabilities.Where(x => x != cap.Raw())])), hasLine: !firstCap);
            firstCap = false;
        }
        SwitchRow(rights, L("Only Pinned History", "仅限置顶记录"), null, "pin", s => s.AgentStarredOnly, (s, on) => s.AgentStarredOnly = on);
        Always(() => rights.IsEnabled = Now.AgentAccessEnabled);

        var connect = Group(L("Connect AI Coding Agents", "接入编程助手"));
        Add(connect, Live(() => setup.IsInstalled, () =>
        {
            var installed = setup.IsInstalled;
            return Row("Agent Skill", L("For compatible assistants, including Codex and Claude Code.", "供 Codex、Claude Code 等支持技能的助手使用。"), "terminal",
                Small(installed ? L("Remove", "移除") : L("Install", "安装"), () =>
                {
                    try
                    {
                        if (installed) { setup.Remove(); Toast.Show(L("Removed Agent Skill", "已移除 Agent Skill")); }
                        else { setup.Install(); Toast.Show(L("Installed Agent Skill", "已安装 Agent Skill")); }
                    }
                    catch (Exception e) when (e is PopException or IOException or UnauthorizedAccessException) { Toast.Warn(e.Message, 4); }
                    Refresh();
                }));
        }));
        Add(connect, Row("MCP", L("Paste the configuration into an MCP client.", "将配置粘贴到支持 MCP 的客户端。"), null, Parts.Copy(() => setup.McpConfig, L("Copy MCP Config", "复制 MCP 配置"))));
        Add(connect, Row("AGENTS.md", null, null, Small(L("Preview", "预览"), () => { showsRules = !showsRules; Refresh(); }, "Link"),
            Parts.Copy(() => AgentRuleFile.Block(setup.Helper), L("Copy", "复制")), Small(L("Choose Project…", "选择项目…"), Project)));
        Add(connect, Live(() => showsRules, () => !showsRules ? null : Parts.Selectable(AgentRuleFile.Block(setup.Helper), 12, Theme.Secondary).Pad(16, 8, 16, 16)), false);
        var recent = Group(L("Recent Requests", "最近请求"));
        recent.Children.Add(Live(() => app.Agents.Log.FirstOrDefault(), () =>
        {
            var log = app.Agents.Log.Take(20).ToList();
            if (log.Count == 0) return Note(L("No requests this session.", "本次运行还没有请求。"));
            var list = new StackPanel();
            foreach (var item in log)
                Add(list, Row($"{item.Tool} · {item.Client}", item.Detail, item.IsError ? "triangle-alert" : "check", Ui.Label(item.Date.ToString("T"), 12, Theme.Secondary)));
            return list;
        }));
        app.Agents.Changed += Changed;
        timer.Tick += (_, _) => Refresh();
        timer.Start();
    }

    private void Project()
    {
        var folder = new OpenFolderDialog { Title = L("Choose Project Folder", "选择项目文件夹") };
        if (folder.ShowDialog(Window.GetWindow(this)) != true) return;
        var path = System.IO.Path.Combine(folder.FolderName, "AGENTS.md");
        if (Parts.Confirm(Window.GetWindow(this), L("Add or update PopAllInOne instructions?", "添加或更新 PopAllInOne 使用说明？"), path, L("Write", "写入")))
        {
            try
            {
                AgentRuleFile.Write(AgentRuleFile.Block(setup.Helper), path);
                Toast.Show(L("Updated AGENTS.md", "已更新 AGENTS.md"));
            }
            catch (Exception e) when (e is PopException or IOException or UnauthorizedAccessException) { Toast.Warn(e.Message, 4); }
        }
    }

    private void Changed() => Dispatcher.BeginInvoke(Refresh);
    public void Dispose() { timer.Stop(); App.Agents.Changed -= Changed; }
}
