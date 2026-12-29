import CryptoKit
import Foundation

/// Standalone metadata aggregation service powering the Discover tab (Bangumi Calendar + Douban Charts + optional TMDB/OMDb).
/// Includes SWR disk caching in `Caches/LgerkinoDiscover/` so Discover opens instantaneously.
@MainActor
public final class DiscoverCatalogService: ObservableObject {
    public enum DoubanFeed: String, CaseIterable, Sendable {
        case movies = "movie_hot_gaia"
        case television = "tv_hot"
        case variety = "show_hot"
        case showing = "movie_showing"
        case globalBest = "tv_global_best_weekly"
        case chineseBest = "tv_chinese_best_weekly"
        case weeklyMovies = "movie_weekly_best"
        case top250 = "movie_top250"
        case americanTV = "tv_american"
        case koreanTV = "tv_korean"
        case japaneseTV = "tv_japanese"
        case domesticTV = "tv_domestic"
        case animationTV = "tv_animation"
        case documentary = "tv_documentary"
    }

    @Published public private(set) var bangumiWeek: BangumiCalendarWeek?
    @Published public private(set) var shelfItems: [DiscoverShelfKind: [DiscoverItem]] = [:]
    @Published public private(set) var heroItems: [DiscoverItem] = []
    @Published public private(set) var isLoading: Bool = false
    @Published public private(set) var lastError: String?

    private let session: URLSession
    private let cacheDirectory: URL
    private let cacheTTL: TimeInterval = 7200 // 2 hours SWR
    private let freshSkipWindow: TimeInterval = 1800 // 30 min: skip redundant network storm on reopen
    private var loadGeneration: Int = 0
    private var activeTokenFingerprint: String = ""
    private var lastCompletedLoadAt: Date?
    private var snapshotTask: Task<Void, Never>?
    private var activeLoadTask: Task<Void, Never>?
    private var activeLoadKey: String = ""
    private var heroEnrichTask: Task<Void, Never>?

    private struct FastSnapshotEnvelope: Codable, Sendable {
        let savedAt: Date
        let tokenFingerprint: String
        let bangumiWeek: BangumiCalendarWeek?
        let shelfItems: [String: [DiscoverItem]]
    }

