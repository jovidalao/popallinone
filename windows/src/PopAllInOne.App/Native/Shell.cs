using System.ComponentModel;
using System.Diagnostics;
using Microsoft.Win32;

namespace PopAllInOne.App;

/// Opens links, files and apps the way the user's Windows is set up.
internal static class Shell
{
    /// Is there a program for links that begin with `scheme:`?
    public static bool CanOpen(string scheme)
    {
        using var key = Registry.ClassesRoot.OpenSubKey(scheme);
        return key?.GetValue("URL Protocol") is not null;
    }

    /// A link, or a file of ours. A bare name would start whatever program is called like that, so it is refused.
    public static void Open(string linkOrFile)
    {
        var isLink = Uri.TryCreate(linkOrFile, UriKind.Absolute, out var uri) && !uri.IsFile;
        if (!isLink && !Path.IsPathFullyQualified(linkOrFile)) throw new PopException(L($"Cannot open \"{linkOrFile}\"", $"无法打开「{linkOrFile}」"));
        try { Process.Start(new ProcessStartInfo(isLink ? uri!.AbsoluteUri : linkOrFile) { UseShellExecute = true })?.Dispose(); }
        catch (Win32Exception e) { throw new PopException(L($"Windows found no app that opens this ({e.Message.TrimEnd('.')})", $"没有能打开它的应用（{e.Message.TrimEnd('.', '。')}）"), e.NativeErrorCode, e); }
    }

    /// Opens web pages in the browser at `path`.
    public static void OpenIn(string path, IEnumerable<Uri> pages)
    {
        var start = new ProcessStartInfo(path) { UseShellExecute = false };
        foreach (var page in pages) start.ArgumentList.Add(page.AbsoluteUri);
        try { Process.Start(start)?.Dispose(); }
        catch (Win32Exception) { foreach (var page in pages) Open(page.AbsoluteUri); }
    }

    /// Whether the program at `path` has told Windows that it is a browser. A reader for PDFs shows pages too, but no links.
    public static bool IsBrowser(string path)
    {
        foreach (var root in new[] { Registry.CurrentUser, Registry.LocalMachine })
        {
            using var all = root.OpenSubKey(@"Software\Clients\StartMenuInternet");
            foreach (var name in all?.GetSubKeyNames() ?? [])
            {
                using var command = all!.OpenSubKey(name + @"\shell\open\command");
                if ((command?.GetValue(null) as string)?.Trim().Trim('"').StartsWith(path, StringComparison.OrdinalIgnoreCase) == true) return true;
            }
        }
        return false;
    }

    public static void Reveal(string path) => Process.Start("explorer.exe", $"/select,\"{path}\"").Dispose();

    /// Every app of the start menu, also those from the Store, with what starts it.
    public static IReadOnlyList<(string Name, string Launch)> StartMenu()
    {
        List<(string, string)> found = [];
        try
        {
            if (Type.GetTypeFromProgID("Shell.Application") is not { } type || Activator.CreateInstance(type) is not { } shell) return found;
            dynamic folder = ((dynamic)shell).NameSpace("shell:AppsFolder");
            foreach (dynamic item in folder.Items()) found.Add(((string)item.Name, @"shell:AppsFolder\" + (string)item.Path));
        }
        catch (Exception e) when (e is System.Runtime.InteropServices.COMException or Microsoft.CSharp.RuntimeBinder.RuntimeBinderException) { Trace.Note(e); }
        return found;
    }

    /// `launch`: a path of a program, or an entry of the start menu.
    public static void Launch(string launch)
    {
        try
        {
            if (launch.StartsWith("shell:")) Process.Start("explorer.exe", launch).Dispose();
            else Process.Start(new ProcessStartInfo(launch) { UseShellExecute = true })?.Dispose();
        }
        catch (Win32Exception e) { throw new PopException(e.Message, e.NativeErrorCode, e); }
    }
}
