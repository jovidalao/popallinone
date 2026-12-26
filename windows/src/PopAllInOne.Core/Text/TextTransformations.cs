using System.Globalization;
using System.Text;
using System.Text.RegularExpressions;

namespace PopAllInOne;

public readonly record struct TextStatistics(int Characters, int CharactersWithoutSpaces, int Words, int Lines, int Utf8Bytes)
{
    /// Counts every CJK character as a word, and every run of other letters and digits.
    public static TextStatistics Of(string text)
    {
        int characters = 0, visible = 0, words = 0;
        var isInWord = false;
        for (var rest = text.AsSpan(); rest.Length > 0;)
        {
            var length = StringInfo.GetNextTextElementLength(rest);
            Rune.DecodeFromUtf16(rest, out var rune, out _);
            characters++;
            if (!Rune.IsWhiteSpace(rune)) visible++;
            rest = rest[length..];
            var isCjk = Cjk.Is(rune.Value);
            var isWordPart = !isCjk && (Rune.IsLetterOrDigit(rune) || rune.Value is '\'' or '-');
            if (isCjk || isWordPart && !isInWord) words++;
            isInWord = isWordPart;
        }
        var lines = text.Length == 0 ? 0 : TextTransformations.Lines(text).Length;
        return new(characters, visible, words, lines, Encoding.UTF8.GetByteCount(text));
    }

    public string Badge => Words == Characters ? L($"{Characters} chars", $"{Characters} 字")
        : Lines > 1 ? L($"{Words} words · {Lines} lines", $"{Words} 词 · {Lines} 行")
        : L($"{Words} words · {Characters} chars", $"{Words} 词 · {Characters} 字符");

    /// A word of four letters needs no statistics; longer text or several lines earn them.
    public bool IsWorthBadge => Lines > 1 || Characters >= 20;

    public string Report => L(
        $"Words: {Words} | Characters: {Characters} | No spaces: {CharactersWithoutSpaces} | Lines: {Lines} | UTF-8 bytes: {Utf8Bytes}",
        $"字词数：{Words}｜总字符：{Characters}｜不含空格：{CharactersWithoutSpaces}｜行数：{Lines}｜UTF-8 字节：{Utf8Bytes}");
}

public static class Cjk
{
    public static bool Is(int c) => IsHan(c) || c is >= 0x3040 and <= 0x30FF or >= 0xAC00 and <= 0xD7AF;
    public static bool IsHan(int c) => c is >= 0x4E00 and <= 0x9FFF or >= 0x3400 and <= 0x4DBF;
    /// CJK characters and the punctuation that is as wide, which need no space beside them.
    public static bool IsWide(int c) => Is(c) || c is >= 0x3000 and <= 0x303F or >= 0xFF00 and <= 0xFFEF;
}

public enum TextTransform
{
    Uppercase, Lowercase, TitleCase, CamelCase, SnakeCase, KebabCase, PanguSpacing, ToTraditionalChinese, ToSimplifiedChinese,
    JoinLines, CollapseWhitespace, SortLines, DeduplicateLines, WrapMarkdownBold, WrapInlineCode, WrapCodeBlock, WrapChineseQuotes, WrapCornerBrackets
}

