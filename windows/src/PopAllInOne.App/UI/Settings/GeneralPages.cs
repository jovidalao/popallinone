using System.Globalization;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using Microsoft.Win32;

namespace PopAllInOne.App;

internal sealed class GeneralPage : SettingsView
{
    public GeneralPage(Coordinator app) : base(app)
    {
        Header(L("General", "通用"), L("Startup, language, appearance and backups.", "启动项、界面语言、外观与配置备份。"));

        var start = Group(L("Startup", "启动"));
        var title = L("Launch at Login", "登录 Windows 时自动启动");
        var launch = Ui.Switch(title, Startup.IsOn, isOn => { Startup.IsOn = isOn; Refresh(); });
        var veto = Small(L("Turned Off by Windows · Open Startup Apps", "已被 Windows 停用 · 打开启动应用"), () => Shell.Open("ms-settings:startupapps"));
        Always(() => { launch.IsChecked = Startup.IsOn; veto.ShowIf(Startup.IsVetoed); });
        Add(start, Row(title, null, "power", veto, launch));

        var look = Group(L("Language & Appearance", "语言与外观"));
        Add(look, Row(L("Language", "界面语言"), L("Follows Windows by default, and is English where neither language fits", "默认跟随 Windows 的显示语言，其他语种使用英文"), "globe",
            ChoiceFor(L("Language", "界面语言"), Enum.GetValues<AppLanguage>().Select(l => (l, l.Title())), s => s.AppLanguage, (s, l) => s.AppLanguage = l)));
        Add(look, Row(L("Theme", "主题"), L("Light or dark, for the bar, the panels and this window", "动作栏、结果窗和设置窗口的浅色或深色外观"), "palette",
            Live(() => Now.AppearancePreset, () => Ui.Segments(Enum.GetValues<AppearancePreset>().Select(p => (p, (object)p.Title())), Now.AppearancePreset, p => Set(s => s.AppearancePreset = p)))));

        var backup = Group(L("Backup", "备份"));
        Add(backup, Row(L("Configuration & Plugin Backup", "配置与插件备份"), L("A JSON file with the settings and plugins, also for a Mac. API keys are never in it.", "导出或导入 JSON 配置与插件，与 Mac 版通用；API 密钥不会导出。"), "archive",
            Small(L("Export…", "导出…"), Export), Small(L("Import…", "导入…"), Import)));
    }

    private void Export()
    {
        var dialog = new SaveFileDialog { FileName = $"PopAllInOne_Backup_{DateTime.Now.ToString("yyyyMMdd", CultureInfo.InvariantCulture)}.json", DefaultExt = ".json", Filter = "JSON|*.json" };
        if (dialog.ShowDialog(Window.GetWindow(this)) != true) return;
        try
        {
            CaptureFiles.WriteWhole(dialog.FileName, System.Text.Encoding.UTF8.GetBytes(Backup.Export(Now, App.Plugins.All.Select(p => p.RawSource))));
            Toast.Show(L("Exported the settings and plugins, without API keys", "已导出配置与插件（不含 API 密钥）"));
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { Toast.Warn(L($"Export failed: {e.Message}", $"导出失败：{e.Message}")); }
    }

    private void Import()
    {
        var dialog = new OpenFileDialog { Filter = "JSON|*.json" };
        if (dialog.ShowDialog(Window.GetWindow(this)) != true) return;
        Ui.Go(() => Import(dialog.FileName));
    }

    internal async Task Import(string path)
    {
        Backup.Contents contents;
        try { contents = Backup.Read(await File.ReadAllTextAsync(path)); }
        catch (Exception e) when (e is PopException or IOException or UnauthorizedAccessException) { Toast.Warn(L($"Import failed: {e.Message}", $"导入失败：{e.Message}"), 5); return; }
        Backup.Report report = new();
        Set(s => report = Backup.Apply(contents, s));
        if (report.IsAborted)
        {
            Toast.Warn(L("Windows does not give out the saved keys right now, so nothing was imported: it could not be checked which service each key belongs to.", "Windows 暂时无法读取已存密钥，不能核对密钥属于哪个服务，已中止导入"), 6);
            return;
        }
        List<string> notes = [];
        if (report.DisabledPrograms > 0) notes.Add(L($"{report.DisabledPrograms} command line services are off until you have looked at them", $"{report.DisabledPrograms} 个命令行服务已停用，待你核对"));
        if (report.RenamedKeys > 0) notes.Add(L($"{report.RenamedKeys} services with another address have no key", $"{report.RenamedKeys} 个地址有变的服务不沿用原密钥"));
        var plugins = new List<Plugin>();
        var broken = 0;
        foreach (var source in contents.PluginSources) if ((await PluginReader.Source(source)).Plugin is { } plugin) plugins.Add(plugin); else broken++;
        if (plugins.Count == 0 && broken > 0) notes.Add(L($"{broken} unreadable plugins skipped", $"跳过 {broken} 个无法读取的插件"));
        if (plugins.Count > 0) notes.Add(L($"next you review {plugins.Count} plugins", $"接下来逐个确认 {plugins.Count} 个插件"));
        Toast.Show(L("Imported the settings", "已导入配置") + (notes.Count == 0 ? "" : L(": ", "：") + string.Join(L(", ", "，"), notes)), notes.Count == 0 ? Toast.Kind.Good : Toast.Kind.Info, notes.Count == 0 ? 2.4 : 6);
        if (plugins.Count > 0) App.Reviews.AddAll(plugins, broken, new PluginOrigin.BackupFile());
    }
}

internal sealed class SelectionPage : SettingsView
{
    private enum Mode { Off, ShortcutOnly, NoCopy, ShortcutOnlyNoCopy }

