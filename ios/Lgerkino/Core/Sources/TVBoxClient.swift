import CryptoKit
import Darwin
import Foundation
import JavaScriptCore

// MARK: - Multi-Route Episode Parser ($$$ / # / $)

public enum VodRouteParser {
    /// Parses standard TVBox / MacCMS / CatVod `vod_play_from` and `vod_play_url` strings into structured routes.
    public static func parse(playFrom: String?, playUrl: String?) -> [PlayRoute] {
        guard let rawUrl = playUrl?.trimmingCharacters(in: .whitespacesAndNewlines), !rawUrl.isEmpty else {
            return []
        }

        let fromList = (playFrom ?? "默认线路").components(separatedBy: "$$$")
        let urlGroups = rawUrl.components(separatedBy: "$$$")
        var routes: [PlayRoute] = []

        for (i, rawGroup) in urlGroups.enumerated() {
            let groupStr = rawGroup.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !groupStr.isEmpty else { continue }

            let rawName = i < fromList.count ? fromList[i].trimmingCharacters(in: .whitespacesAndNewlines) : ""
            let routeName = rawName.isEmpty ? "线路 \(i + 1)" : rawName

            let entries = groupStr.components(separatedBy: "#")
            var episodes: [EpisodeItem] = []
            episodes.reserveCapacity(entries.count)

            for entry in entries {
                let trimmed = entry.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { continue }
                let epIdx = episodes.count
                if let sepRange = trimmed.range(of: "$") {
                    let namePart = String(trimmed[..<sepRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                    let urlPart = String(trimmed[sepRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !urlPart.isEmpty else { continue }
                    episodes.append(
                        EpisodeItem(
                            name: namePart.isEmpty ? "第 \(epIdx + 1) 集" : namePart,
                            url: urlPart,
                            index: epIdx
                        )
                    )
                } else {
                    episodes.append(
                        EpisodeItem(
                            name: "第 \(epIdx + 1) 集",
                            url: trimmed,
                            index: epIdx
                        )
                    )
                }
            }

            if !episodes.isEmpty {
                routes.append(PlayRoute(name: routeName, episodes: episodes))
            }
        }
        return routes
    }

    /// Safely strips UTF-8 BOM, line-start `//` comments, and `/* ... */` block comments without corrupting `https://` URLs.
    public static func stripJSONComments(_ input: String) -> String {
        var text = input
        if text.hasPrefix("\u{FEFF}") {
            text.removeFirst()
        }

        // Remove /* ... */ block comments outside double-quoted strings
        var result = ""
        result.reserveCapacity(text.count)
        let chars = Array(text)
        let n = chars.count
        var i = 0
        var inString = false
        var escaped = false
        var atLineStart = true

        while i < n {
            let c = chars[i]

            if inString {
                result.append(c)
                if escaped {
                    escaped = false
                } else if c == "\\" {
                    escaped = true
                } else if c == "\"" {
                    inString = false
                }
                if c == "\n" { atLineStart = true } else { atLineStart = false }
                i += 1
                continue
            }

            if c == "\"" {
                inString = true
                atLineStart = false
                result.append(c)
                i += 1
                continue
            }

            // Line comment `//` outside strings
            if c == "/" && i + 1 < n && chars[i + 1] == "/" {
                // Skip to end of line
                i += 2
                while i < n && chars[i] != "\n" && chars[i] != "\r" {
                    i += 1
                }
                continue
            }

            // Block comment `/* ... */` outside strings
            if c == "/" && i + 1 < n && chars[i + 1] == "*" {
                i += 2
                while i + 1 < n && !(chars[i] == "*" && chars[i + 1] == "/") {
                    i += 1
                }
                i = min(n, i + 2)
                continue
            }

            result.append(c)
            if c == "\n" || c == "\r" {
                atLineStart = true
            } else if c != " " && c != "\t" {
                atLineStart = false
            }
            _ = atLineStart
            i += 1
        }

        return result
    }
}

// MARK: - MacCMS / TVBox XML Parser (Type 0 XML Feeds)

public final class MacCMSXMLParser: NSObject, XMLParserDelegate {
    public struct ParsedFeed: Sendable {
        public var categories: [CategoryItem]
        public var videos: [ParsedVideo]
        public var page: Int
        public var pagecount: Int
        public var total: Int?
    }

    public struct ParsedVideo: Sendable {
        public var vodId: String = ""
        public var vodName: String = ""
        public var vodPic: String = ""
        public var vodRemarks: String?
        public var vodYear: String?
        public var vodArea: String?
        public var vodContent: String?
        public var vodActor: String?
        public var vodDirector: String?
        public var typeName: String?
        public var playFromParts: [String] = []
        public var playUrlParts: [String] = []
    }

    private var categories: [CategoryItem] = []
    private var videos: [ParsedVideo] = []
    private var page: Int = 1
    private var pagecount: Int = 1
    private var total: Int?

    private var currentElement: String = ""
    private var currentText: String = ""
    private var currentTypeId: String = ""
    private var currentDDFlag: String = ""
    private var activeVideo: ParsedVideo?

    public static func parse(data: Data) -> ParsedFeed? {
        let delegate = MacCMSXMLParser()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        guard parser.parse() else { return nil }
        return ParsedFeed(
            categories: delegate.categories,
            videos: delegate.videos,
            page: delegate.page,
            pagecount: max(delegate.pagecount, delegate.page),
            total: delegate.total
        )
    }

    public func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let tag = elementName.lowercased()
        currentElement = tag
        currentText = ""

        switch tag {
        case "list":
            if let p = attributeDict["page"], let pi = Int(p) { page = pi }
            if let pc = attributeDict["pagecount"], let pci = Int(pc) { pagecount = pci }
            if let rc = attributeDict["recordcount"], let rci = Int(rc) { total = rci }
        case "ty":
            currentTypeId = attributeDict["id"] ?? ""
        case "video":
            activeVideo = ParsedVideo()
        case "dd":
            currentDDFlag = attributeDict["flag"] ?? "默认线路"
        default:
            break
        }
    }

    public func parser(_ parser: XMLParser, foundCharacters string: String) {
        currentText += string
    }

    public func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        if let str = String(data: CDATABlock, encoding: .utf8) {
            currentText += str
        }
    }

    public func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let tag = elementName.lowercased()
        let trimmed = currentText.trimmingCharacters(in: .whitespacesAndNewlines)

        if tag == "ty" {
            if !currentTypeId.isEmpty && !trimmed.isEmpty {
                categories.append(CategoryItem(typeId: currentTypeId, typeName: trimmed))
            }
            currentTypeId = ""
        } else if var video = activeVideo {
            switch tag {
            case "id": video.vodId = trimmed
            case "name": video.vodName = trimmed
            case "pic": video.vodPic = trimmed
            case "note": video.vodRemarks = trimmed.isEmpty ? nil : trimmed
            case "year": video.vodYear = trimmed.isEmpty ? nil : trimmed
            case "area": video.vodArea = trimmed.isEmpty ? nil : trimmed
            case "type": video.typeName = trimmed.isEmpty ? nil : trimmed
            case "des": video.vodContent = trimmed.isEmpty ? nil : trimmed
            case "actor": video.vodActor = trimmed.isEmpty ? nil : trimmed
            case "director": video.vodDirector = trimmed.isEmpty ? nil : trimmed
            case "dd":
                if !trimmed.isEmpty {
                    video.playFromParts.append(currentDDFlag.isEmpty ? "默认线路" : currentDDFlag)
                    video.playUrlParts.append(trimmed)
                }
                currentDDFlag = ""
            case "video":
                if !video.vodId.isEmpty {
                    videos.append(video)
                }
                activeVideo = nil
                currentText = ""
                return
            default:
                break
            }
            activeVideo = video
        }
        currentText = ""
    }
}

// MARK: - Subscription Refresh Result & Client Errors

public struct SubscriptionRefreshResult: Sendable {
    public let sites: [SiteConfig]
    public let liveSources: [LiveSourceItem]
    public let warning: String?
    public let resolvedRuntimeUrl: String?
    public let multiRepoEntries: [MultiRepoEntry]
    public let skippedJarCount: Int

    public init(
        sites: [SiteConfig],
        liveSources: [LiveSourceItem],
        warning: String? = nil,
        resolvedRuntimeUrl: String? = nil,
        multiRepoEntries: [MultiRepoEntry] = [],
        skippedJarCount: Int = 0
    ) {
        self.sites = sites
        self.liveSources = liveSources
        self.warning = warning
        self.resolvedRuntimeUrl = resolvedRuntimeUrl
        self.multiRepoEntries = multiRepoEntries
        self.skippedJarCount = skippedJarCount
    }
}

public enum TVBoxClientError: Error, LocalizedError, Equatable {
    case invalidURL(String)
    case localDesktopCatVodUnreachable(String)
    case circuitOpen(siteName: String, retryAfterSeconds: Int)
    case httpError(siteName: String, statusCode: Int, detail: String)
    case decodeFailed(String)
    case playURLNotFound
    case playURLFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidURL(let raw):
            return "接口地址格式无效：\(raw)"
        case .localDesktopCatVodUnreachable(let subName):
            return "订阅「\(subName)」指向旧版电脑端本机地址（127.0.0.1），手机与平板无法访问。建议在「点播订阅与站点」中一键移除并改用移动端直连订阅。"
        case .circuitOpen(let siteName, let sec):
            return "站点「\(siteName)」连续超时已触发熔断保护（\(sec)s 后自动恢复，下拉可强制重试）"
        case .httpError(let name, let code, let detail):
            return "站点「\(name)」请求失败 (HTTP \(code)\(detail.isEmpty ? "" : " · \(detail)"))"
        case .decodeFailed(let reason):
            return "片源数据解析失败：\(reason)"
        case .playURLNotFound:
            return "未获取到可用的播放流地址，请尝试切换其他线路"
        case .playURLFailed(let reason):
            return "播放地址解析失败：\(reason)"
        }
    }
}

// MARK: - SWR Disk Cache Envelope

private struct DiskSiteHomeEntry: Codable {
    let data: HomeResult
    let cachedAt: Double
}

private struct DiskSiteCachePayload: Codable {
    var version: Int = 1
    var homes: [String: DiskSiteHomeEntry] = [:]
}

private struct SiteHealthState {
    var consecutiveFailures: Int = 0
    var lastLatencyMs: Double = 0
    var cooldownUntil: Date = .distantPast
}

// MARK: - Unified VOD Adapter (TVBox JSON/XML/Multi-Repo/Encrypted + MoonTV + T4 + JS + Optional Remote CatVod)

