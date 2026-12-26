using System.Globalization;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using Rectangle = System.Drawing.Rectangle;

namespace PopAllInOne.App;

/// What the translation window hands over to the rest of the app.
internal sealed record TranslationActions(Action<string> Speak, Action<string> Explain, Action Save, Func<string, Task<bool>> Replace, Func<string> NoteName);

/// A translation, with the original above it, other engines below it and the way back into the selection.
internal sealed class TranslationPanel : Panel
{
    private const string SizeKey = "translation.fontSize";
    private static readonly double[] Sizes = [12, 13, 14, 15, 16, 17, 20, 22];
    private const double DefaultSize = 14;

    private readonly TranslationSession session;
    private readonly SettingsStore store;
    private readonly TranslationActions actions;
    private readonly Border head = new(), result = new(), back = new(), foot = new();
    private readonly StackPanel others = new(), below;
    private readonly Field source;
    private readonly Button original;
    private readonly DockPanel edit;
    private readonly Button translate;
    private readonly Dictionary<string, (string Key, FrameworkElement View)> rows = [];
    private double size = double.TryParse(Remembered.Get(SizeKey), CultureInfo.InvariantCulture, out var saved) && Sizes.Contains(saved) ? saved : DefaultSize;
    private object? headShows, resultShows, backShows, footShows;

    public TranslationSession Session => session;

    public TranslationPanel(TranslationSession session, SettingsStore store, Rectangle about, TranslationActions actions, bool takesFocus) : base(about, takesFocus, 360)
    {
        (this.session, this.store, this.actions) = (session, store, actions);
        source = new Field(L("Type or paste text to translate", "输入或粘贴要翻译的文字"), session.Source, text => { if (session.Source != text) session.Source = text; }, session.IsInput ? 9 : 6, session.IsInput ? size : 12, false);
        if (session.IsInput) source.Box.MinHeight = Math.Ceiling(size * 1.45 * 3);
        original = Ui.Button(new Border(), () => session.ShowsSource = !session.ShowsSource, "Quiet", L("Original", "原文"));
        (original.HorizontalContentAlignment, original.Padding, original.Margin) = (HorizontalAlignment.Stretch, new(3, 1, 3, 1), new(-3, -1, -3, -1));
        translate = Ui.Button(L("Translate (Enter)", "翻译（回车）"), Run, "Link").With(b => b.FontSize = 12);
        edit = Ui.Spread(6, Ui.Label(L("Shift+Enter: New Line", "Shift+回车 换行"), 11, Theme.Muted, false, false), translate);
        var from = Ui.Box(Ui.Column(5, session.IsInput ? null : original, source, edit), Theme.Elevated, 8, session.IsInput ? new(9) : new(9, 6, 9, 6), Theme.Hairline);
        below = Ui.Column(10, result, back, others, Ui.Line(), foot);
        var all = Ui.Column(10, head, from, below);
        (all.Width, all.Margin) = (392, new(13));
        Content = Ui.Surface(all, 14);
        TakesKeyboardOnClick(all);
        session.Changed += Show_;
        store.Changed += OnSettings;
        Gone += () => { session.Changed -= Show_; store.Changed -= OnSettings; };
        if (session.IsInput) Loaded += (_, _) => { source.Box.Focus(); source.Box.CaretIndex = source.Box.Text.Length; };
        Show_();
    }

    private void OnSettings() => Dispatcher.BeginInvoke(Show_);
    private void Run() => Ui.Go(session.Run);

    protected override bool IsKey(Key key, ModifierKeys held)
    {
        if (key == Key.Return && source.Box.IsKeyboardFocused && held == ModifierKeys.None) { Run(); return true; }
        if (key == Key.Return && source.Box.IsKeyboardFocused && held == ModifierKeys.Shift) { source.Box.SelectedText = "\n"; source.Box.CaretIndex += 1; return true; }
        // Ctrl+Enter replaces. After an edit the new text comes first.
        if (key == Key.Return && held == ModifierKeys.Control) { if (session.HasNewText) Run(); else if (session is { CanReplace: true, CanUse: true }) Replace(); return true; }
        if ((held & ~ModifierKeys.Shift) == ModifierKeys.Control)
            switch (key)
            {
                case Key.R: Run(); return true;
                case Key.P: session.IsPinned = !session.IsPinned; return true;
                case Key.S: if (session.CanUse) actions.Save(); return true;
                case Key.OemPlus or Key.Add: Resize(1); return true;
                case Key.OemMinus or Key.Subtract: Resize(-1); return true;
                case Key.D0 or Key.NumPad0: Resize(0); return true;
            }
        return base.IsKey(key, held);
    }

