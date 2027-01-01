using System.Globalization;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;
using System.Text.RegularExpressions;

namespace PopAllInOne;

/// Which model fills the smart slot when the text itself says nothing certain. The Mac's third value, `on_device`, is Apple Intelligence.
[JsonConverter(typeof(LenientEnumConverter<AiRecognition>))]
public enum AiRecognition
{
    [JsonStringEnumMemberName("off")] Off,
    [JsonStringEnumMemberName("default_api")] DefaultApi
}

public readonly record struct DetectedColor(double R, double G, double B, double A = 1)
{
    public static DetectedColor Of(double r, double g, double b, double a = 1)
    {
        static double Unit(double v) => double.IsFinite(v) ? Math.Clamp(v, 0, 1) : 0;
        return new(Unit(r), Unit(g), Unit(b), double.IsFinite(a) ? Math.Clamp(a, 0, 1) : 1);
    }

    private bool IsOpaque => A >= 0.999;
    private static int Byte(double v) => (int)Math.Round(v * 255, MidpointRounding.AwayFromZero);
    public (byte R, byte G, byte B, byte A) Bytes => ((byte)Byte(R), (byte)Byte(G), (byte)Byte(B), (byte)Byte(A));

    public string Hex => $"#{Byte(R):X2}{Byte(G):X2}{Byte(B):X2}{(IsOpaque ? "" : Byte(A).ToString("X2"))}";
    public string Rgb => IsOpaque ? $"rgb({Byte(R)}, {Byte(G)}, {Byte(B)})" : F($"rgba({Byte(R)}, {Byte(G)}, {Byte(B)}, {A:0.00})");

    public string Hsl
    {
        get
        {
            double max = Math.Max(R, Math.Max(G, B)), min = Math.Min(R, Math.Min(G, B)), delta = max - min, l = (max + min) / 2, h = 0, s = 0;
            if (delta > 0.0001)
            {
                s = delta / (1 - Math.Abs(2 * l - 1));
                h = 60 * (max == R ? (G - B) / delta % 6 : max == G ? (B - R) / delta + 2 : (R - G) / delta + 4);
                if (h < 0) h += 360;
            }
            return IsOpaque ? F($"hsl({h:0}, {s * 100:0}%, {l * 100:0}%)") : F($"hsla({h:0}, {s * 100:0}%, {l * 100:0}%, {A:0.00})");
        }
    }

    /// CSS Color 4, through linear sRGB and OKLab with Björn Ottosson's matrices.
    public string Oklch
    {
        get
        {
            static double Linear(double c) => c <= 0.04045 ? c / 12.92 : Math.Pow((c + 0.055) / 1.055, 2.4);
            var (r, g, b) = (Linear(R), Linear(G), Linear(B));
            var l = Math.Cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b);
            var m = Math.Cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b);
            var s = Math.Cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b);
            var light = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s;
            var x = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s;
            var y = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s;
            var chroma = Math.Sqrt(x * x + y * y);
            if (chroma < 0.0002) chroma = 0;
            var hue = chroma == 0 ? 0 : (Math.Atan2(y, x) * 180 / Math.PI + 360) % 360;
            return F($"oklch({light * 100:0.0}% {chroma:0.000} {hue:0.0}") + (IsOpaque ? ")" : F($" / {A:0.00})"));
        }
    }

    private static string F(FormattableString text) => FormattableString.Invariant(text);
}

/// What a selection is. Everything here is found on this computer.
public sealed record ContentAnalysis
{
    public Uri? Url { get; init; }
    /// Several web links in one selection (2 to 10), to open together.
    public IReadOnlyList<Uri> Links { get; init; } = [];
    public string? Email { get; init; }
    public string? Phone { get; init; }
    public string? LocalPath { get; init; }
    /// Whether `LocalPath` is one.
    public bool IsFolder { get; init; }
    /// The one at `LocalPath`, or the one that the file there is in.
    public string? Folder => IsFolder ? LocalPath : Path.GetDirectoryName(LocalPath);
    public DetectedColor? Color { get; init; }
    public DateTimeOffset? Timestamp { get; init; }
    public bool TimestampIsIso { get; init; }
    public string? MathResult { get; init; }
    public string? PrettyJson { get; init; }
    public string? DecodedJwt { get; init; }
    public string? DecodedBase64 { get; init; }
    public string? DecodedUrl { get; init; }
    public string? Cron { get; init; }
    public bool IsCode { get; init; }
    /// A command without the prompt sign in front of it.
    public string? ShellCommand { get; init; }
    public (string Title, string Result)? Identifier { get; init; }
    public bool NeedsPanguSpacing { get; init; }
    public string? Word { get; init; }
    /// For one misspelled word in a text field: what it was meant to be. Set by the caller, who knows whether it can be edited.
    public IReadOnlyList<string> SpellingGuesses { get; init; } = [];
    public bool IsForeign { get; init; }
    public bool IsExcerpt { get; init; }
    public string? Language { get; init; }
    public DetectedEntity? Entity { get; init; }

