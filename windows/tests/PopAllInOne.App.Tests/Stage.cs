using System.Diagnostics;
using System.Drawing;
using Windows.Win32;
using Windows.Win32.UI.Input.KeyboardAndMouse;

// There is one mouse and one clipboard, so the tests run one after the other (`Fakes.cs`).
[assembly: AssemblyFixture(typeof(PopAllInOne.App.Tests.CleanDesktop))]

namespace PopAllInOne.App.Tests;

/// A hand on the mouse, as Windows and every app see it.
/// The keys of a person. The app does not listen to those that it presses itself, and those carry a mark.
internal static class Hand
{
    public static void Press(KeyModifiers with, VIRTUAL_KEY key) => Keys.Press(with, key, 0);

    /// Letters, digits and spaces.
    public static void Type(string text)
    {
        foreach (var letter in text) { Press(0, (VIRTUAL_KEY)char.ToUpperInvariant(letter)); Thread.Sleep(20); }
    }
}

internal static class Mouse
{
    private const int Pause = 12;

    /// `rest`: how long the mouse stands still before it is let go. `until`: what it waits for then.
    public static void Drag(Point from, Point to, int rest = 0, Func<bool>? until = null)
    {
        MoveTo(from);
        Button(MOUSE_EVENT_FLAGS.MOUSEEVENTF_LEFTDOWN);
        for (var i = 1; i <= 8; i++) MoveTo(new(from.X + (to.X - from.X) * i / 8, from.Y + (to.Y - from.Y) * i / 8));
        Thread.Sleep(rest);
        try { if (until is not null) Target.Until(until, "the drag to begin"); }
        finally { Button(MOUSE_EVENT_FLAGS.MOUSEEVENTF_LEFTUP); }
    }

    public static void Click(Point p, int times = 1)
    {
        MoveTo(p);
        for (var i = 0; i < times; i++) { Button(MOUSE_EVENT_FLAGS.MOUSEEVENTF_LEFTDOWN); Button(MOUSE_EVENT_FLAGS.MOUSEEVENTF_LEFTUP); }
    }

    public static void Scroll(int delta) => Send(new() { dwFlags = MOUSE_EVENT_FLAGS.MOUSEEVENTF_WHEEL, mouseData = (uint)delta });
    public static void Button(MOUSE_EVENT_FLAGS button) => Send(new() { dwFlags = button });


    public static void MoveTo(Point p)
    {
        var all = Screens.Desktop;
        Send(new()
        {
            dx = (int)Math.Ceiling((p.X - all.X) * 65536.0 / all.Width), dy = (int)Math.Ceiling((p.Y - all.Y) * 65536.0 / all.Height),
            dwFlags = MOUSE_EVENT_FLAGS.MOUSEEVENTF_MOVE | MOUSE_EVENT_FLAGS.MOUSEEVENTF_ABSOLUTE | MOUSE_EVENT_FLAGS.MOUSEEVENTF_VIRTUALDESK
        });
    }

    private static unsafe void Send(MOUSEINPUT mouse)
    {
        PInvoke.SendInput([new() { type = INPUT_TYPE.INPUT_MOUSE, Anonymous = new() { mi = mouse } }], sizeof(INPUT));
        Thread.Sleep(Pause);
    }
}

/// A new Windows opens its Start menu by itself, and that is above every window.
/// And the first selection waits for .NET, UI Automation and the clipboard to be read from the disk, in both apps. That can take longer than the app waits for an answer,
/// so it is done once before the tests, and not left to the one that happens to come first.
public sealed class CleanDesktop : IAsyncLifetime
{
    public async ValueTask InitializeAsync()
    {
        Keys.Press(0, VIRTUAL_KEY.VK_ESCAPE);
        Thread.Sleep(700);
        using var stage = new Stage();
        using var target = new Target(patience: 60);
        await stage.Select(() => Mouse.Drag(target.At("editor", 4), target.At("editor", 15), rest: 60));
        var (silent, version) = (target["silent"], stage.Clipboard.Version);
        await stage.Select(() => Mouse.Drag(new(silent.X + 20, silent.Y + 20), new(silent.X + 200, silent.Y + 20)));
        for (var watch = Stopwatch.StartNew(); stage.Clipboard.Version == version && watch.Elapsed.TotalSeconds < 10; Thread.Sleep(50)) { }
    }

    public ValueTask DisposeAsync() => default;
}

