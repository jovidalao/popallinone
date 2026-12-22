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

    public var badgeTitle: String {
        switch self {
        case .workshop: return L("Plugins", "插件")
        case .selectionSnippet: return L("Text Selection", "划选内容")
        case .backupImport: return L("Backup Import", "配置备份")
        case .iCloudSync: return L("iCloud Sync", "iCloud 同步")
        case .file(_, let isDownloaded): return isDownloaded ? L("Downloaded File", "下载的文件") : L("Local File", "本地文件")
        case .externalAgent(let name): return L("AI Agent (\(name))", "AI 助手（\(name)）")
        }
    }
}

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

public struct PluginStarterTemplate: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String
    public let iconKey: String
    public let badge: String
    public let source: String
}

public enum PluginPackageIO {
    public static let fileExtension = "paio"
    public static let utiIdentifier = "com.popallinone.plugin"
    /// Small enough for a person to read before installing.
    public static let maxFileBytes = 64 * 1024

    /// Set once the plugin library website is live; the Workshop then shows 「浏览插件库」.
    public static let officialCatalogURL: URL? = nil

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

    public static func parse(_ data: Data) throws -> PluginDefinition {
        guard data.count <= maxFileBytes else { throw PluginPackageError.fileTooLarge }
        guard var text = String(data: data, encoding: .utf8) else { throw PluginPackageError.unreadable }
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        let plugin = try PluginParser.parse(text)
        guard plugin.signatureStatus != .invalid else { throw PluginPackageError.badSignature }
        return plugin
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

    public static func currentAppShortVersion() -> String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "1.2.0"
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

    public static func compatibilityWarning(
        for plugin: PluginDefinition,
        currentVersion: String? = nil
    ) -> String? {
        guard let required = plugin.minAppVersion?.trimmingCharacters(in: .whitespacesAndNewlines),
              !required.isEmpty else {
            return nil
        }
        let current = currentVersion ?? currentAppShortVersion()
        if compareSemVer(current, required) == .orderedAscending {
            return L(
                "This plugin requires PopAllInOne \(required) or later (you have \(current)) and may not work properly.",
                "该插件需要 PopAllInOne \(required) 或更新版本（当前为 \(current)），可能无法正常运行。"
            )
        }
        return nil
    }

    // MARK: - Curated Quick-Start Templates

    public static var starterTemplates: [PluginStarterTemplate] {
        [
            PluginStarterTemplate(
                id: "template.url_search",
                title: L("Search a Website", "用网站搜索"),
                subtitle: L("Send the selected word to GitHub, a dictionary, or any URL", "将选中的词交给 GitHub、词典或任意网站"),
                iconKey: "search",
                badge: L("URL", "网页"),
                source: L(
                    """
                    paio 1
                    name: GitHub Search
                    description: Search selected keywords or code snippets on GitHub
                    version: 1.0.0
                    icon: kubai:search
                    when: text

                    --- open
                    https://github.com/search?q={text}
                    """,
                    """
                    paio 1
                    name: GitHub 搜索
                    description: 在 GitHub 上搜索选中的关键词或代码片段
                    version: 1.0.0
                    icon: kubai:search
                    when: text

                    --- open
                    https://github.com/search?q={text}
                    """
                )
            ),
            PluginStarterTemplate(
                id: "template.ai_prompt",
                title: L("Reusable AI Prompt", "固定 AI 指令"),
                subtitle: L("One-click summary, rewrite, or extraction without retyping", "一键总结、改写或提取，无需每次输入提示词"),
                iconKey: "sparkles",
                badge: "AI",
                source: L(
                    """
                    paio 1
                    name: Key Takeaways
                    description: Distill selected passages or screenshots into 3–5 bullet points
                    version: 1.0.0
                    icon: kubai:sparkles
                    when: text, image

                    --- ai
                    List the key conclusions and action items from the content below in up to 5 concise bullets:

                    {text}
                    """,
                    """
                    paio 1
                    name: 提炼要点
                    description: 将选中的段落或截图整理为 3 到 5 条要点
                    version: 1.0.0
                    icon: kubai:sparkles
                    when: text, image

                    --- ai
                    请分条列出以下内容的关键结论与待办事项（不超过 5 条）：

                    {text}
                    """
                )
            ),
            PluginStarterTemplate(
                id: "template.regex_smart",
                title: L("Match Specific Patterns", "匹配特定格式才出现"),
                subtitle: L("Show the button only when selecting an npm package, ticket ID, etc.", "选中 npm 包名或工单号等格式时才显示按钮"),
                iconKey: "regex",
                badge: L("URL", "网页"),
                source: L(
                    """
                    paio 1
                    name: Open on npm
                    description: Open the npmjs package page when an npm package name is selected
                    version: 1.0.0
                    icon: kubai:package
                    when: text
                    match: ^(@[a-z0-9-~][a-z0-9-._~]*/)?[a-z0-9-~][a-z0-9-._~]*$

                    --- open
                    https://www.npmjs.com/package/{text}
                    """,
                    """
                    paio 1
                    name: 查看 npm 包
                    description: 选中包名时快速打开 npmjs 页面
                    version: 1.0.0
                    icon: kubai:package
                    when: text
                    match: ^(@[a-z0-9-~][a-z0-9-._~]*/)?[a-z0-9-~][a-z0-9-._~]*$

                    --- open
                    https://www.npmjs.com/package/{text}
                    """
                )
            ),
            PluginStarterTemplate(
                id: "template.python_script",
                title: L("Transform Text with Script", "用脚本处理文字"),
                subtitle: L("Run Python or Shell in a sandbox and replace the selection", "在沙盒中运行 Python 或 Shell，并直接替换原文"),
                iconKey: "terminal",
                badge: L("Script", "脚本"),
                source: L(
                    """
                    paio 1
                    name: Slugify Title
                    description: Convert selected English headings into URL-friendly kebab-case slugs
                    version: 1.0.0
                    icon: kubai:code
                    when: text
                    output: replace

                    --- python
                    import os, re
                    text = os.environ.get("POP_TEXT", "").strip().lower()
                    slug = re.sub(r"[^a-z0-9]+", "-", text).strip("-")
                    print(slug or text)
                    """,
                    """
                    paio 1
                    name: 生成短横线标识
                    description: 将选中的英文标题转为 URL 友好的 kebab-case 标识
                    version: 1.0.0
                    icon: kubai:code
                    when: text
                    output: replace

                    --- python
                    import os, re
                    text = os.environ.get("POP_TEXT", "").strip().lower()
                    slug = re.sub(r"[^a-z0-9]+", "-", text).strip("-")
                    print(slug or text)
                    """
                )
            )
        ]
    }
}
