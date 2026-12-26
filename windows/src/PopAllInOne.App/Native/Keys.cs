using Windows.Win32;
using Windows.Win32.UI.Input.KeyboardAndMouse;
using static Windows.Win32.UI.Input.KeyboardAndMouse.VIRTUAL_KEY;

namespace PopAllInOne.App;

/// Keys that this app presses for the user.
internal static class Keys
{
    /// Tells our own keys from the user's.
    public const nuint Mark = 0x5041494F;

    private static readonly (KeyModifiers Modifier, VIRTUAL_KEY Key)[] Modifiers = [(KeyModifiers.Win, VK_LWIN), (KeyModifiers.Control, VK_CONTROL), (KeyModifiers.Alt, VK_MENU), (KeyModifiers.Shift, VK_SHIFT)];

    public static KeyModifiers Held => Modifiers.Where(m => IsDown(m.Key) || m.Key == VK_LWIN && IsDown(VK_RWIN)).Aggregate(KeyModifiers.None, (all, m) => all | m.Modifier);

    public static bool IsDown(VIRTUAL_KEY key) => PInvoke.GetAsyncKeyState((int)key) < 0;

    public static void Press(KeyModifiers with, VIRTUAL_KEY key, nuint mark = Mark)
    {
        var held = Modifiers.Where(m => with.HasFlag(m.Modifier)).Select(m => m.Key).ToList();
        Send([.. held.Select(k => (k, false)), (key, false), (key, true), .. Enumerable.Reverse(held).Select(k => (k, true))], mark);
    }

    /// A program opens its menu, and Windows the start menu, when Alt or Win was pressed and let go with nothing in between. They do not see that a shortcut of ours was in between.
    public static void HideShortcut() => Send([((VIRTUAL_KEY)0xE8, false), ((VIRTUAL_KEY)0xE8, true)]); // no key has this number

    /// A key that the user still holds would turn a copy into something else: with Shift, Ctrl+C opens the developer tools of a browser.
    public static bool WaitUntilFree(int milliseconds)
    {
        for (var end = Environment.TickCount64 + milliseconds; Held != 0; Thread.Sleep(5))
            if (Environment.TickCount64 > end) return false;
        return true;
    }

    private static unsafe void Send((VIRTUAL_KEY Key, bool IsUp)[] keys, nuint mark = Mark)
    {
        var inputs = keys.Select(k => new INPUT
        {
            type = INPUT_TYPE.INPUT_KEYBOARD,
            Anonymous = new()
            {
                ki = new()
                {
                    wVk = k.Key, wScan = (ushort)PInvoke.MapVirtualKey((uint)k.Key, MAP_VIRTUAL_KEY_TYPE.MAPVK_VK_TO_VSC), dwExtraInfo = mark,
                    dwFlags = (k.IsUp ? KEYBD_EVENT_FLAGS.KEYEVENTF_KEYUP : 0) | (k.Key is VK_INSERT or VK_DELETE or VK_LWIN or >= VK_PRIOR and <= VK_DOWN ? KEYBD_EVENT_FLAGS.KEYEVENTF_EXTENDEDKEY : 0)
                }
            }
        }).ToArray();
        PInvoke.SendInput(inputs, sizeof(INPUT));
    }
}
