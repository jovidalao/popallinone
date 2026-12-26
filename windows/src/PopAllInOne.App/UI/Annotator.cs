using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using Rectangle = System.Drawing.Rectangle;

namespace PopAllInOne.App;

/// Draws on one screenshot. The original stays locked, with no export and no dragging, until `close` has taken the result.
internal sealed class Annotator : Floating
{
    private const double MinWidth_ = 600;

    /// Gets the new picture, or null when nothing changed, and whether to copy it. False: it could not be saved, and the editor stays.
    private readonly Func<Pixels?, bool, bool> close;
    private readonly MarkEditor editor;
    private readonly double width, height;
    private readonly TextBlock hint = Ui.Label("", 12, Theme.Secondary, false, false);
    private readonly Spinner looking = new(12);
    private readonly Grid canvas;
    private readonly Image mosaic = new() { Stretch = Stretch.Fill, IsHitTestVisible = false };
    private readonly Sheet covers, marks;
    private readonly TextBox field;
    private readonly Dictionary<MarkTool, Button> tools = [];
    private readonly Button undo;
    private readonly CancellationTokenSource gone = new();
    private Mark? drawn, moving;
    private Point? pressed;
    private bool isClosed;

    public Annotator(MarkEditor editor, Rectangle about, Func<Pixels?, bool, bool> close) : base(true)
    {
        (this.editor, this.close, CanBeMoved) = (editor, close, true);
        var (area, scale) = (Screens.AreaAt(about.Middle()), Screens.ScaleAt(about.Middle()));
        // As large as on the screen, small ones up to twice that, and all of it on the screen.
        var (w, h) = (Math.Max(editor.Picture.Width / scale, 1), Math.Max(editor.Picture.Height / scale, 1));
        var zoom = Math.Min(Math.Min(area.Width / scale * 0.9 / w, (area.Height / scale * 0.92 - 130) / h), Math.Max(1, Math.Min(2, 560 / w)));
        (width, height) = (w * zoom, h * zoom);
        Place = size => new(area.X + (area.Width - size.Width) / 2, area.Y + (area.Height - size.Height) / 2, size.Width, size.Height);

        var unit = editor.UnitAt(width);
        covers = new(d => Drawings.Covers(d, Shown, width, height));
        marks = new(d => Drawings.Marks(d, Shown, width, height, unit)) { Effect = Drawings.Shadow(unit) };
        field = new TextBox
        {
            Style = (Style)Application.Current.FindResource("Bare"), FontSize = unit * MarkShape.Letters, FontWeight = FontWeights.SemiBold, Foreground = Brushes.White, CaretBrush = Brushes.White, Background = Drawings.Red,
            Padding = new(unit * 1.6, unit * 0.8, unit * 1.6, unit * 0.8), MinWidth = unit * 8, MaxWidth = Math.Max(width, 1), HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Top, Visibility = Visibility.Collapsed
        };
        AutomationProperties.SetName(field, L("Text", "文字"));
        field.TextChanged += (_, _) => editor.Typed = field.Text;
        field.LostKeyboardFocus += (_, _) => editor.CommitTyping();
        field.SizeChanged += (_, _) => PlaceField();

        var picture = Pictures.View(editor.Picture);
        (picture.Stretch, picture.StretchDirection) = (Stretch.Fill, StretchDirection.Both);
        canvas = new() { Width = width, Height = height, ClipToBounds = true, Background = Brushes.Transparent, Cursor = Cursors.Cross, Focusable = true, FocusVisualStyle = null, Children = { picture, mosaic, covers, marks, field } };
        AutomationProperties.SetAutomationId(canvas, "paper");
        canvas.MouseLeftButtonDown += Press;
        canvas.MouseMove += Drag;
        canvas.MouseLeftButtonUp += Release;
        canvas.LostMouseCapture += (_, _) => { (pressed, drawn, moving) = (null, null, null); Draw(); };

        var row = new StackPanel { Orientation = Orientation.Horizontal };
        foreach (var tool in Enum.GetValues<MarkTool>())
        {
            if (tool == MarkTool.Mosaic) row.Children.Add(Ui.Line(true, 16).Pad(6, 0, 6, 0));
            row.Put(tools[tool] = ToolButton(tool), 2);
        }
        undo = Ui.IconButton("undo-2", L("Undo (Ctrl+Z)", "撤销（Ctrl+Z）"), () => { editor.Undo(); canvas.Focus(); }, 14, 28);
        row.Put(undo, 2);
        var foot = Ui.Spread(8, row, Ui.Button(L("Cancel", "取消"), Cancel), Ui.Button(L("Done", "完成"), () => Finish(), "Main").Tip(L("Done (Enter) · Ctrl+C finishes and copies the image", "完成（回车） · 按 Ctrl+C 完成并复制图片")));
        var head = Ui.Row(6, looking, hint);
        head.Height = 34;
        Content = Ui.Surface(Ui.Column(0, Ui.Box(head, null, 0, new(14, 0, 14, 0)).With(b => b.Background = Brushes.Transparent),
            Ui.Box(canvas, null, 0, new(12, 0, 12, 0)).With(b => { b.MinWidth = MinWidth_; canvas.HorizontalAlignment = HorizontalAlignment.Center; }), foot.Pad(12, 9, 12, 9)), 16);

        PreviewKeyDown += (_, e) => e.Handled = IsKey(e.Key, Keyboard.Modifiers) || e.Handled;
        editor.Changed += Refresh;
        Gone += () => { gone.Cancel(); if (!isClosed) this.close(null, false); };
        ContentRendered += (_, _) => canvas.Focus();
        Refresh();
        Ui.Go(() => editor.Look(gone.Token));
    }

