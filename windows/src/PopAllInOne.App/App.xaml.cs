using System.Windows;
using System.Windows.Threading;

namespace PopAllInOne.App;

public partial class App : Application
{
    private OneInstance? instance;
    private Coordinator? coordinator;

    internal static ClipboardStore Clipboard { get; set; } = null!;
    internal Coordinator? Coordinator => coordinator;

    protected override void OnStartup(StartupEventArgs e)
    {
        base.OnStartup(e);
        instance = OneInstance.Claim(e.Args);
        if (instance is null) { Shutdown(); return; }
        CatchWhatIsLeft();

        var input = new InputThread();
        Clipboard = new(input);
        Platform.Connect(Clipboard);
        var store = new SettingsStore();
        Loc.SetAppLanguage(store.Current.AppLanguage);
        Theme.Start(store.Current.AppearancePreset);
        coordinator = new(store, new History(null, Platform.ReadText), new PluginStore(), input, Clipboard, new Automation());
        var pending = new Queue<string[]>();
        var ready = false;
        instance.Listen(asked => Dispatcher.BeginInvoke(() => { if (ready) coordinator.OpenFromOutside(asked); else pending.Enqueue(asked); }));
        Ui.Go(async () =>
        {
            try { await coordinator.Start(); }
            catch (Exception error)
            {
                Trace.Note(error);
                MessageBox.Show(L($"PopAllInOne could not start: {error.Message}", $"PopAllInOne 启动失败：{error.Message}"), "PopAllInOne", MessageBoxButton.OK, MessageBoxImage.Error);
                Shutdown(1);
                return;
            }
            ready = true;
            if (!store.Current.HasCompletedOnboarding && e.Args.Length == 0) coordinator.ShowGuide();
            if (e.Args.Length > 0) coordinator.OpenFromOutside(e.Args);
            while (pending.TryDequeue(out var asked)) coordinator.OpenFromOutside(asked);
        });
    }

    protected override void OnExit(ExitEventArgs e)
    {
        coordinator?.Dispose();
        coordinator?.Input.Dispose();
        instance?.Dispose();
        base.OnExit(e);
    }

    /// A mistake in one window must not take the whole app with it. What happened is noted without any text of the user.
    private void CatchWhatIsLeft()
    {
        DispatcherUnhandledException += (_, e) =>
        {
            e.Handled = true;
            Trace.Note(e.Exception);
            Toast.Show(L($"Something went wrong: {e.Exception.Message}", $"出错了：{e.Exception.Message}"), Toast.Kind.Warning, 5);
        };
        TaskScheduler.UnobservedTaskException += (_, e) => { Trace.Note(e.Exception); e.SetObserved(); };
    }
}
