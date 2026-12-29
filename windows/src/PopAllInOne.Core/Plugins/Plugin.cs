using System.Collections.Concurrent;
using System.Globalization;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;
using System.Text.RegularExpressions;

namespace PopAllInOne;

/// A text in both languages, for what is worded before it is known who reads it.
public sealed record Words(string En, string Zh)
{
    public override string ToString() => L(En, Zh);
}

[JsonConverter(typeof(StrictEnumConverter<PluginAction>))]
public enum PluginAction { Open, Ai, Shell, Python, [JsonStringEnumMemberName("applescript")] AppleScript, [JsonStringEnumMemberName("javascript")] JavaScript }

[JsonConverter(typeof(StrictEnumConverter<PluginOutput>))]
public enum PluginOutput { None, Copy, Replace, Toast, Panel, Ai, Image, Terminal, Badge }

public static class PluginTexts
{
    public static string Title(this PluginOutput output) => output switch
    {
        PluginOutput.None => L("Silent (Ignore Output)", "静默运行（不处理输出）"),
        PluginOutput.Copy => L("Copy Output to Clipboard", "复制输出到剪贴板"),
        PluginOutput.Replace => L("Replace Selection (Copy if Read-Only)", "替换所选文字（只读时改为复制）"),
        PluginOutput.Toast => L("Show Toast Notification", "弹出简短提示"),
        PluginOutput.Panel => L("Show in Floating Panel", "在悬浮卡片中显示"),
        PluginOutput.Ai => L("Send Output to Default AI", "把输出交给默认 AI"),
        PluginOutput.Image => L("Show the Image It Creates", "显示生成的图片"),
        PluginOutput.Badge => L("Show at the End of the Bar", "在动作栏末尾显示"),
        _ => L("Open in Terminal", "在终端中打开")
    };

    public static string ShortTitle(this PluginOutput output) => output switch
    {
        PluginOutput.None => L("Silent", "静默运行"),
        PluginOutput.Copy => L("Copy", "复制结果"),
        PluginOutput.Replace => L("Replace", "替换原文"),
        PluginOutput.Toast => L("Toast", "弹出提示"),
        PluginOutput.Panel => L("Panel", "悬浮卡片"),
        PluginOutput.Ai => L("Default AI", "交给 AI"),
        PluginOutput.Image => L("Image", "生成图片"),
        PluginOutput.Badge => L("Badge", "角标"),
        _ => L("Terminal", "终端")
    };
}

[JsonConverter(typeof(StrictEnumConverter<PluginInputKind>))]
public enum PluginInputKind { Text, Secret, Choice }

/// A setting of a plugin, or what it asks for on every run.
public sealed record PluginInput
{
    public sealed record Choice(string Label, string Value);

    public required string Key { get; init; }
    public required PluginInputKind Kind { get; init; }
    public required string Label { get; init; }
    public string DefaultValue { get; init; } = "";
    public IReadOnlyList<Choice> Choices { get; init; } = [];
    public bool IsOptional { get; init; }

    [JsonIgnore] public bool IsRequired => !IsOptional && Kind != PluginInputKind.Choice && DefaultValue.Length == 0;
}

/// A plugin file as `paio read` reports it. `paio` is the parser of the Mac app and the only judge of a plugin: nothing here reads a `.paio` file.
public sealed record Plugin
{
    public sealed record Line(string Icon, string En, string Zh, bool Risky)
    {
        // The shared validator describes the Mac runtime. Keep every permission and risk flag it reported.
        public string Description(PluginAction action) => (action, Icon, Risky) switch
        {
            (PluginAction.JavaScript, "terminal", false) => L("Runs JavaScript locally on the selected content", "在本机运行 JavaScript 处理所选内容"),
            (PluginAction.JavaScript, "shield-check", false) => L("The isolated script cannot access the network, your files or other apps.", "脚本隔离运行，不能联网、访问你的文件或控制其他应用。"),
            _ => L(En, Zh)
        };
    }

