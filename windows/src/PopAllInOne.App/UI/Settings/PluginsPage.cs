using Microsoft.Win32;
using System.Windows;
using System.Windows.Controls;

namespace PopAllInOne.App;

/// The editor holds source, never the options or credentials of installed plugins.
internal sealed class PluginsPage : SettingsView, IDisposable
{
    private readonly Border workshop = new();
    private readonly Field source = new(L("Paste a .paio file or the answer from your AI", "粘贴 .paio 文件内容或 AI 的回复"), lines: 14, isMono: true);
    private readonly Field sample = new(L("Sample selection", "测试选区"), L("Hello world", "你好，世界"), lines: 3);
    private readonly TextBox report = Parts.Selectable("", 12, Theme.Secondary);
    private readonly CancellationTokenSource leaving = new();
    private FrameworkElement? editor;
    private bool testing;
    private string? original;
    private PluginDirectory.Listing? listing;

    public PluginsPage(Coordinator app, string? draft) : base(app)
    {
        Header(L("Plugins", "插件"), L("Drop a .paio file here or open its source. Review the full code before installing.", "拖入 .paio 文件或打开源码，安装前会显示完整代码供你审核。"));
        var start = Group();
        Add(start, Row(L("Install Plugins", "安装插件"), null, "puzzle",
            Small(L("Open File…", "打开文件…"), Open), Small(L("Browse Directory", "浏览插件商店"), () => Shell.Open(PluginDirectory.Page), "Main")));
        Add(start, Row(L("Create or Edit", "编写或修改"), null, "code",
            Parts.Copy(() => PluginGuide.Instructions(), L("Copy AI Instructions", "复制给 AI 的说明")),
            Small(L("Source Code", "源码"), () => { if (workshop.Child is null) Edit(source.Text, original); else workshop.Child = null; })));
        Children.Add(workshop);
        var installed = Group(L("Installed", "已安装"), end: Ui.Row(14, Small(L("Reload", "重新载入"), () => Ui.Go(App.Plugins.Load), "Link"),
            Small(L("Check for Updates", "检查更新"), () => Ui.Go(CheckUpdates), "Link")));
        installed.Children.Add(Live(() => (app.Plugins.All, app.Plugins.Unreadable, listing), Installed));
        LinkRow(Group(), L("Plugin Guide", "插件开发指南"), L("On Windows, use JavaScript for isolated text processing. Shell and AppleScript require macOS.", "Windows 上可用 JavaScript 隔离处理文字。Shell 和 AppleScript 仅在 Mac 上可用。"), "book-open", PluginDirectory.GuidePage);
        AllowDrop = true;
        PreviewDragOver += (_, e) =>
        {
            if (e.Data.GetDataPresent(DataFormats.FileDrop)) { e.Effects = DragDropEffects.Copy; e.Handled = true; }
        };
        PreviewDrop += (_, e) =>
        {
            if (e.Data.GetData(DataFormats.FileDrop) is not string[] files) return;
            e.Handled = true;
            App.InstallFiles([.. files.Where(f => f.EndsWith(".paio", StringComparison.OrdinalIgnoreCase))]);
        };
        if (draft is not null) Edit(draft);
    }

    private void Open()
    {
        var file = new OpenFileDialog { Filter = "PopAllInOne (*.paio)|*.paio", Multiselect = true };
        if (file.ShowDialog(Window.GetWindow(this)) == true) App.InstallFiles(file.FileNames);
    }

    private async Task CheckUpdates()
    {
        listing = await PluginDirectory.List(leaving.Token);
        if (listing is null) Toast.Warn(L("Cannot reach the directory.", "无法连接插件商店。"));
        else if (!App.Plugins.All.Any(p => listing.NoticeFor(p) != default)) Toast.Show(L("Plugins are up to date.", "插件已是最新版本。"));
        Refresh();
    }

    private FrameworkElement Installed()
    {
        var rows = new StackPanel();
        foreach (var unread in App.Plugins.Unreadable)
            Add(rows, Row(unread.File, unread.Reason, "triangle-alert", unread.Plugin is { } candidate
                ? Small(L("Review…", "审核…"), () => App.Reviews.Add(candidate, new PluginOrigin.LocalFile(unread.File, false)))
                : Small(L("Show File", "显示文件"), () => Shell.Reveal(System.IO.Path.Combine(AppPaths.Plugins, unread.File)))));
        foreach (var plugin in App.Plugins.All)
        {
            var notice = listing?.NoticeFor(plugin);
            var detail = notice?.Removed ?? plugin.Obstacle?.ToString() ?? plugin.Summary;
            var on = SwitchFor(plugin.Name, s => !s.DisabledActionIDs.Contains(plugin.ActionId), (s, enabled) =>
                s.DisabledActionIDs = enabled ? [.. s.DisabledActionIDs.Where(id => id != plugin.ActionId)] : [.. s.DisabledActionIDs.Append(plugin.ActionId).Distinct()]);
            on.IsEnabled = plugin.Obstacle is null;
            var more = Ui.IconButton("more-horizontal", L($"Manage {plugin.Name}", $"管理{plugin.Name}"), () => Menu.OpenAtPointer([
                new(L("Edit Source", "编辑源码"), "code", () => Edit(plugin.RawSource, plugin.Id)),
                new(L("Export…", "导出…"), "download", () => Export(plugin)),
                new(L("Show File", "显示文件"), "folder", () => Shell.Reveal(PluginStore.FileOf(plugin.Id))),
                MenuEntry.Separator, new(L("Delete…", "删除…"), "trash", () => Ui.Go(async () =>
                {
                    if (Parts.Confirm(Window.GetWindow(this), L($"Delete “{plugin.Name}”?", $"删除「{plugin.Name}」？"), L("Options, saved keys and plugin data will also be deleted.", "同时删除该插件的选项、密钥和数据。"), L("Delete", "删除"))) await App.Plugins.Delete(plugin.Id);
                }))
            ], Window.GetWindow(this)));
            Add(rows, Row(plugin.Name, detail, plugin.IsReviewed ? "shield-check" : "puzzle",
                notice?.Update is { } version ? Small(L($"Update to {version}", $"更新至 {version}"), () => App.InstallFromDirectory(plugin.Id)) : null,
                plugin.Options.Count == 0 ? null : Small(L("Options…", "选项…"), () => App.EditOptions(plugin)), more, on));
        }
        if (rows.Children.Count == 0) rows.Children.Add(Note(L("No plugins installed.", "还没有安装插件。")));
        return rows;
    }

