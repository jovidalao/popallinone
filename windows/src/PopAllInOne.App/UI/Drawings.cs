using System.Globalization;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Effects;
using System.Windows.Media.Imaging;

namespace PopAllInOne.App;

/// Draws what the Core has laid out: marks on a screenshot, and text into a picture.
internal static class Drawings
{
    public static readonly Brush Red = Frozen(Color.FromRgb(237, 56, 51));
    private static readonly Brush Cover = Frozen(Color.FromRgb(20, 23, 28));
    private static readonly Pen CoverEdge = new(Frozen(Color.FromArgb(90, 255, 255, 255)), 1);

    public static SolidColorBrush Frozen(Color color)
    {
        var brush = new SolidColorBrush(color);
        brush.Freeze();
        return brush;
    }

    // MARK: Text

    // Measure and draw the entire string. Ellipsizing while measuring hides overflow from
    // PictureTranslation, which would otherwise widen the box or choose a smaller size.
    private static FormattedText Text(string text, double size, double width, bool isBold, Brush ink) => new(text, CultureInfo.CurrentUICulture, FlowDirection.LeftToRight,
        new(Ui.Font, FontStyles.Normal, isBold ? FontWeights.SemiBold : FontWeights.Normal, FontStretches.Normal), size, ink, 1) { MaxTextWidth = Math.Clamp(width, 1, 100_000), Trimming = TextTrimming.None };

    /// For `Lettering.Measure`.
    public static (double Width, double Height) Measure(string text, double size, double width, bool isBold)
    {
        var laidOut = Text(text, size, width, isBold, Brushes.Black);
        return (laidOut.Width, laidOut.Height);
    }

    // MARK: Marks

    /// Only for the editor: the saved picture gets its covers from `Redaction`, pixel by pixel.
    public static void Covers(DrawingContext d, IEnumerable<Mark> marks, double width, double height)
    {
        foreach (var mark in marks.Where(m => m.Tool == MarkTool.Mask)) d.DrawRectangle(Cover, CoverEdge, Rect(mark.Box.Scaled(width, height))); // on a dark screenshot a cover could not be seen without its edge
    }

    public static void Marks(DrawingContext d, IReadOnlyCollection<Mark> marks, double width, double height, double unit)
    {
        foreach (var mark in MarkShape.InOrder(marks))
            switch (mark.Tool)
            {
                case MarkTool.Box:
                    var box = Rect(mark.Box.Scaled(width, height));
                    var corner = Math.Min(unit * 1.4, Math.Min(box.Width, box.Height) / 2);
                    d.DrawRoundedRectangle(null, new(Red, unit), box, corner, corner);
                    break;
                case MarkTool.Arrow:
                    var corners = MarkShape.Arrow(new(mark.From.X * width, mark.From.Y * height), new(mark.To.X * width, mark.To.Y * height), unit).Select(p => new Point(p.X, p.Y)).ToList();
                    d.DrawGeometry(Red, null, new PathGeometry([new(corners[0], [new PolyLineSegment(corners.Skip(1), false)], true)]));
                    break;
                case MarkTool.Text or MarkTool.Number:
                    var label = Rect(MarkShape.Label(mark, width, height, unit));
                    var round = mark.Tool == MarkTool.Number ? label.Height / 2 : Math.Min(unit * 1.4, label.Height / 2);
                    d.DrawRoundedRectangle(Red, null, label, round, round);
                    var text = Text(MarkShape.TextOf(mark, marks), unit * MarkShape.Letters, Math.Max(width - unit * 3.2, 1), true, Brushes.White);
                    d.DrawText(text, new(label.X + (label.Width - text.Width) / 2, label.Y + (label.Height - text.Height) / 2));
                    break;
            }
    }

    public static Effect Shadow(double unit) => new DropShadowEffect { BlurRadius = unit * 1.6, ShadowDepth = 0, Opacity = 0.35 };
    private static Rect Rect(Box b) => new(b.X, b.Y, b.Width, b.Height);

    /// The picture with its marks. What is covered is gone, or this fails: it never returns a picture that only looks finished.
    public static Pixels Render(Pixels picture, IReadOnlyCollection<Mark> marks)
    {
        var result = Redaction.Apply(picture, marks);
        if (marks.All(m => m.Tool is MarkTool.Mosaic or MarkTool.Mask)) return result;
        var unit = MarkShape.Unit(picture.Width, picture.Height);
        Lay(result, d => Marks(d, marks, picture.Width, picture.Height, unit), Shadow(unit));
        return result;
    }

    /// Writes a translation into a picture that was cleaned for it.
    public static void Write(Pixels picture, IEnumerable<PictureTranslation.Piece> pieces) => Lay(picture, d =>
    {
        foreach (var piece in pieces)
        {
            var text = Text(piece.Text, piece.Size, piece.Box.Width, false, Frozen(Color.FromRgb(piece.Ink.R, piece.Ink.G, piece.Ink.B)));
            text.TextAlignment = piece.Side switch { PictureTranslation.Side.Middle => TextAlignment.Center, PictureTranslation.Side.Right => TextAlignment.Right, _ => TextAlignment.Left };
            text.MaxTextHeight = Math.Max(piece.Box.Height, piece.Size);
            d.DrawText(text, new(piece.Box.X, piece.Box.Y));
        }
    });

    private static void Lay(Pixels picture, Action<DrawingContext> draw, Effect? effect = null)
    {
        Pixels drawing;
        try { drawing = Draw(picture.Width, picture.Height, draw, effect); }
        catch (Exception e) when (e is not PopException) { throw Redaction.Failed(e); }
        // Windows draws nothing, and says nothing, when it is out of memory for pictures.
        if (!drawing.Data.AsSpan().ContainsAnyExcept((byte)0)) throw Redaction.Failed();
        picture.Put(drawing);
    }

    public static Pixels Draw(int width, int height, Action<DrawingContext> draw, Effect? effect = null)
    {
        var visual = new DrawingVisual { Effect = effect };
        using (var d = visual.RenderOpen()) draw(d);
        return Of(visual, width, height);
    }

    public static Pixels Of(Visual visual, int width, int height)
    {
        var bitmap = new RenderTargetBitmap(width, height, 96, 96, PixelFormats.Pbgra32);
        bitmap.Render(visual);
        var pixels = new Pixels(width, height);
        bitmap.CopyPixels(pixels.Data, width * 4, 0);
        return pixels;
    }
}
