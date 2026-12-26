using System.Runtime.InteropServices;
using Microsoft.Win32;
using Velopack;
using Velopack.Sources;

namespace PopAllInOne.App;

/// Installer hooks run before WPF, the single-instance check, or any access to captures.
internal static class Distribution
{
    [STAThread]
    public static void Main()
    {
        VelopackApp.Build().SetAutoApplyOnStartup(AppInfo.IsRelease && Updates.AutoUpdateEnabled)
            .OnAfterInstallFastCallback(_ => Register())
            .OnAfterUpdateFastCallback(_ => { Register(); Startup.Refresh(); AgentSetup.OfUser.RefreshIfInstalled(); })
            .OnBeforeUninstallFastCallback(_ => Unregister())
            .Run();
        var app = new App();
        app.InitializeComponent();
        app.Run();
    }

    private const string Classes = @"Software\Classes\", Protocol = "popallinone", Plugin = "PopAllInOne.Plugin";
    private static string Open => $"\"{Environment.ProcessPath}\" \"%1\"";

    private static void Register()
    {
        using var classes = Registry.CurrentUser.CreateSubKey(Classes);
        foreach (var name in new[] { Protocol, Plugin })
        {
            using var key = classes.CreateSubKey(name);
            key.SetValue("", name == Protocol ? "URL:PopAllInOne" : "PopAllInOne Plugin");
            if (name == Protocol) key.SetValue("URL Protocol", "");
            using var icon = key.CreateSubKey("DefaultIcon");
            var path = name == Protocol ? Environment.ProcessPath : Path.Combine(AppContext.BaseDirectory, "Plugin.ico");
            icon.SetValue("", $"\"{path}\",0");
            using var command = key.CreateSubKey(@"shell\open\command");
            command.SetValue("", Open);
        }
        using var extension = classes.CreateSubKey(".paio");
        if (extension.GetValue("") is not string { Length: > 0 }) extension.SetValue("", Plugin);
        using var choices = extension.CreateSubKey("OpenWithProgids");
        choices.SetValue(Plugin, Array.Empty<byte>(), RegistryValueKind.None);
    }

    private static void Unregister()
    {
        Startup.RemoveIfOurs();
        using var classes = Registry.CurrentUser.OpenSubKey(Classes, writable: true);
        if (classes is null) return;
        foreach (var name in new[] { Protocol, Plugin })
        {
            using var command = classes.OpenSubKey(name + @"\shell\open\command");
            if (command?.GetValue("") as string != Open) continue;
            classes.DeleteSubKeyTree(name, false);
            if (name != Plugin) continue;
            using var extension = classes.OpenSubKey(".paio", writable: true);
            if (extension?.GetValue("") as string == Plugin) extension.DeleteValue("", false);
            using var choices = extension?.OpenSubKey("OpenWithProgids", writable: true);
            choices?.DeleteValue(Plugin, false);
        }
    }
}

/// Only an installed stable Windows build can use the release feed. Previews and portable builds stay offline.
internal sealed class Updates : IDisposable
{
    private readonly UpdateManager? manager;
    private readonly CancellationTokenSource lifetime = new();
    private bool checking;
    public bool Available => manager is not null;
    public string? PendingVersion => manager?.UpdatePendingRestart?.Version.ToString();
    public event Action? Changed;
    internal static bool AutoUpdateEnabled => Remembered.Get("updates.auto") != "off";
    public bool Automatic
    {
        get => AutoUpdateEnabled;
        set => Remembered.Set("updates.auto", value ? "on" : "off");
    }

    public Updates()
    {
        if (!AppInfo.IsRelease) return;
        var arch = RuntimeInformation.ProcessArchitecture;
        if (arch is not (Architecture.Arm64 or Architecture.X64)) return;
        var source = new GithubSource("https://github.com/jovidalao/popallinone", null, false);
        var updater = new UpdateManager(source, new UpdateOptions { ExplicitChannel = arch == Architecture.Arm64 ? "win-arm64" : "win-x64" });
        if (updater.IsInstalled && !updater.IsPortable && updater.AppId == "PopAllInOne.Windows") manager = updater;
    }

    public void RestartToUpdate()
    {
        if (manager?.UpdatePendingRestart is not { } pending) return;
        if (!Parts.Confirm(null, L($"Restart to install {pending.Version}?", $"重启并安装 {pending.Version}？"), L("Close any unsaved edits first.", "请先保存正在编辑的内容。"), L("Restart", "重启"))) return;
        manager.WaitExitThenApplyUpdates(pending, true, true, []);
        System.Windows.Application.Current.Shutdown();
    }

    public async Task Check(bool automatic)
    {
        if (manager is null || checking || lifetime.IsCancellationRequested) return;
        if (automatic && (!Automatic || long.TryParse(Remembered.Get("updates.last"), out var last) && DateTimeOffset.UtcNow.ToUnixTimeSeconds() - last < 86400)) return;
        checking = true;
        try
        {
            var pending = manager.UpdatePendingRestart;
            if (pending is null)
            {
                var update = await manager.CheckForUpdatesAsync();
                if (lifetime.IsCancellationRequested || automatic && !Automatic) return;
                Remembered.Set("updates.last", DateTimeOffset.UtcNow.ToUnixTimeSeconds().ToString());
                if (update is null || update.IsDowngrade)
                {
                    if (!automatic) Toast.Show(L("PopAllInOne is up to date.", "已是最新版本。"));
                    return;
                }
                pending = update.TargetFullRelease;
                if (pending.PackageId != manager.AppId) throw new InvalidDataException();
                await manager.DownloadUpdatesAsync(update, cancelToken: lifetime.Token);
                Changed?.Invoke();
            }
            if (lifetime.IsCancellationRequested) return;
            if (automatic)
            {
                Toast.Show(L($"Version {pending.Version} will install on next launch. Restart now from Settings › About.", $"版本 {pending.Version} 将在下次启动时安装，可在设置 › 关于中立即重启。"), seconds: 6);
                return;
            }
            RestartToUpdate();
        }
        catch (Exception error)
        {
            if (!automatic && !lifetime.IsCancellationRequested) Toast.Warn(L("Could not update. Try again later.", "暂时无法更新，请稍后再试。"));
            Trace.Note(error);
        }
        finally { checking = false; }
    }

    public void Dispose() { lifetime.Cancel(); lifetime.Dispose(); }
}
