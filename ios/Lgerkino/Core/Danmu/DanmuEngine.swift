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
                let cid: Int64?
                let p: String
                let m: String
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
            let cid = c.cid.map(String.init) ?? "\(index)"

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

// MARK: - Danmu Pipeline Coordinator

@MainActor
public final class DanmuEngine: ObservableObject {
    @Published public var settings: DanmuSettings
    @Published public private(set) var timelineItems: [DanmuItem] = []
    @Published public private(set) var sourceLabel: String = "未匹配弹幕"
    @Published public private(set) var isLoading: Bool = false
    @Published public private(set) var activeBulletCount: Int = 0
    @Published public private(set) var droppedForBackpressureCount: Int = 0

    /// Realtime live bullet publisher (used by Phase 3 Angel Live WebSocket & Phase 1 Stress Lab).
    public let realtimeBulletSubject = PassthroughSubject<DanmuItem, Never>()
    /// Emitted when timeline items reload or user seeks so renderer resets cursor cleanly.
    public let resetCursorSubject = PassthroughSubject<TimeInterval, Never>()

    private let session: URLSession
    private var realtimeRateLimiter: DanmuRateLimiter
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

    public func clear() {
        timelineItems = []
        sourceLabel = "未匹配弹幕"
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
    public func autoMatchVodDanmu(keyword: String, episodeNumber: Int = 1) async {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let activeServers = settings.servers.filter(\.enabled)
        guard !activeServers.isEmpty else { return }

        isLoading = true
        defer { isLoading = false }

        for server in activeServers {
            let base = server.url.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard var comps = URLComponents(string: "\(base)/api/v2/search/episodes") else { continue }
            comps.queryItems = [
                URLQueryItem(name: "anime", value: trimmed),
                URLQueryItem(name: "episode", value: "\(episodeNumber)")
            ]
            guard let searchURL = comps.url else { continue }

            do {
                var req = URLRequest(url: searchURL, timeoutInterval: 8)
                req.setValue("application/json", forHTTPHeaderField: "Accept")
                let (data, resp) = try await session.data(for: req)
                guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { continue }

                struct SearchResp: Decodable {
                    struct Anime: Decodable {
                        struct Ep: Decodable {
                            let episodeId: Int
                            let episodeTitle: String
                        }
                        let animeTitle: String
                        let episodes: [Ep]
                    }
                    let animes: [Anime]?
                }

                let decoded = try JSONDecoder().decode(SearchResp.self, from: data)
                if let firstAnime = decoded.animes?.first, let ep = firstAnime.episodes.first {
                    if let commentURL = URL(string: "\(base)/api/v2/comment/\(ep.episodeId)?withRelated=true") {
                        let (cData, cResp) = try await session.data(for: URLRequest(url: commentURL, timeoutInterval: 8))
                        if let cHttp = cResp as? HTTPURLResponse, (200..<300).contains(cHttp.statusCode) {
                            let bullets = try DanmuParser.parseDandanplayComments(data: cData)
                            loadTimeline(bullets, label: "\(firstAnime.animeTitle) · \(server.name)")
                            return
                        }
                    }
                }
            } catch {
                continue
            }
        }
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
