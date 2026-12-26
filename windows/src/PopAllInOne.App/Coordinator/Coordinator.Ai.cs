using System.Runtime.CompilerServices;
using System.Threading.Channels;

namespace PopAllInOne.App;

/// Questions to an AI: what is asked, who answers, and where the answer goes.
internal sealed partial class Coordinator
{
    /// Who got the last question without an action.
    private const string AskedKey = "ask.route";

    private readonly Delivery delivery;
    private QuestionPanel? questionPanel;
    private AnswerPanel? answerPanel;
    /// The conversation that was put away can be opened again.
    public AnswerSession? Conversation { get; private set; }

    private PromptAction? Operation(string id) => PromptAction.Find(id, Settings.PromptActions, Settings.AiPromptOverrides);

    /// What the AI button does with this content. Its label says the same.
    private PromptAction MainOperation(Capture capture) => Operation(AiMenu.SuggestedId(capture.Kind))!;

    private Task<List<AiChannel>> ChannelsFor(Capture capture)
    {
        var (settings, plugins) = (Settings, Plugins.Usable.ToList());
        return Task.Run(() => AiChannels.All(settings, plugins, capture.Kind));
    }

    // MARK: From a button to a question

    private void RunOperation(PromptAction operation, Capture capture)
    {
        if (History.IsBeingRedacted(capture)) { Toast.Warn(L("Finish or cancel redaction before exporting this screenshot", "这张截图正在编辑打码，请先应用或取消后再导出")); return; }
        Ui.Go(async () =>
        {
            var channels = await ChannelsFor(capture);
            if (AiMenu.Rewrites.Contains(operation.Id) && RewriterFor(capture, channels) is { } rewriter) { RewriteInPlace(operation, capture, rewriter); return; }
            if (await PickAi(channels) is { } channel) await StartAi(operation, capture, channel, channels);
        });
    }

    /// The default AI. Without one the user learns why, and gets to the page where that can be changed.
    private Task<AiChannel?> PickAi(IReadOnlyList<AiChannel> channels)
    {
        var (channel, note) = channels.Pick(Settings, Plugins.All);
        if (note is not null) Toast.Show(note, channel is null ? Toast.Kind.Warning : Toast.Kind.Info, 3.4, "sparkles");
        if (channel is null) OpenSettings(SettingsPage.Services, ServicePage.Ai);
        return Task.FromResult(channel);
    }

    /// The instruction is shown first, so that the user sees what will be asked and can change it.
    private async Task StartAi(PromptAction action, Capture capture, AiChannel channel, IReadOnlyList<AiChannel> channels)
    {
        if (Settings.SendsToAIDirectly) { Execute(channel, capture, action.PromptTemplate, action.DisplayTitle); return; }
        // The prompt of a plugin goes only to that plugin, and only an action from the list has others to switch to.
        var isListed = Operation(action.Id) is not null;
        ShowQuestion(capture, new("", action, isListed ? await OfferedActions(capture, channels) : [], channel, channel.Plugin is not null && !isListed ? [channel] : channels, capture));
    }

    /// An AI from the list, with nothing said yet about what it should do.
    private void SendTo(AiChannel channel, Capture capture)
    {
        if (History.IsBeingRedacted(capture)) { Toast.Warn(L("Finish or cancel redaction before exporting this screenshot", "这张截图正在编辑打码，请先应用或取消后再导出")); return; }
        Ui.Go(async () =>
        {
            var channels = await ChannelsFor(capture);
            if (Settings.SendsToAIDirectly) await StartAi(MainOperation(capture), capture, channel, channels);
            else ShowQuestion(capture, new("", null, await OfferedActions(capture, channels), channel, channels, capture));
        });
    }

    private void Ask(Capture capture, string draft = "")
    {
        if (History.IsBeingRedacted(capture)) { Toast.Warn(L("Finish or cancel redaction before exporting this screenshot", "这张截图正在编辑打码，请先应用或取消后再导出")); return; }
        Ui.Go(async () =>
        {
            var channels = await ChannelsFor(capture);
            if (channels.ForQuestion(Settings, Remembered.Get(AskedKey)) is not { } channel)
            {
                Toast.Show(L("No AI yet: install an AI app such as Claude or ChatGPT, or connect one in Settings", "还没有可用的 AI：装一个 AI 应用（如豆包、ChatGPT、Claude），或在设置里连接"), Toast.Kind.Info, 3.4, "sparkles");
                OpenSettings(SettingsPage.Services, ServicePage.Ai);
                return;
            }
            ShowQuestion(capture, new(draft, null, await OfferedActions(capture, channels), channel, channels, capture));
        });
    }

