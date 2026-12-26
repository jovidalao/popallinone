using System.Text;

namespace PopAllInOne;

/// Reads what a selection means and picks the next action from the user's own actions, so that a new plugin is understood by its name.
/// It runs after the bar is shown and only moves the smart slot. Any error, timeout or unknown answer means "no pick".
public static class ActionRecognizer
{
    public sealed record Request(string Text, string Context, IReadOnlyList<string> Habits, IReadOnlyList<(string Id, string Title)> Candidates);

    public static Request? Prepare(string? text, AppCategory app, bool isEditable, IEnumerable<string> tags, IReadOnlyList<string> habits, IReadOnlyList<(string Id, string Title)> candidates)
    {
        text = text?.Trim() ?? "";
        if (text.Length < 2 || candidates.Count == 0) return null;
        var context = string.Join(" · ", new[] { Label(app), isEditable ? L("Editable", "可编辑") : L("Read-only", "只读"), string.Join(L(", ", "、"), tags) }.Where(p => p.Length > 0));
        return new(text.Length > 1000 ? text[..1000] : text, context, habits, candidates);
    }

    /// At most two ids, best first.
    public static async Task<IReadOnlyList<string>> Recognize(Request request, ApiProvider provider, double seconds = 4)
    {
        // Suspected keys and passwords are never sent on their own.
        if (Sensitive.MaskSecrets(request.Text).Count > 0) return [];
        using var limit = new CancellationTokenSource(TimeSpan.FromSeconds(seconds));
        var answer = new StringBuilder();
        try
        {
            await foreach (var chunk in ApiRunner.Stream(provider, [new(true, Prompt(request))], null, limit.Token)) if (answer.Length < 400) answer.Append(chunk);
        }
        catch (Exception e) when (e is PopException or OperationCanceledException) { return []; }
        return Ids(answer.ToString(), request.Candidates);
    }

    internal static string Prompt(Request r)
    {
        var lines = new List<string>
        {
            "Pick the most useful next action for the user's selected text. Choose only from the candidate actions below, ordered best first, at most two.",
            "Judge by the text's meaning and purpose, the source app, and whether the selection is editable."
        };
        if (r.Habits.Count > 0) lines.Add($"Actions the user picks most often in this type of app: {string.Join(", ", r.Habits)}. Prefer these when equally suitable.");
        lines.Add("Candidate actions (ID = Title):");
        lines.AddRange(r.Candidates.Select(c => $"{c.Id} = {c.Title}"));
        return $"{string.Join('\n', lines)}\n\nOutput only action IDs, one per line, with no explanation.\n\nContext: {r.Context}\nSelected text:\n{r.Text}";
    }

    /// The candidates an answer names, in its order. Anything else in it is ignored.
    internal static List<string> Ids(string answer, IReadOnlyList<(string Id, string Title)> candidates) =>
        [.. System.Text.RegularExpressions.Regex.Split(answer, @"[^\p{L}\p{N}._-]+").Where(t => candidates.Any(c => c.Id == t)).Distinct().Take(2)];

    private static string Label(AppCategory category) => category switch
    {
        AppCategory.BrowserOrReader => L("Browser or Reader", "浏览器或阅读器"),
        AppCategory.CodeEditor => L("Code Editor", "代码编辑器"),
        AppCategory.Terminal => L("Terminal", "终端"),
        AppCategory.ChatOrMail => L("Chat or Mail", "聊天或邮件"),
        AppCategory.NotesOrWriting => L("Notes or Writing", "笔记或写作"),
        AppCategory.DesignOrMedia => L("Design Tool", "设计工具"),
        _ => L("General App", "普通应用")
    };
}
