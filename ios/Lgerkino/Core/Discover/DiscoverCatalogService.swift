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
    }

    @Published public private(set) var bangumiWeek: BangumiCalendarWeek?
    @Published public private(set) var shelfItems: [DiscoverShelfKind: [DiscoverItem]] = [:]
    @Published public private(set) var heroItems: [DiscoverItem] = []
    @Published public private(set) var isLoading: Bool = false
    @Published public private(set) var lastError: String?

    private let session: URLSession
    private let cacheDirectory: URL
    private let cacheTTL: TimeInterval = 7200 // 2 hours SWR

    public init(session: URLSession? = nil, cacheDirectory: URL? = nil) {
        if let session {
            self.session = session
        } else {
            let cfg = URLSessionConfiguration.default
            cfg.timeoutIntervalForRequest = 14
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

    // MARK: - Full Catalog Load (SWR Cache + Concurrent Fetch)

    public func loadAll(
        tmdbToken: String = "",
        forceRefresh: Bool = false
    ) async {
        if !forceRefresh {
            await hydrateFromDiskCacheIfEmpty()
        }

        guard !isLoading else { return }
        isLoading = true
        lastError = nil
        defer { isLoading = false }

        let trimmedToken = tmdbToken.trimmingCharacters(in: .whitespacesAndNewlines)
        let urlSession = self.session

        await withTaskGroup(of: Void.self) { group in
            group.addTask { [weak self] in
                guard let self else { return }
                if let week = try? await Self.fetchBangumiCalendar(session: urlSession) {
                    await MainActor.run {
                        self.bangumiWeek = week
                        if let today = week.today() {
                            self.shelfItems[.todayAnime] = today.items
                        }
                        self.rebuildHeroItems()
                    }
                    self.saveDiskCache(week, key: "bgm_calendar")
                }
            }

            let doubanMappings: [(DoubanFeed, DiscoverShelfKind)] = [
                (.movies, .doubanHotMovies),
                (.television, .doubanHotSeries),
                (.variety, .doubanHotVariety),
                (.showing, .doubanShowing),
                (.globalBest, .doubanGlobalBest)
            ]

            for (feed, shelf) in doubanMappings {
                group.addTask { [weak self] in
                    guard let self else { return }
                    if let items = try? await Self.fetchDoubanCollection(feed: feed, start: 0, count: 24, session: urlSession), !items.isEmpty {
                        await MainActor.run {
                            self.shelfItems[shelf] = items
                            if shelf == .doubanHotSeries, (self.shelfItems[.todaySeries] ?? []).isEmpty {
                                self.shelfItems[.todaySeries] = items
                            }
                            self.rebuildHeroItems()
                        }
                        self.saveDiskCache(items, key: "douban_\(feed.rawValue)")
                    }
                }
            }

            if !trimmedToken.isEmpty {
                group.addTask { [weak self] in
                    guard let self else { return }
                    if let trending = try? await TMDBMetadataClient.fetchTrending(token: trimmedToken, session: urlSession), !trending.isEmpty {
                        await MainActor.run {
                            self.shelfItems[.tmdbTrending] = trending
                            self.rebuildHeroItems()
                        }
                        self.saveDiskCache(trending, key: "tmdb_trending")
                    }
                }
                group.addTask { [weak self] in
                    guard let self else { return }
                    if let airing = try? await TMDBMetadataClient.fetchAiringToday(token: trimmedToken, session: urlSession), !airing.isEmpty {
                        await MainActor.run {
                            self.shelfItems[.todaySeries] = airing
                            self.rebuildHeroItems()
                        }
                        self.saveDiskCache(airing, key: "tmdb_airing_today")
                    }
                }
            }
        }

        if shelfItems.isEmpty && bangumiWeek == nil {
            lastError = "元数据暂时不可达，请下拉重试或检查网络"
        }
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

        // Prioritize TMDB Trending (with backdrops) -> Douban Hot Movies -> Douban Hot Series -> Today's Top Anime
        appendUnique(shelfItems[.tmdbTrending], limit: 3)
        appendUnique(shelfItems[.doubanHotMovies], limit: 3)
        appendUnique(shelfItems[.doubanHotSeries], limit: 2)
        appendUnique(shelfItems[.todayAnime], limit: 2)

        heroItems = Array(candidates.prefix(8))
    }

    // MARK: - Discover Search & Detail Fetching

    public func searchCatalog(query: String, tmdbToken: String = "") async -> [DiscoverItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        let urlSession = self.session
        async let doubanHits = (try? Self.searchDouban(query: trimmed, session: urlSession)) ?? []
        async let tmdbHits: [DiscoverItem] = {
            let tok = tmdbToken.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !tok.isEmpty else { return [] }
            return (try? await TMDBMetadataClient.searchMulti(query: trimmed, token: tok, session: urlSession)) ?? []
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
        omdbKey: String = ""
    ) async -> DiscoverDetailMetadata? {
        let cacheKey = "detail_\(item.id)"
        if let cached: DiscoverDetailMetadata = loadDiskCache(key: cacheKey, maxAge: 86400) {
            return cached
        }

        let urlSession = self.session
        let trimmedTMDB = tmdbToken.trimmingCharacters(in: .whitespacesAndNewlines)

        if let tmdbId = item.tmdbId, !trimmedTMDB.isEmpty {
            if let meta = try? await TMDBMetadataClient.fetchDetails(
                tmdbId: tmdbId,
                mediaType: item.mediaType,
                token: trimmedTMDB,
                omdbApiKey: omdbKey,
                existingRatings: item.ratings,
                session: urlSession
            ) {
                saveDiskCache(meta, key: cacheKey)
                return meta
            }
        }

        switch item.sourceKind {
        case .bangumi:
            if let bgmId = item.bangumiId,
               let meta = try? await Self.fetchBangumiSubjectDetail(id: bgmId, fallbackItem: item, session: urlSession) {
                saveDiskCache(meta, key: cacheKey)
                return meta
            }
        case .douban:
            if let doubanId = item.doubanId,
               let meta = try? await Self.fetchDoubanDetail(id: doubanId, fallbackItem: item, session: urlSession) {
                saveDiskCache(meta, key: cacheKey)
                return meta
            }
        case .tmdb:
            break
        }

        return nil
    }

    // MARK: - Bangumi API

    public nonisolated static func fetchBangumiCalendar(session: URLSession = .shared) async throws -> BangumiCalendarWeek {
        guard let url = URL(string: "https://api.bgm.tv/calendar") else {
            throw URLError(.badURL)
        }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("Lgerkino/2.1 (iOS; tvbox-client)", forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await session.data(for: request)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            throw NSError(domain: "BangumiCatalog", code: code, userInfo: [NSLocalizedDescriptionKey: "Bangumi HTTP \(code)"])
        }
        return try decodeBangumiCalendar(data: data)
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
                let rawPoster = (images?["large"] as? String) ?? (images?["common"] as? String) ?? (images?["medium"] as? String) ?? ""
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
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("https://m.douban.com/movie/", forHTTPHeaderField: "Referer")
        request.setValue(TVBoxClient.defaultUserAgent, forHTTPHeaderField: "User-Agent")

        let (data, resp) = try await session.data(for: request)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            throw NSError(domain: "DoubanCatalog", code: code, userInfo: [NSLocalizedDescriptionKey: "Douban HTTP \(code)"])
        }
        return try decodeDoubanCollection(data: data)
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
            let rawPoster = (pic?["large"] as? String) ?? (pic?["normal"] as? String) ?? (cover?["url"] as? String) ?? ""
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

    private nonisolated func saveDiskCache<T: Codable>(_ payload: T, key: String) {
        let url = cacheFileURL(for: key)
        let envelope = DiskCacheEnvelope(savedAt: Date(), payload: payload)
        if let data = try? JSONEncoder().encode(envelope) {
            try? data.write(to: url, options: .atomic)
        }
    }

    private nonisolated func loadDiskCache<T: Codable>(key: String, maxAge: TimeInterval) -> T? {
        let url = cacheFileURL(for: key)
        guard let data = try? Data(contentsOf: url),
              let envelope = try? JSONDecoder().decode(DiskCacheEnvelope<T>.self, from: data) else {
            return nil
        }
        if Date().timeIntervalSince(envelope.savedAt) > maxAge {
            return nil
        }
        return envelope.payload
    }

    private func hydrateFromDiskCacheIfEmpty() async {
        if bangumiWeek == nil, let week: BangumiCalendarWeek = loadDiskCache(key: "bgm_calendar", maxAge: cacheTTL * 4) {
            bangumiWeek = week
            if let today = week.today() {
                shelfItems[.todayAnime] = today.items
            }
        }

        let mappings: [(String, DiscoverShelfKind)] = [
            ("douban_\(DoubanFeed.movies.rawValue)", .doubanHotMovies),
            ("douban_\(DoubanFeed.television.rawValue)", .doubanHotSeries),
            ("douban_\(DoubanFeed.variety.rawValue)", .doubanHotVariety),
            ("douban_\(DoubanFeed.showing.rawValue)", .doubanShowing),
            ("douban_\(DoubanFeed.globalBest.rawValue)", .doubanGlobalBest),
            ("tmdb_trending", .tmdbTrending),
            ("tmdb_airing_today", .todaySeries)
        ]

        for (key, shelf) in mappings where shelfItems[shelf] == nil {
            if let cached: [DiscoverItem] = loadDiskCache(key: key, maxAge: cacheTTL * 4), !cached.isEmpty {
                shelfItems[shelf] = cached
            }
        }
        if (shelfItems[.todaySeries] ?? []).isEmpty, let hotSeries = shelfItems[.doubanHotSeries] {
            shelfItems[.todaySeries] = hotSeries
        }
        rebuildHeroItems()
    }
}
