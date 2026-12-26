using System.Drawing;
using PopAllInOne.Tests;
using static Windows.Win32.UI.Input.KeyboardAndMouse.VIRTUAL_KEY;

namespace PopAllInOne.App.Tests;

/// The windows of the app that stay open: the history, the review of a plugin, the settings.
[Collection("app")]
public sealed class WindowTests : IDisposable
{
    private readonly WholeApp app;

    public WindowTests(WholeApp app)
    {
        this.app = app;
        app.Reset();
    }

    public void Dispose() => app.Reset();

    // MARK: The history

    [Fact]
    public void TheHistoryIsSearchedAndPickedFrom()
    {
        var picture = new Pixels(320, 120);
        picture.Data.AsSpan().Fill(0xE0);
        app.On(() =>
        {
            var history = app.It.History;
            history.Clear(true);
            history.Record(new() { Source = CaptureSource.MouseSelection, Text = "The meeting begins at three", AppName = "Notes" });
            history.Record(new() { Source = CaptureSource.MouseSelection, Text = "https://example.com/a/page", AppName = "Edge" });
            history.Record(new() { Source = CaptureSource.BrushLasso, ImagePath = history.SavePicture(picture.EncodePng()), ImageSize = new(320, 120), AppName = "Screen Brush" });
            history.Record(new() { Source = CaptureSource.BrushOcr, Text = "Invoice 2041 was paid\nThank you", AppName = "Mail" });
            history.SetPinned([history.Items.First(i => i.Text?.StartsWith("The") == true).Id], true);
        });
        Mouse.MoveTo(new(500, 300));
        app.On(() => { _ = app.It.Run(ShortcutAction.ShowHistory); });
        var panel = app.Opened<HistoryPanel>();
        Assert.True(app.On(() => panel.Frame).Contains(500, 300));
        WholeApp.Shoot("history", app.On(() => panel.Frame));
        var text = app.TextIn(panel);
        Assert.Contains("Invoice 2041", text);
        Assert.Contains("The meeting begins", text);

        Hand.Type("invoice");
        app.Until(() => !app.TextIn(panel).Contains("The meeting begins"), "the search");
        WholeApp.Shoot("history-search", app.On(() => panel.Frame));
        Hand.Press(KeyModifiers.Control, VK_C);
        Target.Until(() => app.It.Clipboard.Text == "Invoice 2041 was paid\nThank you", "the text on the clipboard");
        Hand.Press(0, VK_ESCAPE); // first the search, then the window
        app.Until(() => app.TextIn(panel).Contains("The meeting begins"), "Esc to clear the search");
        Hand.Press(0, VK_ESCAPE);
        app.Until(() => app.It.OpenHistory is null, "Esc to close the history");
    }

    [Fact]
    public void SeveralItemsAreDeletedOnlyAfterASecondClick()
    {
        app.On(() =>
        {
            app.It.History.Clear(true);
            for (var i = 1; i <= 4; i++) app.It.History.Record(new() { Source = CaptureSource.MouseSelection, Text = $"note number {i}" });
            app.It.ShowHistory();
        });
        var panel = app.Opened<HistoryPanel>();
        app.Until(() => panel.IsActive && panel.IsKeyboardFocusWithin, "history to accept keyboard input");
        Hand.Press(KeyModifiers.Control, VK_A);
        app.Until(() => app.TextIn(panel).Contains("4 selected"), "all four checked rows");
        WholeApp.Shoot("history-batch", app.On(() => panel.Frame));
        Hand.Press(0, VK_DELETE);
        app.Until(() => app.TextIn(panel).Contains("Confirm Delete (4)"), "confirmation for exactly four rows");
        Assert.Equal(4, app.On(() => app.It.History.Items.Count));
        Assert.True(app.On(() => panel.IsActive));
        Hand.Press(0, VK_DELETE);
        app.Until(() => app.It.History.Items.Count == 0, "the items to go");
        WholeApp.Shoot("history-empty", app.On(() => panel.Frame));
    }

    // MARK: Plugins

    private const string Script = "paio 1\nid: count-it\nname: Count It\nversion: 1.0.0\nauthor: Somebody\ndescription: Counts the words.\noption.key: secret \"Key\"\noption.kind: choice \"Kind\" words | letters\noutput: toast\n--- javascript\n`${$.getenv('POP_TEXT').split(' ').length} ${$.getenv('POP_OPTION_KIND')}`\n";

