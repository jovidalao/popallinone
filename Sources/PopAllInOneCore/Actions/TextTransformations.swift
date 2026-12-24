import AppKit

// MARK: - PopClip-Parity Text Statistics & Transformations

public struct TextStatistics: Equatable, Sendable {
    public let characters: Int
    public let charactersWithoutSpaces: Int
    public let words: Int
    public let lines: Int
    public let utf8Bytes: Int

    public init(text: String) {
        self.characters = text.count
        // Counts in place: `filter(...).count` copied the whole selection first (10.8 of ~11.5 ms at 200 KB).
        self.charactersWithoutSpaces = text.reduce(0) { !$1.isWhitespace && !$1.isNewline ? $0 + 1 : $0 }
        self.lines = text.isEmpty ? 0 : text.components(separatedBy: .newlines).count
        self.utf8Bytes = text.utf8.count

        // Smart word count: count CJK ideographs individually + Latin/digit words
        var cjkCount = 0
        var latinBuffer = false
        var latinWordCount = 0
        for scalar in text.unicodeScalars {
            if Self.isCJK(scalar) {
                if latinBuffer {
                    latinWordCount += 1
                    latinBuffer = false
                }
                cjkCount += 1
            } else if CharacterSet.alphanumerics.contains(scalar) || scalar == "'" || scalar == "-" {
                latinBuffer = true
            } else {
                if latinBuffer {
                    latinWordCount += 1
                    latinBuffer = false
                }
            }
        }
        if latinBuffer { latinWordCount += 1 }
        self.words = cjkCount + latinWordCount
    }

    public var compactBadgeLabel: String {
        if words == characters {
            return L("\(characters) chars", "\(characters) 字")
        }
        if lines > 1 {
            return L("\(words) words · \(lines) lines", "\(words) 词 · \(lines) 行")
        }
        return L("\(words) words · \(characters) chars", "\(words) 词 · \(characters) 字符")
    }

    /// A 4-letter double-clicked word should not drag a stats badge along; longer or multi-line text earns one.
    public var isWorthInlineBadge: Bool {
        lines > 1 || characters >= 20
    }

    public var detailedReport: String {
        L(
            "Words: \(words) | Characters: \(characters) | No spaces: \(charactersWithoutSpaces) | Lines: \(lines) | UTF-8 bytes: \(utf8Bytes)",
            "字词数：\(words)｜总字符：\(characters)｜不含空格：\(charactersWithoutSpaces)｜行数：\(lines)｜UTF-8 字节：\(utf8Bytes)"
        )
    }

    static func isCJK(_ s: UnicodeScalar) -> Bool {
        let v = s.value
        return (0x4E00...0x9FFF).contains(v)
            || (0x3400...0x4DBF).contains(v)
            || (0x3040...0x30FF).contains(v)
            || (0xAC00...0xD7AF).contains(v)
    }
}

