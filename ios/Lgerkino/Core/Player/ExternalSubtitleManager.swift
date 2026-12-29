import Foundation
import SwiftUI

// MARK: - External Subtitle Cue & Style Models

public struct ExternalSubtitleCue: Equatable, Hashable, Sendable {
    public let startTime: TimeInterval
    public let endTime: TimeInterval
    public let text: String

    public init(startTime: TimeInterval, endTime: TimeInterval, text: String) {
        self.startTime = startTime
        self.endTime = endTime
        self.text = text
    }
}

public struct ExternalSubtitleStyle: Codable, Equatable, Sendable {
    public var fontSize: Double = 18
    public var bottomPadding: Double = 24
    public var backgroundOpacity: Double = 0.56
    public var outlineEnabled: Bool = true
    public var timeOffsetSeconds: Double = 0

    // A positive offset looks ahead on the cue timeline and displays subtitles earlier.
    public var synchronizationLabel: String {
        if abs(timeOffsetSeconds) < 0.05 { return "已同步" }
        let direction = timeOffsetSeconds > 0 ? "提前" : "延后"
        return direction + String(format: " %.1f 秒", abs(timeOffsetSeconds))
    }

    public mutating func shift(by seconds: TimeInterval) {
        guard seconds.isFinite else { return }
        timeOffsetSeconds = ((timeOffsetSeconds + seconds) * 10).rounded() / 10
    }

    public init(
        fontSize: Double = 18,
        bottomPadding: Double = 24,
        backgroundOpacity: Double = 0.56,
        outlineEnabled: Bool = true,
        timeOffsetSeconds: Double = 0
    ) {
        self.fontSize = fontSize
        self.bottomPadding = bottomPadding
        self.backgroundOpacity = backgroundOpacity
        self.outlineEnabled = outlineEnabled
        self.timeOffsetSeconds = timeOffsetSeconds
    }
}

/// How external subtitles are rendered once a translation is (partially) available.
public enum SubtitleDisplayMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case original = "原文"
    case translated = "译文"
    case bilingual = "双语"

    public var id: String { rawValue }
}

public enum ExternalSubtitleSourceKind: String, Sendable {
    case none
    case local
    case remote
    case online
    /// Generated on the fly by speech recognition (AI 识别字幕).
    case speech
}

public enum SubtitleTranslationState: Equatable, Sendable {
    case idle
    case running(done: Int, total: Int, engine: String)
    case finished(engine: String)
    case failed(String)

    public var isRunning: Bool {
        if case .running = self { return true }
        return false
    }
}

/// Published trigger consumed by the on-screen Apple Translation host (iOS 18+).
public struct AppleTranslationRequest: Equatable, Sendable {
    public let id: UUID
    public let sourceLanguage: String?

    public init(id: UUID = UUID(), sourceLanguage: String?) {
        self.id = id
        self.sourceLanguage = sourceLanguage
    }
}

public struct SubtitleBindResult: Equatable, Sendable {
    public let cleared: Bool
    public let sameShow: Bool
    public let previousSource: ExternalSubtitleSourceKind
}

public struct SubtitleDisplayLines: Equatable, Sendable {
    public let primary: String
    public let secondary: String?
}

public enum ExternalSubtitleError: Error, LocalizedError, Equatable {
    case noCues
    case http(Int)

    public var errorDescription: String? {
        switch self {
        case .noCues:
            return "没有解析到字幕内容（仅支持 SRT / VTT / ASS / SSA 文本字幕，压缩包需先解压）"
        case .http(let code):
            return "字幕下载失败（HTTP \(code)）"
        }
    }
}

/// Batch line translator used for whole-file subtitle translation (LLM API, Apple Translation, test fakes).
public protocol SubtitleLineTranslator {
    var engineName: String { get }
    var preferredBatchSize: Int { get }
    /// Returns one entry per input line (same order); `nil` where the engine produced nothing.
    func translate(_ lines: [String], sourceLanguage: String?, context: String?) async throws -> [String?]
}

// MARK: - Pure Parser for SRT / WebVTT / ASS-SSA Subtitles