    public required string Id { get; init; }
    public required string Name { get; init; }
    public string? Summary { get; init; }
    public string? Author { get; init; }
    public string? Version { get; init; }
    public string? Homepage { get; init; }
    public string? Category { get; init; }
    public string? MinAppVersion { get; init; }
    public string IconRaw { get; init; } = "";
    /// The checked drawing of an `--- icon` section.
    public string? IconSVG { get; init; }
    public IReadOnlyList<PayloadKind> SupportedKinds { get; init; } = [PayloadKind.Text];
    public bool RequiresEditable { get; init; }
    [JsonPropertyName("outputHandling")] public PluginOutput Output { get; init; }
    /// The names of what it may reach; empty means nothing.
    public IReadOnlyList<string> Permissions { get; init; } = [];
    public IReadOnlyList<int> Ports { get; init; } = [];
    public IReadOnlyList<JsonElement> Folders { get; init; } = [];
    /// The button shows only where this matches, and takes the smart slot then.
    public string? MatchRegex { get; init; }
    /// `when: json, url`: only where the detection found one of these.
    public IReadOnlyList<string> ContentTypes { get; init; } = [];
    /// The program that answers an `ai` prompt instead of the default AI.
    public string? Command { get; init; }
    /// The desktop AI app that gets the prompt instead.
    public string? AppBundleID { get; init; }
    public bool ProvidesAI { get; init; }
    public IReadOnlyList<PluginInput> Options { get; init; } = [];
    public PluginInput? Question { get; init; }
    public int? Timeout { get; init; }
    /// The only apps where the button shows, such as `code.exe`. Bundle IDs are for the Mac.
    public IReadOnlyList<string> Apps { get; init; } = [];
    /// The whole file.
    public required string RawSource { get; init; }

    // What `paio` says about it, beside the definition.
    public PluginAction Action { get; init; }
    public string Body { get; init; } = "";
    /// The name of the program in `Command`.
    public string? Program { get; init; }
    /// What its own button asks an AI; null when it runs a script for its result.
    public string? Prompt { get; init; }
    public Words Subtitle { get; init; } = new("", "");
    public bool HasFullAccess { get; init; }
    public bool AnswersImages { get; init; }
    public bool IconHasColors { get; init; }
    /// Signed by the plugin directory.
    public bool IsReviewed { get; init; }
    public IReadOnlyList<PluginOutput> Outputs { get; init; } = [];
    public IReadOnlyList<Line> Capabilities { get; init; } = [];
    public IReadOnlyList<Words> Cautions { get; init; } = [];
    /// Fine for one's own plugin, but not in the directory.
    public IReadOnlyList<Words> Publishing { get; init; } = [];

    public string ActionId => "plugin." + Id;
    public bool IsScript => Action is not (PluginAction.Open or PluginAction.Ai) || Command is not null;
    public bool IsContentSpecific => MatchRegex is not null || ContentTypes.Count > 0;
    /// Its output is an AI's answer to a prompt.
    public bool AnswersPrompts => Command is not null || ProvidesAI;
    /// AI takes a while; anything else that runs this long is stuck.
    public int TimeoutSeconds => Timeout ?? (AnswersPrompts ? 300 : 30);
    /// Which source this is, for the approval and for what is installed already.
    public string Hash => Convert.ToHexStringLower(System.Security.Cryptography.SHA256.HashData(Encoding.UTF8.GetBytes(RawSource.Trim())));
    public ActionIcon Icon => IconSVG is { } svg ? new(null, null, svg) : ActionIcon.Parse(IconRaw, Name);

    /// An icon by name that does not exist: the button would show a letter. SF Symbols are left to the Mac, which knows them all.
    public string? IconProblem => IconSVG is null && IconRaw.Trim() is var raw && raw.StartsWith("kubai:") && !Icons.Exists(raw[6..])
        ? L($"There is no icon named `{raw[6..]}`; use one from the guide or draw one in `--- icon`", $"没有名为 {raw[6..]} 的图标，请使用指南中列出的图标，或在 --- icon 中自己画一个") : null;

    public ActionItem ToAction() => new(ActionId, Name, Icon, IsScript ? ActionCategory.ScriptPlugin : ActionCategory.Plugin,
        SupportedKinds.Aggregate(default(PayloadKinds), (all, k) => all | (k == PayloadKind.Image ? PayloadKinds.Image : PayloadKinds.Text))) { RequiresEditable = RequiresEditable };

    /// The user made `old` their default AI. That choice holds for this version only if it runs the same program with the same access.
    public bool CanReplaceDefaultAi(Plugin old)
    {
        static string? First(Plugin plugin) => plugin.Command is { } line ? CommandLine.Split(line)?.FirstOrDefault() : null;
        static HashSet<string> Access(Plugin plugin) => [.. plugin.Permissions, .. plugin.Ports.Select(p => $"localhost:{p}"), .. plugin.Folders.Select(f => f.GetRawText())];
        return ProvidesAI && First(this) == First(old) && Access(this).SetEquals(Access(old));
    }

    // MARK: What works on Windows

