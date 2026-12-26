import Foundation

// MARK: - Primary Navigation Destinations

public enum AppTab: String, CaseIterable, Identifiable, Hashable, Codable, Sendable {
    case watchNow
    case discover
    case music
    case cinema
    case live
    case bilibili
    case search
    case library

    public var id: String { rawValue }

    /// Default 4-slot quiet-luxury Cinema floating dock layout: 发现 · 在看 · Bilibili · 片源 (Music is a fully isolated app mode).
    public static let defaultDockTabs: [AppTab] = [.discover, .watchNow, .bilibili, .library]

    /// Cinema-only tabs eligible for the Cinema dock, sidebar, and startup tab picker (strictly excludes isolated `.music`).
    public static let cinemaTabs: [AppTab] = [.discover, .watchNow, .live, .bilibili, .cinema, .search, .library]

    /// Ordered Cinema startup page choices surfaced in settings.
    public static let startupTabOptions: [AppTab] = cinemaTabs

    public var title: String {
        switch self {
        case .watchNow: return "在看"
        case .discover: return "发现"
        case .music: return "声乐"
        case .cinema: return "影院"
        case .live: return "直播"
        case .bilibili: return "Bilibili"
        case .search: return "搜索"
        case .library: return "片源"
        }
    }

    public var subtitle: String {
        switch self {
        case .watchNow: return "待播清单 · 续播 · 收藏"
        case .discover: return "片库 · 榜单 · 放送表"
        case .music: return "黑胶 · 诗意歌词 · 无损"
        case .cinema: return "TVBox · CatVod · T4"
        case .live: return "IPTV · Angel Live"
        case .bilibili: return "纯净 4K · 无广告"
        case .search: return "全源并发聚合"
        case .library: return "片源 · 护照 · 外观 · 同步"
        }
    }

    public var systemImage: String {
        switch self {
        case .watchNow: return "play.circle"
        case .discover: return "sparkles.tv"
        case .music: return "music.note"
        case .cinema: return "film.stack"
        case .live: return "dot.radiowaves.left.and.right"
        case .bilibili: return "play.tv"
        case .search: return "magnifyingglass"
        case .library: return "ellipsis.circle"
        }
    }

    public var selectedSystemImage: String {
        switch self {
        case .watchNow: return "play.circle.fill"
        case .discover: return "sparkles.tv.fill"
        case .music: return "music.note"
        case .cinema: return "film.stack.fill"
        case .live: return "dot.radiowaves.left.and.right"
        case .bilibili: return "play.tv.fill"
        case .search: return "magnifyingglass"
        case .library: return "ellipsis.circle.fill"
        }
    }
}

// MARK: - Flexible JSON Value for Lossless Desktop Interop

/// Lossless, Sendable JSON value used for arbitrary desktop fields (`SiteConfig.ext`, `windowBounds`, etc.).
public enum AnyCodableValue: Codable, Hashable, Sendable {
    case string(String)
    case int(Int)
    case double(Double)
    case bool(Bool)
    case array([AnyCodableValue])
    case object([String: AnyCodableValue])
    case null

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let b = try? container.decode(Bool.self) {
            self = .bool(b)
        } else if let i = try? container.decode(Int.self) {
            self = .int(i)
        } else if let d = try? container.decode(Double.self) {
            self = .double(d)
        } else if let s = try? container.decode(String.self) {
            self = .string(s)
        } else if let arr = try? container.decode([AnyCodableValue].self) {
            self = .array(arr)
        } else if let obj = try? container.decode([String: AnyCodableValue].self) {
            self = .object(obj)
        } else {
            self = .null
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let s): try container.encode(s)
        case .int(let i): try container.encode(i)
        case .double(let d): try container.encode(d)
        case .bool(let b): try container.encode(b)
        case .array(let arr): try container.encode(arr)
        case .object(let obj): try container.encode(obj)
        case .null: try container.encodeNil()
        }
    }

    public var stringValue: String? {
        switch self {
        case .string(let s): return s
        case .int(let i): return String(i)
        case .double(let d): return String(d)
        case .bool(let b): return b ? "true" : "false"
        default: return nil
        }
    }

    /// Converts into Foundation JSON-serializable primitive (`NSNull`, `String`, `NSNumber`, `Array`, `Dictionary`).
    public func toFoundationObject() -> Any {
        switch self {
        case .string(let s): return s
        case .int(let i): return i
        case .double(let d): return d
        case .bool(let b): return b
        case .array(let arr): return arr.map { $0.toFoundationObject() }
        case .object(let obj): return obj.mapValues { $0.toFoundationObject() }
        case .null: return NSNull()
        }
    }

    public static func fromFoundationObject(_ raw: Any?) -> AnyCodableValue {
        guard let raw, !(raw is NSNull) else { return .null }
        if let s = raw as? String { return .string(s) }
        if let n = raw as? NSNumber {
            if CFGetTypeID(n) == CFBooleanGetTypeID() {
                return .bool(n.boolValue)
            }
            if n.doubleValue.rounded() == n.doubleValue, abs(n.doubleValue) < Double(Int.max) {
                return .int(n.intValue)
            }
            return .double(n.doubleValue)
        }
        if let arr = raw as? [Any] {
            return .array(arr.map { fromFoundationObject($0) })
        }
        if let dict = raw as? [String: Any] {
            return .object(dict.mapValues { fromFoundationObject($0) })
        }
        return .string(String(describing: raw))
    }
}

