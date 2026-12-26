using System.Collections.Concurrent;
using System.Globalization;
using System.IO;
using System.Windows;
using System.Windows.Automation.Peers;
using System.Windows.Documents;
using System.Windows.Media;
using System.Xml;
using System.Xml.Linq;

namespace PopAllInOne.App;

/// A line icon from the set that the website and the Mac app use, or the drawing of a plugin. It has the color of the text around it.
public sealed class Icon : FrameworkElement
{
    public static readonly DependencyProperty ForegroundProperty = TextElement.ForegroundProperty.AddOwner(typeof(Icon),
        new FrameworkPropertyMetadata(Brushes.Black, FrameworkPropertyMetadataOptions.Inherits | FrameworkPropertyMetadataOptions.AffectsRender));
    public static readonly DependencyProperty NameOfDrawingProperty = DependencyProperty.Register(nameof(NameOfDrawing), typeof(string), typeof(Icon),
        new FrameworkPropertyMetadata(null, FrameworkPropertyMetadataOptions.AffectsRender));

    private readonly double size, pen;
    private readonly string? svg;

    public Icon(string name, double size, bool isBold = false) : this(size, isBold) => NameOfDrawing = Icons.Resolve(name);
    internal Icon(ActionIcon icon, double size, bool isBold = false) : this(size, isBold) => (NameOfDrawing, svg) = (icon.Name, icon.Svg);

    private Icon(double size, bool isBold)
    {
        (this.size, pen, Width, Height) = (size, isBold ? 2.2 : 1.85, size, size);
        (HorizontalAlignment, VerticalAlignment, IsHitTestVisible) = (HorizontalAlignment.Center, VerticalAlignment.Center, false);
    }

    public string? NameOfDrawing { get => (string?)GetValue(NameOfDrawingProperty); set => SetValue(NameOfDrawingProperty, value); }

    protected override void OnRender(DrawingContext dc)
    {
        var brush = (Brush)GetValue(ForegroundProperty);
        if (svg is not null) { if (SvgDrawing.Of(svg, brush) is { } drawing) SvgDrawing.Draw(dc, drawing, new(0, 0, size, size)); return; }
        if (NameOfDrawing is not { } name) return;
        dc.PushTransform(new ScaleTransform(size / 24, size / 24));
        dc.DrawGeometry(brush, null, Shape(name, pen));
        dc.Pop();
    }

    protected override AutomationPeer? OnCreateAutomationPeer() => null; // what it stands on says what it means

    private static readonly ConcurrentDictionary<(string, double), Geometry> Shapes = new();

    /// The whole icon as one filled shape on a field of 24 by 24. A part in front clears a gap around itself out of the parts behind it, as in `icon()` of the website.
    public static Geometry Shape(string name, double pen) => Shapes.GetOrAdd((name, pen), _ =>
    {
        var layers = Icons.Layers(name, pen);
        var gap = pen + 1.5;
        Geometry all = Geometry.Empty;
        for (var i = 0; i < layers.Length; i++)
        {
            var shape = layers[i].IsSolid ? SvgDrawing.Path(layers[i].D, layers[i].Tf) : Line(layers[i].D, layers[i].Tf, pen);
            foreach (var front in layers.Skip(i + 1).Where(l => l.Part != layers[i].Part))
            {
                if (front.CutD is { } cut) shape = Combine(shape, SvgDrawing.Path(cut, front.Tf), GeometryCombineMode.Exclude);
                else if (front.Cut is { } line) shape = Combine(shape, Line(line.D, null, line.W), GeometryCombineMode.Exclude);
                else if (front.Occ || front.Gap)
                {
                    if (front.Occ || front.IsSolid) shape = Combine(shape, SvgDrawing.Path(front.D, front.Tf), GeometryCombineMode.Exclude);
                    shape = Combine(shape, Line(front.D, front.Tf, front.IsSolid ? gap : pen + gap), GeometryCombineMode.Exclude);
                }
            }
            all = i == 0 ? shape : Combine(all, shape, GeometryCombineMode.Union);
        }
        all.Freeze();
        return all;
    });

    private static Geometry Combine(Geometry a, Geometry b, GeometryCombineMode mode) => Geometry.Combine(a, b, mode, null, 0.004, ToleranceType.Absolute);

