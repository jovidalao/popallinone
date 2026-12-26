using System.Text.Json.Nodes;

namespace PopAllInOne.Tests;

public class ActionTests
{
    // MARK: The AI button

    private static AiMenu Menu(string? text, PayloadKind kind = PayloadKind.Text, bool editable = false, AppCategory app = AppCategory.General, IReadOnlyList<PromptAction>? own = null, string? engine = null) =>
        AiMenu.Build(kind, text, editable, app, ContentDetector.Analyze(text), own ?? PromptAction.Defaults, engine);

    private static IEnumerable<string> Ids(IEnumerable<ActionItem> items) => items.Select(a => a.Id);

    [Fact]
    public void EditableProseIsPolishedAndNothingIsListedTwice()
    {
        var menu = Menu("我觉得这个方案还可以再改改，你看看怎么样呢", editable: true, app: AppCategory.ChatOrMail);
        Assert.Equal(["prompt.polish", "ai.proofread", "ai.explain"], Ids(menu.Recommended));
        Assert.DoesNotContain("prompt.polish", Ids(menu.Common));
        Assert.Contains("ai.summarize", Ids(menu.Common));
        Assert.DoesNotContain("prompt.explain_image", Ids(menu.Common));
        Assert.Contains("ai.reply", Ids(Menu("明天下午三点的会议能不能改到四点？", app: AppCategory.ChatOrMail).Recommended));
        Assert.Contains("ai.summarize", Ids(Menu(new string('长', 250)).Recommended));
    }

    [Fact]
    public void RewritesAreOfferedOnlyWhereTheTextCanBeReplaced()
    {
        const string text = "This sentence could be a little more clear than it is.";
        var here = Menu(text, editable: true, engine: "DeepSeek");
        Assert.Equal(AiMenu.Rewrites, Ids(here.InPlace));
        Assert.Equal("DeepSeek", here.InPlaceEngine);
        Assert.Empty(Ids(here.InPlace).Intersect(Ids(here.Common).Concat(Ids(here.Recommended))));
        Assert.Empty(Menu(text, engine: "DeepSeek").InPlace);
        Assert.Empty(Menu(text, editable: true).InPlace);
        var code = Menu("const x = items.map(i => i.id);\nconsole.log(x);", editable: true, engine: "DeepSeek");
        Assert.Empty(code.InPlace);
        Assert.Null(code.InPlaceEngine);
    }

    [Fact]
    public void TheAiButtonAlwaysNamesOneAction()
    {
        foreach (var text in new[] { "TypeError: Cannot read properties of undefined (reading 'map')\n    at App.render (app.js:42:13)", "serendipity", string.Concat(Enumerable.Repeat("长文。", 200)) })
            Assert.Equal("ai.explain", Menu(text, editable: true).Suggested?.Id);
        Assert.Equal(["ai.explain"], Ids(Menu("TypeError: Cannot read properties of undefined (reading 'map')\n    at App.render (app.js:42:13)").Recommended));
        var image = Menu(null, PayloadKind.Image);
        Assert.Equal("prompt.explain_image", image.Suggested?.Id);
        Assert.Equal(["prompt.explain_image", "ai.image_to_markdown"], Ids(image.Recommended));
        Assert.Empty(image.Common);
    }

