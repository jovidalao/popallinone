using System.Collections.Concurrent;
using System.Diagnostics;
using System.Windows;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Microsoft.Win32;

namespace PopAllInOne.App;

/// The icons of other programs, by the name of their file ("msedge.exe").
internal static class AppIcons
{
    private static readonly ConcurrentDictionary<string, ImageSource?> Known = new();

    /// Null when the program cannot be found. `path`: where it is, when that is known.
    public static ImageSource? Of(string? id, string? path = null) => id is null ? null : Known.GetOrAdd(id, _ => (path ?? PathOf(id)) is { } file ? Read(file) : null);

    /// A running one, or one that told Windows where it is.
    public static string? PathOf(string id)
    {
        foreach (var process in Process.GetProcessesByName(Path.GetFileNameWithoutExtension(id)))
            using (process)
                if (AppWindow.Of(process.Id) is { } app && app.Path.Length > 0) return app.Path;
        foreach (var root in new[] { "HKEY_CURRENT_USER", "HKEY_LOCAL_MACHINE" })
            if (Registry.GetValue($@"{root}\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\{id}", null, null) is string path && File.Exists(path.Trim('"'))) return path.Trim('"');
        return null;
    }

    private static BitmapSource? Read(string path)
    {
        try
        {
            using var icon = System.Drawing.Icon.ExtractIcon(path, 0, 64);
            if (icon is null) return null;
            var picture = Imaging.CreateBitmapSourceFromHIcon(icon.Handle, Int32Rect.Empty, BitmapSizeOptions.FromEmptyOptions());
            picture.Freeze();
            return picture;
        }
        catch (Exception e) when (e is IOException or ArgumentException or System.Runtime.InteropServices.ExternalException) { return null; }
    }
}