// MARK: - Desktop-Compatible Core Models (Aligned with src/shared/types.ts)

public enum SubscriptionType: String, Codable, Hashable, Sendable, CaseIterable {
    case catvod
    case tvbox

    public var displayName: String {
        switch self {
        case .catvod: return "远程 CatVod 服务（可选）"
        case .tvbox: return "直连订阅 / TVBox / CMS / T4"
        }
    }
}

public struct SubscriptionItem: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var url: String
    public var type: SubscriptionType
    public var enabled: Bool
    public var lastMd5: String?
    public var lastUpdatedAt: Double?
    public var lastError: String?
    public var siteCount: Int?
    public var runtimeUrl: String?
    public var configPagePath: String?

    public init(
        id: String,
        name: String,
        url: String,
        type: SubscriptionType,
        enabled: Bool = true,
        lastMd5: String? = nil,
        lastUpdatedAt: Double? = nil,
        lastError: String? = nil,
        siteCount: Int? = nil,
        runtimeUrl: String? = nil,
        configPagePath: String? = nil
    ) {
        self.id = id
        self.name = name
        self.url = url
        self.type = type
        self.enabled = enabled
        self.lastMd5 = lastMd5
        self.lastUpdatedAt = lastUpdatedAt
        self.lastError = lastError
        self.siteCount = siteCount
        self.runtimeUrl = runtimeUrl
        self.configPagePath = configPagePath
    }
}

public struct SitePreference: Codable, Hashable, Sendable {
    public var hidden: Bool
    public var order: Int

    public init(hidden: Bool = false, order: Int = 0) {
        self.hidden = hidden
        self.order = order
    }
}

public struct SiteConfig: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var subscriptionId: String
    public var subscriptionName: String
    public var subscriptionType: SubscriptionType
    public var key: String
    public var name: String
    public var api: String
    public var searchable: Bool
    public var filterable: Bool
    public var quickSearch: Bool
    public var ext: AnyCodableValue?
    public var hidden: Bool
    public var order: Int
    public var baseUrl: String?
    /// Optional TVBox numeric site type (0 = XML, 1 = JSON CMS, 3 = JS/Spider, 4 = T4 HTTP)
    public var apiType: Int?

    public init(
        id: String,
        subscriptionId: String,
        subscriptionName: String,
        subscriptionType: SubscriptionType,
        key: String,
        name: String,
        api: String,
        searchable: Bool = true,
        filterable: Bool = true,
        quickSearch: Bool = true,
        ext: AnyCodableValue? = nil,
        hidden: Bool = false,
        order: Int = 0,
        baseUrl: String? = nil,
        apiType: Int? = nil
    ) {
        self.id = id
        self.subscriptionId = subscriptionId
        self.subscriptionName = subscriptionName
        self.subscriptionType = subscriptionType
        self.key = key
        self.name = name
        self.api = api
        self.searchable = searchable
        self.filterable = filterable
        self.quickSearch = quickSearch
        self.ext = ext
        self.hidden = hidden
        self.order = order
        self.baseUrl = baseUrl
        self.apiType = apiType
    }

    public var isUtilityStub: Bool {
        let lower = key.lowercased()
        return lower.contains("baseset")
            || lower.contains("gengxin")
            || lower.contains("push")
            || lower.hasSuffix("config")
    }
}

public struct CategoryItem: Codable, Identifiable, Hashable, Sendable {
    public var id: String { typeId }
    public var typeId: String
    public var typeName: String

    public enum CodingKeys: String, CodingKey {
        case typeId = "type_id"
        case typeName = "type_name"
    }

    public init(typeId: String, typeName: String) {
        self.typeId = typeId
        self.typeName = typeName
    }
}

public struct FilterOption: Codable, Identifiable, Hashable, Sendable {
    public var id: String { "\(n)::\(v)" }
    public var n: String
    public var v: String

    public init(n: String, v: String) {
        self.n = n
        self.v = v
    }
}

public struct FilterGroup: Codable, Identifiable, Hashable, Sendable {
    public var id: String { key }
    public var key: String
    public var name: String
    public var value: [FilterOption]

    public init(key: String, name: String, value: [FilterOption]) {
        self.key = key
        self.name = name
        self.value = value
    }
}

public struct VodItem: Codable, Identifiable, Hashable, Sendable {
    public var id: String { "\(siteId)::\(vodId)" }

    public var siteId: String
    public var siteName: String
    public var vodId: String
    public var vodName: String
    public var vodPic: String
    public var vodRemarks: String?
    public var vodYear: String?
    public var vodArea: String?
    public var vodContent: String?
    public var vodActor: String?
    public var vodDirector: String?
    public var typeName: String?

    public enum CodingKeys: String, CodingKey {
        case siteId
        case siteName
        case vodId = "vod_id"
        case vodName = "vod_name"
        case vodPic = "vod_pic"
        case vodRemarks = "vod_remarks"
        case vodYear = "vod_year"
        case vodArea = "vod_area"
        case vodContent = "vod_content"
        case vodActor = "vod_actor"
        case vodDirector = "vod_director"
        case typeName = "type_name"
    }

