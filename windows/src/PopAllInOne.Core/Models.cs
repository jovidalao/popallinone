using System.Drawing;
using System.Text.Json.Serialization;

namespace PopAllInOne;

// MARK: Appearance and behavior

[JsonConverter(typeof(LenientEnumConverter<AppearancePreset>))]
public enum AppearancePreset { System, Light, Dark }

[JsonConverter(typeof(LenientEnumConverter<ImageCardAnchor>))]
public enum ImageCardAnchor
{
    [JsonStringEnumMemberName("top_center")] TopCenter,
    [JsonStringEnumMemberName("bottom_left")] BottomLeft,
    [JsonStringEnumMemberName("bottom_right")] BottomRight,
    [JsonStringEnumMemberName("follow_selection")] FollowSelection
}

/// Held while selecting, this key keeps the bar away. The names are those of the Mac app: option is Alt, command is the Windows key.
[JsonConverter(typeof(LenientEnumConverter<SuppressModifier>))]
public enum SuppressModifier { None, Option, Command, Control }

public enum BrushMode { Smart, Screenshot, Text }

[JsonConverter(typeof(LenientEnumConverter<PayloadKind>))]
public enum PayloadKind { Text, Image }

[Flags]
public enum KeyModifiers { None = 0, Alt = 1, Control = 2, Shift = 4, Win = 8 }

/// A global shortcut. `Key` is a Windows virtual key code, and the modifiers have the values of RegisterHotKey.
public sealed record HotKey(int Key, KeyModifiers Modifiers)
{
    /// Ctrl or Ctrl+Shift alone would take a key away from every app.
    [JsonIgnore]
    public string? Problem => (Modifiers & (KeyModifiers.Alt | KeyModifiers.Win)) != 0 ? null
        : (Modifiers & KeyModifiers.Control) != 0
            ? L("Ctrl or Ctrl+Shift alone conflicts with standard app shortcuts; add Alt or Win", "单独 Ctrl / Ctrl+Shift 会占用其他应用的常用快捷键，请搭配 Alt 或 Win")
            : L("Include at least one of Alt, Ctrl or Win", "需包含 Alt / Ctrl / Win 中至少一个修饰键");

    public override string ToString()
    {
        var parts = new List<string>();
        if (Modifiers.HasFlag(KeyModifiers.Win)) parts.Add("Win");
        if (Modifiers.HasFlag(KeyModifiers.Control)) parts.Add("Ctrl");
        if (Modifiers.HasFlag(KeyModifiers.Alt)) parts.Add("Alt");
        if (Modifiers.HasFlag(KeyModifiers.Shift)) parts.Add("Shift");
        parts.Add(KeyName(Key));
        return string.Join("+", parts);
    }

    public static string KeyName(int key) => key switch
    {
        >= 'A' and <= 'Z' or >= '0' and <= '9' => ((char)key).ToString(),
        >= 0x70 and <= 0x87 => $"F{key - 0x6F}",
        >= 0x60 and <= 0x69 => $"Num {key - 0x60}",
        0x20 => "Space", 0x0D => "Enter", 0x09 => "Tab", 0x08 => "Backspace", 0x2E => "Del", 0x2D => "Ins",
        0x25 => "←", 0x26 => "↑", 0x27 => "→", 0x28 => "↓", 0x24 => "Home", 0x23 => "End", 0x21 => "PgUp", 0x22 => "PgDn",
        0xC0 => "`", 0xBD => "-", 0xBB => "=", 0xDB => "[", 0xDD => "]", 0xDC => "\\", 0xBA => ";", 0xDE => "'", 0xBC => ",", 0xBE => ".", 0xBF => "/",
        _ => $"Key({key})"
    };
}

/// Everything a global shortcut can do. The names are kept in the settings file: never change one.
[JsonConverter(typeof(LenientEnumConverter<ShortcutAction>))]
public enum ShortcutAction
{
    [JsonStringEnumMemberName("smart_brush")] SmartBrush,
    [JsonStringEnumMemberName("keyboard_summon")] KeyboardSummon,
    [JsonStringEnumMemberName("show_history")] ShowHistory,
    [JsonStringEnumMemberName("reopen_last_capture")] ReopenLastCapture,
    [JsonStringEnumMemberName("force_screenshot")] ForceScreenshot,
    [JsonStringEnumMemberName("force_ocr")] ForceOcr,
    [JsonStringEnumMemberName("toggle_selection_popup")] ToggleSelectionPopup,
    [JsonStringEnumMemberName("open_settings")] OpenSettings,
    [JsonStringEnumMemberName("repeat_last_ocr")] RepeatLastOcr,
    [JsonStringEnumMemberName("translate")] Translate,
    [JsonStringEnumMemberName("translate_replace")] TranslateReplace,
    [JsonStringEnumMemberName("ask_question")] AskQuestion,
    [JsonStringEnumMemberName("proofread_replace")] ProofreadReplace
}

