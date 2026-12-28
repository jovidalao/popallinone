import Foundation
import AppKit
import AVFoundation
import NaturalLanguage
import CoreGraphics
import os

// MARK: - Generic JSON Dot-Path Extractor (Supports `data.text`, `choices[0].message.content`, `words_result[].words`)

public enum JSONPathExtractor {
    public static func extractString(from jsonObject: Any, path: String) -> String? {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return stringify(jsonObject)
        }
        let tokens = trimmed.split(separator: ".").map(String.init)
        let values = walk(current: jsonObject, tokens: tokens[...])
        let strings = values.compactMap(stringify).filter { !$0.isEmpty }
        guard !strings.isEmpty else { return nil }
        return strings.joined(separator: "\n")
    }

    private static func walk(current: Any, tokens: ArraySlice<String>) -> [Any] {
        guard let head = tokens.first else {
            return [current]
        }
        let rest = tokens.dropFirst()

        // Match `field[]` or `field[0]`
        if let openIdx = head.firstIndex(of: "["), let closeIdx = head.lastIndex(of: "]"), openIdx < closeIdx {
            let key = String(head[..<openIdx])
            let indexStr = String(head[head.index(after: openIdx)..<closeIdx]).trimmingCharacters(in: .whitespaces)

            let targetCollection: Any?
            if key.isEmpty {
                targetCollection = current
            } else if let dict = current as? [String: Any] {
                targetCollection = dict[key]
            } else {
                targetCollection = nil
            }

            guard let arr = targetCollection as? [Any] else { return [] }
            if indexStr.isEmpty {
                return arr.flatMap { walk(current: $0, tokens: rest) }
            } else if let idx = Int(indexStr), idx >= 0 && idx < arr.count {
                return walk(current: arr[idx], tokens: rest)
            }
            return []
        }

        if let dict = current as? [String: Any], let next = dict[head] {
            return walk(current: next, tokens: rest)
        }
        if let arr = current as? [Any], let idx = Int(head), idx >= 0 && idx < arr.count {
            return walk(current: arr[idx], tokens: rest)
        }
        return []
    }

    private static func stringify(_ value: Any) -> String? {
        if let s = value as? String { return s }
        if let n = value as? NSNumber { return n.stringValue }
        if let arr = value as? [Any] {
            let pieces = arr.compactMap(stringify).filter { !$0.isEmpty }
            return pieces.isEmpty ? nil : pieces.joined(separator: "\n")
        }
        return nil
    }
}

/// True for an absolute http(s) URL with a host.
func isHTTPURLString(_ string: String) -> Bool {
    guard let url = URL(string: string.trimmingCharacters(in: .whitespacesAndNewlines)), url.host?.isEmpty == false else { return false }
    return url.scheme == "https" || url.scheme == "http"
}

// MARK: - 1. Editable OCR Service Providers

public enum OCRProviderKind: String, Codable, CaseIterable, Identifiable {
    case appleVision = "apple_vision"
    case visionAI = "vision_ai"
    case baiduOCR = "baidu_ocr"
    case customHTTP = "custom_http"
    case customCLI = "custom_cli"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .appleVision: return L("Apple Vision (Built-in Offline)", "Apple Vision 本地离线")
        case .visionAI: return L("Vision LLM OCR", "多模态大模型识字 (Vision LLM)")
        case .baiduOCR: return L("Baidu Cloud OCR", "百度智能云 OCR")
        case .customHTTP: return L("Custom HTTP REST OCR", "自定义 HTTP REST OCR")
        case .customCLI: return L("Custom Local CLI OCR (Tesseract / PaddleOCR)", "自定义本地命令行 OCR (Tesseract / PaddleOCR)")
        }
    }

    public var shortLabel: String {
        switch self {
        case .appleVision: return L("Local Vision", "本地 Vision")
        case .visionAI: return L("Vision AI", "多模态 AI")
        case .baiduOCR: return L("Baidu OCR", "百度 OCR")
        case .customHTTP: return "HTTP API"
        case .customCLI: return L("Local CLI", "本地 CLI")
        }
    }
}

public struct OCRProviderConfig: Codable, Identifiable, Equatable {
    public var id: String
    public var name: String
    public var kind: OCRProviderKind
    public var isEnabled: Bool
    /// Apple Vision languages (comma-separated, e.g. "zh-Hans,zh-Hant,en-US,ja-JP,ko-KR")
    public var languages: String
    public var useAccurateLevel: Bool
    /// Vision LLM linked APIProviderConfig.id (empty = activeAPIProviderID)
    public var linkedAPIProviderID: String
    public var ocrPrompt: String
    /// HTTP / Baidu fields
    public var endpointURL: String
    public var httpMethod: String
    public var headersJSON: String
    public var bodyTemplate: String
    public var responseJSONPath: String
    /// Custom CLI command template supporting `{{image_path}}`
    public var cliCommandTemplate: String

    public static var defaultOCRPrompt: String {
        L(
            "Extract all text from this image accurately, preserving original paragraph breaks and layout. Output only the extracted text without explanations or prefixes.",
            "请精准识别并提取这张图片中的所有文字，保持原有段落换行和排版，不要添加任何解释或额外前缀。"
        )
    }

    public init(
        id: String = "ocr." + UUID().uuidString.prefix(8),
        name: String,
        kind: OCRProviderKind,
        isEnabled: Bool = true,
        languages: String = "zh-Hans,zh-Hant,en-US,ja-JP,ko-KR",
        useAccurateLevel: Bool = true,
        linkedAPIProviderID: String = "",
        ocrPrompt: String = OCRProviderConfig.defaultOCRPrompt,
        endpointURL: String = "",
        httpMethod: String = "POST",
        headersJSON: String = "{\"Content-Type\": \"application/json\"}",
        bodyTemplate: String = "{\"image\": \"{{image_base64}}\"}",
        responseJSONPath: String = "data.text",
        cliCommandTemplate: String = "tesseract {{image_path}} stdout -l chi_sim+eng"
    ) {
        self.id = String(id)
        self.name = name
        self.kind = kind
        self.isEnabled = isEnabled
        self.languages = languages
        self.useAccurateLevel = useAccurateLevel
        self.linkedAPIProviderID = linkedAPIProviderID
        self.ocrPrompt = ocrPrompt
        self.endpointURL = endpointURL
        self.httpMethod = httpMethod
        self.headersJSON = headersJSON
        self.bodyTemplate = bodyTemplate
        self.responseJSONPath = responseJSONPath
        self.cliCommandTemplate = cliCommandTemplate
    }

    public var requiresKeychainSecret: Bool {
        switch kind {
        case .baiduOCR, .customHTTP: return true
        case .appleVision, .visionAI, .customCLI: return false
        }
    }

    /// Extracts the first executable token from `cliCommandTemplate` (skipping leading `KEY=VAL` env assignments).
    public var cliExecutableToken: String? {
        let tokens = cliCommandTemplate.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)
        for token in tokens {
            if token.contains("=") && !token.hasPrefix("/") && !token.hasPrefix(".") && !token.hasPrefix("~") {
                continue
            }
            let cleaned = token.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            return cleaned.isEmpty ? nil : cleaned
        }
        return nil
    }

    public var resolvedCLIExecutablePath: String? {
        guard let token = cliExecutableToken else { return nil }
        return LoginShellPathResolver.shared.resolveExecutable(token)
    }

    /// Whether the provider has the minimum settings it needs to run; unconfigured providers cannot be enabled, made default or used.
    public func isConfigured(apiProviders: [APIProviderConfig], activeAPIProviderID: String) -> Bool {
        switch kind {
        case .appleVision:
            return true
        case .visionAI:
            let apiID = linkedAPIProviderID.isEmpty ? activeAPIProviderID : linkedAPIProviderID
            guard let api = apiProviders.first(where: { $0.id == apiID && $0.supportsVision }) else { return false }
            return api.isConfigured
        case .baiduOCR:
            return isHTTPURLString(endpointURL)
                && KeychainStore.hasAPIKey(for: id)
                && KeychainStore.boundHostMismatch(for: id, destination: endpointURL) == nil
        case .customHTTP:
            guard isHTTPURLString(endpointURL) else { return false }
            let usesKey = (headersJSON + bodyTemplate).contains("{{api_key}}")
            return !usesKey || (KeychainStore.hasAPIKey(for: id) && KeychainStore.boundHostMismatch(for: id, destination: endpointURL) == nil)
        case .customCLI:
            return !cliCommandTemplate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && resolvedCLIExecutablePath != nil
        }
    }

    public var displayName: String {
        switch id {
        case "ocr.apple_vision" where name == "Apple Vision（系统本地离线）" || name == "Apple Vision (Built-in Offline)":
            return L("Apple Vision (Built-in Offline)", "Apple Vision（系统本地离线）")
        case "ocr.vision_llm" where name == "多模态 AI 识字（复用已配置 AI 模型）" || name == "Vision AI OCR (Uses Configured AI Model)":
            return L("Vision AI OCR (Uses Configured AI Model)", "多模态 AI 识字（复用已配置 AI 模型）")
        case "ocr.baidu_accurate" where name == "百度高精度 OCR" || name == "Baidu Accurate OCR":
            return L("Baidu Accurate OCR", "百度高精度 OCR")
        case "ocr.tesseract_cli" where name == "Tesseract 本地 CLI" || name == "Tesseract Local CLI":
            return L("Tesseract Local CLI", "Tesseract 本地 CLI")
        default:
            return name
        }
    }

    public func unconfiguredReason(apiProviders: [APIProviderConfig], activeAPIProviderID: String) -> String? {
        switch kind {
        case .appleVision:
            return nil
        case .visionAI:
            let apiID = linkedAPIProviderID.isEmpty ? activeAPIProviderID : linkedAPIProviderID
            guard let api = apiProviders.first(where: { $0.id == apiID }) else {
                return L("Linked AI API provider not found. Select a vision-capable model below.", "未找到关联的 AI API 服务商，请在下方选择一个支持识图的模型")
            }
            guard api.supportsVision else {
                return L("Linked model \"\(api.displayName)\" does not have vision enabled. Choose a vision-capable model.", "当前关联的「\(api.displayName)」未开启识图能力，请换选支持识图的模型")
            }
            return api.unconfiguredReason.map { L("Linked model \"\(api.displayName)\": \($0)", "关联模型「\(api.displayName)」\($0)") }
        case .baiduOCR:
            if !isHTTPURLString(endpointURL) { return L("Enter a valid Baidu OCR endpoint URL.", "请填写有效的百度 OCR 接口地址") }
            if let bound = KeychainStore.boundHostMismatch(for: id, destination: endpointURL) {
                return L("Credential is bound to \(bound). Re-save the credential.", "密钥只发往 \(bound)，请重新保存密钥")
            }
            if !KeychainStore.hasAPIKey(for: id) { return L("Save API_KEY:SECRET_KEY or access_token first.", "请先保存 API_KEY:SECRET_KEY 或 access_token") }
            return nil
        case .customHTTP:
            if !isHTTPURLString(endpointURL) { return L("Enter an endpoint URL starting with http:// or https://.", "请填写以 http:// 或 https:// 开头的接口地址") }
            if (headersJSON + bodyTemplate).contains("{{api_key}}") {
                if let bound = KeychainStore.boundHostMismatch(for: id, destination: endpointURL) {
                    return L("Credential is bound to \(bound). Re-save the credential.", "密钥只发往 \(bound)，请重新保存密钥")
                }
                if !KeychainStore.hasAPIKey(for: id) { return L("Template references {{api_key}}. Save an API key first.", "模板引用了 {{api_key}}，请先保存密钥") }
            }
            return nil
        case .customCLI:
            if cliCommandTemplate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return L("Enter a CLI command template (use {{image_path}} for the image path).", "请填写命令行模板（用 {{image_path}} 代表图片路径）")
            }
            if resolvedCLIExecutablePath == nil {
                let tok = cliExecutableToken ?? L("command", "命令")
                return L("\(tok) was not found in PATH. Install it or click Configure to re-detect.", "未在 PATH 中找到 \(tok)，请先安装或点击配置重新检测")
            }
            return nil
        }
    }

    public static var defaultProviders: [OCRProviderConfig] {
        [
            OCRProviderConfig(
                id: "ocr.apple_vision",
                name: L("Apple Vision (Built-in Offline)", "Apple Vision（系统本地离线）"),
                kind: .appleVision,
                isEnabled: true,
                languages: "zh-Hans,zh-Hant,en-US,ja-JP,ko-KR",
                useAccurateLevel: true
            ),
            OCRProviderConfig(
                id: "ocr.vision_llm",
                name: L("Vision AI OCR (Uses Configured AI Model)", "多模态 AI 识字（复用已配置 AI 模型）"),
                kind: .visionAI,
                isEnabled: true,
                linkedAPIProviderID: ""
            ),
            OCRProviderConfig(
                id: "ocr.baidu_accurate",
                name: L("Baidu Accurate OCR", "百度高精度 OCR"),
                kind: .baiduOCR,
                isEnabled: true,
                endpointURL: "https://aip.baidubce.com/rest/2.0/ocr/v1/accurate_basic",
                responseJSONPath: "words_result[].words"
            ),
            OCRProviderConfig(
                id: "ocr.tesseract_cli",
                name: L("Tesseract Local CLI", "Tesseract 本地 CLI"),
                kind: .customCLI,
                isEnabled: false,
                cliCommandTemplate: "tesseract {{image_path}} stdout -l chi_sim+eng"
            )
        ]
    }
}

public enum OCRServiceRouter {
    /// Recognizes text from a CGImage using the specified OCRProviderConfig.
    public static func recognizeFullImage(
        cgImage: CGImage,
        provider: OCRProviderConfig,
        apiProviders: [APIProviderConfig],
        activeAPIProviderID: String
    ) async throws -> String {
        guard provider.isEnabled else {
            throw NSError(domain: "PopAllInOne.OCR", code: 403, userInfo: [NSLocalizedDescriptionKey: L("OCR provider \"\(provider.displayName)\" is disabled. Enable it in Settings first.", "OCR 服务商「\(provider.displayName)」当前处于停用状态，请在设置中启用后再试")])
        }
        guard provider.isConfigured(apiProviders: apiProviders, activeAPIProviderID: activeAPIProviderID) else {
            throw NSError(domain: "PopAllInOne.OCR", code: 428, userInfo: [NSLocalizedDescriptionKey: L("OCR provider \"\(provider.displayName)\" is not configured. Enter its endpoint or API key in Settings first.", "OCR 服务商「\(provider.displayName)」尚未完成配置，请先在设置中填写接口地址或密钥")])
        }
        switch provider.kind {
        case .appleVision:
            let langs = provider.languages
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            return try VisionOCRService.recognizeAllText(
                in: cgImage,
                languages: langs.isEmpty ? ["zh-Hans", "zh-Hant", "en-US", "ja-JP", "ko-KR"] : langs,
                accurate: provider.useAccurateLevel,
                tables: true
            )

        case .visionAI:
            let selectedAPI: APIProviderConfig?
            if !provider.linkedAPIProviderID.isEmpty {
                // Explicit provider binding: never silently route private screenshots to an unselected cloud provider!
                selectedAPI = apiProviders.first(where: { $0.id == provider.linkedAPIProviderID && $0.supportsVision })
            } else {
                selectedAPI = apiProviders.first(where: { $0.id == activeAPIProviderID && $0.supportsVision })
            }
            guard let api = selectedAPI else {
                throw NSError(domain: "PopAllInOne.OCR", code: 404, userInfo: [NSLocalizedDescriptionKey: L("The selected vision model is not configured or does not support images. Choose a vision-capable model in Settings › AI & Services › OCR.", "所选多模态视觉模型未配置或不支持识图，请在「设置 › AI 与服务 › OCR 识别」中指定支持识图的模型")])
            }
            if let reason = api.unconfiguredReason {
                throw NSError(domain: "PopAllInOne.OCR", code: 401, userInfo: [NSLocalizedDescriptionKey: L("\"\(api.displayName)\": \(reason)", "「\(api.displayName)」\(reason)")])
            }
            let tempFile = try writeTempPNG(cgImage)
            defer { try? FileManager.default.removeItem(at: tempFile) }

            let collector = ProviderStringCollector()
            try await DirectAPIAIRunner.stream(
                provider: api,
                messages: [("user", provider.ocrPrompt)],
                imageURL: tempFile
            ) { chunk in
                collector.append(chunk)
            }
            return collector.value.trimmingCharacters(in: .whitespacesAndNewlines)

        case .baiduOCR:
            return try await runBaiduOCR(cgImage: cgImage, provider: provider)

        case .customHTTP:
            return try await runCustomHTTPOCR(cgImage: cgImage, provider: provider)

        case .customCLI:
            return try await runCustomCLIOCR(cgImage: cgImage, provider: provider)
        }
    }

