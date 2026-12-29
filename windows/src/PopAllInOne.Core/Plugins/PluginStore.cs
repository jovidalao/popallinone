using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;

namespace PopAllInOne;

/// Where a plugin that is to be installed came from; shown in the review window.
public abstract record PluginOrigin(Words Badge)
{
    public sealed record Workshop() : PluginOrigin(new Words("Plugins", "插件"));
    public sealed record Selection() : PluginOrigin(new Words("Text Selection", "划选内容"));
    public sealed record BackupFile() : PluginOrigin(new Words("Backup Import", "配置备份"));
    public sealed record Directory() : PluginOrigin(new Words("Plugin Directory", "插件商店"));
    public sealed record LocalFile(string Name, bool IsDownloaded) : PluginOrigin(IsDownloaded ? new Words("Downloaded File", "下载的文件") : new Words("Local File", "本地文件"));
    public sealed record Agent(string Client) : PluginOrigin(new Words($"AI Agent ({Client})", $"AI 助手（{Client}）"));
}

/// The installed plugins, what the user entered for them and which source the user approved.
public sealed class PluginStore
{
    /// A file in the folder that was not loaded, and why. `Plugin` is set if only the user's approval is missing.
    public sealed record Unread(string File, string Reason, Plugin? Plugin);

    public IReadOnlyList<Plugin> All { get; private set; } = [];
    public IReadOnlyList<Unread> Unreadable { get; private set; } = [];
    /// Those that work on this computer.
    public IEnumerable<Plugin> Usable => All.Where(p => p.Obstacle is null);
    public event Action? Changed;

    private static string OptionsFile => Path.Combine(AppPaths.Plugins, "options.json");
    private static string ApprovedFile => Path.Combine(AppPaths.Plugins, "approved.json");
    /// Starts the name under which a version that nobody approved yet is tested. No plugin can have it.
    public const string DraftPrefix = "_draft-";

    /// The hash of each source the user approved. Every other file waits for a review: an AI agent can write to the folder too.
    /// ponytail: a plain file, like the settings, which could start a program as well. It stops mistakes, not malware made for this app.
    private Dictionary<string, string> approved = ReadFile<Dictionary<string, string>>(ApprovedFile) ?? [];
    private Dictionary<string, Dictionary<string, string>> options = ReadFile<Dictionary<string, Dictionary<string, string>>>(OptionsFile) ?? [];
    private readonly SemaphoreSlim gate = new(1);

