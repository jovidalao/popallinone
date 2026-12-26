using System.Globalization;
using System.Text.Json.Serialization;
using System.Text.RegularExpressions;

namespace PopAllInOne;

/// Entries that ship with the app keep the name they were saved with, so it is shown in today's language as long as the user has not changed it.
internal static class ShippedNames
{
    private static readonly Dictionary<string, (string En, string Zh, string[] Also)> Names = new()
    {
        ["ocr.apple_vision"] = ("On This PC (Offline)", "本机识别（离线）", ["Apple Vision (Built-in Offline)", "Apple Vision（系统本地离线）"]),
        ["ocr.vision_llm"] = ("Vision AI OCR (Uses Configured AI Model)", "多模态 AI 识字（复用已配置 AI 模型）", []),
        ["ocr.baidu_accurate"] = ("Baidu Accurate OCR", "百度高精度 OCR", []),
        ["ocr.tesseract_cli"] = ("Tesseract Local CLI", "Tesseract 本地 CLI", []),
        ["trans.google"] = ("Google Translate", "Google 翻译", []),
        ["trans.ai"] = ("AI Model Translation", "AI 大模型翻译", []),
        ["trans.hymt3"] = ("Hy-MT3 (Local)", "Hy-MT3 本地翻译", []),
        ["search.xiaohongshu"] = ("Xiaohongshu (RED)", "小红书", []),
        ["search.bilibili"] = ("Bilibili", "哔哩哔哩", []),
        ["search.baidu"] = ("Baidu", "百度搜索", []),
        ["search.bing"] = ("Bing", "Bing 必应", []),
        ["search.wikipedia"] = ("Wikipedia", "维基百科", []),
        ["search.scholar"] = ("Google Scholar", "Google 学术", []),
        ["tts.system"] = ("Windows Voice", "Windows 系统语音", ["macOS System Voice", "macOS 系统语音"]),
        ["tts.kokoro"] = ("Kokoro (Local)", "Kokoro 本地语音", []),
        ["note.local_md"] = ("Local Markdown", "本地 Markdown", []),
        ["api.ollama"] = ("Local Ollama", "本地 Ollama", []),
        ["api.magpie"] = ("magpie Local Gateway", "magpie 本地网关", [])
    };

    public static string Of(string id, string name) =>
        Names.TryGetValue(id, out var n) && (name == n.En || name == n.Zh || n.Also.Contains(name)) ? L(n.En, n.Zh) : name;

    public static string Of(string id) => Of(id, Names[id].En);
}

/// What several kinds of services need before they can run.
internal static class Setup
{
    public static string? Address(string url) => Http.IsAddress(url) ? null
        : L("Enter an endpoint URL starting with http:// or https://.", "请填写以 http:// 或 https:// 开头的接口地址");

    public static string? Key(string id, string destination, string? missing = null) =>
        Secrets.BoundElsewhere(id, destination) is { } bound ? L($"The saved key belongs to {bound}. Save the key again.", $"密钥只发往 {bound}，请重新保存密钥")
        : Secrets.Has(id) ? null : missing ?? L("Save an API key first.", "请先保存 API Key");

    public static string? KeyIfUsed(string id, string destination, string templates) => templates.Contains("{{api_key}}")
        ? Key(id, destination, L("Template references {{api_key}}. Save an API key first.", "模板引用了 {{api_key}}，请先保存密钥")) : null;

    public static string NewId(string kind) => $"{kind}.{Guid.NewGuid().ToString("N")[..8]}";
}

// MARK: Reading text from pictures

[JsonConverter(typeof(StrictEnumConverter<OcrKind>))]
public enum OcrKind
{
    /// The name in files is that of the Mac app. On both systems it means: read on this computer.
    [JsonStringEnumMemberName("apple_vision")] OnDevice,
    [JsonStringEnumMemberName("vision_ai")] VisionAI,
    [JsonStringEnumMemberName("baidu_ocr")] Baidu,
    [JsonStringEnumMemberName("custom_http")] CustomHTTP,
    [JsonStringEnumMemberName("custom_cli")] CustomCLI
}

public sealed record OcrProvider
{
    public required string Id { get; init; }
    public required string Name { get; init; }
    public required OcrKind Kind { get; init; }
    public bool IsEnabled { get; init; } = true;
    public string Languages { get; init; } = "zh-Hans,zh-Hant,en-US,ja-JP,ko-KR";
    public bool UseAccurateLevel { get; init; } = true;
    /// The AI connection that reads the picture. Empty: the default one.
    public string LinkedAPIProviderID { get; init; } = "";
    public string OcrPrompt { get; init; } = DefaultPrompt;
    public string EndpointURL { get; init; } = "";
    public string HttpMethod { get; init; } = "POST";
    public string HeadersJSON { get; init; } = "{\"Content-Type\": \"application/json\"}";
    public string BodyTemplate { get; init; } = "{\"image\": \"{{image_base64}}\"}";
    public string ResponseJSONPath { get; init; } = "data.text";
    public string CliCommandTemplate { get; init; } = "tesseract {{image_path}} stdout -l chi_sim+eng";

