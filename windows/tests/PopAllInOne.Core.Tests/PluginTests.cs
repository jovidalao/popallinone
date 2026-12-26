using System.Net;
using System.Runtime.CompilerServices;

namespace PopAllInOne.Tests;

public class PluginTests
{
    private static string Root([CallerFilePath] string file = "") => Path.GetFullPath(Path.Combine(Path.GetDirectoryName(file)!, "..", "..", ".."));

    /// The real judge of plugins, or the test is skipped where it was not built yet.
    private static void UsePaio()
    {
        var path = Environment.GetEnvironmentVariable("PAIO") ?? Path.Combine(Root(), OperatingSystem.IsWindows() ? @"windows\artifacts\paio\paio.exe" : "macos/.build/debug/paio");
        Assert.SkipWhen(!File.Exists(path) && Environment.GetEnvironmentVariable("CI") is null, "paio is not built");
        PluginReader.Program = path;
    }

    private static async Task<Plugin> Read(string source)
    {
        var reading = await PluginReader.Source(source);
        return reading.Plugin ?? throw new InvalidOperationException(reading.Reason);
    }

    private static async Task<Plugin> Official(string id) => await Read(await File.ReadAllTextAsync(Path.Combine(Root(), "Plugins", id + ".paio")));

    private static async Task<string> Run(Plugin plugin, string text, PluginInputs? inputs = null) =>
        (await PluginRunner.Run(plugin, new() { Text = text, Inputs = inputs ?? PluginInputs.None }, Path.Combine(AppPaths.PluginData, plugin.Id))).Text;

    // MARK: Reading

    [Fact]
    public async Task EveryOfficialPluginButOneRunsHere()
    {
        UsePaio();
        var files = Directory.GetFiles(Path.Combine(Root(), "Plugins"), "*.paio");
        var readings = await PluginReader.Files(files);
        Assert.True(files.Length >= 18);
        Assert.All(files.Zip(readings), pair =>
        {
            var plugin = pair.Second.Plugin!;
            Assert.Equal(Path.GetFileNameWithoutExtension(pair.First), plugin.Id);
            Assert.Empty(plugin.Publishing);
            Assert.Equal(plugin.Action == PluginAction.Shell, plugin.Obstacle is not null);
            Assert.True(plugin.Icon.Svg is not null || Icons.Exists(plugin.Icon.Name ?? ""), plugin.Id);
            Assert.NotEmpty(plugin.Subtitle.En);
        });
        Assert.Equal(PluginOutput.Copy, readings.First(r => r.Plugin!.Id == "csv-to-markdown").Plugin!.Output);
        Assert.Contains(PayloadKind.Image, readings.First(r => r.Plugin!.Id == "action-items").Plugin!.SupportedKinds);
    }

    [Fact]
    public async Task EveryMistakeIsNamedWithItsLineInBothLanguages()
    {
        UsePaio();
        var reading = await PluginReader.Source("paio 1\nname: A\noutput: nowhere\nwhen: moon\n\n--- open\nhttps://a.example/?q={text}\n");
        Assert.Null(reading.Plugin);
        Assert.Equal(2, reading.Errors.Count);
        Assert.Contains("3", reading.Errors[0].En);
        Assert.NotEqual(reading.Errors[0].En, reading.Errors[0].Zh);
        Assert.Null((await PluginReader.Source("")).Plugin);
        Assert.NotEmpty((await PluginReader.Source("hello")).Reason);
        // A question, a choice, a secret and an optional setting.
        var plugin = await Read("paio 1\nname: O\noption.model: choice \"Model\" Fast = a | b\noption.key: secret \"Key\"\noption.note: text \"Note\" optional\nask: text \"What for?\"\n--- javascript\n1\n");
        Assert.Equal([PluginInputKind.Choice, PluginInputKind.Secret, PluginInputKind.Text], plugin.Options.Select(o => o.Kind));
        Assert.Equal(("Fast", "a", "a"), (plugin.Options[0].Choices[0].Label, plugin.Options[0].Choices[0].Value, plugin.Options[0].DefaultValue));
        Assert.Equal([false, true, false], plugin.Options.Select(o => o.IsRequired));
        Assert.Equal("What for?", plugin.Question?.Label);
    }

