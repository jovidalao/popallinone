using System.Text;

namespace PopAllInOne;

/// Which language a text is in: by its script, and for Latin letters by the small words that every sentence has.
/// ponytail: no statistics model. One unknown Latin word gives null, and every caller has an answer for that.
public static class LanguageDetector
{
    private static readonly Dictionary<string, HashSet<string>> SmallWords = new()
    {
        ["en"] = Words("the of and to in is that it for was on are with as be at this have from or by not but what all were when we there can an your which their if will do how each about up out them then she many some so these would other into has more her two like him see time could no make than first been its who now people my made over did down only way find use may long very after our just know good please hello thanks thank you i'm don't it's"),
        ["fr"] = Words("le la les des et est une dans que qui pour pas sur au avec ce il elle sont nous vous ne se plus par je mais ou où être cette comme tout aux du un merci bonjour c'est très bien sans leur même aussi"),
        ["de"] = Words("der die das und ist nicht ein eine ich zu den mit sich auf für von dem im es sie auch als an werden aus er hat dass wie bei oder wir nur noch nach kann über wird sind haben durch bitte danke guten ihr wenn mehr einen"),
        ["es"] = Words("el los las que y en una por con para del se no es más como pero sus le ya este sí porque esta entre cuando muy sin sobre también hasta hay donde desde todo nos gracias hola qué está son fue ser tiene usted"),
        ["pt"] = Words("o os as que e em uma não por com para do da dos das se é mais como mas ao ele ela pelo pela você também já está muito nos são isso obrigado olá só foi tem ser quando sem seu sua nós"),
        ["it"] = Words("il lo gli che e di è un una per non con del della sono si più come ma anche questo questa nel alla dei delle ho hai ciao grazie perché molto dove quando essere stato ci cosa tutto"),
        ["nl"] = Words("de het een en van ik te dat niet zijn op aan met voor er maar om hem dan zou of wat mijn dit zo door over ze bij ook tot je naar heeft hebben deze goed geen uit wij bedankt"),
        ["sv"] = Words("och att det i som en på är av för med den till inte om ett men jag har de så var från vi kan när nu tack hej också efter mycket"),
        ["da"] = Words("og at det i er en til på af for med den som ikke der et jeg har de vi kan fra men om så hvad også efter tak hej meget"),
        ["nb"] = Words("og det i er en til på av for med den som ikke et jeg har de vi kan fra men om så hva også etter takk hei veldig"),
        ["fi"] = Words("ja on ei että se hän oli mutta kun niin kuin myös ovat joka tämä sen minä sinä olen kiitos hei mitä vain"),
        ["pl"] = Words("i w nie na się z do to że jest jak o co po ale od za przez dla tak już tylko był czy są może dziękuję cześć bardzo"),
        ["cs"] = Words("a se na je v to že s z do o ale jak pro tak jsem za by po co jen už nebo při děkuji ahoj velmi"),
        ["tr"] = Words("ve bir bu için de da ne ile çok daha var gibi ama ben sen o değil mi olan olarak teşekkürler merhaba kadar"),
        ["vi"] = Words("và là của có không được trong cho một những này với các người đã khi tôi bạn cảm ơn xin chào rất"),
        ["id"] = Words("yang dan di ini itu dengan untuk tidak dari dalam akan pada juga saya adalah ke karena bisa ada anda terima kasih kami mereka sudah"),
        ["ro"] = Words("și în de la nu este cu pe care un o mai pentru din să ce sunt dar sau fi mulțumesc bună foarte"),
        ["hu"] = Words("a az és hogy nem is egy van ez de meg csak mint már ha volt köszönöm szia nagyon")
    };

    private static readonly (string Language, string Letters)[] OwnLetters =
    [
        ("de", "ß"), ("es", "ñ¿¡"), ("pt", "ãõ"), ("fr", "œêûîëïùæ"), ("pl", "łąęśźżćń"), ("cs", "řěůšč"), ("tr", "ğışİ"),
        ("vi", "ơưđạảấầẩẫậắằẳẵặẹẻẽếềểễệỉịọỏốồổỗộớờởỡợụủứừửữựỳỵỷỹ"), ("ro", "țșă"), ("hu", "őű"), ("sv", "äå"), ("nb", "øå"), ("da", "øå")
    ];

