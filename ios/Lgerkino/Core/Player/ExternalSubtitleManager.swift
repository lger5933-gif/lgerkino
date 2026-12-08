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

// MARK: - Pure Parser for SRT / WebVTT / ASS-SSA Subtitles

public enum ExternalSubtitleParser {
    /// Automatically detects format (`.srt`, `.vtt`, `.ass`/`.ssa`) and returns time-sorted cues.
    public static func parse(_ content: String) -> [ExternalSubtitleCue] {
        let normalized = content
            .replacingOccurrences(of: "\u{FEFF}", with: "")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        if normalized.contains("[Events]") || normalized.contains("Dialogue:") {
            return parseASS(normalized)
        }
        return parseSRTorVTT(normalized)
    }

    /// O(log N) binary search for active subtitle cue(s) at `time`.
    public static func activeText(in cues: [ExternalSubtitleCue], at time: TimeInterval, offset: TimeInterval = 0) -> String? {
        guard !cues.isEmpty else { return nil }
        let t = time + offset

        var low = 0
        var high = cues.count - 1
        var candidateIdx = -1

        while low <= high {
            let mid = (low + high) / 2
            if cues[mid].startTime <= t {
                candidateIdx = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }

        guard candidateIdx >= 0 else { return nil }

        // Check nearby cues (handles overlapping bilingual lines)
        var matched: [String] = []
        let scanStart = max(0, candidateIdx - 4)
        for idx in scanStart...candidateIdx {
            let cue = cues[idx]
            if t >= cue.startTime && t <= cue.endTime {
                matched.append(cue.text)
            }
        }
        return matched.isEmpty ? nil : matched.joined(separator: "\n")
    }

    private static func parseSRTorVTT(_ text: String) -> [ExternalSubtitleCue] {
        let blocks = text.components(separatedBy: "\n\n")
        var cues: [ExternalSubtitleCue] = []
        cues.reserveCapacity(blocks.count)

        for block in blocks {
            let lines = block
                .components(separatedBy: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            guard !lines.isEmpty else { continue }
            if lines[0].uppercased().hasPrefix("WEBVTT") || lines[0].uppercased().hasPrefix("NOTE") {
                continue
            }

            guard let timeLineIdx = lines.firstIndex(where: { $0.contains("-->") }) else { continue }
            let timeParts = lines[timeLineIdx].components(separatedBy: "-->")
            let endRaw = timeParts[1].trimmingCharacters(in: .whitespaces)
            let endToken = endRaw.components(separatedBy: .whitespaces).first ?? endRaw
            guard timeParts.count == 2,
                  let start = parseTimestamp(timeParts[0]),
                  let end = parseTimestamp(endToken) else {
                continue
            }

            let bodyLines = Array(lines[(timeLineIdx + 1)...])
            let cleaned = stripHTMLTags(bodyLines.joined(separator: "\n"))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleaned.isEmpty {
                cues.append(ExternalSubtitleCue(startTime: start, endTime: end, text: cleaned))
            }
        }

        return cues.sorted { $0.startTime < $1.startTime }
    }

    private static func parseASS(_ text: String) -> [ExternalSubtitleCue] {
        var cues: [ExternalSubtitleCue] = []
        for rawLine in text.components(separatedBy: "\n") {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("Dialogue:") else { continue }
            let payload = trimmed.dropFirst("Dialogue:".count).trimmingCharacters(in: .whitespaces)
            let parts = payload.split(separator: ",", maxSplits: 9, omittingEmptySubsequences: false)
            guard parts.count >= 10,
                  let start = parseTimestamp(String(parts[1])),
                  let end = parseTimestamp(String(parts[2])) else {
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
        let parts = cleaned.split(separator: ":")
        if parts.count == 3,
           let h = Double(parts[0]),
           let m = Double(parts[1]),
           let s = Double(parts[2]) {
            return h * 3600 + m * 60 + s
        } else if parts.count == 2,
                  let m = Double(parts[0]),
                  let s = Double(parts[1]) {
            return m * 60 + s
        }
        return nil
    }

    private static func stripHTMLTags(_ input: String) -> String {
        input.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
    }
}

// MARK: - Observable External Subtitle Manager

@MainActor
public final class ExternalSubtitleManager: ObservableObject {
    public static let shared = ExternalSubtitleManager()

    @Published public private(set) var cues: [ExternalSubtitleCue] = []
    @Published public private(set) var activeTrackName: String?
    @Published public var isEnabled: Bool = true
    @Published public var style: ExternalSubtitleStyle {
        didSet {
            if let data = try? JSONEncoder().encode(style) {
                UserDefaults.standard.set(data, forKey: "lgerkino.externalSubtitleStyle.v1")
            }
        }
    }

    public init() {
        if let data = UserDefaults.standard.data(forKey: "lgerkino.externalSubtitleStyle.v1"),
           let decoded = try? JSONDecoder().decode(ExternalSubtitleStyle.self, from: data) {
            self.style = decoded
        } else {
            self.style = ExternalSubtitleStyle()
        }
    }

    public func loadFromString(_ content: String, trackName: String) {
        self.cues = ExternalSubtitleParser.parse(content)
        self.activeTrackName = trackName
        self.isEnabled = true
    }

    public func loadFromFileURL(_ fileURL: URL) throws {
        let accessed = fileURL.startAccessingSecurityScopedResource()
        defer {
            if accessed { fileURL.stopAccessingSecurityScopedResource() }
        }
        let data = try Data(contentsOf: fileURL)
        let content = String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .utf16)
            ?? String(decoding: data, as: UTF8.self)
        loadFromString(content, trackName: fileURL.lastPathComponent)
    }

    public func loadFromRemoteURL(_ url: URL, headers: [String: String] = [:]) async throws {
        var req = URLRequest(url: url)
        req.timeoutInterval = 15
        for (k, v) in headers {
            req.setValue(v, forHTTPHeaderField: k)
        }
        let (data, _) = try await URLSession.shared.data(for: req)
        let content = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
        loadFromString(content, trackName: url.lastPathComponent.isEmpty ? "远程外挂字幕" : url.lastPathComponent)
    }

    public func clear() {
        cues = []
        activeTrackName = nil
    }

    public func subtitleText(at playbackTime: TimeInterval) -> String? {
        guard isEnabled, !cues.isEmpty else { return nil }
        return ExternalSubtitleParser.activeText(in: cues, at: playbackTime, offset: style.timeOffsetSeconds)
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
        if let text = manager.subtitleText(at: currentTime) {
            VStack {
                Spacer()
                Text(text)
                    .font(.system(size: manager.style.fontSize, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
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
            .allowsHitTesting(false)
        }
    }
}
