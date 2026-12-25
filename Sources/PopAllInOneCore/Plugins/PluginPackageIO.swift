import Foundation
import UniformTypeIdentifiers
import Darwin

// MARK: - `.paio` Files (one UTF-8 text file = one plugin; format in PluginGuide.md)

/// Where a plugin installation request came from; shown in the mandatory review dialog.
public enum PluginInstallSource: Equatable, Sendable {
    case workshop
    case selectionSnippet
    case backupImport
    case iCloudSync
    case file(name: String, isDownloaded: Bool)
    case externalAgent(name: String)
    case directory

    public var badgeTitle: String {
        switch self {
        case .workshop: return L("Plugins", "插件")
        case .selectionSnippet: return L("Text Selection", "划选内容")
        case .backupImport: return L("Backup Import", "配置备份")
        case .iCloudSync: return L("iCloud Sync", "iCloud 同步")
        case .file(_, let isDownloaded): return isDownloaded ? L("Downloaded File", "下载的文件") : L("Local File", "本地文件")
        case .externalAgent(let name): return L("AI Agent (\(name))", "AI 助手（\(name)）")
        case .directory: return L("Plugin Directory", "插件商店")
        }
    }
}

extension PluginPackageIO {
    public static let fileExtension = "paio"
    public static let utiIdentifier = "com.popallinone.plugin"
    /// Resolves by filename extension so NSOpenPanel / NSSavePanel always recognize `.paio`
    /// even before Launch Services refreshes the app bundle's exported UTI table.
    public static var packageUTType: UTType {
        UTType(filenameExtension: fileExtension, conformingTo: .data)
            ?? UTType(exportedAs: utiIdentifier, conformingTo: .data)
    }

    public static func load(from fileURL: URL) throws -> (plugin: PluginDefinition, source: PluginInstallSource) {
        let accessed = fileURL.startAccessingSecurityScopedResource()
        defer { if accessed { fileURL.stopAccessingSecurityScopedResource() } }

        let values = try fileURL.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard values.isRegularFile == true else { throw PluginPackageError.unreadable }
        if let size = values.fileSize, size > maxFileBytes { throw PluginPackageError.fileTooLarge }
        return (
            try parse(try Data(contentsOf: fileURL)),
            .file(name: fileURL.lastPathComponent, isDownloaded: hasQuarantineAttribute(at: fileURL))
        )
    }

    public static func fileData(for plugin: PluginDefinition) -> Data {
        Data((plugin.rawSource.trimmingCharacters(in: .whitespacesAndNewlines) + "\n").utf8)
    }

    public static func suggestedFilename(for plugin: PluginDefinition) -> String {
        "\(plugin.id).\(fileExtension)"
    }

    private static func hasQuarantineAttribute(at fileURL: URL) -> Bool {
        fileURL.path.withCString { cPath in
            getxattr(cPath, "com.apple.quarantine", nil, 0, 0, 0) > 0
        }
    }
}
