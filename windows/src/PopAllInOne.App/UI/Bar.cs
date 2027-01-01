using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Documents;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Threading;
using Windows.Win32.UI.Input.KeyboardAndMouse;
using static Windows.Win32.UI.Input.KeyboardAndMouse.VIRTUAL_KEY;
using Point = System.Drawing.Point;
using Rectangle = System.Drawing.Rectangle;

namespace PopAllInOne.App;

/// What a bar offers for a capture. The same for a selection, for recognized text and for the preview in the settings.
internal sealed class BarModel
{
    public required Capture Capture { get; init; }
    public required Settings Settings { get; init; }
    /// Replaced when an AI has found something better.
    public required IReadOnlyList<ActionItem> Actions { get; set; }
    public AiMenu AiMenu { get; init; } = new();
    public IReadOnlyList<AiChannel> Channels { get; init; } = [];
    /// What goes along when it is sent: "text 120 chars".
    public string Material { get; init; } = "";
    public TextStatistics? Statistics { get; init; }
    /// Gets an `ActionItem`, or what was picked for one: an `AiChannel`, a `SearchEngine`, a `NoteTarget` or a `TextTransform`.
    public Action<object> Run { get; init; } = _ => { };
    public Action? CopyStatistics { get; init; }
    /// What the ••• menu has beyond the actions. Asked when it opens.
    public Func<IReadOnlyList<MenuEntry>>? Extras { get; init; }
    /// The actions with a number, in the order of the buttons.
    public IReadOnlyList<ActionItem> Primary => ActionItem.Split(Actions, Settings.MaxPrimaryActions).Primary;

    // MARK: Menus

    /// What a button offers when the pointer rests on it. Empty: there is nothing to choose.
    public IReadOnlyList<MenuEntry> Choices(ActionItem action)
    {
        switch (action.Category)
        {
            case ActionCategory.AiMenu when !AiMenu.IsEmpty || Channels.Count > 0: return AiEntries();
            case ActionCategory.SearchMenu when Settings.SearchEngines.Where(e => e.IsUsable).ToList() is { Count: > 1 } engines:
                return [.. engines.Select(e => new MenuEntry(e.DisplayName, e.Icon, () => Run(e)) { Subtitle = e.IsApi ? L("Inline API", "API 浮窗") : null })];
            case ActionCategory.NoteMenu when Settings.EnabledNotes is { Count: > 1 } notes:
                return [.. notes.Select(n => new MenuEntry(n.DisplayName, n.Icon, () => Run(n)))];
            case ActionCategory.FolderMenu when action.Children.Count > 1:
                return [.. action.Children.SelectMany(c => c.Category == ActionCategory.FolderMenu ? [Of(c)] : new[] { MenuEntry.Separator, Of(c) })];
            default: return [];
        }
    }

    public string Tip(ActionItem action) => action.Category switch
    {
        ActionCategory.SearchMenu => L($"Search with {Settings.ActiveSearch.DisplayName}", $"{Settings.ActiveSearch.DisplayName} 搜索"),
        ActionCategory.NoteMenu => L($"Save to {Settings.ActiveNote.DisplayName}", $"收藏到 {Settings.ActiveNote.DisplayName}"),
        ActionCategory.TransformMenu => L("Text Transform: case, script conversion, line joins & formatting", "文本变换：大小写、简繁、合并断行与排版"),
        ActionCategory.Folder => L($"{action.Title} ({action.Children.Count} actions)", $"{action.Title}（{action.Children.Count} 个动作）"),
        _ => action.Title
    };

