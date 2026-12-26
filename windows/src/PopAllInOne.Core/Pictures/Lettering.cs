namespace PopAllInOne;

/// How much room text takes in a picture. The app measures it with the fonts that it draws with.
public static class Lettering
{
    public delegate (double Width, double Height) Measuring(string text, double size, double width, bool isBold);

    /// `size`: of the font. `width`: where a line breaks. All in pixels.
    public static Measuring Measure { get; set; } = (text, size, width, _) =>
    {
        // Good enough to lay something out without a screen.
        double widest = 0, line = 0;
        var lines = 1;
        foreach (var word in text.Split(' '))
        {
            var length = TextTransformations.DisplayWidth(word) * size * 0.5;
            if (line > 0 && line + size * 0.25 + length > width) (line, lines) = (0, lines + 1);
            line += (line > 0 ? size * 0.25 : 0) + length;
            widest = Math.Max(widest, line);
        }
        return (Math.Min(widest, width), lines * size * 1.33);
    };
}