    public init(session: URLSession? = nil, cacheDirectory: URL? = nil) {
        if let session {
            self.session = session
        } else {
            let cfg = URLSessionConfiguration.default
            cfg.timeoutIntervalForRequest = 8
            cfg.timeoutIntervalForResource = 18
            cfg.waitsForConnectivity = false
            cfg.httpMaximumConnectionsPerHost = 6
            self.session = URLSession(configuration: cfg)
        }

        if let cacheDirectory {
            self.cacheDirectory = cacheDirectory
        } else {
            let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.cacheDirectory = caches.appendingPathComponent("LgerkinoDiscover", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: self.cacheDirectory, withIntermediateDirectories: true)
    }

    private func hydrateFastSnapshotIfNeeded() {
        guard snapshotTask == nil else { return }
        let snapURL = cacheDirectory.appendingPathComponent("discover_snapshot_v2.json")
        let skipWindow = freshSkipWindow
        // Decode snapshot off-main-thread so cold launch never stalls the UI thread on large JSON
        snapshotTask = Task.detached(priority: .userInitiated) { [weak self] in
            guard let data = try? Data(contentsOf: snapURL),
                  let snap = try? JSONDecoder().decode(FastSnapshotEnvelope.self, from: data) else {
                return
            }
            guard Date().timeIntervalSince(snap.savedAt) <= 48 * 3600 else { return }
            var mapped: [DiscoverShelfKind: [DiscoverItem]] = [:]
            for (raw, items) in snap.shelfItems where !items.isEmpty {
                if let kind = DiscoverShelfKind(rawValue: raw) {
                    mapped[kind] = items
                }
            }
            // Dynamically recompute `todayAnime` against current `Date()` so crossing midnight refreshes immediately!
            if let week = snap.bangumiWeek, let freshToday = week.today(now: Date()), !freshToday.items.isEmpty {
                mapped[.todayAnime] = freshToday.items
            }
            if (mapped[.todaySeries] ?? []).isEmpty, let hotSeries = mapped[.doubanHotSeries] {
                mapped[.todaySeries] = hotSeries
            }
            await MainActor.run { [weak self] in
                guard let self, self.shelfItems.isEmpty,
                      self.activeTokenFingerprint.isEmpty || self.activeTokenFingerprint == snap.tokenFingerprint else { return }
                if let week = snap.bangumiWeek {
                    self.bangumiWeek = week
                }
                if !mapped.isEmpty {
                    self.shelfItems = mapped
                    self.activeTokenFingerprint = snap.tokenFingerprint
                    if Date().timeIntervalSince(snap.savedAt) < skipWindow {
                        self.lastCompletedLoadAt = snap.savedAt
                    }
                    self.rebuildHeroItems()
                    self.prewarmHeroPosters()
                }
            }
        }
    }

    private func persistFastSnapshot(tokenFingerprint: String) {
        guard !shelfItems.isEmpty || bangumiWeek != nil else { return }
        var rawDict: [String: [DiscoverItem]] = [:]
        for (kind, items) in shelfItems where !items.isEmpty {
            rawDict[kind.rawValue] = items
        }
        let env = FastSnapshotEnvelope(
            savedAt: Date(),
            tokenFingerprint: tokenFingerprint,
            bangumiWeek: bangumiWeek,
            shelfItems: rawDict
        )
        let url = cacheDirectory.appendingPathComponent("discover_snapshot_v2.json")
        Task.detached(priority: .utility) {
            if let data = try? JSONEncoder().encode(env) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    private func prewarmHeroPosters() {
        #if canImport(UIKit)
        let urls = heroItems.prefix(4).compactMap { item -> String? in
            let url = item.backdropURL?.isEmpty == false ? item.backdropURL : item.posterURL
            return (url?.isEmpty == false) ? url : nil
        }
        KinoImageCache.shared.prefetch(urls: urls, maxPixelSize: 640)
        #endif
    }

    // MARK: - Full Catalog Load (SWR Cache + Two-Wave Batched Fetch)

    public func loadAll(
        tmdbToken: String = "",
        forceRefresh: Bool = false,
        omdbApiKey: String = "",
        mdblistApiKey: String = "",
        baseURL: String = "",
        imageBaseURL: String = ""
    ) async {
        let cleanToken = TMDBMetadataClient.sanitizeToken(tmdbToken)
        let tokenFingerprint = Self.shortHash("\(cleanToken)|\(baseURL)|\(imageBaseURL)")
        let hadPreviousFingerprint = !activeTokenFingerprint.isEmpty
        let tokenChanged = hadPreviousFingerprint && activeTokenFingerprint != tokenFingerprint
        let force = forceRefresh || tokenChanged
        activeTokenFingerprint = tokenFingerprint

        // Coalesce concurrent non-forced loads (e.g. AppContainer warm-up + DiscoverView.task)
        // so switching from Music -> Cinema never cancels a healthy in-flight load.
        if !force, let existing = activeLoadTask, activeLoadKey == tokenFingerprint {
            await existing.value
            return
        }

        if !force, hasFreshCatalog(hasTMDB: !cleanToken.isEmpty) { return }

        // Run network work in an unstructured Task owned by DiscoverCatalogService so SwiftUI
        // view re-renders / mode transitions never cancel the load with URLError -999.
        if force { lastCompletedLoadAt = nil }
        activeLoadTask?.cancel()
        heroEnrichTask?.cancel()
        loadGeneration &+= 1
        let generation = loadGeneration
        activeLoadKey = tokenFingerprint
        isLoading = shelfItems.isEmpty
        lastError = nil

        let urlSession = self.session
        let effectiveBase = baseURL.isEmpty ? nil : baseURL
        let effectiveImageBase = imageBaseURL.isEmpty ? nil : imageBaseURL

        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.loadGeneration == generation {
                    self.activeLoadTask = nil
                    self.isLoading = false
                }
            }

            // Register the owner before the first suspension. Re-entrancy during disk reads
            // must join this task instead of starting another refresh and cancelling the first.
            if !force {
                // Other startup tabs do not need a catalog decode or poster prefetch.
                if self.shelfItems.isEmpty { self.hydrateFastSnapshotIfNeeded() }
                await self.snapshotTask?.value
                guard !Task.isCancelled, self.loadGeneration == generation else { return }
                if self.hasFreshCatalog(hasTMDB: !cleanToken.isEmpty) { return }
                let fresh = await self.hydrateFromDiskCacheIfEmpty(tokenFingerprint: tokenFingerprint, hasTMDB: !cleanToken.isEmpty)
                guard !Task.isCancelled, self.loadGeneration == generation else { return }
                if fresh && !self.shelfItems.isEmpty {
                    self.lastCompletedLoadAt = Date()
                    return
                }
            }

            // Wave 1: Progressive streaming commits (as each shelf arrives, commit immediately instead of stalling on the slowest endpoint!)
            await self.streamWave1(
                generation: generation,
                session: urlSession,
                cleanToken: cleanToken,
                tokenFingerprint: tokenFingerprint,
                baseURL: effectiveBase,
                imageBaseURL: effectiveImageBase
            )
            guard !Task.isCancelled, self.loadGeneration == generation else { return }
            self.isLoading = false
            self.persistFastSnapshot(tokenFingerprint: tokenFingerprint)
            self.prewarmHeroPosters()

            // Wave 2: Extended Douban & TMDB streaming/chart shelves (bounded concurrency, batched commit)
            let wave2Shelves = await self.fetchWave2(
                generation: generation,
                session: urlSession,
                cleanToken: cleanToken,
                tokenFingerprint: tokenFingerprint,
                baseURL: effectiveBase,
                imageBaseURL: effectiveImageBase
            )
            guard !Task.isCancelled, self.loadGeneration == generation else { return }
            self.applyBatch(week: nil, shelves: wave2Shelves)

            if self.shelfItems.isEmpty && self.bangumiWeek == nil {
                // Never poison lastCompletedLoadAt on total failure so next revisit retries immediately.
                self.lastCompletedLoadAt = nil
                self.lastError = "片单加载失败，请下拉刷新或检查网络"
            } else {
                self.lastCompletedLoadAt = Date()
                self.lastError = nil
                self.persistFastSnapshot(tokenFingerprint: tokenFingerprint)
            }

            // Low-priority background hero rating & official TMDB transparent ClearLogo enrichment
            // (never blocks Discover first paint or 120Hz scrolling).
            let needsEnrich = !omdbApiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !mdblistApiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !cleanToken.isEmpty
            if needsEnrich, !self.heroItems.isEmpty {
                let itemsSnapshot = self.heroItems
                self.heroEnrichTask = Task.detached(priority: .utility) { [weak self] in
                    guard let self else { return }
                    var updated = itemsSnapshot
                    var changed = false
                    for index in itemsSnapshot.indices {
                        guard !Task.isCancelled else { return }
                        var current = itemsSnapshot[index]
                        let needsRatingEnrich = !(current.tmdbId != nil
                            && current.backdropURL != nil
                            && current.ratings?.tmdb != nil
                            && omdbApiKey.isEmpty
                            && mdblistApiKey.isEmpty)
                        if needsRatingEnrich {
                            let enriched = await MultiPlatformRatingsAggregator.shared.enrich(
                                item: current,
                                tmdbToken: cleanToken,
                                omdbKey: omdbApiKey,
                                mdblistKey: mdblistApiKey,
                                baseURL: baseURL,
                                imageBaseURL: imageBaseURL
                            )
                            if enriched != current {
                                current = enriched
                                changed = true
                            }
                        }

                        // Fetch official transparent PNG ClearLogo from TMDB `images -> logos` for Hero posters.
                        if (current.logoURL ?? "").isEmpty,
                           !cleanToken.isEmpty,
                           let tmdbId = current.tmdbId {
                            if let logo = await TMDBMetadataClient.fetchPreferredLogoURL(
                                tmdbId: tmdbId,
                                mediaType: current.mediaType,
                                token: cleanToken,
                                baseURL: effectiveBase,
                                imageBaseURL: effectiveImageBase,
                                session: urlSession
                            ), !logo.isEmpty {
                                current = current.replacing(logoURL: logo)
                                changed = true
                                #if canImport(UIKit)
                                KinoImageCache.shared.prefetch(urls: [logo], maxPixelSize: 720)
                                #endif
                            }
                        }

                        updated[index] = current
                    }
                    guard changed, !Task.isCancelled else { return }
                    await MainActor.run {
                        guard self.loadGeneration == generation else { return }
                        self.heroItems = updated
                        self.persistFastSnapshot(tokenFingerprint: tokenFingerprint)
                    }
                }
            }
        }
        activeLoadTask = task
        await task.value
    }

    private func hasFreshCatalog(hasTMDB: Bool) -> Bool {
        guard let lastCompletedLoadAt, !shelfItems.isEmpty else { return false }
        return Date().timeIntervalSince(lastCompletedLoadAt) < freshSkipWindow
            && (!hasTMDB || shelfItems[.tmdbTrending] != nil)
    }

    private func applyBatch(week: BangumiCalendarWeek?, shelves: [DiscoverShelfKind: [DiscoverItem]]) {
        var didChange = false
        if let week {
            self.bangumiWeek = week
            didChange = true
        }
        if !shelves.isEmpty {
            var next = self.shelfItems
            for (shelf, items) in shelves where !items.isEmpty && next[shelf] != items {
                next[shelf] = items
                didChange = true
            }
            if (next[.todaySeries] ?? []).isEmpty, let hotSeries = next[.doubanHotSeries] {
                next[.todaySeries] = hotSeries
            }
            if didChange { self.shelfItems = next }
        }
        let heroSources: [DiscoverShelfKind] = [.tmdbTrending, .tmdbNowPlaying, .doubanHotMovies, .doubanHotSeries, .todayAnime]
        if didChange && heroSources.contains(where: { shelves[$0] != nil }) {
            self.rebuildHeroItems()
        }
    }

    private func streamWave1(
        generation: Int,
        session urlSession: URLSession,
        cleanToken: String,
        tokenFingerprint: String,
        baseURL: String?,
        imageBaseURL: String?
    ) async {
        enum Wave1Outcome: Sendable {
            case flush
            case bangumi(BangumiCalendarWeek)
            case shelf(DiscoverShelfKind, [DiscoverItem])
        }

        let coreDouban: [(DoubanFeed, DiscoverShelfKind)] = [
            (.movies, .doubanHotMovies),
            (.television, .doubanHotSeries),
            (.showing, .doubanShowing),
            (.globalBest, .doubanGlobalBest)
        ]

        await withTaskGroup(of: Wave1Outcome?.self) { group in
            group.addTask { [self] in
                guard let week = try? await Self.fetchBangumiCalendar(session: urlSession) else { return nil }
                self.saveDiskCache(week, key: "bgm_calendar")
                return .bangumi(week)
            }

            for (feed, shelf) in coreDouban {
                group.addTask { [self] in
                    guard let items = try? await Self.fetchDoubanCollection(feed: feed, start: 0, count: 24, session: urlSession),
                          !items.isEmpty else { return nil }
                    self.saveDiskCache(items, key: "douban_\(feed.rawValue)")
                    return .shelf(shelf, items)
                }
            }

            if !cleanToken.isEmpty {
                group.addTask { [self] in
                    guard let trending = try? await TMDBMetadataClient.fetchTrending(
                        token: cleanToken, baseURL: baseURL, imageBaseURL: imageBaseURL, session: urlSession
                    ), !trending.isEmpty else { return nil }
                    self.saveDiskCache(trending, key: "tmdb_trending_\(tokenFingerprint)")
                    return .shelf(.tmdbTrending, trending)
                }
                group.addTask { [self] in
                    guard let airing = try? await TMDBMetadataClient.fetchAiringToday(
                        token: cleanToken, baseURL: baseURL, imageBaseURL: imageBaseURL, session: urlSession
                    ), !airing.isEmpty else { return nil }
                    self.saveDiskCache(airing, key: "tmdb_airing_today_\(tokenFingerprint)")
                    return .shelf(.todaySeries, airing)
                }
                group.addTask { [self] in
                    guard let nowPlaying = try? await TMDBMetadataClient.fetchNowPlayingMovies(
                        token: cleanToken, baseURL: baseURL, imageBaseURL: imageBaseURL, session: urlSession
                    ), !nowPlaying.isEmpty else { return nil }
                    self.saveDiskCache(nowPlaying, key: "tmdb_now_playing_\(tokenFingerprint)")
                    return .shelf(.tmdbNowPlaying, nowPlaying)
                }
            }

            // Paint the first available shelf immediately and batch subsequent results.
            var pendingWeek: BangumiCalendarWeek?
            var pendingShelves: [DiscoverShelfKind: [DiscoverItem]] = [:]
            var flushScheduled = false

            while let outcome = await group.next() {
                guard !Task.isCancelled, self.loadGeneration == generation else { group.cancelAll(); break }
                var outcomeIsFlush = false
                switch outcome {
                case .flush:
                    outcomeIsFlush = true
                    flushScheduled = false
                case .bangumi(let week):
                    pendingWeek = week
                    if let today = week.today(now: Date()) {
                        pendingShelves[.todayAnime] = today.items
                    }
                case .shelf(let shelf, let items):
                    pendingShelves[shelf] = items
                case nil:
                    continue
                }
                // A timer flushes the second fast response even when the next site stalls.
                if self.shelfItems.isEmpty || outcomeIsFlush {
                    self.applyBatch(week: pendingWeek, shelves: pendingShelves)
                    if self.isLoading { self.isLoading = false }
                    pendingWeek = nil
                    pendingShelves.removeAll(keepingCapacity: true)
                } else if !flushScheduled {
                    flushScheduled = true
                    group.addTask {
                        try? await Task.sleep(nanoseconds: 80_000_000)
                        return .flush
                    }
                }
            }
            if self.loadGeneration == generation && (pendingWeek != nil || !pendingShelves.isEmpty) {
                self.applyBatch(week: pendingWeek, shelves: pendingShelves)
                self.isLoading = false
            }
        }
    }

    private nonisolated func fetchWave2(
        generation: Int,
        session urlSession: URLSession,
        cleanToken: String,
        tokenFingerprint: String,
        baseURL: String?,
        imageBaseURL: String?
    ) async -> [DiscoverShelfKind: [DiscoverItem]] {
        typealias FetchJob = @Sendable () async -> (DiscoverShelfKind, [DiscoverItem])?
        var jobs: [FetchJob] = []

        let extendedDouban: [(DoubanFeed, DiscoverShelfKind)] = [
            (.domesticTV, .chineseHitSeries),
            (.animationTV, .chineseDonghua),
            (.weeklyMovies, .doubanWeeklyMovies),
            (.chineseBest, .doubanChineseBest),
            (.americanTV, .doubanAmericanTV),
            (.koreanTV, .doubanKoreanTV),
            (.japaneseTV, .doubanJapaneseTV),
            (.variety, .doubanHotVariety),
            (.documentary, .doubanDocumentary),
            (.top250, .doubanTop250)
        ]

        for (feed, shelf) in extendedDouban {
            jobs.append { [self] in
                guard let items = try? await Self.fetchDoubanCollection(feed: feed, start: 0, count: 20, session: urlSession),
                      !items.isEmpty else { return nil }
                self.saveDiskCache(items, key: "douban_\(feed.rawValue)")
                return (shelf, items)
            }
        }

        // Bilibili Guochuang / Bangumi hot ranking (works out-of-the-box without TMDB token)
        jobs.append { [self] in
            let items = await Self.fetchBilibiliGuochuangRanking(session: urlSession)
            guard !items.isEmpty else { return nil }
            self.saveDiskCache(items, key: "bili_guochuang_rank")
            return (.bilibiliGuochuang, items)
        }

        if !cleanToken.isEmpty {
            jobs.append { [self] in
                guard let items = try? await TMDBMetadataClient.fetchDiscoverTV(
                    networkIds: "213", token: cleanToken, baseURL: baseURL, imageBaseURL: imageBaseURL, session: urlSession
                ), !items.isEmpty else { return nil }
                self.saveDiskCache(items, key: "tmdb_netflix_\(tokenFingerprint)")
                return (.tmdbNetflix, items)
            }
            jobs.append { [self] in
                guard let items = try? await TMDBMetadataClient.fetchDiscoverTV(
                    networkIds: "49|3186", token: cleanToken, baseURL: baseURL, imageBaseURL: imageBaseURL, session: urlSession
                ), !items.isEmpty else { return nil }
                self.saveDiskCache(items, key: "tmdb_hbo_\(tokenFingerprint)")
                return (.tmdbHBO, items)
            }
            jobs.append { [self] in
                guard let items = try? await TMDBMetadataClient.fetchDiscoverTV(
                    networkIds: "2552", token: cleanToken, baseURL: baseURL, imageBaseURL: imageBaseURL, session: urlSession
                ), !items.isEmpty else { return nil }
                self.saveDiskCache(items, key: "tmdb_appletv_\(tokenFingerprint)")
                return (.tmdbAppleTV, items)
            }
            jobs.append { [self] in
                guard let items = try? await TMDBMetadataClient.fetchDiscoverTV(
                    networkIds: "2739", token: cleanToken, baseURL: baseURL, imageBaseURL: imageBaseURL, session: urlSession
                ), !items.isEmpty else { return nil }
                self.saveDiskCache(items, key: "tmdb_disneyplus_\(tokenFingerprint)")
                return (.tmdbDisneyPlus, items)
            }
            jobs.append { [self] in
                guard let items = try? await TMDBMetadataClient.fetchDiscoverTV(
                    networkIds: "1024", token: cleanToken, baseURL: baseURL, imageBaseURL: imageBaseURL, session: urlSession
                ), !items.isEmpty else { return nil }
                self.saveDiskCache(items, key: "tmdb_primevideo_\(tokenFingerprint)")
                return (.tmdbPrimeVideo, items)
            }
            jobs.append { [self] in
                guard let items = try? await TMDBMetadataClient.fetchUpcomingMovies(
                    token: cleanToken, baseURL: baseURL, imageBaseURL: imageBaseURL, session: urlSession
                ), !items.isEmpty else { return nil }
                self.saveDiskCache(items, key: "tmdb_upcoming_\(tokenFingerprint)")
                return (.tmdbUpcoming, items)
            }
            jobs.append { [self] in
                guard let items = try? await TMDBMetadataClient.fetchTopRatedMovies(
                    token: cleanToken, baseURL: baseURL, imageBaseURL: imageBaseURL, session: urlSession
                ), !items.isEmpty else { return nil }
                self.saveDiskCache(items, key: "tmdb_top_movies_\(tokenFingerprint)")
                return (.tmdbTopRatedMovies, items)
            }
            jobs.append { [self] in
                guard let items = try? await TMDBMetadataClient.fetchTopRatedTV(
                    token: cleanToken, baseURL: baseURL, imageBaseURL: imageBaseURL, session: urlSession
                ), !items.isEmpty else { return nil }
                self.saveDiskCache(items, key: "tmdb_top_tv_\(tokenFingerprint)")
                return (.tmdbTopRatedTV, items)
            }
        }

        // Bounded concurrency (4 at a time) so extended feeds never starve image downloads or saturate CPU
        let maxConcurrent = 4
        var result: [DiscoverShelfKind: [DiscoverItem]] = [:]
        var publishedAt = Date()
        await withTaskGroup(of: (DiscoverShelfKind, [DiscoverItem])?.self) { group in
            var nextIndex = 0
            while nextIndex < min(maxConcurrent, jobs.count) {
                let job = jobs[nextIndex]
                nextIndex += 1
                group.addTask { await job() }
            }
            for await pair in group {
                guard !Task.isCancelled else { group.cancelAll(); break }
                if let (shelf, items) = pair {
                    result[shelf] = items
                    if result.count >= 4 || Date().timeIntervalSince(publishedAt) >= 0.25 {
                        let batch = result
                        result.removeAll(keepingCapacity: true)
                        publishedAt = Date()
                        await MainActor.run {
                            guard self.loadGeneration == generation else { return }
                            self.applyBatch(week: nil, shelves: batch)
                        }
                    }
                }
                if nextIndex < jobs.count {
                    let job = jobs[nextIndex]
                    nextIndex += 1
                    group.addTask { await job() }
                }
            }
        }
        return result
    }

    private func rebuildHeroItems() {
        var candidates: [DiscoverItem] = []
        var seenTitles = Set<String>()

        func appendUnique(_ list: [DiscoverItem]?, limit: Int) {
            guard let list else { return }
            var added = 0
            for item in list {
                guard !item.posterURL.isEmpty else { continue }
                let norm = VodSourceAggregator.normalizeTitle(item.title)
                let key = norm.isEmpty ? item.id : norm
                guard seenTitles.insert(key).inserted else { continue }
                candidates.append(item)
                added += 1
                if added >= limit { break }
            }
        }

        // Prioritize TMDB Trending & Now Playing (rich backdrops) -> Douban Hot Movies -> Douban Hot Series -> Today's Top Anime
        appendUnique(shelfItems[.tmdbTrending], limit: 3)
        appendUnique(shelfItems[.tmdbNowPlaying], limit: 2)
        appendUnique(shelfItems[.doubanHotMovies], limit: 2)
        appendUnique(shelfItems[.doubanHotSeries], limit: 2)
        appendUnique(shelfItems[.todayAnime], limit: 1)

        let nextHero = Array(candidates.prefix(8))
        if nextHero.map(\.id) != heroItems.map(\.id) || heroItems.isEmpty {
            heroItems = nextHero
        }
    }

    // MARK: - Discover Search & Detail Fetching

    public nonisolated static func fetchBilibiliGuochuangRanking(session: URLSession) async -> [DiscoverItem] {
        // Bilibili PGC rank list: season_type 4 = Guochuang, fallback 1 = Anime
        for seasonType in [4, 1] {
            guard let url = URL(string: "https://api.bilibili.com/pgc/web/rank/list?day=3&season_type=\(seasonType)") else { continue }
            var req = URLRequest(url: url, timeoutInterval: 8)
            req.setValue("https://www.bilibili.com/", forHTTPHeaderField: "Referer")
            req.setValue(TVBoxClient.defaultUserAgent, forHTTPHeaderField: "User-Agent")
            guard let (data, resp) = try? await session.data(for: req),
                  (resp as? HTTPURLResponse)?.statusCode == 200,
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let result = root["result"] as? [String: Any],
                  let list = result["list"] as? [[String: Any]], !list.isEmpty else {
                continue
            }
            let mapped: [DiscoverItem] = list.prefix(24).compactMap { row in
                let title = ((row["title"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !title.isEmpty else { return nil }
                let seasonId = (row["season_id"] as? NSNumber)?.intValue ?? abs(title.hashValue)
                let cover = ((row["cover"] as? String) ?? "").replacingOccurrences(of: "http://", with: "https://")
                let newEp = (row["new_ep"] as? [String: Any])?["index_show"] as? String ?? ""
                let ratingVal = (row["rating"] as? String).flatMap(Double.init)
                let badge = (row["badge"] as? String) ?? ""
                let sub = [newEp, badge].filter { !$0.isEmpty }.joined(separator: " · ")
                return DiscoverItem(
                    id: "bili-pgc-\(seasonId)",
                    sourceKind: .bangumi,
                    mediaType: .anime,
                    title: title,
                    posterURL: cover,
                    genres: [seasonType == 4 ? "国创" : "番剧"],
                    subtitle: sub,
                    ratings: ratingVal.map { DiscoverExternalRatings(bangumi: .init(rating: $0, votes: 0)) }
                )
            }
            if !mapped.isEmpty { return mapped }
        }
        return []
    }

    // MARK: - Infinite Scroll Pagination, Streaming Hubs & Multi-Dimensional Catalog Explorer

    public func fetchCatalogPage(
        shelf: DiscoverShelfKind,
        page: Int,
        tmdbToken: String = "",
        baseURL: String = "",
        imageBaseURL: String = ""
    ) async -> [DiscoverItem] {
        let safePage = max(1, page)
        let cleanToken = TMDBMetadataClient.sanitizeToken(tmdbToken)
        let effectiveBase = baseURL.isEmpty ? nil : baseURL
        let effectiveImgBase = imageBaseURL.isEmpty ? nil : imageBaseURL
        let urlSession = self.session

        if let doubanFeed = Self.doubanFeed(for: shelf) {
            let pageSize = 20
            let start = (safePage - 1) * pageSize
            return (try? await Self.fetchDoubanCollection(feed: doubanFeed, start: start, count: pageSize, session: urlSession)) ?? []
        }

        if shelf == .bilibiliGuochuang {
            return safePage == 1 ? await Self.fetchBilibiliGuochuangRanking(session: urlSession) : []
        }

        guard !cleanToken.isEmpty else { return [] }
        switch shelf {
        case .tmdbTrending:
            return safePage == 1 ? ((try? await TMDBMetadataClient.fetchTrending(token: cleanToken, baseURL: effectiveBase, imageBaseURL: effectiveImgBase, session: urlSession)) ?? []) : []
        case .todaySeries:
            return safePage == 1 ? ((try? await TMDBMetadataClient.fetchAiringToday(token: cleanToken, baseURL: effectiveBase, imageBaseURL: effectiveImgBase, session: urlSession)) ?? []) : []
        case .tmdbNowPlaying:
            return (try? await TMDBMetadataClient.fetchNowPlayingMovies(token: cleanToken, page: safePage, baseURL: effectiveBase, imageBaseURL: effectiveImgBase, session: urlSession)) ?? []
        case .tmdbUpcoming:
            return (try? await TMDBMetadataClient.fetchUpcomingMovies(token: cleanToken, page: safePage, baseURL: effectiveBase, imageBaseURL: effectiveImgBase, session: urlSession)) ?? []
        case .tmdbTopRatedMovies:
            return (try? await TMDBMetadataClient.fetchTopRatedMovies(token: cleanToken, page: safePage, baseURL: effectiveBase, imageBaseURL: effectiveImgBase, session: urlSession)) ?? []
        case .tmdbTopRatedTV:
            return (try? await TMDBMetadataClient.fetchTopRatedTV(token: cleanToken, page: safePage, baseURL: effectiveBase, imageBaseURL: effectiveImgBase, session: urlSession)) ?? []
        case .tmdbNetflix:
            return (try? await TMDBMetadataClient.fetchDiscoverTV(networkIds: "213", token: cleanToken, page: safePage, baseURL: effectiveBase, imageBaseURL: effectiveImgBase, session: urlSession)) ?? []
        case .tmdbHBO:
            return (try? await TMDBMetadataClient.fetchDiscoverTV(networkIds: "49|3186", token: cleanToken, page: safePage, baseURL: effectiveBase, imageBaseURL: effectiveImgBase, session: urlSession)) ?? []
        case .tmdbAppleTV:
            return (try? await TMDBMetadataClient.fetchDiscoverTV(networkIds: "2552", token: cleanToken, page: safePage, baseURL: effectiveBase, imageBaseURL: effectiveImgBase, session: urlSession)) ?? []
        case .tmdbDisneyPlus:
            return (try? await TMDBMetadataClient.fetchDiscoverTV(networkIds: "2739", token: cleanToken, page: safePage, baseURL: effectiveBase, imageBaseURL: effectiveImgBase, session: urlSession)) ?? []
        case .tmdbPrimeVideo:
            return (try? await TMDBMetadataClient.fetchDiscoverTV(networkIds: "1024", token: cleanToken, page: safePage, baseURL: effectiveBase, imageBaseURL: effectiveImgBase, session: urlSession)) ?? []
        default:
            return []
        }
    }

    public func fetchHubPage(
        hub: StreamingBrandHub,
        page: Int,
        tmdbToken: String = "",
        baseURL: String = "",
        imageBaseURL: String = ""
    ) async -> [DiscoverItem] {
        let safePage = max(1, page)
        let cleanToken = TMDBMetadataClient.sanitizeToken(tmdbToken)
        let effectiveBase = baseURL.isEmpty ? nil : baseURL
        let effectiveImgBase = imageBaseURL.isEmpty ? nil : imageBaseURL
        if hub.id == "bilibili" {
            return safePage == 1 ? await Self.fetchBilibiliGuochuangRanking(session: session) : []
        }
        if !cleanToken.isEmpty, let netId = hub.tmdbNetworkId {
            let items = (try? await TMDBMetadataClient.fetchDiscoverTV(
                networkIds: String(netId),
                token: cleanToken,
                page: safePage,
                baseURL: effectiveBase,
                imageBaseURL: effectiveImgBase,
                session: session
            )) ?? []
            if !items.isEmpty { return items }
        }
        if let shelf = hub.shelfKind {
            let items = await fetchCatalogPage(shelf: shelf, page: safePage, tmdbToken: tmdbToken, baseURL: baseURL, imageBaseURL: imageBaseURL)
            if !items.isEmpty { return items }
            if safePage == 1 { return shelfItems[shelf] ?? [] }
        }
        return []
    }

    public func exploreCatalog(
        mediaType: DiscoverMediaType,
        filter: DiscoverCatalogFilter,
        page: Int = 1,
        tmdbToken: String = "",
        baseURL: String = "",
        imageBaseURL: String = ""
    ) async -> (items: [DiscoverItem], nextPage: Int?) {
        let cleanToken = TMDBMetadataClient.sanitizeToken(tmdbToken)
        if !cleanToken.isEmpty {
            if let items = try? await TMDBMetadataClient.fetchDiscoverCatalog(
                mediaType: mediaType,
                filter: filter,
                page: page,
                token: cleanToken,
                baseURL: baseURL.isEmpty ? nil : baseURL,
                imageBaseURL: imageBaseURL.isEmpty ? nil : imageBaseURL,
                session: session
            ) {
                return (items, items.isEmpty || page >= 500 ? nil : page + 1)
            }
        }
        // Fallback without TMDB token: filter & sort locally cached / paginated Douban collections
        let targetShelf: DiscoverShelfKind
        switch mediaType {
        case .movie:
            targetShelf = filter.sort == .rating ? .doubanTop250 : .doubanHotMovies
        case .tv:
            if filter.region == "华语" { targetShelf = .chineseHitSeries }
            else if filter.region == "美国" { targetShelf = .doubanAmericanTV }
            else if filter.region == "韩国" { targetShelf = .doubanKoreanTV }
            else if filter.region == "日本" { targetShelf = .doubanJapaneseTV }
            else if filter.genre == "纪录" { targetShelf = .doubanDocumentary }
            else { targetShelf = .doubanHotSeries }
        case .anime:
            targetShelf = .chineseDonghua
        }
        let scopedRegion = mediaType == .tv && ["华语", "美国", "韩国", "日本"].contains(filter.region ?? "")
        // A sparse local filter can skip entire pages. Bound each request and keep the raw cursor.
        for cursor in page..<(page + 3) {
            var items = await fetchCatalogPage(shelf: targetShelf, page: cursor, tmdbToken: tmdbToken, baseURL: baseURL, imageBaseURL: imageBaseURL)
            guard !Task.isCancelled else { return ([], nil) }
            if items.isEmpty && cursor == 1 { items = shelfItems[targetShelf] ?? [] }
            guard !items.isEmpty else { return ([], nil) }
            let matches = Self.filterLocal(items, by: filter, regionScoped: scopedRegion)
            if !matches.isEmpty || cursor == page + 2 { return (matches, cursor + 1) }
        }
        return ([], nil)
    }

    nonisolated static func filterLocal(_ input: [DiscoverItem], by filter: DiscoverCatalogFilter,
                                        regionScoped: Bool = false) -> [DiscoverItem] {
        var seen = Set<String>()
        var items = input.filter { seen.insert($0.id).inserted }
        if let region = filter.region, !regionScoped {
            let aliases: [String]
            switch region {
            case "华语": aliases = ["中国", "大陆", "香港", "台湾", "澳门", "华语"]
            case "欧洲": aliases = ["法国", "德国", "西班牙", "意大利", "欧洲"]
            default: aliases = [region]
            }
            items = items.filter { item in aliases.contains { item.subtitle.contains($0) } }
        }
        if let genre = filter.genre {
            items = items.filter { $0.genres.contains(where: { $0.contains(genre) }) || $0.subtitle.contains(genre) }
        }
        if let yr = filter.yearRange {
            items = items.filter { item in
                guard let y = item.year else { return false }
                switch yr {
                case "2026": return y == 2026
                case "2025": return y == 2025
                case "2024": return y == 2024
                case "2020s": return y >= 2020 && y <= 2029
                case "2010s": return y >= 2010 && y <= 2019
                case "经典": return y < 2010
                default: return true
                }
            }
        }
        if filter.sort == .rating {
            items.sort { ($0.ratings?.douban?.rating ?? $0.ratings?.tmdb?.rating ?? 0) > ($1.ratings?.douban?.rating ?? $1.ratings?.tmdb?.rating ?? 0) }
        } else if filter.sort == .newest {
            items.sort { ($0.year ?? 0) > ($1.year ?? 0) }
        }
        return items
    }

    private nonisolated static func doubanFeed(for shelf: DiscoverShelfKind) -> DoubanFeed? {
        switch shelf {
        case .doubanHotMovies: return .movies
        case .doubanHotSeries: return .television
        case .doubanShowing: return .showing
        case .doubanGlobalBest: return .globalBest
        case .doubanChineseBest: return .chineseBest
        case .doubanWeeklyMovies: return .weeklyMovies
        case .doubanTop250: return .top250
        case .doubanAmericanTV: return .americanTV
        case .doubanKoreanTV: return .koreanTV
        case .doubanJapaneseTV: return .japaneseTV
        case .doubanHotVariety: return .variety
        case .doubanDocumentary: return .documentary
        case .chineseHitSeries: return .domesticTV
        case .chineseDonghua: return .animationTV
        default: return nil
        }
    }

    public func searchCatalog(
        query: String,
        tmdbToken: String = "",
        baseURL: String = "",
        imageBaseURL: String = ""
    ) async -> [DiscoverItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        let urlSession = self.session
        async let doubanHits = (try? Self.searchDouban(query: trimmed, session: urlSession)) ?? []
        async let tmdbHits: [DiscoverItem] = {
            let tok = tmdbToken.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !tok.isEmpty else { return [] }
            return (try? await TMDBMetadataClient.searchMulti(
                query: trimmed,
                token: tok,
                baseURL: baseURL.isEmpty ? nil : baseURL,
                imageBaseURL: imageBaseURL.isEmpty ? nil : imageBaseURL,
                session: urlSession
            )) ?? []
        }()

        // Also filter cached Bangumi calendar titles locally for instant anime hits
        let localAnimeHits: [DiscoverItem] = (bangumiWeek?.days ?? []).flatMap(\.items).filter { item in
            item.title.localizedCaseInsensitiveContains(trimmed)
                || (item.originalTitle?.localizedCaseInsensitiveContains(trimmed) == true)
        }

        var merged: [DiscoverItem] = []
        var seen = Set<String>()
        for group in [await tmdbHits, await doubanHits, localAnimeHits] {
            for item in group {
                let key = "\(item.mediaType.rawValue)::\(VodSourceAggregator.normalizeTitle(item.title))"
                if seen.insert(key).inserted {
                    merged.append(item)
                }
            }
        }
        return merged
    }

    public func fetchDetailMetadata(
        for item: DiscoverItem,
        tmdbToken: String = "",
        omdbKey: String = "",
        mdblistKey: String = "",
        baseURL: String = "",
        imageBaseURL: String = ""
    ) async -> DiscoverDetailMetadata? {
        let cleanTMDB = TMDBMetadataClient.sanitizeToken(tmdbToken)
        let ratingState = Self.shortHash("\(cleanTMDB)|\(omdbKey)|\(mdblistKey)")
        let tmdbState = cleanTMDB.isEmpty ? 0 : 1
        let cacheKey = "detail_v2_\(item.id)_tmdb\(tmdbState)_rate\(ratingState)"
        if let cached: DiscoverDetailMetadata = loadDiskCache(key: cacheKey, maxAge: 86400) {
            return cached
        }

        let urlSession = self.session
        var resolvedItem = item
        if resolvedItem.tmdbId == nil, !cleanTMDB.isEmpty {
            if let matched = try? await TMDBMetadataClient.resolveTMDBIdentity(
                title: item.title,
                originalTitle: item.originalTitle,
                year: item.year,
                mediaType: item.mediaType,
                token: cleanTMDB,
                baseURL: baseURL.isEmpty ? nil : baseURL,
                imageBaseURL: imageBaseURL.isEmpty ? nil : imageBaseURL,
                session: urlSession
            ) {
                resolvedItem = item.replacing(
                    backdropURL: matched.backdropURL,
                    ratings: item.ratings,
                    tmdbId: matched.tmdbId
                )
            }
        }

        if let tmdbId = resolvedItem.tmdbId, !cleanTMDB.isEmpty {
            if let meta = try? await TMDBMetadataClient.fetchDetails(
                tmdbId: tmdbId,
                mediaType: resolvedItem.mediaType,
                token: cleanTMDB,
                omdbApiKey: omdbKey,
                existingRatings: resolvedItem.ratings,
                baseURL: baseURL.isEmpty ? nil : baseURL,
                imageBaseURL: imageBaseURL.isEmpty ? nil : imageBaseURL,
                session: urlSession
            ) {
                let merged = Self.merge(detail: meta, source: resolvedItem)
                let enriched = await MultiPlatformRatingsAggregator.shared.enrich(
                    detail: merged,
                    sourceItem: resolvedItem,
                    omdbKey: omdbKey,
                    mdblistKey: mdblistKey
                )
                saveDiskCache(enriched, key: cacheKey)
                return enriched
            }
        }

        switch resolvedItem.sourceKind {
        case .bangumi:
            if let bgmId = resolvedItem.bangumiId,
               let meta = try? await Self.fetchBangumiSubjectDetail(
                    id: bgmId,
                    fallbackItem: resolvedItem,
                    session: urlSession
               ) {
                let people = await Self.fetchBangumiCharactersAndCast(id: bgmId, session: urlSession)
                let withPeople = people.isEmpty ? meta : DiscoverDetailMetadata(
                    itemId: meta.itemId,
                    title: meta.title,
                    originalTitle: meta.originalTitle,
                    tagline: meta.tagline,
                    overview: meta.overview,
                    year: meta.year,
                    releaseDate: meta.releaseDate,
                    genres: meta.genres,
                    countries: meta.countries,
                    runtimeMinutes: meta.runtimeMinutes,
                    episodeCount: meta.episodeCount,
                    posterURL: meta.posterURL,
                    backdropURL: meta.backdropURL,
                    logoURL: meta.logoURL,
                    imdbId: meta.imdbId,
                    ratings: meta.ratings,
                    seasons: meta.seasons,
                    cast: people,
                    networks: meta.networks,
                    productionCompanies: meta.productionCompanies
                )
                let enriched = await MultiPlatformRatingsAggregator.shared.enrich(
                    detail: withPeople,
                    sourceItem: resolvedItem,
                    omdbKey: omdbKey,
                    mdblistKey: mdblistKey
                )
                saveDiskCache(enriched, key: cacheKey)
                return enriched
            }
        case .douban:
            if let doubanId = resolvedItem.doubanId,
               let meta = try? await Self.fetchDoubanDetail(
                    id: doubanId,
                    fallbackItem: resolvedItem,
                    session: urlSession
               ) {
                let enriched = await MultiPlatformRatingsAggregator.shared.enrich(
                    detail: meta,
                    sourceItem: resolvedItem,
                    omdbKey: omdbKey,
                    mdblistKey: mdblistKey
                )
                saveDiskCache(enriched, key: cacheKey)
                return enriched
            }
        case .tmdb:
            break
        }

        return nil
    }

    private nonisolated static func shortHash(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8))
            .prefix(6)
            .map { String(format: "%02x", $0) }
            .joined()
    }

    private nonisolated static func merge(
        detail: DiscoverDetailMetadata,
        source: DiscoverItem
    ) -> DiscoverDetailMetadata {
        let ratings = (source.ratings ?? DiscoverExternalRatings())
            .merged(with: detail.ratings)
        return DiscoverDetailMetadata(
            itemId: source.id,
            title: source.title.isEmpty ? detail.title : source.title,
            originalTitle: source.originalTitle ?? detail.originalTitle,
            tagline: detail.tagline,
            overview: detail.overview.isEmpty ? source.overview : detail.overview,
            year: source.year ?? detail.year,
            releaseDate: source.releaseDate ?? detail.releaseDate,
            genres: detail.genres.isEmpty ? source.genres : detail.genres,
            countries: detail.countries,
            runtimeMinutes: detail.runtimeMinutes,
            episodeCount: detail.episodeCount,
            posterURL: detail.posterURL ?? (source.posterURL.isEmpty ? nil : source.posterURL),
            backdropURL: detail.backdropURL,
            logoURL: detail.logoURL,
            imdbId: detail.imdbId ?? source.imdbId,
            ratings: ratings.hasValues ? ratings : nil,
            seasons: detail.seasons,
            cast: detail.cast,
            networks: detail.networks,
            productionCompanies: detail.productionCompanies,
            trailers: detail.trailers,
            recommendations: detail.recommendations
        )
    }

    // MARK: - Bangumi API

    public nonisolated static func fetchBangumiCalendar(session: URLSession = .shared) async throws -> BangumiCalendarWeek {
        guard let url = URL(string: "https://api.bgm.tv/calendar") else {
            throw URLError(.badURL)
        }
        var lastErr: Error = URLError(.cannotLoadFromNetwork)
        for attempt in 0..<2 {
            var request = URLRequest(url: url, timeoutInterval: 8)
            request.setValue("Lgerkino/2.7 (iOS; tvbox-client)", forHTTPHeaderField: "User-Agent")
            do {
                let (data, resp) = try await session.data(for: request)
                guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                    let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                    throw NSError(domain: "BangumiCatalog", code: code, userInfo: [NSLocalizedDescriptionKey: "Bangumi HTTP \(code)"])
                }
                return try decodeBangumiCalendar(data: data)
            } catch {
                lastErr = error
                if Task.isCancelled { throw error }
                if attempt == 0 {
                    try? await Task.sleep(nanoseconds: 350_000_000)
                }
            }
        }
        throw lastErr
    }

    public nonisolated static func decodeBangumiCalendar(data: Data, now: Date = Date()) throws -> BangumiCalendarWeek {
        guard let rows = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw URLError(.cannotParseResponse)
        }

        let todayWeekday = BangumiCalendarWeek.currentShanghaiWeekday(now: now)
        var days: [BangumiCalendarDay] = []

        for dayRow in rows {
            let weekdayObj = dayRow["weekday"] as? [String: Any]
            let wdId = (weekdayObj?["id"] as? NSNumber)?.intValue ?? 1
            let wdTitle = (weekdayObj?["cn"] as? String) ?? "星期\(wdId)"
            let rawItems = dayRow["items"] as? [[String: Any]] ?? []

            let items: [DiscoverItem] = rawItems.compactMap { row -> DiscoverItem? in
                guard let id = (row["id"] as? NSNumber)?.intValue else { return nil }
                let orig = ((row["name"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let cn = ((row["name_cn"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let title = cn.isEmpty ? orig : cn
                guard !title.isEmpty else { return nil }

                let images = row["images"] as? [String: Any]
                // Prefer `common` (~400px, ~9KB) over `large` (~250KB-2MB) for fast shelf loading;
                // Hero stage automatically upgrades `/pic/cover/c/` -> `/pic/cover/l/` when needed.
                let rawPoster = (images?["common"] as? String) ?? (images?["large"] as? String) ?? (images?["medium"] as? String) ?? ""
                let poster = upgradeToHTTPS(rawPoster)

                let ratingObj = row["rating"] as? [String: Any]
                let scoreVal = (ratingObj?["score"] as? NSNumber)?.doubleValue ?? 0
                let totalVotes = (ratingObj?["total"] as? NSNumber)?.intValue ?? 0
                let ratings: DiscoverExternalRatings? = scoreVal > 0
                    ? DiscoverExternalRatings(bangumi: DiscoverExternalRatings.Score(rating: scoreVal, votes: totalVotes))
                    : nil

                let airDate = row["air_date"] as? String
                let year = airDate.flatMap { Int($0.prefix(4)) }
                let summary = (row["summary"] as? String) ?? ""
                let collection = row["collection"] as? [String: Any]
                let doing = (collection?["doing"] as? NSNumber)?.intValue ?? 0

                let isToday = (wdId == todayWeekday)
                let timeLabel = isToday ? "今日放送" : wdTitle

                return DiscoverItem(
                    id: "bgm:\(id)",
                    sourceKind: .bangumi,
                    mediaType: .anime,
                    title: title,
                    originalTitle: orig.isEmpty || orig == title ? nil : orig,
                    year: year,
                    releaseDate: airDate,
                    overview: summary,
                    posterURL: poster,
                    genres: ["番剧"],
                    subtitle: doing > 0 ? "\(doing) 人在看" : wdTitle,
                    ratings: ratings,
                    airWeekday: wdId,
                    airTimeLabel: timeLabel,
                    isAiringSoon: isToday,
                    bangumiId: id
                )
            }

            // Sort items with covers and higher popularity/score first
            let sortedItems = items.sorted { lhs, rhs in
                if lhs.posterURL.isEmpty != rhs.posterURL.isEmpty {
                    return !lhs.posterURL.isEmpty
                }
                let lScore = lhs.ratings?.bangumi?.rating ?? 0
                let rScore = rhs.ratings?.bangumi?.rating ?? 0
                if abs(lScore - rScore) > 0.05 {
                    return lScore > rScore
                }
                return lhs.title < rhs.title
            }
            days.append(BangumiCalendarDay(weekday: wdId, weekdayTitle: wdTitle, items: sortedItems))
        }

        days.sort { $0.weekday < $1.weekday }
        return BangumiCalendarWeek(fetchedAt: now, days: days)
    }

    public nonisolated static func fetchBangumiSubjectDetail(
        id: Int,
        fallbackItem: DiscoverItem,
        session: URLSession = .shared
    ) async throws -> DiscoverDetailMetadata {
        guard let url = URL(string: "https://api.bgm.tv/v0/subjects/\(id)") else {
            throw URLError(.badURL)
        }
        var request = URLRequest(url: url, timeoutInterval: 12)
        request.setValue("Lgerkino/2.1 (iOS; tvbox-client)", forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await session.data(for: request)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw URLError(.badServerResponse)
        }

        let cn = ((root["name_cn"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let orig = ((root["name"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let title = cn.isEmpty ? (orig.isEmpty ? fallbackItem.title : orig) : cn
        let summary = ((root["summary"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let eps = (root["eps"] as? NSNumber)?.intValue ?? (root["total_episodes"] as? NSNumber)?.intValue
        let airDate = (root["date"] as? String) ?? fallbackItem.releaseDate
        let year = airDate.flatMap { Int($0.prefix(4)) } ?? fallbackItem.year

        let images = root["images"] as? [String: Any]
        let poster = upgradeToHTTPS((images?["large"] as? String) ?? fallbackItem.posterURL)

        let ratingObj = root["rating"] as? [String: Any]
        let scoreVal = (ratingObj?["score"] as? NSNumber)?.doubleValue ?? fallbackItem.ratings?.bangumi?.rating ?? 0
        let totalVotes = (ratingObj?["total"] as? NSNumber)?.intValue ?? fallbackItem.ratings?.bangumi?.votes ?? 0
        let ratings = scoreVal > 0
            ? DiscoverExternalRatings(bangumi: DiscoverExternalRatings.Score(rating: scoreVal, votes: totalVotes))
            : fallbackItem.ratings

        let tags = (root["tags"] as? [[String: Any]])?.prefix(5).compactMap { $0["name"] as? String } ?? fallbackItem.genres

        return DiscoverDetailMetadata(
            itemId: fallbackItem.id,
            title: title,
            originalTitle: orig.isEmpty || orig == title ? fallbackItem.originalTitle : orig,
            overview: summary.isEmpty ? fallbackItem.overview : summary,
            year: year,
            releaseDate: airDate,
            genres: tags.isEmpty ? ["番剧"] : tags,
            countries: ["日本"],
            episodeCount: (eps ?? 0) > 0 ? eps : nil,
            posterURL: poster,
            ratings: ratings
        )
    }

    public nonisolated static func fetchBangumiCharactersAndCast(
        id: Int,
        session: URLSession = .shared
    ) async -> [DiscoverPerson] {
        guard let url = URL(string: "https://api.bgm.tv/v0/subjects/\(id)/characters") else {
            return []
        }
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue("Lgerkino/2.5 (iOS; metadata-enrichment)", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return []
        }

        return rows.prefix(20).compactMap { row -> DiscoverPerson? in
            guard let name = (row["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !name.isEmpty else {
                return nil
            }
            let characterID = (row["id"] as? NSNumber)?.stringValue ?? name
            let relation = (row["relation"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let characterImage = ((row["images"] as? [String: Any])?["large"] as? String)
                ?? ((row["images"] as? [String: Any])?["common"] as? String)
            let actors = row["actors"] as? [[String: Any]] ?? []
            let actorNames = actors.compactMap { $0["name"] as? String }.filter { !$0.isEmpty }
            let actorImage = actors.compactMap { actor -> String? in
                let images = actor["images"] as? [String: Any]
                return (images?["large"] as? String) ?? (images?["common"] as? String)
            }.first
            var roleParts: [String] = []
            if let relation, !relation.isEmpty { roleParts.append(relation) }
            if !actorNames.isEmpty { roleParts.append("CV " + actorNames.prefix(3).joined(separator: " / ")) }
            return DiscoverPerson(
                id: "bgm-c-\(characterID)",
                name: name,
                role: roleParts.isEmpty ? "角色" : roleParts.joined(separator: " · "),
                avatarURL: upgradeToHTTPS(characterImage ?? actorImage ?? "")
            )
        }
    }

    // MARK: - Douban Rexxar Catalog API

    public nonisolated static func fetchDoubanCollection(
        feed: DoubanFeed,
        start: Int = 0,
        count: Int = 24,
        session: URLSession = .shared
    ) async throws -> [DiscoverItem] {
        var comps = URLComponents(string: "https://m.douban.com/rexxar/api/v2/subject_collection/\(feed.rawValue)/items")!
        comps.queryItems = [
            URLQueryItem(name: "start", value: String(start)),
            URLQueryItem(name: "count", value: String(count))
        ]
        guard let url = comps.url else { throw URLError(.badURL) }
        var lastErr: Error = URLError(.cannotLoadFromNetwork)
        for attempt in 0..<2 {
            var request = URLRequest(url: url, timeoutInterval: 8)
            request.setValue("https://m.douban.com/movie/", forHTTPHeaderField: "Referer")
            request.setValue(TVBoxClient.defaultUserAgent, forHTTPHeaderField: "User-Agent")
            do {
                let (data, resp) = try await session.data(for: request)
                guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                    let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                    throw NSError(domain: "DoubanCatalog", code: code, userInfo: [NSLocalizedDescriptionKey: "Douban HTTP \(code)"])
                }
                return try decodeDoubanCollection(data: data)
            } catch {
                lastErr = error
                if Task.isCancelled { throw error }
                if attempt == 0 {
                    try? await Task.sleep(nanoseconds: 350_000_000)
                }
            }
        }
        throw lastErr
    }

    public nonisolated static func decodeDoubanCollection(data: Data) throws -> [DiscoverItem] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rows = root["subject_collection_items"] as? [[String: Any]] else {
            throw URLError(.cannotParseResponse)
        }

        var seen = Set<String>()
        return rows.compactMap { row -> DiscoverItem? in
            let id = (row["id"] as? String) ?? (row["id"] as? NSNumber)?.stringValue ?? ""
            guard !id.isEmpty, seen.insert(id).inserted else { return nil }
            let title = ((row["title"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { return nil }

            let kind = ((row["type"] as? String) ?? "").lowercased()
            guard kind == "movie" || kind == "tv" else { return nil }
            let mediaType: DiscoverMediaType = (kind == "movie") ? .movie : .tv

            let pic = row["pic"] as? [String: Any]
            let cover = row["cover"] as? [String: Any]
            // Prefer lighter `pic.normal` for shelf grids (60%+ lower first-paint bandwidth); detail upgrades on demand
            let rawPoster = (pic?["normal"] as? String) ?? (pic?["large"] as? String) ?? (cover?["url"] as? String) ?? ""
            let poster = upgradeToHTTPS(rawPoster)

            let ratingObj = row["rating"] as? [String: Any]
            let scoreVal = (ratingObj?["value"] as? NSNumber)?.doubleValue ?? 0
            let votes = (ratingObj?["count"] as? NSNumber)?.intValue ?? 0
            let ratings: DiscoverExternalRatings? = scoreVal > 0
                ? DiscoverExternalRatings(douban: DiscoverExternalRatings.Score(rating: scoreVal, votes: votes))
                : nil

            let year = (row["year"] as? String).flatMap { Int($0) } ?? (row["year"] as? NSNumber)?.intValue
            let originalTitle = (row["original_title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let subtitle = (row["card_subtitle"] as? String) ?? ""
            let releaseDate = row["release_date"] as? String
            let genres = parseDoubanGenres(from: subtitle)

            // Extract preview comment if present
            var previewComment = (row["description"] as? String) ?? ""
            if previewComment.isEmpty,
               let comments = row["comments"] as? [[String: Any]],
               let firstComment = comments.first?["comment"] as? String {
                previewComment = firstComment
            }

            return DiscoverItem(
                id: "douban:\(mediaType.rawValue):\(id)",
                sourceKind: .douban,
                mediaType: mediaType,
                title: title,
                originalTitle: originalTitle?.isEmpty == true ? nil : originalTitle,
                year: year,
                releaseDate: releaseDate,
                overview: previewComment,
                posterURL: poster,
                genres: genres,
                subtitle: subtitle,
                ratings: ratings,
                doubanId: id
            )
        }
    }

    public nonisolated static func searchDouban(query: String, session: URLSession = .shared) async throws -> [DiscoverItem] {
        var comps = URLComponents(string: "https://m.douban.com/rexxar/api/v2/search")!
        comps.queryItems = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "type", value: "movie")
        ]
        guard let url = comps.url else { return [] }
        var request = URLRequest(url: url, timeoutInterval: 12)
        request.setValue("https://m.douban.com/search/", forHTTPHeaderField: "Referer")
        request.setValue(TVBoxClient.defaultUserAgent, forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await session.data(for: request)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let subjects = root["subjects"] as? [String: Any],
              let rows = subjects["items"] as? [[String: Any]] else {
            return []
        }

        return rows.compactMap { wrapper -> DiscoverItem? in
            let row = (wrapper["target"] as? [String: Any]) ?? wrapper
            let targetType = ((wrapper["target_type"] as? String) ?? (row["type"] as? String) ?? "movie").lowercased()
            guard targetType == "movie" || targetType == "tv" else { return nil }
            let id = (row["id"] as? String) ?? (row["id"] as? NSNumber)?.stringValue ?? ""
            let title = ((row["title"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !id.isEmpty, !title.isEmpty else { return nil }

            let cover = row["cover_url"] as? String
                ?? (row["pic"] as? [String: Any])?["normal"] as? String
                ?? ""
            let ratingObj = row["rating"] as? [String: Any]
            let scoreVal = (ratingObj?["value"] as? NSNumber)?.doubleValue ?? 0
            let votes = (ratingObj?["count"] as? NSNumber)?.intValue ?? 0
            let year = (row["year"] as? String).flatMap { Int($0) }
            let subtitle = (row["card_subtitle"] as? String) ?? ""

            return DiscoverItem(
                id: "douban:\(targetType):\(id)",
                sourceKind: .douban,
                mediaType: targetType == "tv" ? .tv : .movie,
                title: title,
                year: year,
                posterURL: upgradeToHTTPS(cover),
                genres: parseDoubanGenres(from: subtitle),
                subtitle: subtitle,
                ratings: scoreVal > 0 ? DiscoverExternalRatings(douban: .init(rating: scoreVal, votes: votes)) : nil,
                doubanId: id
            )
        }
    }

    public nonisolated static func fetchDoubanDetail(
        id: String,
        fallbackItem: DiscoverItem,
        session: URLSession = .shared
    ) async throws -> DiscoverDetailMetadata {
        let kind = (fallbackItem.mediaType == .movie) ? "movie" : "tv"
        guard let url = URL(string: "https://m.douban.com/rexxar/api/v2/\(kind)/\(id)") else {
            throw URLError(.badURL)
        }
        var request = URLRequest(url: url, timeoutInterval: 12)
        request.setValue("https://m.douban.com/movie/subject/\(id)/", forHTTPHeaderField: "Referer")
        request.setValue(TVBoxClient.defaultUserAgent, forHTTPHeaderField: "User-Agent")

        let (data, resp) = try await session.data(for: request)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return try decodeDoubanDetail(data: data, fallbackItem: fallbackItem)
    }

    public nonisolated static func decodeDoubanDetail(data: Data, fallbackItem: DiscoverItem) throws -> DiscoverDetailMetadata {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw URLError(.cannotParseResponse)
        }

        let title = ((root["title"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let orig = (root["original_title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let intro = ((root["intro"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let genres = (root["genres"] as? [String]) ?? fallbackItem.genres
        let countries = (root["countries"] as? [String]) ?? []
        let epCount = (root["episodes_count"] as? NSNumber)?.intValue
        let year = (root["year"] as? String).flatMap { Int($0) } ?? fallbackItem.year
        let pubdates = root["pubdate"] as? [String]
        let releaseDate = pubdates?.first ?? fallbackItem.releaseDate

        let pic = root["pic"] as? [String: Any]
        let poster = upgradeToHTTPS((pic?["large"] as? String) ?? (pic?["normal"] as? String) ?? fallbackItem.posterURL)

        let ratingObj = root["rating"] as? [String: Any]
        let scoreVal = (ratingObj?["value"] as? NSNumber)?.doubleValue ?? fallbackItem.ratings?.douban?.rating ?? 0
        let votes = (ratingObj?["count"] as? NSNumber)?.intValue ?? fallbackItem.ratings?.douban?.votes ?? 0
        let ratings = scoreVal > 0
            ? DiscoverExternalRatings(douban: DiscoverExternalRatings.Score(rating: scoreVal, votes: votes))
            : fallbackItem.ratings

        var cast: [DiscoverPerson] = []
        if let directors = root["directors"] as? [[String: Any]] {
            for d in directors.prefix(3) {
                if let name = d["name"] as? String, !name.isEmpty {
                    let avatar = (d["avatar"] as? [String: Any])?["normal"] as? String
                    let did = (d["id"] as? String) ?? name
                    cast.append(DiscoverPerson(id: "db-d-\(did)", name: name, role: "导演", avatarURL: avatar.map(upgradeToHTTPS)))
                }
            }
        }
        if let actors = root["actors"] as? [[String: Any]] {
            for a in actors.prefix(15) {
                if let name = a["name"] as? String, !name.isEmpty {
                    let avatar = (a["avatar"] as? [String: Any])?["normal"] as? String
                    let role = a["character"] as? String
                    let aid = (a["id"] as? String) ?? name
                    cast.append(DiscoverPerson(id: "db-a-\(aid)", name: name, role: role?.isEmpty == false ? role : "演员", avatarURL: avatar.map(upgradeToHTTPS)))
                }
            }
        }

        return DiscoverDetailMetadata(
            itemId: fallbackItem.id,
            title: title.isEmpty ? fallbackItem.title : title,
            originalTitle: orig?.isEmpty == true ? fallbackItem.originalTitle : orig,
            overview: intro.isEmpty ? fallbackItem.overview : intro,
            year: year,
            releaseDate: releaseDate,
            genres: genres,
            countries: countries,
            episodeCount: (epCount ?? 0) > 0 ? epCount : nil,
            posterURL: poster,
            ratings: ratings,
            cast: cast
        )
    }

    // MARK: - Helpers & Disk SWR Cache

    private nonisolated static func parseDoubanGenres(from cardSubtitle: String) -> [String] {
        // Example: "2026 / 罗马尼亚 法国 / 剧情 惊悚 / 导演 / 主演"
        let segments = cardSubtitle.split(separator: "/").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard segments.count >= 3 else { return [] }
        return segments[2]
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)
            .filter { !$0.isEmpty }
    }

    public nonisolated static func upgradeToHTTPS(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("http://") {
            return "https://" + trimmed.dropFirst("http://".count)
        }
        return trimmed
    }

    private nonisolated func cacheFileURL(for key: String) -> URL {
        let digest = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return cacheDirectory.appendingPathComponent("\(digest).json")
    }

    private struct DiskCacheEnvelope<T: Codable>: Codable {
        let savedAt: Date
        let payload: T
    }

    private nonisolated func saveDiskCache<T: Codable & Sendable>(_ payload: T, key: String) {
        let url = cacheFileURL(for: key)
        Task.detached(priority: .utility) {
            let envelope = DiskCacheEnvelope(savedAt: Date(), payload: payload)
            if let data = try? JSONEncoder().encode(envelope) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    private nonisolated func loadDiskCacheEnvelope<T: Codable>(key: String, maxAge: TimeInterval) -> DiskCacheEnvelope<T>? {
        let url = cacheFileURL(for: key)
        guard let data = try? Data(contentsOf: url),
              let envelope = try? JSONDecoder().decode(DiskCacheEnvelope<T>.self, from: data) else {
            return nil
        }
        if Date().timeIntervalSince(envelope.savedAt) > maxAge {
            return nil
        }
        return envelope
    }

    private nonisolated func loadDiskCache<T: Codable>(key: String, maxAge: TimeInterval) -> T? {
        loadDiskCacheEnvelope(key: key, maxAge: maxAge)?.payload
    }

    /// Hydrates cached shelves off the main thread in one batch. Returns `true` when core shelves
    /// are already fresh (< `freshSkipWindow`) so cold-open skips redundant network storms.
    private func hydrateFromDiskCacheIfEmpty(tokenFingerprint: String, hasTMDB: Bool) async -> Bool {
        let needsWeek = (bangumiWeek == nil)
        let missingShelves = Set(DiscoverShelfKind.allCases).subtracting(shelfItems.keys)
        guard needsWeek || !missingShelves.isEmpty else { return false }

        let maxAge = cacheTTL * 4
        let freshWindow = freshSkipWindow
        var mappings: [(String, DiscoverShelfKind)] = [
            ("douban_\(DoubanFeed.movies.rawValue)", .doubanHotMovies),
            ("douban_\(DoubanFeed.television.rawValue)", .doubanHotSeries),
            ("douban_\(DoubanFeed.variety.rawValue)", .doubanHotVariety),
            ("douban_\(DoubanFeed.showing.rawValue)", .doubanShowing),
            ("douban_\(DoubanFeed.globalBest.rawValue)", .doubanGlobalBest),
            ("douban_\(DoubanFeed.chineseBest.rawValue)", .doubanChineseBest),
            ("douban_\(DoubanFeed.weeklyMovies.rawValue)", .doubanWeeklyMovies),
            ("douban_\(DoubanFeed.top250.rawValue)", .doubanTop250),
            ("douban_\(DoubanFeed.americanTV.rawValue)", .doubanAmericanTV),
            ("douban_\(DoubanFeed.koreanTV.rawValue)", .doubanKoreanTV),
            ("douban_\(DoubanFeed.japaneseTV.rawValue)", .doubanJapaneseTV),
            ("douban_\(DoubanFeed.domesticTV.rawValue)", .chineseHitSeries),
            ("douban_\(DoubanFeed.animationTV.rawValue)", .chineseDonghua),
            ("douban_\(DoubanFeed.documentary.rawValue)", .doubanDocumentary),
            ("bili_guochuang_rank", .bilibiliGuochuang)
        ]
        if hasTMDB {
            mappings.append(contentsOf: [
                ("tmdb_trending_\(tokenFingerprint)", .tmdbTrending),
                ("tmdb_airing_today_\(tokenFingerprint)", .todaySeries),
                ("tmdb_now_playing_\(tokenFingerprint)", .tmdbNowPlaying),
                ("tmdb_upcoming_\(tokenFingerprint)", .tmdbUpcoming),
                ("tmdb_top_movies_\(tokenFingerprint)", .tmdbTopRatedMovies),
                ("tmdb_top_tv_\(tokenFingerprint)", .tmdbTopRatedTV),
                ("tmdb_netflix_\(tokenFingerprint)", .tmdbNetflix),
                ("tmdb_hbo_\(tokenFingerprint)", .tmdbHBO),
                ("tmdb_appletv_\(tokenFingerprint)", .tmdbAppleTV),
                ("tmdb_disneyplus_\(tokenFingerprint)", .tmdbDisneyPlus),
                ("tmdb_primevideo_\(tokenFingerprint)", .tmdbPrimeVideo)
            ])
        }
        let filteredMappings = mappings.filter { missingShelves.contains($0.1) }

        // Batch all synchronous disk reads + JSON decoding off @MainActor in one shot.
        let hydrated: (week: BangumiCalendarWeek?, shelves: [DiscoverShelfKind: [DiscoverItem]], isFresh: Bool) = await Task.detached(priority: .utility) { [self] in
            let now = Date()
            var loadedWeek: BangumiCalendarWeek? = nil
            var freshCount = 0
            if needsWeek, let env: DiskCacheEnvelope<BangumiCalendarWeek> = self.loadDiskCacheEnvelope(key: "bgm_calendar", maxAge: maxAge) {
                loadedWeek = env.payload
                if now.timeIntervalSince(env.savedAt) < freshWindow {
                    freshCount += 1
                }
            }
            var loadedShelves: [DiscoverShelfKind: [DiscoverItem]] = [:]
            if let today = loadedWeek?.today() {
                loadedShelves[.todayAnime] = today.items
            }
            for (key, shelf) in filteredMappings where loadedShelves[shelf] == nil {
                if let env: DiskCacheEnvelope<[DiscoverItem]> = self.loadDiskCacheEnvelope(key: key, maxAge: maxAge), !env.payload.isEmpty {
                    loadedShelves[shelf] = env.payload
                    if now.timeIntervalSince(env.savedAt) < freshWindow {
                        freshCount += 1
                    }
                }
            }
            let minExpectedFresh = hasTMDB ? 8 : 5
            let hasRequiredTMDB = !hasTMDB || (loadedShelves[.tmdbTrending] != nil && loadedShelves[.tmdbNetflix] != nil)
            return (loadedWeek, loadedShelves, freshCount >= minExpectedFresh && hasRequiredTMDB)
        }.value

        guard !Task.isCancelled, tokenFingerprint == activeTokenFingerprint else { return false }
        if let week = hydrated.week, bangumiWeek == nil {
            bangumiWeek = week
        }
        if !hydrated.shelves.isEmpty {
            var nextShelves = shelfItems
            for (shelf, items) in hydrated.shelves where nextShelves[shelf] == nil {
                nextShelves[shelf] = items
            }
            if (nextShelves[.todaySeries] ?? []).isEmpty, let hotSeries = nextShelves[.doubanHotSeries] {
                nextShelves[.todaySeries] = hotSeries
            }
            shelfItems = nextShelves
            rebuildHeroItems()
        }
        return hydrated.isFresh
    }
}
