using System.ComponentModel;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using Microsoft.Win32;
using Windows.Win32.UI.Input.KeyboardAndMouse;

namespace PopAllInOne.App;

/// What the history leaves to the rest of the app.
internal sealed record HistoryActions(Action<Capture> Open, Action<IReadOnlyList<Capture>> SaveToNote, Action<Capture> PinToDesktop, Action<Uri> OpenLink, Action OpenSettings);

/// Everything that was captured: a list to pick from, with a search that also knows the words in screenshots.
internal sealed class HistoryPanel : Floating
{
    private const string WideKey = "history.expandedRows";
    private const int MostText = 50_000; // ponytail: a longer text is cut in the preview. Copy and Open take all of it.

    private sealed record Entry(Capture Item, string? Section);

    private readonly History history;
    private readonly SettingsStore store;
    private readonly HistoryActions actions;
    private readonly HistoryList list;
    private readonly Field search;
    private readonly RowList rows;
    private readonly Border side = new(), foot = new(), filters = new(), nothing = new();
    private readonly Button clear, wide;
    private readonly HashSet<Row> alive = [];
    private IReadOnlyDictionary<Guid, int> numbers = new Dictionary<Guid, int>();
    private bool isWide = Remembered.Get(WideKey) == "1", isSure, isBusy, isStale;
    private Guid? shown;

    public HistoryPanel(History history, SettingsStore store, HistoryActions actions, System.Drawing.Rectangle? over = null) : base(true)
    {
        (this.history, this.store, this.actions, list, CanBeMoved) = (history, store, actions, new(history), true);
        var pointer = over?.Middle() ?? Screens.Pointer;
        var (area, scale) = (Screens.AreaAt(pointer), Screens.ScaleAt(pointer));
        Place = size => over is { } window
            ? System.Drawing.Rectangle.Round(BarPlacement.Into(new(pointer.X - size.Width / 2, pointer.Y - size.Height / 2, size.Width, size.Height), area))
            : HistoryList.Frame(pointer, size, area, scale);

        search = new(L("Search text, text in screenshots, source app…", "搜索文字、截图里的字、来源应用…"), "", text => { (list.Query, isSure) = (text, false); clear!.ShowIf(text.Length > 0); Refill(); }, size: 14, hasFrame: false);
        clear = Ui.IconButton("circle-x", L("Clear Search", "清除搜索"), () => { search.Text = ""; search.Box.Focus(); }, 13, 20);
        clear.ShowIf(false);
        wide = Ui.IconButton("chevrons-up-down", " ", ToggleWide, 14, 24);
        ShowWide();
        rows = new(this);
        var head = Ui.Spread(8, new Border { Background = Brushes.Transparent },
            filters, wide, Ui.IconButton("settings", L("History Settings", "历史记录设置"), () => { Leave(); actions.OpenSettings(); }, 14, 24), Ui.IconButton("x", L("Close (Esc or Ctrl+W)", "关闭（Esc 或 Ctrl+W）"), Leave, 13, 24));
        var query = Ui.Box(Ui.Spread(4, Ui.Spread(0, search).With(d => d.Children.Insert(0, Ui.Icon("search", 14, Theme.Secondary).Pad(0, 0, 7, 0))), clear), Theme.Hover, 7, new(9, 5, 6, 5));
        (query.Width, query.Height) = (270, 32);
        DockPanel.SetDock(query, Dock.Left);
        head.Children.Insert(0, query);

        var body = new Grid { ColumnDefinitions = { new() { Width = new(340) }, new() { Width = new(1) }, new() } };
        var left = new Grid { Children = { rows, nothing } };
        var line = Ui.Line(true);
        Grid.SetColumn(line, 1);
        Grid.SetColumn(side, 2);
        foreach (var part in new UIElement[] { left, line, side }) body.Children.Add(part);
        var all = new Grid { Width = 800, Height = 520, RowDefinitions = { new() { Height = GridLength.Auto }, new() { Height = new(1) }, new(), new() { Height = new(1) }, new() { Height = new(42) } } };
        foreach (var (part, row) in new (FrameworkElement, int)[] { (head.Pad(12, 10, 12, 10), 0), (Ui.Line(), 1), (body, 2), (Ui.Line(), 3), (foot, 4) }) { Grid.SetRow(part, row); all.Children.Add(part); }
        Content = Ui.Surface(all, 16);

        history.Changed += Changed;
        Gone += () => history.Changed -= Changed;
        // It is there to pick something, not to stay.
        Deactivated += (_, _) => { if (!isBusy) Leave(); };
        PreviewKeyDown += (_, e) => e.Handled = IsKey(e.Key == Key.System ? e.SystemKey : e.Key, Keyboard.Modifiers) || e.Handled;
        ContentRendered += (_, _) => search.Box.Focus();
        ShowFilters();
        Refill();
    }

    public override void Away(bool isKey) { if (!isBusy && !IsActive) Leave(); }

