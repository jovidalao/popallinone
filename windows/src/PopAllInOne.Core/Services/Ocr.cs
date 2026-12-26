using System.Security.Cryptography;
using System.Text;
using System.Text.Json.Nodes;

namespace PopAllInOne;

/// Turns a picture into text with the engine the user chose.
public static class OcrService
{
    /// The engine on this computer.
    public static Func<Pixels, CancellationToken, Task<string>> OnDevice { get; set; } = async (image, cancel) => TextLayout.Text(await TextScanner.Shared.Read(image, cancel));

    public static async Task<string> Recognize(Pixels image, OcrProvider provider, Settings settings, CancellationToken cancel = default)
    {
        if (!provider.IsEnabled) throw new PopException(L($"OCR provider \"{provider.DisplayName}\" is disabled. Enable it in Settings first.", $"OCR 服务商「{provider.DisplayName}」当前处于停用状态，请在设置中启用后再试"), 403);
        if (provider.Problem(settings) is { } problem) throw new PopException(L($"OCR provider \"{provider.DisplayName}\": {problem}", $"OCR 服务商「{provider.DisplayName}」：{problem}"), 428);
        return (provider.Kind switch
        {
            OcrKind.VisionAI => await Collect(ApiRunner.Stream(provider.LinkedApi(settings)!, [new(true, provider.OcrPrompt)], image.EncodePng(), cancel)),
            OcrKind.Baidu => await Baidu(image.EncodePng(), Secrets.Read(provider.Id, provider.EndpointURL) ?? "", provider, cancel),
            OcrKind.CustomHTTP => await Custom(image.EncodePng(), provider, cancel),
            OcrKind.CustomCLI => await Command(image.EncodePng(), provider, cancel),
            _ => await OnDevice(image, cancel)
        }).Trim();
    }

    internal static async Task<string> Collect(IAsyncEnumerable<string> chunks)
    {
        var all = new StringBuilder();
        await foreach (var chunk in chunks) all.Append(chunk);
        return all.ToString();
    }

    // Baidu's tokens last 30 days, and asking for one each time doubled the round trips. Kept in memory, by a hash of the credential.
    private static readonly Dictionary<string, (string Token, DateTime Until)> Tokens = [];

