using System.Globalization;
using System.Net.Http.Headers;
using System.Text;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;

namespace PopAllInOne;

/// Saves a text or a picture as a note. Apple Notes and Bear exist only on a Mac.
public static partial class Notes
{
    /// What the settings say about a target, and whether something can be saved there now.
    public static (string Label, bool IsReady) Readiness(NoteTarget target)
    {
        var folder = target.LocalDirectoryPath.Trim();
        (string, bool) Folder(string label) => Directory.Exists(Programs.Expand(folder)) ? (label, true) : (L("Folder Missing", "目录不存在"), false);
        switch (target.Kind)
        {
            case NoteKind.Obsidian when target.ObsidianWriteMode == ObsidianMode.VaultFile:
                return folder.Length > 0 ? Folder(L("Vault Direct", "Vault 直写"))
                    : Desktop.CanOpen("obsidian") ? (L("URI (No Folder)", "URI 协议（未选目录）"), true) : (L("Choose Vault Folder", "待选 Vault 目录"), false);
            case NoteKind.Obsidian:
                return Desktop.CanOpen("obsidian") ? (L("URI Scheme", "URI 协议"), true) : (L("Obsidian Not Installed", "未安装 Obsidian"), false);
            case NoteKind.Notion:
                return (Secrets.Has(target.Id), target.NotionId is not null) switch
                {
                    (true, true) => (L("API Ready", "API 就绪"), true),
                    (true, false) => (L("Page Link Needed", "待填页面链接"), false),
                    (false, true) => (L("Token Needed", "待保存密钥"), false),
                    _ => (L("Token & Link Needed", "待填密钥与链接"), false)
                };
            case NoteKind.Logseq:
                return folder.Length > 0 ? Folder(L("Graph Direct", "Graph 直写"))
                    : Desktop.CanOpen("logseq") ? (L("URI Scheme", "URI 协议"), true) : (L("Choose Folder or Install", "待选目录或安装"), false);
            case NoteKind.LocalMarkdown:
                return folder.Length > 0 ? Folder(L("Direct Write", "本地直写")) : (L("In Documents", "存入文档文件夹"), true);
            default:
                return (L("Only on a Mac", "仅限 Mac"), false);
        }
    }

    /// Returns what to tell the user.
    public static async Task<string> Save(Capture item, NoteTarget target, bool namesSource = true, SourceReference? source = null, DateTime? at = null, CancellationToken cancel = default)
    {
        var date = at ?? DateTime.Now;
        var text = item.Text?.Trim() ?? "";
        var png = item.Kind == PayloadKind.Image ? AiImage.Read(item.ImagePath) : null;
        if (text.Length == 0 && png is null) throw new PopException(L("No text or image available to save to notes.", "当前没有可写入笔记的文本或图片"));

        var time = date.ToString("yyyy-MM-dd HH:mm", CultureInfo.InvariantCulture);
        var from = !namesSource ? null : string.IsNullOrEmpty(item.AppName) ? L($"PopAllInOne Clip · {time}", $"PopAllInOne 摘录 · {time}") : L($"From {item.AppName} · {time}", $"来自 {item.AppName} · {time}");
        if (!namesSource || source?.Url is null) source = null;
        var line = from is null ? null : MarkdownSource(from, source);
        switch (target.Kind)
        {
            case NoteKind.Notion:
                var title = TextTransformations.Lines(text).Select(l => l.Trim()).FirstOrDefault(l => l.Length > 0) ?? L($"PopAllInOne Screenshot · {time}", $"PopAllInOne 截图摘录 · {time}");
                return await Notion.Save(text, png, title, from, source, target, cancel);
            case NoteKind.Obsidian when target.ObsidianWriteMode == ObsidianMode.Uri || target.LocalDirectoryPath.Trim().Length == 0:
                OpenObsidian(target, ("name", WithoutEnding(Render(target.RelativeNotePathTemplate, date))), ("content", "\n" + Entry(text, null, line, false, target.DefaultTag)), ("append", "true"));
                if (png is null) return L("Saved to Obsidian via URI", "已通过 URI 存入 Obsidian");
                Desktop.CopyPicture(png);
                return L("Opened Obsidian (screenshot copied, press Ctrl+V to paste)", "已唤起 Obsidian（截图已复制，可按 Ctrl+V 粘贴）");
            case NoteKind.Logseq when target.LocalDirectoryPath.Trim().Length == 0:
                if (!Desktop.CanOpen("logseq") || text.Length == 0) throw NoFolder("Logseq"); // a link cannot carry a picture
                Desktop.Open(Link("logseq://x-callback-url/quickCapture", ("page", "TODAY"), ("append", "true"), ("content", line is null ? text : $"{text}\n{line}")));
                return L("Saved to Logseq today's journal", "已存入 Logseq 今日日志");
            case NoteKind.Obsidian or NoteKind.Logseq or NoteKind.LocalMarkdown:
                return SaveFile(text, png, line, date, target);
            default:
                throw new PopException(L($"{target.DisplayName} exists only on a Mac.", $"{target.DisplayName} 只有 Mac 版"));
        }
    }

