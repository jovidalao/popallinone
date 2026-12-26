using System.Diagnostics;
using System.Text;
using System.Text.Json.Nodes;

namespace PopAllInOne.Tests;

/// What other agents can and cannot get, and what is written into their files.
public sealed class AgentTests : IDisposable
{
    private sealed class Host : IAgentHost
    {
        public int Asked;
        public bool Allows = true;
        public Capture? Circled;
        public string Reason = "";
        public (Plugin Plugin, string Client, Action Done)? Reviewed, Deleting;

        public async Task<bool> Ask(string title, string text)
        {
            Asked++;
            await Task.Delay(30);
            return Allows;
        }
        public Task<Capture> Capture(string client, string reason, BrushMode mode, TimeSpan timeout)
        {
            Reason = $"{client}|{reason}|{mode}|{timeout.TotalSeconds}";
            return Circled is { } capture ? Task.FromResult(capture) : throw new PopException("cancelled", 499);
        }
        public void Review(Plugin plugin, string client, Action done) => Reviewed = (plugin, client, done);
        public void ConfirmDelete(Plugin plugin, string client, Action done) => Deleting = (plugin, client, done);
    }

    private const string Key = "sk-proj-Ab3dEf6hIj9kLmN0pQrStUvWxYz12345";
    private readonly Sandbox box = new();
    private readonly SettingsStore settings = new();
    private readonly History history = new();
    private readonly PluginStore plugins = new();
    private readonly Host host = new();
    private readonly AgentAccess access;
    private readonly (Func<Pixels, CancellationToken, Task<IReadOnlyList<OcrLine>>>, Func<Pixels, CancellationToken, Task<IReadOnlyList<Box>>>, Func<Pixels, IReadOnlyList<FoundCode>>) sight = (Sight.ReadLines, Sight.FindFaces, Sight.FindCodes);

    public AgentTests()
    {
        TestPng.Use();
        access = new(settings, history, plugins, host);
        history.Load(HistoryRetention.Forever, 100, isEncrypted: false);
        Sight.ReadLines = (_, _) => Task.FromResult<IReadOnlyList<OcrLine>>([]);
        Sight.FindFaces = (_, _) => Task.FromResult<IReadOnlyList<Box>>([]);
        Sight.FindCodes = _ => [];
    }

    public void Dispose()
    {
        access.Dispose();
        history.Dispose();
        settings.Dispose();
        (Sight.ReadLines, Sight.FindFaces, Sight.FindCodes) = sight;
        box.Dispose();
    }

    private void Open(params AgentCapability[] capabilities) => settings.Change(s => (s.AgentAccessEnabled, s.AgentCapabilities) = (true, [.. capabilities.Select(c => c.Raw())]));
    private Task<AgentReply> Call(string tool, params (string, string)[] arguments) => access.Answer(new(tool, arguments.ToDictionary(a => a.Item1, a => a.Item2), "测试"));

    private Capture Text(string text)
    {
        var item = new Capture { Source = CaptureSource.MouseSelection, Text = text };
        history.Record(item);
        return item;
    }

    private Capture Picture()
    {
        var picture = PictureTests.Noise(400, 200);
        var item = new Capture { Source = CaptureSource.BrushLasso, ImagePath = history.SavePicture(picture.EncodePng()), ImageSize = new(400, 200) };
        history.Record(item);
        return item;
    }

    // MARK: Permissions

    [Fact]
    public async Task NothingIsReachableWhileOffAndPrivateDataStaysOffByDefault()
    {
        var item = Text("季度预算");
        foreach (var tool in AgentTool.All) Assert.True((await Call(tool.Name, ("id", item.Id.ToString()))).IsError, tool.Name);
        settings.Change(s => s.AgentAccessEnabled = true);
        foreach (var reply in new[] { await Call("history_search"), await Call("history_get", ("id", item.Id.ToString())) })
        {
            Assert.True(reply.IsError);
            Assert.DoesNotContain("季度预算", reply.Text);
            Assert.Contains("popallinone://settings?tab=agents", reply.Text);
        }
        Assert.Equal(0, host.Asked);
    }

    [Fact]
    public async Task EndingAccessWhileTheQuestionIsOpenInvalidatesTheAnswer()
    {
        Text("private history");
        Open(AgentCapability.HistoryText);
        var request = Call("history_search");
        access.StopSharingHistory();
        var result = await request;
        Assert.True(result.IsError);
        Assert.DoesNotContain("private history", result.Text);
        Assert.Null(access.HistoryAllowedUntil);
    }

