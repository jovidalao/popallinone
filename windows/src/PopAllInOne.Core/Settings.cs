using System.Reflection;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.Json.Serialization;

namespace PopAllInOne;

/// What external AI programs may ask for. Checked for every request.
public enum AgentCapability
{
    [JsonStringEnumMemberName("history_text")] HistoryText,
    [JsonStringEnumMemberName("history_images")] HistoryImages,
    [JsonStringEnumMemberName("request_capture")] RequestCapture,
    [JsonStringEnumMemberName("plugins")] Plugins
}

/// An AI app or page of the user's own. `BundleID` is the Mac app's name for the field: here it holds the id of the app in Windows' list of apps.
public sealed record CustomAiApp
{
    public string Id { get; init; } = Setup.NewId("custom_app");
    public required string Name { get; init; }
    public string BundleID { get; init; } = "";
    public string WebURL { get; init; } = "";
    public bool IsEnabled { get; init; } = true;
}

/// Everything the user can set, under the names of the Mac app's file. Lists are replaced, never changed in place: other threads read them.
public sealed class Settings
{
    public bool HasCompletedOnboarding { get; set; }
    public bool IsSelectionEnabled { get; set; } = true;
    public SuppressModifier SuppressModifier { get; set; } = SuppressModifier.Option;
    public bool GlobalAllowSimulatedCopy { get; set; } = true;
    public IReadOnlyList<AppRule> AppRules { get; set; } = [];
    /// Null: the user removed the shortcut. No entry: the default one.
    public IReadOnlyDictionary<string, HotKey?> HotKeyOverrides { get; set; } = new Dictionary<string, HotKey?>();
    public ImageCardAnchor ImageCardAnchor { get; set; }
    public bool AutoCopyAfterOCR { get; set; }
    public bool DoubleCopySummonEnabled { get; set; } = true;

    public int MaxHistoryItems { get; set; } = 50;
    public HistoryRetention HistoryRetention { get; set; }
    public bool HistoryEncryptionEnabled { get; set; } = true;
    public bool ShowsHistoryInMenuBar { get; set; } = true;

    public AppearancePreset AppearancePreset { get; set; }
    public AppLanguage AppLanguage { get; set; }
    /// Copy, Translate, Search, what fits the selection, AI and `•••`.
    public int MaxPrimaryActions { get; set; } = 6;
    /// Written into the file, so that a 5 without it is the default from before Search was on the bar, and not a choice.
    public bool HasSearchOnBar => true;
    public bool ShowsWordCountBadge { get; set; }
    public SmartDetectionPreferences SmartDetection { get; set; } = new();
    public IReadOnlyList<string> ActionOrder { get; set; } = [];
    public IReadOnlyList<string> DisabledActionIDs { get; set; } = [];
    /// `<kind of app>::<action>` to how often. It never leaves this computer.
    public IReadOnlyDictionary<string, int> LocalActionUsageCounts { get; set; } = new Dictionary<string, int>();

    public IReadOnlyList<OcrProvider> OcrProviders { get; set; } = OcrProvider.Defaults;
    public string ActiveOCRProviderID { get; set; } = OcrProvider.OnDeviceId;
    public IReadOnlyList<TranslationProvider> TranslationProviders { get; set; } = TranslationProvider.Defaults;
    public string ActiveTranslationProviderID { get; set; } = "trans.google";
    public TranslationLanguage DefaultTranslationTarget { get; set; }
    public TranslationLanguage SecondTranslationLanguage { get; set; }
    public IReadOnlyList<SearchEngine> SearchEngines { get; set; } = SearchEngine.Defaults;
    public string ActiveSearchEngineID { get; set; } = "search.google";
    public IReadOnlyList<SpeechProvider> TtsProviders { get; set; } = SpeechProvider.Defaults;
    public string ActiveTTSProviderID { get; set; } = "tts.system";
    public IReadOnlyList<NoteTarget> NoteTargets { get; set; } = NoteTarget.Defaults;
    public string ActiveNoteTargetID { get; set; } = "note.local_md";
    public bool IncludeSourceMetadataInNotes { get; set; } = true;

