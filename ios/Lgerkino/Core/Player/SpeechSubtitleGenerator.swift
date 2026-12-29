import AVFoundation
import Foundation
import KSPlayer
import Speech

// MARK: - Engines & languages

public enum SpeechRecognitionEngine: String, CaseIterable, Identifiable, Codable, Sendable {
    case apple = "苹果语音识别"
    case whisper = "Whisper API"

    public var id: String { rawValue }
}

public struct SpeechLanguageOption: Identifiable, Hashable, Sendable {
    public let code: String
    public let label: String
    public var id: String { code }

    public static let auto = SpeechLanguageOption(code: "auto", label: "自动识别（仅 Whisper）")

    public static let all: [SpeechLanguageOption] = [
        auto,
        SpeechLanguageOption(code: "en-US", label: "英语"),
        SpeechLanguageOption(code: "ja-JP", label: "日语"),
        SpeechLanguageOption(code: "ko-KR", label: "韩语"),
        SpeechLanguageOption(code: "zh-CN", label: "普通话"),
        SpeechLanguageOption(code: "zh-HK", label: "粤语"),
        SpeechLanguageOption(code: "fr-FR", label: "法语"),
        SpeechLanguageOption(code: "de-DE", label: "德语"),
        SpeechLanguageOption(code: "es-ES", label: "西班牙语"),
        SpeechLanguageOption(code: "ru-RU", label: "俄语"),
        SpeechLanguageOption(code: "th-TH", label: "泰语"),
        SpeechLanguageOption(code: "vi-VN", label: "越南语")
    ]

    public static func options(for engine: SpeechRecognitionEngine) -> [SpeechLanguageOption] {
        engine == .whisper ? all : all.filter { $0.code != auto.code }
    }

    public static func label(for code: String) -> String {
        all.first { $0.code == code }?.label ?? code
    }

    /// Language code understood by `ExternalSubtitleManager` (`zh` means no translation needed).
    public static func subtitleCode(for code: String) -> String? {
        guard code != auto.code else { return nil }
        return code.split(separator: "-").first.map { String($0).lowercased() }
    }

    /// ISO-639-1 code for Whisper (`nil` = auto-detect).
    public static func whisperCode(for code: String?, model: String) -> String? {
        guard let code, code != auto.code else { return nil }
        if code == "zh-HK" {
            return model.lowercased().contains("large-v3") ? "yue" : "zh"
        }
        return code.split(separator: "-").first.map { String($0).lowercased() }
    }
}

// MARK: - Shared types

public struct SpeechTimedText: Equatable, Sendable {
    /// Seconds relative to the start of the audio chunk.
    public let start: TimeInterval
    public let end: TimeInterval
    public let text: String

    public init(start: TimeInterval, end: TimeInterval, text: String) {
        self.start = start
        self.end = end
        self.text = text
    }
}

public struct SpeechTimedWord: Equatable, Sendable {
    public let text: String
    public let start: TimeInterval
    public let end: TimeInterval

    public init(text: String, start: TimeInterval, end: TimeInterval) {
        self.text = text
        self.start = start
        self.end = end
    }
}

public enum SpeechSubtitleError: Error, LocalizedError, Equatable {
    case recognizerUnavailable
    case audioFormat
    case missingAPIKey
    case invalidEndpoint
    case http(Int, String)
    case badResponse

    public var errorDescription: String? {
        switch self {
        case .recognizerUnavailable: return "语音识别暂时不可用（联网识别需要网络，或该语言不支持本机识别）"
        case .audioFormat: return "音频格式转换失败"
        case .missingAPIKey: return "未填写 Whisper API Key"
        case .invalidEndpoint: return "Whisper 接口地址无效"
        case .http(let code, let body): return "接口返回 HTTP \(code)\(body.isEmpty ? "" : "：\(body)")"
        case .badResponse: return "接口返回内容无法解析"
        }
    }
}

/// Recognizes one chunk of mono Float32 PCM and returns timed lines relative to the chunk start.
public protocol SpeechChunkTranscriber {
    var engineName: String { get }
    var preferredChunkSeconds: Double { get }
    func transcribe(samples: [Float], sampleRate: Double) async throws -> [SpeechTimedText]
}

// MARK: - Pure helpers (unit-tested)

