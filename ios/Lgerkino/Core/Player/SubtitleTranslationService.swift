import Foundation
import SwiftUI
#if canImport(Translation)
import Translation
#endif

// MARK: - Translation Engines

public enum SubtitleTranslationEngine: String, CaseIterable, Identifiable, Codable, Sendable {
    case apple = "苹果本机翻译"
    case llm = "大模型 API"

    public var id: String { rawValue }

    public var shortLabel: String {
        switch self {
        case .apple: return "苹果本机"
        case .llm: return "大模型"
        }
    }

    /// Apple's Translation framework exposes `TranslationSession` to apps from iOS 18.
    public static var isAppleTranslationSupported: Bool {
        #if canImport(Translation)
        if #available(iOS 18.0, *) { return true }
        #endif
        return false
    }
}

public enum SubtitleTranslationError: Error, LocalizedError, Equatable {
    case missingAPIKey
    case invalidEndpoint
    case http(Int, String)
    case emptyResponse

    public var errorDescription: String? {
        switch self {
        case .missingAPIKey: return "未填写大模型 API Key"
        case .invalidEndpoint: return "大模型接口地址无效"
        case .http(let code, let body): return "接口返回 HTTP \(code)\(body.isEmpty ? "" : "：\(body)")"
        case .emptyResponse: return "接口没有返回译文"
        }
    }
}

// MARK: - OpenAI-Compatible LLM Translator (DeepSeek / Qwen / Kimi / OpenAI / 本地 Ollama…)

public struct LLMSubtitleTranslator: SubtitleLineTranslator {
    public static let defaultBaseURL = "https://api.deepseek.com/v1"
    public static let defaultModel = "deepseek-chat"

    static let systemPrompt = """
    你是专业的影视字幕翻译。把用户给出的每一行字幕翻译成简体中文：口语自然、简洁，符合中文观众习惯；人名、地名前后保持一致；脏话和俚语意译即可。
    严格保持行号，每行输出格式为“行号|译文”，行数与输入一致，不要合并或拆分行，不要输出任何解释或额外内容。
    """

    public let baseURL: String
    public let apiKey: String
    public let model: String
    public let session: URLSession
    public let preferredBatchSize: Int = 30

    public var engineName: String { "大模型(\(model))" }

    public init(baseURL: String, apiKey: String, model: String, session: URLSession = .shared) {
        let trimmedBase = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        self.baseURL = trimmedBase.isEmpty ? Self.defaultBaseURL : trimmedBase
        self.apiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        self.model = trimmedModel.isEmpty ? Self.defaultModel : trimmedModel
        self.session = session
    }

    /// Accepts `https://host/v1`, `host/v1/`, or a full `/chat/completions` URL.
    public static func endpointURL(from raw: String) -> URL? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { s = defaultBaseURL }
        while s.hasSuffix("/") { s.removeLast() }
        if !s.lowercased().hasPrefix("http://") && !s.lowercased().hasPrefix("https://") {
            s = "https://" + s
        }
        if !s.lowercased().hasSuffix("/chat/completions") {
            s += "/chat/completions"
        }
        return URL(string: s)
    }

    public static func buildPrompt(lines: [String], context: String?) -> String {
        var out = ""
        if let context, !context.isEmpty {
            out += "剧名：\(context)\n\n"
        }
        for (i, line) in lines.enumerated() {
            out += "\(i + 1)|\(line)\n"
        }
        return out
    }

    /// Parses `N|译文` lines back into an array aligned with the request; tolerant of full-width bars and noise.
    public static func parseNumberedLines(_ content: String, expectedCount: Int) -> [String?] {
        var result = [String?](repeating: nil, count: max(0, expectedCount))
        for raw in content.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard let sep = line.firstIndex(where: { $0 == "|" || $0 == "｜" }) else { continue }
            let numberPart = line[..<sep].trimmingCharacters(in: CharacterSet(charactersIn: " #.*-[]"))
            guard let n = Int(numberPart), n >= 1, n <= expectedCount else { continue }
            let text = line[line.index(after: sep)...].trimmingCharacters(in: .whitespaces)
            if !text.isEmpty {
                result[n - 1] = text
            }
        }
        return result
    }

    public func translate(_ lines: [String], sourceLanguage: String?, context: String?) async throws -> [String?] {
        guard !apiKey.isEmpty else { throw SubtitleTranslationError.missingAPIKey }
        guard let url = Self.endpointURL(from: baseURL) else { throw SubtitleTranslationError.invalidEndpoint }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 90
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        let body: [String: Any] = [
            "model": model,
            "temperature": 0.3,
            "stream": false,
            "messages": [
                ["role": "system", "content": Self.systemPrompt],
                ["role": "user", "content": Self.buildPrompt(lines: lines, context: context)]
            ]
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            let snippet = String(decoding: data.prefix(160), as: UTF8.self)
            throw SubtitleTranslationError.http(http.statusCode, snippet)
        }
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = root["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String else {
            throw SubtitleTranslationError.emptyResponse
        }
        return Self.parseNumberedLines(content, expectedCount: lines.count)
    }
}

