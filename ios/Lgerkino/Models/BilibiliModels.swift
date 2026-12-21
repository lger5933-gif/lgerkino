import Foundation

// MARK: - Account & Authentication Models

public struct BiliAccountProfile: Codable, Hashable, Sendable {
    public let mid: Int64
    public let uname: String
    public let face: String
    public let level: Int
    public let vipStatus: Int
    public let vipType: Int
    public let vipLabel: String
    public let coins: Double

    public var isVIP: Bool { vipStatus == 1 }

    public var vipBadgeText: String? {
        guard isVIP else { return nil }
        if !vipLabel.isEmpty { return vipLabel }
        return vipType >= 2 ? "年度大会员" : "大会员"
    }

    public init(
        mid: Int64,
        uname: String,
        face: String,
        level: Int = 0,
        vipStatus: Int = 0,
        vipType: Int = 0,
        vipLabel: String = "",
        coins: Double = 0
    ) {
        self.mid = mid
        self.uname = uname
        self.face = face
        self.level = level
        self.vipStatus = vipStatus
        self.vipType = vipType
        self.vipLabel = vipLabel
        self.coins = coins
    }
}

public struct BiliQRCodeSession: Hashable, Sendable {
    public let url: String
    public let qrcodeKey: String

    public init(url: String, qrcodeKey: String) {
        self.url = url
        self.qrcodeKey = qrcodeKey
    }
}

public enum BiliQRPollState: Equatable, Sendable {
    case waitingScan
    case scannedWaitingConfirm
    case expired
    case succeeded(cookieString: String, refreshToken: String?)
    case failed(String)

    public var statusText: String {
        switch self {
        case .waitingScan:
            return "请使用哔哩哔哩 App 扫描二维码"
        case .scannedWaitingConfirm:
            return "已扫码，请在手机端确认登录"
        case .expired:
            return "二维码已失效，请点击刷新"
        case .succeeded:
            return "登录成功，正在同步凭证至 Keychain…"
        case .failed(let message):
            return message
        }
    }
}

// MARK: - Feed, Favorites, Watch Later, History & Search Cards

public enum BiliFeedTab: String, CaseIterable, Identifiable, Sendable {
    case recommend = "推荐"
    case dynamics = "动态"
    case bangumi = "番剧"
    case favorites = "收藏"
    case watchLater = "稍后再看"
    case history = "历史"

    public var id: String { rawValue }

    public var requiresLogin: Bool {
        switch self {
        case .recommend, .bangumi: return false
        case .dynamics, .favorites, .watchLater, .history: return true
        }
    }
}

public struct BiliVideoCard: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let bvid: String
    public let aid: Int64
    public let cid: Int64
    public let title: String
    public let cover: String
    public let durationSeconds: Int
    public let authorName: String
    public let authorMid: Int64
    public let authorFace: String
    public let viewCount: Int64
    public let danmuCount: Int64
    public let pubDate: TimeInterval
    public let badge: String?
    public let progressSeconds: Int?
    public let isBangumi: Bool
    public let seasonId: Int64?
    public let epId: Int64?

    public init(
        id: String? = nil,
        bvid: String,
        aid: Int64 = 0,
        cid: Int64 = 0,
        title: String,
        cover: String,
        durationSeconds: Int = 0,
        authorName: String = "",
        authorMid: Int64 = 0,
        authorFace: String = "",
        viewCount: Int64 = 0,
        danmuCount: Int64 = 0,
        pubDate: TimeInterval = 0,
        badge: String? = nil,
        progressSeconds: Int? = nil,
        isBangumi: Bool = false,
        seasonId: Int64? = nil,
        epId: Int64? = nil
    ) {
        self.id = id ?? (isBangumi ? "ss-\(seasonId ?? 0)-\(epId ?? 0)" : (bvid.isEmpty ? "av-\(aid)" : bvid))
        self.bvid = bvid
        self.aid = aid
        self.cid = cid
        self.title = title
        self.cover = cover
        self.durationSeconds = durationSeconds
        self.authorName = authorName
        self.authorMid = authorMid
        self.authorFace = authorFace
        self.viewCount = viewCount
        self.danmuCount = danmuCount
        self.pubDate = pubDate
        self.badge = badge
        self.progressSeconds = progressSeconds
        self.isBangumi = isBangumi
        self.seasonId = seasonId
        self.epId = epId
    }

    public var formattedDuration: String {
        guard durationSeconds > 0 else { return "" }
        let h = durationSeconds / 3600
        let m = (durationSeconds % 3600) / 60
        let s = durationSeconds % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }

    public var formattedViews: String {
        BiliNumberFormatter.compact(viewCount)
    }
}