    public init(
        siteId: String,
        siteName: String,
        vodId: String,
        vodName: String,
        vodPic: String,
        vodRemarks: String? = nil,
        vodYear: String? = nil,
        vodArea: String? = nil,
        vodContent: String? = nil,
        vodActor: String? = nil,
        vodDirector: String? = nil,
        typeName: String? = nil
    ) {
        self.siteId = siteId
        self.siteName = siteName
        self.vodId = vodId
        self.vodName = vodName
        self.vodPic = vodPic
        self.vodRemarks = vodRemarks
        self.vodYear = vodYear
        self.vodArea = vodArea
        self.vodContent = vodContent
        self.vodActor = vodActor
        self.vodDirector = vodDirector
        self.typeName = typeName
    }
}

public struct EpisodeItem: Codable, Identifiable, Hashable, Sendable {
    public var id: String { "\(index)::\(name)::\(url)" }
    public var name: String
    public var url: String
    public var index: Int

    public init(name: String, url: String, index: Int) {
        self.name = name
        self.url = url
        self.index = index
    }
}

public struct PlayRoute: Codable, Identifiable, Hashable, Sendable {
    public var id: String { "\(name)::\(episodes.count)" }
    public var name: String
    public var episodes: [EpisodeItem]

    public init(name: String, episodes: [EpisodeItem]) {
        self.name = name
        self.episodes = episodes
    }
}

public struct VodDetail: Codable, Identifiable, Hashable, Sendable {
    public var id: String { "\(siteId)::\(vodId)" }
    public var siteId: String
    public var siteName: String
    public var vodId: String
    public var vodName: String
    public var vodPic: String
    public var vodRemarks: String?
    public var vodYear: String?
    public var vodArea: String?
    public var vodContent: String?
    public var vodActor: String?
    public var vodDirector: String?
    public var typeName: String?
    public var routes: [PlayRoute]
    public var danmuUrl: String?

    public init(
        base: VodItem,
        routes: [PlayRoute],
        danmuUrl: String? = nil
    ) {
        self.siteId = base.siteId
        self.siteName = base.siteName
        self.vodId = base.vodId
        self.vodName = base.vodName
        self.vodPic = base.vodPic
        self.vodRemarks = base.vodRemarks
        self.vodYear = base.vodYear
        self.vodArea = base.vodArea
        self.vodContent = base.vodContent
        self.vodActor = base.vodActor
        self.vodDirector = base.vodDirector
        self.typeName = base.typeName
        self.routes = routes
        self.danmuUrl = danmuUrl
    }

    public var asVodItem: VodItem {
        VodItem(
            siteId: siteId,
            siteName: siteName,
            vodId: vodId,
            vodName: vodName,
            vodPic: vodPic,
            vodRemarks: vodRemarks,
            vodYear: vodYear,
            vodArea: vodArea,
            vodContent: vodContent,
            vodActor: vodActor,
            vodDirector: vodDirector,
            typeName: typeName
        )
    }

    public var cleanSynopsis: String {
        guard let raw = vodContent, !raw.isEmpty else { return "暂无剧情简介" }
        let stripped = raw
            .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return stripped.isEmpty ? "暂无剧情简介" : stripped
    }
}

public struct HomeResult: Codable, Hashable, Sendable {
    public var categories: [CategoryItem]
    public var filters: [String: [FilterGroup]]
    public var list: [VodItem]
    public var fromCache: Bool
    public var cachedAt: Double?

    public init(
        categories: [CategoryItem],
        filters: [String: [FilterGroup]] = [:],
        list: [VodItem],
        fromCache: Bool = false,
        cachedAt: Double? = nil
    ) {
        self.categories = categories
        self.filters = filters
        self.list = list
        self.fromCache = fromCache
        self.cachedAt = cachedAt
    }
}

public struct CategoryListResult: Codable, Hashable, Sendable {
    public var list: [VodItem]
    public var page: Int
    public var pagecount: Int
    public var total: Int?

    public init(list: [VodItem], page: Int, pagecount: Int, total: Int? = nil) {
        self.list = list
        self.page = page
        self.pagecount = pagecount
        self.total = total
    }
}

public struct SubtitleSourceItem: Codable, Hashable, Sendable {
    public var url: String
    public var name: String?

    public init(url: String, name: String? = nil) {
        self.url = url
        self.name = name
    }
}

public struct PlayUrlResult: Codable, Hashable, Sendable {
    public var url: String
    public var headers: [String: String]?
    public var danmu: String?
    public var subtitles: [SubtitleSourceItem]?
    public var parse: Int?
    public var jx: Int?

    public init(
        url: String,
        headers: [String: String]? = nil,
        danmu: String? = nil,
        subtitles: [SubtitleSourceItem]? = nil,
        parse: Int? = nil,
        jx: Int? = nil
    ) {
        self.url = url
        self.headers = headers
        self.danmu = danmu
        self.subtitles = subtitles
        self.parse = parse
        self.jx = jx
    }
}

// MARK: - Per-Show Playback Memory (Intro/Outro Skip & Remembered Speed)

public struct ShowPlaybackMemory: Codable, Hashable, Sendable {
    public var showId: String
    public var preferredSpeed: Double
    public var introSkipSeconds: Double
    public var outroSkipSeconds: Double
    public var updatedAt: Double

    public init(
        showId: String,
        preferredSpeed: Double = 1.0,
        introSkipSeconds: Double = 0,
        outroSkipSeconds: Double = 0,
        updatedAt: Double = Date().timeIntervalSince1970 * 1000
    ) {
        self.showId = showId
        self.preferredSpeed = preferredSpeed
        self.introSkipSeconds = introSkipSeconds
        self.outroSkipSeconds = outroSkipSeconds
        self.updatedAt = updatedAt
    }
}

