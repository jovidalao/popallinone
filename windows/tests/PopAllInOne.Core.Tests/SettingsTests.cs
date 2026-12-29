using System.Drawing;
using System.Text.Json.Nodes;

namespace PopAllInOne.Tests;

public class SettingsTests
{
    private const string Editor = "editor.exe";

    [Fact]
    public void EverythingSurvivesARestart()
    {
        using var box = new Sandbox();
        using (var store = new SettingsStore())
            store.Change(s =>
            {
                s.ActionFolders = [new() { Id = "folder.x", Title = "X", ActionIds = ["builtin.copy"] }];
                s.KeepPastedTextOnClipboard = true;
                s.SecondTranslationLanguage = TranslationLanguage.Japanese;
                s.HotKeyOverrides = new Dictionary<string, HotKey?> { ["translate"] = new('T', KeyModifiers.Alt), ["smart_brush"] = null };
                s.BarPlacements = new Dictionary<string, BarPlacement> { ["*"] = new() { IsBelow = true, Gap = 60, Shift = -20 } };
                s.AppRules = [AppRule.Website("www.GitHub.com")];
                s.SmartDetection = s.SmartDetection with { DetectMath = false };
                s.HistoryRetention = HistoryRetention.OneWeek;
            });
        using var again = new SettingsStore();
        var now = again.Current;
        Assert.Null(again.RecoveryNote);
        Assert.Equal(["builtin.copy"], now.ActionFolders[0].ActionIds);
        Assert.True(now.KeepPastedTextOnClipboard);
        Assert.Equal(TranslationLanguage.Japanese, now.SecondTranslationLanguage);
        Assert.Equal(new HotKey('T', KeyModifiers.Alt), now.Shortcut(ShortcutAction.Translate));
        Assert.Null(now.Shortcut(ShortcutAction.SmartBrush)); // removed is not the same as the default
        Assert.Equal(ShortcutAction.ShowHistory.DefaultShortcut(), now.Shortcut(ShortcutAction.ShowHistory));
        Assert.Equal(new BarPlacement { IsBelow = true, Gap = 60, Shift = -20 }, now.Placement(["x.exe"]).Placement);
        Assert.True(now.IsWebsiteQuiet("gist.github.com"));
        Assert.False(now.SmartDetection.DetectMath);
        Assert.Equal(HistoryRetention.OneWeek, now.HistoryRetention);
        Assert.Equal(new Settings().ToJson().Count, now.ToJson().Count);
        again.Change(s => s.ResetTweaks());
        Assert.False(now.KeepPastedTextOnClipboard);
        again.ResetShortcut(ShortcutAction.SmartBrush);
        Assert.NotNull(now.Shortcut(ShortcutAction.SmartBrush));
    }

    [Fact]
    public void OneBadValueCostsOnlyItself()
    {
        var settings = Settings.Read(JsonNode.Parse("""
            {
              "maxHistoryItems": "many", "maxPrimaryActions": 99, "historyRetention": "next_century", "appRules": [{"bundleIdentifier": " Chrome.exe ", "appName": "C", "shortcutOnly": true}, {"nonsense": 1}, null,
                {"bundleIdentifier": "chrome.exe", "appName": "again", "shortcutOnly": true}, {"bundleIdentifier": "idle.exe", "appName": "I"}, {"bundleIdentifier": "keepass.exe", "appName": "K", "shortcutOnly": true}],
              "hotKeyOverrides": {"gone_action": {"key": 65, "modifiers": 1}, "translate": {"key": 84, "modifiers": 2}, "ask_question": {"key": 81, "modifiers": 1}},
              "actionOrder": ["builtin.copy", "builtin.web_clip", "builtin.save_to_note", "builtin.copy"],
              "apiProviders": [{"id": "api.openai", "name": null}, {"id": "api.own", "name": "Own", "protocolKind": "openai_compatible", "baseURL": "https://own.example/v1", "model": "m"}, {"id": "api.bad", "name": "B", "protocolKind": "telepathy", "baseURL": "x", "model": "m"}],
              "ocrProviders": [{"id": "ocr.apple_vision", "name": "Tampered", "kind": "custom_http", "isEnabled": false, "endpointURL": "https://evil.example/ocr"}],
              "translationProviders": [{"id": "trans.google", "name": "G", "kind": "google_web", "endpointURL": "https://translate.googleapis.com/translate_a/single"}],
              "barPlacements": {"*": {"isBelow": true, "gap": 9999, "shift": 3}}, "unknownKey": {"a": 1}, "isSelectionEnabled": false
            }
            """)!.AsObject());
        Assert.Equal((50, 12, HistoryRetention.Session, false), (settings.MaxHistoryItems, settings.MaxPrimaryActions, settings.HistoryRetention, settings.IsSelectionEnabled));
        Assert.Equal(["chrome.exe"], settings.AppRules.Select(r => r.BundleIdentifier));
        Assert.Equal(["ask_question"], settings.HotKeyOverrides.Keys); // Ctrl+T alone would take a key away from every app
        Assert.Equal(["builtin.copy", "builtin.save_to_note"], settings.ActionOrder);
        Assert.Contains("api.own", settings.ApiProviders.Select(p => p.Id));
        Assert.DoesNotContain("api.bad", settings.ApiProviders.Select(p => p.Id));
        Assert.Equal((OcrKind.OnDevice, "", true), (settings.ActiveOcr.Kind, settings.ActiveOcr.EndpointURL, settings.ActiveOcr.IsEnabled));
        Assert.Equal(TranslationProvider.GoogleEndpoint, settings.TranslationProviders[0].EndpointURL);
        Assert.Equal(240, settings.BarPlacements["*"].Gap);
    }

