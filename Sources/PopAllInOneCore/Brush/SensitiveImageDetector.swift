import Foundation
import AppKit
import CoreGraphics
import PopAllInOneVisionWire

// MARK: - Offline Apple Vision Sensitive Region Auto-Detector (Zero Cloud Upload!)

public enum SensitiveCategoryKind: String, CaseIterable, Sendable {
    case apiKey
    case authToken
    case passwordOrSecret
    case verificationCode
    case nationalID
    case passport
    case bankCard
    case iban
    case companyID
    case licensePlate
    case email
    case mobilePhone
    case phoneNumber
    case ipAddress
    case streetAddress
    case suspectedSecret
    case face
    case qrCode
    case barcode

    public var title: String {
        switch self {
        case .apiKey: return L("API Key", "API 密钥")
        case .authToken: return L("Auth Token", "鉴权令牌")
        case .passwordOrSecret: return L("Password / Secret", "密码/密钥")
        case .verificationCode: return L("Verification Code", "验证码")
        case .nationalID: return L("ID Number", "身份证号")
        case .passport: return L("Passport", "护照")
        case .bankCard: return L("Card Number", "银行卡号")
        case .iban: return L("Bank Account", "银行账号")
        case .companyID: return L("Company ID", "统一社会信用代码")
        case .licensePlate: return L("Plate Number", "车牌号")
        case .email: return L("Email Address", "邮箱地址")
        case .mobilePhone: return L("Mobile Number", "手机号")
        case .phoneNumber: return L("Phone Number", "电话号码")
        case .ipAddress: return L("IP Address", "IP 地址")
        case .streetAddress: return L("Address", "地址")
        case .suspectedSecret: return L("Suspected Secret", "疑似密钥")
        case .face: return L("Face", "人脸")
        case .qrCode: return L("QR Code", "二维码")
        case .barcode: return L("Barcode", "条形码")
        }
    }
}

public struct DetectedSensitiveRegion: Identifiable, Equatable, Sendable {
    public let id = UUID()
    public let kind: SensitiveCategoryKind
    /// Normalized 0...1 top-left origin rect matching `NormalizedImageAnnotation.normalizedRect`.
    public let normalizedRect: CGRect

    public var category: String { kind.title }

    public init(kind: SensitiveCategoryKind, normalizedRect: CGRect) {
        self.kind = kind
        self.normalizedRect = normalizedRect
    }
}

public enum SensitiveImageDetector {
    private enum Check { case none, luhn, chineseID, randomSecret, iban, companyID, ipv6, recoveryPhrase }

    private struct Rule {
        let kind: SensitiveCategoryKind
        let regex: NSRegularExpression
        /// Capture group to mask (0 = whole match). Lets "密码: xxx" mask only the value.
        let group: Int
        let check: Check
    }

