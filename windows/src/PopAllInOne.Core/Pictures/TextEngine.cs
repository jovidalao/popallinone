using Microsoft.ML.OnnxRuntime;

namespace PopAllInOne;

/// Reads the text in a picture with the PP-OCRv6 models of PaddlePaddle, on the processor of this computer and without any network.
/// One model finds the lines, the other one reads them. Both together take about 200 MB, so this runs in a process of its own (`TextScanner`).
public sealed class TextEngine : IDisposable
{
    /// Both models look at lines of this height.
    private const int LineHeight = 48;
    private const double MinConfidence = 0.5;
    private static readonly int Threads = Math.Clamp(Environment.ProcessorCount / 2, 1, 8);

    private static readonly Lazy<string[]> Characters = new(() =>
    {
        using var file = new StreamReader(typeof(TextEngine).Assembly.GetManifestResourceStream("characters.txt")!);
        // The model counts "nothing here" as the first one and the space as the last one.
        return ["", .. file.ReadToEnd().TrimEnd('\n').Split('\n'), " "];
    });

    private readonly InferenceSession finder, reader;

    public TextEngine(string folder)
    {
        // Lines are read side by side, one thread for each.
        finder = new(Path.Combine(folder, "det.onnx"), new SessionOptions { IntraOpNumThreads = Threads });
        reader = new(Path.Combine(folder, "rec.onnx"), new SessionOptions { IntraOpNumThreads = 1 });
    }

    public void Dispose() { finder.Dispose(); reader.Dispose(); }

    /// The lines from top to bottom, in pixels.
    public IReadOnlyList<OcrLine> Read(Pixels picture)
    {
        picture = picture.OnWhite();
        var places = Find(picture);
        var lines = new OcrLine?[places.Count];
        Parallel.For(0, places.Count, new ParallelOptions { MaxDegreeOfParallelism = Threads }, i => lines[i] = Read(picture, places[i]));
        return [.. lines.OfType<OcrLine>().OrderBy(l => l.Box.MidY)];
    }

    // MARK: Finding lines

    /// A line may lie at an angle. `Along` is the direction of reading, one pixel long.
    internal readonly record struct Place(Spot Center, Spot Along, double Width, double Height)
    {
        /// From the middle: `x` along the line, `y` down.
        public Spot At(double x, double y) => new(Center.X + Along.X * x - Along.Y * y, Center.Y + Along.Y * x + Along.X * y);
        public Place Turned => new(Center, new(Along.Y, -Along.X), Height, Width); // read from the bottom to the top
        /// The upright box around the part from `from` to `to` (0…1) of the line.
        public Box Part(double from, double to)
        {
            var (a, b) = ((from - 0.5) * Width, (to - 0.5) * Width);
            Spot[] corners = [At(a, -Height / 2), At(b, -Height / 2), At(b, Height / 2), At(a, Height / 2)];
            return Box.Between(corners.Min(p => p.X), corners.Min(p => p.Y), corners.Max(p => p.X), corners.Max(p => p.Y));
        }
    }

    internal List<Place> Find(Pixels picture)
    {
        // ponytail: small print of a screen at 100 % is found at twice its size, a picture larger than 2,560 pixels at less. Tiles, if tiny text on a whole 4K screen matters.
        var scale = Math.Min(2, 2560.0 / Math.Max(picture.Width, picture.Height));
        static int Whole(double length) => Math.Max(32, (int)Math.Round(length / 32) * 32); // the model halves the picture five times
        var (width, height) = (Whole(picture.Width * scale), Whole(picture.Height * scale));
        var small = picture.Resized(width, height);
        var input = new float[3 * width * height];
        ReadOnlySpan<float> mean = [0.485f, 0.456f, 0.406f], spread = [0.229f, 0.224f, 0.225f];
        for (var c = 0; c < 3; c++)
            for (int i = 0, o = c * width * height; i < width * height; i++) input[o + i] = (small.Data[i * 4 + c] / 255f - mean[c]) / spread[c];
        using var tensor = OrtValue.CreateTensorValueFromMemory(input, [1, 3, height, width]);
        using var options = new RunOptions();
        using var results = finder.Run(options, finder.InputNames, [tensor], finder.OutputNames);
        return Places(results[0].GetTensorDataAsSpan<float>().ToArray(), width, height, (double)picture.Width / width, (double)picture.Height / height);
    }