    /// The operations run on the preferred AI, best first. Which others there are is in "Send to".
    private List<MenuEntry> AiEntries()
    {
        var entries = new List<MenuEntry> { Of(ActionItem.AskQuestion()) };
        void Section(string? title, IReadOnlyList<ActionItem> items)
        {
            if (items.Count == 0) return;
            entries.Add(title is null ? MenuEntry.Separator : MenuEntry.Header(title));
            entries.AddRange(items.Select(Of));
        }
        Section(L($"Edit in Place · {AiMenu.InPlaceEngine}", $"直接改原文 · {AiMenu.InPlaceEngine}"), AiMenu.InPlace);
        Section(AiMenu.InPlace.Count == 0 ? null : L("Answer Separately", "另外回答"), [.. AiMenu.Recommended, .. AiMenu.Common]);
        Section(null, AiMenu.Custom);
        entries.Add(MenuEntry.Separator);
        entries.Add(Of(ActionItem.ManagePrompts));
        if (Channels.Count > 0)
            entries.Add(new(L("Send to", "发送到"), "paperplane")
            {
                Children = [.. Material.Length > 0 ? [MenuEntry.Header(L($"Sending: {Material}", $"本次发送：{Material}"))] : Array.Empty<MenuEntry>(),
                    .. Channels.Select(c => new MenuEntry(c.Title, c.Icon, () => Run(c)) { Subtitle = $"{c.Badge.Title()} · {c.Subtitle}" })]
            });
        return entries;
    }

    private MenuEntry Of(ActionItem action) => new(action.Title, action.Icon, () => Run(action));

    public IReadOnlyList<MenuEntry> FolderEntries(ActionItem folder) => [.. folder.Children.Select(Of)];

    public static IReadOnlyList<MenuEntry> TransformEntries(bool hasLines, Action<TextTransform> run)
    {
        TextTransform[][] groups =
        [
            [TextTransform.Uppercase, TextTransform.Lowercase, TextTransform.TitleCase, TextTransform.CamelCase, TextTransform.SnakeCase, TextTransform.KebabCase],
            [TextTransform.PanguSpacing, TextTransform.ToTraditionalChinese, TextTransform.ToSimplifiedChinese],
            // They only mean something for several lines.
            hasLines ? [TextTransform.JoinLines, TextTransform.CollapseWhitespace, TextTransform.SortLines, TextTransform.DeduplicateLines] : [TextTransform.CollapseWhitespace],
            [TextTransform.WrapMarkdownBold, TextTransform.WrapInlineCode, TextTransform.WrapCodeBlock, TextTransform.WrapChineseQuotes, TextTransform.WrapCornerBrackets]
        ];
        return [.. groups.SelectMany((group, i) => (i == 0 ? Array.Empty<MenuEntry>() : [MenuEntry.Separator]).Concat(group.Select(op => new MenuEntry(op.Title(), op.Icon(), () => run(op)))))];
    }

    public bool HasMore => ActionItem.Split(Actions, Settings.MaxPrimaryActions).Overflow.Count > 0 || Extras is not null;

    public IReadOnlyList<MenuEntry> MoreEntries()
    {
        var entries = new List<MenuEntry>();
        if (Statistics is { } statistics && CopyStatistics is { } copy) entries.AddRange([new(statistics.Badge, "hash", copy), MenuEntry.Separator]);
        foreach (var action in ActionItem.Split(Actions, Settings.MaxPrimaryActions).Overflow)
            entries.Add(action.Category switch
            {
                ActionCategory.Folder => Of(action) with { Children = FolderEntries(action), Run = null },
                ActionCategory.TransformMenu => Of(action) with { Children = TransformEntries(Capture.Text?.Contains('\n') == true, op => Run(op)), Run = null },
                ActionCategory.NoteMenu when Settings.EnabledNotes is { Count: > 1 } notes => Of(action) with { Children = Choices(action), Run = null },
                ActionCategory.NoteMenu => Of(action) with { Title = Tip(action) },
                ActionCategory.FolderMenu when Choices(action) is { Count: > 0 } openers => Of(action) with { Title = L("Open Folder", "打开文件夹"), Children = openers, Run = null },
                _ => Of(action)
            });
        if (Extras?.Invoke() is { Count: > 0 } extras)
        {
            if (entries.Count > 0) entries.Add(MenuEntry.Separator);
            entries.AddRange(extras);
        }
        return entries;
    }
}

/// The row of buttons.
internal sealed class BarView : StackPanel
{
    private const double Height_ = 32, Side = 9;

    private readonly BarModel model;
    private readonly List<(Button Button, Border? Number)> buttons = [];
    private readonly DispatcherTimer rest = new() { Interval = TimeSpan.FromMilliseconds(220) };
    private Action? onRest;
    private int highlighted = -1;

