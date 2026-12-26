using System.Globalization;
using System.Text.RegularExpressions;

namespace PopAllInOne;

/// Something in the selected text that another program or page can act on. The Mac asks Apple's DataDetection; here are rules of our own.
/// ponytail: English and Chinese only, and only the ways of writing in the tests. A miss costs one button, so rare forms stay out.
public abstract record DetectedEntity(string ActionId, string Icon)
{
    public sealed record Event(string Name, DateTime Start, DateTime? End, bool AllDay) : DetectedEntity("special.add_event", "calendar");
    public sealed record Address(string Text) : DetectedEntity("special.open_map", "map");
    public sealed record Flight(string Code) : DetectedEntity("special.flight", "plane");
    public sealed record Parcel(string Number, Uri Tracking) : DetectedEntity("special.track_parcel", "package");
    /// Already in the units of the user's region.
    public sealed record Measurement(string Converted) : DetectedEntity("special.convert_unit", "ruler");

    public string Title => this switch
    {
        Event => L("Add to Calendar", "添加到日历"),
        Address => L("Show in Maps", "在地图中查看"),
        Flight f => L($"Flight {f.Code}", $"查航班 {f.Code}"),
        Parcel => L("Track Parcel", "查快递"),
        Measurement m => $"= {m.Converted}",
        _ => ""
    };

    public string Tag => this switch
    {
        Event => L("Event", "日程"),
        Address => L("Address", "地址"),
        Flight => L("Flight", "航班"),
        Parcel => L("Parcel", "快递"),
        Measurement m => L($"Unit = {m.Converted}", $"单位 = {m.Converted}"),
        _ => ""
    };

    /// Longer text is reading matter: a date or a distance somewhere in it is not why it was selected.
    internal const int MaxLength = 300;

    public static DetectedEntity? Find(string? text, DateTime? now = null, bool? isMetric = null)
    {
        text = text?.Trim() ?? "";
        if (text.Length is < 2 or > MaxLength) return null;
        return EntityRules.FindParcel(text) ?? DateRules.FindEvent(text, now ?? DateTime.Now)
            ?? EntityRules.FindAddress(text) ?? EntityRules.FindFlight(text) ?? EntityRules.FindMeasurement(text, isMetric ?? RegionInfo.CurrentRegion.IsMetric);
    }
}

internal static partial class EntityRules
{
    /// Only numbers with the carrier's own shape: bare digits could be anything.
    public static DetectedEntity? FindParcel(string text)
    {
        var number = ParcelNumber().Match(text).Value;
        if (number.Length == 0) return null;
        var page = number.StartsWith("SF") ? "https://www.sf-express.com/chn/sc/waybill/waybill-detail/"
            : number.StartsWith("1Z") ? "https://www.ups.com/track?tracknum="
            : char.IsAsciiDigit(number[0]) ? "https://tools.usps.com/go/TrackConfirmAction?tLabels=" : "https://www.kuaidi100.com/chaxun?nu=";
        return new DetectedEntity.Parcel(number, new Uri(page + number));
    }

    public static DetectedEntity? FindFlight(string text)
    {
        var match = FlightNumber().Match(text);
        if (!match.Success) return null;
        // In a sentence it needs a word that says so: "AA 1234" can be a part number.
        var isAlone = match.Length == text.Length;
        return isAlone || FlightWord().IsMatch(text) ? new DetectedEntity.Flight(match.Groups[1].Value + match.Groups[2].Value) : null;
    }

    public static DetectedEntity? FindAddress(string text)
    {
        var match = ChineseAddress().Match(text);
        if (!match.Success) match = WesternAddress().Match(text);
        return match.Success ? new DetectedEntity.Address(match.Value.Trim(' ', ',', '，', '。', '：', ':')) : null;
    }

    private sealed record Unit(string[] Names, bool IsMetric, Func<double, (double Value, string Name)> Convert);

