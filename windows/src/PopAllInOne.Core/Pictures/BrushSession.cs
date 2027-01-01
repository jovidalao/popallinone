using System.Drawing;

namespace PopAllInOne;

public enum BrushPhase { Waiting, Drawing, Reading, Text, Picture, Ended }
public enum BrushCursor { Pen, Arrow, Open, Closed, Sides, UpDown, Corner }

/// The last text taken with the brush, in memory only, so that the same place can be read again.
public sealed record BrushPlace(Rectangle Screen, IReadOnlyList<Spot> Stroke, double Scale, Rectangle Marked, bool IsExact, string? AppId, string? AppName)
{
    /// Why the place can no longer be trusted. Null when it still lines up with the screen.
    public string? Mismatch(Rectangle? screenNow, string? appInFront, string? ownApp)
    {
        if (screenNow is null) return L("The display from the last extraction was disconnected; please highlight again", "上次提取所在的显示器已断开，请重新涂抹");
        if (screenNow != Screen) return L("Display arrangement or resolution changed; please highlight again", "显示器排列或分辨率已变化，请重新涂抹");
        return AppId is not null && appInFront is not null && appInFront != AppId && appInFront != ownApp ? L("Active app changed; please highlight again", "前台窗口已切换到其他应用，请重新涂抹") : null;
    }
}

/// Which edges of a selection a drag moves. None of them: all of it.
public readonly record struct Grip(bool Left, bool Right, bool Top, bool Bottom)
{
    public bool IsMove => !(Left || Right || Top || Bottom);

    public static Grip? At(Spot p, Box box, double tolerance)
    {
        if (!box.Grown(tolerance, tolerance).Contains(p)) return null;
        bool left = Math.Abs(p.X - box.X) <= tolerance, top = Math.Abs(p.Y - box.Y) <= tolerance;
        var grip = new Grip(left, !left && Math.Abs(p.X - box.Right) <= tolerance, top, !top && Math.Abs(p.Y - box.Bottom) <= tolerance);
        return grip.IsMove && !box.Contains(p) ? null : grip;
    }

    /// `box` after a drag, kept inside `bounds`.
    public Box Drag(Box box, double dx, double dy, Box bounds)
    {
        if (IsMove) return box with { X = Math.Clamp(box.X + dx, bounds.X, bounds.Right - box.Width), Y = Math.Clamp(box.Y + dy, bounds.Y, bounds.Bottom - box.Height) };
        double x1 = box.X + (Left ? dx : 0), x2 = box.Right + (Right ? dx : 0), y1 = box.Y + (Top ? dy : 0), y2 = box.Bottom + (Bottom ? dy : 0);
        return Box.Between(Math.Min(x1, x2), Math.Min(y1, y2), Math.Max(x1, x2), Math.Max(y1, y2)).Intersect(bounds);
    }
}

/// One use of the brush on one screen, from the shortcut to its end. Places are pixels of that screen, which stands still meanwhile.
/// Belongs to one thread, that of the interface. The window only passes on the mouse and draws what is written here.
public sealed class BrushSession : IDisposable
{
    /// The brush is 26 wide on a screen at 100 %.
    public const double Width = 26;

    private readonly Rectangle screen;
    private readonly Task<Pixels> frame;
    private readonly IReadOnlyList<Box> windows;
    private readonly (string? Id, string? Name) app;
    private readonly Settings settings;
    private readonly History history;
    private readonly CancellationTokenSource end = new();
    private readonly Box bounds;

    private sealed class Reading(Box area) { public Box Area => area; public required Task<List<StrokeText.Row>> Task; }
    private Reading? reading;
    private (List<StrokeText.Row> Rows, StrokeText.Pick Pick)? shown;
    private StrokeText.Pick? dragged;
    private (bool IsStart, Spot Offset)? handle;
    private (Grip Grip, Spot Start, Box Box)? drag;
    private Capture? result;
    private int crops;
    private Box? nudged;
    private DateTime classified;

    /// `screen`: where the picture is on the desktop. `scale`: 1.5 for a screen at 150 %. `windows`: from front to back.
    public BrushSession(BrushMode mode, Rectangle screen, double scale, Task<Pixels> frame, IReadOnlyList<Box> windows, (string? Id, string? Name) app, Settings settings, History history)
    {
        (Mode, this.screen, Scale, this.frame, this.windows, this.app, this.settings, this.history) = (mode, screen, scale, frame, windows, app, settings, history);
        bounds = new(0, 0, screen.Width, screen.Height);
        IsLoop = mode == BrushMode.Screenshot;
        Warm();
        _ = WaitForFrame();
    }