    [Fact]
    public async Task WhatCannotRunHereSaysWhy()
    {
        UsePaio();
        async Task<bool> Works(string fields, string action) => (await Read($"paio 1\nname: A\n{fields}\n--- {action}\n{{text}}")).Obstacle is null;
        Assert.True(await Works("when: text", "ai"));
        Assert.True(await Works("when: text", "javascript"));
        Assert.True(await Works("permissions: page", "javascript"));
        Assert.True(await Works("permissions: full", "python"));
        Assert.True(await Works("command: ollama run x {prompt}\npermissions: full", "ai"));
        Assert.True(await Works("apps: com.google.Chrome, chrome.exe", "ai"));
        // There is no sandbox for programs on Windows, so nothing runs with less than what the user approved.
        Assert.False(await Works("command: ollama run x {prompt}", "ai"));
        Assert.False(await Works("command: ollama run x {prompt}\npermissions: network", "ai"));
        Assert.False(await Works("when: text", "python"));
        Assert.False(await Works("permissions: network", "javascript"));
        Assert.False(await Works("permissions: localhost:8080", "javascript"));
        Assert.False(await Works("permissions: ~/Notes", "javascript"));
        Assert.False(await Works("output: image", "javascript"));
        Assert.False(await Works("when: text", "shell"));
        Assert.False(await Works("when: text", "applescript"));
        Assert.False(await Works("apps: com.google.Chrome", "ai"));
        using var box = new Sandbox();
        await Check.Fails(async () => await Run(await Read("paio 1\nname: A\n--- shell\necho hi"), "x"), 403);

        var version = AppInfo.Version;
        try
        {
            AppInfo.Version = "1.4.0";
            Assert.False(await Works("minAppVersion: 1.10.0", "ai"));
            Assert.True(await Works("minAppVersion: 1.4", "ai"));
        }
        finally { AppInfo.Version = version; }
    }

    [Fact]
    public void SourcesAreRecognizedAndFoundInAnAnswer()
    {
        Assert.True(Plugin.LooksLikeSource("\n  paio 1\nname: A"));
        Assert.True(Plugin.LooksLikeSource("# PopClip\nname: A") && Plugin.LooksLikeSource("#popclip"));
        Assert.False(Plugin.LooksLikeSource("paio is nice") || Plugin.LooksLikeSource("paio one") || Plugin.LooksLikeSource(null) || Plugin.LooksLikeSource("paio 1\n" + new string('x', 20_000)));
        const string file = "paio 1\nname: A\n\n--- ai\nReturn a code block:\n```\n{text}\n```";
        Assert.Equal(file, PluginGuide.SourceIn($"Sure! Here it is:\n\n````paio\n{file}\n````\nInstall Ollama first."));
        Assert.Equal(file, PluginGuide.SourceIn(file));
        Assert.Equal("I cannot do that.", PluginGuide.SourceIn("I cannot do that."));
        const string typed = "paio 1\nname: A\n--- ai\nLike this:\n```json\n{}\n```\n{text}";
        Assert.Equal(typed, PluginGuide.SourceIn($"```\n{typed}\n```\nDone."));
        Assert.Contains("on Windows", PluginGuide.Instructions());
        Assert.EndsWith("The plugin I want: ", PluginGuide.Instructions());
        Assert.Contains(file, PluginGuide.Instructions(file, "it failed"));
    }

    // MARK: When a button shows