// MARK: - History & Favorites (Millisecond timestamps matching desktop cinema-store.json)

public struct WatchHistoryItem: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var siteId: String
    public var siteName: String
    public var vodId: String
    public var vodName: String
    public var vodPic: String
    public var vodRemarks: String?
    public var routeName: String
    public var routeIndex: Int
    public var episodeName: String
    public var episodeIndex: Int
    public var position: Double
    public var duration: Double
    public var speed: Double
    public var updatedAt: Double

    public enum CodingKeys: String, CodingKey {
        case id
        case siteId
        case siteName
        case vodId = "vod_id"
        case vodName = "vod_name"
        case vodPic = "vod_pic"
        case vodRemarks = "vod_remarks"
        case routeName
        case routeIndex
        case episodeName
        case episodeIndex
        case position
        case duration
        case speed
        case updatedAt
    }

    public var progressFraction: Double {
        guard duration > 0 else { return 0 }
        return min(max(position / duration, 0), 1)
    }

    public var asVodItem: VodItem {
        VodItem(
            siteId: siteId,
            siteName: siteName,
            vodId: vodId,
            vodName: vodName,
            vodPic: vodPic,
            vodRemarks: vodRemarks
        )
    }

    public init(
        id: String,
        siteId: String,
        siteName: String,
        vodId: String,
        vodName: String,
        vodPic: String,
        vodRemarks: String? = nil,
        routeName: String,
        routeIndex: Int,
        episodeName: String,
        episodeIndex: Int,
        position: Double,
        duration: Double,
        speed: Double = 1.0,
        updatedAt: Double
    ) {
        self.id = id
        self.siteId = siteId
        self.siteName = siteName
        self.vodId = vodId
        self.vodName = vodName
        self.vodPic = vodPic
        self.vodRemarks = vodRemarks
        self.routeName = routeName
        self.routeIndex = routeIndex
        self.episodeName = episodeName
        self.episodeIndex = episodeIndex
        self.position = position
        self.duration = duration
        self.speed = speed
        self.updatedAt = updatedAt
    }
}

public struct FavoriteItem: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var siteId: String
    public var siteName: String
    public var vodId: String
    public var vodName: String
    public var vodPic: String
    public var vodRemarks: String?
    public var vodYear: String?
    public var addedAt: Double

    public enum CodingKeys: String, CodingKey {
        case id
        case siteId
        case siteName
        case vodId = "vod_id"
        case vodName = "vod_name"
        case vodPic = "vod_pic"
        case vodRemarks = "vod_remarks"
        case vodYear = "vod_year"
        case addedAt
    }

    public var asVodItem: VodItem {
        VodItem(
            siteId: siteId,
            siteName: siteName,
            vodId: vodId,
            vodName: vodName,
            vodPic: vodPic,
            vodRemarks: vodRemarks,
            vodYear: vodYear
        )
    }

    public init(
        id: String,
        siteId: String,
        siteName: String,
        vodId: String,
        vodName: String,
        vodPic: String,
        vodRemarks: String? = nil,
        vodYear: String? = nil,
        addedAt: Double
    ) {
        self.id = id
        self.siteId = siteId
        self.siteName = siteName
        self.vodId = vodId
        self.vodName = vodName
        self.vodPic = vodPic
        self.vodRemarks = vodRemarks
        self.vodYear = vodYear
        self.addedAt = addedAt
    }
}

// MARK: - Live TV & Angel Live Models (Preserved during Desktop Backup Round-Trip)

public struct LiveStreamLine: Codable, Hashable, Sendable {
    public var url: String
    public var label: String?
    public var headers: [String: String]?

    public init(url: String, label: String? = nil, headers: [String: String]? = nil) {
        self.url = url
        self.label = label
        self.headers = headers
    }
}

public struct LiveChannel: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var group: String
    public var logo: String?
    public var tvgId: String?
    public var tvgName: String?
    public var lines: [LiveStreamLine]

    public init(
        id: String,
        name: String,
        group: String,
        logo: String? = nil,
        tvgId: String? = nil,
        tvgName: String? = nil,
        lines: [LiveStreamLine]
    ) {
        self.id = id
        self.name = name
        self.group = group
        self.logo = logo
        self.tvgId = tvgId
        self.tvgName = tvgName
        self.lines = lines
    }
}

public enum LiveSourceOrigin: String, Codable, Hashable, Sendable {
    case manual
    case local
    case tvbox
}

public struct LiveSourceItem: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var url: String
    public var origin: LiveSourceOrigin
    public var enabled: Bool
    public var subscriptionId: String?
    public var epgUrl: String?
    public var headers: [String: String]?
    public var channelCount: Int?
    public var groupCount: Int?
    public var lastUpdatedAt: Double?
    public var lastError: String?

    public init(
        id: String,
        name: String,
        url: String,
        origin: LiveSourceOrigin = .manual,
        enabled: Bool = true,
        subscriptionId: String? = nil,
        epgUrl: String? = nil,
        headers: [String: String]? = nil,
        channelCount: Int? = nil,
        groupCount: Int? = nil,
        lastUpdatedAt: Double? = nil,
        lastError: String? = nil
    ) {
        self.id = id
        self.name = name
        self.url = url
        self.origin = origin
        self.enabled = enabled
        self.subscriptionId = subscriptionId
        self.epgUrl = epgUrl
        self.headers = headers
        self.channelCount = channelCount
        self.groupCount = groupCount
        self.lastUpdatedAt = lastUpdatedAt
        self.lastError = lastError
    }
}