    public BrushMode Mode { get; private set; }
    public double Scale { get; }
    public BrushPhase Phase { get; private set; }
    public BrushCursor Cursor { get; private set; }
    /// The line being drawn, or just drawn while it is read.
    public List<Spot> Points { get; } = [];
    public bool IsLoop { get; private set; }
    /// The text that is or would be taken, one box for each line, in the order of reading.
    public IReadOnlyList<Box> Marks { get; private set; } = [];
    /// The part of the screen that became a picture. It can still be changed.
    public Box? Selection { get; private set; }
    public bool IsPickingWindow { get; private set; }
    public Box? Window { get; private set; }
    public BrushPlace? Place { get; private set; }
    public bool IsAdjusting => Phase is BrushPhase.Text or BrushPhase.Picture;

    public event Action? Changed;
    /// A result, with its pixels when it is a picture.
    public event Action<Capture, Pixels?>? Captured;
    /// The user changed the result that is on screen: before, after.
    public event Action<Capture, Capture, Pixels?>? Adjusted;
    public event Action<string>? Failed;
    /// A code in a picture that was found after its card was shown.
    public event Action<string, string>? CodeFound;
    public event Action<Guid>? CopyWanted;
    public event Action? Ended;

    private double Radius => Width / 2 * Scale;
    private double Tolerance => 8 * Scale;

    private void Warm() { if (Mode != BrushMode.Screenshot) TextScanner.Shared.Warm(); }

    private async Task WaitForFrame()
    {
        await Task.Yield(); // the window listens once this session exists
        try { await frame; }
        catch (Exception error) when (error is not OutOfMemoryException) { if (Phase is BrushPhase.Waiting) NoFrame(); }
    }

    private void NoFrame()
    {
        End();
        Failed?.Invoke(L("Could not capture the screen. Please try again.", "未能获取屏幕画面，请重试"));
    }

    // MARK: The mouse and the keys

    public void Down(Spot p)
    {
        if (Selection is { } box)
        {
            if (Grip.At(p, box, Tolerance) is { } grip) drag = (grip, p, box); else Leave();
            return;
        }
        if (Phase == BrushPhase.Text && HandleAt(p) is { } found)
        {
            handle = (found.IsStart, new(found.At.X - p.X, found.At.Y - p.Y));
            Show(BrushCursor.Closed);
            return;
        }
        if (IsPickingWindow || Phase is not (BrushPhase.Waiting or BrushPhase.Text)) return;
        Points.Clear();
        Points.Add(p);
        (Marks, IsLoop, classified) = ([], Mode == BrushMode.Screenshot, default);
        Phase = BrushPhase.Drawing;
        Warm(); // the second stroke of a session may come late
        Changed?.Invoke();
    }

    /// The mouse, with its button held or not. `way`: where it was since the last event, which only a line needs to know.
    public void Move(Spot p, IEnumerable<Spot>? way = null)
    {
        if (drag is { } d)
        {
            var box = d.Grip.Drag(d.Box, p.X - d.Start.X, p.Y - d.Start.Y, bounds);
            if (box.Width >= 12 * Scale && box.Height >= 12 * Scale) { Selection = box; Changed?.Invoke(); } // a smaller part would not become a picture
            return;
        }
        if (handle is { } h) { DragEnd(h.IsStart, new(p.X + h.Offset.X, p.Y + h.Offset.Y)); return; }
        if (Phase != BrushPhase.Drawing) { Hover(p); return; }
        if (!Lengthen([.. way ?? [], p])) return;
        if (Mode == BrushMode.Smart && DateTime.UtcNow - classified > TimeSpan.FromMilliseconds(60)) (IsLoop, classified) = (Strokes.IsLoop(AtFullSize(Points)), DateTime.UtcNow);
        Preview();
        Changed?.Invoke();
    }

    private bool Lengthen(IEnumerable<Spot> way)
    {
        var count = Points.Count;
        foreach (var p in way) if (Points[^1].DistanceTo(p) >= 2 * Scale) Points.Add(p);
        return Points.Count > count;
    }

