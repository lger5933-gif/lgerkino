import Foundation
import Combine

// MARK: - Unified Danmu Bullet Model (VOD + Bilibili Protobuf + Live WebSocket)

public enum DanmuType: String, Codable, Hashable, Sendable {
    case scroll
    case top
    case bottom
}

public struct DanmuItem: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    /// Playback timestamp in seconds (`0` for realtime live bullets).
    public let time: TimeInterval
    public let type: DanmuType
    /// CSS `#RRGGBB` hex color string.
    public let color: String
    public let text: String
    public let fontSize: Double?
    public let nickname: String?

    public init(
        id: String = UUID().uuidString,
        time: TimeInterval,
        type: DanmuType = .scroll,
        color: String = "#F5F6F8",
        text: String,
        fontSize: Double? = nil,
        nickname: String? = nil
    ) {
        self.id = id
        self.time = time
        self.type = type
        self.color = color
        self.text = text
        self.fontSize = fontSize
        self.nickname = nickname
    }
}

public struct DanmuSearchCandidate: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let sourceName: String
    public let episodeId: Int
    public let episodeTitle: String
}

// MARK: - Dandanplay / Custom danmu_api Parser & Filter

public enum DanmuParser {
    /// Parses Dandanplay / `danmu_api` comment JSON (`{ "comments": [ { "cid": ..., "p": "12.5,1,16777215,user", "m": "text" } ] }`).
    public static func parseDandanplayComments(data: Data) throws -> [DanmuItem] {
        struct Response: Decodable {
            struct Comment: Decodable {
                let cid: String?
                let p: String
                let m: String

                private enum CodingKeys: String, CodingKey { case cid, p, m }

                init(from decoder: Decoder) throws {
                    let c = try decoder.container(keyedBy: CodingKeys.self)
                    // Official Dandanplay returns a number; self-hosted danmu_api forks may return a string.
                    if let n = try? c.decodeIfPresent(Int64.self, forKey: .cid) {
                        cid = String(n)
                    } else {
                        cid = try? c.decodeIfPresent(String.self, forKey: .cid)
                    }
                    p = (try? c.decode(String.self, forKey: .p)) ?? ""
                    m = (try? c.decode(String.self, forKey: .m)) ?? ""
                }
            }
            let comments: [Comment]
        }

        let decoded = try JSONDecoder().decode(Response.self, from: data)
        var items: [DanmuItem] = []
        items.reserveCapacity(decoded.comments.count)

        for (index, c) in decoded.comments.enumerated() {
            let trimmedText = c.m.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedText.isEmpty else { continue }
            let parts = c.p.split(separator: ",", omittingEmptySubsequences: false)
            guard parts.count >= 3, let timestamp = TimeInterval(parts[0]) else { continue }

            let modeCode = Int(parts[1]) ?? 1
            let type: DanmuType
            switch modeCode {
            case 4: type = .bottom
            case 5: type = .top
            default: type = .scroll
            }

            let rgbInt = UInt32(parts[2]) ?? 0xFFFFFF
            let colorHex = String(format: "#%06X", rgbInt & 0xFFFFFF)
            let uid = parts.count > 3 ? String(parts[3]) : nil
            let cid = c.cid ?? "\(index)"

            items.append(
                DanmuItem(
                    id: "ddp-\(cid)-\(index)",
                    time: max(0, timestamp),
                    type: type,
                    color: colorHex,
                    text: trimmedText,
                    nickname: uid
                )
            )
        }

        items.sort { $0.time < $1.time }
        return items
    }

    /// Evaluates block words (plain substring case-insensitive OR `/regex/` syntax).
    public static func isBlocked(_ text: String, blockWords: [String]) -> Bool {
        guard !blockWords.isEmpty else { return false }
        let lowerText = text.lowercased()
        for rawRule in blockWords {
            let rule = rawRule.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !rule.isEmpty else { continue }
            if rule.hasPrefix("/") && rule.hasSuffix("/") && rule.count > 2 {
                let pattern = String(rule.dropFirst().dropLast())
                if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
                    let range = NSRange(text.startIndex..., in: text)
                    if regex.firstMatch(in: text, options: [], range: range) != nil {
                        return true
                    }
                }
            } else if lowerText.contains(rule.lowercased()) {
                return true
            }
        }
        return false
    }
}

// MARK: - High-Density Live Danmu Rate Limiter (>80/sec Smooth Backpressure)

