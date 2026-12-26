using System.Drawing;

namespace PopAllInOne.App.Tests;

public class DesktopTests
{
    [Fact]
    public void SearchFitsSmallAndScaledScreensIncludingTheShadow()
    {
        Assert.Equal(new System.Windows.Size(620, 456), SearchPanel.WindowSize(new(0, 0, 640, 480), 1));
        Assert.Equal(new System.Windows.Size(680, 600), SearchPanel.WindowSize(new(0, 0, 1456, 949), 1));
        Assert.Equal(new System.Windows.Size(620, 456), SearchPanel.WindowSize(new(-960, 0, 960, 720), 1.5));
    }

    [Fact]
    public void AMenuCanLetOnlyItsShadowCrossTheDisplayEdge()
    {
        Rectangle area = new(-1920, 0, 1920, 1080);
        Assert.Equal(new Rectangle(-1935, -15, 240, 400), Menu.Inside(new(-2200, -30, 240, 400), area, 1.5));
        Assert.Equal(new Rectangle(-225, 695, 240, 400), Menu.Inside(new(-50, 1000, 240, 400), area, 1.5));
    }

    [Fact]
    public void ThereIsADesktopToTestOn()
    {
        var bounds = System.Windows.Forms.Screen.PrimaryScreen!.Bounds;
        using var bitmap = new Bitmap(bounds.Width, bounds.Height);
        using (var g = Graphics.FromImage(bitmap)) g.CopyFromScreen(bounds.Location, Point.Empty, bounds.Size);
        var dir = Environment.GetEnvironmentVariable("SCREENSHOTS");
        if (dir is not null) { Directory.CreateDirectory(dir); bitmap.Save(Path.Combine(dir, "desktop.png")); }
        TestContext.Current.SendDiagnosticMessage($"{bounds} {Environment.OSVersion} {System.Runtime.InteropServices.RuntimeInformation.OSArchitecture} interactive={Environment.UserInteractive}");
        Assert.True(bounds.Width > 0);
    }
}
