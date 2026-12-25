import Foundation

public enum TMDBTokenAuthMode: String, Sendable {
    case apiKey
    case bearer

    public var displayName: String {
        switch self {
        case .apiKey: return "v3 API Key"
        case .bearer: return "v4 Read Token"
        }
    }
}

public struct TMDBConnectionDiagnosis: Equatable, Sendable {
    public let latencyMilliseconds: Int
    public let authMode: TMDBTokenAuthMode
    public let endpointHost: String

    public init(latencyMilliseconds: Int, authMode: TMDBTokenAuthMode, endpointHost: String) {
        self.latencyMilliseconds = latencyMilliseconds
        self.authMode = authMode
        self.endpointHost = endpointHost
    }
}

public enum TMDBClientError: Error, LocalizedError, Equatable {
    case missingCredential
    case invalidResponse
    case http(Int)
    case network(String)
    case noTMDBMatch

    public var errorDescription: String? {
        switch self {
        case .missingCredential:
            return "TMDB 密钥为空"
        case .invalidResponse:
            return "TMDB 返回了无法解析的数据"
        case .http(401), .http(403):
            return "HTTP 401/403 密钥无效或无访问权限"
        case .http(let code):
            return "TMDB HTTP \(code)"
        case .network(let detail):
            return "网络连接超时或不可达：\(detail)"
        case .noTMDBMatch:
            return "未找到可信的 TMDB 匹配"
        }
    }

}

/// Optional TMDB v3/v4 + OMDb enrichment client.
/// Automatically detects whether the user pasted a TMDB v4 Read Access Token (JWT Bearer) or v3 API Key.
public enum TMDBMetadataClient {
    private static let officialBases = [
        "https://api.tmdb.org/3",
        "https://api.themoviedb.org/3"
    ]
    private static let tmdbImageBase = "https://image.tmdb.org/t/p"

