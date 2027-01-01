namespace PopAllInOne.Tests;

public sealed class FolderOpenerTests : IDisposable
{
    private readonly Sandbox box = new();
    private readonly List<string> opened = [];
    private readonly HashSet<string> schemes = ["claude", "codex", "warp"];
    private readonly string folder, file;

    public FolderOpenerTests()
    {
        (Desktop.CanOpen, Desktop.Open) = (schemes.Contains, opened.Add);
        folder = Directory.CreateDirectory(Path.Combine(box.Home, "My 项目 a&b+c#d;e%20")).FullName;
        File.WriteAllText(file = Path.Combine(folder, "a.txt"), "a");
        box.Settings.CliConfigs = [];
    }

    public void Dispose()
    {
        (Desktop.CanOpen, Desktop.Open) = (_ => false, _ => { });
        box.Dispose();
    }

    private List<ActionItem> Bar_(string text, string app = "chrome.exe") => Bar.Build(new() { Source = CaptureSource.MouseSelection, Text = text, AppId = app }, ContentDetector.Analyze(text), box.Settings, []);
    private static string Id(string opener) => FolderOpener.Prefix + opener;

    [Fact]
    public void AFolderTakesTheSlotAndAFileKeepsItsOwn()
    {
        Check.In(AppLanguage.English, () =>
        {
            var open = Bar_(folder)[3];
            Assert.Equal(ActionCategory.FolderMenu, open.Category);
            Assert.Contains(open.Children, c => (c.Id, c.Title) == (Id("app.claude"), "Open in Claude"));
            Assert.Equal("special.reveal_file", open.Children[^1].Id);
            Assert.DoesNotContain(Bar_(folder), a => a.Id == "special.reveal_file"); // it is in that menu

            var bar = Bar_(file);
            Assert.Equal("special.reveal_file", bar[3].Id);
            open = Assert.Single(bar, a => a.Category == ActionCategory.FolderMenu);
            Assert.Contains(open.Children, c => c.Title == "Open Folder in Codex");
            Assert.DoesNotContain(open.Children, c => c.Id == "special.reveal_file");

            // File Explorer shows it already.
            Assert.DoesNotContain(Bar_(folder, "explorer.exe")[3].Children, c => c.Id == "special.reveal_file");
            Assert.Equal(ActionCategory.FolderMenu, Bar_(file, "explorer.exe")[3].Category);
            Assert.DoesNotContain(Bar_(file, "explorer.exe"), a => a.Id == "special.reveal_file");

            // Who types gets the tool, and not the button as well.
            Assert.Equal([Id("app.codex")], ActionSearch.Filter(Bar_(folder), "codex").Select(a => a.Id));
        });
        Assert.DoesNotContain(Bar_(Path.Combine(box.Home, "gone")), a => a.Category == ActionCategory.FolderMenu);
        if (OperatingSystem.IsWindows()) return; // it always has PowerShell
        schemes.Clear();
        Assert.Equal("special.reveal_file", Bar_(folder)[3].Id);
    }

    [Fact]
    public void ATerminalOpensItUntilAnotherIsPicked()
    {
        Assert.True(FolderOpener.Preferred(FolderOpener.Installed(box.Settings))!.IsTerminal);
        var first = Bar_(folder)[3].Id;
        FolderOpener.Open(Id("app.codex"), ContentDetector.Analyze(file).Folder!, box.Settings);
        Assert.Equal((Id("app.codex"), Id("app.codex")), (Bar_(folder)[3].Id, Bar_(file).First(a => a.Category == ActionCategory.FolderMenu).Id));
        // The path arrives whole, whatever is in it, and as the app's own link asks for it.
        Assert.Equal("codex://threads/new?path=" + Uri.EscapeDataString(folder), Assert.Single(opened));
        Assert.Equal(opened[0], new Uri(opened[0]).AbsoluteUri); // as Windows gets it
        Assert.DoesNotContain('&', opened[0]);

        schemes.Remove("codex");
        Assert.Equal(first, Bar_(folder)[3].Id);
        Assert.Throws<PopException>(() => FolderOpener.Open(Id("app.codex"), folder, box.Settings));
        Assert.Equal(folder, ContentDetector.Analyze(folder).Folder);
        Directory.Delete(folder, true); // the one around it is not opened in its place
        Assert.Throws<PopException>(() => FolderOpener.Open(Id("app.claude"), folder, box.Settings));
        Assert.Single(opened);
        Assert.DoesNotContain("app.codex", box.Settings.ToJson()); // a habit of this computer, in no backup
    }

    [Fact]
    public async Task AnAgentOfTheCommandLineStartsInTheFolderWithNothingElse()
    {
        var program = box.Program("agent", "{ pwd -P; echo \"[$*]\"; } > \"$0.tmp\"; mv \"$0.tmp\" \"$0.txt\"", "(cd\r\necho [%*]) > \"%~f0.tmp\"\r\nmove \"%~f0.tmp\" \"%~f0.txt\" > nul");
        CliTool agent = new() { Id = "cli.claude", Name = "Agent", Kind = CliKind.Claude, ExecutableNameOrPath = program };
        bool IsOffered(CliTool tool) { box.Settings.CliConfigs = [tool]; return FolderOpener.Installed(box.Settings).Any(o => o.Id == tool.Id); }
        Assert.False(IsOffered(agent with { IsEnabled = false }));
        Assert.False(IsOffered(agent with { Kind = CliKind.Custom, CustomCommandTemplate = $"\"{program}\" {{{{prompt}}}}" })); // made for a prompt, and not for a session
        Assert.False(IsOffered(agent with { ExecutableNameOrPath = Path.Combine(box.Home, "missing") }));
        Assert.True(IsOffered(agent));

        FolderOpener.Open(Id("cli.claude"), folder, box.Settings);
        for (var i = 0; i < 100 && !File.Exists(program + ".txt"); i++) await Task.Delay(50, TestContext.Current.CancellationToken);
        Assert.EndsWith("[]", File.ReadAllText(program + ".txt").Trim());
        if (!OperatingSystem.IsWindows()) Assert.Contains(Path.GetFileName(folder), File.ReadAllText(program + ".txt")); // the console of Windows has its own encoding
        Assert.Equal([file], Directory.GetFileSystemEntries(folder)); // the project stays as it was
    }
}
