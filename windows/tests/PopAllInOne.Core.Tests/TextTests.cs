using System.Globalization;

namespace PopAllInOne.Tests;

public class TextTests
{
    private static ContentAnalysis Analyze(string text) => ContentDetector.Analyze(text);
    private static void In(AppLanguage language, Action body) => WithLanguage(language, () => { body(); return 0; });

    [Fact]
    public void WebAddressesAreToldFromFileNames()
    {
        Assert.Equal("https://icons.kubai.design/icons/", Analyze("https://icons.kubai.design/icons/").Url?.AbsoluteUri);
        Assert.Equal("https://github.com/kubai087/kubai-icons", Analyze("github.com/kubai087/kubai-icons").Url?.AbsoluteUri);
        Assert.Equal("http://localhost:3000/api", Analyze("localhost:3000/api").Url?.AbsoluteUri);
        foreach (var text in new[] { "AppSettings.swift", "Program.cs", "1.0.com", "hello@popallinone.dev", @"C:\Users\me\site.com", "one two.com" }) Assert.Null(Analyze(text).Url);
        Assert.Equal("hello@popallinone.dev", Analyze("mailto:hello@popallinone.dev").Email);
    }

    [Fact]
    public void SeveralLinksOpenTogether()
    {
        static string[] Links(string text) => [.. Analyze(text).Links.Select(u => u.AbsoluteUri)];
        Assert.Equal(["https://a.example/1", "http://b.example/2"], Links("看这两个：https://a.example/1 和 http://b.example/2，谢谢 https://a.example/1"));
        Assert.Empty(Links("only https://a.example/1 here"));
        Assert.Empty(Links("main.swift README.md index.html"));
        Assert.Empty(Links(string.Join('\n', Enumerable.Range(1, 30).Select(i => $"https://a.example/{i}")))); // never thirty tabs at once
    }

    [Fact]
    public void NumbersAreToldApart()
    {
        Assert.Equal("+86 138-0013-8000", Analyze("+86 138-0013-8000").Phone);
        Assert.Equal("13800138000", Analyze("13800138000").Phone);
        var date = Analyze("2026-12-16");
        Assert.Null(date.Phone);
        Assert.Null(date.MathResult); // not 2026 minus 12 minus 16
        var seconds = Analyze("1735689600");
        Assert.Equal(DateTimeOffset.FromUnixTimeSeconds(1735689600), seconds.Timestamp);
        Assert.Null(seconds.Phone);
        Assert.False(seconds.TimestampIsIso);
        Assert.Equal(DateTimeOffset.FromUnixTimeMilliseconds(1735689600123), Analyze("1735689600123").Timestamp);
        Assert.True(Analyze("2026-12-16T01:15:00Z").TimestampIsIso);
        Assert.Equal(new DateTimeOffset(2026, 12, 16, 1, 15, 0, TimeSpan.FromHours(8)), Analyze("2026-12-16T01:15:00.000+08:00").Timestamp);
        Assert.Null(Analyze("2026-12-16T01:15:00").Timestamp); // without a zone it is not one moment
    }

    [Fact]
    public void PathsMustExistAndNeverTouchTheNetwork()
    {
        var folder = Path.TrimEndingDirectorySeparator(Path.GetTempPath());
        Assert.Equal(folder, Analyze(folder).LocalPath);
        Assert.True(Analyze(folder).IsFolder);
        Assert.Equal((Environment.ProcessPath, false), (Analyze(Environment.ProcessPath!).LocalPath, Analyze(Environment.ProcessPath!).IsFolder));
        Assert.Equal(folder, Analyze($"\"{folder}\"").LocalPath);
        Assert.Null(Analyze(Path.Combine(folder, "nonexistent_pop_path_99999")).LocalPath);
        // Windows would sign in to that server only to answer whether the file exists.
        var started = System.Diagnostics.Stopwatch.StartNew();
        foreach (var path in new[] { @"\\10.255.255.1\share\a.txt", "//10.255.255.1/share/a.txt", "file://10.255.255.1/share/a.txt", @"\\?\UNC\10.255.255.1\share" }) Assert.Null(Analyze(path).LocalPath);
        Assert.True(started.ElapsedMilliseconds < 2000);
    }