    /// `showsNumbers`: it was summoned with the keyboard. `moves`: the ••• button is also the handle of its window.
    public BarView(BarModel model, bool showsNumbers = false, bool showsBadge = false, Floating? moves = null)
    {
        this.model = model;
        Orientation = Orientation.Horizontal;
        ActionItem? last = null;
        foreach (var action in model.Primary)
        {
            // What only this selection offers stands apart from the buttons that are always there.
            if (last is { IsContextual: false } && action.IsContextual) Children.Add(Ui.Line(true, Height_ * 0.45).Pad(2, 0, 2, 0));
            this.Put(Button(action, showsNumbers && buttons.Count < 9 ? buttons.Count + 1 : null), 2);
            last = action;
        }
        if (model.HasMore) this.Put(More(moves), 2);
        if (showsBadge && model.Statistics is { IsWorthBadge: true } statistics)
        {
            Children.Add(Ui.Line(true, Height_ * 0.45).Pad(3, 0, 3, 0));
            var badge = Ui.Button(Ui.Label(statistics.Badge, 12, Theme.Secondary, true, false), () => model.CopyStatistics?.Invoke(), "Quiet", L($"Word Count: {statistics.Badge}", $"字数统计：{statistics.Badge}")).Unfocusable();
            (badge.Height, badge.Padding) = (Height_, new(6, 0, 6, 0));
            Ui.SetCorner(badge, new(10));
            Children.Add(badge.Tip(L("Copy Detailed Word Count", "复制详细字数统计"), true));
        }
        rest.Tick += (_, _) => { rest.Stop(); onRest?.Invoke(); };
        Unloaded += (_, _) => rest.Stop();
    }

    /// The button that Enter presses. Below zero: none.
    public int Highlighted
    {
        get => highlighted;
        set
        {
            if (highlighted >= 0 && highlighted < buttons.Count) Highlight(buttons[highlighted], false);
            highlighted = value;
            if (value >= 0 && value < buttons.Count) Highlight(buttons[value], true);
        }
    }

    private static void Highlight((Button Button, Border? Number) b, bool isOn)
    {
        if (isOn) { b.Button.SetResourceReference(Control.BackgroundProperty, Theme.AccentSoft); b.Button.SetResourceReference(Control.BorderBrushProperty, Theme.Accent); }
        else { b.Button.ClearValue(Control.BackgroundProperty); b.Button.ClearValue(Control.BorderBrushProperty); }
        if (b.Number is not { } number) return;
        number.SetResourceReference(Border.BackgroundProperty, isOn ? Theme.Accent : Theme.Elevated);
        ((TextBlock)number.Child).Ink(isOn ? Theme.OnAccent : Theme.Secondary);
    }

    private Button Button(ActionItem action, int? number)
    {
        var isNamed = action.IsContextual || action.Category == ActionCategory.AiMenu;
        FrameworkElement picture = action.Swatch is { } color ? Swatch(color, 14) : Menu.Badge(action.Icon, 15, true);
        var content = new Grid { Children = { Ui.Row(5, picture, isNamed ? Ui.Label(action.Title, 13, null, true, false).With(l => l.MaxWidth = 240) : null).Pad(Side - 1, 0, Side - 1, 0) } };
        var choices = model.Choices(action);
        if (choices.Count > 0)
        {
            var dot = new System.Windows.Shapes.Ellipse { Width = 3, Height = 3, HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Bottom, Margin = new(0, 0, 4, 4) };
            dot.SetResourceReference(System.Windows.Shapes.Shape.FillProperty, Theme.Muted);
            content.Children.Add(dot);
        }
        Border? digit = null;
        if (number is { } n)
        {
            digit = Ui.Box(Ui.Label(n.ToString(), 10, Theme.Secondary, true, false).With(l => l.HorizontalAlignment = HorizontalAlignment.Center), Theme.Elevated, 3.5);
            (digit.MinWidth, digit.Height, digit.HorizontalAlignment, digit.VerticalAlignment, digit.Margin) = (12, 13, HorizontalAlignment.Right, VerticalAlignment.Top, new(0, -4, -4, 0));
            content.Children.Add(digit);
        }
        var button = Ui.Button(content, () => { rest.Stop(); Menu.CloseAll(); model.Run(action); }, "Quiet", action.Title).Unfocusable();
        AutomationProperties.SetAutomationId(button, action.Id);
        (button.Height, button.HorizontalContentAlignment, button.VerticalContentAlignment, content.Height) = (Height_, HorizontalAlignment.Stretch, VerticalAlignment.Stretch, Height_ - 2);
        Ui.SetCorner(button, new(10));
        if (action.IsContextual) button.Ink(Theme.AccentText);
        if (choices.Count == 0) button.Tip(model.Tip(action), true);
        button.MouseEnter += (_, _) =>
        {
            if (!ReferenceEquals(Menu.Of, button)) Menu.CloseAll();
            if (choices.Count == 0 || Mouse.LeftButton == MouseButtonState.Pressed) return;
            onRest = () => { if (button.IsMouseOver) Menu.Open(model.Choices(action), OnScreen(button), Window.GetWindow(this), button, true); };
            rest.Stop();
            rest.Start();
        };
        button.MouseLeave += (_, _) => rest.Stop();
        button.PreviewMouseLeftButtonDown += (_, _) => rest.Stop();
        buttons.Add((button, digit));
        return button;
    }

