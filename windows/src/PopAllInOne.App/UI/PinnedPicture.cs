using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using Point = System.Drawing.Point;

namespace PopAllInOne.App;

/// A screenshot that floats on the desktop to compare something with. It is dragged by its picture and sized with the wheel.
internal sealed class PinnedPicture : Floating
{
    private readonly Image image = new() { Stretch = Stretch.Uniform };
    private readonly Grid all;
    private readonly double width, height;
    private double zoom = 1;

    /// The file it shows.
    public string Path { get; private set; }

    /// `at`: where the top left corner goes. Null: the upper middle of the screen.
    public PinnedPicture(string path, Pixels picture, Point? at, Action<string> copy)
    {
        (Path, CanBeMoved) = (path, true);
        image.Source = Pictures.Source(picture);
        RenderOptions.SetBitmapScalingMode(image, BitmapScalingMode.HighQuality);
        AutomationProperties.SetName(image, L("Pinned Screenshot", "贴图"));
        var near = at ?? Screens.Pointer;
        var (area, scale) = (Screens.AreaAt(near), Screens.ScaleAt(near));
        var (w, h) = (picture.Width / scale, picture.Height / scale);
        var ratio = Math.Min(1, Math.Min(380 / w, 320 / h));
        (width, height) = (Math.Max(w * ratio, 110), Math.Max(h * ratio, 110));

        Button copyButton = null!, dim = null!;
        copyButton = Small("copy", L("Copy Image", "复制图片"), () => { copy(Path); Mark(copyButton, "check"); _ = Task.Delay(1000).ContinueWith(_ => Dispatcher.BeginInvoke(() => Mark(copyButton, "copy"))); });
        dim = Small("contrast", L("Translucent · See through the pinned image to compare content underneath", "半透明 · 透过贴图对照下面的内容"), () =>
        {
            var isDim = image.Opacity > 0.9;
            image.Opacity = isDim ? 0.52 : 1;
            AutomationProperties.SetName(dim, isDim ? L("Make Opaque", "恢复不透明") : L("Translucent", "半透明"));
        });
        var tools = Ui.Row(3, copyButton, dim, Small("x", L("Close Pin", "关闭贴图"), Leave));
        var bar = new Border { Child = tools, Background = Drawings.Frozen(Color.FromArgb(174, 0, 0, 0)), CornerRadius = new(14), Padding = new(6, 3, 6, 3), Margin = new(7), HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Top, Opacity = 0 };
        var edge = new Border { BorderBrush = Drawings.Frozen(Color.FromArgb(90, 255, 255, 255)), BorderThickness = new(1), CornerRadius = new(6), IsHitTestVisible = false };
        all = new() { Width = width, Height = height, Background = Drawings.Frozen(Color.FromArgb(1, 0, 0, 0)), Children = { image, edge, bar } };
        all.MouseEnter += (_, _) => bar.Animate(OpacityProperty, 1, 0.14);
        all.MouseLeave += (_, _) => bar.Animate(OpacityProperty, 0, 0.14);
        Content = all;

        int Units(double units) => (int)(units * scale);
        Place = size =>
        {
            var p = at ?? new Point(area.X + (area.Width - size.Width) / 2, area.Y + Units(60));
            return new(Math.Max(area.X + Units(16), Math.Min(p.X, area.Right - size.Width - Units(16))), Math.Max(area.Y + Units(16), Math.Min(p.Y, area.Bottom - size.Height - Units(16))), size.Width, size.Height);
        };
        MouseWheel += (_, e) => Zoom(e.Delta > 0 ? 1.06 : 0.94);
    }

    private static Button Small(string icon, string tip, Action run) => Ui.IconButton(icon, tip, run, 13, 22).Unfocusable().With(b => { b.Foreground = Brushes.White; System.Windows.Documents.TextElement.SetForeground(b, Brushes.White); Ui.SetCorner(b, new(11)); });
    private static void Mark(Button button, string icon) => button.Content = Ui.Icon(icon, 13);

    /// Around its middle.
    public void Zoom(double factor)
    {
        zoom = Math.Clamp(zoom * factor, 0.35, 3.2);
        var middle = Frame.Middle();
        FixedAt = null;
        Place = size => new(middle.X - size.Width / 2, middle.Y - size.Height / 2, size.Width, size.Height);
        (all.Width, all.Height) = (width * zoom, height * zoom);
    }

    /// After something was covered in it, the desktop must not go on showing it.
    public void Show(string path, Pixels picture) => (Path, image.Source) = (path, Pictures.Source(picture));
}
