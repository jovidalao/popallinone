using System.Diagnostics;
using System.Runtime.CompilerServices;
using System.Text;
using System.Text.Json.Nodes;

namespace PopAllInOne;

public sealed record ChatMessage(bool IsUser, string Text);

/// Asks an AI service over the network, in the dialect of OpenAI, Anthropic or Gemini.
public static class ApiRunner
{
    public static async IAsyncEnumerable<string> Stream(ApiProvider provider, IReadOnlyList<ChatMessage> messages, byte[]? image, [EnumeratorCancellation] CancellationToken cancel = default)
    {
        var key = Key(provider);
        // The size to which Anthropic scales a picture down anyway.
        var picture = provider.SupportsVision && image is not null ? AiImage.ForUpload(image, provider.ProtocolKind == ApiProtocol.Anthropic ? 2576 : null) : default((byte[] Data, string Type)?);
        using var limit = CancellationTokenSource.CreateLinkedTokenSource(cancel);
        void Wait() => limit.CancelAfter(TimeSpan.FromSeconds(120)); // for the next line, not for the whole answer
        Wait();
        using var response = await Guard(() => Http.Open(Request(provider, key, messages, picture), provider.DisplayName, limit.Token, Unreachable(provider)), provider, cancel);
        if (!response.IsSuccessStatusCode) throw Http.Failure(response, await response.Content.ReadAsStringAsync(limit.Token), provider.DisplayName);

        using var reader = new StreamReader(await response.Content.ReadAsStreamAsync(limit.Token));
        var (hasText, cutShort) = (false, default(string));
        while (await Guard(async () => await reader.ReadLineAsync(limit.Token), provider, cancel) is { } line)
        {
            Wait();
            if (!line.StartsWith("data:")) continue;
            var data = line[5..].Trim();
            if (data == "[DONE]") break;
            if (Json.TryParse(data) is not JsonObject json) continue;
            // Gateways and Anthropic report a failure in the middle as an event, after HTTP 200.
            if (json["error"] is { } error)
                throw new PopException(L($"{provider.DisplayName} returned an error: {error.Object()?.Text("message") ?? error.ToJsonString()}", $"{provider.DisplayName} 返回错误：{error.Object()?.Text("message") ?? error.ToJsonString()}"), 502);
            cutShort = CutShort(json, provider.ProtocolKind) ?? cutShort;
            foreach (var text in Texts(json, provider.ProtocolKind)) { hasText = true; yield return text; }
        }
        // Thrown after the text went out: a caller keeps what it shows, but never copies, replaces or saves half an answer as a whole one.
        if (cutShort is not null) throw new PopException(cutShort, 206);
        if (!hasText) throw new PopException(L($"{provider.DisplayName} returned an empty response. Check the model name \"{provider.Model}\" and Base URL.", $"{provider.DisplayName} 未返回任何内容，请检查模型名称「{provider.Model}」或 Base URL 是否正确。"), 204);
    }

    private static async Task<T> Guard<T>(Func<Task<T>> body, ApiProvider provider, CancellationToken cancel)
    {
        try { return await body(); }
        catch (OperationCanceledException) when (!cancel.IsCancellationRequested) { throw Http.TimedOut(provider.DisplayName, 120); }
        catch (IOException e) { throw new PopException(L($"The connection to {provider.DisplayName} was lost.", $"与 {provider.DisplayName} 的连接已中断。"), -1, e); }
    }

    private static string Unreachable(ApiProvider provider) => L($"Cannot connect to {provider.DisplayName} ({Recipient.Endpoint(provider.BaseURL)}). If using a local gateway, make sure Ollama or magpie is running.",
        $"无法连接 {provider.DisplayName}（{Recipient.Endpoint(provider.BaseURL)}）：若为本地服务，请确认 Ollama 或 magpie 已启动。");

    private static string Key(ApiProvider provider)
    {
        if (Secrets.Read(provider.Id, provider.BaseURL) is { } key) return key;
        if (!provider.RequiresAPIKey) return "";
        throw new PopException(Secrets.BoundElsewhere(provider.Id, provider.BaseURL) is { } bound
            ? L($"The saved API key for {provider.DisplayName} is bound to {bound}. Because the Base URL changed, the request was blocked. Re-save your key in Settings › AI & Services › AI.",
                $"{provider.DisplayName} 的密钥绑定于 {bound}，Base URL 已更改，为防泄露未发送请求。请在「设置 › AI 与服务 › AI 连接」中重新保存密钥。")
            : L($"No API key configured for {provider.DisplayName}. Add one in Settings › AI & Services › AI (stored in Windows Credential Manager).",
                $"尚未在「设置 › AI 与服务 › AI 连接」中为 {provider.DisplayName} 保存 API Key（存储于 Windows 凭据管理器）。"), 401);
    }

