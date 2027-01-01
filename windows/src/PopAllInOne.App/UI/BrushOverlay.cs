using System.Diagnostics;
using System.Globalization;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Windows.Win32;
using Windows.Win32.Foundation;
using Windows.Win32.Graphics.Dwm;
using Windows.Win32.UI.Input.KeyboardAndMouse;
using Windows.Win32.UI.WindowsAndMessaging;
using static Windows.Win32.UI.Input.KeyboardAndMouse.VIRTUAL_KEY;
using Rectangle = System.Drawing.Rectangle;

namespace PopAllInOne.App;

/// The frozen screen that the user draws on. `BrushSession` knows what a stroke means; this shows it, and passes on the mouse and the keys.
/// The app underneath keeps the front, so nothing in it closes and its selection stays.
internal sealed class BrushOverlay : Floating
{
    private readonly BrushSession session;
    private readonly Rectangle screen;
    private readonly string? shortcut;
    private readonly BrushMotion motion = new();
    private readonly Canvas canvas = new();
    private readonly Grid decoration;
    private readonly Button wholeScreen;
    private readonly List<(Point At, Vector Speed, double Born, double Radius, bool IsWarm)> sparks = [];
    private readonly Stopwatch clock = Stopwatch.StartNew();
    private readonly double width, height;

    private bool isAwake;
    private double lastFrame, opened, settledAt = -1;
    private (int Time, short X, short Y) lastMove;
    private Rect target;
    private Point? lastSpark;
    private BrushPhase phase;

    private static readonly Color Yellow = Color.FromRgb(255, 230, 0), Blue = Color.FromRgb(82, 191, 255), Dark = Color.FromRgb(23, 23, 23);
    private const double Settling = 0.25;

    public BrushOverlay(BrushSession session, Rectangle screen, BitmapSource picture, string? shortcut)
    {
        (this.session, this.screen, this.shortcut) = (session, screen, shortcut);
        (AllowsTransparency, SizeToContent, Background) = (false, SizeToContent.Manual, Brushes.Black);
        (Width, Height) = (width, height) = (screen.Width / session.Scale, screen.Height / session.Scale);
        Title = L("Screen Brush", "屏幕画笔");

        var frozen = new Image { Source = picture, Stretch = Stretch.Fill };
        RenderOptions.SetBitmapScalingMode(frozen, BitmapScalingMode.NearestNeighbor);
        wholeScreen = Ui.Button(Ui.Row(6, Ui.Icon("monitor", 14, Theme.OnAccent), Ui.Label(L("Capture Full Screen", "截取全屏"), 13, Theme.OnAccent, true, false)), session.TakeScreen, "Main", L("Capture Full Screen", "截取全屏")).Unfocusable();
        (wholeScreen.Height, wholeScreen.Padding, wholeScreen.Cursor) = (32, new(16, 0, 16, 0), Cursors.Hand);
        (wholeScreen.HorizontalAlignment, wholeScreen.VerticalAlignment, wholeScreen.Margin) = (HorizontalAlignment.Center, VerticalAlignment.Bottom, new(0, 0, 0, 90));
        Ui.SetCorner(wholeScreen, new(16));
        AutomationProperties.SetAutomationId(wholeScreen, "brush.screen");
        decoration = new Grid { Children = { Glow(), canvas, wholeScreen } };
        Content = new Grid { Children = { frozen, decoration } };

        session.Changed += OnChanged;
        MouseLeftButtonDown += (_, e) => { CaptureMouse(); _ = Way(e); session.Down(At(e)); };
        MouseMove += (_, e) => session.Move(At(e), Way(e));
        MouseLeftButtonUp += (_, e) => { if (IsMouseCaptured) ReleaseMouseCapture(); session.Up(At(e), Way(e)); };
        MouseRightButtonDown += (_, _) => session.End();
        ContentRendered += (_, _) =>
        {
            if (IsLeaving) return;
            KeyTakers.Add(this);
            Cloak(false);
        };
        // Until its first picture is there it would be a black flash.
        new WindowInteropHelper(this).EnsureHandle();
        Cloak(true);
        if (Theme.IsStill) opened = -1;
        else decoration.Children[0].Animate(OpacityProperty, 0.76, 0.24, from: 0);
        OnChanged();
    }

