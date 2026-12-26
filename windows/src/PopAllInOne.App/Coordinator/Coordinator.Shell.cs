using System.Windows;
using System.Windows.Forms;
using Application = System.Windows.Application;

namespace PopAllInOne.App;

internal sealed partial class Coordinator
{
    public Updates Updates { get; } = new();
    private NotifyIcon? tray;
    private GuideWindow? guide;

    private void StartTray()
    {
        using var resource = Application.GetResourceStream(new Uri("pack://application:,,,/PopAllInOne;component/Assets/App.ico")).Stream;
        using var icon = new System.Drawing.Icon(resource, SystemInformation.SmallIconSize);
        tray = new NotifyIcon { Icon = (System.Drawing.Icon)icon.Clone(), Text = "PopAllInOne", Visible = true };
        tray.MouseClick += (_, e) => { if (e.Button is MouseButtons.Left or MouseButtons.Right) ShowTray(); };
    }

    public void ShowTray()
    {
        if (Menu.Of == this) { Menu.CloseAll(); return; }
        var here = Screens.Pointer;
        var front = AppWindow.Front;
        var target = front is { IsOurs: false, App: { } active } && !InputThread.IsShellApp(active.Id) ? active : Input.LastExternalApp;
        string? Key(ShortcutAction action) => Settings.Shortcut(action)?.ToString();
        List<MenuEntry> items =
        [
            MenuEntry.Header("PopAllInOne"),
            new(L("Show Action Bar on Selection", "划词自动弹出动作栏"), "mouse-pointer-click", () =>
            {
                Store.Change(s => s.IsSelectionEnabled = !s.IsSelectionEnabled);
                Store.Pause(null);
            }) { IsChecked = Settings.IsSelectionEnabled },
            new(L("Screen Brush", "屏幕画笔"), "pen-tool", () => StartBrush(BrushMode.Smart)) { Subtitle = Key(ShortcutAction.SmartBrush) },
            new(L("Type to Translate", "输入翻译"), "languages", TranslateTyped)
        ];
        if (Settings.IsSelectionEnabled)
        {
            items.Add(Store.IsPaused
                ? new(L($"Resume Now · paused until {Store.PausedUntil:t}", $"立即恢复 · 已暂停至 {Store.PausedUntil:t}"), "play", () => Store.Pause(null))
                : new(L("Pause Auto-Popup", "暂停自动弹出"), "circle-pause")
                {
                    Children = [.. new[] { 15, 30, 60 }.Select(n => new MenuEntry(L($"{n} minutes", $"{n} 分钟"), null, () => Store.Pause(TimeSpan.FromMinutes(n))))]
                });
            if (target is { } app && app.Id != "explorer.exe" && !Settings.IsSelectionDisabled(app.Id))
            {
                var quiet = Settings.IsShortcutOnly(app.Id);
                items.Add(new(quiet ? L($"Resume in {app.Name}", $"在「{app.Name}」中恢复") : L($"Mute in {app.Name}", $"在「{app.Name}」中静音"), "hand",
                    () => Store.Change(s => s.SetRule(app.Id, app.Name, r => r with { ShortcutOnly = !quiet }))));
            }
        }
        items.Add(MenuEntry.Separator);
        if (Translation is not null && translationPanel is null) items.Add(new(L("Reopen Translation", "重新打开翻译"), "languages", ReopenTranslation));
        if (Conversation is not null && answerPanel is null) items.Add(new(L("Reopen Conversation", "继续上次对话"), "message-circle", ReopenConversation));
        if (Settings.ShowsHistoryInMenuBar)
        {
            History.Trim();
            foreach (var capture in History.Items.Where(i => !History.IsBeingRedacted(i)).Take(3))
            {
                var label = History.CardOf(capture).Title.ReplaceLineEndings(" ");
                items.Add(new(TextTransformations.Head(label, 32), capture.Kind == PayloadKind.Image ? "image" : "file-text", () =>
                {
                    if (History.Find(capture.Id) is { } current && !History.IsBeingRedacted(current)) Ui.Go(() => Replay(current));
                }));
            }
        }
        items.Add(new(L("History", "历史记录"), "history", () => ShowHistory()) { Subtitle = Key(ShortcutAction.ShowHistory) });
        items.Add(MenuEntry.Separator);
        items.Add(new(L("Settings…", "设置…"), "settings", () => OpenSettings()));
        items.Add(new(L("Quit PopAllInOne", "退出 PopAllInOne"), "power", () => Application.Current.Shutdown()));
        Menu.Open(items, new(here.X, here.Y, 1, 1), null, this);
    }

