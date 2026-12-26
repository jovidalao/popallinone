using System.Net;
using System.Text;
using System.Text.Json.Nodes;

namespace PopAllInOne.Tests;

public class ServiceTests
{
    // MARK: Keys

    [Fact]
    public void AKeyBelongsToOneServer()
    {
        using var box = new Sandbox();
        Assert.Equal("https://api.openai.com", Secrets.Host("https://API.OpenAI.com/v1/"));
        Assert.Equal("http://localhost:11434", Secrets.Host("http://localhost:11434/api"));
        Assert.Equal("", Secrets.Host("not a url"));
        Assert.Equal("", Secrets.Host(""));

        Secrets.Save(" sk-1 ", "api.x", "https://api.openai.com/v1");
        Assert.Equal("sk-1", Secrets.Read("api.x", "https://api.openai.com/v2"));
        Assert.Null(Secrets.Read("api.x", "https://evil.example/v1"));
        Assert.Equal("https://api.openai.com", Secrets.BoundElsewhere("api.x", "https://evil.example/v1"));
        Assert.Null(Secrets.BoundElsewhere("api.x", "https://api.openai.com/other"));
        Assert.ThrowsAny<Exception>(() => Secrets.Save("   ", "api.blank"));
        Secrets.Delete("api.x");
        Assert.False(Secrets.Has("api.x"));
    }

    [Fact]
    public void TheHistoryKeyIsMadeOnceAndNeverInPlaceOfAnUnreadableOne()
    {
        using var box = new Sandbox();
        var key = Secrets.HistoryKey();
        Assert.Equal(32, key!.Length);
        Assert.Equal(key, Secrets.HistoryKey());
    }

    // MARK: Requests

    [Theory]
    [InlineData("""{"words_result":[{"words":"一"},{"words":"二"}]}""", "words_result[].words", "一\n二")]
    [InlineData("""{"translations":[{"text":"hi"}]}""", "translations[0].text", "hi")]
    [InlineData("""{"data":{"text":"ok"}}""", "data.text", "ok")]
    [InlineData("""{"data":{"n":3}}""", "data.n", "3")]
    [InlineData("""{"data":{}}""", "data.text", null)]
    [InlineData("""[["a","b"],["c"]]""", "[0][1]", "b")]
    public void JsonPathsAreRead(string json, string path, string? expected) => Assert.Equal(expected, JsonPath.Text(JsonNode.Parse(json), path));

    [Fact]
    public async Task AMissingJsonPathNamesTheFieldsThatAreThere()
    {
        using var box = new Sandbox();
        box.Reply("""{"result":"x","code":1}""");
        var engine = new TranslationProvider { Id = "t", Name = "T", Kind = TranslationKind.CustomHTTP, EndpointURL = "https://t.example/x", HeadersJSON = "", BodyTemplate = "{\"q\":\"{{text}}\"}", ResponseJSONPath = "data.text" };
        var error = await Check.Fails(() => Translator.Translate("a \"b\"\n", TranslationLanguage.English, engine, box.Settings));
        Assert.Contains("result", error.Message);
        Assert.Equal("a \"b\"\n", JsonNode.Parse(box.Body)!["q"]!.ToString()); // quotes and line breaks survive
        await Check.Fails(() => Translator.Translate("a", TranslationLanguage.English, engine with { HeadersJSON = "not json" }, box.Settings), 400);
    }

    // MARK: AI services

    private static readonly ApiProvider Local = new() { Id = "api.local", Name = "Local", ProtocolKind = ApiProtocol.OpenAI, BaseURL = "http://127.0.0.1:1/v1/", Model = "m", SupportsVision = true, RequiresAPIKey = false };

    private static Task<List<string>> Ask(ApiProvider provider, byte[]? image = null, params ChatMessage[] messages) =>
        Check.All(ApiRunner.Stream(provider, messages.Length > 0 ? messages : [new(true, "hi")], image));

    [Fact]
    public async Task EveryDialectIsSpoken()
    {
        using var box = new Sandbox();
        ChatMessage[] talk = [new(true, "one"), new(false, "two"), new(true, "three")];

        box.Events("""{"choices":[{"delta":{"content":"He"}}]}""", """{"choices":[{"delta":{"content":"llo"},"finish_reason":"stop"}]}""", "[DONE]");
        Assert.Equal(["He", "llo"], await Ask(Local, null, talk));
        Assert.Equal("http://127.0.0.1:1/v1/chat/completions", box.Address);
        Assert.Equal(["user", "assistant", "user"], JsonNode.Parse(box.Body)!["messages"]!.AsArray().Select(m => m!["role"]!.ToString()));

        Secrets.Save("k", "api.c", "https://c.example");
        var claude = Local with { Id = "api.c", ProtocolKind = ApiProtocol.Anthropic, BaseURL = "https://c.example/v1", RequiresAPIKey = true };
        box.Events("""{"type":"content_block_delta","delta":{"type":"text_delta","text":"Hi"}}""", """{"type":"message_delta","delta":{"stop_reason":"end_turn"}}""");
        Assert.Equal(["Hi"], await Ask(claude, null, talk));
        Assert.Equal(("https://c.example/v1/messages", "k", "2023-06-01"), (box.Address, box.Header("x-api-key"), box.Header("anthropic-version")));

        Secrets.Save("g", "api.g", "https://g.example");
        var gemini = Local with { Id = "api.g", ProtocolKind = ApiProtocol.Gemini, BaseURL = "https://g.example/v1beta", RequiresAPIKey = true };
        box.Events("""{"candidates":[{"content":{"parts":[{"text":"A"},{"text":"B"}]},"finishReason":"STOP"}]}""");
        Assert.Equal(["A", "B"], await Ask(gemini, null, talk));
        Assert.Equal(("https://g.example/v1beta/models/m:streamGenerateContent?alt=sse", "g"), (box.Address, box.Header("x-goog-api-key")));
        Assert.Equal("model", JsonNode.Parse(box.Body)!["contents"]![1]!["role"]!.ToString());
    }