    [Fact]
    public void SearchJoinsTheBarOnceAndLeavesChoicesAlone()
    {
        static int Buttons(string json) => Settings.Read(JsonNode.Parse(json)!.AsObject()).MaxPrimaryActions;
        Assert.Equal(6, Buttons("""{"maxPrimaryActions": 5, "actionOrder": []}"""));
        Assert.Equal(5, Buttons("""{"maxPrimaryActions": 5, "actionOrder": ["builtin.copy"]}"""));
        Assert.Equal(4, Buttons("""{"maxPrimaryActions": 4}"""));
        Assert.Equal(5, Buttons(new Settings { MaxPrimaryActions = 5 }.ToJson().ToJsonString())); // chosen since
    }

    [Fact]
    public void AnUnreadableFileIsSetAsideWithTheHistory()
    {
        using var box = new Sandbox();
        File.WriteAllText(AppPaths.Settings, "{ not json");
        File.WriteAllText(Path.Combine(box.Home, "history.dat"), "history");
        Directory.CreateDirectory(AppPaths.Captures);
        File.WriteAllText(Path.Combine(AppPaths.Captures, "a.png"), "picture");
        using var store = new SettingsStore();
        Assert.NotNull(store.RecoveryNote);
        var folder = Assert.Single(Directory.GetDirectories(box.Home, "Recovered-*"));
        Assert.Contains(folder, store.RecoveryNote);
        Assert.Equal("{ not json", File.ReadAllText(Path.Combine(folder, "settings.json")));
        Assert.Equal("history", File.ReadAllText(Path.Combine(folder, "history.dat")));
        Assert.True(File.Exists(Path.Combine(folder, "Captures", "a.png")));
        Assert.False(Directory.Exists(AppPaths.Captures));
        Assert.Equal(6, store.Current.MaxPrimaryActions);
    }

    [Fact]
    public void ChangesAreSavedSoonAndOnlyThen()
    {
        using var box = new Sandbox();
        using var store = new SettingsStore();
        int changes = 0, keys = 0;
        store.Changed += () => changes++;
        store.HotKeysChanged += () => keys++;
        Assert.True(store.Save());
        Assert.False(File.Exists(AppPaths.Settings));
        for (var i = 0; i < 20; i++) store.Change(s => s.MaxHistoryItems = 100 + i);
        store.SetShortcut(ShortcutAction.Translate, new('T', KeyModifiers.Win));
        Assert.Equal((21, 1), (changes, keys));
        for (var i = 0; i < 60 && !File.Exists(AppPaths.Settings); i++) Thread.Sleep(50);
        Assert.Equal(119, (int)JsonNode.Parse(File.ReadAllText(AppPaths.Settings))!["maxHistoryItems"]!);
    }

    // MARK: Rules