    private static readonly Unit[] Units =
    [
        new(["miles", "mile", "mi", "英里"], false, v => (v * 1.609344, "km")),
        new(["yards", "yard", "yd", "码"], false, v => (v * 0.9144, "m")),
        new(["feet", "foot", "ft", "英尺"], false, v => (v * 0.3048, "m")),
        new(["inches", "inch", "in", "\"", "英寸", "寸"], false, v => (v * 2.54, "cm")),
        new(["pounds", "pound", "lbs", "lb", "磅"], false, v => (v * 0.45359237, "kg")),
        new(["ounces", "ounce", "oz", "盎司"], false, v => (v * 28.349523, "g")),
        new(["°F", "℉", "fahrenheit", "华氏度"], false, v => ((v - 32) / 1.8, "°C")),
        new(["mph", "miles per hour", "英里/小时"], false, v => (v * 1.609344, "km/h")),
        new(["gallons", "gallon", "gal", "加仑"], false, v => (v * 3.785411784, "L")),
        new(["fl oz", "fluid ounces"], false, v => (v * 29.5735296, "mL")),
        new(["sq ft", "square feet", "ft²", "平方英尺"], false, v => (v * 0.09290304, "m²")),
        new(["acres", "acre", "英亩"], false, v => (v * 4046.8564224, "m²")),
        new(["km/h", "kmh", "kph", "公里/小时"], true, v => (v / 1.609344, "mph")),
        new(["kilometers", "kilometres", "kilometer", "km", "公里", "千米"], true, v => (v / 1.609344, "mi")),
        new(["centimeters", "centimetres", "cm", "厘米"], true, v => (v / 2.54, "in")),
        new(["millimeters", "millimetres", "mm", "毫米"], true, v => (v / 25.4, "in")),
        new(["meters", "metres", "meter", "metre", "m", "米"], true, v => (v / 0.3048, "ft")),
        new(["kilograms", "kilogram", "kg", "公斤", "千克"], true, v => (v / 0.45359237, "lb")),
        new(["grams", "gram", "g", "克"], true, v => (v / 28.349523, "oz")),
        new(["°C", "℃", "celsius", "摄氏度"], true, v => (v * 1.8 + 32, "°F")),
        new(["liters", "litres", "liter", "litre", "l", "升"], true, v => (v / 3.785411784, "gal")),
        new(["m²", "sqm", "square meters", "square metres", "平方米", "平米"], true, v => (v / 0.09290304, "ft²"))
    ];

    private static readonly Dictionary<string, Unit> UnitByName = Units.SelectMany(u => u.Names.Select(n => (n, u))).ToDictionary(p => p.n, p => p.u, StringComparer.OrdinalIgnoreCase);

    // The longest name first, so that `m²` is not read as `m`.
    private static readonly Regex Quantity = new(
        $@"(?<![\w.,$#/-])(-?\d[\d,]*(?:\.\d+)?)\s?({string.Join('|', UnitByName.Keys.OrderByDescending(n => n.Length).Select(Regex.Escape))})(?![\w²/])",
        RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);