    public SelectionPage(Coordinator app) : base(app)
    {
        Header(L("Selection", "划词"), L("When the bar comes up after you select text, and how the text is read and replaced. The keys are on the Shortcuts page.", "划选文字后何时弹出动作栏，以及如何取词与写回。快捷键在「快捷键」页调整。"));
        this.Put(Live(() => (Now.MaxPrimaryActions, string.Join(",", Now.ActionOrder), string.Join(",", Now.DisabledActionIDs)), () => Scene.Selection(text => app.PreviewBar(PayloadKind.Text, text))), 20);

        var triggers = Group(L("Triggers", "触发方式"));
        SwitchRow(triggers, L("Show Action Bar on Text Selection", "划选文字自动弹出动作栏"), L("Drag, double-click a word, triple-click a paragraph, or extend with Shift", "支持鼠标拖选、双击选词、三击选段与 Shift 扩选"), null, s => s.IsSelectionEnabled, (s, v) => s.IsSelectionEnabled = v);
        SwitchRow(triggers, L("Press Ctrl+C Twice to Show the Action Bar", "连按两次 Ctrl+C 弹出动作栏"), L("Works on what you just copied, also in terminals, and leaves the clipboard as it is", "直接处理刚复制的内容，终端内也能用，不改动剪贴板"), null, s => s.DoubleCopySummonEnabled, (s, v) => s.DoubleCopySummonEnabled = v);
        Add(triggers, Row(L("Hold a Key to Suppress the Popup", "按住修饰键暂停弹出"), L("While you hold this key, selecting does not bring up the bar", "鼠标划选时按住该键，暂时不弹出动作栏"), null,
            ChoiceFor(L("Hold a Key to Suppress the Popup", "按住修饰键暂停弹出"), Enum.GetValues<SuppressModifier>().Select(m => (m, m.Title())), s => s.SuppressModifier, (s, m) => s.SuppressModifier = m, 170)));

        var rules = Group(L("Per-App Rules", "按应用规则"), L("Apps and websites that you muted or changed. Password managers and terminals are taken care of without a rule.", "你单独设置或静音的应用和网站。密码管理器与终端已内置保护，无需添加。"));
        rules.Children.Add(Live(() => string.Join("|", Now.AppRules.Select(r => $"{r.BundleIdentifier}:{r.AppName}:{ModeOf(r) == Mode.ShortcutOnlyNoCopy}")), Rules));
        Button add = null!;
        add = Small(L("Add Application…", "添加应用程序…"), () => Parts.Drop(add, Running()), "Link", "plus");
        Add(rules, add.With(b => b.HorizontalAlignment = HorizontalAlignment.Left).Pad(12, 6, 12, 6));

        var reading = Group(L("Reading & Replacing", "取词与写回"), L("The defaults suit almost every app.", "默认设置适合绝大多数应用，一般无需调整。"));
        SwitchRow(reading, L("Read Selection via Simulated Copy", "兼容取词（模拟复制）"), L("For apps that do not tell what is selected: copies it and puts your clipboard back. Never in terminals and password apps.", "应用不提供选中文字时，模拟复制取词并立即还原剪贴板；终端与密码软件始终禁用"), null,
            s => s.GlobalAllowSimulatedCopy, (s, v) => s.GlobalAllowSimulatedCopy = v);
        SwitchRow(reading, L("Keep Replaced Text on Clipboard", "替换原文后保留新文本在剪贴板"), L("Off: your clipboard comes back after replacing. On: you can paste the new text elsewhere too.", "关闭时，替换后立即还原原剪贴板；开启后可将新文本继续粘贴到别处"), null,
            s => s.KeepPastedTextOnClipboard, (s, v) => s.KeepPastedTextOnClipboard = v);
        reading.Children.Add(Live(() => !Now.GlobalAllowSimulatedCopy || Now.KeepPastedTextOnClipboard, () => !Now.GlobalAllowSimulatedCopy || Now.KeepPastedTextOnClipboard
            ? Small(L("Restore Defaults", "恢复默认"), () => Set(s => s.ResetTweaks())).With(b => b.HorizontalAlignment = HorizontalAlignment.Right).Pad(16, 4, 14, 10) : null));
    }

