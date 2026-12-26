namespace PopAllInOne;

/// Kubai line icons. Settings and plugins may also name the SF Symbols of the Mac app, so both kinds of names lead to a drawing here.
public static class Icons
{
    private static readonly Dictionary<string, string> Names = new()
    {
        ["builtin.copy"] = "copy", ["doc.on.doc"] = "copy", ["doc.on.doc.fill"] = "copy",
        ["builtin.copy_plain"] = "file-text", ["doc.plaintext"] = "file-text",
        ["builtin.cut"] = "scissors", ["cut"] = "scissors",
        ["builtin.paste"] = "clipboard-paste", ["doc.on.clipboard"] = "clipboard-paste", ["paste"] = "clipboard-paste",
        ["builtin.copy_image"] = "image", ["photo.on.rectangle"] = "image", ["photo"] = "image",
        ["builtin.extract_ocr"] = "scan-text", ["text.viewfinder"] = "scan-text", ["ocr"] = "scan-text",
        ["builtin.pin_image"] = "pin", ["pin.fill"] = "pin",
        ["builtin.save_image"] = "download", ["square.and.arrow.down"] = "download",
        ["hand.draw"] = "pen-tool", ["brush"] = "pen-tool",
        ["redact"] = "eraser", ["eye.slash"] = "eraser",
        ["plus.magnifyingglass"] = "zoom-in", ["zoom"] = "zoom-in",
        ["edit"] = "pencil",
        ["builtin.ask_ai"] = "sparkles", ["sparkles.rectangle.stack"] = "sparkles", ["sparkles.rectangle.stack.fill"] = "sparkles",
        ["wand.and.stars"] = "wand",
        ["builtin.translate"] = "languages", ["builtin.translate_image"] = "languages", ["character.bubble"] = "languages", ["translate"] = "languages",
        ["builtin.search"] = "search", ["magnifyingglass"] = "search",
        ["builtin.lookup"] = "book-open", ["character.book.closed"] = "book-open",
        ["builtin.speak"] = "volume", ["speaker.wave.2"] = "volume", ["speak"] = "volume",
        ["builtin.share"] = "share", ["square.and.arrow.up"] = "share",
        ["note.text.badge.plus"] = "file-text", ["note.text"] = "file-text", ["notes"] = "file-text",
        ["builtin.save_to_note"] = "bookmark",
        ["text.badge.plus"] = "list-plus",
        ["builtin.copy_quote"] = "quote", ["quote.opening"] = "quote",
        ["special.join_lines_copy"] = "wrap-text", ["text.justify.leading"] = "wrap-text",
        ["builtin.text_transform"] = "type", ["textformat"] = "type", ["textformat.abc"] = "type", ["special.toggle_identifier_case"] = "type", ["special.pangu_spacing"] = "type",
        ["special.open_url"] = "external-link", ["special.open_links"] = "external-link", ["safari"] = "external-link",
        ["special.compose_email"] = "mail", ["envelope"] = "mail",
        ["special.call_phone"] = "phone-call",
        ["special.add_event"] = "calendar",
        ["special.open_map"] = "map",
        ["special.flight"] = "plane", ["airplane"] = "plane",
        ["special.track_parcel"] = "package", ["shippingbox"] = "package",
        ["special.convert_unit"] = "ruler",
        ["special.reveal_file"] = "folder-open",
        ["special.color"] = "swatch-book", ["paintpalette"] = "swatch-book",
        ["special.timestamp"] = "clock", ["special.cron"] = "clock",
        ["special.math"] = "calculator", ["equal.square"] = "calculator",
        ["special.format_json"] = "code", ["curlybraces"] = "code",
        ["special.decode_jwt"] = "key", ["key.horizontal"] = "key",
        ["special.decode_base64"] = "lock", ["special.decode_url"] = "lock", ["lock.open"] = "lock",
        ["chevron.left.forwardslash.chevron.right"] = "file-code",
        ["special.copy_clean_command"] = "terminal",
        ["special.qr_code"] = "scan-qr", ["qrcode.viewfinder"] = "scan-qr", ["qrcode"] = "scan-qr",
        ["special.install_plugin"] = "circle-plus", ["plus.circle.fill"] = "circle-plus",
        ["slider.horizontal.3"] = "sliders",
        ["puzzlepiece.extension"] = "puzzle",
        ["server.rack"] = "server", ["providers"] = "server",
        ["paintbrush.pointed"] = "swatch-book",
        ["checkmark.shield"] = "shield", ["permissions"] = "shield",
        ["gearshape"] = "settings",
        ["ellipsis"] = "more-horizontal", ["more"] = "more-horizontal",
        ["apple.terminal"] = "terminal", ["terminal.fill"] = "terminal",
        ["bolt.horizontal.circle"] = "zap",
        ["play.fill"] = "play",
        ["questionmark.bubble"] = "message-circle-question", ["list.bullet"] = "list", ["arrowshape.turn.up.left"] = "reply", ["checkmark.seal"] = "badge-verified",
        ["arrow.down.right.and.arrow.up.left"] = "minimize", ["arrow.up.left.and.arrow.down.right"] = "maximize", ["doc.text.viewfinder"] = "scan-text",
        ["play.rectangle"] = "square-play", ["bubble.left.and.bubble.right"] = "messages-square", ["text.bubble"] = "message-square-text", ["play.tv"] = "tv",
        ["graduationcap"] = "graduation-cap", ["doc.text"] = "file-text", ["doc.text.fill"] = "file-text", ["list.bullet.indent"] = "list-tree", ["doc.append"] = "file-plus",
        ["arrow.up.forward.app"] = "app-window", ["paperplane"] = "send", ["star.fill"] = "star", ["heart.fill"] = "heart", ["person"] = "user",
        ["checkmark"] = "check", ["xmark"] = "x", ["trash.fill"] = "trash", ["bolt"] = "zap", ["bolt.fill"] = "zap", ["doc"] = "file", ["number"] = "hash", ["exclamationmark.triangle"] = "triangle-alert"
    };

