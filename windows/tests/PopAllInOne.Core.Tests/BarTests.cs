namespace PopAllInOne.Tests;

public class BarTests
{
    private static Capture Text(string text, string app = "chrome.exe", bool editable = false, CaptureSource source = CaptureSource.MouseSelection) => new() { Source = source, Text = text, AppId = app, IsEditable = editable };

    private static List<ActionItem> Build(Capture capture, Settings? settings = null, IReadOnlyList<Plugin>? plugins = null, IReadOnlyList<string>? picks = null) =>
        Bar.Build(capture, ContentDetector.Analyze(capture.Text), settings ?? new(), plugins ?? [], picks);

    [Fact]
    public void FixedButtonsStayAndOneSlotFollowsTheContent()
    {
        var cases = new (Capture Capture, string Slot)[]
        {
            (Text("你好，世界"), "builtin.save_to_note"), (Text("localhost:3000/dashboard"), "special.open_url"), (Text("#5393FF", "figma.exe"), "special.color"), (Text("(120 + 80) * 4"), "special.math"),
            (Text("$ brew install ripgrep"), "special.copy_clean_command"), (Text("user_profile_id", "code.exe"), "special.toggle_identifier_case"), (Text("serendipity"), "builtin.lookup"),
            (Text("这是一段在浏览器中阅读长文时划选的核心观点摘要，长度超过三十六个字符，应当自动在智能推荐位浮现存入笔记操作。"), "builtin.save_to_note"),
            (Text("在macOS上使用Swift6构建原生应用", "weixin.exe", true), "special.pangu_spacing"), (Text("paio 1\nname: A\n--- ai\n{text}"), "special.install_plugin")
        };
        Check.In(AppLanguage.English, () =>
        {
            foreach (var (capture, slot) in cases)
            {
                var bar = Build(capture);
                Assert.Equal(["builtin.copy", "builtin.translate", "builtin.search", slot, "builtin.ask_ai"], bar.Take(5).Select(a => a.Id));
                Assert.Equal("builtin.ask_ai", ActionItem.Split(bar, new Settings().MaxPrimaryActions).Primary[^1].Id);
                Assert.Equal(("Explain", "ai.explain"), (bar[4].Title, Assert.Single(bar[4].Children).Id));
                Assert.DoesNotContain(bar, a => a.Id == "ai.explain");
                Assert.Equal(bar.Count, bar.DistinctBy(a => a.Id).Count());
            }
        });
        Settings settings = new() { MaxPrimaryActions = 5, ActionOrder = ["builtin.search", "builtin.copy", "builtin.save_to_note", "builtin.translate", "builtin.ask_ai"] };
        Assert.Equal(["builtin.search", "builtin.copy", "special.color", "builtin.ask_ai"], Build(Text("#FF8000"), settings).Take(4).Select(a => a.Id));
        settings.MaxPrimaryActions = 3;
        Assert.Equal(["builtin.search", "builtin.ask_ai"], ActionItem.Split(Build(Text("#FF8000"), settings), 3).Primary.Select(a => a.Id));
        settings.DisabledActionIDs = ["builtin.ask_ai", "builtin.search"];
        Assert.Equal("builtin.copy", Build(Text("hi"), settings)[0].Id);
        Assert.DoesNotContain(Build(Text("hi"), settings), a => a.Id is "builtin.ask_ai" or "builtin.search");
    }

    [Fact]
    public void WrappedProseOffersToJoinItsLines()
    {
        var ids = Build(Text("The committee reviewed the\nproposal and approved it.", "acrobat.exe")).Select(a => a.Id).ToList();
        Assert.Equal("builtin.copy", ids[0]);
        Assert.Contains("special.join_lines_copy", ids);
        Assert.DoesNotContain("special.join_lines_copy", Build(Text("The committee reviewed the\nproposal and approved it.", "notepad.exe", true)).Select(a => a.Id));
    }