    /// Null when the text already uses the measures of the region.
    public static DetectedEntity? FindMeasurement(string text, bool isMetric)
    {
        foreach (Match match in Quantity.Matches(text))
        {
            var name = match.Groups[2].Value;
            var unit = UnitByName[name];
            // A lone letter or "in" is a word far more often than a unit.
            var isDoubtful = name.Length == 1 && char.IsAsciiLetter(name[0]) || name.Equals("in", StringComparison.OrdinalIgnoreCase) || name == "寸";
            if (unit.IsMetric == isMetric || isDoubtful && match.Length != text.Length
                || !double.TryParse(match.Groups[1].Value.Replace(",", ""), NumberStyles.Float, CultureInfo.InvariantCulture, out var value)) continue;
            var (converted, to) = unit.Convert(value);
            if (to == "g" && converted >= 1000) (converted, to) = (converted / 1000, "kg");
            if (to == "in" && converted >= 36) (converted, to) = (converted / 12, "ft");
            if (to == "ft" && converted >= 5280) (converted, to) = (converted / 5280, "mi");
            return new DetectedEntity.Measurement($"{converted.ToString("#,0.##", CultureInfo.InvariantCulture)} {to}");
        }
        return null;
    }

    [GeneratedRegex(@"(?<![A-Za-z0-9])(SF\d{13}|YT\d{13}|JT\d{13}|JD[VXK]?\d{12,13}|1Z[0-9A-Z]{16}|9[2-5]\d{20})(?![A-Za-z0-9])")] private static partial Regex ParcelNumber();
    [GeneratedRegex(@"(?<![A-Za-z0-9])(CA|MU|CZ|HU|3U|MF|ZH|SC|FM|HO|9C|KN|GS|JD|PN|TV|8L|G5|BK|EU|DR|NS|KY|GJ|QW|CX|HX|UO|BR|CI|JL|NH|KE|OZ|SQ|TG|MH|AK|D7|VN|VJ|GA|PR|5J|QF|NZ|VA|JQ|AA|DL|UA|WN|B6|AS|NK|F9|AC|WS|BA|VS|LH|AF|KL|LX|OS|SN|SK|AY|IB|VY|TP|AZ|FR|U2|W6|EI|TK|EK|QR|EY|SV|ET|SU|AI|6E)\s?(\d{3,4})(?![A-Za-z0-9])")] private static partial Regex FlightNumber();
    [GeneratedRegex(@"\bflights?\b|航班|飞机|起飞|登机", RegexOptions.IgnoreCase)] private static partial Regex FlightWord();
    // From a place down to a number: a street alone, or a number alone, is not an address.
    [GeneratedRegex(@"(?:[\u4e00-\u9fa5]{2,8}(?:省|自治区))?(?:[\u4e00-\u9fa5]{2,8}市)?(?:[\u4e00-\u9fa5]{1,8}(?:区|县|镇|乡|新区))?[\u4e00-\u9fa5A-Za-z0-9]{1,14}(?:路|街|大道|大街|巷|弄|胡同|村)[\u4e00-\u9fa5A-Za-z0-9]{0,6}?\d{1,5}\s?(?:号|弄)(?:[\u4e00-\u9fa5A-Za-z0-9-]{0,20}(?:号楼|栋|座|楼|层|室|单元))?")] private static partial Regex ChineseAddress();
    [GeneratedRegex(@"\b\d{1,5}\s+(?:[A-Z][A-Za-z.'-]*\s+){1,4}(?:Street|St|Avenue|Ave|Road|Rd|Boulevard|Blvd|Drive|Dr|Lane|Ln|Way|Court|Ct|Place|Pl|Square|Sq|Parkway|Pkwy|Highway|Hwy|Terrace|Crescent|Close|Circle|Cir)\b\.?(?:,?\s+(?:Suite|Ste|Apt|Unit|Floor|#)\s?[\w-]+)?(?:,\s*[A-Z][A-Za-z.'-]+(?:\s[A-Z][A-Za-z.'-]+){0,3}){0,2}(?:,?\s+[A-Z]{2,3})?(?:,?\s+\d{4,5}(?:-\d{4})?)?(?:,\s*[A-Z][A-Za-z ]{1,20})?")] internal static partial Regex WesternAddress();
}

/// Dates and times as people write them. Offered as an event only for what can still be planned: a coming day with a clock time,
/// or a selection that is nothing but a date. "Yesterday I bought three books" also holds a date.
internal static partial class DateRules
{
    private readonly record struct Found(int Start, int End, DateTime Value);

    public static DetectedEntity? FindEvent(string text, DateTime now)
    {
        var day = FindDay(text, now);
        var isOnlyDate = day is { } d && d.Start == 0 && d.End == text.Length;
        if (isOnlyDate && text.Any(char.IsAsciiDigit)) return day!.Value.Value >= now.Date ? new DetectedEntity.Event(L("New Event", "新建日程"), day.Value.Value, null, true) : null;
        if (day is null || FindTime(text) is not { } time) return null;
        var start = day.Value.Value + time.From;
        if (start < now.Date) return null;
        DateTime? end = time.To is { } to ? day.Value.Value + (to <= time.From ? to + TimeSpan.FromDays(to.TotalHours < 12 && time.From.TotalHours < 12 ? 0.5 : 1) : to) : null;
        return new DetectedEntity.Event(Name(text, day.Value, time), start, end, false);
    }

    /// What is left without the date and the time, when they stand together. A form with several fields stays whole.
    private static string Name(string text, Found day, (TimeSpan From, TimeSpan? To, int Start, int End) time)
    {
        var (first, last) = (Math.Min(day.Start, time.Start), Math.Max(day.End, time.End));
        var between = text[Math.Min(day.End, time.End)..Math.Max(day.Start, time.Start)];
        if (between.All(c => char.IsWhiteSpace(c) || char.IsPunctuation(c)) || JoiningWord().IsMatch(between)) text = text[..first] + " " + text[last..];
        var name = string.Join(' ', text.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries)).Trim([.. " ,.;:!?，。；：！？、-–—()（）"]);
        return name.Length == 0 ? L("New Event", "新建日程") : name.Length > 80 ? name[..80] : name;
    }

