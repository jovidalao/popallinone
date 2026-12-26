using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Size = System.Drawing.Size;

namespace PopAllInOne.App;

/// What the card of a screenshot hands over to the rest of the app.
internal sealed record PictureCardActions(Action<int> Step, Action Pin, Action Close, Action<IReadOnlyList<SensitiveRegion>?> Annotate, Action Touched);

/// Where the user dragged the card. It stays there for the next pictures, until all are closed.
internal sealed class CardPlace { public System.Drawing.Point? At { get; set; } }

/// The newest screenshot, with what can be done with it. Others wait behind it.
internal sealed class PictureCard : Floating
{
    private const double Width_ = 308;

    private readonly PictureCardActions actions;
    private readonly Border content = new();
    private readonly Border annotate = new();
    private CancellationTokenSource? looking;
    private BarView? bar;
    private string? scanned;

    public Capture Capture { get; private set; } = null!;
    public Pixels Picture { get; private set; } = null!;
    /// Something private in the picture. Null while it is still being looked for.
    public IReadOnlyList<SensitiveRegion>? Found { get; private set; }

    public PictureCard(ImageCardAnchor anchor, CardPlace place, PictureCardActions actions)
    {
        this.actions = actions;
        CanBeMoved = true;
        FixedAt = place.At;
        Moved = _ => place.At = FixedAt;
        Content = Ui.Surface(content, 14);
        Place = size => new(PlaceOf(anchor, size), size);
        PreviewMouseDown += (_, _) => actions.Touched();
        Gone += () => looking?.Cancel();
    }

    /// The window has room for its shadow around it, so it reaches further out than the card.
    private System.Drawing.Point PlaceOf(ImageCardAnchor anchor, Size size)
    {
        var (area, scale) = (Screens.AreaAt(about.Middle()), Screens.ScaleAt(about.Middle()));
        int Units(double units) => (int)(units * scale);
        return anchor switch
        {
            ImageCardAnchor.TopCenter => new(area.X + (area.Width - size.Width) / 2, area.Y + Units(2)),
            ImageCardAnchor.BottomLeft => new(area.X + Units(6), area.Bottom - size.Height - Units(6)),
            ImageCardAnchor.BottomRight => new(area.Right - size.Width - Units(6), area.Bottom - size.Height - Units(6)),
            _ => new PanelPlace(about, area, scale).Frame(size).Location
        };
    }

    private System.Drawing.Rectangle about;

    /// `index` of `count`: where it is among those that are not closed yet. `near`: what it follows, unless the user has put it elsewhere.
    public void Show(Capture capture, Pixels picture, BarModel model, int index, int count, System.Drawing.Rectangle near)
    {
        (Capture, Picture, about) = (capture, picture, near);
        var tools = Ui.Row(1, count < 2 ? null : Ui.IconButton("chevron-left", L("Previous Screenshot", "上一张截图"), () => actions.Step(-1), 12, 20).Unfocusable().With(b => b.IsEnabled = index > 0),
            count < 2 ? null : Ui.Label($"{index + 1}/{count}", 11, Theme.Secondary, true, false),
            count < 2 ? null : Ui.IconButton("chevron-right", L("Next Screenshot", "下一张截图"), () => actions.Step(1), 12, 20).Unfocusable().With(b => b.IsEnabled = index < count - 1));
        tools.HorizontalAlignment = HorizontalAlignment.Left;
        var head = Ui.Spread(4, tools, annotate,
            Ui.IconButton("pin", L("Float on Desktop · Stays on top, can be dragged and made translucent", "钉在桌面 · 置顶贴图，可拖动、半透明对照"), actions.Pin, 13, 24).Unfocusable(),
            Ui.IconButton("x", L("Close Screenshot Card (Ctrl+W)", "关闭截图卡片（Ctrl+W）"), actions.Close, 13, 24).Unfocusable());
        bar = model.Actions.Count == 0 ? null : new BarView(model) { HorizontalAlignment = HorizontalAlignment.Center };
        content.Child = Ui.Column(0, head.Pad(10, 7, 8, 5), Canvas(picture).Pad(10, 0, 10, 8), bar is null ? null : Ui.Line(), bar?.Pad(6, 4, 6, 4));
        Settle(); // also when it was there already: it belongs above the brush
        if (scanned == capture.ImagePath) { ShowFound(); return; }
        scanned = capture.ImagePath;
        Ui.Go(Look);
    }

