using System.Net;
using System.Net.Sockets;
using System.Text;
using System.Text.RegularExpressions;

namespace PopAllInOne;

public enum SensitiveKind
{
    ApiKey, AuthToken, Password, VerificationCode, NationalId, CompanyId, Passport, Iban, LicensePlate, BankCard, Email, MobilePhone, PhoneNumber, IpAddress, StreetAddress, SuspectedSecret, Face, QrCode, Barcode
}

public readonly record struct SensitiveHit(SensitiveKind Kind, int Start, int Length)
{
    public int End => Start + Length;
}

/// Finds keys, passwords, numbers of cards and people, and other things that should not leave this computer unseen.
public static class Sensitive
{
    /// Only what works like a key, not phone numbers or addresses: what must not reach an AI unasked.
    public static readonly IReadOnlySet<SensitiveKind> Secrets = new HashSet<SensitiveKind> { SensitiveKind.ApiKey, SensitiveKind.AuthToken, SensitiveKind.Password, SensitiveKind.SuspectedSecret };

    public static string Title(this SensitiveKind kind) => kind switch
    {
        SensitiveKind.ApiKey => L("API Key", "API 密钥"),
        SensitiveKind.AuthToken => L("Auth Token", "鉴权令牌"),
        SensitiveKind.Password => L("Password / Secret", "密码/密钥"),
        SensitiveKind.VerificationCode => L("Verification Code", "验证码"),
        SensitiveKind.NationalId => L("ID Number", "身份证号"),
        SensitiveKind.CompanyId => L("Company ID", "统一社会信用代码"),
        SensitiveKind.Passport => L("Passport", "护照"),
        SensitiveKind.Iban => L("Bank Account", "银行账号"),
        SensitiveKind.LicensePlate => L("Plate Number", "车牌号"),
        SensitiveKind.BankCard => L("Card Number", "银行卡号"),
        SensitiveKind.Email => L("Email Address", "邮箱地址"),
        SensitiveKind.MobilePhone => L("Mobile Number", "手机号"),
        SensitiveKind.PhoneNumber => L("Phone Number", "电话号码"),
        SensitiveKind.IpAddress => L("IP Address", "IP 地址"),
        SensitiveKind.StreetAddress => L("Address", "地址"),
        SensitiveKind.SuspectedSecret => L("Suspected Secret", "疑似密钥"),
        SensitiveKind.Face => L("Face", "人脸"),
        SensitiveKind.QrCode => L("QR Code", "二维码"),
        _ => L("Barcode", "条形码")
    };

    /// `Length`: how much of a match counts, 0 for none of it. Only the first group is hidden where there is one, so that "password: xxx" loses only the value.
    private sealed record Rule(SensitiveKind Kind, Regex Pattern, Func<string, int>? Length = null);

    private static Rule R(SensitiveKind kind, [System.Diagnostics.CodeAnalysis.StringSyntax("Regex")] string pattern, Func<string, bool>? isValid = null) =>
        new(kind, new(pattern, RegexOptions.CultureInvariant), isValid is null ? null : t => isValid(t) ? t.Length : 0);