    internal static async Task<string> Baidu(byte[] png, string credential, OcrProvider provider, CancellationToken cancel)
    {
        var id = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(credential)));
        for (var isRetry = false; ; isRetry = true)
        {
            var token = await BaiduToken(id, credential, cancel);
            var url = $"{provider.EndpointURL}{(provider.EndpointURL.Contains('?') ? '&' : '?')}access_token={Http.Encode(token)}";
            var body = "image=" + Uri.EscapeDataString(Convert.ToBase64String(png));
            var json = Json.TryParse(Encoding.UTF8.GetString(await Http.Send(Http.Post(url, body, "application/x-www-form-urlencoded"), provider.DisplayName, 25, cancel)));
            if (json.Object()?.Text("error_msg") is { Length: > 0 } error)
            {
                var code = json!["error_code"]?.ToString() ?? "";
                if (code is "110" or "111" && credential.Contains(':') && !isRetry) { lock (Tokens) Tokens.Remove(id); continue; } // the token was revoked or ended early
                var tag = code.Length > 0 ? $"[{code}] " : "";
                throw new PopException(L($"Baidu OCR returned an error: {tag}{error}", $"百度 OCR 返回错误：{tag}{error}"), 422);
            }
            var path = provider.ResponseJSONPath.Length > 0 ? provider.ResponseJSONPath : "words_result[].words";
            return JsonPath.Text(json, path) ?? throw new PopException(L($"No text parsed from Baidu OCR response. Check JSON path `{path}`.", $"百度 OCR 响应中未解析出文字，请检查字段路径 `{path}`"), 422);
        }
    }

    private static async Task<string> BaiduToken(string id, string credential, CancellationToken cancel)
    {
        if (credential.Split(':', 2) is not [var key, var secret]) return credential;
        lock (Tokens) if (Tokens.TryGetValue(id, out var known) && known.Until > DateTime.UtcNow) return known.Token;
        // In the body, not in the address, so that the secret does not end up in a log on the way.
        var body = $"grant_type=client_credentials&client_id={Http.Encode(key)}&client_secret={Http.Encode(secret)}";
        JsonNode? json = null;
        var reason = "";
        try { json = Json.TryParse(Encoding.UTF8.GetString(await Http.Send(Http.Post("https://aip.baidubce.com/oauth/2.0/token", body, "application/x-www-form-urlencoded"), "Baidu OCR", 25, cancel))); }
        catch (PopException e) when (e.Code is >= 400 and < 500) { reason = $" ({e.Message})"; }
        if (json.Object()?.Text("access_token") is not { Length: > 0 } token)
            throw new PopException(L($"Baidu OCR failed to obtain access_token{reason}. Check your API_KEY:SECRET_KEY.", $"百度 OCR 获取 access_token 失败{reason}，请核对 API_KEY:SECRET_KEY"), 401);
        var seconds = json!["expires_in"] is JsonValue value && value.TryGetValue(out double s) ? s : 0;
        lock (Tokens) Tokens[id] = (token, DateTime.UtcNow.AddSeconds(seconds - 3600));
        return token;
    }

    private static async Task<string> Custom(byte[] png, OcrProvider provider, CancellationToken cancel)
    {
        var key = Secrets.Read(provider.Id, provider.EndpointURL) ?? "";
        var body = Placeholder.Fill(provider.BodyTemplate, name => name switch { "image_base64" => Convert.ToBase64String(png), "api_key" => key, _ => null });
        var request = Http.Post(provider.EndpointURL, body, "application/json");
        if (provider.HttpMethod.Trim().Length > 0) request.Method = HttpMethod.Parse(provider.HttpMethod.Trim().ToUpperInvariant());
        Http.AddHeaders(request, provider.HeadersJSON, key);
        return Answer(Encoding.UTF8.GetString(await Http.Send(request, provider.DisplayName, 25, cancel)), provider.ResponseJSONPath);
    }

    /// The text at `path` in an answer, or all of an answer that is not JSON.
    internal static string Answer(string body, string path)
    {
        if (Json.TryParse(body) is not { } json) return body;
        return JsonPath.Text(json, path) ?? (path.Trim().Length == 0 ? body : throw JsonPath.NotFound(path.Trim(), json));
    }

    /// Runs a command the user wrote. Without a shell, like every other program here.
    internal static async Task<string> Command(byte[] png, OcrProvider provider, CancellationToken cancel, double seconds = 30)
    {
        using var folder = new TemporaryFolder();
        await File.WriteAllBytesAsync(folder.File("capture.png"), png, cancel);
        var words = CommandLine.Split(provider.CliCommandTemplate) ?? throw new PopException(L("The command template has an unclosed quote.", "命令模板中的引号没有成对。"));
        var program = Programs.Find(words.FirstOrDefault() ?? "") ?? throw new PopException(L("OCR command-line executable not found. Make sure it is installed and re-detect PATH in Settings › AI & Services.", "未找到 OCR 命令行程序，请确认已安装并在「AI 与服务」重新检测 PATH"), 404);
        var arguments = CliRunner.Render(provider.CliCommandTemplate, "", folder.File("capture.png")).Arguments;
        using var limit = CancellationTokenSource.CreateLinkedTokenSource(cancel);
        limit.CancelAfter(TimeSpan.FromSeconds(seconds));
        using var run = new ProgramRun(program, arguments, folder.Path, environment: new Dictionary<string, string> { ["POP_IMAGE_PATH"] = folder.File("capture.png") });
        try
        {
            var text = new StringBuilder();
            await foreach (var chunk in run.Chunks(limit.Token)) if (text.Length < 1_000_000) text.Append(chunk);
            var (code, error) = await run.Finish(limit.Token);
            if (code != 0 && text.ToString().Trim().Length == 0) throw new PopException(error.Length > 0 ? error : L($"OCR CLI failed (exit code {code}).", $"OCR CLI 执行失败（退出码 {code}）"), code);
            return text.ToString();
        }
        catch (OperationCanceledException) when (!cancel.IsCancellationRequested) { throw new PopException(L($"OCR command timed out (over {seconds:0}s).", $"OCR 命令执行超时（超过 {seconds:0} 秒）"), 408); }
    }
}