    [Fact]
    public async Task AScriptIsReadBeforeItIsInstalledAndAskedForWhatItNeeds()
    {
        Repository.UsePaio();
        var plugin = await PluginReader.Source(Script, TestContext.Current.CancellationToken);
        Assert.True(plugin.Plugin is not null, plugin.Plugin is null ? plugin.Reason : "");
        app.On(() => app.It.Reviews.Add(plugin.Plugin!, new PluginOrigin.LocalFile("count-it.paio", true)));
        var review = app.Framed<PluginReviewWindow>();
        WholeApp.Shoot("plugin-review", app.On(() => WholeApp.FrameOf(review)));
        var text = app.TextIn(review);
        Assert.Contains("POP_TEXT", text); // all of the source
        Assert.Contains("Unverified", text);
        Assert.Contains("JavaScript", text);
        Assert.DoesNotContain("JXA", text);
        Hand.Press(0, VK_RETURN); // a stray Enter installs no code
        Thread.Sleep(300);
        Assert.True(app.IsFramedOpen<PluginReviewWindow>());
        app.Click(review, "Install");
        app.Until(() => app.It.Reviews.Current is null && !app.IsFramedOpen<PluginReviewWindow>(), "the review to finish");
        Assert.True(app.It.Plugins.Find("count-it") is not null, Toast.Last);

        // It cannot run without its key, so it asks for that first.
        app.On(() => { _ = app.It.Replay(new() { Source = CaptureSource.MouseSelection, Text = "one two three" }); });
        var bar = app.Opened<BarWindow>();
        app.On(() => app.It.Perform(app.It.Plugins.Find("count-it")!.ToAction(), bar.Capture, new(), null));
        var options = app.Framed<PluginOptionsWindow>();
        WholeApp.Shoot("plugin-options", app.On(() => WholeApp.FrameOf(options)));
        Assert.False(app.On(() => ((System.Windows.Controls.Button)app.Find(options, "Save")).IsEnabled));
        app.Until(() => options.IsActive && options.IsKeyboardFocusWithin, "the plugin key field to have focus");
        Hand.Type("12345");
        app.Click(options, "Save");
        app.Until(() => Toast.Last == "3 words", "the script to say what it counted");
        Assert.DoesNotContain("12345", File.ReadAllText(Path.Combine(AppPaths.Plugins, "approved.json")));

        // Closing the window is a no.
        app.On(() => app.It.Reviews.Add(plugin.Plugin! with { RawSource = Script + "// more\n" }, new PluginOrigin.Directory()));
        var update = app.Framed<PluginReviewWindow>();
        WholeApp.Shoot("plugin-update", app.On(() => WholeApp.FrameOf(update)));
        app.On(update.Close);
        app.Until(() => app.It.Reviews.Current is null, "the review to end");
        Assert.DoesNotContain("// more", app.It.Plugins.Find("count-it")!.RawSource);
    }

    [Fact]
    public async Task AReplaceScriptCopiesInsteadOfPastingIntoAReadOnlySelection()
    {
        Repository.UsePaio();
        const string upper = "paio 1\nid: upper-ro\nname: Upper RO\nversion: 1.0.0\nauthor: Somebody\ndescription: Uppercases text.\noutput: replace\n--- javascript\n$.getenv('POP_TEXT').toUpperCase()\n";
        var reading = await PluginReader.Source(upper, TestContext.Current.CancellationToken);
        Assert.True(reading.Plugin is not null, reading.Plugin is null ? reading.Reason : "");
        app.On(() => app.It.Reviews.Add(reading.Plugin!, new PluginOrigin.LocalFile("upper-ro.paio", false)));
        var review = app.Framed<PluginReviewWindow>();
        app.Click(review, "Install");
        app.Until(() => app.It.Reviews.Current is null && !app.IsFramedOpen<PluginReviewWindow>(), "install to finish");
        var installed = app.It.Plugins.Find("upper-ro")!;
        try
        {
            var readOnlyCapture = new Capture { Source = CaptureSource.MouseSelection, Text = "hello world", IsEditable = false };
            app.On(() => app.It.Perform(installed.ToAction(), readOnlyCapture, new(), null));
            Target.Until(() => app.It.Clipboard.Text == "HELLO WORLD", "read-only replace plugin output on clipboard");
        }
        finally { await app.It.Plugins.Delete("upper-ro"); }
    }
}