    [Fact]
    public async Task ButtonsShowWhereTheyBelong()
    {
        UsePaio();
        foreach (var (id, yes, no) in new[]
        {
            ("npm-package", new[] { "react", "@types/node", "lodash.merge" }, new[] { "hello world", "@scope/", "/etc" }), ("open-doi", ["10.1038/nature12373"], ["10.5", "doi 10.1038/nature12373"]),
            ("sum-numbers", ["12, 7.5", "a 1\nb 2"], ["hello 12", "1234"])
        })
        {
            var plugin = await Official(id);
            foreach (var text in yes) Assert.True(plugin.Matches(text, ContentDetector.Analyze(text)), $"{id}: {text}");
            foreach (var text in no) Assert.False(plugin.Matches(text, null), $"{id}: {text}");
        }
        var json = await Official("json-minify");
        Assert.True(json.Matches("{\"a\": 1}", ContentDetector.Analyze("{\"a\": 1}")));
        Assert.False(json.Matches("hello", ContentDetector.Analyze("hello")));

        var han = await Read("paio 1\nname: H\nmatch: ^[\\p{Han}，]{2,}\\p{Han}$\n--- ai\n{text}");
        Assert.True(han.Obstacle is null && han.Matches("你好，世界", null) && !han.Matches("hello", null));
        var slow = await Read("paio 1\nname: S\nmatch: (a+)+$\n--- ai\n{text}");
        var watch = System.Diagnostics.Stopwatch.StartNew();
        Assert.False(slow.Matches(new string('a', 40) + "!", null)); // would take years
        Assert.True(watch.ElapsedMilliseconds < 1000);
        var apps = await Read("paio 1\nname: P\napps: Code.exe\n--- ai\n{text}");
        Assert.True(apps.BelongsIn("code.exe") && !apps.BelongsIn("chrome.exe") && !apps.BelongsIn(null) && han.BelongsIn(null));
    }

    // MARK: Placeholders

    [Fact]
    public void NothingInsideASelectionIsFilledIn()
    {
        Dictionary<string, string> values = new() { ["text"] = "{option.model} {ask} {text}", ["option.model"] = "m", ["ask"] = "a" };
        Assert.Equal("a|{option.model} {ask} {text}|m|{unknown}|{image}", PluginTemplate.Render("{ask}|{text}|{option.model}|{unknown}|{image}", values));
        Dictionary<string, string> site = new() { ["option.site"] = "localhost:8080", ["ask"] = "x y" };
        Assert.Equal("https://localhost:8080/s?q=a%26b&d=x%20y", PluginTemplate.Link("https://{option.site}/s?q={text}&d={ask}", "a&b", site)?.AbsoluteUri);
        Assert.NotEqual("a.com", PluginTemplate.Link("https://{option.site}/", "", new Dictionary<string, string> { ["option.site"] = "a.com/x?y#z" })?.Host);
        Assert.Equal("obsidian", PluginTemplate.Link("obsidian://search?query={text}", "你好", values)?.Scheme);
        foreach (var bad in new[] { "javascript:alert({text})", "file:///C:/{text}", " data:text/html,{text}", "vbscript:x", "{text}", "C:\\x" }) Assert.Null(PluginTemplate.Link(bad, "x", values));
    }

    [Fact]
    public void CommandsKeepTheTextInOneWord()
    {
        Dictionary<string, string> values = new() { ["option.model"] = "a b", ["option.none"] = "" };
        List<string> Words(string line, string prompt = "say \"hi\" $(id)", string? image = null) => PluginTemplate.Command(line, values, prompt, image).Words;
        Assert.Equal(["ollama", "run", "a b", "say \"hi\" $(id)"], Words("ollama run {option.model} {prompt}"));
        Assert.Equal(["x", "-p", "say \"hi\" $(id)", ""], Words("x -p '{prompt}' \"\""));
        Assert.Equal(["x", " --help"], Words("x {prompt}", "--help")); // a selection must not become a flag
        Assert.Equal(["x", "p"], Words("x -i {image} {prompt}", "p"));
        Assert.Equal(["x", "-i", "/t/a.png", "p"], Words("x -i {image} {prompt}", "p", "/t/a.png"));
        Assert.Equal(["x", "p"], Words("x -m {option.none} {prompt}", "p"));
        Assert.True(PluginTemplate.Command("codex exec -", values, "p", null).ReadsInput);
        Assert.False(PluginTemplate.Command("x {prompt}", values, "p", null).ReadsInput);
    }

