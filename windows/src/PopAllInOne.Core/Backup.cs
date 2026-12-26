using System.Text.Json;
using System.Text.Json.Nodes;

namespace PopAllInOne;

/// All settings and plugins in one file, without keys. The format is that of the Mac app, and each app reads the other's files.
public static class Backup
{
    private const int Version = 2;

    public static string Export(Settings settings, IEnumerable<string> pluginSources) => new JsonObject
    {
        ["schemaVersion"] = Version,
        ["exportedAt"] = DateTime.UtcNow.ToString("yyyy-MM-ddTHH:mm:ssZ"),
        ["platform"] = "windows",
        ["settings"] = settings.ToJson(),
        ["pluginSources"] = new JsonArray([.. pluginSources.Select(s => (JsonNode)s)])
    }.ToJsonString(Json.Options);

    public sealed record Contents(Settings Settings, IReadOnlyList<string> PluginSources, bool IsFromMac);

    public static Contents Read(string text)
    {
        try
        {
            if (Json.TryParse(text) is not JsonObject root || root["settings"] is not JsonObject settings) throw new PopException(L("This file is not a PopAllInOne backup.", "这不是 PopAllInOne 的备份文件。"));
            // A newer file is refused rather than read by half.
            if (root["schemaVersion"]?.GetValue<int>() is not (> 0 and <= Version)) throw new PopException(L("This backup was made by a newer version of PopAllInOne. Update the app first.", "这份备份来自更新版本的 PopAllInOne，请先更新应用。"));
            return new(Settings.Read(settings), [.. (root["pluginSources"] as JsonArray ?? []).Select(n => n?.GetValue<string>()).OfType<string>()], root.Text("platform") != "windows");
        }
        catch (Exception e) when (e is JsonException or InvalidOperationException or FormatException) { throw new PopException(L("This backup file is damaged.", "这份备份文件已损坏。"), inner: e); }
    }

    /// `DisabledPrograms`: commands that came switched on and are now off. `RenamedKeys`: services that got a new id, so that no saved key goes to another server.
    public sealed record Report(int DisabledPrograms = 0, int RenamedKeys = 0, bool IsAborted = false);

