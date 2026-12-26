using System.Net;
using System.Text;

namespace PopAllInOne.Tests;

/// What the panels for answers, questions, translations and search results remember and allow.
public sealed class SessionTests : IDisposable
{
    private readonly Sandbox box = new();
    public void Dispose() => box.Dispose();

    private static Capture Item(string text, string? original = null) => new()
    {
        Source = CaptureSource.MouseSelection, Text = text, IsEditable = original is not null, Origin = original is null ? null : new() { ProcessId = 1, Window = 1, OriginalText = original }
    };

    private static async IAsyncEnumerable<string> Say(params string[] chunks)
    {
        foreach (var chunk in chunks) yield return chunk;
        await Task.CompletedTask;
    }

    // MARK: Answers

    [Fact]
    public void AnAnswerKeepsItsTurnsApartAndItsChunksInOrder() => Pump.Run(async () =>
    {
        var still = new AnswerSession("Plugin", TrustBadge.Plugin, Item("Hello"));
        still.Show("Only this");
        Assert.False(still.GoesOn);
        Assert.Equal("Only this", still.Answer);

        List<List<string>> asked = [];
        var talk = new AnswerSession("Claude", TrustBadge.IsolatedAnswer, Item("Hello"));
        talk.Connect((messages, _) => { asked.Add([.. messages.Select(m => m.Text)]); return Say([.. Enumerable.Range(1, 40).Select(i => $"{asked.Count}:{i}-")]); });
        await talk.Start("the whole selection");
        Assert.False(talk.IsStreaming);
        var first = string.Concat(Enumerable.Range(1, 40).Select(i => $"1:{i}-"));
        Assert.Equal(first, talk.Answer);
        await talk.FollowUp("  And then? ");
        await talk.FollowUp("   ");
        Assert.Equal([["the whole selection"], ["the whole selection", first, "And then?"]], asked);
        Assert.Equal([true, false, true, false], talk.Turns.Select(t => t.IsUser));
        Assert.True(talk.Turns[0].IsHidden);
    });

    [Fact]
    public void AReplyCanBeAskedForAgainAfterAnErrorAndAfterAStop() => Pump.Run(async () =>
    {
        List<string[]> asked = [];
        var (finished, waits) = (0, new TaskCompletionSource());
        async IAsyncEnumerable<string> Slowly([System.Runtime.CompilerServices.EnumeratorCancellation] CancellationToken cancel)
        {
            yield return "half of ";
            waits.SetResult();
            await Task.Delay(-1, cancel);
            yield return "it";
        }
        async IAsyncEnumerable<string> Fail()
        {
            yield return "a beginning";
            await Task.Yield();
            throw new PopException("offline");
        }
        var talk = new AnswerSession("T", TrustBadge.IsolatedAnswer, Item("x"));
        talk.Finished += () => finished++;
        talk.Connect((messages, cancel) =>
        {
            asked.Add([.. messages.Select(m => m.Text)]);
            return asked.Count switch { 1 => Fail(), 2 => Slowly(cancel), _ => Say("answer") };
        });
        await talk.Start("prompt");
        Assert.Equal(("offline", "a beginning", true, 1), (talk.Error, talk.Answer, talk.IsIncomplete, finished));
        var second = talk.Again();
        Assert.Equal((null, "", true), (talk.Error, talk.Answer, talk.IsStreaming));
        await waits.Task;
        await Pump.Until(() => talk.Answer.Length > 0, "the first half is shown at once");
        talk.Stop();
        await second;
        Assert.Equal(("half of ", false, true, 1), (talk.Answer, talk.IsStreaming, talk.IsIncomplete, finished)); // what is there stays, but it is not a finished answer
        await talk.Again();
        Assert.Equal(("answer", false, null, 2), (talk.Answer, talk.IsIncomplete, talk.Error, finished));
        Assert.Equal([["prompt"], ["prompt"], ["prompt"]], asked); // the same question each time, without the reply it replaces
        Assert.Equal(2, talk.Turns.Count);
    });

