using System.Drawing;

namespace PopAllInOne;

/// Where the action bar sits relative to the selection: on which side, how far away, and how far off centre.
/// All measures are in the units of the interface (1/96 inch), with y growing downwards.
public sealed record BarPlacement
{
    /// Clear space around the bar inside its window, room for the shadow.
    public const float Margin = 10;
    public const float DefaultGap = 18;
    /// Free space the bar keeps to an app's own popup.
    public const float Clearance = 6;

    private readonly float gap = DefaultGap;
    private readonly float shift;

    public bool IsBelow { get; init; }
    /// Between the bar itself and the selection.
    public float Gap { get => gap; init => gap = float.IsFinite(value) ? Math.Clamp(value, 6, 240) : DefaultGap; }
    /// The bar's centre relative to the selection's, positive to the right.
    public float Shift { get => shift; init => shift = float.IsFinite(value) ? Math.Clamp(value, -240, 240) : 0; }

    /// What the user meant by dragging the bar's window from `start` to `end`. The shift counts from where the bar was, not from the selection:
    /// the screen edge or late buttons may have put it off centre. Close to the usual spot means that spot.
    public BarPlacement Dragged(RectangleF start, RectangleF end, RectangleF anchor)
    {
        var isBelow = MidY(end) > MidY(anchor);
        var distance = Margin + (isBelow ? end.Top - anchor.Bottom : anchor.Top - end.Bottom);
        var moved = Shift + end.X - start.X;
        return new() { IsBelow = isBelow, Gap = Math.Abs(distance - DefaultGap) < 7 ? DefaultGap : distance, Shift = Math.Abs(moved) < 12 ? 0 : moved };
    }

    /// The place of a window of `size` (margin included). It takes the first of these that is on the screen and clear of `obstacles`: this placement, the other side of the
    /// selection, then beyond the obstacles on either side. With `isFixed`, this placement only has to be on the screen.
    public RectangleF Frame(SizeF size, RectangleF anchor, RectangleF screen, IReadOnlyList<RectangleF>? obstacles = null, bool isFixed = false)
    {
        obstacles ??= [];
        var area = RectangleF.FromLTRB(screen.Left + 8, screen.Top + 6, screen.Right - 8, screen.Bottom - 8);
        RectangleF Spot(BarPlacement p) => new(Math.Max(area.Left, Math.Min(MidX(anchor) + p.Shift - size.Width / 2, area.Right - size.Width)),
            p.IsBelow ? anchor.Bottom + p.Gap - Margin : anchor.Top - p.Gap - size.Height + Margin, size.Width, size.Height);
        BarPlacement Beyond(bool below)
        {
            var side = obstacles.Where(o => MidY(o) > MidY(anchor) == below).ToList();
            var edge = side.Count == 0 ? 0 : below ? side.Max(o => o.Bottom) - anchor.Bottom : anchor.Top - side.Min(o => o.Top);
            return new() { IsBelow = below, Gap = edge + Clearance + 2, Shift = Shift };
        }
        RectangleF[] spots = [Spot(this), Spot(new() { IsBelow = !IsBelow, Shift = Shift }), Spot(Beyond(IsBelow)), Spot(Beyond(!IsBelow))];
        var onScreen = Enumerable.Range(0, 4).Where(i => spots[i].Top >= area.Top && spots[i].Bottom <= area.Bottom).ToList();
        if (onScreen.Count == 0) return Into(spots[1], area);
        return spots[onScreen.FirstOrDefault(i => isFixed && i == 0 || !Collides(spots[i], obstacles), onScreen[0])];
    }

    public static bool Collides(RectangleF window, IEnumerable<RectangleF> obstacles) => obstacles.Any(o => o.IntersectsWith(Reach(window)));

    /// The bar in its window, with the free space it wants around it.
    public static RectangleF Reach(RectangleF window) => RectangleF.Inflate(window, Clearance - Margin, Clearance - Margin);

    private static float MidX(RectangleF r) => r.X + r.Width / 2;
    private static float MidY(RectangleF r) => r.Y + r.Height / 2;

    public static RectangleF Into(RectangleF window, RectangleF area) => window with
    {
        X = Math.Max(area.Left, Math.Min(window.X, area.Right - window.Width)), Y = Math.Max(area.Top, Math.Min(window.Y, area.Bottom - window.Height))
    };
}

/// The buttons an app shows inside its own window, and where they were looked for.
public sealed record PopupControls(IReadOnlyList<RectangleF> Frames, IReadOnlyList<RectangleF>? Areas = null)
{
    public bool WasSeen(RectangleF frame) => Areas is null || Areas.Any(a => a.IntersectsWith(frame));
}

/// Tells an app's own popup from the page around it, by looking at the buttons near the selection more than once.
/// `before` is the page when the mouse was let go, too early for a popup.
public sealed class PopupWatch(PopupControls? before = null)
{
    /// The page's own buttons, as far as is known.
    private PopupControls? known = before;
    private int silences;

    public bool HasLooked { get; private set; }
    /// Asked twice, because a page can be asleep the first time. After that the app has nothing to say.
    public bool ReadsControls => silences < 2;
    public void GotNoAnswer() => silences++;