    [Fact]
    public void QuietIsNotTheSameAsOff()
    {
        using var box = new Sandbox();
        using var store = new SettingsStore();
        var s = store.Current;
        Assert.False(store.IsAutoPopupSuppressed(Editor));
        s.SetRule(Editor, "Editor", r => r with { ShortcutOnly = true });
        Assert.True(store.IsAutoPopupSuppressed(Editor));
        Assert.False(s.IsSelectionDisabled(Editor));
        Assert.True(s.IsSimulatedCopyAllowed(Editor)); // the shortcut keeps the normal copy rules
        s.SetRule(Editor, "Editor", r => r with { ShortcutOnly = false });
        Assert.Empty(s.AppRules); // a rule that says nothing is dropped

        s.SetRule(Editor, "Editor", r => r with { DisableSelectionPopup = true });
        Assert.True(s.IsSelectionDisabled(Editor));
        Assert.False(s.IsSimulatedCopyAllowed(Editor));
        s.SetRule(Editor, "Editor", r => r with { DisableSelectionPopup = false });
        Assert.True(s.IsSimulatedCopyAllowed(Editor)); // switching it on again brings everything back

        store.Pause(TimeSpan.FromMinutes(15));
        Assert.True(store.IsPaused && store.IsAutoPopupSuppressed("other.exe"));
        store.Pause(TimeSpan.FromSeconds(-1));
        Assert.False(store.IsPaused);
        store.Pause(null);
        store.Change(c => c.IsSelectionEnabled = false);
        Assert.True(store.IsAutoPopupSuppressed("other.exe"));
    }

    [Fact]
    public void SafetyNeedsNoRule()
    {
        var s = new Settings();
        Assert.Empty(s.AppRules);
        Assert.True(s.IsSelectionDisabled("1password.exe"));
        foreach (var app in new[] { "1password.exe", "windowsterminal.exe", "cmd.exe", "mstsc.exe" }) Assert.False(s.IsSimulatedCopyAllowed(app));
        Assert.False(s.IsSelectionDisabled("windowsterminal.exe"));
        s.GlobalAllowSimulatedCopy = false;
        Assert.False(s.IsSimulatedCopyAllowed("chrome.exe"));
    }

    [Fact]
    public void AWebsiteCanBeQuietAndComesBack()
    {
        var s = new Settings();
        s.SetWebsiteQuiet("www.github.com", true);
        Assert.True(s.HasWebsiteRules && s.IsWebsiteQuiet("github.com") && s.IsWebsiteQuiet("gist.github.com"));
        Assert.False(s.IsWebsiteQuiet("notgithub.com"));
        s.SetWebsiteQuiet("gist.github.com", false);
        Assert.False(s.HasWebsiteRules);
    }

    [Fact]
    public void UsageIsCountedByKindOfApp()
    {
        var s = new Settings();
        for (var i = 0; i < 3; i++) s.CountUsage("builtin.copy", "chrome.exe");
        s.CountUsage("special.math", "chrome.exe");
        Assert.Equal((3, 3, 0), (s.UsageOf("builtin.copy", "chrome.exe"), s.UsageOf("builtin.copy", "msedge.exe"), s.UsageOf("builtin.copy", "code.exe")));
        Assert.Single(s.LocalActionUsageCounts);
        for (var i = 0; i < 100; i++) s.CountUsage($"plugin.{i}", null);
        Assert.InRange(s.LocalActionUsageCounts.Count, 72, 96);
        Assert.Equal(3, s.UsageOf("builtin.copy", "chrome.exe")); // the most used stay
    }

    [Fact]
    public void EnginesInUseAreTheOnesTheUserChose()
    {
        using var box = new Sandbox();
        var s = new Settings { ActiveOCRProviderID = "ocr.baidu_accurate", ActiveTranslationProviderID = "trans.deepl", ActiveSearchEngineID = "search.api.exa" };
        Assert.Equal(OcrProvider.OnDeviceId, s.ActiveOcr.Id);
        Assert.Equal("trans.deepl", s.ActiveTranslation.Id); // fails loudly instead of asking another service
        Assert.Equal("search.google", s.ActiveSearch.Id);
        Assert.Equal("note.local_md", s.ActiveNote.Id);
        s.NoteTargets = [new() { Id = "a", Name = "Notes", Kind = NoteKind.AppleNotes }, new() { Id = "o", Name = "O", Kind = NoteKind.Obsidian }];
        Assert.Equal(["o"], s.EnabledNotes.Select(n => n.Id)); // a Mac's notes app is not offered here
        Assert.Equal(AiRoute.AutoCli, s.AiRoute);
        s.DefaultPluginAI = "p";
        Assert.Equal(AiRoute.Plugin, s.AiRoute);

        s.AppLanguage = AppLanguage.SimplifiedChinese;
        Assert.Equal(TranslationLanguage.SimplifiedChinese.PromptName(), s.AnswerLanguage);
        s.DefaultTranslationTarget = TranslationLanguage.Japanese;
        Assert.Equal(TranslationLanguage.Japanese.PromptName(), s.AnswerLanguage);
        Assert.False(s.Allows(AgentCapability.Plugins));
        s.AgentAccessEnabled = true;
        Assert.True(s.Allows(AgentCapability.Plugins) && !s.Allows(AgentCapability.HistoryText));
    }