    [Theory]
    [InlineData("#5393FF", "#5393FF", "rgb(83, 147, 255)")]
    [InlineData("#abc", "#AABBCC", "rgb(170, 187, 204)")]
    [InlineData("#00000080", "#00000080", "rgba(0, 0, 0, 0.50)")]
    [InlineData("rgb(255, 128, 0)", "#FF8000", "rgb(255, 128, 0)")]
    [InlineData("rgb(255 128 0 / 50%)", "#FF800080", "rgba(255, 128, 0, 0.50)")]
    [InlineData("hsl(120, 100%, 50%)", "#00FF00", "rgb(0, 255, 0)")]
    public void Colors(string text, string hex, string rgb)
    {
        var color = Analyze(text).Color;
        Assert.Equal(hex, color?.Hex);
        Assert.Equal(rgb, color?.Rgb);
    }

    [Fact]
    public void OklchAndBrokenColors()
    {
        Assert.Equal("oklch(62.8% 0.258 29.2)", DetectedColor.Of(1, 0, 0).Oklch);
        Assert.Equal("oklch(100.0% 0.000 0.0)", DetectedColor.Of(1, 1, 1).Oklch);
        Assert.Equal("oklch(0.0% 0.000 0.0 / 0.50)", DetectedColor.Of(0, 0, 0, 0.5).Oklch);
        Assert.Equal("hsl(218, 100%, 66%)", DetectedColor.Of(83 / 255.0, 147 / 255.0, 1).Hsl);
        Assert.Equal("#000080", DetectedColor.Of(double.NaN, double.PositiveInfinity, 0.5, double.NaN).Hex);
        Assert.Null(Analyze("hsl(0,nan%,50%)").Color);
        Assert.Null(Analyze("#ggg").Color);
        Assert.Null(Analyze("rgb(300, 0, 0)").Color);
    }

    [Theory]
    [InlineData("(1920 - 120) / 4 + 42", "492")]
    [InlineData("2^10 + sqrt(144)", "1036")]
    [InlineData("-2^2", "-4")]
    [InlineData("2^-3", "0.125")]
    [InlineData("1,234 + 66", "1300")]
    [InlineData("200 * 15%", "30")]
    [InlineData("3 × 4 ÷ 2", "6")]
    [InlineData("1 / 3", "0.333333")]
    [InlineData("1 / 10000000000", "1e-10")]
    [InlineData("12345678 * 99999999999", "1.23457e+18")]
    [InlineData("1,2 + 3", null)]
    [InlineData("42", null)]
    [InlineData("10 / 0", null)]
    [InlineData("10 +", null)]
    [InlineData("- 10", null)]
    [InlineData("exit(1) + 2", null)]
    public void Math(string text, string? result) =>
        Assert.Equal(result, Analyze(text).MathResult);

    [Fact]
    public void DeepBracketsDoNotOverflowTheStack() => Assert.Null(SafeMath.Evaluate(new string('(', 78) + "1+"));

    [Fact]
    public void CronInWords()
    {
        In(AppLanguage.English, () =>
        {
            Assert.Equal("Weekdays at 09:00", Analyze("0 9 * * 1-5").Cron);
            Assert.Equal("Every 5 min", Analyze("*/5 * * * *").Cron);
            Assert.Equal("Daily at 23:05", Analyze("5 23 * * *").Cron);
            Assert.Equal("Day 1 monthly at 00:00", Analyze("0 0 1 * *").Cron);
        });
        In(AppLanguage.SimplifiedChinese, () =>
        {
            Assert.Equal("工作日 09:00", Analyze("0 9 * * 1-5").Cron);
            Assert.Equal("每 5 分钟", Analyze("*/5 * * * *").Cron);
            Assert.Equal("每周日 08:30", Analyze("30 8 * * 0").Cron);
        });
        Assert.Null(Analyze("99 9 * * 1-5").Cron);
        Assert.Null(Analyze("one two three four five").Cron);
    }