    public string? TimestampText => Timestamp is { } t ? ContentDetector.LocalTime(t) : null;

    /// Already something exact, so a date or a unit inside it means nothing.
    internal bool IsExact => Url is not null || Email is not null || LocalPath is not null || Color is not null || Timestamp is not null || MathResult is not null
        || PrettyJson is not null || DecodedJwt is not null || Cron is not null || ShellCommand is not null || IsCode;

    public IEnumerable<string> Tags
    {
        get
        {
            if (Url is not null) yield return L("URL", "链接");
            if (Email is not null) yield return L("Email", "邮箱");
            if (Phone is not null) yield return L("Phone", "电话");
            if (LocalPath is not null) yield return L("Local Path", "本地路径");
            if (Color is { } color) yield return L($"Color {color.Hex}", $"色值 {color.Hex}");
            if (TimestampText is { } time) yield return L($"Time {time}", $"时间 {time}");
            if (MathResult is not null) yield return L($"Math = {MathResult}", $"计算 = {MathResult}");
            if (PrettyJson is not null) yield return "JSON";
            if (DecodedJwt is not null) yield return "JWT";
            if (DecodedBase64 is not null) yield return "Base64";
            if (DecodedUrl is not null) yield return L("URL-Encoded", "URL 编码");
            if (Cron is not null) yield return $"Cron {Cron}";
            if (ShellCommand is not null) yield return L("Shell Command", "终端命令");
            if (IsCode) yield return L("Code", "代码片段");
            if (Identifier is not null) yield return L("Identifier", "变量命名");
            if (Word is not null) yield return L("Word", "单词");
            else if (IsForeign) yield return L("Foreign Text", "外语文本");
            if (IsExcerpt) yield return L("Excerpt", "文章摘录");
            if (Entity is not null) yield return Entity.Tag;
        }
    }
}

public static partial class ContentDetector
{
    /// Scans of many lines read only this much: a whole log would otherwise delay the bar by seconds.
    internal const int ScanLimit = 20_000;

    private static readonly HashSet<string> TopLevelDomains =
    [
        "com", "org", "net", "io", "dev", "ai", "app", "cn", "design", "co", "me", "gov", "edu", "cc", "gg", "xyz", "to", "tv", "so", "pro",
        "tech", "cloud", "info", "jp", "uk", "de", "fr", "au", "ca", "hk", "tw", "kr", "sg"
    ];

    private static readonly HashSet<string> CommandLineTools =
    [
        "git", "brew", "npm", "pnpm", "yarn", "bun", "npx", "cargo", "swift", "xcodebuild", "xcrun", "python", "python3", "pip", "pip3", "uv", "docker", "kubectl", "curl",
        "wget", "ssh", "scp", "rsync", "cd", "ls", "cat", "grep", "rg", "find", "mkdir", "rm", "cp", "mv", "chmod", "chown", "sudo", "make", "cmake", "go", "claude", "codex",
        "ollama", "gh", "pod", "flutter", "tar", "unzip", "open", "killall", "launchctl",
        "winget", "choco", "scoop", "dotnet", "msbuild", "wsl", "dir", "copy", "move", "del", "type", "set", "echo", "start", "taskkill", "ipconfig", "ping", "netsh", "py",
        "node", "code", "Get-ChildItem", "Get-Content", "Set-Location", "Invoke-WebRequest", "Install-Module", "New-Item", "Remove-Item"
    ];

    private static readonly string[] CodeCues =
    [
        "func ", "struct ", "class ", "import ", "const ", "let ", "var ", "def ", "return ", "async ", "await ", "Traceback (most recent", "Exception",
        "fatalError", "NullPointerException", "TypeError:", "SyntaxError:", "Error:", "SELECT ", "INSERT INTO ", "CREATE TABLE ", "-> ", "=> ", "#include", "package "
    ];