    [Fact]
    public async Task HalfAnAnswerIsNeverTakenForAWholeOne()
    {
        using var box = new Sandbox();
        box.Events("""{"choices":[{"delta":{"content":"Half"}}]}""", """{"choices":[{"delta":{},"finish_reason":"length"}]}""", "[DONE]");
        var seen = "";
        await Check.Fails(async () => { await foreach (var text in ApiRunner.Stream(Local, [new(true, "x")], null)) seen += text; }, 206);
        Assert.Equal("Half", seen);
        // A failure in the middle comes as an event, after HTTP 200.
        box.Events("""{"choices":[{"delta":{"content":"a"}}]}""", """{"error":{"message":"overloaded"}}""");
        Assert.Contains("overloaded", (await Check.Fails(() => Ask(Local), 502)).Message);
        box.Events("[DONE]");
        await Check.Fails(() => Ask(Local), 204);
        box.Reply("""{"error":{"message":"bad key"}}""", HttpStatusCode.Unauthorized);
        Assert.Contains("bad key", (await Check.Fails(() => Ask(Local), 401)).Message);
    }

    [Theory]
    [InlineData(ApiProtocol.OpenAI, """{"choices":[{"finish_reason":"content_filter"}]}""", true)]
    [InlineData(ApiProtocol.OpenAI, """{"choices":[{"finish_reason":"stop"}]}""", false)]
    [InlineData(ApiProtocol.OpenAI, """{"choices":[{"finish_reason":null}]}""", false)]
    [InlineData(ApiProtocol.Anthropic, """{"type":"message_delta","delta":{"stop_reason":"max_tokens"}}""", true)]
    [InlineData(ApiProtocol.Anthropic, """{"type":"message_delta","delta":{"stop_reason":"refusal"}}""", true)]
    [InlineData(ApiProtocol.Anthropic, """{"type":"message_delta","delta":{"stop_reason":"end_turn"}}""", false)]
    [InlineData(ApiProtocol.Gemini, """{"candidates":[{"finishReason":"MAX_TOKENS"}]}""", true)]
    [InlineData(ApiProtocol.Gemini, """{"promptFeedback":{"blockReason":"SAFETY"}}""", true)]
    [InlineData(ApiProtocol.Gemini, """{"candidates":[{"finishReason":"STOP"}]}""", false)]
    public void TheEndOfAnAnswerIsUnderstood(ApiProtocol kind, string json, bool isCut) => Assert.Equal(isCut, ApiRunner.CutShort(JsonNode.Parse(json)!.AsObject(), kind) is not null);

    [Fact]
    public async Task OnlyShippedModelsAreAskedToThinkLittle()
    {
        foreach (var provider in ApiProvider.Defaults)
        {
            var body = await ApiRunner.Request(provider, "k", [new(true, "hi")], null).Content!.ReadAsStringAsync(TestContext.Current.CancellationToken);
            var other = await ApiRunner.Request(provider with { Model = "my-own" }, "k", [new(true, "hi")], null).Content!.ReadAsStringAsync(TestContext.Current.CancellationToken);
            foreach (var field in new[] { "reasoning_effort", "output_config", "thinkingLevel", "\"thinking\"" }) Assert.DoesNotContain(field, other);
            if (provider.Id is "api.openai" or "api.anthropic" or "api.gemini" or "api.deepseek") Assert.Matches("reasoning_effort|output_config|thinkingLevel|\"thinking\"", body);
        }
    }

    [Fact]
    public async Task ModelsAreListedAndProblemsFoundBeforeTheNetworkIsAsked()
    {
        using var box = new Sandbox();
        await Check.Fails(() => ApiRunner.Models(Local with { BaseURL = "ftp://example.com" }), 400);
        await Check.Fails(() => ApiRunner.Models(Local with { RequiresAPIKey = true }), 401);
        Assert.Empty(box.Requests);
        box.Reply("""{"data":[{"id":"a"},{"id":"b"}]}""");
        Assert.Equal(["a", "b"], await ApiRunner.Models(Local));
        box.Reply("""{"models":[{"name":"models/g1","supportedGenerationMethods":["generateContent"]},{"name":"models/embed","supportedGenerationMethods":["embedContent"]}]}""");
        Assert.Equal(["g1"], await ApiRunner.Models(Local));

        Assert.Null(Local.Problem);
        Assert.NotNull((Local with { Model = "  " }).Problem);
        Assert.NotNull((Local with { BaseURL = "ftp://example.com" }).Problem);
        Assert.NotNull((Local with { RequiresAPIKey = true }).Problem);
    }

