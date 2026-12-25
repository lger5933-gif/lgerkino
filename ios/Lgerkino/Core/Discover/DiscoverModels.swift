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

public struct DiscoverVideoClip: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let key: String
    public let name: String
    public let site: String
    public let type: String
    public let official: Bool
    public let publishedAt: String?

    public init(
        id: String,
        key: String,
        name: String,
        site: String = "YouTube",
        type: String = "Trailer",
        official: Bool = true,
        publishedAt: String? = nil
    ) {
        self.id = id
        self.key = key
        self.name = name
        self.site = site
        self.type = type
        self.official = official
        self.publishedAt = publishedAt
    }

    public var watchURL: URL? {
        if site.lowercased() == "youtube" {
            return URL(string: "https://www.youtube.com/watch?v=\(key)")
        }
        return URL(string: key)
    }

    public var thumbnailURL: String? {
        if site.lowercased() == "youtube" {
            return "https://img.youtube.com/vi/\(key)/hqdefault.jpg"
        }
        return nil
    }
}

public struct DiscoverWatchlistItem: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let originalTitle: String?
    public let year: Int?
    public let mediaType: DiscoverMediaType
    public let source: DiscoverSourceKind
    public let posterURL: String?
    public let backdropURL: String?
    public let rating: Double?
    public let subtitle: String?
    public let tmdbId: Int?
    public let doubanId: String?
    public let bangumiId: Int?
    public let addedAt: Double

    public init(
        id: String,
        title: String,
        originalTitle: String? = nil,
        year: Int? = nil,
        mediaType: DiscoverMediaType = .movie,
        source: DiscoverSourceKind = .douban,
        posterURL: String? = nil,
        backdropURL: String? = nil,
        rating: Double? = nil,
        subtitle: String? = nil,
        tmdbId: Int? = nil,
        doubanId: String? = nil,
        bangumiId: Int? = nil,
        addedAt: Double = Date().timeIntervalSince1970 * 1000
    ) {
        self.id = id
        self.title = title
        self.originalTitle = originalTitle
        self.year = year
        self.mediaType = mediaType
        self.source = source
        self.posterURL = posterURL
        self.backdropURL = backdropURL
        self.rating = rating
        self.subtitle = subtitle
        self.tmdbId = tmdbId
        self.doubanId = doubanId
        self.bangumiId = bangumiId
        self.addedAt = addedAt
    }

    public init(from item: DiscoverItem, addedAt: Double = Date().timeIntervalSince1970 * 1000) {
        self.id = item.id
        self.title = item.title
        self.originalTitle = item.originalTitle
        self.year = item.year
        self.mediaType = item.mediaType
        self.source = item.sourceKind
        self.posterURL = item.posterURL.isEmpty ? nil : item.posterURL
        self.backdropURL = item.backdropURL
        self.rating = item.ratings?.douban?.rating ?? item.ratings?.tmdb?.rating ?? item.ratings?.bangumi?.rating
        self.subtitle = item.subtitle.isEmpty ? nil : item.subtitle
        self.tmdbId = item.tmdbId
        self.doubanId = item.doubanId
        self.bangumiId = item.bangumiId
        self.addedAt = addedAt
    }

    public func toDiscoverItem() -> DiscoverItem {
        let extRatings: DiscoverExternalRatings? = rating.map { r in
            switch source {
            case .douban: return DiscoverExternalRatings(douban: .init(rating: r, votes: nil))
            case .bangumi: return DiscoverExternalRatings(bangumi: .init(rating: r, votes: nil))
            case .tmdb: return DiscoverExternalRatings(tmdb: .init(rating: r, votes: nil))
            }
        }
        return DiscoverItem(
            id: id,
            sourceKind: source,
            mediaType: mediaType,
            title: title,
            originalTitle: originalTitle,
            year: year,
            posterURL: posterURL ?? "",
            backdropURL: backdropURL,
            subtitle: subtitle ?? "",
            ratings: extRatings,
            doubanId: doubanId,
            bangumiId: bangumiId,
            tmdbId: tmdbId
        )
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
    public let trailers: [DiscoverVideoClip]
    public let recommendations: [DiscoverItem]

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
        productionCompanies: [DiscoverStudioNetwork] = [],
        trailers: [DiscoverVideoClip] = [],
        recommendations: [DiscoverItem] = []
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
        self.trailers = trailers
        self.recommendations = recommendations
    }

    private enum CodingKeys: String, CodingKey {
        case itemId, title, originalTitle, tagline, overview, year, releaseDate
        case genres, countries, runtimeMinutes, episodeCount
        case posterURL, backdropURL, logoURL, imdbId, ratings
        case seasons, cast, networks, productionCompanies
        case trailers, recommendations
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.itemId = try c.decode(String.self, forKey: .itemId)
        self.title = try c.decode(String.self, forKey: .title)
        self.originalTitle = try c.decodeIfPresent(String.self, forKey: .originalTitle)
        self.tagline = try c.decodeIfPresent(String.self, forKey: .tagline)
        self.overview = (try? c.decodeIfPresent(String.self, forKey: .overview)) ?? ""
        self.year = try c.decodeIfPresent(Int.self, forKey: .year)
        self.releaseDate = try c.decodeIfPresent(String.self, forKey: .releaseDate)
        self.genres = (try? c.decodeIfPresent([String].self, forKey: .genres)) ?? []
        self.countries = (try? c.decodeIfPresent([String].self, forKey: .countries)) ?? []
        self.runtimeMinutes = try c.decodeIfPresent(Int.self, forKey: .runtimeMinutes)
        self.episodeCount = try c.decodeIfPresent(Int.self, forKey: .episodeCount)
        self.posterURL = try c.decodeIfPresent(String.self, forKey: .posterURL)
        self.backdropURL = try c.decodeIfPresent(String.self, forKey: .backdropURL)
        self.logoURL = try c.decodeIfPresent(String.self, forKey: .logoURL)
        self.imdbId = try c.decodeIfPresent(String.self, forKey: .imdbId)
        self.ratings = try c.decodeIfPresent(DiscoverExternalRatings.self, forKey: .ratings)
        self.seasons = (try? c.decodeIfPresent([DiscoverSeasonSummary].self, forKey: .seasons)) ?? []
        self.cast = (try? c.decodeIfPresent([DiscoverPerson].self, forKey: .cast)) ?? []
        self.networks = (try? c.decodeIfPresent([DiscoverStudioNetwork].self, forKey: .networks)) ?? []
        self.productionCompanies = (try? c.decodeIfPresent([DiscoverStudioNetwork].self, forKey: .productionCompanies)) ?? []
        self.trailers = (try? c.decodeIfPresent([DiscoverVideoClip].self, forKey: .trailers)) ?? []
        self.recommendations = (try? c.decodeIfPresent([DiscoverItem].self, forKey: .recommendations)) ?? []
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

public enum DiscoverShelfCardStyle: String, Codable, Hashable, Sendable {
    case poster
    case rankedPoster
    case wideBackdrop
}

public enum DiscoverChannelTab: String, CaseIterable, Identifiable, Hashable, Sendable {
    case featured
    case movie
    case series
    case anime
    case varietyDoc
    case rankings

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .featured: return "精选"
        case .movie: return "电影"
        case .series: return "剧集"
        case .anime: return "动漫"
        case .varietyDoc: return "综艺纪实"
        case .rankings: return "榜单专题"
        }
    }

    public var systemImage: String {
        switch self {
        case .featured: return "sparkles"
        case .movie: return "film"
        case .series: return "tv"
        case .anime: return "wand.and.stars"
        case .varietyDoc: return "globe.asia.australia"
        case .rankings: return "trophy"
        }
    }

    public var filterMediaType: DiscoverMediaType? {
        switch self {
        case .movie: return .movie
        case .series: return .tv
        case .anime: return .anime
        default: return nil
        }
    }

    public var supportsCatalogFilter: Bool {
        self == .movie || self == .series || self == .anime
    }
}