public enum ExternalSubtitleParser {
    /// Automatically detects format (`.srt`, `.vtt`, `.ass`/`.ssa`) and returns time-sorted cues.
    public static func parse(_ content: String) -> [ExternalSubtitleCue] {
        let normalized = content
            .replacingOccurrences(of: "\u{FEFF}", with: "")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        if normalized.localizedCaseInsensitiveContains("Dialogue:") {
            let ass = parseASS(normalized)
            if !ass.isEmpty { return ass }
        }
        return parseSRTorVTT(normalized)
    }

    /// O(log N) binary search: index of the last cue starting at or before `time`.
    public static func lastIndexStarting(atOrBefore time: TimeInterval, in cues: [ExternalSubtitleCue]) -> Int? {
        guard !cues.isEmpty else { return nil }
        var low = 0
        var high = cues.count - 1
        var candidateIdx = -1
        while low <= high {
            let mid = (low + high) / 2
            if cues[mid].startTime <= time {
                candidateIdx = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        return candidateIdx >= 0 ? candidateIdx : nil
    }

    /// Cue intervals are half open. Back-to-back lines never flash together.
    public static func activeIndices(in cues: [ExternalSubtitleCue], at time: TimeInterval, offset: TimeInterval = 0) -> [Int] {
        activeIndices(in: cues, at: time, offset: offset, latestEnds: [])
    }

    /// A running maximum of end times lets playback skip the entire expired prefix,
    /// including long signs interleaved with an arbitrary number of dialogue lines.
    fileprivate static func activeIndices(in cues: [ExternalSubtitleCue], at time: TimeInterval,
                                          offset: TimeInterval, latestEnds: [TimeInterval]) -> [Int] {
        let t = time + offset
        guard t.isFinite, let last = lastIndexStarting(atOrBefore: t, in: cues) else { return [] }
        var first = 0
        if latestEnds.count == cues.count {
            var high = last + 1
            while first < high {
                let mid = (first + high) / 2
                if latestEnds[mid] <= t { first = mid + 1 } else { high = mid }
            }
        }
        return (first..<(last + 1)).filter { t < cues[$0].endTime }
    }

    public static func activeText(in cues: [ExternalSubtitleCue], at time: TimeInterval, offset: TimeInterval = 0) -> String? {
        let indices = activeIndices(in: cues, at: time, offset: offset)
        guard !indices.isEmpty else { return nil }
        return indices.map { cues[$0].text }.joined(separator: "\n")
    }

    private static func parseSRTorVTT(_ text: String) -> [ExternalSubtitleCue] {
        var cues: [ExternalSubtitleCue] = []
        var timing: (start: Double, end: Double)?
        var body: [String] = []
        var skipMetadata = false
        func flush() {
            defer { body.removeAll(keepingCapacity: true); timing = nil }
            guard let timing, !body.isEmpty else { return }
            let cleaned = stripHTMLTags(body.joined(separator: "\n")).trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleaned.isEmpty {
                cues.append(ExternalSubtitleCue(startTime: timing.start, endTime: timing.end, text: cleaned))
            }
        }
        for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty {
                flush()
                skipMetadata = false
                continue
            }
            if skipMetadata { continue }
            if timing == nil && (line == "NOTE" || line.hasPrefix("NOTE ") || line.hasPrefix("NOTE\t")
                                 || line == "STYLE" || line == "REGION") {
                skipMetadata = true
                continue
            }
            guard let arrow = line.range(of: "-->") else {
                if timing != nil { body.append(line) }
                continue
            }
            let lhs = String(line[..<arrow.lowerBound])
            let rhs = line[arrow.upperBound...].split(whereSeparator: { $0.isWhitespace }).first
            guard let start = parseTimestamp(lhs), let rhs, let end = parseTimestamp(String(rhs)) else {
                if timing != nil && !lhs.contains(":") { body.append(line) } else { flush() }
                continue
            }
            // Some SRT exporters omit the blank separator before the next cue number.
            if body.count > 1, let last = body.last, Int(last) == cues.count + 2 { body.removeLast() }
            flush()
            if end > start { timing = (start, end) }
        }
        flush()
        return cues.sorted { $0.startTime < $1.startTime }
    }

    private static func parseASS(_ text: String) -> [ExternalSubtitleCue] {
        var cues: [ExternalSubtitleCue] = []
        for rawLine in text.components(separatedBy: "\n") {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            guard trimmed.lowercased().hasPrefix("dialogue:") else { continue }
            let payload = trimmed.dropFirst("Dialogue:".count).trimmingCharacters(in: .whitespaces)
            let parts = payload.split(separator: ",", maxSplits: 9, omittingEmptySubsequences: false)
            guard parts.count >= 10,
                  let start = parseTimestamp(String(parts[1])),
                  let end = parseTimestamp(String(parts[2])), end > start else {
                continue
            }

            var dialogue = String(parts[9])
            // Strip ASS override tags like {\an8\fs22}
            dialogue = dialogue.replacingOccurrences(of: #"\{[^}]*\}"#, with: "", options: .regularExpression)
            dialogue = dialogue
                .replacingOccurrences(of: "\\N", with: "\n")
                .replacingOccurrences(of: "\\n", with: "\n")
                .replacingOccurrences(of: "\\h", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)

            if !dialogue.isEmpty {
                cues.append(ExternalSubtitleCue(startTime: start, endTime: end, text: dialogue))
            }
        }
        return cues.sorted { $0.startTime < $1.startTime }
    }

    public static func parseTimestamp(_ raw: String) -> TimeInterval? {
        let cleaned = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
        let parts = cleaned.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2 || parts.count == 3,
              let last = parts.last, let seconds = Double(last), seconds.isFinite, seconds >= 0, seconds < 60,
              let minutes = Int(parts[parts.count - 2]), minutes >= 0 else { return nil }
        var hours = 0
        if parts.count == 3 {
            guard let value = Int(parts[0]), value >= 0, minutes < 60 else { return nil }
            hours = value
        }
        return Double(hours) * 3600 + Double(minutes) * 60 + seconds
    }

    private static func stripHTMLTags(_ input: String) -> String {
        var clean = input
        if clean.contains("<") {
            clean = clean.replacingOccurrences(of: #"(?i)<br\s*/?>"#, with: "\n", options: .regularExpression)
                .replacingOccurrences(of: #"</?[a-zA-Z][^>]*>|<[\d:.]+>"#, with: "", options: .regularExpression)
        }
        guard clean.contains("&") else { return clean }
        return clean.replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&amp;", with: "&")
    }
}

// MARK: - Encoding Detection (UTF-8 / UTF-16 / GB18030 / Big5)

public enum SubtitleTextDecoder {
    /// Chinese subtitle sites still ship many GBK/GB18030 and Big5 files; decode them without mojibake.
    public static func decode(_ data: Data) -> String {
        let bytes = [UInt8](data.prefix(3))
        if bytes.count >= 3, bytes[0] == 0xEF, bytes[1] == 0xBB, bytes[2] == 0xBF {
            return String(decoding: data.dropFirst(3), as: UTF8.self)
        }
        if bytes.count >= 2, (bytes[0] == 0xFF && bytes[1] == 0xFE) || (bytes[0] == 0xFE && bytes[1] == 0xFF),
           let utf16 = String(data: data, encoding: .utf16) {
            return utf16
        }
        if let utf8 = String(data: data, encoding: .utf8) {
            return utf8
        }
        let gb18030 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
        ))
        if let gb = String(data: data, encoding: gb18030) {
            return gb
        }
        let big5 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.big5.rawValue)
        ))
        if let b5 = String(data: data, encoding: big5) {
            return b5
        }
        return String(decoding: data, as: UTF8.self)
    }
}

