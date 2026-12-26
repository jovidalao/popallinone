using System.Collections.Concurrent;
using System.Diagnostics;
using System.Windows;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Threading;
using Windows.Win32;
using Windows.Win32.Foundation;
using Windows.Win32.UI.Input.KeyboardAndMouse;
using Windows.Win32.UI.WindowsAndMessaging;
using Point = System.Drawing.Point;
using Rectangle = System.Drawing.Rectangle;
using Size = System.Drawing.Size;

namespace PopAllInOne.App;

/// A window above the other apps: the bar, a card, a menu, a panel. It never takes the front from the app the user works in, unless it is there to type in.
/// Its place is in pixels, because one monitor may show more of them per unit than the next.
internal class Floating : Window
{
    private static readonly ConcurrentDictionary<nint, Floating> All = new();
    /// Settings, the history and other windows with a frame. A click there counts as one outside.
    private static readonly ConcurrentDictionary<nint, byte> Framed = new();

    private bool takesFocus;
    private AppWindow before;
    private int slides;
    /// The shadow around it, in units.
    private double shade;
    private bool isShadePassed;

    /// Where a window of this size belongs. Asked again whenever its size changes, until the user has moved it.
    public Func<Size, Rectangle>? Place { get; set; }
    /// The user moved it here.
    protected Point? FixedAt { get; set; }
    /// The user moved it. The argument is where it was.
    public Action<Rectangle>? Moved { get; set; }
    public bool IsLeaving { get; private set; }

    protected Floating(bool takesFocus = false)
    {
        this.takesFocus = takesFocus;
        (WindowStyle, AllowsTransparency, ResizeMode, ShowInTaskbar, Topmost, ShowActivated) = (WindowStyle.None, true, ResizeMode.NoResize, false, true, takesFocus);
        (SizeToContent, WindowStartupLocation, UseLayoutRounding, FontFamily, FontSize) = (SizeToContent.WidthAndHeight, WindowStartupLocation.Manual, true, Ui.Font, 13);
        Background = Brushes.Transparent;
        Title = "PopAllInOne";
        this.Ink(Theme.Text);
        SetResourceReference(ForegroundProperty, Theme.Text);
        TextOptions.SetTextFormattingMode(this, TextFormattingMode.Display);
        MouseLeftButtonDown += (_, e) => { if (CanBeMoved && !e.Handled) Drag(); };
    }

    public AppWindow Native { get; private set; }
    public Rectangle Frame => Native.Handle != default && PInvoke.GetWindowRect(Native.Handle, out var r) ? r : default;
    /// Pixels per unit where it is now.
    public double Scale => Native.Handle == default ? 1 : PInvoke.GetDpiForWindow(Native.Handle) / 96.0;
    /// Empty places in it are a handle.
    protected bool CanBeMoved { get; init; }

    // MARK: Coming and going

    public void Appear(Point near, bool isAnimated = true)
    {
        before = AppWindow.Front;
        var helper = new WindowInteropHelper(this);
        Native = new((HWND)helper.EnsureHandle());
        All[Native.Handle] = this;
        HwndSource.FromHwnd(Native.Handle)!.AddHook(OnMessage);
        AddStyle(WINDOW_EX_STYLE.WS_EX_TOOLWINDOW | (takesFocus ? 0 : WINDOW_EX_STYLE.WS_EX_NOACTIVATE));
        // On the monitor where it will be, so that it is laid out for that one.
        PInvoke.SetWindowPos(Native.Handle, default, near.X, near.Y, 0, 0, SET_WINDOW_POS_FLAGS.SWP_NOSIZE | SET_WINDOW_POS_FLAGS.SWP_NOZORDER | SET_WINDOW_POS_FLAGS.SWP_NOACTIVATE);
        var content = (FrameworkElement)Content;
        shade = content.Margin.Left;
        var moves = isAnimated && !Theme.IsStill;
        if (moves) content.Opacity = 0;
        Show();
        Settle();
        if (takesFocus) TakeFront();
        if (!moves) return;
        content.Animate(OpacityProperty, 1, 0.16, from: 0);
        var grow = new ScaleTransform(0.97, 0.97);
        (content.RenderTransform, content.RenderTransformOrigin) = (grow, new(0.5, 0.5));
        Ui.Animate(grow, ScaleTransform.ScaleXProperty, 1, 0.2);
        Ui.Animate(grow, ScaleTransform.ScaleYProperty, 1, 0.2, () => content.RenderTransform = null);
    }

    /// It has a field, and the user wants to write in it: from now on it is a window like any other.
    public void LetTypingIn()
    {
        if (!takesFocus)
        {
            takesFocus = true;
            AddStyle(WINDOW_EX_STYLE.WS_EX_NOACTIVATE, false);
        }
        TakeFront();
    }

    public void TakeFront()
    {
        Activate();
        Native.Activate();
    }

