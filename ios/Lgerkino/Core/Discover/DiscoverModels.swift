import Foundation

// MARK: - Discover Media & External Rating Models

public enum DiscoverMediaType: String, Codable, Hashable, Sendable, CaseIterable {
    case movie
    case tv
    case anime

    public var displayName: String {
        switch self {
        case .movie: return "电影"
        case .tv: return "剧集"
        case .anime: return "番剧"
        }
    }
}

public enum DiscoverSourceKind: String, Codable, Hashable, Sendable {
    case douban
    case bangumi
    case tmdb
}

/// Multi-platform score aggregation model (Douban, Bangumi, IMDb, Trakt, Rotten Tomatoes, TMDB, Metacritic, Letterboxd).
public struct DiscoverExternalRatings: Codable, Hashable, Sendable {
    public struct Score: Codable, Hashable, Sendable {
        public let rating: Double
        public let votes: Int

        public init(rating: Double, votes: Int = 0) {
            self.rating = rating
            self.votes = votes
        }
    }

    public struct RottenTomatoes: Codable, Hashable, Sendable {
        public var critics: Int?
        public var criticsState: String?
        public var audience: Int?
        public var audienceState: String?

        public init(critics: Int? = nil, criticsState: String? = nil, audience: Int? = nil, audienceState: String? = nil) {
            self.critics = critics
            self.criticsState = criticsState
            self.audience = audience
            self.audienceState = audienceState
        }

        public var criticsFresh: Bool {
            if let criticsState {
                return !criticsState.lowercased().contains("rotten")
            }
            return (critics ?? 0) >= 60
        }

        public var audienceUpright: Bool {
            if let audienceState {
                return audienceState.lowercased() != "spilled"
            }
            return (audience ?? 0) >= 60
        }
    }

    public var douban: Score?
    public var bangumi: Score?
    public var imdb: Score?
    public var trakt: Score?
    public var tmdb: Score?
    public var metascore: Int?
    public var letterboxd: Score?
    public var rottenTomatoes: RottenTomatoes?

    public init(
        douban: Score? = nil,
        bangumi: Score? = nil,
        imdb: Score? = nil,
        trakt: Score? = nil,
        tmdb: Score? = nil,
        metascore: Int? = nil,
        letterboxd: Score? = nil,
        rottenTomatoes: RottenTomatoes? = nil
    ) {
        self.douban = douban
        self.bangumi = bangumi
        self.imdb = imdb
        self.trakt = trakt
        self.tmdb = tmdb
        self.metascore = metascore
        self.letterboxd = letterboxd
        self.rottenTomatoes = rottenTomatoes
    }

    public func merged(with other: DiscoverExternalRatings?) -> DiscoverExternalRatings {
        guard let other else { return self }
        return DiscoverExternalRatings(
            douban: douban ?? other.douban,
            bangumi: bangumi ?? other.bangumi,
            imdb: imdb ?? other.imdb,
            trakt: trakt ?? other.trakt,
            tmdb: tmdb ?? other.tmdb,
            metascore: metascore ?? other.metascore,
            letterboxd: letterboxd ?? other.letterboxd,
            rottenTomatoes: rottenTomatoes ?? other.rottenTomatoes
        )
    }
}

/// Ordered rating badge value used across Hero cards, Discover shelves, and Detail headers.
public struct DiscoverRatingValue: Hashable, Identifiable, Sendable {
    public enum Site: Hashable, Sendable {
        case douban
        case bangumi
        case imdb
        case tmdb
        case trakt
        case metacritic
        case letterboxd
        case tomatometer(fresh: Bool)
        case popcornmeter(upright: Bool)
    }

    public let site: Site
    public let score: String
    public let label: String

    public var id: String { "\(site)" }

    public init(site: Site, score: String, label: String) {
        self.site = site
        self.score = score
        self.label = label
    }

    public init(site: Site, score: String, name: String) {
        self.init(site: site, score: score, label: "\(name) \(score)")
    }

    private static func oneDecimal(_ value: Double) -> String {
        String(format: "%.1f", value)
    }

