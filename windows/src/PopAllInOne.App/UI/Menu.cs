using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Threading;
using Windows.Win32.UI.Input.KeyboardAndMouse;
using static Windows.Win32.UI.Input.KeyboardAndMouse.VIRTUAL_KEY;
using Point = System.Drawing.Point;
using Rectangle = System.Drawing.Rectangle;
using Size = System.Drawing.Size;

namespace PopAllInOne.App;

internal sealed record MenuEntry(string Title, ActionIcon? Icon = null, Action? Run = null)
{
    /// Quieter, at the end of the line.
    public string? Subtitle { get; init; }
    public IReadOnlyList<MenuEntry> Children { get; init; } = [];
    public bool IsHeader { get; init; }
    public bool IsSeparator { get; init; }
    public bool IsChecked { get; init; }

    public static MenuEntry Separator => new("") { IsSeparator = true };
    public static MenuEntry Header(string title) => new(title) { IsHeader = true };
    public bool CanRun => !IsHeader && !IsSeparator;
}

/// A menu that leaves the focus where it is, unlike the ones of Windows: the app underneath keeps its selection.
internal sealed class Menu : Floating
{
    private static Menu? root;
    private static (object? Of, long At) closed;

    private readonly IReadOnlyList<MenuEntry> entries;
    private readonly List<Button?> rows = [];
    private readonly Menu? parent;
    private readonly DispatcherTimer watch;
    private Menu? child;
    private int marked = -1;
    private long outsideSince;
    private readonly ScrollViewer scroll;

    /// Where the pointer may be without the menu closing. Null: anywhere.
    private Func<Point, bool>? stays;

    static Menu() => EventManager.RegisterClassHandler(typeof(Window), PreviewMouseDownEvent, new MouseButtonEventHandler((s, _) => { if (s is not Menu) CloseAll(); }));

    private Menu(IReadOnlyList<MenuEntry> entries, Menu? parent)
    {
        (this.entries, this.parent) = (entries, parent);
        var list = new StackPanel { MinWidth = 156 };
        var hasIcons = entries.Any(e => e.Icon is not null);
        foreach (var (entry, i) in entries.Select((e, i) => (e, i))) list.Children.Add(Row(entry, i, hasIcons));
        scroll = Ui.Scroll(list);
        Content = Ui.Surface(scroll.Pad(5, 5, 5, 5), 12);
        watch = new(TimeSpan.FromMilliseconds(60), DispatcherPriority.Input, (_, _) => Look(), Dispatcher);
        watch.Stop();
        Gone += () =>
        {
            watch.Stop();
            child?.Leave();
            if (root == this) root = null;
        };
    }

    public static bool IsOpen => root is not null;
    /// The button that opened it.
    public static object? Of => root?.Tag;

    /// Below `anchor`, or above it when the screen ends. `isHover`: it opened because the pointer rested there, goes when the pointer leaves, and takes no keys.
    /// `bar`: the row of buttons the anchor belongs to. Sliding along it closes the menu, as in a menu bar.
    public static void Open(IReadOnlyList<MenuEntry> entries, Rectangle anchor, Window? owner, object? of = null, bool isHover = false, Rectangle? bar = null)
    {
        CloseAll();
        // The press that closed it a moment ago was on the button it belongs to.
        if (of is not null && closed.Of == of && Environment.TickCount64 - closed.At < 250) { closed = default; return; }
        if (!entries.Any(e => e.CanRun)) return;
        root = new(entries, null) { Owner = owner, Tag = of };
        root.Place = size => Below(size, anchor, root.Scale, isHover);
        root.scroll.MaxHeight = Screens.AreaAt(anchor.Middle()).Height / Screens.ScaleAt(anchor.Middle()) - 60;
        if (isHover) root.stays = p => Rectangle.Inflate(anchor, 0, (int)(8 * root.Scale)).Contains(p);
        else if (bar is { } row) root.stays = p => !(row.Contains(p) && (p.X < anchor.X || p.X > anchor.Right));
        root.Appear(anchor.Middle());
        if (isHover || bar is not null) root.watch.Start();
        if (!isHover) KeyTakers.Add(root);
    }

