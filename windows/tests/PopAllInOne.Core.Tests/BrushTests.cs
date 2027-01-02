using System.Drawing;
using System.Net;

namespace PopAllInOne.Tests;

/// The brush from the first touch to its result, on a page instead of the screen and without a window.
public sealed class BrushTests : IDisposable
{
    private readonly Sandbox home = new();
    private readonly History history = new();
    private readonly List<(Capture Capture, Pixels? Picture)> taken = [];
    private readonly List<(Capture Before, Capture After)> changed = [];
    private readonly List<string> failures = [];
    private readonly List<Guid> copied = [];
    private bool isEnded;
    private readonly Func<Pixels, IReadOnlyList<FoundCode>> codes = Sight.FindCodes;

    public BrushTests() { TestPng.Use(); Sight.FindCodes = _ => []; }
    public void Dispose() { Sight.FindCodes = codes; history.Dispose(); home.Dispose(); }

    private static Pixels Page(string name = "small@1") => TestPng.ReadFile(Path.Combine(PluginTests.Root(), "windows", "tests", "PopAllInOne.Core.Tests", "Pages", name + ".png"));

    private BrushSession Start(BrushMode mode = BrushMode.Smart, Task<Pixels>? frame = null, params Box[] windows)
    {
        var session = new BrushSession(mode, new(1000, 50, 900, 330), 1, frame ?? Task.FromResult(Page()), windows, ("notepad.exe", "Notepad"), home.Settings, history);
        session.Captured += (capture, picture) => taken.Add((capture, picture));
        session.Adjusted += (before, after, _) => changed.Add((before, after));
        session.Failed += failures.Add;
        session.CopyWanted += copied.Add;
        session.Ended += () => isEnded = true;
        return session;
    }

    private static void Draw(BrushSession session, params Spot[] way)
    {
        session.Down(way[0]);
        foreach (var p in Strokes.Dense(way, 4)[1..]) session.Move(p);
        session.Up(way[^1]);
    }

    private static Spot[] Loop(double x, double y, double rx, double ry) => [.. Enumerable.Range(0, 41).Select(i => i / 40.0 * 2.05 * Math.PI).Select(a => new Spot(x + Math.Cos(a) * rx, y + Math.Sin(a) * ry))];
    private string Last => changed.Count > 0 ? changed[^1].After.Text ?? "<picture>" : taken[^1].Capture.Text ?? "<picture>";

    /// Under the line, not through it, and a bit late: the words above the pen are marked before it is lifted. Then the ends move by hand.
    [Fact]
    public void WordsAreMarkedWhileDrawingAndTheEndsMoveByCharacter() => Pump.Run(async () =>
    {
        using var session = Start();
        session.Down(new(222, 186));
        for (var x = 224.0; x < 290; x += 3) session.Move(new(x, 186 + Math.Sin(x / 12)));
        await Pump.Until(() => session.Marks.Count > 0, "marked while drawing");
        session.Move(new(290, 186));
        var marks = session.Marks;
        var mark = Assert.Single(marks);
        Assert.Equal(216, mark.X, 4.0); // the comma before it has an empty half
        Assert.Equal(294, mark.Right, 4.0);
        Assert.Empty(taken);
        Assert.False(session.IsLoop);

        session.Up(new(290, 186));
        await Pump.Until(() => taken.Count == 1, "read");
        Assert.Equal("软件应该明白", Last);
        Assert.Equal(marks, session.Marks); // what was marked is what is taken
        var first = taken[0].Capture;
        Assert.Equal((CaptureSource.BrushOcr, "notepad.exe", new Rectangle(1000, 50, 900, 330)), (first.Source, first.AppId, first.Screen));
        Assert.InRange(first.Anchor.X, 1212, 1218); // on the desktop, not on this screen
        Assert.True(first.Anchor.Bottom >= 50 + 186);
        Assert.True(File.Exists(first.FallbackImagePath));

        // The end two characters further, then one line down.
        Assert.Equal(false, session.HandleAt(new(296, 178))?.IsStart);
        Assert.Equal(true, session.HandleAt(new(214, 170))?.IsStart);
        Assert.Null(session.HandleAt(new(250, 178)));
        session.Move(new(294, 178));
        Assert.Equal(BrushCursor.Open, session.Cursor);
        Draw(session, new(294, 178), new(320, 178));
        await Pump.Until(() => changed.Count == 1, "longer");
        Assert.Equal("软件应该明白你想", Last);
        Assert.Equal(first, changed[0].Before);
        Draw(session, new(320, 178), new(99, 204));
        await Pump.Until(() => changed.Count == 2, "onto the next line");
        Assert.Equal("软件应该明白你想要的是哪几个字。\n很多人", Last);
        Assert.True(session.Place!.IsExact);

        // A new stroke replaces it, and one next to all text keeps it.
        Draw(session, new(217, 126), new(237, 126));
        await Pump.Until(() => changed.Count == 3, "replaced");
        Assert.Equal("公园", Last);
        Draw(session, new(700, 60), new(800, 62));
        await Pump.Until(() => failures.Count == 1, "nothing there");
        Assert.Equal((3, BrushPhase.Text), (changed.Count, session.Phase));
        Assert.Single(session.Marks);

        session.Copy();
        await Pump.Until(() => copied.Count == 1, "copy");
        Assert.Equal(changed[^1].After.Id, copied[0]);
        Assert.False(isEnded);
        session.Leave();
        await Pump.Until(() => isEnded, "left");
    });

