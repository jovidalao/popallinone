import AppKit
import Foundation

/// One-click install from https://popallin.one/plugins: `popallinone://plugin?id=<id>`.
/// Any web page can open that link, so it carries an ID and never a URL or source: the file always comes from the
/// official host, must carry the official signature, and still goes through the review window.
public enum PluginDirectory {
    public static let pageURL = URL(string: "https://popallin.one/plugins")!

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
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 20
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(from: url)
        } catch {
            throw InstallError.unavailable
        }
        return try validate(data, status: (response as? HTTPURLResponse)?.statusCode ?? 0, id: id)
    }
}