    public static void OpenAtPointer(IReadOnlyList<MenuEntry> entries, Window? owner = null)
    {
        var p = Screens.Pointer;
        Open(entries, new(p.X, p.Y, 1, 1), owner);
    }

    public static void CloseAll()
    {
        if (root is not { } menu) return;
        closed = (menu.Tag, Environment.TickCount64);
        root = null;
        menu.child?.Leave();
        menu.Leave();
    }

    private static Rectangle Below(Size size, Rectangle anchor, double scale, bool isCentered)
    {
        var area = Screens.AreaAt(anchor.Middle());
        var gap = (int)((4 - BarPlacement.Margin) * scale);
        var x = isCentered ? anchor.X + (anchor.Width - size.Width) / 2 : anchor.X - (int)(BarPlacement.Margin * scale);
        var y = anchor.Bottom + gap + size.Height - (int)(BarPlacement.Margin * scale) <= area.Bottom ? anchor.Bottom + gap : anchor.Top - gap - size.Height;
        return Inside(new(x, y, size.Width, size.Height), area, scale);
    }

    /// Its shadow may reach over the edge of the screen.
    internal static Rectangle Inside(Rectangle window, Rectangle area, double scale)
    {
        var margin = (int)(BarPlacement.Margin * scale);
        return Rectangle.Round(BarPlacement.Into(window, Rectangle.Inflate(area, margin, margin)));
    }

    private UIElement Row(MenuEntry entry, int index, bool hasIcons)
    {
        rows.Add(null);
        if (entry.IsSeparator) return Ui.Line().Pad(6, 4, 6, 4);
        if (entry.IsHeader) return Ui.Label(entry.Title, 11, Theme.Secondary, true, false).Pad(9, 5, 9, 4);
        var icon = entry.IsChecked ? Ui.Icon("check", 14) : entry.Icon is { } i ? Badge(i, 14) : hasIcons ? new FrameworkElement { Width = 14 } : (FrameworkElement?)null;
        var content = Ui.Spread(12, Ui.Row(8, icon, Ui.Label(entry.Title, 13, null, false, false).With(l => l.MaxWidth = 340)),
            entry.Subtitle is { Length: > 0 } s ? Ui.Label(s, 11, Theme.Secondary, false, false).With(l => l.MaxWidth = 260) : null, entry.Children.Count > 0 ? Ui.Icon("chevron-right", 12, Theme.Secondary) : null);
        var row = Ui.Button(content, () => Run(index), "Quiet", entry.Title).Unfocusable();
        (row.Height, row.Padding, row.HorizontalContentAlignment) = (28, new(9, 0, 9, 0), HorizontalAlignment.Stretch);
        Ui.SetCorner(row, new(7));
        row.MouseEnter += (_, _) => { Mark(-1); if (child is not null || entry.Children.Count > 0) OpenChildSoon(index); };
        rows[index] = row;
        return row;
    }

    /// The picture of an action: an icon, a few letters, or the drawing of a plugin.
    internal static FrameworkElement Badge(ActionIcon icon, double size, bool isBold = false) => icon.Badge is { } letters
        ? Ui.Label(letters, size - 1, null, true, false).With(l => { l.MinWidth = size; l.TextAlignment = TextAlignment.Center; })
        : new Icon(icon, size, isBold);

    private void Run(int index)
    {
        var entry = entries[index];
        if (entry.Children.Count > 0) { OpenChild(index, false); return; }
        CloseAll();
        closed = default;
        entry.Run?.Invoke();
    }

    // MARK: Menus in menus