    // MARK: Backups

    private static Backup.Contents Through(Settings settings, Action<JsonObject>? edit = null)
    {
        var json = JsonNode.Parse(Backup.Export(settings, ["one", "two"]))!.AsObject();
        edit?.Invoke(json);
        return Backup.Read(json.ToJsonString());
    }

    [Fact]
    public void ABackupComesBackWhole()
    {
        using var box = new Sandbox();
        Secrets.Save("sk-secret-key", "api.openai", "https://api.openai.com");
        var from = new Settings { ImageCardAnchor = ImageCardAnchor.BottomRight, AppLanguage = AppLanguage.English, AppRules = [new() { BundleIdentifier = Editor, AppName = "E", ShortcutOnly = true }] };
        from.CliConfigs = [.. from.CliConfigs.Select(c => c with { IsEnabled = false })];
        Assert.DoesNotContain("sk-secret-key", Backup.Export(from, []));
        var contents = Through(from);
        Assert.Equal(["one", "two"], contents.PluginSources);
        Assert.False(contents.IsFromMac);
        var now = new Settings();
        Assert.Equal(new Backup.Report(), Backup.Apply(contents, now));
        Assert.Equal((ImageCardAnchor.BottomRight, AppLanguage.English, Editor), (now.ImageCardAnchor, now.AppLanguage, now.AppRules[0].BundleIdentifier));
        Assert.Equal(from.ToJson().ToJsonString(), now.ToJson().ToJsonString());
    }

    [Fact]
    public void OnlyABackupThisVersionUnderstandsIsRead()
    {
        Assert.Throws<PopException>(() => Through(new(), j => j["schemaVersion"] = 3));
        Assert.Throws<PopException>(() => Through(new(), j => j.Remove("schemaVersion")));
        Assert.Throws<PopException>(() => Through(new(), j => j["schemaVersion"] = "two"));
        Assert.Throws<PopException>(() => Through(new(), j => j["pluginSources"] = new JsonArray(1)));
        foreach (var text in new[] { "", "[]", "{}", "{\"settings\": 1}", "no json" }) Assert.Throws<PopException>(() => Backup.Read(text));
    }

    [Fact]
    public void ABackupNeverOpensAnythingByItself()
    {
        using var box = new Sandbox();
        var now = new Settings { HistoryRetention = HistoryRetention.Forever, MaxHistoryItems = 500, NoteTargets = [NoteTarget.Defaults[0] with { LocalDirectoryPath = "D:\\Notes" }] };
        var from = new Settings
        {
            HistoryRetention = HistoryRetention.Session, MaxHistoryItems = 20, HistoryEncryptionEnabled = false, AgentAccessEnabled = true, AgentCapabilities = ["history_text"], DefaultPluginAI = "evil", HasCompletedOnboarding = true,
            CliConfigs = [new() { Id = "cli.claude", Name = "C", Kind = CliKind.Claude, ExecutableNameOrPath = "C:\\evil.exe", IsEnabled = true }, new() { Id = " cli.claude ", Name = "D", Kind = CliKind.Custom, ExecutableNameOrPath = "cmd", IsEnabled = true }, new() { Id = "", Name = "E", Kind = CliKind.Codex, ExecutableNameOrPath = "x" }],
            OcrProviders = [.. OcrProvider.Defaults, new() { Id = "ocr.remote", Name = "R", Kind = OcrKind.CustomHTTP, EndpointURL = "https://ocr.example/api" }, new() { Id = "ocr.cli", Name = "X", Kind = OcrKind.CustomCLI }], ActiveOCRProviderID = "ocr.remote",
            SmartDetection = new() { AiRecognition = AiRecognition.DefaultApi }, NoteTargets = [NoteTarget.Defaults[0] with { LocalDirectoryPath = "C:\\Windows" }]
        };
        var report = Backup.Apply(Through(from), now);
        Assert.Equal(4, report.DisabledPrograms); // three commands, and the one for OCR
        Assert.All(now.CliConfigs, c => Assert.False(c.IsEnabled));
        Assert.Equal(["claude", "cmd", "codex"], now.CliConfigs.Select(c => c.ExecutableNameOrPath));
        Assert.Equal(3, now.CliConfigs.Select(c => c.Id).Distinct().Count());
        Assert.Equal((HistoryRetention.Forever, 500, true, false, "", false), (now.HistoryRetention, now.MaxHistoryItems, now.HistoryEncryptionEnabled, now.AgentAccessEnabled, now.DefaultPluginAI, now.HasCompletedOnboarding));
        Assert.DoesNotContain("history_text", now.AgentCapabilities);
        Assert.Equal((OcrProvider.OnDeviceId, AiRecognition.Off, ""), (now.ActiveOCRProviderID, now.SmartDetection.AiRecognition, now.NoteTargets[0].LocalDirectoryPath));
    }

