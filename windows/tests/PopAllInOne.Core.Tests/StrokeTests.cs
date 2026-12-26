using static PopAllInOne.StrokeText;

namespace PopAllInOne.Tests;

/// What a hand-drawn line takes: strokes over pages whose characters have known places. In pixels, at 200 %.
public class StrokeTests
{
    private const double Radius = 26;

    /// Every character as wide as it is in most typefaces: half of the height for Latin, all of it for Chinese.
    private sealed record Page(string[] Lines, double Em, double Pitch)
    {
        private const double Left = 180, Top = 120;
        private double Width(char c) => c >= 0x2E80 ? Em : c is ' ' or 'i' or 'l' or '.' or ',' or '\'' or '/' or ':' or '-' or 't' ? Em * 0.3 : c is 'm' or 'w' or 'M' ? Em * 0.85 : Em * 0.55;
        public double X(int line, int at) => Left + Lines[line][..at].Sum(Width);
        public double Middle(int line) => Top + Pitch * (line + 0.5);
        public double Below(int line) => Middle(line) + Em * 0.45;
        public (double From, double To) Span(int line, string text) => Lines[line].IndexOf(text, StringComparison.Ordinal) is var at ? (X(line, at), X(line, at + text.Length)) : default;
        public List<Row> Rows() => StrokeText.Rows(Lines.Select((text, i) =>
        {
            Box Of(int c) => Box.Between(X(i, c), Middle(i) - Em * 0.45, X(i, c + 1), Middle(i) + Em * 0.45);
            return new OcrLine(text, Of(0).Union(Of(text.Length - 1)), [.. Enumerable.Range(0, text.Length).Select(Of)]);
        }));
    }

    private static readonly Page English = new(["Good tools disappear while you work, and you only notice them", "when something goes wrong. A highlighter should mark the words", "you meant, not every letter that happened to sit under the pen,", "because nobody draws a perfectly straight line with a mouse.", "Visit the project website for details about the next release."], 26, 36);
    private static readonly Page Chinese = new(["今天天气很好，我们一起去公园看樱花，顺便买一些水果回家。", "他说这个项目现在完成了大部分工作，剩下的只是测试和发布。", "如果你在屏幕上划一条线，软件应该明白你想要的是哪几个字。", "很多人用鼠标画线的时候手会抖，所以不能要求每一笔都很直。", "最后请把会议记录发给所有同事，并且提醒大家明天上午开会。"], 30, 52);
    private static readonly Page Mixed = new(["Open https://github.com/apple/swift-collections for source", "下载 Swift 6.2 之后运行 build.sh，再打开 Xcode 看看。", "price is $1,299.00 (incl. GST), well-known don't"], 30, 48);

    private static List<Spot> Line(double x0, double y0, double x1, double y1) => Strokes.Dense([new(x0, y0), new(x1, y1)]);
    private static List<Spot> Across(Page page, int line, string text, double late = 4, double early = 4) => page.Span(line, text) is var (a, b) ? Line(a + late, page.Middle(line), b - early, page.Middle(line)) : [];
    private static string Taken(List<Row> rows, IReadOnlyList<Spot> stroke, bool exact = false) => Choose(rows, stroke, Radius, exact).Text;
    private static string Bare(string text) => string.Concat(text.Where(c => !char.IsWhiteSpace(c) && !char.IsPunctuation(c)));

    // MARK: Lines and loops

