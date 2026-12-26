using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using Rectangle = System.Drawing.Rectangle;

namespace PopAllInOne.App;

/// Results of a search service, without a detour through a web page.
internal sealed class SearchPanel : Panel
{
    private readonly SearchSession session;
    private readonly SettingsStore store;
    private readonly Action<Uri> open;
    private readonly Field field;
    private readonly Border tools = new(), body = new();
    private readonly List<(int Index, Button Row, Button Copy)> rows = [];
    private SearchAnswer? answerShows;
    private string? errorShows;
    private bool isSearching;

    /// Size in interface units, including both shadows. PanelPlace reserves 10 horizontally and 12 vertically per edge.
    internal static Size WindowSize(Rectangle area, double scale) => new(
        Math.Clamp(area.Width / scale - 20, 2 * BarPlacement.Margin, 680),
        Math.Clamp(area.Height / scale - 24, 2 * BarPlacement.Margin, 600));

    public SearchPanel(SearchSession session, SettingsStore store, Rectangle about, Action<Uri> open) : base(about, true)
    {
        (this.session, this.store, this.open) = (session, store, open);
        field = new Field(L("Search", "搜索"), session.Query, text => session.Query = text, 1, 15, false);
        var middle = about.Middle();
        var (area, scale) = (Screens.AreaAt(middle), Screens.ScaleAt(middle));
        var icon = Ui.Icon("search", 14, Theme.Secondary).Pad(0, 0, 7, 0);
        var head = Ui.Spread(0, field, tools);
        DockPanel.SetDock(icon, Dock.Left);
        head.Children.Insert(0, icon);
        DockPanel.SetDock(head, Dock.Top);
        var line = Ui.Line().Pad(0, 10, 0, 10);
        DockPanel.SetDock(line, Dock.Top);
        var size = WindowSize(area, scale);
        var all = new DockPanel { Children = { head, line, body }, Margin = new(15) };
        Content = Ui.Surface(all, 14).With(surface =>
        {
            surface.Width = size.Width - 2 * BarPlacement.Margin;
            surface.Height = size.Height - 2 * BarPlacement.Margin;
        });
        session.Changed += Show_;
        store.Changed += OnSettings;
        Gone += () => { session.Changed -= Show_; store.Changed -= OnSettings; session.Cancel(); };
        Loaded += (_, _) => { field.Box.Focus(); field.Box.CaretIndex = field.Box.Text.Length; };
        Show_();
    }

    /// An engine that is gone or different cannot answer here any longer.
    private void OnSettings() => Dispatcher.BeginInvoke(() => { if (!store.Current.SearchEngines.Contains(session.Engine)) End(); else ShowTools(); });

    protected override bool IsKey(Key key, ModifierKeys held)
    {
        if ((held & ~ModifierKeys.Shift) == 0)
            switch (key)
            {
                case Key.Escape: End(); return true;
                case Key.Down: session.Move(1); return true;
                case Key.Up: session.Move(-1); return true;
                case Key.Return:
                    if (session.SelectedLink is { } link) open(link); else session.Submit();
                    return true;
            }
        return base.IsKey(key, held);
    }

    private void Show_()
    {
        if (answerShows != session.Answer || errorShows != session.Error || !isSearching && session is { Answer: null, Error: null })
        {
            (answerShows, errorShows, isSearching) = (session.Answer, session.Error, session is { Answer: null, Error: null });
            ShowTools();
            rows.Clear();
            body.Child = session.Answer is { } answer ? Results(answer)
                : session.Error is { } error ? Middle(Ui.Column(10, Ui.Label(error, 13, Theme.Secondary).With(l => (l.TextAlignment, l.MaxWidth) = (TextAlignment.Center, 460)), Ui.Button(L("Retry", "重试"), () => session.Submit()).With(b => b.HorizontalAlignment = HorizontalAlignment.Center)))
                : Middle(Ui.Row(8, new Spinner(), Ui.Label(L("Searching…", "正在搜索…"), 13, Theme.Secondary)));
        }
        foreach (var (index, row, _) in rows)
        {
            var isSelected = index == session.Selected;
            if (isSelected) { row.SetResourceReference(BackgroundProperty, Theme.AccentSoft); row.BringIntoView(); }
            else row.Background = System.Windows.Media.Brushes.Transparent;
            AutomationProperties.SetItemStatus(row, isSelected ? L("Selected", "已选中") : "");
        }
    }

    private static UIElement Middle(FrameworkElement content) => content.With(c => (c.HorizontalAlignment, c.VerticalAlignment) = (HorizontalAlignment.Center, VerticalAlignment.Center));

    private void ShowTools()
    {
        var engines = store.Current.SearchEngines.Where(e => e is { IsApi: true, IsUsable: true }).ToList();
        FrameworkElement engine = Ui.Label(session.Engine.DisplayName, 12, Theme.Secondary, false, false);
        if (engines.Count > 1)
        {
            Button button = null!;
            button = Ui.Button(Ui.Row(4, Ui.Label(session.Engine.DisplayName, 12, Theme.Secondary, false, false).With(l => l.MaxWidth = 120), Ui.Icon("chevron-down", 10, Theme.Secondary)), () => Menu.Open(
                [.. engines.Select(e => new MenuEntry(e.DisplayName, null, () => { if (session.Query.Trim().Length > 0) session.Submit(e); }) { IsChecked = e.Id == session.Engine.Id })], BarView.OnScreen(button), this, button), "Quiet", session.Engine.DisplayName)
                .Tip(L("Switch Engine", "切换引擎"));
            button.Padding = new(6, 3, 6, 3);
            engine = button;
        }
        tools.Child = Ui.Row(3, engine.Pad(6, 0, 3, 0),
            session.Answer is { } answer && (answer.Hits.Count > 0 || answer.Summary is not null) ? Parts.Copy(() => answer.Markdown, null, L("Copy All as Markdown", "复制全部为 Markdown"), 14, 26) : null,
            Parts.Pin(session.IsPinned, L("Pin · Stays open when you click elsewhere", "固定 · 点击别处不收起"), L("Unpin", "取消固定"), () => { IsPinned = session.IsPinned = !session.IsPinned; ShowTools(); }),
            CloseButton(L("Close Panel", "关闭浮窗")));
    }