    /// `map` says for each pixel how likely it is the core of a line. What hangs together is one line.
    internal static List<Place> Places(float[] map, int width, int height, double scaleX, double scaleY)
    {
        const float core = 0.2f;
        const double sure = 0.45, growth = 1.4;
        List<Place> places = [];
        var seen = new bool[map.Length];
        var (open, edge) = (new Stack<int>(), new List<Spot>());
        for (var start = 0; start < map.Length; start++)
        {
            if (seen[start] || map[start] <= core) continue;
            var (sum, count) = (0.0, 0);
            edge.Clear();
            seen[start] = true;
            open.Push(start);
            while (open.TryPop(out var at))
            {
                var (x, y) = (at % width, at / width);
                (sum, count) = (sum + map[at], count + 1);
                var isEdge = false;
                for (var dy = -1; dy <= 1; dy++)
                    for (var dx = -1; dx <= 1; dx++)
                    {
                        var (nx, ny) = (x + dx, y + dy);
                        if (nx < 0 || ny < 0 || nx >= width || ny >= height || map[ny * width + nx] <= core) { isEdge = true; continue; }
                        if (seen[ny * width + nx]) continue;
                        seen[ny * width + nx] = true;
                        open.Push(ny * width + nx);
                    }
                // The corners of the pixels, not their middles: a line of one pixel still has a height.
                if (isEdge) { edge.Add(new(x * scaleX, y * scaleY)); edge.Add(new((x + 1) * scaleX, y * scaleY)); edge.Add(new(x * scaleX, (y + 1) * scaleY)); edge.Add(new((x + 1) * scaleX, (y + 1) * scaleY)); }
            }
            if (sum / count < sure || count < 9) continue;
            var place = Around(edge);
            // The model was taught the core of each line, smaller than the line by this much on every side.
            var margin = place.Width * place.Height * growth / (2 * (place.Width + place.Height));
            places.Add(place with { Width = place.Width + 2 * margin, Height = place.Height + 2 * margin });
        }
        return places;
    }

    /// The smallest rectangle around the points, in the direction that reads best.
    internal static Place Around(List<Spot> points)
    {
        static double Side(Spot a, Spot b, Spot c) => (b.X - a.X) * (c.Y - a.Y) - (b.Y - a.Y) * (c.X - a.X);
        var sorted = points.Distinct().OrderBy(p => p.X).ThenBy(p => p.Y).ToList();
        List<Spot> Half(IEnumerable<Spot> all)
        {
            List<Spot> hull = [];
            foreach (var p in all)
            {
                while (hull.Count > 1 && Side(hull[^2], hull[^1], p) <= 0) hull.RemoveAt(hull.Count - 1);
                hull.Add(p);
            }
            return hull[..^1];
        }
        List<Spot> outline = [.. Half(sorted), .. Half(Enumerable.Reverse(sorted))];
        Place Along(Spot u)
        {
            double left = outline.Min(p => p.X * u.X + p.Y * u.Y), right = outline.Max(p => p.X * u.X + p.Y * u.Y), top = outline.Min(p => p.Y * u.X - p.X * u.Y), bottom = outline.Max(p => p.Y * u.X - p.X * u.Y);
            var (x, y) = ((left + right) / 2, (top + bottom) / 2);
            return new(new(x * u.X - y * u.Y, x * u.Y + y * u.X), u, right - left, bottom - top);
        }
        var best = Along(new(1, 0));
        for (var i = 0; i < outline.Count; i++)
        {
            var (a, b) = (outline[i], outline[(i + 1) % outline.Count]);
            var length = a.DistanceTo(b);
            Spot u = new((b.X - a.X) / length, (b.Y - a.Y) / length);
            // Never upside down, and less than 45 degrees off, so that `Along` points to the right.
            if (Math.Abs(u.Y) > Math.Abs(u.X)) u = new(u.Y, -u.X);
            if (u.X < 0) u = new(-u.X, -u.Y);
            // Text on a screen is level. An angle has to be worth it.
            if (Along(u) is var place && place.Width * place.Height < best.Width * best.Height * (best.Along.X == 1 ? 0.85 : 1)) best = place;
        }
        return best;
    }

    // MARK: Reading a line