    [Fact]
    public async Task ARedirectNeverCarriesAKeyElsewhere()
    {
        using var box = new Sandbox();
        Secrets.Save("k", Local.Id, "http://127.0.0.1:1");
        box.Answer = _ => new(HttpStatusCode.TemporaryRedirect) { Headers = { Location = new("https://evil.example/") } };
        await Check.Fails(() => Ask(Local));
        Assert.Single(box.Requests);
    }

    // MARK: Reading pictures

    [Fact]
    public void OnlyRetiredDefaultsAtTheOriginalServiceChange()
    {
        var current = ApiProvider.Defaults.First(d => d.Id == "api.openai");
        var old = current with { Model = "gpt-4.1-mini", SupportsVision = false };
        Assert.Equal(current.Model, old.Renewed.Model);
        Assert.Equal(current.SupportsVision, old.Renewed.SupportsVision);
        Assert.Equal("gpt-4.1-mini", (old with { BaseURL = "https://gateway.example/v1" }).Renewed.Model);
        Assert.Equal("custom", (old with { Model = "custom" }).Renewed.Model);
    }

    [Fact]
    public async Task BaiduTokensAreKeptAndRenewedOnce()
    {
        using var box = new Sandbox();
        var baidu = OcrProvider.Defaults[2];
        int tokens = 0, reads = 0;
        box.Answer = request =>
        {
            var isToken = request.RequestUri!.AbsolutePath.Contains("token");
            var body = isToken ? $$"""{"access_token":"t{{++tokens}}","expires_in":2592000}""" : ++reads == 2 ? """{"error_code":110,"error_msg":"Access token invalid"}""" : """{"words_result":[{"words":"你好"},{"words":"world"}]}""";
            return new(HttpStatusCode.OK) { Content = new StringContent(body) };
        };
        Assert.Equal("你好\nworld", await OcrService.Baidu([1, 2], "key:secret", baidu, default));
        Assert.DoesNotContain("secret", box.Requests[0].Message.RequestUri!.ToString());
        Assert.Equal((1, 1), (tokens, reads));
        Assert.Equal("你好\nworld", await OcrService.Baidu([1, 2], "key:secret", baidu, default)); // the second answer refuses the token
        Assert.Equal((2, 3), (tokens, reads));
        Assert.Contains("access_token=t2", box.Address);
        box.Reply("""{"error_code":17,"error_msg":"limit reached"}""");
        Assert.Contains("[17] limit reached", (await Check.Fails(() => OcrService.Baidu([1], "a-token", baidu, default))).Message);
    }

    [Fact]
    public async Task PicturesGoOnlyWhereTheUserSaid()
    {
        using var box = new Sandbox();
        Pixels.ToPng = _ => [1, 2, 3];
        var picture = new Pixels(2, 2);
        OcrService.OnDevice = (_, _) => Task.FromResult(" text \n");
        Assert.Equal("text", await OcrService.Recognize(picture, OcrProvider.Defaults[0], box.Settings));
        await Check.Fails(() => OcrService.Recognize(picture, OcrProvider.Defaults[0] with { IsEnabled = false }, box.Settings), 403);
        await Check.Fails(() => OcrService.Recognize(picture, OcrProvider.Defaults[2], box.Settings), 428);
        // The chosen AI cannot read pictures: another one that can is not asked in its place.
        box.Settings.ApiProviders = [Local with { SupportsVision = false }, Local with { Id = "api.other" }];
        await Check.Fails(() => OcrService.Recognize(picture, OcrProvider.Defaults[1] with { LinkedAPIProviderID = Local.Id }, box.Settings), 428);
        Assert.Empty(box.Requests);

        var own = new OcrProvider { Id = "ocr.own", Name = "Own", Kind = OcrKind.CustomHTTP, EndpointURL = "https://o.example/ocr" };
        box.Reply("""{"data":{"text":"read"}}""");
        Assert.Equal("read", await OcrService.Recognize(picture, own, box.Settings));
        Assert.Equal("AQID", JsonNode.Parse(box.Body)!["image"]!.ToString());
        box.Reply("plain text");
        Assert.Equal("plain text", await OcrService.Recognize(picture, own, box.Settings));
        await Check.Fails(() => OcrService.Recognize(picture, own with { HeadersJSON = "{not json" }, box.Settings), 400);
    }

