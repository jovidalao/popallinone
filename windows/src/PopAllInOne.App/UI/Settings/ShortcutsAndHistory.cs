using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using Windows.Win32.UI.Input.KeyboardAndMouse;

namespace PopAllInOne.App;

internal sealed class ShortcutsPage : SettingsView, IDisposable
{
    private Button? recording;
    private string? warning;

    public ShortcutsPage(Coordinator app) : base(app)
    {
        Header(L("Shortcuts", "快捷键"), L("Select a shortcut and press the new keys. Esc cancels. Backspace removes it.", "点快捷键后按下新的组合键。Esc 取消，退格键清除。"));
        var reset = Small(L("Restore Defaults", "恢复默认"), () => Set(s => s.HotKeyOverrides = new Dictionary<string, HotKey?>()), "Link");
        Always(() => reset.ShowIf(Now.HotKeyOverrides.Count != 0));
        var rows = Group(L("Global Shortcuts", "全局快捷键"), end: reset);
        foreach (var action in Enum.GetValues<ShortcutAction>()) Add(rows, Binding(action));
        app.Shortcuts.Changed += Refresh;
    }

    private FrameworkElement Binding(ShortcutAction action)
    {
        Button button = null!;
        button = Small("", () =>
        {
            if (recording == button) { Stop(); return; }
            button.Focus();
            recording = button;
            Ui.Go(App.Shortcuts.Suspend);
            Refresh();
        }).With(b => b.MinWidth = 120);
        var reset = Ui.IconButton("rotate-ccw", L($"Reset {action.Title()}", $"重置{action.Title()}"), () => Store.ResetShortcut(action));
        var error = Ui.Label("", 12, Theme.Warning);
        Always(() =>
        {
            var value = recording == button ? L("Press keys…", "按下组合键…") : Now.Shortcut(action)?.ToString() ?? L("Not Set", "未设置");
            button.Content = value;
            AutomationProperties.SetName(button, $"{action.Title()} · {value}");
            error.Text = (recording == button ? warning : App.Shortcuts.Conflicts.GetValueOrDefault(action)) ?? "";
            error.ShowIf(error.Text.Length > 0);
            reset.Visibility = Now.HotKeyOverrides.ContainsKey(action.Raw()) ? Visibility.Visible : Visibility.Hidden;
        });
        button.LostKeyboardFocus += (_, _) => { if (recording == button) Stop(); };
        button.PreviewKeyDown += (_, e) =>
        {
            if (recording != button) return;
            e.Handled = true;
            var key = e.Key == Key.System ? e.SystemKey : e.Key;
            var code = KeyInterop.VirtualKeyFromKey(key);
            if (e.IsRepeat || code == 0 || BarWindow.IsModifier((VIRTUAL_KEY)code)) return;
            if (key == Key.Escape) { Stop(); return; }
            var remove = (key is Key.Back or Key.Delete) && Keyboard.Modifiers == 0;
            var proposed = new HotKey(code, (KeyModifiers)Keyboard.Modifiers);
            if (!remove && proposed.Problem is { } reason) { warning = reason; Refresh(); return; }
            Store.SetShortcut(action, remove ? null : proposed);
            Stop();
        };
        return Ui.Column(0, Row(action.Title(), action.Subtitle(), action.Icon(), button, reset), error.Pad(44, 0, 16, 0));
    }

    private void Stop()
    {
        if (recording is null) return;
        recording = null;
        warning = null;
        Refresh();
        Ui.Go(() => App.Shortcuts.Register(Now));
    }

    public void Dispose() { App.Shortcuts.Changed -= Refresh; Stop(); }
}

