using System.Drawing;
using System.Windows.Forms;
using Windows.Win32;
using Windows.Win32.Foundation;
using Windows.Win32.UI.Accessibility;
using Windows.Win32.UI.Input.KeyboardAndMouse;
using Windows.Win32.UI.WindowsAndMessaging;

namespace PopAllInOne.App;

/// The mouse and the keys of every app, our shortcuts, and the window that owns what we put on the clipboard.
/// All of it lives on one thread that does nothing else: Windows drops a hook that answers late, and an app that pastes waits for the text.
/// The events come on that thread.
internal sealed class InputThread : IDisposable
{
    public GestureWatch Gestures { get; } = new();

    /// Asked for every key that goes down while somebody wants keys (`WatchKeys`). True: the key is ours and no app sees it. The last argument: it is one of ours that is still held down.
    public Func<VIRTUAL_KEY, KeyModifiers, bool, bool> KeyPressed { get; set; } = (_, _, _) => false;
    /// Told of every move of the mouse, and with `true` of a press or a turn of the wheel, before Windows looks which window it is for.
    public Action<Point, bool> Moving { get; set; } = (_, _) => { };
    public event Action<int>? HotKeyPressed;
    /// When the user last pressed a mouse button, or a key while somebody wants keys. Counts like `Environment.TickCount64`.
    public long LastAction { get; private set; }
    /// An app wants the text that `ClipboardStore.Offer` promised. The argument is the format.
    public event Action<uint>? ClipboardWanted;
    /// Recent external foreground windows, remembered with zero disk or process I/O on the hook thread so clicking the taskbar tray icon still knows which app was active.
    private volatile nint lastExternalWindow, previousExternalWindow;
    public RunningApp? LastExternalApp
    {
        get
        {
            foreach (var handle in new[] { lastExternalWindow, previousExternalWindow })
                if (handle != 0 && new AppWindow((HWND)handle) is { Exists: true, IsOurs: false, App: { } app } && !IsShellApp(app.Id))
                    return app;
            return null;
        }
    }

    private readonly Thread thread;
    private readonly TaskCompletionSource started = new();
    private readonly HOOKPROC mouseProc, keyProc; // Windows keeps only a pointer to them
    private readonly WINEVENTPROC foregroundProc;
    private readonly HashSet<uint> swallowed = [];
    private Receiver receiver = null!;
    private WindowsFormsSynchronizationContext context = null!;
    private UnhookWindowsHookExSafeHandle? mouse, keyboard;
    private UnhookWinEventSafeHandle? foregroundHook;
    private readonly HashSet<string> keyReaders = [];
    private bool watchesMouse, watchesKeys;

    public InputThread()
    {
        (mouseProc, keyProc, foregroundProc) = (OnMouse, OnKey, OnForeground);
        Gestures.WindowAt = p => AppWindow.At(p).Handle;
        Gestures.FrameOf = w => new AppWindow((HWND)w).Frame;
        Gestures.ScaleAt = Screens.ScaleAt;
        Gestures.HasToolPointer = HasToolPointer;
        thread = new(Run) { IsBackground = true, Name = "Input", Priority = ThreadPriority.Highest };
        thread.SetApartmentState(ApartmentState.STA);
        thread.Start();
        started.Task.GetAwaiter().GetResult();
    }

    public HWND Window { get; private set; }

    public bool WatchesMouse { get => watchesMouse; set { watchesMouse = value; Do(Rehook); } }

    /// The keys are only looked at while somebody needs them.
    public void WatchKeys(string reader, bool isNeeded) => Do(() =>
    {
        if (isNeeded) keyReaders.Add(reader); else keyReaders.Remove(reader);
        if (watchesKeys == keyReaders.Count > 0) return;
        watchesKeys = !watchesKeys;
        Rehook();
    });

    /// Runs on the thread of the window, which owns the shortcuts.
    public void Do(Action action) => context.Post(_ => action(), null);
    public Task<T> Ask<T>(Func<T> question)
    {
        var answer = new TaskCompletionSource<T>(TaskCreationOptions.RunContinuationsAsynchronously);
        Do(() => { try { answer.SetResult(question()); } catch (Exception e) { answer.SetException(e); } });
        return answer.Task;
    }

