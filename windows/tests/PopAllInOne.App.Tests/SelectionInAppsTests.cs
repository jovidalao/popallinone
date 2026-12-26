using System.Diagnostics;
using Windows.Win32.UI.Input.KeyboardAndMouse;

namespace PopAllInOne.App.Tests;

/// Real editors and Chromium's accessibility tree, with a fresh profile and only the test's own local document.
public sealed class SelectionInAppsTests
{
    public static bool Enabled => Environment.GetEnvironmentVariable("PAIO_DESKTOP_TESTS") == "1";

    [Theory(Skip = "Requires an isolated desktop with Notepad, Edge and Chrome", SkipUnless = nameof(Enabled))]
    [InlineData("notepad.exe")]
    [InlineData("msedge.exe")]
    [InlineData("chrome.exe")]
    public async Task ReadTheSelectedDocument(string program)
    {
        var path = program switch
        {
            "notepad.exe" => Path.Combine(Environment.SystemDirectory, program),
            "msedge.exe" => Find(@"Microsoft\Edge\Application\msedge.exe"),
            _ => Find(@"Google\Chrome\Application\chrome.exe")
        };
        Assert.True(File.Exists(path), $"{program} must be installed");
        using var dir = new TemporaryFolder();
        using var stage = new Stage();
        Platform.Connect(stage.Clipboard); // this suite also runs in its own process, without the WPF app
        var isText = program == "notepad.exe";
        var marker = "PAIO-" + Guid.NewGuid().ToString("N")[..10];
        // Keep the marker out of the HTML filename so Chromium's pre-load path title never satisfies the readiness wait early.
        var file = dir.File(isText ? marker + ".txt" : "page.html");
        const string text = "PopAllInOne desktop selection";
        // Chromium can show its window and title before it will take input. Let the page report
        // readiness and real selections in its title, without supplying text to the selection reader.
        await File.WriteAllTextAsync(file, isText ? text : $$"""
            <!doctype html><body style="font:24px sans-serif">{{text}}<script>
            const ready = "{{marker}}";
            window.onload = () => requestAnimationFrame(() => document.title = ready);
            document.onselectionchange = () => document.title = ready + (getSelection().isCollapsed ? "" : "-selected");
            </script></body>
            """, TestContext.Current.CancellationToken);
        ProcessStartInfo start = new(path) { UseShellExecute = false };
        if (isText) start.ArgumentList.Add(file);
        else
        {
            foreach (var option in new[] { "--no-first-run", "--no-default-browser-check", "--disable-sync", "--disable-background-networking",
                "--disable-background-mode", "--user-data-dir=" + dir.File("Profile"), "--app=" + new Uri(file).AbsoluteUri })
                start.ArgumentList.Add(option);
        }
        using var process = Process.Start(start)!;
        AppWindow window = default;
        try
        {
            Target.Until(() => (window = AppWindow.Shown().FirstOrDefault(w => w.Title.Contains(marker) && w.App?.Id == program)).Exists, program + " document", 35);
            window.Activate();
            Target.Until(() => window.IsFront, program + " foreground");
            await Task.Delay(800, TestContext.Current.CancellationToken);
            Assert.True(window.IsFront);
            var middle = window.Frame!.Value.Middle();
            Assert.Equal(window, AppWindow.At(middle));
            for (var attempt = 0; attempt < 3; attempt++)
            {
                Assert.True(window.IsFront && AppWindow.At(middle) == window);
                Mouse.Click(middle);
                Assert.True(window.IsFront);
                Hand.Press(KeyModifiers.Control, VIRTUAL_KEY.VK_A);
                await Task.Delay(350, TestContext.Current.CancellationToken);
                if (isText || window.Title.Contains(marker + "-selected")) break;
            }
            if (!isText) Assert.Contains(marker + "-selected", window.Title);
            var result = await stage.Reader.Read(null, stage.Settings);
            Assert.True(result.Capture is not null, result.Problem ?? $"No text in {window.Title}");
            Assert.Equal(program, result.Capture?.AppId);
            Assert.Equal(text, result.Capture?.Text?.Trim());
            WholeApp.Shoot("selection-" + Path.GetFileNameWithoutExtension(program), window.Frame.Value);
        }
        catch
        {
            if (Environment.GetEnvironmentVariable("RUNNER_ENVIRONMENT") == "github-hosted")
                WholeApp.Shoot("desktop-" + Path.GetFileNameWithoutExtension(program));
            throw;
        }
        finally
        {
            if (window.Exists && window.IsFront && window.Title.Contains(marker)) Hand.Press(KeyModifiers.Alt, VIRTUAL_KEY.VK_F4);
            if (!process.WaitForExit(2500)) process.Kill(entireProcessTree: true);
        }
    }

    private static string? Find(string relative) => new[] { Environment.SpecialFolder.ProgramFiles, Environment.SpecialFolder.ProgramFilesX86 }
        .Select(dir => Path.Combine(Environment.GetFolderPath(dir), relative)).FirstOrDefault(File.Exists);
}
