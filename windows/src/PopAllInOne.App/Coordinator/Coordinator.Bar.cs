using System.Diagnostics;
using System.Windows.Controls;
using Windows.Win32.Foundation;
using Point = System.Drawing.Point;
using Rectangle = System.Drawing.Rectangle;

namespace PopAllInOne.App;

/// The bar next to a selection: what is on it, where it goes and how it keeps out of the way.
internal sealed partial class Coordinator
{
    private BarWindow? bar;
    /// On which side of the selection an app or a website leaves room, learned from its own popups. Forgotten when the app ends.
    private readonly Dictionary<string, bool> freeSides = [];

    public BarWindow? OpenBar => bar is { IsLeaving: false } ? bar : null;

    private void CloseBar()
    {
        bar?.Leave();
        bar = null;
    }

    private async Task ShowBar(Capture capture, int latency, bool isByKeyboard)
    {
        var mine = ++epoch;
        var settings = Settings;
        var plugins = Plugins.Usable.ToList();
        var category = AppCategories.Of(capture.AppId);
        var isSelection = capture.Source is CaptureSource.MouseSelection or CaptureSource.KeyboardSelection;
        var checksSpelling = settings.SmartDetection.IsEnabled && capture is { IsEditable: true, Origin: not null } && category is not (AppCategory.CodeEditor or AppCategory.Terminal);
        // The place of the bar can depend on the website. Otherwise nobody waits for the browser's answer.
        var website = category == AppCategory.BrowserOrReader && settings.BarPlacements.Keys.Concat(freeSides.Keys).Any(k => k.StartsWith(AppRule.WebsitePrefix)) ? WebsiteOf(capture) : Task.FromResult<string?>(null);
        var (analysis, statistics, channels, menu) = await Task.Run(() =>
        {
            var found = ContentDetector.Analyze(capture.Text, settings.SmartDetection);
            if (checksSpelling) found = found with { SpellingGuesses = Spelling.Guesses(capture.Text) };
            var channels = AiChannels.All(settings, plugins, capture.Kind);
            return (found, settings.ShowsWordCountBadge && capture.Text?.Trim() is { Length: >= 8 } text ? TextStatistics.Of(text) : (TextStatistics?)null, channels, MenuFor(capture, found, channels));
        });
        var host = await website;
        Hunt.Log($"bar ready epoch={epoch} mine={mine}");
        if (mine != epoch) return;
        CloseBar();
        LastSelection = new(DateTimeOffset.Now, capture.Source, capture.AppName ?? L("Unknown App", "未知应用"), capture.AppId ?? "-", capture.Summary,
            analysis.Tags.ToList() is { Count: > 0 } tags ? string.Join(" · ", tags) : L("Plain Text", "普通文本"), capture.IsEditable, latency);
        var actions = Bar.Build(capture, analysis, settings, plugins);
        if (actions.Count == 0 && capture.Source != CaptureSource.BrushOcr) return;

        BarWindow window = null!;
        var model = new BarModel
        {
            Capture = capture, Settings = settings, Actions = actions, AiMenu = menu, Channels = channels, Material = Recipient.Material(capture.Text, false), Statistics = statistics,
            Run = what => Perform(what, window.Capture, analysis), CopyStatistics = () => Ui.Go(() => CopyStatistics(window.Capture.Text ?? "")), Extras = isSelection ? () => BarExtras(window) : null
        };
        var card = capture.Source != CaptureSource.BrushOcr ? null : new TextCard(capture.Text ?? "", settings.ActiveOcr.Id == OcrProvider.OnDeviceId ? null : settings.ActiveOcr.DisplayName, edited =>
        {
            window.Capture = window.Capture with { Text = edited };
            History.SetText(capture.Id, edited);
        }, capture.FallbackImagePath is null ? null : () => ShowRegion(window.Capture), CloseBar);
        var (area, scale) = (Screens.AreaAt(capture.Anchor.Middle()), Screens.ScaleAt(capture.Anchor.Middle()));
        var source = new AppWindow((HWND)(capture.Origin?.Window ?? 0));
        window = new(model, isByKeyboard, new(capture.Anchor, area, scale), card) { Website = host, Places = PlacesOf(capture, host) };
        if (isSelection) PutInPlace(window);
        // An app's own popup that is already there is avoided from the start: a bar that comes up and then jumps looks like two.
        if (isSelection && source.Exists) window.Obstacles = AppPopups.Over(source, capture.Anchor, scale);
        window.Moved = start => Dragged(window, start);
        window.PreviewMouseDown += (_, _) => EndAdjusting();
        window.Gone += () => { Hunt.Log("bar gone " + Environment.StackTrace.Split('\n').Skip(3).Take(4).Aggregate("", (a, b) => a + " < " + b.Trim())); Input.WatchKeys("bar", false); if (bar == window) bar = null; };
        bar = window;
        // Any key means that the user goes on writing.
        Input.WatchKeys("bar", true);
        window.Appear(capture.Anchor.Middle());
        Hunt.Log($"bar appears at {window.Frame} leaving={window.IsLeaving}");

        if (isSelection && source.Exists) Ui.Go(() => KeepClear(window, source));
        if (isSelection && host is null && category == AppCategory.BrowserOrReader) Ui.Go(async () => window.Website = await WebsiteOf(capture));
        Ui.Go(() => ImprovePick(window, analysis, plugins));
    }