    public void Dispose()
    {
        Do(() =>
        {
            mouse?.Dispose();
            keyboard?.Dispose();
            foregroundHook?.Dispose();
            receiver.DestroyHandle();
            Application.ExitThread();
        });
        thread.Join(1000);
    }

    private void Run()
    {
        receiver = new(this);
        Window = (HWND)receiver.Handle;
        context = new();
        SynchronizationContext.SetSynchronizationContext(context);
        Gestures.DoubleClick = ((int)PInvoke.GetDoubleClickTime(), SystemInformation.DoubleClickSize);
        foregroundHook = PInvoke.SetWinEventHook(PInvoke.EVENT_SYSTEM_FOREGROUND, PInvoke.EVENT_SYSTEM_FOREGROUND, null, foregroundProc, 0, 0, PInvoke.WINEVENT_OUTOFCONTEXT | PInvoke.WINEVENT_SKIPOWNPROCESS);
        RememberExternal(AppWindow.Front);
        // Windows does not say when it has dropped a hook, so it gets a new one every minute.
        using var renewal = new System.Windows.Forms.Timer { Interval = 60_000, Enabled = true };
        renewal.Tick += (_, _) => { if (!Keys.IsDown(VIRTUAL_KEY.VK_LBUTTON)) Rehook(); };
        started.SetResult();
        Application.Run();
    }

    private void OnForeground(HWINEVENTHOOK hook, uint @event, HWND hwnd, int idObject, int idChild, uint idEventThread, uint dwmsEventTime) => CameToFront(new(hwnd));

    /// A window can say so and not be there, as OneDrive's does when it starts. The app that stays in front says nothing then, so it is looked at too.
    internal void CameToFront(AppWindow window)
    {
        Hunt.Log($"front said {window.App?.Id} {window.Class} is {AppWindow.Front.App?.Id} {AppWindow.Front.Class}");
        RememberExternal(window);
        RememberExternal(AppWindow.Front);
    }

    internal static bool IsShellApp(string id) => id is "explorer.exe" or "shellexperiencehost.exe" or "startmenuexperiencehost.exe" or "searchhost.exe";

    private void RememberExternal(AppWindow window)
    {
        if (window.Handle == default || window.IsOurs || !window.Exists) return;
        if (window.Class is "Shell_TrayWnd" or "Shell_SecondaryTrayWnd" or "NotifyIconOverflowWindow" or "TopLevelWindowForOverflowXamlIsland" or "Windows.UI.Core.CoreWindow" or "Progman" or "WorkerW") return;
        var handle = (nint)window.Handle;
        if (handle == lastExternalWindow) return;
        previousExternalWindow = lastExternalWindow;
        lastExternalWindow = handle;
    }

    private void Rehook()
    {
        mouse?.Dispose();
        keyboard?.Dispose();
        using var module = PInvoke.GetModuleHandle((string?)null);
        mouse = watchesMouse ? PInvoke.SetWindowsHookEx(WINDOWS_HOOK_ID.WH_MOUSE_LL, mouseProc, module, 0) : null;
        keyboard = watchesKeys ? PInvoke.SetWindowsHookEx(WINDOWS_HOOK_ID.WH_KEYBOARD_LL, keyProc, module, 0) : null;
        if (!watchesKeys) swallowed.Clear();
    }

