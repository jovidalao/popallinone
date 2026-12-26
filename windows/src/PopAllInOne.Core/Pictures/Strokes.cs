namespace PopAllInOne;

/// What a stroke of the brush is: a line over text, or a loop around something.
public static class Strokes
{
    /// `points` in the units of the screen at 100 %. True for a loop.
    public static bool IsLoop(IReadOnlyList<Spot> points, double brushWidth = 26)
    {
        var bounds = Bounds(points);
        var stroke = Thinned(points, 6);
        if (stroke.Count < 6) return false;
        var length = Length(stroke);
        var diagonal = Math.Sqrt(bounds.Width * bounds.Width + bounds.Height * bounds.Height);
        var (least, most) = (Math.Min(bounds.Width, bounds.Height), Math.Max(bounds.Width, bounds.Height));
        var (turned, reversals) = Turns(stroke);
        turned = Math.Abs(turned);
        var gap = diagonal > 1 ? stroke[^1].DistanceTo(stroke[0]) / diagonal : 1;
        var fill = Area(stroke) / Math.Max(bounds.Area, 1);

        // A clear loop comes first, so that a circle around a single line of text counts as one.
        if (turned >= 3.85 && gap <= 0.45 && least >= 18 && fill >= 0.25) return true;
        if (least >= 22 && fill >= 0.30 && reversals <= 1 && CrossesItself(stroke)) return true;
        // Flat and open: over one or two lines.
        if (least < Math.Max(brushWidth * 1.35, 34) && most / Math.Max(least, 1) > 2.6) return false;
        // Back and forth.
        if (reversals >= 2 && turned < 3.6 && fill < 0.32) return false;
        return turned >= 3.25 && gap <= 0.52 && least >= 22 && fill >= 0.24 && reversals <= 1
            || gap <= 0.46 && length >= diagonal * 1.68 && least >= 24 && fill >= 0.30 && reversals <= 1;
    }

    /// Points in between, so that a fast stroke with few of them misses nothing.
    public static List<Spot> Dense(IReadOnlyList<Spot> points, double step = 6)
    {
        if (points.Count < 2) return [.. points];
        List<Spot> all = [points[0]];
        for (var i = 1; i < points.Count; i++)
        {
            var (a, b) = (points[i - 1], points[i]);
            var parts = Math.Max(1, (int)Math.Ceiling(a.DistanceTo(b) / step));
            for (var k = 1; k <= parts; k++) all.Add(new(a.X + (b.X - a.X) * k / parts, a.Y + (b.Y - a.Y) * k / parts));
        }
        return all;
    }

    public static Box Bounds(IReadOnlyList<Spot> points, double margin = 0)
    {
        if (points.Count == 0) return default;
        var (left, top) = (points.Min(p => p.X) - margin, points.Min(p => p.Y) - margin);
        return new(left, top, Math.Max(points.Max(p => p.X) + margin - left, 1), Math.Max(points.Max(p => p.Y) + margin - top, 1));
    }

    public static double Length(IReadOnlyList<Spot> points) => Enumerable.Range(1, Math.Max(points.Count - 1, 0)).Sum(i => points[i].DistanceTo(points[i - 1]));

    /// Whether `p` is inside the closed line through `points`.
    public static bool Encloses(IReadOnlyList<Spot> points, Spot p)
    {
        // By the winding number: a loop that was drawn twice has no holes.
        var winding = 0;
        for (var i = 0; i < points.Count; i++)
        {
            var (a, b) = (points[i], points[(i + 1) % points.Count]);
            var side = (b.X - a.X) * (p.Y - a.Y) - (p.X - a.X) * (b.Y - a.Y);
            if (a.Y <= p.Y && b.Y > p.Y && side > 0) winding++;
            else if (a.Y > p.Y && b.Y <= p.Y && side < 0) winding--;
        }
        return winding != 0;
    }

    private static List<Spot> Thinned(IReadOnlyList<Spot> points, double spacing)
    {
        if (points.Count == 0) return [];
        List<Spot> some = [points[0]];
        foreach (var p in points) if (p.DistanceTo(some[^1]) >= spacing) some.Add(p);
        if (some[^1] != points[^1]) some.Add(points[^1]);
        return some;
    }