public enum SpeechAudioMath {
    public static func rms(_ samples: ArraySlice<Float>) -> Float {
        guard !samples.isEmpty else { return 0 }
        var sum: Float = 0
        for s in samples { sum += s * s }
        return (sum / Float(samples.count)).squareRoot()
    }

    /// Where to cut `samples` so the chunk ends inside the quietest 0.2 s window after `minSeconds`
    /// (avoids splitting a word between two recognition requests).
    public static func splitIndex(_ samples: [Float], sampleRate: Double, minSeconds: Double) -> Int {
        let window = max(1, Int(0.2 * sampleRate))
        let minIndex = max(0, Int(minSeconds * sampleRate))
        guard samples.count > minIndex + window else { return samples.count }
        var best = samples.count
        var bestRMS = Float.greatestFiniteMagnitude
        var i = minIndex
        while i + window <= samples.count {
            let value = rms(samples[i ..< i + window])
            if value < bestRMS {
                bestRMS = value
                best = i + window / 2
            }
            i += window / 2
        }
        return best
    }
}

public enum SpeechCueBuilder {
    private static let sentenceEnders: Set<Character> = ["。", "！", "？", ".", "!", "?", "…"]
    private static let leadingPunctuation: Set<Character> = [",", ".", "!", "?", ";", ":", "，", "。", "！", "？", "、", "；", "：", "…", "'", "’"]

    static func isCJK(_ ch: Character) -> Bool {
        guard let scalar = ch.unicodeScalars.first else { return false }
        switch scalar.value {
        case 0x4E00...0x9FFF, 0x3400...0x4DBF, 0x3040...0x30FF, 0x3000...0x303F, 0xFF00...0xFFEF:
            return true
        default:
            return false
        }
    }

    static func join(_ lhs: String, _ rhs: String) -> String {
        guard let last = lhs.last, let first = rhs.first else { return lhs + rhs }
        if isCJK(last) || isCJK(first) || leadingPunctuation.contains(first) {
            return lhs + rhs
        }
        return lhs + " " + rhs
    }

    static func maxChars(for text: String) -> Int {
        text.contains(where: isCJK) ? 18 : 42
    }

    /// Groups recognized words into subtitle lines: breaks on pauses, sentence ends, length and duration.
    public static func lines(
        from words: [SpeechTimedWord],
        maxGap: TimeInterval = 0.8,
        maxDuration: TimeInterval = 5.5
    ) -> [SpeechTimedText] {
        var output: [SpeechTimedText] = []
        var text = ""
        var start: TimeInterval = 0
        var end: TimeInterval = 0

        func flush() {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                output.append(SpeechTimedText(start: start, end: max(end, start + 0.6), text: trimmed))
            }
            text = ""
        }

        for word in words {
            let piece = word.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !piece.isEmpty else { continue }
            if text.isEmpty {
                text = piece
                start = word.start
                end = word.end
                continue
            }
            let candidate = join(text, piece)
            let gap = word.start - end
            if gap > maxGap || word.end - start > maxDuration || candidate.count > maxChars(for: candidate) {
                flush()
                text = piece
                start = word.start
                end = word.end
            } else {
                text = candidate
                end = word.end
            }
            if let last = text.last, sentenceEnders.contains(last), text.count >= maxChars(for: text) / 2 {
                flush()
            }
        }
        flush()
        return output
    }

    /// Fallback when an engine returns text without timing: splits on punctuation and spreads lines evenly.
    public static func distribute(text: String, from start: TimeInterval, to end: TimeInterval) -> [SpeechTimedText] {
        let enders: Set<Character> = ["。", "！", "？", ".", "!", "?", "，", ",", "；", ";"]
        var sentences: [String] = []
        var current = ""
        for ch in text {
            current.append(ch)
            if enders.contains(ch), current.count >= 4 {
                sentences.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            }
        }
        if !current.trimmingCharacters(in: .whitespaces).isEmpty {
            sentences.append(current.trimmingCharacters(in: .whitespaces))
        }
        let total = sentences.reduce(0) { $0 + max(1, $1.count) }
        guard total > 0, end > start else { return [] }
        var cursor = start
        return sentences.map { sentence -> SpeechTimedText in
            let span = (end - start) * Double(max(1, sentence.count)) / Double(total)
            defer { cursor += span }
            return SpeechTimedText(start: cursor, end: cursor + span, text: sentence)
        }
    }
}

