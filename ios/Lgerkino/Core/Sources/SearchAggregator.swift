import Combine
import Foundation

// MARK: - Global Search Scopes & Aggregated Models

public enum GlobalSearchScope: String, CaseIterable, Identifiable, Codable, Sendable {
    case all = "全部"
    case vod = "影视"
    case live = "直播"
    case bilibili = "B站"

    public var id: String { rawValue }

    public var systemImage: String {
        switch self {
        case .all: return "sparkles"
        case .vod: return "film"
        case .live: return "dot.radiowaves.left.and.right"
        case .bilibili: return "play.rectangle.on.rectangle"
        }
    }
}

public enum SearchSourceKind: String, Codable, Hashable, Sendable {
    case vod
    case live
    case bilibiliVideo
    case bilibiliBangumi

    public var scope: GlobalSearchScope {
        switch self {
        case .vod: return .vod
        case .live: return .live
        case .bilibiliVideo, .bilibiliBangumi: return .bilibili
        }
    }

    public var badgeTitle: String {
        switch self {
        case .vod: return "影视"
        case .live: return "直播"
        case .bilibiliVideo: return "B站视频"
        case .bilibiliBangumi: return "B站番剧"
        }
    }
}

public enum SearchSourceStatus: Equatable, Hashable, Sendable {
    case searching
    case succeeded(count: Int, latencyMs: Int)
    case timedOut(timeoutMs: Int)
    case failed(String)
    case skipped(String)

    var canRetry: Bool {
        switch self {
        case .failed, .timedOut, .skipped: return true
        case .succeeded, .searching: return false
        }
    }

    public var isTerminal: Bool {
        if case .searching = self { return false }
        return true
    }

    public var shortTelemetry: String {
        switch self {
        case .searching:
            return "检索中"
        case .succeeded(let count, let ms):
            return "\(count) 条 · \(ms)ms"
        case .timedOut:
            return "超时"
        case .failed:
            return "失败"
        case .skipped(let reason):
            return reason
        }
    }
}

public struct SearchSourceProgress: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public let sourceId: String
    public let sourceName: String
    public let kind: SearchSourceKind
    public var status: SearchSourceStatus

    public init(
        sourceId: String,
        sourceName: String,
        kind: SearchSourceKind,
        status: SearchSourceStatus
    ) {
        self.id = sourceId
        self.sourceId = sourceId
        self.sourceName = sourceName
        self.kind = kind
        self.status = status
    }
}

public enum AggregatedSearchItem: Identifiable, Hashable, Sendable {
    case vod(VodItem)
    case live(AngelLiveRoom)
    case bilibiliVideo(BiliVideoCard)
    case bilibiliBangumi(BiliBangumiCard)

    public var id: String {
        switch self {
        case .vod(let item):
            return "vod::\(item.id)"
        case .live(let room):
            return "live::\(room.id)"
        case .bilibiliVideo(let card):
            return "bili-v::\(card.bvid)"
        case .bilibiliBangumi(let card):
            return "bili-b::\(card.seasonId)"
        }
    }

    public var title: String {
        switch self {
        case .vod(let item): return item.vodName
        case .live(let room): return room.roomTitle
        case .bilibiliVideo(let card): return card.title
        case .bilibiliBangumi(let card): return card.title
        }
    }

    public var scope: GlobalSearchScope {
        switch self {
        case .vod: return .vod
        case .live: return .live
        case .bilibiliVideo, .bilibiliBangumi: return .bilibili
        }
    }

    public var kind: SearchSourceKind {
        switch self {
        case .vod: return .vod
        case .live: return .live
        case .bilibiliVideo: return .bilibiliVideo
        case .bilibiliBangumi: return .bilibiliBangumi
        }
    }
}

public struct SearchSourceGroup: Identifiable, Hashable, Sendable {
    public let id: String
    public let sourceId: String
    public let sourceName: String
    public let kind: SearchSourceKind
    public let latencyMs: Int
    public let items: [AggregatedSearchItem]

