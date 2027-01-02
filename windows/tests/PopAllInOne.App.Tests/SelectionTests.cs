using System.Drawing;
using System.Text;
using Windows.Win32;
using static Windows.Win32.UI.Input.KeyboardAndMouse.VIRTUAL_KEY;

namespace PopAllInOne.App.Tests;

public sealed class SelectionTests : IDisposable
{
    private readonly Stage stage = new();
    private readonly Target target = new();

    public void Dispose() { target.Dispose(); stage.Dispose(); }

    private static readonly byte[] Own = [1, 2, 3, 4, 5];
    private static readonly uint OwnFormat = PInvoke.RegisterClipboardFormat("PopAllInOne test");

    private void PutSomethingOnTheClipboard() => stage.Clipboard.Restore(new([(13, Encoding.Unicode.GetBytes("mine\0")), (PInvoke.RegisterClipboardFormat("HTML Format"), ClipboardStore.HtmlFormat("<b>mine</b>")), (OwnFormat, Own)]));

    private void ItIsStillThere()
    {
        Target.Until(() => stage.Clipboard.Text == "mine", "the old clipboard to come back");
        Assert.Equal(Own, stage.Clipboard.Take()!.Formats.Single(f => f.Format == OwnFormat).Data.Take(Own.Length));
        Assert.True(stage.Clipboard.HasFormatting);
    }

    [Fact]
    public async Task ADragInATextBoxIsReadAndReplacedInPlace()
    {
        PutSomethingOnTheClipboard();
        var version = stage.Clipboard.Version;
        target.EnsureFront(target.At("editor", 4));
        var capture = await stage.Select(() => Mouse.Drag(target.At("editor", 4), target.At("editor", 15), rest: 60));
        Assert.Equal("quick brown", capture?.Text);
        Assert.Equal(("targetapp.exe", "TargetApp", true, CaptureSource.MouseSelection), (capture!.AppId, capture.AppName, capture.IsEditable, capture.Source));
        Assert.True(target["editor"].Contains(capture.Anchor.Middle()), $"{capture.Anchor} in {target["editor"]}");
        Assert.Equal(version, stage.Clipboard.Version); // it was not needed

        Assert.Null(await stage.Writer.Replace(capture, "slow\nred", false));
        ItIsStillThere();
        Keys.Press(KeyModifiers.Control, VK_A);
        Thread.Sleep(100);
        Assert.Equal("The slow\nred fox jumps over the lazy dog.\nSecond line of the text.", (await stage.Reader.Read(null, stage.Settings)).Capture?.Text);
    }

    [Fact]
    public async Task AnotherSelectionIsNeverOverwritten()
    {
        target.EnsureFront(target.At("editor", 4));
        var capture = await stage.Select(() => Mouse.Drag(target.At("editor", 4), target.At("editor", 15), rest: 60));
        Assert.NotNull(capture);
        Keys.Press(KeyModifiers.Shift, VK_RIGHT);
        Thread.Sleep(100);
        Assert.NotNull(await stage.Writer.Replace(capture, "slow red", false));
        Assert.Equal("slow red", stage.Clipboard.Text);
        Assert.NotNull(await stage.Writer.Delete(capture));

        // The same words at another place are not the same selection either.
        Keys.Press(0, VK_LEFT);
        Keys.Press(0, VK_HOME);
        Assert.NotNull(await stage.Writer.Replace(capture, "slow red", false));
        Keys.Press(KeyModifiers.Control, VK_A);
        Thread.Sleep(100);
        Assert.StartsWith("The quick brown fox", (await stage.Reader.Read(null, stage.Settings)).Capture?.Text);
        target.Close();
        Assert.Contains("closed", await Check.English(() => stage.Writer.Replace(capture, "slow red", false)));
    }

    [Fact]
    public async Task CutDeletesOnlyWhatWasSelected()
    {
        target.EnsureFront(target.At("editor", 4));
        var capture = await stage.Select(() => Mouse.Drag(target.At("editor", 4), target.At("editor", 10), rest: 60));
        Assert.Equal("quick ", capture?.Text);
        Assert.Null(await stage.Writer.Delete(capture!));
        Thread.Sleep(100);
        Keys.Press(KeyModifiers.Control, VK_A);
        Thread.Sleep(100);
        Assert.StartsWith("The brown fox", (await stage.Reader.Read(null, stage.Settings)).Capture?.Text);
    }