    [Fact]
    public async Task AnOcrCommandGetsThePictureAndIsStoppedWhenItHangs()
    {
        using var box = new Sandbox();
        var size = box.Program("size", "wc -c < \"$1\"; echo \"$2\"", "for %%A in (\"%~1\") do echo %%~zA\necho %~2");
        var command = new OcrProvider { Id = "ocr.cli", Name = "C", Kind = OcrKind.CustomCLI, CliCommandTemplate = $"\"{size}\" {{{{image_path}}}} \"two words\"" };
        Assert.Null(command.Problem(box.Settings));
        Assert.Equal(["3", "two words"], (await OcrService.Command([1, 2, 3], command, default)).Split('\n', StringSplitOptions.RemoveEmptyEntries).Select(l => l.Trim()));
        Assert.NotNull((command with { CliCommandTemplate = "surely-not-installed {{image_path}}" }).Problem(box.Settings));

        var slow = box.Program("slow", "sleep 20", "ping -n 20 127.0.0.1 >nul");
        var watch = System.Diagnostics.Stopwatch.StartNew();
        await Check.Fails(() => OcrService.Command([1], command with { CliCommandTemplate = $"\"{slow}\"" }, default, seconds: 1), 408);
        Assert.True(watch.Elapsed.TotalSeconds < 10);
        var failing = box.Program("failing", "echo broken >&2; exit 3", "echo broken 1>&2\nexit /b 3");
        Assert.Contains("broken", (await Check.Fails(() => OcrService.Command([1], command with { CliCommandTemplate = $"\"{failing}\"" }, default))).Message);
        // Partial output followed by a non-zero exit must still fail rather than return truncated text.
        var partial = box.Program("partial", "echo half; echo crashed >&2; exit 2", "echo half\necho crashed 1>&2\nexit /b 2");
        Assert.Contains("crashed", (await Check.Fails(() => OcrService.Command([1], command with { CliCommandTemplate = $"\"{partial}\"" }, default), 2)).Message);
        var cli = new CliTool { Id = "cli.part", Name = "Partial", Kind = CliKind.Custom, ExecutableNameOrPath = partial, CustomCommandTemplate = $"\"{partial}\"", IsEnabled = true };
        var seen = "";
        await Check.Fails(async () => { await foreach (var chunk in CliRunner.Stream(cli, "hi", null)) seen += chunk; }, 2);
        Assert.Contains("half", seen);
    }

    // MARK: Translation

    private static TranslationLanguage Target(string text, TranslationPair pair, TranslationLanguage source = TranslationLanguage.Auto) => Translator.Resolve(text, TranslationLanguage.Auto, pair, source).Target;
    private static TranslationPair Pair(TranslationLanguage first, TranslationLanguage second, params string[] preferred) => new(first, second, preferred.Length > 0 ? preferred : null);

    [Fact]
    public void ForeignTextGoesIntoTheFirstLanguageAndTheFirstIntoTheSecond()
    {
        var chinese = Pair(TranslationLanguage.SimplifiedChinese, TranslationLanguage.English);
        Assert.Equal(TranslationLanguage.English, Target("今天去公园看樱花，人很多。", chinese));
        Assert.Equal(TranslationLanguage.SimplifiedChinese, Target("The meeting starts at three.", chinese));
        Assert.Equal(TranslationLanguage.SimplifiedChinese, Target("明日の会議は三時からです。", chinese));
        Assert.Equal(TranslationLanguage.English, Target("今天下午三點開會，請帶上報告。", chinese)); // readable already

        var english = Pair(TranslationLanguage.English, TranslationLanguage.Japanese);
        Assert.Equal(TranslationLanguage.English, Target("Der Zug fährt heute leider nicht pünktlich ab.", english));
        Assert.Equal(TranslationLanguage.English, Target("Il treno oggi purtroppo non parte in orario.", english));
        Assert.Equal(TranslationLanguage.Japanese, Target("The meeting starts at three.", english));
        Assert.Equal(TranslationLanguage.Japanese, Target("hotel", english));

        var both = Pair(TranslationLanguage.SimplifiedChinese, TranslationLanguage.TraditionalChinese);
        Assert.Equal(TranslationLanguage.SimplifiedChinese, Target("今天下午三點開會，請帶上報告。", both));
        Assert.Equal(TranslationLanguage.TraditionalChinese, Target("今天下午三点开会，请带上报告。", both));
    }

    [Fact]
    public void ACorrectedSourceDecidesTheDirection()
    {
        var pair = Pair(TranslationLanguage.English, TranslationLanguage.German);
        Assert.Equal(TranslationLanguage.German, Target("Gift", pair));
        Assert.Equal(TranslationLanguage.English, Target("Gift", pair, TranslationLanguage.German));
        Assert.Equal(TranslationLanguage.French, Translator.Resolve("Gift", TranslationLanguage.French, pair, TranslationLanguage.German).Target);
    }

    [Theory]
    [InlineData("zh-Hans-CN,en-US", "auto", "auto", "zh-CN", "en")]
    [InlineData("zh-HK", "auto", "auto", "zh-TW", "en")]
    [InlineData("de-DE,en-DE", "auto", "auto", "de", "en")]
    [InlineData("en-US,ja-JP", "auto", "auto", "en", "ja")]
    [InlineData("en-US", "auto", "auto", "en", "zh-CN")]
    [InlineData("it-IT,fr-FR", "auto", "auto", "fr", "en")]
    [InlineData("zh-Hans-CN", "en", "auto", "en", "zh-CN")]
    [InlineData("zh-Hans-CN", "en", "en", "en", "zh-CN")]
    public void TheAutomaticPairFollowsTheComputer(string preferred, string first, string second, string one, string two)
    {
        var pair = new TranslationPair(EnumExtensions.ParseRaw<TranslationLanguage>(first)!.Value, EnumExtensions.ParseRaw<TranslationLanguage>(second)!.Value, preferred.Split(','));
        Assert.Equal((one, two), (pair.First.Raw(), pair.Second.Raw()));
    }

