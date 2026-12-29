using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using PopAllInOne.Tests;

namespace PopAllInOne.App.Tests;

[Collection("app")]
public sealed class SettingsWindowTests(WholeApp app) : IDisposable
{
    public void Dispose()
    {
        app.On(() => app.It.Store.Change(s => (s.AppLanguage, s.AppearancePreset, s.AppRules) = (AppLanguage.English, AppearancePreset.Light, [])));
        app.On(() => Theme.Use(AppearancePreset.Light));
        app.Reset();
    }

    private SettingsWindow Open(SettingsPage page = SettingsPage.General)
    {
        app.On(() => app.It.OpenSettings(page));
        return app.Framed<SettingsWindow>();
    }

    [Theory]
    [InlineData(AppLanguage.English, AppearancePreset.Light)]
    [InlineData(AppLanguage.SimplifiedChinese, AppearancePreset.Dark)]
    public void EveryPageOpens(AppLanguage language, AppearancePreset theme)
    {
        app.On(() => { app.It.Store.Change(s => (s.AppLanguage, s.AppearancePreset) = (language, theme));  });
        app.On(() => app.It.Store.Change(s => s.AppRules = [new() { BundleIdentifier = "notepad.exe", AppName = "Notepad", DisableSelectionPopup = true }, AppRule.Website("mail.example.com")]));
        var window = Open();
        foreach (var page in Enum.GetValues<SettingsPage>())
        {
            app.On(() => app.It.OpenSettings(page));
            Thread.Sleep(250);
            var view = app.On(() => window.View!);
            var name = $"settings-{page.ToString().ToLowerInvariant()}-{(language == AppLanguage.English ? "en" : "zh")}";
            if (page == SettingsPage.General) WholeApp.Shoot(name + "-window", app.On(() => WholeApp.FrameOf(window)));
            app.Draw(name, view, Theme.Window);
            // Somebody who cannot see it gets a name for everything that can be pressed or filled in.
            foreach (var control in app.Controls(window))
                Assert.True(app.On(() => WholeApp.NameOf(control)).Trim().Length > 0, $"{page}: a {control.GetType().Name} without a name at {app.PlaceOf(control)}");
            // Nothing is wider than the page.
            Assert.True(app.On(() => view.DesiredSize.Width <= ((ScrollViewer)view.Parent).ViewportWidth + 1), $"{page} is too wide");
        }
        Assert.Empty(Icons.Missing);
    }

    [Fact]
    public void LinksOpenSpecificSettingsAndTheTrayReopensTheGuide()
    {
        app.On(() => app.It.OpenFromOutside(["popallinone://settings?tab=services&sub=notes"]));
        var window = app.Framed<SettingsWindow>();
        app.Until(() => window.View is ServicesPage { Page: ServicePage.Notes }, "the requested service");
        app.On(window.Close);
        app.On(app.It.ShowTray);
        var menu = app.Opened<Menu>();
        Assert.Contains("Settings…", app.TextIn(menu));
        WholeApp.Shoot("tray", app.On(() => WholeApp.FrameOf(menu)));
        app.On(app.It.ShowTray);
        app.Until(() => !app.IsOpen<Menu>(), "the tray to close");
        app.On(() => app.It.OpenFromOutside(["popallinone://onboarding"]));
        var guide = app.Framed<GuideWindow>();
        foreach (var label in new[] { "Select text", "Highlight words", "Find PopAllInOne" })
        {
            app.Until(() => app.TextIn(guide).Contains(label), label);
            // Wait for WPF to render the newly swapped page before taking the desktop screenshot.
            app.On(() => guide.UpdateLayout());
            Thread.Sleep(250);
            WholeApp.Shoot("guide-" + label.Split(' ')[0], app.On(() => WholeApp.FrameOf(guide)));
            app.Click(guide, label.StartsWith("Find") ? "Done" : "Next");
        }
        app.Until(() => !app.IsFramedOpen<GuideWindow>(), "the guide to close");
        Assert.True(app.It.Settings.HasCompletedOnboarding);
    }

