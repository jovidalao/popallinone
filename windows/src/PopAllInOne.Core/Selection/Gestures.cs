using System.Drawing;

namespace PopAllInOne;

/// Something the mouse did that may have selected text. `Window`: where it began.
/// `IsTool`: the pointer had the shape for resizing, moving or drawing, so there was no text under it.
public readonly record struct Gesture(long Id, Point Down, Point Up, int Clicks, bool IsShift, nint Window, bool IsTool);

/// Tells from the mouse alone when text may have been selected, and when a popup that is open has to go.
/// Times are in milliseconds, places in pixels of the desktop. Belongs to one thread.
public sealed class GestureWatch
{
    /// The bar, cards and panels: a click there selects nothing and closes nothing.
    public Func<Point, bool> IsOnPopup { get; set; } = _ => false;
    /// Settings and the history are no popups, but a click there closes the bar.
    public Func<Point, bool> IsOnOwnWindow { get; set; } = _ => false;
    public Func<Point, double> ScaleAt { get; set; } = _ => 1;
    public Func<Point, nint> WindowAt { get; set; } = _ => 0;
    public Func<bool> HasToolPointer { get; set; } = () => false;
    public Func<nint, Rectangle?> FrameOf { get; set; } = _ => null;
    public Func<SuppressModifier> Suppress { get; set; } = () => SuppressModifier.None;
    /// What this computer takes for a double click: milliseconds, and pixels in each direction.
    public (int Time, Size Area) DoubleClick { get; set; } = (500, new(4, 4));

    public event Action<Gesture>? Selected;
    public event Action<Point?>? Dismissed;

    private long id;
    private (Point At, double Time, nint Window, Rectangle? Frame, bool HadShift, bool IsTool)? down;
    private Point last;
    private double longest, way, scrolled;
    private double lastUp = double.NegativeInfinity, lastScroll = double.NegativeInfinity;
    private (Point At, double Time, int Count) click;
    private bool isSuppressed;

    public bool IsPressed => down is not null;
    public nint? PressedWindow => down?.Window;

    /// The gesture whose text is wanted now. An older one must not show anything any more.
    public bool IsCurrent(long gesture) => gesture == id;

    public void Forget()
    {
        Hunt.Log($"gesture {id} forgotten");
        id++;
        down = null;
        (longest, way, isSuppressed) = (0, 0, false);
    }

    public void Press(Point p, KeyModifiers held, double time)
    {
        Hunt.Log($"press {p} popup={IsOnPopup(p)} own={IsOnOwnWindow(p)}");
        if (IsOnPopup(p))
        {
            down = null;
            return;
        }
        if (IsOnOwnWindow(p)) { down = null; Dismissed?.Invoke(p); return; }
        Forget();
        scrolled = 0;
        Dismissed?.Invoke(p);
        var isAgain = time - click.Time <= DoubleClick.Time && Math.Abs(p.X - click.At.X) <= DoubleClick.Area.Width && Math.Abs(p.Y - click.At.Y) <= DoubleClick.Area.Height;
        click = (p, time, isAgain ? click.Count + 1 : 1);
        var window = WindowAt(p);
        down = (p, time, window, FrameOf(window), held.HasFlag(KeyModifiers.Shift), HasToolPointer());
        last = p;
        isSuppressed = Suppress().IsPressed(held);
    }

    public void Move(Point p, KeyModifiers held)
    {
        if (down is not { } start) return;
        isSuppressed |= Suppress().IsPressed(held);
        longest = Math.Max(longest, Distance(p, start.At));
        way += Distance(p, last);
        last = p;
    }

    /// `isCarrying`: the mouse carried a file or a piece of text, or moved the window, and selected nothing.
    public void Release(Point p, KeyModifiers held, double time, bool isCarrying = false)
    {
        if (down is not { } start) return;
        Move(p, held);
        down = null;
        lastUp = time;
        scrolled = 0;
        Hunt.Log($"release {p} popup={IsOnPopup(p)} suppressed={isSuppressed} carrying={isCarrying} longest={longest:0} way={way:0} clicks={click.Count} tool={start.IsTool} frame={start.Frame} now={FrameOf(start.Window)}");
        if (IsOnPopup(p) || isSuppressed || isCarrying) return;
        // The mouse moved or resized the window, not what is in it.
        if (start.Frame is { } before && FrameOf(start.Window) is { } after && (Math.Abs(before.X - after.X) > 3 || Math.Abs(before.Y - after.Y) > 3 || Math.Abs(before.Width - after.Width) > 3 || Math.Abs(before.Height - after.Height) > 3)) return;
        var isShift = start.HadShift || held.HasFlag(KeyModifiers.Shift);
        // Three units are enough for one narrow letter. A small circle back to where it began counts as well.
        var isDrag = Math.Max(longest, Math.Min(way, 12 * ScaleAt(p))) >= 3 * ScaleAt(p) && time - start.Time < 60_000;
        if (isDrag || click.Count > 1 || isShift) Selected?.Invoke(new(id, start.At, p, click.Count, isShift, start.Window, start.IsTool));
    }

