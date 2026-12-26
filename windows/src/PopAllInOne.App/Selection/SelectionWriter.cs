using System.Diagnostics;
using Windows.Win32.Foundation;
using static Windows.Win32.UI.Input.KeyboardAndMouse.VIRTUAL_KEY;

namespace PopAllInOne.App;

/// The only place that changes text in another app. It checks right before each key that the same selection is still there, and never types blindly.
internal sealed class SelectionWriter(ClipboardStore clipboard, Automation automation, SelectionReader reader)
{
    /// Null when the text is in its place. Otherwise the reason why it was copied instead.
    public Task<string?> Replace(Capture capture, string text, bool keepsOnClipboard) => Task.Run(async () =>
    {
        var problem = await Problem(capture.Origin, capture.AppName, L("copied result to clipboard", "结果已复制到剪贴板"));
        if (problem is null && await Paste(capture.Origin!, text, keepsOnClipboard)) return null;
        clipboard.Write(text);
        return problem ?? L("Original selection changed or clipboard was busy; copied result instead of pasting", "原选区已变化或剪贴板繁忙，未自动粘贴，结果已复制到剪贴板");
    });

    /// Puts what is on the clipboard in the place of the selection.
    public Task<string?> PasteOver(Capture capture) => Task.Run(async () =>
    {
        var problem = await Problem(capture.Origin, capture.AppName, L("press Ctrl+V to paste", "请按 Ctrl+V 粘贴"));
        if (problem is not null) return problem;
        return await automation.Run(() => Verify(capture.Origin!, press: () => Keys.Press(KeyModifiers.Control, VK_V))) ? null
            : L("Original selection changed; press Ctrl+V to paste", "原选区已变化，请按 Ctrl+V 粘贴");
    });

    /// The text must be on the clipboard already.
    public Task<string?> Delete(Capture capture) => Task.Run(async () =>
    {
        if (await Problem(capture.Origin, capture.AppName, "") is not null)
            return capture.Origin is { } o && !new AppWindow((HWND)o.Window).Exists ? L("Copied selection; original app has closed", "已复制所选内容，原应用已关闭")
                : L("Copied selection, but could not verify the original field to delete safely", "已复制所选内容，但无法确认原输入框，未执行删除");
        return await automation.Run(() => Verify(capture.Origin!, press: () => Keys.Press(0, VK_DELETE))) ? null
            : L("Copied selection, but could not verify original range to delete safely", "已复制所选内容，但无法确认原选区，未执行删除");
    });

    /// Our own panel may have the focus: then the app gets it back. If the user is in another app by now, nothing is written.
    private async Task<string?> Problem(SelectionOrigin? origin, string? appName, string instead)
    {
        if (origin is null) return L($"Original text field is no longer available; {instead}", $"无法定位原输入框，{instead}");
        var window = new AppWindow((HWND)origin.Window);
        if (!window.Exists || window.ProcessId != origin.ProcessId) return L($"Source app has closed; {instead}", $"原应用已关闭，{instead}");
        if (AppWindow.Front.IsOurs && window.Activate())
            for (var watch = Stopwatch.StartNew(); watch.ElapsedMilliseconds < 400 && !window.IsFront;) await Task.Delay(10);
        return window.IsFront && Keys.WaitUntilFree(600) ? null : L($"You switched away from {appName ?? "the original app"}; {instead} to avoid overwriting another field", $"你已离开 {appName ?? "原应用"}，为避免误写，{instead}");
    }

    private async Task<bool> Paste(SelectionOrigin origin, string text, bool keeps)
    {
        if (keeps) return clipboard.Write(text) && await automation.Run(() => Verify(origin, press: () => Keys.Press(KeyModifiers.Control, VK_V)));
        if (clipboard.IsConcealed || clipboard.Take() is not { } before) return false;
        var readers = new TaskCompletionSource<int>(TaskCreationOptions.RunContinuationsAsynchronously);
        var isPasted = false;
        // The text goes on the clipboard after the check, because the check may use the clipboard itself.
        var isSent = await automation.Run(() => Verify(origin, press: () => { if (clipboard.Offer(text, p => readers.TrySetResult(p))) { Keys.Press(KeyModifiers.Control, VK_V); isPasted = true; } }));
        if (isSent && isPasted)
        {
            // Too early, and the app would paste what was there before. So the clipboard waits until somebody has fetched the text.
            var sent = Stopwatch.StartNew();
            isPasted = await Task.WhenAny(readers.Task, Task.Delay(1500)) == readers.Task;
            // If that was a clipboard manager, the app itself may still need a while.
            var rest = (isPasted && readers.Task.Result == origin.ProcessId ? 150 : 500) - (int)sent.ElapsedMilliseconds;
            await Task.Delay(Math.Max(60, rest));
        }
        if (clipboard.IsOurs) clipboard.Restore(before);
        return isPasted;
    }

    /// Presses the key in the same turn as the check, so that nothing can happen in between.
    private bool Verify(SelectionOrigin origin, Action press)
    {
        var window = new AppWindow((HWND)origin.Window);
        if (origin.Element is not SelectionPlace place || place.Focus is null || !window.IsFront) return false;
        // After our own panel had the focus, the app needs a moment to give it back to its text.
        for (var watch = Stopwatch.StartNew(); !automation.IsSame(place.Focus, automation.Focused); Thread.Sleep(20))
            if (watch.ElapsedMilliseconds > 300) return false;
        if (Automation.IsPassword(automation.Focused)) return false;
        var isSame = place.Source is { } source ? Automation.Selection(source.Element) is { } now && now.Text == origin.OriginalText && Automation.IsSameRange(now.Range, source.Range)
            // An app that does not tell what is selected has to copy it once more.
            : reader.Copy(window, true, () => window.IsFront) == origin.OriginalText;
        if (!isSame || !window.IsFront) return false;
        press();
        return true;
    }
}
