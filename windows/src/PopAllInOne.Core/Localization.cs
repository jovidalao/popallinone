global using static PopAllInOne.Loc;
using System.Globalization;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace PopAllInOne;

/// The interface language the user chose. `System` follows Windows, with English as the fallback.
[JsonConverter(typeof(LenientEnumConverter<AppLanguage>))]
public enum AppLanguage
{
    [JsonStringEnumMemberName("system")] System,
    [JsonStringEnumMemberName("en")] English,
    [JsonStringEnumMemberName("zh-Hans")] SimplifiedChinese
}

/// `L("English", "简体中文")`: every text a person reads goes through this, with English first.
public static class Loc
{
    private static readonly AsyncLocal<AppLanguage?> Override = new();
    private static AppLanguage? configured;

    /// The languages of this computer, the preferred one first. The app replaces this with the list of Windows.
    public static Func<IReadOnlyList<string>> PreferredLanguages { get; set; } = () => [CultureInfo.InstalledUICulture.Name, CultureInfo.CurrentUICulture.Name];

    public static void SetAppLanguage(AppLanguage language) => configured = language;

    /// English or SimplifiedChinese, never System.
    public static AppLanguage Current => Override.Value ?? Resolve(configured ??= ReadSavedLanguage(), PreferredLanguages());

    public static bool IsChinese => Current == AppLanguage.SimplifiedChinese;
    public static CultureInfo Culture => CultureInfo.GetCultureInfo(IsChinese ? "zh-Hans" : "en");

    public static string L(string english, string simplifiedChinese) => IsChinese ? simplifiedChinese : english;

    public static AppLanguage Resolve(AppLanguage choice, IEnumerable<string> preferred)
    {
        if (choice != AppLanguage.System) return choice;
        foreach (var tag in preferred.Select(t => t.Trim().ToLowerInvariant()))
        {
            if (tag.StartsWith("en")) return AppLanguage.English;
            if (tag.StartsWith("zh")) return AppLanguage.SimplifiedChinese;
        }
        return AppLanguage.English;
    }

    public static AppLanguage Parse(string? raw) => raw?.Trim().ToLowerInvariant() switch
    {
        "en" or "english" or "en-us" or "en_us" => AppLanguage.English,
        "zh-hans" or "zh_cn" or "zh-cn" or "zh" or "chinese" => AppLanguage.SimplifiedChinese,
        _ => AppLanguage.System
    };

    public static string Title(this AppLanguage language) => language switch
    {
        AppLanguage.English => "English",
        AppLanguage.SimplifiedChinese => "简体中文",
        _ => L("Follow System", "跟随系统")
    };

    /// For tests, and where both languages are needed at once.
    public static T WithLanguage<T>(AppLanguage language, Func<T> body)
    {
        var before = Override.Value;
        Override.Value = language;
        try { return body(); }
        finally { Override.Value = before; }
    }

    public static async Task WithLanguage(AppLanguage language, Func<Task> body)
    {
        Override.Value = language; // flows into `body` only: this method is async
        await body();
    }

    /// Lets `popagent` speak the language chosen in the app.
    private static AppLanguage ReadSavedLanguage()
    {
        try
        {
            using var file = JsonDocument.Parse(File.ReadAllBytes(AppPaths.Settings));
            return Parse(file.RootElement.GetProperty("appLanguage").GetString());
        }
        catch { return AppLanguage.System; }
    }
}

/// Where the app keeps its files. A test points `Root` at a temporary folder.
public static class AppPaths
{
    public static string Root { get; set; } = Environment.GetEnvironmentVariable("POPALLINONE_HOME")
        ?? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "PopAllInOne");

    public static string Settings => Path.Combine(Root, "settings.json");
    public static string Captures => Path.Combine(Root, "Captures");
    public static string Plugins => Path.Combine(Root, "Plugins");
    public static string PluginData => Path.Combine(Root, "PluginData");
}
