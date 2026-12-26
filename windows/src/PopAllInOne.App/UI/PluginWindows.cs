using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Documents;
using System.Windows.Input;
using System.Windows.Media;
using Microsoft.Win32;

namespace PopAllInOne.App;

/// Shows what a plugin does and all of its source before it is installed. Every way to install one ends here.
internal sealed class PluginReviewWindow : FramedWindow
{
    private readonly PluginReviews reviews;
    private readonly PluginReviews.Review review;

    /// `edit`: opens the source where it can be tried and changed.
    public PluginReviewWindow(PluginReviews reviews, Action<string>? edit)
    {
        (this.reviews, review) = (reviews, reviews.Current!);
        var (plugin, isUpdate) = (review.Plugin, review.Installed is not null);
        (Title, Width, Height, MinWidth, MinHeight, WindowStartupLocation) = (isUpdate ? L("Update Plugin", "更新插件") : L("Install Plugin", "安装插件"), 600, 720, 460, 420, WindowStartupLocation.CenterScreen);

        var version = plugin.Version is not { } now ? null : review.Installed?.Version is { } old && old != now ? $"v{old} → v{now}" : "v" + now.TrimStart('v');
        var origin = Ui.Label(string.Join(" · ", new[] { plugin.Author is { } author ? L($"By {author}", $"作者 {author}") : null, version, L($"From {review.Origin.Badge}", $"来源：{review.Origin.Badge}") }.OfType<string>()), 12, Theme.Secondary, false, false);
        var home = plugin.Homepage is { } page && Uri.TryCreate(page, UriKind.Absolute, out var link) && link.Scheme is "http" or "https" ? Ui.Button(L("Homepage", "项目主页"), () => Shell.Open(link!.AbsoluteUri), "Link").Tip(link!.AbsoluteUri) : null;
        var head = Ui.Spread(0, Ui.Column(4,
            Ui.Row(8, Ui.Label(isUpdate ? L($"Update \"{plugin.Name}\"", $"更新「{plugin.Name}」") : L($"Install \"{plugin.Name}\"", $"安装「{plugin.Name}」"), 17, null, true, false).With(l => l.MaxWidth = 340),
                Parts.Pill(plugin.IsReviewed ? L("Officially Reviewed", "官方已审核") : L("Unverified", "未经官方审核"), plugin.IsReviewed ? Theme.Good : Theme.Muted)),
            Ui.Row(6, origin, home)).Pad(12, 0, 0, 0));
        head.Children.Insert(0, PluginParts.Face(plugin.Icon, 42).With(f => DockPanel.SetDock(f, Dock.Left)));

        var does = Ui.Column(8, Ui.Label(L("What It Does", "它会做什么"), 12, Theme.Secondary, true));
        if (plugin.Obstacle is { } reason) does.Put(PluginParts.Banner("triangle-alert",
            L("This plugin will be inactive on Windows. ", "该插件在 Windows 上无法启用。") + reason), 8);
        foreach (var line in plugin.Capabilities) does.Put(PluginParts.Does(line, plugin.Action, review.IsNews(line)), 8);
        var all = Ui.Column(14, Ui.Box(does, Theme.Card, 10, new(12), Theme.Hairline));
        if (!plugin.IsReviewed && plugin.Cautions.Count > 0) all.Put(PluginParts.Banner("triangle-alert", L("Points to review in this plugin:", "代码里有需要留意的地方：") + string.Concat(plugin.Cautions.Select(c => "\n• " + c))), 14);
        if (review.ReplacingNote is { } note) all.Put(PluginParts.Banner("replace", note), 14);

        var source = PluginParts.Source(plugin.RawSource, review.NewLines);
        var top = Ui.Box(Ui.Spread(8, Ui.Label(L("Source Code", "完整代码"), 12, Theme.Secondary, true), Ui.Label("ID: " + plugin.Id, 11, Theme.Muted, false, false).With(l => l.FontFamily = Ui.Mono), Parts.Copy(() => plugin.RawSource, null, L("Copy", "复制"))), Theme.Hover, 0, new(12, 4, 6, 4));
        all.Put(Ui.Box(Ui.Column(0, top, source), Theme.Card, 10, default, Theme.Hairline).With(b => b.ClipToBounds = true), 14);

        var install = Ui.Button(isUpdate ? L("Update", "更新") : L("Install", "安装"), Install, "Main");
        // A script needs a deliberate click: a stray Enter must not install code.
        install.IsDefault = !plugin.IsScript;
        var foot = Ui.Spread(10, new Border { Child = edit is null || review.Origin is PluginOrigin.Workshop ? null : Ui.Button(Ui.Row(5, Ui.Icon("sliders", 13), Ui.Label(L("Test or Edit First", "先测试或修改"), 12, null, false, false)), () => { var text = plugin.RawSource; reviews.Decline(); edit(text); }, "Link", L("Test or Edit First", "先测试或修改")).With(b => b.HorizontalAlignment = HorizontalAlignment.Left) },
            Ui.Button(L("Cancel", "取消"), reviews.Decline).With(b => b.IsCancel = true), install);
        CheckBox? keeps = null;
        if (review.AsksAboutUserData)
        {
            keeps = new() { IsChecked = review.KeepsUserData, Content = Ui.Label(L("Keep my options, keys and its saved data for this version. Otherwise they are deleted.", "新版本继续使用我填写的选项、密钥和已保存的数据，不勾选则删除"), 12) };
            keeps.Click += (_, _) => review.KeepsUserData = keeps.IsChecked == true;
            keeps.Tip(L("Turn this off if someone else made the new version", "如果新版本出自其他作者，请不要勾选"));
        }

        var body = new DockPanel { Margin = new(22, 18, 22, 18) };
        var bottom = Ui.Column(12, keeps, foot).Pad(0, 14, 0, 0);
        DockPanel.SetDock(bottom, Dock.Bottom);
        DockPanel.SetDock(head, Dock.Top);
        body.Children.Add(bottom);
        body.Children.Add(head);
        // One scroll area for all of it: however much there is to say, the buttons stay in view.
        body.Children.Add(Ui.Scroll(all).Pad(0, 14, -10, 0).With(s => s.Padding = new(0, 0, 10, 0)));
        Content = body;
        // Closing it is a no, and the next one comes.
        Closed += (_, _) => { if (reviews.Current == review) reviews.Decline(); };
    }

