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
        self.artworkURL = MusicArtworkURLNormalizer.upgradeToHD(artworkURL)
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
        guard raw.unicodeScalars.contains(where: { $0.value >= 0x2E80 }) else { return raw }
        return raw.applyingTransform(StringTransform(rawValue: "Traditional-Simplified"), reverse: false) ?? raw
    }

    public static func normalizeToken(_ raw: String) -> String {
        let simplified = toSimplifiedChinese(raw).lowercased()
        let stripped = simplified.replacingOccurrences(of: "\\([^)]*\\)|（[^）]*）|\\[[^\\]]*\\]|【[^】]*】|《|》", with: "", options: .regularExpression)
        let scalars = stripped.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || $0.value > 0x2E80 }
        return String(String.UnicodeScalarView(scalars))
    }

    public func upgradingArtworkToHD() -> MusicTrack {
        let upgraded = MusicArtworkURLNormalizer.upgradeToHD(artworkURL)
        guard upgraded != artworkURL else { return self }
        var copy = self
        copy.artworkURL = upgraded
        return copy
    }
}

// MARK: - Unified HD Cover Artwork URL Normalizer (>= 600x600, Target 800x800+)

public enum MusicArtworkURLNormalizer {
    private static let appleDimRegex = try? NSRegularExpression(
        pattern: "/(\\d+)x(\\d+)(?:bb|cc|sr|bf|fa|ac|wh)?(?:-\\d+)?\\.(jpg|jpeg|png|webp)",
        options: .caseInsensitive
    )
    private static let neteaseParamRegex = try? NSRegularExpression(
        pattern: "([?&]param=)(\\d+)y(\\d+)",
        options: .caseInsensitive
    )
    private static let qqCoverRegex = try? NSRegularExpression(
        pattern: "(T00[12]R)(\\d+)x(\\d+)(M000)",
        options: .caseInsensitive
    )
    private static let qqGenericDimRegex = try? NSRegularExpression(
        pattern: "(music/photo_new/[^/]*R)(\\d+)x(\\d+)",
        options: .caseInsensitive
    )
    private static let kugouSizeRegex = try? NSRegularExpression(
        pattern: "(stdmusic)/(?:\\{size\\}|100|120|150|200|240|300|400|480)/",
        options: .caseInsensitive
    )
    private static let kuwoSizeRegex = try? NSRegularExpression(
        pattern: "(/(?:star/)?albumcover/)(?:70|100|120|240|300)/",
        options: .caseInsensitive
    )
    private static let miguDimRegex = try? NSRegularExpression(
        pattern: "_(\\d+)x(\\d+)(\\.(?:jpg|jpeg|png|webp))",
        options: .caseInsensitive
    )
    private static let jooxCoverRegex = try? NSRegularExpression(
        pattern: "(/JOOXcover/\\d+/[^/]+/)(\\d+)$",
        options: .caseInsensitive
    )
    private static let biliResizeRegex = try? NSRegularExpression(
        pattern: "@\\d+w_\\d+h[^\\s?]*$",
        options: .caseInsensitive
    )
    private static let smallDimDetectRegex = try? NSRegularExpression(
        pattern: "(?:^|[/_=?R-])(\\d{2,3})[xy](\\d{2,3})(?:[^\\d]|$)",
        options: .caseInsensitive
    )

    private static func extractHost(from urlStr: String) -> String {
        if let h = URL(string: urlStr)?.host?.lowercased(), !h.isEmpty {
            return h
        }
        guard let schemeRange = urlStr.range(of: "://") else { return "" }
        let afterScheme = urlStr[schemeRange.upperBound...]
        let hostPart = afterScheme.prefix { $0 != "/" && $0 != "?" && $0 != "#" && $0 != ":" }
        return hostPart.lowercased()
    }

