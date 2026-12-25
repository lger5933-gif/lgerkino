import CryptoKit
import Foundation

/// Enriches Discover hero cards and detail pages with the ratings that can be
/// resolved without requiring every provider to have its own credential.
///
/// TMDB and OMDb supply the baseline score set. When the optional MDbList key
/// is present, its single response adds Trakt, Rotten Tomatoes, audience,
/// Metacritic, and Letterboxd values. Enriched values are cached as a 12-hour
/// stale-while-revalidate payload so the second Discover launch renders the
/// complete badge row immediately.
public actor MultiPlatformRatingsAggregator {
    public static let shared = MultiPlatformRatingsAggregator()

    private let session: URLSession
    private let cacheDirectory: URL
    private let cacheTTL: TimeInterval = 12 * 60 * 60

    public init(session: URLSession? = nil, cacheDirectory: URL? = nil) {
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.default
            configuration.timeoutIntervalForRequest = 8
            configuration.timeoutIntervalForResource = 12
            self.session = URLSession(configuration: configuration)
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

    // MARK: - Public enrichment

    public func enrich(
        item: DiscoverItem,
        tmdbToken: String = "",
        omdbKey: String = "",
        mdblistKey: String = "",
        baseURL: String = "",
        imageBaseURL: String = ""
    ) async -> DiscoverItem {
        let cleanTMDB = tmdbToken.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanOMDb = omdbKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanMDbList = mdblistKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let cacheScope = Self.digest(
            "\(cleanTMDB)|\(cleanOMDb)|\(cleanMDbList)|\(baseURL)|\(imageBaseURL)"
        )
        if let cached: DiscoverItem = loadCachedItem(for: item.id, scope: cacheScope) {
            // Keep dynamic source ordering changes visible even when the richer
            // payload itself is served from cache.
            return cached
        }

        var enriched = item
        var ratings = item.ratings ?? DiscoverExternalRatings()

        if item.tmdbId == nil, !cleanTMDB.isEmpty,
           let matched = try? await TMDBMetadataClient.resolveTMDBIdentity(
                title: item.title,
                originalTitle: item.originalTitle,
                year: item.year,
                mediaType: item.mediaType,
                token: cleanTMDB,
                baseURL: baseURL.isEmpty ? nil : baseURL,
                imageBaseURL: imageBaseURL.isEmpty ? nil : imageBaseURL,
                session: session
           ) {
            enriched = enriched.replacing(
                backdropURL: enriched.backdropURL ?? matched.backdropURL,
                tmdbId: matched.tmdbId
            )
        }

        if let tmdbId = enriched.tmdbId, !cleanTMDB.isEmpty,
           let metadata = try? await TMDBMetadataClient.fetchDetails(
                tmdbId: tmdbId,
                mediaType: item.mediaType,
                token: cleanTMDB,
                omdbApiKey: nil,
                existingRatings: ratings,
                baseURL: baseURL.isEmpty ? nil : baseURL,
                imageBaseURL: imageBaseURL.isEmpty ? nil : imageBaseURL,
                session: session
           ) {
            ratings = ratings.merged(with: metadata.ratings)
            enriched = enriched.replacing(
                posterURL: item.posterURL.isEmpty ? (metadata.posterURL ?? "") : item.posterURL,
                backdropURL: item.backdropURL ?? metadata.backdropURL,
                logoURL: item.logoURL ?? metadata.logoURL,
                imdbId: item.imdbId ?? metadata.imdbId,
                tmdbId: enriched.tmdbId ?? tmdbId
            )
        }

        let imdbId = enriched.imdbId
        if !cleanOMDb.isEmpty, let imdbId, !imdbId.isEmpty {
            if let omdbRatings = try? await TMDBMetadataClient.fetchOMDbRatings(
                imdbId: imdbId,
                apiKey: cleanOMDb,
                session: session
            ) {
                ratings = ratings.merged(with: omdbRatings)
            }
        }

        if !cleanMDbList.isEmpty {
            if let mdblistRatings = try? await fetchMDbListRatings(
                imdbId: imdbId,
                tmdbId: enriched.tmdbId,
                mediaType: enriched.mediaType,
                apiKey: cleanMDbList
            ) {
                ratings = ratings.merged(with: mdblistRatings)
            }
        }

        enriched = enriched.replacing(ratings: ratings.hasValues ? ratings : nil)
        saveCachedItem(enriched, scope: cacheScope)
        return enriched
    }

    public func enrich(
        detail: DiscoverDetailMetadata,
        sourceItem: DiscoverItem,
        omdbKey: String = "",
        mdblistKey: String = ""
    ) async -> DiscoverDetailMetadata {
        var ratings = detail.ratings ?? sourceItem.ratings ?? DiscoverExternalRatings()
        let imdbId = detail.imdbId ?? sourceItem.imdbId
        let cleanOMDb = omdbKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanMDbList = mdblistKey.trimmingCharacters(in: .whitespacesAndNewlines)

        if !cleanOMDb.isEmpty, let imdbId, !imdbId.isEmpty,
           let omdbRatings = try? await TMDBMetadataClient.fetchOMDbRatings(
                imdbId: imdbId,
                apiKey: cleanOMDb,
                session: session
           ) {
            ratings = ratings.merged(with: omdbRatings)
        }

        if !cleanMDbList.isEmpty,
           let mdblistRatings = try? await fetchMDbListRatings(
                imdbId: imdbId,
                tmdbId: sourceItem.tmdbId,
                mediaType: (detail.itemId.contains(":movie:") || sourceItem.mediaType == .movie)
                    ? .movie
                    : .tv,
                apiKey: cleanMDbList
           ) {
            ratings = ratings.merged(with: mdblistRatings)
        }

        guard ratings.hasValues else { return detail }
        return DiscoverDetailMetadata(
            itemId: detail.itemId,
            title: detail.title,
            originalTitle: detail.originalTitle,
            tagline: detail.tagline,
            overview: detail.overview,
            year: detail.year,
            releaseDate: detail.releaseDate,
            genres: detail.genres,
            countries: detail.countries,
            runtimeMinutes: detail.runtimeMinutes,
            episodeCount: detail.episodeCount,
            posterURL: detail.posterURL,
            backdropURL: detail.backdropURL,
            logoURL: detail.logoURL,
            imdbId: detail.imdbId,
            ratings: ratings,
            seasons: detail.seasons,
            cast: detail.cast,
            networks: detail.networks,
            productionCompanies: detail.productionCompanies,
            trailers: detail.trailers,
            recommendations: detail.recommendations
        )
    }

    // MARK: - MDbList

    private func fetchMDbListRatings(
        imdbId: String?,
        tmdbId: Int?,
        mediaType: DiscoverMediaType,
        apiKey: String
    ) async throws -> DiscoverExternalRatings? {
        var components = URLComponents(string: "https://api.mdblist.com/")!
        var query: [URLQueryItem] = [URLQueryItem(name: "apikey", value: apiKey)]
        if let imdbId, !imdbId.isEmpty {
            query.append(URLQueryItem(name: "imdb", value: imdbId))
        } else if let tmdbId {
            query.append(URLQueryItem(name: "tm", value: String(tmdbId)))
            query.append(URLQueryItem(name: "m", value: mediaType == .movie ? "movie" : "show"))
        } else {
            return nil
        }
        components.queryItems = query
        guard let url = components.url else { throw URLError(.badURL) }

        var request = URLRequest(url: url, timeoutInterval: 8)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else {
            return nil
        }
        return Self.decodeMDbListRatings(data: data)
    }

    /// Accepts both MDbList's flat response and its nested `ratings` array so
    /// older API responses and the current seven-provider document both work.
    public nonisolated static func decodeMDbListRatings(data: Data) -> DiscoverExternalRatings? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        var values: [String: Any] = root
        if let ratings = root["ratings"] as? [String: Any] {
            values.merge(ratings) { current, _ in current }
        } else if let rows = root["ratings"] as? [[String: Any]] {
            for row in rows {
                guard let source = (row["source"] as? String)?.lowercased() else { continue }
                values[source] = row
            }
        }

        let imdb = decimal(values["imdb"]).flatMap { score($0, votes: integer(values["imdb_votes"])) }
        let tmdb = decimal(values["tmdb"]).flatMap { score($0, votes: integer(values["tmdb_votes"])) }
        let letterboxd = decimal(values["letterboxd"]).flatMap { score($0) }

        var traktValue = decimal(values["trakt"])
        if let value = traktValue, value > 10 {
            traktValue = value / 10
        }
        let trakt = traktValue.flatMap { score($0) }

        let critics = percent(values["tomatoes"] ?? values["tomatometer"])
        let audience = percent(values["tomatoesaudience"] ?? values["popcorn"])
        let criticsState = text(values["tomatoes_state"] ?? values["tomatometer_state"])
        let audienceState = text(values["tomatoesaudience_state"] ?? values["popcorn_state"])
        let tomatoes = (critics != nil || audience != nil)
            ? DiscoverExternalRatings.RottenTomatoes(
                critics: critics,
                criticsState: criticsState,
                audience: audience,
                audienceState: audienceState
            )
            : nil

        let metaValue = integer(values["metacritic"])
        let metascore = metaValue.map { min(100, max(0, $0)) }

        let decoded = DiscoverExternalRatings(
            imdb: imdb,
            trakt: trakt,
            tmdb: tmdb,
            metascore: metascore,
            letterboxd: letterboxd,
            rottenTomatoes: tomatoes
        )
        return decoded.hasValues ? decoded : nil
    }

    // MARK: - Cache

    private struct CacheEnvelope: Codable {
        let savedAt: Date
        let item: DiscoverItem
    }

    private nonisolated static func digest(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }

    private nonisolated func cacheURL(for id: String, scope: String) -> URL {
        cacheDirectory.appendingPathComponent("hero_enrich_\(Self.digest(id))_\(scope).json")
    }

    private nonisolated func loadCachedItem(for id: String, scope: String) -> DiscoverItem? {
        guard let data = try? Data(contentsOf: cacheURL(for: id, scope: scope)),
              let envelope = try? JSONDecoder().decode(CacheEnvelope.self, from: data),
              Date().timeIntervalSince(envelope.savedAt) <= cacheTTL else {
            return nil
        }
        return envelope.item
    }

    private nonisolated func saveCachedItem(_ item: DiscoverItem, scope: String) {
        let envelope = CacheEnvelope(savedAt: Date(), item: item)
        guard let data = try? JSONEncoder().encode(envelope) else { return }
        try? data.write(to: cacheURL(for: item.id, scope: scope), options: .atomic)
    }

    // MARK: - Flexible JSON helpers

    private nonisolated static func decimal(_ raw: Any?) -> Double? {
        let value: Double?
        if let number = raw as? NSNumber {
            value = number.doubleValue
        } else if let string = raw as? String {
            value = Double(string.replacingOccurrences(of: "%", with: ""))
        } else if let row = raw as? [String: Any] {
            value = decimal(row["value"] ?? row["rating"] ?? row["score"] ?? row["average"])
        } else {
            value = nil
        }
        guard let value, value.isFinite, value > 0 else { return nil }
        return value
    }

    private nonisolated static func integer(_ raw: Any?) -> Int? {
        if let number = raw as? NSNumber { return number.intValue }
        if let string = raw as? String {
            return Int(string.replacingOccurrences(of: ",", with: "")
                .replacingOccurrences(of: "%", with: ""))
        }
        if let row = raw as? [String: Any] {
            return integer(row["value"] ?? row["votes"] ?? row["count"])
        }
        return nil
    }

    private nonisolated static func percent(_ raw: Any?) -> Int? {
        guard let value = integer(raw) ?? decimal(raw).map({ Int($0.rounded()) }) else { return nil }
        return min(100, max(0, value))
    }

    private nonisolated static func text(_ raw: Any?) -> String? {
        if let string = raw as? String, !string.isEmpty { return string }
        if let row = raw as? [String: Any] {
            return text(row["state"] ?? row["status"])
        }
        return nil
    }

    private nonisolated static func score(_ value: Double, votes: Int? = nil) -> DiscoverExternalRatings.Score? {
        guard value.isFinite, value > 0 else { return nil }
        return DiscoverExternalRatings.Score(rating: value, votes: votes ?? 0)
    }
}

