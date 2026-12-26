namespace PopAllInOne;

/// Someone who can answer: a command line tool, a model behind an API, an AI app, or a plugin.
public sealed record AiChannel(string Id, string Title, string Subtitle, ActionIcon Icon, TrustBadge Badge)
{
    /// The answer comes back into a panel here. Otherwise another program takes over.
    public bool AnswersHere { get; init; }
    public bool IsInstalledApp { get; init; }
    public CliTool? Cli { get; init; }
    public ApiProvider? Api { get; init; }
    public DesktopAiApp? App { get; init; }
    public Plugin? Plugin { get; init; }

    public static string IdOf(CliTool cli) => "route.cli." + cli.Id;
    public static string IdOf(ApiProvider api) => "route.api." + api.Id;
    public static string IdOf(DesktopAiApp app) => "route.app." + app.Id;
    public static string IdOf(Plugin plugin) => "route.plugin." + plugin.Id;

    /// Whether this is a model on this computer. It needs no key, so it is on the list even when nothing runs there.
    public bool IsLocal => Api is { } api && ApiProvider.IsLoopback(api.BaseURL);

    public static AiChannel Of(Plugin plugin)
    {
        var program = plugin.Program ?? plugin.Action.ToString();
        var isTerminal = plugin.Output == PluginOutput.Terminal;
        return new(IdOf(plugin), plugin.Name, isTerminal ? L($"Plugin · opens {program} in a terminal", $"插件 · 在终端中打开 {program}") : L($"Plugin · runs {program} on this PC", $"插件 · 在本机运行 {program}"),
            "puzzlepiece.extension", TrustBadge.Plugin) { AnswersHere = !isTerminal, Plugin = plugin };
    }

    public static AiChannel Of(DesktopAiApp app) => new(IdOf(app), app.Name, !app.IsInstalled ? L($"Open {app.Web!.Host} in browser", $"打开网页 {app.Web!.Host}")
        : app.NewChat is NewChat.OnlyCopy ? L($"Copy and open {app.Name}", $"复制后唤起 {app.Name}") : L($"Open {app.Name}, start chat & send", $"打开 {app.Name} 新开对话并发送"),
        "arrow.up.forward.app", TrustBadge.ExternalApp) { IsInstalledApp = app.IsInstalled, App = app };
}

public static class AiChannels
{
    private static readonly Lock Gate = new();
    private static (DateTime At, string Custom, List<DesktopAiApp> Apps) apps;

    /// The AI apps of this computer, the websites of the others, and the user's own. The start menu takes a while to read, and every bar asks for it.
    public static IReadOnlyList<DesktopAiApp> Apps(Settings settings)
    {
        lock (Gate)
        {
            var custom = Json.Write(settings.CustomDesktopAITargets) + CurrentLanguageKey;
            if (apps.Apps is null || DateTime.UtcNow - apps.At > TimeSpan.FromSeconds(20) || apps.Custom != custom) apps = (DateTime.UtcNow, custom, DesktopAiApp.Find(settings.CustomDesktopAITargets));
            return apps.Apps;
        }
    }

    private static string CurrentLanguageKey => IsChinese ? "zh" : "en";
    public static void Refresh() { lock (Gate) apps = default; }

    /// Everything that can answer right now, in the order of the settings.
    public static List<AiChannel> All(Settings settings, IEnumerable<Plugin> plugins, PayloadKind kind = PayloadKind.Text)
    {
        List<AiChannel> all = [];
        foreach (var cli in settings.CliConfigs.Where(c => c.IsEnabled && (c.Kind == CliKind.Custom || Programs.Find(c.Program) is not null)))
            all.Add(new(AiChannel.IdOf(cli), cli.Name, $"{cli.DisplayMode.Title()} · {Recipient.Cli(cli.Program)}", "terminal", cli.Badge) { AnswersHere = cli.DisplayMode != CliDisplay.TerminalSession, Cli = cli });
        foreach (var api in settings.ApiProviders.Where(a => (kind == PayloadKind.Text || a.SupportsVision) && a.Problem is null))
            all.Add(new(AiChannel.IdOf(api), $"{api.DisplayName} ({api.Model})", L($"Inline streaming · {Recipient.Endpoint(api.BaseURL)}", $"原位流式回复 · {Recipient.Endpoint(api.BaseURL)}"), "bolt.horizontal.circle", TrustBadge.IsolatedAnswer) { AnswersHere = true, Api = api });
        foreach (var app in Apps(settings).Where(a => settings.CustomDesktopAITargets.Any(c => c.Id == a.Id) || settings.DisabledDesktopAIAppIDs?.Contains(a.Id) != true))
            all.Add(AiChannel.Of(app));
        foreach (var plugin in plugins.Where(p => p.ProvidesAI && p.Obstacle is null && (kind == PayloadKind.Text || p.AnswersImages))) all.Add(AiChannel.Of(plugin));
        return all;
    }

    // MARK: Who is asked