public static partial class TextTransformations
{
    public static string Title(this TextTransform op) => op switch
    {
        TextTransform.Uppercase => L("UPPERCASE", "全部大写（UPPERCASE）"),
        TextTransform.Lowercase => L("lowercase", "全部小写（lowercase）"),
        TextTransform.TitleCase => L("Title Case", "首字母大写（Title Case）"),
        TextTransform.CamelCase => L("camelCase", "驼峰命名（camelCase）"),
        TextTransform.SnakeCase => L("snake_case", "下划线命名（snake_case）"),
        TextTransform.KebabCase => L("kebab-case", "连字符命名（kebab-case）"),
        TextTransform.PanguSpacing => L("Add CJK / Latin Spacing", "中英文之间加空格"),
        TextTransform.ToTraditionalChinese => L("Simplified → Traditional Chinese", "简体 → 繁體"),
        TextTransform.ToSimplifiedChinese => L("Traditional → Simplified Chinese", "繁體 → 简体"),
        TextTransform.JoinLines => L("Join Wrapped Lines (PDF / OCR)", "合并断行（PDF / OCR）"),
        TextTransform.CollapseWhitespace => L("Clean Up Blank Lines & Spaces", "清理多余空行与空格"),
        TextTransform.SortLines => L("Sort Lines (A → Z)", "按行排序（A → Z）"),
        TextTransform.DeduplicateLines => L("Remove Duplicate Lines", "按行去重"),
        TextTransform.WrapMarkdownBold => L("Markdown Bold (**text**)", "Markdown 加粗（**文本**）"),
        TextTransform.WrapInlineCode => L("Inline Code (`text`)", "行内代码（`文本`）"),
        TextTransform.WrapCodeBlock => L("Code Block (```)", "代码块（```）"),
        TextTransform.WrapChineseQuotes => L("Curly Quotes (“text”)", "双引号（“文本”）"),
        _ => L("Corner Brackets (「text」)", "直角引号（「文本」）")
    };

    public static string Icon(this TextTransform op) => op switch
    {
        TextTransform.CamelCase or TextTransform.SnakeCase or TextTransform.KebabCase => "file-code",
        TextTransform.ToTraditionalChinese or TextTransform.ToSimplifiedChinese => "languages",
        TextTransform.JoinLines => "wrap-text",
        TextTransform.CollapseWhitespace => "wand",
        TextTransform.SortLines or TextTransform.DeduplicateLines => "list-plus",
        TextTransform.WrapInlineCode or TextTransform.WrapCodeBlock => "code",
        TextTransform.WrapChineseQuotes or TextTransform.WrapCornerBrackets => "quote",
        _ => "type"
    };

    /// Simplified to Traditional Chinese (true) or back. Windows has the tables; anywhere else the text stays as it is.
    public static Func<string, bool, string> ConvertChinese { get; set; } = (text, _) => text;

    public static string Apply(this TextTransform op, string input)
    {
        switch (op)
        {
            case TextTransform.Uppercase: return input.ToUpper(CultureInfo.CurrentCulture);
            case TextTransform.Lowercase: return input.ToLower(CultureInfo.CurrentCulture);
            case TextTransform.TitleCase: return CultureInfo.CurrentCulture.TextInfo.ToTitleCase(input.ToLower(CultureInfo.CurrentCulture));
            case TextTransform.CamelCase or TextTransform.SnakeCase or TextTransform.KebabCase:
                var words = IdentifierWords(input);
                if (words.Count == 0) return input;
                return op switch
                {
                    TextTransform.SnakeCase => string.Join('_', words),
                    TextTransform.KebabCase => string.Join('-', words),
                    _ => words[0] + string.Concat(words.Skip(1).Select(w => char.ToUpperInvariant(w[0]) + w[1..]))
                };
            case TextTransform.PanguSpacing: return LatinThenCjk().Replace(CjkThenLatin().Replace(input, "$1 $2"), "$1 $2");
            case TextTransform.ToTraditionalChinese: return ConvertChinese(input, true);
            case TextTransform.ToSimplifiedChinese: return ConvertChinese(input, false);
            case TextTransform.JoinLines: return JoinWrappedLines(input);
            case TextTransform.CollapseWhitespace:
                var kept = new List<string>();
                foreach (var line in Lines(input).Select(l => Blanks().Replace(l, " ").Trim()))
                    if (line.Length > 0 || kept.Count > 0 && kept[^1].Length > 0) kept.Add(line);
                var collapsed = string.Join('\n', kept).TrimEnd('\n');
                return collapsed.Length == 0 ? input : collapsed;
            case TextTransform.SortLines:
                return string.Join('\n', Lines(input).Order(StringComparer.Create(CultureInfo.CurrentCulture, CompareOptions.IgnoreCase | CompareOptions.NumericOrdering)));
            case TextTransform.DeduplicateLines: return string.Join('\n', Lines(input).Distinct());
            case TextTransform.WrapMarkdownBold: return $"**{input}**";
            case TextTransform.WrapInlineCode: return $"`{input}`";
            case TextTransform.WrapCodeBlock: return $"```\n{input}\n```";
            case TextTransform.WrapChineseQuotes: return $"“{input}”";
            default: return $"「{input}」";
        }
    }

