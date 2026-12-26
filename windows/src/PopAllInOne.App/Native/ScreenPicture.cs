using System.Drawing;
using System.Runtime.InteropServices;
using Windows.Win32;
using Windows.Win32.Graphics.Gdi;

namespace PopAllInOne.App;

internal static class ScreenPicture
{
    /// What is on the screen in `area`, in pixels of the desktop.
    public static unsafe Pixels Take(Rectangle area)
    {
        var screen = PInvoke.GetDC(default);
        var memory = PInvoke.CreateCompatibleDC(screen);
        var info = new BITMAPINFO { bmiHeader = new() { biSize = (uint)sizeof(BITMAPINFOHEADER), biWidth = area.Width, biHeight = -area.Height, biPlanes = 1, biBitCount = 32 } };
        void* bits;
        var bitmap = PInvoke.CreateDIBSection(memory, &info, DIB_USAGE.DIB_RGB_COLORS, &bits, default, 0);
        try
        {
            if (bitmap.IsNull) throw new PopException(L("Not enough memory for the screenshot.", "内存不足，无法截图。"));
            var before = PInvoke.SelectObject(memory, bitmap);
            var isDone = PInvoke.BitBlt(memory, 0, 0, area.Width, area.Height, screen, area.X, area.Y, ROP_CODE.SRCCOPY | ROP_CODE.CAPTUREBLT);
            PInvoke.GdiFlush();
            PInvoke.SelectObject(memory, before);
            // Refused while the screen is locked or a question of Windows is in front.
            if (!isDone) throw new PopException(L("Windows does not allow a screenshot right now.", "Windows 暂时不允许截图。"));
            var picture = new Pixels(area.Width, area.Height, new byte[area.Width * area.Height * 4]);
            Marshal.Copy((nint)bits, picture.Data, 0, picture.Data.Length);
            for (var i = 3; i < picture.Data.Length; i += 4) picture.Data[i] = 255; // the screen has no see-through parts, but Windows leaves zeros here
            return picture;
        }
        finally
        {
            PInvoke.DeleteObject(bitmap);
            PInvoke.DeleteDC(memory);
            PInvoke.ReleaseDC(default, screen);
        }
    }
}
