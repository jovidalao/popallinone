using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Documents;
using System.Windows.Input;
using Rectangle = System.Drawing.Rectangle;

namespace PopAllInOne.App;

/// The answer of an AI or a script while it is written, and the conversation after it.
internal sealed class AnswerPanel : Panel
{
    private const double Inner = 448;

    private readonly AnswerSession session;
    private readonly Func<string, Task<bool>> replace;
    private readonly Border head = new();
    private readonly StackPanel talk = new();
    private readonly ScrollViewer scroll;
    private readonly Border waiting = new(), problem = new(), comparison = new(), buttons = new();
    private readonly Button toEnd;
    private readonly Field field;
    private readonly Button send;
    private readonly DockPanel ask;
    private readonly Dictionary<Turn, FrameworkElement> shown = [];
    private bool follows = true;

    /// `replace`: puts the answer in place of the selection. True when that worked.
    public AnswerPanel(AnswerSession session, Rectangle about, Func<string, Task<bool>> replace) : base(about, false, 420)
    {
        (this.session, this.replace) = (session, replace);
        scroll = Ui.Scroll(Ui.Column(0, talk, waiting, problem));
        scroll.MaxHeight = 340;
        scroll.ScrollChanged += (_, e) =>
        {
            if (e.ExtentHeightChange != 0 || e.ViewportHeightChange != 0) { if (follows) scroll.ScrollToEnd(); }
            else if (e.VerticalChange != 0) follows = scroll.VerticalOffset >= scroll.ScrollableHeight - 4;
            toEnd!.ShowIf(!follows && session.IsStreaming);
        };
        toEnd = Ui.Button(Ui.Row(5, Ui.Icon("arrow-down", 12), Ui.Label(L("Jump to Bottom", "回到底部"), 12, null, true, false)), () => { follows = true; scroll.ScrollToEnd(); }, "Soft", L("Jump to Bottom", "回到底部"));
        (toEnd.HorizontalAlignment, toEnd.VerticalAlignment, toEnd.Margin) = (HorizontalAlignment.Right, VerticalAlignment.Bottom, new(0, 0, 16, 6));
        toEnd.ShowIf(false);
        field = new Field(L("Ask a follow-up, press Enter to send…", "继续追问，按回车发送…"), changed: _ => ShowSend());
        send = Ui.IconButton("circle-arrow-up", L("Send Follow-Up (Enter)", "发送追问（回车）"), Send, 21, 28, Theme.AccentText);
        ask = Ui.Spread(6, field, send);
        var all = Ui.Column(12, head, new Grid { Children = { scroll, toEnd } }, comparison, ask, buttons);
        (all.Width, all.Margin) = (Inner, new(15));
        Content = Ui.Surface(all, 14);
        TakesKeyboardOnClick(all);
        session.Changed += Show_;
        Gone += () => session.Changed -= Show_;
        Show_();
    }

    protected override bool IsKey(Key key, ModifierKeys held)
    {
        if (key != Key.Return || held != ModifierKeys.None || !field.Box.IsKeyboardFocused) return base.IsKey(key, held);
        Send();
        return true;
    }

    private void Send()
    {
        if (field.Text.Trim().Length == 0 || session.IsStreaming) return;
        var question = field.Text;
        field.Text = "";
        follows = true;
        Ui.Go(() => session.FollowUp(question));
    }

    private void ShowSend() => send.IsEnabled = field.Text.Trim().Length > 0 && !session.IsStreaming;

    // MARK: What the session says

    private (string, bool, bool, bool) headShows;
    private (bool, bool, bool, bool, bool, bool) buttonsShow = (true, true, true, true, true, true);
    private string? problemShows, comparisonShows;