    /// Prioritized rating list: Douban -> Bangumi -> IMDb -> Trakt -> Tomatometer -> Popcornmeter -> TMDB -> Metacritic -> Letterboxd.
    public static func all(from ratings: DiscoverExternalRatings?) -> [DiscoverRatingValue] {
        guard let ratings else { return [] }
        var out: [DiscoverRatingValue] = []

        if let douban = ratings.douban, douban.rating > 0 {
            out.append(DiscoverRatingValue(site: .douban, score: oneDecimal(douban.rating), name: "豆瓣"))
        }
        if let bangumi = ratings.bangumi, bangumi.rating > 0 {
            out.append(DiscoverRatingValue(site: .bangumi, score: oneDecimal(bangumi.rating), name: "Bangumi"))
        }
        if let imdb = ratings.imdb, imdb.rating > 0 {
            out.append(DiscoverRatingValue(site: .imdb, score: oneDecimal(imdb.rating), name: "IMDb"))
        }
        if let trakt = ratings.trakt, trakt.rating > 0 {
            let pct = Int((trakt.rating * 10).rounded())
            out.append(DiscoverRatingValue(site: .trakt, score: "\(pct)%", name: "Trakt"))
        }
        if let rt = ratings.rottenTomatoes {
            if let critics = rt.critics {
                out.append(DiscoverRatingValue(site: .tomatometer(fresh: rt.criticsFresh), score: "\(critics)%", name: "烂番茄"))
            }
            if let audience = rt.audience {
                out.append(DiscoverRatingValue(site: .popcornmeter(upright: rt.audienceUpright), score: "\(audience)%", name: "爆米花"))
            }
        }
        if let tmdb = ratings.tmdb, tmdb.rating > 0 {
            out.append(DiscoverRatingValue(site: .tmdb, score: oneDecimal(tmdb.rating), name: "TMDB"))
        }
        if let metascore = ratings.metascore, metascore > 0 {
            out.append(DiscoverRatingValue(site: .metacritic, score: "\(metascore)", name: "Metacritic"))
        }
        if let lb = ratings.letterboxd, lb.rating > 0 {
            out.append(DiscoverRatingValue(site: .letterboxd, score: oneDecimal(lb.rating), name: "Letterboxd"))
        }

        return out
    }

    /// Compact subset tailored for poster card footers (up to 2 primary scores).
    public static func compact(from ratings: DiscoverExternalRatings?) -> [DiscoverRatingValue] {
        guard let ratings else { return [] }
        var out: [DiscoverRatingValue] = []

        if let douban = ratings.douban, douban.rating > 0 {
            out.append(DiscoverRatingValue(site: .douban, score: oneDecimal(douban.rating), name: "豆瓣"))
        }
        if let bangumi = ratings.bangumi, bangumi.rating > 0 {
            out.append(DiscoverRatingValue(site: .bangumi, score: oneDecimal(bangumi.rating), name: "Bangumi"))
        }
        if let imdb = ratings.imdb, imdb.rating > 0 {
            out.append(DiscoverRatingValue(site: .imdb, score: oneDecimal(imdb.rating), name: "IMDb"))
        } else if let tmdb = ratings.tmdb, tmdb.rating > 0 {
            out.append(DiscoverRatingValue(site: .tmdb, score: oneDecimal(tmdb.rating), name: "TMDB"))
        }
        if let trakt = ratings.trakt, trakt.rating > 0 {
            let pct = Int((trakt.rating * 10).rounded())
            out.append(DiscoverRatingValue(site: .trakt, score: "\(pct)%", name: "Trakt"))
        }

        if out.count < 2 {
            let existingSites = Set(out.map(\.site))
            let fallback = all(from: ratings).filter { !existingSites.contains($0.site) }
            out.append(contentsOf: fallback.prefix(2 - out.count))
        }
        return out
    }
}

// MARK: - Discover Catalog Item & Rich Detail Metadata

public struct DiscoverItem: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let sourceKind: DiscoverSourceKind
    public let mediaType: DiscoverMediaType
    public let title: String
    public let originalTitle: String?
    public let year: Int?
    public let releaseDate: String?
    public let overview: String
    public let posterURL: String
    public let backdropURL: String?
    public let logoURL: String?
    public let genres: [String]
    public let subtitle: String
    public var ratings: DiscoverExternalRatings?

    // Calendar & airing schedule fields (Bangumi / TMDB airing today)
    public let airWeekday: Int?
    public let airTimeLabel: String?
    public let isAiringSoon: Bool

    // External cross-reference IDs
    public let doubanId: String?
    public let bangumiId: Int?
    public let tmdbId: Int?
    public let imdbId: String?

    public init(
        id: String,
        sourceKind: DiscoverSourceKind,
        mediaType: DiscoverMediaType,
        title: String,
        originalTitle: String? = nil,
        year: Int? = nil,
        releaseDate: String? = nil,
        overview: String = "",
        posterURL: String = "",
        backdropURL: String? = nil,
        logoURL: String? = nil,
        genres: [String] = [],
        subtitle: String = "",
        ratings: DiscoverExternalRatings? = nil,
        airWeekday: Int? = nil,
        airTimeLabel: String? = nil,
        isAiringSoon: Bool = false,
        doubanId: String? = nil,
        bangumiId: Int? = nil,
        tmdbId: Int? = nil,
        imdbId: String? = nil
    ) {
        self.id = id
        self.sourceKind = sourceKind
        self.mediaType = mediaType
        self.title = title
        self.originalTitle = originalTitle
        self.year = year
        self.releaseDate = releaseDate
        self.overview = overview
        self.posterURL = posterURL
        self.backdropURL = backdropURL
        self.logoURL = logoURL
        self.genres = genres
        self.subtitle = subtitle
        self.ratings = ratings
        self.airWeekday = airWeekday
        self.airTimeLabel = airTimeLabel
        self.isAiringSoon = isAiringSoon
        self.doubanId = doubanId
        self.bangumiId = bangumiId
        self.tmdbId = tmdbId
        self.imdbId = imdbId
    }

    public var heroArtworkURL: String {
        if let backdropURL, !backdropURL.isEmpty {
            return backdropURL
        }
        return posterURL
    }

    public var compactFacts: [String] {
        var parts: [String] = []
        if let airTimeLabel, !airTimeLabel.isEmpty {
            parts.append(airTimeLabel)
        } else if let year {
            parts.append(String(year))
        }
        if let firstGenre = genres.first, !firstGenre.isEmpty {
            parts.append(firstGenre)
        }
        return parts
    }
}