    private static T? ReadFile<T>(string path) where T : class
    {
        try { return File.Exists(path) ? Json.Read<T>(File.ReadAllText(path)) : null; }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or JsonException) { return null; }
    }

    public Plugin? Find(string id) => All.FirstOrDefault(p => p.Id == id);
    public static string DataFolder(string id) => Path.Combine(AppPaths.PluginData, id);
    public static string FileOf(string id) => Path.Combine(AppPaths.Plugins, id + ".paio");

    public async Task Load()
    {
        await gate.WaitAsync();
        try { await Reload(); }
        finally { gate.Release(); }
        Changed?.Invoke();
    }

    private async Task Reload()
    {
        Directory.CreateDirectory(AppPaths.Plugins);
        // From a test that was open when the app was closed.
        if (Directory.Exists(AppPaths.PluginData)) foreach (var draft in Directory.GetDirectories(AppPaths.PluginData, DraftPrefix + "*")) DeleteFolder(draft);
        var files = Directory.GetFiles(AppPaths.Plugins, "*.paio").Order(StringComparer.OrdinalIgnoreCase).ToList();
        IReadOnlyList<PluginReader.Reading> readings;
        // Checked like a new install, because another program can change a file.
        try { readings = await PluginReader.Files(files); }
        catch (PopException error) { (All, Unreadable) = ([], [.. files.Select(f => new Unread(Path.GetFileName(f), error.Message, null))]); return; }
        List<Plugin> loaded = [];
        List<Unread> unread = [];
        foreach (var (path, reading) in files.Zip(readings))
        {
            var name = Path.GetFileName(path);
            if (reading.Plugin is not { } plugin) unread.Add(new(name, reading.Reason, null));
            // A second file with this ID could never be deleted.
            else if (!name.Equals(plugin.Id + ".paio", StringComparison.OrdinalIgnoreCase)) unread.Add(new(name, L($"The file must be named {plugin.Id}.paio", $"文件名应为 {plugin.Id}.paio"), null));
            else if (approved.GetValueOrDefault(plugin.Id) != plugin.Hash) unread.Add(new(name, L("Added or changed outside PopAllInOne. Review it before you use it.", "由其他程序添加或修改，审核后才能使用"), plugin));
            else loaded.Add(plugin);
        }
        (All, Unreadable) = (loaded, unread);
    }

    /// Only the review window calls this, once the user has approved the source.
    /// `keepsUserData`: what the user entered for the installed version, and what that stored, is meant for the new one too.
    public async Task Install(Plugin plugin, bool replacing = false, bool keepsUserData = false)
    {
        // Read again, so that nothing but a whole and valid file is ever stored.
        var reading = await PluginReader.Source(plugin.RawSource);
        if (reading.Plugin is not { } now || now.Id != plugin.Id || now.Hash != plugin.Hash) throw new PopException(reading.Errors.Count > 0 ? reading.Reason : L("The plugin could not be read", "插件无法读取"));
        await gate.WaitAsync();
        try
        {
            var old = Find(plugin.Id);
            if (old is not null && !replacing)
                throw new PopException(L($"A plugin with ID \"{plugin.Id}\" is already installed. Change `id` or `name` before installing.", $"已存在相同 ID 的插件（{plugin.Id}），未覆盖。请修改插件的 id 或 name 后再安装。"), 409);
            if (old is not null && old.Hash != plugin.Hash)
            {
                if (keepsUserData) DeleteSecrets(old, [.. plugin.Options.Where(o => o.Kind == PluginInputKind.Secret).Select(o => o.Key)]);
                else Forget(old); // another author can use the same ID
            }
            else if (old is null && !keepsUserData) Forget(plugin); // left by a file that was not loaded, or was deleted outside the app
            Directory.CreateDirectory(AppPaths.Plugins);
            WriteFile(ApprovedFile, Json.Write(approved = new(approved) { [plugin.Id] = plugin.Hash }));
            WriteFile(FileOf(plugin.Id), plugin.RawSource.Trim() + "\n");
            await Reload();
        }
        finally { gate.Release(); }
        Changed?.Invoke();
    }

    public async Task Delete(string id)
    {
        await gate.WaitAsync();
        try
        {
            if ((Find(id) ?? Unreadable.FirstOrDefault(u => u.Plugin?.Id == id)?.Plugin) is { } plugin) Forget(plugin);
            if (File.Exists(FileOf(id))) File.Delete(FileOf(id));
            var rest = new Dictionary<string, string>(approved);
            if (rest.Remove(id)) WriteFile(ApprovedFile, Json.Write(approved = rest));
            await Reload();
        }
        finally { gate.Release(); }
        Changed?.Invoke();
    }

    private static void WriteFile(string path, string text) => CaptureFiles.WriteWhole(path, Encoding.UTF8.GetBytes(text));

    // MARK: Options

    internal static string SecretId(string plugin, string key) => $"plugin.{plugin}.{key}";
    /// A key of a plugin is not bound to a server: only the plugin knows where it goes.
    private const string SecretPlace = "plugin://";

    /// The current value of every option: what the user entered, else the default.
    public PluginInputs Inputs(Plugin plugin, string? answer = null) => new(plugin.Options.ToDictionary(o => o.Key, o =>
    {
        if (o.Kind == PluginInputKind.Secret) return Secrets.Read(SecretId(plugin.Id, o.Key), SecretPlace) ?? "";
        var saved = options.GetValueOrDefault(plugin.Id)?.GetValueOrDefault(o.Key) ?? "";
        // A choice that an update removed falls back to the default.
        return saved.Length > 0 && (o.Kind != PluginInputKind.Choice || o.Choices.Any(c => c.Value == saved)) ? saved : o.DefaultValue;
    }), answer);

    /// The first required option without a value.
    public PluginInput? Missing(Plugin plugin)
    {
        var values = Inputs(plugin).Options;
        return plugin.Options.FirstOrDefault(o => o.IsRequired && values[o.Key].Length == 0);
    }

    public void SaveOptions(Plugin plugin, IReadOnlyDictionary<string, string> values)
    {
        Dictionary<string, string> plain = [];
        foreach (var option in plugin.Options)
        {
            var value = string.Join(' ', values.GetValueOrDefault(option.Key, "").Split(['\n', '\r'])).Trim();
            if (option.Kind == PluginInputKind.Secret)
            {
                if (value.Length == 0) Secrets.Delete(SecretId(plugin.Id, option.Key));
                else Secrets.Save(value, SecretId(plugin.Id, option.Key), SecretPlace);
            }
            else if (value != option.DefaultValue) plain[option.Key] = value; // a default is not stored, so an update can improve it
        }
        SetOptions(plugin.Id, plain.Count > 0 ? plain : null);
        Changed?.Invoke();
    }

    private void SetOptions(string id, Dictionary<string, string>? values)
    {
        if (values is null && !options.ContainsKey(id)) return;
        var all = new Dictionary<string, Dictionary<string, string>>(options);
        if (values is null) all.Remove(id); else all[id] = values;
        Directory.CreateDirectory(AppPaths.Plugins);
        WriteFile(OptionsFile, Json.Write(all));
        options = all;
    }

    /// Options, secrets or stored data of an installed plugin.
    public bool HasUserData(Plugin plugin) => options.ContainsKey(plugin.Id) || plugin.Options.Any(o => o.Kind == PluginInputKind.Secret && Secrets.Has(SecretId(plugin.Id, o.Key)))
        || (Directory.Exists(DataFolder(plugin.Id)) && Directory.EnumerateFileSystemEntries(DataFolder(plugin.Id)).Any());

    private static void DeleteSecrets(Plugin plugin, HashSet<string> except)
    {
        foreach (var option in plugin.Options.Where(o => o.Kind == PluginInputKind.Secret && !except.Contains(o.Key))) Secrets.Delete(SecretId(plugin.Id, option.Key));
    }

    /// Deletes everything kept for a plugin besides its file.
    private void Forget(Plugin plugin)
    {
        DeleteSecrets(plugin, []);
        DeleteFolder(DataFolder(plugin.Id));
        SetOptions(plugin.Id, null);
    }

    private static void DeleteFolder(string path)
    {
        try { if (Directory.Exists(path)) Directory.Delete(path, true); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
    }
}