    private Button More(Floating? moves)
    {
        Button button = null!;
        void Open() => Menu.Open(model.MoreEntries(), OnScreen(button), Window.GetWindow(this), button, false, OnScreen(this));
        button = Ui.Button(Ui.Icon("more-horizontal", 15, null, true), Open, "Quiet", L("More Actions", "更多动作")).Unfocusable();
        AutomationProperties.SetAutomationId(button, "more");
        (button.Height, button.Padding) = (Height_, new(Side - 1, 0, Side - 1, 0));
        Ui.SetCorner(button, new(10));
        button.MouseEnter += (_, _) => { rest.Stop(); if (!ReferenceEquals(Menu.Of, button)) Menu.CloseAll(); };
        if (moves is not null) button.PreviewMouseLeftButtonDown += (_, e) => { e.Handled = true; moves.Drag(Open); };
        return button.Tip(moves is null ? L("More Actions", "更多动作") : L("More Actions · Drag to move the bar", "更多动作 · 按住可拖动位置"), true);
    }

    /// Opens what the button of `action` offers, below it. For the keyboard, and for actions that are menus.
    public void OpenMenu(ActionItem action, IReadOnlyList<MenuEntry> entries)
    {
        var at = model.Primary.ToList().FindIndex(a => a.Id == action.Id);
        if (at >= 0) Menu.Open(entries, OnScreen(buttons[at].Button), Window.GetWindow(this), buttons[at].Button, false, OnScreen(this));
        else Menu.Open(entries, OnScreen(this), Window.GetWindow(this));
    }

    public static FrameworkElement Swatch(string color, double size)
    {
        var circle = new System.Windows.Shapes.Ellipse { Width = size, Height = size, StrokeThickness = 1, VerticalAlignment = VerticalAlignment.Center };
        circle.SetResourceReference(System.Windows.Shapes.Shape.StrokeProperty, Theme.Edge);
        try { circle.Fill = (Brush)new BrushConverter().ConvertFromInvariantString(color)!; } catch (FormatException) { }
        return circle;
    }

    /// In pixels.
    public static Rectangle OnScreen(FrameworkElement e)
    {
        if (PresentationSource.FromVisual(e) is null) return new(Screens.Pointer, new(1, 1));
        var (a, b) = (e.PointToScreen(default), e.PointToScreen(new(e.ActualWidth, e.ActualHeight)));
        return new((int)a.X, (int)a.Y, Math.Max(1, (int)(b.X - a.X)), Math.Max(1, (int)(b.Y - a.Y)));
    }
}

/// The bar next to a selection, or the card with recognized text and the bar at its bottom.
internal sealed class BarWindow : Floating
{
    private const int MaxFound = 8;

    private readonly bool isByKeyboard;
    private readonly StackPanel stack = new();
    private readonly TextCard? card;
    private BarView view = null!;
    private FrameworkElement? below;
    /// Read on the thread of the input.
    private volatile bool isFiltering, isFresh = true;
    private string query = "";
    /// What the user typed to search the actions. It is the start of a question when nothing fits.
    public string? Query => isFiltering && query.Length > 0 ? query : null;
    private int at;

