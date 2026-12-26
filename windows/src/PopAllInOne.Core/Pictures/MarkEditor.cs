namespace PopAllInOne;

/// Where marks lie on a picture that is shown `width` by `height`. The window and the saved picture use the same places.
public static class MarkShape
{
    /// The size of the letters, in units.
    public const double Letters = 5.5;
    private static readonly MarkTool[] Order = [MarkTool.Mosaic, MarkTool.Mask, MarkTool.Box, MarkTool.Arrow, MarkTool.Text, MarkTool.Number];

    /// The width of a line. Everything else is a multiple of it, so that marks keep their weight on a small picture and on a whole screen.
    public static double Unit(double width, double height) => Math.Max(3.5, Math.Sqrt(width * height) * 0.0065);

    public static IEnumerable<Mark> InOrder(IReadOnlyCollection<Mark> marks) => Order.SelectMany(tool => marks.Where(m => m.Tool == tool));

    /// Numbers follow their order, so taking one away leaves no gap.
    public static string TextOf(Mark mark, IEnumerable<Mark> all) => mark.Tool != MarkTool.Number ? mark.Text : (1 + all.Where(m => m.Tool == MarkTool.Number).TakeWhile(m => m.Id != mark.Id).Count()).ToString();

    /// A label starts at the place where it was put and stays inside the picture. A number is centred on it.
    public static Box Label(Mark mark, double width, double height, double unit)
    {
        var (x, y) = (mark.From.X * width, mark.From.Y * height);
        if (mark.Tool == MarkTool.Number) return new(x - unit * 3.8, y - unit * 3.8, unit * 7.6, unit * 7.6);
        var text = Lettering.Measure(mark.Text, unit * Letters, Math.Max(width - unit * 3.2, 1), true);
        var (w, h) = (Math.Ceiling(text.Width) + unit * 3.2, Math.Ceiling(text.Height) + unit * 1.6);
        return new(Math.Max(0, Math.Min(x, width - w)), Math.Max(0, Math.Min(y - h / 2, height - h)), w, h);
    }

    /// The corners of an arrow that points at `b`.
    public static Spot[] Arrow(Spot a, Spot b, double unit)
    {
        var length = Math.Max(a.DistanceTo(b), 1);
        var (dx, dy) = ((b.X - a.X) / length, (b.Y - a.Y) / length);
        var head = Math.Min(unit * 5, length * 0.6);
        var (half, shaft, neck) = (head * 0.52, head * 0.17, length - head * 0.86);
        Spot P(double t, double side) => new(a.X + dx * t - dy * side, a.Y + dy * t + dx * side);
        return [P(0, shaft * 0.5), P(neck, shaft), P(length - head, half), P(length, 0), P(length - head, -half), P(neck, -shaft), P(0, -shaft * 0.5)];
    }

    /// Outlines only count near their line, so that something can still be put inside a box.
    public static bool Hits(Mark mark, Spot p, double width, double height, double unit)
    {
        var slop = Math.Max(6, unit);
        var box = mark.Box.Scaled(width, height);
        switch (mark.Tool)
        {
            case MarkTool.Mosaic or MarkTool.Mask: return box.Grown(4, 4).Contains(p);
            case MarkTool.Text or MarkTool.Number: return Label(mark, width, height, unit).Grown(2, 2).Contains(p);
            case MarkTool.Box: return box.Grown(slop, slop).Contains(p) && !(box.Width > 2 * slop && box.Height > 2 * slop && box.Grown(-slop, -slop).Contains(p));
            default:
                Spot a = new(mark.From.X * width, mark.From.Y * height), b = new(mark.To.X * width, mark.To.Y * height);
                var (dx, dy) = (b.X - a.X, b.Y - a.Y);
                var t = Math.Clamp(((p.X - a.X) * dx + (p.Y - a.Y) * dy) / Math.Max(dx * dx + dy * dy, 1), 0, 1);
                return p.DistanceTo(new(a.X + t * dx, a.Y + t * dy)) <= slop * 1.5;
        }
    }
}

/// What is being drawn on one screenshot. Points are in the picture as it is shown, `width` by `height`.
public sealed class MarkEditor
{
    private const string LastTool = "annotation.tool";

    private readonly List<Mark> marks = [];
    private readonly Stack<Mark[]> steps = new();
    private HashSet<Guid> covers = [];
    private MarkTool tool;

    /// `found`: what is private in it, or null when nobody has looked yet.
    public MarkEditor(Pixels picture, IReadOnlyList<SensitiveRegion>? found)
    {
        Picture = picture;
        // Someone who comes in through "3 found · Redact" is here to cover things.
        tool = found is { Count: > 0 } ? MarkTool.Mask : Enum.TryParse<MarkTool>(Remembered.Get(LastTool), out var last) ? last : MarkTool.Box;
        if (found is not null) Cover(found);
    }

    public Pixels Picture { get; }
    public IReadOnlyList<Mark> Marks => marks;
    /// A label that is being written, at its place from 0 to 1.
    public Spot? TypingAt { get; private set; }
    public string Typed { get; set; } = "";
    /// How much was covered by itself. Null while it is still being looked for.
    public int? Found { get; private set; }
    public bool CouldNotLook { get; private set; }
    public bool CanUndo => steps.Count > 0 && TypingAt is null;
    /// Closing would lose something the user did.
    public bool HasOwnMarks => marks.Exists(m => !covers.Contains(m.Id));
    public event Action? Changed;