    public const string OnDeviceId = "ocr.apple_vision";

    public static string DefaultPrompt => L(
        "Extract all text from this image accurately, preserving original paragraph breaks and layout. Output only the extracted text without explanations or prefixes.",
        "请精准识别并提取这张图片中的所有文字，保持原有段落换行和排版，不要添加任何解释或额外前缀。");

    [JsonIgnore] public string DisplayName => ShippedNames.Of(Id, Name);
    [JsonIgnore] public bool NeedsKey => Kind is OcrKind.Baidu or OcrKind.CustomHTTP;

    public ApiProvider? LinkedApi(Settings settings) => settings.ApiProviders.FirstOrDefault(p => p.Id == (LinkedAPIProviderID.Length > 0 ? LinkedAPIProviderID : settings.ActiveAPIProviderID));

    /// Null when it is ready to run.
    public string? Problem(Settings settings)
    {
        switch (Kind)
        {
            case OcrKind.VisionAI:
                if (LinkedApi(settings) is not { } api) return L("Linked AI API provider not found. Select a vision-capable model below.", "未找到关联的 AI API 服务商，请在下方选择一个支持识图的模型");
                if (!api.SupportsVision) return L($"Linked model \"{api.DisplayName}\" does not have vision enabled. Choose a vision-capable model.", $"当前关联的「{api.DisplayName}」未开启识图能力，请换选支持识图的模型");
                return api.Problem is { } reason ? L($"Linked model \"{api.DisplayName}\": {reason}", $"关联模型「{api.DisplayName}」{reason}") : null;
            case OcrKind.Baidu:
                return Setup.Address(EndpointURL) ?? Setup.Key(Id, EndpointURL, L("Save API_KEY:SECRET_KEY or access_token first.", "请先保存 API_KEY:SECRET_KEY 或 access_token"));
            case OcrKind.CustomHTTP:
                return Setup.Address(EndpointURL) ?? Setup.KeyIfUsed(Id, EndpointURL, HeadersJSON + BodyTemplate);
            case OcrKind.CustomCLI:
                if (CommandLine.Split(CliCommandTemplate) is not [var program, ..]) return L("Enter a CLI command template (use {{image_path}} for the image path).", "请填写命令行模板（用 {{image_path}} 代表图片路径）");
                return Programs.Find(program) is null ? L($"{program} was not found in PATH. Install it or click Configure to re-detect.", $"未在 PATH 中找到 {program}，请先安装或点击配置重新检测") : null;
            default:
                return null;
        }
    }

    public static List<OcrProvider> Defaults =>
    [
        new() { Id = OnDeviceId, Name = ShippedNames.Of(OnDeviceId), Kind = OcrKind.OnDevice },
        new() { Id = "ocr.vision_llm", Name = ShippedNames.Of("ocr.vision_llm"), Kind = OcrKind.VisionAI },
        new()
        {
            Id = "ocr.baidu_accurate", Name = ShippedNames.Of("ocr.baidu_accurate"), Kind = OcrKind.Baidu,
            EndpointURL = "https://aip.baidubce.com/rest/2.0/ocr/v1/accurate_basic", ResponseJSONPath = "words_result[].words"
        },
        new() { Id = "ocr.tesseract_cli", Name = ShippedNames.Of("ocr.tesseract_cli"), Kind = OcrKind.CustomCLI, IsEnabled = false }
    ];
}

// MARK: Translation

[JsonConverter(typeof(LenientEnumConverter<TranslationLanguage>))]
public enum TranslationLanguage
{
    [JsonStringEnumMemberName("auto")] Auto,
    [JsonStringEnumMemberName("zh-CN")] SimplifiedChinese,
    [JsonStringEnumMemberName("zh-TW")] TraditionalChinese,
    [JsonStringEnumMemberName("en")] English,
    [JsonStringEnumMemberName("ja")] Japanese,
    [JsonStringEnumMemberName("ko")] Korean,
    [JsonStringEnumMemberName("fr")] French,
    [JsonStringEnumMemberName("de")] German,
    [JsonStringEnumMemberName("es")] Spanish
}