    // MARK: Files

    private static string FolderOf(NoteTarget target)
    {
        var folder = target.LocalDirectoryPath.Trim();
        if (folder.Length == 0 && target.Kind == NoteKind.LocalMarkdown) return Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments);
        return folder.Length > 0 ? folder : throw NoFolder(target.DisplayName);
    }

    private static PopException NoFolder(string tool) => new(L($"Choose a local vault folder for {tool} in Settings › AI & Services › Notes.", $"请先在「设置 › AI 与服务 › 笔记同步」为 {tool} 选择本地知识库目录"), PopException.NeedsSettings);

    private static string SaveFile(string text, byte[]? png, string? line, DateTime date, NoteTarget target)
    {
        var isOutline = target.Kind == NoteKind.Logseq;
        var folder = FolderOf(target);
        var note = FilePath(folder, target.RelativeNotePathTemplate.Trim() is { Length: > 0 } own ? own : isOutline ? "journals/{{date_underscore}}.md" : "", date);
        string? picture = null;
        if (png is not null)
        {
            var place = isOutline ? "assets" : "Attachments";
            var name = $"PopAllInOne_{date.ToString("yyyyMMdd_HHmmss", CultureInfo.InvariantCulture)}_{Guid.NewGuid().ToString("N")[..4]}.png";
            var path = Path.Combine(Path.GetFullPath(Programs.Expand(folder)), place, name);
            CaptureFiles.WriteWhole(path, png);
            // A link is read from where the note is, not from the top folder.
            picture = target.Kind == NoteKind.Obsidian ? $"![[{name}]]" : $"![PopAllInOne]({Path.GetRelativePath(Path.GetDirectoryName(note)!, path).Replace('\\', '/').Replace(" ", "%20")})";
        }
        Append(Entry(text, picture, line, isOutline, target.DefaultTag), note, isOutline);
        return L($"Saved to {target.DisplayName} ({Path.GetFileName(note)})", $"已静默存入 {target.DisplayName}（{Path.GetFileName(note)}）");
    }

    /// The name of a note with the date filled in.
    public static string Render(string template, DateTime date)
    {
        string On(string format) => date.ToString(format, CultureInfo.InvariantCulture);
        return (template.Trim() is { Length: > 0 } own ? own : "Daily/{{date}}.md").Replace('\\', '/')
            .Replace("{{date}}", On("yyyy-MM-dd")).Replace("{{date_underscore}}", On("yyyy_MM_dd")).Replace("{{year}}", On("yyyy")).Replace("{{month}}", On("yyyy-MM")).Trim();
    }

    private static string WithoutEnding(string name) => Ending().Replace(name, "");

    /// Why nothing may be written to this name, or null. Only notes inside the folder: a template from someone else must not reach a startup folder or a hidden setting.
    public static string? Problem(string template, DateTime date)
    {
        var name = Render(template, date);
        var parts = name.Split('/');
        var reason = parts[0].Length == 0 || parts[0].StartsWith('~') || name.Contains(':') ? L("absolute paths are not allowed", "禁止使用绝对路径")
            : parts.Any(p => p.Length == 0 || p.StartsWith('.') || p.EndsWith('.') || p.EndsWith(' ')) ? L("'..' and hidden folders or files are not allowed", "禁止包含 .. 或隐藏目录/文件")
            : parts.Any(p => p.AsSpan().IndexOfAny("<>\"|?*") >= 0 || p.Any(char.IsControl) || Reserved().IsMatch(p)) ? L("Windows does not allow this name", "Windows 不允许这个名称")
            : !Ending().IsMatch(name) && !name.EndsWith(".txt", StringComparison.OrdinalIgnoreCase) ? L("file extension must be .md or .txt", "文件后缀需为 .md 或 .txt") : null;
        return reason is null ? null : L($"Unsafe relative note path ({reason}). Only .md or .txt files inside the vault folder are allowed.", $"笔记相对路径不安全（{reason}），仅允许知识库目录内的 .md / .txt 路径");
    }

    public static string FilePath(string folder, string template, DateTime date)
    {
        if (Problem(template, date) is { } problem) throw new PopException(problem);
        return Path.GetFullPath(Path.Combine(Programs.Expand(folder), Render(template, date)));
    }

    /// Adds to the end and never rewrites a note, so that one it cannot read is not lost.
    internal static void Append(string entry, string path, bool isOutline)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        using var file = new FileStream(path, FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.ReadWrite | FileShare.Delete);
        var start = new byte[2];
        var encoding = file.ReadAtLeast(start, 2, throwOnEndOfStream: false) < 2 ? Encoding.UTF8 : start switch { [0xFF, 0xFE] => Encoding.Unicode, [0xFE, 0xFF] => Encoding.BigEndianUnicode, _ => Encoding.UTF8 };
        var tail = new byte[Math.Min(file.Length, 8)];
        file.Seek(-tail.Length, SeekOrigin.End);
        file.ReadExactly(tail);
        var end = encoding.GetString(tail).Replace("\r", "");
        var before = file.Length > 0 ? end.EndsWith("\n\n") ? "" : end.EndsWith('\n') ? "\n" : "\n\n" : isOutline ? "" : $"# {Path.GetFileNameWithoutExtension(path)}\n\n";
        file.Write(encoding.GetBytes(before + entry + "\n"));
    }

    // MARK: Wording

    private static string CleanTag(string tag) => tag.Trim('#', ' ', '\t', '\r', '\n');

    public static string Entry(string text, string? picture, string? source, bool isOutline, string tag)
    {
        tag = CleanTag(tag) is { Length: > 0 } clean ? " #" + clean : "";
        var lines = TextTransformations.Lines(text);
        List<string> all = [];
        if (isOutline)
        {
            if (text.Length > 0) all.AddRange(lines.Select((l, i) => i == 0 ? $"- {l}{tag}" : "  " + l));
            if (picture is not null) all.Add(text.Length > 0 ? "  " + picture : $"- {picture}{tag}");
            if (source is not null) all.Add($"  *{source}*");
        }
        else
        {
            if (picture is not null) all.Add(picture);
            if (text.Length > 0) all.AddRange(lines.Select(l => "> " + l));
            if (source is not null) all.Add($"> — *{source}*{tag}");
            else if (tag.Length > 0) all.Add(tag.Trim());
        }
        return string.Join('\n', all);
    }

    /// `[title](address) · From Edge · time`.
    private static string MarkdownSource(string plain, SourceReference? source)
    {
        if (source?.Url is not { } url) return plain;
        var title = (source.Title ?? url.Host).Replace('[', '(').Replace(']', ')').ReplaceLineEndings(" ");
        return $"[{title}]({url.AbsoluteUri.Replace("(", "%28").Replace(")", "%29")}) · {plain}";
    }

    private static string Link(string address, params (string Name, string Value)[] query) => $"{address}?{string.Join('&', query.Select(q => $"{q.Name}={Http.Encode(q.Value)}"))}";

    private static void OpenObsidian(NoteTarget target, params (string, string)[] query)
    {
        if (!Desktop.CanOpen("obsidian"))
            throw target.LocalDirectoryPath.Trim().Length == 0 ? NoFolder(L("Obsidian (or install the Obsidian app first)", "Obsidian（或先安装 Obsidian 客户端）")) : new PopException(L("Obsidian is not installed on this PC.", "未检测到已安装的 Obsidian 客户端"));
        var link = Link("obsidian://new", target.ObsidianVaultName.Trim() is { Length: > 0 } vault ? [("vault", vault), .. query] : query);
        // Windows starts the program with the link as its argument, and an argument ends at 32,767 characters.
        if (link.Length > 30_000) throw NoFolder(L("Obsidian (the text is too long for URI mode)", "Obsidian（内容过长，URI 模式无法承载）"));
        Desktop.Open(link);
    }

    // MARK: Web pages

    /// Tools that take a whole article. For the others a link is saved as a passage.
    public static bool TakesArticles(NoteTarget target) => target.Kind is NoteKind.Obsidian or NoteKind.LocalMarkdown;

    /// Each article becomes a note of its own.
    public static string Save(WebArticle article, NoteTarget target, DateTime? at = null)
    {
        if (!TakesArticles(target))
            throw new PopException(L($"{target.DisplayName} does not support full-page clipping yet (selected passages work). Hover over Save to switch to Obsidian or Local Markdown.",
                $"{target.DisplayName} 暂不支持整页收藏（选中段落可以），请悬停在「收藏」按钮上切换到 Obsidian 或本地 Markdown"));
        var date = at ?? DateTime.Now;
        var isObsidian = target.Kind == NoteKind.Obsidian;
        var (name, document) = (FileName(article.Title, date), Document(article, target.DefaultTag, date));
        if (isObsidian && (target.ObsidianWriteMode == ObsidianMode.Uri || target.LocalDirectoryPath.Trim().Length == 0))
        {
            OpenObsidian(target, ("file", $"Clippings/{name}"), ("content", document));
            return L($"Saved clip \"{name}\" in Obsidian", $"已在 Obsidian 新建收藏「{name}」");
        }
        // Obsidian's own clipper uses Clippings in the top folder. Local notes keep it beside the note of the day.
        var root = FolderOf(target);
        var daily = Render(target.RelativeNotePathTemplate, date);
        var folder = isObsidian || !daily.Contains('/') ? "Clippings" : daily[..daily.LastIndexOf('/')] + "/Clippings";
        var (unique, path) = (name, FilePath(root, $"{folder}/{name}.md", date));
        for (var n = 2; File.Exists(path); n++) path = FilePath(root, $"{folder}/{unique = $"{name} {n}"}.md", date);
        CaptureFiles.WriteWhole(path, Encoding.UTF8.GetBytes(document));

        // One line in the note of the day, which would otherwise fill up with whole articles.
        var link = isObsidian ? $"[[{unique}]]" : $"[{unique}](Clippings/{Http.Encode(unique)}.md)";
        var tag = CleanTag(target.DefaultTag) is { Length: > 0 } clean ? " #" + clean : "";
        Append(L($"- Saved {link}{tag}", $"- 收藏 {link}{tag}"), FilePath(root, target.RelativeNotePathTemplate, date), false);
        return L($"Saved to {target.DisplayName} ({folder}/{unique}.md)", $"已收藏到 {target.DisplayName}（{folder}/{unique}.md）");
    }

    /// In the shape that Obsidian's own clipper writes.
    internal static string Document(WebArticle article, string tag, DateTime date)
    {
        static string Quoted(string value) => "\"" + value.Replace("\\", "\\\\").Replace("\"", "\\\"").ReplaceLineEndings(" ") + "\"";
        List<string> lines = ["---", $"title: {Quoted(article.Title)}", $"source: {Quoted(article.Url)}"];
        if (article.Byline.Length > 0) lines.Add($"author: {Quoted(article.Byline)}");
        if (article.Published.Length > 0) lines.Add($"published: {Quoted(article.Published)}");
        lines.Add($"created: {date.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture)}");
        if (article.Excerpt.Length > 0) lines.Add($"description: {Quoted(article.Excerpt)}");
        if (CleanTag(tag) is { Length: > 0 } clean) lines.AddRange(["tags:", $"  - {Quoted(clean)}"]);
        lines.AddRange(["---", ""]);
        if (article.LeadImage.Length > 0 && !article.Markdown.Contains(article.LeadImage)) lines.AddRange([$"![]({article.LeadImage})", ""]);
        return string.Join('\n', lines) + "\n" + article.Markdown + "\n";
    }

    /// A name that Windows, Obsidian and its links all accept.
    internal static string FileName(string title, DateTime date)
    {
        var name = string.Join(' ', Banned().Split(title).SelectMany(p => p.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries))).TrimStart('.', ' ');
        name = TextTransformations.Head(name, 80).TrimEnd('.', ' ');
        if (name.Length == 0) name = L("Web Clip ", "网页收藏 ") + date.ToString("yyyy-MM-dd HHmmss", CultureInfo.InvariantCulture);
        return Reserved().IsMatch(name) ? "_" + name : name;
    }

    [GeneratedRegex(@"\.(md|markdown)$", RegexOptions.IgnoreCase)] private static partial Regex Ending();
    // Devices, with any ending: "con.md" is the console.
    [GeneratedRegex(@"^(con|prn|aux|nul|conin\$|conout\$|(com|lpt)[0-9¹²³])\s*(\.|$)", RegexOptions.IgnoreCase)] private static partial Regex Reserved();
    [GeneratedRegex("""[/\\:*?"<>|#^\[\]{}\p{Cc}]""")] private static partial Regex Banned();
}

