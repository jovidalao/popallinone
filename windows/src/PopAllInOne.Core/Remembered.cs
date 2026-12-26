using System.Text.Json;

namespace PopAllInOne;

/// Small habits that are no settings: the last tool, a text size, a speed. They are in no backup, and nothing breaks without them.
public static class Remembered
{
    private static readonly Lock Gate = new();
    private static string File => Path.Combine(AppPaths.Root, "remembered.json");

    public static string? Get(string key) { lock (Gate) return All().GetValueOrDefault(key); }

    public static void Set(string key, string? value)
    {
        lock (Gate)
        {
            var all = All();
            if (value is null) all.Remove(key); else all[key] = value;
            try
            {
                Directory.CreateDirectory(AppPaths.Root);
                CaptureFiles.WriteWhole(File, JsonSerializer.SerializeToUtf8Bytes(all));
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
        }
    }

    private static Dictionary<string, string> All()
    {
        try { return JsonSerializer.Deserialize<Dictionary<string, string>>(System.IO.File.ReadAllBytes(File)) ?? []; }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or JsonException) { return []; }
    }
}