    [Fact]
    public void JsonTokensAndEncodedText()
    {
        Assert.Equal("{\n  \"b\": 2.50,\n  \"a\": \"中文\"\n}", Analyze("{\"b\":2.50,\"a\":\"中文\"}").PrettyJson);
        Assert.Null(Analyze("{not json}").PrettyJson);
        Assert.Null(Analyze("[1, 2").PrettyJson);
        var jwt = Analyze("eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiIxMjM0NTYiLCJuYW1lIjoiUG9wQWxsSW5PbmUiLCJpYXQiOjE3MzU2ODk2MDB9.signature").DecodedJwt;
        Assert.Contains("PopAllInOne", jwt);
        Assert.Contains("`iat`", jwt);
        Assert.Null(Analyze("eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.!!!.signature").DecodedJwt);
        Assert.Equal("Hello PopAllInOne!", Analyze("SGVsbG8gUG9wQWxsSW5PbmUh").DecodedBase64);
        Assert.Null(Analyze("SmartContentDetector").DecodedBase64);
        Assert.Equal("你好 Swift", Analyze("%E4%BD%A0%E5%A5%BD%20Swift").DecodedUrl);
        Assert.Null(Analyze("100%25 and %FF%FE").DecodedUrl); // not UTF-8
        Assert.Null(Analyze("50% off and 20% more").DecodedUrl);
    }

    [Fact]
    public void CodeCommandsAndNames()
    {
        Assert.True(Analyze("func greet() -> String {\n    return \"hi\"\n}").IsCode);
        Assert.True(Analyze("运行失败：\nTypeError: x is undefined\n    at main (app.js:3:7)").IsCode);
        Assert.False(Analyze("今天天气很好，我们去公园散步吧。\n明天再说。").IsCode);
        Assert.Equal("git status", Analyze("$ git status").ShellCommand);
        Assert.Equal("winget install Git.Git", Analyze(@"PS C:\Users\me> winget install Git.Git").ShellCommand);
        Assert.Equal("dir /b", Analyze(@"C:\Users\me>dir /b").ShellCommand);
        Assert.Null(Analyze("> a quoted line of text").ShellCommand);
        Assert.Equal("userProfileId", Analyze("user_profile_id").Identifier?.Result);
        Assert.Equal("smart_content_detector", Analyze("SmartContentDetector").Identifier?.Result);
        Assert.Null(Analyze("hello").Identifier);
        Assert.Equal("hello", Analyze("“hello,”").Word);
        Assert.Equal("画蛇添足", Analyze("画蛇添足").Word);
        Assert.Null(Analyze("今天天气真好").Word);
        Assert.Null(Analyze("two words").Word);
        Assert.True(Analyze("在macOS上使用Swift6开发").NeedsPanguSpacing);
    }

    [Fact]
    public void AHugeSelectionDoesNotStall()
    {
        var huge = string.Concat(Enumerable.Repeat("at handler (index.js:12\n", 40_000));
        var started = System.Diagnostics.Stopwatch.StartNew();
        Analyze(huge);
        Assert.True(started.ElapsedMilliseconds < 1500, $"{started.ElapsedMilliseconds} ms");
    }

    [Theory]
    [InlineData("The meeting starts at three.", "en")]
    [InlineData("今天去公园看樱花，人很多。", "zh-Hans")]
    [InlineData("今天下午三點開會，請帶上報告。", "zh-Hant")]
    [InlineData("明日の会議は三時からです。", "ja")]
    [InlineData("오늘 회의는 세 시에 시작합니다.", "ko")]
    [InlineData("Der Zug fährt heute leider nicht pünktlich ab.", "de")]
    [InlineData("Il treno oggi purtroppo non parte in orario.", "it")]
    [InlineData("Le train ne part pas à l'heure aujourd'hui.", "fr")]
    [InlineData("El tren no sale a tiempo hoy, por desgracia.", "es")]
    [InlineData("O trem não sai no horário hoje, infelizmente.", "pt")]
    [InlineData("De trein vertrekt vandaag helaas niet op tijd.", "nl")]
    [InlineData("Поезд сегодня отправляется с опозданием.", "ru")]
    [InlineData("Поїзд сьогодні відправляється із запізненням.", "uk")]
    [InlineData("القطار لا يغادر في الموعد اليوم.", "ar")]
    [InlineData("Hôm nay tàu không khởi hành đúng giờ.", "vi")]
    [InlineData("Bugün tren ne yazık ki zamanında kalkmıyor.", "tr")]
    [InlineData("รถไฟออกไม่ตรงเวลาวันนี้", "th")]
    [InlineData("打开 Settings 页面，点 Save", "zh-Hans")]
    [InlineData("The word 你好 means hello in Chinese", "en")]
    [InlineData("hotel", null)]
    [InlineData("1234 !!", null)]
    public void Languages(string text, string? language) => Assert.Equal(language, LanguageDetector.Detect(text));