    private static IEnumerable<string> Texts(JsonObject json, ApiProtocol kind)
    {
        IEnumerable<string?> found = kind switch
        {
            ApiProtocol.OpenAI => [json["choices"].First()?["delta"].Object()?.Text("content")],
            ApiProtocol.Anthropic => json.Text("type") == "content_block_delta" ? [json["delta"].Object()?.Text("text")] : [],
            _ => (json["candidates"].First()?["content"].Object()?["parts"] as JsonArray ?? []).Select(p => p.Object()?.Text("text"))
        };
        return found.Where(t => !string.IsNullOrEmpty(t))!;
    }

    /// Why an event says that the answer is not whole, in words for the user. Null for every other event and for a normal end.
    internal static string? CutShort(JsonObject json, ApiProtocol kind)
    {
        var reason = kind switch
        {
            ApiProtocol.OpenAI => json["choices"].First()?.Text("finish_reason"),
            ApiProtocol.Anthropic => json["delta"].Object()?.Text("stop_reason"),
            _ => json["candidates"].First()?.Text("finishReason") ?? json["promptFeedback"].Object()?.Text("blockReason")
        };
        return reason switch
        {
            "length" or "max_tokens" or "model_context_window_exceeded" or "MAX_TOKENS" => L("The answer was cut off: the model reached its length limit. Try a shorter text or another model.", "回答不完整：已达到模型的长度上限。请缩短内容或换一个模型。"),
            "content_filter" or "refusal" or "SAFETY" or "RECITATION" or "BLOCKLIST" or "PROHIBITED_CONTENT" or "SPII" or "OTHER" => L("The service stopped this answer under its content rules.", "服务方按其内容规则中止了这次回答。"),
            _ => null
        };
    }

    /// The shipped models think before they answer unless told otherwise. What this app asks is short and waited for, so they are asked to think little.
    /// Any other model or address gets no extra field that it might refuse.
    private static void AddQuickAnswer(JsonObject body, ApiProvider provider)
    {
        if (ApiProvider.Defaults.FirstOrDefault(d => d.Id == provider.Id) is not { } shipped || shipped.Model != provider.Model || shipped.BaseURL != provider.BaseURL) return;
        switch (provider.Id)
        {
            case "api.openai": body["reasoning_effort"] = "low"; break;
            case "api.anthropic": body["output_config"] = new JsonObject { ["effort"] = "low" }; break;
            case "api.gemini": body["generationConfig"] = new JsonObject { ["thinkingConfig"] = new JsonObject { ["thinkingLevel"] = "low" } }; break;
            case "api.deepseek": body["thinking"] = new JsonObject { ["type"] = "disabled" }; break;
        }
    }

    internal static HttpRequestMessage Request(ApiProvider provider, string key, IReadOnlyList<ChatMessage> messages, (byte[] Data, string Type)? image)
    {
        JsonObject body;
        string path;
        JsonNode Message(ChatMessage m, bool withImage)
        {
            var data = withImage ? Convert.ToBase64String(image!.Value.Data) : "";
            var type = image?.Type;
            return provider.ProtocolKind switch
            {
                ApiProtocol.Gemini => new JsonObject
                {
                    ["role"] = m.IsUser ? "user" : "model",
                    ["parts"] = withImage ? new JsonArray(new JsonObject { ["inline_data"] = new JsonObject { ["mime_type"] = type, ["data"] = data } }, new JsonObject { ["text"] = m.Text }) : new JsonArray(new JsonObject { ["text"] = m.Text })
                },
                ApiProtocol.Anthropic when withImage => new JsonObject
                {
                    ["role"] = "user",
                    ["content"] = new JsonArray(new JsonObject { ["type"] = "image", ["source"] = new JsonObject { ["type"] = "base64", ["media_type"] = type, ["data"] = data } }, new JsonObject { ["type"] = "text", ["text"] = m.Text })
                },
                ApiProtocol.OpenAI when withImage => new JsonObject
                {
                    ["role"] = "user",
                    ["content"] = new JsonArray(new JsonObject { ["type"] = "text", ["text"] = m.Text }, new JsonObject { ["type"] = "image_url", ["image_url"] = new JsonObject { ["url"] = $"data:{type};base64,{data}" } })
                },
                _ => new JsonObject { ["role"] = m.IsUser ? "user" : "assistant", ["content"] = m.Text }
            };
        }
        var all = new JsonArray([.. messages.Select((m, i) => Message(m, i == 0 && m.IsUser && image is not null))]);
        switch (provider.ProtocolKind)
        {
            case ApiProtocol.Anthropic:
                // The limit counts what the model thinks too. Every current Claude model takes this much.
                (path, body) = ("messages", new() { ["model"] = provider.Model, ["max_tokens"] = 32_000, ["stream"] = true, ["messages"] = all });
                break;
            case ApiProtocol.Gemini:
                (path, body) = ($"models/{provider.Model}:streamGenerateContent?alt=sse", new() { ["contents"] = all });
                break;
            default:
                (path, body) = ("chat/completions", new() { ["model"] = provider.Model, ["stream"] = true, ["messages"] = all });
                break;
        }
        AddQuickAnswer(body, provider);
        return Authorized(Http.Post($"{provider.BaseURL.Trim().TrimEnd('/')}/{path}", body), provider, key);
    }

