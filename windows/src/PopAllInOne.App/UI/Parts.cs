using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Shapes;
using System.Windows.Threading;

namespace PopAllInOne.App;

/// Turns while something is awaited.
internal sealed class Spinner : FrameworkElement
{
    private readonly RotateTransform turn = new();

    public Spinner(double size = 14)
    {
        (Width, Height, VerticalAlignment, RenderTransform, RenderTransformOrigin) = (size, size, VerticalAlignment.Center, turn, new(0.5, 0.5));
        AutomationProperties.SetName(this, L("In progress", "进行中"));
        IsVisibleChanged += (_, _) => turn.BeginAnimation(RotateTransform.AngleProperty, IsVisible && !Theme.IsStill ? new DoubleAnimation(0, 360, TimeSpan.FromSeconds(0.9)) { RepeatBehavior = RepeatBehavior.Forever } : null);
    }

    protected override void OnRender(DrawingContext drawing)
    {
        double r = Width / 2 - 1, c = Width / 2;
        drawing.DrawEllipse(null, new Pen(Theme.Brush(Theme.Hairline), 1.8), new(c, c), r, r);
        var arc = new StreamGeometry();
        using (var path = arc.Open())
        {
            path.BeginFigure(new(c, c - r), false, false);
            path.ArcTo(new(c + r, c), new(r, r), 0, false, SweepDirection.Clockwise, true, false);
        }
        drawing.DrawGeometry(null, new Pen(Theme.Brush(Theme.Accent), 1.8) { StartLineCap = PenLineCap.Round, EndLineCap = PenLineCap.Round }, arc);
    }
}

/// How long an answer has been awaited, once that is long enough to wonder about.
internal sealed class Waited : TextBlock
{
    private readonly DispatcherTimer timer = new() { Interval = TimeSpan.FromSeconds(1) };

    public Waited(Func<DateTime> since, double size)
    {
        (FontSize, VerticalAlignment) = (size, VerticalAlignment.Center);
        void Tell()
        {
            var seconds = (int)Math.Round((DateTime.UtcNow - since()).TotalSeconds);
            Text = seconds >= 3 ? L($"{seconds} s", $"{seconds} 秒") : "";
        }
        timer.Tick += (_, _) => Tell();
        IsVisibleChanged += (_, _) => { Tell(); if (IsVisible) timer.Start(); else timer.Stop(); };
    }
}

/// A row whose widest children give way when there is too little room for all.
internal sealed class TightRow : System.Windows.Controls.Panel
{
    private readonly double gap;

    public TightRow(double gap, params UIElement[] children)
    {
        this.gap = gap;
        foreach (var child in children) Children.Add(child);
    }

    protected override Size MeasureOverride(Size room)
    {
        var all = InternalChildren.Cast<UIElement>().ToList();
        foreach (var child in all) child.Measure(new(double.PositiveInfinity, room.Height));
        var (left, most, count) = (room.Width - gap * Math.Max(0, all.Count - 1), double.PositiveInfinity, all.Count);
        if (all.Sum(c => c.DesiredSize.Width) > left)
            foreach (var width in all.Select(c => c.DesiredSize.Width).Order())
            {
                most = Math.Max(0, left / count--);
                if (width > most) break;
                left -= width;
            }
        foreach (var child in all.Where(c => c.DesiredSize.Width > most)) child.Measure(new(most, room.Height));
        return new(all.Sum(c => c.DesiredSize.Width) + gap * Math.Max(0, all.Count - 1), all.Count == 0 ? 0 : all.Max(c => c.DesiredSize.Height));
    }

    protected override Size ArrangeOverride(Size size)
    {
        var x = 0.0;
        foreach (UIElement child in InternalChildren)
        {
            child.Arrange(new(x, 0, child.DesiredSize.Width, size.Height));
            x += child.DesiredSize.Width + gap;
        }
        return size;
    }
}

/// A field with a hint and a frame that shows where the keyboard is.
internal sealed class Field : Border
{
    private readonly TextBlock hint;
    public TextBox Box { get; }