public struct LiveFavoriteItem: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var sourceId: String
    public var sourceName: String
    public var channelName: String
    public var group: String
    public var logo: String?
    public var lines: [LiveStreamLine]
    public var addedAt: Double

    public init(
        id: String,
        sourceId: String,
        sourceName: String,
        channelName: String,
        group: String,
        logo: String? = nil,
        lines: [LiveStreamLine],
        addedAt: Double
    ) {
        self.id = id
        self.sourceId = sourceId
        self.sourceName = sourceName
        self.channelName = channelName
        self.group = group
        self.logo = logo
        self.lines = lines
        self.addedAt = addedAt
    }
}

public struct AngelLivePluginMeta: Codable, Identifiable, Hashable, Sendable {
    public var id: String { key }
    public var key: String
    public var sourceId: String
    public var sourceName: String
    public var pluginId: String
    public var platform: String
    public var platformName: String
    public var platformDescription: String?
    public var version: String
    public var zipURL: String
    public var zipURLs: [String]?
    public var sha256: String?
    public var themeColor: String?
    public var authRequired: Bool?
    public var authEnhancesPlayback: Bool?
    public var authReason: String?
    public var supportsSearch: Bool?
    public var searchRequiresAuth: Bool?
    public var installed: Bool?
    public var lastError: String?

    public init(
        key: String,
        sourceId: String,
        sourceName: String,
        pluginId: String,
        platform: String,
        platformName: String,
        platformDescription: String? = nil,
        version: String,
        zipURL: String,
        zipURLs: [String]? = nil,
        sha256: String? = nil,
        themeColor: String? = nil,
        authRequired: Bool? = nil,
        authEnhancesPlayback: Bool? = nil,
        authReason: String? = nil,
        supportsSearch: Bool? = nil,
        searchRequiresAuth: Bool? = nil,
        installed: Bool? = nil,
        lastError: String? = nil
    ) {
        self.key = key
        self.sourceId = sourceId
        self.sourceName = sourceName
        self.pluginId = pluginId
        self.platform = platform
        self.platformName = platformName
        self.platformDescription = platformDescription
        self.version = version
        self.zipURL = zipURL
        self.zipURLs = zipURLs
        self.sha256 = sha256
        self.themeColor = themeColor
        self.authRequired = authRequired
        self.authEnhancesPlayback = authEnhancesPlayback
        self.authReason = authReason
        self.supportsSearch = supportsSearch
        self.searchRequiresAuth = searchRequiresAuth
        self.installed = installed
        self.lastError = lastError
    }
}

public struct AngelLiveSourceItem: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var url: String
    public var enabled: Bool
    public var sourceName: String?
    public var apiVersion: Int?
    public var plugins: [AngelLivePluginMeta]?
    public var lastUpdatedAt: Double?
    public var lastError: String?

    public init(
        id: String,
        name: String,
        url: String,
        enabled: Bool = true,
        sourceName: String? = nil,
        apiVersion: Int? = nil,
        plugins: [AngelLivePluginMeta]? = nil,
        lastUpdatedAt: Double? = nil,
        lastError: String? = nil
    ) {
        self.id = id
        self.name = name
        self.url = url
        self.enabled = enabled
        self.sourceName = sourceName
        self.apiVersion = apiVersion
        self.plugins = plugins
        self.lastUpdatedAt = lastUpdatedAt
        self.lastError = lastError
    }
}

// MARK: - Angel Live Runtime Discovery & Playback Models

public struct AngelLiveSubCategory: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var parentId: String
    public var title: String
    public var icon: String
    public var biz: String?

    public init(id: String, parentId: String, title: String, icon: String = "", biz: String? = nil) {
        self.id = id
        self.parentId = parentId
        self.title = title
        self.icon = icon
        self.biz = biz
    }
}

public struct AngelLiveCategory: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var title: String
    public var icon: String
    public var biz: String?
    public var subList: [AngelLiveSubCategory]

    public init(
        id: String,
        title: String,
        icon: String = "",
        biz: String? = nil,
        subList: [AngelLiveSubCategory] = []
    ) {
        self.id = id
        self.title = title
        self.icon = icon
        self.biz = biz
        self.subList = subList
    }
}

public struct AngelLiveRoom: Codable, Identifiable, Hashable, Sendable {
    public var id: String { "\(pluginKey)::\(roomId)" }
    public var pluginKey: String
    public var platform: String
    public var platformName: String
    public var roomId: String
    public var userId: String?
    public var userName: String
    public var roomTitle: String
    public var roomCover: String
    public var userHeadImg: String
    public var liveState: String?
    public var liveWatchedCount: String?

    public init(
        pluginKey: String,
        platform: String,
        platformName: String,
        roomId: String,
        userId: String? = nil,
        userName: String,
        roomTitle: String,
        roomCover: String = "",
        userHeadImg: String = "",
        liveState: String? = nil,
        liveWatchedCount: String? = nil
    ) {
        self.pluginKey = pluginKey
        self.platform = platform
        self.platformName = platformName
        self.roomId = roomId
        self.userId = userId
        self.userName = userName
        self.roomTitle = roomTitle
        self.roomCover = roomCover
        self.userHeadImg = userHeadImg
        self.liveState = liveState
        self.liveWatchedCount = liveWatchedCount
    }
}