    public init(
        sourceId: String,
        sourceName: String,
        kind: SearchSourceKind,
        latencyMs: Int,
        items: [AggregatedSearchItem]
    ) {
        self.id = sourceId
        self.sourceId = sourceId
        self.sourceName = sourceName
        self.kind = kind
        self.latencyMs = latencyMs
        self.items = items
    }

    public var scope: GlobalSearchScope {
        kind.scope
    }
}

public struct SearchSourceDescriptor: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let kind: SearchSourceKind
    public let subtitle: String

    public init(id: String, name: String, kind: SearchSourceKind, subtitle: String) {
        self.id = id
        self.name = name
        self.kind = kind
        self.subtitle = subtitle
    }
}

// MARK: - Timeout Circuit-Breaker Helper

public enum SearchTimeoutError: Error, LocalizedError, Sendable {
    case timedOut(seconds: TimeInterval)

    public var errorDescription: String? {
        switch self {
        case .timedOut(let seconds):
            return "超时熔断 (\(String(format: "%.1fs", seconds)))"
        }
    }
}

public enum SearchQueryHelpers {
    public static let bilibiliVideoSourceId = "builtin::bilibili::video"
    public static let bilibiliBangumiSourceId = "builtin::bilibili::bangumi"

    /// Extracts an exact Bilibili BV identifier (e.g. `BV1xx411c7mD`) if the user pasted a BV code or URL.
    public static func extractBvid(from query: String) -> String? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard let regex = try? NSRegularExpression(pattern: #"(BV[0-9A-Za-z]{10})"#, options: []) else {
            return nil
        }
        let range = NSRange(trimmed.startIndex..., in: trimmed)
        guard let match = regex.firstMatch(in: trimmed, options: [], range: range),
              let swiftRange = Range(match.range(at: 1), in: trimmed) else {
            return nil
        }
        return String(trimmed[swiftRange])
    }

    /// Computes a lightweight relevance score (0...100) for ranking items within a source group.
    public static func relevanceScore(title: String, query: String) -> Int {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !t.isEmpty, !q.isEmpty else { return 0 }
        if t == q { return 100 }
        if t.hasPrefix(q) { return 85 }
        if t.contains(q) { return 65 }

        let tokens = q.split(whereSeparator: { $0.isWhitespace }).map(String.init).filter { !$0.isEmpty }
        guard !tokens.isEmpty else { return 0 }
        let matched = tokens.filter { t.contains($0) }.count
        return Int((Double(matched) / Double(tokens.count)) * 50.0)
    }

    /// Races an async operation against an independent timeout duration so slow sources never block streaming.
    public static func withTimeout<T: Sendable>(
        seconds: TimeInterval,
        operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        let clamped = max(0.05, seconds)
        let nanos = UInt64(clamped * 1_000_000_000)

        try Task.checkCancellation()
        // A structured task group waits for every child on exit. Some legacy plug-ins
        // finish their callback long after cancellation. Only accept the first result.
        let (stream, continuation) = AsyncStream<Result<T, Error>>.makeStream(bufferingPolicy: .bufferingOldest(1))
        let work = Task {
            do {
                try Task.checkCancellation()
                continuation.yield(.success(try await operation()))
            } catch {
                continuation.yield(.failure(error))
            }
        }
        let timer = Task {
            do { try await Task.sleep(nanoseconds: nanos) } catch { return }
            continuation.yield(.failure(SearchTimeoutError.timedOut(seconds: clamped)))
        }
        defer {
            continuation.finish()
            timer.cancel()
            work.cancel()
        }
        var iterator = stream.makeAsyncIterator()
        guard let result = await iterator.next() else { throw CancellationError() }
        try Task.checkCancellation()
        return try result.get()
    }
}

// MARK: - Configurable Engine Dependencies (Cleanly Mockable for XCTest)

public struct SearchAggregatorConfig: Sendable {
    public var maxConcurrentSources: Int
    public var vodTimeoutSeconds: TimeInterval
    public var liveTimeoutSeconds: TimeInterval
    public var bilibiliTimeoutSeconds: TimeInterval
    public var maxVodSitesPerSearch: Int
    public var maxHistoryCount: Int