    /// The start of a text. An emoji at the cut is left out, not halved.
    public static string Head(string? text, int length) => text is null ? "" : text.Length <= length ? text : text[..(length > 0 && char.IsHighSurrogate(text[length - 1]) ? length - 1 : length)];

    public static string[] Lines(string text) => text.Replace("\r\n", "\n").Replace('\r', '\n').Split('\n');

    /// Merges lines that a page margin cut (PDF columns, OCR) inside each paragraph; an empty line stays a paragraph break.
    /// CJK joins directly, Latin with one space. A `-` at the end of a line is kept: whether it was added is only a guess.
    /// `onlyFilledLines` keeps breaks after short lines (a chat message, an address, a menu), for text nobody asked to join.
    public static string JoinWrappedLines(string input, bool onlyFilledLines = false)
    {
        var lines = Lines(input);
        var fullWidth = onlyFilledLines ? lines.Max(DisplayWidth) : 0;
        var paragraphs = new List<string>();
        string current = "", previous = "";
        foreach (var raw in lines)
        {
            var line = raw.Trim();
            if (line.Length == 0)
            {
                if (current.Length > 0) paragraphs.Add(current);
                current = "";
            }
            else if (current.Length == 0) current = line;
            // List items and table rows keep a line of their own.
            else if (IsStructuredLine(raw) || current.Contains('\t')) current += "\n" + line;
            else if (onlyFilledLines && IsRestOfSplitWord(previous, line)) current = current[..^1] + line;
            else if (onlyFilledLines && !IsWrap(previous, line, fullWidth)) current += "\n" + line;
            else current += current[^1] == '-' || Cjk.IsWide(current[^1]) || Cjk.IsWide(line[0]) ? line : " " + line;
            previous = line;
        }
        if (current.Length > 0) paragraphs.Add(current);
        return string.Join("\n\n", paragraphs);
    }

    /// What a translation service gets for text that the user only reads, never for a draft, whose breaks are meant:
    /// wrapped lines become sentences again, and comment marks go.
    public static string CleanedForTranslation(string input) => JoinWrappedLines(StrippingCommentMarks(input), onlyFilledLines: true);

    /// `//`, `///`, `#`, `--` or `*` in front of every line, and `/* */` around them.
    internal static string StrippingCommentMarks(string input)
    {
        var lines = Lines(input);
        var filled = lines.Select(l => l.Trim()).Where(l => l.Length > 0).ToList();
        if (filled.Count == 0) return input;
        var isBlock = filled[0].StartsWith("/*");
        // One line with `#` or `--` may be a heading or a dash; `*` alone is a list.
        var isMarked = filled.All(l => l.StartsWith("//")) || filled.Count > 1 && (filled.All(l => l.StartsWith('#')) || filled.All(l => l.StartsWith("--")));
        if (!isBlock && !isMarked) return input;
        var marks = isBlock ? BlockCommentMarks() : LineCommentMarks();
        return string.Join('\n', lines.Select(l => marks.Replace(l, ""))).Trim('\n');
    }

    /// The columns a line takes: a CJK character is twice as wide.
    internal static int DisplayWidth(string line) => line.Trim().EnumerateRunes().Sum(r => r.Value >= 0x2E80 ? 2 : 1);

    /// The margin cut a line when the next word would not have fitted. Under 30 columns nothing is prose.
    internal static bool IsWrap(string line, string next, int fullWidth)
    {
        var head = next.TakeWhile(c => !char.IsWhiteSpace(c) && c < 0x2E80).Count();
        return fullWidth >= 30 && DisplayWidth(line) + Math.Max(2, head + 1) >= fullWidth * 85 / 100;
    }

    /// "exam-" and "ination" are one word: the dictionary knows it whole, but not in halves. "well-" and "known" keep the hyphen.
    internal static bool IsRestOfSplitWord(string line, string next)
    {
        if (!line.EndsWith('-') || next.Length == 0 || !char.IsLower(next[0])) return false;
        var start = LettersAtEnd().Match(line[..^1]).Value;
        var end = LettersAtStart().Match(next).Value;
        return start.Length > 0 && Spelling.IsWord(start + end) && !(Spelling.IsWord(start) && Spelling.IsWord(end));
    }