    [Fact]
    public void ForeignMeansNotTheUsersLanguage()
    {
        static bool Foreign(string text, string preferred) => ContentDetector.IsForeign(text, LanguageDetector.Detect(text), preferred);
        Assert.True(Foreign("The meeting starts at three.", "zh-Hans-CN"));
        Assert.True(Foreign("hotel", "zh-Hans-CN"));
        Assert.False(Foreign("今天去公园看樱花", "zh-Hans-CN"));
        Assert.False(Foreign("用 Claude Code 写 Swift 代码", "zh-Hans-CN"));
        Assert.True(Foreign("明日の会議は三時からです。", "zh-Hans-CN"));
        Assert.False(Foreign("The meeting starts at three.", "en-US"));
        Assert.True(Foreign("今天去公园看樱花", "en-US"));
        Assert.True(Foreign("Der Zug fährt heute leider nicht pünktlich ab.", "en-US"));
        Assert.False(Foreign("Haus", "de-DE"));
        Assert.False(Foreign("明日の会議は三時からです。", "ja-JP"));
        Assert.True(Foreign("The meeting starts at three.", "ja-JP"));
    }

    [Fact]
    public void Transformations()
    {
        Assert.Equal("HELLO WORLD", TextTransform.Uppercase.Apply("hello world"));
        Assert.Equal("Hello World", TextTransform.TitleCase.Apply("hello WORLD"));
        Assert.Equal("popAllInOne", TextTransform.CamelCase.Apply("pop_all_in_one"));
        Assert.Equal("pop_all_in_one", TextTransform.SnakeCase.Apply("popAllInOne"));
        Assert.Equal("pop-all-in-one-app", TextTransform.KebabCase.Apply("PopAllInOne App"));
        Assert.Equal("在 macOS 上使用 Swift6 开发 PopAllInOne", TextTransform.PanguSpacing.Apply("在macOS上使用Swift6开发PopAllInOne"));
        Assert.Equal("a\nb\nc", TextTransform.SortLines.Apply("b\r\na\r\nc"));
        Assert.Equal("a2\na10", TextTransform.SortLines.Apply("a10\na2"));
        Assert.Equal("x\ny\nz", TextTransform.DeduplicateLines.Apply("x\ny\nx\nz"));
        Assert.Equal("a b\n\nc", TextTransform.CollapseWhitespace.Apply("  a   b \n\n\n\n c\n"));
        Assert.Equal("**重点**", TextTransform.WrapMarkdownBold.Apply("重点"));
        // Never an empty result in place of the selection.
        Assert.Equal("🎉🚀", TextTransform.SnakeCase.Apply("🎉🚀"));
        Assert.Equal("---", TextTransform.KebabCase.Apply("---"));
        Assert.Equal("  ", TextTransform.CollapseWhitespace.Apply("  "));
    }

    [Fact]
    public void Statistics()
    {
        var stats = TextStatistics.Of("你好 Swift 6");
        Assert.Equal((4, 1, 10, 8), (stats.Words, stats.Lines, stats.Characters, stats.CharactersWithoutSpaces));
        Assert.Equal(1, TextStatistics.Of("👨‍👩‍👧").Characters);
        Assert.Equal(0, TextStatistics.Of("").Lines);
        Assert.False(TextStatistics.Of("hello").IsWorthBadge);
        Assert.True(TextStatistics.Of("line one\nline two").IsWorthBadge);
        Assert.True(TextStatistics.Of(new string('字', 20)).IsWorthBadge);
    }

    [Fact]
    public void WrappedLinesAreJoined()
    {
        Assert.Equal("The quick brown fox jumps over it.\n\nNext para", TextTransformations.JoinWrappedLines("The quick brown\n  fox jumps\r\nover it.\n\nNext para"));
        Assert.Equal("今天去公园看樱花，“真美”", TextTransformations.JoinWrappedLines("今天去公园\n看樱花，\n“真美”"));
        Assert.Equal("state-of-the-art", TextTransformations.JoinWrappedLines("state-\nof-the-art"));
        Assert.Equal("Steps:\n- open the lid\n- pour water\n1. boil", TextTransformations.JoinWrappedLines("Steps:\n- open the lid\n- pour water\n1. boil"));
        Assert.Equal("a\tb\nc\td", TextTransformations.JoinWrappedLines("a\tb\nc\td"));
        Assert.True(TextTransformations.LooksHardWrapped("The committee reviewed the\nproposal and approved it."));
        foreach (var text in new[] { "One line only.", "- apples\n- pears\n- plums", "Done.\nNext sentence." }) Assert.False(TextTransformations.LooksHardWrapped(text));
    }