public static class Languages
{
    private static readonly Dictionary<string, (string Own, string En, string Zh)> Names = new()
    {
        ["en"] = ("English", "English", "英语"), ["ja"] = ("日本語", "Japanese", "日语"), ["ko"] = ("한국어", "Korean", "韩语"), ["fr"] = ("Français", "French", "法语"),
        ["de"] = ("Deutsch", "German", "德语"), ["es"] = ("Español", "Spanish", "西班牙语"), ["ru"] = ("Русский", "Russian", "俄语"), ["pt"] = ("", "Portuguese", "葡萄牙语"),
        ["it"] = ("", "Italian", "意大利语"), ["nl"] = ("", "Dutch", "荷兰语"), ["sv"] = ("", "Swedish", "瑞典语"), ["da"] = ("", "Danish", "丹麦语"),
        ["nb"] = ("", "Norwegian", "挪威语"), ["fi"] = ("", "Finnish", "芬兰语"), ["pl"] = ("", "Polish", "波兰语"), ["cs"] = ("", "Czech", "捷克语"), ["tr"] = ("", "Turkish", "土耳其语"),
        ["vi"] = ("", "Vietnamese", "越南语"), ["id"] = ("", "Indonesian", "印度尼西亚语"), ["ro"] = ("", "Romanian", "罗马尼亚语"), ["hu"] = ("", "Hungarian", "匈牙利语"),
        ["uk"] = ("", "Ukrainian", "乌克兰语"), ["el"] = ("", "Greek", "希腊语"), ["he"] = ("", "Hebrew", "希伯来语"), ["ar"] = ("", "Arabic", "阿拉伯语"), ["hi"] = ("", "Hindi", "印地语"), ["th"] = ("", "Thai", "泰语")
    };

    public static string Title(this TranslationLanguage language) => language switch
    {
        TranslationLanguage.Auto => L("Auto", "自动"),
        TranslationLanguage.SimplifiedChinese => L("Simplified Chinese", "简体中文"),
        TranslationLanguage.TraditionalChinese => L("Traditional Chinese", "繁體中文"),
        _ => Names[language.Raw()].Own
    };

    /// The full name in the interface language ("Japanese" / "日语"), which is what translation models are trained on.
    public static string PromptName(this TranslationLanguage language) => language <= TranslationLanguage.TraditionalChinese ? language.Title()
        : L(Names[language.Raw()].En, Names[language.Raw()].Zh);

    public static string ShortLabel(this TranslationLanguage language) => language switch
    {
        TranslationLanguage.Auto => L("Auto", "自动"),
        TranslationLanguage.SimplifiedChinese => L("ZH-CN", "简中"),
        TranslationLanguage.TraditionalChinese => L("ZH-TW", "繁中"),
        _ => language.Raw().ToUpperInvariant()
    };

    public static string DeepLCode(this TranslationLanguage language) => language switch
    {
        TranslationLanguage.Auto or TranslationLanguage.SimplifiedChinese => "ZH-HANS",
        TranslationLanguage.TraditionalChinese => "ZH-HANT",
        _ => language.Raw().ToUpperInvariant()
    };

    /// The supported language of a detected or system code ("zh-Hans", "zh-HK", "en-US", "ja"). Null for any other.
    public static TranslationLanguage? OfCode(string code)
    {
        code = code.ToLowerInvariant();
        if (code.StartsWith("zh")) return !code.Contains("hans") && new[] { "hant", "tw", "hk", "mo" }.Any(code.Contains) ? TranslationLanguage.TraditionalChinese : TranslationLanguage.SimplifiedChinese;
        return EnumExtensions.ParseRaw<TranslationLanguage>(code.Split('-', '_')[0]) is { } found and not TranslationLanguage.Auto ? found : null;
    }

    /// Simplified and Traditional Chinese are one language here: a reader of either can read the other.
    public static bool IsSameAs(this TranslationLanguage language, string code) => language.Raw()[..2] == code.ToLowerInvariant().Split('-')[0];

    /// The name of a detected language for the user.
    public static string NameOfCode(string code)
    {
        if (code.Length == 0) return L("Auto-Detect", "自动检测");
        if (code.StartsWith("zh", StringComparison.OrdinalIgnoreCase)) return OfCode(code)!.Value.Title();
        if (Names.TryGetValue(code.ToLowerInvariant().Split('-')[0], out var n)) return n.Own.Length > 0 ? n.Own : L(n.En, n.Zh);
        try { return CultureInfo.GetCultureInfo(code).EnglishName; } catch (CultureNotFoundException) { return code; }
    }
}

/// What "Auto" switches between: anything else goes into `First`, and text that is already in `First` goes into `Second`.
public sealed record TranslationPair
{
    public TranslationLanguage First { get; }
    public TranslationLanguage Second { get; }

