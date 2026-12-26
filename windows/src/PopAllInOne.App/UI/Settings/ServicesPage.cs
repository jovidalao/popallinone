using System.Windows;
using System.Windows.Controls;

namespace PopAllInOne.App;

internal sealed class ServicesPage : SettingsView
{
    public override FrameworkElement Top { get; }
    public ServicePage Page { get; }

    public ServicesPage(Coordinator app, SettingsWindow window, ServicePage selected) : base(app)
    {
        Page = selected;
        Top = Ui.Segments<ServicePage>([
            (ServicePage.Ai, L("AI Connections", "AI 连接")), (ServicePage.Translation, L("Translation", "翻译")),
            (ServicePage.Ocr, "OCR"), (ServicePage.Search, L("Search", "搜索")),
            (ServicePage.Speech, L("Speech", "朗读")), (ServicePage.Notes, L("Notes", "笔记"))
        ], selected, page => window.Show(SettingsPage.Services, page)).Pad(22, 16, 22, 0).With(b => b.HorizontalAlignment = HorizontalAlignment.Center);
        switch (selected)
        {
            case ServicePage.Ai: Ai(); break;
            case ServicePage.Translation: Translation(); break;
            case ServicePage.Ocr: Ocr(); break;
            case ServicePage.Search: Search(); break;
            case ServicePage.Speech: Speech(); break;
            case ServicePage.Notes: NotesPage(); break;
        }
    }

    private static IReadOnlyList<T> Put<T>(IReadOnlyList<T> list, T value, Func<T, string> id) =>
        list.Any(i => id(i) == id(value)) ? [.. list.Select(i => id(i) == id(value) ? value : i)] : [.. list, value];

    private void Edit<T>(T initial, Action<Settings, T> save) where T : class
    {
        var editor = new ServiceEditor(Now, initial, value => Set(s => save(s, (T)value))) { Owner = Window.GetWindow(this) };
        editor.ShowDialog();
    }

    private void List(StackPanel parent, Func<object?> key, Action<StackPanel> build) =>
        parent.Children.Add(Live(() => (key(), Secrets.Revision), () => { var rows = new StackPanel(); build(rows); return rows; }));

    private void Service(StackPanel list, string name, string? detail, Action? edit, UIElement? toggle = null, Action<Settings>? remove = null, Func<Task<string>>? test = null, string? key = null)
    {
        var trash = remove is null ? null : Ui.IconButton("trash", L($"Remove {name}", $"移除{name}"), () =>
        {
            if (!Parts.Confirm(Window.GetWindow(this), L($"Remove “{name}”?", $"移除「{name}」？"), L("Its saved key will also be deleted.", "对应的已保存密钥也将被删除。"), L("Remove", "移除"))) return;
            if (key is not null) Secrets.Delete(key);
            Set(remove);
        });
        var check = test is null ? null : Small(L("Test", "测试"), () => Ui.Go(async () =>
        {
            var testing = L("Testing…", "正在测试…");
            Toast.Show(testing, Toast.Kind.Info);
            var message = await test();
            Toast.Hide(testing);
            if (message.Length > 0) Toast.Show(message, seconds: 4);
        }), "Link");
        Add(list, Row(name, detail, null, check, edit is null ? null : Small(L("Configure…", "配置…"), edit), trash, toggle));
    }

    private static Button New(Action run) => Small(L("Add…", "添加…"), run, "Link", "plus");