    [Fact]
    public void TextIsCleanedBeforeTranslation()
    {
        Assert.Equal(
            "The quick brown fox jumps over the lazy dog while everyone watches an old film about the history of the printing press. It ends well.\nA new paragraph starts here.",
            TextTransformations.CleanedForTranslation("The quick brown fox jumps over the lazy\ndog while everyone watches an old film\nabout the history of the printing press.\nIt ends well.\nA new paragraph starts here."));
        Assert.Equal(
            "该研究提出了一种新的方法来处理大规模数据，并在三个公开数据集上验证了它的效果，结果表明新方法更快。",
            TextTransformations.CleanedForTranslation("该研究提出了一种新的方法来处理大规模数据，并\n在三个公开数据集上验证了它的效果，结果表明新\n方法更快。"));
        foreach (var meant in new[]
                 {
                     "Hi team\nI'll be late\nSee you at ten", "New File\nOpen Recent Documents…\nClose Window\nQuit",
                     "1. Install the package from the site and\n2. Restart your computer to finish the setup", "Roses are red,\nViolets are blue,\nSugar is sweet,\nAnd so are you."
                 }) Assert.Equal(meant, TextTransformations.CleanedForTranslation(meant));
    }

    [Fact]
    public void CommentMarksGo()
    {
        static void Check(string expected, string text) => Assert.Equal(expected, TextTransformations.CleanedForTranslation(text));
        Check("Returns the cached value when it is fresh, and asks the server for a new one otherwise.", "    /// Returns the cached value when it is fresh, and\n    /// asks the server for a new one otherwise.");
        Check("Parses the header.\n@return the size", "/**\n * Parses the header.\n * @return the size\n */");
        Check("Retry twice\nthen give up", "# Retry twice\n# then give up");
        foreach (var same in new[] { "# Introduction", "* Milk\n* Eggs", "see https://a.b/c // later" }) Check(same, same);
    }

    [Fact]
    public void RewritesShowWhatChanged()
    {
        const string before = "请在 2026-03-01 前支付 ¥1,200，详见 https://a.example/x 。", after = "请于 2026-03-15 前支付 ¥1,200，详情见 https://a.example/x 。";
        var segments = RewriteReview.Segments(before, after)!;
        Assert.Equal(after, string.Concat(segments.Where(s => s.Kind != RewriteReview.Kind.Deleted).Select(s => s.Text)));
        Assert.Equal(before, string.Concat(segments.Where(s => s.Kind != RewriteReview.Kind.Inserted).Select(s => s.Text)));
        Assert.Contains(segments, s => s.Kind == RewriteReview.Kind.Inserted && s.Text.Contains('于'));
        var (missing, added) = RewriteReview.FactChanges(before, after);
        Assert.Equal(["2026-03-01"], missing);
        Assert.Equal(["2026-03-15"], added);
        Assert.Empty(RewriteReview.FactChanges("Pay $40 by 5 PM", "Please pay $40 by 5 PM").Missing);
        Assert.Equal(["$40"], RewriteReview.FactChanges("Pay $40", "Pay $4").Missing);
        Assert.Null(RewriteReview.Segments(string.Concat(Enumerable.Repeat("a ", 3000)), "b"));
        Assert.Equal(["Hello", " ", "world_1", "!", "你", "好", "👍", "\n\n"], RewriteReview.Tokenize("Hello world_1!你好👍\n\n"));
    }