    private void Install()
    {
        IsEnabled = false; // once is enough
        Ui.Go(reviews.Install);
    }
}

/// What the windows about plugins have in common.
internal static class PluginParts
{
    public static Border Face(ActionIcon icon, double side) =>
        Ui.Box(Menu.Badge(icon, side * 0.48).With(i => i.HorizontalAlignment = HorizontalAlignment.Center), Theme.Elevated, side < 36 ? 6 : 10, default, Theme.Hairline).With(b => (b.Width, b.Height, b.VerticalAlignment) = (side, side, VerticalAlignment.Center));

    public static FrameworkElement Does(Plugin.Line line, PluginAction action, bool isNew = false)
    {
        var icon = Ui.Icon(line.Icon, 14, line.Risky ? Theme.Warning : Theme.Secondary).With(i => (i.VerticalAlignment, i.Margin) = (VerticalAlignment.Top, new(0, 2, 8, 0)));
        DockPanel.SetDock(icon, Dock.Left);
        return Ui.Spread(8, Ui.Label(line.Description(action), 13), isNew ? Parts.Pill(L("New", "新增"), Theme.Warning) : null).With(d => d.Children.Insert(0, icon));
    }

    public static Border Banner(string icon, string text)
    {
        var sign = Ui.Icon(icon, 14, Theme.Warning).With(i => (i.VerticalAlignment, i.Margin) = (VerticalAlignment.Top, new(0, 1, 8, 0)));
        DockPanel.SetDock(sign, Dock.Left);
        return Ui.Box(new DockPanel { Children = { sign, Ui.Label(text, 12) } }, Theme.Elevated, 10, new(10), Theme.Hairline);
    }

    /// The whole source, to select and copy. Lines in `marked` stand out.
    public static RichTextBox Source(string text, IReadOnlySet<int>? marked = null)
    {
        var paper = new FlowDocument { FontFamily = Ui.Mono, FontSize = 12, PagePadding = new(12, 8, 12, 8) };
        // Lines that are alike are one paragraph, because every paragraph costs.
        var lines = TextTransformations.Lines(text.TrimEnd());
        for (var i = 0; i < lines.Length;)
        {
            var (from, isMarked) = (i, marked?.Contains(i) == true);
            while (i < lines.Length && (marked?.Contains(i) == true) == isMarked) i++;
            var part = new Paragraph(new Run(string.Join('\n', lines[from..i]))) { Margin = default, LineHeight = 18 };
            if (isMarked)
            {
                part.Background = new SolidColorBrush(Color.FromArgb(56, 60, 180, 90));
                AutomationProperties.SetName(part, L("New or changed", "新增或改动"));
            }
            paper.Blocks.Add(part);
        }
        var box = new RichTextBox { Style = (Style)Application.Current.FindResource("Bare"), Document = paper, IsReadOnly = true, IsDocumentEnabled = false };
        AutomationProperties.SetName(box, L("Source Code", "完整代码"));
        // The wheel belongs to the page around it, which scrolls all of it.
        box.PreviewMouseWheel += (_, e) =>
        {
            e.Handled = true;
            (VisualTreeHelper.GetParent(box) as UIElement)?.RaiseEvent(new MouseWheelEventArgs(e.MouseDevice, e.Timestamp, e.Delta) { RoutedEvent = UIElement.MouseWheelEvent });
        };
        return box;
    }