// MARK: - Lightweight Script-Based Language Guess

public enum SubtitleLanguageGuess {
    /// Returns `zh`, `ja`, `ko`, `ru`, `th`, `en` or `nil` (other Latin-script languages / unknown).
    public static func guess(_ cues: [ExternalSubtitleCue]) -> String? {
        var han = 0, kana = 0, hangul = 0, latin = 0, cyrillic = 0, thai = 0
        var words = 0, englishHits = 0
        let englishMarkers: Set<String> = ["the", "you", "i", "to", "and", "is", "it", "what", "that", "a", "of", "me", "don't", "i'm", "we"]
        for cue in cues.prefix(300) {
            for scalar in cue.text.unicodeScalars {
                switch scalar.value {
                case 0x4E00...0x9FFF, 0x3400...0x4DBF: han += 1
                case 0x3040...0x30FF: kana += 1
                case 0xAC00...0xD7AF, 0x1100...0x11FF: hangul += 1
                case 0x0041...0x005A, 0x0061...0x007A, 0x00C0...0x024F: latin += 1
                case 0x0400...0x04FF: cyrillic += 1
                case 0x0E00...0x0E7F: thai += 1
                default: break
                }
            }
            for word in cue.text.lowercased().split(whereSeparator: { !$0.isLetter && $0 != "'" }) {
                words += 1
                if englishMarkers.contains(String(word)) { englishHits += 1 }
            }
        }
        let total = han + kana + hangul + latin + cyrillic + thai
        guard total > 0 else { return nil }
        if kana * 10 > total { return "ja" }
        if hangul * 4 > total { return "ko" }
        if han * 5 > total { return "zh" } // ≥20% Han characters → Chinese (incl. 中英双语)
        if cyrillic * 2 > total { return "ru" }
        if thai * 2 > total { return "th" }
        if latin > 0, words > 0, englishHits * 100 >= words * 4 { return "en" }
        return nil
    }

