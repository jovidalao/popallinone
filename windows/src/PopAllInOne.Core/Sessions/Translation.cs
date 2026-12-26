namespace PopAllInOne;

/// A translation window's state: the main engine's answer, the others under it, and the way back. Lives on the interface thread.
public sealed class TranslationSession
{
    /// What another engine answered. A request that was closed or replaced meanwhile finds a different one in its place, and writes nothing.
    public sealed class Side
    {
        public bool IsRunning { get; internal set; } = true;
        public string? Text { get; internal set; }
        public string? Error { get; internal set; }
    }

    private readonly SettingsStore store;
    private readonly Dictionary<string, Side> sides = [];
    private string sidesFor = "";
    private CancellationTokenSource? stop;

    public Capture Capture { get; }
    /// Opened empty, to type in.
    public bool IsInput { get; }
    public string Source { get; set { field = value; Changed?.Invoke(); } }
    public string Text { get; private set; } = "";
    /// The original that `Text` belongs to. After an edit the shown result must not be used for the new text.
    public string TranslatedSource { get; private set; } = "";
    /// The language of the original, as recognized. Empty when there is none yet.
    public string Detected { get; private set; } = "";
    public TranslationLanguage Target { get; private set; }
    /// What the user chose. Auto: the first or the second language from the settings.
    public TranslationLanguage ChosenTarget { get; set; }
    /// What the user says the original is in. Auto: recognized.
    public TranslationLanguage ChosenSource { get; set; }
    public string Engine { get; set; }
    public bool IsTranslating { get; private set; }
    public string? Error { get; private set; }
    public bool IsPinned { get; set { field = value; Changed?.Invoke(); } }
    public bool ShowsSource { get; set { field = value; Changed?.Invoke(); } }
    /// The result translated back into the language of the original.
    public Side? Back { get; private set; }

    public event Action? Changed;
    /// Once for each request that ran to its end, with or without an error.
    public event Action? Finished;

    public TranslationSession(Capture capture, SettingsStore store)
    {
        (Capture, this.store) = (capture, store);
        var text = capture.Text ?? "";
        IsInput = ShowsSource = text.Length == 0;
        Source = capture.IsEditable ? text : TextTransformations.CleanedForTranslation(text);
        Engine = store.Current.ActiveTranslationProviderID; // exactly the one from the settings, even if it is off: never another one in silence
        (var detected, Target) = Translator.Resolve(Source, TranslationLanguage.Auto, store.Current.TranslationPair);
        if (!IsInput) Detected = detected;
    }

    private Settings Settings => store.Current;
    public bool HasNewText => Source.Trim() != TranslatedSource;
    public bool CanUse => !IsTranslating && Error is null && !HasNewText && !string.IsNullOrWhiteSpace(Text);
    public bool CanReplace => Capture is { IsEditable: true, Origin: not null };
    /// The translation with the blanks that the user had selected around the original.
    public string Replacement => Capture.Origin?.KeepingOuterBlanks(Text) ?? Text;

    public Side? SideOf(TranslationProvider engine) => sides.GetValueOrDefault(engine.Id);
    public IReadOnlyList<TranslationProvider> Engines => [.. Settings.TranslationProviders.Where(p => p.IsEnabled && p.Problem(Settings) is null)];
    /// Every other engine that is ticked in the settings, shown under the main result in that order.
    public IReadOnlyList<TranslationProvider> OtherEngines => [.. Engines.Where(p => p.Id != Engine)];