    /// Ready to be shown, made on any thread.
    public static BitmapSource Source(Pixels picture)
    {
        var source = BitmapSource.Create(picture.Width, picture.Height, 96, 96, PixelFormats.Bgr32, null, picture.Data, picture.Width * 4);
        source.Freeze();
        return source;
    }

    protected override UIElement Fading => decoration;

    public override void Settle()
    {
        if (Native.Handle != default) PInvoke.SetWindowPos(Native.Handle, HWND.HWND_TOPMOST, screen.X, screen.Y, screen.Width, screen.Height, SET_WINDOW_POS_FLAGS.SWP_NOACTIVATE | SET_WINDOW_POS_FLAGS.SWP_NOOWNERZORDER);
    }

    private unsafe void Cloak(bool isHidden)
    {
        BOOL value = isHidden;
        PInvoke.DwmSetWindowAttribute((HWND)new WindowInteropHelper(this).Handle, DWMWINDOWATTRIBUTE.DWMWA_CLOAK, &value, (uint)sizeof(BOOL));
    }

    // MARK: Mouse and keys

    private Spot At(MouseEventArgs e)
    {
        var screenPoint = PointToScreen(e.GetPosition(this));
        return OnScreen(screenPoint.X, screenPoint.Y);
    }

    private Spot OnScreen(double x, double y) => new(Math.Clamp(x - screen.X, 0, screen.Width), Math.Clamp(y - screen.Y, 0, screen.Height));

    /// Where the mouse was since the last event, this one included. Windows joins all moves that wait for this thread into one,
    /// and a loop that is drawn while it is busy would lose its corners. It still knows the last 64 places.
    private unsafe List<Spot> Way(MouseEventArgs e)
    {
        var at = PInvoke.GetMessagePos();
        var (now, since) = ((Time: e.Timestamp, X: (short)at, Y: (short)(at >> 16)), lastMove);
        lastMove = now;
        List<Spot> way = [];
        var isPast = false;
        Span<MOUSEMOVEPOINT> places = stackalloc MOUSEMOVEPOINT[64];
        // It works with 16 bits, which are negative left of the main monitor and above it.
        var count = PInvoke.GetMouseMovePointsEx((uint)sizeof(MOUSEMOVEPOINT), new MOUSEMOVEPOINT { x = (ushort)now.X, y = (ushort)now.Y }, places, GET_MOUSE_MOVE_POINTS_EX_RESOLUTION.GMMP_USE_DISPLAY_POINTS);
        for (var i = 0; i < count; i++) // the newest comes first, and may be newer than this event; -1 if it knows nothing
        {
            var p = (Time: (int)places[i].time, X: (short)places[i].x, Y: (short)places[i].y);
            isPast |= p.Time - now.Time < 0 || p == now;
            if (p.Time - since.Time < 0 || p == since) break;
            if (isPast) way.Add(OnScreen(p.X, p.Y));
        }
        way.Reverse();
        return way;
    }

    private Spot Pointer => Screens.Pointer is var p ? new(p.X - screen.X, p.Y - screen.Y) : default;

    /// The user sees a picture of the app underneath, so what is typed must not end up in it. Other shortcuts still work.
    public override bool WantsKey(VIRTUAL_KEY key, KeyModifiers held) =>
        held == KeyModifiers.Control ? key == VK_C
        : (held & ~KeyModifiers.Shift) == 0 && !BarWindow.IsModifier(key) && key is not (>= VK_F1 and <= VK_F24 or VK_SNAPSHOT or >= VK_BROWSER_BACK and <= VK_LAUNCH_APP2);

    public override void OnKey(VIRTUAL_KEY key, KeyModifiers held)
    {
        var step = held.HasFlag(KeyModifiers.Shift) ? 10 : 1;
        switch (key)
        {
            case VK_ESCAPE: session.End(); break;
            case VK_SPACE: session.PickWindow(Pointer); break;
            case VK_RETURN: session.Leave(); break;
            case VK_C when held == KeyModifiers.Control: session.Copy(); break;
            case VK_LEFT: session.Nudge(-step, 0); break;
            case VK_RIGHT: session.Nudge(step, 0); break;
            case VK_UP: session.Nudge(0, -step); break;
            case VK_DOWN: session.Nudge(0, step); break;
        }
    }