    // In the order of importance: the first rule that finds a character names it.
    private static readonly Rule[] Rules =
    [
        R(SensitiveKind.ApiKey, @"(?:sk-[A-Za-z0-9_\-]{16,}|[spr]k_(?:live|test)_[A-Za-z0-9]{16,}|gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|glpat-[A-Za-z0-9_\-]{16,}|xox[baprs]-[A-Za-z0-9\-]{16,}|AIza[0-9A-Za-z_\-]{20,}|(?:AKIA|ASIA)[0-9A-Z]{16}|hf_[A-Za-z0-9]{20,}|npm_[A-Za-z0-9]{20,})"),
        R(SensitiveKind.AuthToken, @"(?:Bearer\s+[A-Za-z0-9\-._~+/]+=*|eyJ[A-Za-z0-9_\-]{10,}\.eyJ[A-Za-z0-9_\-]{10,}\.[A-Za-z0-9_\-]{6,})"),
        R(SensitiveKind.Password, @"(?i)(?:password|passwd|pwd|secret|token|api[_\- ]?key|access[_\- ]?key|密码|口令|密钥|令牌)\s*[:=：]\s*[""']?([^\s""'，,;；]{3,})"),
        R(SensitiveKind.VerificationCode, @"(?i)(?:验证码|校验码|动态码|verification code)\D{0,8}?([0-9]{4,8})(?!\d)"),
        R(SensitiveKind.NationalId, @"(?<![0-9A-Za-z])[0-9]{6}\s?[0-9]{8}\s?[0-9]{3}[0-9Xx](?![0-9A-Za-z])", IsChineseId),
        R(SensitiveKind.CompanyId, @"(?<![0-9A-Za-z])[0-9A-HJ-NPQRTUWXY]{2}[0-9]{6}[0-9A-HJ-NPQRTUWXY]{10}(?![0-9A-Za-z])", IsCompanyId),
        R(SensitiveKind.Passport, @"(?i)(?:passport(?:\s*(?:no\.?|number))?|护照(?:号码|号)?)\s*[:=：#]?\s*(?=[A-Z]{0,2}[0-9])([A-Z0-9]{7,9})(?![0-9A-Za-z])"),
        R(SensitiveKind.Passport, @"(?<![0-9A-Za-z])(?:[EG][0-9]{8}|E[A-HJ-NP-Z][0-9]{7}|[DSP]E[0-9]{7})(?![0-9A-Za-z])"),
        // The two machine-readable lines at the bottom of the photo page.
        R(SensitiveKind.Passport, @"P[A-Z<][A-Z<]{3}[A-Z<]{20,}|[A-Z0-9<]{9}[0-9][A-Z<]{3}[0-9]{7}[MFX<][0-9]{7}[A-Z0-9<]{10,}"),
        new(SensitiveKind.Iban, new(@"(?<![0-9A-Za-z])[A-Z]{2}[0-9]{2}(?:\s?[A-Z0-9]{4}){2,7}(?:\s?[A-Z0-9]{1,3})?(?![0-9A-Za-z])", RegexOptions.CultureInvariant), IbanLength),
        R(SensitiveKind.LicensePlate, @"[京津沪渝冀豫云辽黑湘皖鲁新苏浙赣鄂桂甘晋蒙陕吉闽贵粤青藏川宁琼][A-HJ-NP-Z][·•.\-\s]?(?=[A-Z]{0,4}[0-9])[A-HJ-NP-Z0-9]{4,5}[A-HJ-NP-Z0-9挂学警港澳](?![0-9A-Za-z])"),
        R(SensitiveKind.BankCard, @"(?<![0-9A-Za-z])[0-9](?:[ \-]?[0-9]){12,18}(?![0-9A-Za-z])", PassesLuhn),
        R(SensitiveKind.Email, @"[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,24}"),
        R(SensitiveKind.MobilePhone, @"(?<!\d)(?:\+?86[\s\-]?)?1[3-9][0-9][\s\-]?[0-9]{4}[\s\-]?[0-9]{4}(?!\d)"),
        R(SensitiveKind.IpAddress, @"(?<!\d)(?:(?:25[0-5]|2[0-4][0-9]|[01]?[0-9][0-9]?)\.){3}(?:25[0-5]|2[0-4][0-9]|[01]?[0-9][0-9]?)(?!\d)"),
        R(SensitiveKind.IpAddress, @"(?<![0-9A-Za-z:.])[0-9A-Fa-f:]{6,39}(?![0-9A-Za-z:])", IsIPv6),
        R(SensitiveKind.StreetAddress, @"(?:[\u4e00-\u9fff]{2,8}?(?:省|自治区|市|区|县|镇|乡|街道)){0,5}[\u4e00-\u9fff]{1,10}(?:路|街|大道|道|巷|弄|胡同|村|里)\s?\d{1,5}\s?(?:号|弄)(?:[\u4e00-\u9fffA-Za-z0-9\-]{0,20}(?:室|楼|单元|栋|座|幢|层|号))?"),
        // A wallet's private key is 64 hex digits. So is a SHA-256 sum, which is skipped when it says so.
        R(SensitiveKind.SuspectedSecret, @"(?<![0-9A-Za-z])(?<!(?i:sha-?256[:=\s-]{1,3}))(?:0x)?[0-9A-Fa-f]{64}(?![0-9A-Za-z])"),
        R(SensitiveKind.SuspectedSecret, @"(?<![A-Za-z])(?:[a-z]{3,8}[ \t]+){11,}[a-z]{3,8}(?![A-Za-z])", IsRecoveryPhrase),
        R(SensitiveKind.SuspectedSecret, @"(?<![A-Za-z0-9+/_\-])[A-Za-z0-9+/_\-]{20,}={0,2}(?![A-Za-z0-9+/_\-])", LooksRandom),
        // The Mac asks Apple's data detector for these two.
        R(SensitiveKind.PhoneNumber, @"(?<![\w.:/+\-])(?:\+|\()?\d[\d\s().\-]{5,20}\d(?![\s.\-]?\d|[\w:/%])", IsPhoneNumber),
        new(SensitiveKind.StreetAddress, EntityRules.WesternAddress())
    ];