    public AiRoute PreferredAIRoute { get; set; }
    public string PreferredDesktopAIAppID { get; set; } = "";
    public IReadOnlyDictionary<string, string> AiPromptOverrides { get; set; } = new Dictionary<string, string>();
    /// Null until the user has switched one: all that are installed.
    public IReadOnlyList<string>? DisabledDesktopAIAppIDs { get; set; }
    public IReadOnlyList<CustomAiApp> CustomDesktopAITargets { get; set; } = [];
    /// Without the question panel in between.
    public bool SendsToAIDirectly { get; set; }
    public IReadOnlyList<CliTool> CliConfigs { get; set; } = CliTool.Defaults;
    public IReadOnlyList<ApiProvider> ApiProviders { get; set; } = ApiProvider.Defaults;
    public string ActiveAPIProviderID { get; set; } = "api.openai";
    /// Own operations. The shipped ones are in the program, with their edited texts in `AiPromptOverrides`.
    public IReadOnlyList<PromptAction> PromptActions { get; set; } = PromptAction.Defaults;
    public IReadOnlyList<ActionFolder> ActionFolders { get; set; } = [];
    public bool KeepPastedTextOnClipboard { get; set; }
    /// By the program or website where the bar was dragged, or `*` for everywhere.
    public IReadOnlyDictionary<string, BarPlacement> BarPlacements { get; set; } = new Dictionary<string, BarPlacement>();

    public bool AgentAccessEnabled { get; set; }
    /// On once the main switch is: neither hands out captures or changes anything unless the user confirms that very call.
    public IReadOnlyList<string> AgentCapabilities { get; set; } = [AgentCapability.Plugins.Raw(), AgentCapability.RequestCapture.Raw()];
    public bool AgentStarredOnly { get; set; }
    /// The plugin that answers, chosen over `PreferredAIRoute`. Empty: none.
    public string DefaultPluginAI { get; set; } = "";

    // MARK: Reading

    public static readonly IReadOnlyList<int> HistoryLimits = [20, 50, 100, 200, 500, 1000, 2000];

    private static readonly PropertyInfo[] Stored = [.. typeof(Settings).GetProperties(BindingFlags.Public | BindingFlags.Instance).Where(p => p.CanWrite)];
    private static readonly JsonSerializerOptions Strict = new(Json.Options) { RespectNullableAnnotations = true };

    /// One bad value costs that value, not the file: it keeps its default.
    public static Settings Read(JsonObject json)
    {
        var settings = new Settings();
        foreach (var property in Stored)
            if (json[JsonNamingPolicy.CamelCase.ConvertName(property.Name)] is { } node && Value(node, property.PropertyType) is { } value) property.SetValue(settings, value);
        // The former notes action for web pages is now part of the notes action.
        settings.ActionOrder = [.. settings.ActionOrder.Select(id => id == "builtin.web_clip" ? "builtin.save_to_note" : id).Distinct()];
        if (settings is { MaxPrimaryActions: 5, ActionOrder.Count: 0 } && json["hasSearchOnBar"] is null) settings.MaxPrimaryActions = 6;
        settings.Clean();
        return settings;
    }

    private static object? Value(JsonNode node, Type type)
    {
        try
        {
            if (node is not JsonArray list || !type.IsGenericType || type.GetGenericTypeDefinition() != typeof(IReadOnlyList<>)) return node.Deserialize(type, Strict);
            var item = type.GetGenericArguments()[0];
            var read = list.Select(n => n is null ? null : Value(n, item)).Where(v => v is not null).ToList();
            var all = Array.CreateInstance(item, read.Count);
            for (var i = 0; i < read.Count; i++) all.SetValue(read[i], i);
            return all;
        }
        catch (Exception e) when (e is JsonException or ArgumentException or InvalidOperationException) { return null; }
    }

    public JsonObject ToJson() => JsonSerializer.SerializeToNode(this, Json.Options)!.AsObject();

