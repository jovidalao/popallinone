using System.Net;
using System.Text;
using System.Text.Json.Nodes;

namespace PopAllInOne.Tests;

public sealed class NoteTests : IDisposable
{
    private readonly Sandbox box = new();
    private readonly List<string> opened = [];
    private readonly HashSet<string> schemes = [];
    private byte[]? copied;
    private static readonly DateTime Day = new(2026, 12, 26, 9, 30, 0);
    private static readonly byte[] Png = [0x89, 0x50, 0x4E, 0x47, 1, 2, 3];

    public NoteTests()
    {
        (Desktop.CanOpen, Desktop.Open, Desktop.CopyPicture) = (schemes.Contains, opened.Add, png => copied = png);
    }

    public void Dispose()
    {
        (Desktop.CanOpen, Desktop.Open, Desktop.CopyPicture) = (_ => false, _ => { }, _ => { });
        box.Dispose();
    }

    private string Vault => Path.Combine(box.Home, "My vault");
    private NoteTarget Target(NoteKind kind) => NoteTarget.Defaults.First(t => t.Kind == kind) with { LocalDirectoryPath = Vault, IsEnabled = true };
    private static Capture Text(string text) => new() { Source = CaptureSource.MouseSelection, Text = text, AppName = "Edge" };
    private Capture Shot()
    {
        var path = Path.Combine(box.Home, "shot.png");
        CaptureFiles.Write(path, Png, new byte[32]);
        CaptureFiles.Write(path, Png, null);
        return new() { Source = CaptureSource.BrushLasso, ImagePath = path };
    }

    [Fact]
    public async Task NotesGoIntoTheFolder()
    {
        SourceReference page = new("How [we] built", new("https://openai.com/index/x/?token=secret"));
        var message = await Notes.Save(Text("first\nsecond"), Target(NoteKind.Obsidian), source: page, at: Day);
        Assert.Contains("2026-12-26.md", message);
        await Notes.Save(Shot(), Target(NoteKind.Obsidian), at: Day);
        var note = File.ReadAllText(Path.Combine(Vault, "Daily", "2026-12-26.md"));
        Assert.StartsWith("# 2026-12-26\n\n> first\n> second\n> — *[How (we) built](https://openai.com/index/x/) · " + L("From Edge", "来自 Edge") + " · 2026-12-26 09:30* #clip\n\n![[PopAllInOne_20261226_093000_", note);
        Assert.DoesNotContain("secret", note);
        Assert.Equal(Png, File.ReadAllBytes(Directory.GetFiles(Path.Combine(Vault, "Attachments")).Single()));

        // A plain link is read from the folder of the note.
        await Notes.Save(Shot(), Target(NoteKind.LocalMarkdown), at: Day);
        Assert.Contains("![PopAllInOne](../Attachments/PopAllInOne_", File.ReadAllText(Path.Combine(Vault, "PopAllInOne", "2026-12-26.md")));

        await Notes.Save(Text("a\nb"), Target(NoteKind.Logseq), namesSource: false, at: Day);
        await Notes.Save(Shot(), Target(NoteKind.Logseq), namesSource: false, at: Day);
        Assert.StartsWith("- a #clip\n  b\n\n- ![PopAllInOne](../assets/PopAllInOne_", File.ReadAllText(Path.Combine(Vault, "journals", "2026_12_26.md")));
        await Check.Fails(() => Notes.Save(Text("  "), Target(NoteKind.Logseq)));
        await Check.Fails(() => Notes.Save(Text("x"), Target(NoteKind.Logseq) with { Kind = NoteKind.Bear }));
        await Check.Fails(() => Notes.Save(Text("x"), Target(NoteKind.Obsidian) with { LocalDirectoryPath = "" })); // no folder, no app
    }

    [Theory]
    [InlineData("../escape.md")]
    [InlineData(@"..\..\escape.md")]
    [InlineData("a/../../escape.md")]
    [InlineData(".zshrc")]
    [InlineData(".obsidian/plugins.md")]
    [InlineData("/etc/passwd")]
    [InlineData(@"\\server\share\x.md")]
    [InlineData(@"C:\Users\me\x.md")]
    [InlineData("~/x.md")]
    [InlineData("Inbox/script.bat")]
    [InlineData("note.md:hidden.md")]
    [InlineData("con.md")]
    [InlineData("a/LPT1 .md")]
    [InlineData("a./x.md")]
    [InlineData("a /x.md")]
    [InlineData("a//x.md")]
    [InlineData("what?.md")]
    public void NothingIsWrittenElsewhere(string template) => Assert.Throws<PopException>(() => Notes.FilePath(Vault, template, Day));