    private static List<string> PlacesOf(Capture capture, string? website) => [.. new[] { website is null ? null : AppRule.WebsitePrefix + website, capture.AppId ?? capture.AppName }.OfType<string>()];

    private AiMenu MenuFor(Capture capture, ContentAnalysis analysis, IReadOnlyList<AiChannel> channels) =>
        AiMenu.Build(capture.Kind, capture.Text, capture.IsEditable, AppCategories.Of(capture.AppId), analysis, Settings.PromptActions, RewriterFor(capture, channels)?.Title);

    /// Who can rewrite this selection where it is.
    private AiChannel? RewriterFor(Capture capture, IReadOnlyList<AiChannel> channels) => capture is { IsEditable: true, Origin: not null } ? channels.ForRewrite(Settings) : null;

    /// Asks the user's own model what fits this text, when the rules had nothing to say. It only moves the one slot that follows the content.
    private async Task ImprovePick(BarWindow window, ContentAnalysis analysis, IReadOnlyList<Plugin> plugins)
    {
        var settings = Settings;
        if (!settings.SmartDetection.IsEnabled || settings.SmartDetection.AiRecognition == AiRecognition.Off || settings.ActiveApi is not { } api
            || Bar.AiRequest(window.Capture, analysis, window.Model.Actions, settings, plugins) is not { } request) return;
        await Task.Delay(300); // a bar that is closed right away never reaches the model
        if (window.IsLeaving) return;
        var picks = await ActionRecognizer.Recognize(request, api);
        if (picks.Count == 0 || window.IsLeaving) return;
        var better = Bar.Build(window.Capture, analysis, settings, plugins, picks);
        if (!better.Select(a => a.Id).SequenceEqual(window.Model.Actions.Select(a => a.Id))) window.Replace(better);
    }

    // MARK: The ••• menu

    private async Task CopyStatistics(string text)
    {
        var report = await Task.Run(() => TextStatistics.Of(text).Report);
        Copy(report, report, "hash", 3);
    }

    private List<MenuEntry> BarExtras(BarWindow window)
    {
        var (capture, summon) = (window.Capture, Settings.Shortcut(ShortcutAction.KeyboardSummon)?.ToString() ?? L("the shortcut", "快捷键"));
        List<MenuEntry> entries = [];
        if (Settings.Placement(window.Places).Key is { } key)
        {
            if (key != Settings.Everywhere) entries.Add(new(L("Use This Position in All Apps", "所有 App 都用这个位置"), "monitor", () =>
            {
                Store.Change(s => s.BarPlacements = new Dictionary<string, BarPlacement> { [Settings.Everywhere] = window.Spot.Placement });
                freeSides.Clear();
                Toast.Show(L("The bar now shows here in every app", "所有 App 都会用这个位置"), icon: "pin");
                PutInPlace(window);
                window.MoveTo(window.Spot.Frame(window.Frame.Size));
            }));
            entries.Add(new(L("Reset Bar Position", "动作栏恢复默认位置"), "rotate-ccw", () =>
            {
                Store.Change(s => s.BarPlacements = s.BarPlacements.Where(p => p.Key != key).ToDictionary());
                foreach (var place in window.Places) freeSides.Remove(place);
                PutInPlace(window);
                window.MoveTo(window.Spot.Frame(window.Frame.Size));
            }));
            entries.Add(MenuEntry.Separator);
        }
        entries.Add(new(L("Pause Auto-Popup for 15 Minutes", "暂停自动弹出 15 分钟"), "circle-pause", () =>
        {
            CloseBar();
            Store.Pause(TimeSpan.FromMinutes(15));
            Toast.Show(L($"Auto-popup paused for 15 minutes; {summon} still summons (resume anytime from the tray)", $"自动弹出已暂停 15 分钟，{summon} 仍可唤起（托盘可提前恢复）"), Toast.Kind.Info, 3.2, "circle-pause");
        }));
        if (window.Website is { } host)
        {
            var isQuiet = Settings.IsWebsiteQuiet(host);
            entries.Add(new(isQuiet ? L($"Resume Auto-Popup on {host}", $"在 {host} 恢复自动弹出") : L($"Disable Auto-Popup on {host}", $"在 {host} 停用自动弹出"), "globe", () =>
            {
                CloseBar();
                Store.Change(s => s.SetWebsiteQuiet(host, !isQuiet));
                Toast.Show(isQuiet ? L($"Auto-popup resumed on {host}", $"已在 {host} 恢复自动弹出")
                    : L($"Auto-popup disabled on {host}; press {summon} to summon, and resume from its ••• menu", $"已在 {host} 停用自动弹出，按 {summon} 仍可唤起，可在 ••• 菜单恢复"), Toast.Kind.Info, 3.2, isQuiet ? "globe" : "hand");
            }));
        }
        if (capture.AppId is { Length: > 0 } app && !Settings.IsShortcutOnly(app))
        {
            var name = capture.AppName ?? app;
            entries.Add(new(L($"Disable Auto-Popup in \"{name}\"", $"在「{name}」中停用自动弹出"), "hand", () =>
            {
                CloseBar();
                Store.Change(s => s.SetRule(app, name, r => r with { ShortcutOnly = true }));
                Toast.Show(L($"Auto-popup disabled in \"{name}\"; press {summon} to summon (resume from the tray)", $"已在「{name}」中停用自动弹出，按 {summon} 仍可唤起（托盘可恢复）"), Toast.Kind.Info, 3.2, "hand");
            }));
        }
        return entries;
    }

