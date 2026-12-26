using System.Diagnostics;
using System.Text;
using System.Text.Json.Nodes;

namespace PopAllInOne;

public sealed record SearchHit(string Title, string Url, string Snippet)
{
    /// Null for anything but a web page: a result never opens a file or runs a script.
    public Uri? Link => Http.IsAddress(Url.Trim()) ? new(Url.Trim()) : null;
}

public sealed record SearchAnswer(string Query, string Engine, string? Summary, IReadOnlyList<SearchHit> Hits)
{
    /// As the result panel shows it, and as it is copied.
    public string Markdown
    {
        get
        {
            var sections = new List<string>();
            if (Summary?.Trim() is { Length: > 0 } summary) sections.Add($"### {L("Summary", "摘要")}\n{summary}");
            if (Hits.Count > 0) sections.Add(string.Join("\n\n", Hits.Select((h, i) => Line(h, i + 1))));
            return sections.Count > 0 ? string.Join("\n\n---\n\n", sections) : L($"No search results found for \"{Query}\".", $"未找到与「{Query}」相关的搜索结果。");
        }
    }

    private static string Line(SearchHit hit, int number)
    {
        var title = hit.Title.Replace('[', '(').Replace(']', ')').ReplaceLineEndings(" ").Trim() is { Length: > 0 } t ? t : hit.Url;
        var head = Http.IsAddress(hit.Url) ? $"{number}. [{title}]({hit.Url.Replace(" ", "%20").Replace("(", "%28").Replace(")", "%29")}) · `{new Uri(hit.Url).Host}`" : $"{number}. **{title}**";
        var snippet = hit.Snippet.ReplaceLineEndings("\n").Trim();
        return snippet.Length == 0 ? head : $"{head}\n{(snippet.Length > 280 ? snippet[..280] + "…" : snippet)}";
    }
}

public static class SearchService
{
    public static async Task<SearchAnswer> Search(string query, SearchEngine engine, CancellationToken cancel = default)
    {
        query = query.Trim();
        if (query.Length == 0) throw new PopException(L("Search query cannot be empty.", "搜索词不能为空"), 400);
        if (!engine.IsApi) throw new PopException(L($"\"{engine.DisplayName}\" is a web search engine. Open it in a browser instead.", $"「{engine.DisplayName}」是网页搜索引擎，请使用浏览器打开"), 400);
        if (engine.Problem is { } problem) throw new PopException(L($"\"{engine.DisplayName}\": {problem}", $"「{engine.DisplayName}」{problem}"), 428);
        var key = Secrets.Read(engine.Id, engine.Destination) ?? "";
        var url = engine.UrlTemplate.Trim();
        var request = engine.Kind switch
        {
            SearchKind.Firecrawl => Http.Post(url, new JsonObject { ["query"] = query, ["limit"] = engine.MaxResults }),
            SearchKind.Tavily => Http.Post(url, new JsonObject { ["query"] = query, ["search_depth"] = "basic", ["max_results"] = engine.MaxResults, ["include_answer"] = true }),
            SearchKind.Exa => Http.Post(url, new JsonObject { ["query"] = query, ["type"] = "auto", ["numResults"] = engine.MaxResults, ["contents"] = new JsonObject { ["highlights"] = true } }),
            SearchKind.Brave => Http.Get($"{url}{(url.Contains('?') ? '&' : '?')}q={Http.Encode(query)}&count={engine.MaxResults}"),
            SearchKind.Serper => Http.Post(url, new JsonObject { ["q"] = query, ["num"] = engine.MaxResults }),
            _ => Custom(query, key, engine)
        };
        if (key.Length > 0 && engine.Kind != SearchKind.CustomHTTP)
        {
            var (name, value) = engine.Kind switch
            {
                SearchKind.Exa => ("x-api-key", key), SearchKind.Brave => ("X-Subscription-Token", key), SearchKind.Serper => ("X-API-KEY", key), _ => ("Authorization", "Bearer " + key)
            };
            request.Headers.TryAddWithoutValidation(name, value);
        }
        return Parse(Encoding.UTF8.GetString(await Http.Send(request, engine.DisplayName, 25, cancel)), query, engine);
    }

    private static HttpRequestMessage Custom(string query, string key, SearchEngine engine)
    {
        var url = Placeholder.Fill(engine.UrlTemplate.Trim(), n => n switch { "query" => Http.Encode(query), "api_key" => key, _ => null });
        var request = engine.BodyTemplate.Trim().Length == 0 ? Http.Get(url)
            : Http.Post(url, Placeholder.Fill(engine.BodyTemplate.Trim(), n => n switch { "query" => Json.Escape(query), "api_key" => key, _ => null }), "application/json");
        Http.AddHeaders(request, engine.HeadersJSON, key);
        return request;
    }