    [Fact]
    public async Task ClicksAndShiftSelectToo()
    {
        Assert.Equal("quick", (await stage.Select(() => Mouse.Click(target.At("editor", 6), 2)))?.Text?.Trim());
        Thread.Sleep(600);
        Mouse.Click(target.At("editor", 0));
        Thread.Sleep(600);
        var shifted = await stage.Select(() =>
        {
            Hold(VK_SHIFT, true);
            Mouse.Click(target.At("editor", 9));
            Hold(VK_SHIFT, false);
        });
        Assert.Equal("The quick", shifted?.Text);
        var readOnly = await stage.Select(() => Mouse.Drag(target.At("readonly", 0), target.At("readonly", 6)));
        Assert.Equal(("Nobody", false), (readOnly?.Text, readOnly?.IsEditable));
    }

    [Fact]
    public async Task AnAppThatSaysNothingIsAskedForACopy()
    {
        PutSomethingOnTheClipboard();
        var silent = target["silent"];
        var capture = await stage.Select(() => Mouse.Drag(new(silent.X + 20, silent.Y + 20), new(silent.X + 200, silent.Y + 20)));
        Assert.Equal(("text of a silent app", false), (capture?.Text, capture?.IsEditable));
        ItIsStillThere();
        Assert.False(stage.Clipboard.IsConcealed); // the marks for the clipboard history are our own

        // Not where the user does not want it.
        stage.Settings.GlobalAllowSimulatedCopy = false;
        Assert.Null(await stage.Select(() => Mouse.Drag(new(silent.X + 20, silent.Y + 20), new(silent.X + 200, silent.Y + 20))));
    }

    [Fact]
    public async Task ACopyThatComesTooLateIsTakenBack()
    {
        PutSomethingOnTheClipboard();
        var late = target["late"];
        Assert.Null(await stage.Select(() => Mouse.Drag(new(late.X + 20, late.Y + 20), new(late.X + 200, late.Y + 20))));
        await Task.Delay(1300, TestContext.Current.CancellationToken);
        ItIsStillThere();

        // The app has come through it.
        var silent = target["silent"];
        Assert.Equal("text of a silent app", (await stage.Select(() => Mouse.Drag(new(silent.X + 20, silent.Y + 20), new(silent.X + 200, silent.Y + 20))))?.Text);
    }

    [Fact]
    public async Task PasswordsButtonsAndDraggedFilesAreLeftAlone()
    {
        PutSomethingOnTheClipboard();
        var (version, password, button, file) = (stage.Clipboard.Version, target["password"], target["button"], target["file"]);
        Assert.Null(await stage.Select(() => Mouse.Drag(new(password.X + 5, password.Y + 10), new(password.X + 80, password.Y + 10))));
        Assert.Null(await stage.Select(() => Mouse.Drag(new(button.X + 100, button.Y + 20), new(button.X + 300, button.Y + 20))));
        Assert.Null(await stage.Select(() => Mouse.Drag(new(file.X + 10, file.Y + 20), new(file.X + 300, file.Y + 20), until: () => stage.Input.Ask(stage.Input.IsCarrying).Result))); // the first drag of an app takes a moment to begin
        Assert.Empty(stage.Gestures); // not even a gesture
        Assert.Equal(version, stage.Clipboard.Version);
    }

    [Fact]
    public async Task MovingTheWindowSelectsNothing()
    {
        var scale = Screens.ScaleAt(target["editor"].Location);
        Assert.Null(await stage.Select(() => Mouse.Drag(new((int)(300 * scale), (int)(52 * scale)), new((int)(360 * scale), (int)(82 * scale)))));
        Assert.Empty(stage.Gestures);
    }

    private static void Hold(Windows.Win32.UI.Input.KeyboardAndMouse.VIRTUAL_KEY key, bool isDown)
    {
        PInvoke.keybd_event((byte)key, 0, isDown ? 0 : Windows.Win32.UI.Input.KeyboardAndMouse.KEYBD_EVENT_FLAGS.KEYEVENTF_KEYUP, 0);
        Thread.Sleep(20);
    }
}