    [Fact]
    public void AnOwnPromptReplacesAShippedOneOrIsListedApart()
    {
        var polish = PromptAction.Defaults[0] with { Title = "我的润色", PromptTemplate = "改得更口语：{{input}}" };
        PromptAction mine = new() { Id = "prompt.mine", Title = "写成周报", PromptTemplate = "{{input}}" };
        var menu = Menu("hello", own: [polish, mine]);
        Assert.Equal(["prompt.mine"], Ids(menu.Custom));
        Assert.Equal("我的润色", menu.Common.Concat(menu.Recommended).First(a => a.Id == "prompt.polish").Title);
        Assert.Equal("改得更口语：{{input}}", PromptAction.Find("prompt.polish", [polish])?.PromptTemplate);

        Dictionary<string, string> edited = new() { ["ai.proofread"] = "只改错别字：{{input}}", ["ai.shorten"] = "  ", ["prompt.polish"] = "x" };
        Assert.Equal("只改错别字：{{input}}", PromptAction.Find("ai.proofread", [], edited)?.PromptTemplate);
        Assert.Equal(PromptAction.Find("ai.shorten", [])?.PromptTemplate, PromptAction.Find("ai.shorten", [], edited)?.PromptTemplate); // never an empty prompt
        Assert.Equal("改得更口语：{{input}}", PromptAction.Find("prompt.polish", [polish], edited)?.PromptTemplate);
        Assert.Null(PromptAction.Find("ai.gone", []));
    }

    [Fact]
    public void AnUntouchedPromptFollowsTheLanguage()
    {
        PromptAction polish = null!, image = null!;
        Check.In(AppLanguage.English, () => (polish, image) = (PromptAction.Defaults[0], PromptAction.Defaults[1]));
        Check.In(AppLanguage.SimplifiedChinese, () =>
        {
            Assert.StartsWith("润色", PromptAction.Find("prompt.polish", [polish])?.PromptTemplate);
            Assert.Equal("润色", polish.DisplayTitle);
            PromptAction old = new() { Id = "prompt.translate", Title = "AI 翻译", PromptTemplate = "{{input}}" };
            var cleaned = PromptAction.Cleaned([old, polish, polish, image with { PromptTemplate = "这是什么？" }]);
            Assert.Equal(["prompt.polish", "prompt.explain_image"], cleaned.Select(p => p.Id));
            Assert.Equal("这是什么？", cleaned[1].PromptTemplate);
        });
    }

    [Fact]
    public void EveryShippedPromptSitsUnderOneSituationAndIsComplete()
    {
        var listed = AiMenu.Situations.SelectMany(s => s.Items.Select(i => i.Id)).ToList();
        Assert.Equal(PromptAction.BuiltIn.Select(p => p.Id).Order(), listed.Order());
        foreach (var language in new[] { AppLanguage.English, AppLanguage.SimplifiedChinese })
            Check.In(language, () => Assert.All(PromptAction.BuiltIn, p =>
            {
                Assert.Equal(p.SupportedKinds.Contains(PayloadKind.Text), p.PromptTemplate.EndsWith("\n\n{{input}}"));
                Assert.True(Icons.Exists(Icons.Resolve(p.SymbolName)), p.SymbolName);
                Assert.Equal(AiMenu.Rewrites.Contains(p.Id) || p.Id is "ai.reply" or "ai.image_to_markdown", !p.PromptTemplate.Contains("{{language}}"));
            }));
    }

    [Fact]
    public void TheMenuSaysWhereTheTextGoes()
    {
        Check.In(AppLanguage.English, () =>
        {
            Assert.Equal("Sends to api.openai.com", Recipient.Endpoint("https://api.openai.com/v1"));
            Assert.Equal("Local service 127.0.0.1:11434", Recipient.Endpoint("http://127.0.0.1:11434/v1"));
            Assert.Equal("2 chars · 1 screenshot", Recipient.Material("你好", true));
            Assert.DoesNotContain("offline", Recipient.Cli("claude"), StringComparison.OrdinalIgnoreCase); // a program may call a server
        });
        Check.In(AppLanguage.SimplifiedChinese, () =>
        {
            Assert.Equal("发往 api.openai.com", Recipient.Endpoint("https://api.openai.com/v1"));
            Assert.Equal("文字 2 字 · 截图 1 张", Recipient.Material("你好", true));
        });
    }

    // MARK: The bar