    /// With the wrong turn, a program would go on in a conversation that the user no longer sees.
    [Fact]
    public void AConversationGoesOnOnlyAfterItsOwnLastAnswer() => Pump.Run(async () =>
    {
        var (conversation, fails) = (new PluginConversation(), false);
        List<(string Session, int Turn)> seen = [];
        async IAsyncEnumerable<string> Run(IReadOnlyList<ChatMessage> messages)
        {
            conversation.WillAsk(messages.Count);
            seen.Add((conversation.Session, conversation.Turn));
            await Task.Yield();
            if (fails) throw new PopException("");
            conversation.DidAnswer(messages.Count);
            yield return "ok";
        }
        var talk = new AnswerSession("", TrustBadge.Plugin, Item(""));
        talk.Connect((messages, _) => Run(messages));
        await talk.Start("1");
        await talk.FollowUp("2");
        await talk.FollowUp("3");
        await talk.Again();
        await talk.FollowUp("4");
        fails = true;
        await talk.FollowUp("5");
        fails = false;
        await talk.Again();
        Assert.Equal([1, 2, 3, 1, 2, 3, 1], seen.Select(s => s.Turn));
        Assert.Equal([0, 0, 0, 1, 1, 1, 2], seen.Select(s => seen.Select(x => x.Session).Distinct().ToList().IndexOf(s.Session)));
    });

    [Fact]
    public void AWholeConversationFitsIntoOneText() => Check.In(AppLanguage.English, () =>
    {
        Assert.Equal("only", Prompt.Flatten([new(true, "only")]));
        Assert.Equal("[User Request]\na\n\n[Previous Assistant Reply]\nb\n\n[User Request]\nc", Prompt.Flatten([new(true, "a"), new(false, "b"), new(true, "c")]));
    });

    // MARK: Questions

    [Fact]
    public void TheShownInstructionAndTheSelectionMakeTheSamePrompt()
    {
        foreach (var language in new[] { AppLanguage.English, AppLanguage.SimplifiedChinese })
            Check.In(language, () => Assert.All(PromptAction.BuiltIn.Where(a => a.SupportedKinds is [PayloadKind.Text]), action =>
            {
                var shown = Prompt.Instruction(action.PromptTemplate);
                Assert.DoesNotContain("{{input}}", shown);
                Assert.Equal(Prompt.Compose(action.PromptTemplate, "a {{text}} b"), Prompt.Compose(shown, "a {{text}} b"));
            }));
        Assert.Equal("", Prompt.Instruction("{{input}}"));
        Assert.Equal("把「{{input}}」译成日文", Prompt.Instruction("把「{{input}}」译成日文")); // a selection in the middle stays in sight
        Assert.Equal("比较 {{input}} 和 {{input}}", Prompt.Instruction("比较 {{input}} 和 {{input}}"));
        Assert.Equal("X {{text}}/X {{text}}", Prompt.Compose("{{input}}/{{text}}", "X {{text}}")); // words in the selection are not filled in
        Assert.Equal("Look", Prompt.Compose("Look", null));
    }

    [Fact]
    public void SwitchingActionsKeepsWhatTheUserWrote()
    {
        var (explain, polish) = (PromptAction.BuiltIn[0], PromptAction.Find("prompt.polish", [])!);
        var session = new QuestionSession(action: explain, actions: [explain, polish]);
        Assert.False(session.IsOwnWording); // an untouched prompt closes with a click elsewhere
        session.Text += "用小学生能懂的话。";
        Assert.True(session.IsOwnWording);
        session.Pick(polish);
        Assert.False(session.IsOwnWording);
        session.Pick(explain);
        Assert.EndsWith("用小学生能懂的话。", session.Text);
        Assert.Equal(session.Text, session.Template);
        session.Text = " ";
        Assert.False(session.CanSend); // without an AI app to go on in, a bare selection is no request
        session.Channel = AiChannel.Of(new DesktopAiApp("app.x", "X") { Launch = "x" });
        Assert.True(session is { CanSend: true, OnlyFillsIn: true, Template: "{{input}}" });

        var five = PromptAction.BuiltIn.Take(5).ToList();
        var last = new QuestionSession(action: five[4], actions: five);
        Assert.Equal([five[0].Id, five[1].Id, five[2].Id, five[4].Id], last.Offered.Select(a => a.Id));
        Assert.Equal([five[3].Id], last.More.Select(a => a.Id));
    }

