using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Imaging;

namespace PopAllInOne.App;

/// The settings: pages on the left, the page on the right, and a search over all of them.
internal sealed class SettingsWindow : FramedWindow
{
    private sealed record Found(string Title, string Keywords, SettingsPage Page, ServicePage? Service = null);

    private readonly Coordinator app;
    private readonly Border sidebar = new(), top = new(), footer = new();
    private readonly ScrollViewer scroll;
    private readonly StackPanel list = new() { Margin = new(8, 0, 8, 0) };
    private readonly Field search;
    private readonly Dictionary<SettingsPage, Button> tabs = [];
    private AppLanguage language;

    public SettingsPage Page { get; private set; }
    public SettingsView? View { get; private set; }

    public SettingsWindow(Coordinator app)
    {
        this.app = app;
        (Title, Width, Height, MinWidth, MinHeight) = (L("PopAllInOne Settings", "PopAllInOne 设置"), 940, 680, 840, 560);
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        Icon = Picture;
        search = new(L("Search Settings (Ctrl+F)", "搜索设置（Ctrl+F）"), "", _ => ShowList()) { Margin = new(10, 0, 10, 10) };
        search.Box.PreviewKeyDown += (_, e) =>
        {
            if (e.Key == Key.Enter && Matches().FirstOrDefault() is { } first) { e.Handled = true; Open(first); }
            if (e.Key == Key.Escape && search.Text.Length > 0) { e.Handled = true; search.Text = ""; }
        };
        scroll = Ui.Scroll(new Border());
        scroll.SetResourceReference(BackgroundProperty, Theme.Window);
        sidebar.SetResourceReference(Border.BackgroundProperty, Theme.Sidebar);
        sidebar.Width = 212;
        DockPanel.SetDock(footer, Dock.Bottom);
        var name = Ui.Row(9, new Image { Source = Picture, Width = 24, Height = 24 }, new Wordmark(16)).Pad(18, 16, 10, 14);
        DockPanel.SetDock(name, Dock.Top);
        DockPanel.SetDock(search, Dock.Top);
        sidebar.Child = new DockPanel { Children = { name, search, footer, Ui.Scroll(list) } };
        DockPanel.SetDock(sidebar, Dock.Left);
        DockPanel.SetDock(top, Dock.Top);
        Content = new DockPanel { Children = { sidebar, top, scroll } };
        Localize();
        ShowList();
        app.Store.Changed += OnChanged;
        app.Plugins.Changed += OnChanged;
        Closed += (_, _) => { app.Store.Changed -= OnChanged; app.Plugins.Changed -= OnChanged; (View as IDisposable)?.Dispose(); };
        // Something may have changed elsewhere: a start entry in Task Manager, an app that was installed.
        Activated += (_, _) => View?.Refresh();
        PreviewKeyDown += (_, e) => { if (e.Key == Key.F && Keyboard.Modifiers == ModifierKeys.Control) { e.Handled = true; search.Box.Focus(); search.Box.SelectAll(); } };
    }

    /// The icon of the app.
    public static ImageSource Picture { get; } = Load();
    private static BitmapFrame Load()
    {
        var all = new IconBitmapDecoder(new Uri("pack://application:,,,/PopAllInOne;component/Assets/App.ico"), BitmapCreateOptions.None, BitmapCacheOption.OnLoad);
        return all.Frames.MaxBy(f => f.PixelWidth)!;
    }

    private void Localize()
    {
        language = Loc.Current;
        Title = L("PopAllInOne Settings", "PopAllInOne 设置");
        search.Hint = L("Search Settings (Ctrl+F)", "搜索设置（Ctrl+F）");
        footer.Child = Quiet("power", L("Quit PopAllInOne", "退出 PopAllInOne"), () => Application.Current.Shutdown()).Pad(8, 6, 8, 10);
    }

    private void OnChanged() => Dispatcher.BeginInvoke(() =>
    {
        if (language != Loc.Current)
        {
            // Every word is another one now.
            Localize();
            var at = scroll.VerticalOffset;
            ShowList();
            Show(Page, (View as ServicesPage)?.Page);
            scroll.ScrollToVerticalOffset(at);
        }
        else View?.Refresh();
    });

    // MARK: Pages

    public void Show(SettingsPage page, ServicePage? service = null, string? plugin = null)
    {
        if (View is IDisposable old) old.Dispose();
        Page = page;
        View = page switch
        {
            SettingsPage.Selection => new SelectionPage(app),
            SettingsPage.Brush => new BrushPage(app, this),
            SettingsPage.About => new AboutPage(app),
            SettingsPage.Agents => new AgentsPage(app),
            SettingsPage.Plugins => new PluginsPage(app, plugin),
            SettingsPage.Services => new ServicesPage(app, this, service ?? ServicePage.Ai),
            SettingsPage.Shortcuts => new ShortcutsPage(app),
            SettingsPage.History => new HistoryPage(app),
            SettingsPage.Actions => new ActionsPage(app),
            _ => new GeneralPage(app)
        };
        top.Child = View.Top;
        scroll.Content = View;
        scroll.ScrollToTop();
        foreach (var (key, button) in tabs) Mark(button, key == page);
    }

