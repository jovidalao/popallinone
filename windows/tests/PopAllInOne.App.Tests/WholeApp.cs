using System.Drawing;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Media;
using PopAllInOne.Tests;
using Point = System.Drawing.Point;

namespace PopAllInOne.App.Tests;

[CollectionDefinition("app")]
public sealed class AppCollection : ICollectionFixture<WholeApp>;

/// The whole app, started like Windows starts it, on a thread of its own in the process of the tests. Its files are in a folder of its own, and its network answers what the test says.
public sealed class WholeApp : IDisposable
{
    public static readonly string? Pictures = Environment.GetEnvironmentVariable("SCREENSHOTS");

    public Sandbox Home { get; } = new();
    private readonly Thread thread;
    private App app = null!;
    internal Coordinator It => app.Coordinator!;

    public WholeApp()
    {
        using (var store = new SettingsStore())
        {
            store.Change(s =>
            {
                (s.HasCompletedOnboarding, s.AppLanguage, s.AppearancePreset, s.PreferredAIRoute, s.ActiveAPIProviderID, s.ActiveTranslationProviderID) = (true, AppLanguage.English, AppearancePreset.Light, AiRoute.DirectApi, "test", "trans.ai");
                s.ApiProviders = [new() { Id = "test", Name = "Test AI", ProtocolKind = ApiProtocol.OpenAI, BaseURL = "http://127.0.0.1:1/v1", Model = "m", RequiresAPIKey = false }];
                (s.DefaultTranslationTarget, s.SecondTranslationLanguage) = (TranslationLanguage.SimplifiedChinese, TranslationLanguage.English);
            });
            store.Save();
        }
        thread = new(() =>
        {
            app = new();
            app.InitializeComponent();
            app.Run();
        }) { IsBackground = true, Name = "App" };
        thread.SetApartmentState(ApartmentState.STA);
        thread.Start();
        Target.Until(() => app?.Coordinator is not null, "the app to start");
        On(() => 0);
        Thread.Sleep(500); // the shortcuts and the hooks
        Reset();
    }

    public void Dispose()
    {
        On(() => { app.Shutdown(); return 0; });
        thread.Join(5000);
        Home.Dispose();
    }

    internal T On<T>(Func<T> work) => app.Dispatcher.Invoke(work);
    internal void On(Action work) => app.Dispatcher.Invoke(work);
    /// Keeps the thread of the interface busy, and does not wait for it.
    internal void Keep(int milliseconds) => app.Dispatcher.BeginInvoke(() => Thread.Sleep(milliseconds));

    /// Closes everything, for the next test.
    internal void Reset()
    {
        On(() =>
        {
            It.Brush?.End();
            It.CloseCards();
            foreach (var window in Floating.Showing) window.Leave();
            foreach (var window in app.Windows.OfType<FramedWindow>().ToList()) window.Close();
        });
        Home.Answer = _ => new(System.Net.HttpStatusCode.NotFound);
        Mouse.MoveTo(new(5, 700));
        Thread.Sleep(250);
    }

    internal void Until(Func<bool> isDone, string what, int seconds = 20) => Target.Until(() => On(isDone), what, seconds);

    /// The window of this kind that is open, once it is there and has come to rest.
    internal T Opened<T>() where T : Floating
    {
        T? found = null;
        Until(() => (found = Floating.Showing.OfType<T>().FirstOrDefault()) is { IsVisible: true, ActualWidth: > 0 }, typeof(T).Name + " to open");
        Thread.Sleep(350);
        return found!;
    }

    internal bool IsOpen<T>() where T : Floating => On(() => Floating.Showing.OfType<T>().Any());

    /// The same for a window with a frame.
    internal T Framed<T>() where T : FramedWindow
    {
        T? found = null;
        Until(() => (found = app.Windows.OfType<T>().LastOrDefault()) is { IsVisible: true, ActualWidth: > 0 }, typeof(T).Name + " to open");
        Thread.Sleep(350);
        return found!;
    }

    internal bool IsFramedOpen<T>() where T : FramedWindow => On(() => app.Windows.OfType<T>().Any(w => w.IsVisible));
    internal static Rectangle FrameOf(Window window) => new AppWindow((global::Windows.Win32.Foundation.HWND)new System.Windows.Interop.WindowInteropHelper(window).Handle).Frame ?? default;

    // MARK: Finding and pressing

    private static IEnumerable<DependencyObject> All(DependencyObject root)
    {
        for (var i = 0; i < VisualTreeHelper.GetChildrenCount(root); i++)
        {
            var child = VisualTreeHelper.GetChild(root, i);
            yield return child;
            foreach (var one in All(child)) yield return one;
        }
    }

    /// Everything written in a window.
    internal string TextIn(Window window) => On(() => string.Join("\n", All(window).Select(e => e switch
    {
        System.Windows.Controls.TextBlock t => t.Text,
        System.Windows.Controls.TextBox t => t.Text,
        System.Windows.Controls.RichTextBox t => new System.Windows.Documents.TextRange(t.Document.ContentStart, t.Document.ContentEnd).Text,
        _ => ""
    }).Where(t => t.Length > 0)));