    private void Resize(int step)
    {
        size = step == 0 ? DefaultSize : Sizes[Math.Clamp(Array.IndexOf(Sizes, size) + step, 0, Sizes.Length - 1)];
        Remembered.Set(SizeKey, size.ToString(CultureInfo.InvariantCulture));
        if (session.IsInput) source.Box.FontSize = size;
        (resultShows, backShows) = (null, null);
        rows.Clear();
        Show_();
    }

    private void Replace() => Ui.Go(async () => { if (await actions.Replace(session.Replacement) && !session.IsPinned) End(); });

    // MARK: What the session says

    private void Show_()
    {
        if (IsLeaving) return;
        IsPinned = session.IsPinned;
        var settings = store.Current;
        var engine = settings.TranslationProviders.FirstOrDefault(p => p.Id == session.Engine)?.DisplayName ?? L("Engine", "引擎");
        var engines = session.Engines;
        Update(ref headShows, (session.Detected, session.ChosenSource, session.ChosenTarget, session.Target, session.TranslatedSource.Length == 0, engine, engines.Count, session.IsPinned, settings.TranslationPair), () => head.Child = Head(engine, engines, settings.TranslationPair));

        source.ShowIf(session.ShowsSource);
        source.Text = session.Source;
        edit.ShowIf(session.ShowsSource && (session.IsInput || session.HasNewText));
        translate.IsEnabled = session.HasNewText && session.Source.Trim().Length > 0;
        original.Content = Ui.Spread(0, session.ShowsSource ? new Border() : Ui.Label(session.Source.ReplaceLineEndings(" "), 12, Theme.Muted, false, false)).With(d =>
        {
            var title = Ui.Row(4, Ui.Icon(session.ShowsSource ? "chevron-down" : "chevron-right", 11, Theme.Muted), Ui.Label(L("Original", "原文"), 11, Theme.Secondary, true, false)).Pad(0, 0, 7, 0);
            DockPanel.SetDock(title, Dock.Left);
            d.Children.Insert(0, title);
        });

        // An empty input window is only the field: nothing to show, nothing to press.
        below.ShowIf(session.TranslatedSource.Length > 0);
        if (session.TranslatedSource.Length == 0) return;

        Update(ref resultShows, (session.Error, session.IsTranslating && session.Text.Length == 0, session.Error is null ? session.Text : null), () => result.Child =
            session.Error is { } error ? Parts.Problem(error, Ui.Button(L("Retry", "重试"), Run).Tip(L("Translate Again (Ctrl+R)", "重新翻译（Ctrl+R）")))
            : session.IsTranslating && session.Text.Length == 0 ? Ui.Row(8, new Spinner(), Ui.Label(L("Translating…", "正在翻译…"), 13, Theme.Secondary)).Pad(2, 8, 2, 8)
            : Words(session.Text, size, null, 260, 168, L("Translation", "译文")).Pad(0, 2, 0, 2));
        result.Opacity = session.HasNewText ? 0.45 : 1; // belongs to the text before the edit

        Update(ref backShows, (session.Back is null, session.Back?.IsRunning, session.Back?.Text), () => back.Child = session.Back is { } b ? Box(
            Ui.Spread(4, Ui.Row(5, Ui.Label(L("Back-Translation Check", "回译校验"), 11, Theme.Secondary, true, false), b.IsRunning ? new Spinner(11) : null), Ui.IconButton("x", L("Dismiss Back-Translation", "收起回译"), session.CloseBack, 11, 18)),
            b.Text is null ? null : Words(b.Text, size - 1, Theme.Secondary, 360, 160, L("Back-Translation Check", "回译校验"))) : null);
        back.ShowIf(session.Back is not null);

        ShowOthers(session.OtherEngines);
        Update(ref footShows, (session.CanUse, actions.NoteName()), () => foot.Child = Foot());
    }

    private static void Update(ref object? shown, object now, Action build)
    {
        if (now.Equals(shown)) return;
        shown = now;
        build();
    }