/// Persisted cross-platform followed live streamer (supports Bilibili, Douyu, Huya, Douyin, etc.).
public struct FollowedLiveStreamer: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var pluginKey: String
    public var platform: String
    public var platformName: String
    public var roomId: String
    public var userId: String?
    public var userName: String
    public var roomTitle: String
    public var roomCover: String
    public var userHeadImg: String
    public var followedAt: Double

    public static func makeID(platform: String, roomId: String) -> String {
        "\(platform.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())::\(roomId.trimmingCharacters(in: .whitespacesAndNewlines))"
    }

    public init(
        id: String? = nil,
        pluginKey: String,
        platform: String,
        platformName: String,
        roomId: String,
        userId: String? = nil,
        userName: String,
        roomTitle: String,
        roomCover: String = "",
        userHeadImg: String = "",
        followedAt: Double = Date().timeIntervalSince1970 * 1000
    ) {
        self.id = id ?? Self.makeID(platform: platform, roomId: roomId)
        self.pluginKey = pluginKey
        self.platform = platform
        self.platformName = platformName
        self.roomId = roomId
        self.userId = userId
        self.userName = userName
        self.roomTitle = roomTitle
        self.roomCover = roomCover
        self.userHeadImg = userHeadImg
        self.followedAt = followedAt
    }

    public init(from room: AngelLiveRoom, followedAt: Double = Date().timeIntervalSince1970 * 1000) {
        self.init(
            pluginKey: room.pluginKey,
            platform: room.platform,
            platformName: room.platformName,
            roomId: room.roomId,
            userId: room.userId,
            userName: room.userName,
            roomTitle: room.roomTitle,
            roomCover: room.roomCover,
            userHeadImg: room.userHeadImg,
            followedAt: followedAt
        )
    }

    public func asAngelLiveRoom(resolvedPluginKey: String? = nil) -> AngelLiveRoom {
        AngelLiveRoom(
            pluginKey: resolvedPluginKey ?? pluginKey,
            platform: platform,
            platformName: platformName,
            roomId: roomId,
            userId: userId,
            userName: userName,
            roomTitle: roomTitle,
            roomCover: roomCover,
            userHeadImg: userHeadImg
        )
    }
}

public struct AngelLiveQualityItem: Codable, Identifiable, Hashable, Sendable {
    public var id: String { "\(cdn)::\(title)::\(qn)::\(url)" }
    public var roomId: String
    public var title: String
    public var qn: Int
    public var url: String
    public var liveCodeType: String?
    public var userAgent: String?
    public var headers: [String: String]?
    public var cdn: String
    public var requestContext: [String: String]?
    public var refreshOnSelect: Bool

    public init(
        roomId: String,
        title: String,
        qn: Int = 0,
        url: String,
        liveCodeType: String? = nil,
        userAgent: String? = nil,
        headers: [String: String]? = nil,
        cdn: String = "主线路",
        requestContext: [String: String]? = nil,
        refreshOnSelect: Bool = false
    ) {
        self.roomId = roomId
        self.title = title
        self.qn = qn
        self.url = url
        self.liveCodeType = liveCodeType
        self.userAgent = userAgent
        self.headers = headers
        self.cdn = cdn
        self.requestContext = requestContext
        self.refreshOnSelect = refreshOnSelect
    }
}

public struct AngelLivePlaybackRoute: Codable, Identifiable, Hashable, Sendable {
    public var id: String { "\(cdn)::\(displayName)" }
    public var cdn: String
    public var displayName: String
    public var requestContext: [String: String]?
    public var qualitys: [AngelLiveQualityItem]

    public init(
        cdn: String,
        displayName: String,
        requestContext: [String: String]? = nil,
        qualitys: [AngelLiveQualityItem]
    ) {
        self.cdn = cdn
        self.displayName = displayName
        self.requestContext = requestContext
        self.qualitys = qualitys
    }
}

enum LiveStreamSelection {
    static func firstPlayable(_ routes: [AngelLivePlaybackRoute]) -> (route: Int, quality: Int, url: URL)? {
        for (r, route) in routes.enumerated() {
            for (q, quality) in route.qualitys.enumerated() {
                guard let url = URL(string: quality.url.trimmingCharacters(in: .whitespacesAndNewlines)),
                      let scheme = url.scheme?.lowercased(), ["http","https","rtmp","rtmps","rtsp"].contains(scheme),
                      url.host?.isEmpty == false else { continue }
                return (r, q, url)
            }
        }
        return nil
    }
}

public enum LiveDanmuConnectionState: String, Codable, Hashable, Sendable {
    case idle
    case connecting
    case connected
    case unsupported
    case error
}

public struct LiveDanmuStatus: Equatable, Sendable {
    public var state: LiveDanmuConnectionState
    public var label: String
    public var platformName: String?
    public var roomId: String?
    public var count: Int
    public var error: String?

    public init(
        state: LiveDanmuConnectionState = .idle,
        label: String = "未连接",
        platformName: String? = nil,
        roomId: String? = nil,
        count: Int = 0,
        error: String? = nil
    ) {
        self.state = state
        self.label = label
        self.platformName = platformName
        self.roomId = roomId
        self.count = count
        self.error = error
    }
}