    private void OpenChildSoon(int index)
    {
        var wait = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(180) };
        wait.Tick += (_, _) =>
        {
            wait.Stop();
            if (IsLeaving || rows[index]?.IsMouseOver != true) return;
            if (entries[index].Children.Count > 0) OpenChild(index, false); else CloseChild();
        };
        wait.Start();
    }

    private void OpenChild(int index, bool isByKey)
    {
        if (child?.Tag is int open && open == index) return;
        CloseChild();
        var row = rows[index]!;
        var (at, end) = (row.PointToScreen(default), row.PointToScreen(new(row.ActualWidth, 0)));
        child = new(entries[index].Children, this) { Owner = this, Tag = index };
        var menu = child;
        menu.Place = size =>
        {
            var (scale, area) = (menu.Scale, Screens.AreaAt(new((int)at.X, (int)at.Y)));
            var margin = (int)(BarPlacement.Margin * scale);
            var x = (int)end.X - margin + (int)(4 * scale);
            if (x + size.Width - margin > area.Right) x = (int)at.X + margin - (int)(4 * scale) - size.Width;
            return Inside(new(x, (int)at.Y - margin - (int)(6 * scale), size.Width, size.Height), area, scale);
        };
        menu.Appear(new((int)end.X, (int)end.Y));
        if (isByKey) menu.Mark(menu.Next(-1, 1));
    }

    private void CloseChild() { child?.Leave(); child = null; }

    /// Closes once the pointer has been elsewhere for a moment, which leaves time to cross a corner on the way to an entry.
    private void Look()
    {
        var p = Screens.Pointer;
        var isInside = Frame.Contains(p) || child?.Frame.Contains(p) == true || stays?.Invoke(p) != false;
        if (isInside) { outsideSince = 0; return; }
        if (outsideSince == 0) outsideSince = Environment.TickCount64;
        else if (Environment.TickCount64 - outsideSince >= 120) CloseAll();
    }

    // MARK: Keys

    /// The menu that the arrows move in.
    private Menu Deepest => child is { IsLeaving: false, marked: >= 0 } c ? c.Deepest : this;

    /// Alt+Tab and the like go on to Windows, and close it.
    public override bool WantsKey(VIRTUAL_KEY key, KeyModifiers held) => (held & ~KeyModifiers.Shift) == 0 && !BarWindow.IsModifier(key);

    public override void OnKey(VIRTUAL_KEY key, KeyModifiers held)
    {
        var menu = Deepest;
        switch (key)
        {
            case VK_DOWN or VK_TAB: menu.Mark(menu.Next(menu.marked, 1)); break;
            case VK_UP: menu.Mark(menu.Next(menu.marked < 0 ? menu.rows.Count : menu.marked, -1)); break;
            case VK_HOME: menu.Mark(menu.Next(-1, 1)); break;
            case VK_END: menu.Mark(menu.Next(menu.rows.Count, -1)); break;
            case VK_RIGHT when menu.marked >= 0 && menu.entries[menu.marked].Children.Count > 0: menu.OpenChild(menu.marked, true); break;
            case VK_LEFT when menu.parent is { } above: above.CloseChild(); break;
            case VK_RETURN or VK_SPACE when menu.marked >= 0: if (menu.entries[menu.marked].Children.Count > 0) menu.OpenChild(menu.marked, true); else menu.Run(menu.marked); break;
            case VK_LEFT or VK_RIGHT: break;
            default: CloseAll(); closed = default; break;
        }
    }

    private int Next(int from, int step)
    {
        for (var i = from + step; i >= 0 && i < rows.Count; i += step) if (rows[i] is not null) return i;
        return marked;
    }

    private void Mark(int index)
    {
        if (marked >= 0 && rows[marked] is { } old) old.ClearValue(BackgroundProperty);
        marked = index;
        if (index < 0 || rows[index] is not { } row) return;
        row.SetResourceReference(BackgroundProperty, Theme.AccentSoft);
        row.BringIntoView();
    }
}
