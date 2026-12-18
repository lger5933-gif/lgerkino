import Foundation

// MARK: - Top-Level App Mode (Cinema <-> Music)

public enum AppMode: String, Codable, CaseIterable, Sendable {
    case cinema
    case music

    public var displayName: String {
        switch self {
        case .cinema: return "影视模式"
        case .music: return "听歌模式"
        }
    }
}

// MARK: - Unified Lgerkino Appearance Mode (Warm Paper Default)

public enum MusicAppearanceMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case followApp
    case warmPaper
    case warmCharcoal

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .followApp: return "跟随 Lgerkino"
        case .warmPaper: return "暖纸宣白"
        case .warmCharcoal: return "暖影炭黑"
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = (try? container.decode(String.self)) ?? "followApp"
        switch raw {
        case "followApp", "system", "pureBlack":
            // Automatically migrate legacy forced-black installs to follow Lgerkino's unified Warm Paper aesthetic.
            self = .followApp
        case "warmPaper", "softWhite":
            self = .warmPaper
        case "warmCharcoal":
            self = .warmCharcoal
        default:
            self = .followApp
        }
    }
}

// MARK: - Audio Source & Quality

public enum MusicSourceKind: String, Codable, Hashable, Sendable {
    case netease
    case appleMusic
    case plugin
    case localFile
    case cloudDrive

    public var displayName: String {
        switch self {
        case .netease: return "网易云"
        case .appleMusic: return "Apple Music"
        case .plugin: return "脚本源"
        case .localFile: return "本机"
        case .cloudDrive: return "网盘"
        }
    }
}

public enum MusicAudioQuality: String, Codable, CaseIterable, Identifiable, Sendable {
    case standard
    case higher
    case exhigh
    case lossless
    case hires

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .standard: return "标准 128k"
        case .higher: return "较高 192k"
        case .exhigh: return "极高 320k"
        case .lossless: return "无损 FLAC"
        case .hires: return "Hi-Res"
        }
    }

    public var shortBadge: String {
        switch self {
        case .standard: return "STD"
        case .higher: return "HQ"
        case .exhigh: return "320K"
        case .lossless: return "FLAC"
        case .hires: return "Hi-Res"
        }
    }

    public var neteaseLevel: String {
        switch self {
        case .standard: return "standard"
        case .higher: return "higher"
        case .exhigh: return "exhigh"
        case .lossless: return "lossless"
        case .hires: return "hires"
        }
    }

    public var neteaseBitrate: Int {
        switch self {
        case .standard: return 128_000
        case .higher: return 192_000
        case .exhigh: return 320_000
        case .lossless: return 999_000
        case .hires: return 1_999_000
        }
    }
}

public enum MusicPlaybackMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case listLoop
    case singleLoop
    case shuffle
    case sequential

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .listLoop: return "列表循环"
        case .singleLoop: return "单曲循环"
        case .shuffle: return "随机播放"
        case .sequential: return "顺序播放"
        }
    }

    public var sfSymbol: String {
        switch self {
        case .listLoop: return "repeat"
        case .singleLoop: return "repeat.1"
        case .shuffle: return "shuffle"
        case .sequential: return "text.line.first.and.arrowtriangle.forward"
        }
    }

    public var next: MusicPlaybackMode {
        let all = Self.allCases
        guard let idx = all.firstIndex(of: self) else { return .listLoop }
        return all[(idx + 1) % all.count]
    }
}

// MARK: - Unified Track Model