    public Field(string hint, string text = "", Action<string>? changed = null, int lines = 1, double size = 13, bool hasFrame = true, bool isMono = false)
    {
        Box = new TextBox
        {
            Style = (Style)Application.Current.FindResource("Bare"), Text = text, FontSize = size, AcceptsReturn = lines > 1, TextWrapping = lines > 1 && !isMono ? TextWrapping.Wrap : TextWrapping.NoWrap,
            VerticalScrollBarVisibility = lines > 1 ? ScrollBarVisibility.Auto : ScrollBarVisibility.Hidden, HorizontalScrollBarVisibility = lines > 1 && isMono ? ScrollBarVisibility.Auto : ScrollBarVisibility.Hidden
        };
        if (isMono) Box.FontFamily = Ui.Mono;
        if (lines > 1) Box.MaxHeight = Math.Ceiling(size * 1.45 * lines);
        AutomationProperties.SetName(Box, hint);
        this.hint = Ui.Label(hint, size, Theme.Muted, false, false).With(h => (h.IsHitTestVisible, h.VerticalAlignment, h.Margin) = (false, VerticalAlignment.Top, new(2, 0, 0, 0)));
        Child = new Grid { Children = { this.hint, Box } };
        Box.TextChanged += (_, _) => { ShowHint(); changed?.Invoke(Box.Text); };
        ShowHint();
        if (!hasFrame) return;
        (CornerRadius, BorderThickness, Padding) = (new(7), new(1), new(8, 6, 8, 6));
        SetResourceReference(BackgroundProperty, Theme.Elevated);
        SetResourceReference(BorderBrushProperty, Theme.Edge);
        Box.GotKeyboardFocus += (_, _) => SetResourceReference(BorderBrushProperty, Theme.Accent);
        Box.LostKeyboardFocus += (_, _) => SetResourceReference(BorderBrushProperty, Theme.Edge);
        MouseLeftButtonDown += (_, e) => { Box.Focus(); e.Handled = true; }; // the padding belongs to the field
        Cursor = Cursors.IBeam;
    }

    public string Text { get => Box.Text; set { if (Box.Text != value) Box.Text = value; } }
    public string Hint { set { hint.Text = value; AutomationProperties.SetName(Box, value); } }
    private void ShowHint() => hint.ShowIf(Box.Text.Length == 0);
}

internal static class Parts
{
    /// A button that copies and shows a tick for a moment.
    public static Button Copy(Func<string> text, string? label, string? tip = null, double size = 13, double side = 24)
    {
        var (icon, done, words) = (Ui.Icon("copy", size), Ui.Icon("check", size, Theme.Good), label is null ? null : Ui.Label(label, 12, null, true, false));
        done.ShowIf(false);
        Button button = null!;
        var back = new DispatcherTimer { Interval = TimeSpan.FromSeconds(1.2) };
        void Show(bool isDone)
        {
            (icon.Visibility, done.Visibility) = isDone ? (Visibility.Collapsed, Visibility.Visible) : (Visibility.Visible, Visibility.Collapsed);
            words?.Text = isDone ? L("Copied", "已复制") : label!;
        }
        back.Tick += (_, _) => { back.Stop(); Show(false); };
        button = Ui.Button(Ui.Row(5, icon, done, words), () =>
        {
            if (!App.Clipboard.Write(text())) { Toast.Warn(L("Copy failed: another program is using the clipboard. Try again.", "复制失败：剪贴板正被其他程序占用，请再试一次")); return; }
            Show(true);
            back.Stop();
            back.Start();
        }, label is null ? "Quiet" : "Soft", tip ?? label);
        if (label is null) (button.Width, button.Height, button.Padding) = (side, side, default);
        return tip is null ? button : button.Tip(tip);
    }

    /// One of several values, in a list that drops down.
    public static ComboBox Choice<T>(string name, IEnumerable<(T Value, string Title)> choices, T now, Action<T> changed)
    {
        var box = new ComboBox { FontSize = 13, MinHeight = 32, VerticalContentAlignment = VerticalAlignment.Center };
        foreach (var (value, title) in choices)
        {
            box.Items.Add(new ComboBoxItem { Content = title, Tag = value });
            if (Equals(value, now)) box.SelectedIndex = box.Items.Count - 1;
        }
        AutomationProperties.SetName(box, name);
        box.SelectionChanged += (_, _) => { if (box.SelectedItem is ComboBoxItem { Tag: T value }) changed(value); };
        return box;
    }

    /// A field that shows only dots.
    public static PasswordBox Secret(string name, string now, Action<string> changed)
    {
        var box = new PasswordBox { Password = now, FontSize = 13, MinHeight = 32, VerticalContentAlignment = VerticalAlignment.Center };
        AutomationProperties.SetName(box, name);
        box.PasswordChanged += (_, _) => changed(box.Password);
        return box;
    }