    private void Ai()
    {
        Header(L("AI Connections", "AI 连接"), L("Choose where questions go. API keys stay in Windows Credential Manager.", "选择提问时使用的服务。API 密钥保存在 Windows 凭据管理器中。"));
        var defaults = Group();
        Add(defaults, Row(L("Default AI", "默认 AI"), null, "sparkles", DefaultAi()));
        SwitchRow(defaults, L("Send Without Editing the Question", "无需编辑问题，直接发送"), null, null, s => s.SendsToAIDirectly, (s, on) => s.SendsToAIDirectly = on);
        void Api(ApiProvider p) => Edit(p, (s, value) => s.ApiProviders = Put(s.ApiProviders, value, a => a.Id));
        var apis = Group("API", end: New(() => Api(new() { Id = Setup.NewId("api"), Name = "", BaseURL = ApiProvider.DefaultBaseURL(ApiProtocol.OpenAI), ProtocolKind = ApiProtocol.OpenAI, Model = "" })));
        List(apis, () => Now.ApiProviders, rows =>
        {
            foreach (var p in Now.ApiProviders)
                Service(rows, p.DisplayName, p.Problem ?? p.Model, () => Api(p), null,
                    ApiProvider.Defaults.Any(d => d.Id == p.Id) ? null : s => s.ApiProviders = [.. s.ApiProviders.Where(a => a.Id != p.Id)],
                    p.Problem is null ? () => ApiRunner.Test(p) : null, p.Id);
        });
        void Cli(CliTool cli) => Edit(cli, (s, v) => s.CliConfigs = Put(s.CliConfigs, v, c => c.Id));
        var tools = Group(L("Command Line", "命令行"), L("Custom tools run with your Windows account's permissions.", "自定义工具以你的 Windows 账户权限运行。"),
            New(() => Cli(new() { Id = Setup.NewId("cli"), Name = "", Kind = CliKind.Custom, ExecutableNameOrPath = "", IsEnabled = false })));
        List(tools, () => Now.CliConfigs, rows =>
        {
            foreach (var cli in Now.CliConfigs)
                Service(rows, cli.Name, Programs.Find(cli.Program) ?? L("Not found", "未找到程序"), () => Cli(cli), CliSwitch(cli),
                    cli.Kind != CliKind.Custom ? null : s => s.CliConfigs = [.. s.CliConfigs.Where(c => c.Id != cli.Id)]);
        });
        void Desktop(CustomAiApp item) => Edit(item, (s, v) => s.CustomDesktopAITargets = Put(s.CustomDesktopAITargets, v, a => a.Id));
        var apps = Group(L("Desktop Apps & Websites", "桌面应用与网站"), end: New(() => Desktop(new() { Name = "" })));
        List(apps, () => (Now.CustomDesktopAITargets, Now.DisabledDesktopAIAppIDs), rows =>
        {
            foreach (var item in AiChannels.Apps(Now).Where(a => !Now.CustomDesktopAITargets.Any(c => c.Id == a.Id)))
                Service(rows, item.Name, item.IsInstalled ? null : item.Web?.Host, null, AppSwitch(item));
            foreach (var a in Now.CustomDesktopAITargets)
                Service(rows, a.Name, a.WebURL.Length > 0 ? a.WebURL : a.BundleID, () => Desktop(a), Ui.Switch(a.Name, a.IsEnabled, on => Set(s => s.CustomDesktopAITargets = Put(s.CustomDesktopAITargets, a with { IsEnabled = on }, c => c.Id))),
                    s => s.CustomDesktopAITargets = [.. s.CustomDesktopAITargets.Where(c => c.Id != a.Id)]);
        });
        Group(L("Prompts", "提示词")).Children.Add(Prompts().Pad(14, 10, 14, 10));
    }

    private void Translation()
    {
        Header(L("Translation", "翻译"), L("Translate between two languages. Open another engine under the result to compare.", "在两种语言间互译。在结果下方展开其他引擎进行对照。"));
        var languages = Group(L("Translation Languages", "翻译语言"));
        var pairNote = Ui.Label("", 12, Theme.Muted).Pad(16, 0, 16, 10);
        Always(() => pairNote.Text = L($"Active pair: {Now.TranslationPair.First.Title()} ⇄ {Now.TranslationPair.Second.Title()}", $"当前互译：{Now.TranslationPair.First.Title()} ⇄ {Now.TranslationPair.Second.Title()}"));
        var choices = Enum.GetValues<TranslationLanguage>().Select(l => (l, l.Title()));
        var first = L("First Language", "第一语言");
        var second = L("Second Language", "第二语言");
        Add(languages, Row(first, null, null, ChoiceFor(first, choices, s => s.DefaultTranslationTarget, (s, l) => s.DefaultTranslationTarget = l)));
        Add(languages, Row(second, null, null, ChoiceFor(second, choices, s => s.SecondTranslationLanguage, (s, l) => s.SecondTranslationLanguage = l)));
        languages.Children.Add(pairNote);
        void Configure(TranslationProvider p) => Edit(p, (s, v) => s.TranslationProviders = Put(s.TranslationProviders, v, a => a.Id));
        var engines = Group(L("Engines", "翻译引擎"), end: New(() => Menu.OpenAtPointer([
            new(L("AI Translation", "AI 翻译"), "sparkles", () => Configure(new() { Id = Setup.NewId("trans"), Name = "", Kind = TranslationKind.AiChannel, IsEnabled = false })),
            new(L("Custom HTTP", "自定义 HTTP"), "globe", () => Configure(new() { Id = Setup.NewId("trans"), Name = "", Kind = TranslationKind.CustomHTTP, IsEnabled = false }))
        ], Window.GetWindow(this))));
        List(engines, () => (Now.TranslationProviders, Now.ActiveTranslationProviderID), rows =>
        {
            var all = Now.TranslationProviders.Where(p => p.Kind != TranslationKind.Apple).ToList();
            var title = L("Default Engine", "默认引擎");
            Add(rows, Row(title, null, null, ChoiceFor(title, all.Where(p => p.IsEnabled).Select(p => (p.Id, p.DisplayName)), s => s.ActiveTranslationProviderID, (s, id) => s.ActiveTranslationProviderID = id)));
            foreach (var p in all)
            {
                var enabled = Ui.Switch(p.DisplayName, p.IsEnabled, on => Set(s => s.TranslationProviders = Put(s.TranslationProviders, p with { IsEnabled = on }, a => a.Id)));
                enabled.IsEnabled = p.Id != Now.ActiveTranslationProviderID || !p.IsEnabled;
                Service(rows, p.DisplayName, p.Problem(Now), () => Configure(p), enabled,
                    !enabled.IsEnabled || TranslationProvider.Defaults.Any(d => d.Id == p.Id) ? null : s => s.TranslationProviders = [.. s.TranslationProviders.Where(a => a.Id != p.Id)], key: p.Id);
            }
        });
    }