public enum SpeechWAVEncoder {
    /// 16-bit PCM mono WAV.
    public static func encode(samples: [Float], sampleRate: Int) -> Data {
        var data = Data()
        data.reserveCapacity(44 + samples.count * 2)
        func appendUInt32(_ value: UInt32) {
            var le = value.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
        func appendUInt16(_ value: UInt16) {
            var le = value.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
        let byteCount = UInt32(samples.count * 2)
        data.append(contentsOf: Array("RIFF".utf8))
        appendUInt32(36 + byteCount)
        data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8))
        appendUInt32(16)
        appendUInt16(1) // PCM
        appendUInt16(1) // mono
        appendUInt32(UInt32(sampleRate))
        appendUInt32(UInt32(sampleRate * 2))
        appendUInt16(2)
        appendUInt16(16)
        data.append(contentsOf: Array("data".utf8))
        appendUInt32(byteCount)
        for sample in samples {
            let clamped = max(-1, min(1, sample))
            appendUInt16(UInt16(bitPattern: Int16(clamped * 32767)))
        }
        return data
    }
}

/// Time ranges already recognized, so seeking back and forth never recognizes the same audio twice.
public struct SpeechCoverage: Equatable, Sendable {
    public private(set) var ranges: [ClosedRange<Double>] = []

    public init() {}

    public mutating func add(_ start: Double, _ end: Double) {
        guard end > start else { return }
        var merged = start ... end
        var kept: [ClosedRange<Double>] = []
        for range in ranges {
            if range.upperBound + 0.5 >= merged.lowerBound && range.lowerBound - 0.5 <= merged.upperBound {
                merged = min(range.lowerBound, merged.lowerBound) ... max(range.upperBound, merged.upperBound)
            } else {
                kept.append(range)
            }
        }
        kept.append(merged)
        ranges = kept.sorted { $0.lowerBound < $1.lowerBound }
    }

    public func contains(_ t: Double) -> Bool {
        ranges.contains { $0.contains(t) }
    }

    public func covers(_ start: Double, _ end: Double) -> Bool {
        ranges.contains { $0.lowerBound <= start + 0.3 && $0.upperBound >= end - 0.3 }
    }

    /// Where a new reader should start for playhead `t`: the end of an already-covered range, else just before `t`.
    public func resumePoint(for t: Double) -> Double {
        if let range = ranges.first(where: { $0.lowerBound - 1 <= t && t <= $0.upperBound }) {
            return range.upperBound
        }
        return max(0, t - 1)
    }
}

// MARK: - Whisper (OpenAI-compatible /audio/transcriptions)

public struct WhisperChunkTranscriber: SpeechChunkTranscriber {
    public static let defaultBaseURL = "https://api.openai.com/v1"
    public static let defaultModel = "whisper-1"

    /// Known Whisper hallucinations on silence / music.
    static let hallucinations = [
        "字幕由amara.org社区提供", "amara.org", "请不吝点赞", "订阅 转发 打赏", "明镜与点点",
        "thank you for watching", "thanks for watching", "subtitles by", "ご視聴ありがとうございました",
        "구독과 좋아요", "시청해 주셔서 감사합니다"
    ]

    public let baseURL: String
    public let apiKey: String
    public let model: String
    public let languageCode: String?
    public let session: URLSession
    public let preferredChunkSeconds: Double = 28

    public var engineName: String { "Whisper(\(model))" }

    public init(baseURL: String, apiKey: String, model: String, language: String?, session: URLSession = .shared) {
        let base = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        self.baseURL = base.isEmpty ? Self.defaultBaseURL : base
        self.apiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        self.model = trimmedModel.isEmpty ? Self.defaultModel : trimmedModel
        self.languageCode = SpeechLanguageOption.whisperCode(for: language, model: self.model)
        self.session = session
    }