    /// How far the pen turned in all, with its direction, and how often it went straight back.
    private static (double Turned, int Reversals) Turns(List<Spot> points)
    {
        var (turned, reversals) = (0.0, 0);
        for (var i = 1; i < points.Count - 1; i++)
        {
            Spot a = new(points[i].X - points[i - 1].X, points[i].Y - points[i - 1].Y), b = new(points[i + 1].X - points[i].X, points[i + 1].Y - points[i].Y);
            if (a.DistanceTo(default) <= 0.5 || b.DistanceTo(default) <= 0.5) continue;
            var angle = Math.Atan2(a.X * b.Y - a.Y * b.X, a.X * b.X + a.Y * b.Y);
            if (Math.Abs(angle) > 2.45) reversals++; else turned += angle;
        }
        return (turned, reversals);
    }

    private static double Area(List<Spot> points) =>
        Math.Abs(points.Select((p, i) => points[(i + 1) % points.Count] is var q ? p.X * q.Y - q.X * p.Y : 0).Sum()) / 2;

    private static bool CrossesItself(List<Spot> points)
    {
        var last = points.Count - 1;
        var step = Math.Max(1, last / 90); // a long stroke is looked at in 90 parts
        for (var i = 0; i < last; i += step)
            for (var j = Math.Min(i + step, last) + step * 2; j < last; j += step)
                if (Cross(points[i], points[Math.Min(i + step, last)], points[j], points[Math.Min(j + step, last)])) return true;
        return false;
    }

    private static bool Cross(Spot a, Spot b, Spot c, Spot d)
    {
        static double Side(Spot p, Spot q, Spot r) => (q.X - p.X) * (r.Y - p.Y) - (q.Y - p.Y) * (r.X - p.X);
        return Side(a, b, c) * Side(a, b, d) < 0 && Side(c, d, a) * Side(c, d, b) < 0;
    }
}

/// Decides which text a stroke of the highlighter means. A line drawn by hand is rarely where the text is: it wobbles, starts a bit late, sits between two lines.
/// So the stroke first chooses lines, then words on them, instead of collecting every character within reach of the brush. In pixels.
public static class StrokeText
{
    /// One line of text in one column. `Boxes` has one for each `char`.
    public sealed record Row(string Text, IReadOnlyList<Box> Boxes, Box Box)
    {
        /// Punctuation and spaces belong to no word.
        public List<Range> Words { get; } = WordBreaks.In(Text);
        public double Height => Box.Height;
    }

    /// `Boxes`: one for each row, in the order of reading.
    public sealed record Pick(string Text, IReadOnlyList<Box> Boxes, Caret Start, Caret End)
    {
        public static readonly Pick None = new("", [], default, default);
    }

    /// A place between two characters: either end of a pick, for dragging.
    public readonly record struct Caret(int Row, int Index);

    private readonly record struct Span(double From, double To);

    // MARK: Rows

    /// Lines in pixels. Pieces of one line are put together again. Columns stay apart.
    public static List<Row> Rows(IEnumerable<OcrLine> lines)
    {
        List<Row> rows = [];
        foreach (var piece in lines.Select(RowOf).OfType<Row>().OrderBy(r => r.Box.X))
        {
            var i = rows.FindIndex(r =>
            {
                var (em, gap) = (Math.Min(r.Height, piece.Height), piece.Box.X - r.Box.Right);
                return Math.Abs(r.Box.MidY - piece.Box.MidY) <= em * 0.5 && gap > -em * 0.3 && gap <= em;
            });
            if (i < 0) { rows.Add(piece); continue; }
            var (row, size, space) = (rows[i], Math.Min(rows[i].Height, piece.Height), piece.Box.X - rows[i].Box.Right);
            var (text, boxes) = (row.Text, row.Boxes.ToList());
            if (!char.IsWhiteSpace(text[^1]) && !char.IsWhiteSpace(piece.Text[0]) && (space > size * 0.6 || space > size * 0.18 && (char.IsAsciiLetterOrDigit(text[^1]) || char.IsAsciiLetterOrDigit(piece.Text[0]))))
            {
                text += " ";
                boxes.Add(new(row.Box.Right, piece.Box.Y, Math.Max(space, 0), size));
            }
            rows[i] = new(text + piece.Text, [.. boxes, .. piece.Boxes], row.Box.Union(piece.Box));
        }
        return [.. rows.OrderBy(r => r.Box.MidY)];
    }