    public void Up(Spot p, IEnumerable<Spot>? way = null)
    {
        if (drag is { } d)
        {
            drag = null;
            if (Selection is { } box && box != d.Box) _ = Crop(box);
        }
        else if (handle is not null)
        {
            handle = null;
            Show(BrushCursor.Open);
            _ = SettleDraggedEnd();
        }
        else if (IsPickingWindow && Phase == BrushPhase.Waiting)
        {
            if (windows.Cast<Box?>().FirstOrDefault(w => w!.Value.Contains(p)) is { } window) _ = Take(window);
        }
        else if (Phase == BrushPhase.Drawing)
        {
            Lengthen(way ?? []);
            Points.Add(p);
            _ = Settle();
        }
    }

    private void Hover(Spot p)
    {
        if (Phase == BrushPhase.Waiting && IsPickingWindow)
        {
            var window = windows.Cast<Box?>().FirstOrDefault(w => w!.Value.Contains(p));
            if (window != Window) { Window = window; Changed?.Invoke(); }
        }
        else if (Selection is { } box)
            Show(Grip.At(p, box, Tolerance) switch
            {
                null => BrushCursor.Arrow,
                { IsMove: true } => BrushCursor.Open,
                { } grip when (grip.Left || grip.Right) && (grip.Top || grip.Bottom) => BrushCursor.Corner,
                { Left: true } or { Right: true } => BrushCursor.Sides,
                _ => BrushCursor.UpDown
            });
        else if (Phase == BrushPhase.Text) Show(HandleAt(p) is null ? BrushCursor.Pen : BrushCursor.Open);
    }

    private void Show(BrushCursor cursor)
    {
        if (cursor == Cursor) return;
        Cursor = cursor;
        Changed?.Invoke();
    }

    /// Space: a whole window instead of a line. Again: back to the pen.
    public void PickWindow(Spot pointer)
    {
        if (Phase != BrushPhase.Waiting) return;
        (IsPickingWindow, Window) = (!IsPickingWindow, null);
        Hover(pointer);
        Changed?.Invoke();
    }

    public void TakeScreen() { if (Phase == BrushPhase.Waiting) _ = Take(bounds); }

    /// The arrow keys move the selection. It is cut out again when they rest.
    public void Nudge(int dx, int dy)
    {
        if (Selection is not { } box || drag is not null) return;
        var moved = default(Grip).Drag(box, dx * Scale, dy * Scale, bounds);
        (Selection, nudged) = (moved, moved);
        Changed?.Invoke();
        _ = Rest();
        async Task Rest()
        {
            await Task.Delay(120);
            if (nudged == moved) await ApplyNudge();
        }
    }

    private async Task ApplyNudge()
    {
        if (nudged is not { } box) return;
        nudged = null;
        await Crop(box);
    }

    /// Enter, or a click next to the selection: the result stays, the brush goes.
    public void Leave() => _ = After(End);
    public void Copy() => _ = After(() => { if (result is { } capture) CopyWanted?.Invoke(capture.Id); });

    private async Task After(Action action)
    {
        if (!IsAdjusting) return;
        await ApplyNudge();
        if (Phase != BrushPhase.Ended) action();
    }

    /// Also Escape and the right button.
    public void End()
    {
        if (Phase == BrushPhase.Ended) return;
        Phase = BrushPhase.Ended;
        end.Cancel();
        Ended?.Invoke();
    }

    public void Dispose() { End(); end.Dispose(); }

    // MARK: Text

    private List<Spot> AtFullSize(IReadOnlyList<Spot> points) => [.. points.Select(p => new Spot(p.X / Scale, p.Y / Scale))];

