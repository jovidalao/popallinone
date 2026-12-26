using System.Net;
using System.Net.Sockets;
using System.Text;
using PopAllInOne.Tests;

namespace PopAllInOne.App.Tests;

/// Check what Windows actually drew and what the embedded browser actually extracted.
[Collection("app")]
public sealed class RenderingTests(WholeApp app)
{
    [Fact]
    public async Task TheTranslationIsLegibleAndTheInvoiceIsUntouched()
    {
        var path = Path.Combine(Repository.Root(), "windows", "tests", "PopAllInOne.Core.Tests", "Pages", "translate@1.png");
        var original = Pixels.Decode(await File.ReadAllBytesAsync(path, TestContext.Current.CancellationToken));
        var paragraphs = PictureTranslation.Paragraphs(await TextScanner.Shared.Read(original, TestContext.Current.CancellationToken));
        var (result, pieces) = PictureTranslation.Plan(original, paragraphs,
            [.. paragraphs.Select(p => p.Text switch { "Die Sitzung beginnt um drei Uhr" => "The meeting begins at three", "Weiter" => "Continue", _ => p.Text })]);
        app.On(() => Drawings.Write(result, pieces));
        if (WholeApp.Pictures is { } dir)
            await File.WriteAllBytesAsync(Path.Combine(Directory.CreateDirectory(dir).FullName, "translated.png"), result.EncodePng(), TestContext.Current.CancellationToken);
        var after = await TextScanner.Shared.Read(result, TestContext.Current.CancellationToken);
        Assert.Equal(["Continue", "Invoice 2041", "The meeting begins at three"], after.Select(l => l.Text).Order());
        Assert.InRange(after.Single(l => l.Text == "Continue").Box.MidX, 152, 188);
        for (var y = 290; y < 365; y++)
            Assert.Equal(original.Row(y)[(580 * 4)..].ToArray(), result.Row(y)[(580 * 4)..].ToArray());
    }

    [Fact]
    public void MarksLandWhereDrawnAndAMosaicCannotUncoverAMask()
    {
        var original = new Pixels(200, 100).OnWhite();
        var mask = new Mark(MarkTool.Mask, new(0, 0), new(0.2, 0.4));
        var covered = app.On(() => Drawings.Render(original, [mask]));
        var result = app.On(() => Drawings.Render(original, [
            mask, new(MarkTool.Mosaic, mask.From, mask.To),
            new(MarkTool.Arrow, new(0.3, 0.9), new(0.9, 0.9)), new(MarkTool.Number, new(0.5, 0.5), new(0.5, 0.5))
        ]));
        for (var y = 0; y < 40; y++)
            Assert.Equal(covered.Row(y)[..160].ToArray(), result.Row(y)[..160].ToArray());
        Assert.True(result.Row(20)[20 * 4 + 1] < 60);
        Assert.True(result.Row(90)[172 * 4 + 2] > 200 && result.Row(90)[172 * 4 + 1] < 90);
        Assert.True(result.Row(70)[172 * 4 + 1] > 200);
        Assert.True(result.Row(50)[90 * 4 + 1] < 90);
        app.On(() => Assert.Throws<PopException>(() => Drawings.Render(original, [new(MarkTool.Mask, new(0, 0), new(0.001, 0.001))])));
    }

    [Fact]
    public async Task TheBrowserKeepsTheArticleFormulaAndCodeButNotTheNavigation()
    {
        var text = string.Concat(Enumerable.Repeat("The roots of the equation follow from completing the square. ", 12));
        var html = $$"""
            <!doctype html><title>Roots</title><link rel="icon" href="data:,">
            <nav><a href="/a">Home</a> <a href="/b">Pricing</a></nav>
            <article><h1>Roots</h1><p>{{text}}</p>
            <p><math xmlns="http://www.w3.org/1998/Math/MathML"><semantics><mrow><mi>x</mi></mrow><annotation encoding="application/x-tex">x=\frac{-b}{2a}</annotation></semantics></math></p>
            <pre><code class="language-swift">let a = 1</code></pre></article><footer>Cookie settings</footer>
            """;
        // This test serves a single local fixture. No network connection or browser account is required.
        using var server = new TcpListener(IPAddress.Loopback, 0);
        server.Start();
        var uri = new Uri($"http://{server.LocalEndpoint}/post");
        using var limit = CancellationTokenSource.CreateLinkedTokenSource(TestContext.Current.CancellationToken);
        limit.CancelAfter(TimeSpan.FromSeconds(45));
        async Task Respond()
        {
            using var client = await server.AcceptTcpClientAsync(limit.Token);
            var stream = client.GetStream();
            using var reader = new StreamReader(stream);
            // Chromium can open a spare connection, then close it without issuing a request.
            if (await reader.ReadLineAsync(limit.Token) is not { } request) return;
            Assert.StartsWith("GET /post ", request);
            while (await reader.ReadLineAsync(limit.Token) is { Length: > 0 }) { }
            var response = $"HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: {Encoding.UTF8.GetByteCount(html)}\r\nConnection: close\r\n\r\n{html}";
            await stream.WriteAsync(Encoding.UTF8.GetBytes(response), limit.Token);
        }
        // Service requests concurrently so a speculative connection cannot block navigation.
        var serving = Task.WhenAll(Respond(), Respond(), Respond());
        WebArticle article;
        try { article = await app.On(() => PageReader.Read(uri)).WaitAsync(limit.Token); }
        finally
        {
            await limit.CancelAsync();
            try { await serving; } catch (OperationCanceledException) when (serving.IsCanceled) { }
        }
        Assert.Equal(uri.AbsoluteUri, article.Url);
        Assert.Contains(@"\frac{-b}{2a}", article.Markdown);
        Assert.Contains("```swift\nlet a = 1\n```", article.Markdown);
        Assert.DoesNotContain("Pricing", article.Markdown);
        Assert.DoesNotContain("Cookie settings", article.Markdown);
    }
}
