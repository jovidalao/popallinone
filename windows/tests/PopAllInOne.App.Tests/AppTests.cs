using System.Drawing;
using PopAllInOne.Tests;
using static Windows.Win32.UI.Input.KeyboardAndMouse.VIRTUAL_KEY;
using Brushes = System.Windows.Media.Brushes;
using Point = System.Drawing.Point;
using UIElement = System.Windows.UIElement;

namespace PopAllInOne.App.Tests;

/// What a person does with the app, with the real mouse and the real keys, in front of another app.
[Collection("app")]
public sealed class AppTests : IDisposable
{
    private readonly WholeApp app;
    private Target? target;

    public AppTests(WholeApp app)
    {
        this.app = app;
        app.Reset();
    }

    public void Dispose()
    {
        app.Reset();
        target?.Dispose();
    }

    private Target Other => target ??= new();

    private BarWindow SelectQuickBrown()
    {
        var start = Other.At("editor", 4);
        Mouse.MoveTo(start);
        Target.Until(() => AppWindow.Front.ProcessId == Other.ProcessId && AppWindow.At(start).ProcessId == Other.ProcessId, "the editor to own the selection");
        Mouse.Drag(start, Other.At("editor", 15), rest: 90);
        try { return app.Opened<BarWindow>(); }
        catch
        {
            TestContext.Current.SendDiagnosticMessage($"No bar. In front: {AppWindow.Front.App?.Id}");
            WholeApp.Shoot("no-bar");
            throw;
        }
    }

    private void Says(string answer) => app.Home.Events($$"""{"choices":[{"delta":{"content":{{System.Text.Json.JsonSerializer.Serialize(answer)}}},"finish_reason":"stop"}]}""", "[DONE]");

    // MARK: The bar

    [Fact]
    public void ASelectionBringsTheBarAndItsButtonsWork()
    {
        var bar = SelectQuickBrown();
        var scale = Screens.ScaleAt(Other.At("editor", 4));
        var (frame, line) = (app.On(() => bar.Frame), new Rectangle(Other.At("editor", 4), new((int)(97 * scale), (int)(19 * scale))));
        WholeApp.Shoot("bar");
        Assert.Equal("quick brown", app.On(() => bar.Capture.Text));
        Target.Until(() => app.It.Input.LastExternalApp?.Id == "targetapp.exe", "the foreground hook to remember TargetApp");
        Assert.False(Rectangle.Inflate(frame, -10, -10).IntersectsWith(line), $"the bar at {frame} covers the selection at {line}");
        Assert.True(Math.Abs(frame.Middle().X - line.Middle().X) < 400 * scale && Math.Abs(frame.Middle().Y - line.Middle().Y) < 90 * scale, $"the bar at {frame} is far from {line}");
        Assert.Equal(Other.ProcessId, AppWindow.Front.ProcessId); // the other app keeps the front

        app.Click(bar, "builtin.copy");
        Target.Until(() => app.It.Clipboard.Text == "quick brown", "the text on the clipboard");
        app.Until(() => app.It.OpenBar is null, "the bar to go");
        Assert.Equal(Other.ProcessId, AppWindow.Front.ProcessId);
    }

    [Fact]
    public void TheBarGoesWhenTheUserGoesOn()
    {
        var first = SelectQuickBrown();
        var origin = app.On(() => first.Capture.Origin)!;
        var source = new AppWindow((global::Windows.Win32.Foundation.HWND)origin.Window);
        Assert.Equal(Other.ProcessId, source.ProcessId);
        Assert.False(AppWindow.Front.IsOurs);
        if (!source.IsFront)
        {
            TestContext.Current.SendDiagnosticMessage($"Desktop switched to {AppWindow.Front.App?.Id} before the key");
            source.Activate();
            Target.Until(() => source.IsFront, "the selected editor to take the next key");
        }
        Assert.Same(first, app.On(() => app.It.OpenBar));
        Assert.Equal(Other.ProcessId, AppWindow.Front.ProcessId);
        Hand.Press(0, VK_RIGHT);
        app.Until(() => app.It.OpenBar is null, "the bar to go after a key");
        app.Until(() => !first.IsVisible, "the first bar to finish fading");
        Assert.False(AppWindow.Front.IsOurs);
        if (!source.IsFront) source.Activate(); // the CI desktop sometimes brings the runner console forward
        Target.Until(() => source.IsFront && AppWindow.At(Other.At("editor", 4)).ProcessId == Other.ProcessId, "the editor to own the next drag");
        SelectQuickBrown();
        Mouse.Click(Other.At("editor", 2, 1));
        app.Until(() => app.It.OpenBar is null, "the bar to go after a click");
    }

