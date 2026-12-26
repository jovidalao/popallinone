using System.Text.Json.Nodes;

namespace PopAllInOne;

/// A voice of Windows.
public sealed record SpeechVoice(string Id, string Name, string Language);

public static class SpeechService
{
    public static readonly IReadOnlyList<double> Speeds = [1, 1.25, 1.5, 2];

    /// A voice only speaks its own language: an English voice reads Chinese as silence. `chosen` is the voice from the settings; it still reads foreign words in Latin letters, but no other script.
    public static SpeechVoice? Pick(string text, IReadOnlyList<SpeechVoice> voices, string chosenId = "", IEnumerable<string>? preferred = null)
    {
        var language = Translator.LikelyLanguage(text, preferred);
        var chosen = voices.FirstOrDefault(v => v.Id == chosenId);
        if (chosen is not null && (Translator.IsLatin(language) || IsSame(chosen.Language, language))) return chosen;
        var region = language.StartsWith("zh") ? Languages.OfCode(language)!.Value.Raw() : language;
        return voices.FirstOrDefault(v => v.Language.Equals(region, StringComparison.OrdinalIgnoreCase)) ?? voices.FirstOrDefault(v => IsSame(v.Language, language)) ?? chosen;
    }

    private static bool IsSame(string a, string b) => a.Split('-')[0].Equals(b.Split('-')[0], StringComparison.OrdinalIgnoreCase);

    /// The setting is that of the Mac: 0.5 is the normal pace, 0.25 half of it and 0.75 half as much again. Windows wants a factor.
    public static double Rate(double setting, double speed) => Math.Clamp(Math.Clamp(setting, 0.25, 0.75) * 2 * speed, 0.5, 6);

    /// The sound of `text`, from a server.
    public static async Task<byte[]> Fetch(string text, SpeechProvider provider, CancellationToken cancel = default)
    {
        if (provider.Problem is { } problem) throw new PopException(problem, 428);
        var request = Http.Post(provider.EndpointURL, new JsonObject { ["model"] = provider.Model.Trim(), ["voice"] = provider.VoiceFor(text), ["input"] = text });
        if (Secrets.Read(provider.Id, provider.EndpointURL) is { } key) request.Headers.TryAddWithoutValidation("Authorization", "Bearer " + key);
        return await Http.Send(request, provider.DisplayName, 25, cancel, L($"Cannot reach {provider.DisplayName}. Check the endpoint URL or make sure the local speech service is running.", $"连不上 {provider.DisplayName}，请确认接口地址或本地语音服务已启动"));
    }
}