public struct MusicTrack: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public var sourceKind: MusicSourceKind
    public var sourceID: String
    public var pluginID: String?
    public var pluginName: String?
    public var pluginExtraJSON: String?
    public var title: String
    public var artists: [String]
    public var album: String
    public var duration: TimeInterval
    public var artworkURL: String?
    public var streamURL: String?
    public var streamHeaders: [String: String]?
    public var localRelativePath: String?
    public var qualityTag: String?
    public var previewURL: String?
    public var isTrialOnly: Bool

    public init(
        id: String? = nil,
        sourceKind: MusicSourceKind,
        sourceID: String,
        pluginID: String? = nil,
        pluginName: String? = nil,
        pluginExtraJSON: String? = nil,
        title: String,
        artists: [String],
        album: String = "",
        duration: TimeInterval = 0,
        artworkURL: String? = nil,
        streamURL: String? = nil,
        streamHeaders: [String: String]? = nil,
        localRelativePath: String? = nil,
        qualityTag: String? = nil,
        previewURL: String? = nil,
        isTrialOnly: Bool = false
    ) {
        self.id = id ?? "\(sourceKind.rawValue):\(pluginID ?? ""):\(sourceID)"
        self.sourceKind = sourceKind
        self.sourceID = sourceID
        self.pluginID = pluginID
        self.pluginName = pluginName
        self.pluginExtraJSON = pluginExtraJSON
        self.title = title
        self.artists = artists
        self.album = album
        self.duration = duration
        self.artworkURL = artworkURL
        self.streamURL = streamURL
        self.streamHeaders = streamHeaders
        self.localRelativePath = localRelativePath
        self.qualityTag = qualityTag
        self.previewURL = previewURL
        self.isTrialOnly = isTrialOnly
    }

    public var artistDisplay: String {
        let joined = artists.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.joined(separator: " / ")
        return joined.isEmpty ? "未知歌手" : joined
    }

    public var sourceLabel: String {
        if sourceKind == .plugin {
            if let pname = pluginName, !pname.isEmpty {
                return pname
            }
            if let pid = pluginID, !pid.isEmpty {
                return pid
            }
        }
        return sourceKind.displayName
    }

    public var normalizedSearchKey: String {
        Self.normalizeToken("\(title) \(artists.first ?? "")")
    }

    public static func toSimplifiedChinese(_ raw: String) -> String {
        raw.applyingTransform(StringTransform(rawValue: "Traditional-Simplified"), reverse: false) ?? raw
    }

    public static func normalizeToken(_ raw: String) -> String {
        let simplified = toSimplifiedChinese(raw).lowercased()
        let stripped = simplified.replacingOccurrences(of: "\\([^)]*\\)|（[^）]*）|\\[[^\\]]*\\]|【[^】]*】|《|》", with: "", options: .regularExpression)
        let scalars = stripped.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || $0.value > 0x2E80 }
        return String(String.UnicodeScalarView(scalars))
    }
}

// MARK: - Playlist & Account Models

public struct MusicPlaylist: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public var title: String
    public var subtitle: String
    public var coverURL: String?
    public var sourceKind: MusicSourceKind
    public var remoteID: String?
    public var trackCount: Int
    public var tracks: [MusicTrack]
    public var isLikedCollection: Bool
    public var updatedAt: Date

    public init(
        id: String = UUID().uuidString,
        title: String,
        subtitle: String = "",
        coverURL: String? = nil,
        sourceKind: MusicSourceKind = .localFile,
        remoteID: String? = nil,
        trackCount: Int? = nil,
        tracks: [MusicTrack] = [],
        isLikedCollection: Bool = false,
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.coverURL = coverURL
        self.sourceKind = sourceKind
        self.remoteID = remoteID
        self.trackCount = trackCount ?? tracks.count
        self.tracks = tracks
        self.isLikedCollection = isLikedCollection
        self.updatedAt = updatedAt
    }

    public var displayCount: Int {
        max(trackCount, tracks.count)
    }
}

public struct NeteaseUserProfile: Codable, Equatable, Sendable {
    public let userId: Int64
    public let nickname: String
    public let avatarURL: String?
    public let vipType: Int
}

public struct MusicComment: Identifiable, Hashable, Sendable {
    public let id: String
    public let authorName: String
    public let avatarURL: String?
    public let content: String
    public let likedCount: Int
    public let timeLabel: String
}

public struct MusicStreamResolution: Sendable {
    public let url: URL
    public let headers: [String: String]
    public let qualityLabel: String
    public let sourceLabel: String
    public let isTrial: Bool
    public let matchedTrack: MusicTrack?
    public let backupURLs: [URL]

    public init(
        url: URL,
        headers: [String: String] = [:],
        qualityLabel: String,
        sourceLabel: String,
        isTrial: Bool = false,
        matchedTrack: MusicTrack? = nil,
        backupURLs: [URL] = []
    ) {
        self.url = url
        self.headers = headers
        self.qualityLabel = qualityLabel
        self.sourceLabel = sourceLabel
        self.isTrial = isTrial
        self.matchedTrack = matchedTrack
        self.backupURLs = backupURLs
    }
}