    /// For everybody else it is gone at once. Only its picture fades.
    public void Leave()
    {
        if (IsLeaving) return;
        IsLeaving = true;
        KeyTakers.Remove(this);
        Gone?.Invoke();
        if (Native.Handle == default || !IsVisible) { Close(); return; }
        LetClicksThrough();
        // The keyboard goes back to the app underneath, not to whichever window Windows picks.
        if (takesFocus && Native.IsFront && before.Exists && !before.IsOurs) before.Activate();
        if (Theme.IsStill) { Close(); return; }
        Fading.Animate(OpacityProperty, 0, 0.12, Close);
    }

    /// What fades when it leaves.
    protected virtual UIElement Fading => (UIElement)Content;

    private void AddStyle(WINDOW_EX_STYLE style, bool isOn = true)
    {
        var now = PInvoke.GetWindowLong(Native.Handle, WINDOW_LONG_PTR_INDEX.GWL_EXSTYLE);
        PInvoke.SetWindowLong(Native.Handle, WINDOW_LONG_PTR_INDEX.GWL_EXSTYLE, isOn ? now | (int)style : now & ~(int)style);
    }

    /// For the mouse it is not there.
    protected void LetClicksThrough() => AddStyle(WINDOW_EX_STYLE.WS_EX_TRANSPARENT);

    /// Comes once, however it goes.
    public event Action? Gone;

    protected override void OnClosed(EventArgs e)
    {
        if (Native.Handle != default) All.TryRemove(Native.Handle, out _);
        if (!IsLeaving) { IsLeaving = true; KeyTakers.Remove(this); Gone?.Invoke(); }
        base.OnClosed(e);
    }

    private nint OnMessage(nint window, int message, nint w, nint l, ref bool handled)
    {
        if (message != PInvoke.WM_MOUSEACTIVATE || takesFocus) return 0;
        handled = true;
        return (nint)PInvoke.MA_NOACTIVATE;
    }

    // MARK: Place

    protected override void OnRenderSizeChanged(SizeChangedInfo info)
    {
        base.OnRenderSizeChanged(info);
        Settle();
    }

    protected override void OnDpiChanged(DpiScale oldDpi, DpiScale newDpi)
    {
        base.OnDpiChanged(oldDpi, newDpi);
        Settle();
    }

    /// In pixels, with the size it has now.
    public virtual void Settle()
    {
        if (Native.Handle == default || !IsVisible || ActualWidth == 0) return;
        var scale = VisualTreeHelper.GetDpi(this).DpiScaleX;
        if (FixedAt is { } at) MoveTo(at);
        else if (Place is { } place) MoveTo(place(new((int)Math.Ceiling(ActualWidth * scale), (int)Math.Ceiling(ActualHeight * scale))).Location);
    }

    public void MoveTo(Point p) => PInvoke.SetWindowPos(Native.Handle, HWND.HWND_TOPMOST, p.X, p.Y, 0, 0, SET_WINDOW_POS_FLAGS.SWP_NOSIZE | SET_WINDOW_POS_FLAGS.SWP_NOACTIVATE | SET_WINDOW_POS_FLAGS.SWP_NOOWNERZORDER);

    /// Follows the mouse until the button is up. A press that goes nowhere is a click. Windows' own way of moving would bring the window to the front.
    public void Drag(Action? click = null)
    {
        slides++;
        var (start, grip) = (Frame, Screens.Pointer);
        var isDrag = false;
        void Move(object? s, MouseEventArgs e)
        {
            var p = Screens.Pointer;
            // A hand that is not quite still while it clicks must not move the window for good.
            isDrag |= Math.Max(Math.Abs(p.X - grip.X), Math.Abs(p.Y - grip.Y)) > 5 * Scale;
            if (!isDrag) return;
            FixedAt = new(start.X + p.X - grip.X, start.Y + p.Y - grip.Y);
            MoveTo(FixedAt.Value);
        }
        void Up(object? s, EventArgs e)
        {
            MouseMove -= Move;
            LostMouseCapture -= Up;
            MouseLeftButtonUp -= Up;
            ReleaseMouseCapture();
            if (isDrag) Moved?.Invoke(start); else click?.Invoke();
        }
        MouseMove += Move;
        MouseLeftButtonUp += Up;
        LostMouseCapture += Up;
        CaptureMouse();
    }

    // MARK: Keys without the focus

    /// Asked on the thread of the input for every key while this window takes keys (`KeyTakers`). True keeps the key from the app in front.
    public virtual bool WantsKey(VIRTUAL_KEY key, KeyModifiers held) => false;
    public virtual void OnKey(VIRTUAL_KEY key, KeyModifiers held) { }

    /// The user did something outside of all these windows: pressed a mouse button or scrolled, or with `isKey` pressed a key.
    public virtual void Away(bool isKey) { }

    /// Moves it there in a moment.
    public void SlideTo(Point to)
    {
        if (Theme.IsStill) { MoveTo(to); return; }
        var (from, watch, mine) = (Frame.Location, Stopwatch.StartNew(), ++slides);
        void Step(object? s, EventArgs e)
        {
            var t = Math.Min(1, watch.Elapsed.TotalSeconds / 0.2);
            if (t >= 1 || IsLeaving || mine != slides) CompositionTarget.Rendering -= Step;
            if (IsLeaving || mine != slides) return;
            var way = 1 - Math.Pow(1 - t, 3);
            MoveTo(new(from.X + (int)Math.Round((to.X - from.X) * way), from.Y + (int)Math.Round((to.Y - from.Y) * way)));
        }
        CompositionTarget.Rendering += Step;
    }

