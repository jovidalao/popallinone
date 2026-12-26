using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Shapes;
using Path = System.Windows.Shapes.Path;

namespace PopAllInOne.App;

/// A gesture as a small picture that can move: a selection with the user's own bar under it, or the brush over words and a picture.
/// Decoration, the words beside it say the same. It stands still unless it is told to play.
internal sealed class Scene : Border
{
    private static readonly Color Marker = Color.FromArgb(112, 255, 230, 0), Loop = Color.FromRgb(58, 134, 255);
    private const string Pointer = "M0,0 L0,16.5 L4.4,12.6 L7.2,19 L10,17.8 L7.2,11.6 L12.6,11.2 Z";

    private readonly Canvas stage = new() { ClipToBounds = false };
    private readonly Storyboard story = new() { RepeatBehavior = RepeatBehavior.Forever };
    private readonly double length;

    private Scene(double height, double length)
    {
        this.length = length;
        (Child, Height, CornerRadius, BorderThickness, IsHitTestVisible, ClipToBounds) = (stage, height, new(12), new(1), false, true);
        SetResourceReference(BackgroundProperty, Theme.Card);
        SetResourceReference(BorderBrushProperty, Theme.Hairline);
        System.Windows.Automation.AutomationProperties.SetIsOffscreenBehavior(this, System.Windows.Automation.IsOffscreenBehavior.Offscreen);
        stage.HorizontalAlignment = HorizontalAlignment.Center;
        Unloaded += (_, _) => story.Stop(this);
    }

    public Scene Play()
    {
        if (Theme.IsStill) return this;
        Loaded += (_, _) => story.Begin(this, true);
        return this;
    }

    private T At<T>(T child, double x, double y) where T : UIElement
    {
        Canvas.SetLeft(child, x);
        Canvas.SetTop(child, y);
        stage.Children.Add(child);
        return child;
    }

    /// `points`: when, in seconds, and which value. Before the first one it has the first value.
    private void Move(DependencyObject target, string property, params (double At, double Value)[] points)
    {
        var frames = new DoubleAnimationUsingKeyFrames { Duration = TimeSpan.FromSeconds(length) };
        if (points[0].At > 0) frames.KeyFrames.Add(new DiscreteDoubleKeyFrame(points[0].Value, TimeSpan.Zero));
        foreach (var (at, value) in points) frames.KeyFrames.Add(new EasingDoubleKeyFrame(value, TimeSpan.FromSeconds(at), new SineEase { EasingMode = EasingMode.EaseInOut }));
        Storyboard.SetTarget(frames, target);
        Storyboard.SetTargetProperty(frames, new(property));
        story.Children.Add(frames);
    }

    private void Fade(DependencyObject target, double from, double until) => Move(target, "Opacity", (from, 0), (from + 0.2, 1), (until, 1), (until + 0.25, 0));

    private static Size SizeOf(FrameworkElement e) { e.Measure(new(double.PositiveInfinity, double.PositiveInfinity)); return e.DesiredSize; }

    private Path Hand(double x, double y)
    {
        var hand = new Path { Data = Geometry.Parse(Pointer), Fill = Brushes.Black, Stroke = Brushes.White, StrokeThickness = 1.2, StrokeLineJoin = PenLineJoin.Round, Visibility = Visibility.Hidden };
        Loaded += (_, _) => { if (story.Children.Count > 0 && !Theme.IsStill && plays) hand.Visibility = Visibility.Visible; };
        return At(hand, x, y);
    }
    private bool plays;

    // MARK: The two gestures

    /// `bar`: the user's own, for that selection.
    public static Scene Selection(Func<string, FrameworkElement> bar, bool plays = false)
    {
        var scene = new Scene(150, 5) { plays = plays };
        static TextBlock Words(string text) => Ui.Label(text, 17, null, false, false).With(l => l.FontWeight = FontWeights.Medium);
        var picked = L("Thursday afternoon", "周四下午三点");
        TextBlock before = Words(L("We’re moving the launch to ", "发布改到")), middle = Words(picked), after = Words(L(" so the team can finish.", "，先通知客服。"));
        double a = SizeOf(before).Width, b = SizeOf(middle).Width, c = SizeOf(after).Width, h = SizeOf(middle).Height;
        scene.stage.Width = a + b + c;
        var mark = new Rectangle { Width = b, Height = h + 4, RadiusX = 2, RadiusY = 2 };
        mark.SetResourceReference(Shape.FillProperty, Theme.AccentSoft);
        scene.At(mark, a, 32);
        scene.At(before, 0, 34);
        scene.At(middle, a, 34);
        scene.At(after, a + b, 34);
        var actions = bar(picked);
        scene.At(actions, a + b - SizeOf(actions).Width / 2, 34 + h + 2);
        if (!plays) return scene;
        var hand = scene.Hand(a, 46);
        scene.Move(mark, "Width", (0.7, 0), (1.6, b), (4.6, b), (4.8, 0));
        scene.Move(hand, "(Canvas.Left)", (0, a - 60), (0.6, a), (0.7, a), (1.6, a + b), (4.7, a + b), (5, a - 60));
        scene.Move(hand, "(Canvas.Top)", (0, 100), (0.6, 46), (4.7, 46), (5, 100));
        scene.Fade(actions, 1.8, 4.5);
        return scene;
    }

