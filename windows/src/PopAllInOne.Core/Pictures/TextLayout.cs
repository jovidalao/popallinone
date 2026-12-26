namespace PopAllInOne;

/// The order in which people read the lines of a picture: column after column, and a table row after row with tabs between its cells, which pastes into spreadsheets as cells.
public static class TextLayout
{
    private sealed record Cell(StrokeText.Row Row, int Column);

    public static string Text(IEnumerable<OcrLine> lines) =>
        string.Join('\n', Read(StrokeText.Rows(lines)).Select(row => string.Concat(row.Select((cell, i) => new string('\t', cell.Column - (i > 0 ? row[i - 1].Column : 0)) + cell.Row.Text)))).Trim('\n');

    /// Lines of text. Only a table has more than one cell in a line.
    private static IEnumerable<List<Cell>> Read(List<StrokeText.Row> rows)
    {
        if (rows.Count < 2) return rows.Select(r => new List<Cell> { new(r, 0) });
        var em = rows.Select(r => r.Height).Order().ElementAt(rows.Count / 2);
        var columns = Parts(rows, r => r.Box.X, r => r.Box.Right, em * 1.2);
        if (columns.Count > 1)
        {
            var lines = rows.OrderBy(r => r.Box.MidY).Aggregate(new List<List<StrokeText.Row>>(), (all, r) =>
            {
                if (all.Count > 0 && Math.Abs(all[^1][0].Box.MidY - r.Box.MidY) < em * 0.4) all[^1].Add(r); else all.Add([r]);
                return all;
            });
            if (IsTable(lines, columns)) return lines.Select(l => l.OrderBy(r => r.Box.X).Select(r => new Cell(r, columns.FindIndex(c => c.Contains(r)))).ToList());
            return columns.SelectMany(Read);
        }
        // One below the other. The widest gap first: under a title there are often columns.
        var parts = Parts(rows, r => r.Box.Y, r => r.Box.Bottom, -em * 0.3);
        if (parts.Count < 2) return rows.OrderBy(r => r.Box.MidY).ThenBy(r => r.Box.X).Select(r => new List<Cell> { new(r, 0) });
        var cut = Enumerable.Range(1, parts.Count - 1).MaxBy(i => Math.Round((parts[i].Min(r => r.Box.Y) - parts[i - 1].Max(r => r.Box.Bottom)) / em, 1));
        return Read([.. parts[..cut].SelectMany(p => p)]).Concat(Read([.. parts[cut..].SelectMany(p => p)]));
    }

    /// Groups with at least `gap` between them.
    private static List<List<StrokeText.Row>> Parts(List<StrokeText.Row> rows, Func<StrokeText.Row, double> from, Func<StrokeText.Row, double> to, double gap)
    {
        List<List<StrokeText.Row>> parts = [];
        var end = double.NegativeInfinity;
        foreach (var row in rows.OrderBy(from))
        {
            if (from(row) - end >= gap) parts.Add([]);
            parts[^1].Add(row);
            end = Math.Max(end, to(row));
        }
        return parts;
    }

    /// Cells stand in lines across the columns, and most of them do not fill their column. Columns of prose do.
    private static bool IsTable(List<List<StrokeText.Row>> lines, List<List<StrokeText.Row>> columns)
    {
        var shared = lines.Count(l => l.Count > 1);
        if (shared < 2 || shared < lines.Count * 0.6) return false;
        var isProse = lines.Count >= 4 && columns.TrueForAll(c =>
        {
            var width = c.Max(r => r.Box.Right) - c.Min(r => r.Box.X);
            return c.Count >= 4 && width > c[0].Height * 7 && c.Count(r => r.Box.Width > width * 0.8) >= c.Count * 0.6;
        });
        return !isProse;
    }
}