[JsonConverter(typeof(LenientEnumConverter<HistoryRetention>))]
public enum HistoryRetention
{
    [JsonStringEnumMemberName("session")] Session,
    [JsonStringEnumMemberName("1h")] OneHour,
    [JsonStringEnumMemberName("1d")] OneDay,
    [JsonStringEnumMemberName("7d")] OneWeek,
    [JsonStringEnumMemberName("30d")] OneMonth,
    [JsonStringEnumMemberName("forever")] Forever
}

public static class ModelTexts
{
    public static string Title(this AppearancePreset value) => value switch
    {
        AppearancePreset.Light => L("Light", "浅色"),
        AppearancePreset.Dark => L("Dark", "深色"),
        _ => L("System", "跟随系统")
    };

    public static string Title(this ImageCardAnchor value) => value switch
    {
        ImageCardAnchor.BottomLeft => L("Bottom Left", "屏幕左下角"),
        ImageCardAnchor.BottomRight => L("Bottom Right", "屏幕右下角"),
        ImageCardAnchor.FollowSelection => L("Near Selection", "跟随框选位置"),
        _ => L("Top Center (Default)", "屏幕顶部居中（默认）")
    };

    public static string Title(this SuppressModifier value) => value switch
    {
        SuppressModifier.Option => L("Hold Alt", "按住 Alt"),
        SuppressModifier.Command => L("Hold Win", "按住 Win"),
        SuppressModifier.Control => L("Hold Ctrl", "按住 Ctrl"),
        _ => L("Disabled", "不启用")
    };

    public static bool IsPressed(this SuppressModifier value, KeyModifiers held) => value switch
    {
        SuppressModifier.Option => held.HasFlag(KeyModifiers.Alt),
        SuppressModifier.Command => held.HasFlag(KeyModifiers.Win),
        SuppressModifier.Control => held.HasFlag(KeyModifiers.Control),
        _ => false
    };

    public static string Title(this ShortcutAction value) => value switch
    {
        ShortcutAction.SmartBrush => L("Screen Brush", "屏幕画笔"),
        ShortcutAction.KeyboardSummon => L("Show Action Bar", "唤起动作栏"),
        ShortcutAction.ShowHistory => L("Toggle History", "打开历史记录"),
        ShortcutAction.ReopenLastCapture => L("Reopen Last Capture", "重新打开上一条结果"),
        ShortcutAction.ForceScreenshot => L("Screen Brush: Screenshot Only", "屏幕画笔：仅截图"),
        ShortcutAction.ForceOcr => L("Screen Brush: Extract Text Only", "屏幕画笔：仅提取文字"),
        ShortcutAction.ToggleSelectionPopup => L("Pause / Resume Auto-Popup", "暂停 / 恢复自动弹出"),
        ShortcutAction.OpenSettings => L("Open Settings", "打开设置"),
        ShortcutAction.RepeatLastOcr => L("Re-extract Last Region", "重新识别上一区域"),
        ShortcutAction.Translate => L("Translate", "翻译"),
        ShortcutAction.TranslateReplace => L("Translate and Replace", "翻译并替换"),
        ShortcutAction.AskQuestion => L("Ask AI a Question", "向 AI 提问"),
        _ => L("Proofread and Replace", "纠错并替换")
    };