// MARK: - Word-by-Word (YRC) & Line-by-Line (LRC) Lyrics Model + Parser

public struct MusicLyricWord: Hashable, Codable, Sendable {
    public let startTime: TimeInterval
    public let duration: TimeInterval
    public let text: String

    public init(startTime: TimeInterval, duration: TimeInterval, text: String) {
        self.startTime = startTime
        self.duration = duration
        self.text = text
    }

    public func progress(at time: TimeInterval) -> Double {
        guard duration > 0 else { return time >= startTime ? 1.0 : 0.0 }
        let ratio = (time - startTime) / duration
        return min(max(ratio, 0.0), 1.0)
    }
}

public struct MusicLyricLine: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let startTime: TimeInterval
    public let duration: TimeInterval
    public let text: String
    public var translation: String?
    public let words: [MusicLyricWord]

    public init(
        id: String? = nil,
        startTime: TimeInterval,
        duration: TimeInterval = 0,
        text: String,
        translation: String? = nil,
        words: [MusicLyricWord] = []
    ) {
        self.id = id ?? "\(Int(startTime * 1000))_\(text.hashValue)"
        self.startTime = startTime
        self.duration = duration
        self.text = text
        self.translation = translation
        self.words = words
    }
}

public struct MusicLyricDocument: Equatable, Codable, Sendable {
    public let lines: [MusicLyricLine]
    public let hasWordTiming: Bool
    public let hasTranslation: Bool

    public static let empty = MusicLyricDocument(lines: [], hasWordTiming: false, hasTranslation: false)

    /// True when the lyric document has enough real timed lines (not just a 2-3 line credit stub).
    public var isSubstantial: Bool {
        lines.count >= 5
    }

    public init(lines: [MusicLyricLine], hasWordTiming: Bool, hasTranslation: Bool) {
        self.lines = lines
        self.hasWordTiming = hasWordTiming
        self.hasTranslation = hasTranslation
    }

    /// O(log N) binary search for active lyric line index at `time`.
    public func activeLineIndex(at time: TimeInterval) -> Int? {
        guard !lines.isEmpty else { return nil }
        var low = 0
        var high = lines.count - 1
        var answer: Int?
        while low <= high {
            let mid = (low + high) / 2
            if lines[mid].startTime <= time + 0.05 {
                answer = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        return answer
    }

    /// Continuous 0...1 reading progress across `lines[index]` for smooth ink-reveal animations (both YRC and LRC).
    public func lineProgress(at index: Int, time: TimeInterval) -> Double {
        guard lines.indices.contains(index) else { return 0 }
        let line = lines[index]
        let inferredDuration: TimeInterval
        if line.duration > 0.15 {
            inferredDuration = line.duration
        } else if index + 1 < lines.count {
            inferredDuration = max(0.8, min(12.0, lines[index + 1].startTime - line.startTime))
        } else {
            inferredDuration = 4.5
        }
        let ratio = (time - line.startTime) / inferredDuration
        return min(max(ratio, 0), 1)
    }

    public static func parse(yrc: String?, lrc: String?, tlyric: String?) -> MusicLyricDocument {
        let translatedMap = parseLRCMap(tlyric ?? "")
        if let yrc, !yrc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let parsedYRC = parseYRC(yrc, translations: translatedMap)
            if !parsedYRC.isEmpty {
                let hasTrans = parsedYRC.contains { ($0.translation ?? "").isEmpty == false }
                return MusicLyricDocument(lines: parsedYRC, hasWordTiming: true, hasTranslation: hasTrans)
            }
        }
        let parsedLRC = parseLRC(lrc ?? "", translations: translatedMap)
        let hasTrans = parsedLRC.contains { ($0.translation ?? "").isEmpty == false }
        return MusicLyricDocument(lines: parsedLRC, hasWordTiming: false, hasTranslation: hasTrans)
    }

    private static func parseYRC(_ raw: String, translations: [(TimeInterval, String)]) -> [MusicLyricLine] {
        var result: [MusicLyricLine] = []
        let linePattern = try? NSRegularExpression(pattern: "^\\[(\\d+),(\\d+)\\](.*)$")
        let wordPattern = try? NSRegularExpression(pattern: "\\((\\d+),(\\d+),\\d+\\)([^\\(]*)")

        for rawLine in raw.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("{") else { continue }
            let nsLine = trimmed as NSString
            guard let lineMatch = linePattern?.firstMatch(in: trimmed, range: NSRange(location: 0, length: nsLine.length)),
                  lineMatch.numberOfRanges >= 4 else { continue }

            let startMs = Double(nsLine.substring(with: lineMatch.range(at: 1))) ?? 0
            let durMs = Double(nsLine.substring(with: lineMatch.range(at: 2))) ?? 0
            let body = nsLine.substring(with: lineMatch.range(at: 3))
            let nsBody = body as NSString

            var words: [MusicLyricWord] = []
            var combinedText = ""
            if let matches = wordPattern?.matches(in: body, range: NSRange(location: 0, length: nsBody.length)) {
                for match in matches where match.numberOfRanges >= 4 {
                    let wStart = (Double(nsBody.substring(with: match.range(at: 1))) ?? startMs) / 1000.0
                    let wDur = (Double(nsBody.substring(with: match.range(at: 2))) ?? 0) / 1000.0
                    let token = nsBody.substring(with: match.range(at: 3))
                    if !token.isEmpty {
                        words.append(MusicLyricWord(startTime: wStart, duration: wDur, text: token))
                        combinedText += token
                    }
                }
            }
            let cleanText = combinedText.trimmingCharacters(in: .whitespaces)
            guard !cleanText.isEmpty else { continue }
            let startSec = startMs / 1000.0
            let translation = nearestTranslation(for: startSec, in: translations)
            result.append(MusicLyricLine(
                startTime: startSec,
                duration: durMs / 1000.0,
                text: cleanText,
                translation: translation,
                words: words
            ))
        }
        return result.sorted { $0.startTime < $1.startTime }
    }