/// The plugins of popallin.one. A page can open `popallinone://plugin?id=<id>`, so the link carries an ID and never an address or a source: the
/// file always comes from the official site, must carry the official signature, and still goes through the review window.
public static partial class PluginDirectory
{
    public const string Site = "https://popallin.one";
    public static string Page => L(Site + "/plugins", Site + "/zh/plugins");
    public static string GuidePage => L(Site + "/plugins/guide", Site + "/zh/plugins/guide");

    [GeneratedRegex("^[a-z0-9][a-z0-9-]{2,39}$")] private static partial Regex Id();

    /// The submit page with `source` filled in. It travels in the fragment, which a browser does not send to the server.
    public static string SubmitPage(string source) => L(Site + "/plugins/submit", Site + "/zh/plugins/submit") + "#source=" + Convert.ToBase64String(Encoding.UTF8.GetBytes(source)).Replace('+', '-').Replace('/', '_').TrimEnd('=');

    /// The plugin of a `popallinone://plugin?id=…` link, or null for any other text.
    public static string? IdIn(string link) => Uri.TryCreate(link, UriKind.Absolute, out var url) && url.Scheme == "popallinone" && url.Host == "plugin"
        && Regex.Match(url.Query, @"[?&]id=([^&]*)").Groups[1].Value is { Length: > 0 } id ? id : null;

    public static async Task<Plugin> Download(string id, CancellationToken cancel = default)
    {
        if (!Id().IsMatch(id)) throw new PopException(L("This plugin link is not valid", "插件链接无效"));
        var (status, body) = await Fetch($"{Site}/plugins/{id}.paio", cancel);
        if (status is 404 or 410) throw new PopException(L("This plugin is no longer in the directory", "插件商店中已没有该插件"), status);
        if (status != 200) throw Unavailable;
        var reading = await PluginReader.Source(body, cancel);
        if (reading.Plugin is not { } plugin) throw new PopException(reading.Reason);
        return plugin.IsReviewed && plugin.Id == id ? plugin : throw new PopException(L("The downloaded file has no valid official signature, so it was not opened", "下载的文件没有有效的官方签名，已停止安装"), 403);
    }

    private static PopException Unavailable => new(L("Couldn't reach the plugin directory. Check your connection and try again.", "无法连接插件商店，请检查网络后重试"), 503);

    private static async Task<(int Status, string Body)> Fetch(string address, CancellationToken cancel)
    {
        using var limit = CancellationTokenSource.CreateLinkedTokenSource(cancel);
        limit.CancelAfter(TimeSpan.FromSeconds(20));
        try
        {
            using var answer = await Http.Client.GetAsync(address, limit.Token);
            return ((int)answer.StatusCode, await answer.Content.ReadAsStringAsync(limit.Token));
        }
        catch (Exception e) when (e is HttpRequestException || e is OperationCanceledException && !cancel.IsCancellationRequested) { throw Unavailable; }
    }