    public static func label(for code: String?) -> String {
        switch code {
        case "zh": return "中文"
        case "en": return "英语"
        case "ja": return "日语"
        case "ko": return "韩语"
        case "ru": return "俄语"
        case "th": return "泰语"
        default: return "外文"
        }
    }
}

// MARK: - Observable External Subtitle Manager

@MainActor
public final class ExternalSubtitleManager: ObservableObject {
    public static let shared = ExternalSubtitleManager()

    private static let styleDefaultsKey = "lgerkino.externalSubtitleStyle.v1"
    private static let displayModeDefaultsKey = "lgerkino.externalSubtitleDisplayMode.v1"

    @Published public private(set) var cues: [ExternalSubtitleCue] = []
    private var latestEnds: [TimeInterval] = []

    private func indexCueEnds(rebuild: Bool = true) {
        if rebuild { latestEnds.removeAll(keepingCapacity: true) }
        latestEnds.reserveCapacity(cues.count)
        for cue in cues.dropFirst(latestEnds.count) {
            latestEnds.append(max(latestEnds.last ?? -.infinity, cue.endTime))
        }
    }
    /// Changes whenever a different track is loaded / cleared; background producers use it to stop writing.
    @Published public private(set) var trackID = UUID()
    /// Aligned with `cues`; `nil` = not translated yet.
    @Published public private(set) var translatedTexts: [String?] = []
    @Published public private(set) var activeTrackName: String?
    @Published public private(set) var detectedLanguage: String?
    @Published public private(set) var sourceKind: ExternalSubtitleSourceKind = .none
    @Published public private(set) var translationState: SubtitleTranslationState = .idle
    @Published public private(set) var appleTranslationRequest: AppleTranslationRequest?
    @Published public private(set) var activeTranslationHostID: UUID?
    @Published public var isEnabled: Bool = true
    @Published public var displayMode: SubtitleDisplayMode {
        didSet {
            UserDefaults.standard.set(displayMode.rawValue, forKey: Self.displayModeDefaultsKey)
        }
    }
    @Published public var style: ExternalSubtitleStyle {
        didSet {
            if let data = try? JSONEncoder().encode(style) {
                UserDefaults.standard.set(data, forKey: Self.styleDefaultsKey)
            }
        }
    }

    /// Player content the current subtitle belongs to (`nil` = adopted by the next player that binds).
    public private(set) var boundMediaKey: String?
    public private(set) var boundShowKey: String?

    private var translationTask: Task<Void, Never>?
    private var translationHostStack: [UUID] = []
    private(set) var loadRevision = UUID()

    /// Only the most recently selected source may install its cues after async I/O.
    func beginLoad() -> UUID {
        loadRevision = UUID()
        return loadRevision
    }

    func acceptsLoad(_ requestID: UUID, mediaKey: String?) -> Bool {
        requestID == loadRevision && (mediaKey == nil || boundMediaKey == nil || boundMediaKey == mediaKey)
    }

    private nonisolated static func decodeTrack(_ data: Data) async throws -> [ExternalSubtitleCue] {
        try Task.checkCancellation()
        let parsed = ExternalSubtitleParser.parse(SubtitleTextDecoder.decode(data))
        guard !parsed.isEmpty else { throw ExternalSubtitleError.noCues }
        return parsed
    }