    private async Task<IReadOnlyList<PromptAction>> OfferedActions(Capture capture, IReadOnlyList<AiChannel> channels)
    {
        var detection = Settings.SmartDetection;
        var analysis = capture.Kind == PayloadKind.Text ? await Task.Run(() => ContentDetector.Analyze(capture.Text, detection)) : new();
        var (main, menu) = (MainOperation(capture), MenuFor(capture, analysis, channels));
        return [main, .. menu.Recommended.Concat(menu.Common).Concat(menu.InPlace).Concat(menu.Custom).Where(a => a.Id != main.Id).Select(a => Operation(a.Id)).OfType<PromptAction>()];
    }

    private void ShowQuestion(Capture capture, QuestionSession session) => ShowQuestion(capture, session, () =>
    {
        if (session.Channel is not { } channel) return;
        var typed = session.Text.Trim();
        Execute(channel, capture, session.Template, session.Action?.DisplayTitle, session.IsOwnWording && typed.Length > 0 ? typed : null, !session.OnlyFillsIn);
    });

    private void ShowQuestion(Capture capture, QuestionSession session, Action sent)
    {
        questionPanel?.Leave();
        var panel = new QuestionPanel(session, About(capture), channel => { if (session.Action is null) Remembered.Set(AskedKey, channel.Id); }, sent);
        panel.Gone += () => { if (questionPanel == panel) questionPanel = null; };
        questionPanel = panel;
        panel.Appear(capture.Anchor.Middle());
    }

    // MARK: From a question to an answer

    /// Keys and passwords only leave this computer when the user says so.
    private void ReviewSecrets(Capture capture, string recipient, string detail, Action<Capture, bool> send)
    {
        var (masked, count) = Sensitive.MaskSecrets(capture.Text ?? "");
        if (count == 0) { send(capture, false); return; }
        Menu.OpenAtPointer(
        [
            MenuEntry.Header(L($"Selection contains {count} suspected secret(s)", $"选中内容含 {count} 处疑似密钥或密码")),
            // An answer to the masked text would write the mask over the user's secret, so it cannot replace the selection.
            new(L("Redact and Send", "遮盖后发送"), "eye-off", () => send(capture with { Text = masked, IsEditable = false, Origin = null }, false)) { Subtitle = L($"Replace with {Sensitive.Placeholder} and send to {recipient}", $"替换为 {Sensitive.Placeholder}，发给 {recipient}") },
            new(L("Send Unmodified", "仍然原样发送"), "triangle-alert", () => send(capture, true)) { Subtitle = detail }
        ]);
    }

    /// `question`: what the user typed, to show above the answer. `submits`: false only fills in the box of an AI app, for the user to go on there.
    private void Execute(AiChannel channel, Capture capture, string template, string? title = null, string? question = null, bool submits = true, bool isReviewed = false)
    {
        if (History.IsBeingRedacted(capture)) { Toast.Warn(L("Finish or cancel redaction before exporting this screenshot", "这张截图正在编辑打码，请先应用或取消后再导出")); return; }
        if (!isReviewed) { ReviewSecrets(capture, channel.Title, channel.Subtitle, (safe, _) => Execute(channel, safe, template, title, question, submits, true)); return; }
        if (channel.Plugin is { } asked && Plugins.Missing(asked) is not null) { WithOptions(asked, () => Execute(channel, capture, template, title, question, submits, true)); return; }
        var prompt = PromptFor(capture, template);
        Ui.Go(async () =>
        {
            if (channel.App is { } app) await delivery.Send(app, prompt, await Task.Run(() => AiImage.Read(capture.ImagePath)), submits);
            else if (channel is { AnswersHere: false, Cli: { } cli }) CliRunner.OpenInTerminal(cli, prompt, AiImage.Read(capture.ImagePath));
            else if (channel is { AnswersHere: false, Plugin: { } plugin }) PluginRunner.OpenInTerminal(plugin, prompt, Plugins.Inputs(plugin), capture.AppName, AiImage.Read(capture.ImagePath));
            else
            {
                var session = SessionWith(channel, capture, template, title, question);
                Show(session);
                await session.Start(prompt);
            }
        });
    }