    /// The lines around a stroke, read once for each place, within the window it is in.
    private Reading Around(IReadOnlyList<Spot> points)
    {
        var stroke = Strokes.Bounds(points);
        var window = windows.Cast<Box?>().FirstOrDefault(w => w!.Value.Contains(points[0])) is { } w && w.Contains(new(stroke.X, stroke.Y)) && w.Contains(new(stroke.Right, stroke.Bottom)) ? w : bounds;
        if (reading is not null && Holds(reading.Area, stroke.Grown(Radius * 20, Radius * 2.5).Intersect(window))) return reading;
        var area = BrushPicture.Around(stroke, Radius).Intersect(window);
        var own = new Reading(area) { Task = Rows() };
        reading = own;
        _ = Show();
        return own;

        async Task<List<StrokeText.Row>> Rows() => await BrushPicture.Rows(await frame, area, end.Token);
        async Task Show()
        {
            try { await own.Task; }
            catch (Exception error) when (error is PopException or OperationCanceledException) { if (reading == own) reading = null; return; } // the next stroke tries again
            if (reading == own && Phase == BrushPhase.Drawing) { Preview(); Changed?.Invoke(); }
        }
        static bool Holds(Box outer, Box inner) => inner.X >= outer.X - 0.01 && inner.Y >= outer.Y - 0.01 && inner.Right <= outer.Right + 0.01 && inner.Bottom <= outer.Bottom + 0.01;
    }

    /// Marks the words the stroke would take if the pen were lifted now.
    private void Preview()
    {
        if (Phase != BrushPhase.Drawing || Mode == BrushMode.Screenshot || Points.Count < 2) return;
        // One reading at a time: the pen may well come back before a second one is needed.
        var now = reading is { Task.IsCompleted: false } ? reading : Around(Points);
        if (!now.Task.IsCompletedSuccessfully || Strokes.Length(Points) < 12 * Scale) return;
        Marks = IsLoop ? [] : StrokeText.Choose(now.Task.Result, Points, Radius).Boxes;
    }

    private async Task Settle()
    {
        var points = Points.ToList();
        // A click without moving leaves, also when there is a result.
        if (Strokes.Length(points) < 6 * Scale) { End(); return; }
        // A stroke while a result is shown changes that result, so it always means text.
        var mode = result is null ? Mode : BrushMode.Text;
        var dense = Strokes.Dense(points, 5 * Scale);
        IsLoop = mode == BrushMode.Screenshot || mode == BrushMode.Smart && Strokes.IsLoop(AtFullSize(dense));
        (Phase, Cursor) = (BrushPhase.Reading, BrushCursor.Arrow);
        if (IsLoop) { await Take(Strokes.Bounds(dense, 2 * Scale).Intersect(bounds), isLoop: true); return; }
        Changed?.Invoke();

        var picture = await Frame();
        if (picture is null) return;
        List<StrokeText.Row> rows = [];
        string? problem = null;
        try { rows = await Around(dense).Task; }
        catch (PopException error) { problem = error.Message; }
        catch (OperationCanceledException) { return; }
        var pick = StrokeText.Choose(rows, dense, Radius);
        var (capture, error2) = await Read(picture, pick, problem, dense, isExact: false);
        if (Phase == BrushPhase.Ended) { Drop(capture); return; }
        if (capture is { Source: CaptureSource.BrushOcr })
        {
            // The text stays marked, so that the user can move its ends or draw again.
            var before = result;
            (result, shown, Marks, Phase, Cursor) = (capture, (rows, pick), pick.Boxes, BrushPhase.Text, BrushCursor.Pen);
            Remember(dense, pick, isExact: false);
            Points.Clear();
            Changed?.Invoke();
            if (before is null) Captured?.Invoke(capture, null); else Adjusted?.Invoke(before, capture, null);
        }
        else if (result is not null)
        {
            Drop(capture);
            (Phase, Cursor, Marks) = (BrushPhase.Text, BrushCursor.Pen, shown?.Pick.Boxes ?? []);
            Points.Clear();
            Changed?.Invoke();
            Failed?.Invoke(error2 ?? NothingThere);
        }
        else
        {
            End();
            if (error2 is not null) Failed?.Invoke(error2);
            if (capture is not null) Captured?.Invoke(capture, null);
        }
    }

    private static string NothingThere => L("No text found in that range; kept previous result", "该范围未识别到文字，已保留上一次结果");

    private async Task<Pixels?> Frame()
    {
        try { var picture = await frame; return Phase == BrushPhase.Ended ? null : picture; }
        catch (Exception error) when (error is not OutOfMemoryException) { if (Phase != BrushPhase.Ended) NoFrame(); return null; }
    }

    private void Remember(IReadOnlyList<Spot> stroke, StrokeText.Pick pick, bool isExact) =>
        Place = new(screen, stroke, Scale, OnScreen(Marked(stroke, pick)), isExact, app.Id, app.Name);