    /// Puts right what an older version, another computer or a hand has written.
    public void Clean()
    {
        var onDevice = OcrProvider.Defaults[0];
        OcrProviders = OcrProviders.Any(p => p.Id == onDevice.Id)
            ? [.. OcrProviders.Select(p => p.Id == onDevice.Id ? onDevice with { Name = p.Name } : p).DistinctBy(p => p.Id)] : [onDevice, .. OcrProviders];
        TranslationProviders = [.. TranslationProviders.Select(p => p.Kind == TranslationKind.GoogleWeb && p.EndpointURL == TranslationProvider.LegacyGoogleEndpoint ? p with { EndpointURL = TranslationProvider.GoogleEndpoint } : p)];
        ApiProviders = [.. ApiProviders.Select(p => p.Renewed)];
        PromptActions = PromptAction.Cleaned(PromptActions);
        TtsProviders = SpeechProvider.WithoutRetired(TtsProviders, ActiveTTSProviderID);
        ActionFolders = [.. ActionFolders.DistinctBy(f => f.Id)];
        // Password managers are protected in the program, without a rule.
        AppRules = [.. AppRules.Select(r => r with { BundleIdentifier = r.BundleIdentifier.Trim().ToLowerInvariant() }).Where(r => r.BundleIdentifier.Length > 0 && !r.IsInert && !AppRule.PasswordManagers.Contains(r.BundleIdentifier)).DistinctBy(r => r.BundleIdentifier)];
        HotKeyOverrides = HotKeyOverrides.Where(p => EnumExtensions.ParseRaw<ShortcutAction>(p.Key) is not null && p.Value?.Problem is null).ToDictionary();
        MaxHistoryItems = Math.Clamp(MaxHistoryItems, 10, 2000);
        MaxPrimaryActions = Math.Clamp(MaxPrimaryActions, 3, 12);
    }

    // MARK: What is in use

    /// Another engine never takes over in secret: pictures go to the chosen one, or are read on this computer.
    [JsonIgnore] public OcrProvider ActiveOcr => OcrProviders.FirstOrDefault(p => p.Id == ActiveOCRProviderID && p.IsEnabled && p.Problem(this) is null) ?? OcrProviders.FirstOrDefault(p => p.Kind == OcrKind.OnDevice) ?? OcrProvider.Defaults[0];
    /// Fails loudly when it cannot run.
    [JsonIgnore] public TranslationProvider ActiveTranslation => TranslationProviders.FirstOrDefault(p => p.Id == ActiveTranslationProviderID) ?? TranslationProviders.FirstOrDefault() ?? TranslationProvider.Defaults[0];
    [JsonIgnore] public SearchEngine ActiveSearch => SearchEngines.FirstOrDefault(e => e.Id == ActiveSearchEngineID && e.IsUsable) ?? SearchEngines.FirstOrDefault(e => e.IsUsable) ?? SearchEngines.FirstOrDefault() ?? SearchEngine.Defaults[0];
    [JsonIgnore] public SpeechProvider ActiveSpeech => TtsProviders.FirstOrDefault(p => p.Id == ActiveTTSProviderID) ?? TtsProviders.FirstOrDefault() ?? SpeechProvider.Defaults[0];
    [JsonIgnore] public IReadOnlyList<NoteTarget> EnabledNotes => NoteTargets.Where(n => n.IsEnabled && !n.IsForMacOnly).ToList() is { Count: > 0 } enabled ? enabled : [NoteTarget.Defaults[0]];
    [JsonIgnore] public NoteTarget ActiveNote => EnabledNotes.FirstOrDefault(n => n.Id == ActiveNoteTargetID) ?? EnabledNotes[0];

    [JsonIgnore] public AiRoute AiRoute => DefaultPluginAI.Length > 0 ? AiRoute.Plugin : PreferredAIRoute;
    [JsonIgnore] public ApiProvider? ActiveApi => ApiProviders.FirstOrDefault(p => p.Id == ActiveAPIProviderID);
    [JsonIgnore] public CliTool? ActiveCli => CliConfigs.FirstOrDefault(c => c.IsEnabled && Programs.Find(c.Program) is not null);

