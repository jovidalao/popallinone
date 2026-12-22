import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Which model fills the smart slot when local semantics found nothing deterministic.
public enum AIRecognitionEngine: String, Codable, CaseIterable, Identifiable, Sendable {
    case off
    /// Apple Intelligence on this Mac: the selection never leaves it.
    case onDevice = "on_device"
    /// The default AI route's API provider: the selection (secrets excluded) is sent to it.
    case defaultAPI = "default_api"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .off: return L("Off", "关闭")
        case .onDevice: return L("On-Device Apple Intelligence", "本机 Apple 智能")
        case .defaultAPI: return L("Default AI Route", "默认 AI 通道")
        }
    }
}

/// Reads what a selection means and picks the next action from the user's own action pool (built-ins, prompts,
/// plugins), so new plugins are understood by name without extra rules. It runs after the capsule is shown and only
/// moves the smart slot; any error, timeout or unknown answer means "no pick".
public enum AIActionRecognizer {
    public struct Candidate: Equatable, Sendable {
        public let id: String
        public let title: String
        public init(id: String, title: String) { self.id = id; self.title = title }
    }

    public struct Request: Equatable, Sendable {
        public var text: String
        public var context: String
        /// Titles the user picks most in this kind of app: the personal half of the decision.
        public var habits: [String]
        public var candidates: [Candidate]
    }

    static let maxTextLength = 1000

    public static func makeRequest(
        text: String,
        appCategory: SourceAppCategory,
        isEditable: Bool,
        semanticTags: [String],
        habits: [String],
        candidates: [Candidate]
    ) -> Request? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2, !candidates.isEmpty else { return nil }
        var context = "\(label(appCategory)) · \(isEditable ? L("Editable", "可编辑") : L("Read-only", "只读"))"
        if !semanticTags.isEmpty {
            let sep = PopLocalization.isChinese ? "、" : ", "
            context += " · " + semanticTags.joined(separator: sep)
        }
        return Request(text: String(trimmed.prefix(maxTextLength)), context: context, habits: habits, candidates: candidates)
    }

    static func instructions(_ r: Request) -> String {
        var lines = [
            "Pick the most useful next action for the user's selected text. Choose only from the candidate actions below, ordered best first, at most two.",
            "Judge by the text's meaning and purpose, the source app, and whether the selection is editable."
        ]
        if !r.habits.isEmpty {
            lines.append("Actions the user picks most often in this type of app: \(r.habits.joined(separator: ", ")). Prefer these when equally suitable.")
        }
        lines.append("Candidate actions (ID = Title):")
        lines += r.candidates.map { "\($0.id) = \($0.title)" }
        return lines.joined(separator: "\n")
    }

    static func prompt(_ r: Request) -> String {
        "Context: \(r.context)\nSelected text:\n\(r.text)"
    }

    /// Candidate ids in the order the answer names them; anything else in the answer is ignored.
    static func parseIDs(_ output: String, candidates: [Candidate]) -> [String] {
        let known = Set(candidates.map(\.id))
        let idChars = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._-"))
        var picked: [String] = []
        for token in output.components(separatedBy: idChars.inverted) where known.contains(token) && !picked.contains(token) {
            picked.append(token)
        }
        return Array(picked.prefix(2))
    }

    /// nil when the on-device model can run; otherwise why it can't, for the settings page.
    public static var onDeviceUnavailableReason: String? {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available: return nil
            case .unavailable(.deviceNotEligible): return L("This Mac does not support Apple Intelligence", "这台 Mac 不支持 Apple 智能")
            case .unavailable(.appleIntelligenceNotEnabled): return L("Enable Apple Intelligence in System Settings › Apple Intelligence & Siri", "请先在「系统设置 › Apple 智能与 Siri」中开启")
            case .unavailable(.modelNotReady): return L("On-device model is still downloading", "本机模型尚未下载完成")
            default: return L("On-device model is currently unavailable", "本机模型暂不可用")
            }
        }
        #endif
        return L("Requires macOS 26 or later", "需要 macOS 26 或更新版本")
    }

    public static func recognize(_ r: Request, engine: AIRecognitionEngine, provider: APIProviderConfig?, timeout: Double = 4) async -> [String] {
        await withTaskGroup(of: [String]?.self) { group in
            group.addTask {
                switch engine {
                case .off: return []
                case .onDevice: return await recognizeOnDevice(r)
                case .defaultAPI:
                    guard let provider else { return [] }
                    return await recognizeViaAPI(r, provider: provider)
                }
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first ?? []
        }
    }

    private static func recognizeOnDevice(_ r: Request) async -> [String] {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *), SystemLanguageModel.default.isAvailable {
            do {
                // The answer is constrained to the candidate ids, so the model cannot invent an action.
                let pick = DynamicGenerationSchema(name: "ActionID", anyOf: r.candidates.map(\.id))
                let root = DynamicGenerationSchema(name: "Recognition", properties: [
                    .init(name: "actions", description: "Best matching action IDs, ordered by relevance", schema: DynamicGenerationSchema(arrayOf: pick, minimumElements: 1, maximumElements: 2))
                ])
                let schema = try GenerationSchema(root: root, dependencies: [])
                let session = LanguageModelSession(instructions: instructions(r))
                #if compiler(>=6.4)
                let options = GenerationOptions(samplingMode: .greedy)
                #else  // Xcode 26
                let options = GenerationOptions(sampling: .greedy)
                #endif
                let response = try await session.respond(to: prompt(r), schema: schema, options: options)
                return parseIDs(try response.content.value([String].self, forProperty: "actions").joined(separator: "\n"), candidates: r.candidates)
            } catch {
                return []
            }
        }
        #endif
        return []
    }

    private static func recognizeViaAPI(_ r: Request, provider: APIProviderConfig) async -> [String] {
        // Suspected keys and passwords are never sent automatically.
        guard SensitiveImageDetector.maskSecrets(in: r.text).count == 0 else { return [] }
        final class Collector: @unchecked Sendable {
            private let lock = NSLock()
            private var text = ""
            func append(_ s: String) { lock.withLock { if text.count < 400 { text += s } } }
            var value: String { lock.withLock { text } }
        }
        let out = Collector()
        let message = instructions(r) + "\n\nOutput only action IDs, one per line, with no explanation.\n\n" + prompt(r)
        do {
            try await DirectAPIAIRunner.stream(provider: provider, messages: [("user", message)], imageURL: nil) { out.append($0) }
        } catch {
            return []
        }
        return parseIDs(out.value, candidates: r.candidates)
    }

    private static func label(_ category: SourceAppCategory) -> String {
        switch category {
        case .browserOrReader: return L("Browser or Reader", "浏览器或阅读器")
        case .ideOrCodeEditor: return L("Code Editor", "代码编辑器")
        case .terminal: return L("Terminal", "终端")
        case .chatOrMail: return L("Chat or Mail", "聊天或邮件")
        case .notesOrWriting: return L("Notes or Writing", "笔记或写作")
        case .designOrMedia: return L("Design Tool", "设计工具")
        case .general: return L("General App", "普通应用")
        }
    }
}