    /// What a file from elsewhere must never do on its own: run a program, send a saved key to another server, send screen contents to a server, write into a folder,
    /// open the history to other programs, or shorten the history. When the store of keys does not answer, nothing changes at all.
    public static Report Apply(Contents backup, Settings current)
    {
        var from = backup.Settings;
        int programs = 0, renamed = 0;
        var owners = new Dictionary<string, (string Kind, string Destination)>();
        var taken = new HashSet<string>();
        void Know(Settings s)
        {
            foreach (var p in s.ApiProviders) owners[p.Id.Trim()] = ("api", Exact(p.BaseURL));
            foreach (var p in s.OcrProviders) owners[p.Id.Trim()] = ("ocr", Exact(p.EndpointURL));
            foreach (var p in s.TranslationProviders) owners[p.Id.Trim()] = ("trans", Exact(p.EndpointURL));
            foreach (var p in s.SearchEngines) owners[p.Id.Trim()] = ("search", Exact(p.UrlTemplate));
            foreach (var p in s.TtsProviders) owners[p.Id.Trim()] = ("tts", Exact(p.EndpointURL));
            foreach (var p in s.NoteTargets) owners[p.Id.Trim()] = ("note", Exact(p.Destination));
        }
        Know(new());
        Know(current);

        bool MustBeNew(string id, string kind, string destination) => id.Length == 0 || taken.Contains(id)
            || (owners.TryGetValue(id, out var owner) ? owner.Kind != kind || owner.Destination != destination : Secrets.Status(id) != SecretStatus.NotFound);

        (IReadOnlyList<T> List, string Active) Isolate<T>(IReadOnlyList<T> list, string active, string kind, Func<T, string> id, Func<T, string> destination, Func<T, string, T> with)
        {
            var result = new List<T>();
            active = active.Trim();
            foreach (var entry in list)
            {
                var own = id(entry).Trim();
                var next = own;
                if (MustBeNew(own, kind, Exact(destination(entry))))
                {
                    next = Enumerable.Range(0, 8).Select(_ => $"{(own.Length == 0 ? "provider" : own)}.imp.{Guid.NewGuid().ToString("N")[..8]}")
                        .FirstOrDefault(n => !taken.Contains(n) && !owners.ContainsKey(n) && Secrets.Status(n) == SecretStatus.NotFound) ?? throw new OperationCanceledException();
                    if (active == own) active = next;
                    renamed++;
                }
                taken.Add(next);
                result.Add(with(entry, next));
            }
            return (result, active);
        }

        try
        {
            (from.ApiProviders, from.ActiveAPIProviderID) = Isolate(from.ApiProviders, from.ActiveAPIProviderID, "api", p => p.Id, p => p.BaseURL, (p, id) => p with { Id = id });
            from.OcrProviders = [.. from.OcrProviders.Select(p => p.Kind == OcrKind.CustomCLI && p.IsEnabled ? Off(p with { IsEnabled = false }) : p)];
            (from.OcrProviders, from.ActiveOCRProviderID) = Isolate(from.OcrProviders, from.ActiveOCRProviderID, "ocr", p => p.Id, p => p.EndpointURL, (p, id) => p with { Id = id });
            (from.TranslationProviders, from.ActiveTranslationProviderID) = Isolate(from.TranslationProviders, from.ActiveTranslationProviderID, "trans", p => p.Id, p => p.EndpointURL, (p, id) => p with { Id = id });
            (from.SearchEngines, from.ActiveSearchEngineID) = Isolate(from.SearchEngines, from.ActiveSearchEngineID, "search", p => p.Id, p => p.UrlTemplate, (p, id) => p with { Id = id });
            (from.TtsProviders, from.ActiveTTSProviderID) = Isolate(from.TtsProviders, from.ActiveTTSProviderID, "tts", p => p.Id, p => p.EndpointURL, (p, id) => p with { Id = id });
            var folders = current.NoteTargets.Select(n => (n.Id, n.LocalDirectoryPath.Trim())).ToHashSet();
            from.NoteTargets = [.. from.NoteTargets.Select(n => folders.Contains((n.Id.Trim(), n.LocalDirectoryPath.Trim())) ? n : n with { LocalDirectoryPath = "" })];
            (from.NoteTargets, from.ActiveNoteTargetID) = Isolate(from.NoteTargets, from.ActiveNoteTargetID, "note", p => p.Id, p => p.Destination, (p, id) => p with { Id = id });
        }
        catch (OperationCanceledException) { return new(IsAborted: true); }

        T Off<T>(T entry) { programs++; return entry; }
        // Every command arrives switched off, the known ones too, and those get their own program back.
        var ids = new HashSet<string>();
        from.CliConfigs = [.. from.CliConfigs.Select(c =>
        {
            var id = c.Id.Trim();
            if (id.Length == 0 || !ids.Add(id)) ids.Add(id = $"{(id.Length == 0 ? "cli" : id)}.dup.{Guid.NewGuid().ToString("N")[..6]}");
            c = c with { Id = id, ExecutableNameOrPath = c.Kind switch { CliKind.Claude => "claude", CliKind.Codex => "codex", _ => c.ExecutableNameOrPath } };
            return c.IsEnabled ? Off(c with { IsEnabled = false }) : c;
        })];
        // A backup from elsewhere must not launch an arbitrary local executable either.
        if (!backup.IsFromMac)
        {
            var knownApps = current.CustomDesktopAITargets.Select(t => (t.Id.Trim(), t.BundleID.Trim())).ToHashSet();
            from.CustomDesktopAITargets = [.. from.CustomDesktopAITargets.Select(t =>
                t.IsEnabled && t.BundleID.Trim().Length > 0 && !knownApps.Contains((t.Id.Trim(), t.BundleID.Trim())) ? Off(t with { IsEnabled = false }) : t)];
        }
        // The brush must not turn from reading on this computer into sending parts of the screen to a server.
        if (from.OcrProviders.FirstOrDefault(p => p.Id == from.ActiveOCRProviderID)?.Kind != OcrKind.OnDevice) from.ActiveOCRProviderID = OcrProvider.OnDeviceId;
        if (from.SmartDetection.AiRecognition == AiRecognition.DefaultApi) from.SmartDetection = from.SmartDetection with { AiRecognition = AiRecognition.Off };

        // This computer's own.
        from.HasCompletedOnboarding = current.HasCompletedOnboarding;
        (from.MaxHistoryItems, from.HistoryRetention, from.HistoryEncryptionEnabled) = (current.MaxHistoryItems, current.HistoryRetention, current.HistoryEncryptionEnabled);
        (from.AgentAccessEnabled, from.AgentCapabilities, from.AgentStarredOnly) = (current.AgentAccessEnabled, current.AgentCapabilities, current.AgentStarredOnly);
        (from.DefaultPluginAI, from.LocalActionUsageCounts) = (current.DefaultPluginAI, current.LocalActionUsageCounts);
        if (backup.IsFromMac)
        {
            // Keys have other codes there, and apps other names.
            from.HotKeyOverrides = current.HotKeyOverrides;
            from.DisabledDesktopAIAppIDs = current.DisabledDesktopAIAppIDs;
            from.AppRules = [.. current.AppRules, .. from.AppRules.Where(r => r.WebsiteHost is not null && !current.AppRules.Any(own => own.BundleIdentifier == r.BundleIdentifier))];
            from.BarPlacements = from.BarPlacements.Where(p => p.Key == Settings.Everywhere || p.Key.StartsWith("website:")).ToDictionary();
            from.CustomDesktopAITargets = [.. from.CustomDesktopAITargets.Where(t => Http.IsAddress(t.WebURL)).Select(t => t with { BundleID = "" })];
        }
        from.Clean();
        current.TakeAll(from);
        return new(programs, renamed);
    }

    /// The address with the parts that do not matter in lowercase. A different path, query or userinfo counts as another place.
    private static string Exact(string address)
    {
        address = address.Trim();
        if (!Uri.TryCreate(address, UriKind.Absolute, out var url) || url.Host.Length == 0) return address;
        var user = url.UserInfo.Length > 0 ? url.UserInfo + "@" : "";
        return $"{url.Scheme}://{user}{url.Authority}{url.PathAndQuery}{url.Fragment}";
    }
}