    /// A busy app hears of the mouse once in a while. Where it was meanwhile makes the line what it is, and that counts at once.
    [Fact]
    public void TheWayBetweenTwoEventsBelongsToTheLine() => Pump.Run(async () =>
    {
        using var session = Start();
        var loop = Loop(300, 150, 120, 80);
        session.Move(loop[0], loop); // nothing is being drawn yet
        session.Down(loop[0]);
        session.Move(loop[30], loop[..31]);
        Assert.Equal(loop[..31], session.Points);
        session.Move(loop[35], loop[31..36]);
        Assert.Equal(loop[..36], session.Points);
        session.Up(loop[^1], loop[36..]);
        Assert.True(session.IsLoop);
        await Pump.Until(() => taken.Count == 1, "picture");
        Assert.InRange(taken[0].Picture!.Width, 243, 247);
        Assert.InRange(taken[0].Picture!.Height, 163, 167);
    });

    /// The place of the event itself is the last one of its way. The words must be looked for all the same.
    [Fact]
    public void ALineThatComesInOnePieceIsLookedAtAtOnce() => Pump.Run(() =>
    {
        using var session = Start();
        var loop = Loop(300, 150, 120, 80);
        var changes = 0;
        session.Changed += () => changes++;
        session.Down(loop[0]);
        changes = 0;
        session.Move(loop[^1], loop);
        Assert.Equal((true, 1), (session.IsLoop, changes));
        session.Move(loop[^1], [loop[^1]]); // and one that goes nowhere is not
        Assert.Equal(1, changes);
        return Task.CompletedTask;
    });

    [Fact]
    public void ALoopBecomesAPictureWhoseFrameCanStillChange() => Pump.Run(async () =>
    {
        using var session = Start();
        Draw(session, Loop(300, 150, 120, 80));
        Assert.True(session.IsLoop);
        await Pump.Until(() => taken.Count == 1, "picture");
        var (capture, picture) = taken[0];
        Assert.Equal((CaptureSource.BrushLasso, PayloadKind.Image, BrushPhase.Picture), (capture.Source, capture.Kind, session.Phase));
        Assert.InRange(picture!.Width, 243, 247);
        Assert.Equal(new Size(picture.Width, picture.Height), Pixels.SizeOfPng(CaptureFiles.Read(capture.ImagePath!)));
        var box = session.Selection!.Value;

        // A corner, then the whole frame, then the arrow keys.
        session.Move(new(box.Right, box.Bottom));
        Assert.Equal(BrushCursor.Corner, session.Cursor);
        Draw(session, new(box.Right, box.Bottom), new(box.Right - 100, box.Bottom - 40));
        await Pump.Until(() => changed.Count == 1, "smaller");
        Assert.Equal(box.Width - 100, session.Selection!.Value.Width, 0.01);
        Assert.InRange(changed[0].After.ImageSize!.Value.Width, picture.Width - 102, picture.Width - 98);
        session.Nudge(-10, 0);
        session.Nudge(-1, 0);
        await Pump.Until(() => changed.Count == 2, "moved once after two keys");
        Assert.Equal(box.X - 11, session.Selection.Value.X, 0.01);
        // So small that no picture would come of it: it stops there.
        var now = session.Selection.Value;
        session.Down(new(now.Right, now.MidY));
        session.Move(new(now.X + 5, now.MidY));
        Assert.Equal(now, session.Selection);
        session.Up(new(now.X + 5, now.MidY));

        // A click beside it leaves, and a key that has not rested yet still counts.
        session.Nudge(0, 1);
        session.Down(new(850, 300));
        await Pump.Until(() => isEnded, "left");
        Assert.Equal(3, changed.Count);
        Assert.Empty(failures);
    });

