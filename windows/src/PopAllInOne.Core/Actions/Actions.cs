using System.Text.Json.Serialization;

namespace PopAllInOne;

public enum ActionCategory { Builtin, AiMenu, SearchMenu, NoteMenu, TransformMenu, AiPrompt, Plugin, ScriptPlugin, Folder, FolderMenu }

[Flags]
public enum PayloadKinds { Text = 1, Image = 2, Both = 3 }

/// One slot of the bar that opens a menu of its actions. They are not shown on the top level then.
public sealed record ActionFolder
{
    public string Id { get; init; } = Setup.NewId("folder");
    public required string Title { get; init; }
    public string Symbol { get; init; } = "folder";
    [JsonPropertyName("actionIDs")] public IReadOnlyList<string> ActionIds { get; init; } = [];
}

/// What kind of app the selection comes from, by the program's file name. The order of the bar depends on it.
[JsonConverter(typeof(LenientEnumConverter<AppCategory>))]
public enum AppCategory
{
    [JsonStringEnumMemberName("general")] General,
    [JsonStringEnumMemberName("browser_reader")] BrowserOrReader,
    [JsonStringEnumMemberName("ide_editor")] CodeEditor,
    [JsonStringEnumMemberName("terminal")] Terminal,
    [JsonStringEnumMemberName("chat_mail")] ChatOrMail,
    [JsonStringEnumMemberName("notes_writing")] NotesOrWriting,
    [JsonStringEnumMemberName("design_media")] DesignOrMedia
}

public static class AppCategories
{
    private static readonly Dictionary<string, AppCategory> Known = new[]
    {
        (AppCategory.CodeEditor, """
            code.exe|code - insiders.exe|vscodium.exe|cursor.exe|windsurf.exe|trae.exe|trae cn.exe|kiro.exe|antigravity.exe|zed.exe|devenv.exe|idea64.exe|pycharm64.exe|webstorm64.exe
            goland64.exe|clion64.exe|rider64.exe|phpstorm64.exe|rubymine64.exe|rustrover64.exe|datagrip64.exe|studio64.exe|fleet.exe|sublime_text.exe|notepad++.exe|typora.exe|eclipse.exe
            hbuilderx.exe|gvim.exe|nvim-qt.exe|emacs.exe
            """),
        (AppCategory.NotesOrWriting, """
            obsidian.exe|notion.exe|logseq.exe|onenote.exe|onenotem.exe|winword.exe|wps.exe|evernote.exe|yinxiang.exe|siyuan.exe|affine.exe|anytype.exe|joplin.exe|youdaonote.exe|wiznote.exe
            notepad.exe|wordpad.exe|soffice.bin|scrivener.exe|craft.exe|flomo.exe
            """),
        (AppCategory.BrowserOrReader, """
            chrome.exe|msedge.exe|firefox.exe|brave.exe|vivaldi.exe|opera.exe|zen.exe|arc.exe|dia.exe|comet.exe|chromium.exe|thorium.exe|librewolf.exe|waterfox.exe|floorp.exe|360se.exe|360chromex.exe
            360chrome.exe|qqbrowser.exe|sogouexplorer.exe|2345explorer.exe|quark.exe|acrobat.exe|acrord32.exe|foxitpdfreader.exe|foxitreader.exe|foxitpdfeditor.exe|sumatrapdf.exe|pdfxedit.exe
            pdfgear.exe|okular.exe|wpspdf.exe|zotero.exe|ebook-viewer.exe|fluent-reader.exe|readest.exe
            """),
        (AppCategory.ChatOrMail, """
            wechat.exe|weixin.exe|qq.exe|tim.exe|wxwork.exe|dingtalk.exe|feishu.exe|lark.exe|slack.exe|telegram.exe|discord.exe|teams.exe|ms-teams.exe|outlook.exe|olk.exe|hxoutlook.exe
            thunderbird.exe|foxmail.exe|mailmaster.exe|whatsapp.exe|whatsapp.root.exe|line.exe|skype.exe|signal.exe|element.exe|zoom.exe
            """),
        (AppCategory.DesignOrMedia, "figma.exe|photoshop.exe|illustrator.exe|indesign.exe|adobe xd.exe|canva.exe|lunacy.exe|penpot.exe|coreldrw.exe|clipstudiopaint.exe|jsdesign.exe|mastergo.exe")
    }.SelectMany(g => g.Item2.Split(['|', '\n', '\r'], StringSplitOptions.TrimEntries | StringSplitOptions.RemoveEmptyEntries).Select(exe => (exe, g.Item1)))
        .Concat(AppRule.Terminals.Select(exe => (exe, AppCategory.Terminal))).ToDictionary(p => p.exe, p => p.Item2);