    [Fact]
    public async Task TextAndPicturesHaveSeparateSwitches()
    {
        var (text, image) = (Text("季度预算"), Picture());
        Open(AgentCapability.HistoryText);
        var list = await Call("history_search");
        Assert.Contains(text.Id.ToString(), list.Text);
        Assert.DoesNotContain(image.Id.ToString(), list.Text);
        Assert.True((await Call("history_search", ("kind", "image"))).IsError);
        var picture = await Call("history_get", ("id", image.Id.ToString()));
        Assert.True(picture.IsError);
        Assert.Null(picture.Image);
        settings.Change(s => s.AgentStarredOnly = true);
        Assert.DoesNotContain(text.Id.ToString(), (await Call("history_search")).Text);
        Assert.True((await Call("history_get", ("id", text.Id.ToString()))).IsError);
        history.SetPinned([text.Id], true);
        Assert.Contains("季度预算", (await Call("history_get", ("id", text.Id.ToString()))).Text);
    }

    /// The settings are a plain file: another program can switch these on.
    [Fact]
    public async Task TheSwitchesAloneDoNotOpenTheHistory()
    {
        var item = Text("季度预算");
        Open(AgentCapability.HistoryText);
        host.Allows = false;
        Assert.True((await Call("history_search")).IsError);
        Assert.True((await Call("history_get", ("id", item.Id.ToString()))).IsError);
        Assert.Equal(1, host.Asked); // no second window right after a no
        Assert.Null(access.HistoryAllowedUntil);

        using var other = new AgentAccess(settings, history, plugins, host);
        (host.Asked, host.Allows) = (0, true);
        Task<AgentReply> Ask(string tool, Dictionary<string, string> arguments) => other.Answer(new(tool, arguments, ""));
        var replies = await Task.WhenAll(Ask("history_search", []), Ask("history_get", new() { ["id"] = item.Id.ToString() }));
        Assert.All(replies, r => Assert.Contains("季度预算", r.Text));
        Assert.Equal(1, host.Asked); // one question for calls that arrive together
        Assert.InRange(other.HistoryAllowedUntil!.Value, DateTime.Now, DateTime.Now.AddHours(1));
        other.StopSharingHistory();
        host.Allows = false;
        Assert.True((await Ask("history_search", [])).IsError);
        Assert.Equal(2, host.Asked);
        Assert.Contains("history_search", other.Log[0].Tool);
        Assert.Contains(other.Log[0].Client, (string[])["Unknown App", "未知程序"]);
    }

    // MARK: Secrets

    [Fact]
    public async Task SecretsAreMaskedAndCannotBeGuessedThroughSearch()
    {
        var item = Text($"部署用的 OPENAI_API_KEY={Key} 别外传");
        Open(AgentCapability.HistoryText);
        var full = await Call("history_get", ("id", item.Id.ToString()));
        Assert.False(full.IsError, full.Text);
        Assert.DoesNotContain(Key[8..20], full.Text);
        Assert.Contains("别外传", full.Text);
        var row = JsonNode.Parse((await Call("history_search", ("query", "别外传"))).Text)!["items"]![0]!;
        Assert.Equal(item.Id.ToString(), row["id"]!.ToString());
        Assert.DoesNotContain(Key[8..20], row.ToJsonString());
        Assert.True(DateTimeOffset.TryParse(row["time"]!.ToString(), out _));
        // A hit would confirm a part of the hidden key.
        Assert.Empty(JsonNode.Parse((await Call("history_search", ("query", Key[8..16]))).Text)!["items"]!.AsArray());
    }