/// The part of the app that reads and writes selections, without its windows.
internal sealed class Stage : IDisposable
{
    public InputThread Input { get; } = new();
    public ClipboardStore Clipboard { get; }
    public Automation Automation { get; } = new();
    public SelectionReader Reader { get; }
    public SelectionWriter Writer { get; }
    public Settings Settings { get; } = new();
    public List<Gesture> Gestures { get; } = [];

    public Stage()
    {
        Clipboard = new(Input) { Patience = 5000 };
        Reader = new(Input, Clipboard, Automation) { Patience = 5000 }; // these tests are about what it reads, not about how busy the machine is
        Writer = new(Clipboard, Automation, Reader);
        Input.Gestures.Selected += g => { lock (Gestures) Gestures.Add(g); };
        Input.WatchesMouse = true;
        Input.Ask(() => 0).Wait();
    }

    public void Dispose() { Automation.Dispose(); Input.Dispose(); }

    /// Does something with the mouse and reads what the last gesture selected, like the app does.
    public async Task<Capture?> Select(Action mouse)
    {
        lock (Gestures) Gestures.Clear();
        mouse();
        await Input.Ask(() => 0);
        Gesture? gesture;
        lock (Gestures) gesture = Gestures.Count > 0 ? Gestures[^1] : null;
        return gesture is null ? null : (await Reader.Read(gesture, Settings)).Capture;
    }
}

/// The program in `tests/TargetApp`, or any other with a window.
internal sealed class Target : IDisposable
{
    private readonly Process process;
    private readonly Dictionary<string, Rectangle> parts = [];
    private AppWindow window;

    public Target(int patience = 20)
    {
        var places = Path.GetTempFileName();
        File.Delete(places);
        process = Process.Start(Path.Combine(AppContext.BaseDirectory, "TargetApp.exe"), [places]);
        try
        {
            Until(() => File.Exists(places), "the target app to open", patience);
            foreach (var line in File.ReadAllLines(places).Select(l => l.Split(' '))) parts[line[0]] = new(int.Parse(line[1]), int.Parse(line[2]), int.Parse(line[3]), int.Parse(line[4]));
            // ContentRendered can precede the end of Windows 11's opening animation.
            // A moving frame is correctly rejected as a window drag by GestureWatch.
            var point = new Point(this["mute"].Right - 5, this["mute"].Bottom - 5);
            Until(() => (window = AppWindow.Shown().FirstOrDefault(w => w.ProcessId == process.Id)).Exists, "the target window to appear");
            EnsureFront(point);
            Mouse.Click(point);
            var last = window.Frame;
            var stable = Stopwatch.StartNew();
            Until(() =>
            {
                if (!window.IsFront) window.Activate();
                var current = window.Frame;
                if (!window.IsFront || current != last) { stable.Restart(); last = current; }
                return stable.ElapsedMilliseconds >= 200 && AppWindow.At(At("editor", 4)).ProcessId == process.Id;
            }, "the foreground target to stop moving");
        }
        catch
        {
            Dispose();
            throw;
        }
    }

    /// Brings the target window back in front if a Windows 11 background surface (such as Widgets or WSL prompt) stole focus.
    public void EnsureFront(Point at)
    {
        Until(() =>
        {
            if (!window.IsFront) window.Activate();
            return window.IsFront && AppWindow.At(at).ProcessId == process.Id;
        }, "the target to cover its input area");
    }

    public Rectangle this[string part] => parts[part];
    public int ProcessId => process.Id;

    /// A place in the first line of a text box with letters of a fixed width.
    public Point At(string part, int column, int line = 0)
    {
        var (place, scale) = (this[part].Location, Screens.ScaleAt(this[part].Location));
        return new(place.X + (int)((5 + column * 8.8) * scale), place.Y + (int)((12 + line * 19) * scale));
    }

    public void Close() { process.Kill(); process.WaitForExit(); }

    public void Dispose()
    {
        if (!process.HasExited) Close();
        process.Dispose();
    }

    public static void Until(Func<bool> isDone, string what, int seconds = 20)
    {
        for (var watch = Stopwatch.StartNew(); !isDone(); Thread.Sleep(20))
            if (watch.Elapsed.TotalSeconds > seconds) Assert.Fail("Waited in vain for " + what + "\nHUNT\n" + Hunt.Dump() + "\nEND");
    }
}
