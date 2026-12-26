using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using Microsoft.Win32;

namespace PopAllInOne.App;

/// A draft is kept here until Save. In particular, typing a different host must not redirect a live service.
internal sealed class ServiceEditor : FramedWindow
{
    private readonly StackPanel form = new();
    private readonly TextBlock problem = Ui.Label("", 12, Theme.Warning);
    private readonly Settings settings;
    private string name = "";
    private PasswordBox? password;
    private string? secretId;
    private bool clear;
    private Func<string>? address;

    public ServiceEditor(Settings settings, object initial, Action<object> save)
    {
        this.settings = settings;
        (Title, Width, Height, MinHeight, MinWidth, WindowStartupLocation) = (L("Configure Service", "配置服务"), 540, 610, 360, 420, WindowStartupLocation.CenterOwner);
        Func<object> draft = initial switch
        {
            ApiProvider p => Api(p), CliTool c => Cli(c), CustomAiApp a => Desktop(a),
            OcrProvider o => Ocr(o), TranslationProvider t => Translation(t), SearchEngine e => Search(e),
            SpeechProvider v => Speech(v), NoteTarget n => Note(n), _ => throw new ArgumentException(nameof(initial))
        };
        void Save()
        {
            try
            {
                if (string.IsNullOrWhiteSpace(name)) { problem.Text = L("Enter a name.", "请填写名称。"); return; }
                var value = draft();
                var endpoint = address?.Invoke();
                if (endpoint is not null && !Http.IsAddress(endpoint)) { problem.Text = L("Enter a valid HTTP or HTTPS address.", "请填写有效的 HTTP 或 HTTPS 地址。"); return; }
                if (value is SearchEngine { IsApi: false, Problem: { } why }) { problem.Text = why; return; }
                if (value is CustomAiApp a && (a.WebURL.Length > 0 ? !Http.IsAddress(a.WebURL) : a.BundleID.Length == 0))
                { problem.Text = L("Choose an app or enter its website.", "请选择应用或填写网址。"); return; }
                if (value is CustomAiApp { BundleID: var target } && (target.StartsWith(@"\\") || target.StartsWith("//")))
                { problem.Text = L("Enter a local program path or Start Menu name, not a network share.", "请填写本地程序路径或开始菜单名称，不支持网络共享路径。"); return; }
                if (secretId is not null && password is not null)
                {
                    if (password.Password.Length > 0)
                    {
                        if (string.IsNullOrEmpty(endpoint)) { problem.Text = L("Choose a destination first.", "请先指定目标。"); return; }
                        Secrets.Save(password.Password, secretId, endpoint);
                    }
                    else if (clear) Secrets.Delete(secretId);
                }
                save(value);
                Close();
            }
            catch (Exception e) when (e is PopException or IOException or UnauthorizedAccessException) { problem.Text = e.Message; }
        }
        var end = Ui.Column(8, problem, Ui.Spread(8, new Border(), Ui.Button(L("Cancel", "取消"), Close).With(b => b.IsCancel = true), Ui.Button(L("Save", "保存"), Save, "Main"))).Pad(24, 4, 24, 18);
        DockPanel.SetDock(end, Dock.Bottom);
        Content = new DockPanel { Children = { end, Ui.Scroll(form).With(s => s.Padding = new(24, 8, 24, 16)) } };
    }

    private void Add(string label, UIElement field) => form.Put(Ui.Column(5, Ui.Label(label, 12, null, true), field), 12);

    private Field Text(string label, string now, Action<string> change, int lines = 1)
    {
        var field = new Field("", now, change, lines);
        AutomationProperties.SetName(field.Box, label);
        Add(label, field);
        return field;
    }

    private void NameField(string initial) => Text(L("Name", "名称"), name = initial, s => name = s.Trim());
    private void Choice<T>(string label, IEnumerable<(T, string)> choices, T value, Action<T> change) =>
        Add(label, Parts.Choice(label, choices, value, change).With(c => c.HorizontalAlignment = HorizontalAlignment.Stretch));
    private void Toggle(string label, bool now, Action<bool> change) => form.Put(Ui.Spread(10, Ui.Label(label), Ui.Switch(label, now, change)), 12);

    private void KeyField(string id, Func<string> destination, string label = "API Key")
    {
        (secretId, address) = (id, destination);
        password = Parts.Secret(label, "", _ => { });
        var saved = Secrets.Has(id);
        var state = Ui.Label(saved ? L("Saved · leave blank to keep", "已保存，留空保留原密钥") : L("Stored in Windows Credential Manager", "保存在 Windows 凭据管理器中"), 12, Theme.Secondary);
        var remove = Ui.Button(L("Clear", "清除"), () =>
        {
            clear = !clear;
            password.Clear();
            state.Text = clear ? L("Will be removed on save", "保存时将删除密钥") : L("Keep saved key", "保留原密钥");
        }, "Link");
        Add(label, Ui.Column(4, password, Ui.Spread(8, state, saved ? remove : null)));
    }