    // MARK: Time

    private double Now => clock.Elapsed.TotalSeconds;

    private void OnChanged()
    {
        if (phase != session.Phase) Enter(session.Phase);
        Cursor = session.Cursor switch
        {
            BrushCursor.Pen => Cursors.Cross,
            BrushCursor.Open or BrushCursor.Closed => session.Selection is null ? Cursors.SizeWE : Cursors.SizeAll,
            BrushCursor.Sides => Cursors.SizeWE,
            BrushCursor.UpDown => Cursors.SizeNS,
            BrushCursor.Corner when session.Selection is { } box => Pointer.X < box.MidX == Pointer.Y < box.MidY ? Cursors.SizeNWSE : Cursors.SizeNESW,
            _ => Cursors.Arrow
        };
        if (phase == BrushPhase.Drawing && session.Points.Count > 0) Spark();
        Wake();
    }

    private void Enter(BrushPhase next)
    {
        phase = next;
        wholeScreen.ShowIf(next == BrushPhase.Waiting);
        switch (next)
        {
            case BrushPhase.Drawing:
                (lastSpark, settledAt) = (null, -1);
                if (!Theme.IsStill) motion.StartLine();
                break;
            case BrushPhase.Reading:
                // Words that were marked while drawing are where they belong already. A loop closes in on its picture.
                if (!Theme.IsStill && session.Points.Count > 1 && (session.IsLoop || session.Marks.Count == 0))
                {
                    target = Rect(Strokes.Bounds(session.Points, (session.IsLoop ? 4 : 14) * session.Scale).Intersect(new(0, 0, screen.Width, screen.Height)));
                    settledAt = target is { Width: >= 6, Height: >= 6 } ? Now : -1;
                }
                Ui.Go(SayWhatTakesSoLong);
                break;
            default: settledAt = -1; break;
        }
    }

    private async Task SayWhatTakesSoLong()
    {
        await Task.Delay(1500);
        if (phase != BrushPhase.Reading || IsLeaving) return;
        var note = L("Extracting text… Press Esc to cancel.", "正在提取文字…按 Esc 可取消");
        Toast.Show(note, Toast.Kind.Info, 60, "text-search");
        while (phase == BrushPhase.Reading && !IsLeaving) await Task.Delay(50);
        Toast.Hide(note);
    }

    /// Draws again and again while something moves, and rests then.
    private void Wake()
    {
        if (isAwake) return;
        (isAwake, lastFrame) = (true, Now - 1.0 / 60);
        CompositionTarget.Rendering += OnFrame;
    }

    private void OnFrame(object? sender, EventArgs e)
    {
        var (now, isMoving) = (Now, false);
        if (now - lastFrame < 0.002) return; // Windows can ask twice for one frame
        // A frame that came late moves everything further. After a pause it counts as one.
        isMoving = motion.Step(session, Theme.IsStill ? 1000 : Math.Min(now - lastFrame, 0.05));
        for (var i = sparks.Count - 1; i >= 0; i--)
            if (now - sparks[i].Born >= SparkLife) sparks.RemoveAt(i); else sparks[i] = sparks[i] with { At = sparks[i].At + sparks[i].Speed * (now - lastFrame) };
        lastFrame = now;
        using (var d = canvas.Open()) Draw(d);
        if (isMoving || sparks.Count > 0 || Entrance < 1 || settledAt >= 0 && now - settledAt < Settling) return;
        isAwake = false;
        CompositionTarget.Rendering -= OnFrame;
    }

    protected override void OnClosed(EventArgs e)
    {
        CompositionTarget.Rendering -= OnFrame;
        session.Changed -= OnChanged;
        base.OnClosed(e);
    }

    /// From 0 to 1 while the hint comes in.
    private double Entrance => opened < 0 ? 1 : 1 - Math.Pow(1 - Math.Clamp((Now - opened) / 0.22, 0, 1), 3.4);

    private const double SparkLife = 0.38;

