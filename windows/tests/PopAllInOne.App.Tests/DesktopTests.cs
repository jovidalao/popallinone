using System.Drawing;

namespace PopAllInOne.App.Tests;

public class DesktopTests
{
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