    /// By its id for tests, or by the name that a screen reader says.
    private static FrameworkElement? VisibleControl(Window window, string name) =>
        All(window).OfType<FrameworkElement>().FirstOrDefault(e => e.IsVisible && (AutomationProperties.GetAutomationId(e) == name || AutomationProperties.GetName(e) == name));

    internal FrameworkElement Find(Window window, string idOrName)
    {
        FrameworkElement? found = null;
        Until(() => (found = VisibleControl(window, idOrName)) is { ActualWidth: > 0 }, $"\"{idOrName}\" in {window.GetType().Name}");
        return found!;
    }

    internal Rectangle PlaceOf(FrameworkElement element) => On(() => BarView.OnScreen(element));
    internal void Click(Window window, string idOrName)
    {
        var element = Find(window, idOrName);
        Until(() =>
        {
            if (VisibleControl(window, idOrName) is not { ActualWidth: > 0 } current) return false;
            element = current;
            element.BringIntoView();
            window.UpdateLayout();
            return window.IsAncestorOf(element) && element.IsVisible && FrameOf(window).Contains(BarView.OnScreen(element).Middle());
        }, $"the control {idOrName} to be on screen");
        // Fluent animated scrolling can continue after layout. Wait until the actual hit is the button.
        Until(() =>
        {
            var point = BarView.OnScreen(element).Middle();
            var hit = window.InputHitTest(window.PointFromScreen(new(point.X, point.Y))) as DependencyObject;
            return hit != null && (hit == element || element.IsAncestorOf(hit));
        }, $"the pointer to reach {idOrName}");
        // A WPF hit test alone does not tell us whether a window above this one receives the click.
        Mouse.MoveTo(PlaceOf(element).Middle());
        Until(() => element.IsMouseOver && element.IsEnabled, $"the active control {idOrName} to receive the pointer");
        // After a change, WPF looks again for what is under the mouse once it has nothing better to do. A press that comes before that is lost.
        app.Dispatcher.Invoke(() => { }, System.Windows.Threading.DispatcherPriority.Background);
        Mouse.Click(PlaceOf(element).Middle());
    }

    /// What a screen reader would say for a control. Empty: it would only say its kind.
    internal static string NameOf(FrameworkElement control) => System.Windows.Automation.Peers.UIElementAutomationPeer.CreatePeerForElement(control)?.GetName() ?? "";
    internal IEnumerable<FrameworkElement> Controls(Window window) => On(() => All(window).OfType<System.Windows.Controls.Control>().Where(c => c.IsVisible && c.TemplatedParent is null
        && c is System.Windows.Controls.Primitives.ButtonBase or System.Windows.Controls.TextBox or System.Windows.Controls.ComboBox or System.Windows.Controls.PasswordBox or System.Windows.Controls.Primitives.RangeBase { Focusable: true }).ToList<FrameworkElement>());

    /// All of an element, also what is scrolled out of sight.
    internal void Draw(string name, FrameworkElement element, string background)
    {
        if (Pictures is null) return;
        On(() =>
        {
            var (w, h) = (element.ActualWidth + element.Margin.Left + element.Margin.Right, element.ActualHeight + element.Margin.Top + element.Margin.Bottom);
            var visual = new DrawingVisual();
            using (var dc = visual.RenderOpen())
            {
                dc.DrawRectangle(Theme.Brush(background), null, new(0, 0, w, h));
                dc.DrawRectangle(new VisualBrush(element) { Stretch = Stretch.None, AlignmentX = AlignmentX.Left, AlignmentY = AlignmentY.Top }, null, new(element.Margin.Left, element.Margin.Top, element.ActualWidth, element.ActualHeight));
            }
            var picture = new System.Windows.Media.Imaging.RenderTargetBitmap((int)Math.Ceiling(w), (int)Math.Ceiling(h), 96, 96, PixelFormats.Pbgra32);
            picture.Render(visual);
            var file = new System.Windows.Media.Imaging.PngBitmapEncoder { Frames = { System.Windows.Media.Imaging.BitmapFrame.Create(picture) } };
            Directory.CreateDirectory(Pictures);
            using var stream = File.Create(Path.Combine(Pictures, name + ".png"));
            file.Save(stream);
        });
    }

    // MARK: Pictures for a person to look at

    internal static void Shoot(string name, Rectangle? area = null, int around = 24)
    {
        if (Pictures is null) return;
        var part = area is { } a ? Rectangle.Intersect(Rectangle.Inflate(a, around, around), Screens.Desktop) : Screens.Desktop;
        Directory.CreateDirectory(Pictures);
        File.WriteAllBytes(Path.Combine(Pictures, name + ".png"), ScreenPicture.Take(part).EncodePng());
    }
}