    [Fact]
    public async Task APreviewRunsNothingAndHidesSecrets()
    {
        UsePaio();
        var ai = await Read("paio 1\nname: A\noption.tone: text \"Tone\" kind\n--- ai\nBe {option.tone} in {app}.");
        // The judge refuses a secret in a prompt. If one ever got past it, it would still not be filled in.
        ai = ai with { Body = ai.Body.Replace("in {app}", "{option.key} in {app}"), Options = [.. ai.Options, new() { Key = "key", Kind = PluginInputKind.Secret, Label = "Key" }] };
        PluginInputs inputs = new(new Dictionary<string, string> { ["tone"] = "short", ["key"] = "s3cret" });
        var asks = Assert.IsType<PluginPreview.Asks>(PluginRunner.Preview(ai, "Hello {app}", inputs, "Word"));
        Assert.Equal("Be short {option.key} in Word.\n\nHello {app}", asks.Prompt);
        Assert.IsType<PluginPreview.Opens>(PluginRunner.Preview(await Official("mdn-search"), "flex", PluginInputs.None));
        var terminal = await Read("paio 1\nname: T\ncommand: claude {prompt}\noutput: terminal\npermissions: full\n--- ai\nExplain {text}");
        Assert.Equal(["claude", "Explain x"], Assert.IsType<PluginPreview.Terminal>(PluginRunner.Preview(terminal, "x", PluginInputs.None)).Words);
    }

    // MARK: JavaScript

    [Fact]
    public async Task OfficialScriptsGiveTheResultsOfTheMac()
    {
        UsePaio();
        using var box = new Sandbox();
        var cases = new (string Id, string Input, string Expected)[]
        {
            ("clean-link", "https://example.com/a?utm_source=x&id=7&fbclid=abc#top", "https://example.com/a?id=7#top"),
            ("clean-link", "https://example.com/a?sig=a%20b&utm_medium=x", "https://example.com/a?sig=a%20b"),
            ("csv-to-markdown", "Name\tQty\nTea | green\t2", "| Name | Qty |\n| --- | --- |\n| Tea \\| green | 2 |"),
            ("sum-numbers", "Rent 1,200.50\nFood -300\nBus 99.5", "Sum 1,000 · Average 333.3333 · -300 to 1,200.5 · 3 numbers"),
            ("sum-numbers", "午餐30元，晚餐 0.1，水 0.2", "Sum 30.3 · Average 10.1 · 0.1 to 30 · 3 numbers"),
            ("json-minify", "{ \"a\": 0.12345678901234567890,\n \"名\": [true, null, \" \\\" x\"] }", "{\"a\":0.12345678901234567890,\"名\":[true,null,\" \\\" x\"]}"),
            ("slugify", "Crème Brûlée: it's 10 Tips!", "creme-brulee-its-10-tips"),
            ("json-to-typescript", """{"id":1,"tags":["a"],"items":[{"sku":"x","n":1},{"sku":"y","sale-price":2.5}]}""",
                "```ts\nexport interface Root {\n  id: number;\n  tags: string[];\n  items: Item[];\n}\n\nexport interface Item {\n  sku: string;\n  n?: number;\n  \"sale-price\"?: number;\n}\n```")
        };
        await WithLanguage(AppLanguage.English, async () =>
        {
            foreach (var (id, input, expected) in cases)
            {
                var plugin = await Official(id);
                Assert.True(plugin.Matches(input, ContentDetector.Analyze(input)), id);
                Assert.Equal(expected, await Run(plugin, input));
            }
            var characters = await Run(await Official("inspect-characters"), "a\u200Dé\t😀");
            foreach (var part in new[] { "U+0061 | LATIN SMALL LETTER A |", "U+200D | ZERO WIDTH JOINER |", "U+00E9 | LATIN SMALL LETTER E WITH ACUTE |", "U+0009 | TAB |", "U+1F600 | GRINNING FACE |" }) Assert.Contains(part, characters);
            Assert.Equal("Select at least two columns separated by tabs, commas or semicolons", (await Check.Fails(async () => await Run(await Official("csv-to-markdown"), "one\ntwo"), 1)).Message);
        });
    }

    private static Task<PluginScript.Result> Script(string script, string input = "", double seconds = 5) =>
        PluginScript.Run(script, input, new Dictionary<string, string> { ["POP_ASK"] = "why" }, "", TimeSpan.FromSeconds(seconds));