    [Fact]
    public void TheMenuBehindTheDotsOpensAndRuns()
    {
        var bar = SelectQuickBrown();
        app.Click(bar, "more");
        var menu = app.Opened<Menu>();
        WholeApp.Shoot("menu", Rectangle.Union(app.On(() => menu.Frame), app.On(() => bar.Frame)));
        Hand.Press(0, VK_ESCAPE);
        app.Until(() => !Menu.IsOpen, "the menu to close");
        Assert.NotNull(app.On(() => app.It.OpenBar));
        app.On(() => Theme.Use(AppearancePreset.Dark));
        try
        {
            Mouse.Click(app.PlaceOf(app.Find(bar, "more")).Middle());
            app.Opened<Menu>();
            WholeApp.Shoot("menu-dark", Rectangle.Union(app.On(() => Floating.Showing.OfType<Menu>().First().Frame), app.On(() => bar.Frame)));
        }
        finally { app.On(() => Theme.Use(AppearancePreset.Light)); }
    }

    /// While it fades in, the mouse goes through it, but UI Automation finds it. Its own buttons are no popup of the app to get out of the way of.
    [Fact]
    public async Task TheBarIsNotInItsOwnWay()
    {
        var bar = SelectQuickBrown();
        var (frame, scale, own) = (app.On(() => bar.Frame), app.On(() => bar.Scale), app.PlaceOf(app.Find(bar, "builtin.copy")).Middle());
        app.On(() =>
        {
            var content = (UIElement)bar.Content;
            content.BeginAnimation(UIElement.OpacityProperty, null);
            content.Opacity = 0;
        });
        app.Until(() => !AppWindow.At(own).IsOurs, "the mouse to go through the bar");
        Assert.DoesNotContain(await app.It.Automation.Run(() => app.It.Automation.Buttons([frame], scale, () => true)) ?? [], button => button.Contains(own));
    }

    [Fact]
    public async Task AWindowThatOnlySaysItCameToTheFrontIsNotTheLastApp()
    {
        using var second = new Target();
        var window = AppWindow.Shown().First(w => w.ProcessId == second.ProcessId);
        Other.EnsureFront(Other.At("editor", 4));
        var last = await app.It.Input.Ask(() => { app.It.Input.CameToFront(window); return app.It.Input.LastExternalApp; });
        Assert.Equal(Other.ProcessId, last?.ProcessId);
    }

    [Fact]
    public void TheShortcutBringsABarForTheKeyboard()
    {
        SelectQuickBrown();
        app.Reset();
        app.On(() => { _ = app.It.Run(ShortcutAction.KeyboardSummon); });
        var bar = app.Opened<BarWindow>();
        Assert.Equal("quick brown", app.On(() => bar.Capture.Text));
        WholeApp.Shoot("bar-keyboard", app.On(() => bar.Frame));
        Hand.Type("cop");
        Thread.Sleep(300);
        WholeApp.Shoot("bar-search", app.On(() => bar.Frame));
        Hand.Press(0, VK_RETURN);
        Target.Until(() => app.It.Clipboard.Text == "quick brown", "the text on the clipboard");
        Assert.Equal(Other.ProcessId, AppWindow.Front.ProcessId);
    }

    [Fact]
    public void AShadowIsNotInTheWay()
    {
        var start = Other.At("editor", 0, 1); // creating the source window clicks in it
        app.On(() => app.It.TranslateTyped());
        var panel = app.Opened<TranslationPanel>();
        app.On(() => panel.MoveTo(new(start.X - 100, start.Y - 5))); // the second line of the text is under the upper edge of its shadow
        Assert.True(app.On(() => panel.Frame).Contains(start));
        app.Until(() => panel.IsVisible && Floating.IsAt(panel.Frame.Middle()), "the surface of the panel to be clickable");
        Mouse.MoveTo(start);
        Target.Until(() => AppWindow.At(start).ProcessId == Other.ProcessId, "the shadow to pass input to the editor");
        Assert.False(Floating.IsAt(start));
        Mouse.Drag(start, Other.At("editor", 6, 1));
        var bar = app.Opened<BarWindow>();
        Assert.Equal("Second", app.On(() => bar.Capture.Text));
    }

    // MARK: Panels