    /// The list of the directory: the newest version of every plugin, and why those that were taken down are gone.
    public sealed record Listing(IReadOnlyDictionary<string, string> Versions, IReadOnlyDictionary<string, string> Removed)
    {
        /// Only for plugins as they came from the directory: an edited copy has lost its signature and is the user's own.
        public (string? Update, string? Removed) NoticeFor(Plugin plugin) => !plugin.IsReviewed ? default
            : Versions.TryGetValue(plugin.Id, out var latest) ? (AppInfo.IsNewer(latest, plugin.Version ?? "0") ? latest : null, null) : (null, Removed.GetValueOrDefault(plugin.Id));
    }

    /// Asks for the whole public list and compares here, so the site never learns what is installed. Null when it cannot be reached.
    public static async Task<Listing?> List(CancellationToken cancel = default)
    {
        try
        {
            var (status, body) = await Fetch(Site + "/plugins.json", cancel);
            if (status != 200 || Json.TryParse(body) is not JsonObject json) return null;
            Dictionary<string, string> Read(string name, string value) => json[name] is JsonArray list
                ? list.OfType<JsonObject>().Where(e => e.Text("id") is not null).DistinctBy(e => e.Text("id")).ToDictionary(e => e.Text("id")!, e => e.Text(value) ?? "") : [];
            return new(Read("plugins", "version"), Read("removed", "reason"));
        }
        catch (PopException) { return null; }
    }
}

/// What an AI needs to write a plugin, or to change one. Ends where the user goes on typing.
public static class PluginGuide
{
    public static string English { get; } = PluginScript.Resource("PluginGuide.md");

    /// The guide in English whatever the app's language is, and made for the user's language and this system.
    public static string ForAi => English + "\n\n" + $"""
        ## This user is on Windows

        The guide above describes the Mac app. On Windows:

        - `--- open` and `--- ai` work as described. So does `app:` for the AI apps that also exist on Windows.
        - `--- javascript` works when it only works on the selection: read it from standard input as shown above, and return text. It cannot use the network, files, other programs, `pop` or a picture, and of the macOS bridge only what the examples above use. Declare no `permissions`.
        - `--- python`, and `--- ai` with `command:`, run without a sandbox, so they need `permissions: full`. Python must be installed.
        - `--- shell` and `--- applescript` do not run. Do not use them.
        - `output: badge` does not work yet. Do not use it.
        - In `apps:`, name programs such as `chrome.exe` or `code.exe`.

        """ + $"Write everything the user will see (the plugin's `name`, `description`, labels, choices and messages) in {(IsChinese ? "Simplified Chinese" : "English")}, and have a plugin's own prompts answer in that language, unless asked for another one. Talk to the user in the language they write in.";

    public static string Instructions(string? changing = null, string result = "")
    {
        List<string> parts = [$"{(changing is null ? "Write a plugin" : "Change a plugin")} for the utility PopAllInOne, following the guide below. What I want is at the very end.", ForAi];
        if (changing is not null)
        {
            parts.Add($"The plugin now:\n\n````\n{changing}\n````");
            if (result.Trim().Length > 0) parts.Add($"Results of the checks and the last test:\n\n````\n{result.Trim()}\n````");
        }
        parts.Add(changing is null ? "The plugin I want: " : "What should change: ");
        return string.Join("\n\n---\n\n", parts);
    }

    /// The plugin in an AI's reply, which often has words and a code fence around it.
    public static string SourceIn(string reply)
    {
        var lines = reply.ReplaceLineEndings("\n").Split('\n');
        var start = Array.FindIndex(lines, l => Plugin.LooksLikeSource(l));
        if (start < 0) return reply;
        static (string Mark, string Info)? Fence(string line)
        {
            line = line.Trim();
            if (line.Length == 0 || line[0] is not ('`' or '~')) return null;
            var rest = line.TrimStart(line[0]);
            return line.Length - rest.Length >= 3 ? (line[..^rest.Length], rest) : null;
        }
        var opening = lines[..start].LastOrDefault(l => l.Trim().Length > 0) is { } before ? Fence(before)?.Mark : null;
        lines = lines[start..];
        var depth = 0;
        if (opening is not null)
            for (var i = 0; i < lines.Length; i++)
                if (Fence(lines[i]) is { } fence && fence.Mark.StartsWith(opening))
                {
                    // A block inside the plugin names its language, as in ```json; the one that ends a block names nothing.
                    depth += fence.Info.Length == 0 ? -1 : 1;
                    if (depth < 0) return string.Join('\n', lines[..i]);
                }
        return string.Join('\n', lines);
    }
}
