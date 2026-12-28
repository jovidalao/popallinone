import SwiftUI
import AppKit
import KubaiIcons

/// Icon of the app something came from; nil when it is not installed here.
@MainActor
enum PopSourceAppIcon {
    private static var cache: [String: NSImage] = [:]

    static func image(for bundleID: String?) -> NSImage? {
        guard let bundleID, !bundleID.isEmpty else { return nil }
        if let hit = cache[bundleID] { return hit }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        cache[bundleID] = icon
        return icon
    }
}

/// Drawings from plugin files. AppKit draws SVG itself, sharp at any size.
@MainActor
enum PopSVGIcon {
    private static var cache: [String: NSImage] = [:]

    static func image(for svg: String) -> NSImage? {
        if let hit = cache[svg] { return hit }
        guard let image = NSImage(data: Data(svg.utf8)), image.isValid else { return nil }
        // Without colors of its own it takes the color of its surroundings, like every other icon.
        image.isTemplate = !PluginIcon.hasOwnColors(svg)
        cache[svg] = image
        return image
    }
}

extension ActionIcon {
    /// The built-in line icon this is drawn with, if it is one.
    var lineName: String? {
        guard let registryKey else { return nil }
        let mapping = PopIconRegistry.resolve(key: registryKey)
        return mapping.preferSFSymbol ? nil : mapping.kubaiLine.rawValue
    }

    @MainActor private static var menuImages: [String: NSImage] = [:]

    /// For native menus, which cannot hold a SwiftUI icon. Nil for SF Symbols and letters: menus draw the first by name.
    @MainActor var menuImage: NSImage? {
        func sized(_ image: NSImage?) -> NSImage? {
            guard let copy = image?.copy() as? NSImage else { return nil }
            copy.size = NSSize(width: 16, height: 16)
            return copy
        }
        switch self {
        case .app(let id): return sized(PopSourceAppIcon.image(for: id)) ?? ActionIcon.kubai("puzzle").menuImage
        case .svg(let svg): return sized(PopSVGIcon.image(for: svg))
        case .kubai(let name):
            if let hit = Self.menuImages[name] { return hit }
            let renderer = ImageRenderer(content: PopIconView(name, size: 16))
            renderer.scale = 2
            let image = renderer.nsImage
            image?.isTemplate = true
            Self.menuImages[name] = image
            return image
        case .sfSymbol, .textBadge: return nil
        }
    }
}

/// The packaged icon includes a macOS inset. Keep its visible tile in the slot (28 pt in headers).
struct PopAppIcon: View {
    var side: CGFloat = 28

    var body: some View {
        Image(nsImage: NSApplication.shared.applicationIconImage)
            .renderingMode(.original)
            .resizable()
            .interpolation(.high)
            .frame(width: side * 1.25, height: side * 1.25)
            .frame(width: side, height: side)
            .accessibilityHidden(true)
    }
}

extension NSImage {
    /// The menu bar icon. A template image, so it takes the color of its surroundings.
    public static func popStatusIcon() -> NSImage {
        let icon = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            let path = NSBezierPath()
            let top = NSPoint(x: 9, y: 0.7)
            let right = NSPoint(x: 17, y: 5.1)
            let bottomRight = NSPoint(x: 17, y: 12.7)
            let bottom = NSPoint(x: 9, y: 17.1)
            let notch = NSPoint(x: 5.15, y: 15)
            let tail = NSPoint(x: 1, y: 17.3)
            let left = NSPoint(x: 1, y: 5.1)
            path.move(to: notch)
            path.appendArc(from: tail, to: left, radius: 0.7)
            path.appendArc(from: left, to: top, radius: 1.55)
            path.appendArc(from: top, to: right, radius: 1.55)
            path.appendArc(from: right, to: bottomRight, radius: 1.55)
            path.appendArc(from: bottomRight, to: bottom, radius: 1.55)
            path.appendArc(from: bottom, to: notch, radius: 1.55)
            path.close()

            path.windingRule = .evenOdd
            path.move(to: NSPoint(x: 3.55, y: 5.6))
            path.line(to: NSPoint(x: 9, y: 2.65))
            path.line(to: NSPoint(x: 14.45, y: 5.6))
            path.line(to: NSPoint(x: 9, y: 8.55))
            path.close()
            for i in -1...1 {
                let x = 13 + CGFloat(i) * 2.4
                let y = 10.95 - CGFloat(i) * 1.3
                path.appendOval(in: NSRect(x: x - 0.9, y: y - 0.9, width: 1.8, height: 1.8))
            }
            NSColor.black.setFill()
            path.fill()
            return true
        }
        icon.isTemplate = true
        icon.accessibilityDescription = "PopAllInOne"
        return icon
    }
}