    [Fact]
    public void TheTranslationIsShownBesideTheSelection()
    {
        Says("敏捷的棕色");
        app.Click(SelectQuickBrown(), "builtin.translate");
        var panel = app.Opened<TranslationPanel>();
        app.Until(() => app.It.Translation?.Text == "敏捷的棕色", "the translation");
        Thread.Sleep(300);
        WholeApp.Shoot("translation", app.On(() => panel.Frame));
        Assert.Contains("敏捷的棕色", app.TextIn(panel));
        Assert.Contains("quick brown", app.Home.Body);
        Mouse.Click(Other.At("editor", 2, 1));
        app.Until(() => !Floating.Showing.OfType<TranslationPanel>().Any(), "the panel to go");
        app.On(() => app.It.ReopenTranslation());
        Assert.Contains("敏捷的棕色", app.TextIn(app.Opened<TranslationPanel>()));
        Hand.Press(0, VK_ESCAPE);
        app.Until(() => !Floating.Showing.OfType<TranslationPanel>().Any() && app.It.Translation is null, "Esc to end it");
    }

    [Fact]
    public void AnAnswerIsShownAsItWasMeant()
    {
        Says("**Quick brown** is a _phrase_:\n\n1. `quick`: fast\n2. brown: a colour\n\n```js\nconst fox = \"quick\";\n```\n\n| Word | Kind |\n|---|---|\n| quick | adjective |");
        var bar = SelectQuickBrown();
        app.On(() => app.It.Store.Change(s => s.SendsToAIDirectly = true));
        app.Click(bar, "builtin.ask_ai");
        var panel = app.Opened<AnswerPanel>();
        app.Until(() => app.It.Conversation is { IsStreaming: false, Answer.Length: > 0 }, "the answer");
        Thread.Sleep(400);
        WholeApp.Shoot("answer", app.On(() => panel.Frame));
        var text = app.TextIn(panel);
        Assert.Contains("Quick brown is a phrase", text);
        Assert.Contains("const fox", text);
        Assert.DoesNotContain("**", text);
        app.On(() => Theme.Use(AppearancePreset.Dark));
        Thread.Sleep(300);
        WholeApp.Shoot("answer-dark", app.On(() => panel.Frame));
        app.On(() => { Theme.Use(AppearancePreset.Light); app.It.Store.Change(s => s.SendsToAIDirectly = false); });
    }

    [Fact]
    public void AQuestionCanBeTypedAndIsSent()
    {
        Says("Because foxes are fast.");
        SelectQuickBrown();
        app.On(() => { _ = app.It.Run(ShortcutAction.AskQuestion); });
        var panel = app.Opened<QuestionPanel>();
        app.Until(() => panel.IsActive, "the question to have the keyboard");
        foreach (var letter in "WHY") Hand.Press(0, (Windows.Win32.UI.Input.KeyboardAndMouse.VIRTUAL_KEY)letter);
        Thread.Sleep(300);
        WholeApp.Shoot("question", app.On(() => panel.Frame));
        Hand.Press(0, VK_RETURN);
        var answer = app.Opened<AnswerPanel>();
        app.Until(() => app.It.Conversation?.Answer == "Because foxes are fast.", "the answer");
        Assert.Contains("why", app.Home.Body);
        Assert.Contains("quick brown", app.Home.Body);
        Assert.Contains("Because foxes are fast.", app.TextIn(answer));
        Target.Until(() => AppWindow.Front.ProcessId == Other.ProcessId, "the other app to have the keyboard again");
    }

    // MARK: Pictures

    private static Pixels Page()
    {
        var page = new Pixels(480, 260);
        page.Data.AsSpan().Fill(255);
        return page;
    }

    private Capture Show(Pixels picture)
    {
        var path = app.It.History.SavePicture(picture.EncodePng());
        var capture = new Capture { Source = CaptureSource.BrushLasso, ImagePath = path, ImageSize = picture.Bounds.Size, Anchor = new(300, 200, picture.Width, picture.Height), Screen = Screens.FrameAt(new(300, 200)) };
        app.On(() => { _ = app.It.Present(capture, pixels: picture); });
        return capture;
    }