public actor TVBoxClient {
    public static let defaultUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1"
    public static let tvBoxConfigUserAgent = "okhttp/4.12.0"

    private let session: URLSession
    private let cacheFileURL: URL
    public let cloudDriveService: CloudDriveService
    private let cloudDriveConfigProvider: @Sendable () -> CloudDriveMountConfig

    private var memoryHomeCache: [String: (result: HomeResult, expiresAt: Date)] = [:]
    private var diskHomes: [String: DiskSiteHomeEntry] = [:]
    private var detailCache: [String: (detail: VodDetail, expiresAt: Date)] = [:]
    private var jsScriptCache: [String: String] = [:]
    private var initializedCatVodSites: Set<String> = []
    private var siteHealth: [String: SiteHealthState] = [:]

    private let memoryTTL: TimeInterval = 5 * 60
    private let detailTTL: TimeInterval = 8 * 60
    private let diskSWRTTLMs: Double = 24 * 60 * 60 * 1000
    private let circuitCooldownSeconds: TimeInterval = 35

    private static func makeDefaultSession() -> URLSession {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 10
        cfg.timeoutIntervalForResource = 24
        cfg.waitsForConnectivity = false
        cfg.httpMaximumConnectionsPerHost = 8
        return URLSession(configuration: cfg)
    }

    public init(
        session: URLSession? = nil,
        cacheDirectory: URL? = nil,
        cloudDriveService: CloudDriveService? = nil,
        cloudDriveConfigProvider: @escaping @Sendable () -> CloudDriveMountConfig = { CloudDriveMountConfig() }
    ) {
        let resolvedSession = session ?? Self.makeDefaultSession()
        self.session = resolvedSession
        self.cloudDriveService = cloudDriveService ?? CloudDriveService(session: resolvedSession)
        self.cloudDriveConfigProvider = cloudDriveConfigProvider
        let dir = cacheDirectory
            ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let cacheDir = dir.appendingPathComponent("LgerkinoCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        self.cacheFileURL = cacheDir.appendingPathComponent("site-home-cache.json")

        if let data = try? Data(contentsOf: self.cacheFileURL),
           let decoded = try? JSONDecoder().decode(DiskSiteCachePayload.self, from: data) {
            let nowMs = Date().timeIntervalSince1970 * 1000
            self.diskHomes = decoded.homes.filter { nowMs - $0.value.cachedAt < 24 * 60 * 60 * 1000 }
        }
    }

    // MARK: - 1. Subscription Config Parsing (Pure Static Helpers for Unit Tests)

    public static func parseTVBoxSubscriptionJSON(
        rawText: String,
        subscription: SubscriptionItem
    ) throws -> SubscriptionRefreshResult {
        let decodedText = TVBoxConfigDecoder.decodeRawConfig(data: Data(rawText.utf8)) ?? rawText
        let trimmed = decodedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw TVBoxClientError.decodeFailed("订阅配置内容为空")
        }

        // 1. Direct single-site MacCMS XML feed (`<?xml` / `<rss` / `<list`)
        if trimmed.hasPrefix("<?xml") || trimmed.hasPrefix("<rss") || trimmed.hasPrefix("<list"),
           let xmlData = trimmed.data(using: .utf8),
           let feed = MacCMSXMLParser.parse(data: xmlData),
           (!feed.categories.isEmpty || !feed.videos.isEmpty) {
            let directURL = subscription.url.trimmingCharacters(in: .whitespacesAndNewlines)
            let siteName = subscription.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let directSite = SiteConfig(
                id: "\(subscription.id)::direct_xml",
                subscriptionId: subscription.id,
                subscriptionName: subscription.name,
                subscriptionType: .tvbox,
                key: "direct_xml",
                name: siteName.isEmpty ? (URL(string: directURL)?.host ?? "XML 直连站") : siteName,
                api: directURL,
                searchable: true,
                filterable: true,
                quickSearch: true,
                ext: nil,
                hidden: false,
                order: 0,
                baseUrl: nil,
                apiType: 0
            )
            return SubscriptionRefreshResult(sites: [directSite], liveSources: [])
        }

        let cleaned = TVBoxConfigDecoder.sanitizeRelaxedJSON(trimmed)

        // 2. Top-level JSON array of sites (`[{ "name": "...", "api": "..." }]`)
        if cleaned.hasPrefix("["),
           let arrData = cleaned.data(using: .utf8),
           let rawArray = try? JSONSerialization.jsonObject(with: arrData) as? [[String: Any]] {
            let sites = TVBoxConfigDecoder.parseSiteArray(rawArray: rawArray, subscription: subscription)
            if !sites.isEmpty {
                return SubscriptionRefreshResult(sites: sites, liveSources: [])
            }
        }

        // 3. Plain-text batch source list (`名称,https://...` per line) when not a JSON object
        guard let data = cleaned.data(using: .utf8),
              let jsonObj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            let batchSites = TVBoxConfigDecoder.parseBatchTextLines(rawText: trimmed, subscription: subscription)
            if !batchSites.isEmpty {
                return SubscriptionRefreshResult(sites: batchSites, liveSources: [])
            }
            throw TVBoxClientError.decodeFailed("订阅配置不是有效的 JSON / XML / 批量站点格式")
        }

        // Guard against Angel Live manifests added to VOD subscriptions by mistake
        if let plugins = jsonObj["plugins"] as? [[String: Any]], !plugins.isEmpty,
           plugins.contains(where: { $0["pluginId"] is String && $0["zipURL"] is String }) {
            return SubscriptionRefreshResult(
                sites: [],
                liveSources: [],
                warning: "该链接是 Angel Live 平台直播插件源，请在「直播 → 平台直播插件源」中导入。",
                resolvedRuntimeUrl: nil
            )
        }

        let baseSubURL = URL(string: subscription.url)

        // 4. Multi-Repo (多仓): `{ "urls": [...] }` or `{ "storeHouse": [...] }`
        let multiRepos = TVBoxConfigDecoder.extractMultiRepoEntries(from: jsonObj, baseURL: baseSubURL)
        let hasSitesField = (jsonObj["sites"] as? [[String: Any]]) != nil
            || ((jsonObj["video"] as? [String: Any])?["sites"] as? [[String: Any]]) != nil
            || (jsonObj["api_site"] as? [String: Any]) != nil
        if !multiRepos.isEmpty && !hasSitesField {
            return SubscriptionRefreshResult(
                sites: [],
                liveSources: [],
                warning: "检测到多仓订阅（共 \(multiRepos.count) 条线路），请选择一条线路导入站点。",
                resolvedRuntimeUrl: nil,
                multiRepoEntries: multiRepos
            )
        }

        // 5. MoonTV / LibreTV / OmniBox `{ "api_site": { ... } }` format
        let apiSites = TVBoxConfigDecoder.parseApiSiteDictionary(jsonObj: jsonObj, subscription: subscription)
        if !apiSites.isEmpty && !hasSitesField {
            return SubscriptionRefreshResult(sites: apiSites, liveSources: [])
        }

        // 6. Direct single-site MacCMS JSON API (`{ "class": [...], "list": [...] }` without `sites`)
        if !hasSitesField,
           ((jsonObj["class"] as? [[String: Any]]) != nil || (jsonObj["list"] as? [[String: Any]]) != nil),
           (subscription.url.lowercased().hasPrefix("http://") || subscription.url.lowercased().hasPrefix("https://")) {
            let directURL = subscription.url.trimmingCharacters(in: .whitespacesAndNewlines)
            let siteName = subscription.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let directSite = SiteConfig(
                id: "\(subscription.id)::direct_cms",
                subscriptionId: subscription.id,
                subscriptionName: subscription.name,
                subscriptionType: .tvbox,
                key: "direct_cms",
                name: siteName.isEmpty ? (URL(string: directURL)?.host ?? "直连影视站") : siteName,
                api: directURL,
                searchable: true,
                filterable: true,
                quickSearch: true,
                ext: nil,
                hidden: false,
                order: 0,
                baseUrl: nil,
                apiType: 1
            )
            return SubscriptionRefreshResult(sites: [directSite], liveSources: [])
        }

        // 7. Standard TVBox `{ sites: [...] }` and CatVod `/config` `{ video: { sites: [...] } }`
        let isCatVodPayload = (jsonObj["video"] as? [String: Any])?["sites"] is [[String: Any]]
        let rawSites: [[String: Any]]
        if let videoObj = jsonObj["video"] as? [String: Any],
           let nestedSites = videoObj["sites"] as? [[String: Any]] {
            rawSites = nestedSites
        } else if let directSites = jsonObj["sites"] as? [[String: Any]] {
            rawSites = directSites
        } else {
            rawSites = []
        }

        var seenIDs = Set<String>()
        var sites = apiSites.filter { seenIDs.insert($0.id).inserted }
        var skippedJarCount = 0

        for (idx, item) in rawSites.enumerated() {
            if let enabled = item["enable"] as? Bool, !enabled { continue }
            var api = (item["api"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !api.isEmpty else { continue }

            var effectiveApiType = Self.intValue(item["type"]) ?? 1
            let apiLower = api.lowercased()
            let isAndroidJarClass = apiLower.hasPrefix("csp_")

            // Resolve relative `ext` URL string against subscription base URL
            var extVal: AnyCodableValue? = item["ext"].map { AnyCodableValue.fromFoundationObject($0) }
            if case .string(let extStr) = extVal {
                let trimmedExt = extStr.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmedExt.lowercased().hasPrefix("http://"),
                   !trimmedExt.lowercased().hasPrefix("https://"),
                   (trimmedExt.hasPrefix("./") || trimmedExt.hasPrefix("../") || trimmedExt.hasPrefix("/") || trimmedExt.lowercased().hasSuffix(".js") || trimmedExt.lowercased().hasSuffix(".json")),
                   let baseSubURL,
                   let resolvedExt = URL(string: trimmedExt, relativeTo: baseSubURL)?.absoluteURL.absoluteString {
                    extVal = .string(resolvedExt)
                }
            }

            // Resolve relative `api` paths (`./`, `../`, or relative `.js` paths like `drpy_libs/drpy2.min.js`)
            if !isAndroidJarClass,
               !apiLower.hasPrefix("http://"),
               !apiLower.hasPrefix("https://"),
               !api.hasPrefix("/"),
               let baseSubURL,
               (api.hasPrefix("./") || api.hasPrefix("../") || apiLower.contains(".js") || api.contains("/")),
               let resolved = URL(string: api, relativeTo: baseSubURL)?.absoluteURL.absoluteString {
                api = resolved
            }

            // Native iOS handling for popular `csp_*` adapters (Alist / WebDAV / AppYsV2 / Cloud-Drive Pan HTML sites)
            if isAndroidJarClass {
                if let extHTTP = TVBoxConfigDecoder.extractHTTPURL(from: extVal, baseURL: baseSubURL) {
                    if apiLower.contains("alist") {
                        api = extHTTP
                        effectiveApiType = 10
                    } else if apiLower.contains("webdav") {
                        api = extHTTP
                        effectiveApiType = 11
                    } else if apiLower.contains("appys") || apiLower.contains("appsk") || apiLower.contains("appqi") || apiLower.contains("appget") || apiLower.contains("appmr") {
                        api = extHTTP
                        effectiveApiType = 12
                    } else if !extHTTP.lowercased().hasSuffix(".json") && !extHTTP.lowercased().hasSuffix(".txt") && !extHTTP.lowercased().hasSuffix(".js") {
                        // Cloud-drive pan VOD website (`csp_Wogg`, `csp_Mogg`, `csp_Labi`, `csp_Ouge`, `csp_ZhiZhen`, `csp_ErXiao`, etc.)
                        api = extHTTP
                        effectiveApiType = 13
                    }
                }
            }

            let resolvedApiLower = api.lowercased()
            let isHTTP = resolvedApiLower.hasPrefix("http://") || resolvedApiLower.hasPrefix("https://")
            let isCatVodRelative = (subscription.type == .catvod || isCatVodPayload) && api.hasPrefix("/")

            let supported: Bool
            if isCatVodRelative {
                supported = true
            } else if isHTTP {
                supported = (effectiveApiType == 0 || effectiveApiType == 1 || effectiveApiType == 3 || effectiveApiType == 4 || effectiveApiType == 10 || effectiveApiType == 11 || effectiveApiType == 12 || effectiveApiType == 13)
            } else {
                if isAndroidJarClass {
                    skippedJarCount += 1
                }
                supported = false
            }
            guard supported else { continue }

            let key = (item["key"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "site_\(idx)"
            let name = (item["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? key

            let isUtility = key.lowercased().contains("baseset")
                || key.lowercased().contains("gengxin")
                || key.lowercased().contains("push")
                || key.lowercased().hasSuffix("config")

            let effectiveSubType: SubscriptionType = isCatVodRelative ? .catvod : .tvbox
            let effectiveBaseUrl: String?
            if effectiveSubType == .catvod {
                if let rt = subscription.runtimeUrl, !rt.isEmpty {
                    effectiveBaseUrl = rt
                } else if let baseSubURL, let scheme = baseSubURL.scheme, let host = baseSubURL.host {
                    let portPart = baseSubURL.port.map { ":\($0)" } ?? ""
                    effectiveBaseUrl = "\(scheme)://\(host)\(portPart)"
                } else {
                    effectiveBaseUrl = nil
                }
            } else {
                effectiveBaseUrl = nil
            }

            let siteID = "\(subscription.id)::\(key)"
            guard seenIDs.insert(siteID).inserted else { continue }
            sites.append(
                SiteConfig(
                    id: siteID,
                    subscriptionId: subscription.id,
                    subscriptionName: subscription.name,
                    subscriptionType: effectiveSubType,
                    key: key,
                    name: name.isEmpty ? key : name,
                    api: api,
                    searchable: Self.boolFlag(item["searchable"], default: true),
                    filterable: Self.boolFlag(item["filterable"], default: true),
                    quickSearch: Self.boolFlag(item["quickSearch"], default: true),
                    ext: extVal,
                    hidden: isUtility,
                    order: idx,
                    baseUrl: effectiveBaseUrl,
                    apiType: effectiveApiType
                )
            )
        }

        // Extract TVBox built-in `lives` entries (modern & legacy base64 ext)
        var liveSources: [LiveSourceItem] = []
        if let rawLives = jsonObj["lives"] as? [[String: Any]] {
            func resolveLiveURL(_ raw: String) -> String? {
                let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if t.lowercased().hasPrefix("http://") || t.lowercased().hasPrefix("https://") {
                    return t
                }
                if (t.hasPrefix("./") || t.hasPrefix("../")), let baseSubURL,
                   let resolved = URL(string: t, relativeTo: baseSubURL)?.absoluteURL.absoluteString {
                    return resolved
                }
                return nil
            }

            for (idx, entry) in rawLives.enumerated() {
                if let urlStr = entry["url"] as? String, let resolved = resolveLiveURL(urlStr) {
                    let name = (entry["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "\(subscription.name) 直播 \(idx + 1)"
                    liveSources.append(
                        LiveSourceItem(
                            id: "live-tvbox-\(subscription.id)-\(idx)",
                            name: "\(name) (\(subscription.name))",
                            url: resolved,
                            origin: .tvbox,
                            enabled: true,
                            subscriptionId: subscription.id,
                            epgUrl: entry["epg"] as? String
                        )
                    )
                    continue
                }

                if let channels = entry["channels"] as? [[String: Any]] {
                    for (cIdx, ch) in channels.enumerated() {
                        guard let urls = ch["urls"] as? [String] else { continue }
                        for u in urls {
                            var candidate = resolveLiveURL(u)
                            if candidate == nil, let extRange = u.range(of: "ext=") {
                                let afterExt = String(u[extRange.upperBound...])
                                let b64 = afterExt.components(separatedBy: "&").first ?? ""
                                if let decodedData = Data(base64Encoded: b64),
                                   let decodedStr = String(data: decodedData, encoding: .utf8) {
                                    candidate = resolveLiveURL(decodedStr)
                                }
                            }
                            if let candidate {
                                let name = (ch["name"] as? String) ?? (entry["name"] as? String) ?? "\(subscription.name) 直播 \(idx + 1)"
                                liveSources.append(
                                    LiveSourceItem(
                                        id: "live-tvbox-\(subscription.id)-\(idx)-\(cIdx)",
                                        name: "\(name) (\(subscription.name))",
                                        url: candidate,
                                        origin: .tvbox,
                                        enabled: true,
                                        subscriptionId: subscription.id
                                    )
                                )
                                break
                            }
                        }
                    }
                }
            }
        }

        let warningText: String?
        if sites.isEmpty {
            if skippedJarCount > 0 {
                warningText = "该源包含 \(skippedJarCount) 个仅限 Android JAR 且不含直连/网页地址的站点；建议更换含直连、网盘网页站、Alist、T4 或 JS 的订阅源，或在「我的 → 配置中心」直接挂载网盘。"
            } else {
                warningText = "该订阅中未解析到可用的点播站点。"
            }
        } else {
            warningText = nil
        }

        return SubscriptionRefreshResult(
            sites: sites,
            liveSources: liveSources,
            warning: warningText,
            resolvedRuntimeUrl: subscription.runtimeUrl,
            multiRepoEntries: multiRepos,
            skippedJarCount: skippedJarCount
        )
    }

    // MARK: - 2. Live Subscription Refresh (With Mirror & Multi-UA & .md5 Auto-Resolution)

    public func refreshSubscription(_ subscription: SubscriptionItem) async throws -> SubscriptionRefreshResult {
        if subscription.type == .catvod {
            return try await refreshRemoteCatVodSubscription(subscription)
        }

        let trimmedURL = subscription.url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmedURL) else {
            throw TVBoxClientError.invalidURL(subscription.url)
        }

        // Native on-device CatPawOpen / CatVodNode bundle execution (`.js.md5` / `index.js`) via embedded NodeMobile
        if CatPawBundleHelper.isCatPawSubscriptionURL(trimmedURL) {
            if EmbeddedCatPawRuntime.isFrameworkPresent {
                return try await EmbeddedCatPawRuntime.shared.loadSubscription(
                    subscriptionURL: url,
                    subscription: subscription,
                    forceRedownload: true
                )
            }

            // Fallback when running in a build without NodeMobile.framework: probe sibling static JSON configs only
            let withoutMd5 = trimmedURL.lowercased().hasSuffix(".md5") ? String(trimmedURL.dropLast(4)) : trimmedURL
            if let baseDir = URL(string: withoutMd5)?.deletingLastPathComponent() {
                for fileName in ["config.json", "tvbox.json"] {
                    let candURL = baseDir.appendingPathComponent(fileName)
                    if let data = try? await fetchSubscriptionPayload(url: candURL),
                       let decoded = TVBoxConfigDecoder.decodeRawConfig(data: data),
                       !TVBoxConfigDecoder.isHexMD5Digest(decoded),
                       !CatPawBundleHelper.isMinifiedJavaScriptBundle(decoded) {
                        var adjustedSub = subscription
                        adjustedSub.url = candURL.absoluteString
                        if let parsed = try? Self.parseTVBoxSubscriptionJSON(rawText: decoded, subscription: adjustedSub),
                           (!parsed.sites.isEmpty || !parsed.liveSources.isEmpty || !parsed.multiRepoEntries.isEmpty) {
                            return parsed
                        }
                    }
                }
            }
            throw TVBoxClientError.decodeFailed("当前安装包未包含内置猫源 Node 运行时，请更新至最新 v1.5.0+ SideStore 版本以直接运行 .js.md5 猫源。")
        }

        let data = try await fetchSubscriptionPayload(url: url)

        if let rawStr = String(data: data, encoding: .utf8), TVBoxConfigDecoder.isHexMD5Digest(rawStr) {
            if EmbeddedCatPawRuntime.isFrameworkPresent {
                return try await EmbeddedCatPawRuntime.shared.loadSubscription(
                    subscriptionURL: url,
                    subscription: subscription,
                    forceRedownload: true
                )
            }
            throw TVBoxClientError.decodeFailed("该链接返回 MD5 校验摘要，需要内置猫源 Node 运行时（请更新至 v1.5.0+）。")
        }

        if let rawStr = String(data: data, encoding: .utf8), CatPawBundleHelper.isMinifiedJavaScriptBundle(rawStr) {
            if EmbeddedCatPawRuntime.isFrameworkPresent {
                return try await EmbeddedCatPawRuntime.shared.loadSubscription(
                    subscriptionURL: url,
                    subscription: subscription,
                    forceRedownload: true
                )
            }
            throw TVBoxClientError.decodeFailed("检测到 CatPawOpen 编译脚本包，需要内置猫源 Node 运行时（请更新至 v1.5.0+）。")
        }

        if let decoded = TVBoxConfigDecoder.decodeRawConfig(data: data),
           let parsed = try? Self.parseTVBoxSubscriptionJSON(rawText: decoded, subscription: subscription),
           (!parsed.sites.isEmpty || !parsed.liveSources.isEmpty || !parsed.multiRepoEntries.isEmpty || parsed.warning != nil) {
            return parsed
        }

        // Fallback probe: user may have entered a direct MacCMS API URL that only responds to `?ac=list&pg=1`
        if var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            var items = comps.queryItems ?? []
            if !items.contains(where: { $0.name == "ac" }) {
                items.append(URLQueryItem(name: "ac", value: "list"))
                items.append(URLQueryItem(name: "pg", value: "1"))
                comps.queryItems = items
                if let probeURL = comps.url,
                   let probeData = try? await fetchSubscriptionPayload(url: probeURL),
                   let probeText = TVBoxConfigDecoder.decodeRawConfig(data: probeData),
                   let parsedProbe = try? Self.parseTVBoxSubscriptionJSON(rawText: probeText, subscription: subscription),
                   !parsedProbe.sites.isEmpty {
                    return parsedProbe
                }
            }
        }

        guard let rawText = TVBoxConfigDecoder.decodeRawConfig(data: data)
            ?? String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .isoLatin1) else {
            throw TVBoxClientError.decodeFailed("订阅响应编码无法识别")
        }

        return try Self.parseTVBoxSubscriptionJSON(rawText: rawText, subscription: subscription)
    }

    /// Fetches a subscription URL with automatic China-accessible GitHub mirror fallback and multi-UA retry (`okhttp/4.12.0`, `okhttp/3.15`, Safari).
    private func fetchSubscriptionPayload(url: URL) async throws -> Data {
        let candidates = TVBoxConfigDecoder.mirrorCandidateURLs(for: url)
        let userAgents = [Self.tvBoxConfigUserAgent, "okhttp/3.15", Self.defaultUserAgent]
        var lastError: Error?

        for candidate in candidates {
            for (uaIdx, ua) in userAgents.enumerated() {
                var req = URLRequest(url: candidate, timeoutInterval: uaIdx == 0 ? 12 : 10)
                req.setValue(ua, forHTTPHeaderField: "User-Agent")
                req.setValue("application/json, text/plain, text/xml, */*", forHTTPHeaderField: "Accept")
                req.cachePolicy = .reloadIgnoringLocalCacheData

                do {
                    let (data, resp) = try await session.data(for: req)
                    guard let http = resp as? HTTPURLResponse else {
                        lastError = TVBoxClientError.httpError(siteName: url.host ?? "订阅", statusCode: -1, detail: "无效响应")
                        continue
                    }
                    if (200..<300).contains(http.statusCode), !data.isEmpty {
                        // Avoid accepting an HTML error/challenge page if another UA might return JSON
                        let head = String(data: data.prefix(200), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
                        let looksLikeHTML = head.hasPrefix("<!doctype html") || head.hasPrefix("<html")
                        if looksLikeHTML && uaIdx + 1 < userAgents.count {
                            continue
                        }
                        return data
                    }
                    lastError = TVBoxClientError.httpError(siteName: url.host ?? "订阅", statusCode: http.statusCode, detail: "拉取订阅失败")
                    if http.statusCode != 403 && http.statusCode != 404 && http.statusCode != 406 {
                        break
                    }
                } catch {
                    lastError = error
                    // Network timeout/reset on this host: jump to next mirror immediately
                    break
                }
            }
        }
        throw lastError ?? TVBoxClientError.httpError(siteName: url.host ?? "订阅", statusCode: -1, detail: "拉取订阅失败")
    }

    private func refreshRemoteCatVodSubscription(_ subscription: SubscriptionItem) async throws -> SubscriptionRefreshResult {
        let candidateBase = resolveRemoteCatVodBaseURL(subscription: subscription)
        guard let baseStr = candidateBase, !baseStr.isEmpty else {
            throw TVBoxClientError.localDesktopCatVodUnreachable(subscription.name)
        }

        // Check if accidentally pointing to Windows desktop loopback 127.0.0.1
        if baseStr.contains("127.0.0.1") || baseStr.lowercased().contains("localhost") {
            throw TVBoxClientError.localDesktopCatVodUnreachable(subscription.name)
        }

        let trimmedBase = baseStr.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let configURLStr = trimmedBase.lowercased().hasSuffix("/config") ? trimmedBase : "\(trimmedBase)/config"
        guard let configURL = URL(string: configURLStr) else {
            throw TVBoxClientError.invalidURL(configURLStr)
        }

        var req = URLRequest(url: configURL, timeoutInterval: 12)
        req.setValue(Self.defaultUserAgent, forHTTPHeaderField: "User-Agent")
        req.cachePolicy = .reloadIgnoringLocalCacheData

        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
            throw TVBoxClientError.httpError(siteName: subscription.name, statusCode: code, detail: "连接远程 CatVod /config 失败")
        }

        guard let rawText = String(data: data, encoding: .utf8) else {
            throw TVBoxClientError.decodeFailed("远程 CatVod /config 响应编码无效")
        }

        var normalizedSub = subscription
        let effectiveBase = trimmedBase.lowercased().hasSuffix("/config")
            ? String(trimmedBase.dropLast("/config".count))
            : trimmedBase
        normalizedSub.runtimeUrl = effectiveBase

        let parsed = try Self.parseTVBoxSubscriptionJSON(rawText: rawText, subscription: normalizedSub)
        return SubscriptionRefreshResult(
            sites: parsed.sites,
            liveSources: parsed.liveSources,
            warning: parsed.warning,
            resolvedRuntimeUrl: effectiveBase,
            multiRepoEntries: parsed.multiRepoEntries,
            skippedJarCount: parsed.skippedJarCount
        )
    }

    private func resolveRemoteCatVodBaseURL(subscription: SubscriptionItem) -> String? {
        if let rt = subscription.runtimeUrl?.trimmingCharacters(in: .whitespacesAndNewlines), !rt.isEmpty {
            return rt
        }
        let raw = subscription.url.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = raw.lowercased()
        if lower.hasSuffix(".md5") || lower.hasSuffix(".js") {
            return nil
        }
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
            return raw
        }
        return nil
    }

    // MARK: - 3. SWR Cache Access & Circuit Breaker

    public func cachedHome(for siteId: String) -> HomeResult? {
        if let mem = memoryHomeCache[siteId], mem.expiresAt > Date() {
            var copy = mem.result
            copy.fromCache = true
            return copy
        }
        if let disk = diskHomes[siteId] {
            let nowMs = Date().timeIntervalSince1970 * 1000
            if nowMs - disk.cachedAt < diskSWRTTLMs {
                var copy = disk.data
                copy.fromCache = true
                copy.cachedAt = disk.cachedAt
                return copy
            }
        }
        return nil
    }

    public func clearAllCaches() {
        memoryHomeCache.removeAll()
        detailCache.removeAll()
        jsScriptCache.removeAll()
        diskHomes.removeAll()
        siteHealth.removeAll()
        try? FileManager.default.removeItem(at: cacheFileURL)
    }

    private func isLightweightJSSite(_ site: SiteConfig) -> Bool {
        site.subscriptionType != .catvod && site.apiType == 3 && site.api.lowercased().contains(".js")
    }

    /// Probes a single site's reachability and latency (5s timeout) for one-tap source health checks.
    public func probeSiteHealth(site: SiteConfig, timeout: TimeInterval = 5.0) async -> SiteHealthCheckResult {
        if site.apiType == 14 {
            let start = Date()
            do {
                let coords = try resolveCatPawCoordinates(site: site)
                let output = try await EmbeddedCatPawRuntime.shared.spiderCall(
                    bundleURL: coords.bundleURL,
                    route: coords.route,
                    method: "home",
                    body: [:],
                    timeout: timeout
                )
                let ms = max(1, Int(Date().timeIntervalSince(start) * 1000))
                let homeJSON = Self.parseJSONObject(output.data) ?? [:]
                let cats = Self.parseCategories(homeJSON["class"])
                let list = homeJSON["list"] as? [[String: Any]] ?? []
                let ok = output.status == 200 && (!cats.isEmpty || !list.isEmpty || CatPawBundleHelper.isConfigCenterSite(site) || site.isUtilityStub)
                return SiteHealthCheckResult(
                    siteId: site.id,
                    ok: ok,
                    latencyMs: ms,
                    itemCount: list.count,
                    detail: ok ? nil : "站点返回空数据"
                )
            } catch {
                let ms = max(1, Int(Date().timeIntervalSince(start) * 1000))
                return SiteHealthCheckResult(siteId: site.id, ok: false, latencyMs: ms, itemCount: 0, detail: error.localizedDescription)
            }
        }
        if !LocalStore.isSiteLikelyReachable(site) {
            return SiteHealthCheckResult(siteId: site.id, ok: false, latencyMs: 0, itemCount: 0, detail: "指向失效本机地址")
        }
        let start = Date()
        do {
            if site.apiType == 10 {
                let home = try await cloudDriveService.alistFetchHome(site: site)
                let ms = max(1, Int(Date().timeIntervalSince(start) * 1000))
                let ok = !home.list.isEmpty || !home.categories.isEmpty
                return SiteHealthCheckResult(siteId: site.id, ok: ok, latencyMs: ms, itemCount: home.list.count, detail: ok ? nil : "Alist 无数据")
            }
            if site.apiType == 11 {
                let home = try await cloudDriveService.webdavFetchHome(site: site)
                let ms = max(1, Int(Date().timeIntervalSince(start) * 1000))
                let ok = !home.list.isEmpty || !home.categories.isEmpty
                return SiteHealthCheckResult(siteId: site.id, ok: ok, latencyMs: ms, itemCount: home.list.count, detail: ok ? nil : "WebDAV 无数据")
            }
            if site.apiType == 12 {
                let home = try await fetchAppYsV2Home(site: site, timeout: timeout)
                let ms = max(1, Int(Date().timeIntervalSince(start) * 1000))
                let ok = !home.list.isEmpty || !home.categories.isEmpty
                return SiteHealthCheckResult(siteId: site.id, ok: ok, latencyMs: ms, itemCount: home.list.count, detail: ok ? nil : "AppYS 无数据")
            }
            if site.apiType == 13 {
                let home = try await fetchPanHTMLHome(site: site, timeout: timeout)
                let ms = max(1, Int(Date().timeIntervalSince(start) * 1000))
                let ok = !home.list.isEmpty || !home.categories.isEmpty
                return SiteHealthCheckResult(siteId: site.id, ok: ok, latencyMs: ms, itemCount: home.list.count, detail: ok ? nil : "网页解析无片源")
            }
            if site.subscriptionType == .catvod {
                let home = try await fetchCatVodHome(site: site)
                let ms = max(1, Int(Date().timeIntervalSince(start) * 1000))
                let ok = !home.list.isEmpty || !home.categories.isEmpty
                return SiteHealthCheckResult(siteId: site.id, ok: ok, latencyMs: ms, itemCount: home.list.count, detail: ok ? nil : "无片源")
            }
            if isLightweightJSSite(site) {
                let home = try await fetchLightweightJSHome(site: site)
                let ms = max(1, Int(Date().timeIntervalSince(start) * 1000))
                let ok = !home.list.isEmpty || !home.categories.isEmpty
                return SiteHealthCheckResult(siteId: site.id, ok: ok, latencyMs: ms, itemCount: home.list.count, detail: ok ? nil : "无片源")
            }
            let (data, _) = try await queryTVBoxRaw(site: site, params: ["ac": "list", "pg": "1"], timeout: timeout)
            let ms = max(1, Int(Date().timeIntervalSince(start) * 1000))
            if Self.looksLikeXML(data), let feed = MacCMSXMLParser.parse(data: data) {
                let ok = !feed.categories.isEmpty || !feed.videos.isEmpty
                return SiteHealthCheckResult(siteId: site.id, ok: ok, latencyMs: ms, itemCount: feed.videos.count, detail: ok ? nil : "XML 无数据")
            }
            if let json = Self.parseJSONObject(data) {
                let cats = Self.parseCategories(json["class"])
                let list = json["list"] as? [[String: Any]] ?? []
                let ok = !cats.isEmpty || !list.isEmpty
                return SiteHealthCheckResult(siteId: site.id, ok: ok, latencyMs: ms, itemCount: list.count, detail: ok ? nil : "无分类或片源")
            }
            return SiteHealthCheckResult(siteId: site.id, ok: false, latencyMs: ms, itemCount: 0, detail: "响应不可解析")
        } catch {
            let ms = max(1, Int(Date().timeIntervalSince(start) * 1000))
            return SiteHealthCheckResult(siteId: site.id, ok: false, latencyMs: ms, itemCount: 0, detail: error.localizedDescription)
        }
    }

    /// Concurrently checks reachability for a list of sites (in batches of 12 to keep mobile networking fast & smooth).
    public func probeSitesHealth(sites: [SiteConfig], timeout: TimeInterval = 5.0) async -> [String: SiteHealthCheckResult] {
        var results: [String: SiteHealthCheckResult] = [:]
        let batchSize = 12
        var index = 0
        while index < sites.count {
            if Task.isCancelled { break }
            let end = min(sites.count, index + batchSize)
            let batch = Array(sites[index..<end])
            index = end
            let batchResults: [SiteHealthCheckResult] = await withTaskGroup(of: SiteHealthCheckResult.self) { group in
                for site in batch {
                    group.addTask {
                        await self.probeSiteHealth(site: site, timeout: timeout)
                    }
                }
                var out: [SiteHealthCheckResult] = []
                for await res in group {
                    out.append(res)
                }
                return out
            }
            for res in batchResults {
                results[res.siteId] = res
            }
        }
        return results
    }

    private func checkCircuit(for site: SiteConfig, forceRefresh: Bool) throws {
        guard !forceRefresh else { return }
        if let health = siteHealth[site.id], health.cooldownUntil > Date() {
            let remaining = max(1, Int(health.cooldownUntil.timeIntervalSinceNow.rounded(.up)))
            throw TVBoxClientError.circuitOpen(siteName: site.name, retryAfterSeconds: remaining)
        }
    }

    private func recordSuccess(for siteId: String, latencyMs: Double) {
        siteHealth[siteId] = SiteHealthState(
            consecutiveFailures: 0,
            lastLatencyMs: latencyMs,
            cooldownUntil: .distantPast
        )
    }

    private func recordFailure(for siteId: String, error: Error? = nil) {
        // Never trip the site circuit breaker for Swift Task cancellations or client-aborted requests (-999).
        if error is CancellationError { return }
        if let urlErr = error as? URLError, urlErr.code == .cancelled { return }
        var state = siteHealth[siteId] ?? SiteHealthState()
        state.consecutiveFailures += 1
        if state.consecutiveFailures >= 3 {
            state.cooldownUntil = Date().addingTimeInterval(circuitCooldownSeconds)
        }
        siteHealth[siteId] = state
    }

    private func saveHomeCache(siteId: String, result: HomeResult) {
        var clean = result
        clean.fromCache = false
        clean.cachedAt = Date().timeIntervalSince1970 * 1000
        memoryHomeCache[siteId] = (clean, Date().addingTimeInterval(memoryTTL))

        // Persist trimmed snapshot to disk SWR cache (max 40 sites)
        var diskCopy = clean
        if diskCopy.list.count > 60 {
            diskCopy.list = Array(diskCopy.list.prefix(60))
        }
        diskHomes[siteId] = DiskSiteHomeEntry(data: diskCopy, cachedAt: clean.cachedAt ?? Date().timeIntervalSince1970 * 1000)
        if diskHomes.count > 40 {
            let sortedKeys = diskHomes.sorted { $0.value.cachedAt < $1.value.cachedAt }.map(\.key)
            for k in sortedKeys.prefix(diskHomes.count - 40) {
                diskHomes.removeValue(forKey: k)
            }
        }
        let payload = DiskSiteCachePayload(version: 1, homes: diskHomes)
        if let encoded = try? JSONEncoder().encode(payload) {
            try? encoded.write(to: cacheFileURL, options: .atomic)
        }
    }

    // MARK: - 4. Home, Category, Detail, PlayURL, Search

    public func fetchHome(site: SiteConfig, forceRefresh: Bool = false) async throws -> HomeResult {
        try checkCircuit(for: site, forceRefresh: forceRefresh)
        if !forceRefresh, let mem = memoryHomeCache[site.id], mem.expiresAt > Date() {
            return mem.result
        }

        let start = Date()
        do {
            let result: HomeResult
            if site.apiType == 14 {
                result = try await fetchCatPawHome(site: site)
            } else if site.apiType == 10 {
                result = try await cloudDriveService.alistFetchHome(site: site)
            } else if site.apiType == 11 {
                result = try await cloudDriveService.webdavFetchHome(site: site)
            } else if site.apiType == 12 {
                result = try await fetchAppYsV2Home(site: site)
            } else if site.apiType == 13 {
                result = try await fetchPanHTMLHome(site: site)
            } else if site.subscriptionType == .catvod {
                if LocalStore.isLoopbackAddress(site.baseUrl),
                   let extHTTP = TVBoxConfigDecoder.extractHTTPURL(from: site.ext) {
                    var panSite = site
                    panSite.api = extHTTP
                    panSite.apiType = 13
                    result = try await fetchPanHTMLHome(site: panSite)
                } else {
                    result = try await fetchCatVodHome(site: site)
                }
            } else if isLightweightJSSite(site) {
                result = try await fetchLightweightJSHome(site: site)
            } else {
                result = try await fetchTVBoxHome(site: site)
            }
            recordSuccess(for: site.id, latencyMs: Date().timeIntervalSince(start) * 1000)
            if !result.list.isEmpty || !result.categories.isEmpty {
                saveHomeCache(siteId: site.id, result: result)
            }
            return result
        } catch {
            recordFailure(for: site.id, error: error)
            throw error
        }
    }

    public func fetchCategory(
        site: SiteConfig,
        typeId: String,
        page: Int = 1,
        filters: [String: String] = [:]
    ) async throws -> CategoryListResult {
        try checkCircuit(for: site, forceRefresh: false)
        let start = Date()
        do {
            let result: CategoryListResult
            if site.apiType == 14 {
                result = try await fetchCatPawCategory(site: site, typeId: typeId, page: page, filters: filters)
            } else if site.apiType == 10 {
                result = try await cloudDriveService.alistFetchCategory(site: site, typeId: typeId, page: page)
            } else if site.apiType == 11 {
                result = try await cloudDriveService.webdavFetchCategory(site: site, typeId: typeId)
            } else if site.apiType == 12 {
                result = try await fetchAppYsV2Category(site: site, typeId: typeId, page: page)
            } else if site.apiType == 13 {
                result = try await fetchPanHTMLCategory(site: site, typeId: typeId, page: page)
            } else if site.subscriptionType == .catvod {
                if LocalStore.isLoopbackAddress(site.baseUrl),
                   let extHTTP = TVBoxConfigDecoder.extractHTTPURL(from: site.ext) {
                    var panSite = site
                    panSite.api = extHTTP
                    panSite.apiType = 13
                    result = try await fetchPanHTMLCategory(site: panSite, typeId: typeId, page: page)
                } else {
                    result = try await fetchCatVodCategory(site: site, typeId: typeId, page: page, filters: filters)
                }
            } else if isLightweightJSSite(site) {
                result = try await fetchLightweightJSCategory(site: site, typeId: typeId, page: page, filters: filters)
            } else {
                result = try await fetchTVBoxCategory(site: site, typeId: typeId, page: page, filters: filters)
            }
            recordSuccess(for: site.id, latencyMs: Date().timeIntervalSince(start) * 1000)
            return result
        } catch {
            recordFailure(for: site.id, error: error)
            throw error
        }
    }

    public func fetchDetail(
        site: SiteConfig,
        vodId: String,
        fallbackItem: VodItem? = nil,
        forceRefresh: Bool = false
    ) async throws -> VodDetail {
        let cacheKey = "\(site.id)::\(vodId)"
        if !forceRefresh, let cached = detailCache[cacheKey], cached.expiresAt > Date() {
            return cached.detail
        }

        var detail: VodDetail
        if site.apiType == 14 {
            detail = try await fetchCatPawDetail(site: site, vodId: vodId, fallback: fallbackItem)
        } else if site.apiType == 10 {
            detail = try await cloudDriveService.alistFetchDetail(site: site, vodId: vodId, fallback: fallbackItem)
        } else if site.apiType == 11 {
            detail = try await cloudDriveService.webdavFetchDetail(site: site, vodId: vodId, fallback: fallbackItem)
        } else if site.apiType == 12 {
            detail = try await fetchAppYsV2Detail(site: site, vodId: vodId, fallback: fallbackItem)
        } else if site.apiType == 13 {
            detail = try await fetchPanHTMLDetail(site: site, vodId: vodId, fallback: fallbackItem)
        } else if site.subscriptionType == .catvod {
            if LocalStore.isLoopbackAddress(site.baseUrl),
               let extHTTP = TVBoxConfigDecoder.extractHTTPURL(from: site.ext) {
                var panSite = site
                panSite.api = extHTTP
                panSite.apiType = 13
                detail = try await fetchPanHTMLDetail(site: panSite, vodId: vodId, fallback: fallbackItem)
            } else {
                detail = try await fetchCatVodDetail(site: site, vodId: vodId, fallback: fallbackItem)
            }
        } else if isLightweightJSSite(site) {
            detail = try await fetchLightweightJSDetail(site: site, vodId: vodId, fallback: fallbackItem)
        } else {
            detail = try await fetchTVBoxDetail(site: site, vodId: vodId, fallback: fallbackItem)
        }

        // Expand any cloud-drive share link routes (Quark / UC / Alipan / 123Pan / Tianyi) into actual playable episodes
        if site.apiType != 14 {
            detail = await expandCloudShareRoutesIfNeeded(detail)
        }

        detailCache[cacheKey] = (detail, Date().addingTimeInterval(detailTTL))
        return detail
    }

    /// Expands routes whose episodes are raw cloud drive share links into real video file episodes,
    /// falling back gracefully to the original route if any share fails so the detail page ALWAYS opens.
    private func expandCloudShareRoutesIfNeeded(_ detail: VodDetail) async -> VodDetail {
        guard !detail.routes.isEmpty else { return detail }
        let cloudConfig = cloudDriveConfigProvider()
        var updatedRoutes: [PlayRoute] = []
        var expandedCount = 0

        for route in detail.routes {
            if expandedCount < 4,
               route.episodes.count == 1,
               let onlyEp = route.episodes.first,
               let shareLink = CloudShareLink.parse(urlString: onlyEp.url) {
                expandedCount += 1
                let cred = cloudConfig.credential(for: shareLink.provider)
                if let expanded = try? await cloudDriveService.expandShareLink(shareLink, credential: cred),
                   !expanded.isEmpty {
                    updatedRoutes.append(PlayRoute(name: route.name, episodes: expanded))
                    continue
                }
            }
            updatedRoutes.append(route)
        }

        var copy = detail
        copy.routes = updatedRoutes
        return copy
    }

    public func resolvePlayURL(site: SiteConfig, flag: String, rawEpisodeURL: String) async throws -> PlayUrlResult {
        let trimmed = rawEpisodeURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw TVBoxClientError.playURLNotFound }

        // 0. Native on-device CatPawOpen spider (`apiType == 14`)
        if site.apiType == 14 {
            return try await fetchCatPawPlayURL(site: site, flag: flag, id: trimmed)
        }

        // 1. Locally mounted Alist / OpenList drive (`apiType == 10`)
        if site.apiType == 10 || trimmed.lowercased().hasPrefix("alist://") {
            return try await cloudDriveService.alistResolvePlayURL(site: site, rawEpisodeURL: trimmed)
        }

        // 2. Locally mounted WebDAV drive (`apiType == 11`)
        if site.apiType == 11 {
            return await cloudDriveService.webdavResolvePlayURL(site: site, rawEpisodeURL: trimmed)
        }

        // 3. On-device Cloud Drive token or share URL (`cloudpan://` / `pan.quark.cn` / `drive.uc.cn` / `alipan.com` / etc.)
        if CloudPanPlayToken.parse(trimmed) != nil || CloudShareLink.parse(urlString: trimmed) != nil {
            let config = cloudDriveConfigProvider()
            return try await cloudDriveService.resolvePlayURL(rawURL: trimmed, config: config)
        }

        if site.subscriptionType == .catvod && !LocalStore.isLoopbackAddress(site.baseUrl) {
            let res = try await fetchCatVodPlayURL(site: site, flag: flag, id: trimmed)
            if CloudShareLink.parse(urlString: res.url) != nil {
                return try await cloudDriveService.resolvePlayURL(rawURL: res.url, config: cloudDriveConfigProvider())
            }
            return res
        }

        if isLightweightJSSite(site) && !Self.isDirectMediaURL(trimmed) {
            if let jsResult = try? await fetchLightweightJSPlayURL(site: site, flag: flag, id: trimmed),
               !jsResult.url.isEmpty {
                if CloudShareLink.parse(urlString: jsResult.url) != nil {
                    return try await cloudDriveService.resolvePlayURL(rawURL: jsResult.url, config: cloudDriveConfigProvider())
                }
                return jsResult
            }
        }

        // T4 (`apiType == 4`), HTTP spiders (`apiType == 3`), or non-HTTP episode tokens
        // often expose `?play=<id>&flag=<flag>` on the site endpoint.
        let isHTTPURL = trimmed.lowercased().hasPrefix("http://") || trimmed.lowercased().hasPrefix("https://")
        if (site.apiType == 4 || site.apiType == 3 || !isHTTPURL) && !Self.isDirectMediaURL(trimmed) {
            do {
                let t4Result = try await fetchT4PlayURL(site: site, flag: flag, id: trimmed)
                if !t4Result.url.isEmpty {
                    if CloudShareLink.parse(urlString: t4Result.url) != nil {
                        return try await cloudDriveService.resolvePlayURL(rawURL: t4Result.url, config: cloudDriveConfigProvider())
                    }
                    return t4Result
                }
            } catch {
                if !isHTTPURL {
                    throw error
                }
            }
        }

        guard let normalized = Self.normalizePlayableURLString(trimmed, site: site),
              Self.playableURL(from: normalized, site: site) != nil else {
            throw TVBoxClientError.playURLNotFound
        }

        return PlayUrlResult(
            url: normalized,
            headers: ["User-Agent": Self.defaultUserAgent]
        )
    }

    public func search(site: SiteConfig, keyword: String, page: Int = 1) async throws -> [VodItem] {
        let kw = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !kw.isEmpty else { return [] }
        if site.apiType == 14 {
            return try await searchCatPaw(site: site, keyword: kw, page: page)
        }
        if site.apiType == 10 {
            return try await cloudDriveService.alistSearch(site: site, keyword: kw, page: page)
        }
        if site.apiType == 11 {
            return []
        }
        if site.apiType == 12 {
            return try await searchAppYsV2(site: site, keyword: kw, page: page)
        }
        if site.apiType == 13 {
            return try await searchPanHTML(site: site, keyword: kw, page: page)
        }
        if site.subscriptionType == .catvod {
            if LocalStore.isLoopbackAddress(site.baseUrl),
               let extHTTP = TVBoxConfigDecoder.extractHTTPURL(from: site.ext) {
                var panSite = site
                panSite.api = extHTTP
                panSite.apiType = 13
                return try await searchPanHTML(site: panSite, keyword: kw, page: page)
            }
            return try await searchCatVod(site: site, keyword: kw, page: page)
        }
        if isLightweightJSSite(site) {
            return try await searchLightweightJS(site: site, keyword: kw, page: page)
        }
        return try await searchTVBox(site: site, keyword: kw, page: page)
    }

    // MARK: - TVBox / MacCMS / T4 Implementation (JSON + XML Auto-Detect + Resilient Fallbacks)

    private func fetchTVBoxHome(site: SiteConfig) async throws -> HomeResult {
        // Fetch class/list + detail concurrently; tolerate either failing so homepage always opens when possible
        async let listFetch = queryTVBoxRaw(site: site, params: ["ac": "list", "pg": "1"], timeout: 10)
        async let detailFetch = queryTVBoxRaw(site: site, params: ["ac": "detail", "pg": "1"], timeout: 10)

        let listTuple: (Data, HTTPURLResponse)? = try? await listFetch
        let detailTuple: (Data, HTTPURLResponse)? = try? await detailFetch

        var primaryData = listTuple?.0
        if primaryData == nil {
            primaryData = detailTuple?.0
        }
        if primaryData == nil {
            if let vl = try? await queryTVBoxRaw(site: site, params: ["ac": "videolist", "pg": "1"], timeout: 9) {
                primaryData = vl.0
            } else {
                let bare = try await queryTVBoxRaw(site: site, params: [:], timeout: 9)
                primaryData = bare.0
            }
        }
        guard let listData = primaryData else {
            throw TVBoxClientError.decodeFailed("站点未返回首页数据")
        }

        if Self.looksLikeXML(listData) {
            if let feed = MacCMSXMLParser.parse(data: listData) {
                var items = feed.videos.map { Self.mapXMLVideo(site: site, video: $0) }
                if let dData = detailTuple?.0, Self.looksLikeXML(dData),
                   let dFeed = MacCMSXMLParser.parse(data: dData), !dFeed.videos.isEmpty {
                    items = dFeed.videos.map { Self.mapXMLVideo(site: site, video: $0) }
                }
                return HomeResult(categories: feed.categories, filters: [:], list: items)
            }
        }

        let classJSON = Self.parseJSONObject(listData) ?? [:]
        let detailJSON = detailTuple.flatMap { Self.parseJSONObject($0.0) } ?? [:]

        let categories = Self.parseCategories(classJSON["class"] ?? detailJSON["class"])
        let filters = Self.parseFilters(classJSON["filters"] ?? detailJSON["filters"])

        var rawList: [[String: Any]]
        if let dList = detailJSON["list"] as? [[String: Any]], !dList.isEmpty {
            rawList = dList
        } else if let cList = classJSON["list"] as? [[String: Any]], !cList.isEmpty {
            rawList = cList
        } else if let fallbackTuple = try? await queryTVBoxRaw(site: site, params: ["ac": "videolist", "pg": "1"], timeout: 8),
                  let fbJSON = Self.parseJSONObject(fallbackTuple.0),
                  let fbList = fbJSON["list"] as? [[String: Any]], !fbList.isEmpty {
            rawList = fbList
        } else {
            rawList = []
        }

        return HomeResult(
            categories: categories,
            filters: filters,
            list: rawList.map { Self.mapVodItem(site: site, raw: $0) }
        )
    }

    private func fetchTVBoxCategory(
        site: SiteConfig,
        typeId: String,
        page: Int,
        filters: [String: String]
    ) async throws -> CategoryListResult {
        var params: [String: String] = [
            "ac": site.apiType == 0 ? "videolist" : "detail",
            "t": typeId,
            "pg": "\(page)"
        ]
        if !filters.isEmpty,
           let extData = try? JSONSerialization.data(withJSONObject: filters) {
            params["ext"] = extData.base64EncodedString()
        }

        let (data, _) = try await queryTVBoxRaw(site: site, params: params, timeout: 10)

        if Self.looksLikeXML(data), let feed = MacCMSXMLParser.parse(data: data) {
            return CategoryListResult(
                list: feed.videos.map { Self.mapXMLVideo(site: site, video: $0) },
                page: feed.page,
                pagecount: feed.pagecount,
                total: feed.total
            )
        }

        guard let json = Self.parseJSONObject(data) else {
            throw TVBoxClientError.decodeFailed("分类列表 JSON 解析失败")
        }
        let rawList = json["list"] as? [[String: Any]] ?? []
        let parsedPage = Self.intValue(json["page"]) ?? page
        let parsedPageCount = Self.intValue(json["pagecount"]) ?? (rawList.isEmpty ? page : page + 1)
        let total = Self.intValue(json["total"])

        return CategoryListResult(
            list: rawList.map { Self.mapVodItem(site: site, raw: $0) },
            page: parsedPage,
            pagecount: parsedPageCount,
            total: total
        )
    }

    private func fetchTVBoxDetail(site: SiteConfig, vodId: String, fallback: VodItem?) async throws -> VodDetail {
        let params: [String: String] = [
            "ac": site.apiType == 0 ? "videolist" : "detail",
            "ids": vodId
        ]
        let (data, _) = try await queryTVBoxRaw(site: site, params: params, timeout: 11)

        if Self.looksLikeXML(data), let feed = MacCMSXMLParser.parse(data: data), let first = feed.videos.first {
            var base = Self.mapXMLVideo(site: site, video: first)
            base = Self.mergeFallback(base: base, fallback: fallback)
            let routes = VodRouteParser.parse(
                playFrom: first.playFromParts.joined(separator: "$$$"),
                playUrl: first.playUrlParts.joined(separator: "$$$")
            )
            return VodDetail(base: base, routes: routes)
        }

        guard let json = Self.parseJSONObject(data) else {
            throw TVBoxClientError.decodeFailed("影片详情 JSON 解析失败")
        }
        let rawList = json["list"] as? [[String: Any]] ?? []
        let raw = rawList.first ?? [:]
        var base = Self.mapVodItem(site: site, raw: raw, fallbackVodId: vodId)
        base = Self.mergeFallback(base: base, fallback: fallback)

        var routes = VodRouteParser.parse(
            playFrom: Self.stringValue(raw["vod_play_from"]),
            playUrl: Self.stringValue(raw["vod_play_url"])
        )
        var danmu = Self.stringValue(raw["danmu"]) ?? Self.stringValue(raw["danmaku"])

        // Some MacCMS/T4 endpoints require `ac=videolist` instead of `ac=detail` to include play URLs
        if routes.isEmpty && site.apiType != 0,
           let (fbData, _) = try? await queryTVBoxRaw(site: site, params: ["ac": "videolist", "ids": vodId], timeout: 9),
           let fbJSON = Self.parseJSONObject(fbData),
           let fbRaw = (fbJSON["list"] as? [[String: Any]])?.first {
            let fbRoutes = VodRouteParser.parse(
                playFrom: Self.stringValue(fbRaw["vod_play_from"]),
                playUrl: Self.stringValue(fbRaw["vod_play_url"])
            )
            if !fbRoutes.isEmpty {
                routes = fbRoutes
                base = Self.mergeFallback(base: Self.mapVodItem(site: site, raw: fbRaw, fallbackVodId: vodId), fallback: base)
                danmu = danmu ?? Self.stringValue(fbRaw["danmu"]) ?? Self.stringValue(fbRaw["danmaku"])
            }
        }

        return VodDetail(base: base, routes: routes, danmuUrl: danmu)
    }

    private func fetchT4PlayURL(site: SiteConfig, flag: String, id: String) async throws -> PlayUrlResult {
        var params: [String: String] = ["play": id, "flag": flag]
        if let extStr = site.ext?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
           !extStr.isEmpty,
           extStr.count < 2048,
           !site.api.contains("extend="),
           !site.api.contains("ext=") {
            params["extend"] = extStr
        }
        let (data, _) = try await queryTVBoxRaw(
            site: site,
            params: params,
            timeout: 25
        )
        guard let json = Self.parseJSONObject(data) else {
            throw TVBoxClientError.playURLNotFound
        }
        let parsed = Self.parsePlayURLResponse(json: json, fallbackURL: id, site: site)
        if parsed.url.isEmpty {
            if let msg = Self.extractServerErrorMessage(from: json) {
                throw TVBoxClientError.playURLFailed(msg)
            }
            throw TVBoxClientError.playURLNotFound
        }
        return parsed
    }

    private func searchTVBox(site: SiteConfig, keyword: String, page: Int) async throws -> [VodItem] {
        let (data, _) = try await queryTVBoxRaw(
            site: site,
            params: [
                "ac": site.apiType == 0 ? "videolist" : "detail",
                "wd": keyword,
                "pg": "\(page)"
            ],
            timeout: 7
        )
        if Self.looksLikeXML(data), let feed = MacCMSXMLParser.parse(data: data) {
            return feed.videos.map { Self.mapXMLVideo(site: site, video: $0) }
        }
        guard let json = Self.parseJSONObject(data) else { return [] }
        let rawList = json["list"] as? [[String: Any]] ?? []
        return rawList.map { Self.mapVodItem(site: site, raw: $0) }
    }

    private func queryTVBoxRaw(
        site: SiteConfig,
        params: [String: String],
        timeout: TimeInterval
    ) async throws -> (Data, HTTPURLResponse) {
        guard var comps = URLComponents(string: site.api) else {
            throw TVBoxClientError.invalidURL(site.api)
        }
        var items = comps.queryItems ?? []
        for (k, v) in params where !v.isEmpty {
            items.removeAll { $0.name == k }
            items.append(URLQueryItem(name: k, value: v))
        }
        comps.queryItems = items
        guard let url = comps.url else {
            throw TVBoxClientError.invalidURL(site.api)
        }

        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.setValue(Self.defaultUserAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("application/json, text/xml, */*", forHTTPHeaderField: "Accept")

        var lastError: Error = TVBoxClientError.httpError(siteName: site.name, statusCode: -1, detail: "无效响应")
        for attempt in 0..<2 {
            do {
                let (data, resp) = try await session.data(for: req)
                guard let http = resp as? HTTPURLResponse else {
                    throw TVBoxClientError.httpError(siteName: site.name, statusCode: -1, detail: "无效响应")
                }
                if (200..<300).contains(http.statusCode) {
                    return (data, http)
                }
                lastError = TVBoxClientError.httpError(siteName: site.name, statusCode: http.statusCode, detail: "")
                if attempt == 0 && (http.statusCode == 502 || http.statusCode == 503 || http.statusCode == 504) {
                    try? await Task.sleep(nanoseconds: 300_000_000)
                    continue
                }
                throw lastError
            } catch {
                lastError = error
                if Task.isCancelled { throw error }
                if attempt == 0, let urlErr = error as? URLError,
                   [.networkConnectionLost, .timedOut, .cannotConnectToHost, .dnsLookupFailed].contains(urlErr.code) {
                    try? await Task.sleep(nanoseconds: 300_000_000)
                    continue
                }
                throw error
            }
        }
        throw lastError
    }

    // MARK: - Remote CatVodNode HTTP Adapter (Mirrors desktop `catvod-runner.ts`)

    private func buildCatVodEndpoint(site: SiteConfig, action: String) throws -> URL {
        let base = (site.baseUrl ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if base.contains("127.0.0.1") || base.lowercased().contains("localhost") {
            throw TVBoxClientError.localDesktopCatVodUnreachable(site.subscriptionName)
        }
        let cleanApi = site.api.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let fullStr: String
        if site.api.lowercased().hasPrefix("http://") || site.api.lowercased().hasPrefix("https://") {
            fullStr = "\(site.api.trimmingCharacters(in: CharacterSet(charactersIn: "/")))/\(action)"
        } else {
            guard !base.isEmpty else {
                throw TVBoxClientError.localDesktopCatVodUnreachable(site.subscriptionName)
            }
            fullStr = "\(base)/\(cleanApi)/\(action)"
        }
        guard let url = URL(string: fullStr) else {
            throw TVBoxClientError.invalidURL(fullStr)
        }
        return url
    }

    private func ensureCatVodInitialized(site: SiteConfig, force: Bool = false) async {
        let initKey = "\(site.subscriptionId)::\(site.api)"
        if !force && initializedCatVodSites.contains(initKey) { return }

        guard let url = try? buildCatVodEndpoint(site: site, action: "init") else { return }
        var body: [String: Any] = [:]
        if let ext = site.ext, ext != .null {
            let foundationExt = ext.toFoundationObject()
            body["extend"] = foundationExt
            body["ext"] = foundationExt
        }

        var req = URLRequest(url: url, timeoutInterval: 7)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)

        if let (_, resp) = try? await session.data(for: req),
           let http = resp as? HTTPURLResponse,
           ((200..<300).contains(http.statusCode) || http.statusCode == 404 || http.statusCode == 405) {
            initializedCatVodSites.insert(initKey)
        }
    }

    private func postCatVodSpider(
        site: SiteConfig,
        action: String,
        body: [String: Any] = [:],
        timeout: TimeInterval = 11,
        allowRetry: Bool = true
    ) async throws -> [String: Any] {
        if action != "init" {
            await ensureCatVodInitialized(site: site, force: false)
        }
        let url = try buildCatVodEndpoint(site: site, action: action)

        func perform() async throws -> (Data, HTTPURLResponse) {
            var req = URLRequest(url: url, timeoutInterval: timeout)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue(Self.defaultUserAgent, forHTTPHeaderField: "User-Agent")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse else {
                throw TVBoxClientError.httpError(siteName: site.name, statusCode: -1, detail: "无响应")
            }
            return (data, http)
        }

        var (data, http) = try await perform()
        let retryable = http.statusCode == 403 || http.statusCode == 429 || (500...504).contains(http.statusCode)
        if !(200..<300).contains(http.statusCode), allowRetry, action != "init", retryable {
            await ensureCatVodInitialized(site: site, force: true)
            (data, http) = try await perform()
        }

        guard (200..<300).contains(http.statusCode) else {
            let snippet = String(data: data, encoding: .utf8)?.prefix(120) ?? ""
            throw TVBoxClientError.httpError(siteName: site.name, statusCode: http.statusCode, detail: String(snippet))
        }

        return Self.parseJSONObject(data) ?? [:]
    }

    private func fetchCatVodHome(site: SiteConfig) async throws -> HomeResult {
        let homeJSON = try await postCatVodSpider(site: site, action: "home", body: [:], timeout: 11)
        var rawList = homeJSON["list"] as? [[String: Any]] ?? []
        if rawList.isEmpty {
            if let rec = try? await postCatVodSpider(site: site, action: "homeVod", body: [:], timeout: 6, allowRetry: false),
               let recList = rec["list"] as? [[String: Any]], !recList.isEmpty {
                rawList = recList
            }
        }
        return HomeResult(
            categories: Self.parseCategories(homeJSON["class"]),
            filters: Self.parseFilters(homeJSON["filters"]),
            list: rawList.map { Self.mapVodItem(site: site, raw: $0) }
        )
    }

    private func fetchCatVodCategory(
        site: SiteConfig,
        typeId: String,
        page: Int,
        filters: [String: String]
    ) async throws -> CategoryListResult {
        let json = try await postCatVodSpider(
            site: site,
            action: "category",
            body: [
                "id": typeId,
                "page": "\(page)",
                "filter": !filters.isEmpty,
                "filters": filters
            ],
            timeout: 11
        )
        let rawList = json["list"] as? [[String: Any]] ?? []
        return CategoryListResult(
            list: rawList.map { Self.mapVodItem(site: site, raw: $0) },
            page: Self.intValue(json["page"]) ?? page,
            pagecount: Self.intValue(json["pagecount"]) ?? (rawList.isEmpty ? page : page + 1),
            total: Self.intValue(json["total"])
        )
    }

    private func fetchCatVodDetail(site: SiteConfig, vodId: String, fallback: VodItem?) async throws -> VodDetail {
        let json = try await postCatVodSpider(site: site, action: "detail", body: ["id": vodId], timeout: 12)
        let rawList = json["list"] as? [[String: Any]] ?? []
        let raw = rawList.first ?? [:]
        var base = Self.mapVodItem(site: site, raw: raw, fallbackVodId: vodId)
        base = Self.mergeFallback(base: base, fallback: fallback)
        let routes = VodRouteParser.parse(
            playFrom: Self.stringValue(raw["vod_play_from"]),
            playUrl: Self.stringValue(raw["vod_play_url"])
        )
        let danmu = Self.stringValue(raw["danmu"]) ?? Self.stringValue(raw["danmaku"])
        return VodDetail(base: base, routes: routes, danmuUrl: danmu)
    }

    private func fetchCatVodPlayURL(site: SiteConfig, flag: String, id: String) async throws -> PlayUrlResult {
        var json = try await postCatVodSpider(
            site: site,
            action: "play",
            body: ["flag": flag, "id": id, "flags": [flag]],
            timeout: 25
        )
        var parsed = Self.parsePlayURLResponse(json: json, fallbackURL: id, site: site)

        if parsed.url.isEmpty {
            await ensureCatVodInitialized(site: site, force: true)
            json = try await postCatVodSpider(
                site: site,
                action: "play",
                body: ["flag": flag, "id": id, "flags": [flag]],
                timeout: 25,
                allowRetry: false
            )
            parsed = Self.parsePlayURLResponse(json: json, fallbackURL: id, site: site)
        }

        if parsed.url.isEmpty {
            if let msg = Self.extractServerErrorMessage(from: json) {
                throw TVBoxClientError.playURLFailed(msg)
            }
            throw TVBoxClientError.playURLNotFound
        }
        return parsed
    }

    private func searchCatVod(site: SiteConfig, keyword: String, page: Int) async throws -> [VodItem] {
        let json = try await postCatVodSpider(
            site: site,
            action: "search",
            body: ["wd": keyword, "quick": true, "pg": "\(page)"],
            timeout: 7,
            allowRetry: false
        )
        let rawList = json["list"] as? [[String: Any]] ?? []
        return rawList.map { Self.mapVodItem(site: site, raw: $0) }
    }

    // MARK: - On-Device CatPawOpen NodeMobile Spider (`apiType == 14`)

    private func resolveCatPawCoordinates(site: SiteConfig) throws -> (bundleURL: URL, route: String) {
        var bundleStr = site.baseUrl ?? ""
        var routeStr = site.api
        if case .object(let dict) = site.ext {
            if let b = dict["catpaw_bundle"]?.stringValue, !b.isEmpty {
                bundleStr = b
            }
            if let r = dict["catpaw_route"]?.stringValue, !r.isEmpty {
                routeStr = r
            }
        }
        guard let bundleURL = URL(string: bundleStr), !routeStr.isEmpty else {
            throw TVBoxClientError.invalidURL(site.baseUrl ?? site.api)
        }
        return (bundleURL, routeStr)
    }

    private func fetchCatPawHome(site: SiteConfig) async throws -> HomeResult {
        let coords = try resolveCatPawCoordinates(site: site)
        let output = try await EmbeddedCatPawRuntime.shared.spiderCall(
            bundleURL: coords.bundleURL,
            route: coords.route,
            method: "home",
            body: [:]
        )
        let homeJSON = Self.parseJSONObject(output.data) ?? [:]
        var rawList = homeJSON["list"] as? [[String: Any]] ?? []
        if rawList.isEmpty {
            if let recOut = try? await EmbeddedCatPawRuntime.shared.spiderCall(
                bundleURL: coords.bundleURL,
                route: coords.route,
                method: "homeVod",
                body: [:]
            ),
               let recJSON = Self.parseJSONObject(recOut.data),
               let recList = recJSON["list"] as? [[String: Any]],
               !recList.isEmpty {
                rawList = recList
            }
        }
        return HomeResult(
            categories: Self.parseCategories(homeJSON["class"]),
            filters: Self.parseFilters(homeJSON["filters"]),
            list: rawList.map { Self.mapVodItem(site: site, raw: $0) }
        )
    }

    private func fetchCatPawCategory(
        site: SiteConfig,
        typeId: String,
        page: Int,
        filters: [String: String]
    ) async throws -> CategoryListResult {
        let coords = try resolveCatPawCoordinates(site: site)
        let output = try await EmbeddedCatPawRuntime.shared.spiderCall(
            bundleURL: coords.bundleURL,
            route: coords.route,
            method: "category",
            body: [
                "id": typeId,
                "page": "\(page)",
                "filter": !filters.isEmpty,
                "filters": filters
            ]
        )
        let json = Self.parseJSONObject(output.data) ?? [:]
        let rawList = json["list"] as? [[String: Any]] ?? []
        return CategoryListResult(
            list: rawList.map { Self.mapVodItem(site: site, raw: $0) },
            page: Self.intValue(json["page"]) ?? page,
            pagecount: Self.intValue(json["pagecount"]) ?? (rawList.isEmpty ? page : page + 1),
            total: Self.intValue(json["total"])
        )
    }

    private func fetchCatPawDetail(site: SiteConfig, vodId: String, fallback: VodItem?) async throws -> VodDetail {
        let coords = try resolveCatPawCoordinates(site: site)
        let output = try await EmbeddedCatPawRuntime.shared.spiderCall(
            bundleURL: coords.bundleURL,
            route: coords.route,
            method: "detail",
            body: ["id": vodId]
        )
        let json = Self.parseJSONObject(output.data) ?? [:]
        let rawList = json["list"] as? [[String: Any]] ?? []
        let raw = rawList.first ?? [:]
        var base = Self.mapVodItem(site: site, raw: raw, fallbackVodId: vodId)
        base = Self.mergeFallback(base: base, fallback: fallback)

        // Attach captured local `/website` config URL if the bundle emitted openInternalWebview/openWeb
        if let webURL = output.openedWebURL {
            let existing = base.vodContent ?? ""
            if !existing.contains(webURL.absoluteString) {
                base.vodContent = existing.isEmpty ? webURL.absoluteString : "\(existing)\n\(webURL.absoluteString)"
            }
        }

        let routes = VodRouteParser.parse(
            playFrom: Self.stringValue(raw["vod_play_from"]),
            playUrl: Self.stringValue(raw["vod_play_url"])
        )
        let danmu = Self.stringValue(raw["danmu"]) ?? Self.stringValue(raw["danmaku"])
        return VodDetail(base: base, routes: routes, danmuUrl: danmu)
    }

    private func fetchCatPawPlayURL(site: SiteConfig, flag: String, id: String) async throws -> PlayUrlResult {
        let coords = try resolveCatPawCoordinates(site: site)
        let output = try await EmbeddedCatPawRuntime.shared.spiderCall(
            bundleURL: coords.bundleURL,
            route: coords.route,
            method: "play",
            body: ["flag": flag, "id": id, "flags": [flag]],
            timeout: 25
        )
        let json = Self.parseJSONObject(output.data) ?? [:]
        var parsed = Self.parsePlayURLResponse(json: json, fallbackURL: id, site: site)
        let resolvedDanmu = (parsed.danmu?.isEmpty == false) ? parsed.danmu : output.danmuURL

        // If the spider returned a relative `/proxy/...` or `proxy://...` path, resolve it against the active local NodeMobile worker port
        if parsed.url.isEmpty {
            let rawCandidate = Self.extractPlayURL(from: (json["url"] ?? (json["data"] as? [String: Any])?["url"]))
            let resolvedPath: String?
            if rawCandidate.hasPrefix("/") {
                resolvedPath = rawCandidate
            } else if rawCandidate.lowercased().hasPrefix("proxy://") {
                let remainder = String(rawCandidate.dropFirst("proxy://".count))
                if remainder.hasPrefix("/") {
                    resolvedPath = remainder
                } else if remainder.hasPrefix("?") {
                    resolvedPath = "/proxy\(remainder)"
                } else {
                    resolvedPath = "/proxy?\(remainder)"
                }
            } else {
                resolvedPath = nil
            }
            if let resolvedPath,
               let fullLocal = await EmbeddedCatPawRuntime.shared.resolveRelativeProxyURL(resolvedPath, bundleURL: coords.bundleURL) {
                parsed = PlayUrlResult(
                    url: Self.percentEncodeUnsafeURLCharacters(fullLocal),
                    headers: parsed.headers,
                    danmu: resolvedDanmu,
                    subtitles: parsed.subtitles,
                    parse: parsed.parse,
                    jx: parsed.jx
                )
            }
        }

        // If the CatPawOpen spider returned a cloud share link, resolve via on-device CloudDriveService
        if CloudShareLink.parse(urlString: parsed.url) != nil {
            return try await cloudDriveService.resolvePlayURL(rawURL: parsed.url, config: cloudDriveConfigProvider())
        }

        // Prefer direct cloud CDN URL embedded in `/proxy/...?pst=...` to avoid buffering 4K streams through mobile Node heap
        if let direct = CatPawBundleHelper.extractDirectMediaFromProxyURL(parsed.url) {
            var mergedHeaders = parsed.headers ?? [:]
            for (k, v) in direct.headers {
                mergedHeaders[k] = v
            }
            mergedHeaders = Self.ensureCloudDrivePlaybackHeaders(for: direct.url, headers: mergedHeaders)
            parsed = PlayUrlResult(
                url: Self.percentEncodeUnsafeURLCharacters(direct.url),
                headers: mergedHeaders.isEmpty ? nil : mergedHeaders,
                danmu: resolvedDanmu,
                subtitles: parsed.subtitles,
                parse: parsed.parse,
                jx: parsed.jx
            )
        } else if parsed.url.hasPrefix("http://127.0.0.1:") || parsed.url.hasPrefix("http://localhost:") {
            let relocated = await EmbeddedCatPawRuntime.shared.relocateLoopbackURLIfNeeded(parsed.url)
            parsed = PlayUrlResult(
                url: Self.percentEncodeUnsafeURLCharacters(relocated),
                headers: parsed.headers,
                danmu: resolvedDanmu,
                subtitles: parsed.subtitles,
                parse: parsed.parse,
                jx: parsed.jx
            )
        } else {
            let enrichedHeaders = Self.ensureCloudDrivePlaybackHeaders(for: parsed.url, headers: parsed.headers ?? [:])
            if resolvedDanmu != parsed.danmu || enrichedHeaders != (parsed.headers ?? [:]) {
                parsed = PlayUrlResult(
                    url: parsed.url,
                    headers: enrichedHeaders.isEmpty ? nil : enrichedHeaders,
                    danmu: resolvedDanmu,
                    subtitles: parsed.subtitles,
                    parse: parsed.parse,
                    jx: parsed.jx
                )
            }
        }

        if parsed.url.isEmpty {
            if CloudPanPlayToken.parse(id) != nil || CloudShareLink.parse(urlString: id) != nil {
                return try await cloudDriveService.resolvePlayURL(rawURL: id, config: cloudDriveConfigProvider())
            }
            if let msg = Self.extractServerErrorMessage(from: json) {
                throw TVBoxClientError.playURLFailed(msg)
            }
            throw TVBoxClientError.playURLNotFound
        }

        return parsed
    }

    private func searchCatPaw(site: SiteConfig, keyword: String, page: Int) async throws -> [VodItem] {
        let coords = try resolveCatPawCoordinates(site: site)
        let output = try await EmbeddedCatPawRuntime.shared.spiderCall(
            bundleURL: coords.bundleURL,
            route: coords.route,
            method: "search",
            body: ["wd": keyword, "quick": true, "pg": "\(page)"],
            timeout: 8
        )
        let json = Self.parseJSONObject(output.data) ?? [:]
        let rawList = json["list"] as? [[String: Any]] ?? []
        return rawList.map { Self.mapVodItem(site: site, raw: $0) }
    }

    // MARK: - Native AppYsV2 JSON API Adapter (`apiType == 12`)

    private func fetchAppYsV2Home(site: SiteConfig, timeout: TimeInterval = 10) async throws -> HomeResult {
        let base = site.api.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let navURL = URL(string: "\(base)/nav"),
              let idxURL = URL(string: "\(base)/index_video") else {
            throw TVBoxClientError.invalidURL(site.api)
        }

        async let navTask = fetchSimpleData(url: navURL, timeout: timeout)
        async let idxTask = fetchSimpleData(url: idxURL, timeout: timeout)

        let navData: Data? = try? await navTask
        let idxData: Data? = try? await idxTask

        var categories: [CategoryItem] = []
        if let navData, let json = Self.parseJSONObject(navData),
           let list = json["list"] as? [[String: Any]] {
            for item in list {
                if let id = Self.stringValue(item["type_id"]),
                   let name = Self.stringValue(item["type_name"]), !name.isEmpty {
                    categories.append(CategoryItem(typeId: id, typeName: name))
                }
            }
        }

        var vodItems: [VodItem] = []
        if let idxData, let json = Self.parseJSONObject(idxData),
           let groups = json["list"] as? [[String: Any]] {
            for group in groups {
                if let vlist = group["vlist"] as? [[String: Any]] {
                    for v in vlist {
                        vodItems.append(Self.mapVodItem(site: site, raw: v))
                    }
                }
            }
        }

        if categories.isEmpty && vodItems.isEmpty {
            throw TVBoxClientError.decodeFailed("AppYS 站点未返回有效片源")
        }
        return HomeResult(categories: categories, filters: [:], list: vodItems)
    }

    private func fetchAppYsV2Category(site: SiteConfig, typeId: String, page: Int) async throws -> CategoryListResult {
        let base = site.api.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(base)/video?tid=\(typeId)&pg=\(page)") else {
            throw TVBoxClientError.invalidURL(site.api)
        }
        let data = try await fetchSimpleData(url: url, timeout: 10)
        guard let json = Self.parseJSONObject(data) else {
            throw TVBoxClientError.decodeFailed("AppYS 分类列表解析失败")
        }
        let rawList = json["list"] as? [[String: Any]] ?? []
        return CategoryListResult(
            list: rawList.map { Self.mapVodItem(site: site, raw: $0) },
            page: page,
            pagecount: rawList.isEmpty ? page : page + 1
        )
    }

    private func fetchAppYsV2Detail(site: SiteConfig, vodId: String, fallback: VodItem?) async throws -> VodDetail {
        let base = site.api.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(base)/video_detail?id=\(vodId)") else {
            throw TVBoxClientError.invalidURL(site.api)
        }
        let data = try await fetchSimpleData(url: url, timeout: 11)
        guard let json = Self.parseJSONObject(data),
              let raw = (json["data"] as? [String: Any]) ?? (json["list"] as? [[String: Any]])?.first else {
            throw TVBoxClientError.decodeFailed("AppYS 详情解析失败")
        }
        var baseItem = Self.mapVodItem(site: site, raw: raw, fallbackVodId: vodId)
        baseItem = Self.mergeFallback(base: baseItem, fallback: fallback)

        var routes: [PlayRoute] = []
        if let vodURLWithPlayer = raw["vod_url_with_player"] as? [[String: Any]] {
            for p in vodURLWithPlayer {
                let name = Self.stringValue(p["name"]) ?? Self.stringValue(p["code"]) ?? "线路"
                let urlStr = Self.stringValue(p["url"]) ?? ""
                let parsed = VodRouteParser.parse(playFrom: name, playUrl: urlStr)
                routes.append(contentsOf: parsed)
            }
        }
        if routes.isEmpty {
            routes = VodRouteParser.parse(
                playFrom: Self.stringValue(raw["vod_play_from"]),
                playUrl: Self.stringValue(raw["vod_play_url"])
            )
        }
        return VodDetail(base: baseItem, routes: routes)
    }

    private func searchAppYsV2(site: SiteConfig, keyword: String, page: Int) async throws -> [VodItem] {
        let base = site.api.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let encoded = keyword.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? keyword
        guard let url = URL(string: "\(base)/search?text=\(encoded)&pg=\(page)") else { return [] }
        let data = try await fetchSimpleData(url: url, timeout: 7)
        guard let json = Self.parseJSONObject(data),
              let rawList = json["list"] as? [[String: Any]] else {
            return []
        }
        return rawList.map { Self.mapVodItem(site: site, raw: $0) }
    }

    // MARK: - Native Cloud-Drive Pan HTML Site Adapter (`apiType == 13`: 玩偶/木偶/蜡笔/欧歌/至臻/二小/闪电)

    private func fetchPanHTMLHome(site: SiteConfig, timeout: TimeInterval = 10) async throws -> HomeResult {
        guard let baseURL = URL(string: site.api) else {
            throw TVBoxClientError.invalidURL(site.api)
        }
        let html = try await fetchHTMLString(url: baseURL, timeout: timeout)
        let parsed = PanVodHTMLParser.parseHomeAndCategories(html: html, baseURL: baseURL, site: site)
        if parsed.categories.isEmpty && parsed.list.isEmpty {
            throw TVBoxClientError.decodeFailed("该网页站返回空内容或需要验证，建议切换其他站点")
        }
        return parsed
    }

    private func fetchPanHTMLCategory(site: SiteConfig, typeId: String, page: Int) async throws -> CategoryListResult {
        let baseTrimmed = site.api.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let baseURL = URL(string: baseTrimmed) else {
            throw TVBoxClientError.invalidURL(site.api)
        }
        let candidates = [
            "\(baseTrimmed)/vodshow/\(typeId)--------\(page)---.html",
            "\(baseTrimmed)/index.php/vod/show/id/\(typeId)/page/\(page).html",
            "\(baseTrimmed)/vodtype/\(typeId)-\(page).html"
        ]
        for urlStr in candidates {
            guard let url = URL(string: urlStr) else { continue }
            if let html = try? await fetchHTMLString(url: url, timeout: 10) {
                let items = PanVodHTMLParser.parseVodList(html: html, baseURL: baseURL, site: site)
                if !items.isEmpty {
                    return CategoryListResult(list: items, page: page, pagecount: items.count >= 12 ? page + 1 : page)
                }
            }
        }
        return CategoryListResult(list: [], page: page, pagecount: page)
    }

    private func fetchPanHTMLDetail(site: SiteConfig, vodId: String, fallback: VodItem?) async throws -> VodDetail {
        let baseTrimmed = site.api.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let baseURL = URL(string: baseTrimmed) else {
            throw TVBoxClientError.invalidURL(site.api)
        }
        let detailURL: URL
        if vodId.lowercased().hasPrefix("http://") || vodId.lowercased().hasPrefix("https://"),
           let u = URL(string: vodId) {
            detailURL = u
        } else if vodId.hasPrefix("/"), let u = URL(string: vodId, relativeTo: baseURL)?.absoluteURL {
            detailURL = u
        } else if let u = URL(string: "\(baseTrimmed)/voddetail/\(vodId).html") {
            detailURL = u
        } else {
            throw TVBoxClientError.invalidURL(vodId)
        }

        let html = try await fetchHTMLString(url: detailURL, timeout: 11)
        let (detail, _) = PanVodHTMLParser.parseDetail(
            html: html,
            baseURL: baseURL,
            site: site,
            vodId: vodId,
            fallback: fallback
        )
        return detail
    }

    private func searchPanHTML(site: SiteConfig, keyword: String, page: Int) async throws -> [VodItem] {
        let baseTrimmed = site.api.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let baseURL = URL(string: baseTrimmed) else { return [] }
        let encoded = keyword.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? keyword
        let candidates = [
            "\(baseTrimmed)/vodsearch/\(encoded)----------\(page)---.html",
            "\(baseTrimmed)/index.php/vod/search/page/\(page)/wd/\(encoded).html",
            "\(baseTrimmed)/vodsearch/-------------.html?wd=\(keyword.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? keyword)"
        ]
        for urlStr in candidates {
            guard let url = URL(string: urlStr) else { continue }
            if let html = try? await fetchHTMLString(url: url, timeout: 7) {
                let items = PanVodHTMLParser.parseVodList(html: html, baseURL: baseURL, site: site)
                if !items.isEmpty { return items }
            }
        }
        return []
    }

    private func fetchSimpleData(url: URL, timeout: TimeInterval) async throws -> Data {
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.setValue(Self.defaultUserAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("application/json, */*", forHTTPHeaderField: "Accept")
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
            throw TVBoxClientError.httpError(siteName: url.host ?? "站点", statusCode: code, detail: "")
        }
        return data
    }

    private func fetchHTMLString(url: URL, timeout: TimeInterval) async throws -> String {
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.setValue(Self.defaultUserAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("text/html,application/xhtml+xml,*/*", forHTTPHeaderField: "Accept")
        req.setValue("zh-CN,zh;q=0.9", forHTTPHeaderField: "Accept-Language")
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
            throw TVBoxClientError.httpError(siteName: url.host ?? "网页站", statusCode: code, detail: "")
        }
        guard let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1), !html.isEmpty else {
            throw TVBoxClientError.decodeFailed("网页内容解码失败")
        }
        return html
    }

    // MARK: - Lightweight Zero-JIT JavaScriptCore Source Support

    private func loadJSScript(for site: SiteConfig) async throws -> String {
        if let cached = jsScriptCache[site.id], !cached.isEmpty {
            return cached
        }
        guard let scriptURL = URL(string: site.api) else {
            throw TVBoxClientError.invalidURL(site.api)
        }
        let data = try await fetchSubscriptionPayload(url: scriptURL)
        guard let script = String(data: data, encoding: .utf8), !script.isEmpty else {
            throw TVBoxClientError.decodeFailed("JS 源脚本下载失败")
        }
        jsScriptCache[site.id] = script
        return script
    }

    private func resolvedJSExt(for site: SiteConfig) async -> String {
        let raw = site.ext?.stringValue ?? ""
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.lowercased().hasPrefix("http://") || trimmed.lowercased().hasPrefix("https://"),
           (trimmed.lowercased().hasSuffix(".js") || trimmed.lowercased().hasSuffix(".json")),
           let extURL = URL(string: trimmed) {
            let cacheKey = "ext::\(trimmed)"
            if let cached = jsScriptCache[cacheKey] { return cached }
            if let data = try? await fetchSubscriptionPayload(url: extURL),
               let text = String(data: data, encoding: .utf8), !text.isEmpty {
                if jsScriptCache.count >= 32, let firstKey = jsScriptCache.keys.first {
                    jsScriptCache.removeValue(forKey: firstKey)
                }
                jsScriptCache[cacheKey] = text
                return text
            }
        }
        return raw
    }

    private func fetchLightweightJSHome(site: SiteConfig) async throws -> HomeResult {
        let script = try await loadJSScript(for: site)
        let ext = await resolvedJSExt(for: site)
        let cloudConfig = cloudDriveConfigProvider()
        guard let rawJSON = await LightweightJSBridge.evaluateAsync(script: script, ext: ext, method: "home", arguments: [true], cloudConfig: cloudConfig),
              let jsonData = rawJSON.data(using: .utf8),
              let json = Self.parseJSONObject(jsonData) else {
            throw TVBoxClientError.decodeFailed("JS 源未返回标准 home JSON")
        }
        var rawList = json["list"] as? [[String: Any]] ?? []
        if rawList.isEmpty,
           let recStr = await LightweightJSBridge.evaluateAsync(script: script, ext: ext, method: "homeVod", arguments: [], cloudConfig: cloudConfig),
           let recData = recStr.data(using: .utf8),
           let recJSON = Self.parseJSONObject(recData),
           let recList = recJSON["list"] as? [[String: Any]], !recList.isEmpty {
            rawList = recList
        }
        return HomeResult(
            categories: Self.parseCategories(json["class"]),
            filters: Self.parseFilters(json["filters"]),
            list: rawList.map { Self.mapVodItem(site: site, raw: $0) }
        )
    }

    private func fetchLightweightJSCategory(
        site: SiteConfig,
        typeId: String,
        page: Int,
        filters: [String: String]
    ) async throws -> CategoryListResult {
        let script = try await loadJSScript(for: site)
        let ext = await resolvedJSExt(for: site)
        let cloudConfig = cloudDriveConfigProvider()
        guard let rawJSON = await LightweightJSBridge.evaluateAsync(
            script: script,
            ext: ext,
            method: "category",
            arguments: [typeId, "\(page)", !filters.isEmpty, filters],
            cloudConfig: cloudConfig
        ),
              let jsonData = rawJSON.data(using: .utf8),
              let json = Self.parseJSONObject(jsonData) else {
            throw TVBoxClientError.decodeFailed("JS 源未返回标准 category JSON")
        }
        let rawList = json["list"] as? [[String: Any]] ?? []
        return CategoryListResult(
            list: rawList.map { Self.mapVodItem(site: site, raw: $0) },
            page: Self.intValue(json["page"]) ?? page,
            pagecount: Self.intValue(json["pagecount"]) ?? (rawList.isEmpty ? page : page + 1),
            total: Self.intValue(json["total"])
        )
    }

    private func fetchLightweightJSDetail(site: SiteConfig, vodId: String, fallback: VodItem?) async throws -> VodDetail {
        let script = try await loadJSScript(for: site)
        let ext = await resolvedJSExt(for: site)
        let cloudConfig = cloudDriveConfigProvider()
        guard let rawJSON = await LightweightJSBridge.evaluateAsync(script: script, ext: ext, method: "detail", arguments: [vodId], cloudConfig: cloudConfig),
              let jsonData = rawJSON.data(using: .utf8),
              let json = Self.parseJSONObject(jsonData) else {
            throw TVBoxClientError.decodeFailed("JS 源未返回标准 detail JSON")
        }
        let rawList = json["list"] as? [[String: Any]] ?? []
        let raw = rawList.first ?? [:]
        var base = Self.mapVodItem(site: site, raw: raw, fallbackVodId: vodId)
        base = Self.mergeFallback(base: base, fallback: fallback)
        let routes = VodRouteParser.parse(
            playFrom: Self.stringValue(raw["vod_play_from"]),
            playUrl: Self.stringValue(raw["vod_play_url"])
        )
        let danmu = Self.stringValue(raw["danmu"]) ?? Self.stringValue(raw["danmaku"])
        return VodDetail(base: base, routes: routes, danmuUrl: danmu)
    }

    private func fetchLightweightJSPlayURL(site: SiteConfig, flag: String, id: String) async throws -> PlayUrlResult {
        let script = try await loadJSScript(for: site)
        let ext = await resolvedJSExt(for: site)
        let cloudConfig = cloudDriveConfigProvider()
        guard let rawJSON = await LightweightJSBridge.evaluateAsync(script: script, ext: ext, method: "play", arguments: [flag, id, [flag]], cloudConfig: cloudConfig),
              let jsonData = rawJSON.data(using: .utf8),
              let json = Self.parseJSONObject(jsonData) else {
            throw TVBoxClientError.playURLNotFound
        }
        return Self.parsePlayURLResponse(json: json, fallbackURL: id)
    }

    private func searchLightweightJS(site: SiteConfig, keyword: String, page: Int) async throws -> [VodItem] {
        let script = try await loadJSScript(for: site)
        let ext = await resolvedJSExt(for: site)
        let cloudConfig = cloudDriveConfigProvider()
        guard let rawJSON = await LightweightJSBridge.evaluateAsync(script: script, ext: ext, method: "search", arguments: [keyword, true, "\(page)"], cloudConfig: cloudConfig),
              let jsonData = rawJSON.data(using: .utf8),
              let json = Self.parseJSONObject(jsonData) else {
            return []
        }
        let rawList = json["list"] as? [[String: Any]] ?? []
        return rawList.map { Self.mapVodItem(site: site, raw: $0) }
    }

    // MARK: - JSON Mapping Helpers

    private static func parseJSONObject(_ data: Data) -> [String: Any]? {
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            return obj
        }
        if let str = String(data: data, encoding: .utf8) {
            let cleaned = VodRouteParser.stripJSONComments(str)
            if let cleanData = cleaned.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: cleanData) as? [String: Any] {
                return obj
            }
        }
        return nil
    }

    private static func looksLikeXML(_ data: Data) -> Bool {
        guard let prefix = String(data: data.prefix(256), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) else {
            return false
        }
        return prefix.hasPrefix("<?xml") || prefix.hasPrefix("<rss") || prefix.hasPrefix("<list")
    }

    public static func isDirectMediaURL(_ raw: String) -> Bool {
        let lower = raw.lowercased()
        guard lower.hasPrefix("http://") || lower.hasPrefix("https://") else { return false }
        let exts = [".m3u8", ".mp4", ".flv", ".mkv", ".ts", ".mov", ".mpd"]
        return exts.contains { lower.contains($0) }
    }

    /// Safely converts a spider/cloud-drive URL string (which may contain unescaped `[4.3GB]`, Chinese filenames,
    /// spaces, relative `/proxy/...` paths, `proxy://...` schemes, `label$url` prefixes, or desktop `127.0.0.1`
    /// proxy hosts) into a valid Foundation `URL`.
    public static func playableURL(from raw: String, site: SiteConfig? = nil) -> URL? {
        guard let normalized = normalizePlayableURLString(raw, site: site), !normalized.isEmpty else {
            return nil
        }
        if let direct = URL(string: normalized), isSupportedPlaybackScheme(direct.scheme) {
            return direct
        }
        let encoded = percentEncodeUnsafeURLCharacters(normalized)
        guard let safe = URL(string: encoded), isSupportedPlaybackScheme(safe.scheme) else {
            return nil
        }
        return safe
    }

    /// Normalizes a raw play URL string against the site's origin and encodes unsafe characters without double-encoding.
    public static func normalizePlayableURLString(_ raw: String, site: SiteConfig? = nil) -> String? {
        var candidate = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !candidate.isEmpty else { return nil }

        // Strip `清晰度$https://...` or `#`-separated multi-quality string if present
        if candidate.contains("$") {
            let entries = candidate.components(separatedBy: "#")
            for entry in entries {
                if let sep = entry.range(of: "$") {
                    let after = String(entry[sep.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                    let lowerAfter = after.lowercased()
                    if lowerAfter.hasPrefix("http://") || lowerAfter.hasPrefix("https://")
                        || lowerAfter.hasPrefix("/") || lowerAfter.hasPrefix("proxy://") {
                        candidate = after
                        break
                    }
                }
            }
        }

        let isEmbeddedCatPaw = site?.apiType == 14
        let origin = isEmbeddedCatPaw ? nil : siteOriginBase(for: site)
        let lower = candidate.lowercased()

        // Resolve `proxy://do=quark&...` against remote CatVod / T4 origin
        if lower.hasPrefix("proxy://"), let origin {
            let remainder = String(candidate.dropFirst("proxy://".count))
            if remainder.hasPrefix("/") {
                candidate = "\(origin)\(remainder)"
            } else if remainder.hasPrefix("?") {
                candidate = "\(origin)/proxy\(remainder)"
            } else {
                candidate = "\(origin)/proxy?\(remainder)"
            }
        } else if candidate.hasPrefix("//") {
            candidate = "https:\(candidate)"
        } else if candidate.hasPrefix("/"), let origin {
            candidate = "\(origin)\(candidate)"
        }

        // Rewrite `127.0.0.1` / `localhost` / `0.0.0.0` proxy URLs returned by a remote LAN CatVodNode/T4 server
        // (never rewrite for on-device `apiType == 14` CatPawOpen workers, which legitimately run on 127.0.0.1)
        if !isEmbeddedCatPaw,
           let origin,
           let originComps = URLComponents(string: origin),
           let originHost = originComps.host, !originHost.isEmpty,
           !LocalStore.isLoopbackAddress(originHost) {
            candidate = rewriteLoopbackHostIfNeeded(candidate, targetHost: originHost, fallbackPort: originComps.port)
        }

        let safe = percentEncodeUnsafeURLCharacters(candidate)
        guard let parsed = URL(string: safe), isSupportedPlaybackScheme(parsed.scheme) else {
            return nil
        }
        return safe
    }

    private static func isSupportedPlaybackScheme(_ scheme: String?) -> Bool {
        guard let s = scheme?.lowercased() else { return false }
        return s == "http" || s == "https" || s == "rtmp" || s == "rtsp" || s == "file"
    }

    private static func siteOriginBase(for site: SiteConfig?) -> String? {
        guard let site else { return nil }
        let candidates = [site.baseUrl, site.api].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
        for raw in candidates where raw.lowercased().hasPrefix("http://") || raw.lowercased().hasPrefix("https://") {
            if let comps = URLComponents(string: raw),
               let scheme = comps.scheme,
               let host = comps.host, !host.isEmpty {
                if let port = comps.port {
                    return "\(scheme)://\(host):\(port)"
                }
                return "\(scheme)://\(host)"
            }
        }
        return nil
    }

    private static func rewriteLoopbackHostIfNeeded(_ urlString: String, targetHost: String, fallbackPort: Int?) -> String {
        let encoded = percentEncodeUnsafeURLCharacters(urlString)
        guard var comps = URLComponents(string: encoded),
              let host = comps.host?.lowercased(),
              (host == "127.0.0.1" || host == "localhost" || host == "0.0.0.0" || host == "::1") else {
            return urlString
        }
        comps.host = targetHost
        if comps.port == nil, let fallbackPort {
            comps.port = fallbackPort
        }
        return comps.string ?? urlString
    }

    /// Percent-encodes characters that make `URL(string:)` return `nil` (spaces, Chinese/UTF-8, `[`, `]`, `|`, `{`, `}`, etc.)
    /// while preserving structural URL delimiters and existing `%XX` sequences.
    public static func percentEncodeUnsafeURLCharacters(_ input: String) -> String {
        let bytes = Array(input.utf8)
        let n = bytes.count
        var out = ""
        out.reserveCapacity(n + 16)

        func isHex(_ b: UInt8) -> Bool {
            (b >= 0x30 && b <= 0x39) || (b >= 0x41 && b <= 0x46) || (b >= 0x61 && b <= 0x66)
        }

        var i = 0
        while i < n {
            let b = bytes[i]
            if b == 0x25, i + 2 < n, isHex(bytes[i + 1]), isHex(bytes[i + 2]) {
                out.append(Character(UnicodeScalar(b)))
                out.append(Character(UnicodeScalar(bytes[i + 1])))
                out.append(Character(UnicodeScalar(bytes[i + 2])))
                i += 3
                continue
            }

            let isAllowedASCII: Bool =
                (b >= 0x41 && b <= 0x5A)
                || (b >= 0x61 && b <= 0x7A)
                || (b >= 0x30 && b <= 0x39)
                || b == 0x2D || b == 0x2E || b == 0x5F || b == 0x7E
                || b == 0x3A || b == 0x2F || b == 0x3F || b == 0x23 || b == 0x40
                || b == 0x21 || b == 0x24 || b == 0x26 || b == 0x27 || b == 0x28 || b == 0x29
                || b == 0x2A || b == 0x2B || b == 0x2C || b == 0x3B || b == 0x3D

            if isAllowedASCII {
                out.append(Character(UnicodeScalar(b)))
            } else {
                out.append(String(format: "%%%02X", b))
            }
            i += 1
        }
        return out
    }

    private static func extractServerErrorMessage(from json: [String: Any]) -> String? {
        let payload = (json["data"] as? [String: Any]) ?? json
        for key in ["msg", "message", "error", "err"] {
            if let s = nonEmptyString(payload[key]) ?? nonEmptyString(json[key]),
               s.lowercased() != "ok",
               s.lowercased() != "success" {
                return s
            }
        }
        return nil
    }

    /// Ensures direct Quark/UC cloud-drive CDN URLs always carry required `Referer` headers when omitted by spiders.
    public static func ensureCloudDrivePlaybackHeaders(for urlString: String, headers: [String: String]) -> [String: String] {
        let lower = urlString.lowercased()
        let isQuark = lower.contains(".quark.cn") || lower.contains("quark.cn/")
        let isUC = lower.contains(".uc.cn") || lower.contains("uc.cn/")
        guard isQuark || isUC else { return headers }

        var result = headers
        let hasReferer = result.keys.contains { $0.lowercased() == "referer" }
        if !hasReferer {
            result["Referer"] = isQuark ? "https://pan.quark.cn/" : "https://drive.uc.cn/"
        }
        return result
    }

    private static func extractPlayURL(from rawValue: Any?) -> String {
        if let arr = rawValue as? [Any] {
            var candidates: [String] = []
            for element in arr {
                if let s = element as? String {
                    let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty { candidates.append(trimmed) }
                } else if let dict = element as? [String: Any],
                          let u = nonEmptyString(dict["url"]) {
                    candidates.append(u)
                }
            }
            // Preserve spider priority order (e.g. ["原画", "/proxy/quark/...", "超清", "https://..."])
            // so a relative `/proxy/...` 原画 stream is never skipped in favor of a lower-quality https transcode.
            if let firstPlayable = candidates.first(where: {
                let l = $0.lowercased()
                return l.hasPrefix("http://") || l.hasPrefix("https://")
                    || l.contains("$http://") || l.contains("$https://")
                    || l.hasPrefix("/proxy") || l.hasPrefix("proxy://") || l.hasPrefix("/")
            }) {
                return firstPlayable
            }
            if candidates.count >= 2 {
                return candidates[1]
            }
            return candidates.first ?? ""
        } else if let str = rawValue as? String {
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("["),
               let data = trimmed.data(using: .utf8),
               let nestedArr = try? JSONSerialization.jsonObject(with: data) as? [Any] {
                return extractPlayURL(from: nestedArr)
            }
            return trimmed
        } else if let dict = rawValue as? [String: Any], let u = nonEmptyString(dict["url"]) {
            return u
        }
        return ""
    }

    private static func extractHeaders(from rawValue: Any?) -> [String: String]? {
        if let dict = rawValue as? [String: String] {
            return dict.isEmpty ? nil : dict
        }
        if let dict = rawValue as? [String: Any] {
            var mapped: [String: String] = [:]
            for (k, v) in dict {
                if let s = stringValue(v), !s.isEmpty {
                    mapped[k] = s
                }
            }
            return mapped.isEmpty ? nil : mapped
        }
        if let str = rawValue as? String,
           let data = str.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            return extractHeaders(from: obj)
        }
        return nil
    }

    public static func parsePlayURLResponse(
        json: [String: Any],
        fallbackURL: String,
        site: SiteConfig? = nil
    ) -> PlayUrlResult {
        let payload: [String: Any]
        if json["url"] == nil, let nested = json["data"] as? [String: Any] {
            payload = nested
        } else {
            payload = json
        }

        var rawUrl = extractPlayURL(from: payload["url"])
        if rawUrl.isEmpty,
           (fallbackURL.lowercased().hasPrefix("http://") || fallbackURL.lowercased().hasPrefix("https://")) {
            rawUrl = fallbackURL
        }

        let resolvedUrl = normalizePlayableURLString(rawUrl, site: site) ?? ""

        let headers = extractHeaders(from: payload["headers"])
            ?? extractHeaders(from: payload["header"])
            ?? extractHeaders(from: json["headers"])
            ?? extractHeaders(from: json["header"])

        var subtitles: [SubtitleSourceItem] = []
        if let subs = (payload["subs"] as? [[String: Any]]) ?? (json["subs"] as? [[String: Any]]) {
            for s in subs {
                if let u = s["url"] as? String,
                   let norm = normalizePlayableURLString(u, site: site) {
                    subtitles.append(SubtitleSourceItem(url: norm, name: s["name"] as? String))
                }
            }
        } else if let subt = (payload["subt"] as? String) ?? (json["subt"] as? String),
                  let norm = normalizePlayableURLString(subt, site: site) {
            subtitles.append(SubtitleSourceItem(url: norm, name: "片源字幕"))
        }

        let rawDanmu = stringValue(payload["danmu"])
            ?? stringValue(payload["danmaku"])
            ?? stringValue(json["danmu"])
            ?? stringValue(json["danmaku"])
        let normalizedDanmu = rawDanmu.flatMap { normalizePlayableURLString($0, site: site) ?? $0 }

        return PlayUrlResult(
            url: resolvedUrl,
            headers: headers,
            danmu: normalizedDanmu,
            subtitles: subtitles.isEmpty ? nil : subtitles,
            parse: intValue(payload["parse"]) ?? intValue(json["parse"]),
            jx: intValue(payload["jx"]) ?? intValue(json["jx"])
        )
    }

    private static func parseCategories(_ raw: Any?) -> [CategoryItem] {
        guard let arr = raw as? [[String: Any]] else { return [] }
        return arr.compactMap { item in
            guard let id = stringValue(item["type_id"]),
                  let name = stringValue(item["type_name"]),
                  !name.isEmpty else { return nil }
            return CategoryItem(typeId: id, typeName: name)
        }
    }

    private static func parseFilters(_ raw: Any?) -> [String: [FilterGroup]] {
        guard let dict = raw as? [String: Any] else { return [:] }
        var result: [String: [FilterGroup]] = [:]
        for (typeId, val) in dict {
            guard let groupsRaw = val as? [[String: Any]] else { continue }
            var groups: [FilterGroup] = []
            for g in groupsRaw {
                guard let key = stringValue(g["key"]),
                      let name = stringValue(g["name"]),
                      let optsRaw = g["value"] as? [[String: Any]] else { continue }
                let opts = optsRaw.compactMap { o -> FilterOption? in
                    guard let n = stringValue(o["n"]), let v = stringValue(o["v"]) else { return nil }
                    return FilterOption(n: n, v: v)
                }
                if !opts.isEmpty {
                    groups.append(FilterGroup(key: key, name: name, value: opts))
                }
            }
            if !groups.isEmpty {
                result[typeId] = groups
            }
        }
        return result
    }

    private static func mapVodItem(site: SiteConfig, raw: [String: Any], fallbackVodId: String? = nil) -> VodItem {
        let vodId = stringValue(raw["vod_id"]) ?? fallbackVodId ?? ""
        let vodName = stringValue(raw["vod_name"]) ?? "未命名影片"
        let vodPic = stringValue(raw["vod_pic"]) ?? ""
        return VodItem(
            siteId: site.id,
            siteName: site.name,
            vodId: vodId,
            vodName: vodName,
            vodPic: vodPic,
            vodRemarks: nonEmptyString(raw["vod_remarks"]),
            vodYear: nonEmptyString(raw["vod_year"]),
            vodArea: nonEmptyString(raw["vod_area"]),
            vodContent: nonEmptyString(raw["vod_content"]),
            vodActor: nonEmptyString(raw["vod_actor"]),
            vodDirector: nonEmptyString(raw["vod_director"]),
            typeName: nonEmptyString(raw["type_name"])
        )
    }

    private static func mapXMLVideo(site: SiteConfig, video: MacCMSXMLParser.ParsedVideo) -> VodItem {
        VodItem(
            siteId: site.id,
            siteName: site.name,
            vodId: video.vodId,
            vodName: video.vodName.isEmpty ? "未命名影片" : video.vodName,
            vodPic: video.vodPic,
            vodRemarks: video.vodRemarks,
            vodYear: video.vodYear,
            vodArea: video.vodArea,
            vodContent: video.vodContent,
            vodActor: video.vodActor,
            vodDirector: video.vodDirector,
            typeName: video.typeName
        )
    }

    private static func mergeFallback(base: VodItem, fallback: VodItem?) -> VodItem {
        guard let fb = fallback else { return base }
        return VodItem(
            siteId: base.siteId,
            siteName: base.siteName,
            vodId: base.vodId.isEmpty ? fb.vodId : base.vodId,
            vodName: (base.vodName.isEmpty || base.vodName == "未命名影片") ? fb.vodName : base.vodName,
            vodPic: base.vodPic.isEmpty ? fb.vodPic : base.vodPic,
            vodRemarks: base.vodRemarks ?? fb.vodRemarks,
            vodYear: base.vodYear ?? fb.vodYear,
            vodArea: base.vodArea ?? fb.vodArea,
            vodContent: base.vodContent ?? fb.vodContent,
            vodActor: base.vodActor ?? fb.vodActor,
            vodDirector: base.vodDirector ?? fb.vodDirector,
            typeName: base.typeName ?? fb.typeName
        )
    }

    private static func stringValue(_ raw: Any?) -> String? {
        if let s = raw as? String { return s.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let n = raw as? NSNumber { return n.stringValue }
        return nil
    }

    private static func nonEmptyString(_ raw: Any?) -> String? {
        guard let s = stringValue(raw), !s.isEmpty else { return nil }
        return s
    }

    private static func intValue(_ raw: Any?) -> Int? {
        if let i = raw as? Int { return i }
        if let n = raw as? NSNumber { return n.intValue }
        if let s = raw as? String { return Int(s.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }

    private static func boolFlag(_ raw: Any?, default defaultValue: Bool) -> Bool {
        if let b = raw as? Bool { return b }
        if let i = intValue(raw) { return i != 0 }
        return defaultValue
    }
}

// MARK: - Lightweight Zero-JIT JavaScriptCore Helper (req / md5 / base64)

public enum LightweightJSBridge {
    /// Dedicated background dispatch queue so synchronous JS/HTTP spider calls never starve Swift's cooperative thread pool.
    private static let workerQueue = DispatchQueue(
        label: "com.lgerkino.tvbox.lightweight-js",
        qos: .userInitiated,
        attributes: .concurrent
    )

    public static func evaluateHome(script: String, ext: String) -> String? {
        evaluate(script: script, ext: ext, method: "home", arguments: [true])
    }

    /// Non-blocking async bridge that runs JS evaluation on a dedicated GCD worker queue outside the Swift cooperative pool.
    public static func evaluateAsync(
        script: String,
        ext: String,
        method: String,
        arguments: [Any],
        cloudConfig: CloudDriveMountConfig = CloudDriveMountConfig()
    ) async -> String? {
        guard !Task.isCancelled else { return nil }
        final class CancelBox: @unchecked Sendable {
            private let lock = NSLock()
            private var cancelled = false
            private var activeTask: URLSessionDataTask?
            func setTask(_ task: URLSessionDataTask?) {
                lock.lock()
                let isCancelledNow = cancelled
                activeTask = isCancelledNow ? nil : task
                lock.unlock()
                if isCancelledNow { task?.cancel() }
            }
            func cancel() {
                lock.lock()
                cancelled = true
                let t = activeTask
                activeTask = nil
                lock.unlock()
                t?.cancel()
            }
            var isCancelled: Bool {
                lock.lock()
                defer { lock.unlock() }
                return cancelled
            }
        }
        let cancelBox = CancelBox()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<String?, Never>) in
                workerQueue.async {
                    if cancelBox.isCancelled {
                        continuation.resume(returning: nil)
                        return
                    }
                    let output = evaluateInternal(
                        script: script,
                        ext: ext,
                        method: method,
                        arguments: arguments,
                        cloudConfig: cloudConfig,
                        onTaskCreated: { cancelBox.setTask($0) },
                        isCancelled: { cancelBox.isCancelled }
                    )
                    continuation.resume(returning: output)
                }
            }
        } onCancel: {
            cancelBox.cancel()
        }
    }

    public static func evaluate(
        script: String,
        ext: String,
        method: String,
        arguments: [Any],
        cloudConfig: CloudDriveMountConfig = CloudDriveMountConfig()
    ) -> String? {
        evaluateInternal(
            script: script,
            ext: ext,
            method: method,
            arguments: arguments,
            cloudConfig: cloudConfig,
            onTaskCreated: nil,
            isCancelled: nil
        )
    }

    private static func evaluateInternal(
        script: String,
        ext: String,
        method: String,
        arguments: [Any],
        cloudConfig: CloudDriveMountConfig,
        onTaskCreated: ((URLSessionDataTask?) -> Void)?,
        isCancelled: (() -> Bool)?
    ) -> String? {
        guard !(isCancelled?() ?? false) else { return nil }
        guard let ctx = JSContext() else { return nil }
        ctx.exceptionHandler = { _, _ in }

        let reqBlock: @convention(block) (String, [String: Any]?) -> [String: Any] = { urlStr, opts in
            if isCancelled?() == true {
                return ["content": "", "headers": [String: String](), "code": 0]
            }
            guard let url = URL(string: urlStr) else {
                return ["content": "", "headers": [String: String](), "code": 0]
            }
            var request = URLRequest(url: url, timeoutInterval: 8)
            request.setValue(TVBoxClient.defaultUserAgent, forHTTPHeaderField: "User-Agent")
            if let method = opts?["method"] as? String { request.httpMethod = method }
            if let headers = opts?["headers"] as? [String: String] {
                for (k, v) in headers { request.setValue(v, forHTTPHeaderField: k) }
            }
            if let body = opts?["data"] as? String {
                request.httpBody = body.data(using: .utf8)
            } else if let bodyDict = opts?["data"] as? [String: Any],
                      let bodyData = try? JSONSerialization.data(withJSONObject: bodyDict) {
                request.httpBody = bodyData
                if request.value(forHTTPHeaderField: "Content-Type") == nil {
                    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                }
            }
            let sem = DispatchSemaphore(value: 0)
            let resultLock = NSLock()
            var resultContent = ""
            var resultHeaders: [String: String] = [:]
            var statusCode = 0
            let task = URLSession.shared.dataTask(with: request) { data, resp, _ in
                var localCode = 0
                var localHeaders: [String: String] = [:]
                var localContent = ""
                if let http = resp as? HTTPURLResponse {
                    localCode = http.statusCode
                    for (k, v) in http.allHeaderFields {
                        localHeaders[String(describing: k).lowercased()] = String(describing: v)
                    }
                }
                if let data, let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) {
                    localContent = text
                }
                resultLock.lock()
                statusCode = localCode
                resultHeaders = localHeaders
                resultContent = localContent
                resultLock.unlock()
                sem.signal()
            }
            onTaskCreated?(task)
            task.resume()
            let waitResult = sem.wait(timeout: .now() + 8.5)
            onTaskCreated?(nil)
            if waitResult == .timedOut {
                task.cancel()
            }
            resultLock.lock()
            let finalContent = resultContent
            let finalHeaders = resultHeaders
            let finalCode = statusCode
            resultLock.unlock()
            return ["content": finalContent, "headers": finalHeaders, "code": finalCode]
        }

        let b64Encode: @convention(block) (String) -> String = { input in
            Data(input.utf8).base64EncodedString()
        }
        let b64Decode: @convention(block) (String) -> String = { input in
            guard let d = Data(base64Encoded: input, options: .ignoreUnknownCharacters),
                  let s = String(data: d, encoding: .utf8) else { return "" }
            return s
        }
        let md5Block: @convention(block) (String) -> String = { input in
            let digest = Insecure.MD5.hash(data: Data(input.utf8))
            return digest.map { String(format: "%02x", $0) }.joined()
        }

        // Seed `local.get(box, key)` with user's local Config Center cloud drive credentials
        var seededStorage: [String: String] = [:]
        if let q = cloudConfig.credentials[CloudDriveProvider.quark.rawValue], q.isConfigured {
            seededStorage["quark::cookie"] = q.cookieOrToken
        }
        if let u = cloudConfig.credentials[CloudDriveProvider.uc.rawValue], u.isConfigured {
            seededStorage["uc::cookie"] = u.cookieOrToken
        }
        if let a = cloudConfig.credentials[CloudDriveProvider.alipan.rawValue], a.isConfigured {
            seededStorage["ali::token"] = a.cookieOrToken
            seededStorage["alipan::token"] = a.cookieOrToken
        }
        if let c115 = cloudConfig.credentials[CloudDriveProvider.cloud115.rawValue], c115.isConfigured {
            seededStorage["115::cookie"] = c115.cookieOrToken
            seededStorage["pan115::cookie"] = c115.cookieOrToken
        }
        let storageLock = NSLock()
        var memoryLocalStore = seededStorage
        let localGetBlock: @convention(block) (String, String) -> String = { box, key in
            storageLock.lock()
            defer { storageLock.unlock() }
            return memoryLocalStore["\(box.lowercased())::\(key.lowercased())"] ?? ""
        }
        let localSetBlock: @convention(block) (String, String, String) -> Void = { box, key, value in
            storageLock.lock()
            defer { storageLock.unlock() }
            memoryLocalStore["\(box.lowercased())::\(key.lowercased())"] = value
        }

        ctx.setObject(reqBlock, forKeyedSubscript: "req" as NSString)
        ctx.setObject(b64Encode, forKeyedSubscript: "base64Encode" as NSString)
        ctx.setObject(b64Decode, forKeyedSubscript: "base64Decode" as NSString)
        ctx.setObject(md5Block, forKeyedSubscript: "md5" as NSString)
        ctx.setObject(localGetBlock, forKeyedSubscript: "__lgerkinoLocalGet" as NSString)
        ctx.setObject(localSetBlock, forKeyedSubscript: "__lgerkinoLocalSet" as NSString)

        // Provide CommonJS + ES module shim + Promise helper + `local` storage
        _ = ctx.evaluateScript("""
            var module = { exports: {} };
            var exports = module.exports;
            var console = { log: function() {}, warn: function() {}, error: function() {} };
            var local = {
                get: function(box, key) { return __lgerkinoLocalGet(String(box || ''), String(key || '')); },
                set: function(box, key, val) { __lgerkinoLocalSet(String(box || ''), String(key || ''), String(val || '')); }
            };
            function __lgerkinoResolveFn(name) {
                if (typeof globalThis !== 'undefined' && typeof globalThis[name] === 'function') return globalThis[name];
                if (module && module.exports) {
                    if (typeof module.exports[name] === 'function') return module.exports[name];
                    if (module.exports.default && typeof module.exports.default[name] === 'function') return module.exports.default[name];
                    if (typeof module.exports.__jsEvalReturn === 'function') {
                        try {
                            var evaluated = module.exports.__jsEvalReturn();
                            if (evaluated && typeof evaluated[name] === 'function') return evaluated[name];
                        } catch (e) {}
                    }
                }
                return null;
            }
            function __lgerkinoNormalizeOutput(val) {
                if (val === null || val === undefined) return '';
                if (typeof val === 'string') return val;
                try { return JSON.stringify(val); } catch (e) { return String(val); }
            }
        """)

        // Lightweight ES module `export default` transform for modern TVBox/CatVod JS spiders
        let transformedScript = script.replacingOccurrences(of: "export default", with: "module.exports =")
        _ = ctx.evaluateScript(transformedScript)

        if let resolveFn = ctx.objectForKeyedSubscript("__lgerkinoResolveFn") {
            if let initFn = resolveFn.call(withArguments: ["init"]), !initFn.isNull, !initFn.isUndefined {
                _ = initFn.call(withArguments: [ext])
            }
            if let targetFn = resolveFn.call(withArguments: [method]), !targetFn.isNull, !targetFn.isUndefined {
                guard let rawVal = targetFn.call(withArguments: arguments) else { return nil }

                // Check if return value is a Promise / thenable
                let isThenable = !rawVal.isNull && !rawVal.isUndefined
                    && rawVal.isObject
                    && (rawVal.forProperty("then")?.isUndefined == false)

                if isThenable {
                    let sem = DispatchSemaphore(value: 0)
                    var resolvedText: String?
                    let onResolve: @convention(block) (JSValue) -> Void = { val in
                        if let normFn = ctx.objectForKeyedSubscript("__lgerkinoNormalizeOutput") {
                            let s = normFn.call(withArguments: [val])?.toString() ?? ""
                            resolvedText = s.isEmpty ? nil : s
                        } else {
                            resolvedText = val.toString()
                        }
                        sem.signal()
                    }
                    let onReject: @convention(block) (JSValue) -> Void = { _ in
                        sem.signal()
                    }
                    if let resFn = JSValue(object: onResolve, in: ctx),
                       let rejFn = JSValue(object: onReject, in: ctx) {
                        _ = rawVal.invokeMethod("then", withArguments: [resFn, rejFn])
                        _ = sem.wait(timeout: .now() + 9)
                        return resolvedText
                    }
                    return nil
                }

                if let normFn = ctx.objectForKeyedSubscript("__lgerkinoNormalizeOutput") {
                    let text = normFn.call(withArguments: [rawVal])?.toString() ?? ""
                    return text.isEmpty ? nil : text
                }
                return rawVal.toString()
            }
        }
        return nil
    }
}