    [Fact]
    public void OnlyWhatCanBeDoneIsOffered()
    {
        Assert.DoesNotContain(Build(Text("hello there")), a => a.Id is "builtin.cut" or "builtin.paste" or "builtin.copy_image" or "builtin.copy_plain");
        Assert.Contains(Build(Text("hello there", editable: true)), a => a.Id == "builtin.paste");
        SelectionOrigin origin = new() { ProcessId = 1, Window = 1, OriginalText = "hello there" };
        Assert.Contains(Build(Text("hello there") with { Origin = origin }), a => a.Id == "builtin.copy_plain");
        Assert.DoesNotContain(Build(Text("hello there", "windowsterminal.exe") with { Origin = origin }), a => a.Id == "builtin.copy_plain"); // Copy is plain there anyway

        Capture image = new() { Source = CaptureSource.BrushLasso, ImagePath = "x.png", QrCode = "https://a.example" };
        var bar = Bar.Build(image, new(), new(), []);
        Assert.Contains("special.qr_code", bar.Take(5).Select(a => a.Id));
        Assert.Equal("prompt.explain_image", bar.First(a => a.Id == "builtin.ask_ai").Children[0].Id);
        Assert.All(bar, a => Assert.True(a.Takes(PayloadKind.Image), a.Id));
        // Text that was read from a picture is still text.
        Assert.Equal(PayloadKind.Text, new Capture { Source = CaptureSource.BrushOcr, Text = "a", ImagePath = "x.png" }.Kind);
    }

    private static Plugin Made(string id, string? match = null, IReadOnlyList<string>? apps = null) => new() { Id = id, Name = id, RawSource = "", MatchRegex = match, Apps = apps ?? [], Action = PluginAction.Ai, Body = "{text}" };

    [Fact]
    public void APluginThatAsksForThisContentTakesTheSlot()
    {
        Plugin[] plugins = [Made("doi", @"^10\.\d+/\S+$"), Made("plain"), Made("code", apps: ["code.exe"])];
        Assert.Equal("plugin.doi", Build(Text("10.1038/nature12373"), plugins: plugins)[3].Id);
        var ids = Build(Text("hello there"), plugins: plugins).Select(a => a.Id).ToList();
        Assert.Contains("plugin.plain", ids);
        Assert.DoesNotContain("plugin.doi", ids);
        Assert.DoesNotContain("plugin.code", ids);
        Assert.Contains(Build(Text("hello there", "code.exe"), plugins: plugins), a => a.Id == "plugin.code");
    }

    [Fact]
    public void FoldersTakeOneSlotHideTheirMembersAndStaySearchable()
    {
        ActionItem Item(string id, ActionCategory category = ActionCategory.Builtin) => new(id, id, "star", category, PayloadKinds.Text);
        ActionFolder[] folders = [new() { Id = "folder.dev", Title = "开发", ActionIds = ["b", "c", "missing"] }, new() { Id = "folder.empty", Title = "空", ActionIds = ["not-eligible"] }];
        var resolved = Bar.ResolveFolders([Item("a"), Item("b"), Item("folder.dev", ActionCategory.Folder), Item("c"), Item("folder.empty", ActionCategory.Folder)], folders);
        Assert.Equal(["a", "folder.dev"], resolved.Select(a => a.Id));
        Assert.Equal(["b", "c"], resolved[^1].Children.Select(a => a.Id));
        Assert.Equal(["c"], ActionSearch.Filter(resolved, "c").Select(a => a.Id));
        Settings settings = new() { ActionFolders = [new() { Id = "folder.x", Title = "X", ActionIds = ["builtin.search", "builtin.speak"] }] };
        var bar = Build(Text("hello there"), settings);
        Assert.DoesNotContain(bar, a => a.Id == "builtin.search");
        Assert.Equal(["builtin.search", "builtin.speak"], bar.First(a => a.Id == "folder.x").Children.Select(a => a.Id));
    }

    [Fact]
    public void AModelIsAskedOnlyWhereTheTextDoesNotSay()
    {
        Settings settings = new();
        ActionRecognizer.Request? Ask(Capture c) => Bar.AiRequest(c, ContentDetector.Analyze(c.Text), Build(c, settings), settings, []);
        var plain = Text("The quarterly numbers look better than we thought they would");
        settings.CountUsage("builtin.speak", "chrome.exe");
        settings.CountUsage("builtin.speak", "chrome.exe");
        var request = Ask(plain);
        Assert.NotNull(request);
        Assert.Equal([ActionItem.BuiltIn.First(a => a.Id == "builtin.speak").Title], request.Habits);
        Assert.DoesNotContain(request.Candidates, c => c.Id is "builtin.copy" or "builtin.translate" or "builtin.ask_ai");
        Assert.Contains(request.Candidates, c => c.Id == "ai.summarize");
        Assert.Null(Ask(Text("https://a.example/x")));
        Assert.Null(Ask(Text("serendipity")));
        Assert.Equal("ai.summarize", Build(plain, settings, picks: ["ai.summarize", "nonsense"])[3].Id);
        Assert.Equal("special.open_url", Build(Text("https://a.example/x"), settings, picks: ["ai.summarize"])[3].Id);
    }

