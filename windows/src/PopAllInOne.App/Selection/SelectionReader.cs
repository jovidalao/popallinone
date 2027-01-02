using System.Diagnostics;
using System.Drawing;
using Windows.Win32.Foundation;
using Windows.Win32.UI.Accessibility;
using static Windows.Win32.UI.Input.KeyboardAndMouse.VIRTUAL_KEY;

namespace PopAllInOne.App;

/// Where a selection came from, for writing back. `Source` is null when the text came by way of the clipboard.
internal sealed record SelectionPlace(IUIAutomationElement? Focus, SelectedText? Source);

/// What the user has selected in another app. It asks the app first. If the app does not say, it presses "copy" and puts the clipboard back.
internal sealed class SelectionReader(InputThread input, ClipboardStore clipboard, Automation automation)
{
    /// After this the user has moved on, and a bar would only surprise. A shortcut also waits until its own keys are up again.
    internal int Patience { get; init; } = 650;

    /// An app copies late now and then. Until this is over the clipboard is not borrowed again, and a copy that still comes is taken back.
    private Task lateCopy = Task.CompletedTask;

    /// Also why there is nothing, when the user should know.
    internal sealed record Reading(Capture? Capture, string? Problem = null);

    /// `gesture`: what the mouse did. Null: the user pressed the shortcut.
    public async Task<Reading> Read(Gesture? gesture, Settings settings)
    {
        var window = AppWindow.Front;
        Hunt.Log($"read: front {window.App?.Id} {window.Class} {window.ProcessId}, gesture in {(gesture is { } gg ? new AppWindow((HWND)gg.Window).ProcessId : 0)}");
        if (window.App is not { } app || window.IsOurs || gesture is { } g && new AppWindow((HWND)g.Window).ProcessId != window.ProcessId) return new(null);
        input.WatchKeys("selection", true);
        try
        {
            // The hook hears of the mouse before the app does.
            if (gesture is not null) await Task.Delay(20);
            var watch = Stopwatch.StartNew();
            bool IsWanted() => (gesture is not { } g || input.Gestures.IsCurrent(g.Id)) && window.IsFront && watch.ElapsedMilliseconds < (gesture is null ? 2000 : Patience);
            var mayCopy = settings.IsSimulatedCopyAllowed(app.Id) && gesture is not { IsTool: true } && !(gesture is not null && SelectionRules.DragsObjects(app.Id));
            var capture = await automation.Run(() => ReadNow(window, app, gesture, mayCopy, IsWanted));
            if (capture is null && gesture is null && window.IsElevated)
                return new(null, L($"{app.Name} runs as administrator, and Windows keeps other apps out of such windows", $"{app.Name} 以管理员身份运行，Windows 不允许其他应用读取它的内容"));
            Hunt.Log($"read done {(capture is null ? "null" : "text")} wanted={IsWanted()} current={gesture is not { } gc || input.Gestures.IsCurrent(gc.Id)} front={window.IsFront} {watch.ElapsedMilliseconds} ms");
            return new(capture is null || IsWanted() || gesture is null ? capture : null);
        }
        finally { input.WatchKeys("selection", false); }
    }

    private Capture? ReadNow(AppWindow window, RunningApp app, Gesture? gesture, bool mayCopy, Func<bool> isWanted)
    {
        IUIAutomationElement? focus = null;
        for (var attempt = 0; attempt < 3 && isWanted(); attempt++)
        {
            if (attempt > 0) Thread.Sleep(attempt == 1 ? 50 : 70);
            focus = automation.Focused;
            Hunt.Log($"attempt {attempt} focus {(focus is null ? "null" : Automation.Kind(focus))} password={Automation.IsPassword(focus)}");
            if (Automation.IsPassword(focus)) return null;
            var (start, end) = gesture is { } g ? (automation.At(g.Down), automation.At(g.Up)) : (null, null);
            Hunt.Log($"start {(start is null ? "null" : Automation.Kind(start))} control={Automation.IsControl(start)}, end {(end is null ? "null" : Automation.Kind(end))} control={Automation.IsControl(end)}");
            if (Automation.IsPassword(start) || Automation.IsPassword(end) || Automation.IsControl(start) || Automation.IsControl(end)) return null;
            if (Find(focus, start, end, gesture, isWanted) is var (found, anchor)) return Capture(window, app, gesture, found.Text, anchor, focus, found);
            Hunt.Log($"found nothing, focus says {(focus is null ? "-" : Automation.Selection(focus)?.Text.Length.ToString() ?? "no selection")}, trusted={Automation.IsTrusted(gesture is null ? focus : end)}");
            if (gesture is { } m && focus is not null && IsLeftOver(focus, m)) { Hunt.Log("left over"); return null; }
            if (Automation.IsTrusted(gesture is null ? focus : end)) mayCopy = false;
            else if (!new[] { focus, start, end }.Any(e => e is not null && Automation.HasText(e))) break; // it has nothing to say about text
        }
        Hunt.Log($"no answer mayCopy={mayCopy} wanted={isWanted()}");
        if (!mayCopy || !isWanted()) return null;
        return Copy(window, gesture is not null, isWanted) is { } text ? Capture(window, app, gesture, text, AnchorAtMouse(gesture), focus, null) : null;
    }