public struct BiliBangumiCard: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let seasonId: Int64
    public let epId: Int64?
    public let title: String
    public let cover: String
    public let badge: String?
    public let indexShow: String
    public let score: String?
    public let progressText: String?
    public let isFollowed: Bool

    public init(
        seasonId: Int64,
        epId: Int64? = nil,
        title: String,
        cover: String,
        badge: String? = nil,
        indexShow: String = "",
        score: String? = nil,
        progressText: String? = nil,
        isFollowed: Bool = false
    ) {
        self.id = "ss-\(seasonId)"
        self.seasonId = seasonId
        self.epId = epId
        self.title = title
        self.cover = cover
        self.badge = badge
        self.indexShow = indexShow
        self.score = score
        self.progressText = progressText
        self.isFollowed = isFollowed
    }
}

public struct BiliFavoriteFolder: Identifiable, Hashable, Codable, Sendable {
    public let id: Int64
    public let title: String
    public let mediaCount: Int
    public let cover: String?

    public init(id: Int64, title: String, mediaCount: Int, cover: String? = nil) {
        self.id = id
        self.title = title
        self.mediaCount = mediaCount
        self.cover = cover
    }
}

public struct BiliSearchUserItem: Identifiable, Hashable, Codable, Sendable {
    public let id: Int64
    public let mid: Int64
    public let uname: String
    public let face: String
    public let sign: String
    public let fans: Int64
    public let videos: Int

    public init(mid: Int64, uname: String, face: String, sign: String, fans: Int64, videos: Int) {
        self.id = mid
        self.mid = mid
        self.uname = uname
        self.face = face
        self.sign = sign
        self.fans = fans
        self.videos = videos
    }
}

public enum BiliSearchScope: String, CaseIterable, Identifiable, Sendable {
    case video = "video"
    case bangumi = "media_bangumi"
    case user = "bili_user"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .video: return "视频"
        case .bangumi: return "番剧"
        case .user: return "UP 主"
        }
    }
}

public enum BiliSearchOrder: String, CaseIterable, Identifiable, Sendable {
    case totalrank = "totalrank"
    case click = "click"
    case pubdate = "pubdate"
    case dm = "dm"
    case stow = "stow"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .totalrank: return "综合排序"
        case .click: return "最多播放"
        case .pubdate: return "最新发布"
        case .dm: return "最多弹幕"
        case .stow: return "最多收藏"
        }
    }
}

// MARK: - Video / Bangumi Detail, Pages (分P), Season (合集) & Interactions

public struct BiliVideoPart: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let index: Int
    public let bvid: String
    public let aid: Int64
    public let cid: Int64
    public let epId: Int64?
    public let title: String
    public let durationSeconds: Int
    public let badge: String?

    public init(
        index: Int,
        bvid: String,
        aid: Int64,
        cid: Int64,
        epId: Int64? = nil,
        title: String,
        durationSeconds: Int = 0,
        badge: String? = nil
    ) {
        self.id = "\(bvid)-\(cid)-\(epId ?? 0)-\(index)"
        self.index = index
        self.bvid = bvid
        self.aid = aid
        self.cid = cid
        self.epId = epId
        self.title = title
        self.durationSeconds = durationSeconds
        self.badge = badge
    }
}