    // MARK: Place

    /// Where the user put it, else above the selection, or below where that was in the way.
    private void PutInPlace(BarWindow window)
    {
        var (key, placement) = Settings.Placement(window.Places);
        window.Spot.IsFixed = key is not null && key != Settings.Everywhere;
        window.Spot.Placement = !window.Spot.IsFixed && window.Places.Count > 0 && freeSides.TryGetValue(window.Places[0], out var isBelow) && isBelow != placement.IsBelow ? new() { IsBelow = isBelow, Shift = placement.Shift } : placement;
    }

    /// The user dragged it. From now on it comes up there in this app, or on this website.
    private void Dragged(BarWindow window, Rectangle start)
    {
        window.Spot.Dragged(start, window.Frame);
        window.Spot.IsFixed = true;
        window.MoveTo(window.Spot.Frame(window.Frame.Size));
        if (window.Places.Count == 0) return;
        var key = window.Places[0];
        var isFirst = !Settings.BarPlacements.ContainsKey(key);
        Store.Change(s => s.BarPlacements = new Dictionary<string, BarPlacement>(s.BarPlacements) { [key] = window.Spot.Placement });
        freeSides.Remove(key);
        var name = key.StartsWith(AppRule.WebsitePrefix) ? key[AppRule.WebsitePrefix.Length..] : window.Capture.AppName ?? key;
        if (isFirst) Toast.Show(L($"The bar will show here in \"{name}\"; reset it from its ••• menu", $"以后在「{name}」里就显示在这个位置，可在 ••• 菜单恢复"), Toast.Kind.Info, 3.2, "pin");
    }

    /// Moves the bar off an app's own popup that comes up after it. The user sees it move once at most, and the next time it starts there.
    private async Task KeepClear(BarWindow window, AppWindow source)
    {
        var (spot, anchor, watch, shown) = (window.Spot, window.Capture.Anchor, new PopupWatch(), Stopwatch.StartNew());
        // Where the user put it, it stays. When that is off the screen it is on the other side, and has to look too.
        if (spot.IsFixed && spot.IsBelow == spot.Placement.IsBelow) return;
        var scale = Screens.ScaleAt(anchor.Middle());
        foreach (var due in (int[])[60, 120, 190, 270, 370, 500, 700, 1000])
        {
            await Task.Delay(Math.Max(1, due - (int)shown.ElapsedMilliseconds));
            if (window.IsLeaving) return;
            var (frame, isFirst) = (window.Frame, !watch.HasLooked);
            List<Rectangle> areas = isFirst ? [spot.Reach(frame), spot.Across(frame)] : [spot.Reach(frame)];
            var (windows, buttons) = await Automation.Run(() => (AppPopups.Over(source, anchor, scale), watch.ReadsControls ? Automation.Buttons(areas, scale, () => !window.IsLeaving) : null));
            if (window.IsLeaving) return;
            if (watch.ReadsControls && buttons is null) watch.GotNoAnswer();
            frame = window.Frame;
            var obstacles = spot.Obstacles(watch, windows, buttons, areas, frame);
            if (!spot.Collides(frame, obstacles)) continue;
            var wasBelow = spot.IsBelow;
            var target = spot.Frame(frame.Size, obstacles);
            // Only what came after the bar is surely a popup. What was there first can be a toolbar of the page.
            if (spot.IsBelow != wasBelow && (!isFirst || spot.Collides(frame, windows)) && window.Places.Count > 0) freeSides[window.Places[0]] = spot.IsBelow;
            if (frame.Contains(Screens.Pointer) || Menu.IsOpen || Keys.IsDown(Windows.Win32.UI.Input.KeyboardAndMouse.VIRTUAL_KEY.VK_LBUTTON)) return; // never slides away from under the pointer
            window.MoveTo(target);
            return;
        }
    }
}