    public static AppCategory Of(string? appId) => appId is null ? AppCategory.General : Known.GetValueOrDefault(appId.ToLowerInvariant());
}

/// A button of the bar, or an entry of one of its menus.
public sealed record ActionItem(string Id, string Title, ActionIcon Icon, ActionCategory Category, PayloadKinds Kinds)
{
    public bool RequiresEditable { get; init; }
    /// Offered because of what the selection is: a link, a date, a color.
    public bool IsContextual { get; init; }
    public bool HasSubmenu { get; init; }
    /// A color such as `#5393FF`, shown on the button.
    public string? Swatch { get; init; }
    /// The actions of a folder that fit the current selection, or the programs that can open a folder of the disk.
    public IReadOnlyList<ActionItem> Children { get; init; } = [];

    public bool Takes(PayloadKind kind) => Kinds.HasFlag(kind == PayloadKind.Image ? PayloadKinds.Image : PayloadKinds.Text);

    /// What sits on the bar, with the numbers 1 to 9, and what is behind `•••`. The bar and its keys both ask here, or a key would run another action than the one shown.
    public static (IReadOnlyList<ActionItem> Primary, IReadOnlyList<ActionItem> Overflow) Split(IReadOnlyList<ActionItem> actions, int maxPrimary) =>
        actions.Count <= maxPrimary ? (actions, []) : ([.. actions.Take(Math.Max(1, maxPrimary - 1))], [.. actions.Skip(Math.Max(1, maxPrimary - 1))]);

    private static ActionItem Built(string id, string title, PayloadKinds kinds, ActionCategory category = ActionCategory.Builtin, bool editable = false) =>
        new("builtin." + id, title, "builtin." + id, category, kinds) { RequiresEditable = editable, HasSubmenu = category != ActionCategory.Builtin };

    /// Copy, Translate, Search and AI come first, so that they stay in place whether the text can be edited or not.
    public static IReadOnlyList<ActionItem> BuiltIn =>
    [
        Built("copy", L("Copy", "复制"), PayloadKinds.Text),
        Built("translate", L("Translate", "翻译"), PayloadKinds.Text),
        Built("ask_ai", L("AI Actions", "AI 动作"), PayloadKinds.Both, ActionCategory.AiMenu),
        Built("search", L("Search", "搜索"), PayloadKinds.Text, ActionCategory.SearchMenu),
        Built("save_to_note", L("Save", "收藏"), PayloadKinds.Both, ActionCategory.NoteMenu),
        Built("cut", L("Cut", "剪切"), PayloadKinds.Text, editable: true),
        Built("paste", L("Paste", "粘贴"), PayloadKinds.Text, editable: true),
        Built("copy_image", L("Copy Image", "复制图片"), PayloadKinds.Image),
        Built("extract_ocr", L("Extract Text", "提取文字"), PayloadKinds.Image),
        Built("translate_image", L("Translate Image", "翻译图片"), PayloadKinds.Image) with { Icon = "builtin.translate" },
        Built("text_transform", L("Transform Text", "文本转换"), PayloadKinds.Text, ActionCategory.TransformMenu),
        Built("pin_image", L("Pin to Screen", "贴在屏幕上"), PayloadKinds.Image),
        Built("save_image", L("Save Image", "保存图片"), PayloadKinds.Image),
        Built("share", L("Share", "分享"), PayloadKinds.Both),
        Built("copy_quote", L("Copy as Quote", "复制为引用"), PayloadKinds.Text),
        Built("copy_plain", L("Copy Plain Text", "复制纯文本"), PayloadKinds.Text),
        Built("lookup", L("Look Up", "查询"), PayloadKinds.Text),
        Built("speak", L("Speak", "朗读"), PayloadKinds.Text)
    ];