    private static Found? FindDay(string text, DateTime now)
    {
        Found At(Match m, DateTime value) => new(m.Index, m.Index + m.Length, value);
        static DateTime? Date(int year, int month, int day) => month is >= 1 and <= 12 && day >= 1 && day <= DateTime.DaysInMonth(year, month) ? new(year, month, day) : null;
        // Without a year: this one, or the next when the day is long past.
        DateTime? Coming(int month, int day) => Date(now.Year, month, day) is { } d ? d < now.Date.AddDays(-60) ? Date(now.Year + 1, month, day) : d : null;
        static int Int(Group g) => int.Parse(g.ValueSpan, CultureInfo.InvariantCulture);

        if (FullDate().Match(text) is { Success: true } full && Int(full.Groups[1]) is >= 1900 and <= 2200 and var y && Date(y, Int(full.Groups[2]), Int(full.Groups[3])) is { } a) return At(full, a);
        if (ChineseDay().Match(text) is { Success: true } cn && Coming(Int(cn.Groups[1]), Int(cn.Groups[2])) is { } b) return At(cn, b);
        if (EnglishDay().Match(text) is { Success: true } en)
        {
            var month = 1 + Array.IndexOf(Months, en.Groups["m"].Value[..3].ToLowerInvariant());
            var date = Int(en.Groups["d"]);
            var value = en.Groups["y"].Success ? Date(Int(en.Groups["y"]), month, date) : Coming(month, date);
            if (value is { } c) return At(en, c);
        }
        if (SlashDate().Match(text) is { Success: true } slash)
        {
            var (first, second, year) = (Int(slash.Groups[1]), Int(slash.Groups[2]), Int(slash.Groups[3]));
            var monthFirst = CultureInfo.CurrentCulture.DateTimeFormat.ShortDatePattern.TrimStart().StartsWith('M') && first <= 12 || second > 12;
            if (Date(year, monthFirst ? first : second, monthFirst ? second : first) is { } d) return At(slash, d);
        }
        if (RelativeDay().Match(text) is { Success: true } relative)
        {
            var offset = relative.Value.ToLowerInvariant() switch
            {
                "tomorrow" or "明天" or "明日" or "明早" or "明晚" => 1,
                "the day after tomorrow" or "后天" => 2,
                "大后天" => 3,
                "yesterday" or "昨天" or "昨日" or "昨晚" => -1,
                "前天" => -2,
                _ => 0
            };
            return At(relative, now.Date.AddDays(offset));
        }
        if (Weekday().Match(text) is not { Success: true } week) return null;
        var isChinese = week.Groups["cn"].Success;
        var wanted = isChinese ? "日天一二三四五六".IndexOf(week.Groups["cn"].Value[0]) is var i && i <= 1 ? 0 : i - 1 : Array.IndexOf(Weekdays, week.Groups["en"].Value[..3].ToLowerInvariant());
        // Weeks start on Monday, and "next" means the week after this one.
        static int FromMonday(int day) => (day + 6) % 7;
        var days = FromMonday(wanted) - FromMonday((int)now.DayOfWeek);
        var isNext = week.Groups["next"].Success;
        if (isNext) days += week.Groups["next"].Value.Count(c => c == '下') == 2 ? 14 : 7;
        else if (days < 0) days += 7;
        return At(week, now.Date.AddDays(days));
    }