    private static Geometry Line(string d, string? transform, double width) =>
        SvgDrawing.Path(d, transform).GetWidenedPathGeometry(new(Brushes.Black, width) { StartLineCap = PenLineCap.Round, EndLineCap = PenLineCap.Round, LineJoin = PenLineJoin.Round }, 0.004, ToleranceType.Absolute);
}

/// The few parts of SVG that the drawing of a plugin may have. `paio` has already refused everything else.
internal static class SvgDrawing
{
    private static readonly XNamespace Ns = "http://www.w3.org/2000/svg";

    private sealed record Look(Brush? Fill, Brush? Stroke, double Width, PenLineCap Cap, PenLineJoin Join, double Miter, FillRule Rule, double FillOpacity, double StrokeOpacity, double[]? Dashes);

    /// Null when it cannot be drawn. A drawing without colors of its own takes `color`.
    public static DrawingGroup? Of(string svg, Brush color)
    {
        try
        {
            using var reader = XmlReader.Create(new StringReader(svg), new() { DtdProcessing = DtdProcessing.Prohibit, XmlResolver = null });
            var root = XDocument.Load(reader).Root!;
            var box = root.Attributes().First(a => a.Name.LocalName.Equals("viewBox", StringComparison.OrdinalIgnoreCase)).Value.Split([' ', ','], StringSplitOptions.RemoveEmptyEntries).Select(Number).ToArray();
            var all = new DrawingGroup();
            // The empty field around the drawing belongs to it.
            all.Children.Add(new GeometryDrawing(Brushes.Transparent, null, new RectangleGeometry(new(box[0], box[1], box[2], box[3]))));
            Add(all, root, new(color, null, 1, PenLineCap.Flat, PenLineJoin.Miter, 4, FillRule.Nonzero, 1, 1, null), color);
            all.ClipGeometry = new RectangleGeometry(new(box[0], box[1], box[2], box[3]));
            all.Freeze();
            return all;
        }
        catch (Exception e) when (e is XmlException or FormatException or InvalidOperationException or IndexOutOfRangeException or NullReferenceException or ArgumentException) { return null; }
    }

    public static void Draw(DrawingContext dc, DrawingGroup drawing, Rect into)
    {
        var from = drawing.ClipGeometry.Bounds;
        var scale = Math.Min(into.Width / from.Width, into.Height / from.Height);
        dc.PushTransform(new MatrixTransform(scale, 0, 0, scale, into.X + (into.Width - from.Width * scale) / 2 - from.X * scale, into.Y + (into.Height - from.Height * scale) / 2 - from.Y * scale));
        dc.DrawDrawing(drawing);
        dc.Pop();
    }