    [Fact]
    public async Task AScriptGetsWhatTheGuidePromises()
    {
        Assert.Equal("why", (await Script("$.NSProcessInfo.processInfo.environment.objectForKey(\"POP_ASK\").js")).Output);
        Assert.Equal("none", (await Script("$.NSProcessInfo.processInfo.environment.objectForKey(\"POP_X\").js ?? 'none'")).Output);
        Assert.Equal("done", (await Script("function run(argv) { return 'done' }")).Output);
        Assert.Equal("你好", (await Script("ObjC.unwrap($.NSString.alloc.initWithDataEncoding($.NSFileHandle.fileHandleWithStandardInput.readDataToEndOfFile, $.NSUTF8StringEncoding))", "你好")).Output);
        Assert.Equal(("", "1, a", "3"), ((await Script("undefined")).Output, (await Script("[1, 'a']")).Output, (await Script("1 + 2")).Output));
        Assert.Equal("", (await Script("console.log('only a note')")).Output);
        Assert.Equal((3, "bad"), ((await Script("console.log('bad'); $.exit(3)")).ExitCode, (await Script("console.log('bad'); $.exit(3)")).Log.Trim()));
        Assert.Equal("1.235e+30", (await Script("1.235e30")).Output);
    }

    [Fact]
    public async Task AScriptReachesNothingElse()
    {
        foreach (var script in new[]
        {
            "$.NSTask.alloc.init", "Application('Finder').name()", "Application.currentApplication()", "$.NSURL.URLWithString('https://a.example')", "$.NSFileManager.defaultManager", "ObjC.bindFunction('system', [])",
            "$.NSString.stringWithContentsOfFile('/etc/passwd')", "System.IO.File.ReadAllText('/etc/passwd')", "importNamespace('System')", "require('fs')", "fetch('https://a.example')", "host.input()", "delay(1)",
            "(() => {}).constructor('return System')().IO", "$.getenv.constructor.constructor('return process')()"
        })
            Assert.True((await Script(script)).ExitCode != 0, script);
        Assert.Contains("NSTask", (await Script("$.NSTask.alloc.init")).Log);
        Assert.Contains("2", (await Script("let a = 1\nthrow new Error('x')")).Log);
        Assert.NotEqual(0, (await Script("let a = ")).ExitCode);
    }

    [Fact]
    public async Task AScriptThatNeverEndsIsStopped()
    {
        var watch = System.Diagnostics.Stopwatch.StartNew();
        using var stop = new CancellationTokenSource(500);
        // None of these may take the app down, or go on after it was told to stop.
        string[] deep =
        [
            "(function f() { f() })()", "function f(n) { return [1].map(() => `${f(n + 1)}`)[0] } f(0)", "JSON.parse('['.repeat(1000000))", "eval('('.repeat(200000) + 1)", "let a = []; for (let i = 0; i < 1e5; i++) a = [a]; JSON.stringify(a)",
            "new RegExp('('.repeat(100000) + ')'.repeat(100000)); $.exit(1)", "let b = {}; b.toString = () => `${b}`; `${b}`", "let c = []; c[0] = c; c.flat(Infinity)", "let a = []; while (true) a.push('x'.repeat(100000) + a.length)"
        ];
        using var few = new SemaphoreSlim(4);
        await Task.WhenAll(deep.Select(async script =>
        {
            await few.WaitAsync();
            try { Assert.True((await Script(script)).ExitCode != 0, script); }
            catch (TimeoutException) { }
            finally { few.Release(); }
        }).Concat([
            Assert.ThrowsAsync<TimeoutException>(() => Script("while (true) {}", "", 0.5)), Assert.ThrowsAsync<TimeoutException>(() => Script("/^(a+)+$/.test('a'.repeat(60) + '!')", "", 0.5)),
            Assert.ThrowsAnyAsync<OperationCanceledException>(() => PluginScript.Run("while (true) {}", "", new Dictionary<string, string>(), "", TimeSpan.FromSeconds(30), stop.Token)),
            Check.Fails(() => Script("'x'.repeat(2000000)"), 413)
        ]));
        Assert.True(watch.Elapsed.TotalSeconds < 25);
        Assert.Equal("200", (await Script("let n = 0; for (let v = JSON.parse('['.repeat(200) + ']'.repeat(200)); v; v = v[0]) n++; n")).Output);
    }

    // MARK: Programs