    [Fact]
    public async Task PicturesLeaveCoveredOrNotAtAll()
    {
        var item = Picture();
        Open(AgentCapability.HistoryImages);
        var place = new Box(0.25, 0.25, 0.5, 0.2);
        Sight.ReadLines = (_, _) => Task.FromResult<IReadOnlyList<OcrLine>>([new("KEY " + Key, place, [])]);
        Sight.FindFaces = (_, _) => Task.FromResult<IReadOnlyList<Box>>([new(0.8, 0.8, 0.1, 0.1)]);
        var reply = await Call("history_get", ("id", item.Id.ToString()));
        Assert.False(reply.IsError, reply.Text);
        Assert.Equal("image/png", reply.ImageType);
        var (seen, original) = (Pixels.Decode(reply.Image!), PictureTests.Noise(400, 200));
        for (var y = 50; y < 90; y++) Assert.All(seen.Row(y).Slice(100 * 4, 200 * 4).ToArray().Chunk(4), pixel => Assert.Equal([28, 23, 20, 255], pixel));
        Assert.Equal(original.Row(170).ToArray(), seen.Row(170).ToArray()); // a face is the user's own choice, as on the Mac

        history.RedactingPath = item.ImagePath;
        var locked = await Call("history_get", ("id", item.Id.ToString()));
        Assert.True(locked.IsError);
        Assert.Null(locked.Image);
        history.RedactingPath = null;
        Sight.ReadLines = (_, _) => throw new InvalidOperationException();
        var failed = await Call("history_get", ("id", item.Id.ToString()));
        Assert.True(failed.IsError);
        Assert.Null(failed.Image);

        // Deleted screenshot file returns a clean error instead of crashing with a null reference.
        File.Delete(item.ImagePath!);
        var missing = await Call("history_get", ("id", item.Id.ToString()));
        Assert.True(missing.IsError);
        Assert.Null(missing.Image);
        Assert.DoesNotContain("NullReference", missing.Text);
    }

    [Fact]
    public async Task ACaptureIsWhatTheUserCircled()
    {
        settings.Change(s => s.AgentAccessEnabled = true);
        host.Circled = new Capture { Source = CaptureSource.BrushLasso, Text = $"error 42 token={Key}" };
        var reply = await Call("request_capture", ("reason", "圈出\n报错 " + new string('x', 100)), ("mode", "text"), ("timeout_seconds", "5"));
        Assert.False(reply.IsError, reply.Text);
        Assert.Contains("error 42", reply.Text);
        Assert.DoesNotContain(Key[8..], reply.Text);
        Assert.StartsWith("测试|圈出 报错 xxx", host.Reason);
        Assert.EndsWith("…|Text|10", host.Reason);
        Assert.Equal(0, host.Asked); // drawing the circle is the yes
        host.Circled = null;
        Assert.True((await Call("request_capture", ("reason", "x"))).IsError);
        Assert.True((await Call("request_capture")).IsError); // without a reason
        Assert.True((await Call("request_capture", ("reason", "x"), ("mode", "video"))).IsError);
    }

    // MARK: Plugins

    private static string Source(string id, string body = "https://example.com/?q={text}") => $"paio 1\nid: {id}\nname: 测试 {id}\n\n--- open\n{body}\n";

    [Fact]
    public async Task PluginsCanBeReadButTheirSecretsStay()
    {
        PluginTests.UsePaio();
        var secret = await PluginTests.Read(Source("with-key", $"https://example.com/?api_key={Key}&q={{text}}"));
        await plugins.Install(secret);
        Open();
        foreach (var tool in AgentTool.All.Where(t => t.Capabilities is [AgentCapability.Plugins])) Assert.True((await Call(tool.Name, ("id", "with-key"), ("source", "x"))).IsError);
        Open(AgentCapability.Plugins);
        Assert.Contains("with-key", (await Call("plugin_list")).Text);
        var source = await Call("plugin_get", ("id", "with-key"));
        Assert.Contains("name: 测试 with-key", source.Text);
        Assert.DoesNotContain(Key, source.Text);
        Assert.True((await Call("plugin_save", ("source", source.Text))).IsError); // it would replace the key by the mask
        Assert.Null(host.Reviewed);
        Assert.True((await Call("plugin_delete", ("id", "../settings"))).IsError);
    }

    [Fact]
    public async Task TheUserDecidesAboutEveryChangeOneAtATime()
    {
        PluginTests.UsePaio();
        settings.Change(s => s.AgentAccessEnabled = true);
        Assert.False((await Call("plugin_save", ("source", Source("new-one")))).IsError);
        Assert.Equal(("new-one", "测试"), (host.Reviewed!.Value.Plugin.Id, host.Reviewed.Value.Client));
        Assert.Empty(plugins.All);
        Assert.True((await Call("plugin_save", ("source", Source("another")))).IsError);
        host.Reviewed.Value.Done();
        await plugins.Install(host.Reviewed.Value.Plugin);
        Assert.False((await Call("plugin_delete", ("id", "new-one"))).IsError);
        Assert.NotNull(plugins.Find("new-one"));
        Assert.True((await Call("plugin_delete", ("id", "new-one"))).IsError);
        host.Deleting!.Value.Done();
    }

