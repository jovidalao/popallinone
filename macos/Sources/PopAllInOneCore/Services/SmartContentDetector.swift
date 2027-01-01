import Foundation
import AppKit
import NaturalLanguage

// MARK: - Detected Color Value

public struct DetectedColorValue: Equatable, Sendable {
    public let r: Double // 0...1
    public let g: Double
    public let b: Double
    public let a: Double

    public init(r: Double, g: Double, b: Double, a: Double = 1.0) {
        // min/max let NaN through, and Int(round(.nan)) traps: e.g. a selected "hsl(0,nan%,50%)".
        func unit(_ v: Double) -> Double { v.isFinite ? min(max(v, 0), 1) : 0 }
        self.r = unit(r)
        self.g = unit(g)
        self.b = unit(b)
        self.a = a.isFinite ? min(max(a, 0), 1) : 1
    }

    public var r255: Int { Int(round(r * 255)) }
    public var g255: Int { Int(round(g * 255)) }
    public var b255: Int { Int(round(b * 255)) }

    public var hexString: String {
        if a < 0.999 {
            return String(format: "#%02X%02X%02X%02X", r255, g255, b255, Int(round(a * 255)))
        }
        return String(format: "#%02X%02X%02X", r255, g255, b255)
    }

    public var rgbString: String {
        if a < 0.999 {
            return String(format: "rgba(%d, %d, %d, %.2f)", r255, g255, b255, a)
        }
        return "rgb(\(r255), \(g255), \(b255))"
    }

    /// CSS Color 4 `oklch()` via linear sRGB → OKLab (Björn Ottosson's matrices).
    public var oklchString: String {
        func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        let (lr, lg, lb) = (linear(r), linear(g), linear(b))
        let l = cbrt(0.4122214708 * lr + 0.5363325363 * lg + 0.0514459929 * lb)
        let m = cbrt(0.2119034982 * lr + 0.6806995451 * lg + 0.1073969566 * lb)
        let s = cbrt(0.0883024619 * lr + 0.2817188376 * lg + 0.6299787005 * lb)
        let okL = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
        let okA = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
        let okB = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
        let chroma = (okA * okA + okB * okB).squareRoot()
        var hue = chroma < 0.0002 ? 0 : atan2(okB, okA) * 180 / .pi
        if hue < 0 { hue += 360 }
        let core = String(format: "oklch(%.1f%% %.3f %.1f", okL * 100, chroma < 0.0002 ? 0 : chroma, hue)
        return a < 0.999 ? core + String(format: " / %.2f)", a) : core + ")"
    }

    public var hslString: String {
        let maxC = max(r, max(g, b))
        let minC = min(r, min(g, b))
        let delta = maxC - minC
        let l = (maxC + minC) / 2.0
        var h: Double = 0
        var s: Double = 0
        if delta > 0.0001 {
            s = delta / (1.0 - abs(2.0 * l - 1.0))
            if maxC == r {
                h = 60.0 * (((g - b) / delta).truncatingRemainder(dividingBy: 6.0))
            } else if maxC == g {
                h = 60.0 * (((b - r) / delta) + 2.0)
            } else {
                h = 60.0 * (((r - g) / delta) + 4.0)
            }
            if h < 0 { h += 360.0 }
        }
        let hi = Int(round(h))
        let si = Int(round(s * 100))
        let li = Int(round(l * 100))
        if a < 0.999 {
            return String(format: "hsla(%d, %d%%, %d%%, %.2f)", hi, si, li, a)
        }
        return "hsl(\(hi), \(si)%, \(li)%)"
    }

    public var swiftUIString: String {
        if a < 0.999 {
            return String(format: "Color(red: %.3f, green: %.3f, blue: %.3f, opacity: %.2f)", r, g, b, a)
        }
        return String(format: "Color(red: %.3f, green: %.3f, blue: %.3f)", r, g, b)
    }

    public var nsColor: NSColor {
        NSColor(srgbRed: r, green: g, blue: b, alpha: a)
    }
}

// MARK: - Detected Identifier Case Suggestion

public struct DetectedIdentifierTransform: Equatable, Sendable {
    public let title: String
    public let result: String

    public init(title: String, result: String) {
        self.title = title
        self.result = result
    }
}

// MARK: - Smart Semantic Detection Result

public struct SmartContentAnalysis: Equatable, Sendable {
    public var url: URL?
    /// Several web links in one selection (2 to 10), to open together.
    public var links: [URL] = []
    public var email: String?
    public var phoneNumber: String?
    public var existingLocalFileURL: URL?
    /// Whether `existingLocalFileURL` is a folder. An app or a project that Finder shows as one file is none.
    public var isLocalFolder: Bool = false
    /// The folder itself, or the one that the file is in.
    public var localFolderURL: URL? { isLocalFolder ? existingLocalFileURL : existingLocalFileURL?.deletingLastPathComponent() }
    public var color: DetectedColorValue?
    public var timestampDate: Date?
    public var timestampFormatted: String?
    public var timestampIsISOInput: Bool = false
    public var mathFormattedResult: String?
    public var prettyJSON: String?
    public var decodedJWTMarkdown: String?
    public var decodedBase64: String?
    public var decodedURLText: String?
    public var cronDescription: String?
    public var isCodeOrError: Bool = false
    public var cleanShellCommand: String?
    public var identifierTransform: DetectedIdentifierTransform?
    public var needsPanguSpacing: Bool = false
    public var singleLookupWord: String?
    /// For one misspelled word in a text field: what it was meant to be (`SpellingSuggestion`), set by the caller that knows it can be edited.
    public var spellingGuesses: [String] = []
    public var isForeignToSystemLocale: Bool = false
    public var isReadingExcerpt: Bool = false
    public var dominantLanguageCode: String?
    public var entity: DetectedEntity?

    public init() {}

    /// Already recognised as something exact, so a date or a unit inside it means nothing.
    fileprivate var isExactFormat: Bool {
        url != nil || email != nil || existingLocalFileURL != nil || color != nil || timestampDate != nil || mathFormattedResult != nil
            || prettyJSON != nil || decodedJWTMarkdown != nil || cronDescription != nil || cleanShellCommand != nil || isCodeOrError
    }

