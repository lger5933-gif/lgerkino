import Foundation

/// Credentials and preferences for online subtitle search + translation.
/// Secrets live in the Keychain (survive SideStore / TrollStore re-signing with the same bundle id).
@MainActor
public final class SubtitleServiceSettings: ObservableObject {
    public static let shared = SubtitleServiceSettings()

    private enum DefaultsKey {
        static let llmBaseURL = "lgerkino.subtitle.llm.baseurl"
        static let llmModel = "lgerkino.subtitle.llm.model"
        static let engine = "lgerkino.subtitle.translation.engine"
        static let autoTranslate = "lgerkino.subtitle.autoTranslate"
        static let autoMatchNextEpisode = "lgerkino.subtitle.autoMatchNextEpisode"
        static let openSubtitlesLanguages = "lgerkino.subtitle.opensubtitles.languages"
        static let tmdbTokenMirror = "lgerkino.discover.tmdb.token.mirror"
        static let tmdbBaseMirror = "lgerkino.discover.tmdb.baseurl.mirror"
        static let speechEngine = "lgerkino.subtitle.speech.engine"
        static let speechLanguage = "lgerkino.subtitle.speech.language"
        static let whisperBaseURL = "lgerkino.subtitle.whisper.baseurl"
        static let whisperModel = "lgerkino.subtitle.whisper.model"
        static let speechContinueNextEpisode = "lgerkino.subtitle.speech.continueNext"
    }

    nonisolated public static let defaultOpenSubtitlesLanguages = "zh-cn,zh-tw,ze,en"

    private let keychain: KeychainStore
    private let defaults: UserDefaults

    /// 射手网(伪) assrt.net API Token — best source for Chinese subtitles.
    @Published public var assrtToken: String {
        didSet { storeSecret(assrtToken, key: .subtitleAssrtToken) }
    }
    /// OpenSubtitles.com REST API key (free tier: about 5 downloads per IP per day without login).
    @Published public var openSubtitlesApiKey: String {
        didSet { storeSecret(openSubtitlesApiKey, key: .subtitleOpenSubtitlesApiKey) }
    }
    @Published public var openSubtitlesLanguages: String {
        didSet { defaults.set(openSubtitlesLanguages, forKey: DefaultsKey.openSubtitlesLanguages) }
    }
    /// OpenAI-compatible endpoint, e.g. `https://api.deepseek.com/v1`.
    @Published public var llmBaseURL: String {
        didSet { defaults.set(llmBaseURL, forKey: DefaultsKey.llmBaseURL) }
    }
    @Published public var llmModel: String {
        didSet { defaults.set(llmModel, forKey: DefaultsKey.llmModel) }
    }
    @Published public var llmApiKey: String {
        didSet { storeSecret(llmApiKey, key: .subtitleLLMApiKey) }
    }
    @Published public var translationEngine: SubtitleTranslationEngine {
        didSet { defaults.set(translationEngine.rawValue, forKey: DefaultsKey.engine) }
    }
    /// Translate automatically right after a non-Chinese subtitle is loaded.
    @Published public var autoTranslate: Bool {
        didSet { defaults.set(autoTranslate, forKey: DefaultsKey.autoTranslate) }
    }
    /// When an online subtitle was used, auto-match the next episode of the same show.
    @Published public var autoMatchNextEpisode: Bool {
        didSet { defaults.set(autoMatchNextEpisode, forKey: DefaultsKey.autoMatchNextEpisode) }
    }

    // MARK: Speech recognition (AI 识别字幕)

    @Published public var speechEngine: SpeechRecognitionEngine {
        didSet { defaults.set(speechEngine.rawValue, forKey: DefaultsKey.speechEngine) }
    }
    /// BCP-47 code of the spoken language (`auto` = let Whisper detect it).
    @Published public var speechLanguage: String {
        didSet { defaults.set(speechLanguage, forKey: DefaultsKey.speechLanguage) }
    }
    /// OpenAI-compatible `/audio/transcriptions` endpoint (OpenAI, Groq, self-hosted whisper…).
    @Published public var whisperBaseURL: String {
        didSet { defaults.set(whisperBaseURL, forKey: DefaultsKey.whisperBaseURL) }
    }
    @Published public var whisperModel: String {
        didSet { defaults.set(whisperModel, forKey: DefaultsKey.whisperModel) }
    }
    @Published public var whisperApiKey: String {
        didSet { storeSecret(whisperApiKey, key: .subtitleWhisperApiKey) }
    }
    /// Keep recognizing when the same show moves to the next episode.
    @Published public var speechContinueNextEpisode: Bool {
        didSet { defaults.set(speechContinueNextEpisode, forKey: DefaultsKey.speechContinueNextEpisode) }
    }

