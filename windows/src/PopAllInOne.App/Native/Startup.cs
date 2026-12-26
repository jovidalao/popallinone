using Microsoft.Win32;

namespace PopAllInOne.App;

/// Starting together with Windows. The entry belongs to this user only, and Task Manager can veto it.
internal static class Startup
{
    private const string Entry = "PopAllInOne", Run = @"Software\Microsoft\Windows\CurrentVersion\Run";
    private const string Vetoes = @"Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run";

    private static string Command => $"\"{Environment.ProcessPath}\" --quiet";

    public static bool IsOn
    {
        get { using var key = Registry.CurrentUser.OpenSubKey(Run); return key?.GetValue(Entry) is string; }
        set
        {
            using var key = Registry.CurrentUser.CreateSubKey(Run);
            if (value) key.SetValue(Entry, Command); else key.DeleteValue(Entry, false);
        }
    }

    /// The user switched it off in Task Manager or in the settings of Windows. Only there it can be switched on again.
    public static bool IsVetoed
    {
        get { using var key = Registry.CurrentUser.OpenSubKey(Vetoes); return IsOn && key?.GetValue(Entry) is byte[] { Length: > 0 } state && (state[0] & 1) != 0; }
    }

    public static void RemoveIfOurs()
    {
        using var key = Registry.CurrentUser.OpenSubKey(Run);
        if (key?.GetValue(Entry) as string == Command) IsOn = false;
    }

    /// An update or a move put the app somewhere else.
    public static void Refresh() { if (IsOn) IsOn = true; }
}