    public var summaryTags: [String] {
        var tags: [String] = []
        if url != nil { tags.append(L("URL", "链接")) }
        if email != nil { tags.append(L("Email", "邮箱")) }
        if phoneNumber != nil { tags.append(L("Phone", "电话")) }
        if existingLocalFileURL != nil { tags.append(L("Local Path", "本地路径")) }
        if let color { tags.append(L("Color \(color.hexString)", "色值 \(color.hexString)")) }
        if let ts = timestampFormatted { tags.append(L("Time \(ts)", "时间 \(ts)")) }
        if let math = mathFormattedResult { tags.append(L("Math = \(math)", "计算 = \(math)")) }
        if prettyJSON != nil { tags.append("JSON") }
        if decodedJWTMarkdown != nil { tags.append("JWT") }
        if decodedBase64 != nil { tags.append("Base64") }
        if decodedURLText != nil { tags.append(L("URL-Encoded", "URL 编码")) }
        if let cron = cronDescription { tags.append("Cron \(cron)") }
        if cleanShellCommand != nil { tags.append(L("Shell Command", "终端命令")) }
        if isCodeOrError { tags.append(L("Code", "代码片段")) }
        if identifierTransform != nil { tags.append(L("Identifier", "变量命名")) }
        if singleLookupWord != nil { tags.append(L("Word", "单词")) }
        else if isForeignToSystemLocale { tags.append(L("Foreign Text", "外语文本")) }
        if isReadingExcerpt { tags.append(L("Excerpt", "文章摘录")) }
        if let entity { tags.append(entity.summaryTag) }
        return tags
    }
}

// MARK: - Smart Content Detector

public enum SmartContentDetector {
    static let heavyScanLimit = 20_000

    /// A new NLLanguageRecognizer costs ~0.29 ms (most of a one-word analysis); a reused one ~0.05 ms.
    private static let languageRecognizer = NLLanguageRecognizer()
    private static let languageRecognizerLock = NSLock()

    static func dominantLanguage(of text: String) -> NLLanguage? {
        languageRecognizerLock.withLock {
            languageRecognizer.reset()
            languageRecognizer.processString(text)
            return languageRecognizer.dominantLanguage
        }
    }

    private static let recognizedBareTLDs: Set<String> = [
        "com", "org", "net", "io", "dev", "ai", "app", "cn", "design", "co",
        "me", "gov", "edu", "cc", "gg", "xyz", "to", "tv", "so", "pro",
        "tech", "cloud", "info", "jp", "uk", "de", "fr", "au", "ca", "hk", "tw", "kr", "sg"
    ]

    /// `analyze` plus what only the system's asynchronous detector finds.
    public static func analyzeFully(text: String?, preferences: SmartDetectionPreferences) async -> SmartContentAnalysis {
        var result = analyze(text: text, preferences: preferences)
        guard preferences.isEnabled, preferences.detectsEntities, !result.isExactFormat else { return result }
        result.entity = await EntityDetector.detect(in: text)
        if case .parcel = result.entity {
            result.phoneNumber = nil
            result.decodedBase64 = nil
        }
        return result
    }