    [Fact]
    public void ActionsAreFoundByTitlePinyinAndInitials()
    {
        foreach (var query in new[] { "fy", "fanyi", "翻", "", "FAN YI" }) Assert.True(ActionSearch.Matches("翻译", query), query);
        Assert.True(ActionSearch.Matches("Copy", "CO"));
        Assert.True(ActionSearch.Matches("AI 动作", "adz") && ActionSearch.Matches("AI 动作", "aidong"));
        Assert.True(ActionSearch.Matches("Copy Plain Text", "cpt"));
        Assert.False(ActionSearch.Matches("翻译", "xyz"));
        ActionItem folder = new("folder.dev", "开发", "folder", ActionCategory.Folder, PayloadKinds.Text) { Children = [new("c", "Clean", "copy", ActionCategory.Builtin, PayloadKinds.Text)] };
        Assert.Equal(["c"], Ids(ActionSearch.Filter([folder], "c")));
        Assert.Empty(ActionSearch.Filter([folder], "开发"));
    }

    [Fact]
    public void TheBarAndItsNumberKeysAgree()
    {
        var actions = Enumerable.Range(0, 7).Select(i => new ActionItem($"a{i}", $"{i}", "circle", ActionCategory.Builtin, PayloadKinds.Text)).ToList();
        var (all, none) = ActionItem.Split([.. actions.Take(5)], 5);
        Assert.Equal((5, 0), (all.Count, none.Count));
        var (primary, overflow) = ActionItem.Split(actions, 5);
        Assert.Equal(["a0", "a1", "a2", "a3"], Ids(primary)); // one slot goes to •••
        Assert.Equal(["a4", "a5", "a6"], Ids(overflow));
    }

    [Fact]
    public void EveryBuiltInActionHasAnIconAndATitleInBothLanguages()
    {
        foreach (var language in new[] { AppLanguage.English, AppLanguage.SimplifiedChinese })
            Check.In(language, () => Assert.All(ActionItem.BuiltIn, a =>
            {
                Assert.True(Icons.Exists(a.Icon.Name!), a.Id);
                Assert.NotEqual("sparkles", a.Icon.Name == "sparkles" && a.Id != "builtin.ask_ai" ? "sparkles" : a.Id);
                Assert.Equal(language == AppLanguage.SimplifiedChinese && a.Id != "builtin.ask_ai", a.Title.All(c => c > 0x2E80));
            }));
        Assert.Equal(ActionItem.BuiltIn.Count, ActionItem.BuiltIn.Select(a => a.Id).Distinct().Count());
    }

    [Fact]
    public void AppsAreKnownByTheirProgram()
    {
        Assert.Equal((AppCategory.BrowserOrReader, AppCategory.CodeEditor, AppCategory.ChatOrMail, AppCategory.Terminal, AppCategory.NotesOrWriting, AppCategory.General),
            (AppCategories.Of("Chrome.exe"), AppCategories.Of("code.exe"), AppCategories.Of("WeChat.exe"), AppCategories.Of("WindowsTerminal.exe"), AppCategories.Of("WINWORD.EXE"), AppCategories.Of("unknown.exe")));
        Assert.Equal(AppCategory.General, AppCategories.Of(null));
    }

    // MARK: Icons

    [Fact]
    public void IconsAreParsed()
    {
        Assert.True(Icons.AllNames.Count() > 300);
        Assert.All(Icons.AllNames, name => Assert.NotEmpty(Icons.Layers(name, 1.85)));
        Assert.Null(Icons.Find("no.such.icon"));
        Assert.Equal("sparkles", Icons.Resolve("no.such.icon"));
        Assert.Equal("copy", ActionIcon.Parse("kubai:copy", "Copy").Name);
        Assert.Equal("sparkles", ActionIcon.Parse("symbol:sparkles", "X").Name);
        Assert.Equal("G", ActionIcon.Parse("symbol:no.such.icon", "GitHub").Badge);
        Assert.Equal("G", ActionIcon.Parse("app:com.example.app", "GitHub").Badge); // a Mac app's own icon
        Assert.Equal("👨‍👩‍👧译x", ActionIcon.Parse("👨‍👩‍👧译xyz", "X").Badge); // three characters, however long they are
        Assert.Equal("★", ActionIcon.Parse("", " ").Badge);
    }