    /// An item of a list, or a row of a table.
    internal static bool IsStructuredLine(string raw) => raw.Contains('\t') || ListItem().IsMatch(raw.Trim());

    /// Prose that hard line breaks cut in the middle of sentences, where joining the lines is worth a button.
    public static bool LooksHardWrapped(string input)
    {
        if (input.Contains('\t')) return false;
        var lines = Lines(input).Select(l => l.Trim()).ToList();
        var filled = lines.Where(l => l.Length > 0).ToList();
        if (filled.Count < 2 || filled.Count(IsStructuredLine) * 2 >= filled.Count) return false;
        return lines.Zip(lines.Skip(1)).Any(p => p.First.Length > 0 && p.Second.Length > 0 && !".!?:;。！？：；”\")）」』".Contains(p.First[^1]));
    }

    private static List<string> IdentifierWords(string input) =>
        NotAlphanumeric().Split(CamelBoundary().Replace(input, "$1 $2")).Where(w => w.Length > 0).Select(w => w.ToLowerInvariant()).ToList();

    [GeneratedRegex(@"([\p{IsCJKUnifiedIdeographs}\p{IsCJKUnifiedIdeographsExtensionA}\p{IsHiragana}\p{IsKatakana}])([A-Za-z0-9])")] private static partial Regex CjkThenLatin();
    [GeneratedRegex(@"([A-Za-z0-9])([\p{IsCJKUnifiedIdeographs}\p{IsCJKUnifiedIdeographsExtensionA}\p{IsHiragana}\p{IsKatakana}])")] private static partial Regex LatinThenCjk();
    [GeneratedRegex(@"[ \t]+")] private static partial Regex Blanks();
    [GeneratedRegex(@"([a-z0-9])([A-Z])")] private static partial Regex CamelBoundary();
    [GeneratedRegex(@"[^\p{L}\p{M}\p{N}]+")] private static partial Regex NotAlphanumeric();
    [GeneratedRegex(@"^\s*(/\*+|\*+/|\*)?\s?|\s*\*+/\s*$")] private static partial Regex BlockCommentMarks();
    [GeneratedRegex(@"^\s*(//[/!]*|#+|--)\s?")] private static partial Regex LineCommentMarks();
    [GeneratedRegex(@"\p{L}+$")] private static partial Regex LettersAtEnd();
    [GeneratedRegex(@"^\p{L}+")] private static partial Regex LettersAtStart();
    [GeneratedRegex(@"^([-*•·◦▪●○]\s|\(?\d{1,3}[.)、]\s?|[（(]\d{1,3}[)）]|[一二三四五六七八九十]+、)")] private static partial Regex ListItem();
}

/// The dictionaries of Windows. Without them nothing counts as a word, and nothing is suggested.
public static class Spelling
{
    /// In any language the user reads.
    public static Func<string, bool> IsWord { get; set; } = _ => false;
    /// Best first.
    public static Func<string, IReadOnlyList<string>> Suggest { get; set; } = _ => [];

    /// What one misspelled word was meant to be, at most three. Empty when it is right, or is not one to judge (names, acronyms, identifiers).
    public static IReadOnlyList<string> Guesses(string? text)
    {
        var word = text?.Trim() ?? "";
        if (word.Length is < 3 or > 30 || !word.All(char.IsAsciiLetterLower) || IsWord(word)) return [];
        // Windows always finds something. A slip is one letter away, and rarely the first one; "kubectl" and pinyin are not slips.
        var likely = Suggest(word).Where(g => !g.Contains(' ') && g.Length > 0 && g[0] == word[0] && IsOneSlip(word, g)).Distinct().ToList();
        return likely.Count == 0 ? [] : likely.Take(3).ToList();
    }

