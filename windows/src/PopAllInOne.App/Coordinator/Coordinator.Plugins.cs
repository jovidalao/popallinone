using System.IO;

namespace PopAllInOne.App;

/// Plugins: reading one before it is installed, asking for what it needs to know, running it, and what becomes of its result.
internal sealed partial class Coordinator
{
    public PluginReviews Reviews { get; }

    private readonly Dictionary<string, (AnswerSession Session, WorkStrip? Strip)> scripts = [];
    private PluginReviewWindow? reviewWindow;
    private PluginOptionsWindow? optionsWindow;

    private void ConnectPlugins()
    {
        Reviews.Changed += () =>
        {
            var old = reviewWindow;
            reviewWindow = Reviews.Current is null ? null : new(Reviews, source => OpenSettings(SettingsPage.Plugins, plugin: source));
            old?.Close();
            reviewWindow?.Present();
        };
        Reviews.Said += (text, isGood) => { if (isGood) Toast.Show(text, seconds: 3.4); else Toast.Warn(text, 4); };
        DefaultAi.AskPlugin = AskDefaultPlugin;
    }

    // MARK: Installing

    /// `.paio` files, from the settings or opened in the Explorer. All of them go through the review.
    public void InstallFiles(IReadOnlyList<string> paths) => Ui.Go(async () =>
    {
        var readings = await PluginReader.Files(paths);
        List<string> failed = [];
        foreach (var (path, reading) in paths.Zip(readings))
        {
            if (reading.Plugin is { } plugin) Reviews.Add(plugin, new PluginOrigin.LocalFile(Path.GetFileName(path), IsDownloaded(path)));
            else failed.Add(L($"Cannot install {Path.GetFileName(path)}: {reading.Reason}", $"无法安装 {Path.GetFileName(path)}：{reading.Reason}"));
        }
        if (failed.Count > 0) Toast.Warn(failed[0] + (failed.Count > 1 ? L($" ({failed.Count - 1} more failed)", $"（另有 {failed.Count - 1} 个文件失败）") : ""), 4);
    });

    /// Windows writes beside a file that it came from the internet.
    private static bool IsDownloaded(string path) => File.Exists(path + ":Zone.Identifier");

    private void InstallFromSelection(string text) => Ui.Go(async () =>
    {
        var reading = await PluginReader.Source(text);
        if (reading.Plugin is not { } plugin) { Toast.Warn(reading.Reason, 4); return; }
        if (!plugin.IsScript) { Reviews.Add(plugin, new PluginOrigin.Selection()); return; }
        Toast.Show(L("Script plugins cannot be installed directly from selection; opened in Plugins so you can inspect the code before saving", "含脚本的插件不能划选安装，已在插件页打开，看过代码后可以保存"), Toast.Kind.Info, 3.8, "lock");
        OpenSettings(SettingsPage.Plugins, plugin: plugin.RawSource);
    });

    /// A link on the website: `popallinone://plugin?id=…`
    public void InstallFromDirectory(string id) => Ui.Go(async () =>
    {
        try { Reviews.Add(await PluginDirectory.Download(id), new PluginOrigin.Directory()); }
        catch (PopException e) { Toast.Warn(e.Message, 4); }
    });

    // MARK: What a plugin needs to know

    /// Goes on once everything that the plugin requires is there, and asks for what is missing first.
    private void WithOptions(Plugin? plugin, Action then)
    {
        if (plugin is null || Plugins.Missing(plugin) is not { } missing) { then(); return; }
        Toast.Show(L($"\"{plugin.Name}\" needs {missing.Label} first", $"「{plugin.Name}」需要先填写{missing.Label}"), Toast.Kind.Info, 3, "sliders");
        EditOptions(plugin, () => WithOptions(plugin, then));
    }

    public void EditOptions(Plugin plugin, Action? saved = null)
    {
        optionsWindow?.Close();
        optionsWindow = new(plugin, Plugins.Inputs(plugin).Options, values => Plugins.SaveOptions(plugin, values), saved);
        optionsWindow.Present();
    }

    // MARK: Running