/// Sliding-window rate limiter preventing high-density live danmu storms (>80 bullets/sec)
/// from saturating main-thread CoreAnimation layout or causing thermal throttling.
public struct DanmuRateLimiter: Sendable {
    public var maxBulletsPerSecond: Int
    public let windowSeconds: TimeInterval
    private var timestamps: [TimeInterval] = []
    private var headIndex: Int = 0
    public private(set) var droppedCount: Int = 0

    public init(maxBulletsPerSecond: Int = 80, windowSeconds: TimeInterval = 1.0) {
        self.maxBulletsPerSecond = max(1, maxBulletsPerSecond)
        self.windowSeconds = max(0.1, windowSeconds)
    }

    public static func recommendedRateLimit(
        thermalState: ProcessInfo.ThermalState = ProcessInfo.processInfo.thermalState,
        isLowPowerMode: Bool = ProcessInfo.processInfo.isLowPowerModeEnabled
    ) -> Int {
        if isLowPowerMode || thermalState == .serious || thermalState == .critical {
            return 45
        }
        return 80
    }

    /// Returns `true` if the bullet is admitted; returns `false` and increments `droppedCount` when congested.
    public mutating func shouldAdmit(at timestamp: TimeInterval) -> Bool {
        let cutoff = timestamp - windowSeconds
        while headIndex < timestamps.count && timestamps[headIndex] < cutoff {
            headIndex += 1
        }
        if headIndex > 64 && headIndex * 2 >= timestamps.count {
            timestamps.removeFirst(headIndex)
            headIndex = 0
        }

        let activeInWindow = timestamps.count - headIndex
        if activeInWindow >= maxBulletsPerSecond {
            droppedCount += 1
            return false
        }
        timestamps.append(timestamp)
        return true
    }

    public mutating func reset() {
        timestamps.removeAll(keepingCapacity: false)
        headIndex = 0
        droppedCount = 0
    }
}

// MARK: - VOD Danmu Fetch Errors

public enum DanmuFetchError: LocalizedError, Equatable {
    case http(status: Int, message: String?)
    case api(String)

    public var errorDescription: String? {
        switch self {
        case let .http(status, message):
            let detail = (message?.isEmpty == false) ? "（\(message!)）" : ""
            if status == 401 || status == 403 {
                return "鉴权失败 HTTP \(status)\(detail)，请检查 AppId / AppSecret 以及设备时间是否准确"
            }
            if status == -1 {
                return "无效的服务器响应"
            }
            return "HTTP \(status)\(detail)"
        case let .api(message):
            return message
        }
    }
}

// MARK: - Danmu Pipeline Coordinator

@MainActor
public final class DanmuEngine: ObservableObject {
    @Published public var settings: DanmuSettings
    @Published public private(set) var timelineItems: [DanmuItem] = []
    @Published public private(set) var sourceLabel: String = "未匹配弹幕"
    @Published public private(set) var isLoading: Bool = false
    @Published public private(set) var activeBulletCount: Int = 0
    @Published public private(set) var droppedForBackpressureCount: Int = 0
    /// Human-readable reason of the last failed VOD danmu match (nil when matched or not attempted).
    @Published public private(set) var lastMatchError: String?

    /// Realtime live bullet publisher (used by Phase 3 Angel Live WebSocket & Phase 1 Stress Lab).
    public let realtimeBulletSubject = PassthroughSubject<DanmuItem, Never>()
    /// Emitted when timeline items reload or user seeks so renderer resets cursor cleanly.
    public let resetCursorSubject = PassthroughSubject<TimeInterval, Never>()

    private let session: URLSession
    private var realtimeRateLimiter: DanmuRateLimiter
    private var commentCache: [String: [DanmuItem]] = [:]
    private var commentCacheOrder: [String] = []
    private var rendererDroppedCount: Int = 0

    public init(
        settings: DanmuSettings = .default,
        session: URLSession = .shared,
        maxRealtimeBulletsPerSecond: Int? = nil
    ) {
        self.settings = settings
        self.session = session
        let cap = maxRealtimeBulletsPerSecond ?? DanmuRateLimiter.recommendedRateLimit()
        self.realtimeRateLimiter = DanmuRateLimiter(maxBulletsPerSecond: cap)
    }

    public func loadTimeline(_ items: [DanmuItem], label: String) {
        timelineItems = items.sorted { $0.time < $1.time }
        sourceLabel = "\(label) (\(items.count) 条)"
        resetCursorSubject.send(0)
    }

