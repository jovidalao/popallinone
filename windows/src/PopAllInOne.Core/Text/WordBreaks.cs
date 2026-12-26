using System.Runtime.InteropServices;

namespace PopAllInOne;

/// Where words begin and end, also in Chinese and Japanese, which have no spaces between them. From the ICU library that is part of the system.
public static class WordBreaks
{
    private const int Kind = 1, NoWord = 100;
    private const string Mac = "/usr/lib/libicucore.dylib";

    [DllImport("icu", EntryPoint = "ubrk_open")] private static extern nint OpenOnWindows(int kind, [MarshalAs(UnmanagedType.LPStr)] string locale, nint text, int length, out int error);
    [DllImport("icu", EntryPoint = "ubrk_next")] private static extern int NextOnWindows(nint words);
    [DllImport("icu", EntryPoint = "ubrk_getRuleStatus")] private static extern int StatusOnWindows(nint words);
    [DllImport("icu", EntryPoint = "ubrk_close")] private static extern void CloseOnWindows(nint words);
    [DllImport(Mac, EntryPoint = "ubrk_open")] private static extern nint OpenOnMac(int kind, [MarshalAs(UnmanagedType.LPStr)] string locale, nint text, int length, out int error);
    [DllImport(Mac, EntryPoint = "ubrk_next")] private static extern int NextOnMac(nint words);
    [DllImport(Mac, EntryPoint = "ubrk_getRuleStatus")] private static extern int StatusOnMac(nint words);
    [DllImport(Mac, EntryPoint = "ubrk_close")] private static extern void CloseOnMac(nint words);

    /// The words of `text`. Punctuation and spaces belong to none.
    public static List<Range> In(string text)
    {
        var found = new List<Range>();
        if (text.Length == 0) return found;
        var isWindows = OperatingSystem.IsWindows();
        var copy = Marshal.StringToHGlobalUni(text); // the library reads it while it goes on
        nint words = 0;
        try
        {
            words = isWindows ? OpenOnWindows(Kind, "zh", copy, text.Length, out var error) : OpenOnMac(Kind, "zh", copy, text.Length, out error);
            if (error > 0 || words == 0) throw new InvalidOperationException($"ubrk_open: {error}");
            for (int from = 0, to; (to = isWindows ? NextOnWindows(words) : NextOnMac(words)) >= 0; from = to)
                if ((isWindows ? StatusOnWindows(words) : StatusOnMac(words)) >= NoWord) found.Add(from..to);
            return found;
        }
        finally
        {
            if (words != 0) { if (isWindows) CloseOnWindows(words); else CloseOnMac(words); }
            Marshal.FreeHGlobal(copy);
        }
    }
}