    private static (TimeSpan From, TimeSpan? To, int Start, int End)? FindTime(string text)
    {
        var m = ChineseTime().Match(text);
        if (!m.Success) m = ClockTime().Match(text);
        if (!m.Success) m = EnglishTime().Match(text);
        if (!m.Success) return null;
        var part = m.Groups["part"].Value;
        var pm = m.Groups["pm2"].Success ? m.Groups["pm2"].Value : m.Groups["pm"].Value;
        TimeSpan? Read(string hour, string minute, string half)
        {
            if (Number(hour) is not { } h) return null;
            var min = half is "半" ? 30 : half is "一刻" ? 15 : half is "三刻" ? 45 : minute.Length > 0 ? Number(minute) ?? 60 : 0;
            if (half.Length > 0 && pm.Length == 0) pm = part is "下午" or "晚上" or "傍晚" or "今晚" or "明晚" or "中午" ? "pm" : "";
            var isAfternoon = part is "下午" or "晚上" or "傍晚" or "中午" || text.Contains("今晚") || text.Contains("明晚") || pm.StartsWith("p", StringComparison.OrdinalIgnoreCase);
            if (isAfternoon && h < 12 && !(part == "中午" && h == 11)) h += 12;
            if (pm.StartsWith("a", StringComparison.OrdinalIgnoreCase) && h == 12) h = 0;
            return h <= 24 && min < 60 ? new TimeSpan(h, min, 0) : null;
        }
        if (Read(m.Groups["h"].Value, m.Groups["m"].Value, m.Groups["half"].Value) is not { } from) return null;
        var to = m.Groups["h2"].Success ? Read(m.Groups["h2"].Value, m.Groups["m2"].Value, m.Groups["half2"].Value) : null;
        // "11am-1pm" and "3-4pm": the first hour takes the second one's half of the day unless that would run backwards.
        if (to is { } end && m.Groups["pm2"].Success && !m.Groups["pm"].Success && from > end && from.TotalHours >= 12) from -= TimeSpan.FromHours(12);
        if (m.Groups["pm"].Success && m.Groups["pm2"].Success)
        {
            pm = m.Groups["pm"].Value;
            from = Read(m.Groups["h"].Value, m.Groups["m"].Value, "") ?? from;
        }
        return (from, to, m.Index, m.Index + m.Length);
    }

    /// `8`, `八`, `十二` or `二十`.
    private static int? Number(string s)
    {
        if (int.TryParse(s, NumberStyles.None, null, out var n)) return n;
        const string digits = "零一二三四五六七八九";
        s = s.Replace('两', '二').Replace('〇', '零');
        var ten = s.IndexOf('十');
        if (ten < 0) return s.Length == 1 && digits.Contains(s[0]) ? digits.IndexOf(s[0]) : null;
        return (ten == 0 ? 1 : digits.IndexOf(s[0])) * 10 + (ten == s.Length - 1 ? 0 : digits.IndexOf(s[^1]));
    }

    private static readonly string[] Months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"];
    private static readonly string[] Weekdays = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"];
    private const string Cn = "[零〇一二两三四五六七八九十]{1,3}";