    /// Auto follows this computer: its preferred language first, then English, or for an English reader the next language they use.
    public TranslationPair(TranslationLanguage first = TranslationLanguage.Auto, TranslationLanguage second = TranslationLanguage.Auto, IEnumerable<string>? preferred = null)
    {
        var own = (preferred ?? PreferredLanguages()).Select(Languages.OfCode).OfType<TranslationLanguage>().ToList();
        First = first != TranslationLanguage.Auto ? first : own.Count > 0 ? own[0] : TranslationLanguage.English;
        Second = second != TranslationLanguage.Auto && second != First ? second
            : own.Prepend(TranslationLanguage.English).Append(TranslationLanguage.SimplifiedChinese).First(l => !l.IsSameAs(First.Raw()));
    }

    public TranslationLanguage Target(string detected) => First.IsSameAs(detected) && Languages.OfCode(detected) != Second ? Second : First;
}

[JsonConverter(typeof(StrictEnumConverter<TranslationKind>))]
public enum TranslationKind
{
    [JsonStringEnumMemberName("google_web")] GoogleWeb,
    /// Part of macOS. An entry from a Mac's backup is left out here.
    [JsonStringEnumMemberName("apple")] Apple,
    [JsonStringEnumMemberName("ai_channel")] AiChannel,
    [JsonStringEnumMemberName("deepl")] DeepL,
    [JsonStringEnumMemberName("custom_http")] CustomHTTP
}

public sealed record TranslationProvider
{
    public required string Id { get; init; }
    public required string Name { get; init; }
    public required TranslationKind Kind { get; init; }
    public bool IsEnabled { get; init; } = true;
    public string EndpointURL { get; init; } = "";
    public string HeadersJSON { get; init; } = "{\"Content-Type\": \"application/json\"}";
    public string BodyTemplate { get; init; } = "{\"text\": \"{{text}}\", \"source\": \"{{from}}\", \"target\": \"{{to}}\"}";
    public string ResponseJSONPath { get; init; } = "data.text";
    public string CustomPrompt { get; init; } = DefaultPrompt;
    /// AI engines only: the connection this engine always uses, and a model to use instead of that connection's own. Null: the default AI.
    public string? LinkedAPIProviderID { get; init; }
    public string? LinkedModel { get; init; }
    /// Whether the user left this engine's row open in the translation window. Only an open row sends a request.
    public bool? StaysOpen { get; init; }

    public const string GoogleEndpoint = "https://clients5.google.com/translate_a/t";
    /// Answers with a captcha page now, so a saved entry moves to the one above.
    public const string LegacyGoogleEndpoint = "https://translate.googleapis.com/translate_a/single";
    public const string HyMTModel = "hf.co/tencent/Hy-MT3-1.8B-GGUF:Q4_K_M";

    public static string DefaultPrompt => L(
        "Translate the following content accurately and naturally into {{target_lang}}, preserving formatting and technical terms. Output only the translation without extra explanations:\n\n{{text}}",
        "请将以下内容精准自然地翻译为{{target_lang}}，保留格式与专业术语，只直接输出译文，不要额外解释：\n\n{{text}}");

    /// Wording from the model card: Hy-MT is trained on it.
    private static string HyMTPrompt => L(
        "Translate the following text into {{target_lang}}. Note that you should only output the translated result without any additional explanation:\n\n{{text}}",
        "将以下文本翻译为{{target_lang}}，注意只需要输出翻译后的结果，不要额外解释：\n\n{{text}}");

    [JsonIgnore] public string DisplayName => ShippedNames.Of(Id, Name);
    [JsonIgnore] public bool NeedsKey => Kind is TranslationKind.DeepL or TranslationKind.CustomHTTP;

    /// The connection this engine is tied to, with its own model filled in. Null when it follows the default, or the connection is gone.
    public ApiProvider? LinkedApi(Settings settings) => settings.ApiProviders.FirstOrDefault(p => p.Id == LinkedAPIProviderID) is { } api
        ? string.IsNullOrWhiteSpace(LinkedModel) ? api : api with { Model = LinkedModel.Trim() } : null;