public struct SearchPreferences: Codable, Hashable, Sendable {
    public var recentSearches: [String]
    public var excludedSiteIds: [String]

    public init(recentSearches: [String] = [], excludedSiteIds: [String] = []) {
        self.recentSearches = recentSearches
        self.excludedSiteIds = excludedSiteIds
    }
}

// MARK: - Danmu Configuration

public enum DanmuDisplayPosition: String, Codable, CaseIterable, Sendable {
    case top
    case middle
    case bottom
    case full

    public var displayName: String {
        switch self {
        case .top: return "顶部区域"
        case .middle: return "中部区域"
        case .bottom: return "底部区域"
        case .full: return "全屏覆盖"
        }
    }

    public var shortLabel: String {
        switch self {
        case .top: return "顶部"
        case .middle: return "中部"
        case .bottom: return "底部"
        case .full: return "全屏"
        }
    }
}

public struct DanmuServerConfig: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var url: String
    public var enabled: Bool

    public init(id: String, name: String, url: String, enabled: Bool = true) {
        self.id = id
        self.name = name
        self.url = url
        self.enabled = enabled
    }
}

public struct DanmuSettings: Codable, Hashable, Sendable {
    public var enabled: Bool
    public var fontSize: Double
    public var opacity: Double
    public var speed: Double
    public var areaLimit: Double
    public var displayPosition: DanmuDisplayPosition
    public var timeOffset: Double
    public var blockWords: [String]
    public var servers: [DanmuServerConfig]

    // Pro visual & filtering extensions (optional in legacy JSON; backward compatible)
    public var lineSpacing: Double
    public var density: Double
    public var fontWeightBold: Bool
    public var strokeWidth: Double
    public var allowScroll: Bool
    public var allowTop: Bool
    public var allowBottom: Bool
    public var allowColorful: Bool
    public var antiOverlap: Bool

    public init(
        enabled: Bool,
        fontSize: Double,
        opacity: Double,
        speed: Double,
        areaLimit: Double,
        displayPosition: DanmuDisplayPosition,
        timeOffset: Double,
        blockWords: [String],
        servers: [DanmuServerConfig],
        lineSpacing: Double = 8,
        density: Double = 0.85,
        fontWeightBold: Bool = true,
        strokeWidth: Double = 1.5,
        allowScroll: Bool = true,
        allowTop: Bool = true,
        allowBottom: Bool = true,
        allowColorful: Bool = true,
        antiOverlap: Bool = true
    ) {
        self.enabled = enabled
        self.fontSize = fontSize
        self.opacity = opacity
        self.speed = speed
        self.areaLimit = areaLimit
        self.displayPosition = displayPosition
        self.timeOffset = timeOffset
        self.blockWords = blockWords
        self.servers = servers
        self.lineSpacing = lineSpacing
        self.density = density
        self.fontWeightBold = fontWeightBold
        self.strokeWidth = strokeWidth
        self.allowScroll = allowScroll
        self.allowTop = allowTop
        self.allowBottom = allowBottom
        self.allowColorful = allowColorful
        self.antiOverlap = antiOverlap
    }

    private enum CodingKeys: String, CodingKey {
        case enabled, fontSize, opacity, speed, areaLimit, displayPosition, timeOffset, blockWords, servers
        case lineSpacing, density, fontWeightBold, strokeWidth
        case allowScroll, allowTop, allowBottom, allowColorful, antiOverlap
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? true
        self.fontSize = (try? c.decodeIfPresent(Double.self, forKey: .fontSize)) ?? 20
        self.opacity = (try? c.decodeIfPresent(Double.self, forKey: .opacity)) ?? 0.85
        self.speed = (try? c.decodeIfPresent(Double.self, forKey: .speed)) ?? 1.0
        self.areaLimit = (try? c.decodeIfPresent(Double.self, forKey: .areaLimit)) ?? 0.5
        self.displayPosition = (try? c.decodeIfPresent(DanmuDisplayPosition.self, forKey: .displayPosition)) ?? .top
        self.timeOffset = (try? c.decodeIfPresent(Double.self, forKey: .timeOffset)) ?? 0
        self.blockWords = (try? c.decodeIfPresent([String].self, forKey: .blockWords)) ?? []
        self.servers = (try? c.decodeIfPresent([DanmuServerConfig].self, forKey: .servers)) ?? DanmuSettings.default.servers
        self.lineSpacing = (try? c.decodeIfPresent(Double.self, forKey: .lineSpacing)) ?? 8
        self.density = (try? c.decodeIfPresent(Double.self, forKey: .density)) ?? 0.85
        self.fontWeightBold = (try? c.decodeIfPresent(Bool.self, forKey: .fontWeightBold)) ?? true
        self.strokeWidth = (try? c.decodeIfPresent(Double.self, forKey: .strokeWidth)) ?? 1.5
        self.allowScroll = (try? c.decodeIfPresent(Bool.self, forKey: .allowScroll)) ?? true
        self.allowTop = (try? c.decodeIfPresent(Bool.self, forKey: .allowTop)) ?? true
        self.allowBottom = (try? c.decodeIfPresent(Bool.self, forKey: .allowBottom)) ?? true
        self.allowColorful = (try? c.decodeIfPresent(Bool.self, forKey: .allowColorful)) ?? true
        self.antiOverlap = (try? c.decodeIfPresent(Bool.self, forKey: .antiOverlap)) ?? true
    }