    public async Task Run()
    {
        stop?.Cancel();
        var text = Source.Trim();
        if (text.Length == 0)
        {
            Cancel();
            (Text, TranslatedSource, Error, Detected, Back) = ("", "", null, "", null);
            sides.Clear();
            Changed?.Invoke();
            return;
        }
        // The old result goes at once, so that it can never replace anything.
        var mine = stop = new();
        (Text, TranslatedSource, Error, Back) = ("", text, null, null);
        (Detected, Target) = Translator.Resolve(text, ChosenTarget, Settings.TranslationPair, ChosenSource);

        // When only the main engine changed, the answers of the others still hold, and nobody pays for them twice.
        var key = $"{text}\n{Detected}\n{Target}";
        if (key != sidesFor) sides.Clear();
        else foreach (var failed in sides.Where(s => s.Value.Error is not null).Select(s => s.Key).ToList()) sides.Remove(failed);
        sidesFor = key;
        foreach (var other in OtherEngines.Where(e => e.StaysOpen == true && !sides.ContainsKey(e.Id))) _ = Ask(other);

        IsTranslating = true;
        Changed?.Invoke();
        try
        {
            var provider = Settings.TranslationProviders.FirstOrDefault(p => p.Id == Engine)
                ?? throw new PopException(L("Selected translation engine not found. Choose one in Settings.", "未找到所选翻译引擎，请在设置中重新选择"));
            var result = await Translate(text, ChosenTarget, ChosenSource, provider, partial => Text = partial, mine.Token);
            (Text, Detected, Target) = (result.Text, result.DetectedSource, result.Target);
        }
        catch (OperationCanceledException) when (stop != mine || mine.IsCancellationRequested) { return; }
        catch (Exception e) { (Text, Error) = ("", e.Message); }
        IsTranslating = false;
        Changed?.Invoke();
        Finished?.Invoke();
    }

    /// Half a translation must never look finished.
    public void Cancel()
    {
        stop?.Cancel();
        if (IsTranslating) Text = "";
        IsTranslating = false;
        Changed?.Invoke();
    }

    /// Shows an AI's translation while it is still being written.
    private async Task<TranslationResult> Translate(string text, TranslationLanguage target, TranslationLanguage source, TranslationProvider provider, Action<string> show, CancellationToken cancel)
    {
        string? latest = null;
        var settings = Settings;
        var work = Task.Run(() => Translator.Translate(text, target, provider, settings, source, partial => Volatile.Write(ref latest, partial), cancel), CancellationToken.None);
        await Live.Follow(work, () =>
        {
            if (Interlocked.Exchange(ref latest, null)?.Trim() is not { Length: > 0 } partial) return;
            show(partial);
            Changed?.Invoke();
        }, cancel);
        return await work;
    }

    /// Opens or closes the row of another engine, and leaves it that way for the next translations.
    public void Toggle(TranslationProvider engine)
    {
        var opens = engine.StaysOpen != true;
        store.Change(s => s.TranslationProviders = [.. s.TranslationProviders.Select(p => p.Id == engine.Id ? p with { StaysOpen = opens } : p)]);
        if (opens && SideOf(engine) is null or { IsRunning: false, Text: null }) _ = Ask(engine);
        Changed?.Invoke();
    }

    private async Task Ask(TranslationProvider engine)
    {
        if (TranslatedSource.Length == 0) return;
        var mine = sides[engine.Id] = new();
        bool IsWanted() => sides.GetValueOrDefault(engine.Id) == mine;
        try
        {
            var result = await Translate(TranslatedSource, Target, ChosenSource, engine, partial => mine.Text = partial, CancellationToken.None);
            mine.Text = result.Text;
        }
        catch (Exception e) { (mine.Text, mine.Error) = (null, e.Message); }
        mine.IsRunning = false;
        if (IsWanted()) Changed?.Invoke();
    }

    public async Task TranslateBack()
    {
        if (!CanUse || Settings.TranslationProviders.FirstOrDefault(p => p.Id == Engine) is not { } engine) return;
        var mine = Back = new();
        Changed?.Invoke();
        try { mine.Text = (await Translate(Text, Languages.OfCode(Detected) ?? TranslationLanguage.English, TranslationLanguage.Auto, engine, partial => mine.Text = partial, CancellationToken.None)).Text; }
        catch (Exception) { mine.Text = L("Back-translation failed. Try again shortly.", "回译失败，请稍后重试"); }
        mine.IsRunning = false;
        if (Back == mine) Changed?.Invoke();
    }

    public void CloseBack()
    {
        Back = null;
        Changed?.Invoke();
    }
}
