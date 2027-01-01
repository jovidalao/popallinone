using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;

namespace PopAllInOne.App;

/// Which buttons the bar has, in which order, and what it recognizes in a selection.
internal sealed class ActionsPage : SettingsView
{
    private const string Dragged = "PopAllInOne.Action", TheLine = "line";

    private PayloadKind kind = PayloadKind.Text;
    /// The row that has its editor open.
    private string? open;
    private bool showsDetails;

    public override FrameworkElement Top { get; }

    public ActionsPage(Coordinator app) : base(app)
    {
        var kinds = Ui.Segments([(PayloadKind.Text, L("Text", "文字")), (PayloadKind.Image, L("Image", "图片"))], kind, k => { kind = k; Refresh(); });
        Top = new DockPanel { Children =
        {
            Ui.Line().With(l => DockPanel.SetDock(l, Dock.Bottom)),
            Ui.Column(4, Ui.Row(8, Ui.Label(L("Preview for", "预览类型"), 11, Theme.Muted, true, false), kinds).With(r => r.HorizontalAlignment = HorizontalAlignment.Center),
                Live(() => (kind, Now.MaxPrimaryActions, OrderKey, string.Join("|", Now.ActionFolders.Select(f => f.Title))), () => app.PreviewBar(kind, kind == PayloadKind.Image ? null
                    : L("PopAllInOne puts selection actions, OCR, and AI at your fingertips.", "PopAllInOne 让划词、识图与 AI 触手可及。")))).Pad(28, 14, 28, 6)
        } };

        Header(L("Action Bar", "动作栏"), L("From left to right: your fixed actions in the order below, one place for what fits the selection, AI, and •••. Drag a row to move it, or drag the blue line to say how many are always there.",
            "从左到右：按下方顺序排列的固定动作、1 个智能推荐位、AI、•••。拖动一行可以排序，拖动蓝线可以决定固定显示几个。"));
        var rows = Group(L("All Actions", "全部动作"));
        rows.Children.Add(Live(() => (kind, open, Now.MaxPrimaryActions, OrderKey), Rows));
        var folder = Small(L("New Folder", "新建文件夹"), () => Set(s => s.ActionFolders = [.. s.ActionFolders, new() { Title = L("New Folder", "新建文件夹") }]), "Link", "folder-plus");
        Add(rows, Ui.Row(4, folder, Ui.Label(L("Takes one place on the bar and opens a menu of its actions", "文件夹在动作栏只占一个位置，点开展开内部动作"), 11, Theme.Muted)).Pad(8, 6, 16, 6));

        Children.Add(Live(() => kind, () =>
        {
            if (kind != PayloadKind.Text) return null; // the rest is about text
            var before = Children.Count;
            var more = Group(L("More", "附加显示"));
            SwitchRow(more, L("Show Word Count Badge", "在动作栏右侧显示字数统计徽标"), L("For several lines or 20 characters and more. The full count is always in •••.", "仅多行或 20 字以上的选区显示；••• 菜单首项始终可看完整字数"), null, s => s.ShowsWordCountBadge, (s, v) => s.ShowsWordCountBadge = v);
            Detection();
            // They were added to the page: move them into this part, so that they come and go together.
            var parts = Children.Cast<UIElement>().Skip(before).ToList();
            var all = new StackPanel();
            foreach (var part in parts) { Children.Remove(part); all.Children.Add(part); }
            return all;
        }));
    }

    private string OrderKey => string.Join("|", All.Select(a => a.Id + a.Title)) + "/" + string.Join("|", Now.DisabledActionIDs) + "/" + string.Join("|", Now.ActionFolders.Select(f => f.Id + ":" + string.Join(",", f.ActionIds)));

    // MARK: The list

    /// The name of a folder is typed in this list, so it must not build the list again.
    private List<ActionItem> All => [.. Bar.All(Now, App.Plugins.Usable).Where(a => a.Takes(kind)).Select(a => a.Category == ActionCategory.Folder ? a with { Title = "" } : a)];

