namespace PopAllInOne.Tests;

/// The real models on pages with known text (drawn by CoreText on a Mac).
public sealed class TextEngineTests : IDisposable
{
    private readonly TextScanner reader = new();
    public void Dispose() => reader.Dispose();

    private static Pixels Page(string name)
    {
        TestPng.Use();
        return TestPng.ReadFile(Path.Combine(PluginTests.Root(), "windows", "tests", "PopAllInOne.Core.Tests", "Pages", name + ".png"));
    }

    private static readonly string[] English = ["Good tools disappear while you work, and you only notice them", "when something goes wrong. A highlighter should mark the words", "you meant, not every letter that happened to sit under the pen,", "because nobody draws a perfectly straight line with a mouse."];
    private static readonly string[] Chinese = ["今天天气很好，我们一起去公园看樱花，顺便买一些水果回家。", "他说这个项目现在完成了大部分工作，剩下的只是测试和发布。", "如果你在屏幕上划一条线，软件应该明白你想要的是哪几个字。", "很多人用鼠标画线的时候手会抖，所以不能要求每一笔都很直。"];
    private static readonly string[] Mixed = ["Open https://github.com/apple/swift-collections for source", "下载 Swift 6.2 之后运行 build.sh，再打开 Xcode 看看。", "price is $1,299.00 (incl. GST), well-known don't"];

    [Fact]
    public async Task SmallTextOnAnyScreenIsReadWithoutAMistake()
    {
        foreach (var name in new[] { "small@1", "small@2" }) Assert.Equal([.. English, .. Chinese, .. Mixed], (await reader.Read(Page(name))).Select(l => l.Text));
        Assert.Equal([.. Chinese, .. Mixed], (await reader.Read(Page("dark@1"))).Select(l => l.Text));
        Assert.Equal("今天去公园看樱花", Assert.Single(await reader.Read(Page("chinese@1"))).Text);
        Assert.Empty(await reader.Read(new Pixels(400, 300).OnWhite()));
        Assert.Empty(await reader.Read(new Pixels(3, 2).OnWhite()));
        Assert.Empty(await reader.Read(new Pixels(0, 0)));
    }

    /// A stroke over the middle of a word takes that word, so the places of its characters are right.
    [Theory]
    [InlineData("small@1", "highlighter", 240, 301, 48)]
    [InlineData("small@2", "highlighter", 481, 602, 97)]
    [InlineData("small@1", "letter", 182, 212, 74)]
    [InlineData("small@2", "letter", 364, 424, 149)]
    [InlineData("small@1", "公园", 214, 240, 126)]
    [InlineData("small@2", "公园", 429, 481, 252)]
    [InlineData("small@1", "明白", 266, 292, 178)]
    [InlineData("small@2", "明白", 532, 584, 356)]
    [InlineData("small@1", "手会抖", 201, 240, 204)]
    [InlineData("small@2", "手会抖", 403, 481, 408)]
    [InlineData("small@1", "apple/swift", 211, 277, 230)]
    [InlineData("small@2", "apple/swift", 422, 554, 460)]
    [InlineData("small@1", "build.sh", 201, 249, 256)]
    [InlineData("small@2", "build.sh", 402, 498, 512)]
    [InlineData("small@1", "$1,299.00", 107, 167, 282)]
    [InlineData("small@2", "$1,299.00", 214, 335, 564)]
    [InlineData("small@1", "well-known", 243, 311, 282)]
    [InlineData("small@2", "well-known", 486, 623, 564)]
    [InlineData("chinese@1", "公园", 204, 287, 64)]
    [InlineData("dark@1", "Xcode", 321, 362, 146)]
    public async Task AStrokeTakesTheWordUnderIt(string page, string word, int from, int to, int middle)
    {
        var rows = StrokeText.Rows(await TextScanner.Shared.Read(Page(page)));
        var radius = page.EndsWith("@2") ? 26 : 13;
        var pick = StrokeText.Choose(rows, [new(from + 2, middle), new(to - 2, middle)], radius);
        Assert.Equal(word, pick.Text);
        var box = Assert.Single(pick.Boxes);
        Assert.InRange(box.X, from - radius * 0.25, from + radius * 0.25);
        Assert.InRange(box.Right, to - radius * 0.25, to + radius * 0.25);
        Assert.True(box.Y < middle && box.Bottom > middle);
    }

    [Fact]
    public async Task ColumnsAreReadOneAfterTheOtherAndTablesRowByRow()
    {
        Assert.Equal("""
            Two columns under one title that is wide enough
            The left column is about
            tools and how they work
            for people who read a lot
            of text on a screen today
            while the right column has
            another story to tell, and
            its lines stand beside the
            ones of the first column
            """.ReplaceLineEndings("\n"), TextLayout.Text(await reader.Read(Page("columns@1"))));
        Assert.Equal("Name\tPrice\tTaste\nApples\t12.50\tFresh\nPears\t\tRipe\nPlums\t19.00\tSweet\n1\t2\t3", TextLayout.Text(await reader.Read(Page("table@1"))));
        Assert.Equal(string.Join('\n', [.. English, .. Chinese, .. Mixed]), TextLayout.Text(await reader.Read(Page("small@1"))));
        Assert.Equal("", TextLayout.Text([]));
    }

    [Fact]
    public async Task TextInAPhotoNeedNotBeLevel()
    {
        var lines = await reader.Read(Page("slanted@2"));
        Assert.Equal(["A photo is never quite level", "照片里的文字常常是斜的"], lines.Select(l => l.Text));
        Assert.InRange(lines[0].Characters[0].MidY - lines[0].Characters[^1].MidY, 80, 130); // it goes up to the right
    }

    [Fact]
    public async Task KeysInAPictureAreFoundWhereTheyAre()
    {
        var before = (Sight.FindFaces, Sight.FindCodes);
        try
        {
            (Sight.FindFaces, Sight.FindCodes) = ((_, _) => Task.FromResult<IReadOnlyList<Box>>([]), _ => []);
            var page = Page("key@1");
            var found = await Sight.FindSensitive(page);
            Assert.Equal([SensitiveKind.ApiKey, SensitiveKind.Email, SensitiveKind.IpAddress], found.Select(f => f.Kind));
            Assert.InRange(found[0].Box.X * page.Width, 60, 85); // "KEY " stays
            // What is covered cannot be read any more, by the same eyes.
            Assert.Empty((await Sight.FindSensitive(Redaction.Apply(page, [.. found.Select(f => Mark.Cover(f.Box))]))));
        }
        finally { (Sight.FindFaces, Sight.FindCodes) = before; }
    }

    [Fact]
    public async Task TheProcessEndsWhenItRestsAndStartsAgain()
    {
        using var hasty = new TextScanner { Rest = TimeSpan.FromMilliseconds(200) };
        hasty.Warm();
        Assert.Single(await hasty.Read(Page("chinese@1")));
        await Task.Delay(600);
        Assert.Single(await hasty.Read(Page("chinese@1")));
    }

    [Fact]
    public async Task WithoutItsProgramItSaysSo()
    {
        var program = PluginScript.Program;
        try
        {
            PluginScript.Program = Path.Combine(Path.GetTempPath(), "no-such-program");
            using var broken = new TextScanner();
            broken.Warm();
            await Check.Fails(() => broken.Read(new Pixels(50, 50)), 500);
        }
        finally { PluginScript.Program = program; }
    }
}
