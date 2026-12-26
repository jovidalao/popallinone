using System.Drawing;

namespace PopAllInOne.Tests;

public class PictureTests
{
    /// A picture in which every pixel is different from its neighbours.
    internal static Pixels Noise(int width, int height)
    {
        var picture = new Pixels(width, height);
        for (var y = 0; y < height; y++)
            for (var x = 0; x < width; x++)
                new byte[] { (byte)(x * 7), (byte)(y * 11), (byte)((x ^ y) * 5), 255 }.CopyTo(picture.Row(y)[(x * 4)..]);
        return picture;
    }

    private static Mark Drag(MarkTool tool, double x, double y, double width, double height) => new(tool, new((float)(x + width), (float)(y + height)), new((float)x, (float)y)); // from the bottom right

    [Fact]
    public void MasksAndMosaicsLeaveNothingOfTheOriginal()
    {
        var original = Noise(200, 100);
        var result = Redaction.Apply(original, [Drag(MarkTool.Mask, 0.1, 0.1, 0.2, 0.4), Drag(MarkTool.Mosaic, 0.5, 0.2, 0.4, 0.6), Drag(MarkTool.Box, 0, 0, 1, 1)]);
        Assert.Equal((200, 100), (result.Width, result.Height));
        HashSet<int> mask = [], mosaic = [];
        for (var y = 0; y < 100; y++)
            for (var x = 0; x < 200; x++)
            {
                var (now, before) = (BitConverter.ToInt32(result.Row(y).Slice(x * 4, 4)), BitConverter.ToInt32(original.Row(y).Slice(x * 4, 4)));
                if (x is >= 20 and < 60 && y is >= 10 and < 50) mask.Add(now);
                else if (x is >= 100 and < 180 && y is >= 20 and < 80) mosaic.Add(now);
                else Assert.Equal(before, now);
            }
        Assert.Single(mask);
        Assert.InRange(mosaic.Count, 2, 60); // one color for a block of 12 pixels
    }

    [Fact]
    public void AMaskOverAMosaicWinsWhateverCameFirst()
    {
        Mark mask = Drag(MarkTool.Mask, 0.2, 0.2, 0.3, 0.3), mosaic = Drag(MarkTool.Mosaic, 0, 0, 1, 1);
        var (a, b) = (Redaction.Apply(Noise(100, 100), [mask, mosaic]), Redaction.Apply(Noise(100, 100), [mosaic, mask]));
        Assert.Equal(a.Row(30).ToArray(), b.Row(30).ToArray());
        Assert.Equal([28, 23, 20, 255], a.Row(30).Slice(30 * 4, 4).ToArray());
    }

    [Fact]
    public async Task ABoxTooSmallToCoverAnythingIsRefused()
    {
        await Check.Fails(() => Task.Run(() => Redaction.Apply(Noise(120, 80), [Drag(MarkTool.Mask, 0.1, 0.1, 0.005, 0.005)])), 422);
        await Check.Fails(() => Task.Run(() => Redaction.Apply(Noise(120, 80), [Drag(MarkTool.Mosaic, 0.1, 0.1, 0.5, 0.01)])), 422);
        await Check.Fails(() => Task.Run(() => Redaction.Apply(Noise(120, 80), [Drag(MarkTool.Mask, 1, 1, 0.5, 0.5)])), 422); // outside of the picture
    }

    [Fact]
    public void TheMosaicOfTheEditorIsTheOneOfTheResult()
    {
        var picture = Noise(150, 90);
        var (preview, result) = (Redaction.Mosaic(picture), Redaction.Apply(picture, [Drag(MarkTool.Mosaic, 0.31, 0.27, 0.4, 0.5)]));
        for (var y = 30; y < 65; y++) Assert.Equal(preview.Row(y).Slice(50 * 4, 50 * 4).ToArray(), result.Row(y).Slice(50 * 4, 50 * 4).ToArray());
    }

    // MARK: Finding what should be covered

    private static OcrLine Line(string text, double y, double left = 0.1, double each = 0.01) =>
        new(text, new(left, y, text.Length * each, 0.05), [.. Enumerable.Range(0, text.Length).Select(i => new Box(left + i * each, y, each, 0.05))]);

    [Fact]
    public void OnlyTheCharactersOfASecretAreCovered()
    {
        var size = new Size(1000, 1000);
        var line = Line("mail alice@example.com today", 0.2);
        var region = Assert.Single(Sight.Regions(size, [line], [], []));
        Assert.Equal(SensitiveKind.Email, region.Kind);
        Assert.InRange(region.Box.X, 0.138, 0.15); // "mail " stays, with a small margin
        Assert.InRange(region.Box.Right, 0.32, 0.332);
        // Without the places of its characters the whole line goes.
        Assert.InRange(Assert.Single(Sight.Regions(size, [line with { Characters = [] }], [], [])).Box.Width, 0.28, 0.3);
        var gap = line.Characters.ToList();
        gap[8] = default;
        Assert.InRange(Assert.Single(Sight.Regions(size, [line with { Characters = gap }], [], [])).Box.Width, 0.28, 0.3);
    }

    [Fact]
    public void WhatWasSeenTwiceIsCoveredOnceAndNothingIsLost()
    {
        var size = new Size(1000, 1000);
        var regions = Sight.Regions(size, [Line("alice@example.com", 0.2), Line("alice@example.com", 0.21), Line("bob@example.com", 0.6)], [new(0.5, 0.5, 0.1, 0.1)], [new("https://a.example", new(0.8, 0.8, 0.1, 0.1), true), new("690123", new(0.1, 0.8, 0.2, 0.05), false)]);
        Assert.Equal([SensitiveKind.Email, SensitiveKind.Email, SensitiveKind.Face, SensitiveKind.QrCode, SensitiveKind.Barcode], regions.Select(r => r.Kind));
        Assert.InRange(regions[0].Box.Height, 0.06, 0.09); // both of them
        // Something tiny at the edge still becomes a mask that can be drawn.
        var tiny = Assert.Single(Sight.Regions(size, [], [new(0.9995, 0.5, 0.0005, 0.001)], []));
        Assert.True(tiny.Box.In(size) is { Width: >= 4, Height: >= 4 });
    }

    [Fact]
    public async Task AnEngineThatFailsIsNeverTakenForNothingFound()
    {
        var before = (Sight.ReadLines, Sight.FindFaces, Sight.FindCodes);
        try
        {
            Sight.ReadLines = (_, _) => Task.FromResult<IReadOnlyList<OcrLine>>([]);
            Sight.FindFaces = (_, _) => Task.FromResult<IReadOnlyList<Box>>([]);
            Sight.FindCodes = _ => [];
            Assert.Empty(await Sight.FindSensitive(Noise(50, 50)));
            Sight.FindFaces = (_, _) => throw new InvalidOperationException("no camera model");
            await Assert.ThrowsAsync<InvalidOperationException>(() => Sight.FindSensitive(Noise(50, 50)));
        }
        finally { (Sight.ReadLines, Sight.FindFaces, Sight.FindCodes) = before; }
    }
}
