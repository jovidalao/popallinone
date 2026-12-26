namespace PopAllInOne;

/// The list of all actions in the settings: their order, the line below which they are only in the ••• menu, and the folders.
/// `rows` are the actions of one kind (text or picture), as `Bar.All` gives them.
public static class BarOrder
{
    public const int Least = 3, Most = 12;
    /// Always at the right end of the bar, so its place in the list says nothing.
    public const string AskAi = "builtin.ask_ai";

    public static bool IsAiPinned(Settings settings) => !settings.DisabledActionIDs.Contains(AskAi);

    /// How many buttons never change. One place is for what fits the selection and one for `•••`.
    public static int Fixed(Settings settings) => Math.Max(1, settings.MaxPrimaryActions - 2 - (IsAiPinned(settings) ? 1 : 0));

    private static IEnumerable<int> Counted(Settings settings, IReadOnlyList<ActionItem> rows)
    {
        var skipped = settings.ActionFolders.SelectMany(f => f.ActionIds).Concat(settings.DisabledActionIDs).Append(AskAi).ToHashSet();
        return Enumerable.Range(0, rows.Count).Where(i => !skipped.Contains(rows[i].Id));
    }

    /// The row under which the line is. Null: under all of them.
    public static int? Line(Settings settings, IReadOnlyList<ActionItem> rows) =>
        Counted(settings, rows).Skip(Fixed(settings) - 1).Cast<int?>().FirstOrDefault() is { } at && at < rows.Count - 1 ? at : null;

    /// This row and all above it get a button.
    public static void DropLine(Settings settings, IReadOnlyList<ActionItem> rows, int under) =>
        settings.MaxPrimaryActions = Math.Clamp(Counted(settings, rows).Count(i => i <= under) + 2 + (IsAiPinned(settings) ? 1 : 0), Least, Most);

    /// The rows are those of one kind, and the order is that of all: the actions of the other kind keep their places.
    public static void Move(Settings settings, IEnumerable<Plugin> plugins, IReadOnlyList<ActionItem> rows, int from, int to)
    {
        if (from == to || from < 0 || to < 0 || from >= rows.Count || to >= rows.Count) return;
        var ids = Bar.All(settings, plugins).ConvertAll(a => a.Id);
        ids.Remove(rows[from].Id);
        ids.Insert(ids.IndexOf(rows[to].Id) + (to > from ? 1 : 0), rows[from].Id);
        settings.ActionOrder = ids;
    }

    public static void Enable(Settings settings, string id, bool isOn) =>
        settings.DisabledActionIDs = isOn ? [.. settings.DisabledActionIDs.Where(d => d != id)] : [.. settings.DisabledActionIDs.Append(id).Distinct()];

    /// `folder` null: out of all folders. An action is in one folder at most.
    public static void PutInto(Settings settings, string id, string? folder) =>
        settings.ActionFolders = [.. settings.ActionFolders.Select(f => f with { ActionIds = [.. f.ActionIds.Where(a => a != id), .. f.Id == folder ? new[] { id } : []] })];
}

/// Edits the texts of the AI actions where they are kept: an own action is in the settings, of a shipped one only what was changed.
public static class PromptEdits
{
    public static void SetText(Settings settings, string id, string text)
    {
        if (settings.PromptActions.Any(p => p.Id == id)) Edit(settings, id, p => p with { PromptTemplate = text });
        else if (PromptAction.BuiltIn.FirstOrDefault(p => p.Id == id) is { } shipped)
        {
            var edited = settings.AiPromptOverrides.Where(o => o.Key != id).ToDictionary();
            if (text != shipped.PromptTemplate) edited[id] = text;
            settings.AiPromptOverrides = edited;
        }
    }

    public static void SetTitle(Settings settings, string id, string title) => Edit(settings, id, p => p with { Title = title });

    private static void Edit(Settings settings, string id, Func<PromptAction, PromptAction> edit) =>
        settings.PromptActions = [.. settings.PromptActions.Select(p => p.Id == id ? edit(p) : p)];

    /// Null: it is not a shipped one. Otherwise whether its text is another one now.
    public static bool? IsEdited(Settings settings, string id) =>
        PromptAction.BuiltIn.FirstOrDefault(p => p.Id == id) is not { } shipped ? null
        : PromptAction.Find(id, settings.PromptActions, settings.AiPromptOverrides)?.PromptTemplate != shipped.PromptTemplate;

    public static void Restore(Settings settings, string id)
    {
        if (PromptAction.BuiltIn.FirstOrDefault(p => p.Id == id) is { } shipped) SetText(settings, id, shipped.PromptTemplate);
    }

    /// A new own one. Returns its id.
    public static string Add(Settings settings)
    {
        var prompt = new PromptAction { Id = Setup.NewId("prompt"), Title = L("New Prompt", "新提示词"), PromptTemplate = "{{input}}", PinToPrimaryBar = false };
        settings.PromptActions = [.. settings.PromptActions, prompt];
        return prompt.Id;
    }

    /// The shipped ones by situation. What the table does not name is at the end of the last group.
    public static IReadOnlyList<(string Title, IReadOnlyList<(PromptAction Prompt, string? When)> Items)> Groups
    {
        get
        {
            var rest = PromptAction.BuiltIn.ToList();
            var groups = AiMenu.Situations.Select(g => (g.Title, Items: g.Items.Select(i => (Prompt: rest.Find(p => p.Id == i.Id)!, i.When)).Where(i => i.Prompt is not null).ToList())).ToList();
            rest.RemoveAll(p => groups.Any(g => g.Items.Any(i => i.Prompt.Id == p.Id)));
            groups[^1].Items.AddRange(rest.Select(p => (p, (string?)null)));
            return [.. groups.Select(g => (g.Title, (IReadOnlyList<(PromptAction, string?)>)g.Items))];
        }
    }
}