    /// Runs about 30 times a second while an answer comes in, so each part is only built again when it says something else.
    private void Show_()
    {
        IsPinned = session.IsPinned;
        var headNow = (session.Title + session.Badge, session.IsStreaming, session.IsPinned, session.GoesOn);
        if (headNow != headShows) { headShows = headNow; head.Child = Head(); }

        foreach (var gone in shown.Keys.Except(session.Turns).ToList()) { talk.Children.Remove(shown[gone]); shown.Remove(gone); }
        if (session.Question is { } question && talk.Children.Count == 0) talk.Children.Add(Bubble(question));
        foreach (var turn in session.Turns.Where(t => !t.IsHidden))
        {
            if (!shown.TryGetValue(turn, out var view))
            {
                view = turn.IsUser ? Bubble(turn.Text) : new MarkdownView { Width = Inner - 12, HorizontalAlignment = HorizontalAlignment.Left };
                shown[turn] = view;
                talk.Put(view, 12);
            }
            if (view is MarkdownView answer) { answer.Text = turn.Text; answer.ShowIf(turn.Text.Length > 0); }
        }

        var isWaiting = session.IsStreaming && (session.Answer.Length == 0 || session.Activity.Length > 0);
        if (isWaiting)
        {
            var words = session.Activity.Length > 0 ? session.Activity : session.Answerer.Length == 0 ? L("Waiting for the reply…", "正在等待回复…") : L($"Waiting for {session.Answerer}…", $"正在等 {session.Answerer} 回答…");
            if (waiting.Child is StackPanel { Children: [TextBlock label, ..] }) label.Text = words;
            else waiting.Child = Ui.Row(6, Ui.Label(words, 13, Theme.Secondary, false, false), new Waited(() => session.AskedAt, 13).Ink(Theme.Muted)).Pad(0, 6, 0, 6);
        }
        waiting.ShowIf(isWaiting);

        if (problemShows != session.Error)
        {
            problemShows = session.Error;
            problem.Child = session.Error is null ? null : Parts.Problem(session.Error, session.GoesOn ? Ui.Button(L("Retry", "重试"), () => Ui.Go(session.Again)) : null).Pad(0, 8, 0, 0);
        }

        var compares = session is { ShowsComparison: true, IsStreaming: false, Answer.Length: > 0, CanReplace: true } ? session.Answer : null;
        if (comparisonShows != compares)
        {
            comparisonShows = compares;
            comparison.Child = compares is null ? null : Comparison(session.Capture.Text ?? "", compares);
        }
        comparison.ShowIf(compares is not null);

        ask.ShowIf(session.GoesOn);
        ShowSend();
        var buttonsNow = (session.IsStreaming, session.Answer.Length > 0, session.IsIncomplete, session.ShowsComparison, session.GoesOn, session.Error is null);
        if (buttonsNow != buttonsShow) { buttonsShow = buttonsNow; buttons.Child = Buttons(); }
        if (session.IsStreaming) return;
        toEnd.ShowIf(false);
        AutomationProperties.SetHelpText(this, session.Error is null ? L("Answer complete", "回答完成") : "");
    }

    /// Who answers. With other AIs at hand the name opens the list to switch to one.
    private DockPanel Head()
    {
        var name = Ui.Label(session.Title, 14, null, true, false);
        FrameworkElement who = name;
        if (session is { GoesOn: true, Others.Count: > 0, OnSwitch: { } switchTo })
        {
            Button button = null!;
            button = Ui.Button(Ui.Spread(3, name, Ui.Icon("chevron-down", 11, Theme.Secondary, true)), () => Menu.Open(
                [MenuEntry.Header(L("Ask another AI instead", "换一个 AI 回答")), .. session.Others.Select(c => new MenuEntry(c.Title, c.Icon, () => switchTo(c)) { Subtitle = c.Subtitle })],
                BarView.OnScreen(button), this, button), "Quiet", L("Ask Another AI", "换一个 AI 回答")).Tip(L("Ask Another AI", "换一个 AI 回答"));
            (button.Padding, button.Margin) = (new(5, 2, 5, 2), new(-5, -2, 0, -2));
            who = button;
        }
        who.HorizontalAlignment = HorizontalAlignment.Left;
        who.MaxWidth = 210;
        var left = Ui.Row(7, Ui.Icon("sparkles", 15, Theme.AccentText), who, Parts.Pill(session.Badge.Title(), session.Badge.Color()).Tip(session.Badge.Note()));
        return Ui.Spread(4, left, session.IsStreaming ? new Spinner().Pad(0, 0, 4, 0) : null,
            Parts.Pin(session.IsPinned, L("Pin Panel · Stays open when you click elsewhere", "固定回复窗 · 点击别处不收起"), L("Unpin", "取消固定"), () => session.IsPinned = !session.IsPinned),
            CloseButton(L("Close Panel", "关闭回复窗")));
    }

