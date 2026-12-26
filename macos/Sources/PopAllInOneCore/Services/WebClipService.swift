import Foundation
import AppKit
import WebKit

// MARK: - Web Clip (收藏): fetch a page's article and save it as a note of its own

/// What the in-page extractor returns: the article body as Markdown (Obsidian / local files) and as clean HTML (Apple Notes).
public struct WebClipArticle: Decodable, Equatable, Sendable {
    public var title: String
    public var byline: String
    public var published: String
    public var siteName: String
    public var excerpt: String
    public var leadImage: String
    public var url: String
    public var markdown: String
    public var contentHTML: String
    public var images: [String]
    public var textLength: Int
}

public enum WebClipService {
    /// Note tools that can hold a whole article; for Notion / Logseq / Bear a lone link is saved as a passage.
    public static let supportedKinds: Set<NoteTargetKind> = [.obsidian, .localMarkdown, .appleNotes]

    /// A selection that is exactly one http(s) link.
    public static func clipURL(fromSelection text: String?) -> URL? {
        guard let raw = text?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty,
              raw.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              let url = URL(string: raw), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https", !(url.host ?? "").isEmpty else { return nil }
        return url
    }

    /// Loads the page in an offscreen, cookie-less WKWebView, waits for JS-rendered content to settle, then extracts it.
    /// ponytail: logged-out fetch, so paywalled / login-walled pages (e.g. some X posts) come back thin; reading the
    /// user's own browser tab would need Apple Events JS permission per browser.
    @MainActor
    public static func fetch(_ url: URL, timeout: TimeInterval = 25) async throws -> WebClipArticle {
        let loader = WebClipLoader()
        let article = try await loader.load(url, timeout: timeout)
        withExtendedLifetime(loader) {}
        return article
    }

    /// Finds the article and writes it as Markdown, formulas included: https://github.com/kepano/defuddle, release 0.19.13,
    /// file `dist/index.full.js` unchanged.
    static let defuddle = Bundle.module.url(forResource: "defuddle", withExtension: "js", subdirectory: "Defuddle")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""