public struct StreamingBrandHub: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let shortLabel: String
    public let subtitle: String
    public let accentHex: UInt32
    public let secondaryHex: UInt32
    public let tmdbNetworkId: Int?
    public let doubanTag: String?
    public let shelfKind: DiscoverShelfKind?
    public let isDomestic: Bool

    public init(
        id: String,
        name: String,
        shortLabel: String,
        subtitle: String,
        accentHex: UInt32,
        secondaryHex: UInt32,
        tmdbNetworkId: Int? = nil,
        doubanTag: String? = nil,
        shelfKind: DiscoverShelfKind? = nil,
        isDomestic: Bool = false
    ) {
        self.id = id
        self.name = name
        self.shortLabel = shortLabel
        self.subtitle = subtitle
        self.accentHex = accentHex
        self.secondaryHex = secondaryHex
        self.tmdbNetworkId = tmdbNetworkId
        self.doubanTag = doubanTag
        self.shelfKind = shelfKind
        self.isDomestic = isDomestic
    }

    public static let allHubs: [StreamingBrandHub] = [
        StreamingBrandHub(
            id: "netflix", name: "Netflix", shortLabel: "N", subtitle: "全球热播原创",
            accentHex: 0xE50914, secondaryHex: 0x26090B,
            tmdbNetworkId: 213, shelfKind: .tmdbNetflix
        ),
        StreamingBrandHub(
            id: "hbo", name: "HBO / Max", shortLabel: "HBO", subtitle: "影史级神剧工场",
            accentHex: 0x6A4CFF, secondaryHex: 0x161229,
            tmdbNetworkId: 49, shelfKind: .tmdbHBO
        ),
        StreamingBrandHub(
            id: "appletv", name: "Apple TV+", shortLabel: "tv+", subtitle: "电影质感原创",
            accentHex: 0x4A90E2, secondaryHex: 0x141A24,
            tmdbNetworkId: 2552, shelfKind: .tmdbAppleTV
        ),
        StreamingBrandHub(
            id: "disneyplus", name: "Disney+", shortLabel: "D+", subtitle: "漫威 · 星战 · 皮克斯",
            accentHex: 0x1A6DFF, secondaryHex: 0x0B1A3A,
            tmdbNetworkId: 2739, shelfKind: .tmdbDisneyPlus
        ),
        StreamingBrandHub(
            id: "prime", name: "Prime Video", shortLabel: "Prime", subtitle: "亚马逊高分剧场",
            accentHex: 0x00A8E1, secondaryHex: 0x0A1F2B,
            tmdbNetworkId: 1024, shelfKind: .tmdbPrimeVideo
        ),
        StreamingBrandHub(
            id: "bilibili", name: "B站国创", shortLabel: "B站", subtitle: "高燃国漫与番剧",
            accentHex: 0xFB7299, secondaryHex: 0x2A101B,
            doubanTag: "动画", shelfKind: .bilibiliGuochuang, isDomestic: true
        ),
        StreamingBrandHub(
            id: "tencent", name: "腾讯视频", shortLabel: "腾讯", subtitle: "华语大剧与国漫",
            accentHex: 0xFF7A18, secondaryHex: 0x28180C,
            tmdbNetworkId: 2007, doubanTag: "国产剧", shelfKind: .chineseHitSeries, isDomestic: true
        ),
        StreamingBrandHub(
            id: "iqiyi", name: "爱奇艺", shortLabel: "奇艺", subtitle: "迷雾剧场与热剧",
            accentHex: 0x00BE06, secondaryHex: 0x0B2410,
            tmdbNetworkId: 1330, doubanTag: "悬疑", shelfKind: .doubanChineseBest, isDomestic: true
        ),
        StreamingBrandHub(
            id: "youku", name: "优酷", shortLabel: "优酷", subtitle: "白夜剧场与古装",
            accentHex: 0x00A0FF, secondaryHex: 0x0B1E2E,
            tmdbNetworkId: 1419, doubanTag: "古装", shelfKind: .doubanHotSeries, isDomestic: true
        )
    ]
}

