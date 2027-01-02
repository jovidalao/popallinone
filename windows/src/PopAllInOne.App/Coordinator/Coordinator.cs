using System.Diagnostics;
using System.Windows.Threading;
using Microsoft.Win32;
using Windows.Win32.UI.Input.KeyboardAndMouse;
using Point = System.Drawing.Point;
using Rectangle = System.Drawing.Rectangle;

namespace PopAllInOne.App;

/// Connects what the user does in other apps with what is shown, and runs the actions. All of it happens on the thread of the interface.
internal sealed partial class Coordinator : IDisposable
{
    public SettingsStore Store { get; }
    public History History { get; }
    public PluginStore Plugins { get; }
    public InputThread Input { get; }
    public ClipboardStore Clipboard { get; }
    public Automation Automation { get; }
    public Shortcuts Shortcuts { get; }
    /// For the page with the diagnostics: how the last selection was read.
    public SelectionDiagnostic? LastSelection { get; private set; }

    private readonly Dispatcher ui = Dispatcher.CurrentDispatcher;
    private readonly SelectionReader reader;
    private readonly SelectionWriter writer;
    private readonly DoubleCopy doubleCopy = new();
    private (HistoryRetention, int, bool) historyRules;
    /// Counts what the user started. Work that began under an older number has nobody waiting for it.
    private int epoch;

    public Coordinator(SettingsStore store, History history, PluginStore plugins, InputThread input, ClipboardStore clipboard, Automation automation)
    {
        (Store, History, Plugins, Input, Clipboard, Automation) = (store, history, plugins, input, clipboard, automation);
        reader = new(input, clipboard, automation);
        writer = new(clipboard, automation, reader);
        delivery = new(clipboard, automation);
        Shortcuts = new(input);
        Reviews = new(plugins, store);
        ConnectPlugins();
    }

    public Settings Settings => Store.Current;

    // MARK: Start and end