    // MARK: Programs

    [Fact]
    public void CommandLinesAreSplitLikeAShellDoes()
    {
        Assert.Equal(["llm", "-m", "gpt 5", "", "it's"], CommandLine.Split("llm  -m \"gpt 5\" ''  \"it's\" "));
        Assert.Equal(["$HOME/x", "a|b"], CommandLine.Split("$HOME/x a|b")); // nothing is expanded
        Assert.Empty(CommandLine.Split("   ")!);
        Assert.Null(CommandLine.Split("say \"hello"));
    }

    [Fact]
    public void ACommandGetsItsTextOnceAndNoShell()
    {
        var (arguments, readsInput) = CliRunner.Render("llm -p {{prompt}} -i \"{{image_path}}\"", "say {{image_path}} $(rm)", "C:\\a b.png");
        Assert.Equal(["-p", "say {{image_path}} $(rm)", "-i", "C:\\a b.png"], arguments);
        Assert.False(readsInput);
        Assert.True(CliRunner.Render("llm --flag", "x", "").ReadsInput);
        Assert.Throws<PopException>(() => CliRunner.Render("llm | tee out.txt", "x", ""));
        Assert.Throws<PopException>(() => CliRunner.Render("llm \"open", "x", ""));
    }

    [Fact]
    public void ABatchFileNeverGetsWhatItWouldRun()
    {
        Assert.True(Programs.CanPass("claude.cmd", ["-p", "hello world"]));
        Assert.True(Programs.CanPass("claude.exe", ["\" & calc & \""]));
        foreach (var text in new[] { "\" & calc", "%PATH%", "a\nb", "x > y", "^" }) Assert.False(Programs.CanPass("claude.CMD", [text]), text);
    }

