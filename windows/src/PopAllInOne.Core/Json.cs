using System.Text.Encodings.Web;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.Json.Serialization;

namespace PopAllInOne;

public static class Json
{
    /// The names in the files are those of the Mac app, so that a backup can move between the two.
    public static readonly JsonSerializerOptions Options = new()
    {
        PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
        DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull,
        Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping,
        WriteIndented = true
    };

    public static readonly JsonSerializerOptions Compact = new(Options) { WriteIndented = false };

    public static string Write<T>(T value, bool compact = false) => JsonSerializer.Serialize(value, compact ? Compact : Options);
    public static T? Read<T>(string json) => JsonSerializer.Deserialize<T>(json, Options);
    public static T Copy<T>(T value) => Read<T>(Write(value, compact: true))!;

    /// Null for anything that is not JSON.
    public static JsonNode? TryParse(string? text)
    {
        try { return text is null ? null : JsonNode.Parse(text); }
        catch (JsonException) { return null; }
    }

    /// `text` as it is written between the quotes of a JSON string.
    public static string Escape(string text) => JsonSerializer.Serialize(text, Compact)[1..^1];
}

/// Writes the name given with `JsonStringEnumMemberName`. A name it does not know, such as one from a newer version, reads as the first value.
public class LenientEnumConverter<T> : JsonConverter<T> where T : struct, Enum
{
    public override T Read(ref Utf8JsonReader reader, Type type, JsonSerializerOptions options)
    {
        if (reader.TokenType == JsonTokenType.String) return EnumNames<T>.Parse(reader.GetString()) ?? default;
        reader.Skip();
        return default;
    }

    public override void Write(Utf8JsonWriter writer, T value, JsonSerializerOptions options) => writer.WriteStringValue(value.Raw());
}

/// The same, but an unknown name is an error: for a kind that decides what the rest of the entry means.
public class StrictEnumConverter<T> : LenientEnumConverter<T> where T : struct, Enum
{
    public override T Read(ref Utf8JsonReader reader, Type type, JsonSerializerOptions options) =>
        reader.TokenType == JsonTokenType.String && EnumNames<T>.Parse(reader.GetString()) is { } value
            ? value : throw new JsonException($"Unknown {typeof(T).Name}");
}

internal static class EnumNames<T> where T : struct, Enum
{
    private static readonly Dictionary<T, string> Names = Enum.GetValues<T>().ToDictionary(v => v, v =>
        typeof(T).GetField(v.ToString())!.GetCustomAttributes(typeof(JsonStringEnumMemberNameAttribute), false)
            .Cast<JsonStringEnumMemberNameAttribute>().FirstOrDefault()?.Name ?? char.ToLowerInvariant(v.ToString()[0]) + v.ToString()[1..]);
    private static readonly Dictionary<string, T> Values = Names.ToDictionary(p => p.Value, p => p.Key);

    public static string Name(T value) => Names.GetValueOrDefault(value, "");
    public static T? Parse(string? raw) => raw is not null && Values.TryGetValue(raw, out var value) ? value : null;
}

public static class EnumExtensions
{
    /// The name in files, such as `api_key`.
    public static string Raw<T>(this T value) where T : struct, Enum => EnumNames<T>.Name(value);
    public static T? ParseRaw<T>(string? raw) where T : struct, Enum => EnumNames<T>.Parse(raw);
}