    public async Task Start()
    {
        SystemEvents.SessionSwitch += OnSessionSwitch;
        History.Load(Settings.HistoryRetention, Settings.MaxHistoryItems, Settings.HistoryEncryptionEnabled);
        if (History.IsEncrypted && !Settings.HistoryEncryptionEnabled) Store.Change(s => s.HistoryEncryptionEnabled = true);
        historyRules = (Settings.HistoryRetention, Settings.MaxHistoryItems, Settings.HistoryEncryptionEnabled);
        if (Store.RecoveryNote is { } note) Toast.Show(note, Toast.Kind.Warning, 8);
        Store.Changed += OnSettingsChanged;
        Store.HotKeysChanged += OnHotKeysChanged;
        Shortcuts.Pressed += OnShortcut;

        KeyTakers.Changed = isNeeded => Input.WatchKeys("windows", isNeeded);
        Input.KeyPressed = OnKey;
        Input.Moving = Floating.PassShade;
        Input.Gestures.IsOnPopup = Floating.IsAt;
        Input.Gestures.IsOnOwnWindow = Floating.IsFramedAt;
        Input.Gestures.Suppress = () => Settings.SuppressModifier;
        Input.Gestures.Selected += OnGesture;
        Input.Gestures.Dismissed += OnDismissed;
        Input.WatchesMouse = true;
        WatchDoubleCopy();

        StartAgents();
        StartTray();
        Startup.Refresh();
        try { await Plugins.Load(); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { Toast.Warn(e.Message); }
        await Shortcuts.Register(Settings);
        Ui.Go(() => Updates.Check(true));
    }

    public void Dispose()
    {
        SystemEvents.SessionSwitch -= OnSessionSwitch;
        epoch++;
        Input.Gestures.Selected -= OnGesture;
        Input.Gestures.Dismissed -= OnDismissed;
        foreach (var window in Floating.Showing) window.Leave();
        EndAll();
        History.Dispose();
        Store.Dispose();
    }

    /// The last selection must not stay on a page behind a locked screen.
    private void OnSessionSwitch(object? sender, SessionSwitchEventArgs e) { if (e.Reason == SessionSwitchReason.SessionLock) ui.BeginInvoke(() => LastSelection = null); }

    private void OnHotKeysChanged() => ui.BeginInvoke(() => { if (!Shortcuts.IsSuspended) Ui.Go(() => Shortcuts.Register(Settings)); });

    private void OnSettingsChanged() => ui.BeginInvoke(() =>
    {
        WatchDoubleCopy();
        var previous = Loc.Current;
        Loc.SetAppLanguage(Settings.AppLanguage);
        if (previous != Loc.Current) History.Relabel();
        Theme.Follow(Settings.AppearancePreset);
        CheckRequests();
        if ((Settings.HistoryRetention, Settings.MaxHistoryItems, Settings.HistoryEncryptionEnabled) is var rules && rules == historyRules) return;
        try
        {
            History.Apply(rules.HistoryRetention, rules.MaxHistoryItems, rules.HistoryEncryptionEnabled);
            historyRules = rules;
        }
        catch (PopException e)
        {
            Store.Change(s => (s.HistoryRetention, s.MaxHistoryItems, s.HistoryEncryptionEnabled) = historyRules);
            Toast.Warn(e.Message);
        }
    });

    /// Ctrl+C can only be noticed by looking at every key.
    private void WatchDoubleCopy() => Input.WatchKeys("double copy", Settings.DoubleCopySummonEnabled);

    // MARK: What the user does. The first three come on the thread of the input.

    private void OnGesture(Gesture gesture) { Hunt.Log($"gesture {gesture.Id}"); ui.BeginInvoke(() => Ui.Go(() => Selected(gesture))); }
    private void OnDismissed(Point? at) => ui.BeginInvoke(() => Dismiss(at is null));
    private void OnShortcut(ShortcutAction action) => ui.BeginInvoke(() => Ui.Go(() => Run(action)));

    private bool OnKey(VIRTUAL_KEY key, KeyModifiers held, bool isRepeat)
    {
        if (AppWindow.Front.IsOurs) return false;
        if (KeyTakers.Press(key, held, isRepeat)) return true;
        if (BarWindow.IsModifier(key)) return false;
        if (key == VIRTUAL_KEY.VK_C && held == KeyModifiers.Control && doubleCopy.Press(Environment.TickCount64, Clipboard.Version) is { } version) ui.BeginInvoke(() => Ui.Go(() => CopiedTwice(version)));
        Input.Gestures.Other(null);
        return false;
    }

    /// The user went on in another app.
    private void Dismiss(bool isKey)
    {
        if (IsBrushing) return; // on the brush every click is part of it
        epoch++;
        Hunt.Log($"dismiss key={isKey} epoch={epoch}");
        Menu.CloseAll();
        foreach (var window in Floating.Showing) window.Away(isKey);
    }

    private async Task Selected(Gesture gesture)
    {
        var mine = ++epoch;
        if (IsBrushing || Store.IsAutoPopupSuppressed(AppWindow.Front.App?.Id)) return;
        var watch = Stopwatch.StartNew();
        Hunt.Log($"selected {gesture.Id} epoch={mine}");
        var got = (await reader.Read(gesture, Settings)).Capture;
        Hunt.Log($"read {gesture.Id}: {(got is null ? "nothing" : "text")} after {watch.ElapsedMilliseconds} ms epoch={epoch}");
        if (got is not { } capture || mine != epoch) return;
        if (Settings.HasWebsiteRules && await WebsiteOf(capture) is { } host && Settings.IsWebsiteQuiet(host) || mine != epoch) return;
        await Present(capture, (int)watch.ElapsedMilliseconds);
    }

    /// Reads the selection of the app in front for a shortcut. Without one, `otherwise` runs in place of a hint.
    private async Task WithSelection(Func<Capture, int, Task> use, Action? otherwise = null)
    {
        Dismiss(true);
        if (IsBrushing) return;
        var mine = ++epoch;
        var watch = Stopwatch.StartNew();
        var app = AppWindow.Front.App;
        // Where the user switched it off it stays off, also for shortcuts.
        if (Settings.IsSelectionDisabled(app?.Id))
        {
            if (otherwise is not null) { otherwise(); return; }
            Toast.Show(L($"Selection is disabled in \"{app!.Name}\"", $"已在「{app!.Name}」停用取词"), Toast.Kind.Info, icon: "hand");
            return;
        }
        var (capture, problem) = await reader.Read(null, Settings);
        if (mine != epoch) return;
        if (capture is not null) { await use(capture, (int)watch.ElapsedMilliseconds); return; }
        if (otherwise is not null) { otherwise(); return; }
        Toast.Show(problem ?? L("No selected text detected in the current app", "当前应用未检测到已选中文字"), problem is null ? Toast.Kind.Info : Toast.Kind.Warning, problem is null ? 2.4 : 5);
    }

    /// Shows the bar for what the user just copied with Ctrl+C twice. No key is simulated, so it works in terminals and in apps that say nothing about their selection.
    /// Writing back is only offered when the app confirms that this very text is selected.
    private async Task CopiedTwice(uint firstVersion)
    {
        var front = AppWindow.Front;
        if (!Settings.DoubleCopySummonEnabled || IsBrushing || front.IsOurs || front.App is not { } app || Settings.IsSelectionDisabled(app.Id)) return;
        Dismiss(true);
        var mine = ++epoch;
        var watch = Stopwatch.StartNew();
        for (var i = 0; i < 15 && Clipboard.Version == firstVersion; i++) // the app copies when it gets to it
        {
            await Task.Delay(20);
            if (mine != epoch) return;
        }
        if (Clipboard.Version == firstVersion || Clipboard.IsConcealed || (Clipboard.HasFiles ? Clipboard.Files : Clipboard.Text) is not { } copied || string.IsNullOrWhiteSpace(copied)) return;
        var read = (await reader.Read(null, new() { GlobalAllowSimulatedCopy = false })).Capture;
        if (mine != epoch) return;
        var (pointer, scale) = (Screens.Pointer, Screens.ScaleAt(Screens.Pointer));
        await Present(read is not null && SelectionRules.IsSameText(read.Text!, copied) ? read : new Capture
        {
            Source = CaptureSource.KeyboardSelection, Text = copied.ReplaceLineEndings("\n"), AppId = app.Id, AppName = app.Name, Screen = Screens.FrameAt(pointer),
            Anchor = new Rectangle(pointer.X - (int)(40 * scale), pointer.Y, (int)(80 * scale), (int)(22 * scale))
        }, (int)watch.ElapsedMilliseconds, true);
    }

    public async Task Run(ShortcutAction action)
    {
        if (action.Brush() is { } mode) { StartBrush(mode, action); return; }
        switch (action)
        {
            case ShortcutAction.KeyboardSummon: await WithSelection((capture, ms) => Present(capture, ms, true)); break;
            case ShortcutAction.ShowHistory: ToggleHistory(); break;
            case ShortcutAction.ReopenLastCapture:
                if (History.Items.FirstOrDefault(i => !History.IsBeingRedacted(i)) is { } latest) await Replay(latest); else Toast.Show(L("No history yet", "暂无历史记录"), Toast.Kind.Info, icon: "history");
                break;
            case ShortcutAction.ToggleSelectionPopup:
                Store.Change(s => s.IsSelectionEnabled = !s.IsSelectionEnabled);
                Toast.Show(Settings.IsSelectionEnabled ? L("Action Bar auto-popup resumed", "已恢复划词动作栏") : L("Action Bar auto-popup paused", "已暂停划词动作栏"), Toast.Kind.Info, icon: Settings.IsSelectionEnabled ? "mouse-pointer-click" : "circle-pause");
                break;
            case ShortcutAction.OpenSettings: OpenSettings(); break;
            case ShortcutAction.RepeatLastOcr: await RepeatLastRegion(); break;
            case ShortcutAction.Translate:
                if (HideTranslation()) break; // pressed again: put it away
                await WithSelection((capture, _) => { History.Record(capture); Translate(capture, true); return Task.CompletedTask; }, TranslateTyped);
                break;
            case ShortcutAction.TranslateReplace: // the original can still be found after it is replaced
                await WithSelection((capture, _) => { History.Record(capture); TranslateInPlace(capture); return Task.CompletedTask; });
                break;
            case ShortcutAction.AskQuestion: await WithSelection((capture, _) => { History.Record(capture); Ask(capture); return Task.CompletedTask; }); break;
            case ShortcutAction.ProofreadReplace: await WithSelection((capture, _) => { History.Record(capture); RunOperation(Operation("ai.proofread")!, capture); return Task.CompletedTask; }); break;
        }
    }

    // MARK: Showing something

    /// Shows a selection, a brush stroke or an item of the history. `pixels`: a picture that was just taken, so that it need not be read back.
    public async Task Present(Capture capture, int latency = 0, bool isByKeyboard = false, bool isReplay = false, Pixels? pixels = null)
    {
        if (!isReplay) History.Record(capture);
        if (capture.Kind == PayloadKind.Image)
        {
            LastSelection = new(DateTimeOffset.Now, capture.Source, capture.AppName ?? L("Screen Brush", "屏幕画笔"), capture.AppId ?? "-", capture.Summary, capture.QrCode is null ? L("Image", "图片") : L("Image · QR Code", "图片 · 含二维码"), false, latency);
            ShowPicture(capture, pixels);
            return;
        }
        if (capture.Source == CaptureSource.BrushOcr && !isReplay && Settings.AutoCopyAfterOCR && !string.IsNullOrEmpty(capture.Text)) Copy(capture.Text, L("Copied OCR text to clipboard", "已自动复制 OCR 识别文字"));
        await ShowBar(capture, latency, isByKeyboard);
    }

    /// Shows an item of the history again. Nothing is recorded, copied or recognized anew.
    public Task Replay(Capture item)
    {
        var again = item with { Source = item.Source == CaptureSource.BrushOcr ? CaptureSource.BrushOcr : item.Kind == PayloadKind.Image ? CaptureSource.BrushLasso : CaptureSource.HistoryReplay, Origin = null, IsEditable = false };
        var (pointer, scale) = (Screens.Pointer, Screens.ScaleAt(Screens.Pointer));
        if (again.Screen.IsEmpty || Screens.FrameAt(again.Anchor.Middle()) != again.Screen)
            again = again with { Screen = Screens.FrameAt(pointer), Anchor = new(pointer.X - (int)(110 * scale), pointer.Y - (int)(14 * scale), (int)(220 * scale), (int)(28 * scale)) };
        return Present(again, isReplay: true);
    }

    /// Puts text on the clipboard and says so. False: another program holds the clipboard, and the user was told.
    private bool Copy(string text, string? message, string icon = "circle-check", double seconds = 2.4)
    {
        if (!Clipboard.Write(text)) { Toast.Warn(L("Copy failed: another program is using the clipboard. Try again.", "复制失败：剪贴板正被其他程序占用，请再试一次")); return false; }
        if (message is not null) Toast.Show(message, seconds: seconds, icon: icon);
        return true;
    }

    // MARK: Where a selection comes from

    /// The web page with the selection.
    private async Task<WebPage?> PageOf(Capture capture) => capture.Origin?.Element is SelectionPlace place && AppCategories.Of(capture.AppId) == AppCategory.BrowserOrReader
        ? await Automation.Run(() => Automation.Page(place.Source?.Element ?? place.Focus)) : null;

    private async Task<string?> WebsiteOf(Capture capture) => await PageOf(capture) is { } page && Uri.TryCreate(page.Url, UriKind.Absolute, out var url) && url.Host.Length > 0 ? AppRule.NormalizedHost(url.Host) : null;

    /// For a quote or a note: the page, or at least the title of the window.
    private async Task<SourceReference?> ReferenceOf(Capture capture)
    {
        if (capture.Origin is not { } origin) return null;
        var page = await PageOf(capture);
        var window = new AppWindow((Windows.Win32.Foundation.HWND)origin.Window);
        SourceReference source = new(string.IsNullOrWhiteSpace(page?.Title) ? window.Title : page.Title, page is null ? null : new Uri(page.Url));
        return source.IsEmpty ? null : source;
    }
}