    private static Mode ModeOf(AppRule rule) => rule.DisableSelectionPopup ? Mode.Off : rule.ShortcutOnly ? rule.DisableSimulatedCopy ? Mode.ShortcutOnlyNoCopy : Mode.ShortcutOnly : Mode.NoCopy;

    private static AppRule With(AppRule rule, Mode mode) => rule with
    {
        DisableSelectionPopup = mode == Mode.Off, ShortcutOnly = mode is Mode.ShortcutOnly or Mode.ShortcutOnlyNoCopy, DisableSimulatedCopy = mode != Mode.ShortcutOnly
    };

    private static string Title(Mode mode) => mode switch
    {
        Mode.Off => L("Disable Popup", "禁用弹出"), Mode.ShortcutOnly => L("Shortcut Only", "仅快捷键唤起"),
        Mode.NoCopy => L("No Simulated Copy", "禁用模拟复制"), _ => L("Shortcut Only, No Copy", "仅快捷键，禁模拟复制")
    };

    private StackPanel Rules()
    {
        var list = new StackPanel();
        if (Now.AppRules.Count == 0) list.Children.Add(Note(L("No rules yet. Add an app below, or mute the one you are in from the icon in the taskbar corner.", "暂未添加规则。点下方按钮添加，或在任务栏角标的菜单里一键静音当前应用。")));
        foreach (var rule in Now.AppRules)
        {
            var isSite = rule.WebsiteHost is not null;
            FrameworkElement picture = !isSite && AppIcons.Of(rule.BundleIdentifier) is { } icon ? new Image { Source = icon, Width = 22, Height = 22 } : Ui.Icon(isSite ? "globe" : "app-window", 18, Theme.Secondary);
            var remove = Ui.IconButton("trash", L($"Remove the rule for {rule.AppName}", $"移除 {rule.AppName} 的规则"), () => Set(s => s.AppRules = [.. s.AppRules.Where(r => r.BundleIdentifier != rule.BundleIdentifier)]));
            var row = Row(rule.AppName, isSite ? L("Website · no popup, the shortcut still works", "网站 · 不自动弹出，快捷键仍可唤起") : rule.BundleIdentifier, null,
                isSite ? null : ChoiceFor(rule.AppName, Enum.GetValues<Mode>().Where(m => m != Mode.ShortcutOnlyNoCopy || ModeOf(rule) == m).Select(m => (m, Title(m))), s => ModeOf(s.AppRules.FirstOrDefault(r => r.BundleIdentifier == rule.BundleIdentifier) ?? rule),
                    (s, mode) => s.AppRules = [.. s.AppRules.Select(r => r.BundleIdentifier == rule.BundleIdentifier ? With(r, mode) : r)], 190), remove);
            var holder = new DockPanel { Children = { picture.Pad(16, 0, 0, 0).With(p => { p.VerticalAlignment = VerticalAlignment.Center; DockPanel.SetDock(p, Dock.Left); }), row.Pad(12, 8, 14, 8) } };
            Add(list, holder);
        }
        return list;
    }

    /// The apps that are open now, and a way to any other.
    private List<MenuEntry> Running()
    {
        var known = Now.AppRules.Select(r => r.BundleIdentifier).ToHashSet();
        List<MenuEntry> entries = [.. AppWindow.Shown().Select(w => w.App).OfType<RunningApp>().DistinctBy(a => a.Id).Where(a => !known.Contains(a.Id) && a.Id != "explorer.exe").OrderBy(a => a.Name, StringComparer.CurrentCultureIgnoreCase)
            .Select(a => new MenuEntry(a.Name, null, () => AddRule(a.Id, a.Name)) { Subtitle = a.Id })];
        if (entries.Count > 0) entries.Add(MenuEntry.Separator);
        entries.Add(new(L("Choose a Program…", "选择其他程序…"), "folder-open", () =>
        {
            var dialog = new OpenFileDialog { Filter = L("Programs", "程序") + "|*.exe", InitialDirectory = Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles) };
            if (dialog.ShowDialog(Window.GetWindow(this)) == true) AddRule(Path.GetFileName(dialog.FileName).ToLowerInvariant(), AppWindow.NameOf(dialog.FileName));
        }));
        return entries;
    }