    private static void Mark(Button button, bool isOn)
    {
        if (isOn) button.SetResourceReference(BackgroundProperty, Theme.AccentSoft); else button.ClearValue(BackgroundProperty);
        AutomationProperties.SetItemStatus(button, isOn ? L("Selected", "已选中") : "");
    }

    private static Button Quiet(string icon, string title, Action run)
    {
        var button = Ui.Button(Ui.Row(9, Ui.Icon(icon, 15, Theme.Secondary), Ui.Label(title, 13, null, false, false)), run, "Quiet", title);
        (button.HorizontalContentAlignment, button.Padding, button.MinHeight) = (HorizontalAlignment.Left, new(10, 0, 10, 0), 32);
        Ui.SetCorner(button, new(7));
        return button;
    }

    private static IReadOnlyList<IReadOnlyList<(SettingsPage Page, string Title, string Icon)>> Sections =>
    [
        [(SettingsPage.General, L("General", "通用"), "settings")],
        [
            (SettingsPage.Selection, L("Selection", "划词"), "mouse-pointer-click"), (SettingsPage.Brush, L("Screen Brush", "屏幕画笔"), "pen-tool"),
            (SettingsPage.Actions, L("Action Bar", "动作栏"), "sliders"), (SettingsPage.Shortcuts, L("Shortcuts", "快捷键"), "keyboard")
        ],
        [
            (SettingsPage.Services, L("AI & Services", "AI 与服务"), "sparkles"), (SettingsPage.History, L("History", "历史记录"), "history"),
            (SettingsPage.Plugins, L("Plugins", "插件"), "puzzle"), (SettingsPage.Agents, L("AI Agents", "AI 助手接入"), "bot")
        ],
        [(SettingsPage.About, L("About", "关于"), "info")]
    ];

    private void ShowList()
    {
        list.Children.Clear();
        tabs.Clear();
        if (search.Text.Trim().Length > 0)
        {
            var found = Matches();
            if (found.Count == 0) list.Children.Add(Ui.Label(L("No matching settings", "没有匹配的设置"), 12, Theme.Muted).Pad(10, 4, 10, 0));
            var titles = Sections.SelectMany(s => s).ToDictionary(p => p.Page, p => p.Title);
            foreach (var one in found)
            {
                var button = Ui.Button(Ui.Column(1, Ui.Label(one.Title, 13), Ui.Label(titles[one.Page], 11, Theme.Muted)), () => Open(one), "Quiet", one.Title);
                (button.HorizontalContentAlignment, button.Padding) = (HorizontalAlignment.Left, new(10, 5, 10, 5));
                Ui.SetCorner(button, new(7));
                list.Children.Add(button);
            }
            return;
        }
        foreach (var section in Sections)
        {
            if (list.Children.Count > 0) list.Children.Add(Ui.Line().Pad(10, 7, 10, 7));
            foreach (var (page, title, icon) in section)
            {
                tabs[page] = Quiet(icon, title, () => Show(page));
                Mark(tabs[page], page == Page && View is not null);
                list.Children.Add(tabs[page].With(b => b.Margin = new(0, 1, 0, 1)));
            }
        }
    }

    private void Open(Found one)
    {
        search.Text = "";
        Show(one.Page, one.Service);
    }

    // MARK: Search

    private List<Found> Matches()
    {
        var query = search.Text.Trim();
        return query.Length == 0 ? [] : [.. Index.Where(i => ActionSearch.Matches(i.Title, query) || i.Keywords.Contains(query, StringComparison.CurrentCultureIgnoreCase))];
    }

