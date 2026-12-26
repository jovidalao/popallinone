using Rectangle = System.Drawing.Rectangle;

namespace PopAllInOne.App;

/// Translations, search results and reading aloud.
internal sealed partial class Coordinator
{
    public SpeechPlayer Speech { get; } = new();

    private TranslationPanel? translationPanel;
    /// The translation that was put away can be opened again.
    public TranslationSession? Translation { get; private set; }
    /// The last one with a typed text comes back with it.
    private TranslationSession? typed;
    private SearchPanel? searchPanel;
    private SpeechStrip? speechStrip;
    private WorkStrip? strip;
    private Action? stopWork;

    /// What a panel goes next to: the card of a picture, else the selection.
    private Rectangle About(Capture capture) => OpenCard is { } card && card.Capture.Id == capture.Id ? card.Frame : capture.Anchor;

    // MARK: The strip under a selection that is about to be replaced. One at a time.

    private void ShowStrip(Capture capture, Func<WorkStrip.State> state, Action stop, Action? open, string openTip, Action<Action> onChange, string? cancelTip = null)
    {
        CloseStrip(true);
        stopWork = stop;
        var mine = strip = new WorkStrip(About(capture), state, () => CloseStrip(true), open, openTip, cancelTip);
        onChange(() => { if (!mine.IsLeaving) mine.Refresh(); });
        mine.Appear(capture.Anchor.Middle());
    }

    private void CloseStrip(bool stops)
    {
        var (old, stop) = (strip, stopWork);
        (strip, stopWork) = (null, null);
        old?.Leave();
        if (stops) stop?.Invoke();
    }

    // MARK: Translation

    public void Translate(Capture capture, bool takesFocus = false)
    {
        var session = new TranslationSession(capture, Store);
        Show(session, takesFocus);
        Ui.Go(session.Run);
    }

    /// An empty window to type or paste into. It opens in the upper middle of the screen, with the text of the last time.
    public void TranslateTyped()
    {
        var (area, scale) = (Screens.AreaAt(Screens.Pointer), Screens.ScaleAt(Screens.Pointer));
        var anchor = new Rectangle(area.X + area.Width / 2, area.Y + area.Height / 5, 1, 1);
        typed ??= new(new Capture { Source = CaptureSource.KeyboardSelection, Text = "", Anchor = anchor, Screen = Screens.FrameAt(Screens.Pointer) }, Store);
        Show(typed, true, anchor);
    }

    private void Show(TranslationSession session, bool takesFocus, Rectangle? at = null)
    {
        if (Translation != session) Translation?.Cancel();
        translationPanel?.Leave();
        Translation = session;
        var capture = session.Capture;
        var panel = new TranslationPanel(session, Store, at ?? About(capture), new(
            text => Speak(text, capture), word => ExplainInContext(word, session), () => Ui.Go(() => SaveTranslation(session)),
            text => ReplaceFrom(text, capture, L("Replaced original text with translation", "已将译文安全替换至原输入框")), () => Settings.ActiveNote.DisplayName), takesFocus);
        panel.Ended = () => { session.Cancel(); if (Translation == session) Translation = null; };
        panel.Gone += () => { if (translationPanel == panel) translationPanel = null; };
        translationPanel = panel;
        panel.Appear((at ?? capture.Anchor).Middle());
    }

    public void ReopenTranslation() { if (Translation is { } session && translationPanel is null) Show(session, session.IsInput, session.IsInput ? session.Capture.Anchor : null); }

    /// The shortcut again, while the window has the keyboard: put it away. True when it was.
    private bool HideTranslation()
    {
        if (translationPanel is not { IsActive: true, IsLeaving: false } panel) return false;
        panel.Leave();
        return true;
    }

    /// Translates the selection where it is. Only the strip is seen, unless something goes wrong.
    private void TranslateInPlace(Capture capture)
    {
        if (capture is not { IsEditable: true, Origin: not null }) { Translate(capture, true); return; } // nothing to write into
        var session = new TranslationSession(capture, Store);
        var isOpened = false;
        void Open()
        {
            isOpened = true;
            CloseStrip(false);
            Show(session, false);
        }
        ShowStrip(capture, () => new(L($"Translating into {session.Target.Title()}…", $"正在翻译成{session.Target.Title()}…"), session.Error, session.Text.Length), session.Cancel, Open, L("Open the Translation Window", "打开翻译窗"), refresh => session.Changed += refresh);
        session.Finished += () =>
        {
            if (isOpened || !session.CanUse) return;
            CloseStrip(false);
            Ui.Go(() => PutBack(session.Replacement, capture, L("Translate", "翻译")));
        };
        Ui.Go(session.Run);
    }

    private async Task SaveTranslation(TranslationSession session) => await SaveToNote(Settings.ActiveNote, session.Capture with { Text = $"{session.TranslatedSource}\n\n{session.Text}", Origin = null, IsEditable = false });

    /// Only the sentence and the word go to the AI. A word without a sentence is one for the dictionary.
    private void ExplainInContext(string word, TranslationSession session) => Ui.Go(async () =>
    {
        if (SentenceContext.Sentence(word, session.Source) is not { } sentence) { LookUp(word, session.Capture, default); return; }
        var capture = session.Capture with { Text = sentence, Origin = null, IsEditable = false };
        if (await PickAi(await ChannelsFor(capture)) is { } channel) Execute(channel, capture, SentenceContext.Prompt(word, Settings.AnswerLanguage), L("Explain in Context", "句中解释"));
    });

    // MARK: Search

    private void ShowSearch(string text, SearchEngine engine, Capture capture)
    {
        searchPanel?.Leave();
        var session = new SearchSession(text, engine);
        var panel = new SearchPanel(session, Store, About(capture), link => Open([link], capture, Keys.Held));
        panel.Gone += () => { if (searchPanel == panel) searchPanel = null; };
        searchPanel = panel;
        panel.Appear(capture.Anchor.Middle());
        _ = session.Submit();
    }

    // MARK: Reading aloud

    /// A small strip with pause, speed and stop is there while it reads. The same text again stops it.
    public void Speak(string text, Capture capture) => Ui.Go(async () =>
    {
        var reading = Speech.Speak(text, Settings.ActiveSpeech);
        speechStrip?.Leave();
        speechStrip = null;
        if (Speech.IsActive)
        {
            var about = translationPanel is { IsLeaving: false } panel && Translation?.Capture.Id == capture.Id ? panel.Frame : About(capture);
            speechStrip = new(Speech, about);
            speechStrip.Appear(about.Middle());
        }
        await reading;
    });
}