    public static ContentAnalysis Analyze(string? text, SmartDetectionPreferences? preferences = null)
    {
        var p = preferences ?? new();
        var t = text?.Trim() ?? "";
        if (!p.IsEnabled || t.Length == 0) return new();
        var isLine = !t.Contains('\n') && !t.Contains('\r');
        var probe = t.Length > ScanLimit ? t[..ScanLimit] : t;

        var a = new ContentAnalysis { Language = t.Length is >= 2 and <= 2000 ? LanguageDetector.Detect(t) : null };
        if (p.DetectEmails && isLine && t.Length <= 254) a = a with { Email = Email(t) };
        if (p.DetectUrls && a.Email is null && isLine && t.Length <= 2048) a = a with { Url = Url(t) };
        if (p.DetectUrls && a.Url is null) a = a with { Links = FindLinks(probe) };
        if (p.DetectLocalPaths && isLine && t.Length <= 1024 && ExistingPath(t) is { } path) a = a with { LocalPath = path, IsFolder = Directory.Exists(path) };
        if (p.DetectColors && isLine && t.Length <= 64) a = a with { Color = Color(t) };
        if (p.DetectTimestamps && isLine && t.Length <= 40 && a.Url is null && a.Color is null && ParseTimestamp(t) is { } time)
            a = a with { Timestamp = time.Time, TimestampIsIso = time.IsIso };
        if (p.DetectPhones && isLine && a.Timestamp is null && a.Url is null && a.Email is null) a = a with { Phone = PhoneNumber(t) };
        if (p.DetectMath && isLine && t.Length <= 80 && a.Url is null && a.Email is null && a.Timestamp is null && a.Phone is null) a = a with { MathResult = SafeMath.Evaluate(t) };
        if (p.DetectJwt && isLine && t.Length is >= 30 and <= 8192) a = a with { DecodedJwt = DecodeJwt(t) };
        if (p.DetectJson && a.DecodedJwt is null && t.Length is >= 2 and <= 200_000) a = a with { PrettyJson = PrettyJson(t) };
        if (p.DetectEncodedText && isLine && a.Url is null && a.DecodedJwt is null && a.PrettyJson is null)
            a = DecodeUrl(t) is { } decoded ? a with { DecodedUrl = decoded } : a with { DecodedBase64 = DecodeBase64(t) };
        if (p.DetectCron && isLine && t.Length is >= 9 and <= 48 && a.Url is null && a.MathResult is null) a = a with { Cron = CronExpression.Describe(t) };
        if (p.DetectCodeSnippets && a.Url is null && a.Email is null && a.Color is null && a.MathResult is null) a = a with { IsCode = IsCode(probe) };
        if (isLine && t.Length is >= 5 and <= 600 && a.Url is null) a = a with { ShellCommand = CommandAfterPrompt(t) };
        if (isLine && t.Length is >= 4 and <= 72 && a.Url is null && a.Email is null && a.LocalPath is null && a.DecodedBase64 is null && a.DecodedJwt is null)
            a = a with { Identifier = OtherCase(t) };
        if (a.Url is null && a.Email is null && a.Phone is null && a.Color is null && a.MathResult is null && a.PrettyJson is null && a.DecodedJwt is null && a.DecodedBase64 is null)
            a = a with
            {
                Word = isLine && a.Identifier is null ? SingleWord(t) : null,
                IsForeign = IsForeign(probe, a.Language, PreferredLanguages().FirstOrDefault()),
                NeedsPanguSpacing = t.Length is >= 6 and <= 2000 && HanBesideLatin().Count(t) >= 2,
                IsExcerpt = !a.IsCode && t.Length is >= 36 and <= 4000 && t.Any(c => "。，！？；.,!?;:—".Contains(c)) && t.Any(c => c == ' ' || Cjk.IsHan(c))
            };
        if (p.DetectEntities && !a.IsExact && DetectedEntity.Find(t) is { } entity)
            a = entity is DetectedEntity.Parcel ? a with { Entity = entity, Phone = null, DecodedBase64 = null } : a with { Entity = entity };
        return a;
    }

    public static string LocalTime(DateTimeOffset time) => time.ToLocalTime().ToString("yyyy-MM-dd HH:mm:ss", CultureInfo.InvariantCulture);

    private static string? Email(string text)
    {
        if (text.StartsWith("mailto:", StringComparison.OrdinalIgnoreCase)) text = text[7..];
        return EmailAddress().IsMatch(text) ? text : null;
    }

    /// Only links that are written with their scheme: a selection full of file names must not turn into web pages.
    private static List<Uri> FindLinks(string text)
    {
        var links = WebLink().Matches(text).Take(50).Select(m => m.Value.TrimEnd('.', ',', ';', ':', '!', '?', ')', '\'', '"'))
            .Select(s => Uri.TryCreate(s, UriKind.Absolute, out var u) ? u : null).OfType<Uri>().Distinct().ToList();
        return links.Count is >= 2 and <= 10 ? links : [];
    }