    [JsonIgnore] public TranslationPair TranslationPair => new(DefaultTranslationTarget, SecondTranslationLanguage);

    /// What `{{language}}` in a prompt stands for: the language chosen for translations, else the one chosen for this app, else that of Windows.
    [JsonIgnore]
    public string AnswerLanguage => (AppLanguage, DefaultTranslationTarget) switch
    {
        (AppLanguage.SimplifiedChinese, TranslationLanguage.Auto) => TranslationLanguage.SimplifiedChinese.PromptName(),
        (AppLanguage.English, TranslationLanguage.Auto) => TranslationLanguage.English.PromptName(),
        _ => TranslationPair.First.PromptName()
    };

    public HotKey? Shortcut(ShortcutAction action) => HotKeyOverrides.TryGetValue(action.Raw(), out var own) ? own : action.DefaultShortcut();

    public bool Allows(AgentCapability capability) => AgentAccessEnabled && AgentCapabilities.Contains(capability.Raw());

    // MARK: Rules for apps and websites

    private AppRule? Rule(string? app) => app is null ? null : AppRules.FirstOrDefault(r => r.BundleIdentifier == app);

    public bool IsSelectionDisabled(string? app) => app is not null && AppRule.PasswordManagers.Contains(app) || Rule(app)?.DisableSelectionPopup == true;
    public bool IsShortcutOnly(string? app) => Rule(app)?.ShortcutOnly == true;

    public bool IsSimulatedCopyAllowed(string? app) => GlobalAllowSimulatedCopy
        && (app is null || !AppRule.PasswordManagers.Contains(app) && !AppRule.Terminals.Contains(app) && !AppRule.RemoteDesktops.Contains(app))
        && Rule(app) is not ({ DisableSimulatedCopy: true } or { DisableSelectionPopup: true });

    [JsonIgnore] public bool HasWebsiteRules => AppRules.Any(r => r.WebsiteHost is not null);
    public bool IsWebsiteQuiet(string host) => AppRules.Any(r => r.Covers(host));

    /// Stops the automatic popup on a website. The shortcut still works there.
    public void SetWebsiteQuiet(string host, bool isQuiet) => AppRules = [.. AppRules.Where(r => !r.Covers(host)), .. isQuiet ? [AppRule.Website(host)] : Array.Empty<AppRule>()];

    /// Edits the rule of an app, or makes one. A rule that says nothing any more is dropped.
    public void SetRule(string app, string name, Func<AppRule, AppRule> edit)
    {
        var rule = edit(Rule(app) ?? new() { BundleIdentifier = app, AppName = name });
        AppRules = Rule(app) is null ? [.. AppRules, .. rule.IsInert ? Array.Empty<AppRule>() : [rule]] : [.. AppRules.Select(r => r.BundleIdentifier == app ? rule : r).Where(r => !r.IsInert)];
    }

    // MARK: The bar

    /// The key of a placement for every app that has none of its own.
    public const string Everywhere = "*";

    /// `places` are the ids of where the selection is, the most exact first. The key is null while the user has not moved the bar.
    public (string? Key, BarPlacement Placement) Placement(IEnumerable<string> places)
    {
        foreach (var key in places.Append(Everywhere)) if (BarPlacements.TryGetValue(key, out var placement)) return (key, placement);
        return (null, new());
    }

    public int UsageOf(string action, string? app) => LocalActionUsageCounts.GetValueOrDefault($"{AppCategories.Of(app).Raw()}::{action}");

    public void CountUsage(string action, string? app)
    {
        if (action.StartsWith("special.")) return;
        var key = $"{AppCategories.Of(app).Raw()}::{action}";
        var counts = LocalActionUsageCounts.ToDictionary();
        counts[key] = Math.Min(10_000, counts.GetValueOrDefault(key) + 1);
        LocalActionUsageCounts = counts.Count > 96 ? counts.OrderByDescending(p => p.Value).Take(72).ToDictionary() : counts;
    }

    /// The advanced switches as they were shipped.
    public void ResetTweaks() => (KeepPastedTextOnClipboard, GlobalAllowSimulatedCopy) = (false, true);