    [Fact]
    public void AScreenshotIsAnnotatedAndTheOriginalIsLockedMeanwhile()
    {
        var picture = app.On(() => Drawings.Draw(480, 260, d =>
        {
            d.DrawRectangle(Brushes.White, null, new(0, 0, 480, 260));
            d.DrawText(new("mail me@example.com", System.Globalization.CultureInfo.InvariantCulture, System.Windows.FlowDirection.LeftToRight, new("Segoe UI"), 24, Brushes.Black, 1), new(40, 30));
        }));
        var capture = Show(picture);
        var card = app.Opened<PictureCard>();
        app.Until(() => card.Found is not null, "the search for private things", 60);
        Thread.Sleep(300);
        WholeApp.Shoot("card", app.On(() => card.Frame));
        Assert.Single(card.Found!);

        app.Click(card, "annotate");
        var editor = app.Opened<Annotator>();
        app.Until(() => app.It.OpenCard is null, "the card to go while its picture is edited");
        Assert.True(app.It.History.IsBeingRedacted(app.It.History.Find(capture.Id)!));
        // While redaction is in progress, no other action may copy, pin, save, or send the unredacted original.
        var lockedVersion = app.It.Clipboard.Version;
        app.On(() => app.It.Store.Change(s => s.SendsToAIDirectly = true));
        try
        {
            app.On(() => app.It.Perform(new ActionItem("builtin.copy_image", "Copy", "copy", ActionCategory.Builtin, PayloadKinds.Image), capture, new(), null));
            app.On(() => app.It.Perform(new ActionItem("builtin.pin_image", "Pin", "pin", ActionCategory.Builtin, PayloadKinds.Image), capture, new(), null));
            app.On(() => app.It.Perform(new ActionItem("builtin.ask_ai", "Ask AI", "sparkles", ActionCategory.Builtin, PayloadKinds.Image), capture, new(), null));
            Assert.Equal(lockedVersion, app.It.Clipboard.Version);
            Assert.Empty(app.On(() => app.It.Pins));
            Assert.False(app.IsOpen<AnswerPanel>());
        }
        finally { app.On(() => app.It.Store.Change(s => s.SendsToAIDirectly = false)); }
        app.Click(editor, "tool.Arrow");
        var paper = app.PlaceOf(app.Find(editor, "paper"));
        Point At(double x, double y) => new((int)(paper.X + paper.Width * x), (int)(paper.Y + paper.Height * y));
        Mouse.Drag(At(0.3, 0.8), At(0.7, 0.6));
        Thread.Sleep(300);
        WholeApp.Shoot("annotator", app.On(() => editor.Frame));

        // Temporarily block the test's own output directory. Even a copy request must leave
        // the original locked if the new file could not be saved.
        var folder = Path.GetDirectoryName(capture.ImagePath!)!;
        Assert.StartsWith(app.Home.Home + Path.DirectorySeparatorChar, folder);
        Directory.Move(folder, folder + ".held");
        try
        {
            File.WriteAllText(folder, "not a directory");
            var version = app.It.Clipboard.Version;
            app.On(() => editor.Finish(copies: true));
            Assert.Equal(version, app.It.Clipboard.Version);
            Assert.Same(editor, app.On(() => app.It.OpenAnnotator));
            Assert.Null(app.On(() => app.It.OpenCard));
            Assert.True(app.It.History.IsBeingRedacted(app.It.History.Find(capture.Id)!));
        }
        finally
        {
            File.Delete(folder);
            Directory.Move(folder + ".held", folder);
        }
        Hand.Press(0, VK_RETURN);
        app.Until(() => app.It.OpenAnnotator is null && app.It.OpenCard is not null, "the card to come back");
        Thread.Sleep(300);
        WholeApp.Shoot("card-annotated", app.On(() => app.It.OpenCard!.Frame));

        var saved = app.It.History.Find(capture.Id)!;
        Assert.NotEqual(capture.ImagePath, saved.ImagePath);
        Assert.False(File.Exists(capture.ImagePath)); // the picture with the address is gone
        var result = Pixels.Decode(CaptureFiles.Read(saved.ImagePath!));
        byte Lightest(Rectangle part) { byte most = 0; for (var y = part.Y; y < part.Bottom; y++) for (var x = part.X; x < part.Right; x++) most = Math.Max(most, result.Row(y)[x * 4 + 1]); return most; }
        Assert.True(Lightest(new(110, 45, 120, 14)) < 60, "the address is not covered");
        Assert.False(app.It.History.IsBeingRedacted(saved));
    }