    [Fact]
    public async Task GoogleIsAskedInTheBodyAndItsAnswersAreRead()
    {
        using var box = new Sandbox();
        box.Settings.DefaultTranslationTarget = TranslationLanguage.SimplifiedChinese;
        box.Reply("""[["你好 & 再见","en"]]""");
        var result = await Translator.Translate("Hello & goodbye, my friends", TranslationLanguage.Auto, box.Settings.ActiveTranslation, box.Settings);
        Assert.Equal(("你好 & 再见", "en", TranslationLanguage.SimplifiedChinese), (result.Text, result.DetectedSource, result.Target));
        Assert.Contains("client=dict-chrome-ex&sl=auto&tl=zh-CN", box.Address);
        Assert.Contains("Hello%20%26%20goodbye", box.Body);
        Assert.Equal("译", Translator.ParseGoogle("""["译"]"""));
        Assert.Equal("一二", Translator.ParseGoogle("""[[["一","a",null],["二","b",null]],null,"en"]"""));
        Assert.Null(Translator.ParseGoogle("<html>"));
        box.Reply("", HttpStatusCode.TooManyRequests);
        Assert.Contains("429", (await Check.Fails(() => Translator.Translate("Hi there", TranslationLanguage.Auto, box.Settings.ActiveTranslation, box.Settings), 429)).Message);
        await Check.Fails(() => Translator.Translate("x", TranslationLanguage.Auto, box.Settings.ActiveTranslation with { IsEnabled = false }, box.Settings), 403);
    }

    [Fact]
    public async Task DeepLKeysChooseTheirServer()
    {
        using var box = new Sandbox();
        var deepl = TranslationProvider.Defaults.First(p => p.Kind == TranslationKind.DeepL) with { IsEnabled = true };
        await Check.Fails(() => Translator.Translate("x", TranslationLanguage.English, deepl, box.Settings), 428);
        box.Reply("""{"translations":[{"text":"Hello"}]}""");
        Secrets.Save("abc:fx", deepl.Id, deepl.EndpointURL);
        Assert.Equal("Hello", (await Translator.Translate("你好", TranslationLanguage.English, deepl, box.Settings, TranslationLanguage.TraditionalChinese)).Text);
        Assert.Equal(("api-free.deepl.com", "DeepL-Auth-Key abc:fx"), (box.Requests[^1].Message.RequestUri!.Host, box.Header("Authorization")));
        Assert.Equal("ZH", JsonNode.Parse(box.Body)!["source_lang"]!.ToString());
        Secrets.Save("abc", deepl.Id, deepl.EndpointURL);
        await Translator.Translate("你好", TranslationLanguage.English, deepl, box.Settings);
        Assert.Equal("api.deepl.com", box.Requests[^1].Message.RequestUri!.Host);
        Assert.Null(JsonNode.Parse(box.Body)!["source_lang"]);
    }

    [Fact]
    public async Task AnAiEngineUsesItsOwnConnectionOrSaysWhyNot()
    {
        using var box = new Sandbox();
        box.Settings.ApiProviders = [Local with { Model = "big" }];
        box.Settings.ActiveAPIProviderID = "api.gone";
        box.Settings.PreferredAIRoute = AiRoute.DesktopApp;
        var engine = new TranslationProvider { Id = "t", Name = "T", Kind = TranslationKind.AiChannel, LinkedAPIProviderID = Local.Id, LinkedModel = "small", CustomPrompt = "To {{target_lang}}: {{text}}" };
        Assert.Equal("small", engine.LinkedApi(box.Settings)!.Model);
        Assert.Null(engine.Problem(box.Settings));
        Assert.NotNull((engine with { LinkedAPIProviderID = "api.gone" }).Problem(box.Settings));
        Assert.NotNull((engine with { LinkedAPIProviderID = null, LinkedModel = null }).Problem(box.Settings)); // a desktop app cannot answer in the background

        box.Events("""{"choices":[{"delta":{"content":"Good "}}]}""", """{"choices":[{"delta":{"content":"day "}}]}""");
        var partial = new List<string>();
        var result = await Translator.Translate("Guten Tag {{target_lang}}", TranslationLanguage.English, engine, box.Settings, TranslationLanguage.German, partial.Add);
        Assert.Equal("Good day", result.Text);
        Assert.Equal(["Good ", "Good day "], partial);
        var prompt = JsonNode.Parse(box.Body)!["messages"]![0]!["content"]!.ToString();
        Assert.Contains(TranslationLanguage.German.PromptName(), prompt.Split('\n')[0]);
        Assert.EndsWith($"To {TranslationLanguage.English.PromptName()}: Guten Tag {{{{target_lang}}}}", prompt); // the text itself is never a template
    }