    private static Row? RowOf(OcrLine line)
    {
        if (string.IsNullOrWhiteSpace(line.Text) || line.Box.Width <= 0 || line.Box.Height <= 0) return null;
        // Without places for the characters, they share the line evenly.
        var each = line.Box.Width / line.Text.Length;
        var boxes = line.Characters.Count == line.Text.Length ? line.Characters : [.. Enumerable.Range(0, line.Text.Length).Select(i => new Box(line.Box.X + i * each, line.Box.Y, each, line.Box.Height))];
        var real = boxes.Where((_, i) => !char.IsWhiteSpace(line.Text[i])).ToList();
        double height = real.Select(b => b.Height).Order().ElementAt(real.Count / 2), middle = real.Select(b => b.MidY).Order().ElementAt(real.Count / 2);
        return new(line.Text, boxes, new(real[0].X, middle - height / 2, Math.Max(real[^1].Right - real[0].X, 1), height));
    }

    // MARK: Picking

    /// `exact`: the characters under the stroke and nothing more. `radius` is half of the brush, in pixels.
    public static Pick Choose(IReadOnlyList<Row> rows, IReadOnlyList<Spot> stroke, double radius, bool exact = false)
    {
        if (stroke.Count < 2 || rows.Count == 0) return Pick.None;
        var spans = InsideLoop(rows, stroke, radius) ?? UnderStroke(rows, stroke, radius);
        return Result(rows, spans.Select(s => (s.Key, Characters(rows[s.Key], s.Value, exact))));
    }

    private static Pick Result(IReadOnlyList<Row> rows, IEnumerable<(int Row, (int From, int To)? Range)> found)
    {
        var parts = found.Where(p => p.Range is not null).Select(p => (p.Row, p.Range!.Value.From, p.Range.Value.To)).OrderBy(p => rows[p.Row].Box.MidY).ToList();
        if (parts.Count == 0) return Pick.None;
        // Columns side by side read as one line, from left to right.
        List<List<(int Row, int From, int To)>> lines = [];
        foreach (var part in parts)
            if (lines.Count > 0 && IsSameLine(rows[lines[^1][0].Row], rows[part.Row])) lines[^1].Add(part); else lines.Add([part]);
        lines = [.. lines.Select(l => l.OrderBy(p => rows[p.Row].Box.X).ToList())];
        var all = lines.SelectMany(l => l).ToList();
        return new(string.Join('\n', lines.Select(l => string.Join(' ', l.Select(p => rows[p.Row].Text[p.From..p.To])))),
            [.. all.Select(p => Box.Between(rows[p.Row].Boxes[p.From].X, rows[p.Row].Box.Y, rows[p.Row].Boxes[p.To - 1].Right, rows[p.Row].Box.Bottom))],
            new(all[0].Row, all[0].From), new(all[^1].Row, all[^1].To));
    }

    // MARK: Moving an end by hand

    /// The gap between characters nearest to `p`.
    public static Caret? CaretAt(Spot p, IReadOnlyList<Row> rows)
    {
        if (rows.Count == 0) return null;
        double Distance(int i) => rows[i].Box is var box ? Math.Max(Math.Max(box.X - p.X, p.X - box.Right), 0) + Math.Max(Math.Max(box.Y - p.Y, p.Y - box.Bottom), 0) * 3 : 0;
        var row = Enumerable.Range(0, rows.Count).MinBy(Distance);
        return new(row, rows[row].Boxes.Count(b => b.MidX < p.X));
    }

    /// Everything between two places in the order of reading, whichever comes first, character by character.
    public static Pick Between(IReadOnlyList<Row> rows, Caret a, Caret b)
    {
        double X(Caret c) => c.Index < rows[c.Row].Boxes.Count ? rows[c.Row].Boxes[c.Index].X : rows[c.Row].Box.Right;
        Dictionary<int, Span> spans = [];
        if (IsSameLine(rows[a.Row], rows[b.Row]))
        {
            var (from, to) = (Math.Min(X(a), X(b)), Math.Max(X(a), X(b)));
            for (var i = 0; i < rows.Count; i++)
                if (IsSameLine(rows[a.Row], rows[i]) && Math.Max(from, rows[i].Box.X) is var left && Math.Min(to, rows[i].Box.Right) is var right && left < right) spans[i] = new(left, right);
        }
        else Flow(rows, X(a), X(b), a.Row, b.Row, (i, from, to) => { if (from < to) spans[i] = new(from, to); });
        return Result(rows, spans.Select(s =>
        {
            // Only whole characters: an end on the edge of one must not pick up its neighbour.
            var on = Enumerable.Range(0, rows[s.Key].Text.Length).Where(c => !char.IsWhiteSpace(rows[s.Key].Text[c]) && rows[s.Key].Boxes[c].MidX >= s.Value.From && rows[s.Key].Boxes[c].MidX <= s.Value.To).ToList();
            return (s.Key, on.Count == 0 ? ((int, int)?)null : (on[0], on[^1] + 1));
        }));
    }

