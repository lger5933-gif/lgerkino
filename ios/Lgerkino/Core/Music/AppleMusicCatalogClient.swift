import Foundation

// MARK: - Apple Music Public Catalog & iTunes Search Client (Zero Paid Entitlement Required)

public struct AppleMusicAlbumCard: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let artist: String
    public let artworkURL: String
    public let releaseDate: String

    public func upgradingArtworkToHD() -> AppleMusicAlbumCard {
        let upgraded = MusicArtworkURLNormalizer.upgradeToHD(artworkURL) ?? artworkURL
        guard upgraded != artworkURL else { return self }
        return AppleMusicAlbumCard(
            id: id,
            title: title,
            artist: artist,
            artworkURL: upgraded,
            releaseDate: releaseDate
        )
    }
}

public actor AppleMusicCatalogClient {
    private let session: URLSession
    private var cachedTopSongs: [String: (Date, [MusicTrack])] = [:]
    private var cachedNewAlbums: [String: (Date, [AppleMusicAlbumCard])] = [:]

    public init(session: URLSession = .shared) {
        self.session = session
    }

    /// Fetches Apple Music Top Songs via official public RSS feed (no MusicKit entitlement needed).
    public func fetchTopSongs(storefront: String = "cn", limit: Int = 30) async throws -> [MusicTrack] {
        let code = storefront.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let region = code.isEmpty ? "cn" : code
        if let cached = cachedTopSongs[region], Date().timeIntervalSince(cached.0) < 900 {
            return Array(cached.1.prefix(max(0, limit)))
        }
        let clampedLimit = 50
        guard let url = URL(string: "https://rss.applemarketingtools.com/api/v2/\(region)/music/most-played/\(clampedLimit)/songs.json") else {
            return []
        }
        var req = URLRequest(url: url, timeoutInterval: 12)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, _) = try await session.data(for: req)
        let tracks = Self.parseRSSTopSongs(data: data)
        if !tracks.isEmpty {
            cachedTopSongs[region] = (Date(), tracks)
        }
        return Array(tracks.prefix(max(0, limit)))
    }

    /// Fetches Apple Music New / Most-Played Albums via official public RSS feed.
    public func fetchNewAlbums(storefront: String = "cn", limit: Int = 20) async throws -> [AppleMusicAlbumCard] {
        let code = storefront.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let region = code.isEmpty ? "cn" : code
        if let cached = cachedNewAlbums[region], Date().timeIntervalSince(cached.0) < 900 {
            return Array(cached.1.prefix(max(0, limit)))
        }
        let clampedLimit = 25
        guard let url = URL(string: "https://rss.applemarketingtools.com/api/v2/\(region)/music/most-played/\(clampedLimit)/albums.json") else {
            return []
        }
        var req = URLRequest(url: url, timeoutInterval: 12)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, _) = try await session.data(for: req)
        let albums = Self.parseRSSAlbums(data: data)
        if !albums.isEmpty {
            cachedNewAlbums[region] = (Date(), albums)
        }
        return Array(albums.prefix(max(0, limit)))
    }

    /// Looks up tracks inside an Apple Music album via iTunes Lookup API.
    public func fetchAlbumTracks(collectionID: String, country: String = "cn") async throws -> [MusicTrack] {
        guard let url = URL(string: "https://itunes.apple.com/lookup?id=\(collectionID)&entity=song&country=\(country)") else {
            return []
        }
        let (data, _) = try await session.data(from: url)
        return Self.parseITunesSearchTracks(data: data)
    }

    static func searchURL(keyword: String, country: String, limit: Int) -> URL? {
        let term = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty, var parts = URLComponents(string: "https://itunes.apple.com/search") else { return nil }
        parts.queryItems = [
            URLQueryItem(name: "term", value: term),
            URLQueryItem(name: "media", value: "music"),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "country", value: country),
            URLQueryItem(name: "limit", value: String(limit))
        ]
        // Form decoders otherwise interpret a literal '+' in an artist name as a space.
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return parts.url
    }

    public func searchTracks(keyword: String, country: String = "cn", limit: Int = 20) async throws -> [MusicTrack] {
        guard let url = Self.searchURL(keyword: keyword, country: country, limit: limit) else { return [] }
        var req = URLRequest(url: url, timeoutInterval: 10)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, _) = try await session.data(for: req)
        return Self.parseITunesSearchTracks(data: data)
    }

    // MARK: - Parsers

    public static func upscaleArtwork(_ raw: String?) -> String? {
        MusicArtworkURLNormalizer.upgradeToHD(raw)
    }

    public static func parseRSSTopSongs(data: Data) -> [MusicTrack] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let feed = root["feed"] as? [String: Any],
              let results = feed["results"] as? [[String: Any]] else {
            return []
        }
        return results.compactMap { item in
            guard let id = item["id"] as? String,
                  let name = item["name"] as? String else { return nil }
            let artist = (item["artistName"] as? String) ?? ""
            let art = upscaleArtwork(item["artworkUrl100"] as? String)
            return MusicTrack(
                sourceKind: .appleMusic,
                sourceID: id,
                title: name,
                artists: artist.isEmpty ? [] : [artist],
                album: (item["collectionName"] as? String) ?? "",
                duration: 0,
                artworkURL: art,
                qualityTag: "Apple Music"
            )
        }
    }

    public static func parseRSSAlbums(data: Data) -> [AppleMusicAlbumCard] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let feed = root["feed"] as? [String: Any],
              let results = feed["results"] as? [[String: Any]] else {
            return []
        }
        return results.compactMap { item in
            guard let id = item["id"] as? String,
                  let name = item["name"] as? String else { return nil }
            return AppleMusicAlbumCard(
                id: id,
                title: name,
                artist: (item["artistName"] as? String) ?? "",
                artworkURL: upscaleArtwork(item["artworkUrl100"] as? String) ?? "",
                releaseDate: (item["releaseDate"] as? String) ?? ""
            )
        }
    }

    public static func parseITunesSearchTracks(data: Data) -> [MusicTrack] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = root["results"] as? [[String: Any]] else {
            return []
        }
        return results.compactMap { item in
            guard (item["wrapperType"] as? String) == "track",
                  let trackIdNum = item["trackId"] as? NSNumber,
                  let title = item["trackName"] as? String else {
                return nil
            }
            let artist = (item["artistName"] as? String) ?? ""
            let album = (item["collectionName"] as? String) ?? ""
            let millis = (item["trackTimeMillis"] as? NSNumber)?.doubleValue ?? 0
            let art = upscaleArtwork(item["artworkUrl100"] as? String)
            let preview = item["previewUrl"] as? String
            return MusicTrack(
                sourceKind: .appleMusic,
                sourceID: trackIdNum.stringValue,
                title: title,
                artists: artist.isEmpty ? [] : [artist],
                album: album,
                duration: millis / 1000.0,
                artworkURL: art,
                previewURL: preview
            )
        }
    }
}