    public init(
        maxConcurrentSources: Int = 5,
        vodTimeoutSeconds: TimeInterval = 6.5,
        liveTimeoutSeconds: TimeInterval = 7.5,
        bilibiliTimeoutSeconds: TimeInterval = 7.0,
        maxVodSitesPerSearch: Int = 18,
        maxHistoryCount: Int = 14
    ) {
        self.maxConcurrentSources = max(1, maxConcurrentSources)
        self.vodTimeoutSeconds = max(0.1, vodTimeoutSeconds)
        self.liveTimeoutSeconds = max(0.1, liveTimeoutSeconds)
        self.bilibiliTimeoutSeconds = max(0.1, bilibiliTimeoutSeconds)
        self.maxVodSitesPerSearch = max(1, maxVodSitesPerSearch)
        self.maxHistoryCount = max(1, maxHistoryCount)
    }
}

public struct SearchSourceProviders {
    public var listVodSites: @MainActor () -> [SiteConfig]
    public var listLivePlugins: @MainActor () -> [AngelLivePluginMeta]
    public var searchVodSite: @Sendable (SiteConfig, String) async throws -> [VodItem]
    public var searchLivePlugin: @Sendable (AngelLivePluginMeta, String) async throws -> [AngelLiveRoom]
    public var searchBiliVideos: @Sendable (String) async throws -> [BiliVideoCard]
    public var searchBiliBangumi: @Sendable (String) async throws -> [BiliBangumiCard]

    public init(
        listVodSites: @escaping @MainActor () -> [SiteConfig],
        listLivePlugins: @escaping @MainActor () -> [AngelLivePluginMeta],
        searchVodSite: @escaping @Sendable (SiteConfig, String) async throws -> [VodItem],
        searchLivePlugin: @escaping @Sendable (AngelLivePluginMeta, String) async throws -> [AngelLiveRoom],
        searchBiliVideos: @escaping @Sendable (String) async throws -> [BiliVideoCard],
        searchBiliBangumi: @escaping @Sendable (String) async throws -> [BiliBangumiCard]
    ) {
        self.listVodSites = listVodSites
        self.listLivePlugins = listLivePlugins
        self.searchVodSite = searchVodSite
        self.searchLivePlugin = searchLivePlugin
        self.searchBiliVideos = searchBiliVideos
        self.searchBiliBangumi = searchBiliBangumi
    }
}

// MARK: - Concurrent Streaming Global Search Aggregator

/// Bounded-concurrency streaming global search engine aggregating VOD sites (TVBox / MacCMS / T4 / CatVod),
/// Angel Live platform plugins, and Bilibili videos + bangumi with independent per-source timeout circuit-breakers,
/// source exclusion memory, and persisted search history.
@MainActor
public final class SearchAggregator: ObservableObject {
    @Published public private(set) var groups: [SearchSourceGroup] = []
    @Published public private(set) var sourceProgress: [SearchSourceProgress] = []
    @Published public private(set) var isSearching: Bool = false
    @Published public private(set) var activeQuery: String = ""
    @Published public private(set) var directBvidMatch: String?
    @Published public private(set) var recentQueries: [String] = []
    @Published public private(set) var excludedSourceIds: Set<String> = []
    @Published public private(set) var hasCustomSourceSelection: Bool = false

    public let config: SearchAggregatorConfig
    private let providers: SearchSourceProviders
    private let userDefaults: UserDefaults

    private var activeTask: Task<Void, Never>?
    private var generation: UInt64 = 0

    private enum DefaultsKey {
        static let recentQueries = "lgerkino.search.recentQueries.v1"
        static let excludedSources = "lgerkino.search.excludedSources.v1"
        static let hasCustomSourceSelection = "lgerkino.search.hasCustomSourceSelection.v1"
    }