// MARK: - Immutable Discover item updates

extension DiscoverItem {
    public func replacing(
        posterURL: String? = nil,
        backdropURL: String? = nil,
        logoURL: String? = nil,
        ratings: DiscoverExternalRatings? = nil,
        imdbId: String? = nil,
        tmdbId: Int? = nil
    ) -> DiscoverItem {
        DiscoverItem(
            id: id,
            sourceKind: sourceKind,
            mediaType: mediaType,
            title: title,
            originalTitle: originalTitle,
            year: year,
            releaseDate: releaseDate,
            overview: overview,
            posterURL: posterURL ?? self.posterURL,
            backdropURL: backdropURL ?? self.backdropURL,
            logoURL: logoURL ?? self.logoURL,
            genres: genres,
            subtitle: subtitle,
            ratings: ratings ?? self.ratings,
            airWeekday: airWeekday,
            airTimeLabel: airTimeLabel,
            isAiringSoon: isAiringSoon,
            doubanId: doubanId,
            bangumiId: bangumiId,
            tmdbId: tmdbId ?? self.tmdbId,
            imdbId: imdbId ?? self.imdbId
        )
    }
}

extension DiscoverExternalRatings {
    public var hasValues: Bool {
        douban != nil
            || bangumi != nil
            || imdb != nil
            || trakt != nil
            || tmdb != nil
            || metascore != nil
            || letterboxd != nil
            || rottenTomatoes != nil
    }
}