    [Fact]
    public void SpaceTakesAWindowAndTheWholeScreenIsOneClick() => Pump.Run(async () =>
    {
        Box front = new(100, 50, 300, 200), back = new(0, 0, 900, 330);
        using (var session = Start(windows: [front, back]))
        {
            session.PickWindow(new(150, 100));
            Assert.Equal(front, session.Window);
            session.Move(new(600, 100));
            Assert.Equal(back, session.Window);
            session.PickWindow(new(600, 100));
            Assert.Null(session.Window);
            session.PickWindow(new(150, 100));
            session.Down(new(150, 100));
            session.Up(new(150, 100));
            await Pump.Until(() => taken.Count == 1, "window");
            Assert.Equal(new Size(300, 200), taken[0].Capture.ImageSize);
            Assert.Equal(new Rectangle(1100, 100, 300, 200), taken[0].Capture.Anchor);
            session.PickWindow(new(150, 100)); // too late
            Assert.False(session.IsPickingWindow);
        }
        using var whole = Start(BrushMode.Screenshot);
        whole.TakeScreen();
        await Pump.Until(() => taken.Count == 2, "screen");
        Assert.Equal(new Size(900, 330), taken[1].Capture.ImageSize);
    });

    /// A line in screenshot mode is a picture, and a loop in text mode is text.
    [Fact]
    public void TheModeDecidesWhatAStrokeIs() => Pump.Run(async () =>
    {
        using (var session = Start(BrushMode.Screenshot)) { Draw(session, new(60, 178), new(300, 200)); await Pump.Until(() => taken.Count == 1, "picture"); }
        Assert.Equal(PayloadKind.Image, taken[0].Capture.Kind);
        using (var session = Start(BrushMode.Text)) { Draw(session, Loop(227, 126, 17, 13)); await Pump.Until(() => taken.Count == 2, "text"); }
        Assert.Equal("公园", taken[1].Capture.Text);
    });

    [Fact]
    public void AClickOrEscapeLeavesNothingBehind() => Pump.Run(async () =>
    {
        using (var session = Start()) { session.Down(new(100, 100)); session.Up(new(101, 100)); }
        Assert.True(isEnded);
        isEnded = false;
        using (var session = Start())
        {
            Draw(session, new(217, 126), new(237, 126));
            Assert.Equal(BrushPhase.Reading, session.Phase);
            session.Down(new(300, 126)); // while it is read, another press does nothing
            Assert.Equal(BrushPhase.Reading, session.Phase);
            session.End();
        }
        Assert.True(isEnded);
        isEnded = false;
        // The picture is being saved when it turns out that nobody wants it. The look for codes waits for the file, so that it is there before it has to go.
        string[] Files() => Directory.Exists(AppPaths.Captures) ? Directory.GetFiles(AppPaths.Captures) : [];
        var saved = new TaskCompletionSource();
        Sight.FindCodes = _ => { SpinWait.SpinUntil(() => Files().Length > 0, 15_000); saved.TrySetResult(); return []; };
        using (var session = Start()) { Draw(session, Loop(300, 150, 120, 80)); session.End(); await saved.Task; }
        await Pump.Until(() => Files().Length == 0, "the picture to be deleted");
        Assert.Empty(taken);
        Assert.Empty(failures);
    });