    [Fact]
    public void QuotesKeepOnlyASafeSource()
    {
        var web = new SourceReference("Release notes", new Uri("https://x.example/post?id=3&token=abc#a=1"));
        Assert.Equal("https://x.example/post", web.Url?.AbsoluteUri);
        Assert.Equal("> line one\n>\n> line two\n\n— [Release notes](https://x.example/post)", SourceReference.MarkdownQuote("line one\n\nline two", web));
        foreach (var path in new[] { "/Users/me/secret/plan.md", @"C:\Users\me\secret\plan.md", @"\\server\share\plan.md" })
        {
            var local = new SourceReference(path, new Uri("file:///C:/Users/me/secret/plan.md"));
            Assert.Null(local.Url);
            Assert.Equal("plan.md", local.Title);
        }
        Assert.Equal("> hi", SourceReference.MarkdownQuote("hi", null));
        Assert.Null(new SourceReference(null, new Uri("https://me:pw@x.example/")).Url?.UserInfo is { Length: > 0 } u ? u : null);
        var source = new SourceReference(null, new Uri("https://k.example/a?q=1"));
        In(AppLanguage.English, () => Assert.Equal("“hi”\n-- Source: https://k.example/a?q=1", SourceReference.PlainQuote("hi", source)));
        In(AppLanguage.SimplifiedChinese, () => Assert.Equal("“hi”\n—— 来源：https://k.example/a?q=1", SourceReference.PlainQuote("hi", source)));
    }

    [Fact]
    public void OnlyTheSentenceAroundAWordIsSent()
    {
        const string text = "Please charge the battery tonight. The bank will charge a fee. 好的。";
        Assert.Equal("The bank will charge a fee.", SentenceContext.Sentence("charge a fee", text));
        Assert.Equal("Please charge the battery tonight.", SentenceContext.Sentence("charge", text));
        Assert.Equal("It costs 3.5 dollars, e.g. at the shop.", SentenceContext.Sentence("dollars", "Hi. It costs 3.5 dollars, e.g. at the shop. Bye."));
        Assert.Equal("银行会收费。", SentenceContext.Sentence("收费", "你好。银行会收费。再见。"));
        Assert.Null(SentenceContext.Sentence("charge", "charge"));
        Assert.Null(SentenceContext.Sentence("missing", text));
        Assert.Contains("charge a fee", SentenceContext.Prompt("charge a fee", "English"));
    }

    [Fact]
    public void SpacesAroundTheOriginalStay()
    {
        var origin = new SelectionOrigin { ProcessId = 1, Window = 1, OriginalText = "  \nhello \n" };
        Assert.Equal("  \n你好 \n", origin.KeepingOuterBlanks("你好\n"));
        Assert.Equal("图片说明", new Capture { Text = "图\uFFFC片说明" }.Text);
    }

    [Fact]
    public void ShortcutsNeedAKeyThatAppsDoNotUse()
    {
        Assert.Null(new HotKey('S', KeyModifiers.Alt | KeyModifiers.Shift).Problem);
        Assert.Null(new HotKey('S', KeyModifiers.Control | KeyModifiers.Alt).Problem);
        Assert.NotNull(new HotKey('C', KeyModifiers.Control).Problem);
        Assert.NotNull(new HotKey('C', KeyModifiers.Control | KeyModifiers.Shift).Problem);
        Assert.NotNull(new HotKey('C', KeyModifiers.None).Problem);
        Assert.Equal("Ctrl+Alt+Shift+F5", new HotKey(0x74, KeyModifiers.Control | KeyModifiers.Alt | KeyModifiers.Shift).ToString());
    }
}

/// These change a setting of the whole program, so they do not run beside each other.
[Collection("spelling")]
public class SpellingTests : IDisposable
{
    private static readonly HashSet<string> Dictionary = ["receive", "definitely", "address", "dress", "colour", "color", "examination", "ination", "well", "known", "deceive"];

    public SpellingTests()
    {
        Spelling.IsWord = w => Dictionary.Contains(w) && w != "ination";
        Spelling.Suggest = _ => [.. Dictionary, "a dress"];
    }

    public void Dispose() => (Spelling.IsWord, Spelling.Suggest) = (_ => false, _ => []);

    [Fact]
    public void OnlyClearSlipsGetASuggestion()
    {
        Assert.Equal(["receive"], Spelling.Guesses("recieve"));
        Assert.Equal(["definitely"], Spelling.Guesses(" definately "));
        Assert.Equal(["address"], Spelling.Guesses("adress"));
        foreach (var fine in new[] { "receive", "colour", "kubectl", "daijia", "Recieve", "NASA", "getUserName", "two words", "你好", "ab", "" }) Assert.Empty(Spelling.Guesses(fine));
    }