    [Fact]
    public void ALineIsNotALoop()
    {
        Assert.False(Strokes.IsLoop([.. Enumerable.Range(0, 31).Select(i => new Spot(100 + i * 8, 200 + Math.Sin(i * 0.4) * 2))]));
        // Back and forth.
        Assert.False(Strokes.IsLoop([.. Line(100, 220, 300, 220), .. Line(300, 205, 110, 205), .. Line(110, 190, 290, 190)]));
        List<Spot> Loop(double rx, double ry, int parts) => [.. Enumerable.Range(0, parts + 1).Select(i => i / (double)parts * Math.PI * 2.05).Select(a => new Spot(400 + Math.Cos(a) * rx, 300 + Math.Sin(a) * ry))];
        Assert.True(Strokes.IsLoop(Loop(95, 70, 32)));
        Assert.True(Strokes.IsLoop(Loop(120, 14, 36))); // around a single line of text
        var bounds = Strokes.Bounds(Loop(95, 70, 32));
        Assert.Equal(190, bounds.Width, 1.0);
        Assert.Equal(140, bounds.Height, 1.0);
        Assert.False(Strokes.IsLoop([]));
        Assert.False(Strokes.IsLoop([new(5, 5)]));
        Assert.True(Strokes.Encloses(Loop(95, 70, 32), new(400, 300)));
        Assert.False(Strokes.Encloses(Loop(95, 70, 32), new(400, 380)));
    }

    // MARK: Words

    [Fact]
    public void WordsAreFoundInEveryLanguage()
    {
        static string[] Of(string text) => [.. WordBreaks.In(text).Select(w => text[w])];
        Assert.Equal(["Hello", "don't", "3.14"], Of("Hello, don't 3.14!"));
        var chinese = Of("我们一起去公园看樱花。");
        Assert.Contains("公园", chinese);
        Assert.Contains("我们", chinese);
        Assert.DoesNotContain("。", chinese);
        Assert.Equal("我们一起去公园看樱花", string.Concat(chinese));
        Assert.Empty(Of(""));
        Assert.Empty(Of(" ，"));
    }

    [Fact]
    public void StrokesWithOneClearAnswer()
    {
        var (page, rows) = (Mixed, Mixed.Rows());
        Assert.Equal("apple/swift", Taken(rows, Across(page, 0, "apple/swift")));
        Assert.Equal("https://github.com/apple/swift-collections", Taken(rows, Across(page, 0, "https://github.com/apple/swift-collections", 18, 24)));
        Assert.Equal("source", Taken(rows, Across(page, 0, "source", late: 28))); // started late
        Assert.Equal("build.sh", Taken(rows, Across(page, 1, "build.sh", early: -4))); // went a little too far
        Assert.Equal("$1,299.00", Taken(rows, Across(page, 2, "$1,299.00")));
        Assert.Equal("known", Taken(rows, Across(page, 2, "known", 28, 28))); // a dash on the word
        Assert.Equal("载", Taken(rows, Across(page, 1, "载"))); // one character of a word
        Assert.Equal("well-known", Taken(rows, [.. Enumerable.Reverse(Across(page, 2, "well-known"))])); // from right to left
        Assert.Equal("", Taken(rows, Line(1300, 160, 1600, 160))); // beside the text
        Assert.Equal("price is", Taken(rows, Line(180, page.Below(2) + 26, page.Span(2, "is").To, page.Below(2) + 28))); // well under the last line
        Assert.Equal("ource", Taken(rows, Across(page, 0, "ource"), exact: true)); // no whole words
        var (a, b) = page.Span(1, "之后运行");
        Assert.Equal("之后运行", Taken(rows, [.. Enumerable.Range(0, 41).Select(i => i / 40.0 * 2 * Math.PI).Select(t => new Spot((a + b) / 2 + Math.Cos(t) * ((b - a) / 2 + 8), page.Middle(1) + Math.Sin(t) * 28))])); // a loop, where circling reads text
        Assert.Equal(Pick.None, Choose([], Line(0, 0, 100, 0), Radius));
        Assert.Equal(Pick.None, Choose(rows, [new(200, 200)], Radius));
    }