public sealed class ClipboardTests : IDisposable
{
    private readonly InputThread input = new();
    private readonly ClipboardStore clipboard;

    public ClipboardTests() => clipboard = new(input);
    public void Dispose() => input.Dispose();

    [Fact]
    public void FilesAndPicturesComeBackAsTheyWere()
    {
        OnStaThread(() => System.Windows.Forms.Clipboard.SetFileDropList([@"C:\Windows\notepad.exe", @"C:\Windows\win.ini"]));
        Assert.Equal("C:\\Windows\\notepad.exe\nC:\\Windows\\win.ini", clipboard.Files);
        var files = clipboard.Take()!;
        Assert.True(clipboard.Write("in between"));
        Assert.Equal("in between", clipboard.Text);
        Assert.True(clipboard.Restore(files));
        Assert.Equal("C:\\Windows\\notepad.exe\nC:\\Windows\\win.ini", clipboard.Files);

        OnStaThread(() => { using var picture = new Bitmap(300, 200); System.Windows.Forms.Clipboard.SetImage(picture); });
        var before = clipboard.Take()!;
        clipboard.Write("in between");
        clipboard.Restore(before);
        OnStaThread(() => Assert.Equal(new Size(300, 200), System.Windows.Forms.Clipboard.GetImage()!.Size));

        clipboard.Restore(new([]));
        Assert.True(clipboard.IsEmpty);
        Assert.Empty(clipboard.Take()!.Formats);
    }

    [Fact]
    public async Task AnAppInTheMiddleOfItsCopyCanFinishIt()
    {
        using var patient = new InputThread();
        var store = new ClipboardStore(patient) { Patience = 5000 };
        foreach (var use in new Action[] { () => Assert.Equal("in two steps", store.Text), () => Assert.Contains(store.Take()!.Formats, f => f.Format == 13), () => Assert.True(store.Write("something else")) })
        {
            using var isHalfDone = new ManualResetEventSlim();
            var app = Task.Run(() => OnStaThread(() =>
            {
                System.Windows.Clipboard.SetDataObject("in two steps", false);
                isHalfDone.Set();
                Thread.Sleep(100);
                System.Windows.Clipboard.Flush(); // throws when the clipboard is not free
            }), TestContext.Current.CancellationToken);
            isHalfDone.Wait(TestContext.Current.CancellationToken);
            use();
            await app;
        }
    }

    [Fact]
    public void SecretsOfPasswordManagersAreNotTouched()
    {
        clipboard.Write("text");
        Assert.False(clipboard.IsConcealed);
        clipboard.Restore(new([(13, Encoding.Unicode.GetBytes("secret\0"))])); // our own marks
        Assert.False(clipboard.IsConcealed);
        OnStaThread(() =>
        {
            var data = new System.Windows.Forms.DataObject("secret");
            data.SetData("ExcludeClipboardContentFromMonitorProcessing", new MemoryStream([1]));
            System.Windows.Forms.Clipboard.SetDataObject(data, true);
        });
        Assert.True(clipboard.IsConcealed);
    }

    [Fact]
    public void APromisedTextIsFetchedOnce()
    {
        var readers = new List<int>();
        Assert.True(clipboard.Offer("a promise\nin two lines", readers.Add));
        Assert.Empty(readers);
        var text = "";
        OnStaThread(() => text = System.Windows.Forms.Clipboard.GetText());
        Assert.Equal("a promise\r\nin two lines", text);
        Assert.Single(readers);
        Assert.True(clipboard.IsOurs);
        clipboard.Write("something else");
        Assert.Single(readers);
    }

    internal static void OnStaThread(Action action)
    {
        Exception? error = null;
        var thread = new Thread(() => { try { action(); } catch (Exception e) { error = e; } });
        thread.SetApartmentState(ApartmentState.STA);
        thread.Start();
        thread.Join();
        if (error is not null) throw new InvalidOperationException(error.Message, error);
    }
}

internal static class Check
{
    public static async Task<string> English(Func<Task<string?>> text)
    {
        string? result = null;
        await Loc.WithLanguage(AppLanguage.English, async () => { result = await text(); });
        return result ?? "";
    }
}