    private static func parseLRC(_ raw: String, translations: [(TimeInterval, String)]) -> [MusicLyricLine] {
        let entries = parseLRCMap(raw)
        return entries.enumerated().map { idx, pair in
            let (time, text) = pair
            let dur: TimeInterval
            if idx + 1 < entries.count {
                dur = max(0.5, min(14.0, entries[idx + 1].0 - time))
            } else {
                dur = 4.5
            }
            return MusicLyricLine(
                startTime: time,
                duration: dur,
                text: text,
                translation: nearestTranslation(for: time, in: translations)
            )
        }
    }

    private static func parseLRCMap(_ raw: String) -> [(TimeInterval, String)] {
        guard !raw.isEmpty else { return [] }
        let normalizedRaw = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let pattern = try? NSRegularExpression(pattern: "\\[(\\d{1,3}):(\\d{2})(?:[.:](\\d{1,3}))?\\]")
        let offsetPattern = try? NSRegularExpression(pattern: "^\\[offset:([+-]?\\d+)\\]$", options: .caseInsensitive)
        var offsetSeconds: TimeInterval = 0
        var pairs: [(TimeInterval, String)] = []

        for rawLine in normalizedRaw.components(separatedBy: "\n") {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            let nsLine = trimmed as NSString

            if let offMatch = offsetPattern?.firstMatch(in: trimmed, range: NSRange(location: 0, length: nsLine.length)),
               offMatch.numberOfRanges >= 2,
               let offMs = Double(nsLine.substring(with: offMatch.range(at: 1))) {
                offsetSeconds = offMs / 1000.0
                continue
            }

            guard let matches = pattern?.matches(in: trimmed, range: NSRange(location: 0, length: nsLine.length)),
                  !matches.isEmpty else { continue }
            let lastEnd = matches.last.map { $0.range.location + $0.range.length } ?? 0
            let lyricText = decodeLyricEntities(nsLine.substring(from: lastEnd)).trimmingCharacters(in: .whitespaces)
            guard !lyricText.isEmpty else { continue }
            if lyricText.contains("歌词来自第三方") || lyricText.contains("歌詞來自第三方") {
                continue
            }

            for match in matches where match.numberOfRanges >= 3 {
                let mins = Double(nsLine.substring(with: match.range(at: 1))) ?? 0
                // Skip bogus sentinel timestamps like [999:00.00]
                if mins >= 99 { continue }
                let secs = Double(nsLine.substring(with: match.range(at: 2))) ?? 0
                var frac: Double = 0
                if match.range(at: 3).location != NSNotFound {
                    let fracStr = nsLine.substring(with: match.range(at: 3))
                    if fracStr.count == 2 {
                        frac = (Double(fracStr) ?? 0) / 100.0
                    } else if fracStr.count == 3 {
                        frac = (Double(fracStr) ?? 0) / 1000.0
                    } else {
                        frac = (Double(fracStr) ?? 0) / 10.0
                    }
                }
                let t = max(0, mins * 60 + secs + frac - offsetSeconds)
                pairs.append((t, lyricText))
            }
        }
        return pairs.sorted { $0.0 < $1.0 }
    }