    public void OpenMenu(ActionItem action, IReadOnlyList<MenuEntry> entries) => bar?.OpenMenu(action, entries);

    /// So that the editor opens with everything covered already.
    private async Task Look()
    {
        looking?.Cancel();
        var mine = looking = new();
        Found = null;
        ShowFound();
        try
        {
            var found = await Sight.FindSensitive(Picture, mine.Token);
            if (mine.IsCancellationRequested) return;
            Found = found;
            ShowFound();
        }
        catch (Exception e) when (e is OperationCanceledException or PopException) { } // the editor looks once more, and says so when it cannot
    }

    private void ShowFound()
    {
        var count = Found?.Count ?? 0;
        var kinds = count == 0 ? "" : L($"Detected {count} sensitive item(s) ({string.Join(", ", Found!.Select(f => f.Kind.Title()).Distinct())})", $"检测到 {count} 处敏感信息（{string.Join('、', Found!.Select(f => f.Kind.Title()).Distinct())}）");
        var button = Ui.Button(Ui.Row(4, Ui.Icon(count > 0 ? "shield-alert" : "pencil", 12, count > 0 ? Theme.Warning : Theme.Secondary),
                Ui.Label(count > 0 ? L($"{count} Found · Redact", $"检出 {count} 处 · 打码") : L("Annotate", "标注"), 11, count > 0 ? Theme.Warning : null, true, false)), () => actions.Annotate(Found), "Quiet",
            count > 0 ? L($"Annotate & Redact, {kinds}", $"标注与打码，{kinds}") : L("Annotate & Redact", "标注与打码")).Unfocusable();
        (button.Height, button.Padding) = (22, new(8, 0, 8, 0));
        Ui.SetCorner(button, new(11));
        button.SetResourceReference(BackgroundProperty, Theme.Hover);
        AutomationProperties.SetAutomationId(button, "annotate");
        annotate.Child = button.Tip(count > 0 ? L($"{kinds} · Click to cover them, then check", $"{kinds} · 点击自动遮盖后逐个核对") : L("Arrows, boxes, text, numbers, mosaic and masks", "箭头、方框、文字、序号、马赛克、遮盖"));
    }

    // MARK: The picture: drag it into an app, or click to see it larger

    private Grid Canvas(Pixels picture)
    {
        var height = Math.Clamp(Width_ * Math.Clamp((double)picture.Height / Math.Max(picture.Width, 1), 0.35, 2.4), 110, 200);
        var image = Pictures.View(picture);
        (image.MaxWidth, image.MaxHeight) = (Width_, height);

        var hint = Ui.Label(L("↖ Drag to any app · Click to zoom", "↖ 拖到任意应用 · 点击放大"), 10, null, true, false);
        hint.Foreground = Brushes.White;
        var note = new Border { Child = hint, CornerRadius = new(9), Padding = new(7, 2, 7, 3), Background = Drawings.Frozen(Color.FromArgb(150, 0, 0, 0)), HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Bottom, Margin = new(6), IsHitTestVisible = false };
        note.ShowIf(false);
        var canvas = new Grid { Width = Width_, Height = height, Background = Brushes.Transparent, Children = { image, note }, Cursor = Cursors.Hand };
        AutomationProperties.SetName(image, L("Screenshot", "截图"));
        canvas.MouseEnter += (_, _) => note.ShowIf(true);
        canvas.MouseLeave += (_, _) => note.ShowIf(false);
        Point? pressed = null;
        canvas.MouseLeftButtonDown += (_, e) => { pressed = e.GetPosition(canvas); e.Handled = true; };
        canvas.MouseMove += (_, e) =>
        {
            if (pressed is not { } start || e.LeftButton != MouseButtonState.Pressed || (e.GetPosition(canvas) - start).Length < 5) return;
            pressed = null;
            Pictures.DragOut(canvas, Capture.ImagePath!);
        };
        canvas.MouseLeftButtonUp += (_, e) => { if (pressed is null) return; pressed = null; e.Handled = true; new PictureZoom(Picture, Frame).Appear(Frame.Middle()); };
        return canvas;
    }
}