    public sealed record Layer(string D, string K, string Part, string? Tf, double? Sc, bool Gap, bool Occ, Cut? Cut, string? CutD)
    {
        /// Filled, as opposed to drawn with a pen.
        public bool IsSolid => K == "solid";
    }

    public sealed record Cut(string D, double W);

    /// The drawings, for pens of 1.5 and of 2. The file is the one of the website.
    private static readonly Lazy<Dictionary<string, Dictionary<string, Layer[]>>> All = new(() =>
    {
        using var file = typeof(Icons).Assembly.GetManifestResourceStream("icons.json")!;
        return System.Text.Json.JsonSerializer.Deserialize<Dictionary<string, Dictionary<string, Layer[]>>>(file, Json.Options)!;
    });

    public static bool Exists(string name) => All.Value.ContainsKey(name);
    public static IEnumerable<string> AllNames => All.Value.Keys;
    public static Layer[] Layers(string name, double pen) => All.Value[name][pen < 1.75 ? "1.5" : "2"];

    /// The drawing for a Kubai name, an action id or an SF Symbol. Null when there is none.
    public static string? Find(string key) => key.Trim() is var name && Exists(name) ? name : Names.GetValueOrDefault(name);
    public static string Resolve(string key)
    {
        if (Find(key) is { } name) return name;
        lock (Missing) Missing.Add(key);
        return "sparkles";
    }

    /// For tests: names that somebody asked for and that have no drawing.
    internal static HashSet<string> Missing { get; } = [];

    /// For a test: every name in the table has a drawing.
    internal static IEnumerable<string> Targets => Names.Values;
}

/// What an action shows on its button: a line icon, up to three characters, or the drawing of a plugin.
public readonly record struct ActionIcon(string? Name, string? Badge = null, string? Svg = null)
{
    public static implicit operator ActionIcon(string key) => new(Icons.Resolve(key));

    /// The `icon:` of a plugin. SF Symbols without a counterpart and icons of Mac apps become the first letter of `title`.
    public static ActionIcon Parse(string raw, string title)
    {
        raw = raw.Trim();
        var initial = new ActionIcon(null, title.Trim() is { Length: > 0 } t ? Characters(t, 1) : "★");
        if (raw.StartsWith("app:", StringComparison.OrdinalIgnoreCase)) return initial;
        foreach (var prefix in new[] { "kubai:", "symbol:" })
            if (raw.StartsWith(prefix)) return Icons.Find(raw[prefix.Length..]) is { } name ? new(name) : initial;
        return raw.Length == 0 ? initial : Icons.Find(raw) is { } known ? new(known) : new(null, Characters(raw, 3));
    }

    /// By visible characters, so that an emoji stays whole.
    private static string Characters(string text, int count) => string.Concat(System.Globalization.StringInfo.GetNextTextElement(text) is var first && count == 1 ? [first]
        : Enumerable.Range(0, count).Select(i => new System.Globalization.StringInfo(text) is var info && i < info.LengthInTextElements ? info.SubstringByTextElements(i, 1) : ""));
}
