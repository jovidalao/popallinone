namespace PopAllInOne;

/// What goes to an AI, before it goes: the instruction of an action or the user's own question, open for editing.
public sealed class QuestionSession
{
    /// What was in the field for each action, so that looking at another one loses nothing.
    private readonly Dictionary<string, string> drafts = [];
    private readonly bool canBeEmpty;

    public string Text { get; set { field = value; Changed?.Invoke(); } }
    /// Whose instruction is in the field. Null for the user's own question.
    public PromptAction? Action { get; private set; }
    /// Who answers. Null when a plugin asks and goes on by itself.
    public AiChannel? Channel { get; set { field = value; Changed?.Invoke(); } }
    public IReadOnlyList<AiChannel> Channels { get; }
    /// What the user can switch to, best first.
    public IReadOnlyList<PromptAction> Actions { get; }
    /// The beginning of the selected text, which goes along.
    public string Excerpt { get; }
    /// What goes along, in words.
    public string Material { get; }
    public string Hint { get; }
    public event Action? Changed;

    public QuestionSession(string text = "", PromptAction? action = null, IReadOnlyList<PromptAction>? actions = null, AiChannel? channel = null, IReadOnlyList<AiChannel>? channels = null,
        Capture? about = null, string? hint = null, bool canBeEmpty = false)
    {
        (Action, Actions, Channel, Channels, this.canBeEmpty) = (action, actions ?? [], channel, channels ?? [], canBeEmpty);
        Text = action is null ? text : Prompt.Instruction(action.PromptTemplate);
        var selected = about?.Text ?? "";
        Excerpt = string.Join(' ', (selected.Length > 200 ? selected[..200] : selected).Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries));
        Material = about is null ? "" : Recipient.Material(about.Text, about.ImagePath is not null);
        Hint = hint ?? L("What do you want to know?", "想问什么？");
    }

    private string Question => Text.Trim();
    private string Shipped => Action is null ? "" : Prompt.Instruction(Action.PromptTemplate);
    /// An empty field sends the bare selection.
    public string Template => Question.Length == 0 ? "{{input}}" : Question;
    /// The user wrote or changed what is in the field, so a click elsewhere does not throw it away.
    public bool IsOwnWording => Question != Shipped;
    /// Without an instruction the content is only put into the AI app, for the user to go on there.
    public bool OnlyFillsIn => Question.Length == 0 && Channel?.App is not null;
    public bool CanSend => Question.Length > 0 || canBeEmpty || OnlyFillsIn || Action is not null && Shipped.Length == 0;

    /// The first four, with the chosen one always among them.
    public IReadOnlyList<PromptAction> Offered
    {
        get
        {
            List<PromptAction> first = [.. Actions.Take(4)];
            return Action is null || first.Any(a => a.Id == Action.Id) || Actions.All(a => a.Id != Action.Id) ? first : [.. first.SkipLast(1), Action];
        }
    }

    public IEnumerable<PromptAction> More => Actions.Where(a => Offered.All(o => o.Id != a.Id));

    public void Pick(PromptAction next)
    {
        drafts[Action?.Id ?? ""] = Text;
        Action = next;
        Text = drafts.GetValueOrDefault(next.Id) ?? Prompt.Instruction(next.PromptTemplate);
    }
}