    private static Uri? Url(string text)
    {
        if (text.Any(char.IsWhiteSpace)) return null;
        if (Uri.TryCreate(text, UriKind.Absolute, out var full) && full.Scheme is "http" or "https" && text.Contains("://"))
            return full.Host.Contains('.') || full.Host == "localhost" ? full : null;
        // A server on this computer, such as `localhost:3000/api`.
        if (LocalServer().IsMatch(text)) return new Uri("http://" + text);
        // An address without a scheme, such as `github.com/apple/swift`.
        if (text.Contains("://") || text[0] is '/' or '~' || text.Contains('@') || text.Contains('\\')) return null;
        var labels = text.Split('/')[0].Split(':')[0].Split('.');
        if (labels.Length < 2 || !TopLevelDomains.Contains(labels[^1].ToLowerInvariant()) || !labels.All(l => DomainLabel().IsMatch(l)) || labels[..^1].All(l => l.All(char.IsAsciiDigit))) return null;
        return Uri.TryCreate("https://" + text, UriKind.Absolute, out var bare) ? bare : null;
    }

    /// Never a network path: asking whether `\\server\file` exists would send the user's sign-in to that server.
    private static string? ExistingPath(string text)
    {
        if (text.Length > 2 && text[0] == text[^1] && text[0] is '"' or '\'') text = text[1..^1];
        if (text.StartsWith("file:///")) text = Uri.TryCreate(text, UriKind.Absolute, out var u) && !u.IsUnc ? u.LocalPath : "";
        if (text.StartsWith('%')) text = Environment.ExpandEnvironmentVariables(text);
        if (text.StartsWith("~/") || text.StartsWith("~\\")) text = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), text[2..]);
        if (OperatingSystem.IsWindows() ? !DrivePath().IsMatch(text) : !text.StartsWith('/')) return null;
        try
        {
            if (OperatingSystem.IsWindows() && new DriveInfo(text[..1]).DriveType is not (DriveType.Fixed or DriveType.Removable or DriveType.Ram)) return null;
            return Path.Exists(text) ? Path.GetFullPath(text) : null;
        }
        catch (Exception e) when (e is IOException or ArgumentException or UnauthorizedAccessException or NotSupportedException) { return null; }
    }

    public static DetectedColor? Color(string text)
    {
        var s = text.Trim().ToLowerInvariant();
        if (HexColor().Match(s) is { Success: true } hex)
        {
            var h = hex.Groups[1].Value;
            if (h.Length == 3) h = string.Concat(h.Select(c => $"{c}{c}"));
            double Part(int i) => Convert.ToInt32(h.Substring(i, 2), 16) / 255.0;
            return DetectedColor.Of(Part(0), Part(2), Part(4), h.Length == 8 ? Part(6) : 1);
        }
        if (ColorFunction().Match(s) is not { Success: true } f) return null;
        var isHsl = f.Groups[1].Value == "hsl";
        var parts = f.Groups[2].Value.Split([',', '/', ' '], StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);
        if (parts.Length is not (3 or 4)) return null;
        double? Number(string raw, bool mustBePercent = false)
        {
            var isPercent = raw.EndsWith('%');
            if (mustBePercent && !isPercent || !double.TryParse(raw.TrimEnd('%'), NumberStyles.Float, CultureInfo.InvariantCulture, out var v) || !double.IsFinite(v)) return null;
            return isPercent ? v / 100 : v;
        }
        var alpha = parts.Length == 4 ? Number(parts[3]) : 1;
        if (alpha is null) return null;
        if (isHsl)
        {
            if (Number(parts[0].Replace("deg", "")) is not { } hue || Number(parts[1], true) is not { } sat || Number(parts[2], true) is not { } light) return null;
            hue = (hue % 360 + 360) % 360;
            double c = (1 - Math.Abs(2 * light - 1)) * sat, x = c * (1 - Math.Abs(hue / 60 % 2 - 1)), m = light - c / 2;
            var (r, g, b) = (int)(hue / 60) switch { 0 => (c, x, 0.0), 1 => (x, c, 0.0), 2 => (0.0, c, x), 3 => (0.0, x, c), 4 => (x, 0.0, c), _ => (c, 0.0, x) };
            return DetectedColor.Of(r + m, g + m, b + m, alpha.Value);
        }
        var rgb = parts[..3].Select(part => Number(part)).ToArray();
        return rgb.All(v => v is >= 0 and <= 255) ? DetectedColor.Of(rgb[0]!.Value / 255, rgb[1]!.Value / 255, rgb[2]!.Value / 255, alpha.Value) : null;
    }

    /// Unix seconds or milliseconds from 2001 to 2100, or ISO 8601 with a time and a zone.
    private static (DateTimeOffset Time, bool IsIso)? ParseTimestamp(string text)
    {
        if (text.All(char.IsAsciiDigit))
        {
            if (text.Length == 10 && long.Parse(text) is >= 1_000_000_000 and <= 4_102_444_800 and var s) return (DateTimeOffset.FromUnixTimeSeconds(s), false);
            if (text.Length == 13 && long.Parse(text) is >= 1_000_000_000_000 and <= 4_102_444_800_000 and var ms) return (DateTimeOffset.FromUnixTimeMilliseconds(ms), false);
            return null;
        }
        return IsoTime().IsMatch(text) && DateTimeOffset.TryParse(text, CultureInfo.InvariantCulture, DateTimeStyles.None, out var iso) ? (iso, true) : null;
    }

    private static string? PhoneNumber(string text)
    {
        if (!text.All(c => char.IsAsciiDigit(c) || "+-() ".Contains(c)) || DateOnlyText().IsMatch(text)) return null;
        var digits = string.Concat(text.Where(char.IsAsciiDigit));
        if (digits.Length is < 7 or > 15) return null;
        if (text[0] == '+' && digits.Length >= 8 || ChineseMobile().IsMatch(text)) return text;
        // Written like a phone number, not like `1234 - 5678`.
        return digits.Length >= 8 && WrittenPhone().IsMatch(text) ? text : null;
    }

    private static readonly JsonSerializerOptions Pretty = new() { WriteIndented = true, Encoder = System.Text.Encodings.Web.JavaScriptEncoder.UnsafeRelaxedJsonEscaping };

    private static string? PrettyJson(string text)
    {
        if (!(text[0] == '{' && text[^1] == '}' || text[0] == '[' && text[^1] == ']')) return null;
        try
        {
            using var json = JsonDocument.Parse(text);
            return JsonSerializer.Serialize(json.RootElement, Pretty).ReplaceLineEndings("\n");
        }
        catch (JsonException) { return null; }
    }

    private static string? DecodeJwt(string text)
    {
        var parts = text.Split('.');
        if (!text.StartsWith("eyJ") || parts.Length != 3) return null;
        try
        {
            static JsonElement Part(string s) => JsonDocument.Parse(System.Buffers.Text.Base64Url.DecodeFromChars(s.TrimEnd('='))).RootElement;
            JsonElement header = Part(parts[0]), payload = Part(parts[1]);
            if (header.ValueKind != JsonValueKind.Object || payload.ValueKind != JsonValueKind.Object) return null;
            DateTimeOffset? Time(string name) => payload.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.Number && v.TryGetDouble(out var s) && s is > -1e11 and < 1e11
                ? DateTimeOffset.UnixEpoch.AddSeconds(s) : null;
            var notes = "";
            if (Time("exp") is { } exp)
            {
                var state = exp < DateTimeOffset.UtcNow ? L("Expired", "已过期") : L("Valid", "有效");
                notes += L($"- **Expires (`exp`)**: `{LocalTime(exp)}` ({state})\n", $"- **过期时间 (`exp`)**：`{LocalTime(exp)}`（{state}）\n");
            }
            if (Time("iat") is { } iat) notes += L($"- **Issued At (`iat`)**: `{LocalTime(iat)}`\n", $"- **签发时间 (`iat`)**：`{LocalTime(iat)}`\n");
            string Block(JsonElement e) => $"```json\n{JsonSerializer.Serialize(e, Pretty).ReplaceLineEndings("\n")}\n```";
            return $"{L("### Decoded JWT (On-Device)", "### JWT 本地解析结果")}\n\n{(notes.Length == 0 ? "" : notes + "\n")}**Header**\n{Block(header)}\n\n**Payload**\n{Block(payload)}";
        }
        catch (Exception e) when (e is JsonException or FormatException) { return null; }
    }

    private static readonly UTF8Encoding StrictUtf8 = new(false, true);

    private static string? DecodeUrl(string text)
    {
        if (PercentByte().Count(text) < 2) return null;
        try
        {
            var bytes = new List<byte>();
            for (var i = 0; i < text.Length; i++)
                if (text[i] == '%')
                {
                    if (i + 2 >= text.Length || !byte.TryParse(text.AsSpan(i + 1, 2), NumberStyles.HexNumber, null, out var b)) return null;
                    bytes.Add(b);
                    i += 2;
                }
                else bytes.AddRange(Encoding.UTF8.GetBytes(char.IsHighSurrogate(text[i]) && i + 1 < text.Length ? text.Substring(i++, 2) : text[i].ToString()));
            var decoded = StrictUtf8.GetString([.. bytes]);
            return decoded == text || string.IsNullOrWhiteSpace(decoded) ? null : decoded;
        }
        catch (DecoderFallbackException) { return null; }
    }

    private static string? DecodeBase64(string text)
    {
        // Without padding, digits or signs it is more likely a CamelCase name.
        if (text.Length is < 12 or > 4096 || text.Length % 4 != 0 || !Base64Text().IsMatch(text) || !text.Any(c => c is '=' or '+' or '/' || char.IsAsciiDigit(c))) return null;
        try
        {
            var decoded = StrictUtf8.GetString(Convert.FromBase64String(text));
            var readable = decoded.Count(c => !char.IsControl(c) || c is '\n' or '\r' or '\t');
            return decoded.Length >= 4 && decoded != text && readable >= decoded.Length * 0.92 ? decoded : null;
        }
        catch (Exception e) when (e is FormatException or DecoderFallbackException) { return null; }
    }

    private static bool IsCode(string text)
    {
        if (text.Contains("Traceback (most recent") || text.Contains("fatalError(") || text.Contains("TypeError:") || text.Contains("SyntaxError:")) return true;
        var hits = CodeCues.Where(text.Contains).Take(2).Count();
        return hits == 2 || hits == 1 && text.Contains('\n') && (text.Contains('{') || text.Contains('(') || text.Contains(':'));
    }

    private static string? CommandAfterPrompt(string text)
    {
        if (ShellPrompt().Match(text) is not { Success: true } prompt) return null;
        var body = text[prompt.Length..].Trim();
        if (body.Length < 3) return null;
        var program = body.Split((char[]?)null, 2, StringSplitOptions.RemoveEmptyEntries)[0];
        return CommandLineTools.Contains(program) || program.StartsWith("./") || program.StartsWith(".\\") || program.StartsWith('/') ? body : null;
    }

    private static (string, string)? OtherCase(string text)
    {
        if (SnakeCaseName().IsMatch(text)) return (L("To camelCase", "转为 camelCase"), TextTransform.CamelCase.Apply(text));
        if (CamelCaseName().IsMatch(text)) return (L("To snake_case", "转为 snake_case"), TextTransform.SnakeCase.Apply(text));
        return null;
    }

    private static string? SingleWord(string text)
    {
        var word = text.Trim([.. " \t.,!?;:()[]‘’“”«»，。！？；：（）「」《》'\""]);
        if (word.Length < 2 || Encoding.UTF8.GetByteCount(word) > 64 || !word.All(c => char.IsLetter(c) || c is '-' or '\'' or '’')) return null;
        return word.Any(c => Cjk.Is(c)) && !IsOneWord(word) ? null : word;
    }

    /// Whether Chinese, Japanese or Korean text is a single word.
    private static bool IsOneWord(string word) => WordBreaks.In(word).Count == 1;

    /// Would the user want this translated?
    internal static bool IsForeign(string text, string? language, string? preferred)
    {
        int letters = 0, cjk = 0, han = 0;
        foreach (var c in text)
        {
            if (!char.IsLetter(c)) continue;
            letters++;
            if (Cjk.Is(c)) cjk++;
            if (Cjk.IsHan(c)) han++;
        }
        if (letters < 3) return false;
        preferred = (preferred ?? "en").ToLowerInvariant();
        if (preferred.StartsWith("zh"))
            return language is "ja" or "ko" || language is not null && !language.StartsWith("zh") && han < letters * 0.2 || cjk == 0 && letters >= 4;
        if (preferred.StartsWith("ja") || preferred.StartsWith("ko")) return language is not null && !language.StartsWith(preferred[..2]);
        return cjk >= letters * 0.25 || language is not null && !language.StartsWith(preferred.Split('-')[0]);
    }

    [GeneratedRegex(@"^[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,24}$")] private static partial Regex EmailAddress();
    [GeneratedRegex("""https?://[^\s<>"'，。；、）」』】《》]+""", RegexOptions.IgnoreCase)] private static partial Regex WebLink();
    [GeneratedRegex(@"^(localhost|127\.0\.0\.1|0\.0\.0\.0):\d{2,5}(/.*)?$")] private static partial Regex LocalServer();
    [GeneratedRegex(@"^[A-Za-z0-9]([A-Za-z0-9\-]{0,61}[A-Za-z0-9])?$")] private static partial Regex DomainLabel();
    [GeneratedRegex(@"^[A-Za-z]:[\\/]")] private static partial Regex DrivePath();
    [GeneratedRegex(@"^#([0-9a-f]{3}|[0-9a-f]{6}|[0-9a-f]{8})$")] private static partial Regex HexColor();
    [GeneratedRegex(@"^(rgb|hsl)a?\((.*)\)$")] private static partial Regex ColorFunction();
    [GeneratedRegex(@"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d+)?(Z|[+-]\d{2}:?\d{2})$")] private static partial Regex IsoTime();
    [GeneratedRegex(@"^\d{4}-\d{1,2}-\d{1,2}$")] private static partial Regex DateOnlyText();
    [GeneratedRegex(@"^1[3-9]\d{9}$")] private static partial Regex ChineseMobile();
    [GeneratedRegex(@"^(\+?\d{1,3}[\s\-]?)?(\(?\d{2,4}\)?[\s\-])\d{3,4}[\s\-]?\d{3,4}$")] private static partial Regex WrittenPhone();
    [GeneratedRegex("%[0-9A-Fa-f]{2}")] private static partial Regex PercentByte();
    [GeneratedRegex(@"^[A-Za-z0-9+/]+={0,2}$")] private static partial Regex Base64Text();
    [GeneratedRegex(@"^(\$ |% |❯ |> |PS( [A-Za-z]:[^>]*)?> ?|[A-Za-z]:\\[^>]*> ?)")] private static partial Regex ShellPrompt();
    [GeneratedRegex(@"^[a-z][a-z0-9]*(_[a-z0-9]+)+$")] private static partial Regex SnakeCaseName();
    [GeneratedRegex(@"^[a-zA-Z][a-z0-9]+([A-Z][a-z0-9]+)+$")] private static partial Regex CamelCaseName();
    [GeneratedRegex(@"[\u4e00-\u9fa5][A-Za-z0-9]|[A-Za-z0-9][\u4e00-\u9fa5]")] private static partial Regex HanBesideLatin();
}