    private static readonly Regex DottedToken = new(@"[A-Za-z0-9+/_\-.]{20,}={0,2}");

    /// `isOcr`: the text was read from a picture, where the dotted line of a spell checker turns into stray "." inside a key.
    public static List<SensitiveHit> Find(string text, bool isOcr = false)
    {
        var hits = new List<SensitiveHit>();
        void Add(SensitiveKind kind, int start, int length)
        {
            // Two that overlap become one with the more important name, over both: part of a secret must never stay readable.
            int end = start + length;
            for (var i = hits.FindIndex(h => h.Start < end && start < h.End); i >= 0; i = hits.FindIndex(h => h.Start < end && start < h.End))
            {
                (kind, start, end) = (hits[i].Kind, Math.Min(start, hits[i].Start), Math.Max(end, hits[i].End));
                hits.RemoveAt(i);
            }
            hits.Add(new(kind, start, end - start));
        }
        foreach (var rule in Rules)
            foreach (Match match in rule.Pattern.Matches(text))
            {
                Group found = match.Groups.Count > 1 ? match.Groups[1] : match;
                var length = rule.Length?.Invoke(found.Value) ?? found.Length;
                if (length > 0) Add(rule.Kind, found.Index, length);
            }
        if (isOcr)
            foreach (Match match in DottedToken.Matches(text))
            {
                var joined = match.Value.Replace(".", "");
                // 28: long enough for real keys, longer than the usual "Name-1.2.3-arm64.dmg".
                if (joined.Length >= 28 && LooksRandom(joined) || hits.Any(h => Secrets.Contains(h.Kind) && h.Start < match.Index + match.Length && match.Index < h.End)) Add(SensitiveKind.SuspectedSecret, match.Index, match.Length);
            }
        return hits;
    }

    public static string Placeholder => L("[REDACTED]", "[已遮盖]");
    public static readonly IReadOnlyList<string> AllPlaceholders = ["[REDACTED]", "[已遮盖]"];

    public static (string Text, int Count) MaskSecrets(string text) => Mask(text, Secrets);

    public static (string Text, int Count) Mask(string text, IReadOnlySet<SensitiveKind> kinds, bool isOcr = false)
    {
        var hits = Find(text, isOcr).Where(h => kinds.Contains(h.Kind)).OrderByDescending(h => h.Start).ToList();
        if (hits.Count == 0) return (text, 0);
        var masked = new StringBuilder(text);
        foreach (var hit in hits) masked.Remove(hit.Start, hit.Length).Insert(hit.Start, Placeholder);
        return (masked.ToString(), hits.Count);
    }

    // The checks below keep order numbers, names in code and checksums out.

    internal static bool PassesLuhn(string text)
    {
        var digits = text.Where(char.IsAsciiDigit).Select(c => c - '0').Reverse().ToList();
        return digits.Count is >= 13 and <= 19 && digits.Select((d, i) => i % 2 == 0 ? d : d * 2 > 9 ? d * 2 - 9 : d * 2).Sum() % 10 == 0;
    }

    internal static bool IsChineseId(string text)
    {
        var id = new string([.. text.ToUpperInvariant().Where(c => !char.IsWhiteSpace(c))]);
        int[] weights = [7, 9, 10, 5, 8, 4, 2, 1, 6, 3, 7, 9, 10, 5, 8, 4, 2];
        return id.Length == 18 && id[..17].All(char.IsAsciiDigit) && "10X98765432"[weights.Select((w, i) => w * (id[i] - '0')).Sum() % 11] == id[17];
    }