    private static func runBaiduOCR(cgImage: CGImage, provider: OCRProviderConfig) async throws -> String {
        guard let combinedKey = KeychainStore.readAPIKey(for: provider.id, destination: provider.endpointURL), !combinedKey.isEmpty else {
            throw NSError(domain: "PopAllInOne.OCR", code: 401, userInfo: [NSLocalizedDescriptionKey: L("Save your Baidu OCR credential first (format: `API_KEY:SECRET_KEY` or `access_token`).", "请先在百度 OCR 配置中保存密钥（格式：`API_KEY:SECRET_KEY` 或直接填入 `access_token`）")])
        }

        return try await recognizeWithBaidu(png: try encodePNG(cgImage), credential: combinedKey, provider: provider)
    }

    static func recognizeWithBaidu(png pngData: Data, credential combinedKey: String, provider: OCRProviderConfig) async throws -> String {
        do {
            return try await requestBaiduOCR(png: pngData, credential: combinedKey, provider: provider)
        } catch BaiduTokenRejected.rejected where combinedKey.contains(":") {
            // Revoked or expired early: `requestBaiduOCR` has dropped it, so this asks for a new one, once.
            return try await requestBaiduOCR(png: pngData, credential: combinedKey, provider: provider)
        }
    }

    private enum BaiduTokenRejected: LocalizedError {
        case rejected(String)
        var errorDescription: String? { if case .rejected(let message) = self { return message } else { return nil } }
    }

    /// Baidu tokens last 30 days, and asking for one per recognition doubled the round trips. By credential hash, memory only.
    private static let baiduTokens = OSAllocatedUnfairLock<[String: (token: String, expires: Date)]>(initialState: [:])

    private static func requestBaiduOCR(png pngData: Data, credential combinedKey: String, provider: OCRProviderConfig) async throws -> String {
        let accessToken: String
        let tokenID = HistorySyncCrypto.sha256Hex(Data(combinedKey.utf8))
        if let cached = baiduTokens.withLock({ $0[tokenID] }), cached.expires > Date() {
            accessToken = cached.token
        } else if combinedKey.contains(":") {
            let parts = combinedKey.split(separator: ":", maxSplits: 1).map(String.init)
            let ak = parts[0].addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? parts[0]
            let sk = parts[1].addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? parts[1]
            guard let tokenURL = URL(string: "https://aip.baidubce.com/oauth/2.0/token?grant_type=client_credentials&client_id=\(ak)&client_secret=\(sk)") else {
                throw URLError(.badURL)
            }
            var req = URLRequest(url: tokenURL)
            req.httpMethod = "POST"
            let (data, _) = try await URLSession.shared.data(for: req)
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            guard let token = json?["access_token"] as? String, !token.isEmpty else {
                let desc = (json?["error_description"] as? String) ?? (json?["error"] as? String)
                let suffix = desc.map { L(" (\($0))", "（\($0)）") } ?? ""
                throw NSError(domain: "PopAllInOne.OCR", code: 401, userInfo: [NSLocalizedDescriptionKey: L("Baidu OCR failed to obtain access_token\(suffix). Check your API_KEY:SECRET_KEY.", "百度 OCR 获取 access_token 失败\(suffix)，请核对 API_KEY:SECRET_KEY")])
            }
            accessToken = token
            let lifetime = (json?["expires_in"] as? NSNumber)?.doubleValue ?? 0
            baiduTokens.withLock { $0[tokenID] = (token, Date().addingTimeInterval(lifetime - 3600)) }
        } else {
            accessToken = combinedKey
        }

        let b64 = pngData.base64EncodedString()
        let encodedB64 = b64.addingPercentEncoding(withAllowedCharacters: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? b64

        let base = provider.endpointURL.isEmpty ? "https://aip.baidubce.com/rest/2.0/ocr/v1/accurate_basic" : provider.endpointURL
        let sep = base.contains("?") ? "&" : "?"
        guard let url = URL(string: "\(base)\(sep)access_token=\(accessToken)") else {
            throw URLError(.badURL)
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = "image=\(encodedB64)".data(using: .utf8)

        let (data, response) = try await URLSession.shared.data(for: req)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw NSError(domain: "PopAllInOne.OCR", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: L("Baidu OCR request failed (HTTP \(http.statusCode)).", "百度 OCR 请求失败 (HTTP \(http.statusCode))")])
        }
        let json = try JSONSerialization.jsonObject(with: data)
        if let dict = json as? [String: Any], let errMsg = dict["error_msg"] as? String, !errMsg.isEmpty {
            let errCode = dict["error_code"].map { "\($0)" } ?? ""
            let codeTag = errCode.isEmpty ? "" : "[\(errCode)] "
            let message = L("Baidu OCR returned an error: \(codeTag)\(errMsg)", "百度 OCR 返回错误：\(codeTag)\(errMsg)")
            if ["110", "111"].contains(errCode) { // access token invalid / expired
                baiduTokens.withLock { $0[tokenID] = nil }
                throw BaiduTokenRejected.rejected(message)
            }
            throw NSError(domain: "PopAllInOne.OCR", code: 422, userInfo: [NSLocalizedDescriptionKey: message])
        }
        let path = provider.responseJSONPath.isEmpty ? "words_result[].words" : provider.responseJSONPath
        if let extracted = JSONPathExtractor.extractString(from: json, path: path) {
            return extracted.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        throw NSError(domain: "PopAllInOne.OCR", code: 422, userInfo: [NSLocalizedDescriptionKey: L("No text parsed from Baidu OCR response. Check JSON path `\(path)`.", "百度 OCR 响应中未解析出文字，请检查字段路径 `\(path)`")])
    }

    private static func runCustomHTTPOCR(cgImage: CGImage, provider: OCRProviderConfig) async throws -> String {
        guard let url = URL(string: provider.endpointURL.trimmingCharacters(in: .whitespacesAndNewlines)),
              isHTTPURLString(provider.endpointURL) else {
            throw NSError(domain: "PopAllInOne.OCR", code: 400, userInfo: [NSLocalizedDescriptionKey: L("Invalid custom OCR endpoint URL. Must start with http:// or https://.", "自定义 OCR 接口地址无效，需以 http:// 或 https:// 开头")])
        }
        let apiKey = KeychainStore.readAPIKey(for: provider.id, destination: provider.endpointURL) ?? ""
        let b64 = try encodePNG(cgImage).base64EncodedString()

        var req = URLRequest(url: url)
        req.httpMethod = provider.httpMethod.isEmpty ? "POST" : provider.httpMethod
        req.timeoutInterval = 25

        let trimmedHeaders = provider.headersJSON.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedHeaders.isEmpty {
            guard let hData = trimmedHeaders.data(using: .utf8),
                  let hDict = try? JSONSerialization.jsonObject(with: hData) as? [String: String] else {
                throw NSError(domain: "PopAllInOne.OCR", code: 400, userInfo: [NSLocalizedDescriptionKey: L("Invalid headers JSON. Provide a key-value object (e.g. {\"Authorization\": \"Bearer {{api_key}}\"}).", "请求头 JSON 格式有误，请填有效的键值对对象（如 {\"Authorization\": \"Bearer {{api_key}}\"}）")])
            }
            for (k, v) in hDict {
                req.setValue(v.replacingOccurrences(of: "{{api_key}}", with: apiKey), forHTTPHeaderField: k)
            }
        }
        if req.value(forHTTPHeaderField: "Content-Type") == nil {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }

        let bodyStr = provider.bodyTemplate
            .replacingOccurrences(of: "{{image_base64}}", with: b64)
            .replacingOccurrences(of: "{{api_key}}", with: apiKey)
        req.httpBody = bodyStr.data(using: .utf8)

        let (data, response) = try await URLSession.shared.data(for: req)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            let preview = String(data: data.prefix(400), encoding: .utf8) ?? ""
            throw NSError(domain: "PopAllInOne.OCR", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: L("\(provider.displayName) failed (HTTP \(http.statusCode)): \(preview)", "\(provider.displayName) 失败 (HTTP \(http.statusCode))：\(preview)")])
        }

        if let json = try? JSONSerialization.jsonObject(with: data) {
            if let extracted = JSONPathExtractor.extractString(from: json, path: provider.responseJSONPath) {
                return extracted.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            let path = provider.responseJSONPath.trimmingCharacters(in: .whitespacesAndNewlines)
            if !path.isEmpty {
                let keys = (json as? [String: Any])?.keys.sorted().prefix(6).joined(separator: ", ") ?? ""
                let hint = keys.isEmpty ? "" : L(" (top-level keys: \(keys))", "（顶层字段：\(keys)）")
                throw NSError(domain: "PopAllInOne.OCR", code: 422, userInfo: [NSLocalizedDescriptionKey: L("JSON path \"\(path)\" not found in response\(hint).", "响应中未找到 JSON 路径「\(path)」\(hint)")])
            }
        }
        return (String(data: data, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Generates a crisp, high-contrast test image for one-click OCR verification in Settings.
    @MainActor
    public static func makeSelfTestImage(sampleText: String = L("PopAllInOne OCR Test 2026", "PopAllInOne OCR 测试 2026")) -> CGImage? {
        let size = NSSize(width: 560, height: 140)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(size.width),
            pixelsHigh: Int(size.height),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.white.setFill()
        NSRect(origin: .zero, size: size).fill()
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 34, weight: .semibold),
            .foregroundColor: NSColor.black
        ]
        let str = sampleText as NSString
        let textSize = str.size(withAttributes: attrs)
        let origin = NSPoint(x: max(16, (size.width - textSize.width) / 2), y: max(16, (size.height - textSize.height) / 2))
        str.draw(at: origin, withAttributes: attrs)
        NSGraphicsContext.restoreGraphicsState()
        return rep.cgImage
    }

    public static func runCustomCLIOCR(cgImage: CGImage, provider: OCRProviderConfig, timeoutSeconds: TimeInterval = 30.0) async throws -> String {
        guard provider.isEnabled else {
            throw NSError(
                domain: "PopAllInOne.OCR",
                code: 403,
                userInfo: [NSLocalizedDescriptionKey: L("Custom CLI OCR \"\(provider.displayName)\" is disabled. Review the command and enable it in Settings first.", "自定义命令行 OCR「\(provider.displayName)」当前处于停用状态，请先在设置中核对命令并启用。")]
            )
        }
        _ = await LoginShellPathResolver.shared.ensureResolved()
        let tempFile = try writeTempPNG(cgImage)
        defer { try? FileManager.default.removeItem(at: tempFile) }

        let escaped = "'" + tempFile.path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        let cmd = provider.cliCommandTemplate.replacingOccurrences(of: "{{image_path}}", with: escaped)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-c", cmd]
        process.environment = LoginShellPathResolver.shared.mergedEnvironment(extra: ["POP_IMAGE_PATH": tempFile.path])
        process.standardInput = FileHandle.nullDevice
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        return try await withTaskCancellationHandler {
            try await Task.detached(priority: .userInitiated) {
                try Self.executeBoundedCLIProcess(
                    process: process,
                    outPipe: outPipe,
                    errPipe: errPipe,
                    timeoutSeconds: timeoutSeconds
                )
            }.value
        } onCancel: {
            if process.isRunning {
                process.terminate()
            }
        }
    }

    /// Synchronous bounded process runner draining stdout & stderr concurrently before `waitUntilExit()` to eliminate full-pipe deadlocks.
    private static func executeBoundedCLIProcess(
        process: Process,
        outPipe: Pipe,
        errPipe: Pipe,
        timeoutSeconds: TimeInterval
    ) throws -> String {
        try process.run()


        let group = DispatchGroup()
        let outReader = BoundedPipeReader(cap: 1_048_576)
        let errReader = BoundedPipeReader(cap: 262_144)
        outReader.drain(handle: outPipe.fileHandleForReading, group: group)
        errReader.drain(handle: errPipe.fileHandleForReading, group: group)

        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while process.isRunning && Date() < deadline {
            if Task.isCancelled {
                process.terminate()
                throw CancellationError()
            }
            usleep(20_000)
        }
        if process.isRunning {
            process.terminate()
            throw NSError(domain: "PopAllInOne.OCR", code: 408, userInfo: [NSLocalizedDescriptionKey: L("OCR command timed out (over \(Int(timeoutSeconds))s).", "OCR 命令执行超时（超过 \(Int(timeoutSeconds)) 秒）")])
        }
        process.waitUntilExit()
        _ = group.wait(timeout: .now() + 2.0)

        let out = String(data: outReader.data, encoding: .utf8) ?? ""
        if process.terminationStatus != 0 && out.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let err = String(data: errReader.data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let msg: String
            if process.terminationStatus == 127 {
                msg = err.isEmpty
                    ? L("OCR command-line executable not found. Make sure it is installed and re-detect PATH in Settings › AI & Services.", "未找到 OCR 命令行程序，请确认已安装并在「AI 与服务」重新检测 PATH")
                    : L("Command-line executable not found: \(err)", "未找到命令行程序：\(err)")
            } else {
                msg = err.isEmpty
                    ? L("OCR CLI failed (exit code \(process.terminationStatus)).", "OCR CLI 执行失败（退出码 \(process.terminationStatus)）")
                    : err
            }
            throw NSError(domain: "PopAllInOne.OCR", code: Int(process.terminationStatus), userInfo: [NSLocalizedDescriptionKey: msg])
        }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func encodePNG(_ cgImage: CGImage) throws -> Data {
        let rep = NSBitmapImageRep(cgImage: cgImage)
        guard let png = rep.representation(using: .png, properties: [:]) else {
            throw NSError(domain: "PopAllInOne.OCR", code: 500, userInfo: [NSLocalizedDescriptionKey: L("Failed to encode PNG image.", "无法编码 PNG 图片")])
        }
        return png
    }

    private static func writeTempPNG(_ cgImage: CGImage) throws -> URL {
        let data = try encodePNG(cgImage)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("PopOCR_\(UUID().uuidString).png")
        try data.write(to: url, options: .atomic)
        return url
    }
}

// MARK: - 2. Editable Translation Service Providers

public enum TranslationLanguage: String, Codable, CaseIterable, Identifiable, Sendable {
    case auto = "auto"
    case zhHans = "zh-CN"
    case zhHant = "zh-TW"
    case en = "en"
    case ja = "ja"
    case ko = "ko"
    case fr = "fr"
    case de = "de"
    case es = "es"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .auto: return L("Auto", "自动")
        case .zhHans: return L("Simplified Chinese", "简体中文")
        case .zhHant: return L("Traditional Chinese", "繁體中文")
        case .en: return "English"
        case .ja: return "日本語"
        case .ko: return "한국어"
        case .fr: return "Français"
        case .de: return "Deutsch"
        case .es: return "Español"
        }
    }

