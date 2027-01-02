using System.Globalization;
using System.IO;
using System.Windows;
using System.Windows.Automation.Peers;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;

namespace TargetApp;

/// A stranger's app for the tests: it is selected in, written into and never knows about PopAllInOne.
/// It writes the places of its parts to the file in its first argument when it is ready.
internal static class Program
{
    [STAThread]
    private static void Main(string[] arguments)
    {
        // The parts are named after what they are for.
        var parts = new Dictionary<string, FrameworkElement>
        {
            ["editor"] = new TextBox { Text = "The quick brown fox jumps over the lazy dog.\r\nSecond line of the text.", AcceptsReturn = true, Height = 70, FontFamily = new("Consolas"), FontSize = 16 },
            ["readonly"] = new TextBox { Text = "Nobody can change this sentence.", IsReadOnly = true, FontFamily = new("Consolas"), FontSize = 16 },
            ["password"] = new PasswordBox { Password = "correct horse", FontSize = 16 },
            ["silent"] = new Silent { Height = 40, Answer = "text of a silent app" },
            ["late"] = new Silent { Height = 40, Answer = "text that comes late", Delay = 600 },
            ["mute"] = new Silent { Height = 40 },
            ["file"] = new Border { Height = 40, Background = Brushes.Khaki, Child = new TextBlock { Text = "drag me" } },
            ["button"] = new Button { Content = "A button with a long title", Height = 40 },
        };
        parts["file"].MouseMove += (s, e) => { if (e.LeftButton == MouseButtonState.Pressed) DragDrop.DoDragDrop((DependencyObject)s, new DataObject(DataFormats.FileDrop, new[] { arguments[0] }), DragDropEffects.Copy); };
        var panel = new StackPanel { Margin = new(12) };
        foreach (var part in parts.Values) { part.Margin = new(4); panel.Children.Add(part); }
        var window = new Window { Title = "Target", Left = 60, Top = 40, Width = 620, Height = 560, Content = panel, Topmost = true };
        window.ContentRendered += (_, _) =>
        {
            window.Activate();
            var lines = parts.Select(p =>
            {
                var (a, b) = (p.Value.PointToScreen(default), p.Value.PointToScreen(new(p.Value.ActualWidth, p.Value.ActualHeight)));
                return string.Create(CultureInfo.InvariantCulture, $"{p.Key} {(int)a.X} {(int)a.Y} {(int)(b.X - a.X)} {(int)(b.Y - a.Y)}");
            });
            File.WriteAllLines(arguments[0] + ".new", lines);
            File.Move(arguments[0] + ".new", arguments[0], true);
        };
        new Application().Run(window);
    }

    /// Draws its own text and tells nobody what is selected, but it can copy.
    private sealed class Silent : FrameworkElement
    {
        public string? Answer { get; init; }
        public int Delay { get; init; }

        public Silent()
        {
            Focusable = true;
            MouseLeftButtonDown += (_, _) => Focus();
            KeyDown += async (_, e) =>
            {
                if (e.Key != Key.C || Keyboard.Modifiers != ModifierKeys.Control || Answer is null) return;
                if (Delay > 0) await Task.Delay(Delay);
                // The two steps of SetText, with a moment in between. Who keeps the clipboard open in that moment makes the second one fail, and the app crashes.
                Clipboard.SetDataObject(Answer, false);
                Thread.Sleep(60);
                Clipboard.Flush();
            };
        }

        protected override AutomationPeer? OnCreateAutomationPeer() => null;
        protected override void OnRender(DrawingContext d) => d.DrawRectangle(Brushes.Lavender, new Pen(Brushes.Gray, 1), new(RenderSize));
    }
}