    public static func analyze(
        text: String?,
        preferences: SmartDetectionPreferences = SmartDetectionPreferences()
    ) -> SmartContentAnalysis {
        var result = SmartContentAnalysis()
        guard preferences.isEnabled,
              let raw = text else {
            return result
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return result }

        let isSingleLine = !trimmed.contains("\n") && !trimmed.contains("\r")
        let length = trimmed.count
        // Multi-line scans (cue searches, stack-frame regex, per-scalar language counts) only need a prefix:
        // on a ⌘A of a huge log they would otherwise delay the capsule by seconds (PopClip 2021.9, Maccy #1524).
        var probe = length > Self.heavyScanLimit ? String(trimmed.prefix(Self.heavyScanLimit)) : trimmed
        probe.makeContiguousUTF8() // AX text arrives bridged; the byte-level cue scans below need native UTF-8

        // 1. Language detection (lightweight NLLanguageRecognizer)
        if length >= 2 && length <= 2000 {
            result.dominantLanguageCode = dominantLanguage(of: trimmed)?.rawValue
        }

        // 2. Email
        if preferences.detectEmails && isSingleLine && length <= 254 {
            result.email = detectEmail(trimmed)
        }

        // 3. URL (full http/https or bare domain)
        if preferences.detectURLs && result.email == nil && isSingleLine && length <= 2048 {
            result.url = detectURL(trimmed)
        }

        if preferences.detectURLs && result.url == nil {
            result.links = detectLinks(probe)
        }

        // 4. Existing Local File / Folder Path
        if preferences.detectLocalPaths && isSingleLine && length <= 1024 {
            result.existingLocalFileURL = detectExistingLocalPath(trimmed)
            result.isLocalFolder = result.existingLocalFileURL.map(isFolder) ?? false
        }

        // 5. Color literal (#HEX / rgb() / hsl())
        if preferences.detectColors && isSingleLine && length <= 64 {
            result.color = detectColor(trimmed)
        }

        // 6. Unix Timestamp or ISO-8601 Date
        if preferences.detectTimestamps && isSingleLine && length <= 40 && result.url == nil && result.color == nil {
            if let ts = detectTimestamp(trimmed) {
                result.timestampDate = ts.date
                result.timestampFormatted = ts.formatted
                result.timestampIsISOInput = ts.isISO
            }
        }

        // 7. Phone Number (guarded against timestamps & IPs & dates)
        if preferences.detectPhones && isSingleLine && result.timestampDate == nil && result.url == nil && result.email == nil {
            result.phoneNumber = detectPhoneNumber(trimmed)
        }

        // 8. Safe Math Expression (guarded against dates, phone numbers, timestamps, URLs)
        if preferences.detectMath && isSingleLine && length <= 80
            && result.url == nil && result.email == nil && result.timestampDate == nil && result.phoneNumber == nil {
            result.mathFormattedResult = evaluateSafeMath(trimmed)
        }

        // 9. JWT Token (offline header + payload decoder)
        if preferences.detectJWT && isSingleLine && length >= 30 && length <= 8192 {
            result.decodedJWTMarkdown = decodeJWT(trimmed)
        }

        // 10. JSON
        if preferences.detectJSON && result.decodedJWTMarkdown == nil && length >= 2 && length <= 200_000 {
            result.prettyJSON = formatJSONIfValid(trimmed)
        }

        // 11. URL-Encoded / Base64
        if preferences.detectEncodedText && isSingleLine && result.url == nil && result.decodedJWTMarkdown == nil && result.prettyJSON == nil {
            if let urlDecoded = detectURLEncoded(trimmed) {
                result.decodedURLText = urlDecoded
            } else if let b64 = detectBase64(trimmed) {
                result.decodedBase64 = b64
            }
        }

        // 11.5. Standard 5-field Cron Expression
        if preferences.detectCron && isSingleLine && length >= 9 && length <= 48 && result.url == nil && result.mathFormattedResult == nil {
            result.cronDescription = describeCronExpression(trimmed)
        }

        // 12. Code (incl. error logs)
        if preferences.detectCodeSnippets && result.url == nil && result.email == nil && result.color == nil && result.mathFormattedResult == nil {
            result.isCodeOrError = detectCodeOrError(probe)
        }

        // 13. Prompt-prefixed Shell Command (`$ brew install ...`, `% git status`) -> 1-click clean copy without prompt symbol
        if isSingleLine && length >= 5 && length <= 600 && result.url == nil {
            result.cleanShellCommand = detectPromptedShellCommand(trimmed)
        }

        // 14. Single Code Identifier (`snake_case` <-> `camelCase`)
        if isSingleLine && length >= 4 && length <= 72
            && result.url == nil && result.email == nil && result.existingLocalFileURL == nil
            && result.decodedBase64 == nil && result.decodedJWTMarkdown == nil {
            result.identifierTransform = detectIdentifierCaseTransform(trimmed)
        }

        // 15. Single Lookup Word, Foreign-to-System Language Mismatch, Pangu Spacing & Reading Excerpt (100% Local!)
        if result.url == nil && result.email == nil && result.phoneNumber == nil
            && result.color == nil && result.mathFormattedResult == nil
            && result.prettyJSON == nil && result.decodedJWTMarkdown == nil && result.decodedBase64 == nil {
            if isSingleLine && result.identifierTransform == nil {
                result.singleLookupWord = detectSingleLookupWord(trimmed)
            }
            result.isForeignToSystemLocale = detectForeignToSystemLocale(
                probe,
                dominantLanguageCode: result.dominantLanguageCode
            )
            result.needsPanguSpacing = detectNeedsPanguSpacing(trimmed)
            if !result.isCodeOrError && length >= 36 && length <= 4000 {
                result.isReadingExcerpt = detectReadingExcerpt(trimmed)
            }
        }

        return result
    }

    // MARK: - Detectors

    private static func detectEmail(_ text: String) -> String? {
        var candidate = text
        if candidate.lowercased().hasPrefix("mailto:") {
            candidate = String(candidate.dropFirst(7))
        }
        let pattern = #"^[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,24}$"#
        guard candidate.range(of: pattern, options: .regularExpression) != nil else { return nil }
        return candidate
    }