    public MarkTool Tool
    {
        get => tool;
        set
        {
            CommitTyping();
            tool = value;
            Remembered.Set(LastTool, value.ToString());
            Changed?.Invoke();
        }
    }

    public string Hint => Found is not { } count ? L("Looking for sensitive info on this computer…", "正在本机查找敏感信息…")
        : count > 0 && marks.Count > 0 ? L($"{count} covered (names not included) · click one to uncover it, Ctrl+Z for all", $"已遮盖 {count} 处（不含姓名）· 点一下去掉，Ctrl+Z 全部去掉")
        : CouldNotLook ? L("Couldn't check for sensitive info; cover it by hand", "没能自动查找敏感信息，请手动遮盖")
        : tool switch
        {
            MarkTool.Text => L("Click where the text goes · drag it to move", "点一下输入文字 · 拖动可移位"),
            MarkTool.Number => L("Click to place the next number · drag it to move", "点一下放下一个序号 · 拖动可移位"),
            _ => L("Drag to draw · click a mark to remove it", "拖动画出 · 点一下标注可去掉")
        };

    /// Looks for what is private, unless somebody did before.
    public async Task Look(CancellationToken cancel = default)
    {
        if (Found is not null) return;
        IReadOnlyList<SensitiveRegion> regions = [];
        try { regions = await Sight.FindSensitive(Picture, cancel); }
        catch (OperationCanceledException) { return; }
        catch (Exception) { CouldNotLook = true; } // whatever it was: the user is told to look by hand
        Cover(regions);
        Changed?.Invoke();
    }

    /// One step for Ctrl+Z, so that all of them can be taken off at once.
    private void Cover(IReadOnlyList<SensitiveRegion> regions)
    {
        Found = regions.Count;
        if (regions.Count == 0) return;
        var masks = regions.Select(r => Mark.Cover(r.Box)).ToList();
        covers = [.. masks.Select(m => m.Id)];
        Change(all => all.AddRange(masks));
    }

    public void Change(Action<List<Mark>> edit)
    {
        steps.Push([.. marks]);
        edit(marks);
        Changed?.Invoke();
    }

    public void Undo()
    {
        if (!CanUndo) return;
        var last = steps.Pop();
        marks.Clear();
        marks.AddRange(last);
        Changed?.Invoke();
    }

    public void CommitTyping()
    {
        if (TypingAt is not { } at) return;
        var text = Typed.Trim();
        (TypingAt, Typed) = (null, "");
        if (text.Length > 0) Change(all => all.Add(new(MarkTool.Text, at, at, text))); else Changed?.Invoke();
    }

    public void DropTyping() { (TypingAt, Typed) = (null, ""); Changed?.Invoke(); }

    // MARK: The pointer

    public double UnitAt(double width) => MarkShape.Unit(Picture.Width, Picture.Height) * width / Math.Max(Picture.Width, 1);

    /// A label or number under the pointer: those can be dragged to another place.
    public Mark? Movable(Spot p, double width, double height) => marks.FindLast(m => Mark.IsPlacedByClick(m.Tool) && MarkShape.Hits(m, p, width, height, UnitAt(width)));

    public void Click(Spot p, double width, double height)
    {
        if (TypingAt is not null) { CommitTyping(); return; }
        Spot place = new(p.X / width, p.Y / height);
        if (Mark.IsPlacedByClick(tool))
        {
            if (Movable(p, width, height) is { } hit)
            {
                if (hit.Tool == MarkTool.Text && tool == MarkTool.Text) (TypingAt, Typed) = (hit.From, hit.Text); // a click on a label edits it
                Change(all => all.RemoveAll(m => m.Id == hit.Id));
            }
            else if (tool == MarkTool.Number) Change(all => all.Add(new(MarkTool.Number, place, place)));
            else { (TypingAt, Typed) = (place, ""); Changed?.Invoke(); }
        }
        else if (MarkShape.InOrder(marks).LastOrDefault(m => MarkShape.Hits(m, p, width, height, UnitAt(width))) is { } hit) Change(all => all.RemoveAll(m => m.Id == hit.Id));
    }

    /// The mark that a drag draws. Null: it is too short to be one.
    public Mark? Drawn(Spot a, Spot b, double width, double height)
    {
        if (Mark.IsPlacedByClick(tool)) return null;
        Spot Inside(Spot p) => new(Math.Clamp(p.X / width, 0, 1), Math.Clamp(p.Y / height, 0, 1));
        var mark = new Mark(tool, Inside(a), Inside(b));
        var box = mark.Box.Scaled(width, height);
        return (tool == MarkTool.Arrow ? Math.Sqrt(box.Width * box.Width + box.Height * box.Height) >= 12 : box.Width >= 8 && box.Height >= 8) ? mark : null;
    }

    public void Move(Mark moved) => Change(all => { if (all.FindIndex(m => m.Id == moved.Id) is >= 0 and var i) all[i] = moved; });
}
