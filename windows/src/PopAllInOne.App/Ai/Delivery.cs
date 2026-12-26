using Windows.Win32.UI.Input.KeyboardAndMouse;

namespace PopAllInOne.App;

/// Hands a prompt over to an AI app: a new chat, the text in its box, then Enter. Everything is on the clipboard first. When one of the checks fails it
/// stops there, and the user only has to paste: no key is ever sent blindly.
internal sealed class Delivery(ClipboardStore clipboard, Automation automation)
{
    private enum Result { Sent, Filled, OnlyCopied }

    // ponytail: fixed waits, as measured with these apps on the Mac. Make them longer if an app loses the text on slow computers.
    private const int NewChatDelay = 700, PasteDelay = 350, UploadDelay = 1500;

    public async Task Send(DesktopAiApp app, string text, byte[]? png, bool submits)
    {
        // Pasting goes through the clipboard, so what the user had there comes back when everything has arrived.
        var saved = clipboard.Take();
        if (!clipboard.Write(text, png)) { Toast.Warn(L("Copy failed: another program is using the clipboard. Try again.", "复制失败：剪贴板正被其他程序占用，请再试一次")); return; }
        var written = clipboard.Version;
        if (!app.IsInstalled)
        {
            Shell.Open(app.Web!.AbsoluteUri);
            Toast.Show(L($"Copied and opened {app.Name} — press Ctrl+V to paste", $"已复制内容并打开 {app.Name}，按 Ctrl+V 粘贴"), seconds: 2.8, icon: "globe");
            return;
        }
        var result = await Deliver(app, text, png, submits, version => written = version);
        if (result != Result.OnlyCopied && saved is not null && clipboard.Version == written) clipboard.Restore(saved); // something copied since then is the user's own
        var isNew = app.NewChat is not null;
        switch (result)
        {
            case Result.Sent: Toast.Show(isNew ? L($"Sent to a new chat in {app.Name}", $"已在 {app.Name} 新建对话并发送") : L($"Sent to {app.Name}", $"已发送到 {app.Name}"), icon: "send"); break;
            case Result.Filled:
                Toast.Show(isNew ? L($"Filled into a new chat in {app.Name} — press Enter to send", $"已在 {app.Name} 新建对话并填入内容，按回车发送")
                    : L($"Filled into {app.Name} — press Enter to send", $"已填入 {app.Name}，按回车发送"), seconds: 2.8, icon: "text-cursor");
                break;
            default: Toast.Show(L($"Copied to clipboard and opened {app.Name} — press Ctrl+V to paste", $"已复制并打开 {app.Name}，按 Ctrl+V 粘贴"), seconds: 3, icon: "external-link"); break;
        }
    }

    private async Task<Result> Deliver(DesktopAiApp app, string text, byte[]? png, bool submits, Action<uint> wrote)
    {
        if (app.NewChat is NewChat.Link link && Shell.CanOpen(new Uri(link.Url).Scheme)) Shell.Open(link.Url); else Shell.Launch(app.Launch!);
        if (app.NewChat is NewChat.OnlyCopy) return Result.OnlyCopied;

        // It may have to start first.
        AppWindow? window = null;
        for (var i = 0; i < 80 && window is null; i++)
        {
            if (AppWindow.Front is var front && IsOf(app, front)) window = front;
            else await Task.Delay(100);
        }
        if (window is not { } target || !await Task.Run(() => Keys.WaitUntilFree(1000))) return Result.OnlyCopied;
        if (app.NewChat is NewChat.Keys { Key: var key })
        {
            if (!target.IsFront) return Result.OnlyCopied;
            Keys.Press(key.Modifiers, (VIRTUAL_KEY)key.Key);
        }
        if (app.NewChat is not null) await Task.Delay(NewChatDelay);

        // The box of the new chat. From here on it has to be this one before every key.
        Windows.Win32.UI.Accessibility.IUIAutomationElement? box = null;
        for (var i = 0; i < 30 && box is null; i++)
        {
            box = await automation.Run(() => IsOf(app, AppWindow.Front) ? automation.MessageBox : null);
            if (box is null) await Task.Delay(200);
        }
        if (box is null) return Result.OnlyCopied;
        Task<bool> IsReady() => automation.Run(() => IsOf(app, AppWindow.Front) && automation.IsSame(box, automation.MessageBox));
        async Task<bool> Paste(string? words, byte[]? picture)
        {
            if (!clipboard.Write(words, picture)) return false;
            wrote(clipboard.Version);
            if (!await IsReady()) return false;
            Keys.Press(KeyModifiers.Control, VIRTUAL_KEY.VK_V);
            await Task.Delay(PasteDelay); // the app reads the clipboard in its own time
            return true;
        }

        // One after the other: with both on the clipboard many apps take only one of them.
        if (png is not null && !await Paste(null, png)) return Result.OnlyCopied;
        if (text.Length > 0 && !await Paste(text, null)) return png is null ? Result.OnlyCopied : Result.Filled;
        if (!submits) return Result.Filled;
        await Task.Delay(png is null ? PasteDelay : UploadDelay);
        if (!await IsReady()) return Result.Filled;
        Keys.Press(0, VIRTUAL_KEY.VK_RETURN);
        return Result.Sent;
    }

    /// Keys go only to the app that is meant: by the name of its program, or for one the user added from the start menu by the name it gives itself.
    private static bool IsOf(DesktopAiApp app, AppWindow window) => window.App is { } running
        && (app.Programs.Count > 0 ? app.Programs.Contains(running.Id) : running.Name.Equals(app.Name, StringComparison.OrdinalIgnoreCase) || app.MacIds.Contains(running.Name, StringComparer.OrdinalIgnoreCase));
}