    private void Spark()
    {
        var at = P(session.Points[^1]);
        if (Theme.IsStill || lastSpark is { } last && (at - last).Length < 14) return;
        var count = lastSpark is null ? 3 : 2;
        lastSpark = at;
        for (var i = 0; i < count; i++)
        {
            var angle = (Now * 17 + i * 2.1) % (Math.PI * 2);
            var (direction, away) = (new Vector(Math.Cos(angle), Math.Sin(angle)), 3 + i * 4 % 9);
            sparks.Add((at + direction * away, new(direction.X * 14, direction.Y * 16 - 8), Now, 1.6 + i % 3 * 0.65, i % 2 == 1));
        }
        if (sparks.Count > 38) sparks.RemoveRange(0, sparks.Count - 38);
    }

    // MARK: Drawing, in units

    private Point P(Spot p) => new(p.X / session.Scale, p.Y / session.Scale);
    private Rect Rect(Box b) => new(b.X / session.Scale, b.Y / session.Scale, b.Width / session.Scale, b.Height / session.Scale);
    private static Rect MarkBox(Rect r) { r.Inflate(3, 2); return r; }
    private static Brush Ink(Color color, double strength) => Drawings.Frozen(Color.FromArgb((byte)Math.Round(255 * Math.Clamp(strength, 0, 1)), color.R, color.G, color.B));
    private static Pen Stroke(Color color, double strength, double width)
    {
        var pen = new Pen(Ink(color, strength), width) { StartLineCap = PenLineCap.Round, EndLineCap = PenLineCap.Round, LineJoin = PenLineJoin.Round };
        pen.Freeze();
        return pen;
    }

    private static readonly Color White = Colors.White;
    private List<Rect> MarkRects => [.. motion.Marks.Select(m => MarkBox(Rect(m)))];

    private void Draw(DrawingContext d)
    {
        switch (session.Phase)
        {
            case BrushPhase.Picture when session.Selection is { } box: DrawFrame(d, box); break;
            case BrushPhase.Reading when session.Selection is { } box: Dim(d, [Rect(box)]); Outline(d, Rect(box), 1); break;
            case BrushPhase.Reading when settledAt >= 0: DrawSettling(d, Math.Min(1, (Now - settledAt) / Settling)); break;
            case BrushPhase.Reading: Dim(d, MarkRects); Marks(d); break;
            case BrushPhase.Drawing: DrawLine(d); break;
            case BrushPhase.Text: DrawText(d); break;
            case BrushPhase.Waiting:
                if (motion.Window is { } window)
                {
                    Dim(d, [Rect(window)]);
                    Outline(d, Rect(window), Math.Min(1, motion.Dim / 0.3));
                }
                Hint(d, Entrance);
                break;
        }
    }

    /// Darkens everything but `holes`, which may overlap.
    private void Dim(DrawingContext d, List<Rect> holes, double corner = 0)
    {
        if (motion.Dim <= 0) return;
        var clear = new GeometryGroup { FillRule = FillRule.Nonzero };
        foreach (var hole in holes) clear.Children.Add(new RectangleGeometry(hole, Math.Min(corner, hole.Width / 2), Math.Min(corner, hole.Height / 2)));
        var all = new RectangleGeometry(new(0, 0, width, height));
        d.DrawGeometry(Ink(Colors.Black, motion.Dim), null, holes.Count == 0 ? all : new CombinedGeometry(GeometryCombineMode.Exclude, all, clear));
    }

    /// Text marked like with a highlighter pen.
    private void Marks(DrawingContext d)
    {
        if (motion.MarkStrength <= 0) return;
        var (fill, edge) = (Ink(Yellow, 0.3 * motion.MarkStrength), Stroke(Yellow, 0.9 * motion.MarkStrength, 1.2));
        foreach (var mark in MarkRects) d.DrawRoundedRectangle(fill, edge, mark, 3, 3);
    }

    private static void Outline(DrawingContext d, Rect r, double strength)
    {
        var corner = Math.Min(12, Math.Min(r.Width, r.Height) * 0.28);
        d.DrawRoundedRectangle(null, Stroke(Blue, 0.34 * strength, 5), r, corner, corner);
        d.DrawRoundedRectangle(null, Stroke(White, 0.92 * strength, 1.6), r, corner, corner);
    }