struct PopWordmark: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    let size: CGFloat

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(verbatim: "Pop")
                .kerning(-0.3)
                .foregroundStyle(contrast == .increased ? Color.primary : brandBlue)
            Text(verbatim: "All")
                .kerning(-0.15)
                .padding(.leading, 1.25)
            Text(verbatim: "in")
                .font(connectorFont)
                // Keep the script font’s extra leading out of the menu header.
                .padding(.vertical, -size * 0.2)
                .padding(.leading, 1.5)
            Text(verbatim: "One")
                .kerning(-0.25)
                .padding(.leading, 1.75)
        }
        .font(wordmarkFont(size))
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "Pop All in One"))
    }

    private static let mainFace = face("PlusJakartaSans")
    private static let handwriting = face("Caveat")

    // Both bundled OFL fonts use the variable weight axis. Load privately without installation.
    private static func face(_ name: String) -> CTFontDescriptor? {
        guard let url = Bundle.module.url(forResource: name, withExtension: "ttf", subdirectory: "WordmarkFonts"),
              let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor],
              let descriptor = descriptors.first else { return nil }
        return CTFontDescriptorCreateCopyWithVariation(descriptor, 0x77676874 as NSNumber, 680) // wght
    }

    private var connectorFont: Font {
        guard contrast != .increased, let face = Self.handwriting else {
            return wordmarkFont(size - 1)
        }
        // Match Caveat’s dotted i to the cap height while keeping the shared baseline.
        return Font(CTFontCreateWithFontDescriptor(face, size * 1.36, nil))
    }

    private func wordmarkFont(_ points: CGFloat) -> Font {
        guard let face = Self.mainFace else { return .system(size: points, weight: .semibold) }
        return Font(CTFontCreateWithFontDescriptor(face, points, nil))
    }

    private var brandBlue: Color {
        scheme == .dark
            ? Color(red: 0.44, green: 0.76, blue: 1)
            : Color(red: 0.13, green: 0.33, blue: 0.82)
    }
}

// MARK: - Unified Kubai + SF Symbol Semantic Registry

public struct PopIconMapping: Sendable, Equatable {
    public let sfSymbol: String
    public let kubaiLine: KubaiLineName
    public let preferSFSymbol: Bool

    public init(
        sfSymbol: String,
        kubaiLine: KubaiLineName,
        preferSFSymbol: Bool = false
    ) {
        self.sfSymbol = sfSymbol
        self.kubaiLine = kubaiLine
        self.preferSFSymbol = preferSFSymbol
    }
}