/// Version 2025-09-03 of Notion's interface: a database holds data sources.
public static class Notion
{
    private static (string Token, string Id) Access(NoteTarget target) =>
        (Secrets.Read(target.Id) is { Length: > 0 } token ? token : throw new PopException(L("Notion Integration Token is not configured. Save your token and page link in Settings › AI & Services › Notes.", "尚未配置 Notion Integration Token，请在「设置 › AI 与服务 › 笔记同步」中填写密钥与页面链接"), PopException.NeedsSettings),
            target.NotionId ?? throw new PopException(L("Invalid Notion page or database link. Paste a Notion link containing a 32-character ID.", "无效的 Notion 页面或数据库链接（请粘贴包含 32 位 ID 的 Notion 链接）"), PopException.NeedsSettings));

    public static async Task<string> Test(NoteTarget target, CancellationToken cancel = default)
    {
        var (token, id) = Access(target);
        var isDatabase = target.NotionTargetMode == NotionMode.DatabaseCreate;
        try
        {
            if (isDatabase) await Source(id, token, cancel);
            else await Ask(HttpMethod.Get, $"pages/{id}", token, null, cancel);
        }
        catch (PopException e) when (e.Code is 401 or 403 or 404)
        {
            throw new PopException(L($"{e.Message} (make sure this Integration is connected in the page's top-right Connections menu)", $"{e.Message}（请确认已在页面右上角 Connections 授权该 Integration）"), e.Code, e);
        }
        return isDatabase ? L("Connected to Notion (database ready)", "Notion 连接成功（数据库已就绪）") : L("Connected to Notion (page ready)", "Notion 连接成功（页面已就绪）");
    }