    /// Null when it is ready to run.
    public string? Problem(Settings settings)
    {
        switch (Kind)
        {
            case TranslationKind.GoogleWeb:
                return Http.IsAddress(EndpointURL) ? null : L("Invalid endpoint URL. Restore default or enter an http(s) URL.", "接口地址无效，请恢复默认地址或填写 http(s) 地址");
            case TranslationKind.Apple:
                return L("Only available on a Mac.", "仅在 Mac 上可用");
            case TranslationKind.DeepL:
                return Setup.Address(EndpointURL) ?? Setup.Key(Id, EndpointURL, L("Save your DeepL Auth Key first.", "请先保存 DeepL Auth Key"));
            case TranslationKind.CustomHTTP:
                return Setup.Address(EndpointURL) ?? Setup.KeyIfUsed(Id, EndpointURL, HeadersJSON + BodyTemplate);
        }
        if (LinkedAPIProviderID is not null)
        {
            if (LinkedApi(settings) is not { } linked) return L("The AI connection chosen for this engine was removed. Choose another one.", "为此引擎指定的 AI 连接已被删除，请重新选择");
            return linked.Problem is { } reason ? L($"\"{linked.DisplayName}\": {reason}", $"「{linked.DisplayName}」{reason}") : null;
        }
        switch (settings.AiRoute)
        {
            case AiRoute.DirectApi:
                if (settings.ActiveApi is not { } api) return L("No default API provider selected. Configure one in AI Connections.", "当前未选择默认 API 服务商，请前往「AI 连接」配置");
                return api.Problem is { } reason ? L($"Default API \"{api.DisplayName}\": {reason}", $"默认 API「{api.DisplayName}」{reason}") : null;
            case AiRoute.AutoCli:
                if (!settings.CliConfigs.Any(c => c.IsEnabled)) return L("No AI CLI tool is enabled. Enable one in AI Connections › CLI.", "尚未启用任何 AI 命令行工具，请前往「AI 连接 › 命令行」启用");
                return settings.ActiveCli is null ? L("Enabled CLI tool was not found in PATH. Re-detect in AI Connections › CLI.", "已启用的命令行工具未在 PATH 中找到，请前往「AI 连接 › 命令行」重新检测") : null;
            case AiRoute.DesktopApp:
                return L("Default AI channel is set to Desktop App, which cannot translate inline. Switch to CLI or Direct API in AI Connections.", "当前 AI 默认通道为「桌面客户端」，无法后台原位翻译；请前往「AI 连接」改选命令行或直连 API");
            default:
                return null; // what a plugin lacks, it says when it runs
        }
    }

    public static List<TranslationProvider> Defaults =>
    [
        new() { Id = "trans.google", Name = ShippedNames.Of("trans.google"), Kind = TranslationKind.GoogleWeb, EndpointURL = GoogleEndpoint },
        new() { Id = "trans.ai", Name = ShippedNames.Of("trans.ai"), Kind = TranslationKind.AiChannel },
        new() { Id = "trans.deepl", Name = "DeepL API", Kind = TranslationKind.DeepL, EndpointURL = "https://api-free.deepl.com/v2/translate", ResponseJSONPath = "translations[0].text" },
        // Off until the user has downloaded the model: the settings show the command.
        new() { Id = "trans.hymt3", Name = ShippedNames.Of("trans.hymt3"), Kind = TranslationKind.AiChannel, IsEnabled = false, CustomPrompt = HyMTPrompt, LinkedAPIProviderID = "api.ollama", LinkedModel = HyMTModel }
    ];
}

// MARK: Search

[JsonConverter(typeof(LenientEnumConverter<SearchKind>))]
public enum SearchKind
{
    [JsonStringEnumMemberName("web_url")] WebURL,
    [JsonStringEnumMemberName("firecrawl")] Firecrawl,
    [JsonStringEnumMemberName("tavily")] Tavily,
    [JsonStringEnumMemberName("exa")] Exa,
    [JsonStringEnumMemberName("brave_api")] Brave,
    [JsonStringEnumMemberName("serper")] Serper,
    [JsonStringEnumMemberName("custom_http")] CustomHTTP
}

public sealed record SearchEngine
{
    private readonly int maxResults = 5;

    public required string Id { get; init; }
    public required string Name { get; init; }
    public SearchKind Kind { get; init; }
    /// For a website: its address with `{{query}}` in it. For a search API: its endpoint.
    public required string UrlTemplate { get; init; }
    public string SymbolName { get; init; } = "magnifyingglass";
    public bool IsEnabled { get; init; } = true;
    public int MaxResults { get => maxResults; init => maxResults = Math.Clamp(value, 1, 20); }
    public bool? RequiresAPIKey { get; init; }
    public string HeadersJSON { get; init; } = "{\"Content-Type\": \"application/json\"}";
    /// Empty: the request is a GET.
    public string BodyTemplate { get; init; } = "{\"query\": \"{{query}}\", \"limit\": 5}";
    public string ResponseJSONPath { get; init; } = "results";

    [JsonIgnore] public bool IsApi => Kind != SearchKind.WebURL;
    [JsonIgnore] public ActionIcon Icon => SymbolName;
    [JsonIgnore] public bool NeedsKey => RequiresAPIKey ?? IsApi;
    [JsonIgnore] public string DisplayName => ShippedNames.Of(Id, Name);
    /// Where a key of this engine is sent to.
    [JsonIgnore] public string Destination => UrlTemplate.Replace("{{query}}", "test").Replace("{{api_key}}", "k");
    [JsonIgnore] public bool IsUsable => IsEnabled && Problem is null;