    public static func endpointURL(from raw: String) -> URL? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { s = defaultBaseURL }
        while s.hasSuffix("/") { s.removeLast() }
        if !s.lowercased().hasPrefix("http://") && !s.lowercased().hasPrefix("https://") {
            s = "https://" + s
        }
        if !s.lowercased().hasSuffix("/audio/transcriptions") {
            s += "/audio/transcriptions"
        }
        return URL(string: s)
    }

    public func transcribe(samples: [Float], sampleRate: Double) async throws -> [SpeechTimedText] {
        guard !apiKey.isEmpty else { throw SpeechSubtitleError.missingAPIKey }
        guard let url = Self.endpointURL(from: baseURL) else { throw SpeechSubtitleError.invalidEndpoint }

        let boundary = "LgerkinoBoundary\(UUID().uuidString)"
        var body = Data()
        func field(_ name: String, _ value: String) {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
        }
        field("model", model)
        field("response_format", "verbose_json")
        field("temperature", "0")
        field("timestamp_granularities[]", "segment")
        if let languageCode {
            field("language", languageCode)
        }
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"chunk.wav\"\r\nContent-Type: audio/wav\r\n\r\n".utf8))
        body.append(SpeechWAVEncoder.encode(samples: samples, sampleRate: Int(sampleRate)))
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = body

        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200 ..< 300).contains(http.statusCode) {
            throw SpeechSubtitleError.http(http.statusCode, String(decoding: data.prefix(160), as: UTF8.self))
        }
        return try Self.parse(data: data, chunkDuration: Double(samples.count) / sampleRate)
    }

    public static func parse(data: Data, chunkDuration: TimeInterval) throws -> [SpeechTimedText] {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw SpeechSubtitleError.badResponse
        }
        func number(_ any: Any?) -> Double? {
            if let d = any as? Double { return d }
            if let n = any as? NSNumber { return n.doubleValue }
            if let s = any as? String { return Double(s) }
            return nil
        }
        if let segments = root["segments"] as? [[String: Any]], !segments.isEmpty {
            var output: [SpeechTimedText] = []
            for segment in segments {
                let text = (segment["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty, !isHallucination(text) else { continue }
                let noSpeech = number(segment["no_speech_prob"]) ?? 0
                let logProb = number(segment["avg_logprob"]) ?? 0
                let compression = number(segment["compression_ratio"]) ?? 1
                if (noSpeech > 0.6 && logProb < -1) || compression > 2.6 { continue }
                let start = max(0, number(segment["start"]) ?? 0)
                let end = min(chunkDuration + 0.5, max(start + 0.6, number(segment["end"]) ?? start + 2))
                // Long Whisper segments are split into readable lines over the same span.
                if text.count > SpeechCueBuilder.maxChars(for: text) * 2 {
                    output.append(contentsOf: SpeechCueBuilder.distribute(text: text, from: start, to: end))
                } else {
                    output.append(SpeechTimedText(start: start, end: end, text: text))
                }
            }
            return output
        }
        let text = (root["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isHallucination(text) else { return [] }
        return SpeechCueBuilder.distribute(text: text, from: 0, to: chunkDuration)
    }

    static func isHallucination(_ text: String) -> Bool {
        let lower = text.lowercased()
        return hallucinations.contains { lower.contains($0) }
    }
}

// MARK: - Apple Speech (SFSpeechRecognizer, on-device when the language supports it)

public final class AppleSpeechChunkTranscriber: SpeechChunkTranscriber {
    public let recognizer: SFSpeechRecognizer
    public let engineName: String
    /// Server-based recognition is limited to about one minute per request; stay well below it.
    public let preferredChunkSeconds: Double = 24

    public init?(locale: Locale) {
        guard let recognizer = SFSpeechRecognizer(locale: locale) else { return nil }
        self.recognizer = recognizer
        self.engineName = recognizer.supportsOnDeviceRecognition ? "苹果语音识别（本机）" : "苹果语音识别（联网）"
    }

    public static func ensureAuthorization() async -> Bool {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized:
            return true
        case .notDetermined:
            return await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { status in
                    continuation.resume(returning: status == .authorized)
                }
            }
        default:
            return false
        }
    }

    public func transcribe(samples: [Float], sampleRate: Double) async throws -> [SpeechTimedText] {
        guard recognizer.isAvailable else { throw SpeechSubtitleError.recognizerUnavailable }
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = buffer.floatChannelData?[0] else {
            throw SpeechSubtitleError.audioFormat
        }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { source in
            if let base = source.baseAddress {
                channel.update(from: base, count: samples.count)
            }
        }

        let chunkDuration = Double(samples.count) / sampleRate
        do {
            return try await runRecognition(
                buffer: buffer,
                chunkDuration: chunkDuration,
                requiresOnDevice: recognizer.supportsOnDeviceRecognition
            )
        } catch {
            // If on-device recognition failed (e.g. offline speech pack not downloaded yet), retry once via server.
            if recognizer.supportsOnDeviceRecognition, !(error is CancellationError) {
                return try await runRecognition(
                    buffer: buffer,
                    chunkDuration: chunkDuration,
                    requiresOnDevice: false
                )
            }
            throw error
        }
    }

    private func runRecognition(
        buffer: AVAudioPCMBuffer,
        chunkDuration: TimeInterval,
        requiresOnDevice: Bool
    ) async throws -> [SpeechTimedText] {
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = requiresOnDevice
        request.addsPunctuation = true
        request.taskHint = .dictation
        request.append(buffer)
        request.endAudio()

        let recognizer = self.recognizer
        let box = RecognitionBox(chunkDuration: chunkDuration)
        let timeoutTask = Task {
            try? await Task.sleep(nanoseconds: 45_000_000_000)
            guard !Task.isCancelled else { return }
            box.timeout()
        }
        defer { timeoutTask.cancel() }

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<[SpeechTimedText], Error>) in
                box.install(continuation)
                let task = recognizer.recognitionTask(with: request) { result, error in
                    if let result {
                        box.recordPartial(result)
                        if result.isFinal {
                            box.finish(.success(Self.timedTexts(from: result, chunkDuration: chunkDuration)))
                            return
                        }
                    }
                    if let error {
                        if let fallback = box.bestPartialLines() {
                            box.finish(.success(fallback))
                        } else {
                            box.finish(Self.isNoSpeech(error) ? .success([]) : .failure(error))
                        }
                    }
                }
                box.attach(task)
            }
        } onCancel: {
            box.cancel()
        }
    }

    static func timedTexts(from result: SFSpeechRecognitionResult, chunkDuration: TimeInterval) -> [SpeechTimedText] {
        let segments = result.bestTranscription.segments
        let hasTiming = segments.contains { $0.timestamp > 0 || $0.duration > 0 }
        guard hasTiming else {
            return SpeechCueBuilder.distribute(
                text: result.bestTranscription.formattedString,
                from: 0,
                to: chunkDuration
            )
        }
        let words = segments.map {
            SpeechTimedWord(text: $0.substring, start: $0.timestamp, end: $0.timestamp + $0.duration)
        }
        return SpeechCueBuilder.lines(from: words)
    }

    static func isNoSpeech(_ error: Error) -> Bool {
        let ns = error as NSError
        return (ns.domain == "kAFAssistantErrorDomain" && [203, 1110].contains(ns.code))
            || (ns.domain == "kLSRErrorDomain" && ns.code == 301)
    }
}