    /// Compiled once. Order = priority when two rules hit the same characters.
    private static let rules: [Rule] = {
        let specs: [(SensitiveCategoryKind, String, Int, Check)] = [
            (.apiKey, #"(?:sk-[A-Za-z0-9_\-]{16,}|[spr]k_(?:live|test)_[A-Za-z0-9]{16,}|gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|glpat-[A-Za-z0-9_\-]{16,}|xox[baprs]-[A-Za-z0-9\-]{16,}|AIza[0-9A-Za-z_\-]{20,}|(?:AKIA|ASIA)[0-9A-Z]{16}|hf_[A-Za-z0-9]{20,}|npm_[A-Za-z0-9]{20,})"#, 0, .none),
            (.authToken, #"(?:Bearer\s+[A-Za-z0-9\-._~+/]+=*|eyJ[A-Za-z0-9_\-]{10,}\.eyJ[A-Za-z0-9_\-]{10,}\.[A-Za-z0-9_\-]{6,})"#, 0, .none),
            (.passwordOrSecret, #"(?i)(?:password|passwd|pwd|secret|token|api[_\- ]?key|access[_\- ]?key|密码|口令|密钥|令牌)\s*[:=：]\s*["']?([^\s"'，,;；]{3,})"#, 1, .none),
            (.verificationCode, #"(?i)(?:验证码|校验码|动态码|verification code)\D{0,8}?(\d{4,8})(?!\d)"#, 1, .none),
            (.nationalID, #"(?<![0-9A-Za-z])\d{6}\s?\d{8}\s?\d{3}[\dXx](?![0-9A-Za-z])"#, 0, .chineseID),
            (.companyID, #"(?<![0-9A-Za-z])[0-9A-HJ-NPQRTUWXY]{2}\d{6}[0-9A-HJ-NPQRTUWXY]{10}(?![0-9A-Za-z])"#, 0, .companyID),
            (.passport, #"(?i)(?:passport(?:\s*(?:no\.?|number))?|护照(?:号码|号)?)\s*[:=：#]?\s*(?=[A-Z]{0,2}\d)([A-Z0-9]{7,9})(?![0-9A-Za-z])"#, 1, .none),
            (.passport, #"(?<![0-9A-Za-z])(?:[EG]\d{8}|E[A-HJ-NP-Z]\d{7}|[DSP]E\d{7})(?![0-9A-Za-z])"#, 0, .none),
            // The two machine-readable lines at the bottom of the photo page.
            (.passport, #"P[A-Z<][A-Z<]{3}[A-Z<]{20,}|[A-Z0-9<]{9}\d[A-Z<]{3}\d{7}[MFX<]\d{7}[A-Z0-9<]{10,}"#, 0, .none),
            (.iban, #"(?<![0-9A-Za-z])[A-Z]{2}\d{2}(?:\s?[A-Z0-9]{4}){2,7}(?:\s?[A-Z0-9]{1,3})?(?![0-9A-Za-z])"#, 0, .iban),
            (.licensePlate, #"[京津沪渝冀豫云辽黑湘皖鲁新苏浙赣鄂桂甘晋蒙陕吉闽贵粤青藏川宁琼][A-HJ-NP-Z][·•.\-\s]?(?=[A-Z]{0,4}\d)[A-HJ-NP-Z0-9]{4,5}[A-HJ-NP-Z0-9挂学警港澳](?![0-9A-Za-z])"#, 0, .none),
            (.bankCard, #"(?<![0-9A-Za-z])\d(?:[ \-]?\d){12,18}(?![0-9A-Za-z])"#, 0, .luhn),
            (.email, #"[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,24}"#, 0, .none),
            (.mobilePhone, #"(?<!\d)(?:\+?86[\s\-]?)?1[3-9]\d[\s\-]?\d{4}[\s\-]?\d{4}(?!\d)"#, 0, .none),
            (.ipAddress, #"(?<!\d)(?:(?:25[0-5]|2[0-4]\d|[01]?\d\d?)\.){3}(?:25[0-5]|2[0-4]\d|[01]?\d\d?)(?!\d)"#, 0, .none),
            (.ipAddress, #"(?<![0-9A-Za-z:.])[0-9A-Fa-f:]{6,39}(?![0-9A-Za-z:])"#, 0, .ipv6),
            (.streetAddress, #"(?:\p{Han}{2,8}?(?:省|自治区|市|区|县|镇|乡|街道)){0,5}\p{Han}{1,10}(?:路|街|大道|道|巷|弄|胡同|村|里)\s?\d{1,5}\s?(?:号|弄)(?:[\p{Han}A-Za-z0-9\-]{0,20}(?:室|楼|单元|栋|座|幢|层|号))?"#, 0, .none),
            // A wallet's private key is 64 hex digits; so is a SHA-256 sum, which is skipped when it says so.
            (.suspectedSecret, #"(?<![0-9A-Za-z])(?<!(?i:sha-?256[:=\s-]{1,3}))(?:0x)?[0-9A-Fa-f]{64}(?![0-9A-Za-z])"#, 0, .none),
            (.suspectedSecret, #"(?<![A-Za-z])(?:[a-z]{3,8}[ \t]+){11,}[a-z]{3,8}(?![A-Za-z])"#, 0, .recoveryPhrase),
            (.suspectedSecret, #"(?<![A-Za-z0-9+/_\-])[A-Za-z0-9+/_\-]{20,}={0,2}(?![A-Za-z0-9+/_\-])"#, 0, .randomSecret)
        ]
        return specs.compactMap { kind, pattern, group, check in
            (try? NSRegularExpression(pattern: pattern)).map { Rule(kind: kind, regex: $0, group: group, check: check) }
        }
    }()

    private static let dottedToken = try? NSRegularExpression(pattern: #"[A-Za-z0-9+/_\-.]{20,}={0,2}"#)

    /// Apple's localized on-device detector: landlines, international and space-separated numbers, street addresses.
    private static let dataDetector = try? NSDataDetector(
        types: NSTextCheckingResult.CheckingType.phoneNumber.rawValue | NSTextCheckingResult.CheckingType.address.rawValue
    )

    /// Pure-text matcher (no OCR) so it is unit-testable. Returns non-overlapping ranges, higher-priority rule wins.
    /// `ocr`: the line was read from an image, where a dotted underline (spell checker) turns into stray "." inside a key.
    static func sensitiveMatches(in line: String, ocr: Bool = false) -> [(kind: SensitiveCategoryKind, category: String, range: NSRange)] {
        let ns = line as NSString
        let full = NSRange(location: 0, length: ns.length)
        var hits: [(kind: SensitiveCategoryKind, range: NSRange)] = []

        func add(_ kind: SensitiveCategoryKind, _ range: NSRange) {
            guard range.location != NSNotFound, range.length > 0 else { return }
            // Overlap keeps the higher-priority category but grows to cover both: a partial overlap must never
            // leave the rest of a secret unmasked.
            if let i = hits.firstIndex(where: { NSIntersectionRange($0.range, range).length > 0 }) {
                hits[i].range = NSUnionRange(hits[i].range, range)
                return
            }
            hits.append((kind, range))
        }

        for rule in rules {
            for m in rule.regex.matches(in: line, range: full) {
                var r = m.range(at: rule.group)
                guard r.location != NSNotFound else { continue }
                let text = ns.substring(with: r)
                switch rule.check {
                case .none: break
                case .luhn: guard passesLuhn(text) else { continue }
                case .chineseID: guard isValidChineseID(text) else { continue }
                case .randomSecret: guard looksLikeRandomSecret(text) else { continue }
                case .iban:
                    guard let length = ibanLength(text) else { continue }
                    r.length = length
                case .companyID: guard isValidCompanyID(text) else { continue }
                case .ipv6: guard isIPv6(text) else { continue }
                case .recoveryPhrase: guard isRecoveryPhrase(text) else { continue }
                }
                add(rule.kind, r)
            }
        }
        for m in dataDetector?.matches(in: line, range: full) ?? [] {
            if m.resultType == .phoneNumber {
                // 7...15 digits (E.164 max): shorter = versions/short codes, longer = order/card numbers.
                guard (7...15).contains(ns.substring(with: m.range).filter(\.isNumber).count) else { continue }
                add(.phoneNumber, m.range)
            } else {
                add(.streetAddress, m.range)
            }
        }
        if ocr {
            for m in dottedToken?.matches(in: line, range: full) ?? [] {
                let joined = ns.substring(with: m.range).replacingOccurrences(of: ".", with: "")
                // 28: long enough for real keys, longer than the usual "Name-1.2.3-arm64.dmg".
                let isKey = joined.count >= 28 && looksLikeRandomSecret(joined)
                let hasKey = hits.contains { secretCategoryKinds.contains($0.kind) && NSIntersectionRange($0.range, m.range).length > 0 }
                if isKey || hasKey { add(.suspectedSecret, m.range) }
            }
        }
        return hits.map { ($0.kind, $0.kind.title, $0.range) }
    }

    /// Credential-like tokens only (not phone numbers or addresses): what must not reach an AI provider unasked.
    static let secretCategoryKinds: Set<SensitiveCategoryKind> = [.apiKey, .authToken, .passwordOrSecret, .suspectedSecret]

    static var maskPlaceholder: String { L("[REDACTED]", "[已遮盖]") }
    static let allMaskPlaceholders: [String] = ["[REDACTED]", "[已遮盖]"]

    public static func maskSecrets(in text: String) -> (masked: String, count: Int) {
        maskSecrets(in: text, kinds: secretCategoryKinds)
    }

    static func maskSecrets(in text: String, kinds: Set<SensitiveCategoryKind>, ocr: Bool = false) -> (masked: String, count: Int) {
        let hits = sensitiveMatches(in: text, ocr: ocr).filter { kinds.contains($0.kind) }
        guard !hits.isEmpty else { return (text, 0) }
        let placeholder = maskPlaceholder
        let masked = NSMutableString(string: text)
        for hit in hits.sorted(by: { $0.range.location > $1.range.location }) {
            masked.replaceCharacters(in: hit.range, with: placeholder)
        }
        return (masked as String, hits.count)
    }

    /// No language correction: it would rewrite keys and codes.
    static let textOptions = VisionHelperRequest.Text(languages: ["zh-Hans", "en-US"], accurate: true, languageCorrection: false, automaticLanguage: false, characterBoxes: true)
    /// The Chinese model often reads "@" in monospaced text as "C": measured, it missed about half of the email addresses in
    /// terminal-like text on macOS 15 and 26, and one in five on 27. The English one read all of them.
    static let englishTextOptions = VisionHelperRequest.Text(languages: ["en-US"], accurate: true, languageCorrection: false, automaticLanguage: false, characterBoxes: true)

    /// Two Vision passes on-device (in the helper process): text + faces + QR/barcodes, then the text again with the English
    /// model. Locates every sensitive token either one reads. Throws (never returns []) when the helper fails.
    public static func detectSensitiveRegions(in cgImage: CGImage) throws -> [DetectedSensitiveRegion] {
        // Both at once: on a full-screen shot the English pass (0.37 s) then hides behind the Chinese one (1.8 s on M5).
        let group = DispatchGroup()
        nonisolated(unsafe) var englishResult: Result<VisionHelperReply, Error>?
        DispatchQueue.global(qos: .userInitiated).async(group: group) {
            englishResult = Result { try VisionHelperClient.perform(text: englishTextOptions, on: cgImage) }
        }
        let reply = try VisionHelperClient.perform(
            text: textOptions,
            faces: true,
            barcodes: .all,
            on: cgImage
        )
        group.wait()
        guard let english = try englishResult?.get() else { throw VisionHelperError("No English pass") }

        let imgW = CGFloat(cgImage.width)
        let imgH = CGFloat(cgImage.height)
        var found: [DetectedSensitiveRegion] = []

        /// Vision bottom-left normalized box -> padded top-left normalized rect (padding in pixels, min 6px so the renderer never rejects it).
        func append(_ kind: SensitiveCategoryKind, visionBox: CGRect, padFactor: CGFloat, minPad: CGFloat) {
            var px = CGRect(
                x: visionBox.minX * imgW,
                y: (1 - visionBox.maxY) * imgH,
                width: visionBox.width * imgW,
                height: visionBox.height * imgH
            )
            let pad = max(minPad, min(px.width, px.height) * padFactor)
            px = px.insetBy(dx: -pad, dy: -pad)
            if px.width < 6 { px = px.insetBy(dx: (px.width - 6) / 2, dy: 0) }
            if px.height < 6 { px = px.insetBy(dx: 0, dy: (px.height - 6) / 2) }
            px = px.intersection(CGRect(x: 0, y: 0, width: imgW, height: imgH))
            guard !px.isNull, px.width >= 4, px.height >= 4 else { return }
            let norm = CGRect(x: px.minX / imgW, y: px.minY / imgH, width: px.width / imgW, height: px.height / imgH)
            // The same token seen by both text passes: one mask that covers both boxes.
            if let i = found.firstIndex(where: { existing in
                let inter = existing.normalizedRect.intersection(norm), other = existing.normalizedRect
                return existing.kind == kind && !inter.isNull
                    && inter.width * inter.height > 0.5 * min(norm.width * norm.height, other.width * other.height)
            }) {
                found[i] = DetectedSensitiveRegion(kind: kind, normalizedRect: found[i].normalizedRect.union(norm))
                return
            }
            let alreadyCovered = found.contains { existing in
                let inter = existing.normalizedRect.intersection(norm)
                // Skip only boxes already (almost) fully covered; a duplicate mask costs nothing, a gap leaks.
                return !inter.isNull && (inter.width * inter.height) / (norm.width * norm.height) > 0.97
            }
            if !alreadyCovered {
                found.append(DetectedSensitiveRegion(kind: kind, normalizedRect: norm))
            }
        }

        for line in reply.lines + english.lines {
            guard line.text.count >= 4 else { continue }
            for hit in sensitiveMatches(in: line.text, ocr: true) {
                guard let swiftRange = Range(hit.range, in: line.text) else { continue }
                append(hit.kind, visionBox: characterBox(of: swiftRange, in: line) ?? line.box, padFactor: 0.18, minPad: 2)
            }
        }
        for face in reply.faces {
            append(.face, visionBox: face, padFactor: 0.2, minPad: 3)
        }
        for code in reply.barcodes {
            append(code.isQR ? .qrCode : .barcode, visionBox: code.box, padFactor: 0.04, minPad: 4)
        }
        return found
    }

    /// Union of the character boxes overlapping `range` (matches `boundingBox(for: range)` within 0.4 px);
    /// nil if any is missing, so the caller masks the whole line instead.
    static func characterBox(of range: Range<String.Index>, in line: VisionHelperReply.Line) -> CGRect? {
        let starts = Array(line.text.indices)
        var union = CGRect.null
        for (pos, start) in starts.enumerated() {
            let end = pos + 1 < starts.count ? starts[pos + 1] : line.text.endIndex
            guard start < range.upperBound, end > range.lowerBound else { continue }
            guard pos < line.characterBoxes.count, let box = line.characterBoxes[pos], box.width > 0.001 else { return nil }
            union = union.union(box)
        }
        return union.isNull ? nil : union
    }

    // MARK: - Validators (cut false positives on order numbers, identifiers, hashes)

    static func passesLuhn(_ text: String) -> Bool {
        let digits = text.compactMap(\.wholeNumberValue)
        guard (13...19).contains(digits.count) else { return false }
        var sum = 0
        for (i, d) in digits.reversed().enumerated() {
            sum += i % 2 == 1 ? (d * 2 > 9 ? d * 2 - 9 : d * 2) : d
        }
        return sum % 10 == 0
    }

    static func isValidChineseID(_ text: String) -> Bool {
        let chars = Array(text.uppercased().filter { !$0.isWhitespace })
        guard chars.count == 18 else { return false }
        let weights = [7, 9, 10, 5, 8, 4, 2, 1, 6, 3, 7, 9, 10, 5, 8, 4, 2]
        var sum = 0
        for i in 0..<17 {
            guard let d = chars[i].wholeNumberValue else { return false }
            sum += d * weights[i]
        }
        return Array("10X98765432")[sum % 11] == chars[17]
    }

    /// Length of the account number at the start of `text`, which may run on into the next word; nil when none checks out.
    static func ibanLength(_ text: String) -> Int? {
        var candidate = Substring(text)
        while candidate.count >= 15 {
            let chars = candidate.filter { !$0.isWhitespace }
            let remainder = (chars.dropFirst(4) + chars.prefix(4)).reduce(0) { sum, c in
                let value = Int(String(c), radix: 36) ?? 0
                return (sum * (value > 9 ? 100 : 10) + value) % 97
            }
            if remainder == 1 { return candidate.utf16.count }
            guard let space = candidate.lastIndex(where: \.isWhitespace) else { return nil }
            candidate = candidate[..<space]
        }
        return nil
    }

    /// GB 32100-2015 check digit.
    static func isValidCompanyID(_ text: String) -> Bool {
        let alphabet = Array("0123456789ABCDEFGHJKLMNPQRTUWXY")
        let values = text.compactMap { alphabet.firstIndex(of: $0) }
        guard values.count == 18, text.count == 18 else { return false }
        var weight = 1, sum = 0
        for value in values.dropLast() {
            sum += value * weight
            weight = weight * 3 % 31
        }
        return (31 - sum % 31) % 31 == values[17]
    }

    static func isIPv6(_ text: String) -> Bool {
        var address = in6_addr()
        // Two groups at least: "::" and "::1" say nothing about anyone.
        return text.split(separator: ":").count >= 2 && inet_pton(AF_INET6, text, &address) == 1
    }

    /// Twelve or more plain words with none of the ones English cannot do without. None of these is in the BIP39 list.
    /// ponytail: one line at a time, so a phrase shown as a numbered grid is missed; the word list itself would catch it.
    static func isRecoveryPhrase(_ text: String) -> Bool {
        let glue: Set<String> = ["the", "and", "for", "are", "was", "but", "not", "from", "has", "had", "were", "been", "its", "our", "your", "their", "which", "would", "could", "into", "than", "them", "also", "who", "how"]
        return text.split(whereSeparator: \.isWhitespace).allSatisfy { !glue.contains(String($0)) }
    }

    /// ponytail: class-switch + entropy heuristic, not a trained classifier; camelCase identifiers switch rarely,
    /// random keys/base64 switch ~60% of the time. Swap for a per-provider list if false positives show up.
    static func looksLikeRandomSecret(_ text: String) -> Bool {
        let chars = Array(text)
        guard chars.count >= 20,
              chars.contains(where: \.isLetter),
              chars.contains(where: \.isNumber) else { return false }
        func cls(_ c: Character) -> Int { c.isNumber ? 0 : c.isUppercase ? 1 : c.isLowercase ? 2 : 3 }
        var switches = 0
        for i in 1..<chars.count where cls(chars[i]) != cls(chars[i - 1]) { switches += 1 }
        var freq: [Character: Int] = [:]
        for c in chars { freq[c, default: 0] += 1 }
        let n = Double(chars.count)
        let entropy = freq.values.reduce(0.0) { acc, count in
            let p = Double(count) / n
            return acc - p * log2(p)
        }
        return Double(switches) / Double(chars.count - 1) >= 0.35 && entropy >= 3.5
    }
}
