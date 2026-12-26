using System.Reflection;

namespace PopAllInOne;

public static class AppInfo
{
    /// `1.4.0`, or `0.0.0-dev` for a build that is not a release.
    public static string Version { get; internal set; } = typeof(AppInfo).Assembly.GetCustomAttribute<AssemblyInformationalVersionAttribute>()!.InformationalVersion.Split('+')[0];
    public static bool IsRelease => !Version.StartsWith("0.0.0") && !Version.Contains('-');

    /// Compares by number, part for part. A build that is not a release counts as the newest.
    public static bool IsNewer(string version, string than)
    {
        if (than.StartsWith("0.0.0")) return false;
        static int[] Parts(string v) => [.. v.Split('-', '+')[0].Split('.').Select(p => int.TryParse(p, out var n) ? n : 0).Concat([0, 0, 0]).Take(4)];
        return Parts(version).AsSpan().SequenceCompareTo(Parts(than)) > 0;
    }
}