    public void ShowGuide()
    {
        if (guide is null)
        {
            guide = new(this);
            guide.Closed += (_, _) => guide = null;
        }
        guide.Present();
    }

    /// Explorer and second launches have the same, deliberately small vocabulary. No link can pass a program, plugin source or provider settings.
    public void OpenFromOutside(string[] asked)
    {
        if (asked.Length == 0) { OpenSettings(); return; }
        var files = new List<string>();
        foreach (var arg in asked)
        {
            if (string.IsNullOrWhiteSpace(arg) || arg.Length > 32767) continue;
            if (Path.IsPathFullyQualified(arg) && !arg.StartsWith(@"\\") && !arg.StartsWith("//") && arg.EndsWith(".paio", StringComparison.OrdinalIgnoreCase)) { files.Add(arg); continue; }
            if (!Uri.TryCreate(arg, UriKind.Absolute, out var url) || url.Scheme != "popallinone" || url.UserInfo.Length != 0 || !url.IsDefaultPort) continue;
            var query = System.Web.HttpUtility.ParseQueryString(url.Query);
            switch (url.Host)
            {
                case "settings":
                    var page = Enum.TryParse<SettingsPage>(query["tab"], true, out var tab) && Enum.IsDefined(tab) ? tab : SettingsPage.General;
                    var sub = query["sub"]?.ToLowerInvariant() switch { "translate" => "translation", "tts" => "speech", "note" => "notes", var name => name };
                    OpenSettings(page, Enum.TryParse<ServicePage>(sub, true, out var service) && Enum.IsDefined(service) ? service : null);
                    break;
                case "plugin" when PluginDirectory.IdIn(arg) is { } id: InstallFromDirectory(id); break;
                case "history": ToggleHistory(); break;
                case "onboarding": ShowGuide(); break;
                case "menubar": ShowTray(); break;
                case "brush": StartBrush(query["mode"]?.ToLowerInvariant() switch { "screenshot" => BrushMode.Screenshot, "ocr" => BrushMode.Text, _ => BrushMode.Smart }); break;
                case "repeatocr":
                    if (Parts.Confirm(null, L("Capture the previous area again?", "重新识别上次的屏幕区域？"),
                        L("A link asked to read text on your screen.", "有链接请求读取屏幕上的文字。"), L("Capture", "识别"))) Ui.Go(RepeatLastRegion);
                    break;
            }
        }
        if (files.Count > 0) InstallFiles(files);
    }

    private void EndAll()
    {
        Store.Changed -= OnSettingsChanged;
        Store.HotKeysChanged -= OnHotKeysChanged;
        Shortcuts.Pressed -= OnShortcut;
        Input.WatchesMouse = false;
        Input.KeyPressed = (_, _, _) => false;
        KeyTakers.Changed = _ => { };
        Updates.Dispose();
        Agents?.Dispose();
        if (tray is { } icon)
        {
            icon.Visible = false;
            icon.Icon?.Dispose();
            icon.Dispose();
            tray = null;
        }
        brush?.End();
        CloseStrip(true);
        Conversation?.Stop();
        Translation?.Cancel();
        Speech.Stop();
        foreach (var work in scripts.Values.ToArray()) work.Session.Stop();
        scripts.Clear();
        Pictures.ForgetDragged();
        TextScanner.Shared.Dispose();
        Automation.Dispose();
    }
}