    /// The full name in the interface language ("Japanese" / "日语"), which is what translation models are trained on.
    var promptName: String {
        switch self {
        case .auto, .zhHans, .zhHant: return title
        default: return Locale(identifier: L("en", "zh-Hans")).localizedString(forLanguageCode: rawValue) ?? title
        }
    }

    /// The supported language of a detected or system code ("zh-Hans", "zh-HK", "en-US", "ja"); nil for any other.
    public init?(languageCode code: String) {
        let c = code.lowercased()
        if c.hasPrefix("zh") {
            self = !c.contains("hans") && ["hant", "tw", "hk", "mo"].contains(where: c.contains) ? .zhHant : .zhHans
        } else {
            self.init(rawValue: c.split(whereSeparator: { "-_".contains($0) }).first.map(String.init) ?? "")
        }
    }

    /// Maps an NLLanguageRecognizer code ("zh-Hans", "en", "ja") back to a translation target (for back-translation).
    public static func fromDetected(_ code: String) -> TranslationLanguage {
        TranslationLanguage(languageCode: code) ?? .en
    }

    /// Simplified and Traditional Chinese are one language here: text in either is already readable to its user.
    func isSameLanguage(asCode code: String) -> Bool {
        rawValue.prefix(2) == code.lowercased().split(separator: "-").first ?? ""
    }

    public var shortLabel: String {
        switch self {
        case .auto: return L("Auto", "自动")
        case .zhHans: return L("ZH-CN", "简中")
        case .zhHant: return L("ZH-TW", "繁中")
        case .en: return "EN"
        case .ja: return "JA"
        case .ko: return "KO"
        case .fr: return "FR"
        case .de: return "DE"
        case .es: return "ES"
        }
    }

    public var deepLCode: String {
        switch self {
        case .auto, .zhHans: return "ZH-HANS"
        case .zhHant: return "ZH-HANT"
        case .en: return "EN"
        case .ja: return "JA"
        case .ko: return "KO"
        case .fr: return "FR"
        case .de: return "DE"
        case .es: return "ES"
        }
    }

    public static func localizedDisplayName(forDetectedCode code: String) -> String {
        let lower = code.lowercased()
        if lower.hasPrefix("zh-hans") || lower == "zh-cn" || lower == "zh" { return L("Simplified Chinese", "简体中文") }
        if lower.hasPrefix("zh-hant") || lower == "zh-tw" || lower == "zh-hk" { return L("Traditional Chinese", "繁體中文") }
        if lower.hasPrefix("en") { return "English" }
        if lower.hasPrefix("ja") { return "日本語" }
        if lower.hasPrefix("ko") { return "한국어" }
        if lower.hasPrefix("fr") { return "Français" }
        if lower.hasPrefix("de") { return "Deutsch" }
        if lower.hasPrefix("es") { return "Español" }
        if lower.hasPrefix("ru") { return "Русский" }
        guard !code.isEmpty else { return L("Auto-Detect", "自动检测") }
        return Locale(identifier: L("en", "zh-Hans")).localizedString(forLanguageCode: code) ?? code
    }
}

/// What 「自动」 switches between: anything else goes into `first`, and text already in `first` goes into `second`.
public struct TranslationPair: Equatable, Sendable {
    public let first: TranslationLanguage
    public let second: TranslationLanguage

    /// `.auto` follows this Mac: its preferred language first, then English (or, for an English reader, the next language they use).
    public init(
        first: TranslationLanguage = .auto,
        second: TranslationLanguage = .auto,
        preferredLanguages: [String] = Locale.preferredLanguages
    ) {
        let own = preferredLanguages.compactMap(TranslationLanguage.init(languageCode:))
        let first = first == .auto ? own.first ?? .en : first
        self.first = first
        self.second = second != .auto && second != first
            ? second
            : ([.en] + own + [.zhHans]).first { !$0.isSameLanguage(asCode: first.rawValue) } ?? .en
    }

    func target(forDetected code: String) -> TranslationLanguage {
        first.isSameLanguage(asCode: code) && TranslationLanguage(languageCode: code) != second ? second : first
    }
}

public enum TranslationProviderKind: String, Codable, CaseIterable, Identifiable {
    case googleWeb = "google_web"
    case apple = "apple"
    case aiChannel = "ai_channel"
    case deepL = "deepl"
    case customHTTP = "custom_http"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .googleWeb: return L("Google Translate (Direct, No API Key)", "Google 翻译（免密钥直连）")
        case .apple: return L("Apple Translation (Built-in Offline)", "Apple 翻译（系统本地离线）")
        case .aiChannel: return L("AI Model Translation (Uses Configured AI)", "AI 大模型翻译（复用已配置 AI）")
        case .deepL: return L("DeepL Official API (Free / Pro)", "DeepL 官方 API (Free / Pro)")
        case .customHTTP: return L("Custom HTTP REST Translation API", "自定义 HTTP REST 翻译接口")
        }
    }
}

public struct TranslationProviderConfig: Codable, Identifiable, Equatable {
    public var id: String
    public var name: String
    public var kind: TranslationProviderKind
    public var isEnabled: Bool
    public var endpointURL: String
    public var headersJSON: String
    public var bodyTemplate: String
    public var responseJSONPath: String
    public var customPrompt: String
    /// AI engines only: the APIProviderConfig.id this engine always uses, and a model to use instead of that provider's own.
    /// nil = follow the default AI connection. Optional, so settings saved before these existed still decode.
    public var linkedAPIProviderID: String?
    public var linkedModel: String?
    /// Whether the user left this engine's row open in the translation window; only an open row sends a request.
    /// Set by the row itself, there is no setting for it.
    public var staysOpen: Bool?

    public static var defaultCustomPrompt: String {
        L(
            "Translate the following content accurately and naturally into {{target_lang}}, preserving formatting and technical terms. Output only the translation without extra explanations:\n\n{{text}}",
            "请将以下内容精准自然地翻译为{{target_lang}}，保留格式与专业术语，只直接输出译文，不要额外解释：\n\n{{text}}"
        )
    }

    public init(
        id: String = "trans." + UUID().uuidString.prefix(8),
        name: String,
        kind: TranslationProviderKind,
        isEnabled: Bool = true,
        endpointURL: String = "",
        headersJSON: String = "{\"Content-Type\": \"application/json\"}",
        bodyTemplate: String = "{\"text\": \"{{text}}\", \"source\": \"{{from}}\", \"target\": \"{{to}}\"}",
        responseJSONPath: String = "data.text",
        customPrompt: String = TranslationProviderConfig.defaultCustomPrompt,
        linkedAPIProviderID: String? = nil,
        linkedModel: String? = nil
    ) {
        self.id = String(id)
        self.name = name
        self.kind = kind
        self.isEnabled = isEnabled
        self.endpointURL = endpointURL
        self.headersJSON = headersJSON
        self.bodyTemplate = bodyTemplate
        self.responseJSONPath = responseJSONPath
        self.customPrompt = customPrompt
        self.linkedAPIProviderID = linkedAPIProviderID
        self.linkedModel = linkedModel
    }

    /// The connection this engine is tied to, with its own model filled in; nil when it follows the default or the link is gone.
    func linkedAPI(in apiProviders: [APIProviderConfig]) -> APIProviderConfig? {
        guard var api = apiProviders.first(where: { $0.id == linkedAPIProviderID }) else { return nil }
        if let model = linkedModel?.trimmingCharacters(in: .whitespacesAndNewlines), !model.isEmpty { api.model = model }
        return api
    }

    public var requiresKeychainSecret: Bool {
        kind == .deepL || kind == .customHTTP
    }

    /// Whether the engine has the minimum settings it needs to run; unconfigured engines cannot be enabled, made default or used.
    public func isConfigured(preferredAIRoute: PreferredAIDefaultRoute, cliConfigs: [CLIToolConfig], apiProviders: [APIProviderConfig], activeAPIProviderID: String) -> Bool {
        switch kind {
        case .googleWeb:
            return isHTTPURLString(endpointURL)
        case .apple:
            return AppleTranslation.isSupported
        case .deepL:
            return isHTTPURLString(endpointURL)
                && KeychainStore.hasAPIKey(for: id)
                && KeychainStore.boundHostMismatch(for: id, destination: endpointURL) == nil
        case .customHTTP:
            guard isHTTPURLString(endpointURL) else { return false }
            let usesKey = (headersJSON + bodyTemplate).contains("{{api_key}}")
            return !usesKey || (KeychainStore.hasAPIKey(for: id) && KeychainStore.boundHostMismatch(for: id, destination: endpointURL) == nil)
        case .aiChannel:
            if linkedAPIProviderID != nil { return linkedAPI(in: apiProviders)?.isConfigured ?? false }
            switch preferredAIRoute {
            case .directAPI:
                guard let api = apiProviders.first(where: { $0.id == activeAPIProviderID }) else { return false }
                return api.isConfigured
            case .autoCLI:
                return cliConfigs.contains(where: { $0.isEnabled && LoginShellPathResolver.shared.resolveExecutable($0.executableNameOrPath) != nil })
            case .desktopApp:
                return false
            case .plugin:
                return true // what it lacks, it says when it runs
            }
        }
    }

    public var displayName: String {
        switch id {
        case "trans.google" where name == "Google 翻译" || name == "Google Translate":
            return L("Google Translate", "Google 翻译")
        case "trans.ai" where name == "AI 大模型翻译" || name == "AI Model Translation":
            return L("AI Model Translation", "AI 大模型翻译")
        case "trans.apple" where name == "Apple 翻译" || name == "Apple Translation":
            return L("Apple Translation", "Apple 翻译")
        case "trans.hymt3" where name == "Hy-MT3 本地翻译" || name == "Hy-MT3 (Local)":
            return L("Hy-MT3 (Local)", "Hy-MT3 本地翻译")
        default:
            return name
        }
    }

    public func unconfiguredReason(preferredAIRoute: PreferredAIDefaultRoute, cliConfigs: [CLIToolConfig], apiProviders: [APIProviderConfig], activeAPIProviderID: String) -> String? {
        switch kind {
        case .googleWeb:
            return isHTTPURLString(endpointURL) ? nil : L("Invalid endpoint URL. Restore default or enter an http(s) URL.", "接口地址无效，请恢复默认地址或填写 http(s) 地址")
        case .apple:
            return AppleTranslation.isSupported ? nil : L("Requires macOS 26 or later.", "需要 macOS 26 或更高版本")
        case .deepL:
            if !isHTTPURLString(endpointURL) { return L("Enter a valid DeepL endpoint URL.", "请填写有效的 DeepL 接口地址") }
            if let bound = KeychainStore.boundHostMismatch(for: id, destination: endpointURL) {
                return L("Credential is bound to \(bound). Re-save your DeepL Auth Key.", "密钥只发往 \(bound)，请重新保存 DeepL Auth Key")
            }
            if !KeychainStore.hasAPIKey(for: id) { return L("Save your DeepL Auth Key first.", "请先保存 DeepL Auth Key") }
            return nil
        case .customHTTP:
            if !isHTTPURLString(endpointURL) { return L("Enter an endpoint URL starting with http:// or https://.", "请填写以 http:// 或 https:// 开头的接口地址") }
            if (headersJSON + bodyTemplate).contains("{{api_key}}") {
                if let bound = KeychainStore.boundHostMismatch(for: id, destination: endpointURL) {
                    return L("Credential is bound to \(bound). Re-save the credential.", "密钥只发往 \(bound)，请重新保存密钥")
                }
                if !KeychainStore.hasAPIKey(for: id) { return L("Template references {{api_key}}. Save an API key first.", "模板引用了 {{api_key}}，请先保存密钥") }
            }
            return nil
        case .aiChannel:
            if linkedAPIProviderID != nil {
                guard let api = linkedAPI(in: apiProviders) else {
                    return L("The AI connection chosen for this engine was removed. Choose another one.", "为此引擎指定的 AI 连接已被删除，请重新选择")
                }
                return api.unconfiguredReason.map { L("\"\(api.displayName)\": \($0)", "「\(api.displayName)」\($0)") }
            }
            switch preferredAIRoute {
            case .directAPI:
                guard let api = apiProviders.first(where: { $0.id == activeAPIProviderID }) else {
                    return L("No default API provider selected. Configure one in AI Connections.", "当前未选择默认 API 服务商，请前往「AI 连接」配置")
                }
                return api.unconfiguredReason.map { L("Default API \"\(api.displayName)\": \($0)", "默认 API「\(api.displayName)」\($0)") }
            case .autoCLI:
                if !cliConfigs.contains(where: \.isEnabled) {
                    return L("No AI CLI tool is enabled. Enable one in AI Connections › CLI.", "尚未启用任何 AI 命令行工具，请前往「AI 连接 › 命令行」启用")
                }
                if !cliConfigs.contains(where: { $0.isEnabled && LoginShellPathResolver.shared.resolveExecutable($0.executableNameOrPath) != nil }) {
                    return L("Enabled CLI tool was not found in PATH. Re-detect in AI Connections › CLI.", "已启用的命令行工具未在 PATH 中找到，请前往「AI 连接 › 命令行」重新检测")
                }
                return nil
            case .desktopApp:
                return L("Default AI channel is set to Desktop App, which cannot translate inline. Switch to CLI or Direct API in AI Connections.", "当前 AI 默认通道为「桌面客户端」，无法后台原位翻译；请前往「AI 连接」改选命令行或直连 API")
            case .plugin:
                return nil
            }
        }
    }

    public static var defaultProviders: [TranslationProviderConfig] {
        [
            TranslationProviderConfig(
                id: "trans.google",
                name: L("Google Translate", "Google 翻译"),
                kind: .googleWeb,
                isEnabled: true,
                endpointURL: TranslationServiceRouter.googleEndpoint
            ),
            appleEngine,
            TranslationProviderConfig(
                id: "trans.ai",
                name: L("AI Model Translation", "AI 大模型翻译"),
                kind: .aiChannel,
                isEnabled: true
            ),
            TranslationProviderConfig(
                id: "trans.deepl",
                name: "DeepL API",
                kind: .deepL,
                isEnabled: true,
                endpointURL: "https://api-free.deepl.com/v2/translate",
                responseJSONPath: "translations[0].text"
            ),
            // Off until the user has downloaded the model (Settings shows the command).
            TranslationProviderConfig(
                id: "trans.hymt3",
                name: L("Hy-MT3 (Local)", "Hy-MT3 本地翻译"),
                kind: .aiChannel,
                isEnabled: false,
                customPrompt: hyMTPrompt,
                linkedAPIProviderID: "api.ollama",
                linkedModel: hyMTModel
            )
        ]
    }

    static let hyMTModel = "hf.co/tencent/Hy-MT3-1.8B-GGUF:Q4_K_M"

    /// Wording from the model card: Hy-MT is trained on it.
    static var hyMTPrompt: String {
        L(
            "Translate the following text into {{target_lang}}. Note that you should only output the translated result without any additional explanation:\n\n{{text}}",
            "将以下文本翻译为{{target_lang}}，注意只需要输出翻译后的结果，不要额外解释：\n\n{{text}}"
        )
    }