    private string PromptFor(Capture capture, string template) => Prompt.Compose(template.Replace("{{language}}", Settings.AnswerLanguage), capture.Text);

    /// A conversation with an AI whose answers come back here. It can move on to another AI.
    private AnswerSession SessionWith(AiChannel channel, Capture capture, string template, string? title, string? question = null, string? answer = null)
    {
        var session = new AnswerSession("", channel.Badge, capture) { Question = question };
        Connect(session, channel, title, answer);
        session.OnSwitch = other =>
        {
            session.Stop();
            // Another recipient is another decision about keys and passwords. With some of those in it, the conversation starts over and asks again.
            var hasSecrets = Sensitive.MaskSecrets(string.Join('\n', session.Turns.Select(t => t.Text))).Count > 0;
            if (!other.AnswersHere || hasSecrets) Execute(other, capture, template, title, question);
            else WithOptions(other.Plugin, () => { Connect(session, other, title, null); Ui.Go(session.Again); });
        };
        return session;
    }

    private void Connect(AnswerSession session, AiChannel channel, string? title, string? answer)
    {
        var capture = session.Capture;
        // Read once, on the thread of the first request.
        var image = new Lazy<byte[]?>(() => AiImage.Read(capture.ImagePath));
        if (channel.Cli is { } cli)
            session.Connect((messages, cancel) =>
            {
                // Checked before every turn: a tool that was switched off or changed meanwhile must not run on.
                if (Settings.CliConfigs.FirstOrDefault(c => c.Id == cli.Id) is not { IsEnabled: true } today || today != cli)
                    throw new PopException(L($"CLI tool \"{cli.Name}\" was disabled, deleted, or modified. Start a new session to continue.", $"CLI 工具「{cli.Name}」已被停用、删除或修改，请重新发起会话"), 403);
                return CliRunner.Stream(cli, Prompt.Flatten(messages), image.Value, cancel);
            }, cli.Name, title is null ? cli.Name : $"{title} · {cli.Name}", channel.Badge);
        else if (channel.Api is { } api)
            session.Connect((messages, cancel) => ApiRunner.Stream(api, messages, image.Value, cancel), api.DisplayName, title is null ? $"{api.DisplayName} ({api.Model})" : $"{title} · {api.DisplayName}", channel.Badge);
        else if (channel.Plugin is { } plugin)
        {
            var (program, conversation) = (plugin.Program ?? plugin.Name, new PluginConversation());
            var name = title is null ? plugin.Name : title == plugin.Name ? program == plugin.Name ? title : $"{title} · {program}" : $"{title} · {plugin.Name}";
            session.Connect((messages, cancel) =>
            {
                if (Plugins.Find(plugin.Id)?.RawSource != plugin.RawSource)
                    throw new PopException(L($"The plugin \"{plugin.Name}\" was changed or deleted. Start again to use the current version.", $"插件「{plugin.Name}」已被修改或删除，请重新发起"), 403);
                if (Plugins.Missing(plugin) is { } missing)
                    throw new PopException(L($"\"{plugin.Name}\" needs {missing.Label}. Fill it in under Settings › Plugins › Options.", $"「{plugin.Name}」需要{missing.Label}，请在「设置 › 插件 › 选项」里填写"), 428);
                return PluginAnswer(plugin, RunOf(plugin, capture, Plugins.Inputs(plugin, answer)) with { Prompt = Prompt.Flatten(messages), Messages = messages, Conversation = conversation }, image, cancel);
            }, program, name, TrustBadge.Plugin);
        }
        Ui.Go(async () => session.Others = [.. (await ChannelsFor(capture)).Where(c => c.Id != channel.Id)]);
    }

    /// What a plugin gets to know about a selection.
    private static PluginRun RunOf(Plugin plugin, Capture capture, PluginInputs inputs) => new()
    {
        Text = capture.Text ?? "", IsEditable = capture.IsEditable, AppName = capture.AppName ?? "", AppId = capture.AppId ?? "", Inputs = inputs
    };