    public static string Subtitle(this ShortcutAction value) => value switch
    {
        ShortcutAction.SmartBrush => L("Press once to activate; highlight text to extract it or circle an area to capture. Press again or Esc to cancel.", "按一下唤醒画笔，涂抹提取文字或画圈截图；再按一次或按 Esc 取消"),
        ShortcutAction.KeyboardSummon => L("Show the Action Bar for the current selection; navigate with 1–9 and arrow keys.", "选中文字后唤起动作栏，可用数字键 1–9 与方向键操作"),
        ShortcutAction.ShowHistory => L("Show or hide the History panel on the active display.", "在当前屏幕打开或关闭历史记录面板"),
        ShortcutAction.ReopenLastCapture => L("Bring back the most recently closed OCR result or screenshot card.", "找回刚刚关闭的提取文字窗口或截图卡片"),
        ShortcutAction.ForceScreenshot => L("Treat every stroke as a region screenshot.", "跳过笔画判断，落笔直接截取矩形图片"),
        ShortcutAction.ForceOcr => L("Treat every stroke as text extraction (OCR).", "跳过笔画判断，落笔直接提取文字"),
        ShortcutAction.ToggleSelectionPopup => L("Temporarily pause or resume showing the Action Bar on mouse selection.", "临时暂停鼠标选中文字时自动弹出动作栏，再按一次恢复"),
        ShortcutAction.OpenSettings => L("Open PopAllInOne Settings from any app.", "从任意应用直接打开设置窗口"),
        ShortcutAction.RepeatLastOcr => L("Re-run OCR on the last highlighted screen region; resets if displays or active app change.", "对上次涂抹的位置重新截屏提取文字；显示器或前台应用切换后需重新涂抹"),
        ShortcutAction.Translate => L("Translate the selected text; with nothing selected, open an empty window to type in.", "翻译选中的文字；没有选中文字时，打开空白翻译窗供你输入"),
        ShortcutAction.AskQuestion => L("Type a question about the selected text and send both to your AI app.", "针对选中的文字输入问题，连同文字一起发给 AI"),
        ShortcutAction.ProofreadReplace => L("Fix typos, grammar, and punctuation in the text you are writing, without opening a window.", "直接改正输入框里选中文字的错别字、语法和标点，不弹窗口"),
        _ => L("Write in your language: the selected text is replaced by its translation, without opening a window.", "先用母语写，再把选中的文字直接换成译文，不弹窗口")
    };

    public static string Icon(this ShortcutAction value) => value switch
    {
        ShortcutAction.SmartBrush => "pen-tool",
        ShortcutAction.KeyboardSummon => "keyboard",
        ShortcutAction.ShowHistory => "history",
        ShortcutAction.ReopenLastCapture => "undo-2",
        ShortcutAction.ForceScreenshot => "camera",
        ShortcutAction.ForceOcr => "scan-text",
        ShortcutAction.ToggleSelectionPopup => "mouse-pointer-click",
        ShortcutAction.OpenSettings => "settings",
        ShortcutAction.RepeatLastOcr => "rotate-cw",
        ShortcutAction.Translate => "languages",
        ShortcutAction.TranslateReplace => "arrow-left-right",
        ShortcutAction.AskQuestion => "message-circle-question",
        _ => "badge-verified"
    };

    /// Null: not set until the user chooses one. Alt+S alone is Send in Outlook and WeChat, and Alt+H opens a menu, so Shift is part of all three.
    public static HotKey? DefaultShortcut(this ShortcutAction value) => value switch
    {
        ShortcutAction.SmartBrush => new('S', KeyModifiers.Alt | KeyModifiers.Shift),
        ShortcutAction.KeyboardSummon => new('P', KeyModifiers.Alt | KeyModifiers.Shift),
        ShortcutAction.ShowHistory => new('H', KeyModifiers.Alt | KeyModifiers.Shift),
        _ => null
    };

    public static BrushMode? Brush(this ShortcutAction value) => value switch
    {
        ShortcutAction.SmartBrush => BrushMode.Smart,
        ShortcutAction.ForceScreenshot => BrushMode.Screenshot,
        ShortcutAction.ForceOcr => BrushMode.Text,
        _ => null
    };

    public static string Title(this HistoryRetention value) => value switch
    {
        HistoryRetention.OneHour => L("1 Hour", "1 小时"),
        HistoryRetention.OneDay => L("24 Hours", "24 小时"),
        HistoryRetention.OneWeek => L("7 Days", "7 天"),
        HistoryRetention.OneMonth => L("30 Days", "30 天"),
        HistoryRetention.Forever => L("Forever", "永久保留"),
        _ => L("Current Session Only", "仅本次运行")
    };