    [JsonIgnore]
    public string? Problem => Kind switch
    {
        SearchKind.WebURL => (UrlTemplate.Contains("{{query}}") || UrlTemplate.Contains("***")) && Url("test") is not null ? null
            : L("URL template must start with http:// or https:// and contain {{query}}.", "URL 模板需以 http:// 或 https:// 开头，并包含 {{query}}"),
        SearchKind.CustomHTTP => Setup.Address(Destination) ?? (NeedsKey || (UrlTemplate + HeadersJSON + BodyTemplate).Contains("{{api_key}}") ? Setup.Key(Id, Destination) : null),
        _ => Setup.Address(UrlTemplate) ?? (NeedsKey ? Setup.Key(Id, UrlTemplate) : null)
    };

    /// The page of results. Null for an empty query or a template that is not a web address.
    public Uri? Url(string query)
    {
        if (query.Trim() is not { Length: > 0 } text) return null;
        var encoded = Http.Encode(text);
        var url = UrlTemplate.Contains("{{query}}") ? UrlTemplate.Replace("{{query}}", encoded) : UrlTemplate.Contains("***") ? UrlTemplate.Replace("***", encoded) : UrlTemplate + encoded;
        return Http.IsAddress(url) ? new Uri(url.Trim()) : null;
    }

    public static string DefaultEndpoint(SearchKind kind) => kind switch
    {
        SearchKind.WebURL => "https://www.google.com/search?q={{query}}",
        SearchKind.Firecrawl => "https://api.firecrawl.dev/v2/search",
        SearchKind.Tavily => "https://api.tavily.com/search",
        SearchKind.Exa => "https://api.exa.ai/search",
        SearchKind.Brave => "https://api.search.brave.com/res/v1/web/search",
        SearchKind.Serper => "https://google.serper.dev/search",
        _ => ""
    };

    public static string KindTitle(SearchKind kind) => kind switch
    {
        SearchKind.WebURL => L("Web Browser", "网页打开"),
        SearchKind.CustomHTTP => L("Custom API", "自定义 API"),
        SearchKind.Brave => "Brave API",
        _ => $"{kind} API"
    };

    public static string KindNote(SearchKind kind) => kind switch
    {
        SearchKind.WebURL => L("Open search results in your default browser.", "在默认浏览器打开搜索结果页"),
        SearchKind.Firecrawl => L("AI web search and scraping with inline results and summaries (supports v2 / v1 and self-hosted).", "AI 网页搜索与抓取，原位浮窗展示结果与摘要（支持 v2 / v1 与自建节点）"),
        SearchKind.Tavily => L("Real-time AI search API returning synthesized answers and source links.", "面向 AI 检索的实时搜索 API，支持直接返回要点总结与来源链接"),
        SearchKind.Exa => L("Semantic neural search tailored for docs, papers, repositories, and highlighted snippets.", "语义神经搜索，适合找技术文档、论文、项目与精准片段高亮"),
        SearchKind.Brave => L("Independent Brave Web Search REST API, fast and tracker-free.", "独立索引的 Brave Web Search REST API，响应快、无追踪"),
        SearchKind.Serper => L("Low-latency Google search API returning answer boxes and organic rankings.", "低延迟 Google 搜索结果 API，返回精选摘要与自然排名列表"),
        _ => L("Connect any REST search endpoint (SearXNG, Jina, internal search) via POST or GET.", "接入任意 REST 搜索接口（如自建 SearXNG / Jina / 内部检索），支持 POST 或 GET")
    };

    private static SearchEngine Web(string id, string name, string url, string symbol, bool isEnabled = true) => new() { Id = id, Name = name, UrlTemplate = url, SymbolName = symbol, IsEnabled = isEnabled };
    private static SearchEngine Api(string id, string name, SearchKind kind, string symbol) => new() { Id = id, Name = name, Kind = kind, UrlTemplate = DefaultEndpoint(kind), SymbolName = symbol, IsEnabled = false };