    private static func decodeLyricEntities(_ raw: String) -> String {
        guard raw.contains("&") else { return raw }
        return raw
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&nbsp;", with: " ")
    }

    private static func nearestTranslation(for time: TimeInterval, in translations: [(TimeInterval, String)]) -> String? {
        guard !translations.isEmpty else { return nil }
        var best: (TimeInterval, String)?
        var bestDiff = Double.greatestFiniteMagnitude
        for item in translations {
            let diff = abs(item.0 - time)
            if diff < bestDiff && diff <= 0.65 {
                bestDiff = diff
                best = item
            }
        }
        return best?.1
    }
}

// MARK: - Customization Config (Discover Modules & Drawer Tools)

public enum MusicDiscoverCardStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case largeCard
    case horizontalShelf
    case compactList

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .largeCard: return "大图"
        case .horizontalShelf: return "横滑"
        case .compactList: return "列表"
        }
    }
}

public enum MusicDiscoverSectionKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case neteaseDaily
    case appleTopSongs
    case appleNewAlbums
    case neteaseCharts

    public var id: String { rawValue }

    public var defaultTitle: String {
        switch self {
        case .neteaseDaily: return "网易云每日推荐"
        case .appleTopSongs: return "Apple Music 热门榜单"
        case .appleNewAlbums: return "Apple Music 新碟新歌"
        case .neteaseCharts: return "网易云飙升热歌"
        }
    }
}

public struct MusicDiscoverSectionConfig: Identifiable, Codable, Equatable, Sendable {
    public var id: String { kind.rawValue }
    public let kind: MusicDiscoverSectionKind
    public var isVisible: Bool
    public var style: MusicDiscoverCardStyle

    public init(kind: MusicDiscoverSectionKind, isVisible: Bool = true, style: MusicDiscoverCardStyle) {
        self.kind = kind
        self.isVisible = isVisible
        self.style = style
    }
}

public enum MusicDrawerToolKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case queue
    case playMode
    case quality
    case switchSource
    case download
    case sleepTimer
    case speed
    case airPlay
    case comments
    case shareCard
    case fmDislike

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .queue: return "播放队列"
        case .playMode: return "循环模式"
        case .quality: return "音质选择"
        case .switchSource: return "换源匹配"
        case .download: return "离线下载"
        case .sleepTimer: return "定时关闭"
        case .speed: return "播放倍速"
        case .airPlay: return "音频输出"
        case .comments: return "歌曲评论"
        case .shareCard: return "歌词卡片"
        case .fmDislike: return "FM 不喜欢"
        }
    }

    public var sfSymbol: String {
        switch self {
        case .queue: return "list.bullet"
        case .playMode: return "repeat"
        case .quality: return "waveform"
        case .switchSource: return "arrow.triangle.2.circlepath"
        case .download: return "arrow.down.circle"
        case .sleepTimer: return "timer"
        case .speed: return "gauge.with.needle"
        case .airPlay: return "airplayaudio"
        case .comments: return "text.bubble"
        case .shareCard: return "doc.text.image"
        case .fmDislike: return "hand.thumbsdown"
        }
    }
}

public struct MusicDrawerToolConfig: Identifiable, Codable, Equatable, Sendable {
    public var id: String { kind.rawValue }
    public let kind: MusicDrawerToolKind
    public var isVisible: Bool

    public init(kind: MusicDrawerToolKind, isVisible: Bool = true) {
        self.kind = kind
        self.isVisible = isVisible
    }
}

public enum BuiltinMusicSourceKind: String, Codable, CaseIterable, Sendable {
    case gdJoox = "gd_joox"
    case miguDirect = "migu_direct"
    case gdNetease = "gd_netease"
    case bilibiliAudio = "bilibili_audio"

