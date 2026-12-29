import PopAllInOneAgentWire
import Foundation

public enum PluginPackageError: LocalizedError, Equatable {
    case fileTooLarge
    case unreadable
    case badSignature

    public var errorDescription: String? {
        switch self {
        case .fileTooLarge:
            return L(
                "File exceeds \(PluginPackageIO.maxFileBytes / 1024) KB and is not a valid plugin",
                "文件超过 \(PluginPackageIO.maxFileBytes / 1024) KB，不是有效的插件文件"
            )
        case .unreadable:
            return L("Not a valid UTF-8 `.paio` plugin file", "不是有效的 `.paio` 文本文件")
        case .badSignature:
            return L(
                "Invalid review signature: this file was modified after official review. Please re-download it from the official directory.",
                "官方审核签名校验未通过，文件在签名后已被修改。请从官方渠道重新下载。"
            )
        }
    }
}

/// Reading a `.paio` file: size limit, UTF-8, format and signature. Finder and UI integration lives in PopAllInOneCore.
public enum PluginPackageIO {
    /// Small enough for a person to read before installing.
    public static let maxFileBytes = 64 * 1024

    /// Of the app this runs in; nil on the directory server, and in tests, where the main bundle is Xcode's.
    public static var appVersion: String? {
        guard Bundle.main.bundleIdentifier == "com.popallinone.app" else { return nil }
        return Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    }

    public static func parse(_ data: Data) throws -> PluginDefinition {
        guard data.count <= maxFileBytes else { throw PluginPackageError.fileTooLarge }
        guard var text = String(data: data, encoding: .utf8) else { throw PluginPackageError.unreadable }
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        let plugin = try PluginParser.parse(text)
        guard plugin.signatureStatus != .invalid else { throw PluginPackageError.badSignature }
        return plugin
    }

    public static func compareSemVer(_ lhs: String, _ rhs: String) -> ComparisonResult {
        func parts(_ s: String) -> [Int] {
            let clean = s.trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
            return clean.split(separator: ".").map { segment in
                Int(segment.prefix(while: \.isNumber)) ?? 0
            }
        }
        let a = parts(lhs)
        let b = parts(rhs)
        let count = max(a.count, b.count)
        for i in 0..<count {
            let va = i < a.count ? a[i] : 0
            let vb = i < b.count ? b[i] : 0
            if va < vb { return .orderedAscending }
            if va > vb { return .orderedDescending }
        }
        return .orderedSame
    }
}
