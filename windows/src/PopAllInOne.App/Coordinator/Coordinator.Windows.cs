using Rectangle = System.Drawing.Rectangle;

namespace PopAllInOne.App;

/// The app's own windows, what other programs ask for, and the end of everything.
internal sealed partial class Coordinator
{
    private HistoryPanel? historyPanel;
    public HistoryPanel? OpenHistory => historyPanel is { IsLeaving: false } panel ? panel : null;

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