    private static var appleEngine: TranslationProviderConfig {
        TranslationProviderConfig(id: "trans.apple", name: L("Apple Translation", "Apple 翻译"), kind: .apple)
    }

    /// Part of the system and not deletable, so settings saved before it existed get it too.
    static func addingAppleEngine(to providers: [TranslationProviderConfig]) -> [TranslationProviderConfig] {
        guard !providers.contains(where: { $0.id == "trans.apple" }) else { return providers }
        var out = providers
        out.insert(appleEngine, at: min(1, out.count))
        return out
    }
}

public struct TranslationResult: Sendable, Equatable {
    public let translatedText: String
    public let detectedSourceCode: String
    public let effectiveTarget: TranslationLanguage
    public let providerName: String
}

public enum TranslationServiceRouter {
    public static func detectLanguage(of text: String) -> (code: String, isChinese: Bool) {
        if let dominant = SmartContentDetector.dominantLanguage(of: text) {
            let code = dominant.rawValue
            let isCN = (dominant == .simplifiedChinese || dominant == .traditionalChinese || code.hasPrefix("zh"))
            return (code, isCN)
        }
        // Heuristic fallback if text is very short (1-2 characters)
        let hasCJK = text.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
        return (hasCJK ? "zh-Hans" : "en", hasCJK)
    }

    /// The language to read or translate `text` in when an engine must be told one. A word or two is too little to tell
    /// ("hotel" looks Indonesian), so an unsure guess becomes the user's own language in that script, else English.
    static func likelyLanguage(of text: String, preferredLanguages: [String] = Locale.preferredLanguages) -> Locale.Language {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        let best = recognizer.languageHypotheses(withMaximum: 1).first
        let isSure = (best?.value ?? 0) >= 0.9
        let detected = Locale.Language(identifier: best?.key.rawValue ?? detectLanguage(of: text).code)
        let own = preferredLanguages.map(Locale.Language.init(identifier:)).first {
            let sameLanguage = $0.languageCode == detected.languageCode, sameScript = $0.script == detected.script
            return isSure ? sameLanguage && sameScript : sameLanguage || sameScript
        }
        return own ?? (isSure || detected.script != .latin ? detected : Locale.Language(identifier: "en"))
    }

    /// `source`: what the user says the text is in, when the guess was wrong; `.auto` guesses, leaning towards `pair` for
    /// text too short to tell, because the guess decides which way to translate.
    public static func resolveEffectiveTarget(
        for text: String,
        requestedTarget: TranslationLanguage,
        pair: TranslationPair = TranslationPair(),
        source: TranslationLanguage = .auto
    ) -> (detectedCode: String, target: TranslationLanguage) {
        let language = source != .auto
            ? AppleTranslation.language(source)
            : likelyLanguage(of: String(text.prefix(4000)), preferredLanguages: [pair.first.rawValue, pair.second.rawValue])
        let base = language.languageCode?.identifier ?? "en"
        let code = base == "zh" ? "zh-" + (language.script?.identifier ?? "Hans") : base
        return (code, requestedTarget == .auto ? pair.target(forDetected: code) : requestedTarget)
    }

    /// `onPartial`: all the text so far, while an AI engine is still writing. Other engines answer in one piece.
    public static func translate(
        text: String,
        targetLanguage: TranslationLanguage,
        pair: TranslationPair = TranslationPair(),
        source: TranslationLanguage = .auto,
        provider: TranslationProviderConfig,
        preferredAIRoute: PreferredAIDefaultRoute = .autoCLI,
        cliConfigs: [CLIToolConfig],
        apiProviders: [APIProviderConfig],
        activeAPIProviderID: String,
        onPartial: (@Sendable (String) -> Void)? = nil
    ) async throws -> TranslationResult {
        guard provider.isEnabled else {
            throw NSError(domain: "PopAllInOne.Translate", code: 403, userInfo: [NSLocalizedDescriptionKey: L("Translation engine \"\(provider.displayName)\" is disabled. Enable it in Settings or switch to another engine.", "翻译引擎「\(provider.displayName)」当前已停用，请在设置中启用或切换其他引擎")])
        }
        guard provider.isConfigured(preferredAIRoute: preferredAIRoute, cliConfigs: cliConfigs, apiProviders: apiProviders, activeAPIProviderID: activeAPIProviderID) else {
            throw NSError(domain: "PopAllInOne.Translate", code: 428, userInfo: [NSLocalizedDescriptionKey: L("Translation engine \"\(provider.displayName)\" is not configured. Enter its endpoint, API key, or AI channel in Settings.", "翻译引擎「\(provider.displayName)」尚未完成配置，请先在设置中填写接口地址、密钥或 AI 通道")])
        }
        let resolved = resolveEffectiveTarget(for: text, requestedTarget: targetLanguage, pair: pair, source: source)
        let effTarget = resolved.target

        let output: String
        switch provider.kind {
        case .googleWeb:
            output = try await translateViaGoogleGTX(text: text, source: source, target: effTarget, baseURL: provider.endpointURL)

        case .apple:
            output = try await AppleTranslation.translate(text, from: Locale.Language(identifier: resolved.detectedCode), to: effTarget)

        case .deepL:
            output = try await translateViaDeepL(text: text, source: source, target: effTarget, provider: provider)

        case .customHTTP:
            output = try await translateViaCustomHTTP(text: text, fromCode: resolved.detectedCode, target: effTarget, provider: provider)

        case .aiChannel:
            output = try await translateViaAI(
                text: text,
                target: effTarget,
                // The local model only knows its own prompt; the others are told when the user corrected the source language.
                promptTemplate: source == .auto || provider.linkedModel == TranslationProviderConfig.hyMTModel ? provider.customPrompt
                    : L("The source text is in \(source.promptName).", "原文语言：\(source.promptName)。") + "\n" + provider.customPrompt,
                linkedAPI: provider.linkedAPI(in: apiProviders),
                preferredAIRoute: preferredAIRoute,
                cliConfigs: cliConfigs,
                apiProviders: apiProviders,
                activeAPIProviderID: activeAPIProviderID,
                onPartial: onPartial
            )
        }

        return TranslationResult(
            translatedText: output.trimmingCharacters(in: .whitespacesAndNewlines),
            detectedSourceCode: resolved.detectedCode,
            effectiveTarget: effTarget,
            providerName: provider.displayName
        )
    }

    /// The `translate_a/single?client=gtx` endpoint now answers 429 + a captcha page; the Chrome dictionary endpoint still serves.
    static let googleEndpoint = "https://clients5.google.com/translate_a/t"
    static let legacyGoogleEndpoint = "https://translate.googleapis.com/translate_a/single"

    private static func translateViaGoogleGTX(text: String, source: TranslationLanguage, target: TranslationLanguage, baseURL: String) async throws -> String {
        let base = (baseURL.isEmpty || baseURL == legacyGoogleEndpoint) ? googleEndpoint : baseURL
        var comps = URLComponents(string: base)
        comps?.queryItems = [
            URLQueryItem(name: "client", value: base == googleEndpoint ? "dict-chrome-ex" : "gtx"),
            URLQueryItem(name: "sl", value: source.rawValue),
            URLQueryItem(name: "tl", value: target.rawValue),
            URLQueryItem(name: "dt", value: "t")
        ]
        guard let url = comps?.url else { throw URLError(.badURL) }
        var req = URLRequest(url: url)
        req.httpMethod = "POST" // text in the body: long selections never hit URL length limits
        req.timeoutInterval = 15
        req.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let formAllowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        req.httpBody = Data("q=\(text.addingPercentEncoding(withAllowedCharacters: formAllowed) ?? text)".utf8)

        let (data, response) = try await URLSession.shared.data(for: req)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            let hint = http.statusCode == 429
                ? L(" (rate-limited by Google; try again later or switch to AI / DeepL)", "（请求过于频繁被 Google 限流，可稍后再试或切换 AI / DeepL）")
                : ""
            throw NSError(domain: "PopAllInOne.Translate", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: L("Google Translate returned HTTP \(http.statusCode)\(hint).", "Google 翻译服务返回 HTTP \(http.statusCode)\(hint)")])
        }
        guard let translated = parseGoogleResponse(data) else {
            throw NSError(domain: "PopAllInOne.Translate", code: 422, userInfo: [NSLocalizedDescriptionKey: L("Failed to parse Google Translate response.", "无法解析 Google 翻译返回内容")])
        }
        return translated
    }

    /// `[["译文","en"]]` (sl=auto) · `["译文"]` (fixed sl) · `[[["译","src",…],…],…]` (legacy gtx sentences).
    static func parseGoogleResponse(_ data: Data) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [Any], let first = root.first else { return nil }
        if let s = first as? String { return s }
        guard let inner = first as? [Any] else { return nil }
        if let s = inner.first as? String { return s }
        let segments = inner.compactMap { ($0 as? [Any])?.first as? String }
        return segments.isEmpty ? nil : segments.joined()
    }

    private static func translateViaDeepL(text: String, source: TranslationLanguage, target: TranslationLanguage, provider: TranslationProviderConfig) async throws -> String {
        if let bound = KeychainStore.boundHostMismatch(for: provider.id, destination: provider.endpointURL) {
            throw NSError(domain: "PopAllInOne.Translate", code: 401, userInfo: [NSLocalizedDescriptionKey: L("Credential for \(provider.displayName) is bound to \(bound). Re-save your DeepL Auth Key.", "\(provider.displayName) 的密钥只发往 \(bound)，请重新保存 DeepL Auth Key")])
        }
        guard let key = KeychainStore.readAPIKey(for: provider.id, destination: provider.endpointURL), !key.isEmpty else {
            throw NSError(domain: "PopAllInOne.Translate", code: 401, userInfo: [NSLocalizedDescriptionKey: L("Save a DeepL Auth Key for \(provider.displayName) in Settings › AI & Services › Translation first.", "请先在「设置 › AI 与服务 › 翻译引擎」为 \(provider.displayName) 保存 DeepL Auth Key")])
        }
        // Free keys end in ":fx" and only work on api-free; Pro keys only on api.deepl.com. Pick by key unless a custom endpoint is set.
        let freeEndpoint = "https://api-free.deepl.com/v2/translate"
        let proEndpoint = "https://api.deepl.com/v2/translate"
        var base = provider.endpointURL.isEmpty ? freeEndpoint : provider.endpointURL
        if base == freeEndpoint && !key.hasSuffix(":fx") {
            base = proEndpoint
        } else if base == proEndpoint && key.hasSuffix(":fx") {
            base = freeEndpoint
        }
        guard let url = URL(string: base) else { throw URLError(.badURL) }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 18
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("DeepL-Auth-Key \(key)", forHTTPHeaderField: "Authorization")
        var body: [String: Any] = ["text": [text], "target_lang": target.deepLCode]
        if source != .auto { body["source_lang"] = String(source.deepLCode.prefix(2)) } // sources have no script: ZH, EN…
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: req)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            let msg = String(data: data.prefix(300), encoding: .utf8) ?? ""
            throw NSError(domain: "PopAllInOne.Translate", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: L("DeepL request failed (HTTP \(http.statusCode)): \(msg)", "DeepL 请求失败 (HTTP \(http.statusCode))：\(msg)")])
        }
        let json = try JSONSerialization.jsonObject(with: data)
        let path = provider.responseJSONPath.isEmpty ? "translations[0].text" : provider.responseJSONPath
        guard let result = JSONPathExtractor.extractString(from: json, path: path) else {
            throw NSError(domain: "PopAllInOne.Translate", code: 422, userInfo: [NSLocalizedDescriptionKey: L("Failed to parse translation from DeepL response.", "未能从 DeepL 响应解析出译文")])
        }
        return result
    }

    private static func translateViaCustomHTTP(text: String, fromCode: String, target: TranslationLanguage, provider: TranslationProviderConfig) async throws -> String {
        guard let url = URL(string: provider.endpointURL.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            throw NSError(domain: "PopAllInOne.Translate", code: 400, userInfo: [NSLocalizedDescriptionKey: L("Invalid custom translation endpoint URL.", "自定义翻译 Endpoint URL 无效")])
        }
        let apiKey = KeychainStore.readAPIKey(for: provider.id, destination: provider.endpointURL) ?? ""
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 20

        let trimmedHeaders = provider.headersJSON.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedHeaders.isEmpty {
            guard let hData = trimmedHeaders.data(using: .utf8),
                  let hDict = try? JSONSerialization.jsonObject(with: hData) as? [String: String] else {
                throw NSError(domain: "PopAllInOne.Translate", code: 400, userInfo: [NSLocalizedDescriptionKey: L("Invalid headers JSON. Provide a valid key-value object.", "请求头 JSON 格式有误，需为有效的键值对对象")])
            }
            for (k, v) in hDict {
                req.setValue(v.replacingOccurrences(of: "{{api_key}}", with: apiKey), forHTTPHeaderField: k)
            }
        }
        if req.value(forHTTPHeaderField: "Content-Type") == nil {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }

        let escapedJSONText = jsonEscapeFragment(text)
        let body = provider.bodyTemplate
            .replacingOccurrences(of: "{{text}}", with: escapedJSONText)
            .replacingOccurrences(of: "{{from}}", with: fromCode)
            .replacingOccurrences(of: "{{to}}", with: target.rawValue)
            .replacingOccurrences(of: "{{api_key}}", with: apiKey)
        req.httpBody = body.data(using: .utf8)

        let (data, response) = try await URLSession.shared.data(for: req)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            let preview = String(data: data.prefix(300), encoding: .utf8) ?? ""
            throw NSError(domain: "PopAllInOne.Translate", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: L("\(provider.displayName) request failed (HTTP \(http.statusCode)): \(preview)", "\(provider.displayName) 请求失败 (HTTP \(http.statusCode))：\(preview)")])
        }
        if let json = try? JSONSerialization.jsonObject(with: data) {
            if let extracted = JSONPathExtractor.extractString(from: json, path: provider.responseJSONPath) {
                return extracted
            }
            let path = provider.responseJSONPath.trimmingCharacters(in: .whitespacesAndNewlines)
            if !path.isEmpty {
                let keys = (json as? [String: Any])?.keys.sorted().prefix(6).joined(separator: ", ") ?? ""
                let hint = keys.isEmpty ? "" : L(" (top-level keys: \(keys))", "（顶层字段：\(keys)）")
                throw NSError(domain: "PopAllInOne.Translate", code: 422, userInfo: [NSLocalizedDescriptionKey: L("JSON path \"\(path)\" not found in response\(hint).", "响应中未找到 JSON 路径「\(path)」\(hint)")])
            }
        }
        return String(data: data, encoding: .utf8) ?? ""
    }

    private static func translateViaAI(
        text: String,
        target: TranslationLanguage,
        promptTemplate: String,
        linkedAPI: APIProviderConfig?,
        preferredAIRoute: PreferredAIDefaultRoute,
        cliConfigs: [CLIToolConfig],
        apiProviders: [APIProviderConfig],
        activeAPIProviderID: String,
        onPartial: (@Sendable (String) -> Void)?
    ) async throws -> String {
        let prompt = promptTemplate
            .replacingOccurrences(of: "{{target_lang}}", with: target.promptName)
            .replacingOccurrences(of: "{{text}}", with: text)

        let collector = ProviderStringCollector()
        let onChunk: @Sendable (String) -> Void = { collector.append($0); onPartial?(collector.value) }
        if let linkedAPI {
            try await DirectAPIAIRunner.stream(provider: linkedAPI, messages: [("user", prompt)], imageURL: nil, onChunk: onChunk)
            return collector.value
        }
        try await runPreferredAI(
            prompt: prompt, route: preferredAIRoute, cliConfigs: cliConfigs, apiProviders: apiProviders, activeAPIProviderID: activeAPIProviderID, onChunk: onChunk
        )
        return collector.value
    }

    static func runPreferredAI(
        prompt: String,
        route: PreferredAIDefaultRoute,
        cliConfigs: [CLIToolConfig],
        apiProviders: [APIProviderConfig],
        activeAPIProviderID: String,
        onChunk: @escaping @Sendable (String) -> Void
    ) async throws {
        // Strictly honor the user's explicit preferred AI route without silently crossing between API and CLI channels!
        switch route {
        case .directAPI:
            guard let activeAPI = apiProviders.first(where: { $0.id == activeAPIProviderID }) else {
                throw NSError(domain: "PopAllInOne.Translate", code: 404, userInfo: [NSLocalizedDescriptionKey: L("Selected Direct AI API provider not found.", "未找到当前指定的直连 AI API 服务商")])
            }
            if activeAPI.requiresAPIKey && !KeychainStore.hasAPIKey(for: activeAPI.id) {
                throw NSError(domain: "PopAllInOne.Translate", code: 401, userInfo: [NSLocalizedDescriptionKey: L("Direct API provider \"\(activeAPI.displayName)\" has no saved API key and will not silently fall back to another channel.", "当前直连服务商「\(activeAPI.displayName)」尚未保存 API Key，不会自动切换至其他通道")])
            }
            try await DirectAPIAIRunner.stream(provider: activeAPI, messages: [("user", prompt)], imageURL: nil, onChunk: onChunk)

        case .autoCLI:
            if let enabledCLI = cliConfigs.first(where: { $0.isEnabled && LoginShellPathResolver.shared.resolveExecutable($0.executableNameOrPath) != nil }) {
                try await CLIAIRunner.streamHeadless(cli: enabledCLI, prompt: prompt, imageURL: nil, onChunk: onChunk)
                return
            }
            throw NSError(domain: "PopAllInOne.Translate", code: 404, userInfo: [NSLocalizedDescriptionKey: L("No enabled local AI CLI found. PopAllInOne will not silently fall back to a cloud API; enable a CLI or switch to Direct API.", "未检测到已启用的本机 AI CLI，不会自动转投第三方云端 API；请启用 CLI 或切换为「直连 API」策略")])

        case .desktopApp:
            throw NSError(domain: "PopAllInOne.Translate", code: 400, userInfo: [NSLocalizedDescriptionKey: L("Preferred AI channel is set to Desktop App, which cannot answer in the background. Set the AI channel to CLI / Direct API, or translate with another engine.", "当前 AI 首选策略为「桌面客户端」，无法在后台作答；请将 AI 策略改为 CLI / 直连 API，翻译也可改用其他引擎")])

        case .plugin:
            try await AppCoordinator.shared.askDefaultPluginAI(prompt, onChunk: onChunk)
        }
    }

    private static func jsonEscapeFragment(_ s: String) -> String {
        guard let encoded = try? JSONEncoder().encode(s),
              let str = String(data: encoded, encoding: .utf8),
              str.count >= 2 else {
            return s.replacingOccurrences(of: "\"", with: "\\\"")
        }
        return String(str.dropFirst().dropLast())
    }
}

