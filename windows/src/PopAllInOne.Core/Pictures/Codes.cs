using ZXing;
using ZXing.Common;
using ZXing.Multi;
using ZXing.Multi.QrCode;
using ZXing.QrCode.Internal;

namespace PopAllInOne;

/// QR codes and barcodes in a picture, with the place that a cover has to hide.
internal static class Codes
{
    // Without the kinds that have no real check digit: a line of text would do for them.
    private static readonly Dictionary<DecodeHintType, object> Hints = new()
    {
        [DecodeHintType.TRY_HARDER] = true,
        [DecodeHintType.POSSIBLE_FORMATS] = new List<BarcodeFormat>
        {
            BarcodeFormat.DATA_MATRIX, BarcodeFormat.AZTEC, BarcodeFormat.PDF_417, BarcodeFormat.EAN_13, BarcodeFormat.EAN_8, BarcodeFormat.UPC_A, BarcodeFormat.CODE_128, BarcodeFormat.CODE_93, BarcodeFormat.CODE_39
        }
    };

    public static IReadOnlyList<FoundCode> Find(Pixels picture)
    {
        LuminanceSource light = new RGBLuminanceSource(picture.Data, picture.Width, picture.Height, RGBLuminanceSource.BitmapFormat.BGR32);
        var bitmap = new BinaryBitmap(new HybridBinarizer(light));
        var hints = new Dictionary<DecodeHintType, object> { [DecodeHintType.TRY_HARDER] = true };
        // Dark pages show their codes the other way around.
        var inverted = Task.Run(() => new QRCodeMultiReader().decodeMultiple(new BinaryBitmap(new HybridBinarizer(light.invert())), hints));
        var others = Task.Run(() => new GenericMultipleBarcodeReader(new MultiFormatReader()).decodeMultiple(new BinaryBitmap(new HybridBinarizer(light)), Hints));
        var upright = new QRCodeMultiReader().decodeMultiple(bitmap, hints);
        return [.. new[] { upright, inverted.GetAwaiter().GetResult(), others.GetAwaiter().GetResult() }.SelectMany(r => r ?? [])
            .Select(r => new FoundCode(r.Text ?? "", Place(r, light, picture).Scaled(1.0 / picture.Width, 1.0 / picture.Height), r.BarcodeFormat == BarcodeFormat.QR_CODE))];
    }

    private static Box Place(Result result, LuminanceSource light, Pixels picture)
    {
        var points = result.ResultPoints.OfType<ResultPoint>().Select(p => new Spot(p.X, p.Y)).ToList();
        var whole = new Box(0, 0, picture.Width, picture.Height);
        // The three large squares of a QR code are known by their middles, and the fourth corner has none.
        if (result.ResultPoints is [FinderPattern a, FinderPattern b, FinderPattern c, ..])
            return Strokes.Bounds([new(a.X, a.Y), new(b.X, b.Y), new(c.X, c.Y), new(a.X + c.X - b.X, a.Y + c.Y - b.Y)], 4.5 * Math.Max(a.EstimatedModuleSize, Math.Max(b.EstimatedModuleSize, c.EstimatedModuleSize))).Intersect(whole);
        var box = Strokes.Bounds(points);
        // Stripes are found on a single line through them.
        if (box.Height < box.Width / 8) box = Stripes(light, box, isUpright: false);
        else if (box.Width < box.Height / 8) box = Stripes(light, box, isUpright: true);
        return box.Grown(Math.Max(3, box.Width * 0.04), Math.Max(3, box.Height * 0.04)).Intersect(whole);
    }

    /// Follows the stripes from that line to where they end.
    private static Box Stripes(LuminanceSource light, Box line, bool isUpright)
    {
        var (pixels, width) = (light.Matrix, light.Width);
        var (from, to, at, end) = isUpright ? ((int)line.Y, (int)line.Bottom, (int)line.MidX, light.Width) : ((int)line.X, (int)line.Right, (int)line.MidY, light.Height);
        int Light(int along, int across) => isUpright ? pixels[along * width + across] : pixels[across * width + along];
        var pattern = Enumerable.Range(from, Math.Max(1, to - from)).Select(i => Light(i, at)).ToArray();
        var middle = (pattern.Min() + pattern.Max()) / 2;
        bool IsSame(int across) => pattern.Where((value, i) => value > middle == Light(from + i, across) > middle).Count() >= pattern.Length * 0.8;
        var (first, last) = (at, at);
        while (first > 0 && IsSame(first - 1)) first--;
        while (last < end - 1 && IsSame(last + 1)) last++;
        // The line goes from the middle of the first group of stripes to the middle of the last one. The code ends where a wide empty space begins.
        var isDark = pattern.Select(value => value <= middle).ToArray();
        int thinnest = pattern.Length, run = 0;
        for (var i = 1; i < isDark.Length; i++)
            if (isDark[i] != isDark[i - 1]) { if (run > 0) thinnest = Math.Min(thinnest, i - run); run = i; }
        int Outwards(int i, int step, int limit)
        {
            for (var (edge, empty) = (i, 0); ; i += step)
            {
                if (i < 0 || i >= limit || empty > thinnest * 7) return edge;
                if (Light(i, at) <= middle) (edge, empty) = (i, 0); else empty++;
            }
        }
        var length = isUpright ? light.Height : light.Width;
        (from, to) = (Outwards(from, -1, length), Outwards(to, 1, length) + 1);
        return isUpright ? Box.Between(first, from, last + 1, to) : Box.Between(from, first, to, last + 1);
    }
}