    public init(
        store: LocalStore,
        tvboxClient: TVBoxClient,
        angelLiveManager: AngelLiveManager,
        bilibiliClient: BilibiliClient,
        userDefaults: UserDefaults = .standard,
        config: SearchAggregatorConfig = SearchAggregatorConfig()
    ) {
        self.config = config
        self.userDefaults = userDefaults
        self.providers = SearchSourceProviders(
            listVodSites: {
                store.mergedSites(includeHidden: false)
            },
            listLivePlugins: {
                store.enabledAngelLivePlugins
            },
            searchVodSite: { site, keyword in
                try await tvboxClient.search(site: site, keyword: keyword, page: 1)
            },
            searchLivePlugin: { plugin, keyword in
                try await angelLiveManager.searchRooms(pluginKey: plugin.key, keyword: keyword, page: 1)
            },
            searchBiliVideos: { keyword in
                try await bilibiliClient.searchVideos(keyword: keyword, order: .totalrank, page: 1)
            },
            searchBiliBangumi: { keyword in
                try await bilibiliClient.searchBangumi(keyword: keyword, page: 1)
            }
        )
        loadPersistedPreferences()
    }

    /// Designated testable initializer allowing mock providers and custom UserDefaults suites.
    public init(
        providers: SearchSourceProviders,
        userDefaults: UserDefaults = .standard,
        config: SearchAggregatorConfig = SearchAggregatorConfig()
    ) {
        self.config = config
        self.userDefaults = userDefaults
        self.providers = providers
        loadPersistedPreferences()
    }

    // MARK: - Computed Views & Telemetry

    public func groups(for scope: GlobalSearchScope) -> [SearchSourceGroup] {
        guard scope != .all else { return groups }
        return groups.filter { $0.scope == scope }
    }

    public func hitCount(for scope: GlobalSearchScope) -> Int {
        groups.reduce(into: 0) { count, group in
            if scope == .all || group.scope == scope { count += group.items.count }
        }
    }

    public var completedSourceCount: Int {
        sourceProgress.lazy.filter { $0.status.isTerminal }.count
    }

    public var totalSourceCount: Int {
        sourceProgress.count
    }

    public var timedOutSourceCount: Int {
        sourceProgress.filter {
            if case .timedOut = $0.status { return true }
            return false
        }.count
    }

    /// Returns all configurable search sources for the Site Exclusion Sheet.
    public func allConfigurableSources() -> [SearchSourceDescriptor] {
        var list: [SearchSourceDescriptor] = []

        // Built-in Bilibili sources
        list.append(
            SearchSourceDescriptor(
                id: SearchQueryHelpers.bilibiliVideoSourceId,
                name: "Bilibili 视频",
                kind: .bilibiliVideo,
                subtitle: "Wbi 签名综合搜索"
            )
        )
        list.append(
            SearchSourceDescriptor(
                id: SearchQueryHelpers.bilibiliBangumiSourceId,
                name: "Bilibili 番剧与影视",
                kind: .bilibiliBangumi,
                subtitle: "官方番剧/国创/纪录片检索"
            )
        )

        // Angel Live installed/enabled plugins that support search
        for plugin in providers.listLivePlugins() where plugin.supportsSearch != false {
            let statusNote = (plugin.installed == true) ? "已安装 · \(plugin.platform)" : "未下载 · \(plugin.platform)"
            list.append(
                SearchSourceDescriptor(
                    id: "live::\(plugin.key)",
                    name: "\(plugin.platformName) 直播",
                    kind: .live,
                    subtitle: statusNote
                )
            )
        }

        // VOD sites
        for site in providers.listVodSites() where !site.isUtilityStub && site.searchable {
            list.append(
                SearchSourceDescriptor(
                    id: "vod::\(site.id)",
                    name: site.name,
                    kind: .vod,
                    subtitle: site.subscriptionName
                )
            )
        }

        return list
    }

    // MARK: - Exclusion & History Preferences

    /// True whenever the user has explicitly customized search sources (bypassing the default 18-VOD cap).
    public var isUsingCustomSourceSelection: Bool {
        hasCustomSourceSelection || !excludedSourceIds.isEmpty
    }

    public func isSourceExcluded(_ sourceId: String) -> Bool {
        excludedSourceIds.contains(sourceId)
    }

