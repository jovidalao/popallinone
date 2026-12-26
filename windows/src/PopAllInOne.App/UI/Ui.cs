using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Data;
using System.Windows.Documents;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Media.Effects;

namespace PopAllInOne.App;

/// Short ways to write down a piece of the interface. Sizes are in units of 1/96 inch.
public static class Ui
{
    // MARK: What the styles read from a button

    public static readonly DependencyProperty CornerProperty = Attach("Corner", new CornerRadius(6));
    public static readonly DependencyProperty HoverBrushProperty = Attach<Brush?>("HoverBrush", null);
    public static readonly DependencyProperty PressedBrushProperty = Attach<Brush?>("PressedBrush", null);
    public static readonly DependencyProperty VeilMarginProperty = Attach("VeilMargin", new Thickness(-1));

    public static CornerRadius GetCorner(DependencyObject o) => (CornerRadius)o.GetValue(CornerProperty);
    public static void SetCorner(DependencyObject o, CornerRadius v) => o.SetValue(CornerProperty, v);
    public static Brush? GetHoverBrush(DependencyObject o) => (Brush?)o.GetValue(HoverBrushProperty);
    public static void SetHoverBrush(DependencyObject o, Brush? v) => o.SetValue(HoverBrushProperty, v);
    public static Brush? GetPressedBrush(DependencyObject o) => (Brush?)o.GetValue(PressedBrushProperty);
    public static void SetPressedBrush(DependencyObject o, Brush? v) => o.SetValue(PressedBrushProperty, v);
    public static Thickness GetVeilMargin(DependencyObject o) => (Thickness)o.GetValue(VeilMarginProperty);
    public static void SetVeilMargin(DependencyObject o, Thickness v) => o.SetValue(VeilMarginProperty, v);

    private static DependencyProperty Attach<T>(string name, T value) => DependencyProperty.RegisterAttached(name, typeof(T), typeof(Ui), new FrameworkPropertyMetadata(value));

    // MARK: Text

    public static readonly FontFamily Font = new("Segoe UI Variable Text, Segoe UI, Microsoft YaHei UI");
    public static readonly FontFamily Mono = new("Cascadia Mono, Consolas, Microsoft YaHei UI");

    /// `color`: one of the names in `Theme`.
    public static TextBlock Label(string text, double size = 13, string? color = null, bool isBold = false, bool wraps = true) => new TextBlock
    {
        Text = text, FontSize = size, FontWeight = isBold ? FontWeights.SemiBold : FontWeights.Normal, TextWrapping = wraps ? TextWrapping.Wrap : TextWrapping.NoWrap,
        TextTrimming = wraps ? TextTrimming.None : TextTrimming.CharacterEllipsis, VerticalAlignment = VerticalAlignment.Center
    }.Ink(color);

    public static T Ink<T>(this T element, string? color) where T : FrameworkElement
    {
        if (color is not null) element.SetResourceReference(TextElement.ForegroundProperty, color);
        return element;
    }

    public static Icon Icon(string name, double size = 15, string? color = null, bool isBold = false) => new Icon(name, size, isBold).Ink(color);

    // MARK: Boxes

    public static StackPanel Row(double gap, params UIElement?[] children) => Stack(Orientation.Horizontal, gap, children);
    public static StackPanel Column(double gap, params UIElement?[] children) => Stack(Orientation.Vertical, gap, children);

    private static StackPanel Stack(Orientation direction, double gap, IEnumerable<UIElement?> children)
    {
        var stack = new StackPanel { Orientation = direction };
        foreach (var child in children.OfType<UIElement>()) stack.Put(child, gap);
        return stack;
    }

    /// Adds a child with some space before it.
    public static void Put(this StackPanel stack, UIElement child, double gap)
    {
        if (stack.Children.Count > 0 && child is FrameworkElement e && gap != 0)
        {
            var m = e.Margin;
            e.Margin = stack.Orientation == Orientation.Horizontal ? new(m.Left + gap, m.Top, m.Right, m.Bottom) : new(m.Left, m.Top + gap, m.Right, m.Bottom);
        }
        stack.Children.Add(child);
    }

    /// The first part takes the room that the others leave.
    public static DockPanel Spread(double gap, UIElement main, params UIElement?[] atEnd)
    {
        var panel = new DockPanel();
        foreach (var child in atEnd.OfType<FrameworkElement>().Reverse())
        {
            var m = child.Margin;
            child.Margin = new(m.Left + gap, m.Top, m.Right, m.Bottom);
            DockPanel.SetDock(child, Dock.Right);
            panel.Children.Add(child);
        }
        panel.Children.Add(main);
        return panel;
    }

    public static Border Box(UIElement? child, string? color = null, double corner = 0, Thickness padding = default, string? edge = null)
    {
        var box = new Border { Child = child, CornerRadius = new(corner), Padding = padding };
        if (color is not null) box.SetResourceReference(Border.BackgroundProperty, color);
        if (edge is not null) { box.BorderThickness = new(1); box.SetResourceReference(Border.BorderBrushProperty, edge); }
        return box;
    }

    /// The surface of everything that floats, with its shadow, which needs `BarPlacement.Margin` around it.
    public static Grid Surface(UIElement content, double corner)
    {
        var shadow = Box(null, Theme.Surface, corner);
        shadow.Effect = new DropShadowEffect { BlurRadius = 9, ShadowDepth = 1.5, Direction = 270, Opacity = 0.26 };
        shadow.IsHitTestVisible = false;
        var face = Box(content, Theme.Surface, corner, default, Theme.Edge);
        RenderOptions.SetClearTypeHint(face, ClearTypeHint.Enabled); // what is behind it is no longer transparent
        return new() { Margin = new(BarPlacement.Margin), Children = { shadow, face } };
    }