    private StackPanel Rows()
    {
        var (list, rows) = (new StackPanel(), All);
        var line = BarOrder.Line(Now, rows);
        for (var i = 0; i < rows.Count; i++)
        {
            list.Children.Add(RowOf(rows, i));
            if (open == rows[i].Id) list.Children.Add(Ui.Box(rows[i].Id == BarOrder.AskAi ? AiEditor() : NoteEditor(), Theme.Elevated, 10, new(16, 12, 16, 12)).Pad(56, 0, 14, 12));
            if (i == line) list.Children.Add(FoldLine(rows));
            else if (i < rows.Count - 1) list.Children.Add(Ui.Line().Pad(16, 0, 0, 0));
        }
        if (line is null) list.Children.Add(FoldLine(rows));
        return list;
    }

    private Border RowOf(List<ActionItem> rows, int index)
    {
        var item = rows[index];
        var isOn = !Now.DisabledActionIDs.Contains(item.Id);
        var folder = Now.ActionFolders.FirstOrDefault(f => f.Id == item.Id);
        var name = folder?.Title ?? item.Title;

        var check = new CheckBox { IsChecked = isOn, MinWidth = 0, VerticalAlignment = VerticalAlignment.Center };
        AutomationProperties.SetName(check, L($"Show {name}", $"显示{name}"));
        check.Click += (_, _) => Set(s => BarOrder.Enable(s, item.Id, check.IsChecked == true));

        FrameworkElement title;
        if (folder is null) title = Ui.Label(item.Title, 13, isOn ? null : Theme.Muted, false, false);
        else title = FieldFor(L("Folder Name", "文件夹名称"), L("Folder Name", "文件夹名称"), s => s.ActionFolders.FirstOrDefault(f => f.Id == item.Id)?.Title ?? "", (s, v) => s.ActionFolders = [.. s.ActionFolders.Select(f => f.Id == item.Id ? f with { Title = v } : f)]).With(f => f.Width = 170);
        var inside = Now.ActionFolders.FirstOrDefault(f => f.ActionIds.Contains(item.Id));
        var about = Ui.Row(5, title,
            folder is not null ? Mark(L($"{folder.ActionIds.Count} actions", $"{folder.ActionIds.Count} 项"), Theme.Secondary) : KindOf(item.Category) is { } word ? Mark(word, item.Category == ActionCategory.ScriptPlugin ? Theme.Warning : Theme.Secondary) : null,
            inside is null ? null : Mark(L($"In “{inside.Title}”", $"在「{inside.Title}」里")), item.Id == BarOrder.AskAi ? Mark(L("Always Last", "固定最右")) : null);

        Button? edit = null, more = null;
        if (item.Id is BarOrder.AskAi or "builtin.save_to_note")
        {
            var now = Ui.Label("", 12, null, false, false).With(l => l.MaxWidth = 150);
            Always(() => now.Text = item.Id == BarOrder.AskAi ? DefaultAiName : Now.ActiveNote.DisplayName);
            edit = Ui.Button(Ui.Row(5, now, Ui.Icon(open == item.Id ? "chevron-up" : "chevron-down", 11, Theme.Secondary)), () => { open = open == item.Id ? null : item.Id; Refresh(); }, "Soft", item.Id == BarOrder.AskAi ? L("Default AI, services and prompts", "默认 AI、启用服务与提示词") : L("Default note app and which are on", "默认笔记应用与启用项"));
            (edit.MinHeight, edit.Padding) = (28, new(10, 0, 8, 0));
        }
        if (folder is not null || Now.ActionFolders.Count > 0)
            more = Ui.IconButton("more-horizontal", folder is not null ? L($"Folder {name}", $"文件夹 {name}") : L($"Move {name} to a folder", $"把{name}放入文件夹"), () => Parts.Drop(more!, MenuFor(item, folder, inside)));

        Button Move(string icon, string tip, int to) => Ui.IconButton(icon, tip, () => Reorder(rows, index, to), 13, 24).With(b => b.IsEnabled = to >= 0 && to < rows.Count);
        var grip = Ui.Icon("grip-vertical", 14, Theme.Muted).With(g => g.Cursor = Cursors.SizeAll);
        var row = Ui.Spread(6, Ui.Row(10, grip, check, Menu.Badge(item.Icon, 15).Ink(isOn ? null : Theme.Muted), about), edit, more,
            Ui.Row(0, Move("chevron-up", L($"Move {name} up", $"上移{name}"), index - 1), Move("chevron-down", L($"Move {name} down", $"下移{name}"), index + 1)));
        var box = new Border { Child = row, Padding = new(12, 6, 10, 6), MinHeight = 42, Background = System.Windows.Media.Brushes.Transparent, AllowDrop = true };
        AutomationProperties.SetAutomationId(box, "row." + item.Id);
        CanBeDragged(box, item.Id);
        TakesDrops(box, dragged =>
        {
            if (dragged == TheLine) Set(s => BarOrder.DropLine(s, rows, index));
            else if (rows.FindIndex(r => r.Id == dragged) is >= 0 and var from) Reorder(rows, from, index);
        });
        return box;
    }