    [Fact]
    public void ThePictureStaysOnTheDesktopWhenItIsPinned()
    {
        Show(Page());
        var card = app.Opened<PictureCard>();
        app.On(() => card.Picture.Row(100).Fill(0));
        app.Click(card, "Float on Desktop");
        var pin = app.Opened<PinnedPicture>();
        app.Until(() => app.It.OpenCard is null, "the card to go");
        WholeApp.Shoot("pinned", app.On(() => pin.Frame));
        Mouse.Click(new(20, 740));
        Thread.Sleep(300);
        Assert.True(app.IsOpen<PinnedPicture>());
    }

    // MARK: The brush

    [Fact]
    public void TheBrushReadsTheWordsItTouches()
    {
        var line = Other["editor"];
        app.On(() => { _ = app.It.Run(ShortcutAction.SmartBrush); });
        var overlay = app.Opened<BrushOverlay>();
        WholeApp.Shoot("brush-waiting");
        Mouse.MoveTo(Other.At("editor", 4));
        Mouse.Button(Windows.Win32.UI.Input.KeyboardAndMouse.MOUSE_EVENT_FLAGS.MOUSEEVENTF_LEFTDOWN);
        for (var i = 4; i <= 14; i++) { Mouse.MoveTo(Other.At("editor", i)); Thread.Sleep(40); }
        app.Until(() => app.It.Brush!.Marks.Count > 0, "the words under the pen to be marked", 60);
        Thread.Sleep(300);
        WholeApp.Shoot("brush-drawing");
        Mouse.Button(Windows.Win32.UI.Input.KeyboardAndMouse.MOUSE_EVENT_FLAGS.MOUSEEVENTF_LEFTUP);
        var bar = app.Opened<BarWindow>();
        Thread.Sleep(400);
        WholeApp.Shoot("brush-text");
        Assert.Equal("quick brown", app.On(() => bar.Capture.Text));
        Assert.True(app.It.IsBrushing);
        Hand.Press(0, VK_ESCAPE);
        app.Until(() => !app.It.IsBrushing, "the brush to end");
        Assert.NotNull(app.On(() => app.It.OpenBar));
        Assert.Equal(Other.ProcessId, AppWindow.Front.ProcessId);
        Assert.True(line.Width > 0);
    }

    [Fact]
    public async Task AnAgentGetsNothingUntilTheUserHasSelectedAndSent()
    {
        _ = Other;
        try
        {
            app.On(() => app.It.Store.Change(s => { s.AgentAccessEnabled = true; s.AgentCapabilities = [AgentCapability.RequestCapture.Raw()]; }));
            var pending = ((IAgentHost)app.It).Capture("local test", "Select the example", BrushMode.Screenshot, TimeSpan.FromSeconds(45));
            var request = app.Opened<AgentCapture>();
            Assert.False(app.It.IsBrushing);
            app.Click(request, "Select Area");
            app.Opened<BrushOverlay>();
            var middle = Other["editor"].Middle();
            Mouse.Drag(new(middle.X - 90, middle.Y - 50), new(middle.X + 90, middle.Y + 50));
            var card = app.Opened<PictureCard>();
            app.Until(() => request.IsVisible && request.Offered == card.Capture.Id, "a capture to review");
            Assert.False(pending.IsCompleted);
            WholeApp.Shoot("agent-capture");
            var id = app.On(() => card.Capture.Id);
            app.Click(request, "Send");
            Assert.Equal(id, (await pending.WaitAsync(TimeSpan.FromSeconds(5), TestContext.Current.CancellationToken)).Id);
            app.Until(() => !app.It.IsBrushing, "the requested brush to close");
        }
        finally { app.On(() => app.It.Store.Change(s => { s.AgentAccessEnabled = false; s.AgentCapabilities = new Settings().AgentCapabilities; })); }
    }

    [Fact]
    public void ALoopTakesAPictureThatCanStillBeMoved()
    {
        var card = DrawALoop();
        WholeApp.Shoot("brush-picture");
        var id = app.On(() => card.Capture.Id);
        var before = app.On(() => card.Capture.ImagePath);
        Hand.Press(0, VK_RIGHT);
        app.Until(() => app.It.OpenCard!.Capture is { } now && now.Id == id && now.ImagePath != before, "the picture to follow the frame");
        Hand.Press(KeyModifiers.Control, VK_C);
        app.Until(() => !app.It.IsBrushing, "the copy to end the brush");
        Assert.Contains(app.It.Clipboard.Take()!.Formats, f => f.Format == Windows.Win32.PInvoke.RegisterClipboardFormat("PNG"));
        Assert.Single(app.It.History.Items, i => i.Id == id);
    }