public struct DiscoverCatalogFilter: Equatable, Hashable, Sendable {
    public var genre: String?
    public var region: String?
    public var yearRange: String?
    public var sort: SortOrder

    public enum SortOrder: String, CaseIterable, Identifiable, Hashable, Sendable {
        case popular
        case rating
        case newest

        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .popular: return "热度优先"
            case .rating: return "评分最高"
            case .newest: return "最新上线"
            }
        }
        public var tmdbSortBy: String {
            switch self {
            case .popular: return "popularity.desc"
            case .rating: return "vote_average.desc"
            case .newest: return "primary_release_date.desc"
            }
        }
        public var tmdbTVSortBy: String {
            switch self {
            case .popular: return "popularity.desc"
            case .rating: return "vote_average.desc"
            case .newest: return "first_air_date.desc"
            }
        }
    }

    public init(
        genre: String? = nil,
        region: String? = nil,
        yearRange: String? = nil,
        sort: SortOrder = .popular
    ) {
        self.genre = genre
        self.region = region
        self.yearRange = yearRange
        self.sort = sort
    }

    public var isDefault: Bool {
        genre == nil && region == nil && yearRange == nil && sort == .popular
    }

    public var activeChipCount: Int {
        var c = 0
        if genre != nil { c += 1 }
        if region != nil { c += 1 }
        if yearRange != nil { c += 1 }
        if sort != .popular { c += 1 }
        return c
    }

    public static let availableGenres: [(title: String, movieId: Int, tvId: Int)] = [
        ("剧情", 18, 18),
        ("科幻", 878, 10765),
        ("悬疑", 9648, 9648),
        ("动作", 28, 10759),
        ("喜剧", 35, 35),
        ("爱情", 10749, 10749),
        ("犯罪", 80, 80),
        ("动画", 16, 16),
        ("惊悚", 53, 9648),
        ("奇幻", 14, 10765),
        ("纪录", 99, 99)
    ]

    public static let availableRegions: [(title: String, iso: String)] = [
        ("华语", "CN|HK|TW"),
        ("美国", "US"),
        ("日本", "JP"),
        ("韩国", "KR"),
        ("英国", "GB"),
        ("欧洲", "FR|DE|ES|IT")
    ]

    public static let availableYears: [String] = [
        "2026", "2025", "2024", "2020s", "2010s", "经典"
    ]
}

