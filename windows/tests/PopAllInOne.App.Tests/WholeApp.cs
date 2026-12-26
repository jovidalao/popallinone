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
    internal FrameworkElement Find(Window window, string idOrName)
    {
        FrameworkElement? found = null;
        Until(() => (found = All(window).OfType<FrameworkElement>().FirstOrDefault(e => e.IsVisible && (AutomationProperties.GetAutomationId(e) == idOrName || AutomationProperties.GetName(e) == idOrName))) is { ActualWidth: > 0 }, $"\"{idOrName}\" in {window.GetType().Name}");
        return found!;
    }

    internal Rectangle PlaceOf(FrameworkElement element) => On(() => BarView.OnScreen(element));
    internal void Click(Window window, string idOrName) => Mouse.Click(PlaceOf(Find(window, idOrName)).Middle());

    // MARK: Pictures for a person to look at

    internal static void Shoot(string name, Rectangle? area = null, int around = 24)
    {
        if (Pictures is null) return;
        var part = area is { } a ? Rectangle.Intersect(Rectangle.Inflate(a, around, around), Screens.Desktop) : Screens.Desktop;
        Directory.CreateDirectory(Pictures);
        File.WriteAllBytes(Path.Combine(Pictures, name + ".png"), ScreenPicture.Take(part).EncodePng());
    }
}