    public var pluginID: String { "builtin_\(rawValue)" }

    public var defaultName: String {
        switch self {
        case .gdJoox: return "JOOX 无损曲库（智能防限流）"
        case .miguDirect: return "酷我直连（免限流完整版）"
        case .gdNetease: return "网易云 VIP 解锁（无损/320k）"
        case .bilibiliAudio: return "哔哩哔哩原声（全网直连兜底）"
        }
    }

    public var formatSubtitle: String {
        switch self {
        case .gdJoox: return "内置无损源 · JOOX 原版 FLAC/320K，智能节流防 429"
        case .miguDirect: return "内置直连源 · 酷我官方曲库完整版，独立通道零拥堵"
        case .gdNetease: return "内置解锁源 · 网易云曲目直连解锁完整版"
        case .bilibiliAudio: return "内置高稳源 · 全站直搜 + 免 412 直链 + 多节点容灾"
        }
    }

    public func makeDefaultRecord() -> MusicPluginRecord {
        MusicPluginRecord(
            id: pluginID,
            name: defaultName,
            sourceURL: "builtin://\(rawValue)",
            scriptBody: "",
            isEnabled: true,
            isLXFormat: false,
            builtinKind: self
        )
    }
}

public struct MusicPluginRecord: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public var name: String
    public var sourceURL: String?
    public var scriptBody: String
    public var isEnabled: Bool
    public var isLXFormat: Bool
    public var builtinKind: BuiltinMusicSourceKind?
    public var addedAt: Date

    public var isBuiltin: Bool { builtinKind != nil }

    public var formatBadge: String {
        if let builtinKind {
            return builtinKind.formatSubtitle
        }
        return isLXFormat ? "LX Music 脚本" : "MusicFree 脚本"
    }

    public init(
        id: String = UUID().uuidString,
        name: String,
        sourceURL: String? = nil,
        scriptBody: String,
        isEnabled: Bool = true,
        isLXFormat: Bool = false,
        builtinKind: BuiltinMusicSourceKind? = nil,
        addedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.sourceURL = sourceURL
        self.scriptBody = scriptBody
        self.isEnabled = isEnabled
        self.isLXFormat = isLXFormat
        self.builtinKind = builtinKind
        self.addedAt = addedAt
    }
}

public struct MusicCustomizationConfig: Codable, Equatable, Sendable {
    public var appearanceMode: MusicAppearanceMode
    public var preferredQuality: MusicAudioQuality
    public var autoCacheLimitMB: Int
    public var discoverSections: [MusicDiscoverSectionConfig]
    public var drawerTools: [MusicDrawerToolConfig]
    public var appleStorefront: String
    /// Apple Music-style crossfade duration in seconds (0 = disabled, default 4.0s).
    public var crossfadeSeconds: Double?

    public var effectiveCrossfadeSeconds: TimeInterval {
        max(0, min(crossfadeSeconds ?? 4.0, 10.0))
    }

    public static let `default` = MusicCustomizationConfig(
        appearanceMode: .followApp,
        preferredQuality: .lossless,
        autoCacheLimitMB: 2048,
        discoverSections: [
            MusicDiscoverSectionConfig(kind: .neteaseDaily, isVisible: true, style: .horizontalShelf),
            MusicDiscoverSectionConfig(kind: .appleTopSongs, isVisible: true, style: .compactList),
            MusicDiscoverSectionConfig(kind: .appleNewAlbums, isVisible: true, style: .horizontalShelf),
            MusicDiscoverSectionConfig(kind: .neteaseCharts, isVisible: true, style: .compactList)
        ],
        drawerTools: [
            MusicDrawerToolConfig(kind: .queue),
            MusicDrawerToolConfig(kind: .playMode),
            MusicDrawerToolConfig(kind: .quality),
            MusicDrawerToolConfig(kind: .switchSource),
            MusicDrawerToolConfig(kind: .download),
            MusicDrawerToolConfig(kind: .sleepTimer),
            MusicDrawerToolConfig(kind: .speed),
            MusicDrawerToolConfig(kind: .airPlay),
            MusicDrawerToolConfig(kind: .comments),
            MusicDrawerToolConfig(kind: .shareCard),
            MusicDrawerToolConfig(kind: .fmDislike)
        ],
        appleStorefront: "cn",
        crossfadeSeconds: 4.0
    )
}