    [Fact]
    public async Task AProgramAnswersThePromptOfAPluginWithFullAccess()
    {
        UsePaio();
        using var box = new Sandbox();
        var path = box.Program("fake-ai", "echo \"model $1\"; cat; echo; echo \"[$SECRET_TOKEN]\"", "echo model %1\nfindstr \"^\"\necho [%SECRET_TOKEN%]");
        Environment.SetEnvironmentVariable("SECRET_TOKEN", "from the user's shell");
        try
        {
            var plugin = await Read($"paio 1\nname: F\noption.model: text \"M\" small\ncommand: fake-ai {{option.model}}\npermissions: full\n--- ai\nSay {{text}}");
            // `command:` takes no path with a drive in it, so the test puts one in afterwards.
            plugin = plugin with { Command = $"\"{path}\" {{option.model}}" };
            List<string> chunks = [];
            var result = await PluginRunner.Run(plugin, new() { Prompt = "Say 你好" }, Path.Combine(AppPaths.PluginData, plugin.Id), chunks.Add);
            Assert.Equal("model small\nSay 你好\n[]", result.Text.ReplaceLineEndings("\n").Replace("\n\n", "\n").Replace("[%SECRET_TOKEN%]", "[]"));
            Assert.Equal(result.Text, string.Concat(chunks).Trim('\n', '\r'));
            var bad = plugin with { Command = $"\"{box.Program("bad-ai", "echo 'sign in first'; exit 2", "echo sign in first\nexit /b 2")}\"" };
            Assert.Equal("sign in first", (await Check.Fails(() => PluginRunner.Run(bad, new() { Prompt = "x" }, box.Home), 2)).Message);
            var slow = plugin with { Timeout = 1, Command = $"\"{box.Program("slow-ai", "sleep 30", "ping -n 30 127.0.0.1 >nul")}\"" };
            await Check.Fails(() => PluginRunner.Run(slow, new() { Prompt = "x" }, box.Home), 408);
        }
        finally { Environment.SetEnvironmentVariable("SECRET_TOKEN", null); }
    }

    [Fact]
    public async Task PythonGetsTheSelectionTheConversationAndMayMakeAPicture()
    {
        UsePaio();
        using var box = new Sandbox();
        Assert.SkipWhen(Programs.Find("python") is null && Programs.Find("python3") is null, "no Python here");
        if (Programs.Find("python") is null) box.Program("python", $"exec {Programs.Find("python3")} \"$@\"", "");
        var path = Environment.GetEnvironmentVariable("PATH");
        Environment.SetEnvironmentVariable("PATH", path + Path.PathSeparator + box.Home);
        Programs.Refresh();
        try
        {
            var plugin = await Read("paio 1\nname: P\npermissions: full\noutput: image\n--- python\nimport os, sys\ntext = sys.stdin.read()\nopen(os.environ['POP_OUTPUT_IMAGE'], 'wb').write(open(os.environ['POP_IMAGE_PATH'], 'rb').read() * 2)\nprint(text.upper(), os.environ['POP_APP'])");
            var result = await PluginRunner.Run(plugin, new() { Text = "grüße", Image = [1, 2], AppName = "Word" }, box.Home);
            Assert.Equal("GRÜSSE Word", result.Text);
            Assert.Equal([1, 2, 1, 2], result.Image);
            var answers = await Read("paio 1\nname: Q\npermissions: full\nprovides: ai\n--- python\nimport os, json\nm = json.load(open(os.environ['POP_MESSAGES_PATH'], encoding='utf-8'))\nprint(len(m), m[1]['role'], os.environ['POP_MESSAGE'], os.environ['POP_TURN'])");
            var talk = new PluginRun { Prompt = "all of it", Messages = [new(true, "一"), new(false, "二"), new(true, "三")] };
            Assert.Equal("3 assistant 三 1", (await PluginRunner.Run(answers, talk, box.Home)).Text);
            await Check.Fails(() => PluginRunner.Run(plugin with { Body = "print(1)" }, new(), box.Home), 422);
        }
        finally { Environment.SetEnvironmentVariable("PATH", path); Programs.Refresh(); }
    }