    /// Null: no end.
    public static TimeSpan? MaxAge(this HistoryRetention value) => value switch
    {
        HistoryRetention.OneHour => TimeSpan.FromHours(1),
        HistoryRetention.OneDay => TimeSpan.FromDays(1),
        HistoryRetention.OneWeek => TimeSpan.FromDays(7),
        HistoryRetention.OneMonth => TimeSpan.FromDays(30),
        _ => null
    };

    public static bool IsKeptOnDisk(this HistoryRetention value) => value != HistoryRetention.Session;
}

// MARK: Rules for apps and websites

/// `BundleIdentifier` is the name the Mac app gave the field. Here it holds the program's file name in lowercase, such as `chrome.exe`, or `website:<host>`.
public sealed record AppRule
{
    public required string BundleIdentifier { get; init; }
    public required string AppName { get; init; }
    public bool DisableSelectionPopup { get; init; }
    public bool DisableSimulatedCopy { get; init; }
    /// No popup by itself, but the shortcut still works with the normal copy rules. A comfort setting, not a safety one.
    public bool ShortcutOnly { get; init; }

    [JsonIgnore] public bool IsInert => !DisableSelectionPopup && !DisableSimulatedCopy && !ShortcutOnly;

    private const string WebsitePrefix = "website:";
    public static AppRule Website(string host) => new() { BundleIdentifier = WebsitePrefix + NormalizedHost(host), AppName = NormalizedHost(host), ShortcutOnly = true };
    [JsonIgnore] public string? WebsiteHost => BundleIdentifier.StartsWith(WebsitePrefix) ? BundleIdentifier[WebsitePrefix.Length..] : null;

    public static string NormalizedHost(string host)
    {
        host = host.ToLowerInvariant();
        return host.StartsWith("www.") ? host[4..] : host;
    }

    /// `github.com` also covers `gist.github.com`.
    public bool Covers(string host)
    {
        host = NormalizedHost(host);
        return WebsiteHost is { } rule && (host == rule || host.EndsWith("." + rule));
    }

    /// Never a popup and never a simulated Ctrl+C, whatever the user's rules say.
    public static readonly IReadOnlySet<string> PasswordManagers = new HashSet<string>
    {
        "1password.exe", "bitwarden.exe", "keepass.exe", "keepassxc.exe", "dashlane.exe", "enpass.exe", "lastpass.exe",
        "nordpass.exe", "roboform.exe", "protonpass.exe", "proton pass.exe", "keeperpasswordmanager.exe", "credentialuibroker.exe"
    };

    /// Ctrl+C interrupts a program there, so it is never simulated.
    public static readonly IReadOnlySet<string> Terminals = new HashSet<string>
    {
        "windowsterminal.exe", "wt.exe", "cmd.exe", "powershell.exe", "pwsh.exe", "conhost.exe", "openconsole.exe", "wsl.exe", "bash.exe",
        "mintty.exe", "alacritty.exe", "wezterm-gui.exe", "kitty.exe", "ghostty.exe", "putty.exe", "kitty_portable.exe", "tabby.exe", "hyper.exe",
        "warp.exe", "rio.exe", "conemu64.exe", "conemu.exe", "cmder.exe", "mobaxterm.exe", "xshell.exe", "securecrt.exe", "termius.exe", "finalshell.exe"
    };

    /// The keys go to another computer, where Ctrl+C can mean anything.
    public static readonly IReadOnlySet<string> RemoteDesktops = new HashSet<string>
    {
        "mstsc.exe", "msrdc.exe", "windowsapp.exe", "vmware.exe", "vmplayer.exe", "vmware-view.exe", "virtualboxvm.exe", "vmconnect.exe", "teamviewer.exe",
        "anydesk.exe", "parsecd.exe", "moonlight.exe", "vncviewer.exe", "rustdesk.exe", "todesk.exe", "sunloginclient.exe", "wfica32.exe", "cdviewer.exe",
        "remotedesktopmanager.exe", "splashtop.exe", "nomachine.exe", "nxplayer.bin.exe"
    };
}

// MARK: What was captured

/// Where a selection came from. Text is written back only after all of this has been checked again.
public sealed class SelectionOrigin
{
    public required int ProcessId { get; init; }
    public required nint Window { get; init; }
    /// The UI Automation element that had the focus. Null for a selection that was read through the clipboard.
    public object? Element { get; init; }
    public required string OriginalText { get; init; }

