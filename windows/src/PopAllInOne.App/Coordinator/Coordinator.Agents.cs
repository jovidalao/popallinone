using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Threading;

namespace PopAllInOne.App;

internal sealed partial class Coordinator : IAgentHost
{
    public AgentAccess Agents { get; private set; } = null!;
    private AgentQuestion? historyPrompt;
    private AgentCapture? capturePrompt;

    private void StartAgents()
    {
        Agents = new(Store, History, Plugins, this);
        Agents.Start();
        if (AppInfo.IsRelease) AgentSetup.OfUser.RefreshIfInstalled();
    }

    private void CheckRequests()
    {
        if (!Settings.Allows(AgentCapability.RequestCapture)) capturePrompt?.Leave();
        if (!Settings.Allows(AgentCapability.HistoryText) && !Settings.Allows(AgentCapability.HistoryImages)) historyPrompt?.Close();
    }

    Task<bool> IAgentHost.Ask(string title, string text) => ui.InvokeAsync(async () =>
    {
        if (historyPrompt is not null || !Settings.AgentAccessEnabled) return false;
        var prompt = historyPrompt = new(title, text);
        try { prompt.Present(); return await prompt.Result.Task; }
        finally { historyPrompt = null; }
    }).Task.Unwrap();

    Task<Capture> IAgentHost.Capture(string client, string reason, BrushMode mode, TimeSpan timeout) => ui.InvokeAsync(async () =>
    {
        if (capturePrompt is not null || IsBrushing || !Settings.Allows(AgentCapability.RequestCapture))
            throw new PopException(L("Screen Brush is busy or access has ended.", "屏幕画笔正在使用或授权已结束。"), 409);
        var request = capturePrompt = new AgentCapture(client, reason);
        BrushSession? requested = null;
        var timer = new DispatcherTimer { Interval = timeout };
        timer.Tick += (_, _) => request.Leave();
        request.Draw = () =>
        {
            if (IsBrushing || !Settings.Allows(AgentCapability.RequestCapture)) { request.Leave(); return; }
            request.Hide();
            StartBrush(mode);
            request.Session = requested = brush!;
            requested.Ended += () => { if (request.Offered is null) request.Leave(); };
        };
        request.Send = id =>
        {
            if (History.Find(id) is not { } item || !Settings.Allows(AgentCapability.RequestCapture))
            {
                request.Leave();
                return;
            }
            if (History.IsBeingRedacted(item) || (OpenCard?.Capture.Id != id && OpenBar?.Model.Capture.Id != id))
            {
                Toast.Warn(L("Show the capture and finish editing before sending.", "请先显示这条内容并结束编辑，再发送。"));
                return;
            }
            if (request.Result.TrySetResult(item)) Toast.Show(L("Sent to the requesting agent", "已发送给请求的 AI 助手"));
            request.Leave();
        };
        try
        {
            request.Appear(Screens.Pointer);
            timer.Start();
            return await request.Result.Task ?? throw new PopException(L("The user did not send a capture.", "用户未发送截图或文字。"), 403);
        }
        finally
        {
            timer.Stop();
            if (brush == requested) requested?.End();
            capturePrompt = null;
        }
    }).Task.Unwrap();

    private void OfferToAgent(Guid id)
    {
        if (capturePrompt is { Started: true, IsLeaving: false } prompt && prompt.Session == brush) prompt.Offer(id);
    }

    void IAgentHost.Review(Plugin plugin, string client, Action done) => ui.BeginInvoke(() =>
    {
        if (!Settings.Allows(AgentCapability.Plugins)) { done(); return; }
        Reviews.Add(plugin, new PluginOrigin.Agent(client), decided: _ => done());
    });

    void IAgentHost.ConfirmDelete(Plugin plugin, string client, Action done) => ui.BeginInvoke(() => Ui.Go(async () =>
    {
        try
        {
            if (Settings.Allows(AgentCapability.Plugins) && Parts.Confirm(null, L($"Delete “{plugin.Name}” and its data?", $"删除「{plugin.Name}」及其数据？"),
                L($"Requested by “{client}” (unverified). This cannot be undone.", $"请求方自称「{client}」，身份未经验证。此操作无法撤销。"), L("Delete", "删除"))
                && Settings.Allows(AgentCapability.Plugins) && Plugins.Find(plugin.Id)?.Hash == plugin.Hash)
                await Plugins.Delete(plugin.Id);
        }
        finally { done(); }
    }));
}

internal sealed class AgentQuestion : FramedWindow
{
    public TaskCompletionSource<bool> Result { get; } = new(TaskCreationOptions.RunContinuationsAsynchronously);

    public AgentQuestion(string title, string text)
    {
        (Title, Width, SizeToContent, WindowStartupLocation, ResizeMode, Topmost) = ("PopAllInOne", 460, SizeToContent.Height, WindowStartupLocation.CenterScreen, ResizeMode.NoResize, true);
        var timer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(50) };
        timer.Tick += (_, _) => Close();
        Closed += (_, _) => { timer.Stop(); Result.TrySetResult(false); };
        var no = Ui.Button(L("Don't Allow", "不允许"), Close).With(b => b.IsDefault = b.IsCancel = true);
        var allow = Ui.Button(L("Allow for 1 Hour", "允许 1 小时"), () => { Result.TrySetResult(true); Close(); });
        Content = Ui.Column(14, Ui.Label(title, 17, null, true), Ui.Label(text, 13, Theme.Secondary), Ui.Spread(8, new Border(), allow, no)).Pad(22, 22, 22, 20);
        ContentRendered += (_, _) => no.Focus();
        PreviewKeyDown += (_, e) => { if (e.Key is Key.Return or Key.Escape) { e.Handled = true; Close(); } };
        timer.Start();
    }
}

internal sealed class AgentCapture : Floating
{
    public TaskCompletionSource<Capture?> Result { get; } = new(TaskCreationOptions.RunContinuationsAsynchronously);
    public Action? Draw { get; set; }
    public Action<Guid>? Send { get; set; }
    public bool Started { get; private set; }
    public BrushSession? Session { get; set; }
    public Guid? Offered { get; private set; }
    private readonly Button next;
    public AgentCapture(string client, string reason)
    {
        CanBeMoved = true;
        next = Ui.Button(L("Select Area", "选择范围"), () =>
        {
            if (Offered is { } id) Send?.Invoke(id);
            else { Started = true; Draw?.Invoke(); }
        }, "Main");
        var who = Ui.Column(3, Ui.Label(L($"“{client}” requests a capture", $"「{client}」请求取词或截图"), 13, null, true),
            Ui.Label(L("Unverified caller", "请求方未经验证") + (reason.Length == 0 ? "" : $" · {reason}"), 12, Theme.Secondary)).With(c => c.MaxWidth = 300);
        Content = Ui.Surface(Ui.Row(12, who, Ui.Button(L("Cancel", "取消"), Leave), next).Pad(14, 10, 14, 10), 14);
        Place = size =>
        {
            var area = Screens.AreaAt(Screens.Pointer);
            return new(area.X + (area.Width - size.Width) / 2, area.Bottom - size.Height - 12, size.Width, size.Height);
        };
        Gone += () => Result.TrySetResult(null);
    }

    public void Offer(Guid id)
    {
        Offered = id;
        next.Content = L("Send", "发送");
        System.Windows.Automation.AutomationProperties.SetName(next, (string)next.Content);
        if (!IsVisible) Show();
    }
}