    [Fact]
    public void NeitherAFileNorADraftCanSkipSourceReview()
    {
        Repository.UsePaio();
        var file = Path.Combine(Repository.Root(), "Plugins", "slugify.paio");
        var before = app.On(() => app.It.Plugins.All.Count);
        app.On(() => app.It.OpenFromOutside(["//attacker.invalid/share/evil.paio", @"\\attacker.invalid\share\evil.paio"]));
        Assert.Null(app.It.Reviews.Current);
        app.On(() => app.It.OpenFromOutside([file]));
        var review = app.Framed<PluginReviewWindow>();
        Assert.NotNull(app.On(() => review.Icon));
        app.On(review.Close);
        app.Until(() => app.It.Reviews.Current is null, "file review to end");
        app.On(() => app.It.OpenSettings(SettingsPage.Plugins, plugin: File.ReadAllText(file)));
        var window = app.Framed<SettingsWindow>();
        app.Click(window, "Review & Save…");
        review = app.Framed<PluginReviewWindow>();
        app.On(review.Close);
        app.Until(() => app.It.Reviews.Current is null, "draft review to end");
        Assert.Equal(before, app.On(() => app.It.Plugins.All.Count));
    }

    [Fact]
    public void AllServiceCategoriesHaveTheirOwnSettings()
    {
        var window = Open(SettingsPage.Services);
        foreach (var page in Enum.GetValues<ServicePage>())
        {
            app.On(() => window.Show(SettingsPage.Services, page));
            app.Until(() => window.View is ServicesPage { ActualWidth: > 0 } service && service.Page == page, $"{page} settings");
            var view = app.On(() => window.View!);
            app.Draw($"service-{page}", view, Theme.Window);
            foreach (var control in app.Controls(window))
                Assert.True(app.On(() => WholeApp.NameOf(control)).Trim().Length > 0, $"{page}: unnamed {control.GetType().Name}");
        }
    }

    [Fact]
    public void RecordingAKeyReleasesTheOldOneAndRestoresItOnCancel()
    {
        var window = Open(SettingsPage.Shortcuts);
        var action = ShortcutAction.SmartBrush;
        var before = app.It.Settings.Shortcut(action);
        app.Click(window, $"{action.Title()} · {before}");
        app.Until(() => app.It.Shortcuts.IsSuspended, "recording");
        Hand.Press(0, Windows.Win32.UI.Input.KeyboardAndMouse.VIRTUAL_KEY.VK_ESCAPE);
        app.Until(() => !app.It.Shortcuts.IsSuspended, "shortcuts to resume");
        Assert.Equal(before, app.It.Settings.Shortcut(action));
    }

    [Fact]
    public async Task EnterAndSpaceNeverGrantAccessToHistory()
    {
        var answer = ((IAgentHost)app.It).Ask("Allow access?", "test");
        Assert.False(await answer); // off
        try
        {
            app.On(() => app.It.Store.Change(s => { s.AgentAccessEnabled = true; s.AgentCapabilities = [AgentCapability.HistoryText.Raw()]; }));
            // Space must hit the focused "Don't Allow" button rather than accidentally approving.
            var spaceAsk = ((IAgentHost)app.It).Ask("Allow access?", "test");
            var dialog = app.Framed<AgentQuestion>();
            Assert.NotNull(app.On(() => dialog.Icon));
            app.Until(() => dialog.IsActive && dialog.IsKeyboardFocusWithin, "the agent prompt to take focus");
            Hand.Press(0, Windows.Win32.UI.Input.KeyboardAndMouse.VIRTUAL_KEY.VK_SPACE);
            Assert.False(await spaceAsk.WaitAsync(TimeSpan.FromSeconds(5), TestContext.Current.CancellationToken));

            var request = app.It.Agents.Answer(new("history_search", new Dictionary<string, string>(), "test"));
            var enterDialog = app.Framed<AgentQuestion>();
            app.Until(() => enterDialog.IsActive && enterDialog.IsKeyboardFocusWithin, "the history prompt to take focus");
            Hand.Press(0, Windows.Win32.UI.Input.KeyboardAndMouse.VIRTUAL_KEY.VK_RETURN);
            Assert.True((await request.WaitAsync(TimeSpan.FromSeconds(5), TestContext.Current.CancellationToken)).IsError);
            Assert.Null(app.It.Agents.HistoryAllowedUntil);
        }
        finally
        {
            app.On(() => app.It.Store.Change(s => { s.AgentAccessEnabled = false; s.AgentCapabilities = new Settings().AgentCapabilities; }));
        }
    }

    [Fact]
    public void ASwitchChangesTheSettingAndFollowsIt()
    {
        var window = Open(SettingsPage.Selection);
        var name = "Press Ctrl+C Twice to Show the Action Bar";
        var control = (ToggleButton)app.Find(window, name);
        Assert.True(app.On(() => control.IsChecked));
        app.Click(window, name);
        app.Until(() => !app.It.Settings.DoubleCopySummonEnabled, "the setting to change");
        app.On(() => app.It.Store.Change(s => s.DoubleCopySummonEnabled = true)); // from elsewhere
        app.Until(() => control.IsChecked == true, "the switch to follow");
        // Only once something differs from the defaults there is a way back to them.
        app.Click(window, "Keep Replaced Text on Clipboard");
        app.Click(window, "Restore Defaults");
        app.Until(() => !app.It.Settings.KeepPastedTextOnClipboard, "the default to come back");
    }