    public static func sanitizeToken(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let apiKeyPattern = #"(?i)(?:[?&]|^)api_key=([^&#\s]+)"#
        if let regex = try? NSRegularExpression(pattern: apiKeyPattern),
           let match = regex.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)),
           let range = Range(match.range(at: 1), in: value) {
            value = String(value[range])
        }

        value = value.trimmingCharacters(in: CharacterSet(charactersIn: "\"' \r\n\t"))
        while value.lowercased().hasPrefix("bearer") {
            let prefix = value.prefix(6)
            guard prefix.lowercased() == "bearer" else { break }
            value = String(value.dropFirst(6))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            value = value.trimmingCharacters(in: CharacterSet(charactersIn: "\"' \r\n\t"))
        }
        return value
    }

    public static func authMode(for token: String) -> TMDBTokenAuthMode {
        let clean = sanitizeToken(token)
        return clean.contains(".") || clean.count > 45 ? .bearer : .apiKey
    }

    public static func imageURL(
        path: String?,
        size: String = "w500",
        imageBaseURL: String? = nil
    ) -> String? {
        guard let path = path?.trimmingCharacters(in: .whitespacesAndNewlines), !path.isEmpty else {
            return nil
        }
        if path.hasPrefix("http") { return path }
        let base = normalizedImageBase(imageBaseURL) ?? tmdbImageBase
        return "\(base)/\(size)\(path.hasPrefix("/") ? path : "/\(path)")"
    }

    public static func fetchTrending(
        token: String,
        page: Int = 1,
        baseURL: String? = nil,
        imageBaseURL: String? = nil,
        session: URLSession = .shared
    ) async throws -> [DiscoverItem] {
        let data = try await requestTMDB(
            path: "/trending/all/week",
            query: [
                URLQueryItem(name: "language", value: "zh-CN"),
                URLQueryItem(name: "page", value: String(max(1, page)))
            ],
            token: token,
            baseURL: baseURL,
            session: session
        )
        return try decodeTMDBList(data: data, defaultMediaType: nil, imageBaseURL: imageBaseURL)
    }

    public static func fetchAiringToday(
        token: String,
        page: Int = 1,
        baseURL: String? = nil,
        imageBaseURL: String? = nil,
        session: URLSession = .shared
    ) async throws -> [DiscoverItem] {
        let data = try await requestTMDB(
            path: "/tv/airing_today",
            query: [
                URLQueryItem(name: "language", value: "zh-CN"),
                URLQueryItem(name: "timezone", value: "Asia/Shanghai"),
                URLQueryItem(name: "page", value: String(max(1, page)))
            ],
            token: token,
            baseURL: baseURL,
            session: session
        )
        return try decodeTMDBList(data: data, defaultMediaType: .tv, imageBaseURL: imageBaseURL)
    }

    public static func fetchNowPlayingMovies(
        token: String,
        page: Int = 1,
        baseURL: String? = nil,
        imageBaseURL: String? = nil,
        session: URLSession = .shared
    ) async throws -> [DiscoverItem] {
        let data = try await requestTMDB(
            path: "/movie/now_playing",
            query: [
                URLQueryItem(name: "language", value: "zh-CN"),
                URLQueryItem(name: "page", value: String(max(1, page)))
            ],
            token: token,
            baseURL: baseURL,
            session: session
        )
        return try decodeTMDBList(data: data, defaultMediaType: .movie, imageBaseURL: imageBaseURL)
    }

    public static func fetchUpcomingMovies(
        token: String,
        page: Int = 1,
        baseURL: String? = nil,
        imageBaseURL: String? = nil,
        session: URLSession = .shared
    ) async throws -> [DiscoverItem] {
        let data = try await requestTMDB(
            path: "/movie/upcoming",
            query: [
                URLQueryItem(name: "language", value: "zh-CN"),
                URLQueryItem(name: "page", value: String(max(1, page)))
            ],
            token: token,
            baseURL: baseURL,
            session: session
        )
        return try decodeTMDBList(data: data, defaultMediaType: .movie, imageBaseURL: imageBaseURL)
    }

    public static func fetchTopRatedMovies(
        token: String,
        page: Int = 1,
        baseURL: String? = nil,
        imageBaseURL: String? = nil,
        session: URLSession = .shared
    ) async throws -> [DiscoverItem] {
        let data = try await requestTMDB(
            path: "/movie/top_rated",
            query: [
                URLQueryItem(name: "language", value: "zh-CN"),
                URLQueryItem(name: "page", value: String(max(1, page)))
            ],
            token: token,
            baseURL: baseURL,
            session: session
        )
        return try decodeTMDBList(data: data, defaultMediaType: .movie, imageBaseURL: imageBaseURL)
    }

    public static func fetchTopRatedTV(
        token: String,
        page: Int = 1,
        baseURL: String? = nil,
        imageBaseURL: String? = nil,
        session: URLSession = .shared
    ) async throws -> [DiscoverItem] {
        let data = try await requestTMDB(
            path: "/tv/top_rated",
            query: [
                URLQueryItem(name: "language", value: "zh-CN"),
                URLQueryItem(name: "page", value: String(max(1, page)))
            ],
            token: token,
            baseURL: baseURL,
            session: session
        )
        return try decodeTMDBList(data: data, defaultMediaType: .tv, imageBaseURL: imageBaseURL)
    }

    public static func fetchDiscoverCatalog(
        mediaType: DiscoverMediaType,
        filter: DiscoverCatalogFilter,
        page: Int = 1,
        token: String,
        baseURL: String? = nil,
        imageBaseURL: String? = nil,
        session: URLSession = .shared
    ) async throws -> [DiscoverItem] {
        let isMovie = (mediaType == .movie)
        let path = isMovie ? "/discover/movie" : "/discover/tv"
        var query: [URLQueryItem] = [
            URLQueryItem(name: "language", value: "zh-CN"),
            URLQueryItem(name: "sort_by", value: isMovie ? filter.sort.tmdbSortBy : filter.sort.tmdbTVSortBy),
            URLQueryItem(name: "page", value: String(max(1, page)))
        ]
        if filter.sort == .rating {
            query.append(URLQueryItem(name: "vote_count.gte", value: "80"))
        } else {
            query.append(URLQueryItem(name: "vote_count.gte", value: "10"))
        }

        var genreIds: [String] = []
        if mediaType == .anime {
            genreIds.append("16")
        }
        if let genreName = filter.genre,
           let matched = DiscoverCatalogFilter.availableGenres.first(where: { $0.title == genreName }) {
            let gid = String(isMovie ? matched.movieId : matched.tvId)
            if !genreIds.contains(gid) { genreIds.append(gid) }
        }
        if !genreIds.isEmpty {
            query.append(URLQueryItem(name: "with_genres", value: genreIds.joined(separator: ",")))
        }

        if let regionName = filter.region,
           let matched = DiscoverCatalogFilter.availableRegions.first(where: { $0.title == regionName }) {
            query.append(URLQueryItem(name: "with_origin_country", value: matched.iso))
        }

        if let yr = filter.yearRange {
            let dateKeyGte = isMovie ? "primary_release_date.gte" : "first_air_date.gte"
            let dateKeyLte = isMovie ? "primary_release_date.lte" : "first_air_date.lte"
            switch yr {
            case "2026":
                query.append(URLQueryItem(name: dateKeyGte, value: "2026-01-01"))
                query.append(URLQueryItem(name: dateKeyLte, value: "2026-12-31"))
            case "2025":
                query.append(URLQueryItem(name: dateKeyGte, value: "2025-01-01"))
                query.append(URLQueryItem(name: dateKeyLte, value: "2025-12-31"))
            case "2024":
                query.append(URLQueryItem(name: dateKeyGte, value: "2024-01-01"))
                query.append(URLQueryItem(name: dateKeyLte, value: "2024-12-31"))
            case "2020s":
                query.append(URLQueryItem(name: dateKeyGte, value: "2020-01-01"))
                query.append(URLQueryItem(name: dateKeyLte, value: "2029-12-31"))
            case "2010s":
                query.append(URLQueryItem(name: dateKeyGte, value: "2010-01-01"))
                query.append(URLQueryItem(name: dateKeyLte, value: "2019-12-31"))
            case "经典":
                query.append(URLQueryItem(name: dateKeyLte, value: "2009-12-31"))
            default:
                break
            }
        }

        let data = try await requestTMDB(
            path: path,
            query: query,
            token: token,
            baseURL: baseURL,
            session: session
        )
        return try decodeTMDBList(data: data, defaultMediaType: mediaType, imageBaseURL: imageBaseURL)
    }

    public static func fetchPersonCredits(
        personId: Int,
        token: String,
        baseURL: String? = nil,
        imageBaseURL: String? = nil,
        session: URLSession = .shared
    ) async throws -> [DiscoverItem] {
        let data = try await requestTMDB(
            path: "/person/\(personId)/combined_credits",
            query: [URLQueryItem(name: "language", value: "zh-CN")],
            token: token,
            baseURL: baseURL,
            session: session
        )
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return []
        }
        let castRows = (root["cast"] as? [[String: Any]]) ?? []
        let crewRows = (root["crew"] as? [[String: Any]])?.filter { ($0["job"] as? String) == "Director" } ?? []
        var merged = castRows + crewRows
        merged.sort { lhs, rhs in
            let lp = (lhs["popularity"] as? NSNumber)?.doubleValue ?? 0
            let rp = (rhs["popularity"] as? NSNumber)?.doubleValue ?? 0
            return lp > rp
        }
        let wrappedData = try JSONSerialization.data(withJSONObject: ["results": Array(merged.prefix(30))])
        let decoded = try decodeTMDBList(data: wrappedData, defaultMediaType: nil, imageBaseURL: imageBaseURL)
        var seen = Set<String>()
        return decoded.filter { seen.insert($0.id).inserted }
    }

    public static func fetchDiscoverTV(
        networkIds: String,
        token: String,
        page: Int = 1,
        baseURL: String? = nil,
        imageBaseURL: String? = nil,
        session: URLSession = .shared
    ) async throws -> [DiscoverItem] {
        let data = try await requestTMDB(
            path: "/discover/tv",
            query: [
                URLQueryItem(name: "language", value: "zh-CN"),
                URLQueryItem(name: "sort_by", value: "popularity.desc"),
                URLQueryItem(name: "with_networks", value: networkIds),
                URLQueryItem(name: "vote_count.gte", value: "30"),
                URLQueryItem(name: "page", value: String(max(1, page)))
            ],
            token: token,
            baseURL: baseURL,
            session: session
        )
        return try decodeTMDBList(data: data, defaultMediaType: .tv, imageBaseURL: imageBaseURL)
    }

    public static func searchMulti(
        query: String,
        token: String,
        baseURL: String? = nil,
        imageBaseURL: String? = nil,
        session: URLSession = .shared
    ) async throws -> [DiscoverItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let data = try await requestTMDB(
            path: "/search/multi",
            query: [
                URLQueryItem(name: "query", value: trimmed),
                URLQueryItem(name: "language", value: "zh-CN"),
                URLQueryItem(name: "include_adult", value: "false")
            ],
            token: token,
            baseURL: baseURL,
            session: session
        )
        return try decodeTMDBList(data: data, defaultMediaType: nil, imageBaseURL: imageBaseURL)
    }

    /// Lightweight fetch of official transparent PNG ClearLogo via TMDB `/{movie|tv}/{id}/images`.
    public static func fetchPreferredLogoURL(
        tmdbId: Int,
        mediaType: DiscoverMediaType,
        token: String,
        baseURL: String? = nil,
        imageBaseURL: String? = nil,
        session: URLSession = .shared
    ) async -> String? {
        let clean = sanitizeToken(token)
        guard !clean.isEmpty else { return nil }
        let kind = (mediaType == .movie) ? "movie" : "tv"
        guard let data = try? await requestTMDB(
            path: "/\(kind)/\(tmdbId)/images",
            query: [
                URLQueryItem(name: "include_image_language", value: "zh,en,ja,null")
            ],
            token: clean,
            baseURL: baseURL,
            session: session
        ) else {
            return nil
        }
        return decodePreferredLogoURL(data: data, imageBaseURL: imageBaseURL)
    }

    public static func decodePreferredLogoURL(
        from rawLogos: [[String: Any]],
        imageBaseURL: String? = nil
    ) -> String? {
        guard !rawLogos.isEmpty else { return nil }
        // Strictly prefer PNG over SVG (ImageIO cannot decode `.svg` logos on iOS)
        let pngLogos = rawLogos.filter { row in
            guard let path = row["file_path"] as? String, !path.isEmpty else { return false }
            return !path.lowercased().hasSuffix(".svg")
        }
        guard !pngLogos.isEmpty else { return nil }

        func rankLogo(_ row: [String: Any]) -> (Int, Double, Int) {
            let lang = (row["iso_639_1"] as? String)?.lowercased() ?? ""
            let langRank: Int
            switch lang {
            case "zh": langRank = 4
            case "en": langRank = 3
            case "ja": langRank = 2
            case "": langRank = 1
            default: langRank = 0
            }
            let vote = (row["vote_average"] as? NSNumber)?.doubleValue ?? 0
            let width = (row["width"] as? NSNumber)?.intValue ?? 0
            return (langRank, vote, width)
        }

        let best = pngLogos.max { lhs, rhs in
            let a = rankLogo(lhs)
            let b = rankLogo(rhs)
            if a.0 != b.0 { return a.0 < b.0 }
            if a.1 != b.1 { return a.1 < b.1 }
            return a.2 < b.2
        }
        guard let resolved = imageURL(
            path: best?["file_path"] as? String,
            size: "w500",
            imageBaseURL: imageBaseURL
        ), !resolved.isEmpty else {
            return nil
        }
        return resolved
    }

    public static func decodePreferredLogoURL(
        data: Data,
        imageBaseURL: String? = nil
    ) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawLogos = root["logos"] as? [[String: Any]] else {
            return nil
        }
        return decodePreferredLogoURL(from: rawLogos, imageBaseURL: imageBaseURL)
    }

    public static func fetchDetails(
        tmdbId: Int,
        mediaType: DiscoverMediaType,
        token: String,
        omdbApiKey: String? = nil,
        existingRatings: DiscoverExternalRatings? = nil,
        baseURL: String? = nil,
        imageBaseURL: String? = nil,
        session: URLSession = .shared
    ) async throws -> DiscoverDetailMetadata {
        let kind = (mediaType == .movie) ? "movie" : "tv"
        let data = try await requestTMDB(
            path: "/\(kind)/\(tmdbId)",
            query: [
                URLQueryItem(name: "language", value: "zh-CN"),
                URLQueryItem(name: "append_to_response", value: "credits,images,external_ids,videos,recommendations"),
                URLQueryItem(name: "include_image_language", value: "zh,en,ja,null")
            ],
            token: token,
            baseURL: baseURL,
            session: session
        )

        var meta = try decodeTMDBDetails(data: data, mediaType: mediaType, imageBaseURL: imageBaseURL)
        if let omdbKey = omdbApiKey?.trimmingCharacters(in: .whitespacesAndNewlines),
           !omdbKey.isEmpty,
           let imdbId = meta.imdbId,
           !imdbId.isEmpty {
            if let omdbRatings = try? await fetchOMDbRatings(imdbId: imdbId, apiKey: omdbKey, session: session) {
                let merged = (meta.ratings ?? DiscoverExternalRatings())
                    .merged(with: omdbRatings)
                    .merged(with: existingRatings)
                meta = DiscoverDetailMetadata(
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
                    ratings: merged,
                    seasons: meta.seasons,
                    cast: meta.cast,
                    networks: meta.networks,
                    productionCompanies: meta.productionCompanies,
                    trailers: meta.trailers,
                    recommendations: meta.recommendations
                )
            }
        }
        return meta
    }

    public static func fetchSeasonEpisodes(
        tmdbId: Int,
        seasonNumber: Int,
        token: String,
        baseURL: String? = nil,
        imageBaseURL: String? = nil,
        session: URLSession = .shared
    ) async throws -> [DiscoverEpisodeInfo] {
        let data = try await requestTMDB(
            path: "/tv/\(tmdbId)/season/\(seasonNumber)",
            query: [URLQueryItem(name: "language", value: "zh-CN")],
            token: token,
            baseURL: baseURL,
            session: session
        )
        return try decodeTMDBSeasonEpisodes(data: data, imageBaseURL: imageBaseURL)
    }

    public static func fetchOMDbRatings(
        imdbId: String,
        apiKey: String,
        session: URLSession = .shared
    ) async throws -> DiscoverExternalRatings? {
        var comps = URLComponents(string: "https://www.omdbapi.com/")!
        comps.queryItems = [
            URLQueryItem(name: "i", value: imdbId),
            URLQueryItem(name: "apikey", value: apiKey),
            URLQueryItem(name: "tomatoes", value: "true")
        ]
        guard let url = comps.url else { return nil }
        let req = URLRequest(url: url, timeoutInterval: 10)
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            return nil
        }
        return decodeOMDbRatings(data: data)
    }

    // MARK: - HTTP Request Helper

    public static func verifyConnection(
        token: String,
        baseURL: String? = nil,
        session: URLSession = .shared
    ) async -> Result<TMDBConnectionDiagnosis, TMDBClientError> {
        let clean = sanitizeToken(token)
        guard !clean.isEmpty else { return .failure(.missingCredential) }
        let mode = authMode(for: clean)
        var lastError: TMDBClientError = .noTMDBMatch

        for endpoint in endpointPool(custom: baseURL) {
            let started = CFAbsoluteTimeGetCurrent()
            do {
                _ = try await performTMDBRequest(
                    path: "/configuration",
                    query: [],
                    token: clean,
                    endpoint: endpoint,
                    session: session
                )
                let elapsed = Int(((CFAbsoluteTimeGetCurrent() - started) * 1000).rounded())
                return .success(TMDBConnectionDiagnosis(
                    latencyMilliseconds: max(1, elapsed),
                    authMode: mode,
                    endpointHost: URL(string: endpoint)?.host ?? endpoint
                ))
            } catch let error as TMDBClientError {
                lastError = error
            } catch let error as URLError {
                lastError = .network(error.localizedDescription)
            } catch {
                lastError = .network(error.localizedDescription)
            }
        }
        return .failure(lastError)
    }

    /// Resolves a local/third-party catalog title to the highest-confidence TMDB identity.
    public static func resolveTMDBIdentity(
        title: String,
        originalTitle: String? = nil,
        year: Int? = nil,
        mediaType: DiscoverMediaType,
        token: String,
        baseURL: String? = nil,
        imageBaseURL: String? = nil,
        session: URLSession = .shared
    ) async throws -> DiscoverItem? {
        let clean = sanitizeToken(token)
        guard !clean.isEmpty else { return nil }

        let parsed = SeasonTitles.parse(title)
        let queryTitles = [title, parsed.core, originalTitle]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        var uniqueQueries: [String] = []
        for query in queryTitles where !uniqueQueries.contains(where: {
            $0.caseInsensitiveCompare(query) == .orderedSame
        }) {
            uniqueQueries.append(query)
        }

        let endpoint: String
        switch mediaType {
        case .movie: endpoint = "/search/movie"
        case .tv, .anime: endpoint = "/search/tv"
        }

        var best: (item: DiscoverItem, score: Int)?
        for query in uniqueQueries {
            var items: [DiscoverItem] = []
            do {
                let data = try await requestTMDB(
                    path: endpoint,
                    query: [
                        URLQueryItem(name: "query", value: query),
                        URLQueryItem(name: "language", value: "zh-CN"),
                        URLQueryItem(name: "include_adult", value: "false")
                    ],
                    token: clean,
                    baseURL: baseURL,
                    session: session
                )
                items = try decodeTMDBList(
                    data: data,
                    defaultMediaType: mediaType,
                    imageBaseURL: imageBaseURL
                )
            } catch {
                continue
            }

            for item in items {
                let score = matchScore(
                    queryTitle: parsed.core,
                    originalQuery: originalTitle,
                    candidate: item,
                    requestedYear: year,
                    requestedType: mediaType
                )
                if score >= 55, score > (best?.score ?? -1) {
                    best = (item, score)
                }
            }
            if let best, best.score >= 90 { break }
        }
        return best?.item
    }

    /// Pure, unit-testable confidence score used by the cross-source bridge.
    public static func matchScore(
        queryTitle: String,
        originalQuery: String?,
        candidate: DiscoverItem,
        requestedYear: Int?,
        requestedType: DiscoverMediaType
    ) -> Int {
        let query = normalizedTitle(queryTitle)
        let original = originalQuery.map(normalizedTitle)
        let candidateTitle = normalizedTitle(candidate.title)
        let candidateOriginal = candidate.originalTitle.map(normalizedTitle)

        let titles = [query, original].compactMap { $0 }.filter { !$0.isEmpty }
        let candidates = [candidateTitle, candidateOriginal].compactMap { $0 }.filter { !$0.isEmpty }
        var titleScore = 0
        for lhs in titles {
            for rhs in candidates {
                if lhs == rhs {
                    titleScore = max(titleScore, 60)
                } else if lhs.count >= 2, rhs.count >= 2,
                          lhs.contains(rhs) || rhs.contains(lhs) {
                    titleScore = max(titleScore, 35)
                }
            }
        }

        var score = titleScore
        if let requestedYear, let candidateYear = candidate.year {
            let delta = abs(requestedYear - candidateYear)
            if delta == 0 { score += 30 }
            else if delta == 1 { score += 15 }
        }
        let candidateType = candidate.mediaType
        if requestedType == candidateType
            || (requestedType == .anime && candidateType == .tv)
            || (requestedType == .tv && candidateType == .anime) {
            score += 15
        }
        return score
    }

    private static func requestTMDB(
        path: String,
        query: [URLQueryItem],
        token: String,
        baseURL: String?,
        session: URLSession
    ) async throws -> Data {
        let trimmed = sanitizeToken(token)
        guard !trimmed.isEmpty else {
            throw TMDBClientError.missingCredential
        }

        var lastError: Error = TMDBClientError.invalidResponse
        for endpoint in endpointPool(custom: baseURL) {
            do {
                return try await performTMDBRequest(
                    path: path,
                    query: query,
                    token: trimmed,
                    endpoint: endpoint,
                    session: session
                )
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    private static func performTMDBRequest(
        path: String,
        query: [URLQueryItem],
        token: String,
        endpoint: String,
        session: URLSession
    ) async throws -> Data {
        let trimmed = sanitizeToken(token)
        var comps = URLComponents(string: "\(endpoint)\(path)")!
        var items = query
        let mode = authMode(for: trimmed)
        if mode == .apiKey {
            items.append(URLQueryItem(name: "api_key", value: trimmed))
        }
        comps.queryItems = items

        guard let url = comps.url else {
            throw TMDBClientError.invalidResponse
        }
        var request = URLRequest(url: url, timeoutInterval: 6)
        if mode == .bearer {
            request.setValue("Bearer \(trimmed)", forHTTPHeaderField: "Authorization")
        }
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError {
            throw TMDBClientError.network(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw TMDBClientError.http(code)
        }
        return data
    }

    private static func endpointPool(custom: String?) -> [String] {
        let customBase = normalizedBase(custom).map { [$0] } ?? []
        var seen = Set<String>()
        return (customBase + officialBases).filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    private static func normalizedBase(_ raw: String?) -> String? {
        guard let raw else { return nil }
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        if !value.lowercased().hasPrefix("http://") && !value.lowercased().hasPrefix("https://") {
            value = "https://\(value)"
        }
        while value.hasSuffix("/") { value.removeLast() }
        if !value.hasSuffix("/3") && !value.contains("/3/") {
            value += "/3"
        }
        return value
    }

    private static func normalizedImageBase(_ raw: String?) -> String? {
        guard var value = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
            return nil
        }
        if !value.lowercased().hasPrefix("http://") && !value.lowercased().hasPrefix("https://") {
            value = "https://\(value)"
        }
        while value.hasSuffix("/") { value.removeLast() }
        return value.hasSuffix("/t/p") ? value : "\(value)/t/p"
    }

    private static func normalizedTitle(_ raw: String) -> String {
        let parsed = SeasonTitles.parse(raw).core
        return VodSourceAggregator.normalizeTitle(parsed)
    }

    // MARK: - Pure Decoders (Unit-Testable)

    public static func decodeTMDBList(
        data: Data,
        defaultMediaType: DiscoverMediaType?,
        imageBaseURL: String? = nil
    ) throws -> [DiscoverItem] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = root["results"] as? [[String: Any]] else {
            return []
        }

        return results.compactMap { row -> DiscoverItem? in
            guard let id = (row["id"] as? NSNumber)?.intValue else { return nil }
            let rawType = (row["media_type"] as? String)?.lowercased()
            if rawType == "person" { return nil }

            let mediaType: DiscoverMediaType
            if let defaultMediaType {
                mediaType = defaultMediaType
            } else if rawType == "movie" {
                mediaType = .movie
            } else if rawType == "tv" {
                mediaType = .tv
            } else {
                mediaType = (row["title"] != nil) ? .movie : .tv
            }

            let title = ((row["title"] as? String) ?? (row["name"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { return nil }
            let original = (row["original_title"] as? String) ?? (row["original_name"] as? String)
            let releaseDate = (row["release_date"] as? String) ?? (row["first_air_date"] as? String)
            let year = releaseDate.flatMap { Int($0.prefix(4)) }
            let overview = (row["overview"] as? String) ?? ""
            let poster = imageURL(path: row["poster_path"] as? String, size: "w500", imageBaseURL: imageBaseURL) ?? ""
            let backdrop = imageURL(path: row["backdrop_path"] as? String, size: "w780", imageBaseURL: imageBaseURL)
            let voteAvg = (row["vote_average"] as? NSNumber)?.doubleValue
            let voteCount = (row["vote_count"] as? NSNumber)?.intValue ?? 0
            let tmdbScore: DiscoverExternalRatings.Score? = (voteAvg ?? 0) > 0 && voteCount >= 5
                ? DiscoverExternalRatings.Score(rating: voteAvg ?? 0, votes: voteCount)
                : nil

            let genreIDs = (row["genre_ids"] as? [NSNumber])?.map(\.intValue) ?? []
            let genres = genreIDs.compactMap { tmdbGenreMap[$0] }
            let isAnime = genreIDs.contains(16) && mediaType == .tv

            return DiscoverItem(
                id: "tmdb:\(mediaType.rawValue):\(id)",
                sourceKind: .tmdb,
                mediaType: isAnime ? .anime : mediaType,
                title: title,
                originalTitle: original,
                year: year,
                releaseDate: releaseDate,
                overview: overview,
                posterURL: poster,
                backdropURL: backdrop,
                genres: genres,
                subtitle: genres.joined(separator: " · "),
                ratings: tmdbScore.map { DiscoverExternalRatings(tmdb: $0) },
                tmdbId: id
            )
        }
    }

    public static func decodeTMDBDetails(
        data: Data,
        mediaType: DiscoverMediaType,
        imageBaseURL: String? = nil
    ) throws -> DiscoverDetailMetadata {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw URLError(.cannotParseResponse)
        }

        let id = (root["id"] as? NSNumber)?.intValue ?? 0
        let title = ((root["title"] as? String) ?? (root["name"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let original = (root["original_title"] as? String) ?? (root["original_name"] as? String)
        let tagline = (root["tagline"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let overview = (root["overview"] as? String) ?? ""
        let releaseDate = (root["release_date"] as? String) ?? (root["first_air_date"] as? String)
        let year = releaseDate.flatMap { Int($0.prefix(4)) }

        let genres = (root["genres"] as? [[String: Any]])?.compactMap { $0["name"] as? String } ?? []
        let countries = (root["production_countries"] as? [[String: Any]])?.compactMap { $0["name"] as? String }
            ?? (root["origin_country"] as? [String])
            ?? []

        let runtime = (root["runtime"] as? NSNumber)?.intValue
            ?? (root["episode_run_time"] as? [NSNumber])?.first?.intValue
        let epCount = (root["number_of_episodes"] as? NSNumber)?.intValue

        let poster = imageURL(path: root["poster_path"] as? String, size: "w780", imageBaseURL: imageBaseURL)
        let backdrop = imageURL(path: root["backdrop_path"] as? String, size: "w1280", imageBaseURL: imageBaseURL)

        var logoURL: String?
        if let images = root["images"] as? [String: Any],
           let logos = images["logos"] as? [[String: Any]] {
            logoURL = decodePreferredLogoURL(from: logos, imageBaseURL: imageBaseURL)
        }

        let externalIds = root["external_ids"] as? [String: Any]
        let imdbId = (root["imdb_id"] as? String) ?? (externalIds?["imdb_id"] as? String)

        let voteAvg = (root["vote_average"] as? NSNumber)?.doubleValue
        let voteCount = (root["vote_count"] as? NSNumber)?.intValue ?? 0
        let tmdbScore: DiscoverExternalRatings.Score? = (voteAvg ?? 0) > 0 && voteCount >= 5
            ? DiscoverExternalRatings.Score(rating: voteAvg ?? 0, votes: voteCount)
            : nil

        let seasons: [DiscoverSeasonSummary] = (root["seasons"] as? [[String: Any]])?.compactMap { s in
            guard let num = (s["season_number"] as? NSNumber)?.intValue, num > 0 else { return nil }
            let name = (s["name"] as? String) ?? "第 \(num) 季"
            let eps = (s["episode_count"] as? NSNumber)?.intValue ?? 0
            let air = s["air_date"] as? String
            let sYear = air.flatMap { Int($0.prefix(4)) }
            let sPoster = imageURL(path: s["poster_path"] as? String, size: "w342", imageBaseURL: imageBaseURL)
            return DiscoverSeasonSummary(number: num, name: name, episodeCount: eps, year: sYear, posterURL: sPoster)
        } ?? []

        var cast: [DiscoverPerson] = []
        if let credits = root["credits"] as? [String: Any],
           let castRows = credits["cast"] as? [[String: Any]] {
            cast = castRows.prefix(20).compactMap { p in
                guard let name = p["name"] as? String, !name.isEmpty else { return nil }
                let pid = (p["id"] as? NSNumber)?.stringValue ?? name
                let role = p["character"] as? String
                let avatar = imageURL(path: p["profile_path"] as? String, size: "w300", imageBaseURL: imageBaseURL)
                return DiscoverPerson(id: "tmdb-p-\(pid)", name: name, role: role, avatarURL: avatar)
            }
        }

        let networks = decodeStudios(
            rows: root["networks"] as? [[String: Any]],
            kind: .network,
            imageBaseURL: imageBaseURL
        )
        let productionCompanies = decodeStudios(
            rows: root["production_companies"] as? [[String: Any]],
            kind: .studio,
            imageBaseURL: imageBaseURL
        )

        // Parse official trailers / teasers from `videos` append_to_response
        var trailers: [DiscoverVideoClip] = []
        if let videos = root["videos"] as? [String: Any],
           let videoRows = videos["results"] as? [[String: Any]] {
            trailers = videoRows.compactMap { v -> DiscoverVideoClip? in
                guard let key = v["key"] as? String, !key.isEmpty,
                      let name = v["name"] as? String, !name.isEmpty else { return nil }
                let site = (v["site"] as? String) ?? "YouTube"
                let type = (v["type"] as? String) ?? "Trailer"
                guard site.lowercased() == "youtube" else { return nil }
                let vid = (v["id"] as? String) ?? key
                let official = (v["official"] as? Bool) ?? false
                let pub = v["published_at"] as? String
                return DiscoverVideoClip(id: vid, key: key, name: name, site: site, type: type, official: official, publishedAt: pub)
            }
            .sorted { lhs, rhs in
                let lt = lhs.type.lowercased() == "trailer" ? 0 : 1
                let rt = rhs.type.lowercased() == "trailer" ? 0 : 1
                if lt != rt { return lt < rt }
                if lhs.official != rhs.official { return lhs.official && !rhs.official }
                return false
            }
            .prefix(8)
            .map { $0 }
        }

        // Parse similar recommendations from `recommendations` append_to_response
        var recommendations: [DiscoverItem] = []
        if let recs = root["recommendations"] as? [String: Any],
           let recData = try? JSONSerialization.data(withJSONObject: recs),
           let parsedRecs = try? decodeTMDBList(data: recData, defaultMediaType: mediaType, imageBaseURL: imageBaseURL) {
            recommendations = Array(parsedRecs.prefix(14))
        }

        return DiscoverDetailMetadata(
            itemId: "tmdb:\(mediaType.rawValue):\(id)",
            title: title,
            originalTitle: original,
            tagline: tagline?.isEmpty == true ? nil : tagline,
            overview: overview,
            year: year,
            releaseDate: releaseDate,
            genres: genres,
            countries: countries,
            runtimeMinutes: runtime,
            episodeCount: epCount,
            posterURL: poster,
            backdropURL: backdrop,
            logoURL: logoURL,
            imdbId: imdbId,
            ratings: tmdbScore.map { DiscoverExternalRatings(tmdb: $0) },
            seasons: seasons,
            cast: cast,
            networks: networks,
            productionCompanies: productionCompanies,
            trailers: trailers,
            recommendations: recommendations
        )
    }

    public static func decodeTMDBSeasonEpisodes(
        data: Data,
        imageBaseURL: String? = nil
    ) throws -> [DiscoverEpisodeInfo] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let eps = root["episodes"] as? [[String: Any]] else {
            return []
        }
        return eps.compactMap { ep in
            guard let num = (ep["episode_number"] as? NSNumber)?.intValue else { return nil }
            let name = (ep["name"] as? String) ?? "第 \(num) 集"
            let overview = (ep["overview"] as? String) ?? ""
            let still = imageURL(path: ep["still_path"] as? String, size: "w500", imageBaseURL: imageBaseURL)
            let airDate = ep["air_date"] as? String
            let runtime = (ep["runtime"] as? NSNumber)?.intValue
            return DiscoverEpisodeInfo(
                number: num,
                name: name,
                overview: overview,
                stillURL: still,
                airDate: airDate,
                runtimeMinutes: runtime
            )
        }
    }

    public static func decodeOMDbRatings(data: Data) -> DiscoverExternalRatings? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (root["Response"] as? String)?.lowercased() == "true" else {
            return nil
        }

        var imdbScore: DiscoverExternalRatings.Score?
        if let rawImdb = root["imdbRating"] as? String, let val = Double(rawImdb), val > 0 {
            let votesStr = (root["imdbVotes"] as? String ?? "").replacingOccurrences(of: ",", with: "")
            imdbScore = DiscoverExternalRatings.Score(rating: val, votes: Int(votesStr) ?? 0)
        }

        var metascore: Int?
        if let rawMeta = root["Metascore"] as? String, let val = Int(rawMeta), val > 0 {
            metascore = val
        }

        var criticsPct: Int?
        if let ratings = root["Ratings"] as? [[String: Any]] {
            for r in ratings {
                if (r["Source"] as? String) == "Rotten Tomatoes",
                   let val = (r["Value"] as? String)?.replacingOccurrences(of: "%", with: ""),
                   let pct = Int(val) {
                    criticsPct = pct
                }
            }
        }

        var audiencePct: Int?
        if let rawUser = root["tomatoUserMeter"] as? String, let pct = Int(rawUser) {
            audiencePct = pct
        }

        let rt: DiscoverExternalRatings.RottenTomatoes? = (criticsPct != nil || audiencePct != nil)
            ? DiscoverExternalRatings.RottenTomatoes(critics: criticsPct, audience: audiencePct)
            : nil

        if imdbScore == nil && metascore == nil && rt == nil {
            return nil
        }

        return DiscoverExternalRatings(
            imdb: imdbScore,
            metascore: metascore,
            rottenTomatoes: rt
        )
    }

    private static func decodeStudios(
        rows: [[String: Any]]?,
        kind: DiscoverStudioNetwork.Kind,
        imageBaseURL: String?
    ) -> [DiscoverStudioNetwork] {
        rows?.compactMap { row in
            guard let name = (row["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !name.isEmpty else {
                return nil
            }
            let rawID = (row["id"] as? NSNumber)?.stringValue ?? name
            let logo = imageURL(
                path: row["logo_path"] as? String,
                size: "w300",
                imageBaseURL: imageBaseURL
            )
            let country = (row["origin_country"] as? String)
                ?? ((row["origin_country"] as? [String])?.first)
            return DiscoverStudioNetwork(
                id: "\(kind.rawValue)-\(rawID)",
                name: name,
                logoURL: logo,
                kind: kind,
                originCountry: country
            )
        } ?? []
    }

    private static let tmdbGenreMap: [Int: String] = [
        28: "动作", 12: "冒险", 16: "动画", 35: "喜剧", 80: "犯罪",
        99: "纪录片", 18: "剧情", 10751: "家庭", 14: "奇幻", 36: "历史",
        27: "恐怖", 10402: "音乐", 9648: "悬疑", 10749: "爱情", 878: "科幻",
        53: "惊悚", 10752: "战争", 37: "西部", 10759: "动作冒险", 10762: "儿童",
        10763: "新闻", 10764: "真人秀", 10765: "科幻奇幻", 10766: "肥皂剧",
        10767: "脱口秀", 10768: "战争政治"
    ]
}