    public func setSourceExcluded(_ sourceId: String, excluded: Bool) {
        hasCustomSourceSelection = true
        if excluded {
            excludedSourceIds.insert(sourceId)
            groups.removeAll { $0.sourceId == sourceId }
        } else {
            excludedSourceIds.remove(sourceId)
        }
        persistExcludedSources()
    }

    public func toggleSourceExclusion(_ sourceId: String) {
        setSourceExcluded(sourceId, excluded: !excludedSourceIds.contains(sourceId))
    }

    /// Bulk-enables or bulk-excludes a list of source IDs under custom selection mode.
    public func setSourcesEnabled(_ sourceIds: [String], enabled: Bool) {
        hasCustomSourceSelection = true
        let ids = Set(sourceIds)
        let next = enabled ? excludedSourceIds.subtracting(ids) : excludedSourceIds.union(ids)
        if next != excludedSourceIds { excludedSourceIds = next }
        if !enabled && groups.contains(where: { ids.contains($0.sourceId) }) {
            groups.removeAll { ids.contains($0.sourceId) }
        }
        persistExcludedSources()
    }

    /// Enables every configurable source without the default 18-VOD truncation cap.
    public func enableAllConfigurableSources() {
        excludedSourceIds.removeAll()
        hasCustomSourceSelection = true
        persistExcludedSources()
    }

    /// Excludes every configurable source so the user can pick just a few specific sites in 1 tap.
    public func excludeAllConfigurableSources() {
        let allIds = allConfigurableSources().map(\.id)
        excludedSourceIds = Set(allIds)
        hasCustomSourceSelection = true
        groups.removeAll()
        persistExcludedSources()
    }

    /// Resets back to default mode (no exclusions, default VOD cap of `config.maxVodSitesPerSearch`).
    public func restoreAllExcludedSources() {
        excludedSourceIds.removeAll()
        hasCustomSourceSelection = false
        persistExcludedSources()
    }

    /// Returns the exact count of sources that will be queried for `scope` under current settings.
    public func activeSourceCount(for scope: GlobalSearchScope = .all) -> Int {
        var count = 0
        if scope == .all || scope == .bilibili {
            if !excludedSourceIds.contains(SearchQueryHelpers.bilibiliVideoSourceId) { count += 1 }
            if !excludedSourceIds.contains(SearchQueryHelpers.bilibiliBangumiSourceId) { count += 1 }
        }
        if scope == .all || scope == .live {
            count += providers.listLivePlugins().filter {
                $0.installed == true && $0.supportsSearch != false && !excludedSourceIds.contains("live::\($0.key)")
            }.count
        }
        if scope == .all || scope == .vod {
            let eligibleVod = providers.listVodSites()
                .filter { !$0.isUtilityStub && $0.searchable }
                .filter { !excludedSourceIds.contains("vod::\($0.id)") }
            count += isUsingCustomSourceSelection ? eligibleVod.count : min(eligibleVod.count, config.maxVodSitesPerSearch)
        }
        return count
    }

    public func removeRecentQuery(_ term: String) {
        recentQueries.removeAll { $0 == term }
        persistRecentQueries()
    }

    public func clearRecentQueries() {
        recentQueries.removeAll()
        persistRecentQueries()
    }

    // MARK: - Execute Streaming Concurrent Search

    @Published private(set) var requestID = UUID()
    private(set) var requestedScope: GlobalSearchScope = .all

    func selectScope(_ scope: GlobalSearchScope) {
        guard !activeQuery.isEmpty, requestedScope != .all, requestedScope != scope else { return }
        search(keyword: activeQuery, scope: scope)
    }

    public func cancelSearch() {
        activeTask?.cancel()
        activeTask = nil
        generation &+= 1
        guard isSearching else { return }
        var stopped = sourceProgress
        for index in stopped.indices where !stopped[index].status.isTerminal {
            stopped[index].status = .skipped("已停止")
        }
        sourceProgress = stopped
        isSearching = false
    }

