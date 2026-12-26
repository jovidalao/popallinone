using System.Text;
using System.Text.Json.Nodes;

namespace PopAllInOne;

public sealed record TranslationResult(string Text, string DetectedSource, TranslationLanguage Target, string Provider);

public static class Translator
{
    /// The language to read or translate `text` in when an engine must be told one. A word or two is too little to tell ("hotel" could be anything),
    /// so an unsure guess becomes the user's own language in that script, else English.
    public static string LikelyLanguage(string text, IEnumerable<string>? preferred = null)
    {
        var detected = LanguageDetector.Detect(text);
        var own = (preferred ?? PreferredLanguages()).FirstOrDefault(p => detected is null ? IsLatin(p)
            : p.Split('-')[0].Equals(detected.Split('-')[0], StringComparison.OrdinalIgnoreCase) && (!detected.StartsWith("zh") || Languages.OfCode(p) == Languages.OfCode(detected)));
        return own ?? detected ?? "en";
    }

    /// Written in Latin letters, as far as this app needs to know.
    internal static bool IsLatin(string code) => code.ToLowerInvariant().Split('-')[0] is not ("zh" or "ja" or "ko" or "ru" or "uk" or "bg" or "sr" or "el" or "he" or "ar" or "fa" or "ur" or "hi" or "bn" or "ta" or "te" or "th" or "ka" or "hy");

    /// `source`: what the user says the text is in, when the guess was wrong. Auto guesses, leaning towards `pair` for a text too short to tell, because the guess decides the direction.
    public static (string Detected, TranslationLanguage Target) Resolve(string text, TranslationLanguage requested, TranslationPair pair, TranslationLanguage source = TranslationLanguage.Auto)
    {
        var language = source != TranslationLanguage.Auto ? source.Raw() : LikelyLanguage(text.Length > 4000 ? text[..4000] : text, [pair.First.Raw(), pair.Second.Raw()]);
        var code = language.StartsWith("zh") ? Languages.OfCode(language) == TranslationLanguage.TraditionalChinese ? "zh-Hant" : "zh-Hans" : language.Split('-')[0];
        return (code, requested == TranslationLanguage.Auto ? pair.Target(code) : requested);
    }

    /// `onPartial` gets all the text so far while an AI is still writing. The other engines answer in one piece.
    public static async Task<TranslationResult> Translate(string text, TranslationLanguage target, TranslationProvider provider, Settings settings,
        TranslationLanguage source = TranslationLanguage.Auto, Action<string>? onPartial = null, CancellationToken cancel = default)
    {
        if (!provider.IsEnabled) throw new PopException(L($"Translation engine \"{provider.DisplayName}\" is disabled. Enable it in Settings or switch to another engine.", $"翻译引擎「{provider.DisplayName}」当前已停用，请在设置中启用或切换其他引擎"), 403);
        if (provider.Problem(settings) is { } problem) throw new PopException(L($"Translation engine \"{provider.DisplayName}\": {problem}", $"翻译引擎「{provider.DisplayName}」：{problem}"), 428);
        var (detected, into) = Resolve(text, target, settings.TranslationPair, source);
        var result = provider.Kind switch
        {
            TranslationKind.GoogleWeb => await Google(text, source, into, provider.EndpointURL, cancel),
            TranslationKind.DeepL => await DeepL(text, source, into, provider, cancel),
            TranslationKind.CustomHTTP => await Custom(text, detected, into, provider, cancel),
            _ => await WithAi(text, source, into, provider, settings, onPartial, cancel)
        };
        return new(result.Trim(), detected, into, provider.DisplayName);
    }

    private static async Task<string> Google(string text, TranslationLanguage source, TranslationLanguage target, string endpoint, CancellationToken cancel)
    {
        if (endpoint.Trim().Length == 0 || endpoint == TranslationProvider.LegacyGoogleEndpoint) endpoint = TranslationProvider.GoogleEndpoint;
        var client = endpoint == TranslationProvider.GoogleEndpoint ? "dict-chrome-ex" : "gtx";
        var url = $"{endpoint}{(endpoint.Contains('?') ? '&' : '?')}client={client}&sl={source.Raw()}&tl={target.Raw()}&dt=t";
        var request = Http.Post(url, "q=" + Http.Encode(text), "application/x-www-form-urlencoded"); // in the body, so that a long text never hits the limit of an address
        request.Headers.TryAddWithoutValidation("User-Agent", "Mozilla/5.0");
        byte[] answer;
        try { answer = await Http.Send(request, L("Google Translate", "Google 翻译"), 15, cancel); }
        catch (PopException e) when (e.Code == 429)
        {
            throw new PopException(L("Google Translate returned HTTP 429 (rate-limited by Google; try again later or switch to AI / DeepL).", "Google 翻译服务返回 HTTP 429（请求过于频繁被 Google 限流，可稍后再试或切换 AI / DeepL）"), 429);
        }
        return ParseGoogle(Encoding.UTF8.GetString(answer)) ?? throw new PopException(L("Failed to parse Google Translate response.", "无法解析 Google 翻译返回内容"), 422);
    }