    private void Ocr()
    {
        Header(L("Text Recognition", "文字识别"), L("On-device recognition works offline. An external provider receives the region you select.", "本机识别可离线使用。选用外部服务时会发送你选择的区域。"));
        void Configure(OcrProvider p) => Edit(p, (s, v) => s.OcrProviders = Put(s.OcrProviders, v, a => a.Id));
        var engines = Group(L("OCR Providers", "OCR 服务"), end: New(() => Configure(new() { Id = Setup.NewId("ocr"), Name = "", Kind = OcrKind.CustomHTTP, IsEnabled = false })));
        List(engines, () => (Now.OcrProviders, Now.ActiveOCRProviderID), rows =>
        {
            var title = L("Default OCR Engine", "默认 OCR 识别引擎");
            Add(rows, Row(title, null, null, ChoiceFor(title, Now.OcrProviders.Where(p => p.IsEnabled && p.Problem(Now) is null).Select(p => (p.Id, p.DisplayName)), s => s.ActiveOcr.Id, (s, id) => s.ActiveOCRProviderID = id)));
            foreach (var p in Now.OcrProviders)
            {
                if (p.Kind == OcrKind.OnDevice) { Service(rows, p.DisplayName, "PP-OCRv6", null); continue; }
                var toggle = Ui.Switch(p.DisplayName, p.IsEnabled, on =>
                {
                    if (on && p.Kind == OcrKind.CustomCLI && !Parts.Confirm(Window.GetWindow(this), L("Run this command with your permissions?", "允许以你的权限运行此命令？"), p.CliCommandTemplate, L("Allow", "允许"))) { NowChanged(); return; }
                    Set(s => s.OcrProviders = Put(s.OcrProviders, p with { IsEnabled = on }, a => a.Id));
                });
                void NowChanged() => Set(s => s.OcrProviders = [.. s.OcrProviders]);
                Service(rows, p.DisplayName, p.Problem(Now), () => Configure(p), toggle, OcrProvider.Defaults.Any(d => d.Id == p.Id) ? null : s => s.OcrProviders = [.. s.OcrProviders.Where(a => a.Id != p.Id)], key: p.Id);
            }
        });
    }