    /// A closed loop means the text inside it.
    private static Dictionary<int, Span>? InsideLoop(IReadOnlyList<Row> rows, IReadOnlyList<Spot> stroke, double radius)
    {
        if (!Strokes.IsLoop([.. stroke.Select(p => new Spot(p.X * 13 / radius, p.Y * 13 / radius))])) return null; // its limits are for a brush of 26
        Dictionary<int, Span> spans = [];
        for (var i = 0; i < rows.Count; i++)
        {
            var inside = rows[i].Boxes.Where(b => Strokes.Encloses(stroke, new(b.MidX, rows[i].Box.MidY))).ToList();
            if (inside.Count > 0 && inside[0].X <= inside[^1].Right) spans[i] = new(inside[0].X, inside[^1].Right);
        }
        return spans;
    }

    /// Which part of which rows the stroke is meant for, before words are considered.
    private static Dictionary<int, Span> UnderStroke(IReadOnlyList<Row> rows, IReadOnlyList<Spot> stroke, double radius)
    {
        Dictionary<int, Span> spans = [];
        void Add(int i, double from, double to)
        {
            if (from <= to) spans[i] = spans.TryGetValue(i, out var old) ? new(Math.Min(from, old.From), Math.Max(to, old.To)) : new(from, to);
        }
        var points = Strokes.Dense(stroke, radius * 0.3);
        var owners = points.Select(p => Owner(p, rows, radius)).ToArray();
        var height = owners.OfType<int>().GroupBy(o => o).MaxBy(g => g.Count()) is { } most ? rows[most.Key].Height : radius;

        var passes = Passes(points, Math.Max(height * 0.6, radius * 0.5));
        var mains = passes.Select(p => MainRows(rows, owners[p])).ToList();
        List<(Range Pass, int From, int To)> slanted = [];
        for (var k = 0; k < passes.Count; k++)
        {
            var pass = passes[k];
            var (a, b) = (points[pass.Start.Value], points[pass.End.Value - 1]);
            var (dx, dy) = (Math.Abs(b.X - a.X), Math.Abs(b.Y - a.Y));
            // The pen often starts or stops past the end of a line, so the first and last row it met count.
            var met = owners[pass].OfType<int>().ToList();
            if (dy > height * 1.2 && dy > dx * 1.5)
            {
                // Down along or through a paragraph: these lines, whole.
                var inReach = Enumerable.Range(0, rows.Count).Where(i => Math.Min(rows[i].Box.Bottom, Math.Max(a.Y, b.Y)) - Math.Max(rows[i].Box.Y, Math.Min(a.Y, b.Y)) > rows[i].Height * 0.4).ToList();
                var x = (a.X + b.X) / 2;
                double Away(int i) => Math.Max(Math.Max(rows[i].Box.X - x, x - rows[i].Box.Right), 0);
                if (inReach.Count > 0 && inReach.Min(Away) is var nearest && nearest <= height * 2.5)
                    foreach (var i in inReach.Where(i => Away(i) <= nearest + height * 2.5)) Add(i, rows[i].Box.X, rows[i].Box.Right);
            }
            else if (k > 0 && k < passes.Count - 1 && mains[k - 1].Count > 0 && mains[k + 1].Count > 0 && mains[k - 1][0] != mains[k + 1][0] && dy > height * 0.5)
                slanted.Add((pass, mains[k - 1][0], mains[k + 1][0])); // the way back to the start of the next line
            else if (met.Count > 0 && met[0] != met[^1] && (dy > Math.Max(height * 0.8, dx * 0.12) || passes.Count > 1 && met.Count(o => mains[k].Count > 0 && o == mains[k][0]) < met.Count * 4 / 5))
                slanted.Add((pass, met[0], met[^1]));
            else
                foreach (var i in mains[k]) Add(i, points[pass.Start.Value..pass.End.Value].Min(p => p.X), points[pass.Start.Value..pass.End.Value].Max(p => p.X));
        }
        var isSteady = spans.Count > 0;
        foreach (var (pass, from, to) in slanted)
        {
            if (!isSteady) { Flow(rows, points[pass.Start.Value].X, points[pass.End.Value - 1].X, from, to, Add); continue; }
            // Beside lines that were marked properly, only the way between them, unless a line has nothing else.
            foreach (var i in MainRows(rows, owners[pass]).Where(i => !spans.ContainsKey(i)))
            {
                var on = Enumerable.Range(pass.Start.Value, pass.End.Value - pass.Start.Value).Where(p => owners[p] == i).Select(p => points[p].X).ToList();
                Add(i, on.Min(), on.Max());
            }
        }

        // Several lines painted: nobody stops exactly where a line ends.
        var painted = spans.Keys.OrderBy(i => rows[i].Box.MidY).ToList();
        foreach (var i in painted)
        {
            var (row, span) = (rows[i], spans[i]);
            if (row.Box.Right - span.To < row.Height * 2.5 && painted.Exists(o => rows[o].Box.MidY > row.Box.Bottom && IsSameColumn(rows[o], row))) Add(i, span.From, row.Box.Right);
            if (span.From - row.Box.X < row.Height * 2.5 && painted.Exists(o => rows[o].Box.MidY < row.Box.Y && IsSameColumn(rows[o], row))) Add(i, row.Box.X, span.To);
        }
        return spans;
    }