    internal void AddRule(string id, string name)
    {
        if (AppRule.PasswordManagers.Contains(id)) { Toast.Show(L("Password managers are left alone without a rule", "密码管理器已内置保护，无需添加"), Toast.Kind.Info); return; }
        Set(s => s.AppRules = [.. s.AppRules.Where(r => r.BundleIdentifier != id), new() { BundleIdentifier = id, AppName = name, DisableSelectionPopup = true, DisableSimulatedCopy = true }]);
    }
}

internal sealed class BrushPage : SettingsView
{
    public BrushPage(Coordinator app, SettingsWindow window) : base(app)
    {
        Header(L("Screen Brush", "屏幕画笔"), L("Stroke over text anywhere on the screen to read it, or circle something to take a picture of it. The keys are on the Shortcuts page.", "单笔涂抹或下划线即时取字，单笔画圈框选截图。快捷键在「快捷键」页调整。"));
        this.Put(Scene.Brush(), 20);

        var text = Group(L("Read Text (OCR)", "涂抹取字 (OCR)"));
        SwitchRow(text, L("Auto-Copy Text After OCR", "涂抹取字后自动复制"), L("The text is on the clipboard as soon as you let go", "松手识别成功后自动写入剪贴板，方便直接粘贴"), null, s => s.AutoCopyAfterOCR, (s, v) => s.AutoCopyAfterOCR = v);
        Add(text, Row(L("Default OCR Engine", "默认 OCR 识别引擎"), L("The built-in one works offline and is the fastest. Others are set up in AI & Services.", "内置引擎离线运行、速度最快；其他引擎在「AI 与服务」中管理"), null,
            Live(() => string.Join("|", Usable.Select(p => p.Id + p.DisplayName)), () => ChoiceFor(L("Default OCR Engine", "默认 OCR 识别引擎"), Usable.Select(p => (p.Id, p.DisplayName)), s => s.ActiveOcr.Id, (s, id) => s.ActiveOCRProviderID = id, 220)),
            Small(L("Configure…", "配置…"), () => window.Show(SettingsPage.Services, ServicePage.Ocr), "Link")));

        var picture = Group(L("Circle Screenshot", "圈选截图"));
        Add(picture, Row(L("Screenshot Card Position", "截图卡片停靠位置"), L("The card stays until you close it. Drag it anywhere, or pin the picture to the desktop.", "卡片在关闭前一直保留，可拖动或把图片钉在桌面"), null,
            ChoiceFor(L("Screenshot Card Position", "截图卡片停靠位置"), Enum.GetValues<ImageCardAnchor>().Select(a => (a, a.Title())), s => s.ImageCardAnchor, (s, a) => s.ImageCardAnchor = a, 225)));
    }

    private IEnumerable<OcrProvider> Usable => Now.OcrProviders.Where(p => p.IsEnabled && p.Problem(Now) is null);
}

internal sealed class AboutPage : SettingsView, IDisposable
{
    private const string Repository = "https://github.com/jovidalao/popallinone";
    private bool showsDiagnostics, showsText;