    private static Border Bubble(string text)
    {
        var words = new TextBox { Style = (Style)Application.Current.FindResource("Bare"), Text = text, IsReadOnly = true, TextWrapping = TextWrapping.Wrap, FontSize = 13 };
        AutomationProperties.SetName(words, L("Your question", "你的问题"));
        return Ui.Box(words, Theme.AccentSoft, 10, new(9, 6, 9, 7)).With(b => (b.HorizontalAlignment, b.MaxWidth) = (HorizontalAlignment.Right, Inner - 40)).Pad(0, 0, 12, 0);
    }

    private DockPanel Buttons()
    {
        var hasAnswer = session.Answer.Length > 0;
        var row = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Left };
        if (session.CanReplace && session.Capture.Text is { Length: > 0 })
            row.Put(Ui.IconButton("diff", L("Compare with Original · Highlights word changes and changed amounts, dates, links, or numbers", "对比原文 · 逐词标出增删，并提醒金额、日期、链接和数字的变化"), () => session.ShowsComparison = !session.ShowsComparison, 15, 28,
                session.ShowsComparison ? Theme.AccentText : Theme.Secondary).With(b => b.IsEnabled = hasAnswer && !session.IsStreaming), 2);
        if (session is { GoesOn: true, IsStreaming: false, Error: null }) row.Put(Ui.IconButton("rotate-cw", L("Answer Again", "重新回答"), () => { follows = true; Ui.Go(session.Again); }, 15, 28), 2);

        var main = session.IsStreaming ? Labelled("circle-stop", L("Stop", "停止"), session.Stop, "Soft") : Parts.Copy(() => session.Answer, L("Copy", "复制"), size: 14).With(b => b.IsEnabled = hasAnswer);
        if (!session.CanReplace) return Ui.Spread(6, row, main);
        var put = Labelled("replace", L("Replace", "替换原文"), () => Ui.Go(async () => { if (await replace(session.Answer) && !session.IsPinned) End(); }), "Main")
            .Tip(session.IsIncomplete ? L("Replace · The reply was stopped or failed, so it cannot replace the original. Copy and paste it if you need it.", "替换原文 · 回复未完成（已停止或出错），不能直接替换；需要时可复制后手动粘贴")
                : L("Replace Original · Checks that the app, the field and the selection have not changed", "替换原文 · 先核对原应用、输入框和选中文字没有变化"));
        put.IsEnabled = hasAnswer && session is { IsStreaming: false, IsIncomplete: false };
        ToolTipService.SetShowOnDisabled(put, true);
        return Ui.Spread(6, row, main, put);
    }

    private static Button Labelled(string icon, string label, Action run, string look) =>
        Ui.Button(Ui.Row(5, Ui.Icon(icon, 14), Ui.Label(label, 12, null, true, false)), run, look, label);

    /// What a rewrite changed, word by word, with a warning when facts are different.
    internal static Border Comparison(string before, string after)
    {
        var (missing, added) = RewriteReview.FactChanges(before, after);
        string List(IReadOnlyList<string> facts) => string.Join(L(", ", "、"), facts);
        var facts = new[] { missing.Count > 0 ? L("In original, missing in reply: ", "原文有、新版没有：") + List(missing) : null, added.Count > 0 ? L("Added in reply: ", "新版新增：") + List(added) : null }.OfType<string>().ToList();
        var words = new TextBlock { FontSize = 13, TextWrapping = TextWrapping.Wrap, LineHeight = 20 };
        if (RewriteReview.Segments(before, after) is not { } segments) words.Text = L("Text is too long for word-by-word diff", "文本较长，未显示逐词差异");
        else foreach (var (kind, text) in segments.Select(s => (s.Kind, s.Text)))
        {
            var run = new Run(text);
            if (kind == RewriteReview.Kind.Inserted) { run.Background = new System.Windows.Media.SolidColorBrush(System.Windows.Media.Color.FromArgb(70, 48, 164, 108)); }
            if (kind == RewriteReview.Kind.Deleted) { run.TextDecorations = TextDecorations.Strikethrough; run.SetResourceReference(TextElement.ForegroundProperty, Theme.Bad); }
            words.Inlines.Add(run);
        }
        var scroll = Ui.Scroll(words);
        scroll.MaxHeight = 200;
        return Ui.Box(Ui.Column(6, facts.Count == 0 ? null : Ui.Row(6, Ui.Icon("triangle-alert", 13, Theme.Warning), Ui.Column(2, [.. facts.Select(f => Ui.Label(f, 12, Theme.Warning, true).With(l => l.MaxWidth = Inner - 50))])), scroll), Theme.Elevated, 8, new(10, 8, 10, 8), Theme.Hairline);
    }
}