    internal static async Task<string> Save(string text, byte[]? png, string title, string? from, SourceReference? source, NoteTarget target, CancellationToken cancel)
    {
        var (token, id) = Access(target);
        var blocks = Blocks(text, from, source);
        // The target first: a wrong link should not leave an uploaded picture behind.
        var database = target.NotionTargetMode == NotionMode.DatabaseCreate ? await Source(id, token, cancel) : default;
        if (png is not null)
            blocks.Insert(0, new JsonObject { ["object"] = "block", ["type"] = "image", ["image"] = new JsonObject { ["type"] = "file_upload", ["file_upload"] = new JsonObject { ["id"] = await Upload(png, token, cancel) } } });
        if (database.Id is null)
        {
            await Ask(HttpMethod.Patch, $"blocks/{id}/children", token, new JsonObject { ["children"] = blocks }, cancel);
            return L("Appended to Notion page", "已同步追加到 Notion 页面");
        }
        await Ask(HttpMethod.Post, "pages", token, new JsonObject
        {
            ["parent"] = new JsonObject { ["type"] = "data_source_id", ["data_source_id"] = database.Id },
            ["properties"] = new JsonObject { [database.Title] = new JsonObject { ["title"] = new JsonArray(Rich(TextTransformations.Head(title, 120))) } },
            ["children"] = blocks
        }, cancel);
        return L("Created clip in Notion database", "已在 Notion 数据库新建摘录");
    }