    static func segmentIndex(at seconds: TimeInterval) -> Int {
        guard seconds.isFinite, seconds > 0 else { return 1 }
        return Int(min(seconds / 360, 100_000)) + 1
    }

    /// Keep the current segment and its neighbours. Long videos and seeks do not
    /// have to wait for the first hour of comments to download.
    func followBilibili(cid: Int64, client: BilibiliClient, position: () -> TimeInterval) async {
        guard !Task.isCancelled else { return }
        clear()
        guard cid > 0 else { return }
        var segments: [Int: [DanmuItem]] = [:]
        var retryAfter: [Int: Date] = [:]
        var displayed: Int?
        while !Task.isCancelled {
            let time = position()
            let current = Self.segmentIndex(at: time)
            if settings.enabled {
                let prefetch = time.isFinite && time.truncatingRemainder(dividingBy: 360) >= 340
                let candidates = prefetch ? [current, current + 1] : [current]
                for index in candidates where segments[index] == nil {
                    if let retry = retryAfter[index], retry > Date() { continue }
                    do {
                        let items = try await client.fetchDanmuSegment(cid: cid, segmentIndex: index)
                        guard !Task.isCancelled else { return }
                        segments[index] = items.sorted { $0.time < $1.time }
                        retryAfter[index] = nil
                    } catch {
                        guard !Task.isCancelled else { return }
                        retryAfter[index] = Date().addingTimeInterval(12)
                        if index == current { lastMatchError = "弹幕加载失败，稍后自动重试" }
                    }
                }
                guard !Task.isCancelled else { return }
                let now = position()
                if current != Self.segmentIndex(at: now) { continue }
                if displayed != current, let items = segments[current] {
                    timelineItems = items
                    sourceLabel = "Bilibili · 第 \(current) 段（\(items.count) 条）"
                    lastMatchError = nil
                    resetCursorSubject.send(now.isFinite ? max(0, now) : 0)
                    displayed = current
                    segments = segments.filter { abs($0.key - current) <= 1 }
                    retryAfter = retryAfter.filter { $0.value > Date() }
                }
            }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
    }

    public func clear() {
        timelineItems = []
        sourceLabel = "未匹配弹幕"
        lastMatchError = nil
        activeBulletCount = 0
        rendererDroppedCount = 0
        realtimeRateLimiter.reset()
        droppedForBackpressureCount = 0
        resetCursorSubject.send(0)
    }

    public func allowsBulletType(_ type: DanmuType) -> Bool {
        switch type {
        case .scroll: return settings.allowScroll
        case .top: return settings.allowTop
        case .bottom: return settings.allowBottom
        }
    }

    @discardableResult
    public func emitRealtimeBullet(_ item: DanmuItem, at timestamp: TimeInterval = Date().timeIntervalSinceReferenceDate) -> Bool {
        guard settings.enabled else { return false }
        guard allowsBulletType(item.type) else { return false }
        guard !DanmuParser.isBlocked(item.text, blockWords: settings.blockWords) else { return false }
        realtimeRateLimiter.maxBulletsPerSecond = min(
            realtimeRateLimiter.maxBulletsPerSecond,
            DanmuRateLimiter.recommendedRateLimit()
        )
        guard realtimeRateLimiter.shouldAdmit(at: timestamp) else {
            let totalDropped = rendererDroppedCount + realtimeRateLimiter.droppedCount
            if droppedForBackpressureCount != totalDropped {
                droppedForBackpressureCount = totalDropped
            }
            return false
        }
        realtimeBulletSubject.send(item)
        return true
    }

    /// Generates a rich synthetic danmu timeline for testing 120Hz iPhone / 60Hz iPad anti-overlap scrolling.
    public func loadDemoStressDanmu(duration: TimeInterval = 600, count: Int = 420) {
        let phrases = [
            "120Hz ProMotion 丝滑起飞",
            "这画质配曜石黑 HUD 太高级了",
            "Lgerkino 工业质感拉满",
            "前方高能名场面预警",
            "暖琥珀配色真的越看越耐看",
            "画中画退后台也完全不卡",
            "防重叠轨道算法很稳，一条都没打架",
            "空降成功！精准跳过片头",
            "音画同步稳如老狗",
            "这一幕电影感绝了",
            "4K HDR 暗部细节真通透",
            "60Hz iPad 分屏同样丝滑"
        ]
        let palette = ["#F5F6F8", "#F5F6F8", "#F5F6F8", "#E5A95C", "#F4C482", "#9CC2FF", "#A8E6CF"]
        let safeDuration = max(duration, 180)

        var generated: [DanmuItem] = []
        generated.reserveCapacity(count)

        for i in 0..<count {
            let t = (Double(i) / Double(count)) * safeDuration
            let mode: DanmuType = i % 15 == 0 ? .top : (i % 23 == 0 ? .bottom : .scroll)
            let text = phrases[i % phrases.count]
            let color = palette[i % palette.count]
            generated.append(
                DanmuItem(
                    id: "demo-\(i)",
                    time: t,
                    type: mode,
                    color: color,
                    text: text
                )
            )
        }
        loadTimeline(generated, label: "压测弹幕池")
    }

    /// Searches and loads VOD danmu from configured Dandanplay / `danmu_api` servers.
    ///
    /// - Official `api.dandanplay.net` requests are signed with the AppId/AppSecret stored in Keychain
    ///   (the open API returns HTTP 403 for unsigned requests, which made all danmu disappear).
    /// - Self-hosted `danmu_api` servers are called without auth headers.
    /// - Falls back from `episode=N` filtered search to a full episode list, and from the raw VOD title
    ///   to a cleaned keyword; failures are surfaced through `sourceLabel` / `lastMatchError` instead of silently swallowed.
    public func autoMatchVodDanmu(keyword: String, episodeNumber: Int = 1) async {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let activeServers = settings.servers.filter(\.enabled)
        guard !activeServers.isEmpty else {
            reportMatchFailure("未启用任何弹幕接口源")
            return
        }

        isLoading = true
        defer { isLoading = false }
        lastMatchError = nil

        let credentials = DandanplayAuth.storedCredentials()
        let keywords = DanmuKeywordCleaner.candidates(for: trimmed)
        let safeEpisode = max(1, episodeNumber)
        var failures: [String] = []

        for server in activeServers {
            if Task.isCancelled { return }
            let base = DandanplayAuth.normalizeBaseURL(server.url)
            guard let baseURL = URL(string: base), baseURL.host != nil else {
                failures.append("\(server.name)：接口地址无效（\(server.url)）")
                continue
            }
            let isOfficial = DandanplayAuth.isOfficialHost(baseURL)
            if isOfficial && credentials == nil {
                failures.append("\(server.name)：弹弹play 官方接口需要 AppId（收费），已跳过；可在「弹幕设置」添加免费的自建 danmu_api 源")
                continue
            }
            let auth = isOfficial ? credentials : nil

            do {
                guard let match = try await searchEpisode(
                    base: base,
                    keywords: keywords,
                    episodeNumber: safeEpisode,
                    credentials: auth
                ) else {
                    failures.append("\(server.name)：未搜索到「\(trimmed)」第 \(safeEpisode) 集")
                    continue
                }
                if Task.isCancelled { return }

                let bullets = try await fetchComments(base: base, episodeId: match.episodeId, credentials: auth)
                if Task.isCancelled { return }
                guard !bullets.isEmpty else {
                    failures.append("\(server.name)：「\(match.animeTitle)」暂无弹幕")
                    continue
                }
                loadTimeline(bullets, label: "\(match.animeTitle) · \(match.episodeTitle) · \(server.name)")
                return
            } catch is CancellationError {
                return
            } catch let urlError as URLError where urlError.code == .cancelled {
                return
            } catch {
                failures.append("\(server.name)：\(error.localizedDescription)")
            }
        }

        reportMatchFailure(failures.isEmpty ? "未匹配到弹幕" : failures.joined(separator: "；"))
    }

    private func reportMatchFailure(_ message: String) {
        lastMatchError = message
        sourceLabel = "弹幕加载失败：\(message)"
    }

    // MARK: Dandanplay / danmu_api networking

    private struct EpisodeMatch {
        let episodeId: Int
        let animeTitle: String
        let episodeTitle: String
    }

    private struct SearchEpisodesResponse: Decodable {
        struct Anime: Decodable {
            struct Ep: Decodable {
                let episodeId: Int
                let episodeTitle: String?
            }
            let animeTitle: String?
            let episodes: [Ep]?
        }
        let animes: [Anime]?
        let success: Bool?
        let errorMessage: String?
    }

    private func performDanmuRequest(_ url: URL, credentials: DandanplayCredentials?) async throws -> Data {
        var req = URLRequest(url: url, timeoutInterval: 10)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let credentials {
            DandanplayAuth.authorize(&req, credentials: credentials)
        }
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else {
            throw DanmuFetchError.http(status: -1, message: nil)
        }
        guard (200..<300).contains(http.statusCode) else {
            throw DanmuFetchError.http(status: http.statusCode, message: http.value(forHTTPHeaderField: "X-Error-Message"))
        }
        return data
    }

    private func searchEpisode(
        base: String,
        keywords: [String],
        episodeNumber: Int,
        credentials: DandanplayCredentials?
    ) async throws -> EpisodeMatch? {
        let episodeFilters: [String?] = [String(episodeNumber), nil]
        for kw in keywords {
            for episodeParam in episodeFilters {
                if Task.isCancelled { throw CancellationError() }
                guard var comps = URLComponents(string: "\(base)/api/v2/search/episodes") else { return nil }
                var query = [URLQueryItem(name: "anime", value: kw)]
                if let episodeParam {
                    query.append(URLQueryItem(name: "episode", value: episodeParam))
                }
                comps.queryItems = query
                guard let url = comps.url else { continue }

                let data = try await performDanmuRequest(url, credentials: credentials)
                let decoded = try JSONDecoder().decode(SearchEpisodesResponse.self, from: data)
                if decoded.success == false, let msg = decoded.errorMessage, !msg.isEmpty {
                    throw DanmuFetchError.api(msg)
                }

                let animes = (decoded.animes ?? []).filter { !($0.episodes ?? []).isEmpty }
                guard let anime = animes.first, let eps = anime.episodes, !eps.isEmpty else { continue }

                let picked: SearchEpisodesResponse.Anime.Ep
                if eps.count == 1 {
                    picked = eps[0]
                } else if let byTitle = eps.first(where: { Self.episodeTitle($0.episodeTitle, matches: episodeNumber) }) {
                    picked = byTitle
                } else if eps.indices.contains(episodeNumber - 1) {
                    picked = eps[episodeNumber - 1]
                } else {
                    continue
                }
                return EpisodeMatch(
                    episodeId: picked.episodeId,
                    animeTitle: anime.animeTitle ?? kw,
                    episodeTitle: picked.episodeTitle ?? "第\(episodeNumber)集"
                )
            }
        }
        return nil
    }

    /// Matches "第3集" / "第03话" / "EP03" / "3" style episode titles against the requested number.
    private static func episodeTitle(_ title: String?, matches number: Int) -> Bool {
        guard let title, !title.isEmpty else { return false }
        let pattern = "(?:第\\s*0*\(number)\\s*[集话話期]|(?i:ep?)\\s*0*\(number)(?!\\d)|^\\s*0*\(number)\\s*$)"
        return title.range(of: pattern, options: .regularExpression) != nil
    }

    private func fetchComments(base: String, episodeId: Int, credentials: DandanplayCredentials?) async throws -> [DanmuItem] {
        let cacheKey = "\(base)#\(episodeId)"
        if let cached = commentCache[cacheKey] { return cached }

        guard var comps = URLComponents(string: "\(base)/api/v2/comment/\(episodeId)") else { return [] }
        comps.queryItems = [
            URLQueryItem(name: "withRelated", value: "true"),
            URLQueryItem(name: "chConvert", value: "1"),
            URLQueryItem(name: "format", value: "json")
        ]
        guard let url = comps.url else { return [] }

        let data = try await performDanmuRequest(url, credentials: credentials)
        let bullets = try DanmuParser.parseDandanplayComments(data: data)

        // Dandanplay asks clients to cache comment payloads; keep a small LRU so re-opening an episode is free.
        commentCache[cacheKey] = bullets
        commentCacheOrder.removeAll { $0 == cacheKey }
        commentCacheOrder.append(cacheKey)
        while commentCacheOrder.count > 12 {
            let evicted = commentCacheOrder.removeFirst()
            commentCache.removeValue(forKey: evicted)
        }
        return bullets
    }

    /// Only publish render stats to SwiftUI when telemetry overlay or danmu panel is visible (zero HUD redraw churn).
    public var shouldPublishRenderStats: Bool = false

    internal func reportRenderStats(active: Int, dropped: Int) {
        rendererDroppedCount = dropped
        guard shouldPublishRenderStats else { return }
        if activeBulletCount != active { activeBulletCount = active }
        let totalDropped = rendererDroppedCount + realtimeRateLimiter.droppedCount
        if droppedForBackpressureCount != totalDropped {
            droppedForBackpressureCount = totalDropped
        }
    }
}