    private void Changed() => Dispatcher.BeginInvoke(() =>
    {
        if (isStale || IsLeaving) return;
        isStale = true; // several changes at once are one
        Dispatcher.BeginInvoke(() => { isStale = false; shown = null; Refill(); }, DispatcherPriority.Background);
    });

    // MARK: The list

    private void Refill()
    {
        var items = list.Visible;
        list.Checked.IntersectWith(history.Items.Select(i => i.Id)); // some may have expired or been deleted elsewhere
        var pinned = list.Filter == HistoryFilter.Pinned ? 0 : items.TakeWhile(i => history.IsPinned(i.Id)).Count();
        rows.Fill([.. items.Index().Select(p => new Entry(p.Item, pinned == 0 ? null : p.Index == 0 ? L("Pinned", "置顶") : p.Index == pinned ? L("Recent", "最近") : null))]);
        nothing.Child = items.Count > 0 ? null : Nothing();
        ShowState();
    }

    /// The colors of the rows, the preview and the line at the bottom.
    private void ShowState()
    {
        numbers = list.Numbers;
        foreach (var row in alive) row.ShowState();
        if (list.Focused is not { } item) (side.Child, shown) = (null, null);
        else if (shown != item.Id) (side.Child, shown) = (Preview(item), item.Id);
        foot.Child = list.Checked.Count == 0 ? Foot() : Batch();
    }

    private void Edit(Action change)
    {
        isSure = false;
        change();
        ShowState();
    }

    private void Move(int by, bool extends)
    {
        Edit(() => list.Move(by, extends));
        rows.Reveal(list.Visible.Index().FirstOrDefault(p => p.Item.Id == list.Focus).Index);
    }

    private void ToggleWide()
    {
        isWide = !isWide;
        Remembered.Set(WideKey, isWide ? "1" : null);
        ShowWide();
        foreach (var row in alive) row.Build();
        search.Box.Focus();
    }

    private void ShowWide()
    {
        wide.Content = Ui.Icon(isWide ? "chevrons-down-up" : "chevrons-up-down", 14);
        var tip = isWide ? L("Compact Rows (Space)", "收起为单行（空格）") : L("Expand Rows (Space)", "展开每条多行内容（空格）");
        wide.Tip(tip);
        AutomationProperties.SetName(wide, tip);
    }

    private void ShowFilters() => filters.Child = Ui.Segments(Enum.GetValues<HistoryFilter>().Select(f => (f, (object)HistoryList.Title(f))), list.Filter, SetFilter).Tip(L("Ctrl+1 to Ctrl+5 to switch filter", "Ctrl+1 到 Ctrl+5 切换筛选"));

    private void SetFilter(HistoryFilter filter)
    {
        (list.Filter, isSure) = (filter, false);
        Refill();
        search.Box.Focus();
    }

    private StackPanel Nothing()
    {
        var isEmpty = history.Items.Count == 0;
        var brush = store.Current.Shortcut(ShortcutAction.SmartBrush)?.ToString();
        TextBlock Centered(string text, double size, string color) => Ui.Label(text, size, color).With(l => l.TextAlignment = TextAlignment.Center);
        return Ui.Column(8, Ui.Icon(isEmpty ? "history" : "search", 26, Theme.Muted).With(i => i.HorizontalAlignment = HorizontalAlignment.Center),
            Centered(isEmpty ? L("No History Yet", "还没有历史记录") : L("No Matching Items", "没有匹配的记录"), 13, Theme.Secondary).With(l => l.FontWeight = FontWeights.SemiBold),
            isEmpty ? Centered(brush is null ? L("What you select and capture appears here.", "划选和截取的内容会出现在这里")
                : L($"Select text to open the Action Bar, or press {brush} to capture text or screenshots with Screen Brush.", $"划词弹出动作栏，或按 {brush} 用屏幕画笔取字、圈选截图后，内容会出现在这里"), 12, Theme.Muted) : null,
            isEmpty ? Centered(store.Current.HistoryRetention != HistoryRetention.Session
                ? L($"Keeping items for {store.Current.HistoryRetention.Title()}; change anytime under Keep in the bottom-right.", $"当前保留 {store.Current.HistoryRetention.Title()}，可在右下角「保留」修改")
                : L("Set to \"This Session Only\": history clears on quit. Change Keep in the bottom-right to persist across launches.", "当前为「仅本次运行」：退出应用后历史清空。想跨重启保留，可在右下角「保留」切换时长"), 11, Theme.Muted) : null)
            .With(c => (c.VerticalAlignment, c.MaxWidth) = (VerticalAlignment.Center, 280));
    }

    // MARK: Preview