    public static List<SearchEngine> Defaults =>
    [
        Web("search.google", "Google", "https://www.google.com/search?q={{query}}", "magnifyingglass"),
        Web("search.perplexity", "Perplexity AI", "https://www.perplexity.ai/search?q={{query}}", "sparkles"),
        Web("search.github", "GitHub", "https://github.com/search?q={{query}}", "chevron.left.forwardslash.chevron.right"),
        Web("search.youtube", "YouTube", "https://www.youtube.com/results?search_query={{query}}", "play.rectangle"),
        Web("search.x", "X (Twitter)", "https://x.com/search?q={{query}}", "bubble.left.and.bubble.right"),
        Web("search.reddit", "Reddit", "https://www.reddit.com/search/?q={{query}}", "text.bubble"),
        Web("search.xiaohongshu", ShippedNames.Of("search.xiaohongshu"), "https://www.xiaohongshu.com/search_result?keyword={{query}}", "flame"),
        Web("search.bilibili", ShippedNames.Of("search.bilibili"), "https://search.bilibili.com/all?keyword={{query}}", "play.tv"),
        Web("search.baidu", ShippedNames.Of("search.baidu"), "https://www.baidu.com/s?wd={{query}}", "globe"),
        Web("search.bing", ShippedNames.Of("search.bing"), "https://www.bing.com/search?q={{query}}", "magnifyingglass"),
        Web("search.duckduckgo", "DuckDuckGo", "https://duckduckgo.com/?q={{query}}", "shield"),
        Web("search.wikipedia", ShippedNames.Of("search.wikipedia"), L("https://en.wikipedia.org/w/index.php?search={{query}}", "https://zh.wikipedia.org/w/index.php?search={{query}}"), "book"),
        Web("search.scholar", ShippedNames.Of("search.scholar"), "https://scholar.google.com/scholar?q={{query}}", "graduationcap", isEnabled: false),
        Api("search.api.firecrawl", "Firecrawl Search", SearchKind.Firecrawl, "flame"),
        Api("search.api.tavily", "Tavily Search", SearchKind.Tavily, "sparkles"),
        Api("search.api.exa", "Exa Search", SearchKind.Exa, "globe"),
        Api("search.api.brave", "Brave Search API", SearchKind.Brave, "shield"),
        Api("search.api.serper", "Serper (Google API)", SearchKind.Serper, "magnifyingglass")
    ];
}

// MARK: Reading aloud

[JsonConverter(typeof(StrictEnumConverter<SpeechKind>))]
public enum SpeechKind
{
    [JsonStringEnumMemberName("system_voice")] SystemVoice,
    [JsonStringEnumMemberName("openai_compatible")] OpenAICompatible
}

public sealed record SpeechProvider
{
    public required string Id { get; init; }
    public required string Name { get; init; }
    public required SpeechKind Kind { get; init; }
    public string VoiceIdentifier { get; init; } = "";
    /// 0.5 is the normal pace, on both systems.
    public double SpeechRate { get; init; } = 0.5;
    public string EndpointURL { get; init; } = "https://api.openai.com/v1/audio/speech";
    public string Model { get; init; } = "gpt-4o-mini-tts";
    /// One voice, or one per language for models whose voices speak a single one: "af_heart, zh=zf_xiaobei".
    public string VoiceName { get; init; } = "alloy";
    public bool? RequiresAPIKey { get; init; }

    [JsonIgnore] public string DisplayName => ShippedNames.Of(Id, Name);
    [JsonIgnore] public bool NeedsKey => RequiresAPIKey ?? Kind == SpeechKind.OpenAICompatible;

    [JsonIgnore]
    public string? Problem => Kind == SpeechKind.SystemVoice ? null
        : Setup.Address(EndpointURL) ?? (Model.Trim().Length == 0 ? L("Enter a speech model name.", "请填写语音模型名") : NeedsKey ? Setup.Key(Id, EndpointURL) : null);

    public string VoiceFor(string text)
    {
        var entries = VoiceName.Split(',', StringSplitOptions.TrimEntries | StringSplitOptions.RemoveEmptyEntries).Select(v => v.Split('=', 2, StringSplitOptions.TrimEntries)).ToList();
        var language = Translator.LikelyLanguage(text).Split('-')[0];
        return entries.FirstOrDefault(e => e.Length == 2 && e[0].Equals(language, StringComparison.OrdinalIgnoreCase))?[1] ?? entries.FirstOrDefault(e => e.Length == 1)?[0] ?? "alloy";
    }

    public static List<SpeechProvider> Defaults =>
    [
        new() { Id = "tts.system", Name = ShippedNames.Of("tts.system"), Kind = SpeechKind.SystemVoice, RequiresAPIKey = false },
        // The default address of Kokoro-FastAPI. Each of its voices speaks one language.
        new()
        {
            Id = "tts.kokoro", Name = ShippedNames.Of("tts.kokoro"), Kind = SpeechKind.OpenAICompatible, EndpointURL = "http://127.0.0.1:8880/v1/audio/speech",
            Model = "kokoro", VoiceName = "af_heart, zh=zf_xiaobei, ja=jf_alpha", RequiresAPIKey = false
        }
    ];

    /// OpenAI shuts every model of its speech endpoint down on 2027-01-06, so its old preset goes unless the user reads with it now.
    public static List<SpeechProvider> WithoutRetired(IEnumerable<SpeechProvider> saved, string activeId) =>
        [.. saved.Where(p => p.Id != "tts.openai" || p.Id == activeId || Secrets.Host(p.EndpointURL) != "https://api.openai.com")];
}

