using System.Windows;
using Rectangle = System.Drawing.Rectangle;

namespace PopAllInOne.App;

/// The app's own windows, what other programs ask for, and the end of everything.
internal sealed partial class Coordinator
{
    private HistoryPanel? historyPanel;
    public HistoryPanel? OpenHistory => historyPanel is { IsLeaving: false } panel ? panel : null;

    private SettingsWindow? settingsWindow;

    // MARK: Settings

    /// `plugin`: the source of one, to look at and change on the page of the plugins.
    public void OpenSettings(SettingsPage page = SettingsPage.General, ServicePage? service = null, string? plugin = null)
    {
        if (settingsWindow is null)
        {
            settingsWindow = new(this);
            settingsWindow.Closed += (_, _) => settingsWindow = null;
        }
        settingsWindow.Show(page, service, plugin);
        settingsWindow.Present();
    }

    /// The user's own bar for something, to look at.
    public FrameworkElement PreviewBar(PayloadKind kind, string? text)
    {
        var capture = new Capture { Source = kind == PayloadKind.Image ? CaptureSource.BrushLasso : CaptureSource.MouseSelection, Text = text, ImagePath = kind == PayloadKind.Image ? "" : null };
        var analysis = ContentDetector.Analyze(text ?? "", Settings.SmartDetection);
        var bar = new BarView(new() { Capture = capture, Settings = Settings, Actions = Bar.Build(capture, analysis, Settings, [.. Plugins.Usable]) }).Pad(2, 2, 2, 2);
        return Ui.Surface(bar, 13).With(s => (s.IsHitTestVisible, s.HorizontalAlignment) = (false, HorizontalAlignment.Center));
    }

    // MARK: The history

    private void ToggleHistory() { if (OpenHistory is { } open) open.Leave(); else ShowHistory(); }

    /// `over`: the window it belongs to. Otherwise it opens under the pointer.
    public void ShowHistory(Rectangle? over = null)
    {
        OpenHistory?.Leave();
        History.Trim(DateTimeOffset.UtcNow);
        var panel = historyPanel = new(History, Store, new(
            item => Ui.Go(() => Replay(item)), items => Ui.Go(() => SaveToNote(items)),
            // The words of a brush stroke have the picture they were read from.
            item => PinPicture(item with { ImagePath = item.ImagePath ?? item.FallbackImagePath }, null),
            link => Shell.Open(link.AbsoluteUri), () => OpenSettings(SettingsPage.History)), over);
        panel.Gone += () => { if (historyPanel == panel) historyPanel = null; };
        panel.Appear(Screens.Pointer);
    }
}