    /// A small label with a dot in a color that says how much to trust something.
    public static Border Pill(string text, string color)
    {
        var dot = new Ellipse { Width = 6, Height = 6, VerticalAlignment = VerticalAlignment.Center };
        dot.SetResourceReference(Shape.FillProperty, color);
        return Ui.Box(Ui.Row(5, dot, Ui.Label(text, 11, Theme.Secondary, false, false)), Theme.Hover, 9, new(7, 2, 8, 2)).With(b => b.VerticalAlignment = VerticalAlignment.Center);
    }

    public static string Color(this TrustBadge badge) => badge switch { TrustBadge.IsolatedAnswer => Theme.Good, TrustBadge.RestrictedAgent => Theme.Warning, _ => Theme.Accent };

    /// Text that can be marked and copied.
    public static TextBox Selectable(string text, double size, string color)
    {
        var words = new TextBox { Style = (Style)Application.Current.FindResource("Bare"), Text = text, IsReadOnly = true, TextWrapping = TextWrapping.Wrap, FontSize = size };
        AutomationProperties.SetName(words, text);
        words.SetResourceReference(Control.ForegroundProperty, color);
        return words;
    }

    /// Asks before something that cannot be taken back, or that gives a program rights. Enter means no.
    public static bool Confirm(Window? owner, string question, string details, string yes)
    {
        System.Windows.Forms.Application.EnableVisualStyles();
        var (go, stop) = (new System.Windows.Forms.TaskDialogButton(yes), new System.Windows.Forms.TaskDialogButton(L("Cancel", "取消")));
        var page = new System.Windows.Forms.TaskDialogPage { Caption = "PopAllInOne", Heading = question, Text = details, Buttons = { go, stop }, DefaultButton = stop, AllowCancel = true };
        var window = owner is null ? 0 : new System.Windows.Interop.WindowInteropHelper(owner).Handle;
        return (window == 0 ? System.Windows.Forms.TaskDialog.ShowDialog(page) : System.Windows.Forms.TaskDialog.ShowDialog(window, page)) == go;
    }

    /// The menu of a button in a window with a frame. Windows' own, which arrows, letters and screen readers know.
    public static void Drop(Button from, IEnumerable<MenuEntry> entries)
    {
        var menu = new ContextMenu { PlacementTarget = from, Placement = System.Windows.Controls.Primitives.PlacementMode.Bottom, FontSize = 13 };
        foreach (var item in Items(entries)) menu.Items.Add(item);
        menu.IsOpen = true;
    }

    private static IEnumerable<object> Items(IEnumerable<MenuEntry> entries)
    {
        foreach (var entry in entries)
        {
            if (entry.IsSeparator) { yield return new Separator(); continue; }
            var item = new MenuItem { Header = entry.Title.Replace("_", "__"), InputGestureText = entry.Subtitle ?? "", IsEnabled = !entry.IsHeader && entry.CanRun, IsChecked = entry.IsChecked, Icon = entry.Icon is { } icon ? new Icon(icon, 14) : null };
            foreach (var child in Items(entry.Children)) item.Items.Add(child);
            item.Click += (_, e) => { if (!ReferenceEquals(e.OriginalSource, item)) return; entry.Run?.Invoke(); };
            yield return item;
        }
    }

    /// Something went wrong, with a way on.
    public static Border Problem(string text, params UIElement?[] ways)
    {
        var words = Selectable(text, 12, Theme.Warning);
        AutomationProperties.SetName(words, L("Error", "错误"));
        AutomationProperties.SetLiveSetting(words, AutomationLiveSetting.Assertive);
        return Ui.Box(Ui.Spread(8, Ui.Spread(0, words).With(d => d.Children.Insert(0, Ui.Icon("triangle-alert", 14, Theme.Warning).With(i => (i.VerticalAlignment, i.Margin) = (VerticalAlignment.Top, new(0, 1, 7, 0))))), ways), Theme.Elevated, 8, new(10, 8, 10, 8), Theme.Hairline);
    }

    /// A switch in the head of a panel: pinned, it stays when the user clicks elsewhere.
    public static Button Pin(bool isPinned, string tip, string off, Action toggle) =>
        Ui.IconButton("pin", isPinned ? off : tip, toggle, 13, 24, isPinned ? Theme.AccentText : Theme.Secondary).With(b => { if (isPinned) b.SetResourceReference(Control.BackgroundProperty, Theme.AccentSoft); });
}