    /// Everything somebody may look for, with the words they may use for it.
    private static IReadOnlyList<Found> Index =>
    [
        new(L("Launch at Login", "登录时自动启动"), "开机 自启 login startup", SettingsPage.General),
        new(L("Language", "界面语言"), "language english chinese 中文 英文 语言 i18n locale", SettingsPage.General),
        new(L("Theme", "主题"), "主题 外观 浅色 深色 跟随系统 theme appearance light dark system", SettingsPage.General),
        new(L("Configuration & Plugin Backup", "配置与插件备份"), "backup json export import 迁移 导入 导出", SettingsPage.General),
        new(L("Show Action Bar on Text Selection", "划选文字自动弹出动作栏"), "划词 动作栏 popup selection action bar", SettingsPage.Selection),
        new(L("Press Ctrl+C Twice to Show the Action Bar", "连按两次 Ctrl+C 弹出动作栏"), "copy double ctrl+c 划词 动作栏", SettingsPage.Selection),
        new(L("Hold a Key to Suppress the Popup", "按住修饰键暂停弹出"), "suppress modifier hold 抑制 修饰键 alt", SettingsPage.Selection),
        new(L("Per-App Rules", "按应用规则"), "黑名单 禁用 静音 app rules mute", SettingsPage.Selection),
        new(L("Read Selection via Simulated Copy", "兼容取词（模拟复制）"), "ctrl+c simulated copy fallback 模拟复制 兜底 划词", SettingsPage.Selection),
        new(L("Keep Replaced Text on Clipboard", "替换原文后保留剪贴板"), "paste clipboard replace 写回 剪贴板", SettingsPage.Selection),
        new(L("Auto-Copy Text After OCR", "涂抹取字后自动复制"), "画笔 涂抹 剪贴板 copy ocr brush", SettingsPage.Brush),
        new(L("Default OCR Engine", "默认 OCR 识别引擎"), "画笔 文字识别 ocr engine", SettingsPage.Brush),
        new(L("Screenshot Card Position", "截图卡片停靠位置"), "圈选 画圈 浮窗 screenshot image card anchor", SettingsPage.Brush),
        new(L("Action Order & Fold Line", "动作排序与折叠线"), "按钮数 排序 动作栏 order fold action bar", SettingsPage.Actions),
        new(L("Action Folders", "动作文件夹"), "folder group 分组 文件夹", SettingsPage.Actions),
        new(L("Word Count Badge", "字数统计徽标"), "word count badge 字数 词数", SettingsPage.Actions),
        new(L("Smart Content Detection", "智能内容识别"), "链接 JSON JWT 时间戳 语义识别 日期 日历 地址 地图 航班 快递 单位 换算 smart detection date address flight parcel unit", SettingsPage.Actions),
        new(L("Global Shortcuts", "全局快捷键"), "hotkey shortcut 唤醒画笔 键盘唤起 历史", SettingsPage.Shortcuts),
        new(L("OCR Providers", "OCR 服务配置"), "文字识别 百度 tesseract 多模态 ocr", SettingsPage.Services, ServicePage.Ocr),
        new(L("Translation Engines", "翻译引擎"), "DeepL Google translate AI 翻译 互译 对比 多个结果 compare several results", SettingsPage.Services, ServicePage.Translation),
        new(L("Translation Languages", "翻译语言"), "first second target language 第一语言 第二语言 目标语言 互译 方向", SettingsPage.Services, ServicePage.Translation),
        new(L("Search Engines", "搜索引擎"), "search google bing perplexity github youtube reddit x twitter 小红书 bilibili 百度 维基 学术 firecrawl tavily exa brave serper API", SettingsPage.Services, ServicePage.Search),
        new(L("AI Connections", "AI 连接"), "API Key CLI Claude Codex OpenAI Gemini DeepSeek Ollama 模型 Prompt 提示词 桌面 App", SettingsPage.Services, ServicePage.Ai),
        new(L("Text-to-Speech", "朗读语音"), "TTS speech voice 发音 音色 语速 试听 OpenAI", SettingsPage.Services, ServicePage.Speech),
        new(L("Notes Integration", "笔记同步"), "Obsidian Notion Logseq Markdown 收藏 剪藏", SettingsPage.Services, ServicePage.Notes),
        new(L("History & Retention", "历史记录与保留时长"), "history retention 历史记录 清除 任务栏 最近记录", SettingsPage.History),
        new(L("History Encryption", "历史记录加密"), "history encrypt 加密 AES 隐私 安全 截图加密", SettingsPage.History),
        new(L("Plugins", "插件"), "plugin workshop 插件工坊 PopClip 扩展 paio 安装 导入 导出 开发文档 发布 权限 脚本", SettingsPage.Plugins),
        new(L("Allow Local AI Agents to Connect", "允许本机 AI 助手接入"), "agent MCP 外部 AI 接口 权限 隐私 数据 popagent 命令行 开放", SettingsPage.Agents),
        new(L("Connect AI Coding Agents", "一键接入 AI 编程助手"), "agent skill MCP Claude Code Codex Grok Gemini Cursor", SettingsPage.Agents),
        new(L("Add Instructions to AGENTS.md", "把用法写入项目 AGENTS.md"), "agent CLAUDE.md 规则 rules 项目", SettingsPage.Agents),
        new(L("Updates", "软件更新"), "升级 新版本 检查更新 更新日志 update version changelog", SettingsPage.About),
        new(L("Selection Diagnostics", "取词诊断"), "耗时 捕获诊断 diagnostics latency debug 调试", SettingsPage.About),
        new(L("Welcome Guide", "新手引导"), "onboarding guide tutorial help 教程 引导 帮助 入门", SettingsPage.About),
        new(L("About PopAllInOne", "关于 PopAllInOne"), "版本 官网 源代码 反馈 许可证 about version website github source feedback issue bug license", SettingsPage.About)
    ];
}