/// Arithmetic in a selection. Its own small parser, because an expression from anywhere must never be able to run code.
public static partial class SafeMath
{
    public static string? Evaluate(string text)
    {
        var s = text.Replace('×', '*').Replace('÷', '/').Replace('−', '-').Replace('（', '(').Replace('）', ')').Trim();
        if (s.Contains(','))
        {
            // `1,234` has thousands separators; `1,2 + 3` is something else.
            if (BadSeparator().IsMatch(s)) return null;
            s = Separator().Replace(s, "");
            if (s.Contains(',')) return null;
        }
        if (s.Length is 0 or > 80 || s[0] is '*' or '/' or '^' or '+') return null;
        // A plain number or a date is not a calculation.
        var isCalculation = s.Any(c => c is '+' or '*' or '/' or '^') || s.Contains("sqrt(") || s.Contains("abs(") || s[1..].Contains('-') && !DateOnly().IsMatch(s);
        if (!isCalculation) return null;
        var parser = new Parser(s);
        return parser.Sum() is { } value && parser.IsAtEnd && double.IsFinite(value) ? Format(value) : null;
    }

    private static string Format(double value)
    {
        if (value == 0) return "0";
        var size = Math.Abs(value);
        // Before rounding, so that 1e-10 is never shown as 0.
        if (size is < 1e-5 or >= 1e15) return value.ToString("0.#####e+00", CultureInfo.InvariantCulture);
        return value.ToString(Math.Abs(value - Math.Round(value)) < 1e-9 ? "0" : "0.######", CultureInfo.InvariantCulture);
    }