// MARK: - 3. Editable Search Engine Providers (Web URL Templates + Search APIs)

public enum SearchEngineKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case webURL = "web_url"
    case firecrawl = "firecrawl"
    case tavily = "tavily"
    case exa = "exa"
    case braveAPI = "brave_api"
    case serper = "serper"
    case customHTTP = "custom_http"

    public var id: String { rawValue }

    public var isAPI: Bool { self != .webURL }

    public var shortLabel: String {
        switch self {
        case .webURL: return L("Web Browser", "网页打开")
        case .firecrawl: return "Firecrawl API"
        case .tavily: return "Tavily API"
        case .exa: return "Exa API"
        case .braveAPI: return "Brave API"
        case .serper: return "Serper API"
        case .customHTTP: return L("Custom API", "自定义 API")
        }
    }

    public var defaultEndpoint: String {
        switch self {
        case .webURL: return "https://www.google.com/search?q={{query}}"
        case .firecrawl: return "https://api.firecrawl.dev/v2/search"
        case .tavily: return "https://api.tavily.com/search"
        case .exa: return "https://api.exa.ai/search"
        case .braveAPI: return "https://api.search.brave.com/res/v1/web/search"
        case .serper: return "https://google.serper.dev/search"
        case .customHTTP: return ""
        }
    }

    public var apiKeyPlaceholder: String {
        switch self {
        case .webURL: return ""
        case .firecrawl: return L("Enter Firecrawl API Key (fc-…) to save in Keychain…", "输入 Firecrawl API Key (fc-...) 存入钥匙串…")
        case .tavily: return L("Enter Tavily API Key (tvly-…) to save in Keychain…", "输入 Tavily API Key (tvly-...) 存入钥匙串…")
        case .exa: return L("Enter Exa API Key to save in Keychain…", "输入 Exa API Key 存入钥匙串…")
        case .braveAPI: return L("Enter Brave Search Subscription Token to save in Keychain…", "输入 Brave Search Subscription Token 存入钥匙串…")
        case .serper: return L("Enter Serper API Key to save in Keychain…", "输入 Serper API Key 存入钥匙串…")
        case .customHTTP: return L("Optional; reference via {{api_key}} in templates…", "可选，模板中用 {{api_key}} 引用…")
        }
    }

    public var descriptionNote: String {
        switch self {
        case .webURL: return L("Open search results in your default browser.", "在默认浏览器打开搜索结果页")
        case .firecrawl: return L("AI web search and scraping with inline results and summaries (supports v2 / v1 and self-hosted).", "AI 网页搜索与抓取，原位浮窗展示结果与摘要（支持 v2 / v1 与自建节点）")
        case .tavily: return L("Real-time AI search API returning synthesized answers and source links.", "面向 AI 检索的实时搜索 API，支持直接返回要点总结与来源链接")
        case .exa: return L("Semantic neural search tailored for docs, papers, repositories, and highlighted snippets.", "语义神经搜索，适合找技术文档、论文、项目与精准片段高亮")
        case .braveAPI: return L("Independent Brave Web Search REST API, fast and tracker-free.", "独立索引的 Brave Web Search REST API，响应快、无追踪")
        case .serper: return L("Low-latency Google search API returning answer boxes and organic rankings.", "低延迟 Google 搜索结果 API，返回精选摘要与自然排名列表")
        case .customHTTP: return L("Connect any REST search endpoint (SearXNG, Jina, internal search) via POST or GET.", "接入任意 REST 搜索接口（如自建 SearXNG / Jina / 内部检索），支持 POST 或 GET")
        }
    }
}

public struct SearchEngineConfig: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var kind: SearchEngineKind
    /// For `.webURL`: URL template containing `{{query}}` (or `***`). For Search APIs: endpoint URL.
    public var urlTemplate: String
    public var symbolName: String
    public var isEnabled: Bool
    /// Max results requested from Search APIs (clamped to 1...20).
    public var maxResults: Int
    /// Whether this Search API requires a Keychain secret (can be disabled for local self-hosted instances).
    public var requiresAPIKey: Bool
    /// Custom HTTP API headers JSON (supports `{{api_key}}`).
    public var headersJSON: String
    /// Custom HTTP API POST body template (supports `{{query}}` and `{{api_key}}`). Leave empty to send GET.
    public var bodyTemplate: String
    /// Custom HTTP API JSON path to results array or text field (e.g. `results` or `data.web`).
    public var responseJSONPath: String

    public init(
        id: String = "search." + UUID().uuidString.prefix(8),
        name: String,
        kind: SearchEngineKind = .webURL,
        urlTemplate: String,
        symbolName: String = "magnifyingglass",
        isEnabled: Bool = true,
        maxResults: Int = 5,
        requiresAPIKey: Bool? = nil,
        headersJSON: String = "{\"Content-Type\": \"application/json\"}",
        bodyTemplate: String = "{\"query\": \"{{query}}\", \"limit\": 5}",
        responseJSONPath: String = "results"
    ) {
        self.id = String(id)
        self.name = name
        self.kind = kind
        self.urlTemplate = urlTemplate
        self.symbolName = symbolName
        self.isEnabled = isEnabled
        self.maxResults = max(1, min(20, maxResults))
        self.requiresAPIKey = requiresAPIKey ?? kind.isAPI
        self.headersJSON = headersJSON
        self.bodyTemplate = bodyTemplate
        self.responseJSONPath = responseJSONPath
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        kind = (try? c.decodeIfPresent(SearchEngineKind.self, forKey: .kind)) ?? .webURL
        urlTemplate = try c.decode(String.self, forKey: .urlTemplate)
        symbolName = (try? c.decodeIfPresent(String.self, forKey: .symbolName)) ?? "magnifyingglass"
        isEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .isEnabled)) ?? true
        let decodedLimit = (try? c.decodeIfPresent(Int.self, forKey: .maxResults)) ?? 5
        maxResults = max(1, min(20, decodedLimit))
        requiresAPIKey = (try? c.decodeIfPresent(Bool.self, forKey: .requiresAPIKey)) ?? kind.isAPI
        headersJSON = (try? c.decodeIfPresent(String.self, forKey: .headersJSON)) ?? "{\"Content-Type\": \"application/json\"}"
        bodyTemplate = (try? c.decodeIfPresent(String.self, forKey: .bodyTemplate)) ?? "{\"query\": \"{{query}}\", \"limit\": 5}"
        responseJSONPath = (try? c.decodeIfPresent(String.self, forKey: .responseJSONPath)) ?? "results"
    }

    public var isAPI: Bool { kind.isAPI }

    /// Whether this engine has the minimum settings needed to run.
    public var isConfigured: Bool {
        switch kind {
        case .webURL:
            return (urlTemplate.contains("{{query}}") || urlTemplate.contains("***"))
                && buildURL(for: "test").map { isHTTPURLString($0.absoluteString) } == true
        case .firecrawl, .tavily, .exa, .braveAPI, .serper:
            guard isHTTPURLString(urlTemplate) else { return false }
            if !requiresAPIKey { return true }
            return KeychainStore.hasAPIKey(for: id)
                && KeychainStore.boundHostMismatch(for: id, destination: urlTemplate) == nil
        case .customHTTP:
            let sampleURL = urlTemplate.replacingOccurrences(of: "{{query}}", with: "test").replacingOccurrences(of: "{{api_key}}", with: "k")
            guard isHTTPURLString(sampleURL) else { return false }
            let needsKey = requiresAPIKey || (urlTemplate + headersJSON + bodyTemplate).contains("{{api_key}}")
            if !needsKey { return true }
            return KeychainStore.hasAPIKey(for: id)
                && KeychainStore.boundHostMismatch(for: id, destination: sampleURL) == nil
        }
    }

    public var displayName: String {
        switch id {
        case "search.xiaohongshu" where name == "小红书" || name == "Xiaohongshu (RED)":
            return L("Xiaohongshu (RED)", "小红书")
        case "search.bilibili" where name == "哔哩哔哩" || name == "Bilibili":
            return L("Bilibili", "哔哩哔哩")
        case "search.baidu" where name == "百度搜索" || name == "Baidu":
            return L("Baidu", "百度搜索")
        case "search.bing" where name == "Bing 必应" || name == "Bing":
            return L("Bing", "Bing 必应")
        case "search.wikipedia" where name == "维基百科" || name == "Wikipedia":
            return L("Wikipedia", "维基百科")
        case "search.scholar" where name == "Google 学术" || name == "Google Scholar":
            return L("Google Scholar", "Google 学术")
        default:
            return name
        }
    }

    public var unconfiguredReason: String? {
        switch kind {
        case .webURL:
            return isConfigured ? nil : L("URL template must start with http:// or https:// and contain {{query}}.", "URL 模板需以 http:// 或 https:// 开头，并包含 {{query}}")
        case .firecrawl, .tavily, .exa, .braveAPI, .serper:
            if !isHTTPURLString(urlTemplate) { return L("Enter an endpoint URL starting with http:// or https://.", "请填写以 http:// 或 https:// 开头的接口地址") }
            if requiresAPIKey {
                if let bound = KeychainStore.boundHostMismatch(for: id, destination: urlTemplate) {
                    return L("Credential is bound to \(bound). Re-save the API key.", "密钥只发往 \(bound)，请重新保存 API Key")
                }
                if !KeychainStore.hasAPIKey(for: id) { return L("Save an API key first.", "请先保存 API Key") }
            }
            return nil
        case .customHTTP:
            let sampleURL = urlTemplate.replacingOccurrences(of: "{{query}}", with: "test").replacingOccurrences(of: "{{api_key}}", with: "k")
            if !isHTTPURLString(sampleURL) { return L("Enter an endpoint URL starting with http:// or https://.", "请填写以 http:// 或 https:// 开头的接口地址") }
            let needsKey = requiresAPIKey || (urlTemplate + headersJSON + bodyTemplate).contains("{{api_key}}")
            if needsKey {
                if let bound = KeychainStore.boundHostMismatch(for: id, destination: sampleURL) {
                    return L("Credential is bound to \(bound). Re-save the API key.", "密钥只发往 \(bound)，请重新保存 API Key")
                }
                if !KeychainStore.hasAPIKey(for: id) { return L("Save an API key first.", "请先保存 API Key") }
            }
            return nil
        }
    }

    /// Enabled and configured: the only engines offered or launched.
    public var isUsable: Bool { isEnabled && isConfigured }

    public func buildURL(for query: String) -> URL? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        // Encode query parameter value strictly so reserved delimiters (`+`, `&`, `=`, `#`, `?`) in queries like `C++` or `AT&T` never corrupt the URL!
        let queryValueAllowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: queryValueAllowed) ?? trimmed
        let rendered: String
        if urlTemplate.contains("{{query}}") {
            rendered = urlTemplate.replacingOccurrences(of: "{{query}}", with: encoded)
        } else if urlTemplate.contains("***") {
            rendered = urlTemplate.replacingOccurrences(of: "***", with: encoded)
        } else {
            rendered = urlTemplate + encoded
        }
        return URL(string: rendered)
    }

    public static var defaultWebEngines: [SearchEngineConfig] {
        [
            SearchEngineConfig(id: "search.google", name: "Google", urlTemplate: "https://www.google.com/search?q={{query}}", symbolName: "magnifyingglass"),
            SearchEngineConfig(id: "search.perplexity", name: "Perplexity AI", urlTemplate: "https://www.perplexity.ai/search?q={{query}}", symbolName: "sparkles"),
            SearchEngineConfig(id: "search.github", name: "GitHub", urlTemplate: "https://github.com/search?q={{query}}", symbolName: "chevron.left.forwardslash.chevron.right"),
            SearchEngineConfig(id: "search.youtube", name: "YouTube", urlTemplate: "https://www.youtube.com/results?search_query={{query}}", symbolName: "play.rectangle"),
            SearchEngineConfig(id: "search.x", name: "X (Twitter)", urlTemplate: "https://x.com/search?q={{query}}", symbolName: "bubble.left.and.bubble.right"),
            SearchEngineConfig(id: "search.reddit", name: "Reddit", urlTemplate: "https://www.reddit.com/search/?q={{query}}", symbolName: "text.bubble"),
            SearchEngineConfig(id: "search.xiaohongshu", name: L("Xiaohongshu (RED)", "小红书"), urlTemplate: "https://www.xiaohongshu.com/search_result?keyword={{query}}", symbolName: "flame"),
            SearchEngineConfig(id: "search.bilibili", name: L("Bilibili", "哔哩哔哩"), urlTemplate: "https://search.bilibili.com/all?keyword={{query}}", symbolName: "play.tv"),
            SearchEngineConfig(id: "search.baidu", name: L("Baidu", "百度搜索"), urlTemplate: "https://www.baidu.com/s?wd={{query}}", symbolName: "globe"),
            SearchEngineConfig(id: "search.bing", name: L("Bing", "Bing 必应"), urlTemplate: "https://www.bing.com/search?q={{query}}", symbolName: "magnifyingglass"),
            SearchEngineConfig(id: "search.duckduckgo", name: "DuckDuckGo", urlTemplate: "https://duckduckgo.com/?q={{query}}", symbolName: "shield"),
            SearchEngineConfig(id: "search.wikipedia", name: L("Wikipedia", "维基百科"), urlTemplate: L("https://en.wikipedia.org/w/index.php?search={{query}}", "https://zh.wikipedia.org/w/index.php?search={{query}}"), symbolName: "book"),
            SearchEngineConfig(id: "search.scholar", name: L("Google Scholar", "Google 学术"), urlTemplate: "https://scholar.google.com/scholar?q={{query}}", symbolName: "graduationcap", isEnabled: false)
        ]
    }

    public static let defaultAPIEngines: [SearchEngineConfig] = [
        SearchEngineConfig(
            id: "search.api.firecrawl",
            name: "Firecrawl Search",
            kind: .firecrawl,
            urlTemplate: SearchEngineKind.firecrawl.defaultEndpoint,
            symbolName: "flame",
            isEnabled: false,
            maxResults: 5,
            requiresAPIKey: true
        ),
        SearchEngineConfig(
            id: "search.api.tavily",
            name: "Tavily Search",
            kind: .tavily,
            urlTemplate: SearchEngineKind.tavily.defaultEndpoint,
            symbolName: "sparkles",
            isEnabled: false,
            maxResults: 5,
            requiresAPIKey: true
        ),
        SearchEngineConfig(
            id: "search.api.exa",
            name: "Exa Search",
            kind: .exa,
            urlTemplate: SearchEngineKind.exa.defaultEndpoint,
            symbolName: "globe",
            isEnabled: false,
            maxResults: 5,
            requiresAPIKey: true
        ),
        SearchEngineConfig(
            id: "search.api.brave",
            name: "Brave Search API",
            kind: .braveAPI,
            urlTemplate: SearchEngineKind.braveAPI.defaultEndpoint,
            symbolName: "shield",
            isEnabled: false,
            maxResults: 5,
            requiresAPIKey: true
        ),
        SearchEngineConfig(
            id: "search.api.serper",
            name: "Serper (Google API)",
            kind: .serper,
            urlTemplate: SearchEngineKind.serper.defaultEndpoint,
            symbolName: "magnifyingglass",
            isEnabled: false,
            maxResults: 5,
            requiresAPIKey: true
        )
    ]

    public static var defaultEngines: [SearchEngineConfig] { defaultWebEngines + defaultAPIEngines }
}