public struct BiliVideoDetail: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let aid: Int64
    public let bvid: String
    public let cid: Int64
    public let title: String
    public let desc: String
    public let cover: String
    public let durationSeconds: Int
    public let ownerName: String
    public let ownerMid: Int64
    public let ownerFace: String
    public let viewCount: Int64
    public let danmuCount: Int64
    public let likeCount: Int64
    public let coinCount: Int64
    public let favoriteCount: Int64
    public let pubDate: TimeInterval
    public let parts: [BiliVideoPart]
    public let seasonTitle: String?
    public let seasonEpisodes: [BiliVideoPart]
    public let isBangumi: Bool
    public let seasonId: Int64?

    public init(
        aid: Int64,
        bvid: String,
        cid: Int64,
        title: String,
        desc: String,
        cover: String,
        durationSeconds: Int,
        ownerName: String,
        ownerMid: Int64,
        ownerFace: String,
        viewCount: Int64,
        danmuCount: Int64,
        likeCount: Int64,
        coinCount: Int64,
        favoriteCount: Int64,
        pubDate: TimeInterval,
        parts: [BiliVideoPart],
        seasonTitle: String? = nil,
        seasonEpisodes: [BiliVideoPart] = [],
        isBangumi: Bool = false,
        seasonId: Int64? = nil
    ) {
        self.id = isBangumi ? "ss-\(seasonId ?? 0)" : bvid
        self.aid = aid
        self.bvid = bvid
        self.cid = cid
        self.title = title
        self.desc = desc
        self.cover = cover
        self.durationSeconds = durationSeconds
        self.ownerName = ownerName
        self.ownerMid = ownerMid
        self.ownerFace = ownerFace
        self.viewCount = viewCount
        self.danmuCount = danmuCount
        self.likeCount = likeCount
        self.coinCount = coinCount
        self.favoriteCount = favoriteCount
        self.pubDate = pubDate
        self.parts = parts
        self.seasonTitle = seasonTitle
        self.seasonEpisodes = seasonEpisodes
        self.isBangumi = isBangumi
        self.seasonId = seasonId
    }

    public var hasMultiParts: Bool {
        parts.count > 1
    }

    public var hasSeasonEpisodes: Bool {
        seasonEpisodes.count > 1
    }

    public var playableCollection: [BiliVideoPart] {
        // Multi-part uploads (分P) MUST stay selectable even when the video also belongs to a ugc_season!
        if parts.count > 1 { return parts }
        if !seasonEpisodes.isEmpty { return seasonEpisodes }
        return parts
    }
}

// MARK: - Rich Dynamic / Following Feed Models (Matches Official Bilibili Following Page)

public enum BiliDynamicFeedFilter: String, CaseIterable, Identifiable, Sendable {
    case all = "all"
    case video = "video"
    case pgc = "pgc"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .all: return "全部"
        case .video: return "视频"
        case .pgc: return "追番"
        }
    }
}

public struct BiliDynamicPortalUP: Identifiable, Hashable, Sendable {
    public let mid: Int64
    public let uname: String
    public let face: String
    public let hasUpdate: Bool
    public let isLive: Bool

    public var id: Int64 { mid }

    public init(mid: Int64, uname: String, face: String, hasUpdate: Bool = false, isLive: Bool = false) {
        self.mid = mid
        self.uname = uname
        self.face = face
        self.hasUpdate = hasUpdate
        self.isLive = isLive
    }
}

public struct BiliDynamicItem: Identifiable, Hashable, Sendable {
    public let id: String
    public let type: String
    public let authorMid: Int64
    public let authorName: String
    public let authorFace: String
    public let pubTime: String
    public let pubAction: String
    public let text: String
    public let videoCard: BiliVideoCard?
    public let images: [String]
    public let origAuthorName: String?
    public let origAuthorMid: Int64?
    public let origText: String?
    public let origVideoCard: BiliVideoCard?
    public let origImages: [String]
    public let forwardCount: Int64
    public let commentCount: Int64
    public var likeCount: Int64
    public var isLiked: Bool

    public init(
        id: String,
        type: String,
        authorMid: Int64,
        authorName: String,
        authorFace: String,
        pubTime: String,
        pubAction: String = "",
        text: String = "",
        videoCard: BiliVideoCard? = nil,
        images: [String] = [],
        origAuthorName: String? = nil,
        origAuthorMid: Int64? = nil,
        origText: String? = nil,
        origVideoCard: BiliVideoCard? = nil,
        origImages: [String] = [],
        forwardCount: Int64 = 0,
        commentCount: Int64 = 0,
        likeCount: Int64 = 0,
        isLiked: Bool = false
    ) {
        self.id = id
        self.type = type
        self.authorMid = authorMid
        self.authorName = authorName
        self.authorFace = authorFace
        self.pubTime = pubTime
        self.pubAction = pubAction
        self.text = text
        self.videoCard = videoCard
        self.images = images
        self.origAuthorName = origAuthorName
        self.origAuthorMid = origAuthorMid
        self.origText = origText
        self.origVideoCard = origVideoCard
        self.origImages = origImages
        self.forwardCount = forwardCount
        self.commentCount = commentCount
        self.likeCount = likeCount
        self.isLiked = isLiked
    }
}

public struct BiliUserActionState: Hashable, Codable, Sendable {
    public var liked: Bool
    public var coinCount: Int
    public var favorited: Bool

    public init(liked: Bool = false, coinCount: Int = 0, favorited: Bool = false) {
        self.liked = liked
        self.coinCount = coinCount
        self.favorited = favorited
    }
}

// MARK: - DASH Quality, Audio & Playback Context