    /// `delta`: 120 for one notch of a wheel. A touchpad sends less.
    public void Scroll(Point p, int delta, double time)
    {
        if (down is not null) return; // the document may scroll while text is being selected
        if (time - lastScroll > 450) scrolled = 0;
        lastScroll = time;
        scrolled += Math.Abs(delta);
        // Fingers that leave a touchpad often scroll a bit.
        if (scrolled < (time - lastUp < 220 ? 78 : 30) || IsOnPopup(p)) return;
        scrolled = 0;
        Forget();
        Dismissed?.Invoke(p);
    }

    /// The right button, the middle one, or a key: whatever was selected is not wanted.
    public void Other(Point? p)
    {
        if (p is { } at && IsOnPopup(at)) return;
        Hunt.Log($"other {p}");
        Forget();
        Dismissed?.Invoke(p);
    }

    private static double Distance(Point a, Point b) => Math.Sqrt((double)(a.X - b.X) * (a.X - b.X) + (double)(a.Y - b.Y) * (a.Y - b.Y));
}

/// Ctrl+C twice in a row.
public sealed class DoubleCopy
{
    private const int Interval = 400;
    private (double Time, uint Version)? first;

    /// The version of the clipboard at the first press, when this is the second. The caller waits for the copy to arrive instead of using what was there before.
    public uint? Press(double time, uint clipboardVersion)
    {
        if (first is { } f && time - f.Time <= Interval) { first = null; return f.Version; }
        first = (time, clipboardVersion);
        return null;
    }
}

/// Where a selection is, and whether two readings of it are the same.
public static class SelectionRules
{
    /// The box the bar goes next to, from what the app says about the lines of its selection (`lines`, may be empty or nonsense) and from where the mouse was.
    /// Null: that text is somewhere else and has nothing to do with the mouse.
    public static Rectangle? Anchor(IReadOnlyList<RectangleF> lines, Point down, Point up, Rectangle desktop, double scale, bool isUnderMouse)
    {
        var real = lines.Where(l => l.Width > 0.5 && l.Height > 0.5 && float.IsFinite(l.X) && float.IsFinite(l.Y) && l.Width < 12_000 && l.Height < 12_000 && Rectangle.Inflate(desktop, 120, 120).IntersectsWith(Rectangle.Ceiling(l))).ToList();
        if (real.Count == 0) return AtMouse(down, up, scale);
        var all = Rectangle.Ceiling(real.Aggregate(RectangleF.Union));
        int U(double units) => (int)Math.Round(units * scale);
        var near = Rectangle.Inflate(all, U(360), U(340));
        if (!near.Contains(down) && !near.Contains(up) && (up.Y < all.Top - U(240) || up.Y > all.Bottom + U(240))) return isUnderMouse ? AtMouse(down, up, scale) : null;
        // Several paragraphs: next to where the mouse is, not far away where they begin.
        return all.Height > U(140) ? new(Math.Clamp(up.X, all.Left, all.Right) - U(24), up.Y - U(12), U(48), U(26)) : all;
    }

    public static Rectangle AtMouse(Point down, Point up, double scale)
    {
        int U(double units) => (int)Math.Round(units * scale);
        int dx = Math.Abs(up.X - down.X), dy = Math.Abs(up.Y - down.Y);
        if (dy > U(36) || dx > U(420)) return new(up.X - U(24), up.Y - U(12), U(48), U(26));
        // Enough above and below for the lines the mouse was in.
        return new(Math.Min(down.X, up.X), Math.Min(down.Y, up.Y) - U(12), Math.Max(dx, U(8)), dy + U(22));
    }

    /// An editor keeps its selection while the mouse drags over something else. That old text is not what was meant.
    public static bool Misses(Rectangle editor, Point down, Point up) =>
        editor.Width > 1 && editor.Height > 1 && Rectangle.Inflate(editor, 4, 4) is var box && !box.Contains(down) && !box.Contains(up);

    /// An app's own words about its selection and the clipboard differ in line breaks, spaces after list marks and pictures.
    public static bool IsSameText(string a, string b)
    {
        static IEnumerable<char> Bare(string s) => s.Where(c => !char.IsWhiteSpace(c) && c is not ('\uFFFC' or '\u200B'));
        return Bare(a).SequenceEqual(Bare(b));
    }

    /// A drag in these moves files, cells or shapes. Copying them would leave traces: a dashed border in a spreadsheet, a picture of many megabytes on the clipboard.
    /// The shortcut still copies there.
    public static bool DragsObjects(string? app) => app is "explorer.exe" or "excel.exe" or "et.exe" || AppCategories.Of(app) == AppCategory.DesignOrMedia;
}