    /// Rewrites album cover URLs across Apple Music, NetEase, QQ, Kuwo, Kugou, Migu, JOOX, and Bilibili
    /// to HTTPS and >= 600x600 (targeting 800x800+) resolution.
    public static func upgradeToHD(_ raw: String?) -> String? {
        guard let raw else { return nil }
        var urlStr = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !urlStr.isEmpty else { return nil }

        if urlStr.hasPrefix("//") {
            urlStr = "https:" + urlStr
        } else if urlStr.lowercased().hasPrefix("http://") {
            urlStr = "https://" + urlStr.dropFirst("http://".count)
        }

        let host = extractHost(from: urlStr)

        // 1. Apple Music / iTunes (mzstatic.com) -> 800x800bb (strip -60 JPEG compression suffix too)
        if host.contains("mzstatic.com") || host.contains("itunes.apple.com") {
            if urlStr.contains("{w}x{h}") {
                urlStr = urlStr.replacingOccurrences(of: "{w}x{h}", with: "800x800")
            }
            if let regex = appleDimRegex {
                let ns = urlStr as NSString
                if let match = regex.firstMatch(in: urlStr, range: NSRange(location: 0, length: ns.length)),
                   match.numberOfRanges >= 4 {
                    let w = Int(ns.substring(with: match.range(at: 1))) ?? 0
                    let h = Int(ns.substring(with: match.range(at: 2))) ?? 0
                    let ext = ns.substring(with: match.range(at: 3))
                    let fullToken = ns.substring(with: match.range(at: 0))
                    let hasLowQualitySuffix = fullToken.contains("-")
                    let targetDim = max(800, min(max(w, h), 1200))
                    if min(w, h) < 800 || hasLowQualitySuffix {
                        urlStr = ns.replacingCharacters(in: match.range(at: 0), with: "/\(targetDim)x\(targetDim)bb.\(ext)")
                    }
                }
            }
            return urlStr
        }

        // 2. NetEase Cloud Music (music.126.net) -> ?param=800y800
        if host.contains("126.net") || host.contains("music.163.com") {
            if let regex = neteaseParamRegex {
                let ns = urlStr as NSString
                if let match = regex.firstMatch(in: urlStr, range: NSRange(location: 0, length: ns.length)),
                   match.numberOfRanges >= 4 {
                    let prefix = ns.substring(with: match.range(at: 1))
                    let w = Int(ns.substring(with: match.range(at: 2))) ?? 0
                    let h = Int(ns.substring(with: match.range(at: 3))) ?? 0
                    if min(w, h) < 800 {
                        urlStr = ns.replacingCharacters(in: match.range(at: 0), with: "\(prefix)800y800")
                    }
                    return urlStr
                }
            }
            if !urlStr.contains("?") {
                urlStr += "?param=800y800"
            }
            return urlStr
        }

        // 3. QQ Music (y.gtimg.cn / y.qq.com) -> T002R800x800M000
        if host.contains("gtimg.cn") || host.contains("qq.com") {
            if let regex = qqCoverRegex {
                let ns = urlStr as NSString
                if let match = regex.firstMatch(in: urlStr, range: NSRange(location: 0, length: ns.length)),
                   match.numberOfRanges >= 5 {
                    let w = Int(ns.substring(with: match.range(at: 2))) ?? 0
                    let h = Int(ns.substring(with: match.range(at: 3))) ?? 0
                    if min(w, h) < 800 {
                        let p1 = ns.substring(with: match.range(at: 1))
                        let p4 = ns.substring(with: match.range(at: 4))
                        urlStr = ns.replacingCharacters(in: match.range(at: 0), with: "\(p1)800x800\(p4)")
                    }
                    return urlStr
                }
            }
            if let regex = qqGenericDimRegex {
                let ns = urlStr as NSString
                if let match = regex.firstMatch(in: urlStr, range: NSRange(location: 0, length: ns.length)),
                   match.numberOfRanges >= 4 {
                    let w = Int(ns.substring(with: match.range(at: 2))) ?? 0
                    let h = Int(ns.substring(with: match.range(at: 3))) ?? 0
                    if min(w, h) < 800 {
                        let p1 = ns.substring(with: match.range(at: 1))
                        urlStr = ns.replacingCharacters(in: match.range(at: 0), with: "\(p1)800x800")
                    }
                }
            }
            return urlStr
        }

        // 4. Kugou (kugou.com) -> strip size bucket to fetch original full-res artwork
        if host.contains("kugou.com") {
            if let regex = kugouSizeRegex {
                let ns = urlStr as NSString
                urlStr = regex.stringByReplacingMatches(
                    in: urlStr,
                    range: NSRange(location: 0, length: ns.length),
                    withTemplate: "$1/"
                )
            }
            return urlStr
        }

        // 5. Kuwo (kuwo.cn) -> upgrade 120/240/300 to 500 (highest reliable Kuwo CDN bucket; playback also enriches >= 800x800)
        if host.contains("kuwo.cn") {
            if let regex = kuwoSizeRegex {
                let ns = urlStr as NSString
                if let match = regex.firstMatch(in: urlStr, range: NSRange(location: 0, length: ns.length)),
                   match.numberOfRanges >= 2 {
                    let prefix = ns.substring(with: match.range(at: 1))
                    urlStr = ns.replacingCharacters(in: match.range(at: 0), with: "\(prefix)500/")
                }
            }
            return urlStr
        }

        // 6. Migu (migu.cn) -> upgrade small _WxH to _800x800
        if host.contains("migu.cn") {
            if let regex = miguDimRegex {
                let ns = urlStr as NSString
                if let match = regex.firstMatch(in: urlStr, range: NSRange(location: 0, length: ns.length)),
                   match.numberOfRanges >= 4 {
                    let w = Int(ns.substring(with: match.range(at: 1))) ?? 0
                    let h = Int(ns.substring(with: match.range(at: 2))) ?? 0
                    let ext = ns.substring(with: match.range(at: 3))
                    if min(w, h) < 800 {
                        urlStr = ns.replacingCharacters(in: match.range(at: 0), with: "_800x800\(ext)")
                    }
                }
            }
            return urlStr
        }

        // 7. JOOX (image.joox.com) -> upgrade /100, /150, /300, /500 to /1000 HD
        if host.contains("joox.com") {
            if let regex = jooxCoverRegex {
                let ns = urlStr as NSString
                if let match = regex.firstMatch(in: urlStr, range: NSRange(location: 0, length: ns.length)),
                   match.numberOfRanges >= 3 {
                    let dim = Int(ns.substring(with: match.range(at: 2))) ?? 0
                    if dim < 1000 {
                        let prefix = ns.substring(with: match.range(at: 1))
                        urlStr = ns.replacingCharacters(in: match.range(at: 0), with: "\(prefix)1000")
                    }
                }
            }
            return urlStr
        }

        // 8. Bilibili (hdslb.com) -> strip @320w_200h... thumbnail suffix for full-res
        if host.contains("hdslb.com") || host.contains("bilibili.com") {
            if let regex = biliResizeRegex {
                let ns = urlStr as NSString
                urlStr = regex.stringByReplacingMatches(
                    in: urlStr,
                    range: NSRange(location: 0, length: ns.length),
                    withTemplate: ""
                )
            }
            return urlStr
        }

        return urlStr
    }

