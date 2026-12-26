using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;

namespace PopAllInOne.App;

/// Parts that two pages show: who answers, what is asked, and where notes go. The page of the bar has them under the row of the action, the page of the services has them on their own.
internal abstract partial class SettingsView
{
    private bool showsPrompts;
    private string? openPrompt;

    /// One line of a small list: picture, name, a detail, and what can be done at the end.
    protected static FrameworkElement Line(ActionIcon icon, string title, string? detail = null, bool isDefault = false, bool isDim = false, params UIElement?[] atEnd)
    {
        var name = Ui.Row(8, Menu.Badge(icon, 14).Ink(isDim ? Theme.Muted : Theme.Secondary), Ui.Label(title, 13, isDim ? Theme.Muted : null, false, false), isDefault ? Mark(L("Default", "默认")) : null);
        var line = Ui.Spread(8, new DockPanel { Children = { name, Ui.Label(detail ?? "", 11, Theme.Muted, false, false).Pad(8, 0, 0, 0) } }, atEnd);
        (line.MinHeight, line.Margin) = (30, new(0, 1, 0, 1));
        return line;
    }

    /// A word about the thing it stands beside.
    protected static Border Mark(string text, string color = Theme.AccentText) => Ui.Box(Ui.Label(text, 11, color, false, false), Theme.Hover, 5, new(6, 1, 6, 2)).With(b => b.VerticalAlignment = VerticalAlignment.Center);

    protected static FrameworkElement Caption(string text) => Ui.Label(text, 11, Theme.Muted, true).Pad(0, 8, 0, 2);

    private static DockPanel Setting(string title, string? detail, FrameworkElement control) =>
        Ui.Spread(10, Ui.Row(10, Ui.Label(title, 13, null, false, false), detail is null ? null : Ui.Label(detail, 11, Theme.Muted, false, false)), control);

    private FrameworkElement Footer(string note, string link, ServicePage page) =>
        Ui.Spread(8, Ui.Label(note, 11, Theme.Muted), Small(link, () => App.OpenSettings(SettingsPage.Services, page), "Link"));

    // MARK: AI

    protected List<AiChannel> Channels => AiChannels.All(Now, App.Plugins.Usable);

    /// Without the model, which is beside it in every list.
    protected static string NameOf(AiChannel channel) => channel.Api?.DisplayName ?? channel.Title;
    protected string DefaultAiName => Channels.Default(Now) is { } channel ? NameOf(channel) : L("Not Set", "未设置");

    /// Everything that decides who can answer. Not what is typed in the fields.
    protected string ChannelKey => string.Join("|", Channels.Select(c => c.Id + c.Title)) + Channels.Default(Now)?.Id;

    protected FrameworkElement DefaultAi(double width = 230) => Live(() => ChannelKey, () => Channels is { Count: > 0 } all
        ? ChoiceFor(L("Default AI", "默认 AI"), all.Select(c => (c.Id, NameOf(c))), _ => Channels.Default(Now)?.Id ?? "", (s, id) => { if (Channels.Find(c => c.Id == id) is { } channel) s.SetDefault(channel); }, width)
        : Mark(L("No services available yet", "还没有可用的服务"), Theme.Warning));

    /// Below the row of the AI button.
    protected FrameworkElement AiEditor() => Ui.Column(10,
        Setting(L("Sent To", "默认发送到"), null, DefaultAi()),
        Ui.Segments([(false, L("Available Services", "可用服务")), (true, L("Prompts", "提示词"))], showsPrompts, v => { showsPrompts = v; Refresh(); }).With(s => s.HorizontalAlignment = HorizontalAlignment.Left),
        Live(() => showsPrompts, () => showsPrompts
            ? Ui.Column(6, Prompts(), Footer(L("{{input}} is the selected content, {{language}} your language", "{{input}} 代表选中的内容，{{language}} 代表你的语言"), L("More AI Settings…", "更多 AI 设置…"), ServicePage.Ai))
            : Ui.Column(6, AiServices(), Footer(L("What is on here is in the menu of the AI button", "打开的服务出现在 AI 按钮的悬停菜单里"), L("Add Services or Keys…", "添加服务或密钥…"), ServicePage.Ai))));