    private static async IAsyncEnumerable<string> PluginAnswer(Plugin plugin, PluginRun run, Lazy<byte[]?> image, [EnumeratorCancellation] CancellationToken cancel)
    {
        run.Conversation.WillAsk(run.Messages.Count);
        var chunks = System.Threading.Channels.Channel.CreateUnbounded<string>();
        var work = Task.Run(async () =>
        {
            try { await PluginRunner.Run(plugin, run with { Image = image.Value }, PluginStore.DataFolder(plugin.Id), chunk => chunks.Writer.TryWrite(chunk), cancel); }
            finally { chunks.Writer.Complete(); }
        }, cancel);
        await foreach (var chunk in chunks.Reader.ReadAllAsync(cancel)) yield return chunk;
        await work;
        run.Conversation.DidAnswer(run.Messages.Count);
    }

    // MARK: The window with the answer

    /// One conversation at a time: a new one ends the old one.
    private void Show(AnswerSession session)
    {
        if (Conversation != session) Conversation?.Stop();
        answerPanel?.Leave();
        Conversation = session;
        var panel = new AnswerPanel(session, About(session.Capture), answer => ReplaceFrom(session.Capture.Origin!.KeepingOuterBlanks(answer.Trim()), session.Capture, L("Replaced selected text in original field", "已安全替换原输入框中的选中文本")));
        panel.Ended = () => { session.Stop(); if (Conversation == session) Conversation = null; };
        panel.Gone += () => { if (answerPanel == panel) answerPanel = null; };
        answerPanel = panel;
        panel.Appear(session.Capture.Anchor.Middle());
    }

    public void ReopenConversation() { if (Conversation is { } session && answerPanel is null) Show(session); }

    /// A text that is there already, with the same look as an answer.
    private void ShowText(string title, string markdown, Capture capture)
    {
        var session = new AnswerSession(title, TrustBadge.IsolatedAnswer, capture);
        session.Show(markdown);
        Show(session);
    }

    /// From a panel. False: the user was told why not, and the text is on the clipboard.
    private async Task<bool> ReplaceFrom(string text, Capture capture, string done)
    {
        if (await writer.Replace(capture, text, Settings.KeepPastedTextOnClipboard) is { } reason) { Toast.Show(reason, Toast.Kind.Warning, 3.4, "shield"); return false; }
        Toast.Show(done);
        return true;
    }

    // MARK: Rewriting in place

    /// A strip under the selection, then the new text in its place, through the same check as every replacement.
    /// A changed amount, date or link is nothing to slip in unseen: that opens the comparison instead.
    private void RewriteInPlace(PromptAction action, Capture capture, AiChannel channel, string? answer = null)
    {
        var original = capture.Text ?? "";
        if (Sensitive.MaskSecrets(original).Count > 0) { Execute(channel, capture, action.PromptTemplate, action.DisplayTitle); return; } // asks first
        if (channel.Plugin is { } plugin && Plugins.Missing(plugin) is not null) { WithOptions(plugin, () => RewriteInPlace(action, capture, channel, answer)); return; }
        var session = SessionWith(channel, capture, action.PromptTemplate, action.DisplayTitle, null, answer);
        var isOpened = false;
        void Open()
        {
            isOpened = true; // from now on the user decides what happens with the result
            CloseStrip(false);
            Show(session);
        }
        ShowStrip(capture, () => new(session.Activity.Length > 0 ? $"{action.DisplayTitle} · {session.Activity}" : action.DisplayTitle, session.Error, session.Answer.Length, session.IsStreaming && session.Answer.Length == 0 ? session.AskedAt : null),
            session.Stop, Open, L("Open the Reply Window", "打开回复窗"), refresh => session.Changed += refresh);
        session.Finished += () =>
        {
            if (isOpened || session.Error is not null) return; // an error stays on the strip
            var rewritten = session.Answer.Trim();
            var (missing, added) = RewriteReview.FactChanges(original, rewritten);
            if (rewritten.Length == 0 || missing.Count > 0 || added.Count > 0) { session.ShowsComparison = true; Open(); return; }
            CloseStrip(false);
            if (rewritten == original.Trim()) Toast.Show(L("Nothing to change", "没有需要改的地方"));
            else Ui.Go(() => PutBack(capture.Origin?.KeepingOuterBlanks(rewritten) ?? rewritten, capture, action.DisplayTitle));
        };
        Ui.Go(() => session.Start(PromptFor(capture, action.PromptTemplate)));
    }
}