    private void Reorder(List<ActionItem> rows, int from, int to) => Set(s => BarOrder.Move(s, App.Plugins.Usable, rows, from, to));

    private static string? KindOf(ActionCategory category) => category switch
    {
        ActionCategory.AiPrompt => L("AI Prompt", "AI 提示词"), ActionCategory.Plugin => L("Plugin", "插件"), ActionCategory.ScriptPlugin => L("Script Plugin", "脚本插件"), _ => null
    };

    private List<MenuEntry> MenuFor(ActionItem item, ActionFolder? folder, ActionFolder? inside) => folder is not null
        ? [new(L("Delete Folder, Keep Its Actions", "删除文件夹（保留内部动作）"), "trash", () => Set(s => s.ActionFolders = [.. s.ActionFolders.Where(f => f.Id != folder.Id)]))]
        : [.. Now.ActionFolders.Select(f => new MenuEntry(L($"Move to “{f.Title}”", $"放入「{f.Title}」"), "folder", () => Set(s => BarOrder.PutInto(s, item.Id, f == inside ? null : f.Id))) { IsChecked = f == inside })];

    /// Drag it onto a row, or press − and +.
    private Border FoldLine(List<ActionItem> rows)
    {
        var (count, ai) = (BarOrder.Fixed(Now), BarOrder.IsAiPinned(Now));
        FrameworkElement Stroke() => new Border { Height = 1.5, VerticalAlignment = VerticalAlignment.Center }.With(b => b.SetResourceReference(Border.BackgroundProperty, Theme.Accent));
        Button Step(string icon, string tip, int by) => Ui.IconButton(icon, tip, () => Set(s => s.MaxPrimaryActions = Math.Clamp(s.MaxPrimaryActions + by, BarOrder.Least, BarOrder.Most)), 14, 24, Theme.AccentText)
            .With(b => b.IsEnabled = Now.MaxPrimaryActions + by is >= BarOrder.Least and <= BarOrder.Most);
        var words = Ui.Label(L($"Above: {count} fixed + 1 that fits{(ai ? " + AI" : "")} · Below: in •••", $"以上 {count} 个固定 + 1 个智能推荐位{(ai ? " + AI" : "")} · 以下收进 •••"), 11, Theme.AccentText, true, false);
        var middle = Ui.Row(4, words, Step("circle-minus", L("Show one fewer action", "少显示一个按钮"), -1), Step("circle-plus", L("Show one more action", "多显示一个按钮"), 1)).Pad(10, 0, 10, 0);
        var grid = new Grid { ColumnDefinitions = { new(), new() { Width = GridLength.Auto }, new() } };
        foreach (var (part, column) in new[] { (Stroke(), 0), (middle, 1), (Stroke(), 2) }) { Grid.SetColumn(part, column); grid.Children.Add(part); }
        var box = new Border { Child = grid, Padding = new(16, 2, 16, 2), Background = System.Windows.Media.Brushes.Transparent, Cursor = Cursors.SizeNS, AllowDrop = true };
        AutomationProperties.SetAutomationId(box, "line");
        CanBeDragged(box, TheLine);
        TakesDrops(box, dragged => { if (dragged != TheLine && rows.FindIndex(r => r.Id == dragged) is >= 0 and var from && (BarOrder.Line(Now, rows) ?? rows.Count - 1) is var under) Reorder(rows, from, from > under ? Math.Min(under + 1, rows.Count - 1) : under); });
        return box;
    }

    // MARK: Dragging

    private static void CanBeDragged(FrameworkElement element, string id)
    {
        Point? start = null;
        element.PreviewMouseLeftButtonDown += (_, e) => start = IsForTyping(e.OriginalSource) ? null : e.GetPosition(element);
        element.PreviewMouseLeftButtonUp += (_, _) => start = null;
        element.PreviewMouseMove += (_, e) =>
        {
            if (start is not { } from || e.LeftButton != MouseButtonState.Pressed || (e.GetPosition(element) - from) is var way && Math.Abs(way.X) < SystemParameters.MinimumHorizontalDragDistance && Math.Abs(way.Y) < SystemParameters.MinimumVerticalDragDistance) return;
            start = null;
            Mouse.Capture(null); // a button under the pointer must not think that it was pressed
            element.Opacity = 0.45;
            try { DragDrop.DoDragDrop(element, new DataObject(Dragged, id), DragDropEffects.Move); }
            finally { element.Opacity = 1; }
        };
    }