public struct SearchResultItem: Equatable, Sendable {
    public let title: String
    public let url: String
    public let snippet: String

    public init(title: String, url: String, snippet: String) {
        self.title = title
        self.url = url
        self.snippet = snippet
    }
}

public struct SearchAPIResponse: Equatable, Sendable {
    public let query: String
    public let providerName: String
    public let summaryAnswer: String?
    public let items: [SearchResultItem]

    public init(query: String, providerName: String, summaryAnswer: String? = nil, items: [SearchResultItem]) {
        self.query = query
        self.providerName = providerName
        self.summaryAnswer = summaryAnswer
        self.items = items
    }

    public var markdownDocument: String {
        var sections: [String] = []
        if let answer = summaryAnswer?.trimmingCharacters(in: .whitespacesAndNewlines), !answer.isEmpty {
            sections.append("### \(L("Summary", "摘要"))\n\(answer)")
        }
        if items.isEmpty {
            if sections.isEmpty {
                return L("No search results found for \"\(query)\".", "未找到与「\(query)」相关的搜索结果。")
            }
            return sections.joined(separator: "\n\n---\n\n")
        }
        var lines: [String] = []
        for (idx, item) in items.enumerated() {
            let safeTitle = item.title
                .replacingOccurrences(of: "[", with: "(")
                .replacingOccurrences(of: "]", with: ")")
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let displayTitle = safeTitle.isEmpty ? item.url : safeTitle
            let header: String
            if isHTTPURLString(item.url) {
                let host = URL(string: item.url)?.host ?? ""
                let safeURL = item.url
                    .replacingOccurrences(of: " ", with: "%20")
                    .replacingOccurrences(of: "(", with: "%28")
                    .replacingOccurrences(of: ")", with: "%29")
                header = "\(idx + 1). [\(displayTitle)](\(safeURL))" + (host.isEmpty ? "" : " · `\(host)`")
            } else {
                header = "\(idx + 1). **\(displayTitle)**"
            }
            let snippet = item.snippet
                .replacingOccurrences(of: "\r\n", with: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if snippet.isEmpty {
                lines.append(header)
            } else {
                let clipped = snippet.count > 280 ? String(snippet.prefix(280)) + "…" : snippet
                lines.append("\(header)\n\(clipped)")
            }
        }
        sections.append(lines.joined(separator: "\n\n"))
        return sections.joined(separator: "\n\n---\n\n")
    }
}

public enum SearchServiceRouter {
    public static func search(query: String, engine: SearchEngineConfig) async throws -> SearchAPIResponse {
        let cleaned = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else {
            throw NSError(domain: "PopAllInOne.Search", code: 400, userInfo: [NSLocalizedDescriptionKey: L("Search query cannot be empty.", "搜索词不能为空")])
        }
        guard engine.isAPI else {
            throw NSError(domain: "PopAllInOne.Search", code: 400, userInfo: [NSLocalizedDescriptionKey: L("\"\(engine.displayName)\" is a web search engine. Open it in a browser instead.", "「\(engine.displayName)」是网页搜索引擎，请使用浏览器打开")])
        }
        if let reason = engine.unconfiguredReason {
            throw NSError(domain: "PopAllInOne.Search", code: 428, userInfo: [NSLocalizedDescriptionKey: L("\"\(engine.displayName)\": \(reason)", "「\(engine.displayName)」\(reason)")])
        }
        let dest = engine.urlTemplate
            .replacingOccurrences(of: "{{query}}", with: "test")
            .replacingOccurrences(of: "{{api_key}}", with: "k")
        let apiKey = KeychainStore.readAPIKey(for: engine.id, destination: dest) ?? ""
        let limit = max(1, min(20, engine.maxResults))

        switch engine.kind {
        case .webURL:
            throw NSError(domain: "PopAllInOne.Search", code: 400, userInfo: [NSLocalizedDescriptionKey: L("Not a Search API engine.", "非搜索 API 引擎")])
        case .firecrawl:
            return try await runFirecrawl(query: cleaned, limit: limit, apiKey: apiKey, engine: engine)
        case .tavily:
            return try await runTavily(query: cleaned, limit: limit, apiKey: apiKey, engine: engine)
        case .exa:
            return try await runExa(query: cleaned, limit: limit, apiKey: apiKey, engine: engine)
        case .braveAPI:
            return try await runBrave(query: cleaned, limit: limit, apiKey: apiKey, engine: engine)
        case .serper:
            return try await runSerper(query: cleaned, limit: limit, apiKey: apiKey, engine: engine)
        case .customHTTP:
            return try await runCustomHTTP(query: cleaned, apiKey: apiKey, engine: engine)
        }
    }

    public static func testConnection(engine: SearchEngineConfig) async -> Result<String, Error> {
        let start = ProcessInfo.processInfo.systemUptime
        do {
            let res = try await search(query: "Swift macOS", engine: engine)
            let ms = Int((ProcessInfo.processInfo.systemUptime - start) * 1000)
            if let first = res.items.first {
                let preview = first.title.count > 36 ? String(first.title.prefix(36)) + "…" : first.title
                return .success(L("Connected (\(ms) ms): \(res.items.count) results, first \"\(preview)\"", "连接成功 (\(ms) ms)：返回 \(res.items.count) 条结果，首条「\(preview)」"))
            }
            if let ans = res.summaryAnswer, !ans.isEmpty {
                let preview = ans.count > 40 ? String(ans.prefix(40)) + "…" : ans
                return .success(L("Connected (\(ms) ms): \(preview)", "连接成功 (\(ms) ms)：\(preview)"))
            }
            return .success(L("Connected (\(ms) ms), 0 results returned for test query", "连接成功 (\(ms) ms)，本次查询返回 0 条结果"))
        } catch {
            return .failure(error)
        }
    }

    // MARK: - Provider Runners