    private void RunPlugin(Plugin plugin, Capture capture)
    {
        if (plugin.Obstacle is { } obstacle) { Toast.Warn(obstacle.ToString(), 4); return; }
        WithOptions(plugin, () =>
        {
            if (plugin.Question is not { } question) RunPlugin(plugin, capture, null);
            else if (question.Kind == PluginInputKind.Choice)
                Menu.OpenAtPointer([MenuEntry.Header(question.Label), .. question.Choices.Select(c => new MenuEntry(c.Label, null, () => RunPlugin(plugin, capture, c.Value)))]);
            else
            {
                var session = new QuestionSession(question.DefaultValue, about: capture, hint: question.Label, canBeEmpty: question.IsOptional);
                ShowQuestion(capture, session, () => RunPlugin(plugin, capture, session.Text.Trim()));
            }
        });
    }

    private void RunPlugin(Plugin plugin, Capture capture, string? answer)
    {
        var inputs = Plugins.Inputs(plugin, answer);
        if (plugin.Prompt is { } template) Ui.Go(() => AskWith(plugin, template, inputs, capture, answer));
        else if (plugin.Action == PluginAction.Open)
        {
            try { if (PluginRunner.Preview(plugin, capture.Text ?? "", inputs, capture.AppName) is PluginPreview.Opens link) Shell.Open(link.Url.ToString()); }
            catch (PopException e) { Toast.Warn(e.Message); }
        }
        else Ui.Go(() => RunScript(plugin, capture, inputs));
    }

    /// Runs a script for its result. It goes on after the bar is gone, so it always has something on the screen that stops it.
    private async Task RunScript(Plugin plugin, Capture capture, PluginInputs inputs)
    {
        if (History.IsBeingRedacted(capture)) { Toast.Warn(L("Finish or cancel redaction before exporting this screenshot", "这张截图正在编辑打码，请先应用或取消后再导出")); return; }
        if (scripts.TryGetValue(plugin.Id, out var running) && running.Session.IsStreaming) // a double click must not do everything twice
        {
            Toast.Show(L($"\"{plugin.Name}\" is still running", $"「{plugin.Name}」还在运行"), Toast.Kind.Info, icon: "hourglass");
            return;
        }
        EndScript(plugin.Id);
        var run = RunOf(plugin, capture, inputs);
        if (plugin.Permissions.Contains("page") && await PageOf(capture) is { } page) run = run with { PageTitle = page.Title, PageUrl = page.Url };
        var session = new AnswerSession(plugin.Name, TrustBadge.Plugin, capture) { IsOneShot = true };
        PluginRunner.Result result = new();
        session.Connect((_, cancel) => ScriptOutput(plugin, run, capture, r => result = r, cancel), plugin.Name);
        if (plugin.Output == PluginOutput.Panel)
        {
            Show(session);
            await session.Start("");
            return;
        }
        scripts[plugin.Id] = (session, null);
        session.Finished += () =>
        {
            var mine = scripts.TryGetValue(plugin.Id, out var now) && now.Session == session;
            if (session.Error is { } error)
            {
                if (mine && now.Strip is not null) return; // stays on the strip, where a click shows all of it
                if (mine) EndScript(plugin.Id);
                if (answerPanel is null || Conversation != session) Toast.Warn(error, 3.5);
                return;
            }
            if (!mine) return; // stopped by the user
            EndScript(plugin.Id);
            if (Conversation == session && session.Answer.Length == 0) { answerPanel?.Leave(); Conversation = null; } // opened from the strip, and nothing to read
            Ui.Go(() => Deliver(plugin, result, capture));
        };
        var work = session.Start("");
        // Most scripts are done by then, and nothing flashes up.
        await Task.WhenAny(work, Task.Delay(600));
        if (session.IsStreaming && scripts.TryGetValue(plugin.Id, out var still) && still.Session == session) ShowScriptStrip(plugin, session);
        await work;
    }