    internal void TakeAll(Settings other)
    {
        foreach (var property in Stored) property.SetValue(this, property.GetValue(other));
    }
}

/// The settings in memory and on disk.
public sealed class SettingsStore : IDisposable
{
    private readonly string path;
    private readonly Timer saving;
    private readonly Lock writing = new();
    private volatile bool isDirty;

    public Settings Current { get; } = new();
    /// Set when the file could not be read: where the old one is now.
    public string? RecoveryNote { get; }
    /// After any change, on the thread that made it.
    public event Action? Changed;
    public event Action? HotKeysChanged;

    /// Until then no bar appears by itself. Not saved: a restart ends it.
    public DateTime? PausedUntil { get; private set; }
    public bool IsPaused => PausedUntil > DateTime.Now;

    public SettingsStore(string? path = null)
    {
        this.path = path ?? AppPaths.Settings;
        saving = new(_ => Save());
        if (!File.Exists(this.path)) return;
        try { Current = Settings.Read(JsonNode.Parse(File.ReadAllBytes(this.path))!.AsObject()); }
        catch (Exception e) when (e is JsonException or InvalidOperationException or NullReferenceException or ArgumentException) { RecoveryNote = SetAside(); }
    }

    public void Change(Action<Settings> edit)
    {
        var keys = Current.HotKeyOverrides;
        edit(Current);
        isDirty = true;
        saving.Change(250, Timeout.Infinite); // typing in a field changes it with every key
        if (!ReferenceEquals(keys, Current.HotKeyOverrides)) HotKeysChanged?.Invoke();
        Changed?.Invoke();
    }

    public void SetShortcut(ShortcutAction action, HotKey? key) => Change(s => s.HotKeyOverrides = new Dictionary<string, HotKey?>(s.HotKeyOverrides) { [action.Raw()] = key });
    public void ResetShortcut(ShortcutAction action) => Change(s => s.HotKeyOverrides = s.HotKeyOverrides.Where(p => p.Key != action.Raw()).ToDictionary());

    public void Pause(TimeSpan? length)
    {
        PausedUntil = length is { } l ? DateTime.Now + l : null;
        Changed?.Invoke();
    }

    /// Whether a selection with the mouse may show the bar by itself here. The shortcut only honors a rule that switches the app off.
    public bool IsAutoPopupSuppressed(string? app) => !Current.IsSelectionEnabled || IsPaused || Current.IsSelectionDisabled(app) || Current.IsShortcutOnly(app);

    /// False when the disk does not take it. The next change tries again.
    public bool Save()
    {
        lock (writing)
        {
            if (!isDirty) return true;
            isDirty = false;
            try
            {
                CaptureFiles.WriteWhole(path, System.Text.Encoding.UTF8.GetBytes(Json.Write(Current)));
                return true;
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { isDirty = true; return false; }
        }
    }

    public void Dispose()
    {
        saving.Dispose();
        Save();
    }

    /// Defaults must not overwrite what can still be saved by hand. The history moves too: with other limits it would be cut at once.
    private string SetAside()
    {
        var home = Path.GetDirectoryName(path)!;
        var folder = Path.Combine(home, $"Recovered-{DateTime.Now:yyyy-MM-ddTHH-mm-ss}");
        Directory.CreateDirectory(folder);
        File.Copy(path, Path.Combine(folder, "settings.json"), true);
        var hasHistory = false;
        foreach (var name in new[] { "history.dat", "Captures" })
        {
            var source = Path.Combine(home, name);
            try
            {
                if (Directory.Exists(source)) Directory.Move(source, Path.Combine(folder, name));
                else if (File.Exists(source)) File.Move(source, Path.Combine(folder, name));
                else continue;
                hasHistory = true;
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
        }
        return L($"Settings file could not be read and was reset to defaults. Your previous settings{(hasHistory ? " and history" : "")} were saved to {folder}",
            $"设置文件无法读取，已恢复默认设置。原设置{(hasHistory ? "和历史记录" : "")}已另存到 {folder}");
    }
}
