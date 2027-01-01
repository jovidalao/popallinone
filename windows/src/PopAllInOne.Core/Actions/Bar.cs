namespace PopAllInOne;

/// Decides which buttons the bar shows, and in which order: the user's fixed buttons, one slot for what fits this selection best, the AI button last, then `•••`.
public static class Bar
{
    /// A guess of an AI model comes after everything the text itself says for sure (87 and more), and before the rules of thumb below it.
    internal const int AiPickScore = 86;

    /// The buttons that never move. One slot is for what fits the selection and one for `•••`.
    public static int FixedCount(int maxPrimary) => Math.Max(1, Math.Max(2, Math.Max(3, maxPrimary) - 1) - 1);

    /// Everything the user can put on the bar, in the order of the settings.
    public static List<ActionItem> All(Settings settings, IEnumerable<Plugin> plugins)
    {
        var rank = settings.ActionOrder.Index().DistinctBy(p => p.Item).ToDictionary(p => p.Item, p => p.Index);
        return [.. ActionItem.BuiltIn
            .Concat(settings.PromptActions.Select(ActionItem.Of))
            .Concat(plugins.Select(p => p.ToAction()))
            .Concat(settings.ActionFolders.Select(f => new ActionItem(f.Id, f.Title, ActionIcon.Parse(f.Symbol, f.Title), ActionCategory.Folder, PayloadKinds.Both) { HasSubmenu = true }))
            .Index().OrderBy(p => rank.GetValueOrDefault(p.Item.Id, 10_000 + p.Index)).Select(p => p.Item)];
    }

    /// A folder takes one slot and holds what fits the selection. Its members leave the bar, and an empty folder is not shown.
    public static List<ActionItem> ResolveFolders(IReadOnlyList<ActionItem> actions, IReadOnlyList<ActionFolder> folders)
    {
        if (folders.Count == 0) return [.. actions];
        var members = folders.SelectMany(f => f.ActionIds).ToHashSet();
        var byId = actions.DistinctBy(a => a.Id).ToDictionary(a => a.Id);
        return [.. actions.Select(a => a.Category != ActionCategory.Folder ? members.Contains(a.Id) ? null : a
            : a with { Children = [.. folders.First(f => f.Id == a.Id).ActionIds.Select(id => byId.GetValueOrDefault(id)).OfType<ActionItem>()] })
            .OfType<ActionItem>().Where(a => a.Category != ActionCategory.Folder || a.Children.Count > 0)];
    }

    /// What fits this selection: not switched off, the right kind, editable where that is needed, and what each plugin asks for.
    public static List<ActionItem> Eligible(Capture capture, ContentAnalysis analysis, Settings settings, IReadOnlyList<Plugin> plugins)
    {
        var isText = capture.Kind == PayloadKind.Text;
        var byId = plugins.DistinctBy(p => p.ActionId).ToDictionary(p => p.ActionId);
        return ResolveFolders([.. All(settings, plugins).Where(a =>
            !settings.DisabledActionIDs.Contains(a.Id) && a.Takes(capture.Kind) && (!a.RequiresEditable || capture.IsEditable)
            && (a.Id != "builtin.copy_plain" || CopiesFormat(capture, settings))
            && (!byId.TryGetValue(a.Id, out var plugin) || plugin.BelongsIn(capture.AppId) && plugin.Matches(isText ? capture.Text : null, isText ? analysis : null)))], settings.ActionFolders);
    }

    /// Whether Copy can ask the source app for the text with its formatting. Otherwise Copy is plain already.
    public static bool CopiesFormat(Capture capture, Settings settings) =>
        capture is { Source: CaptureSource.MouseSelection or CaptureSource.KeyboardSelection, Origin: not null } && settings.IsSimulatedCopyAllowed(capture.AppId);

    private static ActionItem Special(string id, string title, ActionIcon icon, PayloadKinds kinds = PayloadKinds.Text) => new("special." + id, title, icon, ActionCategory.Builtin, kinds) { IsContextual = true };

