using System.Drawing;

namespace PopAllInOne;

/// A part of a picture, from 0 to 1, measured from the top left.
public readonly record struct Box(double X, double Y, double Width, double Height)
{
    public double Right => X + Width;
    public double Bottom => Y + Height;
    public double Area => Width * Height;
    public double MidX => X + Width / 2;
    public double MidY => Y + Height / 2;

    public static Box Between(double left, double top, double right, double bottom) => new(left, top, right - left, bottom - top);
    public static Box Of(Rectangle part, Size whole) => new((double)part.X / whole.Width, (double)part.Y / whole.Height, (double)part.Width / whole.Width, (double)part.Height / whole.Height);

    public Box Union(Box other) => Between(Math.Min(X, other.X), Math.Min(Y, other.Y), Math.Max(Right, other.Right), Math.Max(Bottom, other.Bottom));

    /// Empty when they do not meet.
    public Box Intersect(Box other)
    {
        var (left, top) = (Math.Max(X, other.X), Math.Max(Y, other.Y));
        var (right, bottom) = (Math.Min(Right, other.Right), Math.Min(Bottom, other.Bottom));
        return right > left && bottom > top ? Between(left, top, right, bottom) : default;
    }

    /// Every pixel it touches.
    public Rectangle In(Size whole)
    {
        const double tiny = 1e-3; // 0.3 of 10 pixels is 3, not 3.0000000000000004
        var part = Rectangle.FromLTRB((int)Math.Floor(X * whole.Width + tiny), (int)Math.Floor(Y * whole.Height + tiny), (int)Math.Ceiling(Right * whole.Width - tiny), (int)Math.Ceiling(Bottom * whole.Height - tiny));
        part.Intersect(new(Point.Empty, whole));
        return part;
    }
}

/// One line that was read in a picture. `Characters` has a box for each `char` of the text.
public sealed record OcrLine(string Text, Box Box, IReadOnlyList<Box> Characters);

public sealed record FoundCode(string Text, Box Box, bool IsQr);

public sealed record SensitiveRegion(SensitiveKind Kind, Box Box);

/// What this computer finds in a picture without any network. The app connects the engines.
public static class Sight
{
    public static Func<Pixels, CancellationToken, Task<IReadOnlyList<OcrLine>>> ReadLines { get; set; } = (_, _) => throw new NotSupportedException();
    public static Func<Pixels, CancellationToken, Task<IReadOnlyList<Box>>> FindFaces { get; set; } = (_, _) => throw new NotSupportedException();
    public static Func<Pixels, IReadOnlyList<FoundCode>> FindCodes { get; set; } = _ => throw new NotSupportedException();

    /// Everything that should be covered before a picture goes to someone else. Throws when one of the engines fails: "nothing found" must mean that it has looked.
    public static async Task<IReadOnlyList<SensitiveRegion>> FindSensitive(Pixels picture, CancellationToken cancel = default)
    {
        var lines = Task.Run(() => ReadLines(picture, cancel), cancel);
        var faces = Task.Run(() => FindFaces(picture, cancel), cancel);
        var codes = Task.Run(() => FindCodes(picture), cancel);
        await Task.WhenAll(lines, faces, codes);
        return Regions(picture.Bounds.Size, await lines, await faces, await codes);
    }

    internal static List<SensitiveRegion> Regions(Size size, IEnumerable<OcrLine> lines, IEnumerable<Box> faces, IEnumerable<FoundCode> codes)
    {
        List<SensitiveRegion> found = [];
        void Add(SensitiveKind kind, Box box, double part, double least)
        {
            // A bit larger than what was seen, and at least 6 pixels, so that it can be drawn.
            var margin = Math.Max(least, Math.Min(box.Width * size.Width, box.Height * size.Height) * part);
            (double, double) Grown(double from, double to, int whole)
            {
                var smallest = Math.Min(1, 6.0 / whole);
                from = Math.Clamp(from - margin / whole, 0, 1 - smallest);
                return (from, Math.Clamp(to + margin / whole, from + smallest, 1));
            }
            var ((left, right), (top, bottom)) = (Grown(box.X, box.Right, size.Width), Grown(box.Y, box.Bottom, size.Height));
            box = Box.Between(left, top, right, bottom);
            // The same thing seen twice: one mask over both.
            var i = found.FindIndex(f => f.Kind == kind && f.Box.Intersect(box).Area > 0.5 * Math.Min(f.Box.Area, box.Area));
            if (i >= 0) found[i] = new(kind, found[i].Box.Union(box));
            // Left out only when it is covered already. A mask too many costs nothing, a gap leaks.
            else if (!found.Exists(f => f.Box.Intersect(box).Area > 0.97 * box.Area)) found.Add(new(kind, box));
        }
        foreach (var line in lines.Where(l => l.Text.Length >= 4))
            foreach (var hit in Sensitive.Find(line.Text, isOcr: true))
                Add(hit.Kind, BoxOf(line, hit.Start, hit.End), 0.18, 2);
        foreach (var face in faces) Add(SensitiveKind.Face, face, 0.2, 3);
        foreach (var code in codes) Add(code.IsQr ? SensitiveKind.QrCode : SensitiveKind.Barcode, code.Box, 0.04, 4);
        return found;
    }

    /// The whole line when the place of a single character is not known.
    internal static Box BoxOf(OcrLine line, int start, int end)
    {
        if (line.Characters.Count != line.Text.Length) return line.Box;
        var boxes = line.Characters.Skip(start).Take(end - start).ToList();
        return boxes.Count == 0 || boxes.Exists(b => b.Width <= 0.0001) ? line.Box : boxes.Aggregate((a, b) => a.Union(b));
    }
}