    /// The check digit of GB 32100-2015.
    private static bool IsCompanyId(string text)
    {
        const string alphabet = "0123456789ABCDEFGHJKLMNPQRTUWXY";
        int weight = 1, sum = 0;
        foreach (var c in text[..17]) { sum += alphabet.IndexOf(c) * weight; weight = weight * 3 % 31; }
        return (31 - sum % 31) % 31 == alphabet.IndexOf(text[17]);
    }

    /// The length of the account number at the start of `text`, which may run on into the next word. 0 when none adds up.
    private static int IbanLength(string text)
    {
        while (text.Length >= 15)
        {
            var bare = string.Concat(text.Where(c => !char.IsWhiteSpace(c)));
            var rest = (bare[4..] + bare[..4]).Aggregate(0, (sum, c) => char.IsAsciiDigit(c) ? (sum * 10 + c - '0') % 97 : (sum * 100 + c - 'A' + 10) % 97);
            if (rest == 1) return text.Length;
            var space = text.AsSpan().LastIndexOfAny(" \t\u00a0");
            if (space < 0) return 0;
            text = text[..space];
        }
        return 0;
    }

    // Two groups at least: "::" and "::1" say nothing about anyone.
    private static bool IsIPv6(string text) => text.Split(':', StringSplitOptions.RemoveEmptyEntries).Length >= 2 && IPAddress.TryParse(text, out var address) && address.AddressFamily == AddressFamily.InterNetworkV6;

    /// Twelve or more plain words with none of the ones English cannot do without. None of these is in the BIP39 list.
    /// ponytail: one line at a time, so a phrase shown as a numbered grid is missed. The word list itself would catch it.
    private static bool IsRecoveryPhrase(string text) => !text.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries).Any(CommonWords.Contains);

    private static readonly HashSet<string> CommonWords = ["the", "and", "for", "are", "was", "but", "not", "from", "has", "had", "were", "been", "its", "our", "your", "their", "which", "would", "could", "into", "than", "them", "also", "who", "how"];

    /// Written like a phone number: a country code or brackets, or groups of digits that fit one. 7 to 15 digits: fewer are versions, more are orders and cards.
    private static bool IsPhoneNumber(string text)
    {
        if (text.Count(char.IsAsciiDigit) is < 7 or > 15 || text.Count(c => c == '(') != text.Count(c => c == ')')) return false;
        if (text[0] is '+' || text.Contains('(')) return true;
        var groups = text.Split([' ', '-', '.', '\t', '\u00a0'], StringSplitOptions.RemoveEmptyEntries);
        if (groups.Length is < 2 or > 5 || groups[^1].Length < 3 || groups[1..].Any(g => g.Length < 2) || groups[0].Length < 2 && groups[0] != "1") return false;
        // Numbers side by side are more often a table than a telephone.
        return text.Contains('-') || groups[0].Length <= 4 && (groups[0][0] == '0' || groups.Length >= 3 && groups[0].Length <= 3 && groups[^1].Length == 4);
    }

    /// ponytail: counts how often the class of the characters changes, and how evenly they are used; not a trained classifier. Names in camelCase change rarely,
    /// random keys about 60% of the time. A list for each service would be the next step if this finds too much.
    internal static bool LooksRandom(string text)
    {
        if (text.Length < 20 || !text.Any(char.IsAsciiLetter) || !text.Any(char.IsAsciiDigit)) return false;
        static int Class(char c) => char.IsAsciiDigit(c) ? 0 : char.IsAsciiLetterUpper(c) ? 1 : char.IsAsciiLetterLower(c) ? 2 : 3;
        var switches = text.Zip(text.Skip(1)).Count(p => Class(p.First) != Class(p.Second));
        var entropy = -text.GroupBy(c => c).Sum(g => (double)g.Count() / text.Length * Math.Log2((double)g.Count() / text.Length));
        return (double)switches / (text.Length - 1) >= 0.35 && entropy >= 3.5;
    }
}
