namespace PopAllInOne.App;

/// The Screen Brush: starts it, and shows what it brings back.
internal sealed partial class Coordinator
{
    private BrushSession? brush;
    private BrushOverlay? overlay;
    private BrushPlace? lastPlace;
    private bool isReadingAgain;

    public bool IsBrushing => brush is not null;
    public BrushSession? Brush => brush;
    public BrushOverlay? OpenBrush => overlay;

    /// `by`: the shortcut that was pressed. Pressed again it puts the brush away.
    private void StartBrush(BrushMode mode, ShortcutAction? by = null)
    {
        if (brush is { } open)
        {
            if (by is not null && open.Phase is not (BrushPhase.Drawing or BrushPhase.Reading)) open.End();
            return;
        }
        Dismiss(false);
        OpenHistory?.Leave();
        var pointer = Screens.Pointer;
        var (screen, front) = (Screens.FrameAt(pointer), AppWindow.Front);
        var app = front.IsOurs ? null : front.App;
        // What was just closed is still fading. It must not be in the picture.
        var frame = Task.Run(() => Floating.LeftOut(() => ScreenPicture.Take(screen)));
        var windows = AppPopups.Pickable().Select(w => new Box(w.X - screen.X, w.Y - screen.Y, w.Width, w.Height)).ToList();
        var session = brush = new(mode, screen, Screens.ScaleAt(pointer), frame, windows, (app?.Id, app?.Name), Settings, History);
        session.Captured += (capture, pixels) => { Ui.Go(() => Present(capture, pixels: pixels)); OfferToAgent(capture.Id); };
        session.Adjusted += (before, after, pixels) =>
        {
            if (pixels is not null) { AdjustPicture(before.Id, after, pixels); return; }
            History.Delete([before.Id]);
            Ui.Go(() => Present(after));
            OfferToAgent(after.Id);
        };
        session.CopyWanted += id => { Ui.Go(() => { CopyFromBrush(id); return Task.CompletedTask; }); session.End(); };
        session.CodeFound += AddCode;
        session.Failed += message => Toast.Warn(message, 3.4);
        session.Ended += () =>
        {
            lastPlace = session.Place ?? lastPlace;
            overlay?.Leave();
            (brush, overlay) = (null, null);
        };
        Ui.Go(Show);

        async Task Show()
        {
            System.Windows.Media.Imaging.BitmapSource picture;
            try { picture = await Task.Run(async () => BrushOverlay.Source(await frame)); }
            catch (PopException) { return; } // the session says so
            if (session.Phase == BrushPhase.Ended) return;
            overlay = new(session, screen, picture, mode == BrushMode.Smart ? Settings.Shortcut(ShortcutAction.SmartBrush)?.ToString() : null);
            overlay.Appear(screen.Location, false);
        }
    }

    /// The user went on with the result, so it is as it should be.
    private void EndAdjusting() { if (brush is { IsAdjusting: true } open) open.End(); }

    private void CopyFromBrush(Guid id)
    {
        if (stack.Find(id)?.ImagePath is { } path)
        {
            Desktop.CopyPicture(CaptureFiles.Read(path));
            Toast.Show(L("Copied image to clipboard", "图片已复制到剪贴板"));
        }
        else if (OpenBar?.Model.Capture is { Text: { } text } capture && capture.Id == id && Copy(text, L("Copied text", "已复制文本"))) CloseBar();
    }

    /// Reads the place of the last stroke once more, for subtitles or a number that changes.
    private async Task RepeatLastRegion()
    {
        if (isReadingAgain || IsBrushing) return;
        if (lastPlace is not { } place)
        {
            Toast.Warn(L("No previous region yet — highlight text with Screen Brush first", "还没有可重复识别的区域，请先用屏幕画笔涂抹一次"), 3.4);
            return;
        }
        var front = AppWindow.Front;
        if (place.Mismatch(Screens.FrameAt(place.Screen.Middle()), front.IsOurs ? null : front.App?.Id, null) is { } reason)
        {
            lastPlace = null;
            Toast.Warn(reason, 3.4);
            return;
        }
        isReadingAgain = true;
        try
        {
            var picture = await Task.Run(() => Floating.LeftOut(() => ScreenPicture.Take(place.Screen)));
            var (capture, error) = await BrushPicture.ReadAgain(picture, place, Settings, History);
            if (error is not null) Toast.Warn(error, 3.4);
            if (capture is not null) await Present(capture);
        }
        catch (PopException e) { Toast.Warn(L($"Screen capture failed: {e.Message}", $"重新截取屏幕失败：{e.Message}"), 3.4); }
        finally { isReadingAgain = false; }
    }
}
