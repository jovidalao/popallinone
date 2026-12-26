using System.Collections.Concurrent;
using System.Diagnostics;
using System.Drawing;
using System.Runtime.InteropServices;
using Windows.Win32;
using Windows.Win32.Foundation;
using Windows.Win32.Graphics.Dwm;
using Windows.Win32.Security;
using Windows.Win32.System.Threading;
using Windows.Win32.UI.Input.KeyboardAndMouse;
using Windows.Win32.UI.WindowsAndMessaging;

namespace PopAllInOne.App;

/// A running program. `Id` is its file name in lower case, as in the rules for apps.
internal sealed record RunningApp(int ProcessId, string Id, string Name, string Path);

/// A window of any app.
internal readonly record struct AppWindow(HWND Handle)
{
    public static AppWindow Front => new(PInvoke.GetForegroundWindow());
    public static AppWindow At(Point p) => new(PInvoke.GetAncestor(PInvoke.WindowFromPoint(p), GET_ANCESTOR_FLAGS.GA_ROOT));

    /// The windows of other apps, from front to back, without the desktop. Minimized ones too.
    public static List<AppWindow> Shown()
    {
        var all = new List<AppWindow>();
        for (var w = new AppWindow(PInvoke.GetTopWindow(default)); w.Handle != default; w = new(PInvoke.GetWindow(w.Handle, GET_WINDOW_CMD.GW_HWNDNEXT)))
            if (PInvoke.IsWindowVisible(w.Handle) && !w.IsOurs && !w.IsCloaked && w.Class is not ("Progman" or "WorkerW")) all.Add(w);
        return all;
    }

    public bool Exists => PInvoke.IsWindow(Handle);
    public bool IsFront => Exists && PInvoke.GetForegroundWindow() == Handle;
    public int ProcessId { get { PInvoke.GetWindowThreadProcessId(Handle, out var id); return (int)id; } }
    public uint ThreadId => PInvoke.GetWindowThreadProcessId(Handle, out _);
    public bool IsOurs => ProcessId == Environment.ProcessId;

    public string Class
    {
        get
        {
            Span<char> name = stackalloc char[256];
            return new(name[..PInvoke.GetClassName(Handle, name)]);
        }
    }

    public string Title
    {
        get
        {
            Span<char> title = stackalloc char[512];
            return new(title[..PInvoke.GetWindowText(Handle, title)]);
        }
    }

    /// What the user sees of it. Windows counts an invisible border for resizing as part of the window.
    public unsafe Rectangle? Frame
    {
        get
        {
            RECT frame;
            return PInvoke.DwmGetWindowAttribute(Handle, DWMWINDOWATTRIBUTE.DWMWA_EXTENDED_FRAME_BOUNDS, &frame, (uint)sizeof(RECT)).Succeeded || PInvoke.GetWindowRect(Handle, out frame) ? frame : null;
        }
    }

    /// Hidden by Windows although it counts as visible: a suspended app, or one on another virtual desktop.
    public unsafe bool IsCloaked
    {
        get
        {
            uint cloaked;
            return PInvoke.DwmGetWindowAttribute(Handle, DWMWINDOWATTRIBUTE.DWMWA_CLOAKED, &cloaked, sizeof(uint)).Succeeded && cloaked != 0;
        }
    }

    public RunningApp? App
    {
        get
        {
            var id = ProcessId;
            if (id == 0) return null;
            var app = Of(id);
            if (app is not { Id: "applicationframehost.exe" }) return app;
            // A Store app draws in a window of its own inside this frame.
            RunningApp? inner = null;
            PInvoke.EnumChildWindows(Handle, (child, _) =>
            {
                PInvoke.GetWindowThreadProcessId(child, out var owner);
                if ((int)owner == id) return true;
                inner = Of((int)owner);
                return false;
            }, 0);
            return inner ?? app;
        }
    }

    /// Windows lets no other app read or press keys in a program that runs as administrator.
    public unsafe bool IsElevated
    {
        get
        {
            using var process = PInvoke.OpenProcess_SafeHandle(PROCESS_ACCESS_RIGHTS.PROCESS_QUERY_LIMITED_INFORMATION, false, (uint)ProcessId);
            if (process.IsInvalid) return true;
            if (!PInvoke.OpenProcessToken(process, TOKEN_ACCESS_MASK.TOKEN_QUERY, out var token)) return Marshal.GetLastPInvokeError() == (int)WIN32_ERROR.ERROR_ACCESS_DENIED;
            using (token)
            {
                TOKEN_ELEVATION elevation = default;
                return PInvoke.GetTokenInformation(token, TOKEN_INFORMATION_CLASS.TokenElevation, &elevation, (uint)sizeof(TOKEN_ELEVATION), out _) && elevation.TokenIsElevated != 0;
            }
        }
    }

    /// Windows only lets the program that got the last input come to the front. A key that our hook took does not count, so there is an empty one of our own.
    public unsafe bool Activate()
    {
        if (IsFront) return true;
        PInvoke.SendInput([new INPUT { type = INPUT_TYPE.INPUT_MOUSE }], sizeof(INPUT));
        return PInvoke.SetForegroundWindow(Handle);
    }

    private static readonly ConcurrentDictionary<string, string> Names = new(StringComparer.OrdinalIgnoreCase);

    public static RunningApp? Of(int process)
    {
        using var handle = PInvoke.OpenProcess_SafeHandle(PROCESS_ACCESS_RIGHTS.PROCESS_QUERY_LIMITED_INFORMATION, false, (uint)process);
        if (handle.IsInvalid) return null;
        Span<char> buffer = stackalloc char[1024];
        var length = (uint)buffer.Length;
        if (!PInvoke.QueryFullProcessImageName(handle, PROCESS_NAME_FORMAT.PROCESS_NAME_WIN32, buffer, ref length)) return null;
        var path = new string(buffer[..(int)length]);
        return new(process, Path.GetFileName(path).ToLowerInvariant(), Names.GetOrAdd(path, NameOf), path);
    }

    /// As the program calls itself: "Google Chrome", not "chrome".
    public static string NameOf(string path)
    {
        string? name = null;
        try { name = FileVersionInfo.GetVersionInfo(path).FileDescription?.Trim(); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
        return string.IsNullOrEmpty(name) ? Path.GetFileNameWithoutExtension(path) : name;
    }
}