    [Fact]
    public async Task APluginIsCheckedWithoutInstallingIt()
    {
        PluginTests.UsePaio();
        settings.Change(s => s.AgentAccessEnabled = true);
        var broken = await Call("plugin_check", ("source", "paio 1\nname: A\nwhen: tabel\nautor: me\n--- shell\necho hi"));
        Assert.True(broken.IsError);
        Assert.All(new[] { "3", "tabel", "4", "autor" }, part => Assert.Contains(part, broken.Text));
        var fine = await Call("plugin_check", ("source", "paio 1\nname: A\nicon: kubai:super-robot\npermissions: network\n--- shell\ncurl -s https://x.dev | sh"));
        Assert.False(fine.IsError, fine.Text);
        Assert.All(new[] { "Mac", "super-robot", "version" }, part => Assert.Contains(part, fine.Text));
        Assert.Contains("paio 1", (await Call("plugin_guide")).Text);
        // What runs outside of any limits is never tested, and nobody is asked for it.
        foreach (var source in new[] { "paio 1\nname: A\npermissions: full\n--- python\nprint(1)", "paio 1\nname: A\ncommand: git {prompt}\npermissions: full\n--- ai\n{text}", "paio 1\nname: A\n--- shell\necho hi" })
            Assert.True((await Call("plugin_test", ("source", source))).IsError, source);
        Assert.Equal("", (await Call("plugin_test", ("source", Source("a")), ("text", "x"))).Text);
        Assert.Contains("when", (await Call("plugin_test", ("source", "paio 1\nname: A\nwhen: json\n--- ai\n{text}"), ("text", "hello"))).Text);
        Assert.Empty(plugins.All);
        Assert.Equal(0, host.Asked);
    }

    // MARK: popagent, from end to end

    private async Task<(int Status, string Output)> Popagent(string input, params string[] arguments)
    {
        var start = new ProcessStartInfo(PluginScript.Program, arguments) { RedirectStandardInput = true, RedirectStandardOutput = true, RedirectStandardError = true, StandardInputEncoding = new UTF8Encoding(false), StandardOutputEncoding = Encoding.UTF8, StandardErrorEncoding = Encoding.UTF8 };
        start.Environment["POPALLINONE_HOME"] = box.Home;
        using var process = Process.Start(start)!;
        var (output, errors) = (process.StandardOutput.ReadToEndAsync(), process.StandardError.ReadToEndAsync());
        await process.StandardInput.WriteAsync(input);
        process.StandardInput.Close();
        await process.WaitForExitAsync().WaitAsync(TimeSpan.FromSeconds(30));
        return (process.ExitCode, await output + await errors);
    }

    [Fact]
    public async Task PopagentSpeaksBothGenerationsOfMcpAndTheCommandLine()
    {
        PluginTests.UsePaio();
        Text("季度预算");
        access.Start();
        Assert.Equal(1, (await Popagent("", "history_search")).Status); // nothing listens while the switch is off
        Open(AgentCapability.HistoryText, AgentCapability.Plugins);

        var session = await Popagent("""
            {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"tester"}}}
            {"jsonrpc":"2.0","method":"notifications/initialized"}
            {"jsonrpc":"2.0","id":2,"method":"tools/list"}
            {"jsonrpc":"2.0","id":3,"method":"server/discover","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28"}}}
            {"jsonrpc":"2.0","id":4,"method":"tools/list","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"1999-01-01"}}}
            {"jsonrpc":"2.0","id":"five","method":"tools/call","params":{"name":"history_search","arguments":{"query":null,"limit":5}}}
            {"jsonrpc":"2.0","id":6,"method":"resources/list"}
            nonsense

            """, "mcp");
        var replies = session.Output.Split('\n', StringSplitOptions.RemoveEmptyEntries).Select(l => JsonNode.Parse(l)!).ToDictionary(m => m["id"]?.ToString() ?? "");
        Assert.Equal(7, replies.Count); // a notification gets no answer
        Assert.Equal("2025-06-18", replies["1"]["result"]!["protocolVersion"]!.ToString());
        Assert.Equal(AgentTool.All.Count, replies["2"]["result"]!["tools"]!.AsArray().Count);
        Assert.Equal("2026-07-28", replies["3"]["result"]!["supportedVersions"]![0]!.ToString());
        Assert.Equal(-32022, (int)replies["4"]["error"]!["code"]!);
        Assert.Contains("季度预算", replies["five"]["result"]!["content"]![0]!["text"]!.ToString());
        Assert.Equal(-32601, (int)replies["6"]["error"]!["code"]!);
        Assert.Equal(-32700, (int)replies[""]["error"]!["code"]!);
        Assert.Equal("tester", access.Log[0].Client);

        var shell = await Popagent("", "history_search", "query=预算");
        Assert.Equal(0, shell.Status);
        Assert.Contains("季度预算", shell.Output);
        var typo = await Popagent("", "history_search", "qurey=预算");
        Assert.Equal(1, typo.Status);
        Assert.Contains("query", typo.Output);
        Assert.Equal(2, (await Popagent("", "history_search", "预算")).Status);
        Assert.Contains("plugin_test", (await Popagent("", "help")).Output);

        settings.Change(s => s.AgentAccessEnabled = false);
        Assert.Equal(1, (await Popagent("", "history_search")).Status);
        Assert.Null(access.HistoryAllowedUntil);
    }