    private UIElement Preview(Capture item)
    {
        var (card, isPinned) = (history.CardOf(item), history.IsPinned(item.Id));
        var path = item.ImagePath ?? item.FallbackImagePath;
        var ways = Ui.Row(6, Small("external-link", L("Open", "打开"), () => Open(item)), Small("copy", L("Copy", "复制"), () => Copy([item])),
            OnlyIcon(isPinned ? "pin-off" : "pin", isPinned ? L("Unpin", "取消置顶") : L("Pin", "置顶"), () => history.SetPinned([item.Id], !isPinned)),
            card.Link is null ? null : Small("link-2", L("Open Link", "打开链接"), () => OpenLink(item)),
            OnlyIcon("bookmark-plus", L("Save to Notes", "收藏到笔记"), () => SaveToNote([item])),
            path is null ? null : OnlyIcon("picture-in-picture", L("Float on Desktop", "钉在桌面"), () => PinToDesktop(item)));
        var foot = Ui.Column(10,
            item.QrCode is { Length: > 0 } code ? Ui.Row(6, Ui.Icon("qr-code", 14, Theme.Secondary), Readable(code, 12, Theme.Text, 380).With(t => t.FontFamily = Ui.Mono)) : null,
            Ui.Spread(8, Ui.Label(card.Details, 11, Theme.Secondary, false, false), Ui.Label(item.Timestamp.ToLocalTime().ToString(L("MMM d, yyyy, h:mm:ss tt", "yyyy年M月d日 HH:mm:ss"), Culture), 11, Theme.Secondary, false, false)),
            Ui.Spread(6, ways, OnlyIcon("trash", L("Delete", "删除"), () => history.Delete([item.Id]), Theme.Bad)));
        var all = new DockPanel { Margin = new(14) };
        DockPanel.SetDock(foot, Dock.Bottom);
        all.Children.Add(foot);
        all.Children.Add(Body(item).With(b => b.Margin = new(0, 0, 0, 10)));
        return all;
    }

    private FrameworkElement Body(Capture item)
    {
        if (item.Kind == PayloadKind.Image && item.ImagePath is { } path)
        {
            var picture = Ui.Box(new Shot(path, 1000), Theme.Hover, 10, new(6));
            picture.MouseMove += (_, e) => { if (e.LeftButton == MouseButtonState.Pressed) DragOut(item, picture); };
            if (history.ImageText(item.Id) is not { Length: > 0 } words) return picture;
            // What the search reads in the picture, so that a line can be copied without reading it again.
            var text = Ui.Box(Readable(words, 12, Theme.Secondary, lines: 4), Theme.Hover, 6, new(8, 6, 8, 6)).Tip(L("Recognized text in screenshot (used for search)", "截图里识别到的文字（用于搜索）")).Pad(0, 8, 0, 0);
            DockPanel.SetDock(text, Dock.Bottom);
            return new DockPanel { Children = { text, picture } };
        }
        var body = Readable(TextTransformations.Head(item.Text, MostText), 14, Theme.Text, lines: 0);
        body.VerticalScrollBarVisibility = ScrollBarVisibility.Auto;
        if (item.FallbackImagePath is not { } region) return body;
        // The place it was read from, to see whether it was read right.
        var original = new Shot(region, 600) { MaxHeight = 80, HorizontalAlignment = HorizontalAlignment.Left, Margin = new(0, 8, 0, 0) }.Tip(L("Original captured OCR region", "识别区域原图"));
        DockPanel.SetDock(original, Dock.Bottom);
        return new DockPanel { Children = { original, body } };
    }

    /// Text that can be selected. `lines`: how many are seen, 0 for all that fit.
    private static TextBox Readable(string text, double size, string color, double width = double.NaN, int lines = 1)
    {
        var box = new TextBox
        {
            Style = (Style)Application.Current.FindResource("Bare"), Text = text, IsReadOnly = true, FontSize = size, MaxWidth = double.IsNaN(width) ? double.PositiveInfinity : width, TextWrapping = lines == 1 ? TextWrapping.NoWrap : TextWrapping.Wrap,
            VerticalScrollBarVisibility = lines > 1 ? ScrollBarVisibility.Auto : ScrollBarVisibility.Hidden, VerticalContentAlignment = VerticalAlignment.Top
        };
        if (lines > 1) box.MaxHeight = Math.Ceiling(size * 1.45 * lines);
        box.SetResourceReference(Control.ForegroundProperty, color);
        AutomationProperties.SetName(box, L("Content", "内容"));
        return box;
    }

    private static Button Small(string icon, string title, Action run) => Ui.Button(Ui.Row(5, Ui.Icon(icon, 13), Ui.Label(title, 12, null, false, false)), run, "Soft", title).With(b => (b.Height, b.Padding) = (26, new(9, 0, 9, 0)));
    private static Button OnlyIcon(string icon, string title, Action run, string color = Theme.Text) => Ui.Button(Ui.Icon(icon, 14, color), run, "Soft", title).With(b => (b.Height, b.Padding) = (26, new(8, 0, 8, 0))).Tip(title);

    // MARK: The line at the bottom

