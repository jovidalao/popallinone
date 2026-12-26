using System.Windows;
using System.Windows.Controls;
using System.Windows.Threading;

namespace PopAllInOne.App;

/// One line at the bottom of the screen that says what happened.
internal sealed class Toast : Floating
{
    public enum Kind { Good, Info, Warning }

    private static Toast? current;
    private static string? text;
    private static DispatcherTimer? timer;

    private Toast(string message, Kind kind, string? icon)
    {
        IsHitTestVisible = false;
        var (name, color) = kind switch { Kind.Warning => ("triangle-alert", Theme.Warning), Kind.Info => ("info", Theme.AccentText), _ => ("circle-check", Theme.AccentText) };
        var label = Ui.Label(message, 13).With(l => { l.MaxWidth = 460; l.MaxHeight = 38; l.TextTrimming = TextTrimming.CharacterEllipsis; });
        Content = Ui.Surface(Ui.Row(8, Ui.Icon(icon ?? name, 15, color, true), label).Pad(14, 9, 14, 9), 18);
        System.Windows.Automation.AutomationProperties.SetLiveSetting(label, System.Windows.Automation.AutomationLiveSetting.Assertive);
        Place = size =>
        {
            var area = Screens.AreaAt(Screens.Pointer);
            return new(area.X + (area.Width - size.Width) / 2, area.Bottom - size.Height - (int)(38 * Scale), size.Width, size.Height);
        };
    }

    /// On any thread. The last one, for the tests.
    public static string? Last { get; private set; }

    public static void Show(string message, Kind kind = Kind.Good, double seconds = 2.4, string? icon = null)
    {
        if (Application.Current is not { } app) return;
        if (!app.Dispatcher.CheckAccess()) { app.Dispatcher.BeginInvoke(() => Show(message, kind, seconds, icon)); return; }
        Hide(text);
        (current, text, Last) = (new(message, kind, icon), message, message);
        current.Appear(Screens.Pointer);
        current.LetClicksThrough();
        timer = new(TimeSpan.FromSeconds(seconds), DispatcherPriority.Normal, (_, _) => Hide(message), app.Dispatcher);
    }

    public static void Warn(string message, double seconds = 3.2) => Show(message, Kind.Warning, seconds);

    /// Only if it still shows this message. A newer one stays.
    public static void Hide(string? message)
    {
        if (current is null || text != message) return;
        timer?.Stop();
        current.Leave();
        (current, text) = (null, null);
    }

}