    private static func performJSONRequest(_ req: URLRequest, providerName: String) async throws -> Data {
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await URLSession.shared.data(for: req)
        } catch let error as URLError where [.cannotConnectToHost, .cannotFindHost, .networkConnectionLost].contains(error.code) {
            throw NSError(domain: "PopAllInOne.Search", code: error.errorCode, userInfo: [NSLocalizedDescriptionKey: L("Cannot reach \(providerName). Check your network, proxy, or endpoint URL.", "连不上 \(providerName)，请检查网络、代理或接口地址")])
        }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            var detail = String(data: data.prefix(320), encoding: .utf8) ?? ""
            if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                if let msg = (json["error"] as? [String: Any])?["message"] as? String {
                    detail = msg
                } else if let msg = json["error"] as? String {
                    detail = msg
                } else if let msg = json["message"] as? String {
                    detail = msg
                } else if let msg = (json["detail"] as? [String: Any])?["error"] as? String {
                    detail = msg
                } else if let msg = json["detail"] as? String {
                    detail = msg
                }
            }
            throw NSError(domain: "PopAllInOne.Search", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: L("\(providerName) request failed (HTTP \(http.statusCode)): \(detail)", "\(providerName) 请求失败 (HTTP \(http.statusCode))：\(detail)")])
        }
        return data
    }

    private static func runFirecrawl(query: String, limit: Int, apiKey: String, engine: SearchEngineConfig) async throws -> SearchAPIResponse {
        guard let url = URL(string: engine.urlTemplate.trimmingCharacters(in: .whitespacesAndNewlines)) else { throw URLError(.badURL) }
        var req = URLRequest(url: url, timeoutInterval: 25)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !apiKey.isEmpty { req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization") }
        req.httpBody = try JSONSerialization.data(withJSONObject: ["query": query, "limit": limit])
        let data = try await performJSONRequest(req, providerName: engine.name)
        return try parseFirecrawlResponse(data, query: query, providerName: engine.name)
    }

    private static func runTavily(query: String, limit: Int, apiKey: String, engine: SearchEngineConfig) async throws -> SearchAPIResponse {
        guard let url = URL(string: engine.urlTemplate.trimmingCharacters(in: .whitespacesAndNewlines)) else { throw URLError(.badURL) }
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !apiKey.isEmpty { req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization") }
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "query": query,
            "search_depth": "basic",
            "max_results": limit,
            "include_answer": true
        ])
        let data = try await performJSONRequest(req, providerName: engine.name)
        return try parseTavilyResponse(data, query: query, providerName: engine.name)
    }

    private static func runExa(query: String, limit: Int, apiKey: String, engine: SearchEngineConfig) async throws -> SearchAPIResponse {
        guard let url = URL(string: engine.urlTemplate.trimmingCharacters(in: .whitespacesAndNewlines)) else { throw URLError(.badURL) }
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !apiKey.isEmpty { req.setValue(apiKey, forHTTPHeaderField: "x-api-key") }
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "query": query,
            "type": "auto",
            "numResults": limit,
            "contents": ["highlights": true]
        ])
        let data = try await performJSONRequest(req, providerName: engine.name)
        return try parseExaResponse(data, query: query, providerName: engine.name)
    }

    private static func runBrave(query: String, limit: Int, apiKey: String, engine: SearchEngineConfig) async throws -> SearchAPIResponse {
        var comps = URLComponents(string: engine.urlTemplate.trimmingCharacters(in: .whitespacesAndNewlines))
        var qItems = comps?.queryItems ?? []
        qItems.removeAll { $0.name == "q" || $0.name == "count" }
        qItems.append(URLQueryItem(name: "q", value: query))
        qItems.append(URLQueryItem(name: "count", value: "\(limit)"))
        comps?.queryItems = qItems
        guard let url = comps?.url else { throw URLError(.badURL) }
        var req = URLRequest(url: url, timeoutInterval: 18)
        req.httpMethod = "GET"
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if !apiKey.isEmpty { req.setValue(apiKey, forHTTPHeaderField: "X-Subscription-Token") }
        let data = try await performJSONRequest(req, providerName: engine.name)
        return try parseBraveResponse(data, query: query, providerName: engine.name)
    }

    private static func runSerper(query: String, limit: Int, apiKey: String, engine: SearchEngineConfig) async throws -> SearchAPIResponse {
        guard let url = URL(string: engine.urlTemplate.trimmingCharacters(in: .whitespacesAndNewlines)) else { throw URLError(.badURL) }
        var req = URLRequest(url: url, timeoutInterval: 18)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !apiKey.isEmpty { req.setValue(apiKey, forHTTPHeaderField: "X-API-KEY") }
        req.httpBody = try JSONSerialization.data(withJSONObject: ["q": query, "num": limit])
        let data = try await performJSONRequest(req, providerName: engine.name)
        return try parseSerperResponse(data, query: query, providerName: engine.name)
    }

    private static func runCustomHTTP(query: String, apiKey: String, engine: SearchEngineConfig) async throws -> SearchAPIResponse {
        let queryAllowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        let encodedQuery = query.addingPercentEncoding(withAllowedCharacters: queryAllowed) ?? query
        let renderedURL = engine.urlTemplate
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "{{query}}", with: encodedQuery)
            .replacingOccurrences(of: "{{api_key}}", with: apiKey)
        guard let url = URL(string: renderedURL), isHTTPURLString(renderedURL) else {
            throw NSError(domain: "PopAllInOne.Search", code: 400, userInfo: [NSLocalizedDescriptionKey: L("Invalid custom Search API URL.", "自定义搜索 API 地址无效")])
        }
        var req = URLRequest(url: url, timeoutInterval: 22)
        let trimmedBody = engine.bodyTemplate.trimmingCharacters(in: .whitespacesAndNewlines)
        req.httpMethod = trimmedBody.isEmpty ? "GET" : "POST"

        let trimmedHeaders = engine.headersJSON.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedHeaders.isEmpty {
            guard let hData = trimmedHeaders.data(using: .utf8),
                  let hDict = try? JSONSerialization.jsonObject(with: hData) as? [String: String] else {
                throw NSError(domain: "PopAllInOne.Search", code: 400, userInfo: [NSLocalizedDescriptionKey: L("Invalid headers JSON. Provide a valid key-value object.", "请求头 JSON 格式有误，需为有效的键值对对象")])
            }
            for (k, v) in hDict {
                req.setValue(v.replacingOccurrences(of: "{{api_key}}", with: apiKey), forHTTPHeaderField: k)
            }
        }
        if !trimmedBody.isEmpty {
            if req.value(forHTTPHeaderField: "Content-Type") == nil {
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            }
            let escapedQuery = jsonEscapeQuery(query)
            let body = trimmedBody
                .replacingOccurrences(of: "{{query}}", with: escapedQuery)
                .replacingOccurrences(of: "{{api_key}}", with: apiKey)
            req.httpBody = body.data(using: .utf8)
        }
        let data = try await performJSONRequest(req, providerName: engine.name)
        return try parseCustomHTTPResponse(data, query: query, path: engine.responseJSONPath, providerName: engine.name)
    }

    // MARK: - Response Parsers (Unit-Testable)

    /// Supports both Firecrawl v2 (`data.web[]`) and v1 (`data[]`).
    public static func parseFirecrawlResponse(_ data: Data, query: String, providerName: String = "Firecrawl Search") throws -> SearchAPIResponse {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(domain: "PopAllInOne.Search", code: 422, userInfo: [NSLocalizedDescriptionKey: L("Failed to parse JSON returned by Firecrawl.", "无法解析 Firecrawl 返回的 JSON")])
        }
        if let ok = root["success"] as? Bool, !ok {
            let err = (root["error"] as? String) ?? L("Firecrawl returned a failure status.", "Firecrawl 返回失败状态")
            throw NSError(domain: "PopAllInOne.Search", code: 422, userInfo: [NSLocalizedDescriptionKey: err])
        }
        let rawList: [[String: Any]]
        if let dataObj = root["data"] as? [String: Any] {
            let web = (dataObj["web"] as? [[String: Any]]) ?? []
            let news = (dataObj["news"] as? [[String: Any]]) ?? []
            rawList = !web.isEmpty ? web : news
        } else if let arr = root["data"] as? [[String: Any]] {
            rawList = arr
        } else {
            rawList = []
        }
        let items: [SearchResultItem] = rawList.compactMap { entry in
            let meta = entry["metadata"] as? [String: Any]
            let url = (entry["url"] as? String) ?? (meta?["sourceURL"] as? String) ?? ""
            let title = (entry["title"] as? String) ?? (meta?["title"] as? String) ?? url
            let desc = (entry["description"] as? String)
                ?? (meta?["description"] as? String)
                ?? (entry["markdown"] as? String).map { String($0.prefix(260)) }
                ?? ""
            guard !title.isEmpty || !url.isEmpty else { return nil }
            return SearchResultItem(title: title, url: url, snippet: desc)
        }
        return SearchAPIResponse(query: query, providerName: providerName, items: items)
    }

    public static func parseTavilyResponse(_ data: Data, query: String, providerName: String = "Tavily Search") throws -> SearchAPIResponse {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(domain: "PopAllInOne.Search", code: 422, userInfo: [NSLocalizedDescriptionKey: L("Failed to parse JSON returned by Tavily.", "无法解析 Tavily 返回的 JSON")])
        }
        let answer = root["answer"] as? String
        let rawList = (root["results"] as? [[String: Any]]) ?? []
        let items: [SearchResultItem] = rawList.compactMap { entry in
            let url = (entry["url"] as? String) ?? ""
            let title = (entry["title"] as? String) ?? url
            let content = (entry["content"] as? String) ?? ""
            guard !title.isEmpty || !url.isEmpty else { return nil }
            return SearchResultItem(title: title, url: url, snippet: content)
        }
        return SearchAPIResponse(query: query, providerName: providerName, summaryAnswer: answer, items: items)
    }

    public static func parseExaResponse(_ data: Data, query: String, providerName: String = "Exa Search") throws -> SearchAPIResponse {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(domain: "PopAllInOne.Search", code: 422, userInfo: [NSLocalizedDescriptionKey: L("Failed to parse JSON returned by Exa.", "无法解析 Exa 返回的 JSON")])
        }
        let rawList = (root["results"] as? [[String: Any]]) ?? []
        let items: [SearchResultItem] = rawList.compactMap { entry in
            let url = (entry["url"] as? String) ?? ""
            let title = (entry["title"] as? String) ?? url
            let highlights = (entry["highlights"] as? [String])?.joined(separator: " … ")
            let snippet = (highlights?.isEmpty == false ? highlights : nil)
                ?? (entry["summary"] as? String)
                ?? (entry["text"] as? String).map { String($0.prefix(260)) }
                ?? ""
            guard !title.isEmpty || !url.isEmpty else { return nil }
            return SearchResultItem(title: title, url: url, snippet: snippet)
        }
        return SearchAPIResponse(query: query, providerName: providerName, items: items)
    }

    public static func parseBraveResponse(_ data: Data, query: String, providerName: String = "Brave Search API") throws -> SearchAPIResponse {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(domain: "PopAllInOne.Search", code: 422, userInfo: [NSLocalizedDescriptionKey: L("Failed to parse JSON returned by Brave Search.", "无法解析 Brave Search 返回的 JSON")])
        }
        let webObj = root["web"] as? [String: Any]
        let rawList = (webObj?["results"] as? [[String: Any]]) ?? []
        let items: [SearchResultItem] = rawList.compactMap { entry in
            let url = (entry["url"] as? String) ?? ""
            let title = (entry["title"] as? String) ?? url
            let desc = (entry["description"] as? String)
                ?? (entry["extra_snippets"] as? [String])?.first
                ?? ""
            guard !title.isEmpty || !url.isEmpty else { return nil }
            return SearchResultItem(title: title, url: url, snippet: desc)
        }
        return SearchAPIResponse(query: query, providerName: providerName, items: items)
    }

    public static func parseSerperResponse(_ data: Data, query: String, providerName: String = "Serper") throws -> SearchAPIResponse {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(domain: "PopAllInOne.Search", code: 422, userInfo: [NSLocalizedDescriptionKey: L("Failed to parse JSON returned by Serper.", "无法解析 Serper 返回的 JSON")])
        }
        let answerBox = root["answerBox"] as? [String: Any]
        let kg = root["knowledgeGraph"] as? [String: Any]
        let answer = (answerBox?["answer"] as? String)
            ?? (answerBox?["snippet"] as? String)
            ?? (kg?["description"] as? String)
        let rawList = (root["organic"] as? [[String: Any]]) ?? []
        let items: [SearchResultItem] = rawList.compactMap { entry in
            let url = (entry["link"] as? String) ?? (entry["url"] as? String) ?? ""
            let title = (entry["title"] as? String) ?? url
            let snippet = (entry["snippet"] as? String) ?? ""
            guard !title.isEmpty || !url.isEmpty else { return nil }
            return SearchResultItem(title: title, url: url, snippet: snippet)
        }
        return SearchAPIResponse(query: query, providerName: providerName, summaryAnswer: answer, items: items)
    }

    public static func parseCustomHTTPResponse(_ data: Data, query: String, path: String, providerName: String) throws -> SearchAPIResponse {
        guard let json = try? JSONSerialization.jsonObject(with: data) else {
            let raw = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return SearchAPIResponse(query: query, providerName: providerName, summaryAnswer: raw.isEmpty ? nil : raw, items: [])
        }
        let trimmedPath = path.trimmingCharacters(in: .whitespacesAndNewlines)
        if let targetArr = lookupObjectArray(in: json, path: trimmedPath) {
            let items: [SearchResultItem] = targetArr.compactMap { entry in
                let url = (entry["url"] as? String) ?? (entry["link"] as? String) ?? (entry["href"] as? String) ?? ""
                let title = (entry["title"] as? String) ?? (entry["name"] as? String) ?? url
                let snippet = (entry["snippet"] as? String)
                    ?? (entry["description"] as? String)
                    ?? (entry["content"] as? String)
                    ?? (entry["text"] as? String)
                    ?? ""
                guard !title.isEmpty || !url.isEmpty else { return nil }
                return SearchResultItem(title: title, url: url, snippet: snippet)
            }
            return SearchAPIResponse(query: query, providerName: providerName, items: items)
        }
        if let extracted = JSONPathExtractor.extractString(from: json, path: trimmedPath) {
            return SearchAPIResponse(query: query, providerName: providerName, summaryAnswer: extracted, items: [])
        }
        if !trimmedPath.isEmpty {
            let keys = (json as? [String: Any])?.keys.sorted().prefix(6).joined(separator: ", ") ?? ""
            let hint = keys.isEmpty ? "" : L(" (top-level keys: \(keys))", "（顶层字段：\(keys)）")
            throw NSError(domain: "PopAllInOne.Search", code: 422, userInfo: [NSLocalizedDescriptionKey: L("JSON path \"\(trimmedPath)\" not found in response\(hint).", "响应中未找到 JSON 路径「\(trimmedPath)」\(hint)")])
        }
        let fallback = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return SearchAPIResponse(query: query, providerName: providerName, summaryAnswer: fallback, items: [])
    }

    private static func lookupObjectArray(in json: Any, path: String) -> [[String: Any]]? {
        if path.isEmpty { return json as? [[String: Any]] }
        var cursor: Any = json
        for part in path.split(separator: ".").map(String.init) {
            if let dict = cursor as? [String: Any], let next = dict[part] {
                cursor = next
            } else {
                return nil
            }
        }
        return cursor as? [[String: Any]]
    }

    private static func jsonEscapeQuery(_ s: String) -> String {
        guard let encoded = try? JSONEncoder().encode(s),
              let str = String(data: encoded, encoding: .utf8),
              str.count >= 2 else {
            return s.replacingOccurrences(of: "\"", with: "\\\"")
        }
        return String(str.dropFirst().dropLast())
    }
}

// MARK: - 4. Custom Desktop App / Web AI Target Config

public struct CustomDesktopAITargetConfig: Codable, Identifiable, Equatable {
    public var id: String
    public var name: String
    public var bundleID: String
    public var webURL: String
    public var isEnabled: Bool

    public init(
        id: String = "custom_app." + UUID().uuidString.prefix(8),
        name: String,
        bundleID: String = "",
        webURL: String = "",
        isEnabled: Bool = true
    ) {
        self.id = String(id)
        self.name = name
        self.bundleID = bundleID
        self.webURL = webURL
        self.isEnabled = isEnabled
    }
}

// MARK: - 5. Editable Speech / TTS Service Providers

public enum TTSProviderKind: String, Codable, CaseIterable, Identifiable {
    case systemVoice = "system_voice"
    case openAICompatible = "openai_compatible"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .systemVoice: return L("macOS System Voice (Offline)", "macOS 系统语音朗读（离线）")
        case .openAICompatible: return L("OpenAI-Compatible Speech API (/audio/speech)", "OpenAI 兼容语音合成 API (/audio/speech)")
        }
    }
}

public struct TTSProviderConfig: Codable, Identifiable, Equatable {
    public var id: String
    public var name: String
    public var kind: TTSProviderKind
    public var voiceIdentifier: String
    public var speechRate: Double
    public var endpointURL: String
    public var model: String
    public var voiceName: String
    public var requiresAPIKey: Bool

    public init(
        id: String = "tts." + UUID().uuidString.prefix(8),
        name: String,
        kind: TTSProviderKind,
        voiceIdentifier: String = "",
        speechRate: Double = 0.50,
        endpointURL: String = "https://api.openai.com/v1/audio/speech",
        model: String = "gpt-4o-mini-tts",
        voiceName: String = "alloy",
        requiresAPIKey: Bool? = nil
    ) {
        self.id = String(id)
        self.name = name
        self.kind = kind
        self.voiceIdentifier = voiceIdentifier
        self.speechRate = speechRate
        self.endpointURL = endpointURL
        self.model = model
        self.voiceName = voiceName
        self.requiresAPIKey = requiresAPIKey ?? (kind == .openAICompatible)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        kind = try c.decode(TTSProviderKind.self, forKey: .kind)
        voiceIdentifier = (try? c.decodeIfPresent(String.self, forKey: .voiceIdentifier)) ?? ""
        speechRate = (try? c.decodeIfPresent(Double.self, forKey: .speechRate)) ?? 0.50
        endpointURL = (try? c.decodeIfPresent(String.self, forKey: .endpointURL)) ?? "https://api.openai.com/v1/audio/speech"
        model = (try? c.decodeIfPresent(String.self, forKey: .model)) ?? "gpt-4o-mini-tts"
        voiceName = (try? c.decodeIfPresent(String.self, forKey: .voiceName)) ?? "alloy"
        requiresAPIKey = (try? c.decodeIfPresent(Bool.self, forKey: .requiresAPIKey)) ?? (kind == .openAICompatible)
    }

    /// `voiceName` is one voice, or one per language for models whose voices speak a single one: "af_heart, zh=zf_xiaobei".
    func voiceName(for text: String) -> String {
        let entries = voiceName.split(separator: ",").map { $0.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) } }
        let language = TranslationServiceRouter.likelyLanguage(of: text).languageCode?.identifier
        return entries.first { $0.count == 2 && $0[0].lowercased() == language }?[1] ?? entries.first { $0.count == 1 && !$0[0].isEmpty }?[0] ?? "alloy"
    }

    public var isConfigured: Bool {
        switch kind {
        case .systemVoice:
            return true
        case .openAICompatible:
            guard isHTTPURLString(endpointURL),
                  !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return false
            }
            if !requiresAPIKey { return true }
            return KeychainStore.hasAPIKey(for: id)
                && KeychainStore.boundHostMismatch(for: id, destination: endpointURL) == nil
        }
    }

    public var displayName: String {
        switch id {
        case "tts.system" where name == "macOS 系统语音" || name == "macOS System Voice":
            return L("macOS System Voice", "macOS 系统语音")
        case "tts.kokoro" where name == "Kokoro 本地语音" || name == "Kokoro (Local)":
            return L("Kokoro (Local)", "Kokoro 本地语音")
        default:
            return name
        }
    }

    public var unconfiguredReason: String? {
        switch kind {
        case .systemVoice:
            return nil
        case .openAICompatible:
            if !isHTTPURLString(endpointURL) { return L("Enter a speech endpoint URL starting with http:// or https://.", "请填写以 http:// 或 https:// 开头的语音接口地址") }
            if model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return L("Enter a speech model name.", "请填写语音模型名") }
            if requiresAPIKey {
                if let bound = KeychainStore.boundHostMismatch(for: id, destination: endpointURL) {
                    return L("Credential is bound to \(bound). Re-save the credential.", "密钥只发往 \(bound)，请重新保存密钥")
                }
                if !KeychainStore.hasAPIKey(for: id) { return L("No API key saved yet.", "尚未保存 API Key") }
            }
            return nil
        }
    }

    public static var defaultProviders: [TTSProviderConfig] {
        [
            TTSProviderConfig(
                id: "tts.system",
                name: L("macOS System Voice", "macOS 系统语音"),
                kind: .systemVoice,
                voiceIdentifier: "",
                speechRate: 0.50,
                requiresAPIKey: false
            ),
            // Kokoro-FastAPI's default address. Each of its voices speaks one language.
            TTSProviderConfig(
                id: "tts.kokoro",
                name: L("Kokoro (Local)", "Kokoro 本地语音"),
                kind: .openAICompatible,
                endpointURL: "http://127.0.0.1:8880/v1/audio/speech",
                model: "kokoro",
                voiceName: "af_heart, zh=zf_xiaobei, ja=jf_alpha",
                requiresAPIKey: false
            )
        ]
    }
}

extension [TTSProviderConfig] {
    /// OpenAI shuts every model of its speech endpoint down on 2027-01-06 and offers no other for it, so its old preset
    /// goes, unless the user reads with it now. Another address behind the same entry stays.
    func droppingRetiredOpenAIPreset(activeID: String) -> Self {
        filter { $0.id != "tts.openai" || $0.id == activeID || URL(string: $0.endpointURL)?.host != "api.openai.com" }
    }
}