    [Fact]
    public void TheTitleOfACaptureIsItsFirstWords()
    {
        Check.In(AppLanguage.English, () =>
        {
            Assert.Equal("a b", Text("  a\nb \n").Summary);
            Assert.Equal(new string('x', 34) + "…", Text(new string('x', 200_000)).Summary);
            Assert.Equal(new string('x', 33) + "…", Text(new string('x', 33) + "😀 and more").Summary);
            Assert.Equal("Empty", Text(" \n").Summary);
            Assert.Equal("a", new Capture { Text = "a\uFFFC" }.Text);
        });
    }
}

public sealed class RouteTests : IDisposable
{
    private readonly Sandbox box = new();
    public void Dispose() { DesktopAiApp.StartMenu = () => []; AiChannels.Refresh(); box.Dispose(); }

    private static ApiProvider Provider(string id, string url = "https://a.example/v1") => new() { Id = id, Name = id, ProtocolKind = ApiProtocol.OpenAI, BaseURL = url, Model = "m", RequiresAPIKey = false };
    private static AiChannel Api(string id, string url = "https://a.example/v1") => new("route.api." + id, id, "", "bolt", TrustBadge.IsolatedAnswer) { AnswersHere = true, Api = Provider(id, url) };
    private static AiChannel App(string id, bool installed = false) => new("route.app." + id, id, "", "bolt", TrustBadge.ExternalApp) { IsInstalledApp = installed, App = new(id, id) { Launch = installed ? "x" : null, Web = new("https://a.example") } };
    private static AiChannel Cli(CliTool cli) => new("route.cli." + cli.Id, cli.Name, "", "bolt", cli.Badge) { AnswersHere = true, Cli = cli };

    [Fact]
    public void AQuestionGoesToAnAppHereAndARewriteToAnAiThatAnswersHere()
    {
        Settings settings = new() { PreferredAIRoute = AiRoute.DirectApi, ActiveAPIProviderID = "a" };
        AiChannel web = App("web.deepseek"), app = App("app.doubao", true), api = Api("a"), cli = Cli(CliTool.Defaults[0]);
        AiChannel[] all = [web, app, api, cli];
        Assert.Equal(app, all.ForQuestion(settings, null));
        Assert.Equal(cli, all.ForQuestion(settings, cli.Id)); // the one picked last time
        Assert.Equal(api, new[] { web, api }.ForQuestion(settings, "gone")); // without an app, the default AI rather than a website
        Assert.Null(Array.Empty<AiChannel>().ForQuestion(settings, null));

        Assert.Equal(api, all.ForRewrite(settings));
        Assert.Null(new[] { web, app, cli }.ForRewrite(settings)); // a chosen API is not replaced behind the user's back
        settings.PreferredAIRoute = AiRoute.DesktopApp;
        Assert.Equal(api, all.ForRewrite(settings)); // an app cannot write back
        Assert.Null(new[] { web, app }.ForRewrite(settings));
        var plugin = AiChannel.Of(new Plugin { Id = "x", Name = "X", RawSource = "", ProvidesAI = true });
        Assert.Null(new[] { web, app, plugin }.ForRewrite(settings)); // a plugin's program runs only where the user picks it
        Assert.Null(new[] { plugin }.ForQuestion(settings, null));
        // Only the user makes a plugin the default. When it is missing, nothing else takes its place.
        settings.SetDefault(plugin);
        AiChannel[] more = [.. all, plugin];
        Assert.Equal([plugin, plugin, plugin], [more.Default(settings), more.ForRewrite(settings), more.ForQuestion(settings, null)]);
        Assert.Null(all.Default(settings) ?? all.ForRewrite(settings) ?? all.ForQuestion(settings, null));
        settings.SetDefault(app);
        Assert.Equal(("", AiRoute.DesktopApp), (settings.DefaultPluginAI, settings.AiRoute));
        settings.PreferredDesktopAIAppID = "";

        settings.PreferredAIRoute = AiRoute.AutoCli;
        Assert.Equal(app, new[] { web, app }.Default(settings));
        Assert.Equal(api, new[] { web, app, api }.Default(settings));
        Assert.Equal("route.api.b", new[] { web, app, Api("b") }.ForRewrite(settings)?.Id);
        var local = Api("ollama", "http://127.0.0.1:11434/v1");
        Assert.Null(new[] { web, app, local }.ForRewrite(settings)); // listed without anyone knowing that it runs
        settings.SetDefault(local);
        Assert.Equal(local, new[] { web, app, local }.ForRewrite(settings));
    }

