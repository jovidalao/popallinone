namespace PopAllInOne;

/// How to begin a new chat in an AI app before anything is pasted.
public abstract record NewChat
{
    /// The app's own link for it.
    public sealed record Link(string Url) : NewChat;
    public sealed record Keys(HotKey Key) : NewChat;
    /// The focus of an editor is often in the user's code: only open it and send no key at all.
    public sealed record OnlyCopy : NewChat;
}

/// An AI app of this computer, or an AI website.
public sealed record DesktopAiApp(string Id, string Name)
{
    /// Names in the start menu, without the end of the name of a website app.
    public IReadOnlyList<string> StartNames { get; init; } = [];
    /// The names of its program files. Keys go only to a window of one of these.
    public IReadOnlyList<string> Programs { get; init; } = [];
    /// The names a plugin made for the Mac uses for it.
    public IReadOnlyList<string> MacIds { get; init; } = [];
    public Uri? Web { get; init; }
    public NewChat? NewChat { get; init; }
    /// How Windows starts it: what `shell:AppsFolder` calls it, or the path of a program. Null when it is not installed.
    public string? Launch { get; init; }

    public bool IsInstalled => Launch is not null;

    private static HotKey Ctrl(char key, KeyModifiers more = KeyModifiers.None) => new(key, KeyModifiers.Control | more);

    private static IReadOnlyList<DesktopAiApp> Known =>
    [
        new("app.chatgpt", "ChatGPT") { StartNames = ["ChatGPT"], Programs = ["chatgpt.exe"], MacIds = ["com.openai.chat", "com.openai.codex"], Web = new("https://chatgpt.com/"), NewChat = new NewChat.Keys(Ctrl('N')) },
        // The link makes sure that it is a chat: Ctrl+N in the Code tab would start a coding session.
        new("app.claude", "Claude") { StartNames = ["Claude"], Programs = ["claude.exe"], MacIds = ["com.anthropic.claudefordesktop"], Web = new("https://claude.ai/new"), NewChat = new NewChat.Link("claude://claude.ai/new?surface=chat") },
        new("app.alma", "Alma") { StartNames = ["Alma"], Programs = ["alma.exe"], MacIds = ["com.yetone.alma", "com.alma.app", "app.alma.desktop", "ai.alma.app"] },
        new("app.cursor", "Cursor") { StartNames = ["Cursor"], Programs = ["cursor.exe"], MacIds = ["com.todesktop.230313mzl4w4u92"], NewChat = new NewChat.OnlyCopy() },
        new("app.gemini", "Gemini") { StartNames = ["Gemini", "Google Gemini"], Programs = ["gemini.exe"], MacIds = ["com.google.GeminiMacOS"], Web = new("https://gemini.google.com/app"), NewChat = new NewChat.Keys(Ctrl('O', KeyModifiers.Shift)) },
        new("app.doubao", L("Doubao", "豆包")) { StartNames = ["豆包", "Doubao"], Programs = ["doubao.exe"], MacIds = ["com.bot.pc.doubao"], NewChat = new NewChat.Keys(Ctrl('N')) },
        new("web.deepseek", L("DeepSeek Web", "DeepSeek 网页版")) { MacIds = ["com.deepseek.web"], Web = new("https://chat.deepseek.com/") }
    ];

    /// Every app in the start menu, name and launch name. The app sets it.
    public static Func<IReadOnlyList<(string Name, string Launch)>> StartMenu { get; set; } = () => [];

    /// The AI apps that are installed, the websites of the others, and what the user added.
    public static List<DesktopAiApp> Find(IReadOnlyList<CustomAiApp> own)
    {
        var installed = StartMenu();
        string? Launch(IEnumerable<string> names) => names.Select(n => installed.FirstOrDefault(a => a.Name.Equals(n, StringComparison.OrdinalIgnoreCase)).Launch).FirstOrDefault(l => l is not null);
        var known = Known.Select(app => app with { Launch = Launch(app.StartNames) }).Where(a => a.IsInstalled || a.Web is not null)
            .Select(a => a.IsInstalled || a.Id.StartsWith("web.") ? a : a with { Name = L($"{a.Name} (Web)", $"{a.Name}（网页）") });
        return [.. known, .. own.Where(o => o.IsEnabled).Select(o =>
        {
            var name = o.BundleID.Trim();
            // A local path of a program (never a UNC share), or the name of an app in the start menu.
            var expanded = PopAllInOne.Programs.Expand(name);
            var isLocalExe = name.EndsWith(".exe", StringComparison.OrdinalIgnoreCase) && Path.IsPathFullyQualified(expanded) && !expanded.StartsWith(@"\\") && !expanded.StartsWith("//") && File.Exists(expanded);
            var path = isLocalExe ? expanded : null;
            return new DesktopAiApp(o.Id, o.Name)
            {
                Launch = name.Length == 0 ? null : path ?? Launch([name]) ?? installed.FirstOrDefault(a => a.Launch == name).Launch,
                Programs = path is null ? [] : [Path.GetFileName(path).ToLowerInvariant()], Web = Http.IsAddress(o.WebURL.Trim()) ? new(o.WebURL.Trim()) : null, MacIds = name.Length == 0 ? [] : [name]
            };
        }).Where(a => a.IsInstalled || a.Web is not null)];
    }
}