    /// Looks at the elements under the mouse and at the one with the focus, then step by step at what they are part of.
    private (SelectedText, Rectangle)? Find(IUIAutomationElement? focus, IUIAutomationElement? start, IUIAutomationElement? end, Gesture? gesture, Func<bool> isWanted)
    {
        IUIAutomationElement?[] heads = [end, focus, start];
        for (var step = 0; step <= 6; step++)
        {
            for (var i = 0; i < heads.Length; i++)
            {
                if (heads[i] is not { } e) continue;
                if (!isWanted()) return null;
                if (Automation.Selection(e) is { } found && !(gesture is { } m && i == 1 && IsLeftOver(e, m)))
                {
                    if (gesture is not { } g) return (found, found.Lines.Count > 0 && SelectionRules.Anchor(found.Lines, found.Lines[0].Middle(), found.Lines[^1].Middle(), Screens.Desktop, Screens.ScaleAt(found.Lines[0].Middle()), true) is { } box ? box : AnchorAtMouse(null));
                    if (SelectionRules.Anchor(found.Lines, g.Down, g.Up, Screens.Desktop, Screens.ScaleAt(g.Up), i != 1) is { } anchor) return (found, anchor);
                }
                heads[i] = Automation.Kind(e) == UIA_CONTROLTYPE_ID.UIA_WindowControlTypeId ? null : automation.Parent(e);
            }
        }
        return null;
    }

    private static bool IsLeftOver(IUIAutomationElement focus, Gesture g) => Automation.Kind(focus) == UIA_CONTROLTYPE_ID.UIA_EditControlTypeId && SelectionRules.Misses(Automation.Frame(focus), g.Down, g.Up) && Automation.Selection(focus) is not null;

    private static Rectangle AnchorAtMouse(Gesture? gesture)
    {
        if (gesture is { } g) return SelectionRules.AtMouse(g.Down, g.Up, Screens.ScaleAt(g.Up));
        var (p, scale) = (Screens.Pointer, Screens.ScaleAt(Screens.Pointer));
        return new(p.X - (int)(40 * scale), p.Y, (int)(80 * scale), (int)(22 * scale));
    }

    private static Capture Capture(AppWindow window, RunningApp app, Gesture? gesture, string text, Rectangle anchor, IUIAutomationElement? focus, SelectedText? source) => new()
    {
        Source = gesture is null ? CaptureSource.KeyboardSelection : CaptureSource.MouseSelection, Text = text, IsEditable = Automation.IsEditable(focus, source), AppId = app.Id, AppName = app.Name, Anchor = anchor, Screen = Screens.FrameAt(anchor.Middle()),
        Origin = new() { ProcessId = window.ProcessId, Window = window.Handle, OriginalText = text, Element = new SelectionPlace(focus, source) }
    };

    // MARK: Asking for a copy

    /// Presses "copy" in the app in front and puts the clipboard back. Null: the app copied nothing, or it is better not to know.
    public string? Copy(AppWindow window, bool ignoresFiles, Func<bool> isWanted)
    {
        Hunt.Log($"copy: late={!lateCopy.IsCompleted} concealed={clipboard.IsConcealed} empty={clipboard.IsEmpty}");
        if (!lateCopy.IsCompleted || clipboard.IsConcealed) return null;
        if (clipboard.Take() is not { } before) { Hunt.Log("nothing taken"); return null; }
        if (!Keys.WaitUntilFree(ignoresFiles ? 200 : 600) || !isWanted()) { Hunt.Log("keys are held or not wanted"); return null; }
        var (version, pressed) = (clipboard.Version, Environment.TickCount64);
        if (!PressCopy(version, isWanted))
        {
            Hunt.Log($"no copy came, wanted={isWanted()}");
            lateCopy = Task.Run(() => TakeBackLateCopy(before, version, pressed));
            return null;
        }
        // The user copied something: that is not ours to take away.
        Hunt.Log($"copied, last action {input.LastAction - pressed}");
        if (input.LastAction > pressed) return null;
        var isSecret = clipboard.IsConcealed || clipboard.IsLineWithoutSelection;
        var text = isSecret ? null : clipboard.HasFiles ? ignoresFiles ? null : clipboard.Files : clipboard.Text;
        clipboard.Restore(before);
        return string.IsNullOrWhiteSpace(text) ? null : text;
    }

    /// Ctrl+Insert first: where nothing is selected, Ctrl+C can stop a running program.
    private bool PressCopy(uint version, Func<bool> isWanted)
    {
        bool HasCome(int milliseconds)
        {
            for (var watch = Stopwatch.StartNew(); watch.ElapsedMilliseconds < milliseconds; Thread.Sleep(4))
                if (clipboard.Version != version && !clipboard.IsEmpty) return true;
            return false;
        }
        Keys.Press(KeyModifiers.Control, VK_INSERT);
        if (HasCome(90)) return true;
        if (!isWanted()) return false;
        Keys.Press(KeyModifiers.Control, VK_C);
        return HasCome(220);
    }

    private void TakeBackLateCopy(ClipboardContents before, uint version, long pressed)
    {
        for (var watch = Stopwatch.StartNew(); watch.ElapsedMilliseconds < 1000; Thread.Sleep(15))
        {
            if (input.LastAction > pressed) return;
            // Some apps empty it first and write a moment later.
            if (clipboard.Version == version || clipboard.IsEmpty) continue;
            clipboard.Restore(before);
            return;
        }
    }

    /// The app copies in its own way, with fonts, links and tables, and the result stays on the clipboard. True when formatting came along.
    public Task<bool> CopyWithFormatting(string text, SelectionOrigin origin) => Task.Run(async () =>
    {
        var window = new AppWindow((HWND)origin.Window);
        var version = clipboard.Version;
        if (window.IsFront && Keys.WaitUntilFree(300) && await automation.Run(() => PressCopy(version, () => window.IsFront)) && clipboard.Text is { } copied && SelectionRules.IsSameText(copied, text)) return clipboard.HasFormatting;
        clipboard.Write(text);
        return false;
    });
}