    /// Why it cannot run on this computer. Null when it can.
    public Words? Obstacle
    {
        get
        {
            if (MinAppVersion is { } needed && AppInfo.IsNewer(needed, AppInfo.Version))
                return new($"This plugin needs PopAllInOne {needed} or later; you have {AppInfo.Version}. Please update the app first.", $"该插件需要 PopAllInOne {needed} 或更新版本（当前为 {AppInfo.Version}），请先更新应用");
            if (Apps.Count > 0 && !Apps.Any(IsProgram))
                return new("Its button shows only in Mac apps. For Windows, name programs such as `code.exe` in `apps`.", "它的按钮只在 Mac 应用中显示。要在 Windows 上使用，请在 apps 中写程序名，例如 code.exe");
            if (MatchRegex is not null && Pattern is null) return new("Its `match` pattern does not work on Windows", "它的 match 表达式无法在 Windows 上使用");
            var others = Permissions.Where(p => p is not "page").Concat(Ports.Select(p => $"localhost:{p}")).Concat(Folders.Select(_ => "folders")).ToList();
            // Without this it would become a button.
            if (Output == PluginOutput.Badge) return new("Plugins that write at the end of the bar do not work on Windows yet", "在动作栏末尾显示内容的插件暂时无法在 Windows 上使用");
            return Action switch
            {
                PluginAction.Shell => new("Its shell script uses the programs of a Mac, so it runs only there", "它使用 Mac 的 shell 脚本，只能在 Mac 上运行"),
                PluginAction.AppleScript => new("AppleScript exists only on a Mac", "AppleScript 只能在 Mac 上运行"),
                PluginAction.JavaScript when others.Count > 0 => new("On Windows, a JavaScript plugin can work on the selection, but reach nothing else", "在 Windows 上，JavaScript 插件只能处理所选内容，不能访问其他资源"),
                // There is no sandbox for programs here, and what a plugin does not declare is never opened silently.
                PluginAction.Python or PluginAction.Ai when IsScript && !HasFullAccess =>
                    new("Windows cannot limit what a program does. It runs here only if the plugin says `permissions: full`.", "Windows 无法限制程序的行为，插件写明 permissions: full 后才能在这里运行"),
                _ when Output == PluginOutput.Image && Action == PluginAction.JavaScript => new("On Windows, a JavaScript plugin cannot make a picture", "在 Windows 上，JavaScript 插件无法生成图片"),
                _ => null
            };
        }
    }

    private static bool IsProgram(string app) => app.EndsWith(".exe", StringComparison.OrdinalIgnoreCase);
    public bool BelongsIn(string? app) => Apps.Count == 0 || Apps.Any(a => a.Equals(app, StringComparison.OrdinalIgnoreCase));

    // MARK: When the button shows

    /// This runs on every selection, so only the start of the text is tested, and only for a moment.
    public bool Matches(string? text, ContentAnalysis? analysis)
    {
        if (analysis is not null && ContentTypes.Count > 0 && !ContentTypes.Any(t => Recognizes(t, analysis))) return false;
        if (MatchRegex is null || text is null) return true;
        try { return Pattern?.IsMatch(text.Length > 2000 ? text[..2000] : text) == true; }
        catch (RegexMatchTimeoutException) { return false; }
    }

    private static bool Recognizes(string type, ContentAnalysis a) => type switch
    {
        "url" => a.Url is not null, "email" => a.Email is not null, "phone" => a.Phone is not null, "path" => a.LocalPath is not null, "color" => a.Color is not null,
        "time" => a.Timestamp is not null, "math" => a.MathResult is not null, "json" => a.PrettyJson is not null, "jwt" => a.DecodedJwt is not null, "base64" => a.DecodedBase64 is not null,
        "urlencoded" => a.DecodedUrl is not null, "cron" => a.Cron is not null, "command" => a.ShellCommand is not null, "code" => a.IsCode, "word" => a.Word is not null, _ => false
    };

    private static readonly ConcurrentDictionary<string, Regex?> Patterns = new();

    private Regex? Pattern => Patterns.GetOrAdd(MatchRegex!, raw =>
    {
        try { return new Regex(ScriptNames(raw), RegexOptions.CultureInvariant, TimeSpan.FromMilliseconds(30)); }
        catch (ArgumentException) { return null; }
    });