    // Common characters that only one of the two ways of writing Chinese has.
    private static readonly HashSet<char> Traditional = [.. "們個這來時為說國學會對後過還進與開關點當無樣麼見長問間東車門馬風語話請讓認實現發經電動機業產專號務總書體員圖應該從給將頭於氣樂親愛聽寫讀買賣錢單雙歲萬數網線級約統組結續維護處據選擇檢查幫助謝確設訊碼輸驗證顯視頻"];
    private static readonly HashSet<char> Simplified = [.. "们个这来时为说国学会对后过还进与开关点当无样么见长问间东车门马风语话请让认实现发经电动机业产专号务总书体员图应该从给将头于气乐亲爱听写读买卖钱单双岁万数网线级约统组结续维护处据选择检查帮助谢确设讯码输验证显视频"];

    /// A language code such as `en`, `zh-Hans` or `ja`; null when nothing tells.
    public static string? Detect(string? text)
    {
        if (string.IsNullOrWhiteSpace(text)) return null;
        if (text.Length > 4000) text = text[..4000];
        // One unit is a word, or a single character where words are not separated.
        int han = 0, kana = 0, hangul = 0, latin = 0, cyrillic = 0, traditional = 0, simplified = 0;
        var others = new Dictionary<string, int>();
        var isInWord = false;
        foreach (var rune in text.EnumerateRunes())
        {
            var c = rune.Value;
            if (!Rune.IsLetter(rune)) { isInWord = isInWord && c is '\'' or '’' || Rune.GetUnicodeCategory(rune) is System.Globalization.UnicodeCategory.NonSpacingMark && isInWord; continue; }
            if (Cjk.IsHan(c))
            {
                han++;
                if (Traditional.Contains((char)c)) traditional++;
                if (Simplified.Contains((char)c)) simplified++;
                isInWord = false;
                continue;
            }
            if (c is >= 0x3040 and <= 0x30FF) { kana++; isInWord = false; continue; }
            if (c is >= 0xAC00 and <= 0xD7AF or >= 0x1100 and <= 0x11FF) { hangul++; isInWord = false; continue; }
            if (isInWord) continue;
            isInWord = true;
            if (c < 0x250 || c is >= 0x1E00 and <= 0x1EFF) latin++;
            else if (c is >= 0x400 and <= 0x52F) cyrillic++;
            else if (Script(c) is { } language) others[language] = others.GetValueOrDefault(language) + 1;
        }
        var east = han + kana + hangul;
        var other = others.Count > 0 ? others.MaxBy(p => p.Value) : default;
        var most = Math.Max(Math.Max(east, latin), Math.Max(cyrillic, other.Value));
        if (most == 0) return null;
        if (most == east) return kana > 0 && kana * 10 >= han ? "ja" : hangul > han ? "ko" : traditional > simplified ? "zh-Hant" : "zh-Hans";
        if (most == cyrillic) return text.Any(c => "іїєґІЇЄҐ".Contains(c)) ? "uk" : "ru";
        if (most == other.Value) return other.Key;
        return Latin(text);
    }

    private static string? Latin(string text)
    {
        var words = text.ToLowerInvariant().Replace('’', '\'').Split([.. " \t\r\n.,;:!?()[]{}\"“”«»…/\\|<>*#=+_~`"], StringSplitOptions.RemoveEmptyEntries);
        var scores = SmallWords.ToDictionary(p => p.Key, p => (double)words.Count(p.Value.Contains));
        foreach (var (language, letters) in OwnLetters)
            scores[language] += words.Count(w => w.Any(c => letters.Contains(c))) * 1.5;
        var best = scores.OrderByDescending(p => p.Value).Take(2).ToList();
        // Danish and Norwegian share most small words; either answer is good enough for a voice or a translation.
        return best[0].Value >= 1 && (best[0].Value > best[1].Value || best[0].Key is "da" or "nb") ? best[0].Key : null;
    }

    private static string? Script(int c) => c switch
    {
        >= 0x370 and <= 0x3FF => "el",
        >= 0x590 and <= 0x5FF => "he",
        >= 0x600 and <= 0x6FF => "ar",
        >= 0x900 and <= 0x97F => "hi",
        >= 0x980 and <= 0x9FF => "bn",
        >= 0xB80 and <= 0xBFF => "ta",
        >= 0xC00 and <= 0xC7F => "te",
        >= 0xE00 and <= 0xE7F => "th",
        >= 0x10A0 and <= 0x10FF => "ka",
        >= 0x530 and <= 0x58F => "hy",
        _ => null
    };

    private static HashSet<string> Words(string list) => [.. list.Split(' ')];
}