public enum TextTransformOperation: String, CaseIterable, Identifiable {
    case uppercase
    case lowercase
    case titleCase
    case camelCase
    case snakeCase
    case kebabCase
    case panguSpacing
    case toTraditionalChinese
    case toSimplifiedChinese
    case joinLines
    case collapseWhitespace
    case sortLines
    case deduplicateLines
    case wrapMarkdownBold
    case wrapInlineCode
    case wrapCodeBlock
    case wrapChineseQuotes
    case wrapCornerBrackets

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .uppercase: return L("UPPERCASE", "全部大写（UPPERCASE）")
        case .lowercase: return L("lowercase", "全部小写（lowercase）")
        case .titleCase: return L("Title Case", "首字母大写（Title Case）")
        case .camelCase: return L("camelCase", "驼峰命名（camelCase）")
        case .snakeCase: return L("snake_case", "下划线命名（snake_case）")
        case .kebabCase: return L("kebab-case", "连字符命名（kebab-case）")
        case .panguSpacing: return L("Add CJK / Latin Spacing", "中英文之间加空格")
        case .toTraditionalChinese: return L("Simplified → Traditional Chinese", "简体 → 繁體")
        case .toSimplifiedChinese: return L("Traditional → Simplified Chinese", "繁體 → 简体")
        case .joinLines: return L("Join Wrapped Lines (PDF / OCR)", "合并断行（PDF / OCR）")
        case .collapseWhitespace: return L("Clean Up Blank Lines & Spaces", "清理多余空行与空格")
        case .sortLines: return L("Sort Lines (A → Z)", "按行排序（A → Z）")
        case .deduplicateLines: return L("Remove Duplicate Lines", "按行去重")
        case .wrapMarkdownBold: return L("Markdown Bold (**text**)", "Markdown 加粗（**文本**）")
        case .wrapInlineCode: return L("Inline Code (`text`)", "行内代码（`文本`）")
        case .wrapCodeBlock: return L("Code Block (```)", "代码块（```）")
        case .wrapChineseQuotes: return L("Curly Quotes (“text”)", "双引号（“文本”）")
        case .wrapCornerBrackets: return L("Corner Brackets (「text」)", "直角引号（「文本」）")
        }
    }

    public var symbolName: String {
        switch self {
        case .uppercase, .lowercase, .titleCase: return "textformat"
        case .camelCase, .snakeCase, .kebabCase: return "chevron.left.forwardslash.chevron.right"
        case .panguSpacing: return "arrow.left.and.right.text.vertical"
        case .toTraditionalChinese, .toSimplifiedChinese: return "character.bubble"
        case .joinLines: return "text.justify.leading"
        case .collapseWhitespace: return "wand.and.stars"
        case .sortLines: return "arrow.up.arrow.down"
        case .deduplicateLines: return "line.3.horizontal.decrease"
        case .wrapMarkdownBold: return "bold"
        case .wrapInlineCode, .wrapCodeBlock: return "curlybraces"
        case .wrapChineseQuotes, .wrapCornerBrackets: return "quote.opening"
        }
    }
}