public enum PopIconRegistry {
    /// Indexes the line catalog in the background (a few ms), so drawing an icon only decodes that one (~0.1 ms).
    public static func prewarm() {
        _ = KubaiLineIcon(.sparkles)
    }
    public static func resolve(key: String) -> PopIconMapping {
        let normalized = key.trimmingCharacters(in: .whitespacesAndNewlines)

        if let line = KubaiLineName(rawValue: normalized) {
            return PopIconMapping(sfSymbol: fallbackSFSymbol(for: normalized), kubaiLine: line)
        }

        switch normalized {
        // Core Clipboard & Editing Actions
        case "builtin.copy", "doc.on.doc", "doc.on.doc.fill", "copy":
            return PopIconMapping(sfSymbol: "doc.on.doc", kubaiLine: .copy)
        case "builtin.copy_plain", "doc.plaintext":
            return PopIconMapping(sfSymbol: "doc.plaintext", kubaiLine: .fileText)
        case "builtin.cut", "scissors", "cut":
            return PopIconMapping(sfSymbol: "scissors", kubaiLine: .scissors)
        case "builtin.paste", "doc.on.clipboard", "paste":
            return PopIconMapping(sfSymbol: "doc.on.clipboard", kubaiLine: .clipboardPaste)

        // Image, OCR, Brush & Redaction
        case "builtin.copy_image", "photo.on.rectangle", "photo":
            return PopIconMapping(sfSymbol: "photo.on.rectangle", kubaiLine: .image)
        case "builtin.extract_ocr", "text.viewfinder", "ocr":
            return PopIconMapping(sfSymbol: "text.viewfinder", kubaiLine: .scanText)
        case "builtin.pin_image", "pin", "pin.fill":
            return PopIconMapping(sfSymbol: "pin", kubaiLine: .pin)
        case "builtin.save_image", "square.and.arrow.down", "download":
            return PopIconMapping(sfSymbol: "square.and.arrow.down", kubaiLine: .download)
        case "hand.draw", "brush", "highlighter":
            return PopIconMapping(sfSymbol: "hand.draw", kubaiLine: .penTool)
        case "crop":
            return PopIconMapping(sfSymbol: "crop", kubaiLine: .crop)
        case "redact", "eraser", "eye.slash":
            return PopIconMapping(sfSymbol: "checkerboard.rectangle", kubaiLine: .eraser)
        case "plus.magnifyingglass", "zoom":
            return PopIconMapping(sfSymbol: "plus.magnifyingglass", kubaiLine: .zoomIn)
        case "pencil", "edit":
            return PopIconMapping(sfSymbol: "pencil", kubaiLine: .pencil)

        // AI, Translation, Search, Lookup, Speech, Share & Transforms
        case "builtin.ask_ai", "sparkles", "sparkles.rectangle.stack", "sparkles.rectangle.stack.fill":
            return PopIconMapping(sfSymbol: "sparkles", kubaiLine: .sparkles)
        case "wand.and.stars", "wand":
            return PopIconMapping(sfSymbol: "wand.and.stars", kubaiLine: .wand)
        case "builtin.translate", "character.bubble", "translate":
            return PopIconMapping(sfSymbol: "character.bubble", kubaiLine: .languages)
        case "builtin.search", "magnifyingglass", "search":
            return PopIconMapping(sfSymbol: "magnifyingglass", kubaiLine: .search)
        case "builtin.lookup", "character.book.closed", "book":
            return PopIconMapping(sfSymbol: "character.book.closed", kubaiLine: .bookOpen)
        case "builtin.speak", "speaker.wave.2", "speak":
            return PopIconMapping(sfSymbol: "speaker.wave.2", kubaiLine: .volume)
        case "builtin.share", "square.and.arrow.up", "share":
            return PopIconMapping(sfSymbol: "square.and.arrow.up", kubaiLine: .share)
        case "note.text.badge.plus", "note.text", "notes":
            return PopIconMapping(sfSymbol: "note.text.badge.plus", kubaiLine: .fileText)
        case "builtin.save_to_note", "bookmark":
            return PopIconMapping(sfSymbol: "bookmark", kubaiLine: .bookmark)
        case "text.badge.plus":
            return PopIconMapping(sfSymbol: "text.badge.plus", kubaiLine: .listPlus)
        case "builtin.copy_quote", "quote.opening":
            return PopIconMapping(sfSymbol: "quote.opening", kubaiLine: .quote)
        case "special.join_lines_copy", "text.justify.leading":
            return PopIconMapping(sfSymbol: "text.justify.leading", kubaiLine: .wrapText)
        case "builtin.text_transform", "textformat", "textformat.abc", "special.toggle_identifier_case", "special.pangu_spacing":
            return PopIconMapping(sfSymbol: "textformat", kubaiLine: .type)

        // Smart Context Detection Icons
        case "special.open_url", "special.open_links", "safari", "link", "globe":
            return PopIconMapping(sfSymbol: "safari", kubaiLine: .externalLink)
        case "special.compose_email", "envelope", "mail":
            return PopIconMapping(sfSymbol: "envelope", kubaiLine: .mail)
        case "special.call_phone", "phone":
            return PopIconMapping(sfSymbol: "phone", kubaiLine: .phoneCall)
        case "special.add_event", "calendar":
            return PopIconMapping(sfSymbol: "calendar", kubaiLine: .calendar)
        case "special.open_map", "map":
            return PopIconMapping(sfSymbol: "map", kubaiLine: .map)
        case "special.flight", "airplane":
            return PopIconMapping(sfSymbol: "airplane", kubaiLine: .plane)
        case "special.track_parcel", "shippingbox":
            return PopIconMapping(sfSymbol: "shippingbox", kubaiLine: .package)
        case "special.convert_unit", "ruler":
            return PopIconMapping(sfSymbol: "ruler", kubaiLine: .ruler)
        case "special.reveal_file", "folder":
            return PopIconMapping(sfSymbol: "folder", kubaiLine: .folderOpen)
        case "special.color", "paintpalette":
            return PopIconMapping(sfSymbol: "paintpalette", kubaiLine: .swatchBook)
        case "special.timestamp", "special.cron", "clock":
            return PopIconMapping(sfSymbol: "clock", kubaiLine: .clock)
        case "special.math", "equal.square", "function":
            return PopIconMapping(sfSymbol: "equal.square", kubaiLine: .calculator)
        case "special.format_json", "curlybraces":
            return PopIconMapping(sfSymbol: "curlybraces", kubaiLine: .code)
        case "special.decode_jwt", "key.horizontal", "key":
            return PopIconMapping(sfSymbol: "key.horizontal", kubaiLine: .key)
        case "special.decode_base64", "special.decode_url", "lock.open":
            return PopIconMapping(sfSymbol: "lock.open", kubaiLine: .lock)
        case "chevron.left.forwardslash.chevron.right", "ladybug":
            return PopIconMapping(sfSymbol: "chevron.left.forwardslash.chevron.right", kubaiLine: .fileCode)
        case "special.copy_clean_command":
            return PopIconMapping(sfSymbol: "terminal", kubaiLine: .terminal)
        case "special.qr_code", "qrcode.viewfinder", "qrcode":
            return PopIconMapping(sfSymbol: "qrcode.viewfinder", kubaiLine: .scanQr)
        case "special.install_plugin", "plus.circle.fill":
            return PopIconMapping(sfSymbol: "plus.circle.fill", kubaiLine: .circlePlus)

        // Settings Sidebar, Providers & Utility UI
        case "slider.horizontal.3", "sliders":
            return PopIconMapping(sfSymbol: "slider.horizontal.3", kubaiLine: .sliders)
        case "puzzlepiece.extension", "puzzle":
            return PopIconMapping(sfSymbol: "puzzlepiece.extension", kubaiLine: .puzzle)
        case "server.rack", "cpu", "providers":
            return PopIconMapping(sfSymbol: "cpu", kubaiLine: .server)
        case "paintbrush.pointed", "appearance":
            return PopIconMapping(sfSymbol: "paintbrush.pointed", kubaiLine: .swatchBook)
        case "checkmark.shield", "shield", "permissions":
            return PopIconMapping(sfSymbol: "checkmark.shield", kubaiLine: .shield)
        case "gearshape", "settings":
            return PopIconMapping(sfSymbol: "gearshape", kubaiLine: .settings)
        case "ellipsis", "more":
            return PopIconMapping(sfSymbol: "ellipsis", kubaiLine: .moreHorizontal)
        case "terminal", "apple.terminal", "terminal.fill":
            return PopIconMapping(sfSymbol: "terminal", kubaiLine: .terminal)
        case "keyboard", "command":
            return PopIconMapping(sfSymbol: "keyboard", kubaiLine: .keyboard)
        case "cloud", "bolt.horizontal.circle":
            return PopIconMapping(sfSymbol: "bolt.horizontal.circle", kubaiLine: .zap)
        case "trash":
            return PopIconMapping(sfSymbol: "trash", kubaiLine: .trash)
        case "info":
            return PopIconMapping(sfSymbol: "info.circle", kubaiLine: .info)
        case "bot":
            return PopIconMapping(sfSymbol: "cpu", kubaiLine: .bot)
        case "play.fill":
            return PopIconMapping(sfSymbol: "play.fill", kubaiLine: .play)
        default:
            if !normalized.isEmpty, NSImage(systemSymbolName: normalized, accessibilityDescription: nil) != nil {
                // Respect user-chosen custom SF Symbols (e.g. on custom Prompt Actions) instead of collapsing all to `.sparkles`!
                return PopIconMapping(sfSymbol: normalized, kubaiLine: .sparkles, preferSFSymbol: true)
            }
            return PopIconMapping(sfSymbol: "sparkles", kubaiLine: .sparkles)
        }
    }

