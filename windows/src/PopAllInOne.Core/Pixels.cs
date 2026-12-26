using System.Buffers.Binary;
using System.Drawing;

namespace PopAllInOne;

/// A picture in memory: four bytes for each pixel, in the order blue, green, red, opacity.
public sealed class Pixels(int width, int height, byte[]? data = null)
{
    public int Width { get; } = width;
    public int Height { get; } = height;
    public byte[] Data { get; } = data ?? new byte[checked(width * height * 4)];
    public Rectangle Bounds => new(0, 0, Width, Height);

    /// Reading and writing picture files is the job of the system, which the app connects here.
    public static Func<byte[], Pixels> Decode { get; set; } = _ => throw new NotSupportedException();
    public static Func<Pixels, byte[]> ToPng { get; set; } = _ => throw new NotSupportedException();
    public static Func<Pixels, int, byte[]> ToJpeg { get; set; } = (_, _) => throw new NotSupportedException();
    public byte[] EncodePng() => ToPng(this);
    public byte[] EncodeJpeg(int quality) => ToJpeg(this, quality);

    /// Read from the start of the file. 0×0 when it is not a PNG.
    public static Size SizeOfPng(ReadOnlySpan<byte> file) => file.Length > 24 && file[..8].SequenceEqual((ReadOnlySpan<byte>)[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        ? new(BinaryPrimitives.ReadInt32BigEndian(file[16..]), BinaryPrimitives.ReadInt32BigEndian(file[20..])) : default;

    public Span<byte> Row(int y) => Data.AsSpan(y * Width * 4, Width * 4);

    /// The part inside `area`, which may reach over the edge.
    public Pixels Cropped(Rectangle area)
    {
        area.Intersect(Bounds);
        var part = new Pixels(area.Width, area.Height);
        for (var y = 0; y < area.Height; y++) Row(area.Y + y).Slice(area.X * 4, area.Width * 4).CopyTo(part.Row(y));
        return part;
    }

    public Pixels Copy() => new(Width, Height, (byte[])Data.Clone());

    /// Lays a picture of the same size over this one. Its colors are already multiplied with their opacity, as everything that WPF draws.
    public void Put(Pixels drawing)
    {
        if (drawing.Width != Width || drawing.Height != Height) throw new ArgumentException("Another size.");
        for (var i = 0; i < Data.Length; i += 4)
        {
            var rest = 255 - drawing.Data[i + 3];
            if (rest == 255) continue;
            for (var c = 0; c < 4; c++) Data[i + c] = (byte)Math.Min(255, drawing.Data[i + c] + (Data[i + c] * rest + 127) / 255);
        }
    }

    public Pixels OnWhite()
    {
        var flat = Copy();
        for (var i = 0; i < flat.Data.Length; i += 4)
        {
            var a = flat.Data[i + 3];
            if (a == 255) continue;
            for (var c = 0; c < 3; c++) flat.Data[i + c] = (byte)((flat.Data[i + c] * a + 255 * (255 - a) + 127) / 255);
            flat.Data[i + 3] = 255;
        }
        return flat;
    }

    /// Each new pixel is the weighted mean of all the old ones it covers, so small print stays legible when the picture shrinks.
    public Pixels Resized(int width, int height)
    {
        if (width == Width && height == Height) return this;
        var (xs, ys) = (Weights(Width, width), Weights(Height, height));
        var wide = new float[width * Height * 4];
        Parallel.For(0, Height, y =>
        {
            var row = Data.AsSpan(y * Width * 4, Width * 4);
            for (var x = 0; x < width; x++)
            {
                var (first, weights) = xs[x];
                float b = 0, g = 0, r = 0, a = 0;
                for (var i = 0; i < weights.Length; i++)
                {
                    var (p, w) = ((first + i) * 4, weights[i]);
                    b += row[p] * w; g += row[p + 1] * w; r += row[p + 2] * w; a += row[p + 3] * w;
                }
                var o = (y * width + x) * 4;
                (wide[o], wide[o + 1], wide[o + 2], wide[o + 3]) = (b, g, r, a);
            }
        });
        var result = new Pixels(width, height);
        Parallel.For(0, height, y =>
        {
            var (first, weights) = ys[y];
            var sum = new float[width * 4];
            for (var i = 0; i < weights.Length; i++)
            {
                var row = wide.AsSpan((first + i) * width * 4, width * 4);
                var w = weights[i];
                for (var x = 0; x < sum.Length; x++) sum[x] += row[x] * w;
            }
            var o = result.Row(y);
            for (var x = 0; x < sum.Length; x++) o[x] = (byte)Math.Clamp(sum[x] + 0.5f, 0, 255);
        });
        return result;
    }

    private static (int First, float[] Weights)[] Weights(int from, int to)
    {
        var scale = (double)from / to;
        var reach = Math.Max(1, scale);
        return [.. Enumerable.Range(0, to).Select(i =>
        {
            var center = (i + 0.5) * scale - 0.5;
            var first = Math.Max(0, (int)Math.Ceiling(center - reach));
            var last = Math.Min(from - 1, (int)Math.Floor(center + reach));
            var weights = Enumerable.Range(first, last - first + 1).Select(p => (float)Math.Max(0, 1 - Math.Abs(p - center) / reach)).ToArray();
            var sum = weights.Sum();
            return (first, sum > 0 ? weights.Select(w => w / sum).ToArray() : [1f]);
        })];
    }
}