    /// Only links written out with their scheme: a selection full of file names must not turn into web pages.
    private static func detectLinks(_ text: String) -> [URL] {
        guard text.components(separatedBy: "://").count > 2, let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return [] }
        var seen: Set<URL> = []
        let links = detector.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap(\.url)
            .filter { ["http", "https"].contains($0.scheme?.lowercased()) && seen.insert($0).inserted }
        return (2...10).contains(links.count) ? links : []
    }

    private static func detectURL(_ text: String) -> URL? {
        guard !text.contains(" "), !text.contains("\t") else { return nil }
        if let url = URL(string: text),
           let scheme = url.scheme?.lowercased(),
           ["http", "https"].contains(scheme),
           let host = url.host,
           host.contains(".") || host == "localhost" {
            return url
        }

        // Localhost / loopback dev server with explicit port like `localhost:3000/api` or `127.0.0.1:8080`
        if text.range(of: #"^(localhost|127\.0\.0\.1|0\.0\.0\.0):\d{2,5}(/.*)?$"#, options: .regularExpression) != nil {
            return URL(string: "http://\(text)")
        }

        // Bare domain like `github.com/apple/swift` or `icons.kubai.design`
        guard !text.contains("://"),
              !text.hasPrefix("/"),
              !text.hasPrefix("~"),
              !text.contains("@") else {
            return nil
        }

        let hostPart = text.split(separator: "/", maxSplits: 1).first.map(String.init) ?? text
        let hostWithoutPort = hostPart.split(separator: ":", maxSplits: 1).first.map(String.init) ?? hostPart
        let labels = hostWithoutPort.split(separator: ".").map(String.init)
        guard labels.count >= 2 else { return nil }
        guard let tld = labels.last?.lowercased(), recognizedBareTLDs.contains(tld) else { return nil }

        let labelRegex = #"^[A-Za-z0-9]([A-Za-z0-9\-]{0,61}[A-Za-z0-9])?$"#
        guard labels.allSatisfy({ $0.range(of: labelRegex, options: .regularExpression) != nil }) else {
            return nil
        }
        // Avoid matching version strings like `1.0.com` where first label is numeric only and no path
        if labels.dropLast().allSatisfy({ $0.allSatisfy(\.isNumber) }) {
            return nil
        }
        return URL(string: "https://\(text)")
    }

    private static func detectExistingLocalPath(_ text: String) -> URL? {
        var candidate = text
        // Strip matching surrounding quotes if copied from terminal
        if (candidate.hasPrefix("\"") && candidate.hasSuffix("\"")) ||
           (candidate.hasPrefix("'") && candidate.hasSuffix("'")) {
            candidate = String(candidate.dropFirst().dropLast())
        }
        guard candidate.hasPrefix("/") || candidate.hasPrefix("~/") else { return nil }
        let expanded = (candidate as NSString).expandingTildeInPath
        guard FileManager.default.fileExists(atPath: expanded) else { return nil }
        return URL(fileURLWithPath: expanded)
    }

    private static func isFolder(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else { return false }
        return (try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isPackageKey]))?.isPackage != true
    }

    public static func detectColor(_ text: String) -> DetectedColorValue? {
        let s = text.trimmingCharacters(in: .whitespacesAndNewlines)

        // Hex: #RGB, #RRGGBB, #RRGGBBAA
        if s.hasPrefix("#") {
            let hex = String(s.dropFirst())
            guard hex.allSatisfy(\.isHexDigit) else { return nil }
            if hex.count == 3, let val = UInt64(hex, radix: 16) {
                let r = Double((val >> 8) & 0xF) / 15.0
                let g = Double((val >> 4) & 0xF) / 15.0
                let b = Double(val & 0xF) / 15.0
                return DetectedColorValue(r: r, g: g, b: b, a: 1.0)
            } else if hex.count == 6, let val = UInt64(hex, radix: 16) {
                let r = Double((val >> 16) & 0xFF) / 255.0
                let g = Double((val >> 8) & 0xFF) / 255.0
                let b = Double(val & 0xFF) / 255.0
                return DetectedColorValue(r: r, g: g, b: b, a: 1.0)
            } else if hex.count == 8, let val = UInt64(hex, radix: 16) {
                let r = Double((val >> 24) & 0xFF) / 255.0
                let g = Double((val >> 16) & 0xFF) / 255.0
                let b = Double((val >> 8) & 0xFF) / 255.0
                let a = Double(val & 0xFF) / 255.0
                return DetectedColorValue(r: r, g: g, b: b, a: a)
            }
            return nil
        }

        // rgb(r, g, b) / rgba(r, g, b, a)
        let lower = s.lowercased()
        if (lower.hasPrefix("rgb(") || lower.hasPrefix("rgba(")) && lower.hasSuffix(")") {
            guard let open = lower.firstIndex(of: "(") else { return nil }
            let inner = String(lower[lower.index(after: open)..<lower.index(before: lower.endIndex)])
            let parts = inner.split(whereSeparator: { $0 == "," || $0 == "/" }).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 3 || parts.count == 4,
                  let rv = Double(parts[0]), let gv = Double(parts[1]), let bv = Double(parts[2]),
                  (0...255).contains(rv), (0...255).contains(gv), (0...255).contains(bv) else {
                return nil
            }
            let av: Double
            if parts.count == 4 {
                if parts[3].hasSuffix("%"), let pct = Double(parts[3].dropLast()) {
                    av = pct / 100.0
                } else if let aNum = Double(parts[3]) {
                    av = aNum
                } else {
                    return nil
                }
            } else {
                av = 1.0
            }
            return DetectedColorValue(r: rv / 255.0, g: gv / 255.0, b: bv / 255.0, a: av)
        }

        // hsl(h, s%, l%) / hsla(h, s%, l%, a)
        if (lower.hasPrefix("hsl(") || lower.hasPrefix("hsla(")) && lower.hasSuffix(")") {
            guard let open = lower.firstIndex(of: "(") else { return nil }
            let inner = String(lower[lower.index(after: open)..<lower.index(before: lower.endIndex)])
            let parts = inner.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 3 || parts.count == 4,
                  let h = Double(parts[0].replacingOccurrences(of: "deg", with: "")),
                  parts[1].hasSuffix("%"), parts[2].hasSuffix("%"),
                  let sPct = Double(parts[1].dropLast()),
                  let lPct = Double(parts[2].dropLast()) else {
                return nil
            }
            let av = parts.count == 4 ? (Double(parts[3]) ?? 1.0) : 1.0
            let rgb = hslToRGB(h: h, s: sPct / 100.0, l: lPct / 100.0)
            return DetectedColorValue(r: rgb.r, g: rgb.g, b: rgb.b, a: av)
        }

        return nil
    }

    private static func hslToRGB(h: Double, s: Double, l: Double) -> (r: Double, g: Double, b: Double) {
        let hue = ((h.truncatingRemainder(dividingBy: 360)) + 360).truncatingRemainder(dividingBy: 360)
        let c = (1.0 - abs(2.0 * l - 1.0)) * s
        let x = c * (1.0 - abs((hue / 60.0).truncatingRemainder(dividingBy: 2.0) - 1.0))
        let m = l - c / 2.0
        let (r1, g1, b1): (Double, Double, Double)
        switch hue {
        case 0..<60: (r1, g1, b1) = (c, x, 0)
        case 60..<120: (r1, g1, b1) = (x, c, 0)
        case 120..<180: (r1, g1, b1) = (0, c, x)
        case 180..<240: (r1, g1, b1) = (0, x, c)
        case 240..<300: (r1, g1, b1) = (x, 0, c)
        default: (r1, g1, b1) = (c, 0, x)
        }
        return (r1 + m, g1 + m, b1 + m)
    }

    private static func detectTimestamp(_ text: String) -> (date: Date, formatted: String, isISO: Bool)? {
        // Built only once the text looks like a timestamp: a DateFormatter costs ~1 ms and this runs on every selection.
        func format(_ d: Date) -> String {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
            return formatter.string(from: d)
        }

        // 10-digit Unix seconds or 13-digit Unix milliseconds (between 2001-09-09 and 2100-01-01)
        if text.allSatisfy(\.isNumber) {
            if text.count == 10, let sec = Double(text), sec >= 1_000_000_000, sec <= 4_102_444_800 {
                let d = Date(timeIntervalSince1970: sec)
                return (d, format(d), false)
            }
            if text.count == 13, let ms = Double(text), ms >= 1_000_000_000_000, ms <= 4_102_444_800_000 {
                let d = Date(timeIntervalSince1970: ms / 1000.0)
                return (d, format(d), false)
            }
            return nil
        }

        // ISO-8601 with time component (e.g. 2026-12-16T01:15:00Z or 2026-12-16T01:15:00+08:00)
        if text.contains("T") && text.contains("-") && text.contains(":") {
            let iso = ISO8601DateFormatter()
            iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let d = iso.date(from: text) {
                return (d, format(d), true)
            }
            iso.formatOptions = [.withInternetDateTime]
            if let d = iso.date(from: text) {
                return (d, format(d), true)
            }
        }
        return nil
    }

    private static func detectPhoneNumber(_ text: String) -> String? {
        let allowed = CharacterSet(charactersIn: "0123456789+-() ")
        guard text.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return nil }
        let digits = text.filter(\.isNumber)
        guard digits.count >= 7 && digits.count <= 15 else { return nil }

        // Reject dates like 2026-12-16 or arithmetic like 100-200
        if text.range(of: #"^\d{4}-\d{1,2}-\d{1,2}$"#, options: .regularExpression) != nil { return nil }
        // Accept international (+...), Chinese 11-digit mobile (1[3-9]xxxxxxxxx), or formatted numbers with spaces/dashes/parens
        if text.hasPrefix("+") && digits.count >= 8 { return text }
        if digits.count == 11 && text == digits && digits.range(of: #"^1[3-9]\d{9}$"#, options: .regularExpression) != nil {
            return text
        }
        if (text.contains("-") || text.contains("(") || text.contains(" ")) && digits.count >= 8 {
            // Ensure it looks like a phone pattern, not `1234 - 5678` math
            let phoneRegex = #"^(\+?\d{1,3}[\s\-]?)?(\(?\d{2,4}\)?[\s\-])\d{3,4}[\s\-]?\d{3,4}$"#
            if text.range(of: phoneRegex, options: .regularExpression) != nil {
                return text
            }
        }
        return nil
    }

    // MARK: - Pure Swift Safe Recursive-Descent Math Evaluator (Zero ObjC NSExpression Crashes!)

    public static func evaluateSafeMath(_ text: String) -> String? {
        var cleaned = text
            .replacingOccurrences(of: "×", with: "*")
            .replacingOccurrences(of: "÷", with: "/")
            .replacingOccurrences(of: "−", with: "-")
            .replacingOccurrences(of: "（", with: "(")
            .replacingOccurrences(of: "）", with: ")")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // Only strip valid thousands separators like `1,234` or `1,000,000` (reject malformed `1,2 + 3`)
        if cleaned.contains(",") {
            if cleaned.range(of: #"\d,\d{1,2}(?!\d)"#, options: .regularExpression) != nil {
                return nil
            }
            cleaned = cleaned.replacingOccurrences(of: #"(?<=\d),(?=\d{3}(?!\d))"#, with: "", options: .regularExpression)
            if cleaned.contains(",") { return nil }
        }

        guard !cleaned.isEmpty, cleaned.count <= 80 else { return nil }
        // Must contain at least one math operator or sqrt/abs call — plain numbers/dates must NOT trigger!
        let hasOperator = cleaned.contains("+") || cleaned.contains("*") || cleaned.contains("/")
            || cleaned.contains("^") || cleaned.contains("sqrt(") || cleaned.contains("abs(")
            || (cleaned.dropFirst().contains("-") && cleaned.range(of: #"^\d{4}-\d{1,2}-\d{1,2}$"#, options: .regularExpression) == nil)
        guard hasOperator else { return nil }

        // Reject leading/trailing operators that indicate fragment text (e.g. "- 10" bullet or "10 +")
        if cleaned.hasPrefix("*") || cleaned.hasPrefix("/") || cleaned.hasPrefix("^") || cleaned.hasPrefix("+") {
            return nil
        }

        var parser = SafeMathParser(cleaned)
        guard let value = parser.parseExpression(), parser.isAtEnd, value.isFinite else {
            return nil
        }
        return formatMathNumber(value)
    }

    private static func formatMathNumber(_ value: Double) -> String {
        if value == 0 { return "0" }
        let absVal = abs(value)
        // Check scientific notation bounds BEFORE integer rounding so 1e-10 never rounds to misleading `0`!
        if absVal < 1e-5 || absVal >= 1e15 {
            return String(format: "%.6g", value)
        }
        if abs(value - value.rounded()) < 1e-9 {
            return String(Int64(value.rounded()))
        }
        let formatted = String(format: "%.6f", value)
        var s = formatted
        while s.contains(".") && (s.hasSuffix("0") || s.hasSuffix(".")) {
            s.removeLast()
        }
        return s
    }

    public static func describeCronExpression(_ text: String) -> String? {
        let fields = text.split(whereSeparator: \.isWhitespace).map(String.init)
        guard fields.count == 5 else { return nil }
        let fieldPattern = #"^(\*|\*/\d+|\d+(-\d+)?(/\d+)?(,\d+(-\d+)?)*)$"#
        guard fields.allSatisfy({ $0.range(of: fieldPattern, options: .regularExpression) != nil }) else {
            return nil
        }
        let minF = fields[0], hourF = fields[1], domF = fields[2], monF = fields[3], dowF = fields[4]

        // Validate basic bounds on pure integers
        if let m = Int(minF), !(0...59).contains(m) { return nil }
        if let h = Int(hourF), !(0...23).contains(h) { return nil }

        if PopLocalization.isChinese {
            let timePart: String
            if minF == "*" && hourF == "*" {
                timePart = "每分钟"
            } else if minF.hasPrefix("*/"), let step = Int(minF.dropFirst(2)), step > 0, hourF == "*" {
                timePart = "每 \(step) 分钟"
            } else if hourF.hasPrefix("*/"), let step = Int(hourF.dropFirst(2)), step > 0 {
                let mm = Int(minF).map { String(format: ":%02d", $0) } ?? ""
                timePart = "每 \(step) 小时\(mm)"
            } else if let m = Int(minF), let h = Int(hourF) {
                timePart = String(format: "%02d:%02d", h, m)
            } else if let m = Int(minF), hourF == "*" {
                timePart = String(format: "每小时第 %02d 分", m)
            } else {
                timePart = "\(hourF):\(minF)"
            }

            let dayPart: String
            if domF == "*" && monF == "*" && dowF == "*" {
                dayPart = (timePart.hasPrefix("每")) ? "" : "每天 "
            } else if domF == "*" && monF == "*" && (dowF == "1-5" || dowF == "MON-FRI") {
                dayPart = "工作日 "
            } else if domF == "*" && monF == "*" && (dowF == "0,6" || dowF == "6,0") {
                dayPart = "周末 "
            } else if domF == "*" && monF == "*", let dow = Int(dowF), (0...7).contains(dow) {
                let names = ["周日", "周一", "周二", "周三", "周四", "周五", "周六", "周日"]
                dayPart = "每\(names[dow]) "
            } else if monF == "*" && dowF == "*", let dom = Int(domF), (1...31).contains(dom) {
                dayPart = "每月 \(dom) 日 "
            } else {
                dayPart = "定时 "
            }
            return "\(dayPart)\(timePart)"
        }

        let timePart: String
        let isRecurringInterval: Bool
        if minF == "*" && hourF == "*" {
            timePart = "Every minute"
            isRecurringInterval = true
        } else if minF.hasPrefix("*/"), let step = Int(minF.dropFirst(2)), step > 0, hourF == "*" {
            timePart = "Every \(step) min"
            isRecurringInterval = true
        } else if hourF.hasPrefix("*/"), let step = Int(hourF.dropFirst(2)), step > 0 {
            let mm = Int(minF).map { String(format: " at :%02d", $0) } ?? ""
            timePart = "Every \(step) hr\(mm)"
            isRecurringInterval = true
        } else if let m = Int(minF), let h = Int(hourF) {
            timePart = String(format: "%02d:%02d", h, m)
            isRecurringInterval = false
        } else if let m = Int(minF), hourF == "*" {
            timePart = String(format: "Hourly at :%02d", m)
            isRecurringInterval = true
        } else {
            timePart = "\(hourF):\(minF)"
            isRecurringInterval = false
        }

        if domF == "*" && monF == "*" && dowF == "*" {
            return isRecurringInterval ? timePart : "Daily at \(timePart)"
        } else if domF == "*" && monF == "*" && (dowF == "1-5" || dowF == "MON-FRI") {
            return isRecurringInterval ? "Weekdays · \(timePart)" : "Weekdays at \(timePart)"
        } else if domF == "*" && monF == "*" && (dowF == "0,6" || dowF == "6,0") {
            return isRecurringInterval ? "Weekends · \(timePart)" : "Weekends at \(timePart)"
        } else if domF == "*" && monF == "*", let dow = Int(dowF), (0...7).contains(dow) {
            let names = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
            return isRecurringInterval ? "Every \(names[dow]) · \(timePart)" : "Every \(names[dow]) at \(timePart)"
        } else if monF == "*" && dowF == "*", let dom = Int(domF), (1...31).contains(dom) {
            return isRecurringInterval ? "Day \(dom) monthly · \(timePart)" : "Day \(dom) monthly at \(timePart)"
        } else {
            return "Scheduled · \(timePart)"
        }
    }

    // MARK: - JSON / JWT / Base64 / URL-Decode / Code Detection

    private static func formatJSONIfValid(_ text: String) -> String? {
        guard (text.hasPrefix("{") && text.hasSuffix("}")) || (text.hasPrefix("[") && text.hasSuffix("]")) else {
            return nil
        }
        guard let data = text.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data),
              let prettyData = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
              let prettyStr = String(data: prettyData, encoding: .utf8) else {
            return nil
        }
        return prettyStr
    }

    private static func decodeJWT(_ text: String) -> String? {
        guard text.hasPrefix("eyJ") else { return nil }
        let parts = text.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3,
              let headerData = base64URLDecode(parts[0]),
              let payloadData = base64URLDecode(parts[1]),
              let headerObj = try? JSONSerialization.jsonObject(with: headerData) as? [String: Any],
              let payloadObj = try? JSONSerialization.jsonObject(with: payloadData) as? [String: Any] else {
            return nil
        }

        let prettyHeader = prettyJSONString(headerObj) ?? "{}"
        let prettyPayload = prettyJSONString(payloadObj) ?? "{}"

        var notes: [String] = []
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd HH:mm:ss"
        if let exp = payloadObj["exp"] as? Double {
            let d = Date(timeIntervalSince1970: exp)
            let state = d < Date() ? L("Expired", "已过期") : L("Valid", "有效")
            notes.append(L(
                "- **Expires (`exp`)**: `\(df.string(from: d))` (\(state))",
                "- **过期时间 (`exp`)**：`\(df.string(from: d))`（\(state)）"
            ))
        }
        if let iat = payloadObj["iat"] as? Double {
            let d = Date(timeIntervalSince1970: iat)
            notes.append(L(
                "- **Issued At (`iat`)**: `\(df.string(from: d))`",
                "- **签发时间 (`iat`)**：`\(df.string(from: d))`"
            ))
        }

        let noteSection = notes.isEmpty ? "" : "\n" + notes.joined(separator: "\n") + "\n"
        let heading = L("### Decoded JWT (On-Device)", "### JWT 本地解析结果")
        return """
        \(heading)
        \(noteSection)
        **Header**
        ```json
        \(prettyHeader)
        ```

        **Payload**
        ```json
        \(prettyPayload)
        ```
        """
    }

    private static func base64URLDecode(_ segment: String) -> Data? {
        var s = segment.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        let rem = s.count % 4
        if rem > 0 { s += String(repeating: "=", count: 4 - rem) }
        return Data(base64Encoded: s)
    }

    private static func prettyJSONString(_ obj: Any) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    private static func detectURLEncoded(_ text: String) -> String? {
        guard text.contains("%"), let regex = try? NSRegularExpression(pattern: "%[0-9A-Fa-f]{2}") else { return nil }
        let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
        let matchCount = regex.numberOfMatches(in: text, range: nsRange)
        guard matchCount >= 2,
              let decoded = text.removingPercentEncoding,
              decoded != text,
              !decoded.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return decoded
    }

    private static func detectBase64(_ text: String) -> String? {
        guard text.count >= 12, text.count <= 4096, text.count % 4 == 0 else { return nil }
        guard text.range(of: #"^[A-Za-z0-9+/]+={0,2}$"#, options: .regularExpression) != nil else { return nil }
        // Avoid false positives on plain English CamelCase identifiers (must contain padding `=`, digits, or `+`/`/`, OR mixed case with length >= 16)
        let hasBase64Cue = text.hasSuffix("=") || text.contains("+") || text.contains("/") || text.contains(where: \.isNumber)
        guard hasBase64Cue else { return nil }
        guard let data = Data(base64Encoded: text),
              let str = String(data: data, encoding: .utf8),
              str.count >= 4,
              str != text else {
            return nil
        }
        // Verify decoded string is mostly readable printable characters (not random binary noise)
        let printableCount = str.unicodeScalars.filter { scalar in
            !CharacterSet.controlCharacters.contains(scalar) || scalar == "\n" || scalar == "\t" || scalar == "\r"
        }.count
        guard Double(printableCount) / Double(max(str.unicodeScalars.count, 1)) >= 0.92 else { return nil }
        return str
    }

    private static func detectCodeOrError(_ text: String) -> Bool {
        let cues = [
            "func ", "struct ", "class ", "import ", "const ", "let ", "var ", "def ",
            "return ", "async ", "await ", "Traceback (most recent", "Exception",
            "fatalError", "NullPointerException", "TypeError:", "SyntaxError:", "Error:",
            "SELECT ", "INSERT INTO ", "CREATE TABLE ", "-> ", "=> ", "#include", "package "
        ]
        var hits = 0
        for cue in cues where utf8Contains(text, cue) {
            hits += 1
            if hits >= 2 { return true }
        }
        if utf8Contains(text, "\n") && hits >= 1 && (utf8Contains(text, "{") || utf8Contains(text, "(") || utf8Contains(text, ":")) {
            return true
        }
        if utf8Contains(text, "Traceback (most recent") || utf8Contains(text, "fatalError(") || utf8Contains(text, "TypeError:") || utf8Contains(text, "SyntaxError:") {
            return true
        }
        return false
    }

    /// Byte search for the ASCII cues above: ~25× faster than `String.contains` (0.013 vs 0.33 ms per 20 KB scan,
    /// measured). The code detector tries ~27 cues on up to `heavyScanLimit` characters before the capsule shows.
    static func utf8Contains(_ text: String, _ cue: String) -> Bool {
        text.utf8.withContiguousStorageIfAvailable { hay in
            cue.utf8.withContiguousStorageIfAvailable { needle in
                memmem(hay.baseAddress, hay.count, needle.baseAddress, needle.count) != nil
            }
        }.flatMap { $0 } ?? text.contains(cue)
    }

    private static func detectPromptedShellCommand(_ text: String) -> String? {
        let prefixes = ["$ ", "% ", "❯ ", "> "]
        for prefix in prefixes where text.hasPrefix(prefix) {
            let body = String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            guard body.count >= 3 else { return nil }
            let firstToken = body.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? ""
            let knownCLIs: Set<String> = [
                "git", "brew", "npm", "pnpm", "yarn", "bun", "npx", "cargo", "swift", "xcodebuild",
                "xcrun", "python", "python3", "pip", "pip3", "uv", "docker", "kubectl", "curl",
                "wget", "ssh", "scp", "rsync", "cd", "ls", "cat", "grep", "rg", "find", "mkdir",
                "rm", "cp", "mv", "chmod", "chown", "sudo", "make", "cmake", "go", "claude", "codex",
                "ollama", "gh", "pod", "flutter", "tar", "unzip", "open", "killall", "launchctl"
            ]
            if knownCLIs.contains(firstToken) || firstToken.hasPrefix("./") || firstToken.hasPrefix("/") {
                return body
            }
        }
        return nil
    }

    private static func detectIdentifierCaseTransform(_ text: String) -> DetectedIdentifierTransform? {
        guard !text.contains(" "), !text.contains("\t") else { return nil }
        // snake_case -> camelCase (e.g. `user_profile_id`, `max_primary_actions`)
        if text.range(of: #"^[a-z][a-z0-9]*(_[a-z0-9]+)+$"#, options: .regularExpression) != nil {
            let camel = TextTransformations.apply(.camelCase, to: text)
            if camel != text && !camel.isEmpty {
                return DetectedIdentifierTransform(title: L("To camelCase", "转为 camelCase"), result: camel)
            }
        }
        // camelCase / PascalCase -> snake_case (e.g. `userProfileId`, `SmartContentDetector`)
        if text.range(of: #"^[a-zA-Z][a-z0-9]+([A-Z][a-z0-9]+)+$"#, options: .regularExpression) != nil {
            let snake = TextTransformations.apply(.snakeCase, to: text)
            if snake != text && !snake.isEmpty {
                return DetectedIdentifierTransform(title: L("To snake_case", "转为 snake_case"), result: snake)
            }
        }
        return nil
    }

    private static func detectSingleLookupWord(_ text: String) -> String? {
        let edges = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".,!?;:()[]‘’“”«»，。！？；：（）「」《》'\""))
        let word = text.trimmingCharacters(in: edges)
        guard word.count >= 2, word.utf8.count <= 64,
              !word.contains(" "), !word.contains("/"), !word.contains("."), !word.contains("_"),
              word.allSatisfy({ $0.isLetter || $0 == "-" || $0 == "'" || $0 == "’" }) else {
            return nil
        }
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = word
        let fullRange = word.startIndex..<word.endIndex
        guard tokenizer.tokenRange(at: fullRange.lowerBound) == fullRange else { return nil }
        return word
    }

    private static func detectForeignToSystemLocale(
        _ text: String,
        dominantLanguageCode: String?,
        preferredLocaleIdentifier: String? = Locale.preferredLanguages.first
    ) -> Bool {
        let letters = text.unicodeScalars.filter { CharacterSet.letters.contains($0) }
        guard letters.count >= 3 else { return false }
        let cjkCount = letters.filter { scalar in
            (0x4E00...0x9FFF).contains(scalar.value)
                || (0x3400...0x4DBF).contains(scalar.value)
                || (0x3040...0x30FF).contains(scalar.value)
                || (0xAC00...0xD7AF).contains(scalar.value)
        }.count
        let chineseCount = letters.filter { scalar in
            (0x4E00...0x9FFF).contains(scalar.value) || (0x3400...0x4DBF).contains(scalar.value)
        }.count

        let sysLang = (preferredLocaleIdentifier ?? "zh-Hans").lowercased()
        let userPrefersChinese = sysLang.hasPrefix("zh")

        if userPrefersChinese {
            if let dom = dominantLanguageCode?.lowercased(), !dom.hasPrefix("zh"), dom != "und" {
                // Predominantly non-Chinese letters
                if Double(chineseCount) / Double(letters.count) < 0.20 {
                    return true
                }
            }
            // Pure Latin words/sentences with zero Chinese characters
            if cjkCount == 0 && letters.count >= 4 {
                return true
            }
            return false
        } else {
            // Non-Chinese system locale: Chinese / Japanese / Korean text or non-matching dominant language triggers translation
            if Double(cjkCount) / Double(letters.count) >= 0.25 {
                return true
            }
            if let dom = dominantLanguageCode?.lowercased(),
               let sysPrefix = sysLang.split(separator: "-").first.map(String.init),
               !dom.hasPrefix(sysPrefix), dom != "und" {
                return true
            }
            return false
        }
    }

    private static func detectNeedsPanguSpacing(_ text: String) -> Bool {
        guard text.count >= 6, text.count <= 2000 else { return false }
        // At least 2 direct collisions between Han characters and ASCII alphanumeric without whitespace
        guard let regex = try? NSRegularExpression(pattern: #"([\u4e00-\u9fa5][A-Za-z0-9])|([A-Za-z0-9][\u4e00-\u9fa5])"#) else {
            return false
        }
        let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.numberOfMatches(in: text, range: nsRange) >= 2
    }

    private static func detectReadingExcerpt(_ text: String) -> Bool {
        let sentencePunctuation: Set<Character> = ["。", "，", "！", "？", "；", ".", ",", "!", "?", ";", ":", "—"]
        let punctCount = text.filter { sentencePunctuation.contains($0) }.count
        let spaceOrCJK = text.contains(" ") || text.unicodeScalars.contains(where: { (0x4E00...0x9FFF).contains($0.value) })
        return punctCount >= 1 && spaceOrCJK
    }
}