    [Fact]
    public void TheSearchLeadsToThePage()
    {
        var window = Open();
        Hand.Press(KeyModifiers.Control, Windows.Win32.UI.Input.KeyboardAndMouse.VIRTUAL_KEY.VK_F);
        Hand.Type("position");
        app.Until(() => app.TextIn(window).Contains("Screenshot Card Position"), "the result");
        WholeApp.Shoot("settings-search", app.On(() => WholeApp.FrameOf(window)));
        Hand.Press(0, Windows.Win32.UI.Input.KeyboardAndMouse.VIRTUAL_KEY.VK_RETURN);
        app.Until(() => window.Page == SettingsPage.Brush, "the page to open");
        app.Until(() => app.TextIn(window).Contains("Circle Screenshot"), "the new page to finish layout");
    }

    [Fact]
    public void TheLanguageChangesEverythingAtOnce()
    {
        var window = Open();
        Assert.Contains("Startup", app.TextIn(window));
        app.On(() => app.It.Store.Change(s => s.AppLanguage = AppLanguage.SimplifiedChinese));
        app.Until(() => app.TextIn(window).Contains("启动"), "the page in Chinese");
        var text = app.TextIn(window);
        Assert.Contains("屏幕画笔", text);
        Assert.DoesNotContain("Startup", text);
    }

    [Fact]
    public void ARuleForAnAppIsAddedChangedAndRemoved()
    {
        var window = Open(SettingsPage.Selection);
        var page = (SelectionPage)app.On(() => window.View!);
        app.On(() => page.AddRule("keepass.exe", "KeePass")); // needs no rule
        Assert.Empty(app.It.Settings.AppRules);
        app.On(() => page.AddRule("notepad.exe", "Notepad"));
        var mode = (ComboBox)app.Find(window, "Notepad");
        Assert.True(app.It.Settings.IsSelectionDisabled("notepad.exe"));
        app.On(() => mode.SelectedIndex = 1);
        app.Until(() => app.It.Settings.IsShortcutOnly("notepad.exe") && !app.It.Settings.IsSelectionDisabled("notepad.exe"), "the rule to change");
        app.Click(window, "Remove the rule for Notepad");
        app.Until(() => app.It.Settings.AppRules.Count == 0, "the rule to go");
    }

    [Fact]
    public async Task ABackupComesBackAndItsPluginsAreReviewed()
    {
        Repository.UsePaio();
        var file = Path.Combine(app.Home.Home, "backup.json");
        var plugin = File.ReadAllText(Path.Combine(Repository.Root(), "Plugins", "slugify.paio"));
        var settings = Settings.Read(app.It.Settings.ToJson()); // the other tests go on with the AI that is set up here
        (settings.MaxPrimaryActions, settings.CliConfigs) = (7, [new() { Id = "cli.own", Name = "Own", Kind = CliKind.Custom, ExecutableNameOrPath = "own.exe", IsEnabled = true, CustomCommandTemplate = "own {{input}}" }]);
        await File.WriteAllTextAsync(file, Backup.Export(settings, [plugin]), TestContext.Current.CancellationToken);
        var window = Open();
        await app.On(() => ((GeneralPage)window.View!).Import(file));
        Assert.Equal(7, app.It.Settings.MaxPrimaryActions);
        Assert.False(app.It.Settings.CliConfigs.First(c => c.Id == "cli.own").IsEnabled); // a program from a file does not run by itself
        var review = app.Framed<PluginReviewWindow>();
        app.On(review.Close);
        app.Until(() => app.It.Reviews.Current is null, "the review to end");
        app.On(() => app.It.Store.Change(s => (s.MaxPrimaryActions, s.CliConfigs) = (new Settings().MaxPrimaryActions, CliTool.Defaults)));
    }

    [Fact]
    public void WindowsStartsItWhenTheUserWants()
    {
        Assert.False(Startup.IsOn);
        try
        {
            Startup.IsOn = true;
            Assert.True(Startup.IsOn);
            Assert.False(Startup.IsVetoed);
        }
        finally { Startup.IsOn = false; }
        Assert.False(Startup.IsOn);
    }
}