    private void Custom(string headers, string body, string path, Action<string> setHeaders, Action<string> setBody, Action<string> setPath)
    {
        Text(L("Headers · use {{api_key}} for credentials", "请求头 · 请用 {{api_key}} 代替密钥"), headers, setHeaders, 3);
        Text(L("Request Body", "请求体"), body, setBody, 5);
        Text(L("Response JSON Path", "结果 JSON 路径"), path, setPath);
    }

    private void Link(string? id, Action<string> change, bool vision = false)
    {
        var list = settings.ApiProviders.Where(a => !vision || a.SupportsVision).Select(a => (a.Id, a.DisplayName)).Prepend(("", L("Use Default", "跟随默认")));
        Choice(L("AI Connection", "AI 连接"), list, id ?? "", change);
    }

    private static string Endpoint => L("Endpoint URL", "接口地址");
    private static string Model => L("Model", "模型");
    private static string RequiresKey => L("Requires API Key", "需要 API 密钥");
    private Func<object> Api(ApiProvider p)
    {
        NameField(p.Name);
        Field url = null!;
        Choice(L("Protocol", "协议"), Enum.GetValues<ApiProtocol>().Select(k => (k, ApiProvider.ProtocolTitle(k))), p.ProtocolKind, v =>
        {
            if (p.BaseURL == ApiProvider.DefaultBaseURL(p.ProtocolKind)) url.Text = ApiProvider.DefaultBaseURL(v);
            p = p with { ProtocolKind = v };
        });
        url = Text(L("Base URL", "基础地址"), p.BaseURL, s => p = p with { BaseURL = s.Trim() });
        Text(Model, p.Model, s => p = p with { Model = s.Trim() });
        Toggle(L("Supports Images", "支持图片"), p.SupportsVision, v => p = p with { SupportsVision = v });
        Toggle(RequiresKey, p.RequiresAPIKey, v => p = p with { RequiresAPIKey = v });
        KeyField(p.Id, () => p.BaseURL);
        return () => p with { Name = name };
    }

    private Func<object> Cli(CliTool p)
    {
        NameField(p.Name);
        var before = p;
        if (p.Kind == CliKind.Custom)
            Text(L("Command · {{prompt}} and {{image_path}}", "命令 · {{prompt}} 和 {{image_path}}"), p.CustomCommandTemplate, s => p = p with { CustomCommandTemplate = s.Trim() }, 4);
        else Text(L("Program", "程序"), p.ExecutableNameOrPath, s => p = p with { ExecutableNameOrPath = s.Trim() });
        Choice(L("Output", "输出方式"), Enum.GetValues<CliDisplay>().Select(d => (d, d.Title())), p.DisplayMode, v => p = p with { DisplayMode = v });
        return () => p with { Name = name, IsEnabled = p.IsEnabled && before.Program == p.Program && before.CustomCommandTemplate == p.CustomCommandTemplate };
    }

    private Func<object> Desktop(CustomAiApp p)
    {
        NameField(p.Name);
        Text(L("Start Menu Name or .exe Path", "开始菜单名称或 .exe 路径"), p.BundleID, s => p = p with { BundleID = s.Trim() });
        Text(L("Website", "网站"), p.WebURL, s => p = p with { WebURL = s.Trim() });
        return () => p with { Name = name };
    }

    private Func<object> Translation(TranslationProvider p)
    {
        NameField(p.Name);
        if (p.Kind == TranslationKind.AiChannel)
        {
            Link(p.LinkedAPIProviderID, v => p = p with { LinkedAPIProviderID = v.Length == 0 ? null : v });
            Text(Model, p.LinkedModel ?? "", s => p = p with { LinkedModel = string.IsNullOrWhiteSpace(s) ? null : s.Trim() });
            Text(L("Instruction", "翻译提示词"), p.CustomPrompt, s => p = p with { CustomPrompt = s }, 6);
        }
        else
        {
            Text(Endpoint, p.EndpointURL, s => p = p with { EndpointURL = s.Trim() });
            address = () => p.EndpointURL;
            if (p.Kind == TranslationKind.CustomHTTP) Custom(p.HeadersJSON, p.BodyTemplate, p.ResponseJSONPath,
                v => p = p with { HeadersJSON = v }, v => p = p with { BodyTemplate = v }, v => p = p with { ResponseJSONPath = v });
            if (p.NeedsKey) KeyField(p.Id, address);
        }
        return () => p with { Name = name };
    }

