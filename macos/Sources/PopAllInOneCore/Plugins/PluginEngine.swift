@_exported import PopAllInOnePluginKit
import Foundation
import AppKit
import KubaiIcons

// MARK: - App-side Matching

extension PluginContentType {
    public func isRecognized(in analysis: SmartContentAnalysis) -> Bool {
        switch self {
        case .url: return analysis.url != nil
        case .email: return analysis.email != nil
        case .phone: return analysis.phoneNumber != nil
        case .path: return analysis.existingLocalFileURL != nil
        case .color: return analysis.color != nil
        case .time: return analysis.timestampDate != nil
        case .math: return analysis.mathFormattedResult != nil
        case .json: return analysis.prettyJSON != nil
        case .jwt: return analysis.decodedJWTMarkdown != nil
        case .base64: return analysis.decodedBase64 != nil
        case .urlencoded: return analysis.decodedURLText != nil
        case .cron: return analysis.cronDescription != nil
        case .command: return analysis.cleanShellCommand != nil
        case .code: return analysis.isCodeOrError
        case .word: return analysis.singleLookupWord != nil
        }
    }
}

extension PluginDefinition {
    /// Only the start of the selection is tested: this runs on every selection (hot path, DEVELOPMENT.md 3.6).
    /// `text` and `analysis` are nil for images, which `match` and content types say nothing about.
    /// It follows the user's detection switches, so a kind turned off in Settings never matches.
    public func matches(_ text: String?, analysis: SmartContentAnalysis? = nil) -> Bool {
        if let analysis, !contentTypes.isEmpty, !contentTypes.contains(where: { $0.isRecognized(in: analysis) }) { return false }
        guard let matchRegex, let text else { return true }
        guard let regex = try? NSRegularExpression(pattern: matchRegex) else { return false }
        // A pattern like `(a+)+$` can backtrack for minutes and freeze every selection, so matching gets a time budget.
        let sample = String(text.prefix(2000))
        let deadline = Date().addingTimeInterval(0.03)
        var isMatch = false
        regex.enumerateMatches(in: sample, options: [.reportProgress], range: NSRange(sample.startIndex..., in: sample)) { result, _, stop in
            if result != nil { isMatch = true }
            if isMatch || Date() > deadline { stop.pointee = true }
        }
        return isMatch
    }

    /// `apps:`: whether the button belongs in this app.
    public func belongs(inApp bundleID: String?) -> Bool {
        apps.isEmpty || apps.contains { $0.caseInsensitiveCompare(bundleID ?? "") == .orderedSame }
    }

    public var actionIcon: ActionIcon { iconSVG.map(ActionIcon.svg) ?? ActionIcon.parse(iconRaw) }

    /// An AI often guesses the name of an icon.
    var iconProblem: String? {
        switch actionIcon {
        case .kubai(let name) where KubaiLineName(rawValue: name) == nil,
             .sfSymbol(let name) where NSImage(systemSymbolName: name, accessibilityDescription: nil) == nil:
            return L("There is no icon named `\(name)`; use one from the guide or draw one in `--- icon`", "没有名为 \(name) 的图标，请使用指南中列出的图标，或在 --- icon 中自己画一个")
        default: return nil
        }
    }

    /// The user made `old` their default AI. That choice holds for this version only if it runs the same program with the same access.
    func canReplaceDefaultAI(_ old: PluginDefinition) -> Bool {
        func program(_ plugin: PluginDefinition) -> String? { plugin.command.flatMap { try? PluginCommand.split($0).first } }
        return providesAI && program(self) == program(old) && Set(declaredPermissions) == Set(old.declaredPermissions)
    }

    public func toActionDescriptor() -> ActionDescriptor {
        ActionDescriptor(
            id: actionID,
            title: name,
            icon: actionIcon,
            category: isScriptPlugin ? .scriptPlugin : .declarativePlugin,
            supportedKinds: Set(supportedKinds),
            requiresEditable: requiresEditable
        )
    }
}

// MARK: - Plugin Store

@MainActor
public final class PluginStore: ObservableObject {
    public static let shared = PluginStore()

    @Published public private(set) var plugins: [PluginDefinition] = []
    /// Files in the plugins folder that were not loaded, and why. `plugin` is set if only the user's approval is missing.
    @Published public private(set) var unreadableFiles: [(name: String, reason: String, plugin: PluginDefinition?)] = []

    /// Fired after a user approves & saves a plugin (used by iCloud sync to push changes).
    public var onPluginSaved: ((PluginDefinition) -> Void)?
    /// Fired after a user deletes a plugin (used by iCloud sync to record a deletion tombstone).
    public var onPluginDeleted: ((String) -> Void)?

    private let directoryURL: URL
    /// What the user entered for `option.<key>`, by plugin ID. Secrets are in the Keychain. Stays on this Mac, like the plugins' data.
    private var savedOptions: [String: [String: String]] = [:]
    private var optionsURL: URL { directoryURL.appendingPathComponent("options.json") }
    /// The hash of each source the user approved, by plugin ID. Every other file waits for a review: an AI agent can write to the folder too.
    /// ponytail: a plain file, like settings.json, which could start a program as well. It stops mistakes, not malware made for this app.
    private var approved: [String: String] = [:]
    private var approvedURL: URL { directoryURL.appendingPathComponent("approved.json") }