    /// [Source] → [Target] … [Engine] [pin] [x]
    private DockPanel Head(string engine, IReadOnlyList<TranslationProvider> engines, TranslationPair pair)
    {
        Button Language(string title, string auto, string tip, TranslationLanguage chosen, Action<TranslationLanguage> pick)
        {
            Button button = null!;
            button = Chip(title, null, () => Menu.Open([.. Enum.GetValues<TranslationLanguage>().Select(l => new MenuEntry(l == TranslationLanguage.Auto ? auto : l.Title(), null, () => { pick(l); Run(); }) { IsChecked = l == chosen })], BarView.OnScreen(button), this, button));
            return button.Tip(tip);
        }
        var left = new TightRow(4,
            Language(session.ChosenSource == TranslationLanguage.Auto ? Languages.NameOfCode(session.Detected) : session.ChosenSource.Title(), L("Auto-Detect", "自动检测"), L("Language of the original · Choose it here if it was detected wrong", "原文语言 · 识别错了可在这里更正"),
                session.ChosenSource, l => session.ChosenSource = l),
            Ui.Icon("arrow-right", 11, Theme.Muted),
            Language(session.ChosenTarget == TranslationLanguage.Auto && session.TranslatedSource.Length == 0 ? L("Auto", "自动") : session.Target.Title(), L($"Auto ({pair.First.Title()} ⇄ {pair.Second.Title()})", $"自动（{pair.First.Title()} ⇄ {pair.Second.Title()}）"),
                L("Translate into", "翻译成"), session.ChosenTarget, l => session.ChosenTarget = l));
        Button? choose = null;
        if (engines.Count > 0)
            // Only for this window. The one from the settings stays the default.
            choose = Chip(engine, Theme.AccentText, () => Menu.Open([.. engines.Select(e => new MenuEntry(e.DisplayName, null, () => { session.Engine = e.Id; Run(); }) { IsChecked = e.Id == session.Engine })], BarView.OnScreen(choose!), this, choose))
                .Tip(L("Switch Engine · Ctrl+R translates again", "切换引擎 · Ctrl+R 重新翻译"));
        return Ui.Spread(3, left, choose, Parts.Pin(session.IsPinned, L("Pin (Ctrl+P) · Stays open when you click elsewhere", "固定（Ctrl+P）· 点击别处不收起"), L("Unpin (Ctrl+P)", "取消固定（Ctrl+P）"), () => session.IsPinned = !session.IsPinned),
            CloseButton(L("Close Translation Panel", "关闭翻译窗")));
    }

    private static Button Chip(string title, string? color, Action run) =>
        Ui.Button(Ui.Spread(3, Ui.Label(title, 12, color, true, false), Ui.Icon("chevron-down", 10, color ?? Theme.Secondary)), run, "Quiet", title).With(b =>
        {
            (b.Padding, b.MaxWidth, b.HorizontalContentAlignment) = (new(8, 2, 6, 3), 150, HorizontalAlignment.Stretch);
            b.SetResourceReference(BackgroundProperty, Theme.Elevated);
            Ui.SetCorner(b, new(11));
        });

    /// Text to select from. A long one scrolls instead of being cut.
    private static TextBox Words(string text, double size, string? color, int scrollsAbove, double height, string name)
    {
        var words = new TextBox { Style = (Style)Application.Current.FindResource("Bare"), Text = text, IsReadOnly = true, TextWrapping = TextWrapping.Wrap, FontSize = size };
        if (color is not null) words.SetResourceReference(ForegroundProperty, color);
        System.Windows.Documents.Block.SetLineHeight(words, Math.Round(size * 1.55));
        AutomationProperties.SetName(words, name);
        if (text.Length <= scrollsAbove && text.Count(c => c == '\n') <= 6) return words;
        (words.Height, words.VerticalScrollBarVisibility) = (height * size / DefaultSize, ScrollBarVisibility.Auto);
        return words;
    }

    private static Border Box(params UIElement?[] parts) => Ui.Box(Ui.Column(4, parts), Theme.Elevated, 8, new(9, 6, 9, 6), Theme.Hairline);