    /// `parse()`, never `parseAsync()`: the latter may send the page's address to other services.
    static let extractorScript = #"""
(() => {
  const page = new Defuddle(document, { url: location.href, separateMarkdown: true, useAsync: false }).parse();
  const body = new DOMParser().parseFromString(page.content || '', 'text/html').body;
  const abs = (u) => { try { return new URL(u, document.baseURI).href; } catch (e) { return ''; } };
  const esc = (s) => s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');
  const images = [];
  const addImage = (u) => { if (u && !images.includes(u)) images.push(u); };

  // The few tags Apple Notes keeps.
  const html = (node, pre) => {
    if (node.nodeType === 3) return esc(pre ? node.nodeValue : node.nodeValue.replace(/\s+/g, ' '));
    if (node.nodeType !== 1) return '';
    const tag = node.tagName.toUpperCase();
    const kids = () => [...node.childNodes].map(n => html(n, pre)).join('');
    const wrap = (t) => { const k = kids(); return k.trim() ? `<${t}>${k}</${t}>` : ''; };
    switch (tag) {
      case 'SCRIPT': case 'STYLE': case 'TEMPLATE': case 'BUTTON': case 'INPUT': case 'SVG': case 'CANVAS': return '';
      case 'H1': case 'H2': case 'H3': case 'H4': case 'H5': case 'H6': case 'P': case 'BLOCKQUOTE': case 'UL': case 'OL': case 'LI':
        return wrap(tag.toLowerCase());
      case 'SECTION': case 'DIV': case 'ARTICLE': case 'MAIN': case 'HEADER': case 'FIGURE': return wrap('div');
      case 'BR': return '<br>';
      case 'HR': return '<hr>';
      case 'STRONG': case 'B': return wrap('b');
      case 'EM': case 'I': return wrap('i');
      case 'DEL': case 'S': return wrap('s');
      case 'CODE': return pre ? esc(node.textContent) : `<tt>${esc(node.textContent)}</tt>`;
      case 'PRE': return `<pre style="font-family: Menlo, monospace">${esc(node.textContent.replace(/\n+$/, ''))}</pre>`;
      case 'MATH': return `<tt>${esc(node.getAttribute('data-latex') || node.textContent)}</tt>`;
      case 'A': {
        const k = kids(); const href = abs(node.getAttribute('href') || '');
        return /^(https?|mailto):/.test(href) ? `<a href="${esc(href)}">${k}</a>` : k;
      }
      case 'IMG': {
        const src = abs(node.getAttribute('src') || '');
        if (!/^https?:/.test(src)) return '';
        addImage(src);
        return `<img src="${esc(src)}" alt="${esc(node.getAttribute('alt') || '')}">`;
      }
      case 'FIGCAPTION': { const k = kids(); return k.trim() ? `<p><i>${k}</i></p>` : ''; }
      case 'IFRAME': case 'VIDEO': {
        const source = node.querySelector('source');
        const src = abs(node.getAttribute('src') || (source && source.getAttribute('src')) || '');
        if (!/^https?:/.test(src)) return '';
        const poster = node.getAttribute('poster') ? abs(node.getAttribute('poster')) : '';
        if (poster) addImage(poster);
        return `<div>${poster ? `<img src="${esc(poster)}" alt="">` : ''}<p><a href="${esc(src)}">▶ ${esc(src)}</a></p></div>`;
      }
      case 'TABLE': {
        const rows = [...node.querySelectorAll('tr')].map(tr => '<tr>' + [...tr.children].map(c => `<td>${esc(c.textContent.trim())}</td>`).join('') + '</tr>');
        return rows.length ? `<table border="1">${rows.join('')}</table>` : '';
      }
      default: return kids();
    }
  };

  const contentHTML = html(body, false);
  return JSON.stringify({
    title: (page.title || document.title || '').trim(),
    byline: page.author || '',
    published: page.published || '',
    siteName: page.site || location.hostname,
    excerpt: page.description || '',
    leadImage: page.image ? abs(page.image) : '',
    url: location.href,
    markdown: (page.contentMarkdown || '').trim(),
    contentHTML,
    images,
    textLength: body.textContent.trim().length
  });
})()
"""#
}

@MainActor
private final class WebClipLoader: NSObject, WKNavigationDelegate {
    private var finished = false
    private var failure: Error?

    func load(_ url: URL, timeout: TimeInterval) async throws -> WebClipArticle {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.preferences.inactiveSchedulingPolicy = .none
        config.mediaTypesRequiringUserActionForPlayback = .all
        // A world of its own: the page can neither see nor change the extractor.
        config.userContentController.addUserScript(WKUserScript(
            source: WebClipService.defuddle, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient
        ))
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 1280, height: 1800), configuration: config)
        webView.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"
        webView.navigationDelegate = self
        defer {
            webView.stopLoading()
            webView.navigationDelegate = nil
        }
        webView.load(URLRequest(url: url, timeoutInterval: timeout))

        let start = Date()
        var best: WebClipArticle?
        var lastLength = -1
        while Date().timeIntervalSince(start) < timeout {
            try await Task.sleep(nanoseconds: 700_000_000)
            if let failure, best == nil, !finished { throw failure }
            // SPAs may never fire didFinish (long polling); try anyway after a few seconds.
            guard finished || Date().timeIntervalSince(start) > 4 else { continue }
            guard let article = await extract(from: webView) else { continue }
            if article.textLength > (best?.textLength ?? -1) { best = article }
            if finished, article.textLength >= 300, article.textLength == lastLength { return article }
            lastLength = article.textLength
        }
        if let best, best.textLength > 0 { return best }
        throw failure ?? NoteIntegrationError.executionFailed(L(
            "Could not extract article text from this page (it may require sign-in or timed out)",
            "未能从网页读取正文（可能需要登录，或页面加载超时）"
        ))
    }

    private func extract(from webView: WKWebView) async -> WebClipArticle? {
        let json: String? = await withCheckedContinuation { continuation in
            webView.evaluateJavaScript(WebClipService.extractorScript, in: nil, in: .defaultClient) { result in
                continuation.resume(returning: (try? result.get()) as? String)
            }
        }
        guard let data = json?.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(WebClipArticle.self, from: data)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        finished = true
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        failure = error
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        failure = error
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let scheme = navigationAction.request.url?.scheme?.lowercased() ?? ""
        decisionHandler(scheme == "http" || scheme == "https" || scheme == "about" ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        if navigationResponse.isForMainFrame && !navigationResponse.canShowMIMEType {
            failure = NoteIntegrationError.executionFailed(L(
                "This link is a file download rather than a web page and cannot be clipped as an article",
                "该链接不是网页（可能是下载文件），无法收藏正文"
            ))
            decisionHandler(.cancel)
            return
        }
        // Other error codes may still turn into the page, as a bot check does.
        if navigationResponse.isForMainFrame, let code = (navigationResponse.response as? HTTPURLResponse)?.statusCode, [404, 410].contains(code) {
            failure = NoteIntegrationError.executionFailed(L("This page no longer exists (HTTP \(code))", "网页不存在（HTTP \(code)）"))
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }
}

// MARK: - Writers

extension NoteIntegrationService {

    /// Saves a fetched article as its own note and returns a user-facing confirmation.
    public static func saveWebClip(_ article: WebClipArticle, to target: NoteTargetConfig, date: Date = Date()) async throws -> String {
        switch target.kind {
        case .obsidian, .localMarkdown:
            return try saveWebClipMarkdown(article, to: target, date: date)
        case .appleNotes:
            return try await saveWebClipToAppleNotes(article, to: target)
        default:
            throw NoteIntegrationError.executionFailed(L(
                "\(target.displayName) does not support full-page clipping yet (selected passages work). Hover over Save to switch to Obsidian, Apple Notes, or Local Markdown.",
                "\(target.displayName) 暂不支持整页收藏（选中段落可以），请悬停在「收藏」按钮上切换到 Obsidian、Apple 备忘录或本地 Markdown"
            ))
        }
    }

    // MARK: Markdown (Obsidian vault / local folder)

    private static func saveWebClipMarkdown(_ article: WebClipArticle, to target: NoteTargetConfig, date: Date) throws -> String {
        let isObsidian = target.kind == .obsidian
        let markdown = webClipMarkdownDocument(article, tag: target.defaultTag, date: date)
        let name = webClipFileName(article.title, date: date)
        let vaultDir = target.localDirectoryPath.trimmingCharacters(in: .whitespacesAndNewlines)

        if isObsidian && (target.obsidianWriteMode == .uriScheme || vaultDir.isEmpty) {
            return try saveWebClipViaObsidianURI(markdown: markdown, name: name, target: target)
        }
        guard !vaultDir.isEmpty else {
            throw NoteIntegrationError.missingLocalDirectory(target.name)
        }

        // Obsidian: vault-root Clippings/ (what Web Clipper uses). Local Markdown: next to the daily notes.
        let dailyRel = renderRelativeTemplate(target.relativeNotePathTemplate, date: date, stripExtension: false)
        let dailyDir = (dailyRel as NSString).deletingLastPathComponent
        let clipDir = isObsidian || dailyDir.isEmpty ? "Clippings" : "\(dailyDir)/Clippings"

        var fileURL = try resolveSafeNoteFileURL(baseDirectoryPath: vaultDir, relativeTemplate: "\(clipDir)/\(name).md", date: date)
        var finalName = name
        var n = 2
        while FileManager.default.fileExists(atPath: fileURL.path) {
            finalName = "\(name) \(n)"
            fileURL = try resolveSafeNoteFileURL(baseDirectoryPath: vaultDir, relativeTemplate: "\(clipDir)/\(finalName).md", date: date)
            n += 1
        }
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try markdown.write(to: fileURL, atomically: true, encoding: .utf8)

        // A one-line pointer in today's note, so the daily page doesn't fill up with whole articles.
        let cleanTag = target.defaultTag.trimmingCharacters(in: CharacterSet(charactersIn: "# ").union(.whitespacesAndNewlines))
        let tagSuffix = cleanTag.isEmpty ? "" : " #\(cleanTag)"
        let link: String
        if isObsidian {
            link = "[[\(finalName)]]"
        } else {
            // Clippings/ sits beside the daily note, so the link is relative to it.
            let relPath = "Clippings/\(finalName).md".addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "Clippings/\(finalName).md"
            link = "[\(finalName)](\(relPath))"
        }
        let dailyURL = try resolveSafeNoteFileURL(baseDirectoryPath: vaultDir, relativeTemplate: target.relativeNotePathTemplate, date: date)
        try FileManager.default.createDirectory(at: dailyURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try appendMarkdownBlock(L("- Saved \(link)\(tagSuffix)", "- 收藏 \(link)\(tagSuffix)"), to: dailyURL, asOutlinerBullet: false)

        return L("Saved to \(target.displayName) (\(clipDir)/\(finalName).md)", "已收藏到 \(target.displayName)（\(clipDir)/\(finalName).md）")
    }

    private static func saveWebClipViaObsidianURI(markdown: String, name: String, target: NoteTargetConfig) throws -> String {
        var comps = URLComponents()
        comps.scheme = "obsidian"
        comps.host = "new"
        var items = [
            URLQueryItem(name: "file", value: "Clippings/\(name)"),
            URLQueryItem(name: "content", value: markdown)
        ]
        let vault = target.obsidianVaultName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !vault.isEmpty { items.insert(URLQueryItem(name: "vault", value: vault), at: 0) }
        comps.queryItems = items
        // ponytail: very long articles exceed what a URL should carry; vault-folder mode has no limit.
        guard let url = comps.url, url.absoluteString.utf8.count < 400_000 else {
            throw NoteIntegrationError.missingLocalDirectory(L(
                "Obsidian (article is too long for URI mode; choose a Vault folder instead)",
                "Obsidian（文章过长，URI 模式无法承载，请选择知识库文件夹）"
            ))
        }
        guard NSWorkspace.shared.urlForApplication(toOpen: url) != nil else {
            throw NoteIntegrationError.externalAppNotInstalled("Obsidian")
        }
        NSWorkspace.shared.open(url)
        return L("Saved clip \"\(name)\" in Obsidian", "已在 Obsidian 新建收藏「\(name)」")
    }

    /// Frontmatter + body, in the shape Obsidian Web Clipper writes.
    static func webClipMarkdownDocument(_ article: WebClipArticle, tag: String, date: Date) -> String {
        func yaml(_ s: String) -> String {
            "\"" + s.replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
                .replacingOccurrences(of: "\n", with: " ") + "\""
        }
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd"
        let cleanTag = tag.trimmingCharacters(in: CharacterSet(charactersIn: "# ").union(.whitespacesAndNewlines))
        var lines = ["---", "title: \(yaml(article.title))", "source: \(yaml(article.url))"]
        if !article.byline.isEmpty { lines.append("author: \(yaml(article.byline))") }
        if !article.published.isEmpty { lines.append("published: \(yaml(article.published))") }
        lines.append("created: \(df.string(from: date))")
        if !article.excerpt.isEmpty { lines.append("description: \(yaml(article.excerpt))") }
        if !cleanTag.isEmpty { lines += ["tags:", "  - \(yaml(cleanTag))"] }
        lines.append("---")

        var body = article.markdown
        if !article.leadImage.isEmpty, !body.contains(article.leadImage) {
            body = "![](\(article.leadImage))\n\n" + body
        }
        return lines.joined(separator: "\n") + "\n\n" + body + "\n"
    }

    /// A file name Obsidian, Finder and iCloud all accept.
    static func webClipFileName(_ title: String, date: Date) -> String {
        let banned = CharacterSet(charactersIn: "/\\:*?\"<>|#^[]{}").union(.newlines).union(.controlCharacters)
        var name = title.components(separatedBy: banned).joined(separator: " ")
            .split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
        while name.hasPrefix(".") { name.removeFirst() }
        name = String(name.prefix(80)).trimmingCharacters(in: .whitespaces)
        if name.isEmpty {
            let df = DateFormatter()
            df.locale = Locale(identifier: "en_US_POSIX")
            df.dateFormat = "yyyy-MM-dd HHmmss"
            name = L("Web Clip \(df.string(from: date))", "网页收藏 \(df.string(from: date))")
        }
        return name
    }

    // MARK: Apple Notes

    private static func saveWebClipToAppleNotes(_ article: WebClipArticle, to target: NoteTargetConfig) async throws -> String {
        var html = article.contentHTML
        // Notes doesn't load remote images: inline what we can, turn the rest into links.
        let inlined = await inlineImages(Array(article.images.prefix(20)))
        if let regex = try? NSRegularExpression(pattern: #"<img src="([^"]*)"[^>]*>"#) {
            let ns = html as NSString
            var out = ""
            var cursor = 0
            for match in regex.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
                out += ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
                let escapedSrc = ns.substring(with: match.range(at: 1))
                let src = escapedSrc.replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&lt;", with: "<")
                    .replacingOccurrences(of: "&gt;", with: ">").replacingOccurrences(of: "&amp;", with: "&")
                if let dataURI = inlined[src] {
                    out += "<img src=\"\(dataURI)\" style=\"max-width: 100%;\">"
                } else {
                    out += "<p><a href=\"\(escapedSrc)\">\(L("[Image]", "[图片]"))</a></p>"
                }
                cursor = match.range.location + match.range.length
            }
            out += ns.substring(from: cursor)
            html = out
        }

        var metaParts = ["<a href=\"\(escapeHTML(article.url))\">\(escapeHTML(article.siteName.isEmpty ? article.url : article.siteName))</a>"]
        if !article.byline.isEmpty { metaParts.append(escapeHTML(article.byline)) }
        if !article.published.isEmpty { metaParts.append(escapeHTML(String(article.published.prefix(10)))) }
        let title = article.title.isEmpty ? article.url : article.title
        let body = "<h1>\(escapeHTML(title))</h1>"
            + "<p style=\"color: #888888; font-size: 12px;\">\(metaParts.joined(separator: " · "))</p>"
            + (article.excerpt.isEmpty ? "" : "<blockquote>\(escapeHTML(article.excerpt))</blockquote>")
            + html

        try await runAppleNotesJXA(AppleNotesJXAPayload(
            mode: AppleNotesCaptureMode.createNewNote.rawValue,
            folderName: target.appleNotesFolderName.trimmingCharacters(in: .whitespacesAndNewlines),
            digestTitle: "",
            entryTitle: title,
            htmlEntry: body
        ))
        return L("Saved to Apple Notes \"\(String(title.prefix(30)))\"", "已收藏到 Apple 备忘录「\(String(title.prefix(30)))」")
    }

    private static func inlineImages(_ urls: [String]) async -> [String: String] {
        await withTaskGroup(of: (String, String?).self) { group in
            for raw in urls {
                group.addTask {
                    guard let url = URL(string: raw), ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return (raw, nil) }
                    var req = URLRequest(url: url, timeoutInterval: 10)
                    req.setValue("image/avif,image/webp,image/png,image/jpeg,*/*", forHTTPHeaderField: "Accept")
                    guard let (data, resp) = try? await URLSession.shared.data(for: req),
                          (resp as? HTTPURLResponse)?.statusCode ?? 0 < 400,
                          data.count < 12_000_000 else { return (raw, nil) }
                    return (raw, compactDataURI(from: data, maxSide: 1400))
                }
            }
            var map: [String: String] = [:]
            for await (raw, uri) in group { if let uri { map[raw] = uri } }
            return map
        }
    }

    /// JPEG data URI, longest side capped so a long article doesn't make a 50 MB note.
    static func compactDataURI(from data: Data, maxSide: CGFloat) -> String? {
        guard let src = NSBitmapImageRep(data: data) ?? NSImage(data: data).flatMap({ $0.tiffRepresentation }).flatMap(NSBitmapImageRep.init(data:)) else {
            return nil
        }
        let w = CGFloat(src.pixelsWide), h = CGFloat(src.pixelsHigh)
        guard w > 0, h > 0 else { return nil }
        let scale = min(1, maxSide / max(w, h))
        let size = NSSize(width: (w * scale).rounded(), height: (h * scale).rounded())
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.white.setFill()
        NSRect(origin: .zero, size: size).fill()
        src.draw(in: NSRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()
        guard let jpeg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.82]) else { return nil }
        return "data:image/jpeg;base64,\(jpeg.base64EncodedString())"
    }
}