    public static FrameworkElement Line(bool isUpright = false, double length = double.NaN)
    {
        var line = isUpright ? new System.Windows.Shapes.Rectangle { Width = 1, Height = length } : new System.Windows.Shapes.Rectangle { Height = 1, Width = length };
        line.SnapsToDevicePixels = true;
        line.SetResourceReference(System.Windows.Shapes.Shape.FillProperty, Theme.Hairline);
        return line;
    }

    public static ScrollViewer Scroll(UIElement content, bool isWide = false) => new()
    {
        Content = content, VerticalScrollBarVisibility = ScrollBarVisibility.Auto, HorizontalScrollBarVisibility = isWide ? ScrollBarVisibility.Auto : ScrollBarVisibility.Disabled, Focusable = false
    };

    public static T With<T>(this T element, Action<T> edit) { edit(element); return element; }
    public static T Pad<T>(this T element, double left, double top, double right, double bottom) where T : FrameworkElement { element.Margin = new(left, top, right, bottom); return element; }
    public static void ShowIf(this UIElement element, bool isShown) => element.Visibility = isShown ? Visibility.Visible : Visibility.Collapsed;

    // MARK: Buttons

    /// `look`: Quiet, Soft, Main, Danger or Link.
    public static Button Button(object content, Action run, string look = "Soft", string? name = null)
    {
        var button = new Button { Content = content, Style = (Style)Application.Current.FindResource(look) };
        if (name is not null || content is string) AutomationProperties.SetName(button, name ?? (string)content);
        button.Click += (_, _) => run();
        return button;
    }

    /// A small button that shows only an icon. Its tip says what it does.
    public static Button IconButton(string icon, string tip, Action run, double size = 14, double side = 26, string color = Theme.Secondary) =>
        Button(Icon(icon, size), run, "Quiet", Title(tip)).With(b => (b.Width, b.Height, b.Padding) = (side, side, default)).Ink(color).Tip(tip);

    /// For a window that must not take the keyboard: a click on something that can have the focus would bring it to the front.
    public static T Unfocusable<T>(this T element) where T : UIElement { element.Focusable = false; return element; }

    /// "Title · hint · hint": the hints go in a quieter second line.
    public static T Tip<T>(this T element, string text, bool isAbove = false) where T : FrameworkElement
    {
        var rest = text.Split(" · ", 2);
        var content = Column(1, Label(rest[0], 12, null, true), rest.Length > 1 ? Label(rest[1], 11, Theme.Secondary) : null);
        element.ToolTip = new ToolTip { Style = (Style)Application.Current.FindResource("Tip"), Content = content, FontFamily = Font, Placement = isAbove ? PlacementMode.Top : PlacementMode.Bottom };
        ToolTipService.SetInitialShowDelay(element, 250);
        ToolTipService.SetBetweenShowDelay(element, 400);
        ToolTipService.SetShowsToolTipOnKeyboardFocus(element, false);
        return element;
    }

    private static string Title(string tip) => tip.Split(" · ", 2)[0];

    public static ToggleButton Switch(string name, bool isOn, Action<bool> changed)
    {
        var button = new ToggleButton { Style = (Style)Application.Current.FindResource("Switch"), IsChecked = isOn };
        AutomationProperties.SetName(button, name);
        button.Click += (_, _) => changed(button.IsChecked == true);
        return button;
    }

    public static Border Segments<TValue>(IEnumerable<(TValue Value, object Content)> choices, TValue chosen, Action<TValue> changed)
    {
        var (row, group) = (new StackPanel { Orientation = Orientation.Horizontal }, Guid.NewGuid().ToString());
        foreach (var (value, content) in choices)
        {
            var one = new RadioButton { Style = (Style)Application.Current.FindResource("Segment"), Content = content, GroupName = group, IsChecked = Equals(value, chosen), FontSize = 12 };
            one.Checked += (_, _) => changed(value);
            row.Children.Add(one);
        }
        return Box(row, Theme.Hover, 8, new(2));
    }

    // MARK: Motion

    /// Moves a value to `to`. Without animations it is there at once.
    public static void Animate(this UIElement element, DependencyProperty property, double to, double seconds, Action? done = null, double? from = null) => Animate((IAnimatable)element, property, to, seconds, done, from);

    public static void Animate(IAnimatable target, DependencyProperty property, double to, double seconds, Action? done = null, double? from = null)
    {
        // The curve of the Mac app: fast at first, then settling.
        var way = new DoubleAnimationUsingKeyFrames { Duration = TimeSpan.FromSeconds(Theme.IsStill ? 0 : seconds) };
        if (from is { } start) way.KeyFrames.Add(new DiscreteDoubleKeyFrame(start, KeyTime.FromTimeSpan(default)));
        way.KeyFrames.Add(new SplineDoubleKeyFrame(to, KeyTime.FromPercent(1), new(0.16, 1, 0.3, 1)));
        if (done is not null) way.Completed += (_, _) => done();
        target.BeginAnimation(property, way);
    }

    // MARK: Errors

    /// Starts something that takes a while. What goes wrong is shown, never lost.
    public static async void Go(Func<Task> work)
    {
        try { await work(); }
        catch (OperationCanceledException) { }
        catch (Exception e) { Toast.Show(e is PopException ? e.Message : L($"Something went wrong: {e.Message}", $"出错了：{e.Message}"), Toast.Kind.Warning, 5); Trace.Note(e); }
    }
}