    private static async Task<JsonObject> Ask(HttpMethod method, string path, string token, JsonNode? body, CancellationToken cancel, HttpContent? file = null)
    {
        using var request = new HttpRequestMessage(method, $"https://api.notion.com/v1/{path}");
        request.Headers.Authorization = new("Bearer", token);
        request.Headers.Add("Notion-Version", "2025-09-03");
        request.Content = file ?? (body is null ? null : new StringContent(body.ToJsonString(Json.Compact), Encoding.UTF8, "application/json"));
        return Json.TryParse(Encoding.UTF8.GetString(await Http.Send(request, "Notion", file is null ? 15 : 60, cancel))) as JsonObject ?? [];
    }

    /// Where a new entry goes, and the name of its title. A link to a database means its first data source; an id may name a data source itself.
    private static async Task<(string Id, string Title)> Source(string id, string token, CancellationToken cancel)
    {
        PopException? notDatabase = null;
        var source = id;
        try { source = (await Ask(HttpMethod.Get, $"databases/{id}", token, null, cancel))["data_sources"] is JsonArray { Count: > 0 } all && all[0]?["id"]?.GetValue<string>() is { } first ? first : id; }
        catch (PopException e) when (e.Code is 400 or 404) { notDatabase = e; }
        try
        {
            var properties = (await Ask(HttpMethod.Get, $"data_sources/{source}", token, null, cancel))["properties"] as JsonObject ?? [];
            return (source, properties.FirstOrDefault(p => p.Value?["type"]?.GetValue<string>() == "title").Key ?? "Name");
        }
        catch (PopException) when (notDatabase is not null) { throw notDatabase; }
    }