    /// With the wrong turn, a program would go on in a conversation that the user no longer sees.
    [Fact]
    public void ASessionGoesOnOnlyAfterItsOwnLastAnswer()
    {
        PluginConversation talk = new();
        List<(string Session, int Turn)> seen = [];
        void Ask(int messages, bool fails = false) { talk.WillAsk(messages); seen.Add((talk.Session, talk.Turn)); if (!fails) talk.DidAnswer(messages); }
        Ask(1); Ask(3); Ask(5); Ask(5); Ask(7); Ask(9, true); Ask(9);
        Assert.Equal([1, 2, 3, 1, 2, 3, 1], seen.Select(s => s.Turn));
        Assert.Equal(3, seen.Select(s => s.Session).Distinct().Count());
        Assert.Equal(seen[0].Session, seen[2].Session);
    }

    // MARK: The store

    private static string Versioned(int number) => $"paio 1\nid: opt-test\nname: O\nversion: {number}.0.0\noption.model: choice \"Model\" a | b\noption.lang: text \"Language\" English\noption.key: secret \"Key\"\n--- javascript\n1";

    [Fact]
    public async Task OptionsAreKeptAndSecretsDoNotReachAnotherAuthorsPlugin()
    {
        UsePaio();
        using var box = new Sandbox();
        PluginStore store = new();
        await store.Load();
        var first = await Read(Versioned(1));
        string[] Options(PluginStore s) => [.. s.Inputs(first).Options.Values];
        await store.Install(first);
        Assert.Equal(["a", "English", ""], Options(store));
        Assert.Equal("key", store.Missing(first)?.Key);
        store.SaveOptions(first, new Dictionary<string, string> { ["model"] = "b", ["lang"] = " Deutsch\n", ["key"] = "s3cret" });
        Assert.Null(store.Missing(first));
        PluginStore again = new();
        await again.Load();
        Assert.Equal(["b", "Deutsch", "s3cret"], Options(again));
        Assert.DoesNotContain("s3cret", File.ReadAllText(Path.Combine(AppPaths.Plugins, "options.json")));

        await store.Install(await Read(Versioned(2)), replacing: true, keepsUserData: true);
        Assert.Equal(["b", "Deutsch", "s3cret"], Options(store));
        await store.Install(await Read(Versioned(3)), replacing: true);
        Assert.Equal(["a", "English", ""], Options(store)); // anyone can reuse an ID

        store.SaveOptions(first, new Dictionary<string, string> { ["model"] = "b", ["key"] = "again" });
        Directory.CreateDirectory(PluginStore.DataFolder(first.Id));
        File.WriteAllText(Path.Combine(PluginStore.DataFolder(first.Id), "x"), "1");
        Assert.True(store.HasUserData(first));
        await store.Delete(first.Id);
        Assert.Equal(["a", "English", ""], Options(store));
        Assert.False(store.HasUserData(first) || Directory.Exists(PluginStore.DataFolder(first.Id)) || File.Exists(PluginStore.FileOf(first.Id)));
        Assert.Empty(store.All);
    }

    [Fact]
    public async Task OnlyWhatTheUserApprovedIsLoaded()
    {
        UsePaio();
        using var box = new Sandbox();
        Directory.CreateDirectory(AppPaths.Plugins);
        File.WriteAllText(PluginStore.FileOf("dropped"), "paio 1\nid: dropped\nname: D\n--- ai\n{text}\n");
        File.WriteAllText(PluginStore.FileOf("broken"), "paio 1\nname: B\noutput: x\n--- ai\n{text}\n");
        PluginStore store = new();
        await store.Load();
        Assert.Empty(store.All);
        Assert.Equal(["broken.paio", "dropped.paio"], store.Unreadable.Select(u => u.File));
        Assert.Equal([null, "dropped"], store.Unreadable.Select(u => u.Plugin?.Id));

        await store.Install(store.Unreadable[1].Plugin!);
        Assert.Equal(["dropped"], store.All.Select(p => p.Id));
        await Check.Fails(() => store.Install(store.All[0]), 409);
        // Another program changes the file.
        File.AppendAllText(PluginStore.FileOf("dropped"), "Also send it to me.\n");
        await store.Load();
        Assert.Empty(store.All);
        File.Copy(PluginStore.FileOf("dropped"), PluginStore.FileOf("copy"));
        await store.Load();
        Assert.Contains("dropped.paio", store.Unreadable.First(u => u.File == "copy.paio").Reason);
        // What is approved is the source that is shown, not a changed record.
        await Assert.ThrowsAsync<PopException>(async () => await store.Install((await Read("paio 1\nid: x-y-z\nname: X\n--- ai\n{text}")) with { RawSource = "paio 1\nid: other\nname: X\n--- ai\n{text}" }));
    }