    private sealed class Parser(string s)
    {
        private int at;
        private int depth;

        public bool IsAtEnd { get { Peek(); return at >= s.Length; } }

        private char Peek()
        {
            while (at < s.Length && char.IsWhiteSpace(s[at])) at++;
            return at < s.Length ? s[at] : '\0';
        }

        public double? Sum()
        {
            var left = Product();
            while (left is not null && Peek() is '+' or '-')
            {
                var sign = s[at++];
                left = Product() is { } right ? sign == '+' ? left + right : left - right : null;
            }
            return left;
        }

        private double? Product()
        {
            var left = Signed();
            while (left is not null && Peek() is '*' or '/')
            {
                var sign = s[at++];
                left = Signed() is not { } right ? null : sign == '*' ? left * right : Math.Abs(right) > 1e-15 ? left / right : null;
            }
            return left;
        }

        private double? Signed()
        {
            switch (Peek())
            {
                // -2^2 is -(2^2).
                case '-': at++; return -Signed();
                case '+': at++; return Signed();
                default: return Power();
            }
        }

        private double? Power()
        {
            var number = Primary();
            if (number is null || Peek() != '^') return number;
            at++;
            // From the right, and `2^-3` is fine.
            return Signed() is { } exponent ? Math.Pow(number.Value, exponent) : null;
        }