    func install(_ data: Data, name: String, source: ExternalSubtitleSourceKind,
                 mediaKey: String?, showKey: String?, requestID: UUID) async throws -> Int {
        guard acceptsLoad(requestID, mediaKey: mediaKey) else { throw CancellationError() }
        let parsed = try await Self.decodeTrack(data)
        try Task.checkCancellation()
        guard acceptsLoad(requestID, mediaKey: mediaKey) else { throw CancellationError() }
        apply(cues: parsed, trackName: name, source: source, mediaKey: mediaKey, showKey: showKey)
        return parsed.count
    }

    private nonisolated static func readFile(_ url: URL) async throws -> Data {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        try Task.checkCancellation()
        return try Data(contentsOf: url)
    }

    func importFile(_ url: URL, mediaKey: String?, showKey: String?) async throws -> Int {
        let requestID = beginLoad()
        let data = try await Self.readFile(url)
        return try await install(data, name: url.lastPathComponent, source: .local, mediaKey: mediaKey,
                                 showKey: showKey, requestID: requestID)
    }

    private var generation: Int = 0
    private var lastQueriedTime: TimeInterval = 0
    private var generatedLanguageHint: String?

    public init() {
        if let data = UserDefaults.standard.data(forKey: Self.styleDefaultsKey),
           let decoded = try? JSONDecoder().decode(ExternalSubtitleStyle.self, from: data) {
            self.style = decoded
        } else {
            self.style = ExternalSubtitleStyle()
        }
        let storedMode = UserDefaults.standard.string(forKey: Self.displayModeDefaultsKey)
            .flatMap(SubtitleDisplayMode.init(rawValue:))
        self.displayMode = storedMode ?? .bilingual
    }

    // MARK: State helpers

    public var hasSubtitle: Bool { !cues.isEmpty }

    /// `true` when the loaded track is not Chinese and would benefit from translation.
    public var isForeignLanguage: Bool { hasSubtitle && detectedLanguage != "zh" }

    public var translatedCount: Int {
        translatedTexts.reduce(0) { $0 + ($1 == nil ? 0 : 1) }
    }

    public var languageLabel: String { SubtitleLanguageGuess.label(for: detectedLanguage) }

    /// Language code handed to Apple Translation (`nil` lets the system auto-detect).
    public var appleSourceLanguageCode: String? {
        switch detectedLanguage {
        case "en", "ja", "ko", "fr", "de", "es", "ru", "th", "vi", "it", "pt":
            return detectedLanguage
        default:
            return nil
        }
    }

    // MARK: Loading

    @discardableResult
    public func loadFromString(
        _ content: String,
        trackName: String,
        source: ExternalSubtitleSourceKind = .local,
        mediaKey: String? = nil,
        showKey: String? = nil
    ) -> Int {
        let parsed = ExternalSubtitleParser.parse(content)
        apply(cues: parsed, trackName: trackName, source: source, mediaKey: mediaKey, showKey: showKey)
        return parsed.count
    }

    /// Decodes (UTF-8 / UTF-16 / GB18030 / Big5), parses and loads; keeps the current track when nothing parses.
    @discardableResult
    public func loadFromData(
        _ data: Data,
        trackName: String,
        source: ExternalSubtitleSourceKind,
        mediaKey: String? = nil,
        showKey: String? = nil
    ) throws -> Int {
        let parsed = ExternalSubtitleParser.parse(SubtitleTextDecoder.decode(data))
        guard !parsed.isEmpty else { throw ExternalSubtitleError.noCues }
        apply(cues: parsed, trackName: trackName, source: source, mediaKey: mediaKey, showKey: showKey)
        return parsed.count
    }

    @discardableResult
    public func loadFromFileURL(_ fileURL: URL, mediaKey: String? = nil, showKey: String? = nil) throws -> Int {
        let accessed = fileURL.startAccessingSecurityScopedResource()
        defer {
            if accessed { fileURL.stopAccessingSecurityScopedResource() }
        }
        let data = try Data(contentsOf: fileURL)
        return try loadFromData(data, trackName: fileURL.lastPathComponent, source: .local, mediaKey: mediaKey, showKey: showKey)
    }

