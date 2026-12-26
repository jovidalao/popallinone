using System.IO;

namespace PopAllInOne.App;

/// What went wrong without the user having to see it, for the diagnostics report. Never holds text the user selected.
internal static class Trace
{
    private static readonly string FilePath = Path.Combine(AppPaths.Root, "errors.log");
    private static readonly Lock Gate = new();

    public static void Note(Exception error)
    {
        lock (Gate)
            try
            {
                Directory.CreateDirectory(AppPaths.Root);
                if (new FileInfo(FilePath) is { Exists: true, Length: > 200_000 }) File.Delete(FilePath);
                // The message may quote what was worked on, so only the kind and the place are kept.
                File.AppendAllText(FilePath, $"{DateTime.Now:s} {error.GetType().FullName}\n{error.StackTrace}\n\n");
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
    }
}