    /// One letter added, left out, changed, or two swapped.
    internal static bool IsOneSlip(string a, string b)
    {
        if (a.Length > b.Length) (a, b) = (b, a);
        if (b.Length - a.Length > 1 || a == b) return false;
        var i = 0;
        while (i < a.Length && a[i] == b[i]) i++;
        if (a.Length < b.Length) return a[i..] == b[(i + 1)..];
        return a[(i + 1)..] == b[(i + 1)..] || i + 1 < a.Length && a[i] == b[i + 1] && a[i + 1] == b[i] && a[(i + 2)..] == b[(i + 2)..];
    }
}

/// Differences between a text and its rewrite, and the facts that a rewrite must not change in silence.
public static partial class RewriteReview
{
    public enum Kind { Same, Inserted, Deleted }
    public readonly record struct Segment(Kind Kind, string Text);

    /// Words, numbers and runs of spaces are tokens, and so is every single CJK character or punctuation mark.
    internal static List<string> Tokenize(string text) => Token().Matches(text).Select(m => m.Value).ToList();

    /// Null when a side is too long to compare while someone waits; the panel then shows only the new text.
    public static List<Segment>? Segments(string before, string after, int maxTokens = 4000)
    {
        List<string> a = Tokenize(before), b = Tokenize(after);
        if (a.Count > maxTokens || b.Count > maxTokens) return null;
        int start = 0, end = 0;
        while (start < a.Count && start < b.Count && a[start] == b[start]) start++;
        while (end < a.Count - start && end < b.Count - start && a[^(end + 1)] == b[^(end + 1)]) end++;
        int n = a.Count - start - end, m = b.Count - start - end;
        // Longest common subsequence. Rewrites are short, and the equal ends are already gone.
        var table = new ushort[n + 1, m + 1];
        for (var i = n - 1; i >= 0; i--)
            for (var j = m - 1; j >= 0; j--)
                table[i, j] = a[start + i] == b[start + j] ? (ushort)(table[i + 1, j + 1] + 1) : Math.Max(table[i + 1, j], table[i, j + 1]);
        var result = new List<Segment>();
        void Push(Kind kind, string text)
        {
            if (result.Count > 0 && result[^1].Kind == kind) result[^1] = new(kind, result[^1].Text + text);
            else result.Add(new(kind, text));
        }
        for (var i = 0; i < start; i++) Push(Kind.Same, a[i]);
        for (int i = 0, j = 0; i < n || j < m;)
            if (i < n && j < m && a[start + i] == b[start + j]) { Push(Kind.Same, a[start + i]); i++; j++; }
            else if (j >= m || i < n && table[i + 1, j] >= table[i, j + 1]) Push(Kind.Deleted, a[start + i++]);
            else Push(Kind.Inserted, b[start + j++]);
        for (var i = a.Count - end; i < a.Count; i++) Push(Kind.Same, a[i]);
        return result;
    }

    /// Amounts, numbers, dates and links that are on one side only.
    public static (List<string> Missing, List<string> Added) FactChanges(string before, string after)
    {
        static List<string> Facts(string s) => Fact().Matches(s).Select(m => m.Value.Trim()).ToList();
        static List<string> Without(List<string> from, List<string> what)
        {
            var counts = what.CountBy(x => x).ToDictionary();
            return from.CountBy(x => x).Where(p => p.Value > counts.GetValueOrDefault(p.Key)).Select(p => p.Key).ToList();
        }
        List<string> old = Facts(before), now = Facts(after);
        return (Without(old, now), Without(now, old));
    }

    [GeneratedRegex(@"[\p{IsCJKUnifiedIdeographs}\p{IsCJKUnifiedIdeographsExtensionA}\p{IsHiragana}\p{IsKatakana}\p{IsHangulSyllables}]|[\p{L}\p{N}\p{M}_-[\p{IsCJKUnifiedIdeographs}\p{IsCJKUnifiedIdeographsExtensionA}\p{IsHiragana}\p{IsKatakana}\p{IsHangulSyllables}]]+|\s+|\p{Cs}{2}|.", RegexOptions.Singleline)]
    private static partial Regex Token();
    [GeneratedRegex("""https?://[^\s)）\]>"']+|\d{4}[-/.年]\d{1,2}[-/.月]\d{1,2}日?|\d{1,2}月\d{1,2}日|[$¥€£￥]\s?\d[\d,]*(?:\.\d+)?|\d[\d,]*(?:\.\d+)?\s?(?:%|元|万|亿|美元|USD|CNY|RMB|EUR)?""")]
    private static partial Regex Fact();
}