    private static async Task<string> Upload(byte[] png, string token, CancellationToken cancel)
    {
        var (data, type) = AiImage.ForUpload(png, null);
        var name = type == "image/png" ? "screenshot.png" : "screenshot.jpg";
        var made = await Ask(HttpMethod.Post, "file_uploads", token, new JsonObject { ["filename"] = name, ["content_type"] = type }, cancel);
        var id = made["id"]?.GetValue<string>() ?? throw new PopException(L("Unexpected answer from Notion", "Notion 返回的内容异常"));
        // Written by hand: .NET leaves out the quotes that some servers insist on.
        var boundary = $"PopAllInOne-{Guid.NewGuid():N}";
        byte[] body = [.. Encoding.UTF8.GetBytes($"--{boundary}\r\nContent-Disposition: form-data; name=\"file\"; filename=\"{name}\"\r\nContent-Type: {type}\r\n\r\n"), .. data, .. Encoding.UTF8.GetBytes($"\r\n--{boundary}--\r\n")];
        await Ask(HttpMethod.Post, $"file_uploads/{id}/send", token, null, cancel, new ByteArrayContent(body) { Headers = { ContentType = MediaTypeHeaderValue.Parse($"multipart/form-data; boundary={boundary}") } });
        return id;
    }

    private static JsonObject Rich(string text, string? link = null, bool isQuiet = false)
    {
        JsonObject content = new() { ["content"] = text };
        if (link is not null) content["link"] = new JsonObject { ["url"] = link };
        JsonObject rich = new() { ["type"] = "text", ["text"] = content };
        if (isQuiet) rich["annotations"] = new JsonObject { ["italic"] = true, ["color"] = "gray" };
        return rich;
    }