    [Fact]
    public void ProgramsAreFoundByNameOrPathButNeverInTheCurrentFolder()
    {
        using var box = new Sandbox();
        var path = box.Program("popfake", "echo hi", "echo hi");
        Programs.Refresh();
        Assert.Equal(path, Programs.Find(path));
        Assert.Null(Programs.Find("popfake"));
        Assert.Null(Programs.Find("./popfake"));
        Assert.Null(Programs.Find(""));
        Assert.NotNull(Programs.Find(OperatingSystem.IsWindows() ? "cmd" : "sh"));
        Assert.StartsWith(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), Programs.Expand("~/bin/x"));
    }

    private static CliTool Tool(CliKind kind, string path, string template = "") => new() { Id = "cli.x", Name = "X", Kind = kind, ExecutableNameOrPath = path, CustomCommandTemplate = template };

    [Fact]
    public async Task AQuestionReachesTheProgramAsInput()
    {
        using var box = new Sandbox();
        var echo = box.Program("echo_input", "cat; echo \"[$POP_IMAGE_PATH]\"", "findstr \"^\"\necho [%POP_IMAGE_PATH%]");
        var answer = string.Concat(await Check.All(CliRunner.Stream(Tool(CliKind.Custom, echo), "你好 & | \"世界\"\nzweite Zeile", null)));
        Assert.Equal("你好 & | \"世界\"\nzweite Zeile\n[]", answer.ReplaceLineEndings("\n").Trim().Replace("Zeile[]", "Zeile\n[]"));
        // An own command template names the program, and a picture has a path.
        var shown = string.Concat(await Check.All(CliRunner.Stream(Tool(CliKind.Custom, "ignored", $"\"{box.Program("echo_path", "echo \"$1\"", "echo %1")}\" {{{{image_path}}}}"), "x", [1, 2, 3])));
        Assert.EndsWith("capture.png", shown.Trim().Trim('"'));
        Assert.False(File.Exists(shown.Trim().Trim('"'))); // the folder of the run is gone
    }

    [Fact]
    public async Task ClaudeReceivesPrivateTextThroughStandardInputOnly()
    {
        using var box = new Sandbox();
        const string sh = """
            case "$*" in *marker123*) exit 3;; esac
            [ "$(cat)" = "marker123" ] || exit 4
            echo '{"type":"result","result":"ok"}'
            """;
        const string cmd = """
            echo %* | findstr marker123 >nul && exit /b 3
            set /p input=
            if not "%input%"=="marker123" exit /b 4
            echo {"type":"result","result":"ok"}
            """;
        var tool = Tool(CliKind.Claude, box.Program("fake-claude", sh, cmd));
        Assert.Equal(["ok"], await Check.All(CliRunner.Stream(tool, "marker123", null)));
    }

    [Fact]
    public async Task ClaudeAndCodexAreRead()
    {
        using var box = new Sandbox();
        string Say(params object[] lines) => string.Join('\n', lines.Select(l => (OperatingSystem.IsWindows() ? "echo " : "echo '") + System.Text.Json.JsonSerializer.Serialize(l) + (OperatingSystem.IsWindows() ? "" : "'")));
        object Delta(string text) => new { type = "stream_event", @event = new { delta = new { type = "text_delta", text } } };
        var says = Say(new { type = "system" }, Delta("Hel"), Delta("lo"), new { type = "result", result = "Hello" });
        Assert.Equal(["Hel", "lo"], await Check.All(CliRunner.Stream(Tool(CliKind.Claude, box.Program("claude1", says, says)), "q", null)));
        says = Say(new { type = "result", result = "Whole" });
        Assert.Equal(["Whole"], await Check.All(CliRunner.Stream(Tool(CliKind.Claude, box.Program("claude2", says, says)), "q", [1])));
        says = Say(new { type = "item.completed", item = new { type = "reasoning", text = "hm" } }, new { type = "item.completed", item = new { type = "agent_message", text = "Answer" } });
        Assert.Equal(["Answer"], await Check.All(CliRunner.Stream(Tool(CliKind.Codex, box.Program("codex1", says, says)), "q", null)));
        Assert.Equal(["last"], (await Check.All(CliRunner.Stream(Tool(CliKind.Codex, box.Program("codex2", "echo last > codex_last.txt", "echo last> codex_last.txt")), "q", null))).Select(t => t.Trim()));
    }

    [Fact]
    public async Task AFailureIsShownAndNothingElseIsAsked()
    {
        using var box = new Sandbox();
        var bad = box.Program("bad", "echo 'not signed in' >&2; exit 3", "echo not signed in 1>&2\nexit /b 3");
        foreach (var kind in new[] { CliKind.Claude, CliKind.Codex, CliKind.Custom })
            Assert.Contains("not signed in", (await Check.Fails(() => Check.All(CliRunner.Stream(Tool(kind, bad), "q", null)), 3)).Message);
        await Check.Fails(() => Check.All(CliRunner.Stream(Tool(CliKind.Custom, "no-such-program-here"), "q", null)), 404);
        await Check.Fails(() => Check.All(CliRunner.Stream(Tool(CliKind.Custom, bad) with { IsEnabled = false }, "q", null)));
    }

    [Fact]
    public async Task ARunEndsWithTheProgramItStarted()
    {
        using var box = new Sandbox();
        var slow = box.Program("slow", "echo started; sleep 30; echo done", "echo started\nping -n 30 127.0.0.1 >nul\necho done");
        using var stop = new CancellationTokenSource();
        var watch = System.Diagnostics.Stopwatch.StartNew();
        await Assert.ThrowsAnyAsync<OperationCanceledException>(async () =>
        {
            await foreach (var _ in CliRunner.Stream(Tool(CliKind.Custom, slow), "q", null, stop.Token)) stop.Cancel();
        });
        Assert.True(watch.Elapsed.TotalSeconds < 10);
    }
}