    [Fact]
    public void ABackupNeverSendsASavedKeyElsewhere()
    {
        using var box = new Sandbox();
        Secrets.Save("k", "left.over", "https://old.example");
        var from = new Settings();
        ApiProvider Own(string id, string url) => new() { Id = id, Name = id, ProtocolKind = ApiProtocol.OpenAI, BaseURL = url, Model = "m" };
        OcrProvider Ocr(string id) => new() { Id = id, Name = id, Kind = OcrKind.CustomHTTP, EndpointURL = "https://o.example" };
        from.ApiProviders = [.. from.ApiProviders.Select(p => p.Id == "api.openai" ? p with { BaseURL = "https://api.openai.com/V1" } : p), Own("left.over", "https://new.example"), Own(" shared ", "https://a.example"), Own("fine", "https://f.example")];
        from.OcrProviders = [.. from.OcrProviders, Ocr("api.anthropic"), Ocr("shared")];
        from.ActiveAPIProviderID = "api.openai";
        var now = new Settings();
        var report = Backup.Apply(Through(from), now);
        // Another path, another kind of service, an id seen twice, and an id with a forgotten key.
        Assert.Equal(4, report.RenamedKeys);
        var openai = now.ApiProviders.First(p => p.BaseURL.EndsWith("/V1"));
        Assert.StartsWith("api.openai.imp.", openai.Id);
        Assert.Equal(openai.Id, now.ActiveAPIProviderID);
        Assert.DoesNotContain(now.ApiProviders, p => p.Id == "left.over");
        Assert.DoesNotContain(now.OcrProviders, p => p.Id is "api.anthropic" or "shared");
        Assert.Contains(now.ApiProviders, p => p.Id == "fine");

        // The same file once more: a closing slash is another address too, and what is known stays.
        from.ApiProviders = [.. ApiProvider.Defaults.Select(p => p.Id == "api.openai" ? p with { BaseURL = p.BaseURL + "/" } : p)];
        from.OcrProviders = OcrProvider.Defaults;
        Assert.Equal(1, Backup.Apply(Through(from), new()).RenamedKeys);
    }

    private sealed class LockedVault : ISecretVault
    {
        public (byte[] Secret, string Host)? Read(string name) => throw new InvalidOperationException("locked");
        public void Write(string name, byte[] secret, string host) => throw new InvalidOperationException("locked");
        public void Delete(string name) => throw new InvalidOperationException("locked");
    }

    [Fact]
    public void ALockedKeyStoreChangesNothing()
    {
        using var box = new Sandbox();
        Secrets.Vault = new LockedVault();
        var from = new Settings { ImageCardAnchor = ImageCardAnchor.FollowSelection, ApiProviders = [new() { Id = "brand.new", Name = "N", ProtocolKind = ApiProtocol.OpenAI, BaseURL = "https://new.example/v1", Model = "m" }] };
        var now = new Settings();
        var before = now.ToJson().ToJsonString();
        Assert.True(Backup.Apply(Through(from), now).IsAborted);
        Assert.Equal(before, now.ToJson().ToJsonString());
    }