    private void Search()
    {
        Header(L("Search Engines", "搜索引擎"), L("Open a results page or read results from a search API in PopAllInOne.", "打开搜索页面，或通过 API 在应用内查看结果。"));
        void Configure(SearchEngine p) => Edit(p, (s, v) => s.SearchEngines = Put(s.SearchEngines, v, a => a.Id));
        var buttons = Ui.Row(14, New(() => Configure(new() { Id = Setup.NewId("search"), Name = "", UrlTemplate = "https://example.com/?q={{query}}" })),
            Small(L("Add Search API…", "添加搜索 API…"), () => Configure(new() { Id = Setup.NewId("search"), Kind = SearchKind.CustomHTTP, Name = "", UrlTemplate = "", IsEnabled = false }), "Link", "plus"));
        var engines = Group(L("Engines", "搜索引擎"), end: buttons);
        List(engines, () => (Now.SearchEngines, Now.ActiveSearchEngineID), rows =>
        {
            var title = L("Default Search Engine", "默认搜索引擎");
            Add(rows, Row(title, null, null, ChoiceFor(title, Now.SearchEngines.Where(p => p.IsUsable).Select(p => (p.Id, p.DisplayName)), s => s.ActiveSearch.Id, (s, id) => s.ActiveSearchEngineID = id)));
            foreach (var p in Now.SearchEngines)
            {
                var toggle = Ui.Switch(p.DisplayName, p.IsEnabled, on => Set(s => s.SearchEngines = Put(s.SearchEngines, p with { IsEnabled = on }, a => a.Id)));
                toggle.IsEnabled = !p.IsUsable || Now.SearchEngines.Count(a => a.IsUsable) > 1;
                Service(rows, p.DisplayName, p.Problem ?? (p.IsApi ? "API" : Secrets.Host(p.Destination)), () => Configure(p), toggle,
                    !toggle.IsEnabled || SearchEngine.Defaults.Any(d => d.Id == p.Id) ? null : s => s.SearchEngines = [.. s.SearchEngines.Where(a => a.Id != p.Id)],
                    p.IsApi && p.IsUsable ? () => SearchService.Test(p) : null, p.Id);
            }
        });
    }

    private void Speech()
    {
        Header(L("Speech", "朗读"), L("Use an installed Windows voice or an OpenAI-compatible speech service.", "使用 Windows 已安装的语音或兼容 OpenAI 的语音服务。"));
        void Configure(SpeechProvider p) => Edit(p, (s, v) => s.TtsProviders = Put(s.TtsProviders, v, a => a.Id));
        var providers = Group(L("Voices", "语音"), end: New(() => Configure(new() { Id = Setup.NewId("tts"), Name = "", Kind = SpeechKind.OpenAICompatible })));
        List(providers, () => (Now.TtsProviders, Now.ActiveTTSProviderID), rows =>
        {
            var title = L("Default Voice", "默认语音");
            Add(rows, Row(title, null, null, ChoiceFor(title, Now.TtsProviders.Select(p => (p.Id, p.DisplayName)), s => s.ActiveTTSProviderID, (s, id) => s.ActiveTTSProviderID = id)));
            foreach (var p in Now.TtsProviders)
                Service(rows, p.DisplayName, p.Problem, () => Configure(p), null,
                    p.Id == Now.ActiveTTSProviderID || SpeechProvider.Defaults.Any(d => d.Id == p.Id) ? null : s => s.TtsProviders = [.. s.TtsProviders.Where(a => a.Id != p.Id)],
                    p.Problem is null ? async () => await App.Speech.Speak(L("This is a voice sample.", "这是一段朗读示例。"), p) ? L("Playing voice sample…", "正在试听语音…") : "" : null, p.Id);
        });
    }

    private void NotesPage()
    {
        Header(L("Notes", "笔记"), L("Save passages and clip web pages to your notebook.", "将选中文字和网页正文收藏到笔记中。"));
        var section = Group();
        Add(section, Row(L("Default Note App", "默认收藏到"), null, null, DefaultNotes()));
        SwitchRow(section, L("Include Source and Time", "附带来源和时间"), null, null, s => s.IncludeSourceMetadataInNotes, (s, v) => s.IncludeSourceMetadataInNotes = v);
        void Configure(NoteTarget p) => Edit(p, (s, v) => s.NoteTargets = Put(s.NoteTargets, v, a => a.Id));
        var destinations = Group(L("Destinations", "笔记位置"), end: New(() => Menu.OpenAtPointer([.. new[] { NoteKind.LocalMarkdown, NoteKind.Obsidian, NoteKind.Logseq, NoteKind.Notion }.Select(kind =>
            new MenuEntry(NoteTarget.KindTitle(kind), null, () => Configure(NoteTarget.Defaults.First(n => n.Kind == kind) with { Name = "", Id = Setup.NewId("note") })))], Window.GetWindow(this))));
        List(destinations, () => Now.NoteTargets, rows =>
        {
            foreach (var p in Now.NoteTargets.Where(n => !n.IsForMacOnly))
                Service(rows, p.DisplayName, Notes.Readiness(p).Label, () => Configure(p), NoteSwitch(p),
                    p.Id == Now.ActiveNote.Id || NoteTarget.Defaults.Any(d => d.Id == p.Id) ? null : s => s.NoteTargets = [.. s.NoteTargets.Where(a => a.Id != p.Id)],
                    p.Kind == NoteKind.Notion && Notes.Readiness(p).IsReady ? () => Notion.Test(p) : null, p.Id);
        });
    }
}