    [Fact]
    public async Task TheDefaultAiNeverChangesOverInSecret()
    {
        using var box = new Sandbox();
        box.Settings.ApiProviders = [Local];
        box.Settings.ActiveAPIProviderID = Local.Id;
        box.Settings.CliConfigs = [new() { Id = "c", Name = "C", Kind = CliKind.Custom, ExecutableNameOrPath = "surely-not-installed", IsEnabled = true }];
        await Check.Fails(() => Check.All(DefaultAi.Stream(box.Settings, "x")), 404);
        box.Settings.PreferredAIRoute = AiRoute.DesktopApp;
        await Check.Fails(() => Check.All(DefaultAi.Stream(box.Settings, "x")), 400);
        Assert.Empty(box.Requests);
        box.Settings.PreferredAIRoute = AiRoute.DirectApi;
        box.Events("""{"choices":[{"delta":{"content":"ok"}}]}""");
        Assert.Equal(["ok"], await Check.All(DefaultAi.Stream(box.Settings, "x")));
    }

    // MARK: Search

    [Fact]
    public void WebSearchesKeepEveryCharacter()
    {
        var google = SearchEngine.Defaults[0];
        Assert.EndsWith("q=C%2B%2B%20AT%26T%20%23%3F", google.Url(" C++ AT&T #? ")!.AbsoluteUri);
        Assert.Null(google.Url("  "));
        Assert.Equal("https://x.example/find/a%2Fb", (google with { UrlTemplate = "https://x.example/find/***" }).Url("a/b")!.AbsoluteUri);
        Assert.Equal("https://x.example/?s=a", (google with { UrlTemplate = "https://x.example/?s=" }).Url("a")!.AbsoluteUri);
    }

    [Fact]
    public async Task SearchServicesAreAskedAndRead()
    {
        using var box = new Sandbox();
        SearchEngine Engine(SearchKind kind) { var e = SearchEngine.Defaults.First(e => e.Kind == kind) with { IsEnabled = true, MaxResults = 3 }; Secrets.Save("k", e.Id, e.Destination); return e; }

        box.Reply("""{"success":true,"data":{"web":[{"title":"A","url":"https://a.example","description":"one"},{"metadata":{"sourceURL":"https://b.example","title":"B"},"markdown":"two"}]}}""");
        var fire = await SearchService.Search("q", Engine(SearchKind.Firecrawl));
        Assert.Equal([new("A", "https://a.example", "one"), new("B", "https://b.example", "two")], fire.Hits);
        Assert.Equal("Bearer k", box.Header("Authorization"));
        box.Reply("""{"data":[{"title":"old","url":"https://o.example"}]}""");
        Assert.Single((await SearchService.Search("q", Engine(SearchKind.Firecrawl))).Hits);
        box.Reply("""{"success":false,"error":"no credits"}""");
        Assert.Contains("no credits", (await Check.Fails(() => SearchService.Search("q", Engine(SearchKind.Firecrawl)))).Message);

        box.Reply("""{"answer":"42","results":[{"title":"T","url":"https://t.example","content":"c"}]}""");
        Assert.Equal("42", (await SearchService.Search("q", Engine(SearchKind.Tavily))).Summary);
        box.Reply("""{"results":[{"title":"E","url":"https://e.example","highlights":["x","y"]}]}""");
        Assert.Equal("x … y", (await SearchService.Search("q", Engine(SearchKind.Exa))).Hits[0].Snippet);
        Assert.Equal("k", box.Header("x-api-key"));
        box.Reply("""{"web":{"results":[{"title":"B","url":"https://b.example","description":"d"}]}}""");
        Assert.Equal("d", (await SearchService.Search("a&b", Engine(SearchKind.Brave))).Hits[0].Snippet);
        Assert.EndsWith("?q=a%26b&count=3", box.Address);
        box.Reply("""{"answerBox":{"snippet":"sn"},"organic":[{"title":"S","link":"https://s.example","snippet":"z"}]}""");
        var serper = await SearchService.Search("q", Engine(SearchKind.Serper));
        Assert.Equal(("sn", "https://s.example"), (serper.Summary, serper.Hits[0].Url));

        box.Reply("""{"detail":{"error":"quota"}}""", HttpStatusCode.PaymentRequired);
        Assert.Contains("quota", (await Check.Fails(() => SearchService.Search("q", Engine(SearchKind.Tavily)), 402)).Message);
        await Check.Fails(() => SearchService.Search("q", SearchEngine.Defaults[0]), 400);
        Secrets.Delete("search.api.exa");
        await Check.Fails(() => SearchService.Search("q", SearchEngine.Defaults.First(e => e.Kind == SearchKind.Exa) with { IsEnabled = true }), 428);
    }