// MARK: - Launcher (picks the configured engine)

@MainActor
public enum SubtitleTranslationLauncher {
    /// Starts translating the loaded track to Chinese. Returns a user-facing problem, or `nil` when started.
    @discardableResult
    public static func start(
        manager: ExternalSubtitleManager,
        settings: SubtitleServiceSettings,
        context: String?
    ) -> String? {
        guard manager.hasSubtitle else { return "请先加载字幕" }
        switch settings.resolvedEngine {
        case .apple?:
            manager.requestAppleTranslation()
            return nil
        case .llm?:
            manager.startTranslation(with: settings.makeLLMTranslator(), context: context)
            return nil
        case nil:
            return "没有可用的翻译引擎：iOS 18 以上可用苹果本机翻译，或在设置里填写大模型 API Key"
        }
    }
}

// MARK: - Apple Translation (iOS 18+, on-device)

/// Zero-size view that owns a `translationTask`; only the top-most player's host runs translations.
public struct SubtitleTranslationHostView: View {
    @ObservedObject var manager: ExternalSubtitleManager

    public init(manager: ExternalSubtitleManager) {
        self.manager = manager
    }

    public var body: some View {
        #if canImport(Translation)
        if #available(iOS 18.0, *) {
            AppleTranslationTaskHost(manager: manager)
        } else {
            Color.clear.frame(width: 0, height: 0)
        }
        #else
        Color.clear.frame(width: 0, height: 0)
        #endif
    }
}

#if canImport(Translation)
@available(iOS 18.0, *)
struct AppleSessionSubtitleTranslator: SubtitleLineTranslator {
    let session: TranslationSession
    let engineName = "苹果本机翻译"
    let preferredBatchSize = 40

    func translate(_ lines: [String], sourceLanguage: String?, context: String?) async throws -> [String?] {
        let requests = lines.enumerated().map { offset, line in
            TranslationSession.Request(sourceText: line, clientIdentifier: String(offset))
        }
        let responses = try await session.translations(from: requests)
        var output = [String?](repeating: nil, count: lines.count)
        for response in responses {
            if let identifier = response.clientIdentifier, let index = Int(identifier), output.indices.contains(index) {
                output[index] = response.targetText
            }
        }
        return output
    }
}

@available(iOS 18.0, *)
private struct AppleTranslationTaskHost: View {
    @ObservedObject var manager: ExternalSubtitleManager
    @State private var hostID = UUID()
    @State private var configuration: TranslationSession.Configuration?
    @State private var handledRequestID: UUID?

    var body: some View {
        let requestID = handledRequestID
        let owner = hostID
        Color.clear
            .frame(width: 1, height: 1)
            .allowsHitTesting(false)
            .translationTask(configuration) { session in
                let translator = AppleSessionSubtitleTranslator(session: session)
                await manager.runAppleTranslation(with: translator, requestID: requestID, hostID: owner)
            }
            .onAppear {
                manager.registerTranslationHost(hostID)
                sync()
            }
            .onDisappear {
                manager.unregisterTranslationHost(hostID)
                configuration = nil
                handledRequestID = nil
            }
            .onChange(of: manager.appleTranslationRequest) {
                sync()
            }
            .onChange(of: manager.activeTranslationHostID) {
                sync()
            }
    }

    private func sync() {
        guard manager.activeTranslationHostID == hostID,
              let request = manager.appleTranslationRequest else {
            configuration = nil
            handledRequestID = nil
            return
        }
        guard request.id != handledRequestID else { return }
        handledRequestID = request.id

        let source = request.sourceLanguage.map { Locale.Language(identifier: $0) }
        let target = Locale.Language(identifier: "zh-Hans")
        if configuration != nil, configuration?.source == source, configuration?.target == target {
            configuration?.invalidate()
        } else {
            configuration = TranslationSession.Configuration(source: source, target: target)
        }
    }
}
#endif