    /// Notion takes 2000 characters in one piece of text, and 100 blocks at once.
    private static JsonArray Blocks(string text, string? from, SourceReference? source)
    {
        JsonArray blocks = [];
        while (text.Length > 0)
        {
            var part = TextTransformations.Head(text, 1900);
            text = text[part.Length..];
            blocks.Add(new JsonObject { ["object"] = "block", ["type"] = "quote", ["quote"] = new JsonObject { ["rich_text"] = new JsonArray(Rich(part)) } });
        }
        if (blocks.Count > 97) throw new PopException(L("Content exceeds Notion's single-write block limit and was not saved. Clip in smaller sections.", "内容过长（超过 Notion 单次写入上限），未保存，请分段摘录"));
        if (from is not null)
        {
            JsonArray line = source?.Url is { } url ? [Rich(TextTransformations.Head(source.Title ?? url.Host, 300), url.AbsoluteUri, true), Rich(" · ", null, true), Rich(from, null, true)] : [Rich(from, null, true)];
            blocks.Add(new JsonObject { ["object"] = "block", ["type"] = "paragraph", ["paragraph"] = new JsonObject { ["rich_text"] = line } });
        }
        blocks.Add(new JsonObject { ["object"] = "block", ["type"] = "divider", ["divider"] = new JsonObject() });
        return blocks;
    }
}

/// The article of a web page, as `Clip.Script` finds it.
public sealed record WebArticle(string Title, string Byline, string Published, string Excerpt, string LeadImage, string Url, string Markdown, int TextLength);

public static class Clip
{
    /// A selection that is exactly one link to a web page.
    public static Uri? LinkIn(string? selection) => selection?.Trim() is { Length: > 0 } link && !link.Any(char.IsWhiteSpace) && Http.IsAddress(link) ? new(link) : null;

    /// https://github.com/kepano/defuddle, release 0.19.13, unchanged. It finds the article and writes it as Markdown, formulas included.
    public static string Reader => Resource("defuddle.js");

    private static string Resource(string name)
    {
        using StreamReader reader = new(typeof(Clip).Assembly.GetManifestResourceStream(name)!);
        return reader.ReadToEnd();
    }

    /// `parse()`, never `parseAsync()`: that one may send the address of the page to other services.
    public const string Script = """
        (() => {
          const page = new Defuddle(document, { url: location.href, separateMarkdown: true, useAsync: false }).parse();
          const body = new DOMParser().parseFromString(page.content || '', 'text/html').body;
          const abs = (u) => { try { return new URL(u, document.baseURI).href; } catch (e) { return ''; } };
          return JSON.stringify({
            title: (page.title || document.title || '').trim(),
            byline: page.author || '',
            published: page.published || '',
            excerpt: page.description || '',
            leadImage: page.image ? abs(page.image) : '',
            url: location.href,
            markdown: (page.contentMarkdown || '').trim(),
            textLength: body.textContent.trim().length
          });
        })()
        """;

    public static WebArticle? Read(string? json) => Json.TryParse(json ?? "") is JsonObject found ? Json.Read<WebArticle>(found.ToJsonString()) : null;
}