    // MARK: Translations

    private static TranslationProvider Ai(string id, bool? open = null) => new() { Id = id, Name = id, Kind = TranslationKind.AiChannel, LinkedAPIProviderID = "api." + id, StaysOpen = open };

    /// Three engines, each at its own address.
    private SettingsStore ThreeEngines()
    {
        var store = new SettingsStore();
        store.Change(s =>
        {
            s.ApiProviders = [.. new[] { "a", "b", "c" }.Select(id => new ApiProvider { Id = "api." + id, Name = id, ProtocolKind = ApiProtocol.OpenAI, BaseURL = $"https://{id}.invalid/v1", Model = "m", RequiresAPIKey = false })];
            s.TranslationProviders = [Ai("a"), Ai("b", true), Ai("c")];
            s.ActiveTranslationProviderID = "a";
            s.DefaultTranslationTarget = TranslationLanguage.SimplifiedChinese;
            s.SecondTranslationLanguage = TranslationLanguage.English;
        });
        return store;
    }

    private static HttpResponseMessage Chunks(params string[] texts) => new(HttpStatusCode.OK)
    {
        Content = new StringContent(string.Concat(texts.Select(t => $"data: {{\"choices\":[{{\"delta\":{{\"content\":\"{t}\"}}}}]}}\n\n")), Encoding.UTF8, "text/event-stream")
    };

    private int[] Counts => [.. new[] { "a", "b", "c" }.Select(id => box.Requests.Count(r => r.Message.RequestUri!.Host.StartsWith(id)))];

    [Fact]
    public void OtherEnginesAnswerOnlyWhenTheirRowIsOpenAndOnlyOnce() => Pump.Run(async () =>
    {
        using var store = ThreeEngines();
        box.Answer = request => Chunks("来自 " + request.RequestUri!.Host[..1]);
        var session = new TranslationSession(Item("Good morning, everyone."), store);
        TranslationProvider Of(string id) => store.Current.TranslationProviders.First(p => p.Id == id);
        await session.Run();
        await Pump.Until(() => session.SideOf(Of("b"))?.IsRunning == false, "the open row");
        Assert.Equal(("来自 a", "来自 b"), (session.Text, session.SideOf(Of("b"))!.Text));
        Assert.Equal(["b", "c"], session.OtherEngines.Select(e => e.Id));
        Assert.Equal([1, 1, 0], Counts); // a closed row uses nobody's quota

        session.Toggle(Of("c"));
        await Pump.Until(() => session.SideOf(Of("c"))?.IsRunning == false, "the opened row");
        session.Toggle(Of("c"));
        session.Toggle(Of("c"));
        Assert.Equal([1, 1, 1], Counts); // closing and opening again shows the answer that is there

        session.Engine = "b";
        await session.Run();
        Assert.Equal(("来自 b", "来自 c"), (session.Text, session.SideOf(Of("c"))!.Text));
        Assert.Equal([1, 2, 1], Counts); // only the main engine changed

        session.Source = "Good night.";
        var next = session.Run();
        Assert.Null(session.SideOf(Of("c"))!.Text); // an answer for the old text does not stay under the new one
        await next;
        await Pump.Until(() => session.SideOf(Of("c"))?.Text is not null, "the new text");
        Assert.Equal([1, 3, 2], Counts);

        Assert.True(store.Current.TranslationProviders[2].StaysOpen); // the next window opens the way this one was left
        store.Change(s => s.TranslationProviders = [s.TranslationProviders[0], s.TranslationProviders[1], s.TranslationProviders[2] with { IsEnabled = false }]);
        Assert.Equal(["a"], session.OtherEngines.Select(e => e.Id));
    });