    /// Windows joins the moves of the mouse that the app is too busy for into one.
    [Fact]
    public void ALoopKeepsItsShapeWhenTheAppIsBusy() => DrawALoop(busy: 600);

    /// `busy`: for so many milliseconds the app does not look at the mouse, which is longer than the loop takes.
    private PictureCard DrawALoop(int busy = 0)
    {
        _ = Other;
        app.On(() => { _ = app.It.Run(ShortcutAction.ForceScreenshot); });
        app.Opened<BrushOverlay>();
        var middle = Other["editor"].Middle();
        Mouse.MoveTo(new(middle.X + 100, middle.Y));
        if (busy > 0) app.Keep(busy);
        Mouse.Button(Windows.Win32.UI.Input.KeyboardAndMouse.MOUSE_EVENT_FLAGS.MOUSEEVENTF_LEFTDOWN);
        for (var i = 1; i <= 24; i++) Mouse.MoveTo(new(middle.X + (int)(100 * Math.Cos(i * Math.PI / 12)), middle.Y + (int)(60 * Math.Sin(i * Math.PI / 12))));
        if (busy == 0) WholeApp.Shoot("brush-loop");
        Mouse.Button(Windows.Win32.UI.Input.KeyboardAndMouse.MOUSE_EVENT_FLAGS.MOUSEEVENTF_LEFTUP);
        var card = app.Opened<PictureCard>();
        Thread.Sleep(400);
        var size = app.On(() => card.Picture.Bounds.Size);
        Assert.InRange(size.Width, 195, 215);
        Assert.InRange(size.Height, 115, 135);
        return card;
    }
}

/// What the Core leaves to Windows.
public class PlatformTests
{
    private static readonly Lazy<bool> Connected = new(() => { Platform.Connect(new(new InputThread())); return true; });
    public PlatformTests() => Assert.True(Connected.Value);

    [Fact]
    public void ATransparentPictureIsReducedOnWhiteOnlyWhenNecessary()
    {
        var png = new Pixels(800, 400).EncodePng();
        var original = AiImage.ForUpload(png, null);
        Assert.Same(png, original.Data);
        Assert.Equal("image/png", original.Type);
        var small = AiImage.ForUpload(png, 200);
        Assert.Equal("image/jpeg", small.Type);
        var picture = Pixels.Decode(small.Data);
        Assert.Equal(new Size(200, 100), picture.Bounds.Size);
        Assert.All(picture.Data.Take(4), b => Assert.True(b >= 250));
    }

    [Fact]
    public void WindowsKnowsWordsAndBothKindsOfChinese()
    {
        Assert.Equal("漢語與電腦", TextTransformations.ConvertChinese("汉语与电脑", true));
        Assert.Equal("汉语与电脑", TextTransformations.ConvertChinese("漢語與電腦", false));
        TestContext.Current.SendDiagnosticMessage("languages: " + string.Join(", ", PreferredLanguages()));
        Assert.True(Spelling.IsWord("receive"));
        Assert.False(Spelling.IsWord("recieve"));
        Assert.Contains("receive", Spelling.Suggest("recieve"));
        Assert.Equal(["receive"], Spelling.Guesses("recieve")!.Take(1));
    }

    [Fact]
    public void PicturesAreReadAndWrittenAndRubbishIsRefused()
    {
        var picture = new Pixels(40, 30);
        picture.Data.AsSpan().Fill(255);
        picture.Row(10)[4 * 4 + 2] = 10;
        var back = Pixels.Decode(picture.EncodePng());
        Assert.Equal(picture.Data, back.Data);
        Assert.Equal((40, 30), (Pixels.Decode(Pixels.ToJpeg(picture, 80)) is var jpeg ? jpeg.Width : 0, jpeg.Height));
        Assert.Throws<PopException>(() => Pixels.Decode([1, 2, 3, 4]));
        Assert.Throws<PopException>(() => Pixels.Decode([]));
        Assert.Throws<PopException>(() => Pixels.Decode(picture.EncodePng()[..40]));
    }

    [Fact]
    public async Task LookingForFacesLooks()
    {
        var picture = new Pixels(400, 300);
        picture.Data.AsSpan().Fill(200);
        Assert.Empty(await Sight.FindFaces(picture, TestContext.Current.CancellationToken));
    }

    [Fact]
    public void TheStartMenuIsRead() => Assert.NotEmpty(DesktopAiApp.StartMenu());
}
