using System.Diagnostics;
using System.Text.Json.Nodes;
using Microsoft.Web.WebView2.Core;

namespace PopAllInOne.App;

/// Reads the article of a web page in a browser that nobody sees, and that does not know the user.
/// ponytail: a page behind a sign-in comes back thin. Reading the user's own tab would need an extension for every browser.
internal static class PageReader
{
    private const nint MessageOnly = -3; // the parent of windows that are never shown
    private static readonly TimeSpan Patience = TimeSpan.FromSeconds(25);

    /// On the thread of the interface.
    public static async Task<WebArticle> Read(Uri link)
    {
        CoreWebView2Controller browser;
        try
        {
            var environment = await CoreWebView2Environment.CreateAsync(null, Path.Combine(AppPaths.Root, "WebView"), new("--autoplay-policy=user-gesture-required"));
            var options = environment.CreateCoreWebView2ControllerOptions();
            options.IsInPrivateModeEnabled = true;
            browser = await environment.CreateCoreWebView2ControllerAsync(MessageOnly, options);
        }
        catch (WebView2RuntimeNotFoundException e)
        {
            throw new PopException(L("Clipping articles needs Microsoft Edge WebView2, which is missing on this PC. Install it from Microsoft's website, then try again.", "收藏正文需要 Microsoft Edge WebView2，这台电脑上没有。请从微软官网安装后再试。"), inner: e);
        }
        catch (Exception e) when (e is System.Runtime.InteropServices.COMException or UnauthorizedAccessException or IOException)
        {
            throw new PopException(L("Could not start WebView2 to clip this page. Try again from your Windows desktop.", "无法启动 WebView2 抓取正文，请在 Windows 桌面上重试。"), inner: e);
        }
        try { return await Load(browser, link); }
        finally { browser.Close(); }
    }

    private static async Task<WebArticle> Load(CoreWebView2Controller browser, Uri link)
    {
        var page = browser.CoreWebView2;
        var (isLoaded, isGone) = (false, false);
        string? problem = null;
        browser.Bounds = new(0, 0, 1280, 1800); // tall, so that what is only loaded when it is seen comes too
        page.IsMuted = true;
        // The page gets nothing from this computer, and can show nothing.
        (page.Settings.AreDefaultScriptDialogsEnabled, page.Settings.AreHostObjectsAllowed, page.Settings.IsWebMessageEnabled, page.Settings.IsGeneralAutofillEnabled) = (false, false, false, false);
        page.NewWindowRequested += (_, e) => e.Handled = true;
        page.PermissionRequested += (_, e) => e.State = CoreWebView2PermissionState.Deny;
        page.LaunchingExternalUriScheme += (_, e) => e.Cancel = true;
        page.BasicAuthenticationRequested += (_, e) => e.Cancel = true;
        page.ClientCertificateRequested += (_, e) => e.Handled = true;
        page.NavigationStarting += (_, e) => e.Cancel = !Uri.TryCreate(e.Uri, UriKind.Absolute, out var to) || to.Scheme is not ("http" or "https" or "about");
        page.DownloadStarting += (_, e) =>
        {
            (e.Cancel, e.Handled) = (true, true);
            problem ??= L("This link is a file download rather than a web page and cannot be clipped as an article", "该链接不是网页（可能是下载文件），无法收藏正文");
        };
        page.NavigationCompleted += (_, e) =>
        {
            // Other error codes may still turn into the page, as a check for robots does.
            if (e.HttpStatusCode is 404 or 410) (isGone, problem) = (true, L($"This page no longer exists (HTTP {e.HttpStatusCode})", $"网页不存在（HTTP {e.HttpStatusCode}）"));
            else if (e.IsSuccess || e.HttpStatusCode > 0) isLoaded = true;
            else if (e.WebErrorStatus != CoreWebView2WebErrorStatus.OperationCanceled) problem ??= L($"The page could not be loaded ({e.WebErrorStatus})", $"网页无法加载（{e.WebErrorStatus}）");
        };
        page.Navigate(link.AbsoluteUri);

        WebArticle? best = null;
        var last = -1;
        for (var clock = Stopwatch.StartNew(); clock.Elapsed < Patience;)
        {
            await Task.Delay(700);
            if (isGone || problem is not null && best is null && !isLoaded) throw new PopException(problem!);
            if (!isLoaded && clock.Elapsed.TotalSeconds < 4) continue; // some pages go on loading for ever
            WebArticle? article;
            var remaining = Patience - clock.Elapsed;
            if (remaining <= TimeSpan.Zero) break;
            try { article = await Extract(page).WaitAsync(remaining); }
            catch (TimeoutException) { break; }
            if (article is null) continue;
            if (article.TextLength > (best?.TextLength ?? -1)) best = article;
            if (isLoaded && article.TextLength >= 300 && article.TextLength == last) return article;
            last = article.TextLength;
        }
        return best is { TextLength: > 0 } ? best : throw new PopException(problem ?? L("Could not extract article text from this page (it may require sign-in or timed out)", "未能从网页读取正文（可能需要登录，或页面加载超时）"));
    }

    /// In a world of its own: the page can neither see nor change the script that reads it.
    private static async Task<WebArticle?> Extract(CoreWebView2 page)
    {
        async Task<JsonNode?> Call(string method, JsonObject with) => JsonNode.Parse(await page.CallDevToolsProtocolMethodAsync(method, with.ToJsonString()));
        try
        {
            var frame = (await Call("Page.getFrameTree", []))?["frameTree"]?["frame"]?["id"]?.GetValue<string>();
            var world = (await Call("Page.createIsolatedWorld", new() { ["frameId"] = frame, ["worldName"] = "PopAllInOne" }))?["executionContextId"]?.GetValue<int>();
            async Task<string?> Run(string script) => (await Call("Runtime.evaluate", new() { ["expression"] = script, ["contextId"] = world, ["returnByValue"] = true }))?["result"]?["value"]?.ToString();
            if (await Run("typeof Defuddle") != "function") await Run(Clip.Reader + "\n;0");
            return Clip.Read(await Run(Clip.Script));
        }
        catch (Exception e) when (e is System.Runtime.InteropServices.COMException or InvalidOperationException or FormatException) { return null; } // the page was just changing
    }
}
