using System.Text;

namespace PopAllInOne;

internal static class Live
{
    /// Waits for `work`, which runs on another thread, and shows about 30 times a second what it has written so far. All of it is shown before this ends.
    public static async Task Follow(Task work, Action show, CancellationToken cancel)
    {
        while (!work.IsCompleted)
        {
            await Task.WhenAny(work, Task.Delay(33, CancellationToken.None));
            cancel.ThrowIfCancellationRequested();
            show();
        }
        cancel.ThrowIfCancellationRequested();
        show();
        await work;
    }
}

/// What goes to an AI, put together.
public static class Prompt
{
    private static readonly string[] Places = ["{{input}}", "{{text}}"];

    /// The selection takes its place in the template, or follows it. In one go, so that a selection with these words in it stays as it is.
    public static string Compose(string template, string? text)
    {
        var content = text ?? "";
        if (!Places.Any(template.Contains)) return content.Length == 0 ? template : $"{template}\n\n{content}";
        return string.Join(content, template.Split("{{input}}").Select(p => p.Replace("{{text}}", content)));
    }

    /// The part of a template to show: the selection it ends with is shown as going along.
    public static string Instruction(string template)
    {
        var whole = template.Trim();
        foreach (var place in Places)
            if (whole.EndsWith(place) && whole[..^place.Length] is var start && !Places.Any(start.Contains)) return start.Trim();
        return whole;
    }

    /// A whole conversation for a program that takes only one text.
    public static string Flatten(IReadOnlyList<ChatMessage> messages) => messages.Count == 1 ? messages[0].Text
        : string.Join("\n\n", messages.Select(m => $"[{(m.IsUser ? L("User Request", "用户请求") : L("Previous Assistant Reply", "助手先前回复"))}]\n{m.Text}"));
}

public sealed class Turn(bool isUser, string text, bool isHidden = false)
{
    public bool IsUser { get; } = isUser;
    public string Text { get; internal set; } = text;
    /// The first prompt, with the whole selection in it.
    public bool IsHidden { get; } = isHidden;
}

/// An answer that is written while the user reads, and the conversation after it. Lives on the interface thread.
public sealed class AnswerSession(string title, TrustBadge badge, Capture capture)
{
    public delegate IAsyncEnumerable<string> Runner(IReadOnlyList<ChatMessage> messages, CancellationToken cancel);

    private readonly List<Turn> turns = [];
    private CancellationTokenSource? stop;

    public Capture Capture { get; } = capture;
    public string Title { get; private set; } = title;
    public TrustBadge Badge { get; private set; } = badge;
    /// Who is being waited for.
    public string Answerer { get; private set; } = "";
    /// What the user typed, shown above the first reply.
    public string? Question { get; init; }
    /// A script answers once. It has no conversation to go on with.
    public bool IsOneShot { get; init; }
    /// Other AIs that can take the conversation over.
    public IReadOnlyList<AiChannel> Others { get; set; } = [];
    public Action<AiChannel>? OnSwitch { get; set; }

    private Runner? runner;
    private string activity = "";

    public IReadOnlyList<Turn> Turns => turns;
    public bool IsStreaming { get; private set; }
    public DateTime AskedAt { get; private set; }
    public string? Error { get; private set; }
    /// The latest reply was stopped or failed on the way: it can be read and copied, but it does not replace the original.
    public bool IsIncomplete { get; private set; }
    public bool IsPinned { get; set { field = value; Changed?.Invoke(); } }
    public bool ShowsComparison { get; set { field = value; Changed?.Invoke(); } }
    /// What a running script says it is doing.
    public string Activity { get => activity; set { activity = value; Changed?.Invoke(); } }

    /// After anything above is different.
    public event Action? Changed;
    /// A reply ended, complete or with an error. Not after a stop.
    public event Action? Finished;

    public bool GoesOn => runner is not null && !IsOneShot;
    public string Answer => turns.LastOrDefault(t => !t.IsUser)?.Text ?? "";
    public bool CanReplace => Capture is { IsEditable: true, Origin: not null };

    public void Connect(Runner runner, string answerer = "", string? title = null, TrustBadge? badge = null) =>
        (this.runner, Answerer, Title, Badge) = (runner, answerer, title ?? Title, badge ?? Badge);

    /// A text that is there already.
    public void Show(string text)
    {
        turns.Clear();
        turns.Add(new(false, text));
        (IsStreaming, Error) = (false, null);
        Changed?.Invoke();
    }

    public Task Start(string prompt)
    {
        turns.Clear();
        turns.AddRange([new(true, prompt, isHidden: true), new(false, "")]);
        return Ask();
    }

    public Task FollowUp(string text)
    {
        if (text.Trim() is not { Length: > 0 } question || IsStreaming || !GoesOn) return Task.CompletedTask;
        turns.AddRange([new(true, question), new(false, "")]);
        return Ask();
    }

    /// The last reply once more, after an error or because it was not good enough.
    public Task Again()
    {
        if (IsStreaming || !GoesOn || turns.LastOrDefault() is not { IsUser: false }) return Task.CompletedTask;
        turns[^1] = new(false, "");
        return Ask();
    }

    public void Stop()
    {
        if (!IsStreaming) return;
        stop?.Cancel();
        (IsStreaming, IsIncomplete) = (false, true);
        Changed?.Invoke();
    }

    private async Task Ask()
    {
        if (runner is not { } run) return;
        stop?.Cancel();
        var mine = stop = new();
        (AskedAt, IsStreaming, Error, IsIncomplete, activity) = (DateTime.UtcNow, true, null, false, "");
        Changed?.Invoke();

        var reply = turns[^1];
        List<ChatMessage> messages = [.. turns.SkipLast(1).Select(t => new ChatMessage(t.IsUser, t.Text))];
        var arrived = new StringBuilder();
        void Take()
        {
            lock (arrived)
            {
                if (arrived.Length == 0) return;
                reply.Text += arrived.ToString();
                arrived.Clear();
            }
            Changed?.Invoke();
        }
        try
        {
            await Live.Follow(Task.Run(async () =>
            {
                await foreach (var chunk in run(messages, mine.Token)) lock (arrived) arrived.Append(chunk);
            }), Take, mine.Token);
        }
        catch (OperationCanceledException) when (stop != mine || mine.IsCancellationRequested) { return; } // stopped, or asked again meanwhile
        catch (Exception e) { (Error, IsIncomplete) = (e.Message, true); }
        IsStreaming = false;
        Changed?.Invoke();
        Finished?.Invoke();
    }
}
