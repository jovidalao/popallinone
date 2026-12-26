using System.Net;
using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace PopAllInOne;

/// An error whose text is written for the user.
public class PopException(string message, int code = 0, Exception? inner = null) : Exception(message, inner)
{
    /// Something has to be filled in on the page of that service first.
    public const int NeedsSettings = -2;
    public int Code { get; } = code;
}

public static class Http
{
    /// Redirects are never followed: a key in a header would go along to the new address.
    public static HttpClient Client { get; set; } = new(new SocketsHttpHandler
    {
        AllowAutoRedirect = false, AutomaticDecompression = DecompressionMethods.All, PooledConnectionLifetime = TimeSpan.FromMinutes(5), ConnectTimeout = TimeSpan.FromSeconds(15)
    })
    { Timeout = Timeout.InfiniteTimeSpan };

    public static HttpRequestMessage Post(string url, JsonNode body) => Post(url, body.ToJsonString(Json.Compact), "application/json");

    public static HttpRequestMessage Post(string url, string body, string contentType) => new(HttpMethod.Post, Address(url))
    {
        Content = new ByteArrayContent(Encoding.UTF8.GetBytes(body)) { Headers = { ContentType = MediaTypeHeaderValue.Parse(contentType) } }
    };

    public static HttpRequestMessage Get(string url) => new(HttpMethod.Get, Address(url));

    /// True for an absolute http(s) address with a host.
    public static bool IsAddress(string? url) =>
        Uri.TryCreate(url?.Trim(), UriKind.Absolute, out var uri) && uri.Scheme is "http" or "https" && uri.Host.Length > 0;

    private static Uri Address(string url) => IsAddress(url) ? new Uri(url.Trim())
        : throw new PopException(L("Invalid address. It must start with http:// or https://.", "接口地址无效，需以 http:// 或 https:// 开头"), 400);

    /// Percent-encodes everything but letters, digits and `-._~`, so that `C++` and `AT&T` survive.
    public static string Encode(string value) => Uri.EscapeDataString(value);

    /// The headers a user wrote as a JSON object, with `{{api_key}}` filled in.
    public static void AddHeaders(HttpRequestMessage request, string json, string key)
    {
        if (json.Trim().Length == 0) return;
        if (Json.TryParse(json) is not JsonObject headers || headers.Any(h => h.Value is not JsonValue v || v.GetValueKind() != JsonValueKind.String))
            throw new PopException(L("Invalid headers JSON. Provide a key-value object (e.g. {\"Authorization\": \"Bearer {{api_key}}\"}).", "请求头 JSON 格式有误，请填有效的键值对对象（如 {\"Authorization\": \"Bearer {{api_key}}\"}）"), 400);
        foreach (var (name, value) in headers)
        {
            var text = value!.GetValue<string>().Replace("{{api_key}}", key);
            if (name.Equals("Content-Type", StringComparison.OrdinalIgnoreCase))
            {
                if (request.Content is not null) request.Content.Headers.ContentType = MediaTypeHeaderValue.TryParse(text, out var type) ? type : null;
            }
            else if (!request.Headers.TryAddWithoutValidation(name, text))
                throw new PopException(L($"\"{name}\" is not a header that can be sent.", $"「{name}」不是可以发送的请求头"), 400);
        }
    }

    /// The body of a successful answer. Everything else becomes a `PopException` that names the service.
    public static async Task<byte[]> Send(HttpRequestMessage request, string service, double seconds, CancellationToken cancel = default, string? unreachable = null)
    {
        using var limit = CancellationTokenSource.CreateLinkedTokenSource(cancel);
        limit.CancelAfter(TimeSpan.FromSeconds(seconds));
        try
        {
            using var response = await Open(request, service, limit.Token, unreachable);
            var body = await response.Content.ReadAsByteArrayAsync(limit.Token);
            return response.IsSuccessStatusCode ? body : throw Failure(response, Encoding.UTF8.GetString(body), service);
        }
        catch (OperationCanceledException) when (!cancel.IsCancellationRequested) { throw TimedOut(service, seconds); }
    }