public struct EditorialCuratedCollection: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String
    public let tagline: String
    public let accentHex: UInt32
    public let mediaType: DiscoverMediaType
    public let filter: DiscoverCatalogFilter
    public let fallbackShelf: DiscoverShelfKind

    public static let allCollections: [EditorialCuratedCollection] = [
        EditorialCuratedCollection(
            id: "scifi-odyssey",
            title: "星际与赛博漫游",
            subtitle: "高分科幻电影策展",
            tagline: "跨越光年与未来边界的视觉史诗",
            accentHex: 0x3D6D99,
            mediaType: .movie,
            filter: DiscoverCatalogFilter(genre: "科幻", sort: .rating),
            fallbackShelf: .tmdbTopRatedMovies
        ),
        EditorialCuratedCollection(
            id: "mystery-maze",
            title: "迷雾与反转之夜",
            subtitle: "高能悬疑犯罪片单",
            tagline: "抽丝剥茧，不到最后一帧不揭晓真相",
            accentHex: 0x8F3D3D,
            mediaType: .movie,
            filter: DiscoverCatalogFilter(genre: "悬疑", sort: .rating),
            fallbackShelf: .doubanWeeklyMovies
        ),
        EditorialCuratedCollection(
            id: "chinese-golden-drama",
            title: "华语口碑剧场",
            subtitle: "豆瓣高分国产与港台剧",
            tagline: "烟火气与时代质感兼具的年度必追",
            accentHex: 0xB84A32,
            mediaType: .tv,
            filter: DiscoverCatalogFilter(region: "华语", sort: .rating),
            fallbackShelf: .doubanChineseBest
        ),
        EditorialCuratedCollection(
            id: "healing-anime",
            title: "东方幻想与国漫巅峰",
            subtitle: "高燃国创与治愈番剧",
            tagline: "瑰丽画卷与热血宿命的二次元巡礼",
            accentHex: 0xD45A7A,
            mediaType: .anime,
            filter: DiscoverCatalogFilter(genre: "动画", sort: .rating),
            fallbackShelf: .chineseDonghua
        ),
        EditorialCuratedCollection(
            id: "cinema-masters",
            title: "影史百大必看",
            subtitle: "豆瓣 Top 250 经典馆藏",
            tagline: "历久弥新的人类影像坐标",
            accentHex: 0xA87528,
            mediaType: .movie,
            filter: DiscoverCatalogFilter(sort: .rating),
            fallbackShelf: .doubanTop250
        ),
        EditorialCuratedCollection(
            id: "world-docs",
            title: "人间与自然观察",
            subtitle: "高分人文与自然纪录片",
            tagline: "真实世界比虚构更令人屏息",
            accentHex: 0x2F7D63,
            mediaType: .tv,
            filter: DiscoverCatalogFilter(genre: "纪录", sort: .rating),
            fallbackShelf: .doubanDocumentary
        )
    ]
}