public struct BiliQualityOption: Identifiable, Hashable, Codable, Sendable {
    public let qn: Int
    public let description: String
    public let isHDR: Bool
    public let isDolbyVision: Bool
    public let codecLabel: String

    public var id: Int { qn }

    public init(qn: Int, description: String, isHDR: Bool = false, isDolbyVision: Bool = false, codecLabel: String = "") {
        self.qn = qn
        self.description = description
        self.isHDR = isHDR
        self.isDolbyVision = isDolbyVision
        self.codecLabel = codecLabel
    }

    public static func defaultTitle(for qn: Int) -> String {
        switch qn {
        case 127: return "8K 超高清"
        case 126: return "杜比视界"
        case 125: return "HDR 真彩"
        case 120: return "4K 超清"
        case 116: return "1080P60 高帧率"
        case 112: return "1080P+ 高码率"
        case 80: return "1080P 高清"
        case 64: return "720P 高清"
        case 32: return "480P 清晰"
        case 16: return "360P 流畅"
        default: return "\(qn)P"
        }
    }
}

public struct BiliDashStream: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let qn: Int
    public let baseUrl: String
    public let backupUrls: [String]
    public let bandwidth: Int
    public let mimeType: String
    public let codecs: String
    public let width: Int
    public let height: Int
    public let frameRate: String
    public let sar: String
    public let startWithSap: Int
    public let initRange: String
    public let indexRange: String
    public let codecid: Int

    public init(
        qn: Int,
        baseUrl: String,
        backupUrls: [String] = [],
        bandwidth: Int = 0,
        mimeType: String,
        codecs: String,
        width: Int = 0,
        height: Int = 0,
        frameRate: String = "",
        sar: String = "1:1",
        startWithSap: Int = 1,
        initRange: String = "",
        indexRange: String = "",
        codecid: Int = 7
    ) {
        self.id = "\(qn)-\(codecid)-\(bandwidth)"
        self.qn = qn
        self.baseUrl = baseUrl
        self.backupUrls = backupUrls
        self.bandwidth = bandwidth
        self.mimeType = mimeType
        self.codecs = codecs
        self.width = width
        self.height = height
        self.frameRate = frameRate
        self.sar = sar
        self.startWithSap = startWithSap
        self.initRange = initRange
        self.indexRange = indexRange
        self.codecid = codecid
    }

    public var isAudio: Bool { mimeType.lowercased().hasPrefix("audio/") }

    public var codecShortName: String {
        let lower = codecs.lowercased()
        if lower.hasPrefix("av01") { return "AV1" }
        if lower.hasPrefix("hev") || lower.hasPrefix("hvc") || lower.hasPrefix("dvh") { return "HEVC" }
        if lower.hasPrefix("avc") { return "AVC" }
        if lower.contains("ec-3") || lower.contains("ac-3") { return "Dolby" }
        if lower.contains("flac") { return "Hi-Res FLAC" }
        if lower.contains("mp4a") { return "AAC" }
        return codecs.isEmpty ? "Stream" : codecs
    }

    public var audioQualityLabel: String {
        switch qn {
        case 30251: return "Hi-Res 无损"
        case 30250: return "杜比全景声"
        case 30280: return "192K 高音质"
        case 30232: return "132K 标准"
        case 30216: return "64K 流畅"
        default: return "\(max(bandwidth / 1000, 64))K \(codecShortName)"
        }
    }

    /// Preference score for Apple VideoToolbox hardware decoding: HEVC > AVC > AV1 on iOS 16+ devices.
    public var hardwareCodecPriority: Int {
        switch codecid {
        case 12: return 3 // HEVC (VideoToolbox HW HDR/4K)
        case 7: return 2  // AVC/H.264 (universal HW)
        case 13: return 1 // AV1 (HW on A17+, SW fallback on older)
        default: return 0
        }
    }
}

public struct BiliPlayableBundle: Hashable, Sendable {
    public let aid: Int64
    public let bvid: String
    public let cid: Int64
    public let epId: Int64?
    public let durationSeconds: TimeInterval
    public let videoStreams: [BiliDashStream]
    public let audioStreams: [BiliDashStream]
    public let qualityOptions: [BiliQualityOption]
    public let activeQn: Int
    public let activeAudioId: Int
    public let activeVideoCodecId: Int
    public let durlFallbackURL: String?
    public let stagedMPDURL: URL?
    public let hlsProxyURL: URL?
    public let durlProxyURL: URL?
    public let headers: [String: String]