    /// .NET does not know the scripts of Unicode by name, and `\p{Han}` is what a pattern for Chinese is made of.
    private static readonly Dictionary<string, string> Scripts = new()
    {
        ["Han"] = @"\u2E80-\u2FD5\u3005\u3007\u3021-\u3029\u3038-\u303B\u3400-\u4DBF\u4E00-\u9FFF\uF900-\uFAFF\uD840-\uDBFF", ["Hiragana"] = @"\u3041-\u309F", ["Katakana"] = @"\u30A0-\u30FF\u31F0-\u31FF\uFF66-\uFF9F",
        ["Hangul"] = @"\u1100-\u11FF\u3130-\u318F\uAC00-\uD7A3", ["Latin"] = @"A-Za-z\u00AA\u00BA\u00C0-\u00D6\u00D8-\u00F6\u00F8-\u02B8\u1E00-\u1EFF", ["Cyrillic"] = @"\u0400-\u052F", ["Greek"] = @"\u0370-\u03FF\u1F00-\u1FFF"
    };

    private static string ScriptNames(string pattern)
    {
        var result = new StringBuilder();
        var isInClass = false;
        for (var i = 0; i < pattern.Length; i++)
        {
            if (pattern[i] == '\\' && i + 1 < pattern.Length)
            {
                var name = Regex.Match(pattern[i..], @"^\\p\{(?:script=|sc=|Is)?([A-Za-z]+)\}", RegexOptions.IgnoreCase);
                if (name.Success && Scripts.FirstOrDefault(s => s.Key.Equals(name.Groups[1].Value, StringComparison.OrdinalIgnoreCase)).Value is { } range)
                {
                    result.Append(isInClass ? range : $"[{range}]");
                    i += name.Length - 1;
                }
                else result.Append(pattern[i]).Append(pattern[++i]);
                continue;
            }
            if (pattern[i] == '[') isInClass = true;
            else if (pattern[i] == ']') isInClass = false;
            result.Append(pattern[i]);
        }
        return result.ToString();
    }

    /// Cheap enough for every selection: is this text the source of a plugin?
    public static bool LooksLikeSource(string? text)
    {
        if (text is null) return false;
        var start = text.AsSpan().TrimStart();
        var line = start[..Math.Min(256, start.Length)];
        if (line.IndexOfAny('\n', '\r') is >= 0 and var end) line = line[..end];
        var words = line.ToString().Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries);
        var isHeader = words is [var mark, var version] && mark.Equals("paio", StringComparison.OrdinalIgnoreCase) && char.IsDigit(version[0]);
        return (isHeader || string.Concat(words).Equals("#popclip", StringComparison.OrdinalIgnoreCase)) && start.TrimEnd().Length <= 15_000;
    }
}

/// What the user gives a plugin besides the selection.
public sealed record PluginInputs(IReadOnlyDictionary<string, string> Options, string? Answer = null)
{
    public static readonly PluginInputs None = new(new Dictionary<string, string>());

    /// What placeholders other than `{text}` stand for. A secret is never put into a prompt, a link or an argument, whatever the file says.
    public Dictionary<string, string> Values(Plugin plugin, string? app)
    {
        var values = new Dictionary<string, string> { ["app"] = app ?? "", ["date"] = DateTime.Now.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture) };
        foreach (var option in plugin.Options.Where(o => o.Kind != PluginInputKind.Secret)) values["option." + option.Key] = Options.GetValueOrDefault(option.Key, option.DefaultValue);
        if (Answer is not null) values["ask"] = Answer;
        return values;
    }
}

public static partial class PluginTemplate
{
    [GeneratedRegex(@"\{(text|ask|app|date|prompt|image|option\.[a-z][a-z0-9_]*)\}")] private static partial Regex Name();
    [GeneratedRegex(@"^[A-Za-z0-9.-]+(:[0-9]{1,5})?$")] private static partial Regex Server();
    private static readonly string[] BlockedSchemes = ["javascript", "data", "file", "vbscript"];

    internal static HashSet<string> Names(string template) => [.. Name().Matches(template).Select(m => m.Groups[1].Value)];

    /// One pass, so a selection that happens to contain `{option.key}` is never filled in itself. Unknown names stay as they are.
    public static string Render(string template, IReadOnlyDictionary<string, string> values, Func<string, string, string>? encode = null) =>
        Name().Replace(template, m => values.TryGetValue(m.Groups[1].Value, out var value) ? encode?.Invoke(m.Groups[1].Value, value) ?? value : m.Value);

    /// Null for an address that must not be opened.
    public static Uri? Link(string template, string text, IReadOnlyDictionary<string, string> values)
    {
        var filled = Render(template.Trim(), new Dictionary<string, string>(values) { ["text"] = text },
            // An option can name the server, such as `localhost:8080`.
            (name, value) => name.StartsWith("option.") && Server().IsMatch(value) ? value : Http.Encode(value));
        return Uri.TryCreate(filled, UriKind.Absolute, out var url) && !url.IsFile && !BlockedSchemes.Contains(url.Scheme.ToLowerInvariant()) ? url : null;
    }