        private double? Primary()
        {
            var c = Peek();
            if (c == '(') return Bracket() is { } inner ? Percent(inner) : null;
            var start = at;
            if (char.IsAsciiLetter(c))
            {
                while (at < s.Length && char.IsAsciiLetter(s[at])) at++;
                var name = s[start..at].ToLowerInvariant();
                if (name == "pi") return Math.PI;
                if (name is not ("sqrt" or "abs") || Peek() != '(' || Bracket() is not { } value) return null;
                return name == "abs" ? Math.Abs(value) : value >= 0 ? Math.Sqrt(value) : null;
            }
            var hasDot = false;
            while (at < s.Length && (char.IsAsciiDigit(s[at]) || s[at] == '.' && !hasDot)) hasDot |= s[at++] == '.';
            return double.TryParse(s.AsSpan(start, at - start), NumberStyles.AllowDecimalPoint, CultureInfo.InvariantCulture, out var number) ? Percent(number) : null;
        }

        private double? Bracket()
        {
            if (++depth > 40) return null;
            at++;
            var inner = Sum();
            if (inner is null || Peek() != ')') return null;
            at++;
            depth--;
            return inner;
        }

        private double Percent(double value)
        {
            if (Peek() != '%') return value;
            at++;
            return value / 100;
        }
    }