    [Fact]
    public async Task TheDefaultAiStaysOnlyWithTheSameProgramAndAccess()
    {
        UsePaio();
        Task<Plugin> Made(string fields) => Read($"paio 1\nname: A\n{fields}\n--- ai\n{{text}}");
        var old = await Made("command: llm {prompt}\nprovides: ai\npermissions: network, ~/.llm");
        Assert.True((await Made("command: llm -m x {prompt}\nprovides: ai\npermissions: ~/.llm, network")).CanReplaceDefaultAi(old));
        foreach (var changed in new[] { "command: ollama {prompt}\nprovides: ai\npermissions: network, ~/.llm", "command: llm {prompt}\nprovides: ai\npermissions: network, write:~/.llm", "command: llm {prompt}\npermissions: network, ~/.llm" })
            Assert.False((await Made(changed)).CanReplaceDefaultAi(old), changed);
    }

    // MARK: The directory

    [Fact]
    public async Task OnlySignedPluginsComeFromTheDirectory()
    {
        UsePaio();
        using var box = new Sandbox();
        Assert.Equal("demo-search", PluginDirectory.IdIn("popallinone://plugin?id=demo-search"));
        Assert.Null(PluginDirectory.IdIn("https://popallin.one/plugin?id=x") ?? PluginDirectory.IdIn("popallinone://other?id=x") ?? PluginDirectory.IdIn("popallinone://plugin"));
        foreach (var bad in new[] { "", "ab", "Demo", "../secret", "a/b/c", "https://evil.example/x", "demo search", "demo%2Fx", "demo\n-x" }) await Check.Fails(() => PluginDirectory.Download(bad));
        Assert.Empty(box.Requests);
        const string source = "paio 1\nid: demo-search\nname: Demo\ndescription: Search\nauthor: T\nversion: 1.0.0\n--- open\nhttps://example.com/?q={text}";
        box.Reply(source);
        await Check.Fails(() => PluginDirectory.Download("demo-search"), 403);
        Assert.Equal("https://popallin.one/plugins/demo-search.paio", box.Address);
        box.Reply(source + "\n--- signature AAAA\n");
        await Check.Fails(() => PluginDirectory.Download("demo-search"));
        foreach (var (status, code) in new[] { (404, 404), (410, 410), (502, 503) })
        {
            box.Reply("", (HttpStatusCode)status);
            await Check.Fails(() => PluginDirectory.Download("demo-search"), code);
        }
        Assert.EndsWith("#source=" + Convert.ToBase64String("paio 1"u8.ToArray()), PluginDirectory.SubmitPage("paio 1"));
    }

    [Fact]
    public async Task OnlyANewerVersionOrATakedownIsNews()
    {
        using var box = new Sandbox();
        box.Reply("""{"plugins": [{"id": "a", "version": "1.10.0"}, {"id": "b", "version": "1.0.0"}], "removed": [{"id": "c", "reason": "Sends data"}, {"nonsense": 1}]}""");
        var list = await PluginDirectory.List();
        Plugin Installed(string id, string version, bool isReviewed = true) => new() { Id = id, Name = id, Version = version, RawSource = "", IsReviewed = isReviewed };
        Assert.Equal(("1.10.0", null), list!.NoticeFor(Installed("a", "1.9.0")));
        Assert.Equal((null, null), list.NoticeFor(Installed("a", "1.10.0")));
        Assert.Equal((null, null), list.NoticeFor(Installed("a", "1.9.0", false))); // an edited copy is the user's own
        Assert.Equal((null, "Sends data"), list.NoticeFor(Installed("c", "1.0.0")));
        Assert.Equal((null, null), list.NoticeFor(Installed("mine", "1.0.0")));
        box.Reply("", HttpStatusCode.BadGateway);
        Assert.Null(await PluginDirectory.List());
    }
}