    @discardableResult
    public func loadFromRemoteURL(
        _ url: URL,
        headers: [String: String] = [:],
        mediaKey: String? = nil,
        showKey: String? = nil
    ) async throws -> Int {
        let requestID = beginLoad()
        var req = URLRequest(url: url)
        req.timeoutInterval = 15
        for (k, v) in headers {
            req.setValue(v, forHTTPHeaderField: k)
        }
        let (data, response) = try await URLSession.shared.data(for: req)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw ExternalSubtitleError.http(http.statusCode)
        }
        try Task.checkCancellation()
        let name = url.lastPathComponent.isEmpty ? "远程外挂字幕" : url.lastPathComponent
        return try await install(data, name: name, source: .remote, mediaKey: mediaKey,
                                 showKey: showKey, requestID: requestID)
    }

    public func clear() {
        cancelTranslation(resetState: true)
        loadRevision = UUID()
        trackID = UUID()
        cues = []
        latestEnds.removeAll()
        translatedTexts = []
        activeTrackName = nil
        detectedLanguage = nil
        sourceKind = .none
        generatedLanguageHint = nil
    }

    private func apply(
        cues parsed: [ExternalSubtitleCue],
        trackName: String,
        source: ExternalSubtitleSourceKind,
        mediaKey: String?,
        showKey: String?
    ) {
        cancelTranslation(resetState: true)
        loadRevision = UUID()
        trackID = UUID()
        cues = parsed
        indexCueEnds()
        translatedTexts = Array(repeating: nil, count: parsed.count)
        activeTrackName = parsed.isEmpty ? nil : trackName
        detectedLanguage = SubtitleLanguageGuess.guess(parsed)
        sourceKind = parsed.isEmpty ? .none : source
        generatedLanguageHint = nil
        isEnabled = true
        boundMediaKey = mediaKey
        boundShowKey = mediaKey == nil ? nil : showKey
    }

    // MARK: Generated (speech-recognized) track

    /// Starts an empty track that a speech recognizer fills incrementally. Returns its `trackID`.
    @discardableResult
    public func beginGeneratedTrack(
        name: String,
        languageHint: String?,
        mediaKey: String?,
        showKey: String?
    ) -> UUID {
        cancelTranslation(resetState: true)
        loadRevision = UUID()
        trackID = UUID()
        cues = []
        latestEnds.removeAll()
        translatedTexts = []
        activeTrackName = name
        generatedLanguageHint = languageHint
        detectedLanguage = languageHint
        sourceKind = .speech
        isEnabled = true
        boundMediaKey = mediaKey
        boundShowKey = mediaKey == nil ? nil : showKey
        return trackID
    }

    /// Adds recognized cues to the generated track (ignored when the track has been replaced).
    /// Returns how many cues were actually added after de-duplication.
    @discardableResult
    public func appendGeneratedCues(_ newCues: [ExternalSubtitleCue], trackID expectedTrack: UUID) -> Int {
        guard expectedTrack == trackID, sourceKind == .speech else { return 0 }
        let fresh = newCues
            .filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.endTime > $0.startTime }
            .filter { cue in
                !cues.contains { abs($0.startTime - cue.startTime) < 0.35 && $0.text == cue.text }
            }
            .sorted { $0.startTime < $1.startTime }
        guard let first = fresh.first else { return 0 }

        if let last = cues.last, first.startTime < last.startTime {
            // Out-of-order insert (user seeked backwards): merge while keeping existing translations aligned.
            var pairs: [(ExternalSubtitleCue, String?)] = Array(zip(cues, translatedTexts))
            pairs.append(contentsOf: fresh.map { ($0, nil) })
            pairs.sort { $0.0.startTime < $1.0.startTime }
            cancelTranslation(resetState: true)
            cues = pairs.map { $0.0 }
            indexCueEnds()
            translatedTexts = pairs.map { $0.1 }
        } else {
            cues.append(contentsOf: fresh)
            indexCueEnds(rebuild: false)
            translatedTexts.append(contentsOf: [String?](repeating: nil, count: fresh.count))
        }
        if generatedLanguageHint == nil {
            detectedLanguage = SubtitleLanguageGuess.guess(cues)
        }
        return fresh.count
    }

    // MARK: Binding to the playing episode

    /// Called by the player whenever its content changes. Drops subtitles that belong to another episode/show.
    @discardableResult
    public func bind(mediaKey: String, showKey: String) -> SubtitleBindResult {
        let previous = sourceKind
        guard let current = boundMediaKey else {
            boundMediaKey = mediaKey
            boundShowKey = showKey
            return SubtitleBindResult(cleared: false, sameShow: true, previousSource: previous)
        }
        guard current != mediaKey else {
            return SubtitleBindResult(cleared: false, sameShow: true, previousSource: previous)
        }
        let sameShow = boundShowKey == showKey
        let hadSubtitle = hasSubtitle
        clear()
        boundMediaKey = mediaKey
        boundShowKey = showKey
        return SubtitleBindResult(cleared: hadSubtitle, sameShow: sameShow, previousSource: previous)
    }

    // MARK: Rendering

    public func displayLines(at playbackTime: TimeInterval) -> SubtitleDisplayLines? {
        lastQueriedTime = playbackTime
        guard isEnabled, !cues.isEmpty else { return nil }
        let indices = ExternalSubtitleParser.activeIndices(in: cues, at: playbackTime, offset: style.timeOffsetSeconds, latestEnds: latestEnds)
        guard !indices.isEmpty else { return nil }
        let original = indices.map { cues[$0].text }.joined(separator: "\n")
        let translations = indices.compactMap { translatedTexts.indices.contains($0) ? translatedTexts[$0] : nil }
        let translated = translations.isEmpty ? nil : translations.joined(separator: "\n")

        switch displayMode {
        case .original:
            return SubtitleDisplayLines(primary: original, secondary: nil)
        case .translated:
            let visible = indices.map { index -> String in
                if translatedTexts.indices.contains(index), let text = translatedTexts[index] { return text }
                return cues[index].text
            }
            return SubtitleDisplayLines(primary: visible.joined(separator: "\n"), secondary: nil)
        case .bilingual:
            if let translated, translated != original {
                return SubtitleDisplayLines(primary: translated, secondary: original)
            }
            return SubtitleDisplayLines(primary: original, secondary: nil)
        }
    }

    public func subtitleText(at playbackTime: TimeInterval) -> String? {
        guard let lines = displayLines(at: playbackTime) else { return nil }
        return [lines.primary, lines.secondary].compactMap { $0 }.joined(separator: "\n")
    }

    // MARK: Translation

    /// Asks the visible Apple Translation host (iOS 18+) to translate the whole track.
    public func requestAppleTranslation() {
        guard hasSubtitle else { return }
        cancelTranslation(resetState: false)
        if displayMode == .original { displayMode = .bilingual }
        translationState = .running(done: translatedCount, total: cues.count, engine: "苹果本机翻译")
        appleTranslationRequest = AppleTranslationRequest(sourceLanguage: appleSourceLanguageCode)
    }

    /// Translates with a network/engine translator in a background task owned by the manager.
    public func startTranslation(with translator: SubtitleLineTranslator, context: String?) {
        guard hasSubtitle else { return }
        cancelTranslation(resetState: false)
        if displayMode == .original { displayMode = .bilingual }
        translationState = .running(done: translatedCount, total: cues.count, engine: translator.engineName)
        translationTask = Task { [weak self] in
            await self?.runTranslation(with: translator, context: context)
        }
    }

    func runAppleTranslation(with translator: SubtitleLineTranslator, requestID: UUID?, hostID: UUID) async {
        guard let requestID, requestID == appleTranslationRequest?.id, hostID == activeTranslationHostID else { return }
        await runTranslation(with: translator, context: nil)
    }

    /// Translates pending lines, starting near the playhead so the next lines on screen arrive first.
    public func runTranslation(with translator: SubtitleLineTranslator, context: String?) async {
        guard !Task.isCancelled else { return }
        generation &+= 1
        let gen = generation
        let snapshot = cues
        let total = snapshot.count
        guard total > 0 else { return }
        let startIndex = max(0, (ExternalSubtitleParser.lastIndexStarting(
            atOrBefore: lastQueriedTime + style.timeOffsetSeconds,
            in: snapshot
        ) ?? 0) - 2)
        let order = Self.translationOrder(count: total, batchSize: translator.preferredBatchSize, startIndex: startIndex)
        translationState = .running(done: translatedCount, total: total, engine: translator.engineName)

        for range in order {
            if Task.isCancelled || gen != generation { return }
            let pending = range.filter { translatedTexts.indices.contains($0) && translatedTexts[$0] == nil }
            guard !pending.isEmpty else { continue }
            let lines = pending.map { snapshot[$0].text.replacingOccurrences(of: "\n", with: " ") }
            do {
                let results = try await translator.translate(lines, sourceLanguage: detectedLanguage, context: context)
                if Task.isCancelled || gen != generation { return }
                var updated = translatedTexts
                for (offset, index) in pending.enumerated() where offset < results.count && updated.indices.contains(index) {
                    if let text = results[offset]?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                        updated[index] = text
                    }
                }
                translatedTexts = updated
                translationState = .running(done: translatedCount, total: total, engine: translator.engineName)
            } catch {
                if Task.isCancelled || gen != generation || error is CancellationError { return }
                translationState = .failed("\(translator.engineName)：\(error.localizedDescription)")
                appleTranslationRequest = nil
                return
            }
        }
        if gen == generation {
            translationState = .finished(engine: translator.engineName)
            appleTranslationRequest = nil
        }
    }

    public func cancelTranslation(resetState: Bool = true) {
        generation &+= 1
        translationTask?.cancel()
        translationTask = nil
        appleTranslationRequest = nil
        if resetState || translationState.isRunning {
            translationState = .idle
        }
    }

    /// Drops existing translations so the next run re-translates every line (e.g. after switching engines).
    public func resetTranslations() {
        cancelTranslation(resetState: true)
        translatedTexts = Array(repeating: nil, count: cues.count)
    }

    /// Batches beginning at `startIndex`, then wrapping around to the lines before it.
    nonisolated public static func translationOrder(count: Int, batchSize: Int, startIndex: Int) -> [Range<Int>] {
        guard count > 0 else { return [] }
        let batch = max(1, batchSize)
        let start = min(max(0, startIndex), count - 1)
        var ranges: [Range<Int>] = []
        var i = start
        while i < count {
            ranges.append(i..<min(i + batch, count))
            i += batch
        }
        i = 0
        while i < start {
            ranges.append(i..<min(i + batch, start))
            i += batch
        }
        return ranges
    }

    // MARK: Apple Translation host arbitration (only the top-most visible player translates)

    public func registerTranslationHost(_ id: UUID) {
        translationHostStack.removeAll { $0 == id }
        translationHostStack.append(id)
        activeTranslationHostID = translationHostStack.last
    }

    public func unregisterTranslationHost(_ id: UUID) {
        translationHostStack.removeAll { $0 == id }
        activeTranslationHostID = translationHostStack.last
    }
}