    [Fact]
    public async Task AnOwnSearchServiceIsReadByItsPath()
    {
        using var box = new Sandbox();
        var own = new SearchEngine { Id = "s", Name = "S", Kind = SearchKind.CustomHTTP, UrlTemplate = "https://s.example/find?q={{query}}", ResponseJSONPath = "data.items", HeadersJSON = "", BodyTemplate = "", RequiresAPIKey = false };
        box.Reply("""{"data":{"items":[{"name":"N","href":"https://n.example","text":"t"}]}}""");
        Assert.Equal([new("N", "https://n.example", "t")], (await SearchService.Search("a b", own)).Hits);
        Assert.Equal(HttpMethod.Get, box.Requests[^1].Message.Method);
        Assert.Equal("one", (await SearchService.Search("x", own with { ResponseJSONPath = "data.items[0].name" })).Summary is null ? "none" : "one");
        await Check.Fails(() => SearchService.Search("x", own with { ResponseJSONPath = "nope" }), 422);
        box.Reply("just text");
        Assert.Equal("just text", (await SearchService.Search("x", own with { BodyTemplate = "{\"q\":\"{{query}}\"}" })).Summary);
        Assert.Equal(HttpMethod.Post, box.Requests[^1].Message.Method);
    }

    [Fact]
    public void ResultsBecomeSafeMarkdown() => Check.In(AppLanguage.English, () =>
    {
        var answer = new SearchAnswer("q", "E", " all ", [new("A [x]\ny", "https://a.example/(1)", new string('z', 300)), new("Bad", "javascript:alert(1)", "")]);
        Assert.Equal($"### Summary\nall\n\n---\n\n1. [A (x) y](https://a.example/%281%29) · `a.example`\n{new string('z', 280)}…\n\n2. **Bad**", answer.Markdown);
        Assert.Contains("No search results", new SearchAnswer("q", "E", null, []).Markdown);
    });

    // MARK: Speech

    [Fact]
    public void TheVoiceFollowsTheLanguageOfTheText()
    {
        SpeechVoice[] voices = [new("en1", "Zira", "en-US"), new("zh1", "Huihui", "zh-CN"), new("tw1", "Hanhan", "zh-TW"), new("ja1", "Haruka", "ja-JP")];
        string? Voice(string text, string chosen = "", params string[] user) => SpeechService.Pick(text, voices, chosen, user.Length > 0 ? user : ["en-US"])?.Id;
        Assert.Equal("zh1", Voice("今天下午三点开会，请带上报告。"));
        Assert.Equal("tw1", Voice("今天下午三點開會，請帶上報告。"));
        Assert.Equal("ja1", Voice("明日の会議は三時からです。"));
        Assert.Equal("en1", Voice("The meeting starts at three this afternoon.", "", "zh-Hans-CN"));
        Assert.Equal("en1", Voice("hotel", "", "zh-Hans-CN"));
        Assert.Equal("zh1", Voice("你好", "", "zh-Hans-CN"));
        Assert.Equal("zh1", Voice("今天下午三点开会，请带上报告。", "en1")); // the chosen voice cannot speak Chinese
        Assert.Equal("zh1", Voice("The meeting starts at three.", "zh1")); // and this one can read Latin letters
        Assert.Null(SpeechService.Pick("Bonjour tout le monde", []));
        Assert.Equal((1.0, 2.0, 0.5), (SpeechService.Rate(0.5, 1), SpeechService.Rate(0.5, 2), SpeechService.Rate(0.25, 1)));
    }

    [Fact]
    public async Task AVoiceServerGetsTheVoiceForTheLanguage()
    {
        using var box = new Sandbox();
        var kokoro = new SpeechProvider { Id = "t", Name = "K", Kind = SpeechKind.OpenAICompatible, EndpointURL = "http://127.0.0.1:8880/v1/audio/speech", Model = "kokoro", VoiceName = "af_heart, zh=zf_xiaobei", RequiresAPIKey = false };
        Assert.Equal("af_heart", kokoro.VoiceFor("The meeting starts at three."));
        Assert.Equal("alloy", (kokoro with { VoiceName = " " }).VoiceFor("hi"));
        box.Reply("sound");
        Assert.Equal("sound", Encoding.UTF8.GetString(await SpeechService.Fetch("今天下午三点开会，请带上报告。", kokoro)));
        Assert.Equal("zf_xiaobei", JsonNode.Parse(box.Body)!["voice"]!.ToString());
        await Check.Fails(() => SpeechService.Fetch("x", kokoro with { RequiresAPIKey = true }), 428);
    }

    // MARK: Hidden things

    private static string[] Kinds(string line) => [.. Sensitive.Find(line).Select(h => h.Kind.ToString())];
    private static string[] Hidden(string line) => [.. Sensitive.Find(line).OrderBy(h => h.Start).Select(h => line.Substring(h.Start, h.Length))];