// MARK: - Safe Recursive-Descent Math Parser

private struct SafeMathParser {
    private let chars: [Character]
    private var idx: Int = 0

    init(_ input: String) {
        self.chars = Array(input)
    }

    var isAtEnd: Bool {
        var i = idx
        while i < chars.count && chars[i].isWhitespace { i += 1 }
        return i >= chars.count
    }

    private mutating func skipWhitespace() {
        while idx < chars.count && chars[idx].isWhitespace { idx += 1 }
    }

    private mutating func peek() -> Character? {
        skipWhitespace()
        return idx < chars.count ? chars[idx] : nil
    }

    mutating func parseExpression() -> Double? {
        guard var lhs = parseTerm() else { return nil }
        while let ch = peek(), ch == "+" || ch == "-" {
            idx += 1
            guard let rhs = parseTerm() else { return nil }
            lhs = (ch == "+") ? (lhs + rhs) : (lhs - rhs)
        }
        return lhs
    }

    private mutating func parseTerm() -> Double? {
        guard var lhs = parseUnary() else { return nil }
        while let ch = peek(), ch == "*" || ch == "/" {
            idx += 1
            guard let rhs = parseUnary() else { return nil }
            if ch == "/" {
                guard abs(rhs) > 1e-15 else { return nil }
                lhs /= rhs
            } else {
                lhs *= rhs
            }
        }
        return lhs
    }