    private UIElement Results(SearchAnswer answer)
    {
        var summary = answer.Summary?.Trim() ?? "";
        if (summary.Length == 0 && answer.Hits.Count == 0) return Middle(Ui.Label(L($"No results for “{answer.Query}”", $"没有找到与「{answer.Query}」相关的结果"), 13, Theme.Secondary).With(l => l.MaxWidth = 460));
        var list = new StackPanel { Margin = new(0, 0, 6, 0) };
        if (summary.Length > 0)
        {
            list.Children.Add(Excerpt(summary, 14, null, answer.Hits.Count == 0 ? int.MaxValue : 4).Pad(8, 4, 8, 8).With(e => e.MouseRightButtonUp += (_, _) => Menu.OpenAtPointer([new(L("Copy Summary", "复制摘要"), "copy", () => Copy(summary))], this)));
            if (answer.Hits.Count > 0) list.Children.Add(Ui.Line().Pad(0, 0, 0, 4));
        }
        foreach (var (hit, i) in answer.Hits.Select((h, i) => (h, i))) list.Put(Row(hit, i), 4);
        return Ui.Scroll(list);
    }

    private FrameworkElement Row(SearchHit hit, int index)
    {
        var (link, title) = (hit.Link, hit.Title.Length == 0 ? hit.Url : hit.Title);
        var words = Ui.Column(4, link is null ? null : Ui.Row(4, Ui.Icon("globe", 11, Theme.Secondary), Ui.Label(link.Host, 11, Theme.Secondary, false, false)).Pad(0, 0, 30, 0),
            Ui.Label(title, 14, null, true).With(l => (l.MaxHeight, l.TextTrimming) = (40, TextTrimming.CharacterEllipsis)), hit.Snippet.Length == 0 ? null : Excerpt(hit.Snippet, 13, Theme.Secondary, 2));
        var row = Ui.Button(words, () => { if (link is not null) open(link); }, "Quiet", title).With(b => (b.HorizontalContentAlignment, b.Padding, b.Focusable) = (HorizontalAlignment.Stretch, new(8), false));
        Ui.SetHoverBrush(row, Theme.Brush(Theme.Elevated));
        row.MouseRightButtonUp += (_, _) => Menu.OpenAtPointer([.. new[]
        {
            link is null ? null : new MenuEntry(L("Copy Link", "复制链接"), "link", () => Copy(link.AbsoluteUri)), new MenuEntry(L("Copy Title", "复制标题"), "copy", () => Copy(title)),
            hit.Snippet.Length == 0 ? null : new MenuEntry(L("Copy Snippet", "复制片段"), "copy", () => Copy(hit.Snippet))
        }.OfType<MenuEntry>()], this);
        if (link is null) return row;
        var copy = Parts.Copy(() => link.AbsoluteUri, null, L("Copy Link", "复制链接")).With(b => (b.HorizontalAlignment, b.VerticalAlignment, b.Margin) = (HorizontalAlignment.Right, VerticalAlignment.Top, new(0, 5, 5, 0)));
        copy.Focusable = false;
        rows.Add((index, row, copy));
        return new Grid { Children = { row, copy } };
    }

    private static void Copy(string text) { if (App.Clipboard.Write(text)) Toast.Show(L("Copied", "已复制")); }

    /// A few lines, with a way to see the rest.
    private static StackPanel Excerpt(string text, double size, string? color, int lines)
    {
        var words = Ui.Label(text, size, color).With(l => (l.LineHeight, l.TextTrimming) = (Math.Round(size * 1.45), TextTrimming.CharacterEllipsis));
        var panel = Ui.Column(3, words);
        if (lines == int.MaxValue) return panel;
        var limit = words.LineHeight * lines;
        words.MaxHeight = limit;
        Button more = null!;
        var isOpen = false;
        more = Ui.Button(L("Show More", "展开"), () =>
        {
            isOpen = !isOpen;
            words.MaxHeight = isOpen ? double.PositiveInfinity : limit;
            more.Content = isOpen ? L("Show Less", "收起") : L("Show More", "展开");
        }, "Link").With(b => (b.FontSize, b.HorizontalAlignment) = (12, HorizontalAlignment.Left));
        more.ShowIf(false);
        panel.Put(more, 5);
        words.SizeChanged += (_, _) =>
        {
            if (isOpen) return;
            var whole = new TextBlock { Text = text, FontSize = size, FontFamily = words.FontFamily, LineHeight = words.LineHeight, TextWrapping = TextWrapping.Wrap };
            whole.Measure(new(words.ActualWidth, double.PositiveInfinity));
            more.ShowIf(whole.DesiredSize.Height > limit + 1);
        };
        return panel;
    }
}