    private Func<object> Ocr(OcrProvider p)
    {
        NameField(p.Name);
        var original = p.CliCommandTemplate;
        if (p.Kind == OcrKind.VisionAI)
        {
            Link(p.LinkedAPIProviderID, v => p = p with { LinkedAPIProviderID = v }, true);
            Text(L("Instruction", "识别提示词"), p.OcrPrompt, s => p = p with { OcrPrompt = s }, 6);
        }
        else if (p.Kind == OcrKind.CustomCLI)
            Text(L("Command · {{image_path}}", "命令 · {{image_path}}"), p.CliCommandTemplate, s => p = p with { CliCommandTemplate = s }, 4);
        else
        {
            Text(Endpoint, p.EndpointURL, s => p = p with { EndpointURL = s.Trim() });
            if (p.Kind == OcrKind.CustomHTTP) Custom(p.HeadersJSON, p.BodyTemplate, p.ResponseJSONPath,
                v => p = p with { HeadersJSON = v }, v => p = p with { BodyTemplate = v }, v => p = p with { ResponseJSONPath = v });
            KeyField(p.Id, () => p.EndpointURL, p.Kind == OcrKind.Baidu ? "API_KEY:SECRET_KEY / access_token" : "API Key");
        }
        return () => p with { Name = name, IsEnabled = p.IsEnabled && original == p.CliCommandTemplate };
    }

    private Func<object> Search(SearchEngine p)
    {
        NameField(p.Name);
        Text(p.IsApi ? Endpoint : L("Search URL · {{query}}", "搜索网址 · {{query}}"), p.UrlTemplate, s => p = p with { UrlTemplate = s.Trim() });
        if (p.IsApi)
        {
            Choice(L("Result Limit", "最多显示"), Enumerable.Range(1, 20).Select(n => (n, n.ToString())), p.MaxResults, n => p = p with { MaxResults = n });
            if (p.Kind == SearchKind.CustomHTTP)
            {
                Custom(p.HeadersJSON, p.BodyTemplate, p.ResponseJSONPath, v => p = p with { HeadersJSON = v }, v => p = p with { BodyTemplate = v }, v => p = p with { ResponseJSONPath = v });
                Toggle(RequiresKey, p.NeedsKey, v => p = p with { RequiresAPIKey = v });
            }
            KeyField(p.Id, () => p.Destination);
        }
        return () => p with { Name = name };
    }

    private Func<object> Speech(SpeechProvider p)
    {
        NameField(p.Name);
        if (p.Kind == SpeechKind.SystemVoice)
        {
            Choice(L("Voice", "语音"), SpeechPlayer.Voices.Select(v => (v.Id, $"{v.Name} · {v.Language}")).Prepend(("", L("Automatic", "自动"))), p.VoiceIdentifier, id => p = p with { VoiceIdentifier = id });
            Choice(L("Speed", "语速"), Enumerable.Range(5, 11).Select(n => (n / 20d, $"{n / 10d:0.0}×")), p.SpeechRate, rate => p = p with { SpeechRate = rate });
        }
        else
        {
            Text(Endpoint, p.EndpointURL, s => p = p with { EndpointURL = s.Trim() });
            Text(Model, p.Model, s => p = p with { Model = s.Trim() });
            Text(L("Voice", "语音"), p.VoiceName, s => p = p with { VoiceName = s.Trim() });
            Toggle(RequiresKey, p.NeedsKey, v => p = p with { RequiresAPIKey = v });
            KeyField(p.Id, () => p.EndpointURL);
        }
        return () => p with { Name = name };
    }

    private Func<object> Note(NoteTarget p)
    {
        NameField(p.Name);
        if (p.Kind == NoteKind.Notion)
        {
            Choice<NotionMode>(L("Destination", "写入方式"), [(NotionMode.PageAppend, L("Append to Page", "追加到页面")), (NotionMode.DatabaseCreate, L("Create Database Entry", "在数据库中新建"))], p.NotionTargetMode, v => p = p with { NotionTargetMode = v });
            Text(L("Page or Database ID / URL", "页面或数据库 ID / 网址"), p.NotionTargetIDOrURL, s => p = p with { NotionTargetIDOrURL = s.Trim() });
            KeyField(p.Id, () => p.Destination, "Notion Integration Token");
        }
        else
        {
            if (p.Kind == NoteKind.Obsidian)
            {
                Choice<ObsidianMode>(L("Write Using", "写入方式"), [(ObsidianMode.VaultFile, L("Local Folder", "本地文件夹")), (ObsidianMode.Uri, "Obsidian URI")], p.ObsidianWriteMode, v => p = p with { ObsidianWriteMode = v });
                Text(L("Vault Name", "仓库名称"), p.ObsidianVaultName, s => p = p with { ObsidianVaultName = s });
            }
            var folder = Text(L("Folder", "文件夹"), p.LocalDirectoryPath, s => p = p with { LocalDirectoryPath = s.Trim() });
            form.Put(Ui.Button(L("Choose Folder…", "选择文件夹…"), () =>
            {
                var dialog = new OpenFolderDialog();
                if (dialog.ShowDialog(this) == true) folder.Text = dialog.FolderName;
            }, "Link").With(b => b.HorizontalAlignment = HorizontalAlignment.Left), 3);
            Text(L("Note Path · {{date}}", "笔记路径 · {{date}}"), p.RelativeNotePathTemplate, s => p = p with { RelativeNotePathTemplate = s.Trim() });
        }
        Text(L("Tag", "标签"), p.DefaultTag, s => p = p with { DefaultTag = s.Trim() });
        return () => p with { Name = name };
    }
}