    /// A button that was not there before is a popup, a single one too, but only where somebody has looked before. The first look also takes a group of buttons under the
    /// bar for one, unless there are as many `across` the selection: then it is the page. `windows`: small ones in front of the document.
    public List<RectangleF> Obstacles(IReadOnlyList<RectangleF> windows, PopupControls? controls, RectangleF bar, RectangleF across)
    {
        if (controls is null) return [.. windows];
        var here = controls.Frames.Where(f => f.IntersectsWith(bar)).ToList();
        var popup = known is null ? [] : here.Where(f => known.WasSeen(f) && !known.Frames.Any(k => IsSame(k, f))).ToList();
        if (!HasLooked)
        {
            if (here.Count > 1 && controls.Frames.Count(f => f.IntersectsWith(across)) < 2) popup = here;
            (known, HasLooked) = (controls, true);
        }
        // A toolbar's own padding is not a button.
        return [.. windows, .. popup.Select(f => RectangleF.Inflate(f, 6, 6))];
    }

    /// A page can settle by a pixel or two without anything new on it.
    private static bool IsSame(RectangleF a, RectangleF b) => Math.Abs(a.Left - b.Left) < 3 && Math.Abs(a.Right - b.Right) < 3 && Math.Abs(a.Top - b.Top) < 3 && Math.Abs(a.Bottom - b.Bottom) < 3;
}

/// The bar next to one selection, in pixels: the place it was given, and the side it is really on. `screen` is without the taskbar.
public sealed class BarPlace(Rectangle anchor, Rectangle screen, double scale)
{
    public BarPlacement Placement { get; set; } = new();
    /// The user put it there in this very app, so nothing moves it away.
    public bool IsFixed { get; set; }
    public bool IsBelow { get; private set; }

    public Rectangle Frame(Size size, IReadOnlyList<Rectangle>? obstacles = null)
    {
        var frame = Pixels(Placement.Frame(Units(size), Units(anchor), Units(screen), obstacles?.Select(Units).ToList(), IsFixed));
        IsBelow = frame.Y + frame.Height / 2 > anchor.Y + anchor.Height / 2;
        return new(frame.Location, size);
    }

    /// The same area on the other side of the selection.
    public Rectangle Across(Rectangle bar)
    {
        var isBelow = bar.Y + bar.Height / 2 > anchor.Y + anchor.Height / 2;
        return Pixels(BarPlacement.Reach(new BarPlacement { IsBelow = !isBelow, Shift = Placement.Shift }.Frame(Units(bar.Size), Units(anchor), Units(screen))));
    }

    /// The bar with the free space it wants around it.
    public Rectangle Reach(Rectangle bar) => Pixels(BarPlacement.Reach(Units(bar)));
    public bool Collides(Rectangle bar, IReadOnlyList<Rectangle> obstacles) => BarPlacement.Collides(Units(bar), obstacles.Select(Units));

    public List<Rectangle> Obstacles(PopupWatch watch, IReadOnlyList<Rectangle> windows, IReadOnlyList<Rectangle>? controls, IReadOnlyList<Rectangle> areas, Rectangle bar) =>
        [.. watch.Obstacles([.. windows.Select(Units)], controls is null ? null : new([.. controls.Select(Units)], [.. areas.Select(Units)]), Units(Reach(bar)), Units(Across(bar))).Select(Pixels)];

    public void Dragged(Rectangle start, Rectangle end) => Placement = Placement.Dragged(Units(start), Units(end), Units(anchor));

    /// The window has a new size. The edge next to the text stays where it is.
    public Rectangle Resized(Rectangle old, Size size)
    {
        var margin = (int)(8 * scale);
        var frame = new Rectangle(old.X + (old.Width - size.Width) / 2, IsBelow ? old.Y : old.Bottom - size.Height, size.Width, size.Height);
        return Rectangle.Round(BarPlacement.Into(frame, Rectangle.Inflate(screen, -margin, -margin)));
    }

    private RectangleF Units(Rectangle r) => new((float)(r.X / scale), (float)(r.Y / scale), (float)(r.Width / scale), (float)(r.Height / scale));
    private SizeF Units(Size s) => new((float)(s.Width / scale), (float)(s.Height / scale));
    private Rectangle Pixels(RectangleF r) => Rectangle.Round(new((float)(r.X * scale), (float)(r.Y * scale), (float)(r.Width * scale), (float)(r.Height * scale)));
}

/// Where a panel goes, in pixels: under what it is about, or above when there is more room. While it grows it stays on that side, and the edge next to the text stays where it is.
/// `expected`: how high it can get, in units.
public sealed class PanelPlace(Rectangle about, Rectangle screen, double scale, double expected = 0)
{
    private bool? isBelow;

    public Rectangle Frame(Size size)
    {
        int Units(double units) => (int)Math.Round(units * scale);
        var (top, bottom) = (screen.Y + Units(12), screen.Bottom - Units(12));
        var (below, above) = (about.Bottom + Units(6), about.Y - Units(8));
        isBelow ??= bottom - below >= Math.Max(size.Height, Units(expected)) || bottom - below >= above - top;
        var left = screen.X + Units(10);
        return new(Math.Max(left, Math.Min(about.X + (about.Width - size.Width) / 2, screen.Right - Units(10) - size.Width)),
            Math.Max(top, isBelow.Value ? Math.Min(below, bottom - size.Height) : Math.Min(above, bottom) - size.Height), size.Width, size.Height);
    }
}