    private void Export(Plugin plugin)
    {
        var dialog = new SaveFileDialog { FileName = plugin.Id + ".paio", DefaultExt = ".paio", Filter = "PopAllInOne (*.paio)|*.paio" };
        if (dialog.ShowDialog(Window.GetWindow(this)) != true) return;
        try
        {
            CaptureFiles.WriteWhole(dialog.FileName, System.Text.Encoding.UTF8.GetBytes(plugin.RawSource));
            Toast.Show(L($"Exported \"{plugin.Name}\"", $"已导出「{plugin.Name}」"));
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { Toast.Warn(L($"Export failed: {e.Message}", $"导出失败：{e.Message}")); }
    }

    private void Edit(string text, string? id = null)
    {
        if (editor is null)
        {
            source.Box.MinHeight = 155;
            report.MaxHeight = 160;
            report.VerticalScrollBarVisibility = ScrollBarVisibility.Auto;
            System.Windows.Automation.AutomationProperties.SetName(report, L("Test Result", "测试结果"));
            editor = Ui.Box(Ui.Column(10,
                Ui.Spread(8, Ui.Label(L("Source Code", "源码"), 13, null, true),
                    Small(L("Paste", "粘贴"), () => source.Text = PluginGuide.SourceIn(App.Clipboard.Text ?? "")),
                    Parts.Copy(() => PluginGuide.Instructions(source.Text, report.Text), L("Copy for AI", "复制给 AI"))),
                source, sample, report,
                Ui.Spread(8, new Border(), Small(L("Test", "试跑"), () => Ui.Go(Test)), Small(L("Review & Save…", "审核并保存…"), () => Ui.Go(Review), "Main"))),
                Theme.Card, 10, new(14), Theme.Hairline).Pad(0, 12, 0, 0);
        }
        workshop.Child = editor;
        (source.Text, original, report.Text) = (text, id, "");
        Dispatcher.BeginInvoke(() => { source.Box.BringIntoView(); source.Box.Focus(); });
    }

    private async Task<Plugin?> Read()
    {
        var before = source.Text;
        var reading = await PluginReader.Source(PluginGuide.SourceIn(before), leaving.Token);
        if (leaving.IsCancellationRequested || source.Text != before) return null;
        report.Text = reading.Plugin is null ? reading.Reason : "";
        return reading.Plugin;
    }

    private async Task Review()
    {
        if (await Read() is { } plugin)
            App.Reviews.Add(plugin, new PluginOrigin.Workshop(), isOwnEdit: original == plugin.Id);
    }

    private async Task Test()
    {
        if (testing) return;
        testing = true;
        try
        {
            if (await Read() is not { } p) return;
            if (p.Obstacle is { } obstacle) { report.Text = obstacle.ToString(); return; }
            var input = new PluginInputs(p.Options.ToDictionary(o => o.Key, o => o.DefaultValue), p.Question?.DefaultValue);
            var text = sample.Text;
            var preview = PluginRunner.Preview(p, text, input);
            if (preview is PluginPreview.Runs run)
            {
                if (p.HasFullAccess && !Parts.Confirm(Window.GetWindow(this), L("Run this test without a sandbox?", "允许此次试跑不受沙盒限制？"),
                    L("The program has all your Windows permissions. Only run code you trust.", "程序将取得你在 Windows 上的全部权限。请只运行可信代码。"), L("Run Once", "仅运行一次"))) return;
                using var temp = new TemporaryFolder();
                report.Text = L("Running…", "运行中…");
                var result = await PluginRunner.Run(p, new() { Text = text, Prompt = run.Prompt, Inputs = input }, temp.Path, cancel: leaving.Token);
                if (result.Image is { Length: > 0 } bytes && Pixels.Decode(bytes) is var pic)
                    report.Text = L($"Created an image ({pic.Width}×{pic.Height}).", $"生成了一张图片（{pic.Width}×{pic.Height}）。");
                else report.Text = result.Text.Length > 0 ? result.Text : L("Finished without text output.", "已结束，没有文字输出。");
            }
            else report.Text = preview switch { PluginPreview.Asks a => a.Prompt, PluginPreview.Opens o => o.Url.AbsoluteUri, _ => L("Opens a terminal when installed.", "安装后会打开终端。") };
        }
        catch (PopException e) { report.Text = e.Message; }
        finally { testing = false; }
    }

    public void Dispose() { leaving.Cancel(); leaving.Dispose(); }
}