    /// Provides a safe `/500` fallback URL when a rare JOOX cover lacks `/1000`.
    public static func jooxFallback500URL(for urlString: String) -> String? {
        guard urlString.lowercased().contains("image.joox.com"),
              urlString.hasSuffix("/1000") else { return nil }
        return String(urlString.dropLast(4)) + "500"
    }

    /// True when the artwork URL is missing, non-square video thumbnail, or known to be < 600px.
    public static func needsHDEnrichment(_ raw: String?) -> Bool {
        guard let upgraded = upgradeToHD(raw), !upgraded.isEmpty else { return true }
        let host = extractHost(from: upgraded)
        if host.contains("kuwo.cn") || host.contains("hdslb.com") || host.contains("bilibili.com") {
            return true
        }
        if let regex = smallDimDetectRegex {
            let ns = upgraded as NSString
            if let match = regex.firstMatch(in: upgraded, range: NSRange(location: 0, length: ns.length)),
               match.numberOfRanges >= 3 {
                let w = Int(ns.substring(with: match.range(at: 1))) ?? 0
                let h = Int(ns.substring(with: match.range(at: 2))) ?? 0
                if w > 0 && h > 0 && min(w, h) < 600 {
                    return true
                }
            }
        }
        return false
    }

    /// True when `candidate` is a strictly better HD studio artwork than `existing`.
    public static func shouldUpgrade(existing: String?, with candidate: String?) -> Bool {
        guard let cleanCand = upgradeToHD(candidate), !cleanCand.isEmpty else { return false }
        guard let cleanExisting = upgradeToHD(existing), !cleanExisting.isEmpty else { return true }
        return needsHDEnrichment(cleanExisting) && !needsHDEnrichment(cleanCand)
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
        self.coverURL = MusicArtworkURLNormalizer.upgradeToHD(coverURL)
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

    public func upgradingArtworkToHD() -> MusicPlaylist {
        var copy = self
        copy.coverURL = MusicArtworkURLNormalizer.upgradeToHD(coverURL)
        copy.tracks = tracks.map { $0.upgradingArtworkToHD() }
        return copy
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
    public let fromRememberedSource: Bool

    public init(
        url: URL,
        headers: [String: String] = [:],
        qualityLabel: String,
        sourceLabel: String,
        isTrial: Bool = false,
        matchedTrack: MusicTrack? = nil,
        backupURLs: [URL] = [],
        fromRememberedSource: Bool = false
    ) {
        self.url = url
        self.headers = headers
        self.qualityLabel = qualityLabel
        self.sourceLabel = sourceLabel
        self.isTrial = isTrial
        self.matchedTrack = matchedTrack
        self.backupURLs = backupURLs
        self.fromRememberedSource = fromRememberedSource
    }
}

public struct RememberedMusicSource: Codable, Equatable, Sendable {
    public var trackKey: String
    public var matchedTrack: MusicTrack
    public var qualityLabel: String
    public var sourceLabel: String
    public var isManualSelection: Bool
    public var savedAt: Date
    public var failureCount: Int

    public init(
        trackKey: String,
        matchedTrack: MusicTrack,
        qualityLabel: String,
        sourceLabel: String,
        isManualSelection: Bool = false,
        savedAt: Date = Date(),
        failureCount: Int = 0
    ) {
        self.trackKey = trackKey
        self.matchedTrack = matchedTrack
        self.qualityLabel = qualityLabel
        self.sourceLabel = sourceLabel
        self.isManualSelection = isManualSelection
        self.savedAt = savedAt
        self.failureCount = failureCount
    }
}

public struct MusicMatchAuditResult: Equatable, Sendable {
    public let isApproved: Bool
    public let score: Int
    public let isOriginalStudio: Bool
    public let reason: String

    public init(isApproved: Bool, score: Int, isOriginalStudio: Bool, reason: String) {
        self.isApproved = isApproved
        self.score = score
        self.isOriginalStudio = isOriginalStudio
        self.reason = reason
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
        // Guarantee ascending startTime order so O(log N) binary search during scrubbing is always exact.
        var isAlreadySorted = true
        if lines.count > 1 {
            for idx in 1..<lines.count where lines[idx].startTime < lines[idx - 1].startTime {
                isAlreadySorted = false
                break
            }
        }
        if isAlreadySorted {
            self.lines = lines
        } else {
            self.lines = lines.enumerated()
                .sorted { lhs, rhs in
                    if lhs.element.startTime != rhs.element.startTime {
                        return lhs.element.startTime < rhs.element.startTime
                    }
                    return lhs.offset < rhs.offset
                }
                .map(\.element)
        }
        self.hasWordTiming = hasWordTiming
        self.hasTranslation = hasTranslation
    }

    /// O(log N) binary search for active lyric line index at `time`.
    /// Returns `nil` when `time` precedes the first line; otherwise returns the latest line whose `startTime <= time + 0.02`.
    public func activeLineIndex(at time: TimeInterval) -> Int? {
        guard !lines.isEmpty, time.isFinite else { return nil }
        let clampedTime = max(0, time)
        let lookahead: TimeInterval = 0.02
        if clampedTime + lookahead < lines[0].startTime {
            return nil
        }
        var low = 0
        var high = lines.count - 1
        var answer: Int?
        while low <= high {
            let mid = (low + high) / 2
            if lines[mid].startTime <= clampedTime + lookahead {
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
        var result: [(Int, MusicLyricLine)] = []
        let linePattern = try? NSRegularExpression(pattern: "^\\[(\\d+),(\\d+)\\](.*)$")
        let wordPattern = try? NSRegularExpression(pattern: "\\((\\d+),(\\d+),\\d+\\)([^\\(]*)")
        let offsetPattern = try? NSRegularExpression(pattern: "^\\[offset:\\s*([+-]?\\d+)\\s*\\]$", options: .caseInsensitive)
        var offsetSeconds: TimeInterval = 0
        var seq = 0

        let normalizedRaw = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        for rawLine in normalizedRaw.components(separatedBy: "\n") {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("{") else { continue }
            let nsLine = trimmed as NSString

            if let offMatch = offsetPattern?.firstMatch(in: trimmed, range: NSRange(location: 0, length: nsLine.length)),
               offMatch.numberOfRanges >= 2,
               let offMs = Double(nsLine.substring(with: offMatch.range(at: 1))) {
                offsetSeconds = offMs / 1000.0
                continue
            }

            guard let lineMatch = linePattern?.firstMatch(in: trimmed, range: NSRange(location: 0, length: nsLine.length)),
                  lineMatch.numberOfRanges >= 4 else { continue }

            let startMs = Double(nsLine.substring(with: lineMatch.range(at: 1))) ?? 0
            let durMs = Double(nsLine.substring(with: lineMatch.range(at: 2))) ?? 0
            let body = nsLine.substring(with: lineMatch.range(at: 3))
            let nsBody = body as NSString

            var words: [MusicLyricWord] = []
            var combinedText = ""
            if let matches = wordPattern?.matches(in: body, range: NSRange(location: 0, length: nsBody.length)), !matches.isEmpty {
                for match in matches where match.numberOfRanges >= 4 {
                    let wStartRaw = (Double(nsBody.substring(with: match.range(at: 1))) ?? startMs) / 1000.0
                    let wStart = max(0, wStartRaw - offsetSeconds)
                    let wDur = (Double(nsBody.substring(with: match.range(at: 2))) ?? 0) / 1000.0
                    let token = decodeLyricEntities(nsBody.substring(with: match.range(at: 3)))
                    if !token.isEmpty {
                        words.append(MusicLyricWord(startTime: wStart, duration: wDur, text: token))
                        combinedText += token
                    }
                }
            } else {
                combinedText = decodeLyricEntities(body)
            }
            let cleanText = combinedText.trimmingCharacters(in: .whitespaces)
            guard !cleanText.isEmpty else { continue }
            let startSec = max(0, startMs / 1000.0 - offsetSeconds)
            let translation = nearestTranslation(for: startSec, in: translations)
            result.append((
                seq,
                MusicLyricLine(
                    startTime: startSec,
                    duration: max(0, durMs / 1000.0),
                    text: cleanText,
                    translation: translation,
                    words: words
                )
            ))
            seq += 1
        }
        return result
            .sorted { lhs, rhs in
                if lhs.1.startTime != rhs.1.startTime { return lhs.1.startTime < rhs.1.startTime }
                return lhs.0 < rhs.0
            }
            .map(\.1)
    }

    private struct ParsedLRCEntry {
        let time: TimeInterval
        let text: String?
        let order: Int
    }

    private static func parseLRC(_ raw: String, translations: [(TimeInterval, String)]) -> [MusicLyricLine] {
        let allEntries = parseLRCEntries(raw)
        let lyricEntries = allEntries.filter { $0.text != nil }
        guard !lyricEntries.isEmpty else { return [] }

        let gapTimes = allEntries.compactMap { $0.text == nil ? $0.time : nil }

        return lyricEntries.enumerated().map { idx, entry in
            let time = entry.time
            let text = entry.text ?? ""
            let nextLyricTime = (idx + 1 < lyricEntries.count) ? lyricEntries[idx + 1].time : nil
            let nextGapTime = gapTimes.first { $0 > time + 0.1 }
            let endBoundary: TimeInterval?
            switch (nextLyricTime, nextGapTime) {
            case let (l?, g?): endBoundary = min(l, g)
            case let (l?, nil): endBoundary = l
            case let (nil, g?): endBoundary = g
            case (nil, nil): endBoundary = nil
            }

            let dur: TimeInterval
            if let endBoundary {
                dur = max(0.5, min(14.0, endBoundary - time))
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
        parseLRCEntries(raw).compactMap { entry in
            guard let text = entry.text else { return nil }
            return (entry.time, text)
        }
    }

    private static func parseLRCEntries(_ raw: String) -> [ParsedLRCEntry] {
        guard !raw.isEmpty else { return [] }
        let normalizedRaw = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let leadingPrefixPattern = try? NSRegularExpression(pattern: "^((?:\\[\\d{1,3}:\\d{2}(?:[.:]\\d{1,6})?\\]\\s*)+)(.*)$")
        let tagPattern = try? NSRegularExpression(pattern: "\\[(\\d{1,3}):(\\d{2})(?:[.:](\\d{1,6}))?\\]")
        let enhancedWordTagPattern = try? NSRegularExpression(pattern: "<\\d{1,3}:\\d{2}(?:[.:]\\d{1,6})?>")
        let offsetPattern = try? NSRegularExpression(pattern: "^\\[offset:\\s*([+-]?\\d+)\\s*\\]$", options: .caseInsensitive)
        var offsetSeconds: TimeInterval = 0
        var entries: [ParsedLRCEntry] = []
        var seq = 0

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

            let timestampPrefix: String
            let rawBody: String
            if let leadMatch = leadingPrefixPattern?.firstMatch(in: trimmed, range: NSRange(location: 0, length: nsLine.length)),
               leadMatch.numberOfRanges >= 3 {
                timestampPrefix = nsLine.substring(with: leadMatch.range(at: 1))
                rawBody = nsLine.substring(with: leadMatch.range(at: 2))
            } else if let matches = tagPattern?.matches(in: trimmed, range: NSRange(location: 0, length: nsLine.length)),
                      !matches.isEmpty {
                let lastEnd = matches.last.map { $0.range.location + $0.range.length } ?? 0
                timestampPrefix = nsLine.substring(to: lastEnd)
                rawBody = nsLine.substring(from: lastEnd)
            } else {
                continue
            }

            let nsPrefix = timestampPrefix as NSString
            guard let matches = tagPattern?.matches(in: timestampPrefix, range: NSRange(location: 0, length: nsPrefix.length)),
                  !matches.isEmpty else { continue }

            let cleanedBody: String
            if let wordRegex = enhancedWordTagPattern {
                let nsBody = rawBody as NSString
                cleanedBody = wordRegex.stringByReplacingMatches(
                    in: rawBody,
                    range: NSRange(location: 0, length: nsBody.length),
                    withTemplate: ""
                )
            } else {
                cleanedBody = rawBody
            }

            let lyricText = decodeLyricEntities(cleanedBody).trimmingCharacters(in: .whitespaces)
            if lyricText.contains("歌词来自第三方") || lyricText.contains("歌詞來自第三方") {
                continue
            }

            for match in matches where match.numberOfRanges >= 3 {
                let mins = Double(nsPrefix.substring(with: match.range(at: 1))) ?? 0
                // Skip bogus sentinel timestamps like [999:00.00]
                if mins >= 99 { continue }
                let secs = Double(nsPrefix.substring(with: match.range(at: 2))) ?? 0
                var frac: Double = 0
                if match.range(at: 3).location != NSNotFound {
                    let fracStr = nsPrefix.substring(with: match.range(at: 3))
                    if let fracVal = Double(fracStr), !fracStr.isEmpty {
                        frac = fracVal / pow(10.0, Double(fracStr.count))
                    }
                }
                let t = max(0, mins * 60 + secs + frac - offsetSeconds)
                entries.append(ParsedLRCEntry(time: t, text: lyricText.isEmpty ? nil : lyricText, order: seq))
                seq += 1
            }
        }

        return entries.sorted { lhs, rhs in
            if lhs.time != rhs.time { return lhs.time < rhs.time }
            return lhs.order < rhs.order
        }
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
    case dynamicCover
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
        case .dynamicCover: return "全屏动效"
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
        case .dynamicCover: return "sparkles.rectangle.stack"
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

public enum MusicSourceTier: Int, Codable, Comparable, Sendable {
    case losslessPrimary = 0
    case reliableFallback = 1
    case blocked = 2

    public static func < (lhs: MusicSourceTier, rhs: MusicSourceTier) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

public enum BuiltinMusicSourceKind: String, Codable, CaseIterable, Sendable {
    case gdJoox = "gd_joox"
    case miguDirect = "migu_direct"
    case gdNetease = "gd_netease"
    case bilibiliAudio = "bilibili_audio"

    public var pluginID: String { "builtin_\(rawValue)" }

    /// Default active state: lossless primary + 2 reliable studio fallbacks; noisy/video sources blocked by default.
    public var defaultEnabled: Bool {
        switch self {
        case .gdJoox, .miguDirect, .gdNetease:
            return true
        case .bilibiliAudio:
            return false
        }
    }

    public var sourceTier: MusicSourceTier {
        switch self {
        case .gdJoox:
            return .losslessPrimary
        case .miguDirect, .gdNetease:
            return .reliableFallback
        case .bilibiliAudio:
            return .blocked
        }
    }

    public var priorityRank: Int {
        switch self {
        case .gdJoox: return 0
        case .miguDirect: return 1
        case .gdNetease: return 2
        case .bilibiliAudio: return 99
        }
    }

    public var roleBadge: String {
        switch self {
        case .gdJoox: return "无损优先"
        case .miguDirect: return "兜底 1"
        case .gdNetease: return "兜底 2"
        case .bilibiliAudio: return "默认屏蔽"
        }
    }

    public var defaultName: String {
        switch self {
        case .gdJoox: return "JOOX 无损曲库（默认优先）"
        case .miguDirect: return "酷我无损直连（高稳兜底）"
        case .gdNetease: return "网易云 VIP 解锁（无损兜底）"
        case .bilibiliAudio: return "哔哩哔哩原声（默认屏蔽）"
        }
    }

    public var formatSubtitle: String {
        switch self {
        case .gdJoox: return "无损优先 · JOOX 原版 FLAC/320K，智能防限流"
        case .miguDirect: return "高稳兜底 · 酷我官方曲库 FLAC/320K 独立通道"
        case .gdNetease: return "VIP 兜底 · 网易云曲目无损/320K 直连解锁"
        case .bilibiliAudio: return "已默认屏蔽 · 非无损视频音轨，按需手动开启"
        }
    }

    public func makeDefaultRecord() -> MusicPluginRecord {
        MusicPluginRecord(
            id: pluginID,
            name: defaultName,
            sourceURL: "builtin://\(rawValue)",
            scriptBody: "",
            isEnabled: defaultEnabled,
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
    /// In-app full-screen dynamic motion cover mode (toggled via the swipe-down drawer button).
    public var fullScreenDynamicCover: Bool?

    public var effectiveCrossfadeSeconds: TimeInterval {
        max(0, min(crossfadeSeconds ?? 4.0, 10.0))
    }

    public var isFullScreenDynamicCoverEnabled: Bool {
        fullScreenDynamicCover ?? false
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
            MusicDrawerToolConfig(kind: .dynamicCover),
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
        crossfadeSeconds: 4.0,
        fullScreenDynamicCover: false
    )
}

enum RadioPreference: String, CaseIterable {
    case mix = "私人漫游"
    case familiar = "熟悉模式"
    case explore = "探索模式"
    case apple = "Apple Music 热榜"
}

struct MusicResults: Sendable {
    let top: MusicTrack?
    let tracks: [MusicTrack]

    // Each response only classifies newly arrived tracks. A partial page never
    // has to re-normalize earlier titles, artists or album names.
    struct Matcher {
        private enum Match {
            case exact(plain: Bool)
            case related(String)
            case reject
        }

        private let anchor: MusicTrack
        private let key: String
        private let raw: String
        private let explicit: Bool
        private static let versions = ["live", "现场", "伴奏", "翻唱", "remix", "cover", "演唱会", "纯音乐", "dj", "改编", "重制", "remaster"]
        private var classified = [MusicTrack: Match]()

        init(query: String) {
            anchor = MusicTrack(sourceKind: .netease, sourceID: "query", title: query, artists: [])
            key = MusicTrack.normalizeToken(query)
            let simplified = MusicTrack.toSimplifiedChinese(query).lowercased()
            raw = simplified
            explicit = Self.versions.contains { simplified.contains($0) }
        }

        private func classify(_ track: MusicTrack) -> Match {
            let title = MusicTrack.normalizeToken(track.title)
            guard !title.isEmpty else { return .reject }
            if !explicit && title == key {
                let plain = MusicTrack.toSimplifiedChinese(track.title).lowercased().trimmingCharacters(in: .whitespaces)
                return .exact(plain: plain == raw)
            }
            if !explicit && title.hasPrefix(key) {
                let suffix = String(title.dropFirst(key.count))
                if Self.versions.contains(where: { suffix.contains($0) }) { return .reject }
            }
            if !explicit && MusicSourceRouter.isUnwantedDerivative(candidate: track, for: anchor) { return .reject }
            return .related(title + "|" + MusicTrack.normalizeToken(track.artists.first ?? ""))
        }

        mutating func merge(_ candidates: [MusicTrack]) -> MusicResults {
            var best: MusicTrack?
            var hasPlainTitle = false
            var seen = Set<String>()
            var other = [MusicTrack]()
            for track in candidates {
                let result: Match
                if let previous = classified[track] {
                    result = previous
                } else {
                    result = classify(track)
                    classified[track] = result
                }
                switch result {
                case .exact(let plain):
                    if best == nil || (plain && !hasPlainTitle) {
                        hasPlainTitle = plain
                        best = track
                    }
                case .related(let identity):
                    if seen.insert(identity).inserted { other.append(track) }
                case .reject:
                    continue
                }
            }
            return MusicResults(top: best, other: other)
        }
    }

    private init(top: MusicTrack?, other: [MusicTrack]) {
        self.top = top
        tracks = (top.map { [$0] } ?? []) + other
    }

    init(_ candidates: [MusicTrack] = [], query: String = "") {
        guard !candidates.isEmpty else {
            self = MusicResults(top: nil, other: [])
            return
        }
        var matcher = Matcher(query: query)
        self = matcher.merge(candidates)
    }

    func visible(expanded: Bool) -> [MusicTrack] {
        if !expanded, let top { return [top] }
        return tracks
    }
}