/// Where a selection was read: the title and address of the page or document.
public sealed partial record SourceReference
{
    public string? Title { get; }
    public Uri? Url { get; }

    /// Drops what must not travel by accident: addresses that are not web pages, queries that carry a sign-in, and paths used as titles.
    public SourceReference(string? title, Uri? url)
    {
        if (url is { IsAbsoluteUri: true, Scheme: "http" or "https" })
        {
            var parts = new UriBuilder(url) { UserName = "", Password = "" };
            if (parts.Query.TrimStart('?').Split('&').Any(item => SecretName().IsMatch(item.Split('=')[0]))) parts.Query = "";
            if (parts.Fragment.Contains('=')) parts.Fragment = "";
            Url = parts.Uri;
        }
        title = title?.Trim();
        if (title is not null && (Path.IsPathFullyQualified(title) || WindowsPath().IsMatch(title) || title.StartsWith("~/"))) title = title.Split('/', '\\')[^1];
        Title = string.IsNullOrEmpty(title) ? null : title;
    }

    public bool IsEmpty => Title is null && Url is null;

    /// A blockquote with a line for its source, or the quote alone.
    public static string MarkdownQuote(string text, SourceReference? source)
    {
        var quote = string.Join('\n', TextTransformations.Lines(text.Trim()).Select(l => l.Length == 0 ? ">" : "> " + l));
        if (source is null || source.IsEmpty) return quote;
        var from = source.Url is null ? source.Title : source.Title is null ? $"<{source.Url.AbsoluteUri}>" : $"[{source.Title.Replace("]", "\\]")}]({source.Url.AbsoluteUri})";
        return $"{quote}\n\n— {from}";
    }

    public static string PlainQuote(string text, SourceReference? source)
    {
        var quote = $"“{text.Trim()}”";
        return source is null || source.IsEmpty ? quote : quote + L("\n-- Source: ", "\n—— 来源：") + string.Join(' ', new[] { source.Title, source.Url?.AbsoluteUri }.Where(p => p is not null));
    }

    [GeneratedRegex("token|key|sig|signature|auth|session|secret|password|passwd|code|credential|jwt|access", RegexOptions.IgnoreCase)] private static partial Regex SecretName();
    [GeneratedRegex(@"^([A-Za-z]:[\\/]|\\\\|/)")] private static partial Regex WindowsPath();
}

/// A word explained by the sentence it stands in.
public static partial class SentenceContext
{
    /// The one sentence of `text` that holds `term`. Null when the term is missing, crosses sentences, or is all of it.
    public static string? Sentence(string term, string text)
    {
        term = term.Trim();
        var at = term.Length == 0 ? -1 : text.IndexOf(term, StringComparison.Ordinal);
        if (at < 0) return null;
        var sentence = SentencePattern().Matches(text).FirstOrDefault(m => m.Index <= at && at + term.Length <= m.Index + m.Length)?.Value.Trim();
        return sentence is null || sentence.Length <= term.Length + 1 ? null : sentence;
    }

    /// The sentence itself follows, like every selection.
    public static string Prompt(string term, string language) => L(
        $"In {language}, explain what \"{term}\" means in the sentence below. Answer in three lines: the meaning here, the words in the sentence that show it, and a phrase that could replace it.",
        $"用{language}解释「{term}」在下面这句话里的意思。分三行回答：在这里的意思、句中哪些词能看出来、可以换成什么说法。");

    // Ends at 。！？ or a line break, or at . ! ? before a space and something that can start a sentence. "e.g. this" and "3.5" stay whole.
    [GeneratedRegex("""(?s).+?(?:[。！？]+[”’」』）]*|[.!?]+["'”’)]*(?=\s+["'“‘(]*[\p{Lu}\p{Lo}\p{N}])|\n+|$)""")] private static partial Regex SentencePattern();
}