    /// The bar goes beside the text and the stroke, which may be a line under it.
    private static Box Marked(IReadOnlyList<Spot> stroke, StrokeText.Pick pick) => pick.Boxes.Aggregate(Strokes.Bounds(stroke), (all, box) => all.Union(box));
    private Rectangle OnScreen(Box box) => Rectangle.FromLTRB(screen.X + (int)Math.Floor(box.X), screen.Y + (int)Math.Floor(box.Y), screen.X + (int)Math.Ceiling(box.Right), screen.Y + (int)Math.Ceiling(box.Bottom));

    private Task<(Capture? Capture, string? Error)> Read(Pixels picture, StrokeText.Pick pick, string? problem, IReadOnlyList<Spot> stroke, bool isExact) =>
        BrushPicture.Read(picture, pick, problem, stroke, Radius, new Capture { AppId = app.Id, AppName = app.Name, Anchor = OnScreen(Marked(stroke, pick)), Screen = screen }, settings, history, end.Token);

    /// The handle under `p`: its bar at the edge of the text and its knob, which sticks out above the first line or below the last.
    public (bool IsStart, Spot At)? HandleAt(Spot p)
    {
        if (Marks.Count == 0) return null;
        double Distance(double x, double top, double bottom) => new Spot(x, Math.Clamp(p.Y, top, bottom)).DistanceTo(p);
        var (first, last, knob) = (Marks[0], Marks[^1], 10 * Scale);
        double start = Distance(first.X, first.Y - knob, first.Bottom), stop = Distance(last.Right, last.Y, last.Bottom + knob);
        if (Math.Min(start, stop) > 9 * Scale) return null;
        return start <= stop ? (true, new(first.X, first.MidY)) : (false, new(last.Right, last.MidY));
    }

    /// One end of the text follows the mouse, character by character. The other one stays.
    private void DragEnd(bool isStart, Spot p)
    {
        if (shown is not { } now || StrokeText.CaretAt(p, now.Rows) is not { } caret) return;
        var pick = StrokeText.Between(now.Rows, isStart ? now.Pick.End : now.Pick.Start, caret);
        if (pick.Boxes.Count == 0) return;
        (dragged, Marks) = (pick, pick.Boxes);
        Changed?.Invoke();
    }

    private async Task SettleDraggedEnd()
    {
        if (shown is not { } now || dragged is not { } pick || result is not { } before) return;
        dragged = null;
        if (pick.Start == now.Pick.Start && pick.End == now.Pick.End || await Frame() is not { } picture) return;
        Phase = BrushPhase.Reading;
        // A stroke along the text stands for it when the place is read again later.
        List<Spot> stroke = [.. pick.Boxes.SelectMany(b => new[] { new Spot(b.X, b.MidY), new Spot(b.Right, b.MidY) })];
        var (capture, error) = await Read(picture, pick, null, stroke, isExact: true);
        if (Phase == BrushPhase.Ended) { Drop(capture); return; }
        Phase = BrushPhase.Text;
        if (capture is not { Source: CaptureSource.BrushOcr })
        {
            Drop(capture);
            Marks = now.Pick.Boxes;
            Changed?.Invoke();
            Failed?.Invoke(error ?? NothingThere);
            return;
        }
        (shown, result, Marks) = ((now.Rows, pick), capture, pick.Boxes);
        Remember(stroke, pick, isExact: true);
        Changed?.Invoke();
        Adjusted?.Invoke(before, capture, null);
    }

    private void Drop(Capture? capture)
    {
        foreach (var path in new[] { capture?.ImagePath, capture?.FallbackImagePath }.OfType<string>()) history.Release(path);
    }

    // MARK: Pictures

    /// A loop, a window or the whole screen becomes a picture. The brush stays with a frame that can be changed.
    private async Task Take(Box box, bool isLoop = false)
    {
        (Phase, Cursor, Selection, IsPickingWindow, Window) = (BrushPhase.Reading, BrushCursor.Arrow, isLoop ? null : box, false, null);
        IsLoop = true;
        Changed?.Invoke();
        if (await Frame() is not { } picture) return;
        var made = await Cut(picture, box);
        if (Phase == BrushPhase.Ended) { Drop(made?.Capture); return; }
        if (made is not { } cut) { End(); return; }
        (Phase, Selection, result) = (BrushPhase.Picture, box, cut.Capture);
        Points.Clear();
        Changed?.Invoke();
        Captured?.Invoke(cut.Capture, cut.Picture);
    }