    // MARK: Look

    private IReadOnlyCollection<Mark> Shown => [.. editor.Marks.Where(m => m.Id != moving?.Id), .. new[] { moving, drawn }.OfType<Mark>()];

    private Button ToolButton(MarkTool tool)
    {
        var icon = tool switch { MarkTool.Arrow => "arrow-up-right", MarkTool.Box => "square", MarkTool.Text => "type", MarkTool.Number => "hash", MarkTool.Mosaic => "grid", _ => "square-filled" };
        var button = Ui.Button(Ui.Row(4, icon == "square-filled" ? Ui.Box(null, Theme.Text, 2).With(b => (b.Width, b.Height) = (12, 10)) : Ui.Icon(icon, 13), Ui.Label(Mark.ShortTitle(tool), 12, null, false, false)),
            () => { editor.Tool = tool; canvas.Focus(); }, "Quiet", Mark.Title(tool));
        (button.Height, button.Padding) = (28, new(8, 0, 8, 0));
        AutomationProperties.SetAutomationId(button, "tool." + tool);
        return button;
    }

    private void Refresh()
    {
        hint.Text = editor.Hint;
        hint.Ink(editor.CouldNotLook && editor.Found == 0 ? Theme.Warning : Theme.Secondary);
        looking.ShowIf(editor.Found is null);
        undo.IsEnabled = editor.CanUndo;
        foreach (var (tool, button) in tools)
        {
            var isOn = tool == editor.Tool;
            if (isOn) button.SetResourceReference(BackgroundProperty, Theme.AccentSoft); else button.ClearValue(BackgroundProperty);
            button.Ink(isOn ? Theme.AccentText : Theme.Text);
            AutomationProperties.SetItemStatus(button, isOn ? L("Selected", "已选中") : "");
        }
        if (editor.TypingAt is null) { if (field.IsVisible) { field.ShowIf(false); canvas.Focus(); } }
        else if (!field.IsVisible)
        {
            field.Text = editor.Typed;
            field.ShowIf(true);
            PlaceField();
            field.Focus();
            field.SelectAll();
        }
        AutomationProperties.SetName(canvas, L($"Screenshot, {editor.Marks.Count} marks", $"截图，{editor.Marks.Count} 处标注"));
        Draw();
    }

    private void Draw()
    {
        var hidden = Shown.Where(m => m.Tool == MarkTool.Mosaic).Select(m => m.Box.Scaled(width, height)).ToList();
        mosaic.ShowIf(hidden.Count > 0);
        if (hidden.Count > 0)
        {
            mosaic.Source ??= Pictures.Source(Redaction.Mosaic(editor.Picture));
            mosaic.Clip = new GeometryGroup { FillRule = FillRule.Nonzero, Children = [.. hidden.Select(b => new RectangleGeometry(new(b.X, b.Y, b.Width, b.Height)))] };
        }
        covers.InvalidateVisual();
        marks.InvalidateVisual();
    }