    private DockPanel Foot()
    {
        var (settings, count) = (store.Current, history.Items.Count);
        static StackPanel Hint(string key, string label) => Ui.Row(4, Ui.Box(Ui.Label(key, 10, Theme.Secondary, true, false), Theme.Hover, 4, new(5, 1, 5, 1)).With(b => b.VerticalAlignment = VerticalAlignment.Center), Ui.Label(label, 11, Theme.Secondary, false, false));
        var hints = Ui.Row(10, Hint("↑↓", L("Select", "选择")), Hint("Enter", L("Open", "打开")), Hint("Ctrl+P", L("Pin", "置顶")), Hint("Esc", L("Close", "关闭")));
        FrameworkElement? safety = history.IsBlocked ? Ui.Label(L("The key of the history is unavailable, so new items stay in memory", "历史密钥不可用，新内容仅存内存"), 11, Theme.Warning, false, false)
            : settings.HistoryRetention == HistoryRetention.Session ? null
            : settings.HistoryEncryptionEnabled ? Ui.Icon("lock", 13, Theme.Secondary).Tip(L("History and screenshots are encrypted with AES-256", "历史记录与截图已用 AES-256 加密"))
            : Ui.Icon("lock-open", 13, Theme.Warning).Tip(L("History is saved without encryption. You can turn it on in Settings.", "历史记录当前没有加密保存，可在设置中开启"));
        Button keep = null!;
        keep = Ui.Button(Ui.Row(4, Ui.Label(settings.HistoryRetention.Title(), 12, null, false, false), Ui.Icon("chevron-down", 11, Theme.Secondary, true)), () => Menu.Open([.. Offered(settings.HistoryRetention).Select(r => new MenuEntry(TitleOf(r), null, () => { store.Change(s => s.HistoryRetention = r); history.Apply(r, store.Current.MaxHistoryItems, store.Current.HistoryEncryptionEnabled); ShowState(); }) { IsChecked = r == settings.HistoryRetention })],
            BarView.OnScreen(keep), this, keep), "Soft", L("Keep", "保留") + " " + settings.HistoryRetention.Title());
        (keep.Height, keep.Padding) = (26, new(9, 0, 7, 0));
        return Ui.Spread(8, hints, safety, Ui.Label(L("Keep", "保留"), 11, Theme.Muted, false, false), keep.Tip(L("How long history is kept; pinned items never expire", "历史保存多久；置顶的记录不会过期")),
            Ui.Label(L($"{count} items", $"共 {count} 条"), 11, Theme.Muted, false, false)).Pad(12, 0, 12, 0);
    }

    /// The usual four. An older choice stays in the list while it is the current one.
    private static IEnumerable<HistoryRetention> Offered(HistoryRetention now)
    {
        HistoryRetention[] offered = [HistoryRetention.OneDay, HistoryRetention.OneWeek, HistoryRetention.OneMonth, HistoryRetention.Forever];
        return offered.Contains(now) ? offered : offered.Prepend(now);
    }

    private string TitleOf(HistoryRetention retention) => history.CountExpiring(retention) is > 0 and var doomed ? L($"{retention.Title()} (deletes {doomed})", $"{retention.Title()}（将删除 {doomed} 条）") : retention.Title();

    private DockPanel Batch()
    {
        var chosen = list.Targets; // a checked row that the search hides is left alone
        var isPinned = chosen.Count > 0 && chosen.All(i => history.IsPinned(i.Id));
        var delete = Small("trash", isSure ? L($"Confirm Delete ({chosen.Count})", $"确认删除 {chosen.Count} 项") : L("Delete", "删除"), () => Delete(chosen));
        if (isSure) delete.Style = (Style)Application.Current.FindResource("Danger");
        var all = Ui.Button(L("Select All", "全选"), () => Edit(() => list.Checked.UnionWith(list.Visible.Select(i => i.Id)))).With(b => (b.Height, b.Padding, b.FontSize) = (26, new(9, 0, 9, 0), 12));
        all.IsEnabled = !list.Visible.All(i => list.Checked.Contains(i.Id));
        return Ui.Spread(6, Ui.Row(8, Ui.Label(L($"{chosen.Count} selected", $"已选 {chosen.Count} 项"), 12, null, true, false), all),
            Small("copy", L("Merge & Copy", "合并复制"), () => Copy(chosen)), Small("bookmark-plus", L("Save to Notes", "收藏到笔记"), () => SaveToNote(chosen)),
            Small(isPinned ? "pin-off" : "pin", isPinned ? L("Unpin", "取消置顶") : L("Pin", "置顶"), () => history.SetPinned(chosen.Select(i => i.Id), !isPinned)), delete,
            Ui.Button(L("Cancel", "取消"), () => Edit(list.Checked.Clear)).With(b => (b.Height, b.Padding, b.FontSize) = (26, new(9, 0, 9, 0), 12))).Pad(12, 0, 12, 0);
    }

    // MARK: What can be done with rows

    /// The picture is being covered: until that is done, what is under the covers must not get out.
    private bool IsLocked(IEnumerable<Capture> items)
    {
        if (!items.Any(history.IsBeingRedacted)) return false;
        Toast.Warn(L("Finish or cancel redaction before exporting this screenshot", "这张截图正在编辑打码，请先应用或取消后再导出"));
        return true;
    }

    private void Open(Capture item)
    {
        if (IsLocked([item])) return;
        Leave();
        actions.Open(item);
    }

