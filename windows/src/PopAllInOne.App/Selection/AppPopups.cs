using System.Drawing;
using Windows.Win32;
using Windows.Win32.UI.WindowsAndMessaging;

namespace PopAllInOne.App;

/// Small windows that an app opens next to its own selection.
internal static class AppPopups
{
    /// From the front to the window with the selection. What is behind that covers nothing.
    public static List<Rectangle> Over(AppWindow window, Rectangle selection, double scale)
    {
        var found = new List<Rectangle>();
        for (var w = new AppWindow(PInvoke.GetTopWindow(default)); w.Handle != default && w != window; w = new(PInvoke.GetWindow(w.Handle, GET_WINDOW_CMD.GW_HWNDNEXT)))
        {
            if (!PInvoke.IsWindowVisible(w.Handle) || w.IsOurs || w.IsCloaked || w.Frame is not { } f) continue;
            if (f.Height >= 16 * scale && f.Height <= 240 * scale && f.Width >= 24 * scale && f.Width <= 900 * scale && !f.Contains(selection.Middle())) found.Add(f);
        }
        return found;
    }

    /// Windows for the brush to pick, from front to back.
    public static List<Rectangle> Pickable()
    {
        var found = new List<Rectangle>();
        for (var w = new AppWindow(PInvoke.GetTopWindow(default)); w.Handle != default; w = new(PInvoke.GetWindow(w.Handle, GET_WINDOW_CMD.GW_HWNDNEXT)))
        {
            if (!PInvoke.IsWindowVisible(w.Handle) || PInvoke.IsIconic(w.Handle) || w.IsOurs || w.IsCloaked || w.Class is "Progman" or "WorkerW" || w.Frame is not { } f) continue;
            if (f.Width >= 40 && f.Height >= 40) found.Add(f);
        }
        return found;
    }
}
