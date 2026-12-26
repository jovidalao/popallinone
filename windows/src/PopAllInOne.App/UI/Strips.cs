using System.Globalization;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using Windows.Win32.UI.Input.KeyboardAndMouse;
using Rectangle = System.Drawing.Rectangle;

namespace PopAllInOne.App;

/// Under a selection that is about to be replaced: how far it is, a way to stop it, and a click that opens the full window.
internal sealed class WorkStrip : Floating
{
    /// `Count`: characters so far. `Since`: when somebody was asked.
    public sealed record State(string Status, string? Error, int Count, DateTime? Since = null);

    private readonly Func<State> state;
    private readonly Action cancel;
    private readonly Action? open;
    private readonly string openTip, cancelTip;
    private readonly Border words = new();
    private volatile bool isRunning = true;
    private (bool, string)? shows;
    private TextBlock? count;

    public WorkStrip(Rectangle about, Func<State> state, Action cancel, Action? open, string openTip, string? cancelTip = null)
    {
        (this.state, this.cancel, this.open, this.openTip, this.cancelTip) = (state, cancel, open, openTip, cancelTip ?? L("Cancel (Esc)", "取消（Esc）"));
        CanBeMoved = true;
        var middle = about.Middle();
        Place = new PanelPlace(about, Screens.AreaAt(middle), Screens.ScaleAt(middle)).Frame;
        var close = Ui.IconButton("x", this.cancelTip, cancel, 11, 22).Unfocusable();
        Ui.SetCorner(close, new(11));
        var row = Ui.Spread(0, words);
        DockPanel.SetDock(close, Dock.Left);
        row.Children.Insert(0, close);
        (row.Width, row.Margin) = (290, new(4));
        Content = Ui.Surface(row, 16);
        ContentRendered += (_, _) => { if (!IsLeaving) KeyTakers.Add(this); };
        Refresh();
    }

    public void Refresh()
    {
        var now = state();
        isRunning = now.Error is null;
        if (shows != (isRunning, now.Error ?? now.Status))
        {
            shows = (isRunning, now.Error ?? now.Status);
            count = Ui.Label("", 11, Theme.Secondary, false, false);
            var text = Ui.Label(now.Error ?? now.Status, 12, null, false, false);
            AutomationProperties.SetLiveSetting(text, AutomationLiveSetting.Polite);
            var line = Ui.Spread(6, Ui.Spread(0, text).With(d =>
            {
                FrameworkElement sign = isRunning ? new Spinner(12) : Ui.Icon("triangle-alert", 12, Theme.Warning);
                sign.Margin = new(0, 0, 6, 0);
                DockPanel.SetDock(sign, Dock.Left);
                d.Children.Insert(0, sign);
            }), isRunning ? count : open is null ? null : Ui.Icon("chevron-right", 11, Theme.Secondary), isRunning && now.Since is not null ? new Waited(() => state().Since ?? DateTime.UtcNow, 11).Ink(Theme.Secondary) : null);
            var button = Ui.Button(line, () => open?.Invoke(), "Quiet", now.Error ?? now.Status).Unfocusable();
            (button.HorizontalContentAlignment, button.Height, button.Padding) = (HorizontalAlignment.Stretch, 22, new(6, 0, 6, 0));
            Ui.SetCorner(button, new(11));
            words.Child = button.Tip(now.Error ?? openTip);
        }
        count!.Text = now.Count > 0 ? now.Count.ToString(CultureInfo.CurrentCulture) : "";
        if (now.Count > 0) AutomationProperties.SetName(count, L($"{now.Count} characters", $"{now.Count} 个字符"));
    }

    /// What is running goes on: only Esc or the cross stops it. A failed one has nothing more to say.
    public override void Away(bool isKey) { if (!isRunning) cancel(); }
    public override bool WantsKey(VIRTUAL_KEY key, KeyModifiers held) => key == VIRTUAL_KEY.VK_ESCAPE && held == 0;
    public override void OnKey(VIRTUAL_KEY key, KeyModifiers held) => cancel();
}

/// Up while something is read aloud: pause, speed, stop.
internal sealed class SpeechStrip : Floating
{
    private readonly SpeechPlayer player;
    private readonly Border row = new() { Padding = new(3) };

    public SpeechStrip(SpeechPlayer player, Rectangle about)
    {
        this.player = player;
        CanBeMoved = true;
        var middle = about.Middle();
        Place = new PanelPlace(about, Screens.AreaAt(middle), Screens.ScaleAt(middle)).Frame;
        Content = Ui.Surface(row, 16);
        player.Changed += Refresh;
        Gone += () => player.Changed -= Refresh;
        Refresh();
    }

    private void Refresh()
    {
        if (!player.IsActive) { Leave(); return; }
        var speed = player.Speed.ToString(CultureInfo.CurrentCulture);
        var pause = player.IsLoading ? (FrameworkElement)new Border { Width = 28, Height = 24, Child = new Spinner(12).With(s => s.HorizontalAlignment = HorizontalAlignment.Center) }
            : Round(Ui.IconButton(player.IsPaused ? "play" : "pause", player.IsPaused ? L("Resume", "继续") : L("Pause", "暂停"), player.TogglePause, 12, 24)).With(b => b.Width = 28);
        // One click, one step faster. After the fastest it is back to normal.
        var faster = Round(Ui.Button(Ui.Label(speed + "×", 12, null, true, false), player.NextSpeed, "Quiet", L($"Reading speed {speed} times", $"朗读速度 {speed} 倍")).Tip(L("Reading Speed", "朗读速度"))).With(b => (b.Width, b.Height, b.Padding) = (44, 24, default));
        row.Child = Ui.Row(2, pause, faster, Round(Ui.IconButton("x", L("Stop Reading", "停止朗读"), player.Stop, 11, 24)).With(b => b.Width = 28));
    }

    private static Button Round(Button button) { Ui.SetCorner(button, new(12)); return button.Unfocusable(); }
}