    public AboutPage(Coordinator app) : base(app)
    {
        Header(L("About", "关于"), L("Version, updates, help and links.", "版本、软件更新、使用帮助与项目链接。"));
        var version = Parts.Selectable(L($"Version {AppInfo.Version}", $"版本 {AppInfo.Version}"), 12, Theme.Secondary);
        this.Put(Ui.Row(16, new Image { Source = SettingsWindow.Picture, Width = 64, Height = 64 }, Ui.Column(5, new Wordmark(22).With(w => w.HorizontalAlignment = HorizontalAlignment.Left), version,
            Ui.Label(L("Free and open source under GPL-3.0", "免费开源，采用 GPL-3.0 许可证"), 12, Theme.Muted))), 20);

        var updates = Group(L("Updates", "软件更新"));
        if (app.Updates.Available)
        {
            updates.Children.Add(Live(() => app.Updates.PendingVersion, () => app.Updates.PendingVersion is { } ready
                ? Ui.Column(0, Row(L($"Version {ready} Is Ready", $"版本 {ready} 已下载就绪"), L("Installs on next launch, or restart now to apply.", "下次启动时安装，或现在重启立即应用。"), "sparkles",
                    Small(L("Restart to Update", "立即重启更新"), app.Updates.RestartToUpdate, "Main")), Ui.Line().With(l => l.Margin = new(16, 0, 0, 0))) : null));
            var automatic = L("Download Updates Automatically", "自动下载更新");
            Add(updates, Row(automatic, L("Checks daily. Restart when you’re ready.", "每天检查，可自行选择重启安装的时间。"), "download",
                Ui.Switch(automatic, app.Updates.Automatic, value => app.Updates.Automatic = value)), hasLine: false);
            Add(updates, Row(L("Windows Updates", "Windows 版更新"), null, null, Small(L("Check Now", "立即检查"), () => Ui.Go(() => app.Updates.Check(false)))));
            app.Updates.Changed += OnUpdatesChanged;
        }
        else LinkRow(updates, L("Download the Latest Version", "下载最新版本"), L("This copy does not update itself automatically.", "当前版本不会自动检查更新。"), "download", Repository + "/releases/latest");
        LinkRow(updates, L("What’s New", "更新日志"), null, "list", $"{Repository}/blob/main/{L("CHANGELOG.md", "CHANGELOG.zh-CN.md")}");

        var help = Group(L("Help", "帮助"));
        Add(help, Row(L("Welcome Guide", "新手引导"), L("See again how selecting and Screen Brush work", "再看一遍划词与屏幕画笔的演示"), "book-open", Small(L("Open Guide", "打开引导"), app.ShowGuide)));
        Add(help, Live(() => (app.LastSelection, showsDiagnostics, showsText), Diagnose));
        LinkRow(help, L("Report a Problem or Suggest a Feature", "反馈问题与建议"), null, "message-square", Repository + "/issues/new/choose");

        var project = Group(L("Project", "项目"));
        LinkRow(project, L("Website", "官网"), null, "globe", L("https://popallin.one", "https://popallin.one/zh/"));
        LinkRow(project, L("Source Code", "源代码"), null, "code", Repository);
        LinkRow(project, L("Third-Party Licenses", "第三方许可"), null, "file-text", Repository + "/blob/main/THIRD_PARTY_NOTICES.md");
    }

    private StackPanel Diagnose()
    {
        var last = App.LastSelection;
        var open = Small(showsDiagnostics ? L("Hide", "收起") : L("Inspect", "查看"), () => { showsDiagnostics = !showsDiagnostics; Refresh(); }, "Link");
        var all = new StackPanel { Children = { Row(L("Selection Diagnostics", "取词诊断"), last is { } l ? L($"Latest: {l.AppName} · {l.LatencyMs} ms", $"最近一次：{l.AppName} · {l.LatencyMs} ms") : L("How long the last capture took, and what was recognized in it", "查看最近一次取词的耗时与识别详情"), "activity", open) } };
        if (!showsDiagnostics) return all;
        var details = last is { } d ? Ui.Column(8,
            Ui.Row(8, Ui.Label(d.AppName, 13, null, true, false), Ui.Label(d.AppId, 11, Theme.Muted, false, false), Parts.Pill($"{d.LatencyMs} ms", d.LatencyMs < 120 ? Theme.Good : Theme.Warning), Parts.Pill(d.IsEditable ? L("Editable", "可编辑框") : L("Read-Only", "只读选区"), Theme.Accent)),
            Ui.Label(L("Detected: ", "识别类型：") + d.Tags, 12, Theme.Secondary),
            showsText ? Parts.Selectable(d.TextPreview, 12, Theme.Secondary) : null,
            Small(showsText ? L("Hide Text Snippet", "隐藏内容片段") : L("Show Text Snippet", "显示内容片段"), () => { showsText = !showsText; Refresh(); }, "Link").With(b => b.HorizontalAlignment = HorizontalAlignment.Left))
            : Ui.Column(0, Ui.Label(L("Select text in any app or use Screen Brush, then look here.", "在任意应用中划选文字或使用屏幕画笔后，这里会显示详情。"), 12, Theme.Muted));
        details.Put(Small(L("Copy Diagnostics (No Content)", "复制诊断信息（不含内容）"), () =>
        {
            App.Clipboard.Write(Diagnostics.Report(Now, Store.IsPaused, App.History.IsBlocked, App.LastSelection));
            Toast.Show(L("Copied, without selected text, recognized text or pictures", "已复制诊断信息（不含选中文字、识别结果或截图）"));
        }, "Soft", "copy").With(b => b.HorizontalAlignment = HorizontalAlignment.Left), 10);
        all.Children.Add(details.Pad(44, 0, 16, 14));
        return all;
    }

    private void OnUpdatesChanged() => Dispatcher.BeginInvoke(Refresh);
    public void Dispose() => App.Updates.Changed -= OnUpdatesChanged;
}