public enum TextTransformations {
    public static func apply(_ op: TextTransformOperation, to input: String) -> String {
        switch op {
        case .uppercase:
            return input.uppercased()
        case .lowercase:
            return input.lowercased()
        case .titleCase:
            return input.localizedCapitalized
        case .camelCase:
            let tokens = splitIdentifierWords(input)
            guard let first = tokens.first else { return input }
            return first.lowercased() + tokens.dropFirst().map { $0.capitalized }.joined()
        case .snakeCase:
            let tokens = splitIdentifierWords(input)
            guard !tokens.isEmpty else { return input }
            return tokens.map { $0.lowercased() }.joined(separator: "_")
        case .kebabCase:
            let tokens = splitIdentifierWords(input)
            guard !tokens.isEmpty else { return input }
            return tokens.map { $0.lowercased() }.joined(separator: "-")
        case .panguSpacing:
            return applyPanguSpacing(input)
        case .toTraditionalChinese:
            return input.applyingTransform(StringTransform(rawValue: "Hans-Hant"), reverse: false) ?? input
        case .toSimplifiedChinese:
            return input.applyingTransform(StringTransform(rawValue: "Hant-Hans"), reverse: false) ?? input
        case .joinLines:
            return joinWrappedLines(input)
        case .collapseWhitespace:
            let normalized = input.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            let lines = normalized.components(separatedBy: "\n")
                .map { $0.replacingOccurrences(of: #"[ \t]+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces) }
            var out: [String] = []
            for line in lines {
                if line.isEmpty && (out.last?.isEmpty ?? true) { continue }
                out.append(line)
            }
            while out.last?.isEmpty == true { out.removeLast() }
            let collapsed = out.joined(separator: "\n")
            return collapsed.isEmpty ? input : collapsed
        case .sortLines:
            let normalized = input.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            return normalized.components(separatedBy: "\n").sorted { $0.localizedStandardCompare($1) == .orderedAscending }.joined(separator: "\n")
        case .deduplicateLines:
            let normalized = input.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            var seen: Set<String> = []
            var out: [String] = []
            for line in normalized.components(separatedBy: "\n") {
                if seen.insert(line).inserted {
                    out.append(line)
                }
            }
            return out.joined(separator: "\n")
        case .wrapMarkdownBold:
            return "**\(input)**"
        case .wrapInlineCode:
            return "`\(input)`"
        case .wrapCodeBlock:
            return "```\n\(input)\n```"
        case .wrapChineseQuotes:
            return "“\(input)”"
        case .wrapCornerBrackets:
            return "「\(input)」"
        }
    }

    /// Merges hard-wrapped lines (PDF columns, OCR) inside each paragraph; blank lines stay paragraph breaks.
    /// CJK boundaries join directly, Latin ones with one space. A line-end `-` is kept (never guess de-hyphenation).
    /// `onlyFilledLines`: keep breaks after short lines (a chat message, an address, a menu), for text nobody asked to join.
    public static func joinWrappedLines(_ input: String, onlyFilledLines: Bool = false) -> String {
        let normalized = input.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var paragraphs: [String] = []
        var current = ""
        let lines = normalized.components(separatedBy: "\n")
        let fullWidth = onlyFilledLines ? lines.map(displayWidth).max() ?? 0 : 0
        var previous = ""
        for raw in lines {
            let line = raw.trimmingCharacters(in: .whitespaces)
            defer { previous = line }
            if line.isEmpty {
                if !current.isEmpty { paragraphs.append(current) }
                current = ""
            } else if isStructuredLine(raw) || current.contains("\t") {
                // List items and table rows keep their own line; joining them would garble the structure.
                current += current.isEmpty ? line : "\n" + line
            } else if onlyFilledLines, let rest = restOfSplitWord(previous, line) {
                current = current.dropLast() + rest
            } else if onlyFilledLines, !current.isEmpty, !isWrap(previous, line, fullWidth: fullWidth) {
                current += "\n" + line
            } else if let last = current.unicodeScalars.last, let first = line.unicodeScalars.first {
                // CJK ideographs/kana/hangul plus CJK & fullwidth punctuation (，。「」) need no space.
                let wide = { (s: UnicodeScalar) in
                    TextStatistics.isCJK(s) || (0x3000...0x303F).contains(s.value) || (0xFF00...0xFFEF).contains(s.value)
                }
                let direct = last == "-" || wide(last) || wide(first)
                current += direct ? line : " " + line
            } else {
                current = line
            }
        }
        if !current.isEmpty { paragraphs.append(current) }
        return paragraphs.joined(separator: "\n\n")
    }

    /// What to send an engine for text the user only reads (never for their own draft, whose breaks are meant): wrapped
    /// lines of a PDF, screenshot or terminal become sentences again, and comment marks go.
    public static func cleanedForTranslation(_ input: String) -> String {
        joinWrappedLines(strippingCommentMarks(input), onlyFilledLines: true)
    }

    /// `//`, `///`, `#`, `--` or `*` in front of every line, and `/* */` around them.
    static func strippingCommentMarks(_ input: String) -> String {
        let lines = input.components(separatedBy: .newlines)
        let filled = lines.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let isBlock = filled.first?.hasPrefix("/*") == true
        // One `#` or `--` line may be a heading or a dash; `*` alone is a list.
        guard isBlock || filled.count > 1 && ["#", "--"].contains(where: { mark in filled.allSatisfy { $0.hasPrefix(mark) } })
                || !filled.isEmpty && filled.allSatisfy({ $0.hasPrefix("//") }) else { return input }
        let mark = isBlock ? #"^\s*(/\*+|\*+/|\*)?\s?|\s*\*+/\s*$"# : #"^\s*(//[/!]*|#+|--)\s?"#
        return lines.map { $0.replacingOccurrences(of: mark, with: "", options: .regularExpression) }
            .joined(separator: "\n").trimmingCharacters(in: .newlines)
    }

    /// Columns a line takes: a CJK character is twice as wide as a Latin one.
    static func displayWidth(_ line: String) -> Int {
        line.trimmingCharacters(in: .whitespaces).unicodeScalars.reduce(0) { $0 + ($1.value >= 0x2E80 ? 2 : 1) }
    }

    /// A line was cut by the margin when the next word would not have fitted. Under 30 columns nothing is prose.
    static func isWrap(_ line: String, _ next: String, fullWidth: Int) -> Bool {
        let head = next.prefix { !$0.isWhitespace && $0.unicodeScalars.first!.value < 0x2E80 }
        return fullWidth >= 30 && displayWidth(line) + max(2, displayWidth(String(head)) + 1) >= fullWidth * 85 / 100
    }

    /// "exam-" + "ination…" is one word: the dictionary knows it whole but not in halves. "well-" + "known" keeps its hyphen.
    static func restOfSplitWord(_ line: String, _ next: String) -> String? {
        guard line.hasSuffix("-"), let start = line.dropLast().split(whereSeparator: { !$0.isLetter }).last, line.dropLast().hasSuffix(start),
              case let end = next.prefix(while: \.isLetter), end.first?.isLowercase == true else { return nil }
        func isWord(_ s: some StringProtocol) -> Bool {
            NSSpellChecker.shared.checkSpelling(of: String(s), startingAt: 0).location == NSNotFound
        }
        return isWord(start + end) && !(isWord(start) && isWord(end)) ? next : nil
    }

    /// A bullet / numbered list item or a tab-separated table row.
    static func isStructuredLine(_ raw: String) -> Bool {
        if raw.contains("\t") { return true }
        let line = raw.trimmingCharacters(in: .whitespaces)
        return line.range(of: #"^([-*•·◦▪●○]\s|\(?\d{1,3}[.)、]\s?|[（(]\d{1,3}[)）]|[一二三四五六七八九十]+、)"#, options: .regularExpression) != nil
    }

    /// Prose broken mid-sentence by hard wraps (PDF / OCR), where 「合并断行复制」 is worth offering on the capsule.
    public static func looksHardWrapped(_ input: String) -> Bool {
        let lines = input.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
        let nonEmpty = lines.filter { !$0.isEmpty }
        guard nonEmpty.count >= 2, !input.contains("\t") else { return false }
        if nonEmpty.filter({ isStructuredLine($0) }).count * 2 >= nonEmpty.count { return false }
        let enders: Set<Character> = [".", "!", "?", ":", ";", "。", "！", "？", "：", "；", "”", "\"", ")", "）", "」", "』"]
        var wrappedBreaks = 0
        for (line, next) in zip(lines, lines.dropFirst()) where !line.isEmpty && !next.isEmpty {
            if let last = line.last, !enders.contains(last) { wrappedBreaks += 1 }
        }
        return wrappedBreaks >= 1
    }

    /// Inserts a clean space between CJK characters and ASCII letters/numbers (classic Pangu spacing).
    public static func applyPanguSpacing(_ input: String) -> String {
        var s = input
        // CJK followed by ASCII alphanumeric
        s = s.replacingOccurrences(
            of: #"([\p{Han}\p{Hiragana}\p{Katakana}])([A-Za-z0-9])"#,
            with: "$1 $2",
            options: .regularExpression
        )
        // ASCII alphanumeric followed by CJK
        s = s.replacingOccurrences(
            of: #"([A-Za-z0-9])([\p{Han}\p{Hiragana}\p{Katakana}])"#,
            with: "$1 $2",
            options: .regularExpression
        )
        return s
    }

    private static func splitIdentifierWords(_ input: String) -> [String] {
        // Insert spaces before camelCase boundaries, then split on non-alphanumeric separators
        let spaced = input.replacingOccurrences(
            of: #"([a-z0-9])([A-Z])"#,
            with: "$1 $2",
            options: .regularExpression
        )
        return spaced
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }
}

// MARK: - Rewrite Review (polish / rewrite results before they replace the original)

/// Word-level diff plus the facts a rewrite must not silently change (amounts, numbers, dates, links).
/// What a single misspelled word was meant to be, from the system's own dictionaries.
public enum SpellingSuggestion {
    /// Best first, at most three; empty when the word is right, or is not one to judge (names, acronyms, identifiers, pinyin).
    public static func guesses(for text: String?) -> [String] {
        guard let word = text?.trimmingCharacters(in: .whitespacesAndNewlines), (3...30).contains(word.count),
              word.allSatisfy({ $0.isASCII && $0.isLowercase }) else { return [] }
        let checker = NSSpellChecker.shared, range = NSRange(location: 0, length: word.count)
        // British spellings count as right too, and so does a word of any language the user reads.
        for language in ["en", "en_GB"] + Locale.preferredLanguages.prefix(4).map({ String($0.prefix(2)) }) where checker.availableLanguages.contains(language) {
            if checker.checkSpelling(of: word, startingAt: 0, language: language, wrap: false, inSpellDocumentWithTag: 0, wordCount: nil).location == NSNotFound { return [] }
        }
        // The system is only sure enough to correct real slips; without that, "kubectl" or pinyin would get a wild guess.
        guard let sure = checker.correction(forWordRange: range, in: word, language: "en", inSpellDocumentWithTag: 0) else { return [] }
        var seen: Set<String> = []
        let all = ([sure] + (checker.guesses(forWordRange: range, in: word, language: "en", inSpellDocumentWithTag: 0) ?? [])).filter { seen.insert($0).inserted }
        // Slips rarely change the first letter: "adress" is "address" before it is "dress", or "a dress" (macOS 26).
        func isLikely(_ guess: String) -> Bool { guess.first == word.first && !guess.contains(" ") }
        return Array((all.filter(isLikely) + all.filter { !isLikely($0) }).prefix(3))
    }
}

public enum RewriteReview {
    public enum SegmentKind: Equatable { case same, inserted, deleted }
    public struct Segment: Equatable {
        public let kind: SegmentKind
        public let text: String
    }

    /// Latin words, numbers, whitespace runs and punctuation are tokens; every CJK character is its own token.
    static func tokenize(_ text: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var currentIsWord = false
        func flush() { if !current.isEmpty { tokens.append(current); current = "" } }
        for ch in text {
            let scalar = ch.unicodeScalars.first!
            if TextStatistics.isCJK(scalar) {
                flush(); tokens.append(String(ch))
            } else if ch.isLetter || ch.isNumber || ch == "_" {
                if !currentIsWord { flush(); currentIsWord = true }
                current.append(ch)
            } else if ch.isWhitespace {
                if currentIsWord || (!current.isEmpty && !(current.last?.isWhitespace ?? false)) { flush() }
                currentIsWord = false
                current.append(ch)
            } else {
                flush(); currentIsWord = false
                tokens.append(String(ch))
            }
        }
        flush()
        return tokens
    }

    /// Nil when either side is too long for an interactive diff (the panel then shows the plain new text).
    public static func segments(old: String, new: String, maxTokens: Int = 4000) -> [Segment]? {
        let a = tokenize(old), b = tokenize(new)
        guard a.count <= maxTokens, b.count <= maxTokens else { return nil }
        var removed = Set<Int>(), inserted = Set<Int>()
        for change in b.difference(from: a) {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): inserted.insert(offset)
            }
        }
        var out: [Segment] = []
        func push(_ kind: SegmentKind, _ text: String) {
            if let last = out.last, last.kind == kind {
                out[out.count - 1] = Segment(kind: kind, text: last.text + text)
            } else {
                out.append(Segment(kind: kind, text: text))
            }
        }
        var i = 0, j = 0
        while i < a.count || j < b.count {
            if i < a.count, removed.contains(i) {
                push(.deleted, a[i]); i += 1
            } else if j < b.count, inserted.contains(j) {
                push(.inserted, b[j]); j += 1
            } else {
                if j < b.count { push(.same, b[j]) }
                i += 1; j += 1
            }
        }
        return out
    }

    /// Money, percentages, plain numbers, dates and links that appear on only one side.
    public static func factChanges(old: String, new: String) -> (missing: [String], added: [String]) {
        let pattern = #"https?://[^\s)）\]>"']+|\d{4}[-/.年]\d{1,2}[-/.月]\d{1,2}日?|\d{1,2}月\d{1,2}日|[$¥€£￥]\s?\d[\d,]*(?:\.\d+)?|\d[\d,]*(?:\.\d+)?\s?(?:%|元|万|亿|美元|USD|CNY|RMB|EUR)?"#
        func facts(_ s: String) -> [String] {
            guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
            let ns = s as NSString
            return re.matches(in: s, range: NSRange(location: 0, length: ns.length)).map {
                ns.substring(with: $0.range).trimmingCharacters(in: .whitespaces)
            }
        }
        func counted(_ list: [String]) -> [String: Int] { list.reduce(into: [:]) { $0[$1, default: 0] += 1 } }
        let before = counted(facts(old)), after = counted(facts(new))
        let missing = facts(old).filter { (after[$0] ?? 0) < (before[$0] ?? 0) }
        let added = facts(new).filter { (before[$0] ?? 0) < (after[$0] ?? 0) }
        return (Array(NSOrderedSet(array: missing)) as? [String] ?? missing, Array(NSOrderedSet(array: added)) as? [String] ?? added)
    }
}

// MARK: - Quotes With Source

public struct SelectionSourceReference: Equatable, Sendable {
    public let title: String?
    public let url: URL?