    private static func fallbackSFSymbol(for kubaiRaw: String) -> String {
        switch kubaiRaw {
        case "copy": return "doc.on.doc"
        case "scissors": return "scissors"
        case "clipboard-paste": return "doc.on.clipboard"
        case "search": return "magnifyingglass"
        case "sparkles": return "sparkles"
        case "languages", "globe": return "globe"
        case "pin": return "pin"
        case "download": return "square.and.arrow.down"
        case "share": return "square.and.arrow.up"
        case "mail": return "envelope"
        case "phone", "phone-call": return "phone"
        case "spell-check": return "textformat.abc"
        case "folder", "folder-open": return "folder"
        case "code": return "curlybraces"
        case "terminal": return "terminal"
        default: return "sparkles"
        }
    }
}

// MARK: - Static Monochrome Outline Icon

/// One look everywhere: Kubai line outline, static (never animates), single color.
/// Custom SF Symbols chosen by the user (e.g. on prompt actions) still render as SF Symbols.
public struct PopIconView: View {
    @Environment(\.isEnabled) private var isEnabled
    public let key: String
    public let size: CGFloat
    public let color: Color
    public let bold: Bool

    public init(_ key: String, size: CGFloat = 15, color: Color = .primary, bold: Bool = false) {
        self.bold = bold
        self.key = key
        self.size = size
        self.color = color
    }