    private static bool IsForTyping(object source)
    {
        for (var e = source as DependencyObject; e is not null and not Border { AllowDrop: true }; e = e is System.Windows.Media.Visual ? System.Windows.Media.VisualTreeHelper.GetParent(e) : null)
            if (e is TextBoxBase) return true;
        return false;
    }

    private static void TakesDrops(Border element, Action<string> take)
    {
        void Show(bool isOver) { if (isOver) element.SetResourceReference(Border.BackgroundProperty, Theme.AccentSoft); else element.Background = System.Windows.Media.Brushes.Transparent; }
        element.DragOver += (_, e) => { (e.Effects, e.Handled) = (e.Data.GetDataPresent(Dragged) ? DragDropEffects.Move : DragDropEffects.None, true); Show(e.Effects != DragDropEffects.None); };
        element.DragLeave += (_, _) => Show(false);
        element.Drop += (_, e) =>
        {
            Show(false);
            e.Handled = true;
            // After the drag has ended: this builds the list again, with the row that is being dragged.
            if (e.Data.GetData(Dragged) is string id) element.Dispatcher.BeginInvoke(() => take(id));
        };
    }

    // MARK: What is recognized

    private void Detection()
    {
        (string En, string Zh, string NoteEn, string NoteZh, Func<SmartDetectionPreferences, bool> Get, Func<SmartDetectionPreferences, bool, SmartDetectionPreferences> Set)[] common =
        [
            ("Links & Domains", "网页链接 / 裸域名", "Open in the browser", "一键在浏览器中打开", d => d.DetectUrls, (d, v) => d with { DetectUrls = v }),
            ("Email Addresses", "邮箱地址", "Write an email", "一键唤起邮件撰写", d => d.DetectEmails, (d, v) => d with { DetectEmails = v }),
            ("Phone Numbers", "电话号码", "Call with the phone app", "用手机连接等应用拨号", d => d.DetectPhones, (d, v) => d with { DetectPhones = v }),
            ("Files & Folders", "本地文件 / 目录路径", "Open in a terminal or coding agent, or show in File Explorer", "用终端、编程助手打开，或在文件资源管理器中定位", d => d.DetectLocalPaths, (d, v) => d with { DetectLocalPaths = v }),
            ("Colors (#HEX, RGB, HSL)", "颜色色值 (#HEX / RGB / HSL)", "Shows the color and converts it", "动作栏显色与格式转换", d => d.DetectColors, (d, v) => d with { DetectColors = v }),
            ("Calculations", "数学算式求值", "The result right on the bar", "直接在动作栏显示计算结果", d => d.DetectMath, (d, v) => d with { DetectMath = v }),
            ("Dates, Places & Units", "日期、地点与单位", "Calendar, maps, flights, parcels, conversion", "加日历、看地图、查航班快递、换算", d => d.DetectEntities, (d, v) => d with { DetectEntities = v })
        ],
        work =
        [
            ("Timestamps & ISO Dates", "时间戳 / ISO 日期", "As a time you can read", "换算成可读的本地时间", d => d.DetectTimestamps, (d, v) => d with { DetectTimestamps = v }),
            ("JSON", "JSON 格式化", "Laid out to read, or in place", "缩进美化或原地替换", d => d.DetectJson, (d, v) => d with { DetectJson = v }),
            ("JWT", "JWT 离线解析", "Header, payload and expiry, offline", "查看 Header / Payload 与过期时间", d => d.DetectJwt, (d, v) => d with { DetectJwt = v }),
            ("Base64 & URL Encoding", "Base64 / URL 编码", "Decoded offline", "一键离线解码还原", d => d.DetectEncodedText, (d, v) => d with { DetectEncodedText = v }),
            ("Cron Expressions", "Cron 定时表达式", "In plain words", "转换为自然语言执行周期", d => d.DetectCron, (d, v) => d with { DetectCron = v }),
            ("Code", "代码片段", "Offers Explain instead of Polish", "优先推荐「解释」而非润色", d => d.DetectCodeSnippets, (d, v) => d with { DetectCodeSnippets = v })
        ];
        var every = common.Concat(work).ToArray();
        var title = L("Recognize What Is Selected", "启用智能内容识别");
        var group = Group(L("Smart Content Detection", "智能内容识别"), L("Links, JSON, errors and more are recognized on this computer, at once. When nothing special is found, the place goes to what you often use.", "链接、JSON、报错等均在本机实时识别。没有特殊内容时，智能推荐位按你的使用习惯填充。"));
        var note = Ui.Label("", 12, Theme.Muted);
        Always(() => note.Text = !Now.SmartDetection.IsEnabled ? L("Off: the place goes to what you often use", "已关闭，智能推荐位按使用频率与排序填充")
            : L($"{every.Count(d => d.Get(Now.SmartDetection))} of {every.Length} kinds · AI: {TitleOf(Now.SmartDetection.AiRecognition)}", $"已开启 {every.Count(d => d.Get(Now.SmartDetection))} / {every.Length} 项 · AI 意图识别：{TitleOf(Now.SmartDetection.AiRecognition)}"));
        var details = Small("", () => { showsDetails = !showsDetails; Refresh(); }, "Link");
        Always(() => { details.Content = showsDetails ? L("Hide", "收起") : L("Customize", "逐项调整"); AutomationProperties.SetName(details, (string)details.Content); details.ShowIf(Now.SmartDetection.IsEnabled); });
        var master = SwitchFor(title, s => s.SmartDetection.IsEnabled, (s, v) => s.SmartDetection = s.SmartDetection with { IsEnabled = v });
        Add(group, Ui.Spread(12, Ui.Row(12, Ui.Icon("sparkles", 16, Theme.Secondary), Ui.Column(2, Ui.Label(title, 13), note)), details, master).Pad(16, 10, 14, 10));
        group.Children.Add(Live(() => showsDetails && Now.SmartDetection.IsEnabled, () =>
        {
            if (!showsDetails || !Now.SmartDetection.IsEnabled) return null;
            var list = new StackPanel();
            list.Children.Add(Ui.Line().Pad(16, 0, 0, 0));
            var about = Ui.Label("", 12, Theme.Muted);
            Always(() => about.Text = Now.SmartDetection.AiRecognition == AiRecognition.Off ? L("Only the rules on this computer and your habits", "仅使用本地内容识别与使用习惯")
                : L("Sends what you select to your default AI API every time. What looks like a password or key is not sent.", "每次划词将选中内容发给默认 AI 服务判断推荐动作（疑似密钥自动跳过）"));
            list.Children.Add(Ui.Spread(12, Ui.Column(2, Ui.Label(L("Ask an AI What Fits", "AI 意图识别"), 13), about),
                ChoiceFor(L("Ask an AI What Fits", "AI 意图识别"), Enum.GetValues<AiRecognition>().Select(a => (a, TitleOf(a))), s => s.SmartDetection.AiRecognition, (s, a) => s.SmartDetection = s.SmartDetection with { AiRecognition = a }, 170)).Pad(16, 10, 14, 10));
            foreach (var (name, kinds) in new[] { (L("Common Content", "常用内容类型"), common), (L("For Developers", "开发者与效率工具"), work) })
            {
                list.Children.Add(Caption(name).Pad(16, 8, 0, 4));
                var grid = new UniformGrid { Columns = 2, Margin = new(12, 0, 12, 8) };
                foreach (var one in kinds)
                {
                    var box = new CheckBox { Content = Ui.Column(1, Ui.Label(L(one.En, one.Zh), 12), Ui.Label(L(one.NoteEn, one.NoteZh), 11, Theme.Muted)), Margin = new(4, 3, 4, 3), VerticalContentAlignment = VerticalAlignment.Center };
                    AutomationProperties.SetName(box, L(one.En, one.Zh));
                    box.Click += (_, _) => Set(s => s.SmartDetection = one.Set(s.SmartDetection, box.IsChecked == true));
                    Always(() => box.IsChecked = one.Get(Now.SmartDetection));
                    grid.Children.Add(box);
                }
                list.Children.Add(grid);
            }
            return list;
        }));
    }

    private static string TitleOf(AiRecognition kind) => kind == AiRecognition.Off ? L("Off", "关闭") : L("Default AI API", "默认 AI API");
}