    public init(directoryURL: URL? = nil) {
        self.directoryURL = directoryURL ?? AppSettings.shared.pluginsDirectoryURL
        savedOptions = (try? JSONDecoder().decode([String: [String: String]].self, from: Data(contentsOf: optionsURL))) ?? [:]
        try? FileManager.default.createDirectory(at: self.directoryURL, withIntermediateDirectories: true)
        // From a test that was open when the app quit.
        for name in (try? FileManager.default.contentsOfDirectory(atPath: dataURL(for: "").path)) ?? [] where name.hasPrefix(Self.draftPrefix) {
            try? FileManager.default.removeItem(at: dataURL(for: name))
        }
        let list = try? Data(contentsOf: approvedURL)
        approved = list.flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
        reload()
        guard list == nil else { return }
        // The first start with this list: what is there was installed with an earlier version.
        for plugin in unreadableFiles.compactMap(\.plugin) { approved[plugin.id] = ConfigICloudSyncEngine.pluginSourceHash(plugin.rawSource) }
        try? saveApproved()
        reload()
    }

    private func saveApproved() throws { try JSONEncoder().encode(approved).write(to: approvedURL, options: .atomic) }

    public func reload() {
        let urls = (try? FileManager.default.contentsOfDirectory(at: directoryURL, includingPropertiesForKeys: nil)) ?? []
        var loaded: [PluginDefinition] = [], unreadable: [(name: String, reason: String, plugin: PluginDefinition?)] = []
        for url in urls.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) where url.pathExtension == "paio" {
            do {
                // Checked like a new install, because another program can change the file.
                let plugin = try PluginPackageIO.parse(Data(contentsOf: url))
                guard url.lastPathComponent == "\(plugin.id).paio" else { // a second file with this ID could never be deleted
                    throw AgentSocketError(L("The file must be named \(plugin.id).paio", "文件名应为 \(plugin.id).paio"))
                }
                if approved[plugin.id] == ConfigICloudSyncEngine.pluginSourceHash(plugin.rawSource) {
                    loaded.append(plugin)
                } else {
                    unreadable.append((url.lastPathComponent, L("Added or changed outside PopAllInOne. Review it before you use it.", "由其他程序添加或修改，审核后才能使用"), plugin))
                }
            } catch {
                unreadable.append((url.lastPathComponent, error.localizedDescription, nil))
            }
        }
        plugins = loaded
        unreadableFiles = unreadable
    }

    /// Refuses to overwrite a plugin with the same ID unless the user confirmed replacing it in the review dialog.
    /// `keepsUserData`: what the user entered for the installed version, and what that stored, is meant for the new one too.
    public func saveApprovedPlugin(_ plugin: PluginDefinition, replacingExisting: Bool = false, keepsUserData: Bool = false) throws {
        // Last gate for every install path (file, selection, backup, iCloud).
        guard plugin.signatureStatus != .invalid else { throw PluginPackageError.badSignature }
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        let fileURL = directoryURL.appendingPathComponent("\(plugin.id).paio"), old = self.plugin(id: plugin.id)
        if !replacingExisting && old != nil {
            throw NSError(domain: "PopAllInOne.Plugin", code: 409, userInfo: [
                NSLocalizedDescriptionKey: L(
                    "A plugin with ID \"\(plugin.id)\" is already installed. Change `id` or `name` before installing.",
                    "已存在相同 ID 的插件（\(plugin.id)），未覆盖。请修改插件的 id 或 name 后再安装。"
                )
            ])
        }
        if let old, old.rawSource != plugin.rawSource {
            if keepsUserData {
                deleteSecrets(of: old, except: Set(plugin.options.filter { $0.kind == .secret }.map(\.key)))
            } else {
                forget(old) // another author can use the same ID
            }
        } else if old == nil, !keepsUserData {
            forget(plugin) // left by a file that was not loaded, or was deleted outside the app
        }
        approved[plugin.id] = ConfigICloudSyncEngine.pluginSourceHash(plugin.rawSource)
        try saveApproved()
        try plugin.rawSource.write(to: fileURL, atomically: true, encoding: .utf8)
        reload()
        onPluginSaved?(plugin)
    }

    // MARK: Options

    static func secretID(_ pluginID: String, _ key: String) -> String { "plugin.\(pluginID).\(key)" }

    private func deleteSecrets(of plugin: PluginDefinition, except kept: Set<String> = []) {
        for option in plugin.options where option.kind == .secret && !kept.contains(option.key) {
            try? KeychainStore.deleteAPIKey(for: Self.secretID(plugin.id, option.key), notifySync: false)
        }
    }

    /// The current value of every option: what the user entered, else the default.
    public func inputs(for plugin: PluginDefinition, answer: String? = nil) -> PluginInputs {
        var values: [String: String] = [:]
        for option in plugin.options {
            if option.kind == .secret {
                values[option.key] = KeychainStore.readAPIKey(for: Self.secretID(plugin.id, option.key)) ?? ""
            } else {
                let saved = savedOptions[plugin.id]?[option.key] ?? ""
                // A choice that an update removed falls back to the default.
                let isValid = !saved.isEmpty && (option.kind != .choice || option.choices.contains { $0.value == saved })
                values[option.key] = isValid ? saved : option.defaultValue
            }
        }
        return PluginInputs(options: values, answer: answer)
    }

    /// The first required option without a value.
    func missingOption(of plugin: PluginDefinition) -> PluginInput? {
        let values = inputs(for: plugin).options
        return plugin.options.first { $0.isRequired && (values[$0.key] ?? "").isEmpty }
    }

    public func saveOptions(_ values: [String: String], for plugin: PluginDefinition) throws {
        var plain: [String: String] = [:]
        for option in plugin.options {
            let value = (values[option.key] ?? "").components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(in: .whitespaces)
            if option.kind == .secret {
                let id = Self.secretID(plugin.id, option.key)
                if value.isEmpty {
                    try KeychainStore.deleteAPIKey(for: id, notifySync: false)
                } else {
                    try KeychainStore.saveAPIKey(value, for: id, notifySync: false)
                }
            } else if value != option.defaultValue {
                plain[option.key] = value // a default is not stored, so an update can improve it
            }
        }
        var all = savedOptions
        all[plugin.id] = plain.isEmpty ? nil : plain
        try writeOptions(all)
    }

    /// Options, secrets or `$POP_DATA` of an installed plugin.
    func hasUserData(_ plugin: PluginDefinition) -> Bool {
        savedOptions[plugin.id] != nil || plugin.options.contains { $0.kind == .secret && KeychainStore.readAPIKey(for: Self.secretID(plugin.id, $0.key))?.isEmpty == false }
            || (try? FileManager.default.contentsOfDirectory(atPath: dataURL(for: plugin.id).path))?.isEmpty == false
    }

    /// Starts the name under which a version that nobody approved yet is tested. No plugin can have it.
    static let draftPrefix = "_draft-"

    private func dataURL(for id: String) -> URL { directoryURL.appendingPathComponent("Data/\(id)", isDirectory: true) }

    /// Deletes everything kept for a plugin besides its file: options, secrets and `$POP_DATA`.
    func forget(_ plugin: PluginDefinition) {
        deleteSecrets(of: plugin)
        try? FileManager.default.removeItem(at: dataURL(for: plugin.id))
        guard savedOptions[plugin.id] != nil else { return }
        var all = savedOptions
        all[plugin.id] = nil
        try? writeOptions(all)
    }

    private func writeOptions(_ all: [String: [String: String]]) throws {
        try JSONEncoder().encode(all).write(to: optionsURL, options: .atomic)
        savedOptions = all
    }

    func fileURL(named name: String) -> URL { directoryURL.appendingPathComponent(name) }

    public func fileURL(for id: String) -> URL {
        directoryURL.appendingPathComponent("\(id).paio")
    }

    public func plugin(id: String) -> PluginDefinition? {
        plugins.first(where: { $0.id == id })
    }

    public func deletePlugin(id: String, notifySync: Bool = true) {
        let fileURL = fileURL(for: id)
        if let plugin = plugin(id: id) { forget(plugin) }
        try? FileManager.default.removeItem(at: fileURL)
        approved[id] = nil
        try? saveApproved()
        reload()
        if notifySync {
            onPluginDeleted?(id)
        }
    }
}