    public init(keychain: KeychainStore = KeychainStore(), defaults: UserDefaults = .standard) {
        self.keychain = keychain
        self.defaults = defaults
        self.assrtToken = Self.secret(keychain, .subtitleAssrtToken)
        self.openSubtitlesApiKey = Self.secret(keychain, .subtitleOpenSubtitlesApiKey)
        self.llmApiKey = Self.secret(keychain, .subtitleLLMApiKey)
        self.openSubtitlesLanguages = defaults.string(forKey: DefaultsKey.openSubtitlesLanguages) ?? Self.defaultOpenSubtitlesLanguages
        self.llmBaseURL = defaults.string(forKey: DefaultsKey.llmBaseURL) ?? ""
        self.llmModel = defaults.string(forKey: DefaultsKey.llmModel) ?? ""
        let storedEngine = defaults.string(forKey: DefaultsKey.engine).flatMap(SubtitleTranslationEngine.init(rawValue:))
        self.translationEngine = storedEngine ?? (SubtitleTranslationEngine.isAppleTranslationSupported ? .apple : .llm)
        self.autoTranslate = defaults.object(forKey: DefaultsKey.autoTranslate) as? Bool ?? true
        self.autoMatchNextEpisode = defaults.object(forKey: DefaultsKey.autoMatchNextEpisode) as? Bool ?? false
        self.speechEngine = defaults.string(forKey: DefaultsKey.speechEngine)
            .flatMap(SpeechRecognitionEngine.init(rawValue:)) ?? .apple
        self.speechLanguage = defaults.string(forKey: DefaultsKey.speechLanguage) ?? "en-US"
        self.whisperBaseURL = defaults.string(forKey: DefaultsKey.whisperBaseURL) ?? ""
        self.whisperModel = defaults.string(forKey: DefaultsKey.whisperModel) ?? ""
        self.whisperApiKey = Self.secret(keychain, .subtitleWhisperApiKey)
        self.speechContinueNextEpisode = defaults.object(forKey: DefaultsKey.speechContinueNextEpisode) as? Bool ?? true
    }

    // MARK: Derived

    public var hasWhisper: Bool { !whisperApiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    public func makeWhisperTranscriber(language: String?) -> WhisperChunkTranscriber {
        WhisperChunkTranscriber(baseURL: whisperBaseURL, apiKey: whisperApiKey, model: whisperModel, language: language)
    }

    public var hasAssrt: Bool { !assrtToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    public var hasOpenSubtitles: Bool { !openSubtitlesApiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    public var hasAnySearchProvider: Bool { hasAssrt || hasOpenSubtitles }
    public var hasLLM: Bool { !llmApiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// Configured engine, falling back to whichever one is actually usable.
    public var resolvedEngine: SubtitleTranslationEngine? {
        let appleOK = SubtitleTranslationEngine.isAppleTranslationSupported
        switch translationEngine {
        case .apple:
            if appleOK { return .apple }
            return hasLLM ? .llm : nil
        case .llm:
            if hasLLM { return .llm }
            return appleOK ? .apple : nil
        }
    }

    public func makeLLMTranslator() -> LLMSubtitleTranslator {
        LLMSubtitleTranslator(baseURL: llmBaseURL, apiKey: llmApiKey, model: llmModel)
    }

    /// Sorted, lower-cased, de-duplicated language list (OpenSubtitles redirects unsorted query strings).
    public var normalizedOpenSubtitlesLanguages: String {
        Self.normalizeLanguages(openSubtitlesLanguages)
    }

    nonisolated public static func normalizeLanguages(_ raw: String) -> String {
        let parts = raw
            .lowercased()
            .split(whereSeparator: { $0 == "," || $0 == "，" || $0 == " " })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let unique = Array(Set(parts)).sorted()
        return unique.isEmpty ? normalizeLanguages(defaultOpenSubtitlesLanguages) : unique.joined(separator: ",")
    }

    /// TMDB credentials already configured in 配置中心 (used to resolve original titles / TMDB ids).
    public var tmdbToken: String {
        let raw = (try? keychain.string(for: KeychainKey.tmdbReadToken.rawValue)) ?? nil
        let value = raw ?? defaults.string(forKey: DefaultsKey.tmdbTokenMirror) ?? ""
        return TMDBMetadataClient.sanitizeToken(value)
    }

    public var tmdbBaseURL: String? {
        let raw = (try? keychain.string(for: KeychainKey.tmdbCustomBaseURL.rawValue)) ?? nil
        let value = (raw ?? defaults.string(forKey: DefaultsKey.tmdbBaseMirror) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    // MARK: Persistence

    private func storeSecret(_ raw: String, key: KeychainKey) {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty {
            try? keychain.delete(for: key.rawValue)
        } else {
            try? keychain.setString(value, for: key.rawValue)
        }
    }

    private static func secret(_ keychain: KeychainStore, _ key: KeychainKey) -> String {
        let stored = (try? keychain.string(for: key.rawValue)) ?? nil
        return stored ?? ""
    }
}
