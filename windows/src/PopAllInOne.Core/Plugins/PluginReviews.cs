namespace PopAllInOne;

/// Plugins that wait for the user to read them, one after the other. Nothing is installed any other way.
/// Used on the thread of the interface.
public sealed class PluginReviews(PluginStore plugins, SettingsStore settings)
{
    /// One plugin and what there is to say about it. `Decided` gets whether it was installed.
    public sealed class Review
    {
        public required Plugin Plugin { get; init; }
        public required PluginOrigin Origin { get; init; }
        public required Action<bool> Decided { get; init; }
        /// The version that would be replaced.
        public Plugin? Installed { get; init; }
        /// It is the default AI, or was: what becomes of that.
        public string? DefaultAiNote { get; init; }
        public bool AsksAboutUserData { get; init; }
        /// What the user entered for the installed version is meant for this one too.
        public bool KeepsUserData { get; set; }
        /// Lines of the new source that the old one does not have, and how many of the old ones are gone.
        public IReadOnlySet<int> NewLines { get; init; } = new HashSet<int>();
        public int LostLines { get; init; }

        internal bool WasDefaultAi, StaysDefaultAi;

        /// An update must not gain anything quietly. What still blocks it is no news.
        public bool IsNews(Plugin.Line line) => Installed is { } old && line.Icon != "shield-check" && old.Capabilities.All(c => c.En != line.En);

        public string? ReplacingNote => Installed is not { } old ? DefaultAiNote : string.Join(L(" ", ""), new[]
        {
            L($"Overwrites installed \"{old.Name}\"; the previous code will not be kept.", $"会覆盖已安装的「{old.Name}」，旧代码不会保留。"),
            L($"New or changed lines, marked below: {NewLines.Count}. Old lines removed or rewritten: {LostLines}.", $"新增或改动 {NewLines.Count} 行，已在下方标出；旧版有 {LostLines} 行被删除或改写。"),
            old.IsReviewed && !Plugin.IsReviewed ? L("The installed version is officially reviewed; this one is not.", "已安装的是官方审核版，这个不是。") : null, DefaultAiNote
        }.OfType<string>());
    }

    private sealed record Waiting(Plugin Plugin, PluginOrigin Origin, bool IsOwnEdit, Action<bool>? Decided);

    private readonly Queue<Waiting> waiting = [];
    private (int Installed, int Skipped, int Invalid)? batch;

    /// Null: there is nothing to decide.
    public Review? Current { get; private set; }
    public event Action? Changed;
    /// Something to tell: the text, and whether it went well.
    public event Action<string, bool>? Said;

    /// `isOwnEdit`: a new version from the user's own hands. What they entered in its options is meant for it.
    public void Add(Plugin plugin, PluginOrigin origin, bool isOwnEdit = false, Action<bool>? decided = null)
    {
        waiting.Enqueue(new(plugin, origin, isOwnEdit, decided));
        if (Current is null) Next();
    }

    /// Several at once, as from a backup. In the end the user hears what became of them.
    public void AddAll(IReadOnlyList<Plugin> many, int invalid, PluginOrigin origin)
    {
        var before = batch ?? default;
        batch = before with { Invalid = before.Invalid + invalid };
        foreach (var plugin in many)
            waiting.Enqueue(new(plugin, origin, false, isIn => batch = batch is { } b ? isIn ? b with { Installed = b.Installed + 1 } : b with { Skipped = b.Skipped + 1 } : null));
        if (Current is null) Next();
    }

    /// The user has read it and wants it.
    public async Task Install()
    {
        if (Current is not { } review) return;
        var (plugin, isIn) = (review.Plugin, false);
        try
        {
            await plugins.Install(plugin, review.Installed is not null, review.KeepsUserData);
            isIn = true;
            settings.Change(s =>
            {
                if (review.Installed is null) s.DisabledActionIDs = [.. s.DisabledActionIDs.Where(id => id != plugin.ActionId)];
                if (review.WasDefaultAi && !review.StaysDefaultAi) s.DefaultPluginAI = "";
            });
            Said?.Invoke(review.Installed is not null ? L($"Updated plugin \"{plugin.Name}\"", $"插件「{plugin.Name}」已更新") : L($"Installed \"{plugin.Name}\" — select content to use it", $"已安装「{plugin.Name}」，选中内容就能用"), true);
        }
        catch (Exception e) when (e is PopException or IOException or UnauthorizedAccessException) { Said?.Invoke(L($"Failed to save: {e.Message}", $"保存失败：{e.Message}"), false); }
        Decide(review, isIn);
    }