    /// Shaky strokes on closely set lines: through the text, under it, back and forth, over several lines.
    [Fact]
    public void ShakyStrokesTakeTheWordsTheyWereMeantFor()
    {
        var random = new Random(7);
        double R(double most) => (random.NextDouble() * 2 - 1) * most;
        List<Spot> Hand(double x0, double y0, double x1, double y1)
        {
            var n = Math.Max(6, (int)(new Spot(x0, y0).DistanceTo(new(x1, y1)) / 12));
            var (phase, waves) = (R(3), 1 + Math.Abs(R(1.5)));
            return [.. Enumerable.Range(0, n + 1).Select(i => i / (double)n).Select(t => new Spot(x0 + (x1 - x0) * t + R(1), y0 + (y1 - y0) * t + Math.Sin(t * Math.PI * waves + phase) * 4 + R(0.8)))];
        }
        foreach (var page in new[] { English, Chinese })
        {
            var rows = page.Rows();
            Dictionary<string, (int Right, int All)> score = [];
            void Expect(string kind, string wanted, List<Spot> stroke)
            {
                var (right, all) = score.GetValueOrDefault(kind);
                score[kind] = (right + (Bare(Taken(rows, stroke)) == Bare(wanted) ? 1 : 0), all + 1);
                Assert.False(Strokes.IsLoop(Strokes.Dense([.. stroke.Select(p => new Spot(p.X / 2, p.Y / 2))], 5)), kind);
            }
            for (var k = 0; k < 40; k++)
            {
                var i = random.Next(5);
                var words = rows[i].Words;
                int a = random.Next(words.Count), b = Math.Min(words.Count - 1, a + random.Next(4));
                var (x0, x1) = (page.X(i, words[a].Start.Value), page.X(i, words[b].End.Value));
                var slip = Math.Min(10, Math.Min(page.X(i, words[a].End.Value) - x0, x1 - page.X(i, words[b].Start.Value)) * 0.35);
                var wanted = page.Lines[i][words[a].Start.Value..words[b].End.Value];
                List<Spot> Run(double y, double tilt) => Hand(x0 + R(slip), y + R(tilt), x1 + R(slip), y + R(tilt));
                Expect("through", wanted, Run(page.Middle(i), 6));
                Expect("under", wanted, Run(page.Below(i) + 5, 3));
                Expect("back and forth", wanted, [.. Run(page.Middle(i), 4), .. Enumerable.Reverse(Run(page.Middle(i), 4)), .. Run(page.Middle(i), 4)]);
            }
            for (var k = 0; k < 20; k++)
            {
                int i = random.Next(3), j = i + 1 + random.Next(2);
                Range from = rows[i].Words[2], to = rows[j].Words[4];
                var wanted = page.Lines[i][from.Start.Value..] + string.Concat(page.Lines[(i + 1)..j]) + page.Lines[j][..to.End.Value];
                List<Spot> painted = [];
                for (var l = i; l <= j; l++)
                    painted.AddRange(Hand(l == i ? page.X(i, from.Start.Value) + 4 : page.X(l, 0) + R(16), page.Middle(l) + R(4), l == j ? page.X(j, to.End.Value) - 4 : page.X(l, page.Lines[l].Length) + R(20), page.Middle(l) + R(4)));
                Expect("line by line", wanted, painted);
                Expect("beside the lines", string.Concat(page.Lines[i..(j + 1)]), Hand(page.X(0, 0) - 20, page.Middle(i) - 10, page.X(0, 0) - 20, page.Middle(j) + 10));
            }
            Assert.All(score, s => Assert.True(s.Value.Right >= s.Value.All * 0.9, $"{s.Key}: {s.Value}"));
        }
    }

    // MARK: Rows