    private static StreamGeometry Smooth(IReadOnlyList<Point> points)
    {
        var path = new StreamGeometry();
        using (var c = path.Open())
        {
            c.BeginFigure(points[0], false, false);
            for (var i = 1; i < points.Count - 1; i++) c.QuadraticBezierTo(points[i], points[i] + (points[i + 1] - points[i]) / 2, true, true);
            c.LineTo(points[^1], true, true);
        }
        path.Freeze();
        return path;
    }

    private void DrawLine(DrawingContext d)
    {
        var points = session.Points.Select(P).ToList();
        var bounds = Rect(Strokes.Bounds(session.Points));
        if (!session.IsLoop && motion.Marks.Count > 0) Dim(d, MarkRects); // what the last stroke took goes, together with its darkness
        else if (bounds is { Width: > 6, Height: > 6 })
        {
            bounds.Inflate(3, 3);
            Dim(d, [bounds], 12);
            Outline(d, bounds, Math.Min(1, motion.Dim * 3.4));
        }
        Marks(d);
        if (points.Count < 2) return;
        var line = Smooth(points);
        if (session.IsLoop)
        {
            d.DrawGeometry(null, Stroke(Color.FromRgb(61, 184, 255), 0.28, 10), line);
            d.DrawGeometry(null, Stroke(Color.FromRgb(107, 158, 255), 0.85, 3.2), line);
            d.DrawGeometry(null, Stroke(White, 0.92, 1.3), line);
        }
        else
        {
            d.DrawGeometry(null, Stroke(Yellow, 0.18 * (1 - motion.Thin), 33), line);
            d.DrawGeometry(null, Stroke(Yellow, 0.42 + 0.3 * motion.Thin, 24 - 19 * motion.Thin), line);
            d.DrawGeometry(null, Stroke(White, 0.86, 2), line);
        }
        Sparks(d);
        d.DrawEllipse(Ink(Color.FromRgb(115, 214, 255), 0.28), null, points[^1], 11, 11);
        d.DrawEllipse(Ink(White, 0.96), null, points[^1], 3.8, 3.8);
        Badge(d, points[^1]);
    }

    private void Sparks(DrawingContext d)
    {
        foreach (var spark in sparks)
        {
            var age = Math.Min(1, (Now - spark.Born) / SparkLife);
            var radius = spark.Radius * (1 - age * 0.45);
            d.DrawEllipse(Ink(spark.IsWarm ? Color.FromRgb(255, 237, 184) : Color.FromRgb(199, 240, 255), (1 - age) * (1 - age) * 0.88), null, spark.At, radius, radius);
        }
    }

    /// The line closes in on what is being read, and a beam goes over it.
    private void DrawSettling(DrawingContext d, double t)
    {
        var way = 1 - Math.Pow(1 - t, 4);
        var corner = Math.Min(12, Math.Min(target.Width, target.Height) * 0.28);
        Dim(d, [target], corner);
        Marks(d);
        if (way < 0.96 && session.Points.Count > 1)
        {
            var line = Smooth([.. session.Points.Select(P).Select(p => p + (Edge(p) - p) * way)]);
            d.DrawGeometry(null, session.IsLoop ? Stroke(Color.FromRgb(77, 194, 255), (1 - way) * 0.65, 4 * (1 - way * 0.4)) : Stroke(Yellow, (1 - way) * 0.36, 22 * (1 - way * 0.55)), line);
        }
        d.PushClip(new RectangleGeometry(target, corner, corner));
        var beam = t < 0.5 ? 2 * t * t : 1 - Math.Pow(2 - 2 * t, 2) / 2;
        if (!session.IsLoop && target.Width >= target.Height * 1.6) d.DrawRectangle(Beam(new(1, 0)), null, new(target.X - 94 + (target.Width + 60) * beam, target.Y, 76, target.Height));
        else d.DrawRectangle(Beam(new(0, 1)), null, new(target.X, target.Y - 80 + (target.Height + 48) * beam, target.Width, 66));
        d.Pop();
        Outline(d, target, Math.Min(1, way * 1.25));
        Sparks(d);

        Point Edge(Point p)
        {
            Point inside = new(Math.Clamp(p.X, target.X, target.Right), Math.Clamp(p.Y, target.Y, target.Bottom));
            var middle = target.Y + target.Height / 2;
            if (!session.IsLoop) return new(inside.X, middle + (p.Y - middle) * 0.25);
            var (left, right, top, bottom) = (Math.Abs(p.X - target.X), Math.Abs(target.Right - p.X), Math.Abs(p.Y - target.Y), Math.Abs(target.Bottom - p.Y));
            var nearest = Math.Min(Math.Min(left, right), Math.Min(top, bottom));
            return nearest == left ? new(target.X, inside.Y) : nearest == right ? new(target.Right, inside.Y) : nearest == top ? new(inside.X, target.Y) : new(inside.X, target.Bottom);
        }
        static Brush Beam(Point end) => new LinearGradientBrush([new(Color.FromArgb(0, 64, 199, 255), 0), new(Color.FromArgb(64, 93, 178, 255), 0.55), new(Color.FromArgb(153, 213, 245, 255), 0.88), new(Color.FromArgb(0, 64, 199, 255), 1)], default, end);
    }