    [GeneratedRegex(@"\d,\d{1,2}(?!\d)")] private static partial Regex BadSeparator();
    [GeneratedRegex(@"(?<=\d),(?=\d{3}(?!\d))")] private static partial Regex Separator();
    [GeneratedRegex(@"^\d{4}-\d{1,2}-\d{1,2}$")] private static partial Regex DateOnly();
}

public static partial class CronExpression
{
    /// In words: `0 9 * * 1-5` is "Weekdays at 09:00".
    public static string? Describe(string text)
    {
        var f = text.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries);
        if (f.Length != 5 || !f.All(x => Field().IsMatch(x))) return null;
        int? Number(string s) => int.TryParse(s, NumberStyles.None, null, out var n) ? n : null;
        int? Step(string s) => s.StartsWith("*/") && Number(s[2..]) is > 0 and var n ? n : null;
        var (minute, hour) = (Number(f[0]), Number(f[1]));
        if (minute > 59 || hour > 23) return null;

        var isRepeating = true;
        string time;
        if (f[0] == "*" && f[1] == "*") time = L("Every minute", "每分钟");
        else if (Step(f[0]) is { } minutes && f[1] == "*") time = L($"Every {minutes} min", $"每 {minutes} 分钟");
        else if (Step(f[1]) is { } hours) time = L($"Every {hours} hr", $"每 {hours} 小时") + (minute is { } m ? L($" at :{m:00}", $":{m:00}") : "");
        else if (minute is { } mm && f[1] == "*") time = L($"Hourly at :{mm:00}", $"每小时第 {mm:00} 分");
        else (time, isRepeating) = (minute is { } a && hour is { } b ? $"{b:00}:{a:00}" : $"{f[1]}:{f[0]}", false);

        string On(string english, string chinese) => L(english + (isRepeating ? " · " : " at ") + time, chinese + " " + time);
        var isEveryDay = f[2] == "*" && f[3] == "*";
        if (isEveryDay && f[4] == "*") return isRepeating ? time : L("Daily at " + time, "每天 " + time);
        if (isEveryDay && f[4] == "1-5") return On("Weekdays", "工作日");
        if (isEveryDay && f[4] is "0,6" or "6,0") return On("Weekends", "周末");
        if (isEveryDay && Number(f[4]) is >= 0 and <= 7 and var day)
            return On("Every " + new[] { "Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun" }[day], "每" + new[] { "周日", "周一", "周二", "周三", "周四", "周五", "周六", "周日" }[day]);
        if (f[3] == "*" && f[4] == "*" && Number(f[2]) is >= 1 and <= 31 and var date) return On($"Day {date} monthly", $"每月 {date} 日");
        return L("Scheduled · " + time, "定时 " + time);
    }

    [GeneratedRegex(@"^(\*|\*/\d+|\d+(-\d+)?(/\d+)?(,\d+(-\d+)?)*)$")] private static partial Regex Field();
}