    /// The key of Gemini goes into a header, so that it never lands in an address or an error text.
    private static HttpRequestMessage Authorized(HttpRequestMessage request, ApiProvider provider, string key)
    {
        if (provider.ProtocolKind == ApiProtocol.Anthropic) request.Headers.Add("anthropic-version", "2023-06-01");
        if (key.Length > 0)
            request.Headers.TryAddWithoutValidation(provider.ProtocolKind switch { ApiProtocol.Anthropic => "x-api-key", ApiProtocol.Gemini => "x-goog-api-key", _ => "Authorization" }, provider.ProtocolKind == ApiProtocol.OpenAI ? "Bearer " + key : key);
        return request;
    }

    /// The models a service offers.
    public static async Task<List<string>> Models(ApiProvider provider, CancellationToken cancel = default)
    {
        if (!Http.IsAddress(provider.BaseURL)) throw new PopException(L("Invalid Base URL; must start with http:// or https://", "Base URL 无效，需以 http:// 或 https:// 开头"), 400);
        var json = Json.TryParse(Encoding.UTF8.GetString(await Http.Send(Authorized(Http.Get($"{provider.BaseURL.Trim().TrimEnd('/')}/models"), provider, Key(provider)), provider.DisplayName, 10, cancel, Unreachable(provider))));
        if (json.Object()?["data"] is JsonArray list) return [.. list.Select(m => m.Object()?.Text("id")).OfType<string>()];
        var all = (json.Object()?["models"] as JsonArray ?? []).OfType<JsonObject>().ToList();
        var chat = all.Where(m => m["supportedGenerationMethods"] is not JsonArray methods || methods.Any(x => x?.ToString() == "generateContent")).ToList();
        return [.. (chat.Count > 0 ? chat : all).Select(m => m.Text("name")).OfType<string>().Select(n => n.StartsWith("models/") ? n[7..] : n)];
    }

    public static async Task<string> Test(ApiProvider provider, CancellationToken cancel = default)
    {
        var (watch, answer) = (Stopwatch.StartNew(), new StringBuilder());
        await foreach (var chunk in Stream(provider, [new(true, "Reply with just OK.")], null, cancel)) if (answer.Length < 40) answer.Append(chunk);
        return CliRunner.Connected(watch.ElapsedMilliseconds, answer.ToString());
    }
}

public static class AiImage
{
    /// The picture must still be there when it is sent. A missing one fails the request, or an AI would be asked about a picture it never got.
    public static byte[]? Read(string? path)
    {
        if (path is null) return null;
        try { if (CaptureFiles.Read(path) is { Length: > 0 } png) return png; }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or System.Security.Cryptography.CryptographicException) { }
        throw new PopException(L("Screenshot is no longer available; please capture again", "截图已过期或被清理，请重新截图后再发送"), 410);
    }

    /// As a request carries it. A large PNG becomes a JPEG: Claude refuses pictures over 10 MB in Base64, and one of a whole screen gets there.
    public static (byte[] Data, string Type) ForUpload(byte[] png, int? maxEdge)
    {
        var size = Pixels.SizeOfPng(png);
        var (width, height) = (size.Width, size.Height);
        var edge = Math.Min(Math.Max(width, height), maxEdge ?? int.MaxValue);
        if (width == 0 || (png.Length <= 1_000_000 && edge == Math.Max(width, height))) return (png, "image/png");
        var picture = Pixels.Decode(png);
        var scale = (double)edge / Math.Max(width, height);
        // JPEG has no transparency: on white, or see-through parts turn black.
        return ((scale < 1 ? picture.Resized(Math.Max(1, (int)(width * scale)), Math.Max(1, (int)(height * scale))) : picture).OnWhite().EncodeJpeg(85), "image/jpeg");
    }
}

/// Who gets a text, and what goes there. Shown in the AI menu.
public static class Recipient
{
    public static string Endpoint(string baseUrl)
    {
        if (!Uri.TryCreate(baseUrl.Trim(), UriKind.Absolute, out var url) || url.Host.Length == 0) return L("Invalid endpoint URL", "接口地址无效");
        var place = url.Host.ToLowerInvariant() + (url.IsDefaultPort ? "" : ":" + url.Port);
        return url.IsLoopback || url.Host.EndsWith(".local") ? L($"Local service {place}", $"本机服务 {place}") : L($"Sends to {place}", $"发往 {place}");
    }

    /// The program runs here. Whether it then calls a server is up to it, so this never claims that it stays offline.
    public static string Cli(string program) => L($"Runs `{Path.GetFileName(program)}` locally (network access depends on that CLI)", $"本机运行 {Path.GetFileName(program)}，联网与否由它决定");

    public static string Material(string? text, bool hasImage) => string.Join(" · ", new[]
    {
        string.IsNullOrEmpty(text) ? null : L($"{text.Length} chars", $"文字 {text.Length} 字"), hasImage ? L("1 screenshot", "截图 1 张") : null
    }.OfType<string>());
}