    private FrameworkElement AiServices() => Live(() => ChannelKey + string.Join("|", Now.CliConfigs.Select(c => c.Id + c.Name + c.IsEnabled)) + string.Join("|", Now.ApiProviders.Select(a => a.Id + a.Name + a.Model)) + string.Join("|", Now.DisabledDesktopAIAppIDs ?? ["-"]), () =>
    {
        var (list, ready, chosen) = (new StackPanel(), Channels.Select(c => c.Id).ToHashSet(), Channels.Default(Now)?.Id);
        if (Now.CliConfigs.Count > 0) list.Children.Add(Caption(L("Command Line Tools", "命令行")));
        foreach (var cli in Now.CliConfigs)
        {
            var id = AiChannel.IdOf(cli);
            list.Children.Add(Line("terminal", cli.Name, cli.ExecutableNameOrPath, id == chosen, !cli.IsEnabled, cli.IsEnabled && !ready.Contains(id) ? Mark(L("Not Found", "未检测到"), Theme.Secondary) : null, CliSwitch(cli)));
        }
        if (Now.ApiProviders.Count > 0) list.Children.Add(Caption("API"));
        foreach (var api in Now.ApiProviders)
        {
            var (id, isReady) = (AiChannel.IdOf(api), ready.Contains(AiChannel.IdOf(api)));
            list.Children.Add(Line("bolt.horizontal.circle", api.DisplayName, api.Model, id == chosen, !isReady, isReady ? Mark(L("Ready", "已就绪"), Theme.Good) : Mark(L("Needs Setup", "待配置"), Theme.Secondary).Tip(api.Problem ?? "")));
        }
        var plugins = App.Plugins.Usable.Where(p => p.ProvidesAI).ToList();
        if (plugins.Count > 0) list.Children.Add(Caption(L("Plugins", "插件")));
        foreach (var plugin in plugins) list.Children.Add(Line(plugin.Icon, plugin.Name, null, AiChannel.IdOf(plugin) == chosen));
        list.Children.Add(Caption(L("Desktop Apps", "桌面客户端")));
        foreach (var app in AiChannels.Apps(Now))
        {
            var isOwn = Now.CustomDesktopAITargets.Any(c => c.Id == app.Id);
            var isOn = isOwn || Now.DisabledDesktopAIAppIDs?.Contains(app.Id) != true;
            list.Children.Add(Line("arrow-up-right", app.Name, app.IsInstalled ? null : L("Web", "网页"), AiChannel.IdOf(app) == chosen, !isOn,
                isOwn ? Mark(L("Custom", "自定义"), Theme.Secondary) : AppSwitch(app)));
        }
        return list;
    });

    protected System.Windows.Controls.Primitives.ToggleButton AppSwitch(DesktopAiApp app) => SwitchFor(app.Name, s => s.DisabledDesktopAIAppIDs?.Contains(app.Id) != true,
        (s, isOn) => s.DisabledDesktopAIAppIDs = [.. (s.DisabledDesktopAIAppIDs ?? []).Where(i => i != app.Id), .. isOn ? Array.Empty<string>() : [app.Id]]);

    protected System.Windows.Controls.Primitives.ToggleButton CliSwitch(CliTool cli)
    {
        System.Windows.Controls.Primitives.ToggleButton control = null!;
        control = Ui.Switch(cli.Name, cli.IsEnabled, isOn =>
        {
            // A command of the user's own, or one that came with a backup: nothing says what it does but itself.
            if (isOn && cli.Kind == CliKind.Custom && !ConfirmProgram(cli)) { control.IsChecked = false; return; }
            EditCli(cli.Id, c => c with { IsEnabled = isOn });
        });
        Always(() => control.IsChecked = Now.CliConfigs.FirstOrDefault(c => c.Id == cli.Id)?.IsEnabled == true);
        return control;
    }

    protected void EditCli(string id, Func<CliTool, CliTool> edit) => Set(s => s.CliConfigs = [.. s.CliConfigs.Select(c => c.Id == id ? edit(c) : c)]);

    protected bool ConfirmProgram(CliTool cli) => Parts.Confirm(Window.GetWindow(this), L($"Let PopAllInOne run “{cli.Name}”?", $"允许 PopAllInOne 运行「{cli.Name}」？"),
        L("This command runs with your rights whenever you pick it, and gets the selected text:", "每次选用它时，都会以你的权限运行下面的命令，并把选中的内容交给它：") + "\n\n" + cli.ExecutableNameOrPath + "\n" + cli.CustomCommandTemplate, L("Allow", "允许"));

    // MARK: Prompts

    protected FrameworkElement Prompts() => Live(() => openPrompt + string.Join("|", Now.PromptActions.Select(p => p.Id)), () =>
    {
        var list = new StackPanel();
        foreach (var (title, items) in PromptEdits.Groups)
        {
            list.Children.Add(Caption(title));
            foreach (var (prompt, when) in items) AddPrompt(list, prompt.Id, when);
        }
        list.Children.Add(Caption(L("Your Own · They are also in the list of actions", "自定义 · 也会出现在动作列表里")));
        foreach (var own in Now.PromptActions.Where(p => !PromptAction.IsShipped(p.Id))) AddPrompt(list, own.Id, null);
        list.Children.Add(Small(L("New Prompt", "新建提示词"), () => { Set(s => openPrompt = PromptEdits.Add(s)); Refresh(); }, "Link", "plus").With(b => b.HorizontalAlignment = HorizontalAlignment.Left));
        return list;
    });

    private PromptAction? PromptOf(string id) => PromptAction.Find(id, Now.PromptActions, Now.AiPromptOverrides);

