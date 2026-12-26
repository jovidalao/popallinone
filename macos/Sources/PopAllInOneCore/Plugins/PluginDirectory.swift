import AppKit
import Foundation

/// One-click install from https://popallin.one/plugins: `popallinone://plugin?id=<id>`.
/// Any web page can open that link, so it carries an ID and never a URL or source: the file always comes from the
/// official host, must carry the official signature, and still goes through the review window.
public enum PluginDirectory {
    public static let pageURL = URL(string: "https://popallin.one/plugins")!
    public static var guideURL: URL { URL(string: L("https://popallin.one/plugins/guide", "https://popallin.one/zh/plugins/guide"))! }

    /// The submit page with `source` filled in. It travels in the fragment, which a browser does not send to the server.
    static func submitURL(source: String) -> URL {
        let packed = Data(source.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        return URL(string: L("https://popallin.one/plugins/submit", "https://popallin.one/zh/plugins/submit") + "#source=" + packed)!
    }

    public enum InstallError: LocalizedError, Equatable {
        case invalidID
        case notFound
        case unavailable
        case notReviewed

        public var errorDescription: String? {
            switch self {
            case .invalidID: return L("This plugin link is not valid", "插件链接无效")
            case .notFound: return L("This plugin is no longer in the directory", "插件商店中已没有该插件")
            case .unavailable: return L("Couldn't reach the plugin directory. Check your connection and try again.", "无法连接插件商店，请检查网络后重试")
            case .notReviewed: return L("The downloaded file has no valid official signature, so it was not opened", "下载的文件没有有效的官方签名，已停止安装")
            }
        }
    }

    static func downloadURL(id: String) -> URL? {
        guard id.range(of: #"^[a-z0-9][a-z0-9-]{2,39}$"#, options: .regularExpression) != nil else { return nil }
        return pageURL.appendingPathComponent("\(id).\(PluginPackageIO.fileExtension)")
    }

    static func validate(_ data: Data, status: Int, id: String) throws -> PluginDefinition {
        if status == 404 || status == 410 { throw InstallError.notFound }
        guard status == 200 else { throw InstallError.unavailable }
        let plugin = try PluginPackageIO.parse(data)
        guard plugin.isOfficiallyReviewed, plugin.id == id else { throw InstallError.notReviewed }
        return plugin
    }

    @MainActor
    public static func install(id: String) {
        Task { @MainActor in
            do {
                guard let url = downloadURL(id: id) else { throw InstallError.invalidID }
                let plugin = try await download(url, id: id)
                PluginReviewWindowController.shared.presentReview(for: plugin, source: .directory)
            } catch {
                ToastHUDController.shared.show(
                    message: error.localizedDescription,
                    symbol: "exclamationmark.triangle.fill",
                    tint: .orange,
                    duration: 4.0
                )
            }
        }
    }

    private static func download(_ url: URL, id: String) async throws -> PluginDefinition {
        let (data, status) = try await fetch(url)
        return try validate(data, status: status, id: id)
    }

    fileprivate static func fetch(_ url: URL) async throws -> (Data, Int) {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 20
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        do {
            let (data, response) = try await session.data(from: url)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        } catch {
            throw InstallError.unavailable
        }
    }
}

/// Tells that an installed plugin has a newer version in the directory, or was taken down there. It asks for the whole
/// public list and compares here, so the site never learns what is installed. Nothing is updated by itself: the button
/// goes through the same download and full-source review as a first install.
@MainActor
public final class PluginUpdates: ObservableObject {
    public static let shared = PluginUpdates()

    struct Listing: Decodable, Sendable {
        struct Entry: Decodable, Sendable { let id: String; let version: String?; let reason: String? }
        let plugins: [Entry]
        let removed: [Entry]
    }

    enum Notice: Equatable {
        case update(String)
        case removed(String)
    }

    @Published var listing: Listing?
    private var checkedAt = Date.distantPast

    public func check(ifOlderThan age: TimeInterval) {
        guard Date().timeIntervalSince(checkedAt) > age, PluginStore.shared.plugins.contains(where: \.isOfficiallyReviewed) else { return }
        checkedAt = Date()
        Task {
            // Offline is no news: the page just shows no notice.
            guard let (data, status) = try? await PluginDirectory.fetch(PluginDirectory.pageURL.appendingPathExtension("json")), status == 200,
                  let new = try? JSONDecoder().decode(Listing.self, from: data) else { return }
            listing = new
        }
    }

    /// Only for plugins as they came from the directory: an edited copy has lost its signature and is the user's own.
    func notice(for plugin: PluginDefinition) -> Notice? {
        guard let listing, plugin.isOfficiallyReviewed else { return nil }
        return Self.notice(id: plugin.id, version: plugin.version, in: listing)
    }

    static func notice(id: String, version: String?, in listing: Listing) -> Notice? {
        if let latest = listing.plugins.first(where: { $0.id == id })?.version {
            return (version ?? "0").compare(latest, options: .numeric) == .orderedAscending ? .update(latest) : nil
        }
        return listing.removed.first { $0.id == id }.map { .removed($0.reason ?? "") }
    }

    var pendingCount: Int { listing == nil ? 0 : PluginStore.shared.plugins.filter { notice(for: $0) != nil }.count }
}