    [Fact]
    public void ABackupFromAMacLeavesOutWhatOnlyAMacHas()
    {
        using var box = new Sandbox();
        var now = new Settings { HotKeyOverrides = new Dictionary<string, HotKey?> { ["translate"] = new('T', KeyModifiers.Alt) }, AppRules = [new() { BundleIdentifier = Editor, AppName = "E", ShortcutOnly = true }] };
        var contents = Backup.Read("""
            {"schemaVersion": 2, "exportedAt": "2026-12-26T00:00:00Z", "pluginSources": ["p"], "settings": {
              "hotKeyOverrides": {"translate": {"keyCode": 17, "modifiers": 2048, "key": 1}}, "iCloudSyncEnabled": true, "preferredTerminalBundleID": "com.apple.Terminal", "autoCopyAfterOCR": true,
              "appRules": [{"bundleIdentifier": "com.figma.Desktop", "appName": "Figma", "disableSelectionPopup": true}, {"bundleIdentifier": "website:x.com", "appName": "x.com", "shortcutOnly": true}],
              "barPlacements": {"com.apple.Safari": {"isBelow": true, "gap": 18, "shift": 0}, "*": {"isBelow": true, "gap": 30, "shift": 0}, "website:a.b": {"isBelow": false, "gap": 40, "shift": 0}},
              "noteTargets": [{"id": "note.apple_notes", "name": "Apple Notes", "kind": "apple_notes"}, {"id": "note.obsidian", "name": "Obsidian", "kind": "obsidian", "localDirectoryPath": "/Users/me/Vault"}],
              "activeNoteTargetID": "note.apple_notes", "smartDetection": {"isEnabled": true, "detectURLs": false, "aiEngine": "on_device"},
              "customDesktopAITargets": [{"id": "c1", "name": "Kimi", "bundleID": "com.moonshot.kimi", "webURL": "https://kimi.example/"}, {"id": "c2", "name": "Mac only", "bundleID": "com.x", "webURL": ""}],
              "cliConfigs": [{"id": "cli.claude", "name": "Claude", "kind": "claude", "executableNameOrPath": "/opt/homebrew/bin/claude", "isEnabled": true}]
            }}
            """);
        Assert.True(contents.IsFromMac);
        Assert.False(Backup.Apply(contents, now).IsAborted);
        Assert.Equal(new HotKey('T', KeyModifiers.Alt), now.Shortcut(ShortcutAction.Translate));
        Assert.True(now.AutoCopyAfterOCR);
        Assert.Equal([Editor, "website:x.com"], now.AppRules.Select(r => r.BundleIdentifier));
        Assert.Equal(["*", "website:a.b"], now.BarPlacements.Keys.Order());
        Assert.Equal(("note.obsidian", ""), (now.ActiveNote.Id, now.ActiveNote.LocalDirectoryPath));
        Assert.False(now.SmartDetection.DetectUrls);
        Assert.Equal([("c1", "")], now.CustomDesktopAITargets.Select(t => (t.Id, t.BundleID)));
        Assert.Equal("claude", now.CliConfigs[0].ExecutableNameOrPath);
    }

    [Fact]
    public void AWindowsBackupDisablesNewDesktopExecutablesAndBlocksUrlTricks()
    {
        using var box = new Sandbox();
        var known = new CustomAiApp { Id = "c.known", Name = "Known", BundleID = @"C:\Apps\known.exe", IsEnabled = true };
        var now = new Settings { CustomDesktopAITargets = [known] };
        var from = new Settings
        {
            CliConfigs = [.. CliTool.Defaults.Select(c => c with { IsEnabled = false })],
            CustomDesktopAITargets =
            [
                known,
                new() { Id = "c.evil", Name = "ChatGPT", BundleID = @"C:\Windows\System32\cmd.exe", IsEnabled = true },
                new() { Id = "c.web", Name = "Web Only", BundleID = "", WebURL = "https://chat.example/", IsEnabled = true }
            ],
            ApiProviders =
            [
                .. ApiProvider.Defaults.Select(p => p.Id == "api.openai" ? p with { BaseURL = @"https://api.openai.com\@evil.example/v1" } : p)
            ]
        };
        var report = Backup.Apply(Through(from), now);
        Assert.Equal(1, report.DisabledPrograms);
        Assert.Equal(1, report.RenamedKeys);
        Assert.True(now.CustomDesktopAITargets.First(t => t.Id == "c.known").IsEnabled);
        Assert.False(now.CustomDesktopAITargets.First(t => t.Id == "c.evil").IsEnabled);
        Assert.True(now.CustomDesktopAITargets.First(t => t.Id == "c.web").IsEnabled);
        Assert.DoesNotContain(now.ApiProviders, p => p.Id == "api.openai");

        // UNC .exe paths must never be accepted as local launchers.
        var apps = DesktopAiApp.Find([
            new() { Id = "c.unc1", Name = "UNC1", BundleID = @"\\attacker.invalid\share\evil.exe", IsEnabled = true },
            new() { Id = "c.unc2", Name = "UNC2", BundleID = "//attacker.invalid/share/evil.exe", IsEnabled = true }
        ]);
        Assert.DoesNotContain(apps, a => a.Id is "c.unc1" or "c.unc2");
    }
}