    private void OpenLink(Capture item)
    {
        if (history.CardOf(item).Link is not { } link) return;
        Leave();
        actions.OpenLink(link);
    }

    private void PinToDesktop(Capture item)
    {
        if (IsLocked([item])) return;
        Leave();
        actions.PinToDesktop(item);
    }

    private void SaveToNote(IReadOnlyList<Capture> items)
    {
        if (items.Count == 0 || IsLocked(items)) return;
        actions.SaveToNote(items);
    }

    /// Several become one: texts are joined. Without a text among them, the pictures are copied as files.
    private void Copy(IReadOnlyList<Capture> items)
    {
        if (items.Count == 0 || IsLocked(items)) return;
        var texts = items.Where(i => i.Kind == PayloadKind.Text && i.Text is { Length: > 0 }).Select(i => i.Text!).ToList();
        try
        {
            if (texts.Count > 0)
            {
                var skipped = items.Count - texts.Count;
                if (!App.Clipboard.Write(string.Join("\n\n", texts))) Toast.Warn(L("Copy failed: another program is using the clipboard. Try again.", "复制失败：剪贴板正被其他程序占用，请再试一次"));
                else Toast.Show(items.Count == 1 ? L("Copied", "已复制") : skipped > 0 ? L($"Merged and copied {texts.Count} text items (skipped {skipped} image(s))", $"已合并复制 {texts.Count} 条文字（跳过 {skipped} 张图片）") : L($"Merged and copied {texts.Count} text items", $"已合并复制 {texts.Count} 条文字"));
                return;
            }
            var pictures = items.Select(i => i.ImagePath).OfType<string>().ToList();
            if (pictures.Count == 1) Desktop.CopyPicture(CaptureFiles.Read(pictures[0]));
            else if (pictures.Count > 1 && !App.Clipboard.WriteFiles(pictures.Select(Pictures.Copy))) throw new PopException(L("Copy failed: another program is using the clipboard. Try again.", "复制失败：剪贴板正被其他程序占用，请再试一次"));
            if (pictures.Count > 0) Toast.Show(pictures.Count == 1 ? L("Copied image", "已复制图片") : L($"Copied {pictures.Count} images", $"已复制 {pictures.Count} 张图片"));
        }
        catch (PopException e) { Toast.Warn(e.Message); }
        catch (Exception e) when (Pictures.IsUnreadable(e)) { Toast.Warn(Pictures.Unreadable); }
    }

    /// Several only after a second press.
    private void Delete(IReadOnlyList<Capture> items)
    {
        if (items.Count > 1 && !isSure) { isSure = true; ShowState(); return; }
        isSure = false;
        var at = list.Visible.Index().FirstOrDefault(p => p.Item.Id == items[0].Id).Index;
        list.Checked.Clear();
        history.Delete(items.Select(i => i.Id));
        // The next one takes its place, so that several can go one after the other.
        list.Focus = list.Visible.ElementAtOrDefault(Math.Min(at, list.Visible.Count - 1))?.Id;
    }

    private void DragOut(Capture item, DependencyObject from)
    {
        if (IsLocked([item])) return;
        isBusy = true;
        try
        {
            if (item.Kind == PayloadKind.Image && item.ImagePath is { } path) Pictures.DragOut(from, path);
            else if (item.Text is { } text) DragDrop.DoDragDrop(from, new DataObject(DataFormats.UnicodeText, text), DragDropEffects.Copy);
        }
        finally { isBusy = false; }
        if (!IsActive) Leave();
    }