    public static List<ActionItem> Build(Capture capture, ContentAnalysis smart, Settings settings, IReadOnlyList<Plugin> plugins, IReadOnlyList<string>? aiPicks = null)
    {
        var app = AppCategories.Of(capture.AppId);
        var eligible = Eligible(capture, smart, settings, plugins);
        var byId = eligible.DistinctBy(a => a.Id).ToDictionary(a => a.Id);
        bool IsForOverflow(ActionItem a) => a.Category == ActionCategory.AiPrompt && settings.PromptActions.FirstOrDefault(p => p.Id == a.Id)?.PinToPrimaryBar == false;
        var main = eligible.Where(a => !IsForOverflow(a)).ToList();

        List<(ActionItem Action, int Score)> found = [];
        void Add(int score, ActionItem? action) { if (action is not null) found.Add((action, score)); }
        void Promote(int score, string id, bool isContextual = true) => Add(score, byId.TryGetValue(id, out var action) ? action with { IsContextual = isContextual } : null);

        if (capture.Kind == PayloadKind.Text)
        {
            var isReading = app == AppCategory.BrowserOrReader || capture.Source == CaptureSource.BrushOcr;
            if (Plugin.LooksLikeSource(capture.Text)) Add(100, Special("install_plugin", L("Install Plugin", "安装此插件"), "plus.circle.fill"));
            if (smart.Color is { } color) Add(app == AppCategory.DesignOrMedia ? 99 : 98, Special("color", color.Hex, "paintpalette") with { HasSubmenu = true, Swatch = color.Hex });
            if (smart.MathResult is { } result) Add(97, Special("math", "= " + result, "equal.square"));
            if (smart.Url is not null) Add(96, Special("open_url", L("Open Link", "打开链接"), "safari"));
            if (smart.LocalPath is not null)
            {
                // In File Explorer it is in sight already.
                var reveal = capture.AppId == "explorer.exe" ? null : Special("reveal_file", L("Show in File Explorer", "在文件资源管理器中显示"), "folder");
                var open = FolderOpener.Action(settings, smart.IsFolder, smart.IsFolder ? reveal : null);
                if (!smart.IsFolder || open is null) Add(95, reveal);
                Add(94, open);
            }
            if (smart.DecodedJwt is not null) Add(94, Special("decode_jwt", L("Decode JWT", "解析 JWT"), "key.horizontal"));
            if (smart.PrettyJson is not null) Add(93, Special("format_json", L("Format JSON", "格式化 JSON"), "curlybraces"));
            if (smart.TimestampText is { } time) Add(92, Special("timestamp", time, "clock"));
            if (smart.Cron is { } cron) Add(91, Special("cron", cron, "clock"));
            if (smart.DecodedUrl is not null) Add(90, Special("decode_url", L("URL Decode", "URL 解码"), "lock.open"));
            if (smart.DecodedBase64 is not null) Add(90, Special("decode_base64", L("Base64 Decode", "Base64 解码"), "lock.open"));
            if (smart.Links.Count > 0) Add(89, Special("open_links", L($"Open {smart.Links.Count} Links", $"打开 {smart.Links.Count} 个链接"), "safari"));
            if (smart.Email is not null) Add(89, Special("compose_email", L("Compose Email", "写邮件"), "envelope"));
            if (smart.Phone is not null) Add(88, Special("call_phone", L("Call", "呼叫电话"), "phone"));
            if (smart.Entity is { } entity) Add(88, new(entity.ActionId, entity.Title, entity.Icon, ActionCategory.Builtin, PayloadKinds.Text) { IsContextual = true });
            foreach (var (i, guess) in smart.SpellingGuesses.Index()) Add(88 - i, Special($"spelling.{i}", guess, "spell-check")); // the best guess on the bar, the others first in •••
            if (smart.ShellCommand is not null) Add(87, Special("copy_clean_command", L("Copy Command", "去 $ 复制"), "terminal"));
            if (smart.Identifier is { } name && (app == AppCategory.CodeEditor || capture.IsEditable)) Add(app == AppCategory.CodeEditor ? 87 : 80, Special("toggle_identifier_case", name.Title, "textformat"));

            // A plugin that asks for certain content, and got it, is as sure as the rules above.
            foreach (var id in plugins.Where(p => p.IsContentSpecific).Select(p => p.ActionId)) Promote(87, id);

            if (aiPicks is { Count: > 0 })
            {
                var pool = AiPool(capture, eligible, settings).DistinctBy(a => a.Id).ToDictionary(a => a.Id);
                foreach (var (i, id) in aiPicks.Take(2).Index())
                    if (pool.TryGetValue(id, out var pick)) Add(AiPickScore - i, pick with { IsContextual = true });
            }

            if (!capture.IsEditable && !smart.IsCode && TextTransformations.LooksHardWrapped(TextTransformations.Head(capture.Text, 4000))) Add(isReading ? 86 : 81, Special("join_lines_copy", L("Copy Joined Lines", "合并断行复制"), "text.justify.leading"));
            if (smart.Word is not null) Promote(smart.IsForeign ? 85 : 83, "builtin.lookup");
            if (smart.IsForeign) Promote(84, "builtin.translate");
            if (capture.IsEditable)
            {
                if (smart.NeedsPanguSpacing) Add(83, Special("pangu_spacing", L("Add CJK Spacing", "中英加空格"), "textformat"));
                if ((capture.Text ?? "").AsSpan().Trim().Length >= 10 && !smart.IsCode && byId.ContainsKey("prompt.polish")) Promote(app is AppCategory.ChatOrMail or AppCategory.NotesOrWriting ? 83 : 79, "prompt.polish");
                else Promote(74, "builtin.cut", false);
            }
            else
            {
                // An excerpt is worth saving, unless it is in the note app it would go to.
                if ((smart.IsExcerpt || capture.Source == CaptureSource.BrushOcr) && !settings.ActiveNote.IsIn(capture.AppId)) Promote(isReading || app == AppCategory.ChatOrMail ? 82 : 78, "builtin.save_to_note");
                if (app == AppCategory.Terminal) Promote(75, "builtin.search", false);
            }
        }
        else
        {
            if (capture.QrCode is not null) Add(99, Special("qr_code", L("Read QR Code", "识别二维码"), "qrcode.viewfinder", PayloadKinds.Image));
            Promote(76, "builtin.save_to_note", false);
        }
        found = [.. found.OrderByDescending(f => f.Score)]; // stable: a tie always ends the same way

        // The AI button is always the last one before •••, so it never moves the others. What it does needs no second button.
        var ai = main.FirstOrDefault(a => a.Id == "builtin.ask_ai");
        main.RemoveAll(a => a.Id == "builtin.ask_ai" || ai is not null && a.Id == AiMenu.SuggestedId(capture.Kind));
        var fixedCount = Math.Min(main.Count, Math.Max(1, FixedCount(settings.MaxPrimaryActions) - (ai is null ? 0 : 1)));

        List<ActionItem> bar = [];
        HashSet<string> placed = ai is null ? [] : [ai.Id];
        void Place(ActionItem? action) { if (action is not null && placed.Add(action.Id)) bar.Add(action); }
        foreach (var action in main.Take(fixedCount)) Place(action);
        // With nothing that clearly fits, the slot holds the user's next button, so that the bar looks the same every time.
        Place(found.Select(f => f.Action).FirstOrDefault(a => !placed.Contains(a.Id)) ?? main.Skip(fixedCount).FirstOrDefault(a => !placed.Contains(a.Id)));
        foreach (var (action, _) in found.Where(f => f.Action.Id.StartsWith("special."))) Place(action);
        foreach (var action in main) Place(action);
        foreach (var action in eligible.Where(IsForOverflow)) Place(action);

        if (ai is null) return bar;
        // The button says what it will do, and carries it along, so that a click does exactly that.
        if (AiMenu.Build(capture.Kind, capture.Text, capture.IsEditable, app, smart, settings.PromptActions).Suggested is { } suggested) ai = ai with { Title = suggested.Title, Icon = suggested.Icon, Children = [suggested] };
        bar.Insert(bar.Count + 1 <= settings.MaxPrimaryActions ? bar.Count : Math.Clamp(settings.MaxPrimaryActions - 2, 0, bar.Count), ai);
        return bar;
    }