    /// From one line to another in one go, like dragging a text selection.
    private static void Flow(IReadOnlyList<Row> rows, double xA, double xB, int rowA, int rowB, Action<int, double, double> add)
    {
        var (top, start, bottom, end) = rows[rowA].Box.MidY <= rows[rowB].Box.MidY ? (rowA, xA, rowB, xB) : (rowB, xB, rowA, xA);
        add(top, start, Math.Max(rows[top].Box.Right, start));
        add(bottom, Math.Min(rows[bottom].Box.X, end), end);
        // The rest of the first line and the beginning of the last can be pieces of their own, like labels in a row. A wide gap is the next column.
        var column = rows[top].Box.Union(rows[bottom].Box);
        var sorted = Enumerable.Range(0, rows.Count).OrderBy(i => rows[i].Box.X).ToList();
        var edge = rows[top].Box;
        foreach (var i in sorted.Where(i => i != top && IsSameLine(rows[i], rows[top])))
        {
            if (rows[i].Box.MidX <= edge.MidX) continue;
            if (rows[i].Box.X - edge.Right >= rows[top].Height * 2.5) break;
            edge = rows[i].Box;
            add(i, edge.X, edge.Right);
            column = column.Union(edge);
        }
        edge = rows[bottom].Box;
        foreach (var i in Enumerable.Reverse(sorted).Where(i => i != bottom && IsSameLine(rows[i], rows[bottom])))
        {
            if (rows[i].Box.MidX >= edge.MidX) continue;
            if (edge.X - rows[i].Box.Right >= rows[bottom].Height * 2.5) break;
            edge = rows[i].Box;
            add(i, edge.X, edge.Right);
            column = column.Union(edge);
        }
        for (var i = 0; i < rows.Count; i++)
        {
            var box = rows[i].Box;
            if (box.MidY > rows[top].Box.MidY && box.MidY < rows[bottom].Box.MidY && !IsSameLine(rows[i], rows[top]) && !IsSameLine(rows[i], rows[bottom])
                && Math.Min(box.Right, column.Right) - Math.Max(box.X, column.X) > box.Width * 0.5) add(i, box.X, box.Right);
        }
    }

    private static bool IsSameLine(Row a, Row b) => Math.Abs(a.Box.MidY - b.Box.MidY) <= Math.Min(a.Height, b.Height) * 0.58;
    private static bool IsSameColumn(Row a, Row b) => Math.Min(a.Box.Right, b.Box.Right) - Math.Max(a.Box.X, b.Box.X) > 0;

    /// The row a place of the pen is about. Lines are drawn through text or under it, hardly ever over it: between two lines the upper one is meant, and so is it just inside the top edge of the lower one.
    private static int? Owner(Spot p, IReadOnlyList<Row> rows, double radius)
    {
        (double Cost, double Middle, int Row)? best = null;
        for (var i = 0; i < rows.Count; i++)
        {
            var (h, box) = (rows[i].Height, rows[i].Box);
            if (p.X < box.X - h * 0.5 || p.X > box.Right + h * 0.5) continue;
            double top = box.Y + h * 0.15, cost;
            if (p.Y > box.Bottom)
            {
                cost = p.Y - box.Bottom;
                if (cost > Math.Max(h, radius * 1.5)) continue;
            }
            else
            {
                cost = Math.Max(top - p.Y, 0) * 3;
                if (top - p.Y > Math.Max(h * 0.5, radius)) continue;
            }
            var middle = Math.Abs(p.Y - box.MidY);
            if (best is not { } b || (cost, middle).CompareTo((b.Cost, b.Middle)) < 0) best = (cost, middle, i);
        }
        return best?.Row;
    }