/// Resumes the continuation exactly once and forwards cancellation / timeout to the recognition task.
private final class RecognitionBox: @unchecked Sendable {
    private let lock = NSLock()
    private let chunkDuration: TimeInterval
    private var continuation: CheckedContinuation<[SpeechTimedText], Error>?
    private var task: SFSpeechRecognitionTask?
    private var latestPartial: SFSpeechRecognitionResult?
    private var cancelled = false

    init(chunkDuration: TimeInterval) {
        self.chunkDuration = chunkDuration
    }

    func install(_ continuation: CheckedContinuation<[SpeechTimedText], Error>) {
        lock.lock()
        if cancelled {
            lock.unlock()
            continuation.resume(throwing: CancellationError())
            return
        }
        self.continuation = continuation
        lock.unlock()
    }

    func attach(_ task: SFSpeechRecognitionTask) {
        lock.lock()
        self.task = task
        let shouldCancel = cancelled
        lock.unlock()
        if shouldCancel { task.cancel() }
    }

    func recordPartial(_ result: SFSpeechRecognitionResult) {
        let text = result.bestTranscription.formattedString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        lock.lock()
        latestPartial = result
        lock.unlock()
    }

    func bestPartialLines() -> [SpeechTimedText]? {
        lock.lock()
        let partial = latestPartial
        lock.unlock()
        guard let partial else { return nil }
        let lines = AppleSpeechChunkTranscriber.timedTexts(from: partial, chunkDuration: chunkDuration)
        return lines.isEmpty ? nil : lines
    }

    func finish(_ result: Result<[SpeechTimedText], Error>) {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume(with: result)
    }

    func timeout() {
        lock.lock()
        let running = task
        lock.unlock()
        running?.cancel()
        if let fallback = bestPartialLines() {
            finish(.success(fallback))
        } else {
            finish(.failure(SpeechSubtitleError.recognizerUnavailable))
        }
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let running = task
        lock.unlock()
        running?.cancel()
        finish(.failure(CancellationError()))
    }
}