    /// Also when the window is just closed.
    public void Decline() { if (Current is { } review) Decide(review, false); }

    private void Decide(Review review, bool isIn)
    {
        if (Current != review) return;
        Current = null;
        review.Decided(isIn);
        Next();
    }

    private void Next()
    {
        while (Current is null && waiting.TryDequeue(out var next))
        {
            if (plugins.Find(next.Plugin.Id) is { } same && same.RawSource.Trim() == next.Plugin.RawSource.Trim())
            {
                Said?.Invoke(L($"Plugin \"{next.Plugin.Name}\" is already installed with identical content", $"插件「{next.Plugin.Name}」已安装，内容没有变化"), true);
                next.Decided?.Invoke(false);
                continue;
            }
            Current = Prepare(next);
        }
        if (Current is null && batch is { } done)
        {
            batch = null;
            var parts = new[] { (done.Installed, L("installed", "已安装")), (done.Skipped, L("skipped", "跳过")), (done.Invalid, L("invalid", "无效格式")) }.Where(p => p.Item1 > 0).Select(p => L($"{p.Item1} {p.Item2}", $"{p.Item2} {p.Item1} 个")).ToList();
            if (parts.Count > 0) Said?.Invoke(L("Plugin review complete: ", "插件审查完成：") + string.Join(L(", ", "，"), parts), true);
        }
        Changed?.Invoke();
    }

    private Review Prepare(Waiting next)
    {
        var (plugin, old) = (next.Plugin, plugins.Find(next.Plugin.Id));
        var (was, stays) = (settings.Current.DefaultPluginAI == plugin.Id, old is not null && plugin.CanReplaceDefaultAi(old));
        // From the directory both times: the same author. Otherwise the user says whether it is.
        var isSameAuthor = plugin.IsReviewed && old?.IsReviewed == true;
        var (added, lost) = old is null ? (new HashSet<int>(), 0) : Difference(old.RawSource, plugin.RawSource);
        return new()
        {
            Plugin = plugin, Origin = next.Origin, Installed = old, Decided = next.Decided ?? (_ => { }), WasDefaultAi = was, StaysDefaultAi = stays, NewLines = added, LostLines = lost,
            DefaultAiNote = !was ? null : stays ? L("It is your default AI, and stays it.", "它是你的默认 AI，更新后保持不变。")
                : old is null ? L("It was your default AI. Choose it again after installing it.", "它曾是你的默认 AI，安装后需要重新选择。")
                : L("It is your default AI now. Because its access or its program changes, you will have to choose it again.", "它是你目前的默认 AI。由于权限或调用的程序有变化，更新后需要重新选择。"),
            // Without an installed version: left by a file that was changed or deleted outside the app.
            AsksAboutUserData = !isSameAuthor && plugins.HasUserData(old ?? plugin), KeepsUserData = isSameAuthor || old is not null && (next.IsOwnEdit || next.Origin is PluginOrigin.Agent)
        };
    }

    /// The signature is new in every version and says nothing about what changed.
    internal static (HashSet<int> Added, int Lost) Difference(string old, string now)
    {
        bool Counts(string line) => !line.StartsWith("--- signature", StringComparison.Ordinal);
        string[] a = TextTransformations.Lines(old.Trim()), b = TextTransformations.Lines(now.Trim());
        var same = 0;
        while (same < a.Length && same < b.Length && a[same] == b[same]) same++;
        a = a[same..];
        // A file of nothing but line ends must not take all of the memory: then everything counts as new.
        if ((long)a.Length * (b.Length - same) > 9_000_000) return ([.. Enumerable.Range(same, b.Length - same).Where(i => Counts(b[i]))], a.Count(Counts));
        b = b[same..];
        // Longest common subsequence.
        var common = new int[a.Length + 1, b.Length + 1];
        for (var i = a.Length - 1; i >= 0; i--)
            for (var j = b.Length - 1; j >= 0; j--)
                common[i, j] = a[i] == b[j] ? common[i + 1, j + 1] + 1 : Math.Max(common[i + 1, j], common[i, j + 1]);
        var (added, lost, x, y) = (new HashSet<int>(), 0, 0, 0);
        while (x < a.Length || y < b.Length)
        {
            if (x < a.Length && y < b.Length && a[x] == b[y]) { x++; y++; }
            else if (y == b.Length || x < a.Length && common[x + 1, y] >= common[x, y + 1]) lost += Counts(a[x++]) ? 1 : 0;
            else if (Counts(b[y++])) added.Add(same + y - 1);
        }
        return (added, lost);
    }
}