    /// Other engines: closed until the user opens one, then open in every later translation too.
    private void ShowOthers(IReadOnlyList<TranslationProvider> engines)
    {
        List<FrameworkElement> views = [];
        foreach (var engine in engines)
        {
            var (side, isOpen) = (session.SideOf(engine), engine.StaysOpen == true);
            var key = $"{engine.DisplayName}|{isOpen}|{side?.IsRunning}|{side?.Error}|{side?.Text}|{session.HasNewText}";
            if (!rows.TryGetValue(engine.Id, out var row) || row.Key != key)
            {
                var title = Ui.Button(Ui.Row(5, Ui.Icon(isOpen ? "chevron-down" : "chevron-right", 11, Theme.Muted), Ui.Label(engine.DisplayName, 11, Theme.Secondary, true, false), side?.IsRunning == true && isOpen ? new Spinner(11) : null), () => session.Toggle(engine), "Quiet", engine.DisplayName)
                    .Tip(isOpen ? L("Collapse · No longer translates by itself", "收起 · 以后不再自动翻译") : L($"Translate with {engine.DisplayName} · Next time too", $"用 {engine.DisplayName} 翻译 · 以后也自动翻译"));
                (title.HorizontalContentAlignment, title.Padding, title.Margin) = (HorizontalAlignment.Left, new(3, 1, 3, 1), new(-3, -1, 0, -1));
                AutomationProperties.SetItemStatus(title, isOpen ? L("Expanded", "已展开") : L("Collapsed", "已收起"));
                UIElement? text = !isOpen ? null : side?.Error is { } error ? Ui.Label(error, 12, Theme.Warning)
                    : side?.Text is { } answer ? Words(answer, size - 1, session.HasNewText ? Theme.Muted : Theme.Secondary, 360, 160, engine.DisplayName) : null;
                row = (key, Box(Ui.Spread(4, title, isOpen && side is { IsRunning: false, Text: { } whole } ? Parts.Copy(() => whole, null, L("Copy", "复制"), 11, 18) : null), text));
                rows[engine.Id] = row;
            }
            views.Add(row.View);
        }
        others.ShowIf(views.Count > 0);
        if (others.Children.Cast<FrameworkElement>().SequenceEqual(views)) return;
        others.Children.Clear();
        foreach (var view in views) { view.Margin = new(0, others.Children.Count == 0 ? 0 : 6, 0, 0); others.Children.Add(view); }
    }

    /// Helpers on the left, copy and the guarded replacement on the right.
    private DockPanel Foot()
    {
        var note = actions.NoteName();
        var left = Ui.Row(2,
            Ui.IconButton("volume-2", L("Read Translation Aloud", "朗读译文"), () => actions.Speak(session.Text), 14, 26),
            Ui.Button(Ui.Label(L("Back", "回译"), 12, Theme.Secondary, false, false), () => Ui.Go(session.TranslateBack), "Quiet", L("Back-Translate", "回译")).With(b => (b.Height, b.Padding) = (26, new(6, 0, 6, 0)))
                .Tip(L("Back-Translate · Translates back into the original language to check the meaning", "回译 · 把译文翻回原语言，确认意思没有走样")),
            Ui.IconButton("text-search", L("Explain in Context · Select a word in Original, and only that sentence and word go to the AI", "在句中解释 · 先在原文里选中一个词，只把那一句和这个词发给 AI"), Explain, 14, 26),
            Ui.IconButton("bookmark", L($"Save Original & Translation to {note} (Ctrl+S)", $"原文与译文收藏到 {note}（Ctrl+S）"), actions.Save, 14, 26));
        left.IsEnabled = session.CanUse;
        left.HorizontalAlignment = HorizontalAlignment.Left;
        var copy = Parts.Copy(() => session.Text, L("Copy", "复制")).With(b => b.IsEnabled = session.CanUse);
        if (!session.CanReplace) return Ui.Spread(6, left, copy);
        var put = Ui.Button(Ui.Row(5, Ui.Icon("replace", 13), Ui.Label(L("Replace", "替换原文"), 12, null, true, false)), Replace, "Main", L("Replace", "替换原文"))
            .Tip(L("Replace Original (Ctrl+Enter) · Checks that the app and the selection have not changed", "替换原文（Ctrl+回车）· 先核对原应用和选中文字没有变化"));
        put.IsEnabled = session.CanUse;
        return Ui.Spread(6, left, copy, put);
    }

    private void Explain()
    {
        if (source.Box.SelectedText.Trim() is { Length: > 0 } picked && session.ShowsSource) { actions.Explain(picked); return; }
        session.ShowsSource = true;
        Toast.Show(L("Select a word inside Original first", "先在原文里选中要解释的词"), Toast.Kind.Info, icon: "text-cursor");
    }
}