// MARK: - LAN CatVodNode Discovery & Single-Host Probe

public struct CatVodDiscoveredHost: Identifiable, Hashable, Sendable {
    public let url: String
    public let siteCount: Int
    public let latencyMs: Int

    public var id: String { url }
}

public enum CatVodLANScanner {
    /// Returns the device's active Wi-Fi IPv4 address (e.g. `192.168.1.42`) when available.
    public static func localWiFiIPv4() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }

        var fallbackIP: String?
        var cursor: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let ptr = cursor {
            let flags = Int32(ptr.pointee.ifa_flags)
            let isUp = (flags & IFF_UP) != 0
            let isRunning = (flags & IFF_RUNNING) != 0
            let isLoopback = (flags & IFF_LOOPBACK) != 0
            if isUp && isRunning && !isLoopback,
               let addr = ptr.pointee.ifa_addr,
               addr.pointee.sa_family == UInt8(AF_INET) {
                var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                let saLen = socklen_t(addr.pointee.sa_len)
                if getnameinfo(addr, saLen, &hostname, socklen_t(hostname.count), nil, 0, NI_NUMERICHOST) == 0 {
                    let ip = String(cString: hostname)
                    let name = ptr.pointee.ifa_name.map { String(cString: $0) } ?? ""
                    if name == "en0" || name == "en1" {
                        return ip
                    }
                    if fallbackIP == nil && !ip.hasPrefix("169.254.") {
                        fallbackIP = ip
                    }
                }
            }
            cursor = ptr.pointee.ifa_next
        }
        return fallbackIP
    }

    /// Returns the `/24` subnet prefix (e.g. `192.168.1`) of the active Wi-Fi IPv4.
    public static func subnetPrefix() -> String? {
        guard let ip = localWiFiIPv4() else { return nil }
        let parts = ip.split(separator: ".")
        guard parts.count == 4 else { return nil }
        return parts.prefix(3).joined(separator: ".")
    }

    /// Probes a single host/URL for a responsive CatVodNode `/config` endpoint.
    public static func probe(rawAddress: String, timeout: TimeInterval = 2.0) async -> CatVodDiscoveredHost? {
        let normalized = LocalStore.normalizeCatVodRuntimeURL(rawAddress)
        guard !normalized.isEmpty else { return nil }
        return await probeNormalized(baseURL: normalized, timeout: timeout)
    }

    private static func probeNormalized(baseURL: String, timeout: TimeInterval) async -> CatVodDiscoveredHost? {
        guard let configURL = URL(string: "\(baseURL)/config") else { return nil }

        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = timeout
        cfg.timeoutIntervalForResource = timeout + 0.3
        cfg.waitsForConnectivity = false
        let session = URLSession(configuration: cfg)
        defer { session.invalidateAndCancel() }

        var req = URLRequest(url: configURL, timeoutInterval: timeout)
        req.setValue(TVBoxClient.defaultUserAgent, forHTTPHeaderField: "User-Agent")
        req.cachePolicy = .reloadIgnoringLocalCacheData

        let start = Date()
        do {
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return nil
            }
            let siteCount: Int
            if let video = obj["video"] as? [String: Any], let sites = video["sites"] as? [[String: Any]] {
                siteCount = sites.count
            } else if let sites = obj["sites"] as? [[String: Any]] {
                siteCount = sites.count
            } else {
                return nil
            }
            let latencyMs = max(1, Int(Date().timeIntervalSince(start) * 1000))
            return CatVodDiscoveredHost(url: baseURL, siteCount: siteCount, latencyMs: latencyMs)
        } catch {
            return nil
        }
    }

    /// Concurrently scans the active `/24` Wi-Fi subnet on `port` (default `19988`) for CatVodNode servers.
    public static func scanLocalSubnet(port: Int = 19988) async -> [CatVodDiscoveredHost] {
        guard let localIP = localWiFiIPv4(),
              let prefix = subnetPrefix() else {
            return []
        }

        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 0.75
        cfg.timeoutIntervalForResource = 0.95
        cfg.waitsForConnectivity = false
        cfg.httpMaximumConnectionsPerHost = 2
        let session = URLSession(configuration: cfg)
        defer { session.invalidateAndCancel() }

        let candidates = (1...254)
            .map { "\(prefix).\($0)" }
            .filter { $0 != localIP }

        var found: [CatVodDiscoveredHost] = []
        let batchSize = 36

        var index = 0
        while index < candidates.count {
            if Task.isCancelled { break }
            let end = min(candidates.count, index + batchSize)
            let batch = Array(candidates[index..<end])
            index = end

            let batchHits: [CatVodDiscoveredHost] = await withTaskGroup(of: CatVodDiscoveredHost?.self) { group in
                for ip in batch {
                    group.addTask {
                        let base = "http://\(ip):\(port)"
                        guard let url = URL(string: "\(base)/config") else { return nil }
                        var req = URLRequest(url: url, timeoutInterval: 0.75)
                        req.setValue(TVBoxClient.defaultUserAgent, forHTTPHeaderField: "User-Agent")
                        req.cachePolicy = .reloadIgnoringLocalCacheData
                        let start = Date()
                        do {
                            let (data, resp) = try await session.data(for: req)
                            guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                                return nil
                            }
                            let count: Int
                            if let video = obj["video"] as? [String: Any], let sites = video["sites"] as? [[String: Any]] {
                                count = sites.count
                            } else if let sites = obj["sites"] as? [[String: Any]] {
                                count = sites.count
                            } else {
                                return nil
                            }
                            return CatVodDiscoveredHost(
                                url: base,
                                siteCount: count,
                                latencyMs: max(1, Int(Date().timeIntervalSince(start) * 1000))
                            )
                        } catch {
                            return nil
                        }
                    }
                }
                var hits: [CatVodDiscoveredHost] = []
                for await hit in group {
                    if let hit { hits.append(hit) }
                }
                return hits
            }
            found.append(contentsOf: batchHits)
        }

        return found.sorted { $0.latencyMs < $1.latencyMs }
    }
}
