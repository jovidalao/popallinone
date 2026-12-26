using System.Drawing;

namespace PopAllInOne;

/// Puts a translation over the text of a screenshot, where the original stood.
public static class PictureTranslation
{
    /// A paragraph in the picture. Boxes are in pixels.
    public sealed record Paragraph(string Text, IReadOnlyList<Box> Lines)
    {
        public Box Box { get; } = Lines.Aggregate((a, b) => a.Union(b));
        public double LineHeight { get; } = Lines.Average(l => l.Height);
    }

    public enum Side { Left, Middle, Right }
    /// Text to write into a box, whose lines break at its right edge.
    public sealed record Piece(string Text, Box Box, double Size, Color Ink, Side Side);

    // MARK: Paragraphs

    /// Recognition returns lines, and half a sentence translates badly. A line goes on with the one above when it has the same size and edge, stands right below, and its first word would not have fitted up there.
    public static List<Paragraph> Paragraphs(IEnumerable<OcrLine> lines)
    {
        List<(List<string> Lines, List<Box> Boxes)> found = [];
        foreach (var (text, box) in lines.Select(l => (l.Text.Trim(), l.Box)).Where(l => l.Item1.Length > 0 && l.Item2 is { Width: > 0, Height: > 0 }).OrderBy(l => l.Item2.Y))
        {
            var first = text.IndexOf(' ') is > 0 and var blank ? blank : Math.Min(2, text.Length);
            var firstWord = box.Width * first / text.Length;
            var above = found.FindIndex(block =>
            {
                var last = block.Boxes[^1];
                var h = Math.Max(last.Height, box.Height);
                var gap = box.Y - last.Bottom;
                return Math.Min(last.Height, box.Height) > h * 0.72 && gap >= -0.4 * h && gap <= 0.8 * h
                    && (Math.Abs(box.X - last.X) < h || Math.Abs(box.MidX - last.MidX) < h * 0.5)
                    && last.Width + firstWord > Math.Max(box.Width, block.Boxes.Max(b => b.Width)) * 0.97
                    && !IsNewItem(text, block.Lines[^1]) && !TextTransformations.IsStructuredLine(text);
            });
            if (above < 0) { found.Add(([text], [box])); continue; }
            found[above].Lines.Add(text);
            found[above].Boxes.Add(box);
        }
        return [.. found.Select(b => new Paragraph(TextTransformations.JoinWrappedLines(b.Lines.Aggregate((all, line) => TextTransformations.IsRestOfSplitWord(all, line) ? all[..^1] + line : all + "\n" + line)).Replace('\n', ' '), b.Boxes))
            .Where(p => p.Text.Any(char.IsLetter))];
    }

    /// A title and the note below it, or two labels: short, and the second starts with a capital although the first is not all capitals.
    private static bool IsNewItem(string text, string previous) => TextTransformations.DisplayWidth(previous) < 30 && char.IsUpper(text[0]) && previous.Any(char.IsLower);

    // MARK: Translation

    /// One request for the whole picture, a line for each paragraph, so that the engine sees what it is about. When another number of lines comes back nobody can tell which belongs where, so each half is asked for again.
    public static async Task<IReadOnlyList<string>> Translate(IReadOnlyList<string> texts, Func<string, Task<string>> engine)
    {
        var answer = TextTransformations.Lines(await engine(string.Join('\n', texts))).Select(l => l.Trim()).Where(l => l.Length > 0).ToList();
        if (answer.Count == texts.Count) return answer;
        if (texts.Count < 2) return [string.Join(' ', answer)];
        var middle = texts.Count / 2;
        return [.. await Translate([.. texts.Take(middle)], engine), .. await Translate([.. texts.Skip(middle)], engine)];
    }

    // MARK: The new picture