// MARK: - SwiftUI Subtitle Overlay

public struct ExternalSubtitleOverlayView: View {
    @ObservedObject var manager: ExternalSubtitleManager
    let currentTime: TimeInterval

    public init(manager: ExternalSubtitleManager = .shared, currentTime: TimeInterval) {
        self.manager = manager
        self.currentTime = currentTime
    }

    public var body: some View {
        ZStack {
            // Invisible host that runs on-device Apple Translation (iOS 18+) while the player is on screen.
            SubtitleTranslationHostView(manager: manager)

            if let lines = manager.displayLines(at: currentTime) {
                VStack {
                    Spacer()
                    VStack(spacing: 2) {
                        Text(lines.primary)
                            .font(.system(size: manager.style.fontSize, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white)
                        if let secondary = lines.secondary {
                            Text(secondary)
                                .font(.system(size: max(11, manager.style.fontSize * 0.78), weight: .medium, design: .rounded))
                                .foregroundStyle(.white.opacity(0.85))
                        }
                    }
                    .multilineTextAlignment(.center)
                    .shadow(color: manager.style.outlineEnabled ? .black.opacity(0.9) : .clear, radius: 2, x: 0, y: 1)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.black.opacity(manager.style.backgroundOpacity))
                    )
                    .padding(.horizontal, 18)
                    .padding(.bottom, manager.style.bottomPadding)
                }
            }
        }
        .allowsHitTesting(false)
    }
}

/// Full-screen variant driven by the isolated 5Hz `PlayerTimelineState`, so only this layer redraws on time ticks.
public struct TimelineSubtitleOverlayView: View {
    @ObservedObject var timeline: PlayerTimelineState
    @ObservedObject var manager: ExternalSubtitleManager

    public init(timeline: PlayerTimelineState, manager: ExternalSubtitleManager = .shared) {
        self.timeline = timeline
        self.manager = manager
    }

    public var body: some View {
        ExternalSubtitleOverlayView(manager: manager, currentTime: timeline.currentTime)
    }
}
