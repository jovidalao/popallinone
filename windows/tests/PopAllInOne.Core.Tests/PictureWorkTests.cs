using System.Drawing;

namespace PopAllInOne.Tests;

/// Marks on a screenshot, the stack of screenshots, and a translation written into one.
public sealed class PictureWorkTests : IDisposable
{
    private readonly Sandbox home = new();
    public void Dispose() => home.Dispose();

    private static void Hint(string part, MarkEditor editor) => Check.In(AppLanguage.English, () => Assert.Contains(part, editor.Hint));
    private static SensitiveRegion Email(double x, double y) => new(SensitiveKind.Email, new(x, y, 0.2, 0.2));

    // MARK: Marks

    [Fact]
    public void LabelsStayInsideThePictureAndBoxesAreHitOnTheirLineOnly()
    {
        Mark edge = new(MarkTool.Text, new(0.99, 1), new(0.99, 1), "请点击这里继续");
        var label = MarkShape.Label(edge, 400, 200, 3.5);
        Assert.True(label is { X: >= 0, Y: >= 0, Right: <= 400, Bottom: <= 200, Width: > 80 });
        Mark box = new(MarkTool.Box, new(0.1, 0.1), new(0.6, 0.6));
        Assert.True(MarkShape.Hits(box, new(40, 60), 400, 200, 3.5));
        Assert.False(MarkShape.Hits(box, new(140, 70), 400, 200, 3.5));
        Assert.True(MarkShape.Hits(new(MarkTool.Box, new(0.1, 0.1), new(0.12, 0.12)), new(44, 22), 400, 200, 3.5)); // nothing fits into this one
        Mark arrow = new(MarkTool.Arrow, new(0, 0), new(1, 1));
        Assert.True(MarkShape.Hits(arrow, new(200, 100), 400, 200, 3.5));
        Assert.False(MarkShape.Hits(arrow, new(300, 40), 400, 200, 3.5));
        var corners = MarkShape.Arrow(new(0, 0), new(100, 0), 4);
        Assert.Equal(new(100, 0), corners[3]);
        Assert.Equal(corners[2].Y, -corners[4].Y, 6);
    }

    [Fact]
    public void TheEditorCoversWhatWasFoundAndUndoesInSteps()
    {
        var editor = new MarkEditor(new Pixels(400, 200), [Email(0, 0), Email(0.5, 0.5)]);
        void Click(double x, double y) => editor.Click(new(x, y), 400, 200);
        Assert.Equal((MarkTool.Mask, 2, 2, false), (editor.Tool, editor.Marks.Count, editor.Found, editor.HasOwnMarks));
        Hint("2 covered", editor);
        Click(20, 20);
        Assert.Single(editor.Marks); // a click takes a cover off
        editor.Undo();
        editor.Undo();
        Assert.Empty(editor.Marks); // all covers go in one step
        Assert.False(editor.CanUndo);

        editor.Tool = MarkTool.Number;
        foreach (var x in new[] { 50, 150, 250 }) Click(x, 100);
        Click(150, 100);
        Assert.Equal([50 / 400.0, 250 / 400.0], editor.Marks.Select(m => m.From.X));
        Assert.Equal(["1", "2"], editor.Marks.Select(m => MarkShape.TextOf(m, editor.Marks)));
        Assert.True(editor.HasOwnMarks);

        editor.Tool = MarkTool.Text;
        Click(200, 40);
        editor.Typed = " here ";
        Assert.False(editor.CanUndo);
        editor.Tool = MarkTool.Arrow;
        Assert.Equal("here", editor.Marks[^1].Text); // changing the tool keeps the text
        Assert.Null(editor.Drawn(new(0, 0), new(5, 5), 400, 200));
        Assert.NotNull(editor.Drawn(new(0, 0), new(90, 0), 400, 200)); // a level arrow has no height

        // A label is moved by dragging and changed by clicking.
        editor.Tool = MarkTool.Text;
        var label = editor.Movable(new(204, 40), 400, 200)!;
        editor.Move(label.Moved(0.1, 0.1));
        Assert.Equal((0.6, 0.3), (Math.Round(editor.Marks[^1].From.X, 3), Math.Round(editor.Marks[^1].From.Y, 3)));
        Click(244, 60);
        Assert.Equal(("here", 2), (editor.Typed, editor.Marks.Count));
        editor.DropTyping();
        Assert.Null(editor.TypingAt);
        editor.Undo();
        Assert.Equal(3, editor.Marks.Count);

        Assert.Equal(MarkTool.Text, new MarkEditor(new Pixels(40, 20), []).Tool); // the last tool comes back
        Assert.Equal(MarkTool.Mask, new MarkEditor(new Pixels(40, 20), [Email(0, 0)]).Tool);
    }