// MARK: Notes

[JsonConverter(typeof(StrictEnumConverter<NoteKind>))]
public enum NoteKind
{
    [JsonStringEnumMemberName("apple_notes")] AppleNotes,
    [JsonStringEnumMemberName("obsidian")] Obsidian,
    [JsonStringEnumMemberName("notion")] Notion,
    [JsonStringEnumMemberName("logseq")] Logseq,
    [JsonStringEnumMemberName("bear")] Bear,
    [JsonStringEnumMemberName("local_markdown")] LocalMarkdown
}

[JsonConverter(typeof(LenientEnumConverter<ObsidianMode>))]
public enum ObsidianMode
{
    [JsonStringEnumMemberName("local_vault_file")] VaultFile,
    [JsonStringEnumMemberName("uri_scheme")] Uri
}

[JsonConverter(typeof(LenientEnumConverter<NotionMode>))]
public enum NotionMode
{
    [JsonStringEnumMemberName("page_append")] PageAppend,
    [JsonStringEnumMemberName("database_create")] DatabaseCreate
}

public sealed record NoteTarget
{
    public required string Id { get; init; }
    public required string Name { get; init; }
    public required NoteKind Kind { get; init; }
    [JsonIgnore] public ActionIcon Icon => Kind switch { NoteKind.Obsidian => "diamond", NoteKind.Logseq => "list-tree", NoteKind.LocalMarkdown => "file-plus", _ => "file-text" };
    public bool IsEnabled { get; init; } = true;
    public ObsidianMode ObsidianWriteMode { get; init; }
    public string ObsidianVaultName { get; init; } = "";
    public string LocalDirectoryPath { get; init; } = "";
    public string RelativeNotePathTemplate { get; init; } = "Daily/{{date}}.md";
    public NotionMode NotionTargetMode { get; init; }
    /// The 32 digits of a page or database, or its whole link.
    public string NotionTargetIDOrURL { get; init; } = "";
    public string DefaultTag { get; init; } = "popallinone";

    [JsonIgnore] public string DisplayName => ShippedNames.Of(Id, Name);
    /// Apple Notes and Bear exist only on a Mac. Entries from a Mac's backup are left out here.
    [JsonIgnore] public bool IsForMacOnly => Kind is NoteKind.AppleNotes or NoteKind.Bear;
    /// Whether this app is where the notes go.
    public bool IsIn(string? app) => app is not null && (Kind, app) is (NoteKind.Obsidian, "obsidian.exe") or (NoteKind.Notion, "notion.exe") or (NoteKind.Logseq, "logseq.exe");

    /// The id as Notion's server wants it, from the 32 digits or from a link that ends in them. Null when there is none.
    [JsonIgnore]
    public string? NotionId => Regex.Matches(NotionTargetIDOrURL.Split('?')[0], @"(?<![0-9a-fA-F])[0-9a-fA-F]{8}-?(?:[0-9a-fA-F]{4}-?){3}[0-9a-fA-F]{12}(?![0-9a-fA-F])") is { Count: > 0 } found
        && Guid.TryParse(found[^1].Value, out var id) ? id.ToString() : null;

    /// What a saved token belongs to: a backup that names another page must not get it.
    [JsonIgnore] public string Destination => Kind == NoteKind.Notion && NotionTargetIDOrURL.Trim().Length > 0 ? $"https://api.notion.com/v1/{NotionTargetMode.Raw()}/{NotionId ?? NotionTargetIDOrURL.Trim()}" : "";

    public static string KindTitle(NoteKind kind) => kind == NoteKind.LocalMarkdown ? L("Local Markdown", "本地 Markdown") : kind.ToString();

    public static List<NoteTarget> Defaults =>
    [
        // Works without any setup: an empty folder means Documents.
        new() { Id = "note.local_md", Name = ShippedNames.Of("note.local_md"), Kind = NoteKind.LocalMarkdown, RelativeNotePathTemplate = "PopAllInOne/{{date}}.md" },
        new() { Id = "note.obsidian", Name = "Obsidian", Kind = NoteKind.Obsidian, DefaultTag = "clip" },
        // Needs a token and a page first: enabled from the start it would be an entry that only shows an error.
        new() { Id = "note.notion", Name = "Notion", Kind = NoteKind.Notion, IsEnabled = false },
        new() { Id = "note.logseq", Name = "Logseq", Kind = NoteKind.Logseq, IsEnabled = false, RelativeNotePathTemplate = "journals/{{date_underscore}}.md", DefaultTag = "clip" }
    ];
}