    /// A stroke over words reads them, a loop takes a picture.
    public static Scene Brush(bool plays = false)
    {
        var scene = new Scene(176, 7) { plays = plays };
        scene.stage.Width = 560;
        var picked = L("4 pm in room 2041", "下午 4 点 2041 室");
        TextBlock before = Ui.Label(L("Meet at ", "集合："), 17, null, false, false), words = Ui.Label(picked, 17, null, true, false);
        double a = SizeOf(before).Width, b = SizeOf(words).Width, h = SizeOf(words).Height;
        scene.At(before, 0, 40);
        scene.At(words, a, 40);
        var stroke = Line($"M{a - 2:0.#},{41 + h / 2:0.#} C{a + b * 0.3:0.#},{38 + h / 2:0.#} {a + b * 0.7:0.#},{45 + h / 2:0.#} {a + b + 3:0.#},{41 + h / 2:0.#}", Marker, h * 0.92);
        scene.At(stroke, 0, 0);
        var text = scene.At(Ui.Surface(Ui.Row(7, Ui.Icon("scan-text", 14, Theme.AccentText), Ui.Label(picked, 13, null, false, false)).Pad(11, 7, 12, 8), 10), a - 8, 40 + h + 6);

        // A picture: the sun over two hills.
        var picture = new Canvas { Width = 150, Height = 96 };
        picture.Children.Add(new Rectangle { Width = 150, Height = 96, RadiusX = 8, RadiusY = 8, Fill = new LinearGradientBrush(Color.FromRgb(150, 205, 255), Color.FromRgb(228, 240, 255), 90) });
        picture.Children.Add(new Ellipse { Width = 24, Height = 24, Fill = new SolidColorBrush(Color.FromRgb(255, 196, 61)) }.With(e => { Canvas.SetLeft(e, 98); Canvas.SetTop(e, 16); }));
        picture.Children.Add(new Path { Data = Geometry.Parse("M0,96 L0,72 C30,40 52,44 78,70 C100,48 124,50 150,74 L150,96 Z"), Fill = new SolidColorBrush(Color.FromRgb(74, 160, 110)), Clip = new RectangleGeometry(new(0, 0, 150, 96), 8, 8) });
        scene.At(picture, 330, 38);
        var loop = Line("M405,28 C300,26 304,146 405,144 C508,146 506,30 398,27", Loop, 4);
        scene.At(loop, 0, 0);
        var size = scene.At(Ui.Box(Ui.Label(L("Screenshot", "截图"), 11, null, true, false).With(l => l.Foreground = System.Windows.Media.Brushes.White), null, 10, new(9, 3, 9, 4)).With(s => s.Background = new SolidColorBrush(Loop)), 480, 132);
        if (!plays) return scene;

        var hand = scene.Hand(0, 0);
        Draw(stroke, 0.6, 1.5, 6.4);
        scene.Fade(text, 1.7, 6.3);
        Draw(loop, 2.8, 4.2, 6.4);
        scene.Fade(size, 4.3, 6.3);
        scene.Move(hand, "(Canvas.Left)", (0, a - 50), (0.6, a), (1.5, a + b), (2.7, 405), (3.15, 318), (3.5, 405), (3.85, 482), (4.2, 398), (6.6, 398), (7, a - 50));
        scene.Move(hand, "(Canvas.Top)", (0, 110), (0.6, 41 + h / 2), (1.5, 41 + h / 2), (2.7, 28), (3.15, 86), (3.5, 144), (3.85, 86), (4.2, 27), (6.6, 27), (7, 110));
        return scene;

        void Draw(Path path, double from, double to, double until)
        {
            var whole = LengthOf(path) / path.StrokeThickness;
            path.StrokeDashArray = [whole, whole + 1];
            scene.Move(path, "StrokeDashOffset", (from, whole), (to, 0));
            scene.Move(path, "Opacity", (0, 1), (until, 1), (until + 0.25, 0));
        }
    }

    private static Path Line(string data, Color color, double width) => new()
    {
        Data = Geometry.Parse(data), Stroke = Drawings.Frozen(color), StrokeThickness = width, StrokeStartLineCap = PenLineCap.Round, StrokeEndLineCap = PenLineCap.Round
    };

    private static double LengthOf(Path path)
    {
        var flat = path.Data.GetFlattenedPathGeometry();
        var (all, last) = (0.0, new Point());
        foreach (var figure in flat.Figures)
        {
            last = figure.StartPoint;
            foreach (var p in figure.Segments.OfType<PolyLineSegment>().SelectMany(s => s.Points)) { all += (p - last).Length; last = p; }
        }
        return all;
    }
}