    /// `[["译文","en"]]` when the source is guessed, `["译文"]` when it is fixed, `[[["译","src",…],…],…]` from the older address.
    internal static string? ParseGoogle(string body)
    {
        if (Json.TryParse(body) is not JsonArray { Count: > 0 } root) return null;
        static string? Of(JsonNode? node) => node is JsonValue v && v.TryGetValue(out string? s) ? s : null;
        if (Of(root[0]) is { } plain) return plain;
        if (root[0] is not JsonArray { Count: > 0 } inner) return null;
        if (Of(inner[0]) is { } first) return first;
        var parts = inner.Select(p => p is JsonArray { Count: > 0 } sentence ? Of(sentence[0]) : null).OfType<string>().ToList();
        return parts.Count > 0 ? string.Concat(parts) : null;
    }

    private static async Task<string> DeepL(string text, TranslationLanguage source, TranslationLanguage target, TranslationProvider provider, CancellationToken cancel)
    {
        var key = Secrets.Read(provider.Id, provider.EndpointURL) ?? "";
        // Keys of the free plan end in ":fx" and only work at api-free, the others only at api. An address of the user's own is left alone.
        const string free = "https://api-free.deepl.com/v2/translate", pro = "https://api.deepl.com/v2/translate";
        var url = provider.EndpointURL is free or pro ? key.EndsWith(":fx") ? free : pro : provider.EndpointURL;
        var body = new JsonObject { ["text"] = new JsonArray(text), ["target_lang"] = target.DeepLCode() };
        if (source != TranslationLanguage.Auto) body["source_lang"] = source.DeepLCode()[..2]; // a source has no script: ZH, EN…
        var request = Http.Post(url, body);
        request.Headers.TryAddWithoutValidation("Authorization", "DeepL-Auth-Key " + key);
        var json = Json.TryParse(Encoding.UTF8.GetString(await Http.Send(request, "DeepL", 18, cancel)));
        return JsonPath.Text(json, provider.ResponseJSONPath.Trim().Length > 0 ? provider.ResponseJSONPath : "translations[0].text")
            ?? throw new PopException(L("Failed to parse translation from DeepL response.", "未能从 DeepL 响应解析出译文"), 422);
    }

    private static async Task<string> Custom(string text, string from, TranslationLanguage target, TranslationProvider provider, CancellationToken cancel)
    {
        var key = Secrets.Read(provider.Id, provider.EndpointURL) ?? "";
        var body = Placeholder.Fill(provider.BodyTemplate, name => name switch { "text" => Json.Escape(text), "from" => from, "to" => target.Raw(), "api_key" => key, _ => null });
        var request = Http.Post(provider.EndpointURL, body, "application/json");
        Http.AddHeaders(request, provider.HeadersJSON, key);
        return OcrService.Answer(Encoding.UTF8.GetString(await Http.Send(request, provider.DisplayName, 20, cancel)), provider.ResponseJSONPath);
    }

    private static async Task<string> WithAi(string text, TranslationLanguage source, TranslationLanguage target, TranslationProvider provider, Settings settings, Action<string>? onPartial, CancellationToken cancel)
    {
        // The local model only knows its own prompt. The others are told when the user corrected the language of the text.
        var template = source == TranslationLanguage.Auto || provider.LinkedModel == TranslationProvider.HyMTModel ? provider.CustomPrompt
            : L($"The source text is in {source.PromptName()}.", $"原文语言：{source.PromptName()}。") + "\n" + provider.CustomPrompt;
        var prompt = Placeholder.Fill(template, name => name switch { "target_lang" => target.PromptName(), "text" => text, _ => null });
        var chunks = provider.LinkedApi(settings) is { } api ? ApiRunner.Stream(api, [new(true, prompt)], null, cancel) : DefaultAi.Stream(settings, prompt, cancel);
        var all = new StringBuilder();
        await foreach (var chunk in chunks) onPartial?.Invoke(all.Append(chunk).ToString());
        return all.ToString();
    }
}

/// The AI that answers in the background when the user has not picked one: exactly the one from the settings. It never changes over to another channel on its own.
public static class DefaultAi
{
    /// Asks the plugin with this id. Connected by the plugin store.
    public static Func<string, string, CancellationToken, IAsyncEnumerable<string>>? AskPlugin { get; set; }

    public static IAsyncEnumerable<string> Stream(Settings settings, string prompt, CancellationToken cancel = default) => settings.AiRoute switch
    {
        AiRoute.DirectApi => ApiRunner.Stream(settings.ActiveApi ?? throw new PopException(L("Selected Direct AI API provider not found.", "未找到当前指定的直连 AI API 服务商"), 404), [new(true, prompt)], null, cancel),
        AiRoute.AutoCli => CliRunner.Stream(settings.ActiveCli ?? throw new PopException(L("No enabled local AI CLI found. PopAllInOne will not silently fall back to a cloud API; enable a CLI or switch to Direct API.",
            "未检测到已启用的本机 AI CLI，不会自动转投第三方云端 API；请启用 CLI 或切换为「直连 API」策略"), 404), prompt, null, cancel),
        AiRoute.Plugin when AskPlugin is not null => AskPlugin(settings.DefaultPluginAI, prompt, cancel),
        _ => throw new PopException(L("Preferred AI channel is set to Desktop App, which cannot answer in the background. Set the AI channel to CLI / Direct API, or translate with another engine.",
            "当前 AI 首选策略为「桌面客户端」，无法在后台作答；请将 AI 策略改为 CLI / 直连 API，翻译也可改用其他引擎"), 400)
    };
}