    [Fact]
    public void TheChosenDefaultIsTheOneUsed()
    {
        Settings settings = new();
        AiChannel[] all = [Cli(settings.CliConfigs[0]), Cli(settings.CliConfigs[1]), Api("a"), App("app.chatgpt"), App("app.claude")];
        settings.SetDefault(all[1]);
        Assert.Equal(all[1].Cli!.Id, settings.CliConfigs[0].Id);
        settings.SetDefault(all[4]);
        Assert.Equal(all[4], all.Default(settings));
        Assert.Equal(all[3], all[..4].Default(settings)); // the first enabled app, never across to a command line tool or an API
        settings.SetDefault(all[2]);
        Assert.Null(new[] { all[0], all[4] }.Default(settings));
        var copy = Settings.Read(settings.ToJson());
        Assert.Equal((all[1].Cli!.Id, "app.claude", "a"), (copy.CliConfigs[0].Id, copy.PreferredDesktopAIAppID, copy.ActiveAPIProviderID));
    }

    [Fact]
    public void ASwitchIsNeverSilentAndNeverLeavesTheComputer()
    {
        Settings settings = new() { PreferredAIRoute = AiRoute.DirectApi, ActiveAPIProviderID = "gone" };
        var cli = Cli(CliTool.Defaults[0]);
        var (channel, note) = new[] { cli }.Pick(settings, []);
        Assert.Equal(cli, channel);
        Assert.Contains(cli.Title, note);
        settings.ApiProviders = [Provider("local", "http://localhost:11434/v1")];
        settings.ActiveAPIProviderID = "local";
        (channel, note) = new[] { cli }.Pick(settings, []);
        Assert.Null(channel);
        Assert.Contains("local", note);
        settings.DefaultPluginAI = "p";
        Assert.Null(new[] { cli }.Pick(settings, []).Channel);
        settings = new() { PreferredAIRoute = AiRoute.DirectApi, ActiveAPIProviderID = "gone" };
        Assert.True(Array.Empty<AiChannel>().Pick(settings, []) is { Channel: null, Note.Length: > 0 });
    }

    [Fact]
    public void AppsAreFoundInTheStartMenuAndWebsitesStandInForThem()
    {
        Settings settings = new() { CliConfigs = [], ApiProviders = [] };
        List<AiChannel> All() { AiChannels.Refresh(); return AiChannels.All(settings, []); }
        Check.In(AppLanguage.English, () =>
        {
            Assert.Equal(["ChatGPT (Web)", "Claude (Web)", "Gemini (Web)", "DeepSeek Web"], All().Select(c => c.Title));
            DesktopAiApp.StartMenu = () => [("ChatGPT", "OpenAI.ChatGPT!App"), ("豆包", @"{6D80}\Doubao\Doubao.exe"), ("Cursor", "Anysphere.Cursor"), ("My AI", "Mine!App")];
            var all = All();
            Assert.Equal(["ChatGPT", "Claude (Web)", "Cursor", "Gemini (Web)", "Doubao", "DeepSeek Web"], all.Select(c => c.Title));
            Assert.Equal("Open ChatGPT, start chat & send", all[0].Subtitle);
            Assert.Equal("Open claude.ai in browser", all[1].Subtitle);
            Assert.Equal("Copy and open Cursor", all[2].Subtitle); // its focus is often in the user's code
            Assert.Equal(new NewChat.Link("claude://claude.ai/new?surface=chat"), all[1].App!.NewChat);
            Assert.Equal("Ctrl+N", Assert.IsType<NewChat.Keys>(all[0].App!.NewChat).Key.ToString());

            settings.DisabledDesktopAIAppIDs = ["app.claude", "app.gemini"];
            settings.CustomDesktopAITargets = [new() { Id = "c1", Name = "Mine", BundleID = "my ai" }, new() { Id = "c2", Name = "Site", WebURL = "https://ai.example/" }, new() { Id = "c3", Name = "Nothing", BundleID = "Unknown" }];
            Assert.Equal(["app.chatgpt", "app.cursor", "app.doubao", "web.deepseek", "c1", "c2"], All().Select(c => c.App!.Id));
            Assert.Equal("Mine!App", All()[4].App!.Launch);
        });
        settings.ApiProviders = [Provider("a") with { SupportsVision = false }, Provider("b", "nonsense"), Provider("c")];
        Assert.Equal(["route.api.a", "route.api.c"], All().Where(c => c.Api is not null).Select(c => c.Id));
        Assert.Equal(["c"], AiChannels.All(settings, [], PayloadKind.Image).Where(c => c.Api is not null).Select(c => c.Api!.Id));
    }
}