    /// A file as it is can be shown in its folder. An encrypted one is written anew where the user says, so that no readable copy stays behind.
    private void Export(Capture item)
    {
        if ((item.ImagePath ?? item.FallbackImagePath) is not { } path || IsLocked([item])) return;
        if (!CaptureFiles.IsEncrypted(path)) { Leave(); Shell.Reveal(path); return; }
        var dialog = new SaveFileDialog { FileName = $"PopAllInOne_{item.Timestamp.ToLocalTime():yyyyMMdd_HHmmss}.png", DefaultExt = ".png", Filter = L("PNG image", "PNG 图片") + "|*.png" };
        isBusy = true;
        try
        {
            if (dialog.ShowDialog(this) != true) return;
            File.WriteAllBytes(dialog.FileName, CaptureFiles.Read(path));
            Toast.Show(L("Exported decrypted screenshot", "已导出解密截图"));
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { Toast.Warn(L($"Could not save the image: {e.Message}", $"图片保存失败：{e.Message}")); }
        catch (Exception e) when (Pictures.IsUnreadable(e)) { Toast.Warn(Pictures.Unreadable); }
        finally { isBusy = false; }
    }

    private IReadOnlyList<MenuEntry> MenuOf(Capture item)
    {
        var (isPinned, path) = (history.IsPinned(item.Id), item.ImagePath ?? item.FallbackImagePath);
        List<MenuEntry> entries =
        [
            new(L("Open", "打开"), "external-link", () => Open(item)), new(L("Copy", "复制"), "copy", () => Copy([item])),
            new(isPinned ? L("Unpin", "取消置顶") : L("Pin (Never Expires)", "置顶（不会过期）"), isPinned ? "pin-off" : "pin", () => history.SetPinned([item.Id], !isPinned))
        ];
        if (history.CardOf(item).Link is not null) entries.Add(new(L("Open Link in Browser", "在浏览器打开链接"), "link-2", () => OpenLink(item)));
        entries.Add(new(L("Save to Notes", "收藏到笔记"), "bookmark-plus", () => SaveToNote([item])));
        if (path is not null)
            entries.AddRange([MenuEntry.Separator, new(L("Float on Desktop", "钉在桌面"), "picture-in-picture", () => PinToDesktop(item)),
                CaptureFiles.IsEncrypted(path) ? new(L("Export Screenshot…", "导出截图…"), "download", () => Export(item)) : new(L("Show Screenshot in File Explorer", "在文件资源管理器中显示截图"), "folder-open", () => Export(item))]);
        entries.AddRange([MenuEntry.Separator, new(list.Checked.Contains(item.Id) ? L("Uncheck", "取消勾选") : L("Check", "勾选"), "circle-check", () => Edit(() => list.Toggle(item.Id))),
            new(L("Delete", "删除"), "trash", () => history.Delete([item.Id]))]);
        return entries;
    }

    // MARK: Keys

    /// Typing always goes to the search.
    private bool IsKey(Key key, ModifierKeys held)
    {
        var targets = list.Targets;
        var field = search.Box;
        var reads = Keyboard.FocusedElement is TextBox { SelectionLength: > 0 }; // Ctrl+C and Ctrl+A belong to a text in which something is selected
        switch (key, held)
        {
            case (Key.Space, ModifierKeys.None) when field.Text.Length == 0 && field.IsKeyboardFocused: ToggleWide(); return true; // no search begins with a space
            case (Key.Down or Key.Up, ModifierKeys.None or ModifierKeys.Shift): Move(key == Key.Down ? 1 : -1, held == ModifierKeys.Shift); return true;
            case (Key.PageDown or Key.PageUp, ModifierKeys.None): Move(key == Key.PageDown ? 8 : -8, false); return true;
            case (Key.Enter, ModifierKeys.None) when Keyboard.FocusedElement is not Button: if (list.Focused is { } one) Open(one); return true;
            case (Key.Escape, _):
                if (isSure) Edit(() => { });
                else if (list.Checked.Count > 0) Edit(list.Checked.Clear);
                else if (field.Text.Length > 0) field.Text = "";
                else Leave();
                return true;
            // It deletes a row where it has nothing to delete in the search.
            case (Key.Delete, ModifierKeys.None) when !field.IsKeyboardFocused || field.SelectionLength == 0 && field.CaretIndex == field.Text.Length: if (targets.Count > 0) Delete(targets); return true;
            case (Key.C, ModifierKeys.Control) when !reads: Copy(targets); return true;
            case (Key.A, ModifierKeys.Control) when !reads: Edit(() => list.Checked.UnionWith(list.Visible.Select(i => i.Id))); return true;
            case (Key.P, ModifierKeys.Control): history.SetPinned(targets.Select(i => i.Id), !targets.All(i => history.IsPinned(i.Id))); return true;
            case (Key.R, ModifierKeys.Control): if (list.Focused is { } linked) OpenLink(linked); return true;
            case (Key.S, ModifierKeys.Control): SaveToNote(targets); return true;
            case (Key.F, ModifierKeys.Control): field.Focus(); field.SelectAll(); return true;
            case (Key.O, ModifierKeys.Control): if (list.Focused is { } item) Open(item); return true;
            case (Key.W, ModifierKeys.Control): Leave(); return true;
            case ( >= Key.D1 and <= Key.D5, ModifierKeys.Control): list.Filter = (HistoryFilter)(key - Key.D1); ShowFilters(); SetFilter(list.Filter); return true;
            default: return false;
        }
    }

    // MARK: Rows

    /// Builds only the rows that are seen.
    private sealed class RowList : ItemsControl
    {
        private readonly HistoryPanel panel;

        public RowList(HistoryPanel panel)
        {
            this.panel = panel;
            Style = (Style)Application.Current.FindResource("Lines");
            Focusable = false;
        }

        private T? Inside<T>(DependencyObject from) where T : DependencyObject
        {
            for (var i = 0; i < VisualTreeHelper.GetChildrenCount(from); i++)
                if (VisualTreeHelper.GetChild(from, i) is var child && (child as T ?? Inside<T>(child)) is { } found) return found;
            return null;
        }

        public void Fill(List<Entry> entries)
        {
            var at = Inside<ScrollViewer>(this)?.VerticalOffset ?? 0;
            ItemsSource = entries;
            if (at > 0) Dispatcher.BeginInvoke(() => Inside<ScrollViewer>(this)?.ScrollToVerticalOffset(at), DispatcherPriority.Loaded);
        }

        public void Reveal(int index) { if (index >= 0 && index < Items.Count) Inside<VirtualizingStackPanel>(this)?.BringIndexIntoViewPublic(index); }

        protected override DependencyObject GetContainerForItemOverride() => new Row(panel);
        protected override bool IsItemItsOwnContainerOverride(object item) => false;
        protected override void PrepareContainerForItemOverride(DependencyObject element, object item) { ((Row)element).Entry = (Entry)item; panel.alive.Add((Row)element); }
        protected override void ClearContainerForItemOverride(DependencyObject element, object item) => panel.alive.Remove((Row)element);
    }

    private sealed class Row(HistoryPanel panel) : ContentControl
    {
        private Border face = null!, check = null!, end = null!;
        private System.Drawing.Point? pressed;

        public Entry Entry { get; set { field = value; Build(); } } = null!;
        private Capture Item => Entry.Item;

        public void Build()
        {
            var (card, isWide) = (panel.history.CardOf(Item), panel.isWide);
            Focusable = false;
            var found = panel.list.FoundInPicture(Item);
            var title = Ui.Label(isWide ? card.LongTitle : card.Title, 13, null, false, isWide).With(l => { l.FontWeight = FontWeights.Medium; l.TextTrimming = TextTrimming.CharacterEllipsis; if (isWide) l.MaxHeight = 6 * 18; });
            // The preview beside the list has the details, so a narrow row is only a name to pick by.
            var text = Ui.Column(3, title, isWide || found is not null ? Ui.Label(found is null ? card.Details : L($"Text in image: {found}", $"图中文字：{found}"), 11, Theme.Secondary, false, false) : null).With(c => c.VerticalAlignment = isWide ? VerticalAlignment.Top : VerticalAlignment.Center);
            check = new() { HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Top, Margin = new(-4, -4, 0, 0) };
            var picture = new Grid { Children = { Thumbnail(isWide ? 56 : 28), check }, VerticalAlignment = isWide ? VerticalAlignment.Top : VerticalAlignment.Center, Margin = new(0, 0, 10, 0) };
            DockPanel.SetDock(picture, Dock.Left);
            end = new() { VerticalAlignment = isWide ? VerticalAlignment.Top : VerticalAlignment.Center };
            var line = Ui.Spread(6, text, end);
            line.Children.Insert(0, picture);
            face = Ui.Box(line, null, 7, new(8, isWide ? 8 : 6, 8, isWide ? 8 : 6));
            face.Background = Brushes.Transparent;
            face.MouseEnter += (_, _) => ShowState();
            face.MouseLeave += (_, _) => { pressed = null; ShowState(); };
            face.MouseLeftButtonDown += Press;
            face.MouseLeftButtonUp += (_, _) => pressed = null;
            face.MouseMove += (_, e) =>
            {
                if (pressed is not { } start || e.LeftButton != MouseButtonState.Pressed || Math.Max(Math.Abs(Screens.Pointer.X - start.X), Math.Abs(Screens.Pointer.Y - start.Y)) < 5) return;
                pressed = null;
                panel.DragOut(Item, face);
            };
            face.MouseRightButtonUp += (_, e) => { e.Handled = true; Menu.OpenAtPointer(panel.MenuOf(Item), panel); };
            AutomationProperties.SetName(this, card.Title);
            AutomationProperties.SetHelpText(this, card.Details);
            Content = Ui.Column(0, Entry.Section is { } section ? Ui.Label(section, 11, Theme.Muted, true, false).Pad(10, 4, 10, 2) : null, face.Pad(6, 1, 6, 1));
            ShowState();
        }

        private void Press(object s, MouseButtonEventArgs e)
        {
            e.Handled = true;
            var held = Keyboard.Modifiers;
            if (e.ClickCount == 2 && (held & (ModifierKeys.Control | ModifierKeys.Shift)) == 0) { panel.Open(Item); return; }
            pressed = Screens.Pointer;
            panel.Edit(() => panel.list.Click(Item.Id, held.HasFlag(ModifierKeys.Control), held.HasFlag(ModifierKeys.Shift)));
        }

        public void ShowState()
        {
            var (isFocused, isChecked, isOver) = (panel.list.Focused?.Id == Item.Id, panel.list.Checked.Contains(Item.Id), face.IsMouseOver);
            if (isFocused || isChecked) face.SetResourceReference(Border.BackgroundProperty, Theme.AccentSoft);
            else if (isOver) face.SetResourceReference(Border.BackgroundProperty, Theme.Hover);
            else face.Background = Brushes.Transparent;
            AutomationProperties.SetItemStatus(this, isFocused ? L("Selected", "已选中") : isChecked ? L("Checked", "已勾选") : "");
            // Only when it is of use: a column of empty circles reads as a to-do list.
            check.Child = isOver || panel.list.Checked.Count > 0 ? Box(isChecked) : null;
            if (!isOver) { end.Child = Ui.Label(History.Ago(Item.Timestamp), 11, Theme.Secondary, false, false); return; }
            var isPinned = panel.history.IsPinned(Item.Id);
            end.Child = Ui.Row(2, Small("copy", L("Copy (Ctrl+C)", "复制（Ctrl+C）"), () => panel.Copy([Item])), Small("external-link", L("Open (Enter)", "打开（回车）"), () => panel.Open(Item)),
                Small(isPinned ? "pin-off" : "pin", isPinned ? L("Unpin (Ctrl+P)", "取消置顶（Ctrl+P）") : L("Pin (Ctrl+P) · Pinned items stay at the top and never expire", "置顶（Ctrl+P） · 置顶的记录排在最前，不会过期"), () => panel.history.SetPinned([Item.Id], !isPinned)),
                Small("trash", L("Delete (Del)", "删除（Del）"), () => panel.history.Delete([Item.Id])));
        }

        private static Button Small(string icon, string tip, Action run) => Ui.IconButton(icon, tip, run, 13, 22).Unfocusable();

        private Button Box(bool isChecked)
        {
            FrameworkElement mark = panel.numbers.TryGetValue(Item.Id, out var number)
                ? Ui.Box(Ui.Label(number.ToString(), 10, Theme.OnAccent, true, false).With(l => l.HorizontalAlignment = HorizontalAlignment.Center), Theme.Accent, 8).With(b => (b.MinWidth, b.Height) = (16, 16))
                : Ui.Box(Ui.Icon(isChecked ? "circle-check" : "circle", 15, isChecked ? Theme.AccentText : Theme.Secondary), Theme.Surface, 8);
            var button = Ui.Button(mark, () => panel.Edit(() => panel.list.Toggle(Item.Id)), "Quiet", L("Select", "选择")).Unfocusable();
            (button.Width, button.Height, button.Padding) = (22, 22, default);
            Ui.SetCorner(button, new(11));
            return button.Tip(L("Select (Ctrl+click to multi-select · Shift+click for range)", "选择（Ctrl 点击多选 · Shift 点击连选）"));
        }

        /// What it was, at a glance: the picture, the color itself, or the app the words came from.
        private FrameworkElement Thumbnail(double side)
        {
            FrameworkElement what;
            if (Item.Kind == PayloadKind.Image && Item.ImagePath is { } path) what = new Shot(path, 112, true);
            else if (Item.Text is { Length: < 64 } text && ContentDetector.Color(text.Trim()) is { } color) what = new Border { Background = new SolidColorBrush(System.Windows.Media.Color.FromArgb((byte)(color.A * 255), (byte)(color.R * 255), (byte)(color.G * 255), (byte)(color.B * 255))) };
            else if (AppIcons.Of(Item.AppId) is { } icon) what = new Image { Source = icon, Width = Math.Min(32, side - 4), Height = Math.Min(32, side - 4) }.With(i => RenderOptions.SetBitmapScalingMode(i, BitmapScalingMode.HighQuality));
            else what = Ui.Box(Ui.Icon(Item.Source == CaptureSource.BrushOcr ? "scan-text" : "text-quote", 14, Theme.Secondary).With(i => i.HorizontalAlignment = HorizontalAlignment.Center), Theme.Hover);
            return new Grid { Width = side, Height = side, Children = { what }, Clip = new RectangleGeometry(new(0, 0, side, side), 6, 6) };
        }
    }

    /// A stored picture, read and made small on another thread.
    private sealed class Shot : Image
    {
        // ponytail: a plain cap. When it is reached everything is read again, which takes a moment per picture.
        private static readonly Dictionary<(string, int), BitmapSource> Known = [];

        public Shot(string path, int side, bool fills = false)
        {
            (Stretch, StretchDirection) = fills ? (Stretch.UniformToFill, StretchDirection.Both) : (Stretch.Uniform, StretchDirection.DownOnly);
            RenderOptions.SetBitmapScalingMode(this, BitmapScalingMode.HighQuality);
            AutomationProperties.SetName(this, L("Screenshot", "截图"));
            if (Known.TryGetValue((path, side), out var known)) { Source = known; return; }
            Ui.Go(async () =>
            {
                try
                {
                    var small = await Task.Run(() => Read(path, side));
                    if (Known.Count >= 300) Known.Clear();
                    Source = Known[(path, side)] = small;
                }
                catch (Exception e) when (Pictures.IsUnreadable(e)) { AutomationProperties.SetName(this, Pictures.Unreadable); }
            });
        }

        private static BitmapSource Read(string path, int side)
        {
            var whole = Pictures.Source(Pixels.Decode(CaptureFiles.Read(path)));
            var factor = side / (double)Math.Max(1, Math.Min(whole.PixelWidth, whole.PixelHeight));
            if (side > 200) factor = side / (double)Math.Max(whole.PixelWidth, whole.PixelHeight);
            if (factor >= 1) return whole;
            var small = new CachedBitmap(new TransformedBitmap(whole, new ScaleTransform(factor, factor)), BitmapCreateOptions.None, BitmapCacheOption.OnLoad);
            small.Freeze();
            return small;
        }
    }
}