    /// Starts an answer that is read bit by bit. The caller checks the status and disposes of it.
    public static async Task<HttpResponseMessage> Open(HttpRequestMessage request, string service, CancellationToken cancel, string? unreachable = null)
    {
        try { return await Client.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, cancel); }
        catch (HttpRequestException e)
        {
            throw new PopException(e.HttpRequestError == HttpRequestError.SecureConnectionError
                ? L($"No secure connection to {service}. Check the date of this computer, your proxy, and the endpoint URL.", $"无法与 {service} 建立安全连接，请检查电脑的日期、代理和接口地址")
                : unreachable ?? L($"Cannot reach {service}. Check your network, proxy, or endpoint URL.", $"连不上 {service}，请检查网络、代理或接口地址"), -1, e);
        }
    }

    public static PopException TimedOut(string service, double seconds) =>
        new(L($"{service} did not answer within {seconds:0} seconds.", $"{service} 在 {seconds:0} 秒内没有响应"), 408);

    public static PopException Failure(HttpResponseMessage response, string body, string service)
    {
        var code = (int)response.StatusCode;
        if (code is >= 300 and < 400 && response.Headers.Location is { } location)
            return new(L($"{service} has moved to {location}. Enter that address instead.", $"{service} 已转到 {location}，请改填这个地址"), code);
        var detail = Reason(body);
        return new(L($"{service} request failed (HTTP {code}){(detail.Length > 0 ? ": " : "")}{detail}", $"{service} 请求失败（HTTP {code}）{(detail.Length > 0 ? "：" : "")}{detail}"), code);
    }

    /// What a service says went wrong, however it wraps it, else the start of the text.
    public static string Reason(string body)
    {
        if (Json.TryParse(body) is JsonObject json)
            foreach (var node in new[] { json["error"], json["message"], json["detail"] })
                if ((node as JsonObject is { } inner ? inner["message"] ?? inner["error"] : node) is JsonValue value && value.GetValueKind() == JsonValueKind.String) return value.GetValue<string>();
        return body.Trim() is { Length: > 300 } text ? text[..300] : body.Trim();
    }
}

/// Reads `data.text`, `choices[0].message.content` and `words_result[].words`.
public static class JsonPath
{
    public static string? Text(JsonNode? root, string path)
    {
        var found = Find(root, path).Select(Text).Where(t => t.Length > 0);
        return string.Join('\n', found) is { Length: > 0 } all ? all : null;
    }

    /// `a[0][1]` is read as `a[0].[1]`.
    public static IEnumerable<JsonNode?> Find(JsonNode? root, string path) => Walk(root, path.Trim().Replace("][", "].[").Split('.', StringSplitOptions.RemoveEmptyEntries));

    private static IEnumerable<JsonNode?> Walk(JsonNode? node, ReadOnlyMemory<string> path)
    {
        if (path.IsEmpty) return [node];
        var (head, rest) = (path.Span[0], path[1..]);
        if (head.IndexOf('[') is >= 0 and var open && head.EndsWith(']'))
        {
            var list = (open == 0 ? node : (node as JsonObject)?[head[..open]]) as JsonArray;
            var index = head[(open + 1)..^1].Trim();
            if (list is null) return [];
            return index.Length == 0 ? list.SelectMany(item => Walk(item, rest)) : int.TryParse(index, out var i) && i >= 0 && i < list.Count ? Walk(list[i], rest) : [];
        }
        return node switch
        {
            JsonObject map when map.TryGetPropertyValue(head, out var next) => Walk(next, rest),
            JsonArray items when int.TryParse(head, out var i) && i >= 0 && i < items.Count => Walk(items[i], rest),
            _ => []
        };
    }

    private static string Text(JsonNode? node) => node switch
    {
        JsonValue value => value.ToString(),
        JsonArray items => string.Join('\n', items.Select(Text).Where(t => t.Length > 0)),
        _ => ""
    };

    public static PopException NotFound(string path, JsonNode? root)
    {
        var keys = root is JsonObject map ? string.Join(", ", map.Select(p => p.Key).Order().Take(6)) : "";
        var hint = keys.Length > 0 ? L($" (top-level keys: {keys})", $"（顶层字段：{keys}）") : "";
        return new(L($"JSON path \"{path}\" not found in response{hint}.", $"响应中未找到 JSON 路径「{path}」{hint}"), 422);
    }
}
