namespace PopAllInOne;

/// Moves what the brush shows to where it belongs. By time, not by frame: it looks the same at 60 and at 144 Hz.
public sealed class BrushMotion
{
    /// How dark the screen is outside of what counts.
    public double Dim { get; private set; }
    /// The line gets thin once the words under it are marked: a wide band would seem to take the next line too.
    public double Thin { get; private set; }
    public double MarkStrength { get; private set; }
    /// From 0 to 1: how much of the handles can be seen.
    public double Handles { get; private set; }
    public IReadOnlyList<Box> Marks { get; private set; } = [];
    public Box? Window { get; private set; }

    /// The line starts thin and swells, like a pen being pressed down.
    public void StartLine() => Thin = 1;

    private static double GoalDim(BrushSession s) => s.Phase switch
    {
        BrushPhase.Drawing => s.IsLoop ? 0.26 : 0,
        BrushPhase.Reading => s.IsLoop ? 0.3 : 0.14,
        BrushPhase.Text => 0.3,
        BrushPhase.Picture => 0.35,
        BrushPhase.Waiting when s.Window is not null => 0.3,
        _ => 0
    };

    /// One step. False when everything has arrived.
    public bool Step(BrushSession s, double seconds)
    {
        var isMoving = false;
        double To(double value, double goal, double within)
        {
            value = goal + (value - goal) * Math.Exp(-seconds / within);
            if (Math.Abs(value - goal) < 0.005) return goal;
            isMoving = true;
            return value;
        }
        Dim = To(Dim, GoalDim(s), 0.05);
        Thin = To(Thin, s.Marks.Count == 0 ? 0 : 1, 0.04);
        MarkStrength = To(MarkStrength, s.Marks.Count == 0 ? 0 : 1, 0.04);
        Handles = To(Handles, s.IsAdjusting ? 1 : 0, 0.05);
        if (s.Marks.Count > 0)
        {
            Marks = Glide(Marks, s.Marks, 1 - Math.Exp(-seconds / 0.035));
            isMoving |= !Marks.SequenceEqual(s.Marks);
        }
        else if (MarkStrength == 0) Marks = [];
        if (s.Window is { } goal)
        {
            Window = Window is { } now ? Glide(now, goal, 1 - Math.Exp(-seconds / 0.04)) : goal;
            isMoving |= Window != goal;
        }
        else if (Dim == 0 || s.Phase == BrushPhase.Drawing) Window = null;
        return isMoving;
    }

    internal static Box Glide(Box box, Box goal, double part)
    {
        double Edge(double a, double b) => Math.Abs(b - a) < 0.4 ? b : a + (b - a) * part;
        return Box.Between(Edge(box.X, goal.X), Edge(box.Y, goal.Y), Edge(box.Right, goal.Right), Edge(box.Bottom, goal.Bottom)) is var next && next.X == goal.X && next.Y == goal.Y && Math.Abs(next.Right - goal.Right) < 1e-6 && Math.Abs(next.Bottom - goal.Bottom) < 1e-6 ? goal : next;
    }

    /// Marks on their way to `goal`, in the order of reading: one grows and shrinks at its ends, and a new one starts at the side from which reading gets to it. The first ones are just there; they fade in.
    internal static IReadOnlyList<Box> Glide(IReadOnlyList<Box> shown, IReadOnlyList<Box> goal, double part)
    {
        if (shown.Count == 0) return goal;
        static bool IsSameLine(Box a, Box b) => Math.Abs(a.MidY - b.MidY) < Math.Min(a.Height, b.Height) / 2;
        return [.. goal.Select((mark, i) =>
        {
            // A line can have several marks (columns, labels), and each must follow its own, or it never arrives. After one step there are as many as there should be, in the same order.
            var now = shown.Count == goal.Count && IsSameLine(shown[i], mark) ? shown[i] : shown.Cast<Box?>().FirstOrDefault(s => IsSameLine(s!.Value, mark) && s.Value.X <= mark.Right && s.Value.Right >= mark.X);
            if (now is { } own) return Glide(own, mark, part);
            var comesAfter = shown.Any(s => IsSameLine(s, mark) ? s.X < mark.X : s.MidY < mark.MidY);
            return Glide(mark with { X = comesAfter ? mark.X : mark.Right, Width = 0 }, mark, part);
        })];
    }
}