    internal static SearchAnswer Parse(string body, string query, SearchEngine engine)
    {
        var json = Json.TryParse(body);
        if (engine.Kind == SearchKind.CustomHTTP) return ParseCustom(json, body, query, engine);
        var root = json as JsonObject ?? throw new PopException(L($"Failed to parse JSON returned by {engine.DisplayName}.", $"无法解析 {engine.DisplayName} 返回的 JSON"), 422);
        SearchAnswer Answer(string? summary, JsonNode? list, Func<JsonObject, (string? Title, string? Url, string? Snippet)> read) => new(query, engine.DisplayName, summary,
            [.. (list as JsonArray ?? []).OfType<JsonObject>().Select(read).Where(h => h.Title?.Length > 0 || h.Url?.Length > 0).Select(h => new SearchHit(h.Title ?? h.Url!, h.Url ?? "", h.Snippet ?? ""))]);
        static string? Start(string? text) => text is { Length: > 260 } ? text[..260] : text;
        switch (engine.Kind)
        {
            case SearchKind.Firecrawl:
                if (root["success"] is JsonValue ok && ok.TryGetValue(out bool isOk) && !isOk) throw new PopException(root.Text("error") ?? L("Firecrawl returned a failure status.", "Firecrawl 返回失败状态"), 422);
                // Version 2 has `data.web[]`, version 1 has `data[]`.
                var list = root["data"] is JsonObject kinds ? kinds["web"] is JsonArray { Count: > 0 } web ? web : kinds["news"] : root["data"];
                return Answer(null, list, e => (e.Text("title") ?? e["metadata"].Object()?.Text("title"), e.Text("url") ?? e["metadata"].Object()?.Text("sourceURL"),
                    e.Text("description") ?? e["metadata"].Object()?.Text("description") ?? Start(e.Text("markdown"))));
            case SearchKind.Tavily:
                return Answer(root.Text("answer"), root["results"], e => (e.Text("title"), e.Text("url"), e.Text("content")));
            case SearchKind.Exa:
                return Answer(null, root["results"], e => (e.Text("title"), e.Text("url"),
                    e["highlights"] is JsonArray { Count: > 0 } marks ? string.Join(" … ", marks.Select(m => m?.ToString())) : e.Text("summary") ?? Start(e.Text("text"))));
            case SearchKind.Brave:
                return Answer(null, root["web"].Object()?["results"], e => (e.Text("title"), e.Text("url"), e.Text("description") ?? (e["extra_snippets"] as JsonArray)?.FirstOrDefault()?.ToString()));
            default:
                var box = root["answerBox"].Object();
                return Answer(box?.Text("answer") ?? box?.Text("snippet") ?? root["knowledgeGraph"].Object()?.Text("description"), root["organic"], e => (e.Text("title"), e.Text("link") ?? e.Text("url"), e.Text("snippet")));
        }
    }

    private static SearchAnswer ParseCustom(JsonNode? json, string body, string query, SearchEngine engine)
    {
        var path = engine.ResponseJSONPath.Trim();
        SearchAnswer Whole(string? text) => new(query, engine.DisplayName, text?.Trim(), []);
        if (json is null) return Whole(body);
        var found = JsonPath.Find(json, path).ToList();
        if (found is [JsonArray list] && (list.Count == 0 || list.All(e => e is JsonObject)))
            return new(query, engine.DisplayName, null, [.. list.OfType<JsonObject>().Select(e =>
            {
                var url = e.Text("url") ?? e.Text("link") ?? e.Text("href") ?? "";
                return new SearchHit(e.Text("title") ?? e.Text("name") ?? url, url, e.Text("snippet") ?? e.Text("description") ?? e.Text("content") ?? e.Text("text") ?? "");
            }).Where(h => h.Title.Length > 0 || h.Url.Length > 0)]);
        if (JsonPath.Text(json, path) is { } text) return Whole(text);
        return path.Length > 0 ? throw JsonPath.NotFound(path, json) : Whole(body);
    }

    public static async Task<string> Test(SearchEngine engine, CancellationToken cancel = default)
    {
        var watch = Stopwatch.StartNew();
        var answer = await Search("Windows clipboard", engine, cancel);
        var ms = watch.ElapsedMilliseconds;
        static string Start(string text) => text.Length > 36 ? text[..36] + "…" : text;
        if (answer.Hits.Count > 0) return L($"Connected ({ms} ms): {answer.Hits.Count} results, first \"{Start(answer.Hits[0].Title)}\"", $"连接成功 ({ms} ms)：返回 {answer.Hits.Count} 条结果，首条「{Start(answer.Hits[0].Title)}」");
        return answer.Summary is { Length: > 0 } summary ? L($"Connected ({ms} ms): {Start(summary)}", $"连接成功 ({ms} ms)：{Start(summary)}")
            : L($"Connected ({ms} ms), 0 results returned for test query", $"连接成功 ({ms} ms)，本次查询返回 0 条结果");
    }
}