    /// The program of `command:` and its arguments. `ReadsInput`: the prompt belongs on standard input, because `{prompt}` is not used.
    /// Without a picture, or a value for an optional option, the argument that would hold it is left out, and with it the flag before it.
    public static (List<string> Words, bool ReadsInput) Command(string line, IReadOnlyDictionary<string, string> values, string prompt, string? imagePath)
    {
        // A selection that starts with a dash must not turn into a flag.
        var all = new Dictionary<string, string>(values) { ["prompt"] = prompt.StartsWith('-') ? " " + prompt : prompt, ["image"] = imagePath ?? "" };
        var words = new List<string>();
        foreach (var word in CommandLine.Split(line) ?? [])
        {
            var names = Names(word);
            if (!names.Contains("prompt") && names.Any(n => all.TryGetValue(n, out var value) && value.Length == 0))
            {
                if (names.Count == 1 && word == $"{{{names.First()}}}" && words.Count > 1 && words[^1].StartsWith('-')) words.RemoveAt(words.Count - 1);
                continue;
            }
            words.Add(Render(word, all));
        }
        return (words, !line.Contains("{prompt}"));
    }
}

/// Reads plugin files with `paio`, which comes with the app.
public static class PluginReader
{
    public static string Program { get; set; } = Path.Combine(AppContext.BaseDirectory, OperatingSystem.IsWindows() ? "paio.exe" : "paio");

    /// `Plugin` is null when the file cannot be used at all; `Errors` say why, each with its line.
    public sealed record Reading(Plugin? Plugin, IReadOnlyList<Words> Errors)
    {
        public string Reason => string.Join('\n', Errors);
    }

    private sealed record Report
    {
        public IReadOnlyList<Words> Errors { get; init; } = [];
        public IReadOnlyList<Words> Publishing { get; init; } = [];
        public IReadOnlyList<Words> Cautions { get; init; } = [];
        public IReadOnlyList<Plugin.Line> Capabilities { get; init; } = [];
        public IReadOnlyList<PluginOutput> Outputs { get; init; } = [];
        public PluginAction Action { get; init; }
        public string? Body { get; init; }
        public string? Program { get; init; }
        public string? Prompt { get; init; }
        public Words? Subtitle { get; init; }
        public bool HasFullAccess { get; init; }
        public bool AnswersImages { get; init; }
        public bool IconHasColors { get; init; }
        public bool IsReviewed { get; init; }
        public Plugin? Definition { get; init; }

        public Reading Reading => new(Errors.Count > 0 ? null : Definition! with
        {
            Publishing = Publishing, Cautions = Cautions, Capabilities = Capabilities, Outputs = Outputs, Action = Action, Body = Body ?? "", Program = Program, Prompt = Prompt,
            Subtitle = Subtitle ?? new("", ""), HasFullAccess = HasFullAccess, AnswersImages = AnswersImages, IconHasColors = IconHasColors, IsReviewed = IsReviewed
        }, Errors);
    }

    public static async Task<Reading> Source(string text, CancellationToken cancel = default) => (await Run(["-"], text, cancel))[0];

    /// One reading for each of `paths`, in their order.
    public static Task<IReadOnlyList<Reading>> Files(IReadOnlyList<string> paths, CancellationToken cancel = default) =>
        paths.Count == 0 ? Task.FromResult<IReadOnlyList<Reading>>([]) : Run([.. paths.Select(Path.GetFullPath)], null, cancel);

    private static async Task<IReadOnlyList<Reading>> Run(List<string> what, string? input, CancellationToken cancel)
    {
        var broken = new PopException(L("The part of PopAllInOne that reads plugins is missing or does not start. Install the app again.", "PopAllInOne 中用于读取插件的部分缺失或无法启动，请重新安装应用。"));
        if (!File.Exists(Program)) throw broken;
        using var limit = CancellationTokenSource.CreateLinkedTokenSource(cancel);
        limit.CancelAfter(TimeSpan.FromSeconds(30));
        try
        {
            using var run = new ProgramRun(Program, ["read", .. what], Path.GetDirectoryName(Program)!, input);
            var json = await run.Output.ReadToEndAsync(limit.Token);
            await run.Finish(limit.Token);
            var reports = Json.Read<List<Report>>(json);
            return reports?.Count == what.Count && reports.All(r => r.Errors.Count > 0 || r.Definition is not null) ? [.. reports.Select(r => r.Reading)] : throw broken;
        }
        catch (JsonException) { throw broken; }
        catch (OperationCanceledException) when (!cancel.IsCancellationRequested) { throw broken; }
    }
}