    // MARK: AI recognition

    /// What a model may pick from: everything that is not in a folder, and the operations of the AI menu.
    private static IEnumerable<ActionItem> AiPool(Capture capture, IReadOnlyList<ActionItem> eligible, Settings settings)
    {
        var pool = eligible.Where(a => a.Category is not (ActionCategory.Folder or ActionCategory.AiMenu));
        if (eligible.All(a => a.Id != "builtin.ask_ai")) return pool;
        var menu = AiMenu.Build(capture.Kind, null, capture.IsEditable, AppCategory.General, new(), settings.PromptActions);
        return pool.Concat(menu.Common).Concat(menu.Custom).DistinctBy(a => a.Id);
    }

    /// What to ask a model about this selection. Null when the text already says what it is, or when nothing is left to pick.
    public static ActionRecognizer.Request? AiRequest(Capture capture, ContentAnalysis analysis, IReadOnlyList<ActionItem> shown, Settings settings, IReadOnlyList<Plugin> plugins)
    {
        if (capture.Kind != PayloadKind.Text || analysis.Word is not null || shown.Any(a => a.IsContextual && (a.Id.StartsWith("special.") || a.Id.StartsWith("plugin.")))) return null;
        var visible = shown.Take(FixedCount(settings.MaxPrimaryActions)).Select(a => a.Id).ToHashSet();
        var pool = AiPool(capture, Eligible(capture, analysis, settings, plugins), settings).Where(a => !visible.Contains(a.Id)).ToList();
        var habits = pool.Select(a => (a.Title, Count: settings.UsageOf(a.Id, capture.AppId))).Where(a => a.Count >= 2).OrderByDescending(a => a.Count).Take(3).Select(a => a.Title).ToList();
        return ActionRecognizer.Prepare(capture.Text, AppCategories.Of(capture.AppId), capture.IsEditable, analysis.Tags, habits, [.. pool.Select(a => (a.Id, a.Title))]);
    }
}