    public BarModel Model { get; }
    public Capture Capture { get; set; }
    /// The rules for its place next to the selection.
    public BarPlace Spot { get; }
    /// What it must not cover when it comes up.
    public IReadOnlyList<Rectangle> Obstacles { get; set; } = [];
    private Rectangle? last;
    /// The website and the app, the most exact first.
    public IReadOnlyList<string> Places { get; set; } = [];
    public string? Website { get; set; }

    public BarWindow(BarModel model, bool isByKeyboard, BarPlace spot, TextCard? card = null)
    {
        (Model, Capture, Spot, this.isByKeyboard, this.card) = (model, model.Capture, spot, isByKeyboard, card);
        Content = stack;
        Build();
        if (isByKeyboard) view.Highlighted = 0;
        Place = size => (last = last is { } old ? spot.Resized(old, size) : spot.Frame(size, Obstacles)).Value;
        if (isByKeyboard) ContentRendered += (_, _) => { if (!IsLeaving) KeyTakers.Add(this); };
    }

    public void MoveTo(Rectangle frame)
    {
        (last, FixedAt) = (frame, null);
        SlideTo(frame.Location);
    }

    public override void Away(bool isKey) => Leave();

    private bool IsSelection => Model.Capture.Source is CaptureSource.MouseSelection or CaptureSource.KeyboardSelection;

    private void Build()
    {
        stack.Children.Clear();
        view = new(Model, isByKeyboard, Model.Settings.ShowsWordCountBadge && card is null, IsSelection ? this : null);
        if (card is null) stack.Children.Add(Ui.Surface(view.Pad(2, 2, 2, 2), 13).With(s => s.HorizontalAlignment = HorizontalAlignment.Center));
        else
        {
            card.Bar = Model.Actions.Count > 0 ? view : null;
            stack.Children.Add(Ui.Surface(card, 10));
        }
        ShowBelow();
    }

    /// Puts other actions on the bar, unless the user is about to press one.
    public bool Replace(IReadOnlyList<ActionItem> actions)
    {
        if (IsLeaving || IsMouseOver || Menu.IsOpen || isFiltering || isByKeyboard && view.Highlighted != 0) return false;
        Model.Actions = actions;
        Build();
        if (isByKeyboard) view.Highlighted = 0;
        return true;
    }

    public void OpenMenu(ActionItem action, IReadOnlyList<MenuEntry> entries) => view.OpenMenu(action, entries);

    // MARK: Keys

    private static readonly HashSet<VIRTUAL_KEY> Modifiers = [VK_SHIFT, VK_LSHIFT, VK_RSHIFT, VK_CONTROL, VK_LCONTROL, VK_RCONTROL, VK_MENU, VK_LMENU, VK_RMENU, VK_LWIN, VK_RWIN, VK_CAPITAL];
    public static bool IsModifier(VIRTUAL_KEY key) => Modifiers.Contains(key);

    /// Letters as they are on the keys: an input method must not take part, and titles are also found by their pinyin.
    private static char? Letter(VIRTUAL_KEY key) => key switch
    {
        >= VK_A and <= VK_Z => (char)('a' + (key - VK_A)), >= VK_0 and <= VK_9 => (char)('0' + (key - VK_0)), >= VK_NUMPAD0 and <= VK_NUMPAD9 => (char)('0' + (key - VK_NUMPAD0)),
        VK_SPACE => ' ', VK_OEM_2 or VK_DIVIDE => '/', VK_OEM_MINUS or VK_SUBTRACT => '-', _ => null
    };

    public override bool WantsKey(VIRTUAL_KEY key, KeyModifiers held)
    {
        if (!isByKeyboard || IsModifier(key)) return false;
        // The keys that summoned it may still be down, and repeat.
        if ((held & ~KeyModifiers.Shift) != 0) return isFresh;
        isFresh = false;
        return isFiltering || key is VK_ESCAPE or VK_LEFT or VK_RIGHT or VK_RETURN or VK_TAB || Letter(key) is not (null or ' ' or '-');
    }

