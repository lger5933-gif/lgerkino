import Foundation

/// Optional TMDB v3/v4 + OMDb enrichment client.
/// Automatically detects whether the user pasted a TMDB v4 Read Access Token (JWT Bearer) or v3 API Key.
public enum TMDBMetadataClient {
    private static let tmdbBase = "https://api.themoviedb.org/3"
    private static let tmdbImageBase = "https://image.tmdb.org/t/p"

    public static func imageURL(path: String?, size: String = "w500") -> String? {
        guard let path = path?.trimmingCharacters(in: .whitespacesAndNewlines), !path.isEmpty else {
            return nil
        }
        if path.hasPrefix("http") { return path }
        return "\(tmdbImageBase)/\(size)\(path.hasPrefix("/") ? path : "/\(path)")"
    }

    public static func fetchTrending(
        token: String,
        page: Int = 1,
        session: URLSession = .shared
    ) async throws -> [DiscoverItem] {
        let data = try await requestTMDB(
            path: "/trending/all/week",
            query: [
                URLQueryItem(name: "language", value: "zh-CN"),
                URLQueryItem(name: "page", value: String(max(1, page)))
            ],
            token: token,
            session: session
        )
        return try decodeTMDBList(data: data, defaultMediaType: nil)
    }

    public static func fetchAiringToday(
        token: String,
        page: Int = 1,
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
            session: session
        )
        return try decodeTMDBList(data: data, defaultMediaType: .tv)
    }

    public static func searchMulti(
        query: String,
        token: String,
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
            session: session
        )
        return try decodeTMDBList(data: data, defaultMediaType: nil)
    }

    public static func fetchDetails(
        tmdbId: Int,
        mediaType: DiscoverMediaType,
        token: String,
        omdbApiKey: String? = nil,
        existingRatings: DiscoverExternalRatings? = nil,
        session: URLSession = .shared
    ) async throws -> DiscoverDetailMetadata {
        let kind = (mediaType == .movie) ? "movie" : "tv"
        let data = try await requestTMDB(
            path: "/\(kind)/\(tmdbId)",
            query: [
                URLQueryItem(name: "language", value: "zh-CN"),
                URLQueryItem(name: "append_to_response", value: "credits,images,external_ids"),
                URLQueryItem(name: "include_image_language", value: "zh,en,ja,null")
            ],
            token: token,
            session: session
        )

        var meta = try decodeTMDBDetails(data: data, mediaType: mediaType)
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
                    cast: meta.cast
                )
            }
        }
        return meta
    }

    public static func fetchSeasonEpisodes(
        tmdbId: Int,
        seasonNumber: Int,
        token: String,
        session: URLSession = .shared
    ) async throws -> [DiscoverEpisodeInfo] {
        let data = try await requestTMDB(
            path: "/tv/\(tmdbId)/season/\(seasonNumber)",
            query: [URLQueryItem(name: "language", value: "zh-CN")],
            token: token,
            session: session
        )
        return try decodeTMDBSeasonEpisodes(data: data)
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

    private static func requestTMDB(
        path: String,
        query: [URLQueryItem],
        token: String,
        session: URLSession
    ) async throws -> Data {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw URLError(.userAuthenticationRequired)
        }

        var comps = URLComponents(string: "\(tmdbBase)\(path)")!
        var items = query
        let isBearer = trimmed.count > 40 || trimmed.contains(".")
        if !isBearer {
            items.append(URLQueryItem(name: "api_key", value: trimmed))
        }
        comps.queryItems = items

        guard let url = comps.url else {
            throw URLError(.badURL)
        }
        var request = URLRequest(url: url, timeoutInterval: 14)
        if isBearer {
            request.setValue("Bearer \(trimmed)", forHTTPHeaderField: "Authorization")
        }
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw NSError(domain: "TMDBMetadataClient", code: code, userInfo: [NSLocalizedDescriptionKey: "TMDB HTTP \(code)"])
        }
        return data
    }

    // MARK: - Pure Decoders (Unit-Testable)

    public static func decodeTMDBList(data: Data, defaultMediaType: DiscoverMediaType?) throws -> [DiscoverItem] {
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
            let poster = imageURL(path: row["poster_path"] as? String, size: "w500") ?? ""
            let backdrop = imageURL(path: row["backdrop_path"] as? String, size: "w1280")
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

    public static func decodeTMDBDetails(data: Data, mediaType: DiscoverMediaType) throws -> DiscoverDetailMetadata {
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

        let poster = imageURL(path: root["poster_path"] as? String, size: "w780")
        let backdrop = imageURL(path: root["backdrop_path"] as? String, size: "w1280")

        var logoURL: String?
        if let images = root["images"] as? [String: Any],
           let logos = images["logos"] as? [[String: Any]] {
            let preferred = logos.first(where: { ($0["iso_639_1"] as? String) == "zh" })
                ?? logos.first(where: { ($0["iso_639_1"] as? String) == "en" })
                ?? logos.first
            logoURL = imageURL(path: preferred?["file_path"] as? String, size: "w500")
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
            let sPoster = imageURL(path: s["poster_path"] as? String, size: "w342")
            return DiscoverSeasonSummary(number: num, name: name, episodeCount: eps, year: sYear, posterURL: sPoster)
        } ?? []

        var cast: [DiscoverPerson] = []
        if let credits = root["credits"] as? [String: Any],
           let castRows = credits["cast"] as? [[String: Any]] {
            cast = castRows.prefix(20).compactMap { p in
                guard let name = p["name"] as? String, !name.isEmpty else { return nil }
                let pid = (p["id"] as? NSNumber)?.stringValue ?? name
                let role = p["character"] as? String
                let avatar = imageURL(path: p["profile_path"] as? String, size: "w185")
                return DiscoverPerson(id: "tmdb-p-\(pid)", name: name, role: role, avatarURL: avatar)
            }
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
            cast: cast
        )
    }

    public static func decodeTMDBSeasonEpisodes(data: Data) throws -> [DiscoverEpisodeInfo] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let eps = root["episodes"] as? [[String: Any]] else {
            return []
        }
        return eps.compactMap { ep in
            guard let num = (ep["episode_number"] as? NSNumber)?.intValue else { return nil }
            let name = (ep["name"] as? String) ?? "第 \(num) 集"
            let overview = (ep["overview"] as? String) ?? ""
            let still = imageURL(path: ep["still_path"] as? String, size: "w500")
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

    private static let tmdbGenreMap: [Int: String] = [
        28: "动作", 12: "冒险", 16: "动画", 35: "喜剧", 80: "犯罪",
        99: "纪录片", 18: "剧情", 10751: "家庭", 14: "奇幻", 36: "历史",
        27: "恐怖", 10402: "音乐", 9648: "悬疑", 10749: "爱情", 878: "科幻",
        53: "惊悚", 10752: "战争", 37: "西部", 10759: "动作冒险", 10762: "儿童",
        10763: "新闻", 10764: "真人秀", 10765: "科幻奇幻", 10766: "肥皂剧",
        10767: "脱口秀", 10768: "战争政治"
    ]
}