    [Fact]
    public void WithoutAPictureOfTheScreenItSaysSoAndEnds() => Pump.Run(async () =>
    {
        using var session = Start(frame: Task.FromException<Pixels>(new InvalidOperationException("no screen")));
        await Pump.Until(() => isEnded, "ended");
        Assert.Single(failures);
        isEnded = false;
        // It fails after the pen went down.
        var late = new TaskCompletionSource<Pixels>();
        using var second = Start(frame: late.Task);
        Draw(second, new(217, 126), new(237, 126));
        late.SetException(new InvalidOperationException("no screen"));
        await Pump.Until(() => isEnded, "ended");
        Assert.Equal(2, failures.Count);
        Assert.Empty(taken);
    });

    /// Nothing to read under the stroke: its surroundings become a picture, never the whole screen.
    [Fact]
    public void AStrokeOverAPictureTakesThePicture() => Pump.Run(async () =>
    {
        Sight.FindCodes = _ => [new("https://example.com", new(0, 0, 1, 1), true)];
        using var session = Start();
        Draw(session, new(600, 60), new(700, 62));
        await Pump.Until(() => taken.Count == 1, "picture");
        var capture = taken[0].Capture;
        Assert.Equal((PayloadKind.Image, "https://example.com"), (capture.Kind, capture.QrCode));
        Assert.InRange(capture.ImageSize!.Value.Width, 240, 250);
        Assert.InRange(capture.ImageSize.Value.Height, 132, 148);
        Assert.True(isEnded);
    });

    [Fact]
    public void AnotherServiceSeesOnlyThePickedText() => Pump.Run(async () =>
    {
        home.Settings.OcrProviders = [.. home.Settings.OcrProviders, new() { Id = "ocr.mine", Name = "Mine", Kind = OcrKind.CustomHTTP, EndpointURL = "https://ocr.example/read", BodyTemplate = """{"image":"{{image_base64}}"}""", ResponseJSONPath = "text" }];
        home.Settings.ActiveOCRProviderID = "ocr.mine";
        home.Reply("""{"text":"from the service"}""");
        using (var session = Start())
        {
            Draw(session, new(218, 178), new(292, 178));
            await Pump.Until(() => taken.Count == 1, "read");
            Assert.Equal("from the service", Last);
            var sent = TestPng.Read(Convert.FromBase64String(Json.TryParse(home.Body)!["image"]!.GetValue<string>()));
            Assert.InRange(sent.Width, 74, 84);
            Assert.InRange(sent.Height, 12, 22);
        }
        home.Reply("busy", HttpStatusCode.ServiceUnavailable);
        using (var session = Start())
        {
            Draw(session, new(218, 178), new(292, 178));
            await Pump.Until(() => taken.Count == 2, "picture instead");
        }
        Assert.Contains("Mine", Assert.Single(failures));
        Assert.Equal(PayloadKind.Image, taken[1].Capture.Kind);
    });

    [Fact]
    public async Task TheCutOutHidesTheOtherLines()
    {
        var page = Page();
        var rows = await BrushPicture.Rows(page, new(0, 0, 900, 330));
        var pick = StrokeText.Between(rows, new(5, 20), new(6, 5));
        Assert.Equal("只是测试和发布。\n如果你在屏", pick.Text);
        Assert.Equal(["只是测试和发布。", "如果你在屏"], (await TextScanner.Shared.Read(BrushPicture.CutOut(page, pick.Boxes)!)).Select(l => l.Text));
        Assert.Null(BrushPicture.CutOut(page, []));
    }

    [Fact]
    public async Task ThePlaceOfTheLastTextCanBeReadAgain()
    {
        Rectangle screen = new(0, 0, 900, 330);
        BrushPlace place = new(screen, [new(218, 178), new(292, 178)], 1, new(216, 170, 78, 16), false, "notepad.exe", "Notepad");
        var (capture, error) = await BrushPicture.ReadAgain(Page(), place, home.Settings, history);
        Assert.Null(error);
        Assert.Equal(("软件应该明白", place.Marked), (capture!.Text, capture.Anchor));
        // Outside of the picture there is no result, and certainly not all of it.
        (capture, error) = await BrushPicture.ReadAgain(Page(), place with { Stroke = [new(5000, 5000), new(5200, 5000)] }, home.Settings, history);
        Assert.Null(capture);
        Assert.NotNull(error);

        Assert.Null(place.Mismatch(screen, "notepad.exe", "PopAllInOne.exe"));
        Assert.Null(place.Mismatch(screen, "PopAllInOne.exe", "PopAllInOne.exe"));
        Assert.NotNull(place.Mismatch(null, "notepad.exe", null));
        Assert.NotNull(place.Mismatch(new(900, 0, 900, 330), "notepad.exe", null));
        Assert.NotNull(place.Mismatch(new(0, 0, 1800, 660), "notepad.exe", null));
        Assert.NotNull(place.Mismatch(screen, "chrome.exe", null));
    }