    [Fact]
    public async Task WhatCouldNotBeCheckedIsSaid()
    {
        var (lines, faces, codes) = (Sight.ReadLines, Sight.FindFaces, Sight.FindCodes);
        try
        {
            Sight.ReadLines = (_, _) => throw new InvalidOperationException();
            var editor = new MarkEditor(new Pixels(40, 20), null);
            Hint("Looking", editor);
            await editor.Look(TestContext.Current.CancellationToken);
            Assert.Equal((0, true), (editor.Found, editor.CouldNotLook));
            Hint("by hand", editor);

            Sight.ReadLines = (_, _) => Task.FromResult<IReadOnlyList<OcrLine>>([new("mail me@example.com", new(0.1, 0.1, 0.8, 0.2), [])]);
            Sight.FindFaces = (_, _) => Task.FromResult<IReadOnlyList<Box>>([]);
            Sight.FindCodes = _ => [];
            editor = new(new Pixels(400, 200), null);
            await editor.Look(TestContext.Current.CancellationToken);
            Assert.Equal((1, 1, MarkTool.Box), (editor.Found, editor.Marks.Count, editor.Tool));
        }
        finally { (Sight.ReadLines, Sight.FindFaces, Sight.FindCodes) = (lines, faces, codes); }
    }

    [Fact]
    public void ADrawingIsLaidOverThePicture()
    {
        var picture = new Pixels(3, 1).OnWhite();
        var drawing = new Pixels(3, 1);
        new byte[] { 0, 0, 255, 255, /* half black */ 0, 0, 0, 128 }.CopyTo(drawing.Data, 0);
        picture.Put(drawing);
        Assert.Equal([0, 0, 255, 255, 127, 127, 127, 255, 255, 255, 255, 255], picture.Data);
        Assert.Throws<ArgumentException>(() => picture.Put(new(2, 1)));
    }

    // MARK: The stack

    [Fact]
    public void ScreenshotsWaitBehindTheNewestOne()
    {
        Capture Shot(string path) => new() { Source = CaptureSource.BrushLasso, ImagePath = path };
        var stack = new PictureStack();
        var all = Enumerable.Range(0, PictureStack.Most).Select(i => Shot($"{i}.png")).ToList();
        foreach (var shot in all) Assert.Null(stack.Add(shot));
        Assert.Equal(all[^1], stack.Current);
        Assert.False(stack.Step(-1));
        Assert.True(stack.Step(1));
        Assert.Equal(all[^2], stack.Current);
        var newest = Shot("new.png");
        Assert.Equal(all[0], stack.Add(newest)); // the oldest one goes
        Assert.Equal((newest, PictureStack.Most), (stack.Current, stack.Count));
        Assert.Null(stack.Add(newest with { QrCode = "x" })); // the same one again takes its own place
        Assert.Equal(("x", PictureStack.Most), (stack.Current!.QrCode, stack.Count));

        stack.Step(1);
        var shown = stack.Current!;
        stack.Close(newest.Id); // one before it
        Assert.Equal(shown, stack.Current);
        stack.Close(shown.Id);
        Assert.Equal(all[^2], stack.Current);
        Assert.True(stack.Edit(i => i.ImagePath == all[^2].ImagePath, i => i with { ImagePath = "covered.png" }));
        Assert.Equal("covered.png", stack.Current!.ImagePath);
        Assert.False(stack.Edit(i => i.ImagePath == all[5].ImagePath, i => i));
        while (stack.Current is { } next) stack.Close(next.Id);
        Assert.Equal(0, stack.Count);
    }

    // MARK: Translation