    [Fact]
    public void SplitWordsAreJoined() => Assert.Equal(
        "The results were presented to the examination committee, whose most well-known member asked for another review.",
        TextTransformations.CleanedForTranslation("The results were presented to the exam-\nination committee, whose most well-\nknown member asked for another review."));
}

public class EntityTests
{
    private static readonly DateTime Now = new(2026, 12, 23, 10, 0, 0); // a Wednesday

    private static string Found(string text, bool isMetric = true) => DetectedEntity.Find(text, Now, isMetric)?.ActionId["special.".Length..] ?? "-";

    /// Each line with a dash on the right would only be noise in the bar.
    [Theory]
    [InlineData("明天下午3点开会", "add_event")]
    [InlineData("下周三晚上八点", "add_event")]
    [InlineData("Lunch with Sam tomorrow at 1pm", "add_event")]
    [InlineData("2031年12月28日", "add_event")]
    [InlineData("Dec 28, 2031", "add_event")]
    [InlineData("会议时间：2031年12月28日（周日）15:00-16:30，地点：3号楼", "add_event")]
    [InlineData("上海市浦东新区世纪大道100号", "open_map")]
    [InlineData("1600 Amphitheatre Parkway, Mountain View, CA 94043", "open_map")]
    [InlineData("MU5137", "flight")]
    [InlineData("Your flight UA 857 departs at gate 3", "flight")]
    [InlineData("1Z999AA10123456784", "track_parcel")]
    [InlineData("顺丰快递 SF1234567890123，请查收", "track_parcel")]
    [InlineData("I ran 5 miles", "convert_unit")]
    [InlineData("350°F for 20 minutes", "convert_unit")]
    [InlineData("我昨天买了三本书", "-")]
    [InlineData("今天天气真好", "-")]
    [InlineData("昨天下午3点开会", "-")]
    [InlineData("2019年3月5日", "-")]
    [InlineData("9:41", "-")]
    [InlineData("v2.10 at 3:45", "-")]
    [InlineData("周五", "-")]
    [InlineData("3 kg", "-")]
    [InlineData("RFC 2616", "-")]
    [InlineData("1234567890123", "-")]
    [InlineData("XSF12345678901234", "-")]
    [InlineData("part AA 1234 is missing", "-")]
    [InlineData("put 5 in the box", "-")]
    [InlineData("I may see 3 people", "-")]
    public void OnlyWhatCanBeActedOn(string text, string action) => Assert.Equal(action, Found(text));

    [Fact]
    public void LongTextIsReadingMatter() => Assert.Equal("-", Found("今天是个好日子，" + string.Concat(Enumerable.Repeat("我们去公园散步。", 40)) + "明天下午3点开会"));

    [Theory]
    [InlineData("明天下午3点开会", "2026-12-24 15:00", null, "开会")]
    [InlineData("下周三晚上八点", "2026-12-30 20:00", null, null)]
    [InlineData("后天上午10点半和小王吃饭", "2026-12-25 10:30", null, "和小王吃饭")]
    [InlineData("周五下午2点到4点培训", "2026-12-25 14:00", "2026-12-25 16:00", "培训")]
    [InlineData("1月5日 9:30 面试", "2027-01-05 09:30", null, "面试")]
    [InlineData("会议时间：2031年12月28日（周日）15:00-16:30，地点：3号楼", "2031-12-28 15:00", "2031-12-28 16:30", null)]
    [InlineData("Lunch with Sam tomorrow at 1pm", "2026-12-24 13:00", null, "Lunch with Sam")]
    [InlineData("Dentist next Monday 3-4pm", "2026-12-28 15:00", "2026-12-28 16:00", "Dentist")]
    [InlineData("Friday 11am-1pm review", "2026-12-25 11:00", "2026-12-25 13:00", "review")]
    [InlineData("28 December (Monday) 15:00-16:30", "2026-12-28 15:00", "2026-12-28 16:30", null)]
    [InlineData("Party on Dec 31st, 11:30 PM", "2026-12-31 23:30", null, null)]
    [InlineData("Standup tomorrow 12:15 am", "2026-12-24 00:15", null, "Standup")]
    [InlineData("今晚7点", "2026-12-23 19:00", null, null)]
    public void DatesAndTimes(string text, string start, string? end, string? name)
    {
        var e = Assert.IsType<DetectedEntity.Event>(DetectedEntity.Find(text, Now, true));
        Assert.Equal(DateTime.Parse(start, CultureInfo.InvariantCulture), e.Start);
        Assert.Equal(end is null ? null : DateTime.Parse(end, CultureInfo.InvariantCulture), e.End);
        Assert.False(e.AllDay);
        if (name is not null) Assert.Equal(name, e.Name);
    }

