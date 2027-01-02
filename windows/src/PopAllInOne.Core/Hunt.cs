using System.Collections.Concurrent;

namespace PopAllInOne;

/// Temporary: what happened in the last moments before something went wrong.
public static class Hunt
{
    private static readonly ConcurrentQueue<string> lines = new();
    public static void Log(string what) { lines.Enqueue($"{DateTime.UtcNow:HH:mm:ss.fff} [{Environment.CurrentManagedThreadId}] {what}"); while (lines.Count > 400) lines.TryDequeue(out _); }
    public static string Dump(int count = 120) => string.Join("\n", lines.ToArray().TakeLast(count));
}