    /// The picture without the old text, and what to write into it. Paragraphs whose translation is the same text (names, numbers, already in that language) keep their pixels.
    public static (Pixels Cleaned, List<Piece> Pieces) Plan(Pixels picture, IReadOnlyList<Paragraph> paragraphs, IReadOnlyList<string> translations)
    {
        var cleaned = picture.Copy();
        var changed = paragraphs.Zip(translations).Where(p => p.First.Text != p.Second && p.Second.Length > 0).ToList();
        var styles = changed.Select(p =>
        {
            var back = Background(picture, p.First.Box);
            // A line with a "g" is taller than one without: lines of about the same height were set in one size.
            var alike = paragraphs.Select(o => o.LineHeight).Where(h => Math.Abs(h - p.First.LineHeight) < p.First.LineHeight * 0.16).Order().ToList();
            return (Back: back.Color, back.Noise, Ink: InkOf(picture, p.First.Lines, back.Color), Height: alike[alike.Count / 2]);
        }).ToList();
        foreach (var (style, (paragraph, _)) in styles.Zip(changed)) Fill(cleaned, paragraph.Box.Grown(2, 2), style.Back);

        List<Piece> pieces = [];
        List<Box> drawn = [];
        foreach (var (style, (paragraph, text)) in styles.Zip(changed))
        {
            var (box, h, isOneLine) = (paragraph.Box, style.Height, paragraph.Lines.Count == 1);
            var free = FreeSpace(picture, box, style.Back, style.Noise, drawn);
            // ponytail: one weight; bold headings would need the thickness of the strokes.
            var isCentered = isOneLine ? free.Left > h * 0.3 && Math.Abs(free.Left - free.Right) < h * 0.6 : paragraph.Lines.Max(l => l.X) - paragraph.Lines.Min(l => l.X) > h * 0.5;
            var isRight = !isCentered && isOneLine && free.Right < h && free.Left > h * 2; // the label of a field, a link in the corner
            var left = isCentered ? Math.Min(free.Left, free.Right) : isRight ? free.Left : 0;
            var right = isCentered ? left : free.Right;
            var wide = new Box(box.X - left, box.Y, box.Width + left + right, box.Height);
            Box Taller(Box b) => b with { Height = b.Height + free.Below };

            // The original size in the original place if possible; then wider, smaller and lower, in that order.
            var full = h * LettersInLine;
            var (size, rect) = (Math.Max(full * 0.5, 6), Taller(wide));
            foreach (var (place, scale) in from lower in new[] { false, true } from scale in new[] { 1, 0.92, 0.85, 0.78, 0.7, 0.62 } from place in lower ? new[] { Taller(box), Taller(wide) } : [box, wide] select (place, scale))
            {
                var needed = Lettering.Measure(text, full * scale, place.Width, false);
                var staysOneLine = !isOneLine || place.Height > box.Height || needed.Height < full * scale * 1.8;
                if (!staysOneLine || needed.Height > place.Height + h * 0.35 || needed.Width > place.Width + 1) continue;
                (size, rect) = (full * scale, place);
                break;
            }
            var taken = Lettering.Measure(text, size, rect.Width, false).Height;
            // One line stands in the middle of the old one; more start at the top.
            var top = taken < box.Height + 1 || isOneLine && taken <= box.Height + h * 0.35 ? box.Y + Math.Max(isOneLine ? (box.Height - taken) / 2 : 0, -h * 0.2) : rect.Y;
            Box target = new(rect.X, top, rect.Width, Math.Max(rect.Height, taken));
            pieces.Add(new(text, target, size, style.Ink, isCentered ? Side.Middle : isRight ? Side.Right : Side.Left));
            drawn.Add(target with { Height = taken });
        }
        return (cleaned, pieces);
    }

    /// The size of the letters in a line of this height, as the recognition draws its boxes.
    private const double LettersInLine = 0.8;

    // MARK: Looking at the pixels

    private readonly record struct Tone(int B, int G, int R)
    {
        public int DistanceTo(Tone o) => Math.Max(Math.Abs(B - o.B), Math.Max(Math.Abs(G - o.G), Math.Abs(R - o.R)));
        public Color Color => Color.FromArgb(R, G, B);
    }

    private static Tone At(Pixels p, int x, int y)
    {
        var i = (y * p.Width + x) * 4;
        return new(p.Data[i], p.Data[i + 1], p.Data[i + 2]);
    }