    /// Asks for `.paio` files.
    public static string[] Choose(Window? owner)
    {
        var dialog = new OpenFileDialog { Multiselect = true, Filter = L("PopAllInOne plugin", "PopAllInOne 插件") + "|*.paio" };
        return (owner is null ? dialog.ShowDialog() : dialog.ShowDialog(owner)) == true ? dialog.FileNames : [];
    }
}

/// Asks for what a plugin needs to know: from its row in the settings, before a test, or when something required is still missing.
internal sealed class PluginOptionsWindow : FramedWindow
{
    private readonly Plugin plugin;
    private readonly Dictionary<string, string> values;
    private readonly Button save;

    /// `keep` stores the values. An error in it is shown, and the window stays.
    public PluginOptionsWindow(Plugin plugin, IReadOnlyDictionary<string, string> now, Action<IReadOnlyDictionary<string, string>> keep, Action? saved = null)
    {
        (this.plugin, values) = (plugin, new(now));
        (Title, Width, SizeToContent, ResizeMode, WindowStartupLocation) = (L($"Options for {plugin.Name}", $"「{plugin.Name}」的选项"), 440, SizeToContent.Height, ResizeMode.NoResize, WindowStartupLocation.CenterScreen);
        var head = Ui.Row(10, PluginParts.Face(plugin.Icon, 32), Ui.Label(Title, 15, null, true, false).With(l => l.MaxWidth = 320));
        var list = Ui.Column(12);
        FrameworkElement? first = null;
        save = Ui.Button(L("Save", "保存"), () =>
        {
            try { keep(values.ToDictionary(v => v.Key, v => v.Value.Trim())); }
            catch (Exception e) when (e is PopException or IOException or UnauthorizedAccessException) { Toast.Warn(L($"Failed to save: {e.Message}", $"保存失败：{e.Message}")); return; }
            Close();
            saved?.Invoke();
        }, "Main").With(b => b.IsDefault = true);
        foreach (var option in plugin.Options)
        {
            var (field, focus) = Entry(option);
            first ??= values.GetValueOrDefault(option.Key, "").Length == 0 ? focus : null;
            list.Put(Ui.Column(5, Ui.Label(option.IsOptional ? L($"{option.Label} (optional)", $"{option.Label}（选填）") : option.Label, 12, null, true), field,
                option.Kind != PluginInputKind.Secret ? null : Ui.Label(L("Stored on this PC, encrypted for your Windows account. The plugin's script can read it.", "加密保存在这台电脑的 Windows 账户中，插件的脚本可以读取。"), 11, Theme.Muted)), 12);
        }
        Content = Ui.Column(16, head, list, Ui.Spread(10, new Border(), Ui.Button(L("Cancel", "取消"), Close).With(b => b.IsCancel = true), save)).Pad(22, 18, 22, 20);
        ContentRendered += (_, _) => first?.Focus();
        Check();
    }

    private void Set(string key, string value) { values[key] = value; Check(); }
    private void Check() => save.IsEnabled = plugin.Options.All(o => !o.IsRequired || values.GetValueOrDefault(o.Key, "").Trim().Length > 0);

    private (FrameworkElement, FrameworkElement) Entry(PluginInput option)
    {
        var now = values.GetValueOrDefault(option.Key, "");
        switch (option.Kind)
        {
            case PluginInputKind.Choice:
                var choice = Parts.Choice(option.Label, option.Choices.Select(c => (c.Value, c.Label)), now, value => Set(option.Key, value));
                return (choice, choice);
            case PluginInputKind.Secret:
                var secret = Parts.Secret(option.Label, now, value => Set(option.Key, value));
                return (secret, secret);
            default:
                var field = new Field(option.DefaultValue, now, value => Set(option.Key, value));
                AutomationProperties.SetName(field.Box, option.Label);
                return (field, field.Box);
        }
    }
}