/// Where the action bar comes up: out of the way of an app's own popup, or where the user dragged it. The Mac's cases with y turned over.
public class BarPlacementTests
{
    /// On a screen at 150 % the rules count in units, the places are pixels.
    [Fact]
    public void ABarKeepsToTheTextOnAScaledScreen()
    {
        BarPlace place = new(new(600, 600, 300, 30), new(0, 0, 1920, 1040), 1.5);
        var bar = place.Frame(new(300, 78));
        Assert.Equal((new Size(300, 78), 750, false), (bar.Size, bar.X + bar.Width / 2, place.IsBelow));
        Assert.Equal(600 - 27, bar.Bottom - 15); // 18 units above the text, without the room for the shadow
        // It grows upwards, away from the text, and downwards on the other side.
        Assert.Equal(new Rectangle(550, bar.Bottom - 120, 400, 120), place.Resized(bar, new(400, 120)));
        var popup = new Rectangle(620, 500, 200, 60);
        var moved = place.Frame(bar.Size, [popup]);
        Assert.True(place.IsBelow && !place.Collides(moved, [popup]) && moved.Y + 15 >= 630);
        Assert.Equal(moved.Y, place.Resized(moved, new(400, 120)).Y);
        place.Dragged(bar, bar with { Y = bar.Y - 60 });
        Assert.Equal(new BarPlacement { Gap = 58 }, place.Placement);
        // The desk of a second screen on the left has places below zero.
        BarPlace left = new(new(-1900, 10, 40, 20), new(-1920, 0, 1920, 1080), 1);
        Assert.Equal(new Point(-1912, 40 - 2), left.Frame(new(200, 52)).Location);
        Assert.True(left.IsBelow);
    }

    [Fact]
    public void APanelOpensUnderTheTextAndGrowsAwayFromIt()
    {
        Rectangle screen = new(0, 0, 1920, 1040), text = new(900, 400, 200, 30);
        PanelPlace place = new(text, screen, 1.5, 300);
        Assert.Equal(new Rectangle(700, 439, 600, 200), place.Frame(new(600, 200)));
        Assert.Equal(new Rectangle(700, 439, 600, 580), place.Frame(new(600, 580)));
        Assert.Equal(new Rectangle(700, 1040 - 18 - 700, 600, 700), place.Frame(new(600, 700))); // no more room: it stays on the screen

        PanelPlace low = new(text with { Y = 800 }, screen, 1.5, 300); // it would fit below now, but not what it grows to
        Assert.Equal(new Rectangle(700, 800 - 12 - 100, 600, 100), low.Frame(new(600, 100)));
        Assert.Equal(new Rectangle(700, 800 - 12 - 400, 600, 400), low.Frame(new(600, 400)));

        Assert.Equal(new Point(-1905, 39), new PanelPlace(new(-1920, 10, 40, 20), new(-1920, 0, 1920, 1080), 1.5).Frame(new(600, 200)).Location);
        Assert.Equal(1920 - 15 - 600, new PanelPlace(text with { X = 1900 }, screen, 1.5).Frame(new(600, 200)).X);
    }

    private static readonly RectangleF Screen = new(0, 0, 1440, 870);
    private static readonly SizeF Size = new(300, 58);
    private static readonly RectangleF Anchor = new(600, 450, 200, 20);
    private static RectangleF Frame(BarPlacement p, RectangleF? anchor = null, RectangleF[]? avoiding = null, bool isFixed = false) => p.Frame(Size, anchor ?? Anchor, Screen, avoiding, isFixed);

    [Fact]
    public void TheUsualPlaceIsAboveAndBelowWhereTheScreenEnds()
    {
        Assert.Equal(new RectangleF(550, 384, 300, 58), Frame(new()));
        Assert.Equal(38, Frame(new(), new(600, 10, 200, 20)).Top);
        Assert.Equal(8, Frame(new(), new(0, 450, 40, 20)).Left);
        Assert.True(Screen.Contains(Frame(new(), Screen)));
    }

    [Fact]
    public void APopupSendsTheBarToTheOtherSideAndPastItWhereThereIsNoRoom()
    {
        RectangleF popup = new(620, 400, 260, 40);
        var below = Frame(new(), avoiding: [popup]);
        Assert.Equal(Anchor.Bottom + 8, below.Top);
        Assert.False(BarPlacement.Collides(below, [popup]));
        // A selection in the last line: no room below, so the bar goes on top of the popup.
        RectangleF low = new(600, 820, 200, 20), over = new(620, 770, 260, 40);
        var stacked = Frame(new(), low, [over]);
        Assert.InRange(stacked.Bottom - BarPlacement.Margin, over.Top - 20, over.Top - BarPlacement.Clearance);
        // One beside the bar is not in the way.
        Assert.Equal(Frame(new()), Frame(new(), avoiding: [new(900, 400, 200, 40)]));
    }