@MainActor
public final class TTSServicePlayer: ObservableObject {
    public static let shared = TTSServicePlayer()

    @Published public private(set) var activeProviderID: String?
    @Published public private(set) var isLoading: Bool = false
    @Published public private(set) var isPaused: Bool = false
    /// Read to the end and waiting to be heard again, see `waitsAtEnd`.
    @Published public private(set) var hasEnded: Bool = false
    /// 1 is the pace set for the voice in Settings. Kept for the next text: people who listen fast always do.
    @Published public private(set) var speed: Double = TTSServicePlayer.speeds.first { $0 == UserDefaults.standard.double(forKey: "speech.speed") } ?? 1

    /// The system voice that reads, and the natural ones for this language, best first. An online service has its own.
    @Published public private(set) var voice: AVSpeechSynthesisVoice?
    public private(set) var voices: [AVSpeechSynthesisVoice] = []
    /// With a strip up, the reading stays at its end until `stop`, so that it can be heard again.
    private var waitsAtEnd = false

    public static let speeds: [Double] = [0.75, 1, 1.25, 1.5, 2]

    private let synthesizer = AVSpeechSynthesizer()
    private var audioPlayer: AVAudioPlayer?
    private var activeTask: Task<Void, Never>?
    /// Distinguishes this reading from an earlier one whose callbacks and task are still winding down.
    private var readingID = UUID()
    private var readingText = ""
    /// For a system voice: its pace from Settings, and the place in `readingText` (UTF-16) it is at. An utterance can neither
    /// move nor change, so a pause, another place, pace or voice all end it, and the next one starts at `position`.
    private var basePace: Double?
    private var position = 0
    private var utterance: (id: ObjectIdentifier, start: Int)?
    private lazy var delegateBridge = PlaybackDelegateBridge { [weak self] finished in
        Task { @MainActor [weak self] in
            // Only the end of the current utterance is the end, not that of one the next has replaced.
            guard let self, finished == self.utterance?.id || finished == self.audioPlayer.map(ObjectIdentifier.init) else { return }
            self.finish()
        }
    } onWord: { [weak self] id, location in
        Task { @MainActor [weak self] in
            guard let self, let utterance = self.utterance, utterance.id == id else { return }
            self.position = utterance.start + location
        }
    }

    private init() {
        synthesizer.delegate = delegateBridge
    }

    /// Not `synthesizer.isSpeaking`: that turns true only some milliseconds after `speak`.
    public var isPlaying: Bool { activeProviderID != nil }

    /// Whether `skip` knows sentences. Recorded speech does not say where they are.
    public var knowsSentences: Bool { basePace != nil }

    /// How much is read, from 0 to 1.
    public var progress: Double {
        if hasEnded { return 1 }
        if let audioPlayer { return audioPlayer.currentTime / max(audioPlayer.duration, 0.1) }
        return Double(position) / Double(max(readingText.utf16.count, 1))
    }

    public func togglePause() {
        guard isPlaying, !isLoading else { return }
        guard isPaused else {
            isPaused = true
            return hush()
        }
        if hasEnded { position = 0 }
        play()
    }

    /// A sentence back or forward, or five seconds of recorded speech.
    public func skip(_ step: Int) {
        guard isPlaying, !isLoading else { return }
        if let audioPlayer {
            let time = (hasEnded ? audioPlayer.duration : audioPlayer.currentTime) + Double(step) * 5
            guard time < audioPlayer.duration else { return finish() }
            audioPlayer.currentTime = max(0, time)
        } else {
            guard let start = Self.sentenceStart(step, from: position, in: readingText) else { return finish() }
            position = start
        }
        play()
    }

    public func seek(to part: Double) {
        guard isPlaying, !isLoading else { return }
        guard part < 1 else { return finish() }
        if let audioPlayer {
            audioPlayer.currentTime = max(0, part) * audioPlayer.duration
        } else {
            position = Self.wordStart(at: Int(max(0, part) * Double(readingText.utf16.count)), in: readingText)
        }
        play()
    }

    public func setSpeed(_ newSpeed: Double) {
        guard newSpeed != speed else { return }
        speed = newSpeed
        UserDefaults.standard.set(newSpeed, forKey: "speech.speed")
        audioPlayer?.rate = Float(newSpeed)
        if knowsSentences, !isPaused { play() }
    }

    /// Kept for this language: what the strip reads next uses it too, over the voice in Settings.
    public func setVoice(_ identifier: String) {
        guard identifier != voice?.identifier, let chosen = AVSpeechSynthesisVoice(identifier: identifier) else { return }
        voice = chosen
        Self.ownVoices[Locale.Language(identifier: chosen.language).languageCode?.identifier ?? ""] = identifier
        if !isPaused { play() }
    }

    /// By language code. A voice chosen in Settings clears them.
    static var ownVoices: [String: String] {
        get { UserDefaults.standard.dictionary(forKey: "speech.voices") as? [String: String] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "speech.voices") }
    }

    /// Reads on from where it is.
    private func play() {
        isPaused = false
        hasEnded = false
        if let audioPlayer {
            audioPlayer.play()
            return
        }
        guard let basePace else { return }
        let next = AVSpeechUtterance(string: (readingText as NSString).substring(from: position))
        next.rate = Self.systemRate(base: basePace, speed: speed)
        next.voice = voice
        hush()
        utterance = (ObjectIdentifier(next), position)
        synthesizer.speak(next)
    }

    private func hush() {
        utterance = nil
        synthesizer.stopSpeaking(at: .immediate)
        audioPlayer?.pause()
    }

    private func finish() {
        guard waitsAtEnd else { return stop() }
        hush()
        audioPlayer?.currentTime = 0
        position = readingText.utf16.count
        isPaused = true
        hasEnded = true
    }

    /// Where the sentence before or after `position` starts. A step back leads to the start of this one first, unless the voice
    /// is still in its first words. Nil after the last.
    static func sentenceStart(_ step: Int, from position: Int, in text: String) -> Int? {
        let sentences = NLTokenizer(unit: .sentence), words = NLTokenizer(unit: .word)
        sentences.string = text
        words.string = text
        let starts = sentences.tokens(for: text.startIndex..<text.endIndex)
            .filter { text[$0].contains { !$0.isWhitespace } }.map { $0.lowerBound.utf16Offset(in: text) }
        guard let current = starts.lastIndex(where: { $0 <= position }) else { return starts.first }
        if step > 0 { return current + 1 < starts.count ? starts[current + 1] : nil }
        let said = words.tokens(for: String.Index(utf16Offset: starts[current], in: text)..<String.Index(utf16Offset: position, in: text)).count
        return said > 2 || current == 0 ? starts[current] : starts[current - 1]
    }

    static func wordStart(at offset: Int, in text: String) -> Int {
        let words = NLTokenizer(unit: .word)
        words.string = text
        let whole = (text as NSString).rangeOfComposedCharacterSequence(at: min(offset, text.utf16.count - 1)).location
        return words.tokenRange(at: String.Index(utf16Offset: whole, in: text)).lowerBound.utf16Offset(in: text)
    }

    /// `base` is the rate from Settings. How fast each rate reads, 0.5 being 1, was measured with an English and a Chinese voice:
    /// the system's scale is far steeper above 0.5 than below.
    static func systemRate(base: Double, speed: Double) -> Float {
        let rates = [0, 0.25, 0.5, 0.59, 0.75], paces = [0.56, 0.77, 1, 1.5, 2.49]
        func look(_ x: Double, up from: [Double], in to: [Double]) -> Double {
            let i = from.indices.dropFirst().first { x <= from[$0] } ?? from.count - 1
            return to[i - 1] + (min(max(x, from[i - 1]), from[i]) - from[i - 1]) / (from[i] - from[i - 1]) * (to[i] - to[i - 1])
        }
        return Float(look(look(base, up: rates, in: paces) * speed, up: paces, in: rates))
    }

    public func stop() {
        activeTask?.cancel()
        activeTask = nil
        hush()
        audioPlayer?.delegate = nil
        audioPlayer?.stop()
        audioPlayer = nil
        basePace = nil
        voice = nil
        voices = []
        readingID = UUID()
        waitsAtEnd = false
        activeProviderID = nil
        isLoading = false
        isPaused = false
        hasEnded = false
    }

    /// A voice only speaks its own language: left to the system default, an English voice reads Chinese as silence.
    /// `chosen` is the voice set in Settings; it still reads foreign words in Latin letters, but not other scripts.
    static func systemVoice(
        for text: String, chosen: AVSpeechSynthesisVoice? = nil, preferredLanguages: [String] = Locale.preferredLanguages
    ) -> AVSpeechSynthesisVoice? {
        let language = TranslationServiceRouter.likelyLanguage(of: text, preferredLanguages: preferredLanguages)
        if let chosen, language.script == .latin || Locale.Language(identifier: chosen.language).languageCode == language.languageCode { return chosen }
        // The minimal identifier turns zh-Hant into zh-TW: AVFoundation answers zh-Hant with a mainland voice.
        guard let standard = AVSpeechSynthesisVoice(language: language.minimalIdentifier) else { return chosen }
        // Prefer an Enhanced or Premium voice the user has downloaded.
        let best = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == standard.language }.max { $0.quality.rawValue < $1.quality.rawValue }
        return best.map { $0.quality.rawValue > standard.quality.rawValue ? $0 : standard } ?? standard
    }

    /// `withStrip`: controls are up for it. A sample in Settings has none and always uses the voice that is set there.
    public func speak(text: String, provider: TTSProviderConfig, withStrip: Bool = false, onError: ((String) -> Void)? = nil) {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if isPlaying {
            let isSame = activeProviderID == provider.id && readingText == cleaned && !hasEnded
            stop()
            if isSame { return }
        }
        guard !cleaned.isEmpty else { return }
        readingText = cleaned
        waitsAtEnd = withStrip

        let reportError: (String) -> Void = { msg in
            if let onError {
                onError(msg)
            } else {
                ToastHUDController.shared.show(message: L("Speech failed: \(msg)", "朗读失败：\(msg)"), symbol: "exclamationmark.triangle")
            }
        }

        switch provider.kind {
        case .systemVoice:
            let language = TranslationServiceRouter.likelyLanguage(of: cleaned).languageCode?.identifier ?? ""
            let chosen = provider.voiceIdentifier.isEmpty ? nil : AVSpeechSynthesisVoice(identifier: provider.voiceIdentifier)
            let own = withStrip ? Self.ownVoices[language].flatMap(AVSpeechSynthesisVoice.init(identifier:)) : nil
            voice = own ?? Self.systemVoice(for: cleaned, chosen: chosen)
            // Robots, bells and the like stay in Settings.
            let robotic = ["com.apple.eloquence.", "com.apple.speech.synthesis.voice."]
            voices = AVSpeechSynthesisVoice.speechVoices().filter { candidate in
                candidate.identifier == voice?.identifier || Locale.Language(identifier: candidate.language).languageCode?.identifier == language
                    && !robotic.contains { candidate.identifier.hasPrefix($0) }
            }.sorted { ($1.quality.rawValue, $0.language, $0.name) < ($0.quality.rawValue, $1.language, $1.name) }
            basePace = provider.speechRate
            position = 0
            activeProviderID = provider.id
            play()

        case .openAICompatible:
            if let reason = provider.unconfiguredReason {
                reportError(reason)
                return
            }
            guard let url = URL(string: provider.endpointURL.trimmingCharacters(in: .whitespacesAndNewlines)) else {
                reportError(L("Invalid speech endpoint URL.", "语音接口地址无效"))
                return
            }
            let key = KeychainStore.readAPIKey(for: provider.id, destination: provider.endpointURL) ?? ""
            if provider.requiresAPIKey && key.isEmpty {
                reportError(L("Save an API key for \(provider.displayName) first.", "请先保存 \(provider.displayName) 的 API Key"))
                return
            }

            activeProviderID = provider.id
            isLoading = true
            let id = UUID()
            readingID = id
            activeTask = Task { @MainActor [weak self] in
                guard let self else { return }
                defer {
                    if self.readingID == id {
                        self.isLoading = false
                        self.activeTask = nil
                        if self.audioPlayer == nil {
                            self.activeProviderID = nil
                        }
                    }
                }
                do {
                    var req = URLRequest(url: url)
                    req.httpMethod = "POST"
                    req.timeoutInterval = 25
                    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    if !key.isEmpty {
                        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
                    }
                    req.httpBody = try JSONSerialization.data(withJSONObject: [
                        "model": provider.model.trimmingCharacters(in: .whitespacesAndNewlines),
                        "voice": provider.voiceName(for: cleaned),
                        "input": cleaned
                    ])
                    let (data, response) = try await URLSession.shared.data(for: req)
                    try Task.checkCancellation()
                    if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                        var detail = L("Speech API returned HTTP \(http.statusCode)", "语音 API 返回 HTTP \(http.statusCode)")
                        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                           let msg = (json["error"] as? [String: Any])?["message"] as? String, !msg.isEmpty {
                            detail += L(": \(msg)", "：\(msg)")
                        }
                        throw NSError(domain: "PopAllInOne.TTS", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: detail])
                    }
                    let player = try AVAudioPlayer(data: data)
                    player.delegate = self.delegateBridge
                    player.enableRate = true
                    player.rate = Float(self.speed)
                    player.prepareToPlay()
                    guard player.play() else {
                        throw NSError(domain: "PopAllInOne.TTS", code: 500, userInfo: [NSLocalizedDescriptionKey: L("Failed to play returned audio data.", "无法播放返回的音频数据")])
                    }
                    self.audioPlayer = player
                    self.isLoading = false
                    self.activeTask = nil
                } catch is CancellationError {
                    return
                } catch let error as URLError where [.cannotConnectToHost, .cannotFindHost, .networkConnectionLost].contains(error.code) {
                    reportError(L("Cannot reach \(provider.displayName). Check the endpoint URL or make sure the local speech service is running.", "连不上 \(provider.displayName)，请确认接口地址或本地语音服务已启动"))
                } catch {
                    reportError(error.localizedDescription)
                }
            }
        }
    }
}

extension AVSpeechSynthesisVoice {
    var title: String {
        let tag = quality == .premium ? L(" · Premium", " · 优质") : quality == .enhanced ? L(" · Enhanced", " · 增强") : ""
        return "\(name) (\(language)\(tag))"
    }
}

private final class PlaybackDelegateBridge: NSObject, AVSpeechSynthesizerDelegate, AVAudioPlayerDelegate, @unchecked Sendable {
    /// The utterance or audio player that ended.
    let onFinished: (ObjectIdentifier) -> Void
    let onWord: (_ utterance: ObjectIdentifier, _ location: Int) -> Void
    init(onFinished: @escaping (ObjectIdentifier) -> Void, onWord: @escaping (ObjectIdentifier, Int) -> Void) {
        self.onFinished = onFinished
        self.onWord = onWord
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) { onFinished(ObjectIdentifier(utterance)) }
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) { onFinished(ObjectIdentifier(utterance)) }
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString range: NSRange, utterance: AVSpeechUtterance) {
        onWord(ObjectIdentifier(utterance), range.location)
    }
    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) { onFinished(ObjectIdentifier(player)) }
    func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) { onFinished(ObjectIdentifier(player)) }
}

// MARK: - Thread-safe Chunk Collector Helper

final class ProviderStringCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var storage = ""
    func append(_ s: String) {
        lock.withLock { storage += s }
    }
    var value: String {
        lock.withLock { storage }
    }
}