    /// Drops what must not leave the machine by accident: non-web URLs (local paths), queries that carry
    /// credentials, fragments with parameters, and absolute paths used as window titles.
    public init(title: String?, url: URL?) {
        var safeURL: URL?
        if let url, let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
           var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            let secretName = #"(?i)(token|key|sig|signature|auth|session|secret|password|passwd|code|credential|jwt|access)"#
            if parts.queryItems?.contains(where: { $0.name.range(of: secretName, options: .regularExpression) != nil }) == true {
                parts.query = nil
            }
            if parts.fragment?.contains("=") == true { parts.fragment = nil }
            parts.user = nil
            parts.password = nil
            safeURL = parts.url
        }
        self.url = safeURL
        var cleanTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let t = cleanTitle, t.hasPrefix("/") || t.hasPrefix("~/") {
            cleanTitle = (t as NSString).lastPathComponent
        }
        self.title = (cleanTitle?.isEmpty ?? true) ? nil : cleanTitle
    }

    public var isEmpty: Bool { title == nil && url == nil }
}

public enum QuoteFormatter {
    /// Markdown blockquote with a source line; without a trustworthy source it is the quote alone.
    public static func markdown(_ text: String, source: SelectionSourceReference?) -> String {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: .newlines)
            .map { $0.isEmpty ? ">" : "> " + $0 }
            .joined(separator: "\n")
        guard let source, !source.isEmpty else { return body }
        let attribution: String
        switch (source.title, source.url) {
        case let (title?, url?): attribution = "[\(title.replacingOccurrences(of: "]", with: "\\]"))](\(url.absoluteString))"
        case let (nil, url?): attribution = "<\(url.absoluteString)>"
        case let (title?, nil): attribution = title
        default: return body
        }
        return body + "\n\n— " + attribution
    }

    public static func plain(_ text: String, source: SelectionSourceReference?) -> String {
        let body = "“" + text.trimmingCharacters(in: .whitespacesAndNewlines) + "”"
        guard let source, !source.isEmpty else { return body }
        let parts = [source.title, source.url?.absoluteString].compactMap { $0 }
        return body + L("\n-- Source: ", "\n—— 来源：") + parts.joined(separator: " ")
    }
}