    private unsafe LRESULT OnMouse(int code, WPARAM message, LPARAM data)
    {
        if (code == 0)
        {
            var m = (MSLLHOOKSTRUCT*)data.Value;
            double now = Environment.TickCount64;
            var isPress = (uint)message.Value is PInvoke.WM_LBUTTONDOWN or PInvoke.WM_RBUTTONDOWN or PInvoke.WM_MBUTTONDOWN;
            if (isPress) LastAction = Environment.TickCount64;
            Moving(m->pt, isPress || (uint)message.Value is PInvoke.WM_MOUSEWHEEL or PInvoke.WM_MOUSEHWHEEL);
            switch ((uint)message.Value)
            {
                case PInvoke.WM_MOUSEMOVE when Gestures.IsPressed: Gestures.Move(m->pt, Keys.Held); break;
                case PInvoke.WM_LBUTTONDOWN: Gestures.Press(m->pt, Keys.Held, now); break;
                case PInvoke.WM_LBUTTONUP: Gestures.Release(m->pt, Keys.Held, now, IsCarrying()); break;
                case PInvoke.WM_RBUTTONDOWN or PInvoke.WM_MBUTTONDOWN or PInvoke.WM_XBUTTONDOWN: Gestures.Other(m->pt); break;
                case PInvoke.WM_MOUSEWHEEL or PInvoke.WM_MOUSEHWHEEL: Gestures.Scroll(m->pt, (short)(m->mouseData >> 16), now); break;
            }
        }
        return PInvoke.CallNextHookEx(null, code, message, data);
    }

    private unsafe LRESULT OnKey(int code, WPARAM message, LPARAM data)
    {
        if (code == 0)
        {
            var k = (KBDLLHOOKSTRUCT*)data.Value;
            if (k->dwExtraInfo != Keys.Mark)
            {
                if ((k->flags & KBDLLHOOKSTRUCT_FLAGS.LLKHF_UP) != 0) { if (swallowed.Remove(k->vkCode)) return (LRESULT)1; }
                else
                {
                    LastAction = Environment.TickCount64;
                    Hunt.Log($"key {(VIRTUAL_KEY)k->vkCode} extra={k->dwExtraInfo} flags={k->flags}");
                    if (KeyPressed((VIRTUAL_KEY)k->vkCode, Keys.Held, swallowed.Contains(k->vkCode))) { swallowed.Add(k->vkCode); return (LRESULT)1; }
                }
            }
        }
        return PInvoke.CallNextHookEx(null, code, message, data);
    }

    /// The mouse carried something, or moved or resized the window. While something is dragged from app to app, the mouse belongs to a hidden window of Windows.
    internal unsafe bool IsCarrying()
    {
        if (Gestures.PressedWindow is not { } window) return false;
        var info = new GUITHREADINFO { cbSize = (uint)sizeof(GUITHREADINFO) };
        return PInvoke.GetGUIThreadInfo(new AppWindow((HWND)window).ThreadId, ref info)
            && (info.flags.HasFlag(GUITHREADINFO_FLAGS.GUI_INMOVESIZE) || info.hwndCapture != default && new AppWindow(info.hwndCapture).Class == "CLIPBRDWNDCLASS");
    }

    private static readonly HashSet<nint> Tools = [.. new[] { PInvoke.IDC_SIZEALL, PInvoke.IDC_SIZENESW, PInvoke.IDC_SIZENS, PInvoke.IDC_SIZENWSE, PInvoke.IDC_SIZEWE, PInvoke.IDC_CROSS, PInvoke.IDC_NO }.Select(id => (nint)PInvoke.LoadCursor(default, id))];

    private static unsafe bool HasToolPointer()
    {
        var info = new CURSORINFO { cbSize = (uint)sizeof(CURSORINFO) };
        return PInvoke.GetCursorInfo(ref info) && Tools.Contains(info.hCursor);
    }

    private sealed class Receiver : NativeWindow
    {
        private readonly InputThread owner;

        public Receiver(InputThread owner)
        {
            this.owner = owner;
            CreateHandle(new() { Caption = "PopAllInOne", Parent = -3 }); // a window for messages only
        }

        protected override void WndProc(ref Message m)
        {
            switch ((uint)m.Msg)
            {
                case PInvoke.WM_HOTKEY: owner.HotKeyPressed?.Invoke((int)m.WParam); break;
                case PInvoke.WM_RENDERFORMAT: owner.ClipboardWanted?.Invoke((uint)m.WParam); break;
                default: base.WndProc(ref m); break;
            }
        }
    }
}