    [GeneratedRegex(@"(?<![\d.])(\d{4})(?:\s?年\s?|[-/.])(\d{1,2})(?:\s?月\s?|[-/.])(\d{1,2})(?:\s?日|\s?号)?(?!\d)(?:\s?[（(]?(?:周|星期|礼拜)[一二三四五六日天][)）]?)?")] private static partial Regex FullDate();
    [GeneratedRegex(@"(?<!\d)(\d{1,2})\s?月\s?(\d{1,2})\s?[日号](?:\s?[（(]?(?:周|星期|礼拜)[一二三四五六日天][)）]?)?")] private static partial Regex ChineseDay();
    [GeneratedRegex(@"\b(?:(?:Mon|Tues?|Wed(?:nes)?|Thu(?:rs)?|Fri|Sat(?:ur)?|Sun)(?:day)?,?\s+)?(?:(?<m>Jan(?:uary)?|Feb(?:ruary)?|Mar(?:ch)?|Apr(?:il)?|May|June?|July?|Aug(?:ust)?|Sep(?:t(?:ember)?)?|Oct(?:ober)?|Nov(?:ember)?|Dec(?:ember)?)\.?\s+(?<d>\d{1,2})(?:st|nd|rd|th)?|(?<d>\d{1,2})(?:st|nd|rd|th)?\s+(?:of\s+)?(?<m>Jan(?:uary)?|Feb(?:ruary)?|Mar(?:ch)?|Apr(?:il)?|May|June?|July?|Aug(?:ust)?|Sep(?:t(?:ember)?)?|Oct(?:ober)?|Nov(?:ember)?|Dec(?:ember)?)\.?)(?!\d)(?:,?\s+(?<y>20\d{2}))?(?:\s?\((?:Mon|Tues?|Wed(?:nes)?|Thu(?:rs)?|Fri|Sat(?:ur)?|Sun)(?:day)?\))?", RegexOptions.IgnoreCase)] private static partial Regex EnglishDay();
    [GeneratedRegex(@"(?<![\d/.])(\d{1,2})[/.](\d{1,2})[/.](20\d{2})(?![\d/])")] private static partial Regex SlashDate();
    [GeneratedRegex(@"\b(?:the day after tomorrow|tomorrow|today|tonight|yesterday)\b|大后天|后天|明天|明日|明早|明晚|今天|今日|今晚|昨天|昨日|昨晚|前天", RegexOptions.IgnoreCase)] private static partial Regex RelativeDay();
    [GeneratedRegex(@"\b(?<next>next\s+)?(?<en>Monday|Tuesday|Wednesday|Thursday|Friday|Saturday|Sunday|Mon|Tue|Wed|Thu|Fri|Sat|Sun)\b|(?<next>下下?个?)?(?:这|本)?(?:周|星期|礼拜)(?<cn>[一二三四五六日天])", RegexOptions.IgnoreCase)] private static partial Regex Weekday();
    [GeneratedRegex(@"(?<part>早上|上午|中午|下午|傍晚|晚上|凌晨)?\s?(?<h>\d{1,2}|" + Cn + @")\s?[点點时時](?:(?<half>半|一刻|三刻)|(?<m>\d{1,2}|" + Cn + @")分?)?(?:\s?[-–—~至到]\s?(?:早上|上午|中午|下午|傍晚|晚上)?(?<h2>\d{1,2}|" + Cn + @")\s?[点點时時](?:(?<half2>半|一刻|三刻)|(?<m2>\d{1,2})分?)?)?")] private static partial Regex ChineseTime();
    [GeneratedRegex(@"(?<![\d:.])(?<part>早上|上午|中午|下午|傍晚|晚上|凌晨)?\s?(?<h>\d{1,2})[:：](?<m>\d{2})(?![\d:：])\s?(?<pm>[ap]\.?m\.?\b)?(?:\s*(?:[-–—~至到]|to)\s*(?<h2>\d{1,2})[:：](?<m2>\d{2})(?!\d)\s?(?<pm2>[ap]\.?m\.?\b)?)?", RegexOptions.IgnoreCase)] private static partial Regex ClockTime();
    [GeneratedRegex(@"(?<![\d:.])(?<h>\d{1,2})\s?(?<pm>[ap]\.?m\.?\b)?(?:\s*(?:[-–—~]|to)\s*(?<h2>\d{1,2})\s?(?<pm2>[ap]\.?m\.?\b))?(?<=m\.?)", RegexOptions.IgnoreCase)] private static partial Regex EnglishTime();
    [GeneratedRegex(@"^\s*(?:at|@|from|,|，|的)?\s*$", RegexOptions.IgnoreCase)] private static partial Regex JoiningWord();
}

/// An iCalendar file. Opening it lets the user look at the event in their own calendar before it is saved.
public static class CalendarFile
{
    public static string Text(DetectedEntity.Event e, string notes, DateTime? now = null)
    {
        static string Escaped(string s) => s.Replace("\\", "\\\\").Replace(";", "\\;").Replace(",", "\\,").Replace("\r\n", "\\n").Replace("\n", "\\n").Replace("\r", "\\n");
        static string Utc(DateTime t) => t.ToUniversalTime().ToString("yyyyMMdd'T'HHmmss'Z'", CultureInfo.InvariantCulture);
        static string Day(DateTime t) => t.ToString("yyyyMMdd", CultureInfo.InvariantCulture);
        return string.Join("\r\n",
            "BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//PopAllInOne//EN", "BEGIN:VEVENT", $"UID:{Guid.NewGuid()}", $"DTSTAMP:{Utc(now ?? DateTime.Now)}",
            e.AllDay ? $"DTSTART;VALUE=DATE:{Day(e.Start)}" : $"DTSTART:{Utc(e.Start)}",
            e.AllDay ? $"DTEND;VALUE=DATE:{Day((e.End ?? e.Start).AddDays(1))}" : $"DTEND:{Utc(e.End ?? e.Start.AddHours(1))}",
            $"SUMMARY:{Escaped(e.Name)}", $"DESCRIPTION:{Escaped(notes)}", "END:VEVENT", "END:VCALENDAR", "");
    }
}