public struct DiscoverPerson: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let role: String?
    public let avatarURL: String?

    public init(id: String, name: String, role: String? = nil, avatarURL: String? = nil) {
        self.id = id
        self.name = name
        self.role = role
        self.avatarURL = avatarURL
    }
}

public struct DiscoverStudioNetwork: Codable, Identifiable, Hashable, Sendable {
    public enum Kind: String, Codable, Hashable, Sendable {
        case network
        case studio
    }

    public let id: String
    public let name: String
    public let logoURL: String?
    public let kind: Kind
    public let originCountry: String?

    public init(
        id: String,
        name: String,
        logoURL: String? = nil,
        kind: Kind,
        originCountry: String? = nil
    ) {
        self.id = id
        self.name = name
        self.logoURL = logoURL
        self.kind = kind
        self.originCountry = originCountry
    }
}

public struct DiscoverSeasonSummary: Codable, Identifiable, Hashable, Sendable {
    public let number: Int
    public let name: String
    public let episodeCount: Int
    public let year: Int?
    public let posterURL: String?

    public var id: Int { number }

    public init(number: Int, name: String, episodeCount: Int = 0, year: Int? = nil, posterURL: String? = nil) {
        self.number = number
        self.name = name
        self.episodeCount = episodeCount
        self.year = year
        self.posterURL = posterURL
    }
}

public struct DiscoverEpisodeInfo: Codable, Identifiable, Hashable, Sendable {
    public let number: Int
    public let name: String
    public let overview: String
    public let stillURL: String?
    public let airDate: String?
    public let runtimeMinutes: Int?

    public var id: Int { number }

    public init(
        number: Int,
        name: String,
        overview: String = "",
        stillURL: String? = nil,
        airDate: String? = nil,
        runtimeMinutes: Int? = nil
    ) {
        self.number = number
        self.name = name
        self.overview = overview
        self.stillURL = stillURL
        self.airDate = airDate
        self.runtimeMinutes = runtimeMinutes
    }
}

public struct DiscoverDetailMetadata: Codable, Hashable, Sendable {
    public let itemId: String
    public let title: String
    public let originalTitle: String?
    public let tagline: String?
    public let overview: String
    public let year: Int?
    public let releaseDate: String?
    public let genres: [String]
    public let countries: [String]
    public let runtimeMinutes: Int?
    public let episodeCount: Int?
    public let posterURL: String?
    public let backdropURL: String?
    public let logoURL: String?
    public let imdbId: String?
    public let ratings: DiscoverExternalRatings?
    public let seasons: [DiscoverSeasonSummary]
    public let cast: [DiscoverPerson]
    public let networks: [DiscoverStudioNetwork]
    public let productionCompanies: [DiscoverStudioNetwork]