    /// Opens the question field. In the keyboard list it carries what was typed there, so that it reads as the way on when no action matches.
    public static ActionItem AskQuestion(string typed = "") => new("special.ask_question", typed.Length == 0 ? L("Ask a Question…", "提问…") : L($"Ask AI: {typed}", $"问 AI：{typed}"),
        "questionmark.bubble", ActionCategory.Builtin, PayloadKinds.Both);

    public static ActionItem ManagePrompts => new("special.manage_ai_prompts", L("Customize AI Actions…", "管理 AI 动作…"), "sliders", ActionCategory.Builtin, PayloadKinds.Both);

    public static ActionItem Of(PromptAction prompt) => new(prompt.Id, prompt.DisplayTitle, prompt.SymbolName, ActionCategory.AiPrompt,
        prompt.SupportedKinds.Aggregate(default(PayloadKinds), (all, k) => all | (k == PayloadKind.Image ? PayloadKinds.Image : PayloadKinds.Text)));
}

/// Finds an action by its title, by the pinyin of the title ("fanyi") or by the initials of the pinyin ("fy").
public static class ActionSearch
{
    private static readonly Lazy<Dictionary<char, string>> Pinyin = new(() =>
    {
        using var reader = new StreamReader(typeof(ActionSearch).Assembly.GetManifestResourceStream("pinyin.txt")!);
        var table = new Dictionary<char, string>();
        while (reader.ReadLine() is { } line)
            if (line.Split(' ', 2) is [var sound, var characters]) foreach (var c in characters) table[c] = sound;
        return table;
    });

    public static bool Matches(string title, string query)
    {
        var wanted = string.Concat(query.ToLowerInvariant().Where(c => !char.IsWhiteSpace(c)));
        return wanted.Length == 0 || Keys(title).Any(k => k.Contains(wanted, StringComparison.Ordinal));
    }

    internal static string[] Keys(string title)
    {
        var words = new List<string>();
        var inWord = false;
        foreach (var c in title.ToLowerInvariant())
        {
            if (Pinyin.Value.TryGetValue(c, out var sound)) { words.Add(sound); inWord = false; }
            else if (!char.IsLetterOrDigit(c)) inWord = false;
            else if (inWord) words[^1] += c;
            else { words.Add(c.ToString()); inWord = true; }
        }
        return [string.Concat(title.ToLowerInvariant().Where(c => !char.IsWhiteSpace(c))), string.Concat(words), string.Concat(words.Select(w => w[0]))];
    }

    /// Opens the folders and the programs for one of the disk, then keeps the actions whose title matches.
    public static List<ActionItem> Filter(IEnumerable<ActionItem> actions, string query) =>
        [.. actions.SelectMany(a => a.Category is ActionCategory.Folder or ActionCategory.FolderMenu ? a.Children : [a]).Where(a => Matches(a.Title, query))];
}

/// What the menu of the AI button lists: picks for this selection, the shipped operations, then the user's own prompts.
public sealed record AiMenu
{
    /// Rewrites of text that can be edited. They replace the selection where it is; `InPlaceEngine` does them.
    public IReadOnlyList<ActionItem> InPlace { get; init; } = [];
    public string? InPlaceEngine { get; init; }
    public IReadOnlyList<ActionItem> Recommended { get; init; } = [];
    public IReadOnlyList<ActionItem> Common { get; init; } = [];
    public IReadOnlyList<ActionItem> Custom { get; init; } = [];
    /// What the AI button itself does, and says.
    public ActionItem? Suggested { get; init; }