    public override void OnKey(VIRTUAL_KEY key, KeyModifiers held)
    {
        if ((held & ~KeyModifiers.Shift) != 0) return;
        if (isFiltering) { Filter(key); return; }
        var count = Model.Primary.Count;
        switch (key)
        {
            case VK_ESCAPE: Leave(); break;
            case VK_LEFT when count > 0: view.Highlighted = (view.Highlighted - 1 + count) % count; break;
            case VK_RIGHT or VK_TAB when count > 0: view.Highlighted = (view.Highlighted + (held.HasFlag(KeyModifiers.Shift) && key == VK_TAB ? count - 1 : 1)) % count; break;
            case VK_RETURN when count > 0: Model.Run(Model.Primary[Math.Max(0, view.Highlighted)]); break;
            default:
                if (Letter(key) is not { } c) break;
                if (c is >= '1' and <= '9') { if (c - '1' < count) Model.Run(Model.Primary[c - '1']); break; }
                if (c == '0') break;
                (isFiltering, query, at) = (true, c == '/' ? "" : c.ToString(), 0);
                ShowBelow();
                break;
        }
    }

    /// All actions by name: letters narrow the list down, the arrows move, Enter runs, Esc goes back.
    private void Filter(VIRTUAL_KEY key)
    {
        var found = Found();
        switch (key)
        {
            case VK_ESCAPE: isFiltering = false; break;
            case VK_BACK when query.Length == 0: isFiltering = false; break;
            case VK_BACK: (query, at) = (query[..^1], 0); break;
            case VK_DOWN or VK_TAB: at = Math.Min(at + 1, Math.Max(0, found.Count - 1)); break;
            case VK_UP: at = Math.Max(0, at - 1); break;
            case VK_RETURN: if (at < found.Count) Model.Run(found[at]); return;
            default: if (Letter(key) is { } c) (query, at) = (query + c, 0); break;
        }
        ShowBelow();
    }

    private List<ActionItem> Found()
    {
        var found = ActionSearch.Filter(Model.Actions, query);
        return query.Length == 0 || Model.Actions.All(a => a.Id != "builtin.ask_ai") ? [.. found.Take(MaxFound)] : [.. found.Take(MaxFound - 1), ActionItem.AskQuestion(query)];
    }

    /// The hint, or the list of what was found.
    private void ShowBelow()
    {
        if (!isByKeyboard) return;
        if (below is not null) stack.Children.Remove(below);
        below = isFiltering ? List() : Ui.Surface(Ui.Label(L("1–9 Direct · ←→ Navigate · Type letters or / to search all actions", "1–9 直达 · ←→ 选择 · 输入字母、拼音或 / 搜索全部动作"), 11, Theme.Secondary, false, false).Pad(10, 4, 10, 4), 12);
        (below.HorizontalAlignment, below.Margin) = (HorizontalAlignment.Center, new(BarPlacement.Margin, 6 - 2 * BarPlacement.Margin + BarPlacement.Margin, BarPlacement.Margin, BarPlacement.Margin));
        stack.Children.Add(below);
    }

    private Grid List()
    {
        var found = Found();
        var head = Ui.Spread(6, Ui.Row(6, Ui.Icon("search", 12, null, true), Ui.Label(query.Length == 0 ? L("Type action name…", "输入名称或拼音首字母…") : query, 13, query.Length == 0 ? Theme.Muted : null, false, false)), Ui.Label("↑↓ ↩ · Esc", 10, Theme.Muted, false, false));
        var list = Ui.Column(2, head.Pad(8, 5, 8, 5), found.Count == 0 ? Ui.Label(L("No matching actions", "没有匹配的动作"), 12, Theme.Secondary).Pad(8, 6, 8, 6) : null);
        foreach (var (action, i) in found.Select((a, i) => (a, i)))
        {
            var row = Ui.Button(Ui.Row(8, Menu.Badge(action.Icon, 14), Ui.Label(action.Title, 13, null, false, false)), () => Model.Run(action), "Quiet", action.Title).Unfocusable();
            (row.Height, row.Padding, row.HorizontalContentAlignment) = (28, new(8, 0, 8, 0), HorizontalAlignment.Left);
            if (i == at) row.SetResourceReference(BackgroundProperty, Theme.AccentSoft);
            list.Put(row, 2);
        }
        list.Width = 270;
        return Ui.Surface(list.Pad(5, 5, 5, 5), 10);
    }
}