    private async Task Crop(Box box)
    {
        if (Phase != BrushPhase.Picture || await Frame() is not { } picture) return;
        var turn = ++crops;
        var made = await Cut(picture, box);
        // A newer drag, or the end: this one is not needed any more.
        if (Phase != BrushPhase.Picture || turn != crops || made is not { } cut || result is not { } before) { Drop(made?.Capture); return; }
        // It stays the same screenshot, so its card and its place in the history can be found.
        result = cut.Capture with { Id = before.Id };
        Adjusted?.Invoke(before, result, cut.Picture);
    }

    /// ponytail: cut out of the frozen screen, so a window that is partly covered shows what covers it. `PrintWindow` could do better.
    private async Task<(Capture Capture, Pixels Picture)?> Cut(Pixels picture, Box box)
    {
        var area = Rectangle.Intersect(Rectangle.FromLTRB((int)Math.Floor(box.X), (int)Math.Floor(box.Y), (int)Math.Ceiling(box.Right), (int)Math.Ceiling(box.Bottom)), picture.Bounds);
        if (area.Width < 8 || area.Height < 8) return null;
        var part = picture.Cropped(area);
        var codes = Task.Run(() => Sight.FindCodes(part));
        string path;
        try { path = await Task.Run(() => history.SavePicture(part.EncodePng())); }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException)
        {
            Failed?.Invoke(L($"Could not save the screenshot: {error.Message}", $"无法保存截图：{error.Message}"));
            return null;
        }
        // The card does not wait long for a code. It is added when it turns up later.
        var isEarly = await Task.WhenAny(codes, Task.Delay(300)) == codes;
        if (!isEarly) _ = Later();
        return (new Capture
        {
            Source = CaptureSource.BrushLasso, ImagePath = path, ImageSize = new((int)Math.Round(area.Width / Scale), (int)Math.Round(area.Height / Scale)), QrCode = isEarly ? BrushPicture.QrText(codes) : null,
            AppId = app.Id, AppName = app.Name, Anchor = OnScreen(box), Screen = screen
        }, part);

        async Task Later()
        {
            await Task.WhenAny(codes);
            if (BrushPicture.QrText(codes) is { } code) CodeFound?.Invoke(path, code);
        }
    }
}

/// Which part of the screen a stroke needs.
public static class BrushPicture
{
    /// Where to read for a stroke: the lines around it at full length, and more below than above, where the pen goes next.
    public static Box Around(Box stroke, double radius) => Box.Between(stroke.X - radius * 70, stroke.Y - radius * 4, stroke.Right + radius * 70, stroke.Bottom + radius * 8);

    /// The lines of text inside `area`, in pixels of the whole picture.
    public static async Task<List<StrokeText.Row>> Rows(Pixels picture, Box area, CancellationToken cancel = default)
    {
        var part = Whole(area, picture);
        if (part.Width < 1 || part.Height < 1) throw Outside();
        Box Back(Box b) => b with { X = b.X + part.X, Y = b.Y + part.Y };
        var lines = await TextScanner.Shared.Read(picture.Cropped(part), cancel);
        return StrokeText.Rows(lines.Select(l => new OcrLine(l.Text, Back(l.Box), [.. l.Characters.Select(Back)])));
    }

    private static Rectangle Whole(Box b, Pixels picture) => Rectangle.Intersect(Rectangle.FromLTRB((int)Math.Floor(b.X), (int)Math.Floor(b.Y), (int)Math.Ceiling(b.Right), (int)Math.Ceiling(b.Bottom)), picture.Bounds);
    private static PopException Outside() => new(L("Could not crop the highlighted region from the screen frame; please highlight again", "无法从屏幕画面裁剪涂抹区域，请重新涂抹"), 422);