    private mutating func parseUnary() -> Double? {
        if let ch = peek(), ch == "-" {
            idx += 1
            // Standard mathematical precedence: `-2^2` == `-(2^2)` == `-4`
            guard let val = parseUnary() else { return nil }
            return -val
        }
        if let ch = peek(), ch == "+" {
            idx += 1
            return parseUnary()
        }
        return parsePower()
    }

    private mutating func parsePower() -> Double? {
        guard let base = parsePrimary() else { return nil }
        if peek() == "^" {
            idx += 1
            // Right-associative & allows unary exponent like `2^-3`
            guard let exp = parseUnary() else { return nil }
            return pow(base, exp)
        }
        return base
    }

    private mutating func parsePrimary() -> Double? {
        guard let ch = peek() else { return nil }

        if ch == "(" {
            idx += 1
            guard let inner = parseExpression(), peek() == ")" else { return nil }
            idx += 1
            return parseOptionalPercent(inner)
        }

        if ch.isLetter {
            var ident = ""
            while idx < chars.count && chars[idx].isLetter {
                ident.append(chars[idx])
                idx += 1
            }
            let lower = ident.lowercased()
            if lower == "pi" { return Double.pi }
            if (lower == "sqrt" || lower == "abs"), peek() == "(" {
                idx += 1
                guard let arg = parseExpression(), peek() == ")" else { return nil }
                idx += 1
                if lower == "sqrt" {
                    guard arg >= 0 else { return nil }
                    return sqrt(arg)
                }
                return abs(arg)
            }
            return nil
        }

        if ch.isNumber || ch == "." {
            var numStr = ""
            var sawDot = false
            while idx < chars.count {
                let c = chars[idx]
                if c.isNumber {
                    numStr.append(c)
                    idx += 1
                } else if c == "." && !sawDot {
                    sawDot = true
                    numStr.append(c)
                    idx += 1
                } else {
                    break
                }
            }
            guard let val = Double(numStr) else { return nil }
            return parseOptionalPercent(val)
        }

        return nil
    }

    private mutating func parseOptionalPercent(_ val: Double) -> Double {
        if peek() == "%" {
            idx += 1
            return val / 100.0
        }
        return val
    }
}