    public var body: some View {
        let mapping = PopIconRegistry.resolve(key: key)
        if mapping.preferSFSymbol {
            Image(systemName: mapping.sfSymbol)
                .font(.system(size: size, weight: bold ? .semibold : .medium))
                .foregroundStyle(color)
        } else {
            KubaiLineIcon(mapping.kubaiLine, isActive: false, size: size, strokeWidth: bold ? 2.2 : 1.85, variant: .outline, color: color)
                // Explicit colors never pick up the system disabled tint, so dim here like SF Symbols do.
                .opacity(isEnabled ? 1 : 0.4)
        }
    }
}

public extension Label where Title == Text, Icon == PopIconView {
    /// Button label with a static Kubai outline icon: `Label("复制", kubai: "copy")`.
    @MainActor init(_ title: String, kubai key: String, size: CGFloat = 13, color: Color = .primary) {
        self.init { Text(title) } icon: { PopIconView(key, size: size, color: color) }
    }
}

/// Renders any `ActionIcon` (Kubai line icon, SF Symbol, or short text badge) consistently across Settings, Workshop, and Review windows.
public struct PopActionIconView: View {
    public let icon: ActionIcon
    public let size: CGFloat
    public let color: Color

    public init(_ icon: ActionIcon, size: CGFloat = 14, color: Color = .primary) {
        self.icon = icon
        self.size = size
        self.color = color
    }

    public init(raw: String, size: CGFloat = 14, color: Color = .primary) {
        self.icon = ActionIcon.parse(raw)
        self.size = size
        self.color = color
    }

    public var body: some View {
        switch icon {
        case .kubai(let name):
            PopIconView(name, size: size, color: color)
        case .sfSymbol(let sym):
            PopIconView(sym, size: size, color: color)
        case .textBadge(let text):
            Text(text)
                .font(.system(size: max(10, size - 2), weight: .bold, design: .rounded))
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        case .app(let id):
            if let image = PopSourceAppIcon.image(for: id) {
                Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
                    .frame(width: size + 4, height: size + 4) // app icons have an inset of their own
            } else {
                PopIconView("puzzle", size: size, color: color)
            }
        case .svg(let svg):
            if let image = PopSVGIcon.image(for: svg) {
                Image(nsImage: image).renderingMode(image.isTemplate ? .template : .original).resizable().interpolation(.high).scaledToFit()
                    .foregroundStyle(color)
                    .frame(width: size, height: size)
            } else {
                PopIconView("puzzle", size: size, color: color)
            }
        }
    }
}