/// The screenshot larger, until it is clicked.
internal sealed class PictureZoom : Floating
{
    public PictureZoom(Pixels picture, System.Drawing.Rectangle about)
    {
        var (area, scale) = (Screens.AreaAt(about.Middle()), Screens.ScaleAt(about.Middle()));
        var image = Pictures.View(picture);
        (image.MaxWidth, image.MaxHeight) = (Math.Min(720, area.Width / scale - 60), Math.Min(560, area.Height / scale - 80));
        var close = Ui.IconButton("x", L("Close Preview", "关闭预览"), Leave, 13, 24, Theme.OnAccent).Unfocusable();
        (close.Background, close.HorizontalAlignment, close.VerticalAlignment, close.Margin) = (Drawings.Frozen(Color.FromArgb(140, 0, 0, 0)), HorizontalAlignment.Right, VerticalAlignment.Top, new(6));
        Ui.SetCorner(close, new(12));
        Content = Ui.Surface(new Grid { Children = { image, close }, Margin = new(9), Cursor = Cursors.Hand }, 12);
        MouseLeftButtonUp += (_, _) => Leave();
        Place = new PanelPlace(about, area, scale).Frame;
        ContentRendered += (_, _) => { if (!IsLeaving) KeyTakers.Add(this); };
    }

    public override bool WantsKey(Windows.Win32.UI.Input.KeyboardAndMouse.VIRTUAL_KEY key, KeyModifiers held) => key == Windows.Win32.UI.Input.KeyboardAndMouse.VIRTUAL_KEY.VK_ESCAPE && held == 0;
    public override void OnKey(Windows.Win32.UI.Input.KeyboardAndMouse.VIRTUAL_KEY key, KeyModifiers held) => Leave();
    public override void Away(bool isKey) => Leave();
}

/// Pictures between the disk, the screen and other apps.
internal static class Pictures
{
    public static BitmapSource Source(Pixels picture)
    {
        var source = BitmapSource.Create(picture.Width, picture.Height, 96, 96, PixelFormats.Bgra32, null, picture.Data, picture.Width * 4);
        source.Freeze();
        return source;
    }

    public static Pixels Of(BitmapSource source)
    {
        var plain = source.Format == PixelFormats.Bgra32 ? source : new FormatConvertedBitmap(source, PixelFormats.Bgra32, null, 0);
        var picture = new Pixels(plain.PixelWidth, plain.PixelHeight);
        plain.CopyPixels(picture.Data, picture.Width * 4, 0);
        return picture;
    }

    /// As large as its place allows, never larger than it is.
    public static Image View(Pixels picture) => View(Source(picture));
    public static Image View(BitmapSource source)
    {
        var image = new Image { Source = source, Stretch = Stretch.Uniform, StretchDirection = StretchDirection.DownOnly, SnapsToDevicePixels = true };
        RenderOptions.SetBitmapScalingMode(image, BitmapScalingMode.HighQuality);
        return image;
    }

    private static readonly Lazy<TemporaryFolder> Dragged = new(() => new());

    /// Other apps take a file. Ours can be encrypted, so they get a copy, which is gone when this app ends.
    public static void DragOut(DependencyObject from, params IEnumerable<string> paths)
    {
        try
        {
            var files = paths.Select(Copy).ToList();
            var data = new DataObject();
            data.SetFileDropList([.. files]);
            if (files.Count == 1) data.SetImage(Source(Pixels.Decode(File.ReadAllBytes(files[0]))));
            DragDrop.DoDragDrop(from, data, DragDropEffects.Copy);
        }
        catch (Exception e) when (IsUnreadable(e)) { Toast.Warn(Unreadable); }
    }

    /// A readable copy for another app.
    public static string Copy(string path)
    {
        // Files of the same second must not take each other's place.
        var file = Dragged.Value.File($"PopAllInOne_{DateTime.Now:yyyyMMdd_HHmmss}_{++copies}.png");
        File.WriteAllBytes(file, CaptureFiles.Read(path));
        return file;
    }

    private static int copies;
    public static string Unreadable => L("Could not read this screenshot", "无法读取这张截图");
    public static bool IsUnreadable(Exception e) => e is PopException or IOException or UnauthorizedAccessException or System.Security.Cryptography.CryptographicException;

    public static void ForgetDragged() { if (Dragged.IsValueCreated) Dragged.Value.Dispose(); }
}