    [Fact]
    public void LinesOfAScreenshotBecomeParagraphs()
    {
        static OcrLine Line(string text, double x, double y, double width) => new(text, new(x, y, width, 20), []);
        var isWord = Spelling.IsWord;
        Spelling.IsWord = w => w is "generation" or "tion";
        try
        {
            Assert.Equal([
                "Sleeper trains were written off as slow. A new generation is choosing them again.", "Tickets open six months ahead, and the cheapest beds are gone within days.",
                "Settings", "Privacy", "• Earplugs and a mask", "• A water bottle"
            ], PictureTranslation.Paragraphs([
                Line("Sleeper trains were written off as slow. A new genera-", 50, 100, 400), Line("Tickets open six months ahead, and the cheapest", 550, 102, 400),
                Line("tion is choosing them again.", 50, 128, 210), Line("beds are gone within days.", 550, 130, 220),
                Line("Settings", 50, 300, 80), Line("Privacy", 50, 326, 70), Line("• Earplugs and a mask", 50, 400, 200), Line("• A water bottle", 50, 426, 160), Line("12:45", 50, 500, 60)
            ]).Select(p => p.Text));
        }
        finally { Spelling.IsWord = isWord; }
    }

    [Fact]
    public async Task ParagraphsStayInPlaceWhenTheEngineLosesALine()
    {
        List<string> requests = [];
        var result = await PictureTranslation.Translate(["a", "b", "c", "d"], text =>
        {
            requests.Add(text);
            return Task.FromResult(text == "a\nb\nc\nd" ? "A B\nC\nD" : text.ToUpperInvariant());
        });
        Assert.Equal(["A", "B", "C", "D"], result);
        Assert.Equal(["a\nb\nc\nd", "a\nb", "c\nd"], requests);
        Assert.Equal(["X Y"], await PictureTranslation.Translate(["x"], _ => Task.FromResult("X\nY")));
    }

    /// With the real recognition. How it looks once written is checked on Windows, where it is drawn.
    [Fact]
    public async Task ATranslationTakesThePlaceOfTheOldText()
    {
        TestPng.Use();
        var picture = TestPng.ReadFile(Path.Combine(PluginTests.Root(), "windows", "tests", "PopAllInOne.Core.Tests", "Pages", "translate@1.png"));
        var paragraphs = PictureTranslation.Paragraphs(await TextScanner.Shared.Read(picture, TestContext.Current.CancellationToken));
        Assert.Equal(["Die Sitzung beginnt um drei Uhr", "Invoice 2041", "Weiter"], paragraphs.Select(p => p.Text).Order());
        var (cleaned, pieces) = PictureTranslation.Plan(picture, paragraphs, [.. paragraphs.Select(p => p.Text[0] switch { 'D' => "The meeting begins at three", 'W' => "Continue", _ => p.Text })]);
        Assert.Equal(2, pieces.Count); // the number of the invoice stays as it is
        var (sentence, button) = (pieces.Single(p => p.Text[0] == 'T'), pieces.Single(p => p.Text[0] == 'C'));
        Assert.All(pieces, p => Assert.InRange(p.Size, 28, 36)); // it was 32
        Assert.Equal((PictureTranslation.Side.Left, PictureTranslation.Side.Middle), (sentence.Side, button.Side));
        Assert.InRange(button.Box.MidX, 163, 177);
        Assert.InRange(sentence.Box.X, 34, 46);
        Assert.True(button.Ink is { R: > 230, G: > 230, B: > 230 } && sentence.Ink is { R: < 60, G: < 60, B: < 60 });
        Color At(int x, int y) { var p = cleaned.Row(y).Slice(x * 4, 4); return Color.FromArgb(p[2], p[1], p[0]); }
        for (var x = 45; x < 500; x += 3) for (var y = 62; y < 100; y += 3) Assert.Equal(Color.FromArgb(255, 255, 255), At(x, y));
        for (var x = 60; x < 280; x += 3) for (var y = 300; y < 350; y += 3) Assert.Equal(At(50, 330), At(x, y));
        Assert.Equal(picture.Row(330)[(600 * 4)..(840 * 4)].ToArray(), cleaned.Row(330)[(600 * 4)..(840 * 4)].ToArray());
    }
}
