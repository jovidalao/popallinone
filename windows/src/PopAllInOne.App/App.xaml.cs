using System.Windows;

namespace PopAllInOne.App;

public partial class App : Application
{
    internal static ClipboardStore Clipboard { get; set; } = null!;
}