    // MARK: All of them

    public static IReadOnlyList<Floating> Showing => [.. All.Values.Where(w => !w.IsLeaving)];

    /// On any thread. A shadow belongs to what is under it.
    public static bool IsAt(Point p) => AppWindow.At(p) is { IsOurs: true } window && !Framed.ContainsKey(window.Handle) && !(All.TryGetValue(window.Handle, out var popup) && popup.IsShade(p));

    private bool IsShade(Point p)
    {
        var (all, by) = (Frame, (int)(shade * Scale));
        return by > 0 && all.Contains(p) && !Rectangle.Inflate(all, -by, -by).Contains(p);
    }

    private static volatile bool isAnyShadePassed;

    /// On the thread of the input, before Windows looks for the window under the mouse: a press on a shadow goes to the app under it.
    public static void PassShade(Point p, bool isPress)
    {
        if (!isPress && !isAnyShadePassed) return;
        var any = false;
        foreach (var window in All.Values)
        {
            if (window.IsLeaving) continue;
            var isShade = window.IsShade(p);
            if (isShade != window.isShadePassed) window.AddStyle(WINDOW_EX_STYLE.WS_EX_TRANSPARENT, window.isShadePassed = isShade);
            any |= isShade;
        }
        isAnyShadePassed = any;
    }
    public static bool IsFramedAt(Point p) => AppWindow.At(p) is var window && Framed.ContainsKey(window.Handle);

    public static void Register(Window framed) => framed.SourceInitialized += (_, _) =>
    {
        nint handle = new WindowInteropHelper(framed).Handle;
        Framed[handle] = 0;
        framed.Closed += (_, _) => Framed.TryRemove(handle, out _);
    };

    /// Keeps them out of a picture of the screen that is taken now, also those that still fade. Other tools can still take pictures of them.
    public static T LeftOut<T>(Func<T> takePicture)
    {
        var all = All.Keys.ToArray();
        foreach (var window in all) PInvoke.SetWindowDisplayAffinity((HWND)window, WINDOW_DISPLAY_AFFINITY.WDA_EXCLUDEFROMCAPTURE);
        if (all.Length > 0) { PInvoke.DwmFlush(); PInvoke.DwmFlush(); }
        try { return takePicture(); }
        finally { foreach (var window in all) PInvoke.SetWindowDisplayAffinity((HWND)window, WINDOW_DISPLAY_AFFINITY.WDA_NONE); }
    }
}

/// Who gets the keys while another app keeps the focus: the window that was opened last.
internal static class KeyTakers
{
    private static volatile Floating[] all = [];
    /// The keys have to be watched, or no longer.
    public static Action<bool>? Changed { get; set; }

    public static void Add(Floating window) { all = [.. all.Where(w => w != window), window]; Changed?.Invoke(true); }
    public static void Remove(Floating window)
    {
        if (!all.Contains(window)) return;
        all = [.. all.Where(w => w != window)];
        Changed?.Invoke(all.Length > 0);
    }

    /// On the thread of the input. False: nobody here wants this key.
    public static bool Press(VIRTUAL_KEY key, KeyModifiers held, bool isRepeat)
    {
        if (all is not [.., var top] || !top.WantsKey(key, held)) return false;
        // A key that is held down moves on, or deletes on. Everything else happens once.
        if (isRepeat && key is not (VIRTUAL_KEY.VK_LEFT or VIRTUAL_KEY.VK_RIGHT or VIRTUAL_KEY.VK_UP or VIRTUAL_KEY.VK_DOWN or VIRTUAL_KEY.VK_BACK)) return true;
        top.Dispatcher.BeginInvoke(DispatcherPriority.Input, () => { if (!top.IsLeaving) top.OnKey(key, held); });
        return true;
    }
}

/// A window with a frame: settings, the history, a review.
internal class FramedWindow : Window
{
    protected FramedWindow()
    {
        (FontFamily, FontSize, UseLayoutRounding) = (Ui.Font, 13, true);
        this.Ink(Theme.Text);
        SetResourceReference(ForegroundProperty, Theme.Text);
        SetResourceReference(BackgroundProperty, Theme.Window);
        TextOptions.SetTextFormattingMode(this, TextFormattingMode.Display);
        Floating.Register(this);
        KeyDown += (_, e) => { if (e.Key == Key.W && Keyboard.Modifiers == ModifierKeys.Control) { e.Handled = true; Close(); } };
    }

    /// Shows it above everything else, also when it was open already.
    public void Present()
    {
        if (WindowState == WindowState.Minimized) WindowState = WindowState.Normal;
        Show();
        Activate();
        new AppWindow((HWND)new WindowInteropHelper(this).Handle).Activate();
    }
}