    public bool IsEmpty => InPlace.Count + Recommended.Count + Common.Count + Custom.Count == 0;

    /// Operations whose whole answer is a new version of the text, best first.
    public static readonly IReadOnlyList<string> Rewrites = ["ai.proofread", "prompt.polish", "ai.shorten", "ai.expand", "ai.formal"];

    /// Always the same for text: a button that changes its mind with the length of the text is hard to learn.
    public static string SuggestedId(PayloadKind kind) => kind == PayloadKind.Image ? "prompt.explain_image" : "ai.explain";

    /// The shipped operations by when the bar offers them, for the settings.
    public static IReadOnlyList<(string Title, IReadOnlyList<(string Id, string? When)> Items)> Situations =>
    [
        (L("On the AI Button", "AI 按钮上的动作"), [("ai.explain", L("Text", "文字")), ("prompt.explain_image", L("Screenshots or images", "截图或图片"))]),
        (L("Suggested by Context", "按内容推荐"),
        [
            ("prompt.polish", L("Editable text fields", "输入框内的文字")), ("ai.proofread", L("Editable text fields", "输入框内的文字")),
            ("ai.summarize", L("Long passages (200+ chars)", "200 字以上长文")), ("ai.reply", L("Chat or email messages", "聊天或邮件消息")),
            ("ai.image_to_markdown", L("Screenshots or images", "截图或图片"))
        ]),
        (L("Manual in Menu", "菜单中手动选用"), [("ai.shorten", null), ("ai.expand", null), ("ai.formal", null)])
    ];

    public static AiMenu Build(PayloadKind kind, string? text, bool isEditable, AppCategory app, ContentAnalysis analysis, IReadOnlyList<PromptAction> own, string? inPlaceEngine = null)
    {
        var common = PromptAction.BuiltIn.Select(p => PromptAction.Find(p.Id, own)!).Where(p => p.SupportedKinds.Contains(kind)).Select(ActionItem.Of).ToList();
        ActionItem? Find(string id) => common.FirstOrDefault(a => a.Id == id);
        var canRewrite = kind == PayloadKind.Text && isEditable && inPlaceEngine is not null && !analysis.IsCode;
        var inPlace = canRewrite ? Rewrites.Select(Find).OfType<ActionItem>().ToList() : [];
        var recommended = Recommend(kind, text, isEditable, app, analysis).Where(id => inPlace.All(a => a.Id != id)).Distinct().Select(Find).OfType<ActionItem>().Take(3).ToList();
        return new()
        {
            InPlace = inPlace, InPlaceEngine = canRewrite ? inPlaceEngine : null, Recommended = recommended,
            Common = [.. common.Where(a => !inPlace.Contains(a) && !recommended.Contains(a))],
            Custom = [.. own.Where(p => !PromptAction.IsShipped(p.Id) && p.SupportedKinds.Contains(kind)).Select(ActionItem.Of)],
            Suggested = Find(SuggestedId(kind))
        };
    }

    /// Best first.
    internal static List<string> Recommend(PayloadKind kind, string? text, bool isEditable, AppCategory app, ContentAnalysis analysis)
    {
        if (kind == PayloadKind.Image) return ["prompt.explain_image", "ai.image_to_markdown"];
        if (analysis.IsCode || analysis.Word is not null) return ["ai.explain"];
        var length = text?.Trim().Length ?? 0;
        var ids = new List<string>();
        if (isEditable && length >= 10) ids.AddRange(["prompt.polish", "ai.proofread"]);
        if (!isEditable && app == AppCategory.ChatOrMail) ids.Add("ai.reply");
        ids.Add(length >= 200 ? "ai.summarize" : "ai.explain");
        return ids;
    }
}