    private static Rectangle Whole(Pixels p, Box box) => Rectangle.Intersect(Rectangle.FromLTRB((int)Math.Max(box.X, 0), (int)Math.Max(box.Y, 0), (int)Math.Ceiling(box.Right), (int)Math.Ceiling(box.Bottom)), p.Bounds);

    /// The most common color on the edge just outside of the text, and how much it varies there (paper, a photo, JPEG).
    private static (Tone Color, int Noise) Background(Pixels picture, Box box)
    {
        var part = Whole(picture, box.Grown(2, 2));
        if (part.Width == 0 || part.Height == 0) return (new(255, 255, 255), 0);
        List<Tone> level = [], upright = [];
        for (var x = part.Left; x < part.Right; x++) { level.Add(At(picture, x, part.Top)); level.Add(At(picture, x, part.Bottom - 1)); }
        for (var y = part.Top; y < part.Bottom; y++) { upright.Add(At(picture, part.Left, y)); upright.Add(At(picture, part.Right - 1, y)); }
        var most = level.Concat(upright).GroupBy(t => (t.B >> 4, t.G >> 4, t.R >> 4)).MaxBy(g => g.Count())!.ToList();
        Tone color = new((int)most.Average(t => t.B), (int)most.Average(t => t.G), (int)most.Average(t => t.R));
        return (color, level.Select(t => t.DistanceTo(color)).Order().ElementAt(level.Count * 4 / 5));
    }

    /// The color of the letters: the pixels that differ most from the background.
    private static Color InkOf(Pixels picture, IReadOnlyList<Box> lines, Tone back)
    {
        var parts = lines.Select(l => Whole(picture, l)).ToList();
        IEnumerable<Tone> All() => from part in parts from y in Enumerable.Range(part.Top, part.Height) from x in Enumerable.Range(part.Left, part.Width) select At(picture, x, y);
        var far = All().Select(t => t.DistanceTo(back)).DefaultIfEmpty().Max();
        if (far <= 40) return back.B + back.G + back.R > 382 ? Color.Black : Color.White;
        long b = 0, g = 0, r = 0, count = 0;
        foreach (var t in All().Where(t => t.DistanceTo(back) * 10 >= far * 8)) (b, g, r, count) = (b + t.B, g + t.G, r + t.R, count + 1);
        return new Tone((int)(b / count), (int)(g / count), (int)(r / count)).Color;
    }

    private static void Fill(Pixels picture, Box box, Tone color)
    {
        var part = Whole(picture, box);
        ReadOnlySpan<byte> one = [(byte)color.B, (byte)color.G, (byte)color.R, 255];
        for (var y = part.Top; y < part.Bottom; y++)
            for (var x = part.Left; x < part.Right; x++) one.CopyTo(picture.Row(y)[(x * 4)..]);
    }

    /// How far the plain background goes on to the left, to the right and below, less a small margin. Other text, the edge of a button or an icon ends it, and so does a translation that was written before.
    private static (double Left, double Right, double Below) FreeSpace(Pixels picture, Box box, Tone back, int noise, List<Box> drawn)
    {
        var part = Whole(picture, box.Grown(2, 2));
        var limit = Math.Min(noise * 2 + 4, 24); // a button can be hardly darker than the page
        bool IsPlain(int x, int y) => At(picture, x, y).DistanceTo(back) <= limit && !drawn.Exists(d => d.Contains(new(x, y)));
        bool IsColumnPlain(int x) { for (var y = part.Top; y < part.Bottom; y++) if (!IsPlain(x, y)) return false; return true; }
        bool IsRowPlain(int y) { for (var x = part.Left; x < part.Right; x++) if (!IsPlain(x, y)) return false; return true; }
        var (left, right, bottom) = (part.Left, part.Right, part.Bottom);
        while (left > 0 && IsColumnPlain(left - 1)) left--;
        while (right < picture.Width && IsColumnPlain(right)) right++;
        while (bottom < picture.Height && IsRowPlain(bottom)) bottom++;
        var margin = Math.Max(box.Height * 0.2, 4);
        return (Math.Max(box.X - left - margin, 0), Math.Max(right - box.Right - margin, 0), Math.Max(bottom - box.Bottom - margin, 0));
    }
}
