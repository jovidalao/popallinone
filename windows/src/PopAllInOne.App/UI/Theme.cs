using System.Windows;
using System.Windows.Media;
using Microsoft.Win32;

namespace PopAllInOne.App;

/// The colors of what we draw ourselves, as resources of the app: a new color reaches everything that is on screen.
/// Fields, lists and scroll bars come from WPF's Windows 11 theme, which is switched along.
public static class Theme
{
    public const string Text = "Pop.Text", Secondary = "Pop.Secondary", Muted = "Pop.Muted";
    /// Of floating things, and the line around them.
    public const string Surface = "Pop.Surface", Edge = "Pop.Edge";
    /// Of ordinary windows.
    public const string Window = "Pop.Window", Sidebar = "Pop.Sidebar", Card = "Pop.Card", Elevated = "Pop.Elevated", Hairline = "Pop.Hairline", Code = "Pop.Code";
    public const string Hover = "Pop.Hover", Pressed = "Pop.Pressed";
    public const string Accent = "Pop.Accent", AccentText = "Pop.AccentText", AccentSoft = "Pop.AccentSoft", OnAccent = "Pop.OnAccent";
    public const string Good = "Pop.Good", Warning = "Pop.Warning", Bad = "Pop.Bad";

    public static bool IsDark { get; private set; }
    /// The system asks for few animations.
    public static bool IsStill => !SystemParameters.ClientAreaAnimation;

    private static AppearancePreset preset;

    public static void Start(AppearancePreset wanted)
    {
        SystemEvents.UserPreferenceChanged += (_, _) => Application.Current?.Dispatcher.BeginInvoke(() => Use(preset));
        Use(wanted);
    }

    public static void Follow(AppearancePreset wanted) { if (wanted != preset) Use(wanted); }

    public static void Use(AppearancePreset wanted)
    {
        preset = wanted;
        IsDark = wanted switch { AppearancePreset.Dark => true, AppearancePreset.Light => false, _ => SystemIsDark };
        Application.Current.ThemeMode = IsDark ? ThemeMode.Dark : ThemeMode.Light;
        foreach (var (key, color) in Colors())
        {
            var brush = new SolidColorBrush(color);
            brush.Freeze();
            if (Application.Current.Resources[key] is not SolidColorBrush { Color: var old } || old != color) Application.Current.Resources[key] = brush;
        }
    }

    public static Brush Brush(string key) => (Brush)Application.Current.Resources[key];

    private static bool SystemIsDark => Registry.GetValue(@"HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize", "AppsUseLightTheme", 1) is 0;

    private static IEnumerable<(string, Color)> Colors()
    {
        if (SystemParameters.HighContrast)
        {
            Color text = SystemColors.WindowTextColor, back = SystemColors.WindowColor, mark = SystemColors.HighlightColor;
            return
            [
                (Text, text), (Secondary, text), (Muted, text), (Surface, back), (Edge, text), (Window, back), (Sidebar, back), (Card, back), (Elevated, back), (Hairline, text), (Code, back),
                (Hover, Of(mark, 0.4)), (Pressed, Of(mark, 0.6)), (Accent, mark), (AccentText, SystemColors.HotTrackColor), (AccentSoft, Of(mark, 0.4)), (OnAccent, SystemColors.HighlightTextColor),
                (Good, text), (Warning, text), (Bad, text)
            ];
        }
        Color ink = IsDark ? System.Windows.Media.Colors.White : System.Windows.Media.Colors.Black, accent = SystemColors.AccentColor;
        double Dark(double dark, double light) => IsDark ? dark : light;
        return
        [
            (Text, Of(ink, Dark(0.95, 0.88))), (Secondary, Of(ink, Dark(0.60, 0.56))), (Muted, Of(ink, Dark(0.42, 0.42))),
            (Surface, Hex(IsDark ? 0x1E1E23 : 0xFCFCFD)), (Edge, Of(ink, Dark(0.14, 0.11))),
            (Window, Hex(IsDark ? 0x151619 : 0xF3F4F7)), (Sidebar, Hex(IsDark ? 0x111215 : 0xECEEF2)), (Card, Hex(IsDark ? 0x1D1E23 : 0xFFFFFF)), (Elevated, Hex(IsDark ? 0x25262D : 0xF6F7F9)),
            (Hairline, Of(ink, 0.08)), (Code, IsDark ? Of(System.Windows.Media.Colors.Black, 0.36) : Of(ink, 0.045)),
            (Hover, Of(ink, 0.10)), (Pressed, Of(ink, 0.16)),
            (Accent, accent), (AccentText, IsDark ? SystemColors.AccentColorLight2 : SystemColors.AccentColorDark1), (AccentSoft, Of(accent, Dark(0.30, 0.16))),
            (OnAccent, System.Windows.Media.Colors.White),
            (Good, Hex(IsDark ? 0x4CC38A : 0x18794E)), (Warning, Hex(IsDark ? 0xF1A10D : 0xA35200)), (Bad, Hex(IsDark ? 0xFF6369 : 0xCD2B31))
        ];
    }

    private static Color Of(Color c, double alpha) => Color.FromArgb((byte)Math.Round(alpha * 255), c.R, c.G, c.B);
    private static Color Hex(int rgb) => Color.FromRgb((byte)(rgb >> 16), (byte)(rgb >> 8), (byte)rgb);
}