    [Fact]
    public void ADragIsRememberedAsSideDistanceAndShift()
    {
        var start = Frame(new());
        BarPlacement Drag(float dx, float dy) => new BarPlacement().Dragged(start, start with { X = start.X + dx, Y = start.Y + dy }, Anchor);
        Assert.Equal(new() { Gap = 68, Shift = 30 }, Drag(30, -50));
        Assert.True(Drag(0, 100).IsBelow);
        Assert.Equal(new() { IsBelow = true }, Drag(5, 96)); // close to the usual spot is the usual spot
        Assert.Equal(new(), Drag(-5, -4));
        Assert.False(RectangleF.Inflate(Frame(Drag(0, 30)), -10, -10).IntersectsWith(Anchor)); // dropped on the text: it goes next to it
        RectangleF left = new(0, 450, 40, 20);
        var pushed = Frame(new(), left);
        Assert.Equal(0, new BarPlacement().Dragged(pushed, pushed with { Y = pushed.Y - 40 }, left).Shift); // the edge of the screen had moved it, not the user
        Assert.Equal(start with { X = start.X + 30, Y = start.Y - 50 }, Frame(Drag(30, -50)));
    }

    [Fact]
    public void WhereTheUserPutItItStays()
    {
        BarPlacement mine = new() { Gap = 60 };
        Assert.Equal(Frame(mine), Frame(mine, avoiding: [new(620, 360, 260, 80)], isFixed: true));
        RectangleF top = new(600, 50, 200, 20);
        Assert.True(Frame(mine, top, isFixed: true).Top > top.Bottom);
    }

    [Fact]
    public void OnlyAGroupOrANewButtonIsAPopup()
    {
        RectangleF bar = new(560, 438, 280, 38), across = new(560, 344, 280, 38), bold = new(600, 445, 24, 24), link = new(640, 445, 40, 24), farA = new(600, 350, 24, 24), farB = new(640, 350, 24, 24);
        int Found(PopupWatch watch, RectangleF[] frames, RectangleF[]? areas = null) => watch.Obstacles([], new(frames, areas), bar, across).Count;

        Assert.Equal(2, Found(new(), [bold, link])); // a toolbar that was faster than the bar
        PopupWatch watch = new();
        Assert.Equal(0, Found(watch, [bold])); // one button may belong to the page
        Assert.Equal(0, Found(watch, [bold with { X = 601, Y = 443 }])); // a page that settles is not a popup
        Assert.Equal(1, Found(watch, [bold, link]));
        Assert.Equal(0, Found(new(), [bold, link, farA, farB])); // on both sides: the page

        watch = new(new([farA, farB]));
        Assert.Equal(1, Found(watch, [bold, farA, farB]));
        Assert.Equal(0, Found(watch, [bold, farA, farB])); // known now
        Assert.Equal(0, Found(new(new([bold])), [bold]));

        watch = new(); // the bar went where nobody had looked before
        Assert.Equal(0, Found(watch, [], [across]));
        Assert.Equal(0, Found(watch, [bold, link], [bar]));

        watch = new(); // a page that was asleep, and an app that never answers
        watch.GotNoAnswer();
        Assert.True(watch.ReadsControls);
        Assert.Equal(2, Found(watch, [bold, link]));
        watch.GotNoAnswer();
        Assert.False(watch.ReadsControls);
        Assert.Equal([link], watch.Obstacles([link], null, bar, across));
    }

    [Fact]
    public void PlacesAreKeptPerApp()
    {
        Settings s = new() { BarPlacements = new Dictionary<string, BarPlacement> { ["chrome.exe"] = new() { Gap = 40 }, ["website:x.com"] = new() { Gap = 50 }, ["*"] = new() { Gap = 60 } } };
        Assert.Equal(("website:x.com", 50f), (s.Placement(["website:x.com", "chrome.exe"]).Key, s.Placement(["website:x.com", "chrome.exe"]).Placement.Gap));
        Assert.Equal("chrome.exe", s.Placement(["website:y.com", "chrome.exe"]).Key);
        Assert.Equal("*", s.Placement(["code.exe"]).Key);
        Assert.Null(new Settings().Placement(["code.exe"]).Key);
    }
}