    [Fact]
    public void AnEditedOriginalCannotUseTheOldTranslation() => Pump.Run(async () =>
    {
        using var store = ThreeEngines();
        box.Answer = _ => Chunks("译文");
        var session = new TranslationSession(Item(""), store);
        Assert.True(session is { IsInput: true, ShowsSource: true, Detected: "" });
        await session.Run();
        Assert.Empty(box.Requests); // nothing typed, nothing sent

        session.Source = "Hello there";
        await session.Run();
        Assert.True(session is { CanUse: true, Target: TranslationLanguage.SimplifiedChinese });
        session.Source += "!";
        Assert.False(session.CanUse);
        session.Source = "你好";
        await session.Run();
        Assert.True(session is { CanUse: true, Target: TranslationLanguage.English });
        session.Source = "  ";
        await session.Run();
        Assert.Equal("", session.Text); // an emptied field goes back to the empty window
    });

    [Fact]
    public void AReplacementKeepsTheBlanksAroundTheSelection() => Pump.Run(async () =>
    {
        using var store = ThreeEngines();
        box.Answer = _ => Chunks("Hello\\n");
        var session = new TranslationSession(Item("你好", "  你好\n\n"), store);
        await session.Run();
        Assert.Equal("  Hello\n\n", session.Replacement);
        const string wrapped = "This sentence was copied out of a PDF, so it\ncontinues on the next line of the page here.";
        Assert.DoesNotContain('\n', new TranslationSession(Item(wrapped), store).Source);
        Assert.Contains('\n', new TranslationSession(Item(wrapped, wrapped), store).Source); // the breaks in one's own draft are meant
    });

    [Fact]
    public void ATranslationShowsWhileItIsWrittenAndCannotBeUsedYet() => Pump.Run(async () =>
    {
        using var store = ThreeEngines();
        var pieces = new Slow();
        box.Answer = request => request.RequestUri!.Host.StartsWith('a') ? new(HttpStatusCode.OK) { Content = new StreamContent(pieces) } : Chunks("b"); // the other engine has a row of its own
        var session = new TranslationSession(Item("hello"), store);
        List<string> seen = [];
        session.Changed += () => { seen.Add(session.Text); Assert.False(session.IsTranslating && session.CanUse); };
        var run = session.Run();
        await Pump.Until(() => session.Text.Length > 0, "text shows before the answer is complete");
        Assert.True(session.IsTranslating);
        pieces.Rest.SetResult();
        await run;
        Assert.Equal("你好，世界", session.Text);
        Assert.Contains("你好", seen);

        pieces.Rest = new();
        pieces.Restart();
        run = session.Run();
        Assert.Equal("", session.Text);
        await Pump.Until(() => session.Text.Length > 0, "half of it");
        session.Cancel();
        Assert.Equal(("", false), (session.Text, session.IsTranslating)); // half a translation never looks finished
        pieces.Rest.SetResult();
        await run;
        Assert.Equal("", session.Text);
    });

    /// An answer whose second half comes when the test says so.
    private sealed class Slow : Stream
    {
        private static readonly byte[][] Parts = [.. new[] { "你好", "，世界" }.Select(t => Encoding.UTF8.GetBytes($"data: {{\"choices\":[{{\"delta\":{{\"content\":\"{t}\"}}}}]}}\n\n"))];
        private int at;
        public TaskCompletionSource Rest { get; set; } = new();
        public void Restart() => at = 0;
        public override async ValueTask<int> ReadAsync(Memory<byte> buffer, CancellationToken cancel = default)
        {
            if (at == Parts.Length) return 0;
            if (at == 1) await Rest.Task.WaitAsync(cancel);
            var part = Parts[at++];
            part.CopyTo(buffer);
            return part.Length;
        }
        public override int Read(byte[] buffer, int offset, int count) => ReadAsync(buffer.AsMemory(offset, count)).AsTask().GetAwaiter().GetResult();
        public override bool CanRead => true;
        public override bool CanSeek => false;
        public override bool CanWrite => false;
        public override long Length => throw new NotSupportedException();
        public override long Position { get => throw new NotSupportedException(); set => throw new NotSupportedException(); }
        public override void Flush() { }
        public override long Seek(long offset, SeekOrigin origin) => throw new NotSupportedException();
        public override void SetLength(long value) => throw new NotSupportedException();
        public override void Write(byte[] buffer, int offset, int count) => throw new NotSupportedException();
        protected override void Dispose(bool disposing) { } // the test reads it twice
    }