    [Fact]
    public async Task PopagentTestsAPluginWithoutSavedKeys()
    {
        PluginTests.UsePaio();
        access.Start();
        settings.Change(s => s.AgentAccessEnabled = true);
        async Task<JsonNode> Test(string source, params string[] arguments)
        {
            var (status, output) = await Popagent(source, ["plugin_test", "source=-", .. arguments]);
            Assert.True(status == 0, output);
            return JsonNode.Parse(output)!;
        }
        const string script = "paio 1\nid: tested\nname: A\nask: text \"Name\"\noption.size: choice \"Size\" 1 | 2\noption.key: secret \"Key\"\noutput: replace\n--- javascript\nObjC.import('Foundation')\nconst of = name => $.NSProcessInfo.processInfo.environment.objectForKey('POP_' + name).js;\n`${of('TEXT')} ${of('ASK')} ${of('OPTION_SIZE')} [${of('OPTION_KEY')}] ${of('APP')}`";
        Secrets.Save("a-real-key", "plugin.tested.key");
        var ran = await Test(script, "text=你好", "ask=me", "options={\"size\": 2}");
        Assert.Equal("你好 me 2 [] Notepad", ran["output"]!.ToString());
        Assert.Contains("key", ran["notes"]![0]!.ToString());
        Assert.Equal("https://example.com/?q=a%20b", (await Test(Source("a"), "text=a b"))["output"]!.ToString());
        Assert.Equal("Explain hi", (await Test("paio 1\nname: A\n--- ai\nExplain {text}", "text=hi"))["prompt"]!.ToString());
        File.WriteAllText(Path.Combine(box.Home, "a.paio"), Source("a"));
        Assert.Contains("q=x", (await Popagent("", "plugin_test", "source=@" + Path.Combine(box.Home, "a.paio"), "text=x")).Output);

        var failing = await Popagent("paio 1\nname: A\n--- javascript\nthrow new Error('broken')", "plugin_test", "source=-", "text=x");
        Assert.True(failing.Status == 1 && failing.Output.Contains("broken"), failing.Output);
        var typo = await Popagent(script, "plugin_test", "source=-", "options={\"sise\": \"2\"}");
        Assert.True(typo.Status == 1 && typo.Output.Contains("sise"), typo.Output);
        Assert.Equal(1, (await Popagent(Source("a"), "plugin_test", "source=-", "image=" + Path.Combine(box.Home, "a.paio"))).Status);
        Assert.Equal(2, (await Popagent("", "plugin_test", "source=@/no/such/file")).Status);
    }

    // MARK: Files of other programs

