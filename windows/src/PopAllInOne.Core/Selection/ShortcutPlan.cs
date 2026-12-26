namespace PopAllInOne;

/// Which shortcuts to ask Windows for, and why the others do not work.
public sealed record ShortcutPlan(IReadOnlyList<(ShortcutAction Action, HotKey Key)> Wanted, IReadOnlyDictionary<ShortcutAction, string> Conflicts)
{
    /// Of two actions with the same keys the first one gets them.
    public static ShortcutPlan Of(IEnumerable<(ShortcutAction Action, HotKey? Key)> bindings)
    {
        var (owners, wanted, conflicts) = (new Dictionary<HotKey, ShortcutAction>(), new List<(ShortcutAction, HotKey)>(), new Dictionary<ShortcutAction, string>());
        foreach (var (action, key) in bindings)
        {
            if (key is null) continue;
            if (key.Problem is { } problem) conflicts[action] = L($"{key}: {problem}", $"{key}：{problem}");
            else if (owners.TryGetValue(key, out var owner)) conflicts[action] = L($"{key} duplicates \"{owner.Title()}\"", $"{key} 与「{owner.Title()}」重复，未生效");
            else { owners[key] = action; wanted.Add((action, key)); }
        }
        return new(wanted, conflicts);
    }
}