    [Fact]
    public void AFrameIsMovedByItsEdges()
    {
        Box box = new(100, 100, 200, 100), bounds = new(0, 0, 1000, 800);
        Assert.Null(Grip.At(new(50, 50), box, 8));
        Assert.True(Grip.At(new(200, 150), box, 8)!.Value.IsMove);
        Assert.Equal(new Grip(false, true, false, true), Grip.At(new(300, 200), box, 8));
        Assert.Equal(new Grip(true, false, false, false), Grip.At(new(97, 150), box, 8));
        var right = new Grip(false, true, false, false);
        Assert.Equal(new Box(100, 100, 250, 100), right.Drag(box, 50, 0, bounds));
        Assert.Equal(new Box(50, 100, 50, 100), right.Drag(box, -250, 0, bounds)); // past the other edge
        Assert.Equal(new Box(0, 700, 200, 100), default(Grip).Drag(box, -500, 2000, bounds));
    }
}

public class BrushMotionTests
{
    private static Box At(double x, double y, double width, double height = 20) => new(x, y, width, height);

    [Fact]
    public void MarksGrowAlongTheLine()
    {
        Box line = At(100, 100, 80), longer = At(100, 100, 200), next = At(40, 130, 90), before = At(60, 70, 300);
        static IReadOnlyList<Box> Glide(IReadOnlyList<Box> shown, IReadOnlyList<Box> goal) => BrushMotion.Glide(shown, goal, 0.5);
        Assert.Equal([line], Glide([], [line])); // the first one fades in where it is
        Assert.Equal([At(100, 100, 140)], Glide([line], [longer]));
        Assert.Equal(At(40, 130, 45), Glide([line], [line, next])[1]); // the next line from its start
        Assert.Equal(At(210, 70, 150), Glide([line], [before, line])[0]); // the line before from its end
        IReadOnlyList<Box> shown = [line];
        for (var i = 0; i < 20; i++) shown = Glide(shown, [longer, next]);
        Assert.Equal([longer, next], shown); // and it arrives

        // Labels with gaps between them are several marks on one line. Each has to follow its own.
        Box label = At(240, 101, 50, 18), last = At(330, 100, 90);
        Assert.Equal(At(240, 101, 25, 18), Glide([line], [line, label])[1]);
        Assert.Equal([At(140, 100, 40), label], Glide([label], [line, label])); // drawn from right to left
        foreach (var goal in new[] { [line, label, last, next], [label, last], [longer], new[] { before, line, last } })
        {
            for (var i = 0; i < 20; i++) shown = Glide(shown, goal);
            Assert.Equal(goal, shown);
        }
    }

    [Fact]
    public async Task TheScreenGetsDarkAroundWhatCountsAndRestsThen()
    {
        using var home = new Sandbox();
        using var history = new History(home.Home);
        using var session = new BrushSession(BrushMode.Screenshot, new(0, 0, 400, 300), 1, Task.FromResult(new Pixels(400, 300)), [At(20, 20, 200, 200)], (null, null), home.Settings, history);
        var motion = new BrushMotion();
        Assert.False(motion.Step(session, 0.016)); // nothing moves while it waits, so nothing is drawn again and again
        session.PickWindow(new(30, 30));
        Assert.True(motion.Step(session, 0.016));
        Assert.InRange(motion.Dim, 0.01, 0.29);
        for (var i = 0; i < 60; i++) motion.Step(session, 0.016);
        Assert.Equal((0.3, At(20, 20, 200, 200)), (motion.Dim, motion.Window));
        Assert.False(motion.Step(session, 0.016));
        session.PickWindow(new(30, 30));
        motion.StartLine();
        session.Down(new(50, 50));
        session.Move(new(90, 50));
        motion.Step(session, 0.016);
        Assert.Null(motion.Window);
        Assert.InRange(motion.Thin, 0.1, 0.9);
        await Task.CompletedTask;
    }
}