    /// Beside the place that was clicked, as the finished label will be, and always in the picture.
    private void PlaceField()
    {
        if (editor.TypingAt is not { } at) return;
        field.Margin = new(Math.Max(0, Math.Min(at.X * width, width - field.ActualWidth)), Math.Max(0, Math.Min(at.Y * height - field.ActualHeight / 2, height - field.ActualHeight)), 0, 0);
    }

    // MARK: Pointer

    private void Press(object sender, MouseButtonEventArgs e)
    {
        e.Handled = true; // or the window would move
        if (e.Source is TextBox) return;
        pressed = e.GetPosition(canvas);
        canvas.CaptureMouse();
    }

    private void Drag(object sender, MouseEventArgs e)
    {
        var p = e.GetPosition(canvas);
        if (pressed is not { } start) { canvas.Cursor = editor.TypingAt is null && editor.Movable(new(p.X, p.Y), width, height) is not null ? Cursors.SizeAll : Mark.IsPlacedByClick(editor.Tool) ? Cursors.Arrow : Cursors.Cross; return; }
        if ((p - start).Length < 3 && drawn is null && moving is null || editor.TypingAt is not null) return;
        var mark = moving is { } m ? editor.Marks.FirstOrDefault(o => o.Id == m.Id) : drawn is null ? editor.Movable(new(start.X, start.Y), width, height) : null;
        if (mark is not null) moving = mark.Moved((p.X - start.X) / width, (p.Y - start.Y) / height);
        else drawn = editor.Drawn(new(start.X, start.Y), new(p.X, p.Y), width, height);
        Draw();
    }

    private void Release(object sender, MouseButtonEventArgs e)
    {
        if (pressed is not { } start) return;
        var (moved, made, way) = (moving, drawn, (e.GetPosition(canvas) - start).Length);
        canvas.ReleaseMouseCapture(); // forgets what was being drawn
        if (moved is not null) editor.Move(moved);
        else if (made is not null) editor.Change(all => all.Add(made));
        else if (Mark.IsPlacedByClick(editor.Tool) || way < 3) editor.Click(new(start.X, start.Y), width, height);
        if (editor.TypingAt is null) canvas.Focus();
    }

    // MARK: Leaving

    private bool IsKey(Key key, ModifierKeys held)
    {
        if (editor.TypingAt is not null)
        {
            if (key == Key.Escape) editor.DropTyping(); else if (key == Key.Return) editor.CommitTyping(); else return false;
            return true;
        }
        switch (key)
        {
            case Key.Escape when editor.HasOwnMarks: Toast.Show(L("You have marks here. Click Cancel to discard them", "还有未保存的标注，要放弃请点「取消」"), Toast.Kind.Info, icon: "pencil"); return true;
            case Key.Escape: Cancel(); return true;
            case Key.Return when Keyboard.FocusedElement is not Button: Finish(); return true;
            case Key.Z when held == ModifierKeys.Control: editor.Undo(); return true;
            case Key.C when held == ModifierKeys.Control: Finish(true); return true;
            case Key.W when held == ModifierKeys.Control: Cancel(); return true;
            default: return false;
        }
    }

    public void Cancel() { isClosed = true; close(null, false); Leave(); }

    public void Finish(bool copies = false)
    {
        editor.CommitTyping();
        Pixels? result = null;
        try { if (editor.Marks.Count > 0) result = Drawings.Render(editor.Picture, [.. editor.Marks]); }
        catch (PopException e) { Toast.Show(e.Message, Toast.Kind.Warning, 3.6, "shield-alert"); return; }
        if (!close(result, copies))
        {
            Toast.Show(L("Couldn't save the edited image. Still editing, so the original can't leak", "图片保存失败，仍停留在编辑状态，以防泄露原图"), Toast.Kind.Warning, 3.8, "shield-alert");
            return;
        }
        isClosed = true;
        Leave();
    }

    /// Something that draws itself.
    private sealed class Sheet(Action<DrawingContext> draw) : FrameworkElement
    {
        protected override void OnRender(DrawingContext d) => draw(d);
        protected override HitTestResult? HitTestCore(PointHitTestParameters p) => null;
    }
}