    [Fact]
    public void GoodNamesAreFilledIn()
    {
        Assert.Null(Notes.Problem(@"Inbox\{{year}}\{{month}}\{{date}}.MD", Day));
        Assert.Equal(Path.Combine(Vault, "Inbox", "2026", "2026-12", "2026-12-26.txt"), Notes.FilePath(Vault, @"Inbox\{{year}}\{{month}}\{{date}}.txt", Day));
        Assert.Equal(Path.Combine(Vault, "Daily", "2026-12-26.md"), Notes.FilePath(Vault, " ", Day));
        Assert.Null(Notes.Problem("Console/community.md", Day));
    }

    [Fact]
    public void ANoteIsNeverRewritten()
    {
        var path = Path.Combine(box.Home, "note.md");
        File.WriteAllBytes(path, [0xFF, .. "bytes that are no text"u8]);
        Notes.Append("new", path, false);
        Assert.Equal([0xFF, .. "bytes that are no text\n\nnew\n"u8], File.ReadAllBytes(path));
        File.WriteAllText(path, "windows\r\n\r\n");
        Notes.Append("new", path, false);
        Notes.Append("more", path, false);
        Assert.Equal("windows\r\n\r\nnew\n\nmore\n", File.ReadAllText(path));
        File.WriteAllText(path, "备忘", Encoding.Unicode); // as old programs of Windows save it
        Notes.Append("新", path, false);
        Assert.Equal("备忘\n\n新\n", File.ReadAllText(path));
        using var other = new FileStream(path, FileMode.Open, FileAccess.ReadWrite, FileShare.ReadWrite); // open in an editor
        Notes.Append("still", path, false);
    }

    [Fact]
    public async Task WithoutAFolderTheAppIsOpened()
    {
        schemes.UnionWith(["obsidian", "logseq"]);
        var obsidian = Target(NoteKind.Obsidian) with { LocalDirectoryPath = "", ObsidianVaultName = "a & b" };
        await Notes.Save(Text("C++ & more"), obsidian, namesSource: false, at: Day);
        Assert.Equal("obsidian://new?vault=a%20%26%20b&name=Daily%2F2026-12-26&content=%0A%3E%20C%2B%2B%20%26%20more%0A%23clip&append=true", opened[^1]);
        Assert.Null(copied);
        await Notes.Save(Shot(), obsidian, at: Day);
        Assert.Equal(Png, copied);
        await Notes.Save(Text("x"), Target(NoteKind.Logseq) with { LocalDirectoryPath = "" }, namesSource: false);
        Assert.Equal("logseq://x-callback-url/quickCapture?page=TODAY&append=true&content=x", opened[^1]);
        await Check.Fails(() => Notes.Save(Shot(), Target(NoteKind.Logseq) with { LocalDirectoryPath = "" })); // it would be lost
        var count = opened.Count;
        await Check.Fails(() => Notes.Save(Text(new('字', 9000)), obsidian)); // Windows would cut the link
        Assert.Equal(count, opened.Count);
    }

