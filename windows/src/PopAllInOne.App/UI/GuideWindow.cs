using System.Windows;
using System.Windows.Controls;

namespace PopAllInOne.App;

internal sealed class GuideWindow : FramedWindow
{
    private readonly Coordinator app;
    private int step;

    public GuideWindow(Coordinator app)
    {
        this.app = app;
        (Title, Width, Height, MinWidth, MinHeight, WindowStartupLocation, Icon) = (L("Welcome to PopAllInOne", "欢迎使用 PopAllInOne"), 680, 500, 580, 430, WindowStartupLocation.CenterScreen, SettingsWindow.Picture);
        Page();
        Closed += (_, _) => { if (!app.Settings.HasCompletedOnboarding) app.Store.Change(s => s.HasCompletedOnboarding = true); };
    }

    private void Page()
    {
        var key = app.Settings.Shortcut(ShortcutAction.SmartBrush)?.ToString() ?? L("Screen Brush in the tray", "托盘菜单中的屏幕画笔");
        var heading = step switch
        {
            0 => L("Select text to get started", "选中文字，动作就在手边"),
            1 => L("Highlight words or circle a picture", "涂抹取字，画圈截图"),
            _ => L("Find PopAllInOne in the system tray", "在任务栏托盘找到 PopAllInOne")
        };
        var text = step switch
        {
            0 => L("Select a phrase to copy it, translate it or ask a question. Hold Alt to keep the bar hidden.", "划选一段文字即可复制、翻译或提问。按住 Alt 划选可以暂时隐藏动作栏。"),
            1 => L($"Use {key} to start. Draw once and release. Press Esc to cancel.", $"用 {key} 唤起画笔，画完松手即可。按 Esc 取消。"),
            _ => L("Open History, pause automatic popups or change settings from the tray. Choose how selections are read on this PC.", "从托盘打开历史、暂停自动弹出或修改设置。在这里选择本机的取词方式。")
        };
        var selection = L("Show Action Bar on Selection", "划词自动弹出动作栏");
        var fallback = L("Use Simulated Copy When Needed", "必要时模拟复制取词");
        FrameworkElement stage = step switch
        {
            0 => Scene.Selection(words => app.PreviewBar(PayloadKind.Text, words), true).Play(),
            1 => Scene.Brush(true).Play(),
            _ => Ui.Box(Ui.Column(14, Ui.Spread(12, Ui.Label(selection), Ui.Switch(selection, app.Settings.IsSelectionEnabled, v => app.Store.Change(s => s.IsSelectionEnabled = v))),
                Ui.Line(), Ui.Spread(12, Ui.Label(fallback), Ui.Switch(fallback, app.Settings.GlobalAllowSimulatedCopy, v => app.Store.Change(s => s.GlobalAllowSimulatedCopy = v))),
                Ui.Label(L("The clipboard is restored, but Windows clipboard history (Win+V) may keep a copy.", "剪贴板会恢复，但 Windows 剪贴板历史记录（Win+V）可能留下副本。"), 12, Theme.Secondary)), Theme.Card, 12, new(20), Theme.Hairline)
        };
        var next = Ui.Button(step == 2 ? L("Done", "完成") : L("Next", "下一步"), () => { if (step == 2) Close(); else { step++; Page(); } }, "Main");
        next.IsDefault = true;
        var buttons = Ui.Spread(10, Ui.Label($"{step + 1} / 3", 12, Theme.Secondary),
            step == 0 ? null : Ui.Button(L("Back", "上一步"), () => { step--; Page(); }, "Quiet"), next);
        DockPanel.SetDock(buttons, Dock.Bottom);
        Content = new DockPanel
        {
            Margin = new(32, 24, 32, 22),
            Children = { buttons, Ui.Scroll(Ui.Column(16,
                Ui.Row(10, new Image { Source = SettingsWindow.Picture, Width = 32, Height = 32 }, new Wordmark(17)),
                Ui.Label(heading, 22, null, true), Ui.Label(text, 14, Theme.Secondary), stage)) }
        };
    }
}