    /// The rows most of a pass is on: one for each column, so that drifting onto the next line does not add that line.
    private static List<int> MainRows(IReadOnlyList<Row> rows, IEnumerable<int?> owners)
    {
        List<int> kept = [];
        foreach (var i in owners.OfType<int>().GroupBy(o => o).OrderByDescending(g => g.Count()).ThenBy(g => g.Key).Select(g => g.Key))
            if (!kept.Exists(k => IsSameColumn(rows[k], rows[i]))) kept.Add(i);
        return kept;
    }

    /// Splits the stroke where the pen turns back left or right.
    private static List<Range> Passes(List<Spot> points, double turn)
    {
        List<Range> all = [];
        var (start, extreme, direction) = (0, 0, 0);
        for (var i = 0; i < points.Count; i++)
        {
            var moved = points[i].X - points[extreme].X;
            if (direction == 0) { if (Math.Abs(moved) >= turn) (direction, extreme) = (Math.Sign(moved), i); }
            else if (moved * direction >= 0) extreme = i;
            else if (Math.Abs(moved) >= turn)
            {
                all.Add(start..(extreme + 1));
                (start, extreme, direction) = (extreme, i, -direction);
            }
        }
        all.Add(start..points.Count);
        return all;
    }

    // MARK: Words

    /// The characters meant on `row`: whole words, even when the pen started late or stopped early.
    private static (int, int)? Characters(Row row, Span span, bool exact)
    {
        double Inked(int i) => Math.Max(0, Math.Min(row.Boxes[i].Right, span.To) - Math.Max(row.Boxes[i].X, span.From));
        double Share(int i) => Inked(i) / Math.Max(row.Boxes[i].Width, 0.1);
        static IEnumerable<int> All(Range word) => Enumerable.Range(word.Start.Value, word.End.Value - word.Start.Value);
        HashSet<int> picked = [], inWord = [];
        var letters = Enumerable.Range(0, row.Text.Length);
        if (exact) picked = [.. letters.Where(i => Share(i) >= 0.5)];
        else
        {
            foreach (var word in row.Words)
            {
                inWord.UnionWith(All(word));
                var (ink, width) = (All(word).Sum(Inked), All(word).Sum(i => row.Boxes[i].Width));
                // Wide characters are easy to aim at: only one the pen touched completes its word.
                if (IsIdeographic(row.Text, word.Start.Value)) picked.UnionWith(All(word).Where(i => Share(i) >= 0.5 || Share(i) > 0.1 && ink >= width * 0.5));
                else if (ink >= width * 0.5 || ink >= row.Height * 1.6) picked.UnionWith(All(word));
            }
            picked.UnionWith(letters.Where(i =>
            {
                if (inWord.Contains(i)) return false;
                if (char.IsSymbol(row.Text[i]) || row.Text[i] is '#' or '@') return Share(i) > 0.1; // $5, @name: a part of what follows
                // A narrow comma or bracket next to a word is hit by accident.
                return Share(i) >= (row.Boxes[i].Width < row.Height * 0.6 ? 0.95 : 0.5);
            }));
        }
        picked.RemoveWhere(i => char.IsWhiteSpace(row.Text[i]));
        if (picked.Count > 0) return (picked.Min(), picked.Max() + 1);
        var most = letters.Where(i => !char.IsWhiteSpace(row.Text[i])).MaxBy(Inked);
        if (Inked(most) <= 0) return null;
        if (!exact && !IsIdeographic(row.Text, most) && row.Words.FirstOrDefault(w => All(w).Contains(most)) is var whole && whole.End.Value > 0) return (whole.Start.Value, whole.End.Value);
        // Both halves of a character outside of the first 65,536.
        return char.IsHighSurrogate(row.Text[most]) ? (most, most + 2) : (most, most + 1);
    }

    /// Chinese characters and kana: as wide as the line is high, words without spaces.
    private static bool IsIdeographic(string text, int at) => text[at] is >= '\u3005' and <= '\u3007' or >= '\u3040' and <= '\u30FF' or >= '\u3400' and <= '\u4DBF' or >= '\u4E00' and <= '\u9FFF' or >= '\uF900' and <= '\uFAFF'
        || char.IsSurrogatePair(text, Math.Min(at, Math.Max(text.Length - 2, 0))) && text.Length > at + 1 && char.ConvertToUtf32(text, at) is >= 0x20000 and < 0x34000;
}