public enum DiscoverShelfKind: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case todayAnime
    case tmdbTrending
    case todaySeries
    case chineseHitSeries
    case chineseDonghua
    case bilibiliGuochuang
    case doubanHotMovies
    case tmdbNowPlaying
    case doubanHotSeries
    case doubanWeeklyMovies
    case doubanGlobalBest
    case doubanChineseBest
    case tmdbNetflix
    case tmdbHBO
    case tmdbAppleTV
    case tmdbDisneyPlus
    case tmdbPrimeVideo
    case doubanShowing
    case tmdbUpcoming
    case doubanAmericanTV
    case doubanKoreanTV
    case doubanJapaneseTV
    case doubanHotVariety
    case doubanDocumentary
    case tmdbTopRatedMovies
    case tmdbTopRatedTV
    case doubanTop250

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .todayAnime: return "今日番剧"
        case .tmdbTrending: return "本周趋势"
        case .todaySeries: return "今日剧集"
        case .chineseHitSeries: return "华语热播剧"
        case .chineseDonghua: return "国漫热播榜"
        case .bilibiliGuochuang: return "B站国创热番"
        case .doubanHotMovies: return "豆瓣热门电影"
        case .tmdbNowPlaying: return "TMDB 正在热映"
        case .doubanHotSeries: return "豆瓣热门剧集"
        case .doubanWeeklyMovies: return "一周口碑电影"
        case .doubanGlobalBest: return "全球口碑剧集"
        case .doubanChineseBest: return "华语口碑剧集"
        case .tmdbNetflix: return "Netflix 精选"
        case .tmdbHBO: return "HBO / Max 精选"
        case .tmdbAppleTV: return "Apple TV+ 精选"
        case .tmdbDisneyPlus: return "Disney+ 精选"
        case .tmdbPrimeVideo: return "Prime Video 精选"
        case .doubanShowing: return "院线热映"
        case .tmdbUpcoming: return "即将上映"
        case .doubanAmericanTV: return "热门美剧"
        case .doubanKoreanTV: return "热门韩剧"
        case .doubanJapaneseTV: return "热门日剧"
        case .doubanHotVariety: return "热门综艺"
        case .doubanDocumentary: return "高分纪录片"
        case .tmdbTopRatedMovies: return "TMDB 高分电影"
        case .tmdbTopRatedTV: return "TMDB 高分神剧"
        case .doubanTop250: return "豆瓣电影 Top 250"
        }
    }

    public var subtitle: String {
        switch self {
        case .todayAnime: return "Bangumi 每日放送表"
        case .tmdbTrending: return "TMDB 全球本周热榜"
        case .todaySeries: return "正在热播与当季新剧"
        case .chineseHitSeries: return "当下热议国产与华语佳作"
        case .chineseDonghua: return "人气国创动画与高分连载"
        case .bilibiliGuochuang: return "哔哩哔哩高燃国创与番剧榜"
        case .doubanHotMovies: return "高分院线与口碑新片"
        case .tmdbNowPlaying: return "TMDB 全球院线热映新片"
        case .doubanHotSeries: return "热议华语及海外剧集"
        case .doubanWeeklyMovies: return "豆瓣一周口碑电影榜"
        case .doubanGlobalBest: return "一周全球口碑剧集榜"
        case .doubanChineseBest: return "一周华语口碑剧集榜"
        case .tmdbNetflix: return "TMDB · Netflix 热门原创新剧"
        case .tmdbHBO: return "TMDB · HBO 与 Max 精品剧集"
        case .tmdbAppleTV: return "TMDB · Apple TV+ 高分原创"
        case .tmdbDisneyPlus: return "TMDB · Disney+ 漫威与皮克斯"
        case .tmdbPrimeVideo: return "TMDB · Prime Video 高分原创"
        case .doubanShowing: return "近期公映热门影片"
        case .tmdbUpcoming: return "TMDB 近期定档院线新片"
        case .doubanAmericanTV: return "豆瓣热门欧美剧集"
        case .doubanKoreanTV: return "豆瓣热门韩国剧集"
        case .doubanJapaneseTV: return "豆瓣热门日本剧集"
        case .doubanHotVariety: return "豆瓣热门真人秀与晚会"
        case .doubanDocumentary: return "豆瓣热门口碑纪录片"
        case .tmdbTopRatedMovies: return "TMDB 全球影史高分电影"
        case .tmdbTopRatedTV: return "TMDB 全球影史高分剧集"
        case .doubanTop250: return "豆瓣经典影史 Top 250"
        }
    }

    public var requiresTMDB: Bool {
        switch self {
        case .tmdbTrending, .tmdbNowPlaying, .tmdbUpcoming, .tmdbTopRatedMovies, .tmdbTopRatedTV,
             .tmdbNetflix, .tmdbHBO, .tmdbAppleTV, .tmdbDisneyPlus, .tmdbPrimeVideo:
            return true
        default:
            return false
        }
    }

    public var cardStyle: DiscoverShelfCardStyle {
        switch self {
        case .tmdbNowPlaying, .tmdbNetflix, .tmdbHBO, .tmdbAppleTV, .tmdbDisneyPlus, .tmdbPrimeVideo, .tmdbUpcoming:
            return .wideBackdrop
        case .tmdbTrending, .doubanWeeklyMovies, .tmdbTopRatedMovies, .tmdbTopRatedTV, .doubanTop250, .chineseDonghua:
            return .rankedPoster
        default:
            return .poster
        }
    }

    public func matches(filter: DiscoverMediaType) -> Bool {
        switch filter {
        case .anime:
            return self == .todayAnime || self == .chineseDonghua || self == .bilibiliGuochuang || self == .tmdbTrending
        case .movie:
            switch self {
            case .doubanHotMovies, .doubanShowing, .doubanWeeklyMovies, .doubanTop250,
                 .tmdbTrending, .tmdbNowPlaying, .tmdbUpcoming, .tmdbTopRatedMovies:
                return true
            default:
                return false
            }
        case .tv:
            switch self {
            case .todaySeries, .chineseHitSeries, .doubanHotSeries, .doubanHotVariety, .doubanGlobalBest,
                 .doubanChineseBest, .doubanAmericanTV, .doubanKoreanTV, .doubanJapaneseTV,
                 .doubanDocumentary, .tmdbTrending, .tmdbTopRatedTV, .tmdbNetflix, .tmdbHBO,
                 .tmdbAppleTV, .tmdbDisneyPlus, .tmdbPrimeVideo:
                return true
            default:
                return false
            }
        }
    }

    public func matches(channel: DiscoverChannelTab) -> Bool {
        switch channel {
        case .featured:
            return true
        case .movie:
            return matches(filter: .movie)
        case .series:
            switch self {
            case .todaySeries, .chineseHitSeries, .doubanHotSeries, .doubanGlobalBest,
                 .doubanChineseBest, .doubanAmericanTV, .doubanKoreanTV, .doubanJapaneseTV,
                 .tmdbTopRatedTV, .tmdbNetflix, .tmdbHBO, .tmdbAppleTV, .tmdbDisneyPlus, .tmdbPrimeVideo:
                return true
            default:
                return false
            }
        case .anime:
            return matches(filter: .anime)
        case .varietyDoc:
            return self == .doubanHotVariety || self == .doubanDocumentary
        case .rankings:
            switch self {
            case .doubanTop250, .doubanWeeklyMovies, .doubanGlobalBest, .doubanChineseBest,
                 .tmdbTrending, .tmdbTopRatedMovies, .tmdbTopRatedTV, .chineseDonghua:
                return true
            default:
                return false
            }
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

    private enum CodingKeys: String, CodingKey {
        case orderedShelves
        case hiddenShelves
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawOrdered = (try? container.decode([String].self, forKey: .orderedShelves)) ?? []
        let rawHidden = (try? container.decode([String].self, forKey: .hiddenShelves)) ?? []
        let ordered = rawOrdered.compactMap(DiscoverShelfKind.init(rawValue:))
        let hidden = Set(rawHidden.compactMap(DiscoverShelfKind.init(rawValue:)))
        self.init(orderedShelves: ordered, hiddenShelves: hidden)
    }

    public var visibleShelves: [DiscoverShelfKind] {
        orderedShelves.filter { !hiddenShelves.contains($0) }
    }
}