    /// What the settings say, when it is among the available ones.
    public static AiChannel? Default(this IReadOnlyList<AiChannel> channels, Settings settings)
    {
        var api = channels.FirstOrDefault(c => c.Api?.Id == settings.ActiveAPIProviderID);
        return settings.AiRoute switch
        {
            AiRoute.Plugin => channels.FirstOrDefault(c => c.Plugin?.Id == settings.DefaultPluginAI),
            AiRoute.AutoCli => channels.FirstOrDefault(c => c.Cli is not null) ?? api ?? channels.ForApp(settings), // "first", not "only": an AI app alone is no fault to warn about
            AiRoute.DirectApi => api,
            _ => channels.ForApp(settings)
        };
    }

    /// The AI app to hand over to: the one the user chose, else one that is installed, else a website.
    private static AiChannel? ForApp(this IReadOnlyList<AiChannel> channels, Settings settings) =>
        channels.FirstOrDefault(c => c.App?.Id == settings.PreferredDesktopAIAppID) ?? channels.FirstOrDefault(c => c.IsInstalledApp) ?? channels.FirstOrDefault(c => c.App is not null);

    /// Who gets a typed question: the one of last time, else an AI app of this computer (the user is signed in there), else what else there is.
    public static AiChannel? ForQuestion(this IReadOnlyList<AiChannel> channels, Settings settings, string? lastUsed) =>
        channels.FirstOrDefault(c => c.Id == lastUsed) ?? (settings.AiRoute == AiRoute.Plugin ? channels.Default(settings)
            : channels.ForApp(settings) is { IsInstalledApp: true } app ? app : channels.Default(settings) ?? channels.FirstOrDefault(c => c.Plugin is null));

    /// Who rewrites a selection where it is: the default when its answer comes back here, else the first one that does. A chosen API or plugin that
    /// cannot be used is not swapped for another one: it may be what keeps the text on this computer.
    public static AiChannel? ForRewrite(this IReadOnlyList<AiChannel> channels, Settings settings) =>
        channels.Default(settings) is { AnswersHere: true } preferred ? preferred
        : settings.AiRoute is AiRoute.DirectApi or AiRoute.Plugin ? null
        : channels.FirstOrDefault(c => c.AnswersHere && c.Plugin is null && !c.IsLocal);

    /// The default one, or the first other one with a note that says so. A plugin and a local model are never swapped: the text would leave this computer.
    public static (AiChannel? Channel, string? Note) Pick(this IReadOnlyList<AiChannel> channels, Settings settings, IEnumerable<Plugin> plugins)
    {
        if (channels.Default(settings) is { } preferred) return (preferred, null);
        var name = L("Desktop AI App", "桌面 AI 客户端");
        switch (settings.AiRoute)
        {
            case AiRoute.Plugin:
                return (null, plugins.FirstOrDefault(p => p.Id == settings.DefaultPluginAI) is not { } plugin ? L("The plugin that was your default AI is not installed. Choose another AI in Settings.", "作为默认 AI 的插件未安装，请在设置中选择其他 AI")
                    : plugin.Obstacle is { } why ? $"{plugin.Name}: {why}"
                    : L($"Your default AI \"{plugin.Name}\" does not take pictures. Pick another one from the AI menu.", $"默认 AI「{plugin.Name}」不支持图片，请在 AI 菜单中选择其他 AI"));
            case AiRoute.AutoCli:
                name = L("AI CLI", "命令行 AI");
                break;
            case AiRoute.DirectApi:
                name = settings.ActiveApi?.DisplayName ?? L("Direct API", "直连 API");
                if (settings.ActiveApi is { } api && ApiProvider.IsLoopback(api.BaseURL))
                    return (null, L($"Local model \"{name}\" is unreachable. To keep your content off the cloud, PopAllInOne did not switch channels. Start the local service or change the default channel in Settings.",
                        $"本地模型「{name}」不可用；为不把内容发到云端，没有改用其他通道。请先启动它，或在设置里换默认通道"));
                break;
        }
        return channels.FirstOrDefault(c => c.Plugin is null) is { } other ? (other, L($"{name} is unavailable; using \"{other.Title}\" this time", $"{name} 当前不可用，本次改用「{other.Title}」"))
            : (null, L("No AI is set up yet. Add one in Settings.", "还没有可用的 AI，请先在设置中添加"));
    }

    /// Makes one of them the default. A command line tool moves to the top of its list, so that everything that takes the first one agrees.
    public static void SetDefault(this Settings settings, AiChannel channel)
    {
        settings.DefaultPluginAI = channel.Plugin?.Id ?? "";
        if (channel.Cli is { } cli) (settings.CliConfigs, settings.PreferredAIRoute) = ([.. settings.CliConfigs.OrderBy(c => c.Id != cli.Id)], AiRoute.AutoCli);
        else if (channel.Api is { } api) (settings.ActiveAPIProviderID, settings.PreferredAIRoute) = (api.Id, AiRoute.DirectApi);
        else if (channel.App is { } app) (settings.PreferredDesktopAIAppID, settings.PreferredAIRoute) = (app.Id, AiRoute.DesktopApp);
    }
}