    [Fact]
    public void AnEngineThatIsOffIsNotSwappedForAnother() => Pump.Run(async () =>
    {
        using var store = ThreeEngines();
        store.Change(s => s.TranslationProviders = [s.TranslationProviders[0] with { IsEnabled = false }, .. s.TranslationProviders.Skip(1).Select(p => p with { StaysOpen = false })]);
        var session = new TranslationSession(Item("hello"), store);
        var finished = 0;
        session.Finished += () => finished++;
        await session.Run();
        Assert.Equal("a", session.Engine);
        Assert.NotNull(session.Error);
        Assert.False(session.CanUse);
        Assert.Empty(box.Requests);
        Assert.Equal(1, finished);
    });

    [Fact]
    public void ATranslationGoesBackIntoItsLanguage() => Pump.Run(async () =>
    {
        using var store = ThreeEngines();
        box.Answer = _ => Chunks("早上好");
        var session = new TranslationSession(Item("Good morning, everyone."), store);
        await session.Run();
        box.Answer = _ => Chunks("Good morning");
        await session.TranslateBack();
        Assert.Equal(("Good morning", false), (session.Back!.Text, session.Back.IsRunning));
        var asked = System.Text.Json.Nodes.JsonNode.Parse(box.Body)!["messages"]![0]!["content"]!.ToString();
        Assert.Contains("早上好", asked);
        Assert.Contains(TranslationLanguage.English.PromptName(), asked);
        session.CloseBack();
        Assert.Null(session.Back);
    });

    [Fact]
    public void SmallHabitsAreRememberedAndNeverInTheWay()
    {
        Assert.Null(Remembered.Get("speech.speed"));
        Remembered.Set("speech.speed", "1.5");
        Remembered.Set("tool", "box");
        Remembered.Set("tool", null);
        Assert.Equal(("1.5", null), (Remembered.Get("speech.speed"), Remembered.Get("tool")));
        File.WriteAllText(Path.Combine(box.Home, "remembered.json"), "{ broken");
        Assert.Null(Remembered.Get("speech.speed"));
        Remembered.Set("tool", "pen");
        Assert.Equal("pen", Remembered.Get("tool"));
    }

    // MARK: Search

    [Fact]
    public void MovingThroughResultsSkipsWhatIsNoWebPage() => Pump.Run(async () =>
    {
        var session = new SearchSession("  Swift ", SearchEngine.Defaults.First(e => e.IsApi));
        await session.Submit(search: (query, engine, _) => Task.FromResult(new SearchAnswer(query, engine.Name, null,
            [.. new[] { "file:///tmp/test", "https://example.org", "javascript:void(0)", "http://example.com" }.Select(url => new SearchHit("Result", url, ""))])))!;
        Assert.Equal("Swift", session.Answer!.Query);
        Assert.Null(session.SelectedLink);
        session.Move(1);
        Assert.Equal("example.org", session.SelectedLink!.Host);
        session.Move(1);
        session.Move(1);
        Assert.Equal(3, session.Selected);
        session.Move(-1);
        Assert.Equal(1, session.Selected);
        session.Move(-1);
        Assert.Equal(1, session.Selected);
        session.Query = "  ";
        Assert.Null(session.Selected);
        Assert.Null(session.Submit());
    });

    [Fact]
    public void ANewSearchWinsOverAnOldOneThatDoesNotStop() => Pump.Run(async () =>
    {
        var engines = SearchEngine.Defaults.Where(e => e.IsApi).ToList();
        var session = new SearchSession("first", engines[0]);
        var late = new TaskCompletionSource();
        var old = session.Submit(search: async (query, engine, _) => { await late.Task; return new(query, engine.Name, null, []); });
        session.Query = "second";
        await session.Submit(engines[1], (query, engine, _) => Task.FromResult(new SearchAnswer(query, engine.Name, "Answer", [])))!;
        late.SetResult();
        await old!;
        Assert.Equal(("second", engines[1].Name, "Answer"), (session.Answer!.Query, session.Answer.Engine, session.Answer.Summary));
        session.Move(1);
        Assert.Null(session.SelectedLink);
        await session.Submit(search: (_, _, _) => throw new PopException("no key"))!;
        Assert.Equal(("no key", null), (session.Error, session.Answer));
    });
}