    public static let `default` = DanmuSettings(
        enabled: true,
        fontSize: 20,
        opacity: 0.85,
        speed: 1.0,
        areaLimit: 0.5,
        displayPosition: .top,
        timeOffset: 0,
        blockWords: [],
        servers: [
            DanmuServerConfig(
                id: "dandan-official",
                name: "弹弹play 公共接口",
                url: "https://api.dandanplay.net",
                enabled: true
            )
        ],
        lineSpacing: 8,
        density: 0.85,
        fontWeightBold: true,
        strokeWidth: 1.5,
        allowScroll: true,
        allowTop: true,
        allowBottom: true,
        allowColorful: true,
        antiOverlap: true
    )
}

// MARK: - iCloud Sync & Apple Account Configuration

public struct ICloudSyncConfig: Codable, Hashable, Sendable {
    public var autoSyncOnLaunch: Bool
    public var lastSyncAt: Double?
    public var lastSyncSummary: String?
    public var driveBookmarkBase64: String?
    public var driveFileName: String?

    public init(
        autoSyncOnLaunch: Bool = false,
        lastSyncAt: Double? = nil,
        lastSyncSummary: String? = nil,
        driveBookmarkBase64: String? = nil,
        driveFileName: String? = nil
    ) {
        self.autoSyncOnLaunch = autoSyncOnLaunch
        self.lastSyncAt = lastSyncAt
        self.lastSyncSummary = lastSyncSummary
        self.driveBookmarkBase64 = driveBookmarkBase64
        self.driveFileName = driveFileName
    }

    public var hasBoundDriveFile: Bool {
        !(driveBookmarkBase64?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }
}

public struct ICloudAccountProfile: Codable, Hashable, Sendable {
    public var appleUserId: String
    public var displayName: String
    public var email: String?
    public var signedInAt: Double

    public init(
        appleUserId: String,
        displayName: String,
        email: String? = nil,
        signedInAt: Double = Date().timeIntervalSince1970 * 1000
    ) {
        self.appleUserId = appleUserId
        self.displayName = displayName
        self.email = email
        self.signedInAt = signedInAt
    }
}

// MARK: - Standalone Subscription Discovery & Health Models

public struct MultiRepoEntry: Codable, Identifiable, Hashable, Sendable {
    public var id: String { "\(name)::\(url)" }
    public var name: String
    public var url: String

    public init(name: String, url: String) {
        self.name = name
        self.url = url
    }
}

public struct SiteHealthCheckResult: Identifiable, Hashable, Sendable {
    public var id: String { siteId }
    public let siteId: String
    public let ok: Bool
    public let latencyMs: Int
    public let itemCount: Int
    public let detail: String?

    public init(siteId: String, ok: Bool, latencyMs: Int, itemCount: Int = 0, detail: String? = nil) {
        self.siteId = siteId
        self.ok = ok
        self.latencyMs = latencyMs
        self.itemCount = itemCount
        self.detail = detail
    }
}

// MARK: - Build Roadmap Metadata

public struct MilestoneStatus: Identifiable, Hashable, Sendable {
    public let id: String
    public let phase: String
    public let title: String
    public let detail: String
    public let isReady: Bool

    public static let roadmap: [MilestoneStatus] = [
        MilestoneStatus(
            id: "phase0",
            phase: "PHASE 0",
            title: "工业视觉骨架 & CI 闭环",
            detail: "曜石黑 + 暖琥珀材质系统、双端自适应导航、Keychain 底座与无签 IPA 流水线",
            isReady: true
        ),
        MilestoneStatus(
            id: "phase1",
            phase: "PHASE 1",
            title: "KSPlayer 双内核 & 120Hz 弹幕",
            detail: "AVPlayer/FFmpeg 硬件解码、全能手势、画中画 PiP、AirPlay 与 DLNA 投屏",
            isReady: true
        ),
        MilestoneStatus(
            id: "phase2",
            phase: "PHASE 2",
            title: "多格式直连点播 & 订阅引擎",
            detail: "TVBox 单仓/多仓/加密配置、MoonTV/LibreTV、苹果CMS直连、T4 与 JS 本地解析",
            isReady: true
        ),
        MilestoneStatus(
            id: "phase3",
            phase: "PHASE 3",
            title: "IPTV & Angel Live 插件生态",
            detail: "M3U/TXT 直播解析、JS 沙盒热更新插件与 WebSocket 实时直播弹幕",
            isReady: true
        ),
        MilestoneStatus(
            id: "phase4",
            phase: "PHASE 4",
            title: "纯净原生 Bilibili 模块",
            detail: "扫码登录、Keychain 凭证共享、Wbi + 4K HDR DASH 与 Protobuf 分段弹幕",
            isReady: true
        ),
        MilestoneStatus(
            id: "phase5",
            phase: "PHASE 5",
            title: "全源聚合搜索 & 细节调优",
            detail: "影视/直播/B站并发流式聚合检索、iPad 分屏微调与长时发热内存压测",
            isReady: true
        ),
        MilestoneStatus(
            id: "phase6",
            phase: "PHASE 6",
            title: "脱离电脑 · iCloud 无缝同步",
            detail: "原生 iCloud CloudKit & Apple 登录、侧载兼容 iCloud 云盘同步与站点一键测活",
            isReady: true
        )
    ]
}
