using System.Drawing;

namespace PopAllInOne;

/// The names are kept in the settings of the editor.
public enum MarkTool { Arrow, Box, Text, Number, Mosaic, Mask }

/// Something drawn on a screenshot. Places are from 0 to 1. An arrow points at `To`; a label or number sits at `From`.
public sealed record Mark(MarkTool Tool, PointF From, PointF To, string Text = "")
{
    public Guid Id { get; } = Guid.NewGuid();
    public Box Box => Box.Between(Math.Min(From.X, To.X), Math.Min(From.Y, To.Y), Math.Max(From.X, To.X), Math.Max(From.Y, To.Y));

    public static Mark Cover(Box box) => new(MarkTool.Mask, new((float)box.X, (float)box.Y), new((float)box.Right, (float)box.Bottom));

    public Mark Moved(double dx, double dy)
    {
        PointF Shifted(PointF p) => new((float)Math.Clamp(p.X + dx, 0, 1), (float)Math.Clamp(p.Y + dy, 0, 1));
        return this with { From = Shifted(From), To = Shifted(To) };
    }

    public static bool IsPlacedByClick(MarkTool tool) => tool is MarkTool.Text or MarkTool.Number;

    public static string ShortTitle(MarkTool tool) => tool switch
    {
        MarkTool.Arrow => L("Arrow", "箭头"), MarkTool.Box => L("Box", "方框"), MarkTool.Text => L("Text", "文字"), MarkTool.Number => L("Number", "序号"), MarkTool.Mosaic => L("Mosaic", "马赛克"), _ => L("Mask", "遮盖")
    };

    public static string Title(MarkTool tool) => tool switch
    {
        MarkTool.Box => L("Red Box Highlight", "红框标注"), MarkTool.Text => L("Text Label", "文字标注"), MarkTool.Number => L("Numbered Step", "步骤序号"), MarkTool.Mask => L("Solid Mask", "纯色遮盖"), _ => ShortTitle(tool)
    };
}

/// Hides parts of a picture for good. Every failure is an exception: a picture that was not covered must never pass for one that was.
public static class Redaction
{
    /// Blue, green, red.
    private static readonly byte[] Ink = [28, 23, 20, 255];

    public static PopException Failed(Exception? inner = null) => new(L("Failed to create redaction rendering context; aborted.", "脱敏渲染上下文创建失败，已中止操作"), 500, inner);

    /// A new picture with the mosaics and masks among `marks`. The others are drawn on top of it by the editor.
    public static Pixels Apply(Pixels picture, IReadOnlyCollection<Mark> marks)
    {
        if (picture.Width < 1 || picture.Height < 1) throw new PopException(L("Cannot read source image for redaction; aborted to prevent leaking unredacted pixels.", "无法读取待脱敏的原图，已中止操作以防泄露未脱敏画面"), 422);
        var result = picture.Copy();
        Rectangle Part(Mark mark)
        {
            var part = mark.Box.In(picture.Bounds.Size);
            return part.Width >= 4 && part.Height >= 4 ? part
                : throw new PopException(L("One or more redaction boxes are too small to cover content reliably. Drag a larger box and apply again.", "存在尺寸过小无法有效遮盖的选区，请重新框选后再应用"), 422);
        }
        var side = BlockSize(picture.Bounds.Size);
        // Masks go over mosaics: a mosaic is made from the original and would show through where the two meet.
        foreach (var mark in marks.Where(m => m.Tool == MarkTool.Mosaic)) Pixelate(picture, result, Part(mark), side);
        foreach (var mark in marks.Where(m => m.Tool == MarkTool.Mask))
        {
            var part = Part(mark);
            for (var y = part.Top; y < part.Bottom; y++)
            {
                var row = result.Row(y);
                for (var x = part.Left; x < part.Right; x++) Ink.CopyTo(row[(x * 4)..]);
            }
        }
        return result;
    }

    /// The whole picture as a mosaic, for the editor to show through the boxes.
    public static Pixels Mosaic(Pixels picture)
    {
        var result = new Pixels(picture.Width, picture.Height);
        Pixelate(picture, result, picture.Bounds, BlockSize(picture.Bounds.Size));
        return result;
    }

    private static int BlockSize(Size size) => (int)Math.Max(12, Math.Min(size.Width, size.Height) * 0.036);

    /// The blocks lie on one grid for the whole picture, so that the preview looks like the result.
    private static void Pixelate(Pixels from, Pixels to, Rectangle part, int side)
    {
        Span<long> sum = stackalloc long[4];
        Span<byte> color = stackalloc byte[4];
        for (var top = part.Top / side * side; top < part.Bottom; top += side)
            for (var left = part.Left / side * side; left < part.Right; left += side)
            {
                var block = Rectangle.Intersect(new(left, top, side, side), from.Bounds);
                sum.Clear();
                for (var y = block.Top; y < block.Bottom; y++)
                {
                    var row = from.Row(y);
                    for (var i = block.Left * 4; i < block.Right * 4; i++) sum[i & 3] += row[i];
                }
                for (var i = 0; i < 4; i++) color[i] = i == 3 ? (byte)255 : (byte)(sum[i] / (block.Width * block.Height));
                block.Intersect(part);
                for (var y = block.Top; y < block.Bottom; y++)
                {
                    var row = to.Row(y);
                    for (var x = block.Left; x < block.Right; x++) color.CopyTo(row[(x * 4)..]);
                }
            }
    }
}