    [Fact]
    public void LabelsOnOneLineSelectLikeText()
    {
        static OcrLine Label(string text, double x, double y) => new(text, new(x, y, text.Length * 24, 24), [.. text.Select((_, i) => new Box(x + i * 24, y, 24, 24))]);
        // The places on one line differ by a pixel or two.
        var rows = Rows([Label("提问", 100, 101), Label("图片", 200, 99), Label("固定最右", 300, 102), Label("旁边", 600, 100), Label("收藏", 100, 200), Label("链接", 200, 202), Label("文字", 300, 199)]);
        Assert.Equal(7, rows.Count);
        var whole = Choose(rows, Line(102, 112, 394, 114), Radius);
        Assert.Equal("提问 图片 固定最右", whole.Text);
        Assert.Equal(396, whole.Boxes[^1].Right, 1.0);
        Assert.Equal("提问 图片 固定", Between(rows, whole.Start, CaretAt(new(349, 112), rows)!.Value).Text);
        Assert.Equal("图片 固定最右\n收藏 链接", Between(rows, CaretAt(new(200, 112), rows)!.Value, CaretAt(new(248, 212), rows)!.Value).Text); // without the next column
        Assert.Null(CaretAt(new(0, 0), []));
    }

    [Fact]
    public void PiecesOfALineComeTogetherWithTheirSpace()
    {
        static OcrLine Piece(string text, double x) => new(text, new(x, 50, text.Length * 10, 20), [.. text.Select((_, i) => new Box(x + i * 10, 50, 10, 20))]);
        Assert.Equal("see the docs here", Assert.Single(Rows([Piece("here", 171), Piece("see the", 50), Piece("docs", 125)])).Text);
        Assert.Equal("中文链接", Assert.Single(Rows([Piece("中文", 50), Piece("链接", 72)])).Text); // no space inside Chinese
        Assert.Equal(2, Rows([Piece("left", 50), Piece("right", 150)]).Count);
        // Without the places of its characters a line is shared out evenly.
        var row = Assert.Single(Rows([Piece("abcd", 0) with { Characters = [] }]));
        Assert.Equal(20, row.Boxes[2].X);
        Assert.Empty(Rows([Piece("  ", 0)]));
    }

    [Fact]
    public void AColumnOfATableAndAcrossIt()
    {
        static OcrLine Cell(string text, double x, double y) => new(text, new(x, y, text.Length * 14, 28), [.. text.Select((_, i) => new Box(x + i * 14, y, 14, 28))]);
        var rows = Rows([Cell("Apples", 180, 120), Cell("12.50", 500, 120), Cell("Fresh", 820, 120), Cell("Pears", 180, 172), Cell("8.20", 510, 172), Cell("Ripe", 820, 172), Cell("Plums", 180, 224), Cell("19.00", 500, 224), Cell("Sweet", 820, 224)]);
        Assert.Equal("12.50\n8.20\n19.00", Taken(rows, Line(535, 122, 535, 250)));
        Assert.Equal("Pears 8.20 Ripe", Taken(rows, Line(176, 186, 876, 192)));
    }

    /// Moving an end by hand goes character by character, past where the stroke was, and onto other lines.
    [Fact]
    public void AnEndMovesInTheOrderOfReading()
    {
        var (page, rows) = (Chinese, Chinese.Rows());
        Caret At(int line, int c) => CaretAt(new(page.X(line, c), page.Middle(line)), rows)!.Value;
        Assert.Equal("公园", Between(rows, At(0, 12), At(0, 14)).Text);
        Assert.Equal("公园", Between(rows, At(0, 14), At(0, 12)).Text); // the ends may cross
        Assert.Equal("回家。\n他说", Between(rows, At(0, 25), At(1, 2)).Text);
        Assert.Equal("", Between(rows, At(0, 5), At(0, 5)).Text);
    }

    [Fact]
    public void ACharacterOfTwoUnitsStaysWhole()
    {
        const string text = "a😀b";
        Box[] boxes = [new(0, 0, 10, 20), new(10, 0, 20, 20), new(10, 0, 20, 20), new(30, 0, 10, 20)];
        var rows = Rows([new(text, new(0, 0, 40, 20), boxes)]);
        Assert.Equal("😀", Taken(rows, Line(12, 10, 28, 10)));
        Assert.Equal("a😀", Between(rows, new(0, 0), CaretAt(new(30, 10), rows)!.Value).Text);
    }
}
