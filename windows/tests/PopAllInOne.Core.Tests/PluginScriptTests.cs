using static PopAllInOne.Tests.PluginTests;

namespace PopAllInOne.Tests;

public class PluginScriptTests
{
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
}