    /// The text that was read, with a handle at each end.
    private void DrawText(DrawingContext d)
    {
        var marks = MarkRects;
        Dim(d, marks);
        Marks(d);
        if (marks.Count > 0)
        {
            var (first, last, radius, blue, edge) = (marks[0], marks[^1], 5 * motion.Handles, Ink(Color.FromRgb(51, 140, 255), 1), Stroke(White, 1, 1.5));
            foreach (var (x, box, y) in new[] { (first.X, first, first.Y - radius), (last.Right, last, last.Bottom + radius) })
            {
                d.DrawRectangle(blue, null, new(x - 1.25, box.Y, 2.5 * motion.Handles, box.Height));
                d.DrawEllipse(blue, edge, new(x, y), radius, radius);
            }
        }
        Hint(d, motion.Handles);
    }

    /// The part of the screen that became a picture, with its size.
    private void DrawFrame(DrawingContext d, Box box)
    {
        var (r, side) = (Rect(box), 7 * motion.Handles);
        Dim(d, [r]);
        var edge = Stroke(Blue, 1, 1.5);
        d.DrawRectangle(null, edge, r);
        foreach (var x in new[] { r.X, r.X + r.Width / 2, r.Right })
            foreach (var y in new[] { r.Y, r.Y + r.Height / 2, r.Bottom })
                if (x != r.X + r.Width / 2 || y != r.Y + r.Height / 2) d.DrawRectangle(Brushes.White, edge, new(x - side / 2, y - side / 2, side, side));
        var (w, h) = ((int)Math.Round(box.Width), (int)Math.Round(box.Height));
        var text = Text(L($"{w} × {h}  ·  Drag or ←↑↓→ to adjust · Ctrl+C copies · Enter finishes", $"{w} × {h}  ·  拖动或方向键调整 · Ctrl+C 复制 · 回车完成"), 11, true);
        var pill = new Rect(r.X, r.Y - text.Height - 12, text.Width + 16, text.Height + 6);
        if (pill.Y < 4) pill.Y = r.Bottom + 6;
        if (pill.Bottom > height - 4) pill.Y = r.Y + 6;
        pill.X = Math.Clamp(pill.X, 4, Math.Max(4, width - pill.Width - 4));
        d.PushOpacity(motion.Handles);
        d.DrawRoundedRectangle(Ink(Dark, 0.85), null, pill, pill.Height / 2, pill.Height / 2);
        d.DrawText(text, new(pill.X + 8, pill.Y + 3));
        d.Pop();
    }

    private FormattedText Text(string text, double size, bool isBold) => new(text, CultureInfo.CurrentUICulture, FlowDirection.LeftToRight, new(Ui.Font, FontStyles.Normal, isBold ? FontWeights.SemiBold : FontWeights.Medium, FontStretches.Normal), size, Brushes.White, session.Scale);