    public init(
        aid: Int64,
        bvid: String,
        cid: Int64,
        epId: Int64?,
        durationSeconds: TimeInterval,
        videoStreams: [BiliDashStream],
        audioStreams: [BiliDashStream],
        qualityOptions: [BiliQualityOption],
        activeQn: Int,
        activeAudioId: Int,
        activeVideoCodecId: Int = 7,
        durlFallbackURL: String?,
        stagedMPDURL: URL?,
        hlsProxyURL: URL? = nil,
        durlProxyURL: URL? = nil,
        headers: [String: String]
    ) {
        self.aid = aid
        self.bvid = bvid
        self.cid = cid
        self.epId = epId
        self.durationSeconds = durationSeconds
        self.videoStreams = videoStreams
        self.audioStreams = audioStreams
        self.qualityOptions = qualityOptions
        self.activeQn = activeQn
        self.activeAudioId = activeAudioId
        self.activeVideoCodecId = activeVideoCodecId
        self.durlFallbackURL = durlFallbackURL
        self.stagedMPDURL = stagedMPDURL
        self.hlsProxyURL = hlsProxyURL
        self.durlProxyURL = durlProxyURL
        self.headers = headers
    }

    public var activeQualityTitle: String {
        qualityOptions.first(where: { $0.qn == activeQn })?.description
            ?? BiliQualityOption.defaultTitle(for: activeQn)
    }

    public var activeAudioTitle: String {
        audioStreams.first(where: { $0.qn == activeAudioId })?.audioQualityLabel ?? "默认音质"
    }

    /// Preferred engine: AV1 (`codecid == 13`) benefits from FFmpeg fallback on older iPhones/iPads,
    /// while HEVC/AVC fMP4 HLS & MP4 play natively with hardware VideoToolbox HDR via `.auto`.
    public var recommendedEngine: PlayerEnginePreference {
        if hlsProxyURL != nil {
            return activeVideoCodecId == 13 ? .ffmpeg : .auto
        }
        if durlProxyURL != nil || durlFallbackURL != nil {
            return .auto
        }
        return .ffmpeg
    }

    public var playbackURL: URL? {
        if let hlsProxyURL { return hlsProxyURL }
        if let durlProxyURL { return durlProxyURL }
        if let durl = durlFallbackURL, let url = URL(string: durl) { return url }
        if let stagedMPDURL { return stagedMPDURL }
        if let v = videoStreams.first, let url = URL(string: v.baseUrl) { return url }
        return nil
    }
}

/// Attached to `PlaybackMediaRequest` when playing a Bilibili video/bangumi so HUD, Danmu & Cloud History integrate cleanly.
public struct BiliPlaybackContext: Hashable, Codable, Sendable {
    public let aid: Int64
    public let bvid: String
    public let cid: Int64
    public let epId: Int64?
    public let isBangumi: Bool
    public let durationSeconds: TimeInterval
    public let qualityOptions: [BiliQualityOption]
    public let activeQn: Int
    public let audioOptions: [BiliDashStream]
    public let activeAudioId: Int
    public let isDASH: Bool

    public init(
        aid: Int64,
        bvid: String,
        cid: Int64,
        epId: Int64? = nil,
        isBangumi: Bool = false,
        durationSeconds: TimeInterval = 0,
        qualityOptions: [BiliQualityOption] = [],
        activeQn: Int = 80,
        audioOptions: [BiliDashStream] = [],
        activeAudioId: Int = 30280,
        isDASH: Bool = true
    ) {
        self.aid = aid
        self.bvid = bvid
        self.cid = cid
        self.epId = epId
        self.isBangumi = isBangumi
        self.durationSeconds = durationSeconds
        self.qualityOptions = qualityOptions
        self.activeQn = activeQn
        self.audioOptions = audioOptions
        self.activeAudioId = activeAudioId
        self.isDASH = isDASH
    }

    public var activeQualityLabel: String {
        qualityOptions.first(where: { $0.qn == activeQn })?.description
            ?? BiliQualityOption.defaultTitle(for: activeQn)
    }
}

// MARK: - Formatting Helpers

public enum BiliNumberFormatter {
    public static func compact(_ value: Int64) -> String {
        if value >= 100_000_000 {
            return String(format: "%.1f亿", Double(value) / 100_000_000.0)
        }
        if value >= 10_000 {
            return String(format: "%.1f万", Double(value) / 10_000.0)
        }
        return "\(max(0, value))"
    }

    public static func stripHTMLTags(_ raw: String) -> String {
        raw.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