    private static void Add(DrawingGroup into, XElement element, Look look, Brush color)
    {
        string? Has(string name) => element.Attributes().FirstOrDefault(a => a.Name.LocalName.Equals(name, StringComparison.OrdinalIgnoreCase))?.Value.Trim();
        double N(string name, double other = 0) => Has(name) is { } v ? Number(v) : other;
        Brush? Paint(string name, Brush? inherited) => Has(name) switch
        {
            null or "inherit" => inherited,
            "none" or "transparent" => null,
            var v when v.Equals("currentColor", StringComparison.OrdinalIgnoreCase) => color,
            var v => !HasOwnColors(element) ? color : (Brush)new BrushConverter().ConvertFromInvariantString(v)!
        };
        look = look with
        {
            Fill = Paint("fill", look.Fill), Stroke = Paint("stroke", look.Stroke), Width = N("stroke-width", look.Width), Miter = N("stroke-miterlimit", look.Miter),
            Cap = Has("stroke-linecap") switch { "round" => PenLineCap.Round, "square" => PenLineCap.Square, "butt" => PenLineCap.Flat, _ => look.Cap },
            Join = Has("stroke-linejoin") switch { "round" => PenLineJoin.Round, "bevel" => PenLineJoin.Bevel, "miter" => PenLineJoin.Miter, _ => look.Join },
            Rule = Has("fill-rule") switch { "evenodd" => FillRule.EvenOdd, "nonzero" => FillRule.Nonzero, _ => look.Rule },
            FillOpacity = N("fill-opacity", look.FillOpacity), StrokeOpacity = N("stroke-opacity", look.StrokeOpacity),
            Dashes = Has("stroke-dasharray") is { } dashes ? dashes == "none" ? null : [.. dashes.Split([' ', ','], StringSplitOptions.RemoveEmptyEntries).Select(Number)] : look.Dashes
        };
        var group = new DrawingGroup { Opacity = N("opacity", 1), Transform = Transform(Has("transform")) };
        Geometry? shape = element.Name.LocalName.ToLowerInvariant() switch
        {
            "path" => Path(Has("d") ?? "", null, look.Rule),
            "circle" => new EllipseGeometry(new(N("cx"), N("cy")), N("r"), N("r")),
            "ellipse" => new EllipseGeometry(new(N("cx"), N("cy")), N("rx"), N("ry")),
            "rect" => new RectangleGeometry(new(N("x"), N("y"), N("width"), N("height")), N("rx", N("ry")), N("ry", N("rx"))),
            "line" => new LineGeometry(new(N("x1"), N("y1")), new(N("x2"), N("y2"))),
            "polyline" => Path("M" + Has("points"), null, look.Rule),
            "polygon" => Path("M" + Has("points") + "Z", null, look.Rule),
            _ => null
        };
        if (shape is not null)
        {
            if (look.Fill is not null && look.FillOpacity > 0) group.Children.Add(new GeometryDrawing(Faded(look.Fill, look.FillOpacity), null, shape));
            if (look.Stroke is not null && look.Width > 0)
                group.Children.Add(new GeometryDrawing(null, new(Faded(look.Stroke, look.StrokeOpacity), look.Width)
                {
                    StartLineCap = look.Cap, EndLineCap = look.Cap, DashCap = look.Cap, LineJoin = look.Join, MiterLimit = Math.Max(1, look.Miter),
                    DashStyle = look.Dashes is { Length: > 0 } d ? new(d.Select(x => x / look.Width), 0) : DashStyles.Solid
                }, shape));
        }
        foreach (var child in element.Elements()) Add(group, child, look, color);
        if (group.Children.Count > 0) into.Children.Add(group);
    }

    private static Brush Faded(Brush brush, double opacity)
    {
        if (opacity >= 1) return brush;
        var faded = brush.Clone();
        faded.Opacity *= opacity;
        return faded;
    }

    /// The same rule as `PluginIcon.hasOwnColors` of the Mac app.
    private static bool HasOwnColors(XElement element) => element.AncestorsAndSelf().Last().DescendantsAndSelf().Attributes()
        .Any(a => a.Name.LocalName.ToLowerInvariant() is "fill" or "stroke" && a.Value.Trim().ToLowerInvariant() is not ("none" or "currentcolor" or "inherit" or "transparent" or "black" or "#000" or "#000000"));

    public static Geometry Path(string d, string? transform, FillRule rule = FillRule.Nonzero)
    {
        var shape = Geometry.Parse((rule == FillRule.Nonzero ? "F1 " : "F0 ") + d);
        if (transform is null) return shape;
        shape = shape.Clone();
        shape.Transform = Transform(transform);
        return shape;
    }

    /// `translate(1 2) rotate(45 12 12) scale(2)`: the last one is applied first.
    public static Transform Transform(string? text)
    {
        var all = Matrix.Identity;
        foreach (var part in (text ?? "").Split(')', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries))
        {
            var (name, values) = part.TrimStart(',', ' ').Split('(', 2) is [var n, var v] ? (n.Trim(), v.Split([' ', ','], StringSplitOptions.RemoveEmptyEntries).Select(Number).ToArray()) : throw new FormatException(text);
            double V(int i, double other = 0) => i < values.Length ? values[i] : other;
            var one = Matrix.Identity;
            switch (name)
            {
                case "translate": one.Translate(V(0), V(1)); break;
                case "scale": one.Scale(V(0), V(1, V(0))); break;
                case "rotate": one.RotateAt(V(0), V(1), V(2)); break;
                case "skewX": one.Skew(V(0), 0); break;
                case "skewY": one.Skew(0, V(0)); break;
                case "matrix": one = new(V(0), V(1), V(2), V(3), V(4), V(5)); break;
                default: throw new FormatException(text);
            }
            all = one * all;
        }
        return new MatrixTransform(all);
    }

    private static double Number(string text) => double.Parse(text.TrimEnd('p', 'x', '%', ' '), NumberStyles.Float, CultureInfo.InvariantCulture);
}