    /// Only the picked text, and the colour next to it everywhere else, for a service that reads whole pictures.
    public static Pixels? CutOut(Pixels picture, IReadOnlyList<Box> marks)
    {
        if (marks.Count == 0) return null;
        List<Box> boxes = [.. marks.Select(b => b.Grown(0, b.Height * 0.08))];
        var area = Whole(boxes.Aggregate((a, b) => a.Union(b)), picture);
        if (area.Width < 1 || area.Height < 1) return null;
        var part = picture.Cropped(area);
        var plain = new Pixels(area.Width, area.Height);
        var corner = Whole(boxes[0], picture);
        var paint = picture.Data.AsSpan((corner.Y * picture.Width + corner.X) * 4, 4).ToArray();
        for (var i = 0; i < plain.Data.Length; i += 4) paint.CopyTo(plain.Data, i);
        foreach (var box in boxes)
        {
            var r = Whole(box, picture);
            for (var y = r.Top - area.Y; y < r.Bottom - area.Y; y++) part.Row(y).Slice((r.X - area.X) * 4, r.Width * 4).CopyTo(plain.Row(y)[((r.X - area.X) * 4)..]);
        }
        return plain;
    }

    internal static string? QrText(Task<IReadOnlyList<FoundCode>> codes) => codes.IsCompletedSuccessfully ? codes.Result.FirstOrDefault(c => c.IsQr && c.Text.Length > 0)?.Text : null;

    /// Turns picked text into a result, with another service if the user chose one. A picture of the place comes with it, and is the result when there is no text.
    /// `pattern` says where it was. Never gives back the whole screen: a place that cannot be cut out is an error.
    public static async Task<(Capture? Capture, string? Error)> Read(Pixels picture, StrokeText.Pick pick, string? problem, IReadOnlyList<Spot> stroke, double radius, Capture pattern, Settings settings, History history, CancellationToken cancel = default)
    {
        var place = Whole(Strokes.Bounds(stroke, Math.Max(radius * 2.8, 72)), picture);
        if (place.Width < 1 || place.Height < 1) return (null, Outside().Message);
        var (text, error) = (pick.Text, problem is null ? null : L($"Text extraction failed: {problem}", $"文字提取失败：{problem}"));
        if (settings.ActiveOcr is { } service && service.Kind != OcrKind.OnDevice)
        {
            // The service gets the picked lines alone. Where nothing was found on this computer, the surroundings of the stroke.
            var question = CutOut(picture, pick.Boxes) ?? picture.Cropped(Whole(Strokes.Bounds(stroke, Math.Max(radius * 1.4, 24)), picture));
            (text, error) = ("", null);
            try { text = await OcrService.Recognize(question, service, settings, cancel); }
            catch (PopException e) { error = L($"OCR provider \"{service.DisplayName}\" failed: {e.Message}", $"OCR 服务「{service.DisplayName}」识别失败：{e.Message}"); }
            catch (OperationCanceledException) { return (null, null); }
        }
        else if (error is not null) return (null, error);
        try
        {
            var around = picture.Cropped(place);
            var path = await Task.Run(() => history.SavePicture(around.EncodePng()), CancellationToken.None);
            var size = new Size((int)Math.Round(place.Width * 13 / radius), (int)Math.Round(place.Height * 13 / radius));
            if (!string.IsNullOrWhiteSpace(text)) return (pattern with { Source = CaptureSource.BrushOcr, Text = text, FallbackImagePath = path, FallbackImageSize = size }, error);
            var code = QrText(await Finished(Task.Run(() => Sight.FindCodes(around), CancellationToken.None)));
            return (pattern with { Source = CaptureSource.BrushLasso, ImagePath = path, ImageSize = size, QrCode = code }, error);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return (null, L($"Could not save the screenshot: {e.Message}", $"无法保存截图：{e.Message}")); }
    }

    private static async Task<Task<T>> Finished<T>(Task<T> task) { await Task.WhenAny(task); return task; }

    /// Reads the same place again on a new picture of the screen.
    public static async Task<(Capture? Capture, string? Error)> ReadAgain(Pixels picture, BrushPlace place, Settings settings, History history)
    {
        var radius = BrushSession.Width / 2 * place.Scale;
        var pick = StrokeText.Pick.None;
        string? problem = null;
        try { pick = StrokeText.Choose(await Rows(picture, Around(Strokes.Bounds(place.Stroke), radius)), place.Stroke, radius, place.IsExact); }
        catch (PopException error) { problem = error.Message; }
        return await Read(picture, pick, problem, place.Stroke, radius, new Capture { AppId = place.AppId, AppName = place.AppName, Anchor = place.Marked, Screen = place.Screen }, settings, history);
    }
}