    [Theory]
    [InlineData("5 miles", true, "8.05 km")]
    [InlineData("180 cm", false, "5.91 ft")]
    [InlineData("350°F", true, "176.67 °C")]
    [InlineData("70 kg", false, "154.32 lb")]
    [InlineData("1,500 sq ft", true, "139.35 m²")]
    [InlineData("80 平方米", false, "861.11 ft²")]
    [InlineData("5 miles", false, null)]
    [InlineData("180 cm", true, null)]
    public void Units(string text, bool isMetric, string? converted) =>
        Assert.Equal(converted, (DetectedEntity.Find(text, Now, isMetric) as DetectedEntity.Measurement)?.Converted);

    [Fact]
    public void TheCalendarFileEscapesTheSelection()
    {
        var start = DateTimeOffset.FromUnixTimeSeconds(1_924_700_400).LocalDateTime;
        var file = CalendarFile.Text(new("a, b; c", start, null, false), "one\r\nEND:VEVENT\nBEGIN:VEVENT");
        Assert.Contains("SUMMARY:a\\, b\\; c\r\n", file);
        Assert.Equal(2, file.Split("\r\nBEGIN:VEVENT").Length); // the selection must not add an event of its own
        Assert.Contains("DTSTART:20301228T", file);
        Assert.Contains("DTEND:20301228T", file);
        Assert.Contains("DTEND;VALUE=DATE:20270101", CalendarFile.Text(new("x", new(2026, 12, 31), null, true), ""));
    }

    [Fact]
    public void ExactFormatsWin()
    {
        foreach (var text in new[] { "https://example.com/2031-12-28", "2031-12-28T15:00:00Z", "{\"at\": \"tomorrow at 3pm\"}", "#FF0000" }) Assert.Null(ContentDetector.Analyze(text).Entity);
        Assert.Null(ContentDetector.Analyze("SF1234567890123", new() { DetectEntities = false }).Entity);
        Assert.Null(ContentDetector.Analyze("SF1234567890123", new() { IsEnabled = false }).Entity);
    }
}

public class LocalizationTests
{
    [Fact]
    public void TheSystemLanguageDecides()
    {
        static AppLanguage Of(params string[] preferred) => Resolve(AppLanguage.System, preferred);
        Assert.Equal(AppLanguage.English, Of("en-US", "zh-Hans-CN"));
        Assert.Equal(AppLanguage.SimplifiedChinese, Of("zh-Hans-CN", "en-US"));
        Assert.Equal(AppLanguage.SimplifiedChinese, Of("zh-Hant-TW"));
        Assert.Equal(AppLanguage.English, Of("ja-JP", "fr-FR", "de-DE"));
        Assert.Equal(AppLanguage.English, Of());
        Assert.Equal(AppLanguage.SimplifiedChinese, Parse("zh_CN"));
        Assert.Equal(AppLanguage.System, Parse("unexpected"));
    }

    [Fact]
    public async Task AnOverrideStaysInsideItsTask()
    {
        await WithLanguage(AppLanguage.SimplifiedChinese, async () => { await Task.Yield(); Assert.Equal("动作栏", L("Action Bar", "动作栏")); });
        await WithLanguage(AppLanguage.English, async () => { await Task.Yield(); Assert.Equal("Action Bar", L("Action Bar", "动作栏")); });
    }

    [Fact]
    public void NamesInFilesAreThoseOfTheMac()
    {
        Assert.Equal("\"repeat_last_ocr\"", Json.Write(ShortcutAction.RepeatLastOcr));
        Assert.Equal("\"brushOCR\"", Json.Write(CaptureSource.BrushOcr));
        Assert.Equal("\"mouseSelection\"", Json.Write(CaptureSource.MouseSelection));
        Assert.Equal(HistoryRetention.OneWeek, Json.Read<HistoryRetention>("\"7d\""));
        Assert.Equal(AppearancePreset.System, Json.Read<AppearancePreset>("\"liquid_glass\"")); // from an older version
        Assert.Equal(AiRecognition.Off, Json.Read<AiRecognition>("\"on_device\""));
    }
}