    [Fact]
    public void ReadinessIsHonest() => Check.In(AppLanguage.English, () =>
    {
        (string, bool) Of(NoteTarget t) => Notes.Readiness(t);
        Assert.Equal(("Folder Missing", false), Of(Target(NoteKind.Obsidian)));
        Directory.CreateDirectory(Vault);
        Assert.Equal(("Vault Direct", true), Of(Target(NoteKind.Obsidian)));
        Assert.Equal(("Choose Vault Folder", false), Of(Target(NoteKind.Obsidian) with { LocalDirectoryPath = "" }));
        Assert.Equal(("Obsidian Not Installed", false), Of(Target(NoteKind.Obsidian) with { ObsidianWriteMode = ObsidianMode.Uri }));
        Assert.Equal(("Choose Folder or Install", false), Of(Target(NoteKind.Logseq) with { LocalDirectoryPath = "" }));
        Assert.Equal(("In Documents", true), Of(NoteTarget.Defaults[0]));
        var notion = Target(NoteKind.Notion);
        Assert.Equal(("Token & Link Needed", false), Of(notion));
        notion = notion with { NotionTargetIDOrURL = "https://www.notion.so/My-Page-1234567890abcdef1234567890abcdef?pvs=4" };
        Assert.Equal("12345678-90ab-cdef-1234-567890abcdef", notion.NotionId);
        Assert.Equal(("Token Needed", false), Of(notion));
        Secrets.Save("t", notion.Id);
        Assert.Equal(("API Ready", true), Of(notion));
        Assert.Equal(("Page Link Needed", false), Of(notion with { NotionTargetIDOrURL = "https://www.notion.so/invalid" }));
    });

    [Fact]
    public async Task NotionTakesAScreenshotIntoTheFirstDataSource()
    {
        const string id = "12345678-90ab-cdef-1234-567890abcdef";
        List<(string Method, string Path, string Version, string Body)> seen = [];
        var isDatabase = true;
        box.Answer = request =>
        {
            var (method, path) = (request.Method.Method, request.RequestUri!.AbsolutePath);
            seen.Add((method, path, string.Join("", request.Headers.GetValues("Notion-Version")), box.Requests[^1].Body));
            var text = (method, path) switch
            {
                ("GET", $"/v1/databases/{id}") when isDatabase => """{"data_sources":[{"id":"ds1"},{"id":"ds2"}]}""",
                ("GET", "/v1/data_sources/ds1") or ("GET", $"/v1/data_sources/{id}") => """{"properties":{"Tags":{"type":"multi_select"},"标题":{"type":"title"}}}""",
                ("POST", "/v1/file_uploads") => """{"id":"up1"}""",
                ("POST", "/v1/file_uploads/up1/send") or ("POST", "/v1/pages") or ("PATCH", $"/v1/blocks/{id}/children") => "{}",
                _ => null
            };
            return new(text is null ? HttpStatusCode.NotFound : HttpStatusCode.OK) { Content = new StringContent(text ?? """{"message":"not found"}""") };
        };
        var target = Target(NoteKind.Notion) with { NotionTargetIDOrURL = id, NotionTargetMode = NotionMode.DatabaseCreate };
        await Check.Fails(() => Notes.Save(Text("x"), target));
        Secrets.Save("secret", target.Id);
        await Notes.Save(Shot(), target, at: Day);
        Assert.Equal([$"/v1/databases/{id}", "/v1/data_sources/ds1", "/v1/file_uploads", "/v1/file_uploads/up1/send", "/v1/pages"], seen.Select(s => s.Path));
        Assert.All(seen, s => Assert.Equal("2025-09-03", s.Version));
        Assert.Contains("name=\"file\"; filename=\"screenshot.png\"\r\nContent-Type: image/png\r\n\r\n", seen[3].Body);
        var page = JsonNode.Parse(seen[4].Body)!;
        Assert.Equal("ds1", (string?)page["parent"]!["data_source_id"]);
        Assert.NotNull(page["properties"]!["标题"]);
        Assert.Equal("up1", (string?)page["children"]![0]!["image"]!["file_upload"]!["id"]);

        // The id of a data source, not of a database.
        seen.Clear();
        isDatabase = false;
        await Notes.Save(Text(new string('a', 1899) + "😀" + new string('b', 1900)), target, source: new("Page", new("https://x.test/a")), at: Day);
        Assert.Equal([$"/v1/databases/{id}", $"/v1/data_sources/{id}", "/v1/pages"], seen.Select(s => s.Path));
        var blocks = JsonNode.Parse(seen[2].Body)!["children"]!.AsArray();
        Assert.Equal([1899, 1900, 2], blocks.Take(3).Select(b => ((string)b!["quote"]!["rich_text"]![0]!["text"]!["content"]!).Length));
        Assert.Equal("https://x.test/a", (string?)blocks[3]!["paragraph"]!["rich_text"]![0]!["text"]!["link"]!["url"]);

        await Notes.Save(Text("to a page"), target with { NotionTargetMode = NotionMode.PageAppend }, at: Day);
        Assert.Equal("PATCH", seen[^1].Method);
        await Check.Fails(() => Notes.Save(Text(new('a', 200_000)), target));

        seen.Clear();
        var wrong = target with { NotionTargetIDOrURL = "11111111-1111-1111-1111-111111111111" };
        var error = await Check.Fails(() => Notes.Save(Shot(), wrong), 404);
        Assert.Contains("not found", error.Message);
        Assert.DoesNotContain(seen, s => s.Path == "/v1/file_uploads"); // no picture is left behind
        Assert.Contains("Connections", (await Check.Fails(() => Notion.Test(wrong), 404)).Message);
    }

