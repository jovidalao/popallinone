using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using Rectangle = System.Drawing.Rectangle;

namespace PopAllInOne.App;

/// The last look before something goes to an AI: what is asked, what goes along, and who answers.
internal sealed class QuestionPanel : Panel
{
    private readonly QuestionSession session;
    private readonly Action<AiChannel> picked;
    private readonly Action sent;
    private readonly StackPanel actions = new() { Orientation = Orientation.Horizontal };
    private readonly Border foot = new();
    private readonly Field field;
    private bool isSent;

    /// `picked`: the user chose who answers.
    public QuestionPanel(QuestionSession session, Rectangle about, Action<AiChannel> picked, Action sent) : base(about, true, 260)
    {
        (this.session, this.picked, this.sent) = (session, picked, sent);
        field = new Field(session.Hint, session.Text, text => { if (session.Text != text) session.Text = text; }, 8, 14, false);
        AutomationProperties.SetName(field.Box, session.Channel is null ? session.Hint : L("What to Ask", "要问的内容"));
        var all = Ui.Column(8, session.Actions.Count > 0 ? actions : null, field.Pad(5, 3, 5, 0), foot);
        (all.Width, all.Margin) = (384, new(8));
        Content = Ui.Surface(all, 12);
        session.Changed += Show_;
        Gone += () => session.Changed -= Show_;
        Show_();
        Loaded += (_, _) =>
        {
            field.Box.Focus();
            // What was typed in the list of the bar may be pinyin: selected, so that typing on replaces it. An instruction gets the cursor at its end.
            if (session.Action is null) field.Box.SelectAll(); else field.Box.CaretIndex = field.Box.Text.Length;
        };
    }

    /// Half a question stays: the user may be looking something up for it.
    public override void Away(bool isKey) { if (!session.IsOwnWording) Leave(); }

    protected override bool IsKey(Key key, ModifierKeys held)
    {
        if (key == Key.Escape && held == ModifierKeys.None) { End(); return true; }
        if (key != Key.Return) return base.IsKey(key, held);
        if (held is ModifierKeys.Shift or ModifierKeys.Alt) { field.Box.SelectedText = "\n"; field.Box.CaretIndex += 1; return true; }
        if (held == ModifierKeys.None) { Send(); return true; }
        return false;
    }

    private void Send()
    {
        if (!session.CanSend || isSent) return;
        isSent = true;
        Leave();
        sent();
    }

    private void Show_()
    {
        field.Text = session.Text;
        actions.Children.Clear();
        foreach (var action in session.Offered)
        {
            var isChosen = session.Action?.Id == action.Id;
            var one = Chip(Ui.Label(action.DisplayTitle, 12, isChosen ? Theme.AccentText : Theme.Secondary, isChosen, false), () => Pick(action), action.DisplayTitle);
            one.SetResourceReference(BackgroundProperty, isChosen ? Theme.AccentSoft : Theme.Elevated);
            AutomationProperties.SetItemStatus(one, isChosen ? L("Selected", "已选中") : "");
            actions.Put(one, 4);
        }
        var more = session.More.ToList();
        if (more.Count > 0)
        {
            Button button = null!;
            button = Chip(Ui.Icon("more-horizontal", 13, Theme.Secondary), () => Menu.Open([.. more.Select(a => new MenuEntry(a.DisplayTitle, a.SymbolName, () => Pick(a)))], BarView.OnScreen(button), this, button), L("More AI Actions", "更多 AI 动作"));
            actions.Put(button.Tip(L("More AI Actions", "更多 AI 动作")), 4);
        }
        foot.Child = Foot();
    }

    private static Button Chip(object content, Action run, string name) => Ui.Button(content, run, "Quiet", name).With(b => { (b.Height, b.Padding) = (24, new(9, 0, 9, 0)); Ui.SetCorner(b, new(12)); });

    private void Pick(PromptAction action)
    {
        session.Pick(action);
        field.Box.CaretIndex = field.Box.Text.Length;
        field.Box.Focus();
    }

    private StackPanel Foot()
    {
        FrameworkElement? along = null;
        if (session.Channel is not null && session.Material.Length > 0)
        {
            along = Ui.Spread(0, Ui.Label(session.Excerpt, 11, Theme.Muted, false, false)).With(d =>
            {
                var what = Ui.Row(6, Ui.Icon(session.Excerpt.Length == 0 ? "image" : "quote", 12, Theme.Secondary), Ui.Label(session.Material, 11, Theme.Secondary, false, false)).Pad(0, 0, 6, 0);
                DockPanel.SetDock(what, Dock.Left);
                d.Children.Insert(0, what);
            }).Pad(6, 0, 6, 0);
            AutomationProperties.SetName(along, L($"Goes along: {session.Material}", $"一起发送：{session.Material}"));
        }
        UIElement left = new Border();
        if (session.Channel is { } channel)
        {
            Button button = null!;
            button = Chip(Ui.Row(5, Menu.Badge(channel.Icon, 12), Ui.Label(channel.Title, 12, null, false, false).With(l => l.MaxWidth = 190), Ui.Icon("chevron-down", 10, Theme.Secondary)), () => Menu.Open(
                [.. session.Channels.Select(c => new MenuEntry(c.Title, c.Icon, () => { session.Channel = c; picked(c); field.Box.Focus(); }) { Subtitle = c.Subtitle, IsChecked = c.Id == channel.Id })],
                BarView.OnScreen(button), this, button), L($"Send to {channel.Title}", $"发给 {channel.Title}")).Tip(L($"Send to {channel.Title}", $"发给 {channel.Title}") + " · " + channel.Subtitle);
            button.HorizontalAlignment = HorizontalAlignment.Left;
            left = button;
        }
        var send = Ui.IconButton("circle-arrow-up", L("Send (Enter)", "发送（回车）"), Send, 21, 28, Theme.AccentText);
        send.IsEnabled = session.CanSend;
        return Ui.Column(6, along, Ui.Spread(6, left, session.OnlyFillsIn ? Ui.Label(L($"Only fills in {session.Channel!.Title}", $"只填入 {session.Channel!.Title}，不发送"), 11, Theme.Secondary, false, false) : null, send));
    }
}