    private static async IAsyncEnumerable<string> ScriptOutput(Plugin plugin, PluginRun run, Capture capture, Action<PluginRunner.Result> done, [System.Runtime.CompilerServices.EnumeratorCancellation] CancellationToken cancel)
    {
        if (capture.ImagePath is { } picture) run = run with { Image = await Task.Run(() => AiImage.Read(picture), cancel) };
        var chunks = System.Threading.Channels.Channel.CreateUnbounded<string>();
        var work = Task.Run(async () =>
        {
            try { return await PluginRunner.Run(plugin, run, PluginStore.DataFolder(plugin.Id), chunk => chunks.Writer.TryWrite(chunk), cancel); }
            finally { chunks.Writer.Complete(); }
        }, cancel);
        await foreach (var chunk in chunks.Reader.ReadAllAsync(cancel)) yield return chunk;
        done(await work);
    }

    private void ShowScriptStrip(Plugin plugin, AnswerSession session)
    {
        void Stop() { session.Stop(); EndScript(plugin.Id); }
        void Open()
        {
            if (scripts.TryGetValue(plugin.Id, out var now) && now.Session == session) { now.Strip?.Leave(); scripts[plugin.Id] = (session, null); }
            Show(session);
        }
        var strip = new WorkStrip(About(session.Capture), () => new(session.Activity.Length > 0 ? $"{plugin.Name} · {session.Activity}" : plugin.Name, session.Error, session.Answer.Length, session.IsStreaming && session.Answer.Length == 0 ? session.AskedAt : null),
            Stop, Open, L("Open the Result Window", "打开结果窗"), L("Stop", "停止"));
        session.Changed += () => { if (!strip.IsLeaving) strip.Refresh(); };
        scripts[plugin.Id] = (session, strip);
        strip.Appear(session.Capture.Anchor.Middle());
    }

    private void EndScript(string id) { if (scripts.Remove(id, out var run)) run.Strip?.Leave(); }

    /// What becomes of the result of a script.
    private async Task Deliver(Plugin plugin, PluginRunner.Result result, Capture capture)
    {
        var (name, text) = (plugin.Name, result.Text);
        var finished = L($"\"{name}\" finished", $"「{name}」执行完成");
        switch (plugin.Output)
        {
            case PluginOutput.Copy: Copy(text, L($"\"{name}\" output copied to clipboard", $"「{name}」输出已复制到剪贴板")); break;
            case PluginOutput.Replace: await PutBack(text, capture, name); break;
            case PluginOutput.Toast: Toast.Show(text.Length == 0 ? finished : text.Length > 120 ? text[..120] : text); break;
            case PluginOutput.Panel: ShowText(name, text, capture); break;
            case PluginOutput.Ai: await SendOutput(name, text, capture); break;
            case PluginOutput.Image: await ShowOutput(name, result.Image, capture); break;
            default: Toast.Show(finished); break;
        }
    }

    /// A script wrote the request for the AI. It is checked for keys and passwords like a selection, and only it is sent.
    private async Task SendOutput(string name, string text, Capture capture)
    {
        if (text.Length == 0) { Toast.Warn(L($"\"{name}\" printed nothing to send", $"「{name}」没有输出可发送的内容")); return; }
        var asked = capture with { Text = text, ImagePath = null, IsEditable = false, Origin = null };
        var channels = await ChannelsFor(asked);
        if (await PickAi(channels) is not { } channel) return;
        if (Settings.SendsToAIDirectly) { Execute(channel, asked, "{{input}}", name); return; }
        // All of it is in the field, and nothing else goes along.
        var session = new QuestionSession(text, channel: channel, channels: channels);
        ShowQuestion(capture, session, () => { if (session.Channel is { } to) Execute(to, asked with { Text = session.Text.Trim() }, "{{input}}", name); });
    }