// MARK: - Developer Guide (one document for the website, the AI instructions and connected agents)

public enum PluginDeveloperGuide {
    public static let englishMarkdown: String = {
        guard let url = Bundle.module.url(forResource: "PluginGuide", withExtension: "md"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return "" }
        return text
    }()

    public static let chineseMarkdown: String = {
        guard let url = Bundle.module.url(forResource: "PluginGuide.zh-Hans", withExtension: "md"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return "" }
        return text
    }()

    /// The guide as an AI gets it: in English whatever the app's language is, and made for the user's language.
    public static var forAI: String { englishMarkdown + "\n\n" + languageNote }

    private static var languageNote: String {
        let language = PopLocalization.isChinese ? "Simplified Chinese" : "English"
        return "Write everything the user will see (the plugin's `name`, `description`, labels, choices and messages) in \(language), and have a plugin's own prompts answer in that language, unless asked for another one. Talk to the user in the language they write in."
    }

    /// Everything an AI needs to write a plugin, or to change `source`. Ends where the user goes on typing.
    public static func instructionsForAI(changing source: String? = nil, result: String = "") -> String {
        let result = result.trimmingCharacters(in: .whitespacesAndNewlines)
        var parts = ["\(source == nil ? "Write a plugin" : "Change a plugin") for the macOS utility PopAllInOne, following the guide below. What I want is at the very end.", forAI]
        if let source {
            parts.append("The plugin now:\n\n````\n\(source)\n````")
            if !result.isEmpty { parts.append("Results of the checks and the last test:\n\n````\n\(result)\n````") }
        }
        parts.append(source == nil ? "The plugin I want: " : "What should change: ")
        return parts.joined(separator: "\n\n---\n\n")
    }
}