// MARK: - Explain a Word in Its Sentence

public enum SentenceContext {
    /// The one sentence of `text` that contains `term`, or nil when the term is missing, spans sentences,
    /// or is the whole sentence (then there is no context to explain it by).
    public static func sentence(containing term: String, in text: String) -> String? {
        let needle = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty, let hit = text.range(of: needle) else { return nil }
        var found: String?
        text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: .bySentences) { sub, range, _, stop in
            if range.lowerBound <= hit.lowerBound && hit.upperBound <= range.upperBound {
                found = sub?.trimmingCharacters(in: .whitespacesAndNewlines)
                stop = true
            }
        }
        guard let found, found.count > needle.count + 1 else { return nil }
        return found
    }

    public static func prompt(term: String, sentence: String) -> String {
        if PopLocalization.isChinese {
            return """
            句子：\(sentence)
            词语：\(term)

            只根据这一句，解释「\(term)」在这里的意思。按三行回答：
            释义：……
            依据：句中的哪些词让你这样判断
            替换：一个在本句中可以替换它的表达
            """
        }
        return """
        Sentence: \(sentence)
        Term: \(term)

        Based strictly on this sentence, explain what "\(term)" means here in three lines:
        Meaning: ...
        Clues: which words in the sentence point to this meaning
        Alternative: a natural phrase that could replace it in this sentence
        """
    }
}