internal sealed class HistoryPage : SettingsView, IDisposable
{
    public HistoryPage(Coordinator app) : base(app)
    {
        Header(L("History", "历史记录"), L("Choose how long captures stay on this PC. Pinned items are exempt from the age and count limits.", "选择在本机保留记录的时间。置顶记录不受时间和数量限制。"));
        var rules = Group(L("Retention", "保留规则"));
        var period = L("Keep Captures", "保留时长");
        var limit = L("Maximum Items", "最多保留");
        Add(rules, Row(period, null, "clock", ChoiceFor(period, Enum.GetValues<HistoryRetention>().Select(r => (r, r.Title())), s => s.HistoryRetention,
            (s, r) => { if (Accept(r, s.MaxHistoryItems)) s.HistoryRetention = r; })));
        Add(rules, Row(limit, null, "list", ChoiceFor(limit, Settings.HistoryLimits.Append(Now.MaxHistoryItems).Distinct().Order().Select(n => (n, n.ToString())), s => s.MaxHistoryItems,
            (s, n) => { if (Accept(s.HistoryRetention, n)) s.MaxHistoryItems = n; })));
        var privacy = Group(L("Privacy", "隐私"));
        SwitchRow(privacy, L("Encrypt History", "加密历史记录"), L("Protect saved text and pictures with a key held by Windows.", "使用由 Windows 保管的密钥保护保存的文字和图片。"), "lock",
            s => s.HistoryEncryptionEnabled, (s, on) =>
            {
                if (!on && !Parts.Confirm(Window.GetWindow(this), L("Turn off encryption?", "关闭加密？"), L("Existing captures and new ones will be stored in plain text or as ordinary images.", "已有和新增记录将以明文或普通图片保存在磁盘上。"), L("Turn Off", "关闭加密"))) return;
                s.HistoryEncryptionEnabled = on;
            });
        SwitchRow(privacy, L("Show Recent Captures in Tray", "在托盘菜单显示最近记录"), null, "history", s => s.ShowsHistoryInMenuBar, (s, v) => s.ShowsHistoryInMenuBar = v);
        var rows = Group();
        rows.Children.Add(Live(() => (App.History.Revision, App.History.IsBlocked), () =>
        {
            var items = App.History.Items;
            var pins = items.Count(i => App.History.IsPinned(i.Id));
            return Ui.Column(0,
                App.History.IsBlocked ? Note(L("Windows cannot access the saved history. Check your credentials and free disk space.", "无法访问已保存的历史记录，请检查系统凭据和磁盘空间。")) : null,
                Row(L($"{items.Count} captures · {pins} pinned", $"{items.Count} 条记录 · 已置顶 {pins} 条"), null, null,
                    Small(L("View History", "查看历史"), () => app.ShowHistory()),
                    items.Count > pins ? Small(L("Clear Unpinned…", "清除未置顶…"), () => Clear(false)) : null,
                    pins > 0 ? Small(L("Clear All…", "全部清除…"), () => Clear(true)) : null));
        }));
        App.History.Changed += Changed;
    }

    private bool Accept(HistoryRetention retention, int limit)
    {
        var loose = App.History.Items.Count(i => !App.History.IsPinned(i.Id));
        var lost = Math.Max(App.History.CountExpiring(retention), loose - limit);
        if (retention == HistoryRetention.Session && Now.HistoryRetention != retention)
            return Parts.Confirm(Window.GetWindow(this), L("Keep history for this session only?", "只保留本次运行的记录？"), L("Even pinned captures will be lost when you quit.", "退出时会清除所有记录，包括置顶内容。"), L("Continue", "继续"));
        return lost <= 0 || Parts.Confirm(Window.GetWindow(this), L($"Remove {lost} captures?", $"移除 {lost} 条记录？"), L("The new limit takes effect immediately.", "新限制会立即生效。"), L("Remove", "移除"));
    }

    private void Clear(bool pins)
    {
        if (Parts.Confirm(Window.GetWindow(this), pins ? L("Delete all history, including pinned captures?", "删除全部记录，包括置顶的内容？") : L("Delete all unpinned captures?", "删除所有未置顶记录？"), L("This cannot be undone.", "此操作无法撤销。"), L("Delete", "删除"))) App.History.Clear(pins);
    }

    private void Changed() => Dispatcher.BeginInvoke(Refresh);
    public void Dispose() => App.History.Changed -= Changed;
}