    private OcrLine? Read(Pixels picture, Place place)
    {
        var (text, sure) = Decode(picture, place);
        // Taller than wide: a column of characters, a text on its side, or just an "l". What reads best is right.
        if (place.Height > place.Width * 1.5 && Decode(picture, place.Turned) is var turned && turned.Sure > sure) (text, sure, place) = (turned.Text, turned.Sure, place.Turned);
        if (sure < MinConfidence) return null;
        var line = string.Concat(text.Select(c => c.Text));
        if (string.IsNullOrWhiteSpace(line)) return null;
        // The model says where the middle of each character is. It ends halfway to the next one.
        List<Box> boxes = [];
        for (var i = 0; i < text.Count; i++)
        {
            var from = i > 0 ? (text[i - 1].Middle + text[i].Middle) / 2 : text.Count > 1 ? text[0].Middle - (text[1].Middle - text[0].Middle) / 2 : 0;
            var to = i < text.Count - 1 ? (text[i].Middle + text[i + 1].Middle) / 2 : text.Count > 1 ? text[i].Middle + (text[i].Middle - text[i - 1].Middle) / 2 : 1;
            var box = place.Part(Math.Clamp(from, 0, 1), Math.Clamp(to, 0, 1));
            boxes.AddRange(Enumerable.Repeat(box, text[i].Text.Length));
        }
        return new(line, place.Part(0, 1), boxes);
    }

    /// The characters, and where on the line (0…1) the middle of each one is.
    private (List<(string Text, double Middle)> Text, double Sure) Decode(Pixels picture, Place place)
    {
        var used = Math.Max(1, (int)Math.Round(LineHeight * place.Width / Math.Max(place.Height, 1)));
        var width = Math.Max(used, 320);
        var input = new float[3 * LineHeight * width];
        // A large line is averaged down, so that thin strokes stay.
        var samples = Math.Clamp((int)Math.Ceiling(place.Height / LineHeight), 1, 8);
        for (var y = 0; y < LineHeight; y++)
            for (var x = 0; x < used; x++)
            {
                float b = 0, g = 0, r = 0;
                for (var sy = 0; sy < samples; sy++)
                    for (var sx = 0; sx < samples; sx++)
                    {
                        var p = place.At(((x + (sx + 0.5) / samples) / used - 0.5) * place.Width, ((y + (sy + 0.5) / samples) / LineHeight - 0.5) * place.Height);
                        var (px, py) = (Math.Clamp(p.X - 0.5, 0, picture.Width - 1), Math.Clamp(p.Y - 0.5, 0, picture.Height - 1));
                        var (x0, y0) = ((int)px, (int)py);
                        var (fx, fy) = ((float)(px - x0), (float)(py - y0));
                        int a = (y0 * picture.Width + x0) * 4, right = x0 + 1 < picture.Width ? 4 : 0, down = y0 + 1 < picture.Height ? picture.Width * 4 : 0;
                        var data = picture.Data;
                        float Mix(int c) => (data[a + c] * (1 - fx) + data[a + right + c] * fx) * (1 - fy) + (data[a + down + c] * (1 - fx) + data[a + down + right + c] * fx) * fy;
                        (b, g, r) = (b + Mix(0), g + Mix(1), r + Mix(2));
                    }
                var o = y * width + x;
                var all = 127.5f * samples * samples;
                (input[o], input[LineHeight * width + o], input[2 * LineHeight * width + o]) = (b / all - 1, g / all - 1, r / all - 1);
            }
        using var tensor = OrtValue.CreateTensorValueFromMemory(input, [1, 3, LineHeight, width]);
        using var options = new RunOptions();
        using var results = reader.Run(options, reader.InputNames, [tensor], reader.OutputNames);
        var steps = (int)results[0].GetTensorTypeAndShape().Shape[1];
        return Spelled(results[0].GetTensorDataAsSpan<float>(), steps, (double)width / used);
    }

    /// The best character for each step from left to right. The same one twice in a row is one character, unless "nothing" lies between.
    private static (List<(string, double)>, double) Spelled(ReadOnlySpan<float> output, int steps, double stretch)
    {
        var all = Characters.Value;
        var kinds = output.Length / steps;
        if (kinds != all.Length) throw new InvalidDataException($"The model knows {kinds} characters, the list has {all.Length}");
        List<(string, double)> text = [];
        var (sum, last, first) = (0.0, 0, 0);
        for (var t = 0; t <= steps; t++)
        {
            var best = 0;
            if (t < steps)
            {
                var row = output.Slice(t * kinds, kinds);
                for (var i = 1; i < row.Length; i++) if (row[i] > row[best]) best = i;
                if (best != 0 && best != last) sum += row[best];
            }
            if (best == last && t < steps) continue;
            if (last != 0) text.Add((all[last], (first + t) / 2.0 / steps * stretch));
            (last, first) = (best, t);
        }
        return (text, text.Count == 0 ? 0 : sum / text.Count);
    }
}