    /// A picture made by a plugin becomes a card, with everything a card can do.
    private async Task ShowOutput(string name, byte[]? file, Capture capture)
    {
        var made = await Task.Run(() =>
        {
            try
            {
                var picture = Pixels.Decode(file ?? []);
                return picture.Width is >= 1 and <= 16_384 && picture.Height is >= 1 and <= 16_384 ? (picture, History.SavePicture(picture.EncodePng())) : default;
            }
            catch (Exception e) when (e is PopException or IOException or UnauthorizedAccessException) { return default((Pixels, string)); }
        });
        if (made is not ({ } pixels, { } path)) { Toast.Warn(L($"\"{name}\" did not create a readable picture", $"「{name}」生成的图片无法读取")); return; }
        await Present(new Capture { Source = CaptureSource.BrushLasso, ImagePath = path, ImageSize = new(pixels.Width, pixels.Height), AppId = capture.AppId, AppName = capture.AppName, Anchor = capture.Anchor, Screen = capture.Screen }, pixels: pixels);
    }

    // MARK: Plugins and AI

    /// Sends the prompt of a plugin to the AI it names, or to the default one.
    private async Task AskWith(Plugin plugin, string template, PluginInputs inputs, Capture capture, string? answer)
    {
        // The selection goes in last, after the look for keys and passwords, so nothing in it is ever read as a placeholder.
        var prompt = PluginTemplate.Render(template, new Dictionary<string, string>(inputs.Values(plugin, capture.AppName)) { ["text"] = "{{input}}" });
        if (plugin.IsScript && capture.Kind == PayloadKind.Image) prompt = MainOperation(capture).PromptTemplate; // the usual question about a screenshot
        var canReplace = plugin.Output == PluginOutput.Replace && capture is { IsEditable: true, Origin: not null, Kind: PayloadKind.Text };
        var channels = await ChannelsFor(capture);
        var channel = plugin.IsScript ? AiChannel.Of(plugin) : plugin.AppBundleID is { } app ? NamedApp(app) : (canReplace ? RewriterFor(capture, channels) : null) ?? await PickAi(channels);
        if (channel is null) return; // the user was told why
        var action = new PromptAction { Id = plugin.ActionId, Title = plugin.Name, PromptTemplate = prompt };
        if (canReplace && channel.AnswersHere) RewriteInPlace(action, capture, channel, answer);
        else if (answer is not null) Execute(channel, capture, prompt, plugin.Name); // the user has just been asked
        else await StartAi(action, capture, channel, channels);
    }

    /// Only an AI app that is known here, or that the user added: the prompt is pasted and Enter is pressed, which in any other app could do anything.
    private AiChannel? NamedApp(string name)
    {
        var app = DesktopAiApp.Find(Settings.CustomDesktopAITargets).FirstOrDefault(a => a.MacIds.Concat(a.Programs).Concat(a.StartNames).Contains(name, StringComparer.OrdinalIgnoreCase));
        if (app is { IsInstalled: true }) return AiChannel.Of(app);
        Toast.Warn(app is null ? L($"{name} is not one of your AI apps. Add it in Settings › AI & Services › AI first.", $"{name} 不在你的 AI 应用中，请先在「设置 › AI 与服务 › AI 连接」中添加")
            : L($"{app.Name} is not installed on this PC", $"这台电脑上没有安装 {app.Name}"), 3.5);
        return null;
    }

    /// The default AI, when that is a plugin, for work without a window such as translation. On any thread.
    private IAsyncEnumerable<string> AskDefaultPlugin(string id, string prompt, CancellationToken cancel)
    {
        if (Plugins.Usable.FirstOrDefault(p => p.Id == id) is not { AnswersPrompts: true } plugin || plugin.Output == PluginOutput.Terminal)
            throw new PopException(L("The plugin that is your default AI is not installed, or opens in Terminal. Choose another AI in Settings.", "作为默认 AI 的插件未安装，或只能在终端中打开，请在设置中选择其他 AI"));
        if (Plugins.Missing(plugin) is { } missing)
            throw new PopException(L($"\"{plugin.Name}\" needs {missing.Label}. Fill it in under Settings › Plugins › Options.", $"「{plugin.Name}」需要{missing.Label}，请在「设置 › 插件 › 选项」里填写"), 428);
        return PluginAnswer(plugin, new() { Text = prompt, Inputs = Plugins.Inputs(plugin), Prompt = prompt, Messages = [new(true, prompt)] }, new(() => null), cancel);
    }
}