/// Recognized text that can be corrected before it is used.
internal sealed class TextCard : StackPanel
{
    private readonly TextBox box;
    private readonly Border foot = new();
    private readonly Button edit, done;
    private readonly Action<string> changed;

    /// `engine`: what read it, when that was not this computer.
    public TextCard(string text, string? engine, Action<string> changed, Action? toPicture, Action close)
    {
        this.changed = changed;
        box = new TextBox
        {
            Style = (Style)Application.Current.FindResource("Bare"), Text = text, FontSize = 13, TextWrapping = TextWrapping.Wrap, AcceptsReturn = true, IsReadOnly = true, Focusable = false,
            MinHeight = 22, MaxHeight = 120, VerticalScrollBarVisibility = ScrollBarVisibility.Auto, Cursor = Cursors.Hand
        };
        AutomationProperties.SetName(box, L("Recognized Text", "识别文字"));
        Block.SetLineHeight(box, 20);
        // As wide as the text wants, within reason. A longer bar widens the card.
        box.Loaded += (_, _) => box.MinWidth = Math.Clamp(Longest(text) + 14, 306, 336);
        box.TextChanged += (_, _) => { if (!box.IsReadOnly) this.changed(box.Text); };
        box.PreviewMouseLeftButtonDown += (_, _) => Edit();
        box.PreviewKeyDown += (_, e) =>
        {
            if (e.Key == Key.Return && Keyboard.Modifiers == ModifierKeys.Control || e.Key == Key.Escape && !box.IsReadOnly) { e.Handled = true; Done(); }
        };
        edit = Ui.IconButton("pencil", L("Edit Recognized Text", "修改识别文字"), Edit, 13, 24).Unfocusable();
        done = Ui.IconButton("check", L("Done Editing (Ctrl+Enter)", "完成修改（Ctrl+Enter）"), Done, 13, 24, Theme.AccentText).Unfocusable();
        done.ShowIf(false);
        var head = Ui.Spread(2, engine is null ? new Border() : Ui.Label(engine, 10, Theme.AccentText, false, false), done, edit,
            toPicture is null ? null : Ui.IconButton("image", L("Switch to Screenshot Card", "转为图片卡处理该区域"), toPicture, 13, 24).Unfocusable(), Ui.IconButton("x", L("Close OCR Result", "关闭识别结果"), close, 13, 24).Unfocusable());
        Children.Add(head.Pad(12, 6, 8, 2));
        Children.Add(box.Pad(12, 0, 12, 8).Tip(L("Click to edit recognized text directly", "可直接在这里改正识别错字")));
        Children.Add(foot);
    }

    public BarView? Bar
    {
        set => foot.Child = value is null ? null : Ui.Column(0, Ui.Line(), value.With(v => v.HorizontalAlignment = HorizontalAlignment.Center).Pad(6, 4, 6, 4));
    }

    private double Longest(string text)
    {
        var type = new Typeface(box.FontFamily, box.FontStyle, box.FontWeight, box.FontStretch);
        return TextTransformations.Head(text, 2000).Split('\n').Max(line => new FormattedText(line, System.Globalization.CultureInfo.CurrentCulture, FlowDirection.LeftToRight, type, 13, Brushes.Black, 1).Width);
    }

    private void Edit()
    {
        if (!box.IsReadOnly) return;
        (box.IsReadOnly, box.Focusable, box.Cursor) = (false, true, Cursors.IBeam);
        (edit, done).Swap(false);
        (Window.GetWindow(this) as Floating)?.LetTypingIn();
        box.Focus();
    }

    private void Done()
    {
        changed(box.Text);
        (box.IsReadOnly, box.Focusable, box.Cursor) = (true, false, Cursors.Hand);
        (edit, done).Swap(true);
    }
}

file static class Pair
{
    public static void Swap(this (UIElement A, UIElement B) pair, bool showsA) { pair.A.ShowIf(showsA); pair.B.ShowIf(!showsA); }
}
