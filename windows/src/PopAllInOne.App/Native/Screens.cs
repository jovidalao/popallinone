using System.Drawing;
using Windows.Win32;
using Windows.Win32.Graphics.Gdi;
using Windows.Win32.UI.HiDpi;
using Windows.Win32.UI.WindowsAndMessaging;

namespace PopAllInOne.App;

/// The monitors. Places are in pixels, counted from the top left of the main one.
internal static class Screens
{
    public static Rectangle Desktop => new(PInvoke.GetSystemMetrics(SYSTEM_METRICS_INDEX.SM_XVIRTUALSCREEN), PInvoke.GetSystemMetrics(SYSTEM_METRICS_INDEX.SM_YVIRTUALSCREEN),
        PInvoke.GetSystemMetrics(SYSTEM_METRICS_INDEX.SM_CXVIRTUALSCREEN), PInvoke.GetSystemMetrics(SYSTEM_METRICS_INDEX.SM_CYVIRTUALSCREEN));

    public static Point Pointer => PInvoke.GetCursorPos(out var p) ? p : default;

    /// Pixels per unit of the interface.
    public static double ScaleAt(Point p) => PInvoke.GetDpiForMonitor(Monitor(p), MONITOR_DPI_TYPE.MDT_EFFECTIVE_DPI, out var dpi, out _).Succeeded ? dpi / 96.0 : 1;
    public static Rectangle FrameAt(Point p) => Info(p).rcMonitor;
    /// Without the taskbar.
    public static Rectangle AreaAt(Point p) => Info(p).rcWork;

    private static HMONITOR Monitor(Point p) => PInvoke.MonitorFromPoint(p, MONITOR_FROM_FLAGS.MONITOR_DEFAULTTONEAREST);

    private static unsafe MONITORINFO Info(Point p)
    {
        var info = new MONITORINFO { cbSize = (uint)sizeof(MONITORINFO) };
        PInvoke.GetMonitorInfo(Monitor(p), ref info);
        return info;
    }

    public static Point Middle(this RectangleF r) => new((int)(r.X + r.Width / 2), (int)(r.Y + r.Height / 2));
    public static Point Middle(this Rectangle r) => new(r.X + r.Width / 2, r.Y + r.Height / 2);
}