    func retryIncomplete(in scope: GlobalSearchScope) {
        guard !isSearching, !activeQuery.isEmpty else { return }
        let ids = Set(sourceProgress.filter {
            $0.status.canRetry && (scope == .all || $0.kind.scope == scope)
        }.map(\.sourceId))
        let query = activeQuery
        let jobs = buildJobs(keyword: query, scope: scope).filter { ids.contains($0.sourceId) }
        guard !jobs.isEmpty else { return }
        let started = Set(jobs.map(\.sourceId))
        var progress = sourceProgress
        for index in progress.indices where started.contains(progress[index].sourceId) {
            progress[index].status = .searching
        }
        sourceProgress = progress
        generation &+= 1
        let run = generation
        isSearching = true
        let limit = max(1, config.maxConcurrentSources)
        activeTask = Task { [weak self] in
            await self?.runBoundedStream(jobs: jobs, maxConcurrency: limit, generation: run, query: query)
        }
    }

    public func resetResults() {
        cancelSearch()
        activeQuery = ""
        directBvidMatch = nil
        groups = []
        sourceProgress = []
    }

    /// Launches a new concurrent streaming search across all enabled & non-excluded sources matching `scope`.
    public func search(keyword: String, scope: GlobalSearchScope = .all) {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            resetResults()
            return
        }

        activeTask?.cancel()
        generation &+= 1
        let runGeneration = generation

        recordRecentQuery(trimmed)
        requestedScope = scope
        requestID = UUID()
        activeQuery = trimmed
        directBvidMatch = SearchQueryHelpers.extractBvid(from: trimmed)
        if !groups.isEmpty { groups = [] }
        if !isSearching { isSearching = true }

        let jobs = buildJobs(keyword: trimmed, scope: scope)
        sourceProgress = jobs.map { job in
            SearchSourceProgress(
                sourceId: job.sourceId,
                sourceName: job.sourceName,
                kind: job.kind,
                status: .searching
            )
        }

        guard !jobs.isEmpty else {
            isSearching = false
            return
        }