    public init(
        itemId: String,
        title: String,
        originalTitle: String? = nil,
        tagline: String? = nil,
        overview: String = "",
        year: Int? = nil,
        releaseDate: String? = nil,
        genres: [String] = [],
        countries: [String] = [],
        runtimeMinutes: Int? = nil,
        episodeCount: Int? = nil,
        posterURL: String? = nil,
        backdropURL: String? = nil,
        logoURL: String? = nil,
        imdbId: String? = nil,
        ratings: DiscoverExternalRatings? = nil,
        seasons: [DiscoverSeasonSummary] = [],
        cast: [DiscoverPerson] = [],
        networks: [DiscoverStudioNetwork] = [],
        productionCompanies: [DiscoverStudioNetwork] = []
    ) {
        self.itemId = itemId
        self.title = title
        self.originalTitle = originalTitle
        self.tagline = tagline
        self.overview = overview
        self.year = year
        self.releaseDate = releaseDate
        self.genres = genres
        self.countries = countries
        self.runtimeMinutes = runtimeMinutes
        self.episodeCount = episodeCount
        self.posterURL = posterURL
        self.backdropURL = backdropURL
        self.logoURL = logoURL
        self.imdbId = imdbId
        self.ratings = ratings
        self.seasons = seasons
        self.cast = cast
        self.networks = networks
        self.productionCompanies = productionCompanies
    }
}

// MARK: - Bangumi Airing Calendar Week

public struct BangumiCalendarDay: Codable, Identifiable, Hashable, Sendable {
    public let weekday: Int // 1 = Mon ... 7 = Sun
    public let weekdayTitle: String
    public let items: [DiscoverItem]

    public var id: Int { weekday }

    public init(weekday: Int, weekdayTitle: String, items: [DiscoverItem]) {
        self.weekday = weekday
        self.weekdayTitle = weekdayTitle
        self.items = items
    }
}

public struct BangumiCalendarWeek: Codable, Hashable, Sendable {
    public let fetchedAt: Date
    public let days: [BangumiCalendarDay]

    public init(fetchedAt: Date = Date(), days: [BangumiCalendarDay]) {
        self.fetchedAt = fetchedAt
        self.days = days
    }

    /// Returns China Standard Time weekday (1 = Mon ... 7 = Sun) matching Bangumi broadcast schedule.
    public static func currentShanghaiWeekday(now: Date = Date()) -> Int {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        let gregWeekday = cal.component(.weekday, from: now) // 1 = Sun, 2 = Mon ... 7 = Sat
        return gregWeekday == 1 ? 7 : (gregWeekday - 1)
    }

    public func today(now: Date = Date()) -> BangumiCalendarDay? {
        let wd = Self.currentShanghaiWeekday(now: now)
        return days.first(where: { $0.weekday == wd }) ?? days.first
    }
}

// MARK: - Customizable Discover Shelves & Layout Config

public enum DiscoverShelfKind: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case todayAnime
    case todaySeries
    case doubanHotMovies
    case doubanHotSeries
    case doubanHotVariety
    case doubanShowing
    case doubanGlobalBest
    case tmdbTrending

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .todayAnime: return "今日番剧"
        case .todaySeries: return "今日剧集"
        case .doubanHotMovies: return "豆瓣热门电影"
        case .doubanHotSeries: return "豆瓣热门剧集"
        case .doubanHotVariety: return "热门综艺"
        case .doubanShowing: return "院线热映"
        case .doubanGlobalBest: return "全球口碑剧集"
        case .tmdbTrending: return "本周趋势"
        }
    }

    public var subtitle: String {
        switch self {
        case .todayAnime: return "Bangumi 每日放送表"
        case .todaySeries: return "正在热播与当季新剧"
        case .doubanHotMovies: return "高分院线与口碑新片"
        case .doubanHotSeries: return "热议华语及海外剧集"
        case .doubanHotVariety: return "豆瓣热门真人秀与晚会"
        case .doubanShowing: return "近期公映热门影片"
        case .doubanGlobalBest: return "一周全球口碑剧集榜"
        case .tmdbTrending: return "需配置 TMDB Token 解锁"
        }
    }

    public var supportsCalendarDrilldown: Bool {
        self == .todayAnime || self == .todaySeries
    }
}

public struct DiscoverLayoutConfig: Codable, Equatable, Sendable {
    public var orderedShelves: [DiscoverShelfKind]
    public var hiddenShelves: Set<DiscoverShelfKind>

    public static let `default` = DiscoverLayoutConfig(
        orderedShelves: DiscoverShelfKind.allCases,
        hiddenShelves: []
    )

    public init(orderedShelves: [DiscoverShelfKind], hiddenShelves: Set<DiscoverShelfKind> = []) {
        var deduped: [DiscoverShelfKind] = []
        for shelf in orderedShelves where !deduped.contains(shelf) {
            deduped.append(shelf)
        }
        for shelf in DiscoverShelfKind.allCases where !deduped.contains(shelf) {
            deduped.append(shelf)
        }
        self.orderedShelves = deduped
        self.hiddenShelves = hiddenShelves
    }

    public var visibleShelves: [DiscoverShelfKind] {
        orderedShelves.filter { !hiddenShelves.contains($0) }
    }
}
