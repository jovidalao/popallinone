using System.Drawing;
using ZXing;
using ZXing.Common;

namespace PopAllInOne.Tests;

public class CodeTests
{
    private readonly Pixels page = new(1600, 900);

    public CodeTests() => page.Data.AsSpan().Fill(255);

    /// Draws a code into the page and says where it is, without the empty edge around it.
    private Rectangle Draw(BarcodeFormat format, string text, int x, int y, int width, int height, bool isInverted = false, bool isUpright = false)
    {
        var code = new MultiFormatWriter().encode(text, format, isUpright ? height : width, isUpright ? width : height, new Dictionary<EncodeHintType, object> { [EncodeHintType.MARGIN] = 4 });
        var dark = Rectangle.Empty;
        for (var i = 0; i < width; i++)
            for (var j = 0; j < height; j++)
            {
                var isDark = isUpright ? code[j, i] : code[i, j];
                page.Data.AsSpan(((y + j) * page.Width + x + i) * 4, 3).Fill((byte)(isDark == isInverted ? 235 : 20));
                if (isDark) dark = dark.IsEmpty ? new(x + i, y + j, 1, 1) : Rectangle.Union(dark, new(x + i, y + j, 1, 1));
            }
        return dark;
    }

    private void Covers(FoundCode? found, Rectangle code)
    {
        Assert.NotNull(found);
        var box = found.Box.Scaled(page.Width, page.Height);
        Assert.True(box.X <= code.X && box.Y <= code.Y && box.Right >= code.Right && box.Bottom >= code.Bottom, $"{box} leaves something of {code} open");
        Assert.True(box.Area < code.Width * code.Height * 1.8, $"{box} is much more than {code}");
    }

    [Fact]
    public void EveryKindOfCodeIsReadAndCoveredWhole()
    {
        var one = Draw(BarcodeFormat.QR_CODE, "https://example.com/pay?to=42", 60, 60, 220, 220);
        var two = Draw(BarcodeFormat.QR_CODE, "WIFI:S:Home;T:WPA;P:secret;;", 900, 90, 160, 160);
        var dark = Draw(BarcodeFormat.QR_CODE, "on a dark page", 1200, 400, 200, 200, isInverted: true);
        var product = Draw(BarcodeFormat.EAN_13, "4006381333931", 420, 100, 300, 120);
        var parcel = Draw(BarcodeFormat.CODE_128, "JD0123456789", 200, 500, 360, 90);
        var found = Codes.Find(page);
        Covers(found.FirstOrDefault(c => c is { IsQr: true, Text: "https://example.com/pay?to=42" }), one);
        Covers(found.FirstOrDefault(c => c is { IsQr: true, Text: "WIFI:S:Home;T:WPA;P:secret;;" }), two);
        Covers(found.FirstOrDefault(c => c is { IsQr: true, Text: "on a dark page" }), dark);
        Covers(found.FirstOrDefault(c => c is { IsQr: false, Text: "4006381333931" }), product);
        Covers(found.FirstOrDefault(c => c is { IsQr: false, Text: "JD0123456789" }), parcel);
        Assert.Equal(5, found.Count);
    }

    [Fact]
    public void AnUprightBarcodeIsFoundToo()
    {
        var code = Draw(BarcodeFormat.CODE_128, "SF1234567890", 700, 200, 90, 400, isUpright: true);
        Covers(Assert.Single(Codes.Find(page)), code);
    }

    /// Text is no code, and a whole screen of it does not take long.
    [Theory]
    [InlineData("small@1"), InlineData("table@1"), InlineData("chinese@1"), InlineData("dark@1"), InlineData("translate@1")]
    public void PagesOfTextHaveNone(string name)
    {
        var picture = TestPng.ReadFile(Path.Combine(PluginTests.Root(), "windows", "tests", "PopAllInOne.Core.Tests", "Pages", name + ".png"));
        Assert.Empty(Codes.Find(picture));
        var screen = new Pixels(2560, 1440);
        for (var y = 0; y < screen.Height; y++)
            for (var x = 0; x < screen.Width; x += picture.Width) picture.Row(y % picture.Height)[..(Math.Min(picture.Width, screen.Width - x) * 4)].CopyTo(screen.Row(y)[(x * 4)..]);
        var watch = System.Diagnostics.Stopwatch.StartNew();
        Assert.Empty(Codes.Find(screen));
        TestContext.Current.TestOutputHelper?.WriteLine($"{name}: {watch.ElapsedMilliseconds} ms");
        Assert.True(watch.Elapsed < TimeSpan.FromSeconds(8), $"{watch.ElapsedMilliseconds} ms");
    }
}