    /// `text` with the spaces and line breaks that the user had selected around the original.
    public string KeepingOuterBlanks(string text)
    {
        var core = OriginalText.Trim();
        if (core.Length == 0) return text;
        var start = OriginalText.IndexOf(core, StringComparison.Ordinal);
        return OriginalText[..start] + text.Trim() + OriginalText[(start + core.Length)..];
    }
}

[JsonConverter(typeof(LenientEnumConverter<CaptureSource>))]
public enum CaptureSource
{
    MouseSelection,
    KeyboardSelection,
    [JsonStringEnumMemberName("brushOCR")] BrushOcr,
    BrushLasso,
    HistoryReplay
}

/// Text or a picture, and where it was. Rectangles are in physical pixels of the virtual screen, from the top left.
public sealed class Capture
{
    private readonly string? text;

    public Guid Id { get; init; } = Guid.NewGuid();
    public DateTimeOffset Timestamp { get; init; } = DateTimeOffset.Now;
    public CaptureSource Source { get; init; }
    /// U+FFFC stands for a picture inside rich text and means nothing to any action. The origin keeps the raw text.
    public string? Text { get => text; init => text = value?.Replace("\uFFFC", ""); }
    public string? ImagePath { get; init; }
    public Size? ImageSize { get; init; }
    /// The region around text read with the brush, so that it can become a screenshot without another capture.
    public string? FallbackImagePath { get; init; }
    public Size? FallbackImageSize { get; init; }
    public string? QrCode { get; init; }
    public bool IsEditable { get; init; }
    public SelectionOrigin? Origin { get; init; }
    public string? AppId { get; init; }
    public string? AppName { get; init; }
    public RectangleF Anchor { get; init; }
    public RectangleF Screen { get; init; }

    public Capture With(string? text = null, string? imagePath = null, Size? imageSize = null, CaptureSource? source = null, bool dropImage = false) => new()
    {
        Id = Id, Timestamp = Timestamp, Source = source ?? Source, Text = text ?? Text, QrCode = QrCode, IsEditable = IsEditable, Origin = Origin,
        ImagePath = dropImage ? null : imagePath ?? ImagePath, ImageSize = dropImage ? null : imageSize ?? ImageSize,
        FallbackImagePath = FallbackImagePath, FallbackImageSize = FallbackImageSize, AppId = AppId, AppName = AppName, Anchor = Anchor, Screen = Screen
    };

    public PayloadKind Kind => ImagePath is not null && (Source == CaptureSource.BrushLasso || string.IsNullOrEmpty(Text)) ? PayloadKind.Image : PayloadKind.Text;

    public string Summary
    {
        get
        {
            if (Kind == PayloadKind.Image) return L("Screenshot", "圈选截图");
            // Reads only the head: a selection of 200 KB is not copied to show 34 characters.
            var body = (Text ?? "").AsSpan().TrimStart();
            var isCut = body.Length > 34 && !body[34..].Trim().IsEmpty;
            var head = body[..Math.Min(34, body.Length)].ToString().Replace("\r", "").Replace('\n', ' ');
            return isCut ? head + "…" : head.Trim() is { Length: > 0 } all ? all : L("Empty", "空内容");
        }
    }
}

public sealed record SmartDetectionPreferences
{
    public bool IsEnabled { get; init; } = true;
    [JsonPropertyName("detectURLs")] public bool DetectUrls { get; init; } = true;
    public bool DetectEmails { get; init; } = true;
    public bool DetectPhones { get; init; } = true;
    public bool DetectLocalPaths { get; init; } = true;
    public bool DetectColors { get; init; } = true;
    public bool DetectTimestamps { get; init; } = true;
    public bool DetectMath { get; init; } = true;
    [JsonPropertyName("detectJSON")] public bool DetectJson { get; init; } = true;
    [JsonPropertyName("detectJWT")] public bool DetectJwt { get; init; } = true;
    public bool DetectEncodedText { get; init; } = true;
    public bool DetectCron { get; init; } = true;
    public bool DetectCodeSnippets { get; init; } = true;
    public bool DetectEntities { get; init; } = true;
    public AiRecognition AiRecognition { get; init; }
}

public sealed record SelectionDiagnostic(DateTimeOffset Timestamp, CaptureSource Source, string AppName, string AppId, string TextPreview, string Tags, bool IsEditable, int LatencyMs);