    internal string HintText => (session.Phase, session.IsPickingWindow, session.Mode) switch
    {
        (BrushPhase.Text, _, _) => L("✦ Drag either end to adjust  ·  Draw again to replace  ·  Click outside or Esc when done", "✦ 拖动两端逐字调整  ·  重新涂抹可替换  ·  点击空白处或按 Esc 完成"),
        (_, true, _) => L("✦ Click a window to capture  ·  Space for brush  ·  Esc to cancel", "✦ 点击窗口截图  ·  按空格切回画笔  ·  Esc 取消"),
        (_, _, BrushMode.Screenshot) => L("✦ Circle an area to capture  ·  Space for window  ·  Right-click or Esc to cancel", "✦ 画圈截取区域  ·  空格选窗口  ·  右键或 Esc 取消"),
        (_, _, BrushMode.Text) => L("✦ Highlight text to extract (OCR)  ·  Space for window  ·  Right-click or Esc to cancel", "✦ 涂抹提取文字（OCR）  ·  空格选窗口  ·  右键或 Esc 取消"),
        _ when shortcut is null => L("✦ Screen Brush  ·  Highlight text / Circle area / Space for window  ·  Right-click or Esc to cancel", "✦ 屏幕画笔  ·  涂抹取字 / 画圈截图 / 空格选窗口  ·  右键或 Esc 取消"),
        _ => L($"✦ Screen Brush  ·  Highlight text / Circle area / Space for window  ·  Press {shortcut} or Esc to cancel", $"✦ 屏幕画笔  ·  涂抹取字 / 画圈截图 / 空格选窗口  ·  再按 {shortcut} 或 Esc 取消")
    };

    private void Hint(DrawingContext d, double strength)
    {
        if (strength <= 0) return;
        var text = Text(HintText, 12.5, false);
        var pill = new Rect((width - text.Width - 32) / 2, height - 44 - text.Height - 16 + (1 - strength) * 12, text.Width + 32, text.Height + 16);
        d.PushOpacity(strength);
        d.DrawRoundedRectangle(Ink(Dark, 0.82), Stroke(Color.FromRgb(107, 194, 255), 0.36, 1), pill, pill.Height / 2, pill.Height / 2);
        d.DrawText(text, new(pill.X + 16, pill.Y + 8));
        d.Pop();
    }

    /// Beside the pen: what it will do.
    private void Badge(DrawingContext d, Point pen)
    {
        var bounds = Strokes.Bounds(session.Points);
        var text = Text(session.IsLoop ? L($"✦ Screenshot · {bounds.Width:0} × {bounds.Height:0}", $"✦ 圈选截图 · {bounds.Width:0} × {bounds.Height:0}") : L("✦ Extract Text", "✦ 涂抹取字"), 11.5, true);
        var pill = new Rect(pen.X + 15, pen.Y + 17, text.Width + 18, text.Height + 9);
        if (pill.Right > width - 10) pill.X = pen.X - pill.Width - 15;
        if (pill.Bottom > height - 10) pill.Y = pen.Y - pill.Height - 15;
        d.DrawRoundedRectangle(session.IsLoop ? Ink(Color.FromRgb(41, 122, 245), 0.92) : Ink(Dark, 0.88), Stroke(White, 0.22, 0.8), pill, pill.Height / 2, pill.Height / 2);
        d.DrawText(text, new(pill.X + 9, pill.Y + 4.5));
    }

    /// Light along the edge of the screen: what is seen here is a picture. A few wide, faint lines cost less than a blur of the whole screen.
    private static Grid Glow()
    {
        var light = new LinearGradientBrush([new(Color.FromRgb(71, 143, 255), 0), new(Color.FromRgb(41, 217, 245), 0.28), new(Color.FromRgb(143, 112, 255), 0.55), new(Color.FromRgb(255, 194, 82), 0.8), new(Color.FromRgb(71, 143, 255), 1)], new Point(0, 0), new Point(1, 1));
        light.Freeze();
        var glow = new Grid { Opacity = 0.55, IsHitTestVisible = false };
        foreach (var (wide, strength) in new[] { (30.0, 0.07), (20.0, 0.1), (12.0, 0.18), (4.0, 0.9) })
            glow.Children.Add(new System.Windows.Shapes.Rectangle { Stroke = light, StrokeThickness = wide, Opacity = strength, RadiusX = 12, RadiusY = 12, Margin = new(2 - wide / 2) });
        return glow;
    }

    /// Something to draw on that is not laid out anew with every frame.
    private sealed class Canvas : FrameworkElement
    {
        private readonly DrawingVisual drawing = new();
        public Canvas() { AddVisualChild(drawing); IsHitTestVisible = false; }
        protected override int VisualChildrenCount => 1;
        protected override Visual GetVisualChild(int index) => drawing;
        public DrawingContext Open() => drawing.RenderOpen();
    }
}