        let maxConcurrency = max(1, config.maxConcurrentSources)
        activeTask = Task { [weak self] in
            await self?.runBoundedStream(jobs: jobs, maxConcurrency: maxConcurrency, generation: runGeneration, query: trimmed)
        }
    }

    /// Awaits completion of the currently running search task (especially helpful for deterministic tests).
    public func waitForCurrentSearch() async {
        await activeTask?.value
    }

    // MARK: - Internal Pipeline

    private struct SourceJob: Sendable {
        let sourceId: String
        let sourceName: String
        let kind: SearchSourceKind
        let timeoutSeconds: TimeInterval
        let execute: @Sendable () async throws -> [AggregatedSearchItem]
    }

    private struct SourceOutcome: Sendable {
        let sourceId: String
        let sourceName: String
        let kind: SearchSourceKind
        let status: SearchSourceStatus
        let latencyMs: Int
        let items: [AggregatedSearchItem]
    }

    private func buildJobs(keyword: String, scope: GlobalSearchScope) -> [SourceJob] {
        var jobs: [SourceJob] = []

        // 1. Bilibili Jobs (fast, high-signal, place near top of schedule)
        if scope == .all || scope == .bilibili {
            let vidId = SearchQueryHelpers.bilibiliVideoSourceId
            if !excludedSourceIds.contains(vidId) {
                let searchVideos = providers.searchBiliVideos
                jobs.append(
                    SourceJob(
                        sourceId: vidId,
                        sourceName: "Bilibili 视频",
                        kind: .bilibiliVideo,
                        timeoutSeconds: config.bilibiliTimeoutSeconds
                    ) {
                        let items = try await searchVideos(keyword)
                        return items.map { .bilibiliVideo($0) }
                    }
                )
            }

            let bgmId = SearchQueryHelpers.bilibiliBangumiSourceId
            if !excludedSourceIds.contains(bgmId) {
                let searchBangumi = providers.searchBiliBangumi
                jobs.append(
                    SourceJob(
                        sourceId: bgmId,
                        sourceName: "Bilibili 番剧与影视",
                        kind: .bilibiliBangumi,
                        timeoutSeconds: config.bilibiliTimeoutSeconds
                    ) {
                        let items = try await searchBangumi(keyword)
                        return items.map { .bilibiliBangumi($0) }
                    }
                )
            }
        }

        // 2. Angel Live Platform Plugins (only installed & search-capable)
        if scope == .all || scope == .live {
            let plugins = providers.listLivePlugins().filter {
                $0.installed == true && $0.supportsSearch != false
            }
            for plugin in plugins {
                let sid = "live::\(plugin.key)"
                guard !excludedSourceIds.contains(sid) else { continue }
                let searchLive = providers.searchLivePlugin
                jobs.append(
                    SourceJob(
                        sourceId: sid,
                        sourceName: "\(plugin.platformName) 直播",
                        kind: .live,
                        timeoutSeconds: config.liveTimeoutSeconds
                    ) {
                        let rooms = try await searchLive(plugin, keyword)
                        return rooms.map { .live($0) }
                    }
                )
            }
        }

        // 3. VOD Sites (TVBox / MacCMS / T4 / Remote CatVod)
        if scope == .all || scope == .vod {
            let eligibleVodSites = providers.listVodSites()
                .filter { !$0.isUtilityStub && $0.searchable }
                .filter { !excludedSourceIds.contains("vod::\($0.id)") }

            // Once the user has customized search sources, honor EVERY enabled VOD site
            // instead of silently truncating to the default 18-site cap.
            let vodSites: [SiteConfig] = isUsingCustomSourceSelection
                ? eligibleVodSites
                : Array(eligibleVodSites.prefix(config.maxVodSitesPerSearch))

            for site in vodSites {
                let sid = "vod::\(site.id)"
                let searchVod = providers.searchVodSite
                jobs.append(
                    SourceJob(
                        sourceId: sid,
                        sourceName: site.name,
                        kind: .vod,
                        timeoutSeconds: config.vodTimeoutSeconds
                    ) {
                        let items = try await searchVod(site, keyword)
                        return items.map { .vod($0) }
                    }
                )
            }
        }

        guard scope == .all else { return jobs }
        // Let film, Bilibili and live search all start in the first wave. Preserve
        // configured order within each source type and the original concurrency cap.
        let lanes = [GlobalSearchScope.vod, .bilibili, .live].map { scope in
            jobs.filter { $0.kind.scope == scope }
        }
        var ordered: [SourceJob] = []
        for index in 0..<(lanes.map(\.count).max() ?? 0) {
            for lane in lanes where lane.indices.contains(index) { ordered.append(lane[index]) }
        }
        return ordered
    }

    private func runBoundedStream(
        jobs: [SourceJob],
        maxConcurrency: Int,
        generation runGeneration: UInt64,
        query: String
    ) async {
        guard !Task.isCancelled, generation == runGeneration else { return }
        // Progress rows keep their order for this generation, including retries of a subset.
        var progressIndex = [String: Int]()
        for index in sourceProgress.indices { progressIndex[sourceProgress[index].sourceId] = index }
        await withTaskGroup(of: SourceOutcome.self) { group in
            var nextIndex = 0
            let initialBatch = min(maxConcurrency, jobs.count)

            for _ in 0..<initialBatch {
                let job = jobs[nextIndex]
                nextIndex += 1
                group.addTask {
                    await Self.executeJob(job, query: query)
                }
            }

            while let outcome = await group.next() {
                if Task.isCancelled || self.generation != runGeneration {
                    group.cancelAll()
                    return
                }

                if let index = progressIndex[outcome.sourceId] {
                    self.ingest(outcome: outcome, progressIndex: index)
                }

                if nextIndex < jobs.count {
                    let nextJob = jobs[nextIndex]
                    nextIndex += 1
                    group.addTask {
                        await Self.executeJob(nextJob, query: query)
                    }
                }
            }
        }

        if self.generation == runGeneration {
            self.isSearching = false
        }
    }

    nonisolated private static func executeJob(_ job: SourceJob, query: String) async -> SourceOutcome {
        let startedAt = Date()
        do {
            let rawItems = try await SearchQueryHelpers.withTimeout(seconds: job.timeoutSeconds) {
                try await job.execute()
            }
            let elapsedMs = max(1, Int(Date().timeIntervalSince(startedAt) * 1000))

            try Task.checkCancellation()
            // Normalize each title once, retaining provider order on ties.
            var seen = Set<String>()
            let ranked = rawItems.filter { seen.insert($0.id).inserted }
                .map { (item: $0, score: SearchQueryHelpers.relevanceScore(title: $0.title, query: query)) }
                .sorted { $0.score > $1.score }
                .map(\.item)

            return SourceOutcome(
                sourceId: job.sourceId,
                sourceName: job.sourceName,
                kind: job.kind,
                status: .succeeded(count: ranked.count, latencyMs: elapsedMs),
                latencyMs: elapsedMs,
                items: ranked
            )
        } catch is CancellationError {
            return SourceOutcome(
                sourceId: job.sourceId,
                sourceName: job.sourceName,
                kind: job.kind,
                status: .skipped("已取消"),
                latencyMs: 0,
                items: []
            )
        } catch let timeoutErr as SearchTimeoutError {
            let timeoutMs = Int(job.timeoutSeconds * 1000)
            _ = timeoutErr
            return SourceOutcome(
                sourceId: job.sourceId,
                sourceName: job.sourceName,
                kind: job.kind,
                status: .timedOut(timeoutMs: timeoutMs),
                latencyMs: timeoutMs,
                items: []
            )
        } catch {
            let elapsedMs = max(1, Int(Date().timeIntervalSince(startedAt) * 1000))
            return SourceOutcome(
                sourceId: job.sourceId,
                sourceName: job.sourceName,
                kind: job.kind,
                status: .failed(error.localizedDescription),
                latencyMs: elapsedMs,
                items: []
            )
        }
    }

    private func ingest(outcome: SourceOutcome, progressIndex: Int) {
        // A source can be deselected while its network request is in flight.
        guard !excludedSourceIds.contains(outcome.sourceId) else {
            sourceProgress[progressIndex].status = .skipped("已停用")
            return
        }
        sourceProgress[progressIndex].status = outcome.status

        if !outcome.items.isEmpty {
            let newGroup = SearchSourceGroup(
                sourceId: outcome.sourceId,
                sourceName: outcome.sourceName,
                kind: outcome.kind,
                latencyMs: outcome.latencyMs,
                items: outcome.items
            )
            if let existingIdx = groups.firstIndex(where: { $0.sourceId == outcome.sourceId }) {
                groups[existingIdx] = newGroup
            } else {
                groups.append(newGroup)
            }
        }
    }

    // MARK: - Persistence

    private func recordRecentQuery(_ query: String) {
        var next = recentQueries.filter { $0.caseInsensitiveCompare(query) != .orderedSame }
        next.insert(query, at: 0)
        if next.count > config.maxHistoryCount {
            next = Array(next.prefix(config.maxHistoryCount))
        }
        recentQueries = next
        persistRecentQueries()
    }

    private func loadPersistedPreferences() {
        if let saved = userDefaults.stringArray(forKey: DefaultsKey.recentQueries) {
            recentQueries = saved
        }
        if let savedExcluded = userDefaults.stringArray(forKey: DefaultsKey.excludedSources) {
            excludedSourceIds = Set(savedExcluded)
        }
        hasCustomSourceSelection = userDefaults.bool(forKey: DefaultsKey.hasCustomSourceSelection) || !excludedSourceIds.isEmpty
    }

    private func persistRecentQueries() {
        userDefaults.set(recentQueries, forKey: DefaultsKey.recentQueries)
    }

    private func persistExcludedSources() {
        userDefaults.set(Array(excludedSourceIds).sorted(), forKey: DefaultsKey.excludedSources)
        userDefaults.set(hasCustomSourceSelection, forKey: DefaultsKey.hasCustomSourceSelection)
    }
}