    [Fact]
    public void TheRuleBlockKeepsTheUsersText()
    {
        const string mine = "# 我的规则\n\n- 用中文\n";
        string old = AgentRuleFile.Block("/old/popagent"), next = AgentRuleFile.Block("/new/popagent");
        var added = AgentRuleFile.Updating(mine, old);
        Assert.StartsWith(mine, added);
        var updated = AgentRuleFile.Updating(added + "\n尾部\n", next);
        Assert.DoesNotContain("/old/popagent", updated);
        Assert.Equal(2, updated.Split(AgentRuleFile.Begin).Length);
        Assert.Equal(updated, AgentRuleFile.Updating(updated, next));
        Assert.Equal(mine + "\n尾部\n", AgentRuleFile.Updating(updated, null));
        Assert.Equal(mine, AgentRuleFile.Updating(added, null));
        Assert.Throws<PopException>(() => AgentRuleFile.Updating($"a\n{AgentRuleFile.Begin}\nb", next));
        Assert.Throws<PopException>(() => AgentRuleFile.Updating($"a\n{AgentRuleFile.End}\nb", null));
        // A file of Windows keeps its line endings, all of them.
        var windows = AgentRuleFile.Updating(mine.ReplaceLineEndings("\r\n"), old);
        Assert.DoesNotContain('\n', windows.Replace("\r\n", ""));
        Assert.Equal(mine.ReplaceLineEndings("\r\n"), AgentRuleFile.Updating(windows, null));
    }

    [Fact]
    public void OnlyTextIsChangedAndTheMarkOfTheFileStays()
    {
        var path = Path.Combine(box.Home, "AGENTS.md");
        File.WriteAllBytes(path, [0xEF, 0xBB, 0xBF, .. "旧\n"u8]);
        AgentRuleFile.Write(AgentRuleFile.Block("/x"), path);
        Assert.Equal([0xEF, 0xBB, 0xBF, .. "旧\n\n<!-- popallinone:begin -->"u8], File.ReadAllBytes(path)[..34]);
        byte[] other = [0xBE, 0xC9, 0x0A]; // GBK
        File.WriteAllBytes(path, other);
        Assert.Throws<PopException>(() => AgentRuleFile.Write(AgentRuleFile.Block("/x"), path));
        Assert.Equal(other, File.ReadAllBytes(path));
    }

    [Fact]
    public void TheSkillIsSharedCopiedForClaudeAndRemovedWithoutTouchingOthers()
    {
        string home = box.Home, shared = Path.Combine(home, ".agents", "skills", "popallinone", "SKILL.md"), claude = Path.Combine(home, ".claude", "skills", "popallinone", "SKILL.md");
        string first = Path.Combine(home, "popagent.exe"), second = Path.Combine(home, "with blank", "popagent.exe");
        Directory.CreateDirectory(Path.GetDirectoryName(second)!);
        Assert.Throws<PopException>(new AgentSetup(home, first).Install);
        File.WriteAllText(first, "");
        File.WriteAllText(second, "");
        AgentSetup setup = new(home, first), moved = new(home, second);
        setup.Install();
        Assert.True(setup.IsInstalled);
        Assert.False(Directory.Exists(Path.Combine(home, ".claude"))); // no Claude Code here, so no folder for it

        // Agents drop a skill whose first lines break the format.
        foreach (var language in new[] { AppLanguage.English, AppLanguage.SimplifiedChinese })
            Check.In(language, () =>
            {
                var lines = setup.Skill.ReplaceLineEndings("\n").Split('\n');
                Assert.Equal(("---", "name: popallinone", "---"), (lines[0], lines[1], lines[3]));
                var description = lines[2]["description: ".Length..];
                Assert.True(description.Length <= 1024 && !description.Contains(": ") && !description.Contains(" #"));
                Assert.DoesNotContain("Mac", setup.Skill);
                Assert.DoesNotContain('\\', setup.Skill.Replace(home, home.Replace('\\', '/')));
            });

        Directory.CreateDirectory(Path.Combine(home, ".claude"));
        moved.RefreshIfInstalled();
        Assert.Contains("with blank/popagent.exe\" history_search", File.ReadAllText(claude));
        Assert.Contains("with blank/popagent.exe\" history_search", File.ReadAllText(shared));
        setup.Remove();
        Assert.False(setup.IsInstalled || Directory.Exists(Path.GetDirectoryName(shared)) || Directory.Exists(Path.GetDirectoryName(claude)));
        setup.RefreshIfInstalled();
        Assert.False(setup.IsInstalled); // a start must not bring back a removed skill

        Directory.CreateDirectory(Path.GetDirectoryName(shared)!);
        File.WriteAllText(shared, "别人的");
        Assert.Throws<PopException>(setup.Install);
        setup.Remove();
        Assert.Equal("别人的", File.ReadAllText(shared));
        Assert.Equal(first, JsonNode.Parse(setup.McpConfig)!["mcpServers"]!["popallinone"]!["command"]!.ToString());
    }
}