    private void AddPrompt(StackPanel list, string id, string? when)
    {
        if (PromptOf(id) is not { } prompt) return;
        var (isOpen, edited) = (openPrompt == id, Mark(L("Modified", "已修改")));
        Always(() => edited.ShowIf(PromptEdits.IsEdited(Now, id) == true));
        var line = Ui.Button(Line(prompt.SymbolName, prompt.DisplayTitle, when, false, false, edited, Ui.Icon(isOpen ? "chevron-up" : "chevron-down", 12, Theme.Muted)), () => { openPrompt = isOpen ? null : id; Refresh(); }, "Quiet", prompt.DisplayTitle);
        (line.HorizontalContentAlignment, line.Padding, line.Margin) = (HorizontalAlignment.Stretch, new(6, 0, 6, 0), new(-6, 0, -6, 0));
        AutomationProperties.SetHelpText(line, isOpen ? L("Closes the prompt", "收起提示词") : L("Opens the prompt to edit it", "编辑提示词"));
        list.Children.Add(line);
        if (!isOpen) return;
        var text = FieldFor(L("Prompt Template", "提示词"), "{{input}}", _ => PromptOf(id)?.PromptTemplate ?? "", (s, v) => PromptEdits.SetText(s, id, v), 10);
        text.Box.FontSize = 12;
        var isOwn = PromptEdits.IsEdited(Now, id) is null;
        var way = isOwn ? Small(L("Delete", "删除"), () => { openPrompt = null; Set(s => s.PromptActions = [.. s.PromptActions.Where(p => p.Id != id)]); Refresh(); }, "Link").Ink(Theme.Bad)
            : Small(L("Reset to Default", "恢复默认"), () => { Set(s => PromptEdits.Restore(s, id)); text.Text = PromptOf(id)!.PromptTemplate; }, "Link").With(b => Always(() => b.ShowIf(PromptEdits.IsEdited(Now, id) == true)));
        list.Children.Add(Ui.Column(8, isOwn ? FieldFor(L("Name", "名称"), L("Name", "名称"), s => s.PromptActions.FirstOrDefault(p => p.Id == id)?.Title ?? "", (s, v) => PromptEdits.SetTitle(s, id, v)) : null, text,
            way.With(b => b.HorizontalAlignment = HorizontalAlignment.Right)).Pad(22, 4, 0, 8));
    }

    // MARK: Notes

    /// Below the row of Save to Notes.
    protected FrameworkElement NoteEditor() => Ui.Column(10,
        Setting(L("Default Note App", "默认收藏到"), null, DefaultNotes()),
        Live(() => NoteKey, () =>
        {
            var list = new StackPanel { Children = { Caption(L("Enabled Note Apps · Rest on Save to Notes to pick another", "启用的笔记工具 · 悬停在「收藏」上可临时换用")) } };
            foreach (var note in Now.NoteTargets.Where(n => !n.IsForMacOnly))
            {
                var (label, isReady) = Notes.Readiness(note);
                list.Children.Add(Line(note.Icon, note.DisplayName, null, note.Id == Now.ActiveNote.Id, !note.IsEnabled, isReady ? null : Mark(label, Theme.Warning), NoteSwitch(note)));
            }
            return list;
        }),
        Setting(L("Include Where It Is From", "附带来源"), L("Title and link of the web page, the app and the time", "网页标题与链接、应用和时间"), SwitchFor(L("Include Where It Is From", "附带来源"), s => s.IncludeSourceMetadataInNotes, (s, v) => s.IncludeSourceMetadataInNotes = v)),
        Footer(L("A passage is saved as it is. A link on its own saves the whole article behind it.", "选中段落存原文；单独选中一个网址时存整页正文"), L("Note App Settings…", "笔记工具设置…"), ServicePage.Notes));

    protected string NoteKey => string.Join("|", Now.NoteTargets.Select(n => $"{n.Id}{n.Name}{n.IsEnabled}{Notes.Readiness(n)}")) + Now.ActiveNote.Id;

    protected FrameworkElement DefaultNotes(double width = 230) => Live(() => NoteKey, () =>
        ChoiceFor(L("Default Note App", "默认收藏到"), Now.EnabledNotes.Select(n => (n.Id, n.DisplayName)), s => s.ActiveNote.Id, (s, id) => s.ActiveNoteTargetID = id, width));

    protected System.Windows.Controls.Primitives.ToggleButton NoteSwitch(NoteTarget note)
    {
        var control = SwitchFor(note.DisplayName, s => s.NoteTargets.FirstOrDefault(n => n.Id == note.Id)?.IsEnabled == true, (s, isOn) => s.NoteTargets = [.. s.NoteTargets.Select(n => n.Id == note.Id ? n with { IsEnabled = isOn } : n)]);
        Always(() => control.IsEnabled = !(control.IsChecked == true && Now.NoteTargets.Count(n => n.IsEnabled && !n.IsForMacOnly) == 1)); // one has to be there
        return control;
    }
}