    // MARK: Web pages

    private static readonly WebArticle Article = new("How we built: Intelligent UI?", "Andrew \"AC\" Chen", "2026-12-18", "Richer formats", "https://x.test/cover.png", "https://openai.com/index/x/", "## Intro\n\nBody text.", 10);

    [Fact]
    public void AnArticleBecomesANoteOfItsOwn()
    {
        var target = Target(NoteKind.LocalMarkdown) with { RelativeNotePathTemplate = "Daily/{{date}}.md", DefaultTag = "#clip" };
        Notes.Save(Article, target, Day);
        Notes.Save(Article, target, Day);
        var clips = Path.Combine(Vault, "Daily", "Clippings");
        Assert.Equal(["How we built Intelligent UI 2.md", "How we built Intelligent UI.md"], Directory.GetFiles(clips).Select(Path.GetFileName).Order(StringComparer.Ordinal));
        Assert.Equal("""
            ---
            title: "How we built: Intelligent UI?"
            source: "https://openai.com/index/x/"
            author: "Andrew \"AC\" Chen"
            published: "2026-12-18"
            created: 2026-12-26
            description: "Richer formats"
            tags:
              - "clip"
            ---

            ![](https://x.test/cover.png)

            ## Intro

            Body text.

            """.ReplaceLineEndings("\n"), File.ReadAllText(Path.Combine(clips, "How we built Intelligent UI.md")));
        Assert.Contains(L("- Saved ", "- 收藏 ") + "[How we built Intelligent UI](Clippings/How%20we%20built%20Intelligent%20UI.md) #clip\n", File.ReadAllText(Path.Combine(Vault, "Daily", "2026-12-26.md")));

        Notes.Save(Article, Target(NoteKind.Obsidian), Day);
        Assert.True(File.Exists(Path.Combine(Vault, "Clippings", "How we built Intelligent UI.md")));
        Assert.Contains("[[How we built Intelligent UI]] #clip", File.ReadAllText(Path.Combine(Vault, "Daily", "2026-12-26.md")));
        Assert.Throws<PopException>(() => Notes.Save(Article, Target(NoteKind.Notion), Day));
    }

    [Theory]
    [InlineData("How we built: Intelligent UI?", "How we built Intelligent UI")]
    [InlineData("../[[evil]]/x", "evil x")]
    [InlineData("Ends in dots...", "Ends in dots")]
    [InlineData("nul", "_nul")]
    public void ATitleBecomesAFileName(string title, string name) => Assert.Equal(name, Notes.FileName(title, Day));

    [Fact]
    public void OnlyALinkAloneIsClipped()
    {
        Assert.Equal("openai.com", Clip.LinkIn("  https://openai.com/index/x/ \n")?.Host);
        foreach (var text in new[] { "see https://openai.com", "file:///etc/passwd", "openai.com", "", null }) Assert.Null(Clip.LinkIn(text));
        Check.In(AppLanguage.English, () => Assert.StartsWith("Web Clip 2026", Notes.FileName("  ", Day)));
        Check.In(AppLanguage.SimplifiedChinese, () => Assert.StartsWith("网页收藏 2026", Notes.FileName("?", Day)));
        Assert.Contains("Defuddle", Clip.Reader);
        Assert.Equal("T", Clip.Read("""{"title":"T","byline":"","published":"","excerpt":"","leadImage":"","url":"u","markdown":"m","textLength":3}""")?.Title);
        Assert.Null(Clip.Read("null"));
    }
}