    [Fact]
    public void SensitiveTextIsFound()
    {
        Assert.Equal(["NationalId"], Kinds("身份证 11010519491231002X"));
        Assert.Empty(Kinds("身份证 110105194912310021"));
        Assert.Equal(["BankCard"], Kinds("卡号 4111 1111 1111 1111"));
        Assert.Empty(Kinds("订单 4111 1111 1111 1112"));
        Assert.Equal(["hunter2!"], Hidden("password: hunter2!"));
        Assert.Equal(["482913"], Hidden("您的验证码为 482913，5分钟内有效"));
        Assert.Equal(["MobilePhone"], Kinds("电话 138 0013 8000"));
        foreach (var (text, number) in new[] { ("Call +1 (415) 555-0123 now", "+1 (415) 555-0123"), ("座机 010-12345678。", "010-12345678"), ("Tel. 415-555-0123", "415-555-0123"), ("0755 1234 5678", "0755 1234 5678"), ("+44 20 7946 0958", "+44 20 7946 0958"), ("400-800-8820", "400-800-8820") })
            Assert.Equal([number], Hidden(text));
        foreach (var text in new[] { "2026-12-26 10:20", "2026-12-26", "version 1.24.3.4012", "1000 2000 3000", "pages 100-200", "ISBN 978-7-111-12345-6", "CVE-2024-12345", "12:30:45", "3.1415926535", "https://a.example/123-456-7890/x" }) Assert.DoesNotContain("PhoneNumber", Kinds(text));
        Assert.Equal(["SuspectedSecret"], Kinds("secret xK9mP2qR7vL4nW8tY3zB6cF1 here"));
        Assert.Empty(Kinds("UIApplicationDidFinishLaunching12 testRenderVisualSnapshots2x version 1.24.3"));
        Assert.Equal(["DE89 3704 0044 0532 0130 00"], Hidden("IBAN DE89 3704 0044 0532 0130 00 BIC"));
        Assert.Empty(Kinds("DE89 3704 0044 0532 0130 02"));
        Assert.Equal(["E12345678"], Hidden("护照号：E12345678"));
        Assert.Equal(["912803456"], Hidden("Passport No. 912803456"));
        Assert.Equal(["Passport"], Kinds("P<CHNZHANG<<SAN<<<<<<<<<<<<<<<<<<<<<<<<<<<<<"));
        Assert.Empty(Kinds("passport photos cost extra"));
        Assert.Equal(["CompanyId"], Kinds("91350100M000100Y43"));
        Assert.Empty(Kinds("91350100M000100Y44"));
        Assert.Equal(["京A·12345", "粤BD12345"], Hidden("车牌 京A·12345，粤BD12345"));
        Assert.Equal(["2001:db8:85a3::8a2e:370:7334"], Hidden("ping 2001:db8:85a3::8a2e:370:7334 ok"));
        Assert.Empty(Kinds("12:30:45 std::vector aa:bb:cc:dd:ee:ff ::1"));
        Assert.Equal(["上海市浦东新区世纪大道100号5楼502室"], Hidden("收件地址 上海市浦东新区世纪大道100号5楼502室"));
        Assert.Equal(["1600 Amphitheatre Parkway, Mountain View, CA 94043"], Hidden("Visit 1600 Amphitheatre Parkway, Mountain View, CA 94043"));
        Assert.Empty(Kinds("第3号线沿着这条路走"));
        var hex = string.Concat(Enumerable.Repeat("4f3edf983ac636a6", 4));
        Assert.Equal(["0x" + hex], Hidden("key 0x" + hex));
        Assert.Empty(Kinds("sha256:" + hex));
        const string phrase = "legal winner thank year wave sausage worth useful legal winner thank yellow";
        Assert.Equal([phrase], Hidden("my seed phrase is " + phrase));
        Assert.Empty(Kinds("people often think that this kind of long sentence about nothing might look like the phrase above"));
    }

    [Fact]
    public void AKeyReadFromAPictureIsHiddenAsAWhole()
    {
        foreach (var broken in new[] { "Ab3.dEtGhligkhmNOp.QrStUxWxz.12345", "Ab3.dEtehli9khmNOpQrStuvWxXZ.123.45" }) Assert.Equal([(0, broken.Length)], Sensitive.Find(broken, isOcr: true).Select(h => (h.Start, h.Length)));
        foreach (var harmless in new[] { "PopAllInOne-1.2.3-arm64.dmg", "com.apple.security.temporary-exception.files", "https://github.com/apple/swift-nio/blob/main/Sources/NIOCore/ByteBuffer-core.swift", "AppCoordinator.swift:303" }) Assert.Empty(Sensitive.Find(harmless, isOcr: true));
    }

    [Fact]
    public void OnlyKeysAreMaskedForAnAi() => Check.In(AppLanguage.English, () =>
    {
        var (text, count) = Sensitive.MaskSecrets("key: sk-abcdefghijklmnopqrstuvwx and call 13800138000");
        Assert.Equal(("key: [REDACTED] and call 13800138000", 1), (text, count));
        Assert.Equal(0, Sensitive.MaskSecrets("Charge the battery overnight.").Count);
    });

    [Fact]
    public void ALongTextIsSearchedQuickly()
    {
        var random = new Random(1);
        var base64 = Convert.ToBase64String([.. Enumerable.Range(0, 300_000).Select(_ => (byte)random.Next(256))]);
        var watch = System.Diagnostics.Stopwatch.StartNew();
        foreach (var text in new[] { base64, new string('a', 400_000), new string('1', 400_000), string.Concat(Enumerable.Repeat("今天天气很好我们去公园散步", 20_000)), string.Concat(Enumerable.Repeat("some words in a row ", 20_000)), string.Concat(Enumerable.Repeat("1 2-", 100_000)) }) Sensitive.MaskSecrets(text);
        Assert.True(watch.Elapsed.TotalSeconds < 8, $"{watch.Elapsed}");
    }
}