// MARK: - Audio source handed over by the player

public struct SpeechAudioSource {
    public let url: URL
    /// FFmpeg format options (headers, user agent, reconnect…) identical to playback.
    public let formatOptions: [String: Any]
    public let isLive: Bool
    public let currentTime: @MainActor () -> TimeInterval

    public init(url: URL, formatOptions: [String: Any], isLive: Bool, currentTime: @escaping @MainActor () -> TimeInterval) {
        self.url = url
        self.formatOptions = formatOptions
        self.isLive = isLive
        self.currentTime = currentTime
    }

    public var isLoopbackProxy: Bool {
        let host = (url.host ?? "").lowercased()
        return host == "127.0.0.1" || host == "localhost"
    }
}

private enum SpeechReaderQueue {
    static let queue = DispatchQueue(label: "com.lgerkino.speech.reader", qos: .utility)

    static func run<T>(_ work: @escaping () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do {
                    continuation.resume(returning: try work())
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}

private struct SpeechReadStep {
    let block: KSAudioSampleReader.Block?
    let atEnd: Bool
    let failed: Bool
    let duration: TimeInterval
}

// MARK: - Generator (look-ahead recognition → generated subtitle track)

@MainActor
public final class SpeechSubtitleGenerator: ObservableObject {
    public static let shared = SpeechSubtitleGenerator()

    public enum Phase: Equatable {
        case idle
        case preparing
        case running
        /// Far enough ahead of the playhead; waiting for playback to catch up.
        case buffered
        case finished
        case failed(String)
    }

    @Published public private(set) var phase: Phase = .idle
    @Published public private(set) var recognizedUntil: TimeInterval = 0
    @Published public private(set) var lineCount: Int = 0
    @Published public private(set) var engineLabel: String = ""

    public private(set) var activeMediaKey: String?
    public private(set) var activeShowKey: String?

    private var task: Task<Void, Never>?
    private var currentReader: KSAudioSampleReader?
    private var runToken = UUID()

    public init() {}

    public var isActive: Bool {
        switch phase {
        case .preparing, .running, .buffered:
            return true
        default:
            return false
        }
    }

    public func start(
        source: SpeechAudioSource,
        mediaKey: String?,
        showKey: String?,
        title: String?,
        manager: ExternalSubtitleManager = .shared,
        settings: SubtitleServiceSettings = .shared
    ) {
        stop()
        guard !source.isLive else {
            phase = .failed("直播流暂不支持语音识别")
            return
        }
        let token = UUID()
        runToken = token
        phase = .preparing
        recognizedUntil = 0
        lineCount = 0
        activeMediaKey = mediaKey
        activeShowKey = showKey
        let engine = settings.speechEngine
        let language = settings.speechLanguage
        let requestID = manager.beginLoad()
        task = Task { [weak self] in
            await self?.run(
                token: token,
                requestID: requestID,
                source: source,
                mediaKey: mediaKey,
                showKey: showKey,
                title: title,
                engine: engine,
                language: language,
                manager: manager,
                settings: settings
            )
        }
    }

    public func stop(resetPhase: Bool = false) {
        runToken = UUID()
        task?.cancel()
        task = nil
        if let reader = currentReader {
            reader.cancel()
            SpeechReaderQueue.queue.async { reader.close() }
        }
        currentReader = nil
        if isActive || resetPhase {
            phase = .idle
            if resetPhase {
                recognizedUntil = 0
                lineCount = 0
            }
        }
        activeMediaKey = nil
        activeShowKey = nil
    }

    // MARK: Run loop

    private func isCurrent(_ token: UUID) -> Bool {
        token == runToken && !Task.isCancelled
    }

    private func fail(_ token: UUID, _ message: String) {
        guard isCurrent(token) else { return }
        phase = .failed(message)
    }

    private func makeTranscriber(
        token: UUID,
        engine: SpeechRecognitionEngine,
        language: String,
        settings: SubtitleServiceSettings
    ) async -> SpeechChunkTranscriber? {
        switch engine {
        case .apple:
            guard await AppleSpeechChunkTranscriber.ensureAuthorization() else {
                fail(token, "没有语音识别权限，请到 系统设置 › Lgerkino 打开「语音识别」")
                return nil
            }
            let code = language == SpeechLanguageOption.auto.code ? "en-US" : language
            guard let transcriber = AppleSpeechChunkTranscriber(locale: Locale(identifier: code)) else {
                fail(token, "苹果语音识别不支持\(SpeechLanguageOption.label(for: code))")
                return nil
            }
            return transcriber
        case .whisper:
            guard settings.hasWhisper else {
                fail(token, "请先在「字幕源与翻译设置」里填写 Whisper API Key")
                return nil
            }
            return settings.makeWhisperTranscriber(language: language)
        }
    }

    private func run(
        token: UUID,
        requestID: UUID,
        source: SpeechAudioSource,
        mediaKey: String?,
        showKey: String?,
        title: String?,
        engine: SpeechRecognitionEngine,
        language: String,
        manager: ExternalSubtitleManager,
        settings: SubtitleServiceSettings
    ) async {
        guard let transcriber = await makeTranscriber(token: token, engine: engine, language: language, settings: settings),
              isCurrent(token) else { return }
        guard manager.acceptsLoad(requestID, mediaKey: mediaKey) else {
            stop(resetPhase: true)
            return
        }
        engineLabel = transcriber.engineName

        let effectiveLanguage = (engine == .apple && language == SpeechLanguageOption.auto.code) ? "en-US" : language
        let trackID = manager.beginGeneratedTrack(
            name: "AI 识别字幕 · \(SpeechLanguageOption.label(for: effectiveLanguage))",
            languageHint: SpeechLanguageOption.subtitleCode(for: effectiveLanguage),
            mediaKey: mediaKey,
            showKey: showKey
        )
        phase = .running

        let sampleRate = 16000.0
        let chunkSeconds = transcriber.preferredChunkSeconds
        let maxLead: TimeInterval = source.isLoopbackProxy ? 60 : 150
        var coverage = SpeechCoverage()
        var sessionStart = max(0, source.currentTime() - 1)
        var openFailures = 0
        var reopenCount = 0
        var recognitionFailures = 0

        session: while isCurrent(token) {
            let reader = KSAudioSampleReader(url: source.url, formatOptions: source.formatOptions)
            currentReader = reader
            let startAt = sessionStart
            do {
                try await SpeechReaderQueue.run {
                    try reader.open()
                    if startAt > 0.5 {
                        reader.seek(to: startAt)
                    }
                }
                openFailures = 0
            } catch {
                closeReader(reader)
                guard isCurrent(token) else { return }
                openFailures += 1
                if openFailures >= 3 {
                    fail(token, "无法读取视频音轨：\(error.localizedDescription)")
                    return
                }
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                continue session
            }

            var carry: [Float] = []
            var carryStart = startAt
            var readHead = startAt
            var nextSessionStart: TimeInterval?

            reading: while isCurrent(token) {
                guard manager.trackID == trackID else {
                    // The user loaded another subtitle or the episode changed.
                    closeReader(reader)
                    if isCurrent(token) { phase = .idle }
                    return
                }

                let now = source.currentTime()
                if now < startAt - 3 || now > readHead + 8 {
                    // Seek detected: restart where recognition is actually missing.
                    nextSessionStart = coverage.resumePoint(for: now)
                    break reading
                }
                if readHead - now > maxLead {
                    phase = .buffered
                    // Translate any newly recognized cues that arrived while an earlier translation batch was busy.
                    triggerTranslation(manager: manager, settings: settings, title: title)
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    continue reading
                }
                if phase != .running { phase = .running }

                let needSeconds = max(1, chunkSeconds - Double(carry.count) / sampleRate)
                guard let step = try? await SpeechReaderQueue.run({ () -> SpeechReadStep in
                    let block = reader.readBlock(seconds: needSeconds)
                    return SpeechReadStep(
                        block: block,
                        atEnd: block == nil || reader.endedWithError || block!.duration < needSeconds - 0.1,
                        failed: reader.endedWithError,
                        duration: reader.durationSeconds
                    )
                }), isCurrent(token), manager.trackID == trackID else { break session }

                if let block = step.block, !block.samples.isEmpty {
                    if carry.isEmpty { carryStart = block.startTime }
                    carry.append(contentsOf: block.samples)
                }
                readHead = carryStart + Double(carry.count) / sampleRate

                if carry.isEmpty {
                    if step.failed, reopenCount < 5, step.duration == 0 || readHead < step.duration - 5 {
                        // Network hiccup / timeout after a long pause: reopen where we stopped.
                        reopenCount += 1
                        nextSessionStart = readHead
                        break reading
                    }
                    phase = .finished
                    break session
                }

                let flushAll = step.atEnd
                if !flushAll, Double(carry.count) / sampleRate < chunkSeconds * 0.9 {
                    continue reading
                }
                let cut = flushAll
                    ? carry.count
                    : SpeechAudioMath.splitIndex(carry, sampleRate: sampleRate, minSeconds: chunkSeconds * 0.6)
                let piece = Array(carry[0 ..< cut])
                let pieceStart = carryStart
                let pieceEnd = pieceStart + Double(piece.count) / sampleRate
                carry.removeFirst(cut)
                carryStart = pieceEnd
                reopenCount = 0

                if !coverage.covers(pieceStart, pieceEnd) {
                    if SpeechAudioMath.rms(piece[...]) < 0.002 {
                        coverage.add(pieceStart, pieceEnd)
                    } else {
                        do {
                            let texts = try await transcriber.transcribe(samples: piece, sampleRate: sampleRate)
                            guard isCurrent(token), manager.trackID == trackID else { break session }
                            recognitionFailures = 0
                            let snapshot = coverage
                            let cues = texts.compactMap { item -> ExternalSubtitleCue? in
                                let start = pieceStart + max(0, item.start)
                                let end = min(pieceEnd + 0.5, pieceStart + max(item.end, item.start + 0.6))
                                guard !snapshot.contains((start + end) / 2) else { return nil }
                                return ExternalSubtitleCue(startTime: start, endTime: end, text: item.text)
                            }
                            manager.appendGeneratedCues(cues, trackID: trackID)
                            coverage.add(pieceStart, pieceEnd)
                            triggerTranslation(manager: manager, settings: settings, title: title)
                        } catch {
                            guard isCurrent(token), !(error is CancellationError) else { break session }
                            recognitionFailures += 1
                            if recognitionFailures >= 3 {
                                closeReader(reader)
                                fail(token, "\(transcriber.engineName) 识别失败：\(error.localizedDescription)")
                                return
                            }
                        }
                    }
                }
                recognizedUntil = max(recognizedUntil, pieceEnd)
                lineCount = manager.cues.count

                if flushAll && carry.isEmpty {
                    if step.failed, reopenCount < 5, step.duration == 0 || pieceEnd < step.duration - 5 {
                        reopenCount += 1
                        nextSessionStart = pieceEnd
                        break reading
                    }
                    phase = .finished
                    break session
                }
            }

            closeReader(reader)
            guard isCurrent(token), let next = nextSessionStart else { break session }
            sessionStart = next
        }

        // A cancelled reader can finish after a new session has installed its own reader.
        guard isCurrent(token) else { return }
        if let reader = currentReader { closeReader(reader) }
        guard manager.trackID == trackID else {
            stop(resetPhase: true)
            return
        }
        scheduleFinalTranslationPass(token: token, manager: manager, settings: settings, title: title)
    }

    private func closeReader(_ reader: KSAudioSampleReader) {
        reader.cancel()
        SpeechReaderQueue.queue.async { reader.close() }
        if currentReader === reader { currentReader = nil }
    }

    private func triggerTranslation(manager: ExternalSubtitleManager, settings: SubtitleServiceSettings, title: String?) {
        guard settings.autoTranslate,
              manager.isForeignLanguage,
              !manager.translationState.isRunning,
              manager.translatedCount < manager.cues.count else { return }
        if case .failed = manager.translationState { return }
        SubtitleTranslationLauncher.start(manager: manager, settings: settings, context: title)
    }

    /// Lines recognized while a translation batch was running get translated once that batch is done.
    private func scheduleFinalTranslationPass(
        token: UUID,
        manager: ExternalSubtitleManager,
        settings: SubtitleServiceSettings,
        title: String?
    ) {
        let trackID = manager.trackID
        Task { @MainActor [weak self] in
            for _ in 0 ..< 200 {
                guard let self, token == self.runToken, manager.trackID == trackID else { return }
                if !manager.translationState.isRunning {
                    self.triggerTranslation(manager: manager, settings: settings, title: title)
                    return
                }
                try? await Task.sleep(nanoseconds: 1_500_000_000)
            }
        }
    }
}
