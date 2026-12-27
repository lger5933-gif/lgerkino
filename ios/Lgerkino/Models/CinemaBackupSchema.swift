import Foundation

private let strictBackupKey = CodingUserInfoKey(rawValue: "strictBackup")!

private extension KeyedDecodingContainer {
    func backupField<T: Decodable>(_ type: T.Type, forKey key: Key, decoder: Decoder) throws -> T? {
        if decoder.userInfo[strictBackupKey] as? Bool == true {
            return try decodeIfPresent(type, forKey: key)
        }
        return try? decodeIfPresent(type, forKey: key)
    }
}

// MARK: - Desktop `cinema-store.json` Lossless Bidirectional Schema

/// Tracks deletion tombstones (`id -> deletedAt ms`) so items deleted on iPhone stay deleted on iPad during two-way sync.
public struct DeletedRecordsSnapshot: Codable, Equatable, Sendable {
    public var subscriptions: [String: Double]
    public var history: [String: Double]
    public var favorites: [String: Double]
    public var liveSources: [String: Double]
    public var angelLiveSources: [String: Double]
    public var mountedDrives: [String: Double]
    public var watchlist: [String: Double]
    public var followedLiveStreamers: [String: Double]

    public init(
        subscriptions: [String: Double] = [:],
        history: [String: Double] = [:],
        favorites: [String: Double] = [:],
        liveSources: [String: Double] = [:],
        angelLiveSources: [String: Double] = [:],
        mountedDrives: [String: Double] = [:],
        watchlist: [String: Double] = [:],
        followedLiveStreamers: [String: Double] = [:]
    ) {
        self.subscriptions = subscriptions
        self.history = history
        self.favorites = favorites
        self.liveSources = liveSources
        self.angelLiveSources = angelLiveSources
        self.mountedDrives = mountedDrives
        self.watchlist = watchlist
        self.followedLiveStreamers = followedLiveStreamers
    }

    public var isEmpty: Bool {
        subscriptions.isEmpty
            && history.isEmpty
            && favorites.isEmpty
            && liveSources.isEmpty
            && angelLiveSources.isEmpty
            && mountedDrives.isEmpty
            && watchlist.isEmpty
            && followedLiveStreamers.isEmpty
    }

    private enum CodingKeys: String, CodingKey {
        case subscriptions, history, favorites, liveSources, angelLiveSources, mountedDrives, watchlist, followedLiveStreamers
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.subscriptions = (try c.backupField([String: Double].self, forKey: .subscriptions, decoder: decoder)) ?? [:]
        self.history = (try c.backupField([String: Double].self, forKey: .history, decoder: decoder)) ?? [:]
        self.favorites = (try c.backupField([String: Double].self, forKey: .favorites, decoder: decoder)) ?? [:]
        self.liveSources = (try c.backupField([String: Double].self, forKey: .liveSources, decoder: decoder)) ?? [:]
        self.angelLiveSources = (try c.backupField([String: Double].self, forKey: .angelLiveSources, decoder: decoder)) ?? [:]
        self.mountedDrives = (try c.backupField([String: Double].self, forKey: .mountedDrives, decoder: decoder)) ?? [:]
        self.watchlist = (try c.backupField([String: Double].self, forKey: .watchlist, decoder: decoder)) ?? [:]
        self.followedLiveStreamers = (try c.backupField([String: Double].self, forKey: .followedLiveStreamers, decoder: decoder)) ?? [:]
    }

    public func merged(with other: DeletedRecordsSnapshot?) -> DeletedRecordsSnapshot {
        guard let other else { return self }
        func mergeMap(_ lhs: [String: Double], _ rhs: [String: Double]) -> [String: Double] {
            var out = lhs
            for (k, v) in rhs {
                out[k] = max(out[k] ?? 0, v)
            }
            if out.count > 400 {
                let keep = out.sorted { $0.value > $1.value }.prefix(300)
                out = Dictionary(uniqueKeysWithValues: keep.map { ($0.key, $0.value) })
            }
            return out
        }
        return DeletedRecordsSnapshot(
            subscriptions: mergeMap(subscriptions, other.subscriptions),
            history: mergeMap(history, other.history),
            favorites: mergeMap(favorites, other.favorites),
            liveSources: mergeMap(liveSources, other.liveSources),
            angelLiveSources: mergeMap(angelLiveSources, other.angelLiveSources),
            mountedDrives: mergeMap(mountedDrives, other.mountedDrives),
            watchlist: mergeMap(watchlist, other.watchlist),
            followedLiveStreamers: mergeMap(followedLiveStreamers, other.followedLiveStreamers)
        )
    }
}

/// Complete portable backup & local store payload for iPhone / iPad sync (and compatible with `kino-film-backup-v1`).
public struct CinemaStoreDocument: Codable, Equatable, Sendable {
    public var format: String?
    public var exportedAt: Double?

    // Core shared VOD & Danmu data
    public var settings: DesktopAppSettingsSnapshot?
    public var subscriptions: [SubscriptionItem]
    public var sitePreferences: [String: SitePreference]
    public var cachedSites: [String: [SiteConfig]]
    public var history: [WatchHistoryItem]
    public var favorites: [FavoriteItem]
    public var lastSiteId: String?
    public var recentSiteIds: [String]

    // Live TV & Angel Live data (preserved across round-trips & used in Phase 3)
    public var liveSources: [LiveSourceItem]
    public var liveFavorites: [LiveFavoriteItem]
    public var lastLiveSourceId: String?
    public var lastLiveChannelId: String?
    public var livePrefs: [String: AnyCodableValue]?
    public var angelLiveSources: [AngelLiveSourceItem]
    public var angelLiveCookies: [String: String]

    // Search & Metadata (preserved losslessly)
    public var searchPrefs: SearchPreferences
    public var windowBounds: [String: AnyCodableValue]?

    // Lgerkino iOS/iPadOS extensions
    public var showMemories: [String: ShowPlaybackMemory]
    public var deletedRecords: DeletedRecordsSnapshot?
    public var cloudDriveConfig: CloudDriveMountConfig?
    public var followedLiveStreamers: [FollowedLiveStreamer]
    public var bilibiliSearchHistory: [String]?
    public var discoverWatchlist: [DiscoverWatchlistItem]

    public init(
        format: String? = "kino-film-backup-v1",
        exportedAt: Double? = nil,
        settings: DesktopAppSettingsSnapshot? = nil,
        subscriptions: [SubscriptionItem] = [],
        sitePreferences: [String: SitePreference] = [:],
        cachedSites: [String: [SiteConfig]] = [:],
        history: [WatchHistoryItem] = [],
        favorites: [FavoriteItem] = [],
        lastSiteId: String? = nil,
        recentSiteIds: [String] = [],
        liveSources: [LiveSourceItem] = [],
        liveFavorites: [LiveFavoriteItem] = [],
        lastLiveSourceId: String? = nil,
        lastLiveChannelId: String? = nil,
        livePrefs: [String: AnyCodableValue]? = nil,
        angelLiveSources: [AngelLiveSourceItem] = [],
        angelLiveCookies: [String: String] = [:],
        searchPrefs: SearchPreferences = SearchPreferences(),
        windowBounds: [String: AnyCodableValue]? = nil,
        showMemories: [String: ShowPlaybackMemory] = [:],
        deletedRecords: DeletedRecordsSnapshot? = nil,
        cloudDriveConfig: CloudDriveMountConfig? = nil,
        followedLiveStreamers: [FollowedLiveStreamer] = [],
        bilibiliSearchHistory: [String]? = nil,
        discoverWatchlist: [DiscoverWatchlistItem] = []
    ) {
        self.format = format
        self.exportedAt = exportedAt
        self.settings = settings
        self.subscriptions = subscriptions
        self.sitePreferences = sitePreferences
        self.cachedSites = cachedSites
        self.history = history
        self.favorites = favorites
        self.lastSiteId = lastSiteId
        self.recentSiteIds = recentSiteIds
        self.liveSources = liveSources
        self.liveFavorites = liveFavorites
        self.lastLiveSourceId = lastLiveSourceId
        self.lastLiveChannelId = lastLiveChannelId
        self.livePrefs = livePrefs
        self.angelLiveSources = angelLiveSources
        self.angelLiveCookies = angelLiveCookies
        self.searchPrefs = searchPrefs
        self.windowBounds = windowBounds
        self.showMemories = showMemories
        self.deletedRecords = deletedRecords
        self.cloudDriveConfig = cloudDriveConfig
        self.followedLiveStreamers = followedLiveStreamers
        self.bilibiliSearchHistory = bilibiliSearchHistory
        self.discoverWatchlist = discoverWatchlist
    }

    private enum CodingKeys: String, CodingKey {
        case format, exportedAt, settings, subscriptions, sitePreferences, cachedSites
        case history, favorites, lastSiteId, recentSiteIds
        case liveSources, liveFavorites, lastLiveSourceId, lastLiveChannelId, livePrefs
        case angelLiveSources, angelLiveCookies, searchPrefs, windowBounds, showMemories, deletedRecords, cloudDriveConfig, followedLiveStreamers, bilibiliSearchHistory, discoverWatchlist
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.format = try c.decodeIfPresent(String.self, forKey: .format)
        self.exportedAt = try c.decodeIfPresent(Double.self, forKey: .exportedAt)
        self.settings = try c.decodeIfPresent(DesktopAppSettingsSnapshot.self, forKey: .settings)
        self.subscriptions = (try c.backupField([SubscriptionItem].self, forKey: .subscriptions, decoder: decoder)) ?? []
        self.sitePreferences = (try c.backupField([String: SitePreference].self, forKey: .sitePreferences, decoder: decoder)) ?? [:]
        self.cachedSites = (try c.backupField([String: [SiteConfig]].self, forKey: .cachedSites, decoder: decoder)) ?? [:]
        self.history = (try c.backupField([WatchHistoryItem].self, forKey: .history, decoder: decoder)) ?? []
        self.favorites = (try c.backupField([FavoriteItem].self, forKey: .favorites, decoder: decoder)) ?? []
        self.lastSiteId = try c.decodeIfPresent(String.self, forKey: .lastSiteId)
        self.recentSiteIds = (try c.backupField([String].self, forKey: .recentSiteIds, decoder: decoder)) ?? []
        self.liveSources = (try c.backupField([LiveSourceItem].self, forKey: .liveSources, decoder: decoder)) ?? []
        self.liveFavorites = (try c.backupField([LiveFavoriteItem].self, forKey: .liveFavorites, decoder: decoder)) ?? []
        self.lastLiveSourceId = try c.decodeIfPresent(String.self, forKey: .lastLiveSourceId)
        self.lastLiveChannelId = try c.decodeIfPresent(String.self, forKey: .lastLiveChannelId)
        self.livePrefs = try c.decodeIfPresent([String: AnyCodableValue].self, forKey: .livePrefs)
        self.angelLiveSources = (try c.backupField([AngelLiveSourceItem].self, forKey: .angelLiveSources, decoder: decoder)) ?? []
        self.angelLiveCookies = (try c.backupField([String: String].self, forKey: .angelLiveCookies, decoder: decoder)) ?? [:]
        self.searchPrefs = (try c.backupField(SearchPreferences.self, forKey: .searchPrefs, decoder: decoder)) ?? SearchPreferences()
        self.windowBounds = try c.decodeIfPresent([String: AnyCodableValue].self, forKey: .windowBounds)
        self.showMemories = (try c.backupField([String: ShowPlaybackMemory].self, forKey: .showMemories, decoder: decoder)) ?? [:]
        self.deletedRecords = try c.backupField(DeletedRecordsSnapshot.self, forKey: .deletedRecords, decoder: decoder)
        self.cloudDriveConfig = try c.backupField(CloudDriveMountConfig.self, forKey: .cloudDriveConfig, decoder: decoder)
        self.followedLiveStreamers = (try c.backupField([FollowedLiveStreamer].self, forKey: .followedLiveStreamers, decoder: decoder)) ?? []
        self.bilibiliSearchHistory = try c.backupField([String].self, forKey: .bilibiliSearchHistory, decoder: decoder)
        self.discoverWatchlist = (try c.backupField([DiscoverWatchlistItem].self, forKey: .discoverWatchlist, decoder: decoder)) ?? []
    }
}

/// Captures desktop `AppSettings` including `danmu` while preserving unknown desktop keys verbatim.
public struct DesktopAppSettingsSnapshot: Codable, Equatable, Sendable {
    public var defaultSpeed: Double?
    public var holdSpeed: Double?
    public var rememberSpeedAcrossEpisodes: Bool?
    public var autoCropBlackBars: Bool?
    public var videoScaleMode: String?
    public var danmu: DanmuSettings?
    public var extra: [String: AnyCodableValue]

    public init(
        defaultSpeed: Double? = 1.0,
        holdSpeed: Double? = 2.0,
        rememberSpeedAcrossEpisodes: Bool? = true,
        autoCropBlackBars: Bool? = false,
        videoScaleMode: String? = "fit",
        danmu: DanmuSettings? = .default,
        extra: [String: AnyCodableValue] = [:]
    ) {
        self.defaultSpeed = defaultSpeed
        self.holdSpeed = holdSpeed
        self.rememberSpeedAcrossEpisodes = rememberSpeedAcrossEpisodes
        self.autoCropBlackBars = autoCropBlackBars
        self.videoScaleMode = videoScaleMode
        self.danmu = danmu
        self.extra = extra
    }

    private struct DynamicKey: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    private static let knownKeys: Set<String> = [
        "defaultSpeed", "holdSpeed", "rememberSpeedAcrossEpisodes",
        "autoCropBlackBars", "videoScaleMode", "danmu"
    ]

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: DynamicKey.self)
        func key(_ name: String) -> DynamicKey { DynamicKey(stringValue: name)! }

        self.defaultSpeed = try container.decodeIfPresent(Double.self, forKey: key("defaultSpeed"))
        self.holdSpeed = try container.decodeIfPresent(Double.self, forKey: key("holdSpeed"))
        self.rememberSpeedAcrossEpisodes = try container.decodeIfPresent(Bool.self, forKey: key("rememberSpeedAcrossEpisodes"))
        self.autoCropBlackBars = try container.decodeIfPresent(Bool.self, forKey: key("autoCropBlackBars"))
        self.videoScaleMode = try container.decodeIfPresent(String.self, forKey: key("videoScaleMode"))
        self.danmu = try? container.decodeIfPresent(DanmuSettings.self, forKey: key("danmu"))

        var extras: [String: AnyCodableValue] = [:]
        for k in container.allKeys where !Self.knownKeys.contains(k.stringValue) {
            if let value = try? container.decode(AnyCodableValue.self, forKey: k) {
                extras[k.stringValue] = value
            }
        }
        self.extra = extras
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: DynamicKey.self)
        func key(_ name: String) -> DynamicKey { DynamicKey(stringValue: name)! }

        for (k, v) in extra {
            try container.encode(v, forKey: key(k))
        }
        try container.encodeIfPresent(defaultSpeed, forKey: key("defaultSpeed"))
        try container.encodeIfPresent(holdSpeed, forKey: key("holdSpeed"))
        try container.encodeIfPresent(rememberSpeedAcrossEpisodes, forKey: key("rememberSpeedAcrossEpisodes"))
        try container.encodeIfPresent(autoCropBlackBars, forKey: key("autoCropBlackBars"))
        try container.encodeIfPresent(videoScaleMode, forKey: key("videoScaleMode"))
        try container.encodeIfPresent(danmu, forKey: key("danmu"))
    }
}

// MARK: - Backup Codec & Conflict-Free Merger

public struct BackupImportSummary: Equatable, Sendable {
    public let subscriptionsCount: Int
    public let cachedSitesCount: Int
    public let historyCount: Int
    public let favoritesCount: Int
    public let liveSourcesCount: Int
    public let angelLiveSourcesCount: Int
    public let danmuServersCount: Int
}

public enum CinemaBackupError: Error, LocalizedError, Equatable {
    case emptyPayload
    case invalidJSON(String)

    public var errorDescription: String? {
        switch self {
        case .emptyPayload:
            return "备份文件内容为空"
        case .invalidJSON(let detail):
            return "无法解析 cinema-store.json：\(detail)"
        }
    }
}

public enum CinemaBackupCodec {
    /// Decodes a desktop `cinema-store.json` or portable `kino-film-backup-v1` JSON payload (handles UTF-8 BOM).
    public static func decode(data: Data, strict: Bool = false) throws -> CinemaStoreDocument {
        guard !data.isEmpty else { throw CinemaBackupError.emptyPayload }
        let cleanData: Data
        if data.starts(with: [0xEF, 0xBB, 0xBF]) {
            cleanData = data.dropFirst(3)
        } else {
            cleanData = data
        }
        do {
            let decoder = JSONDecoder()
            decoder.userInfo[strictBackupKey] = strict
            return try decoder.decode(CinemaStoreDocument.self, from: cleanData)
        } catch {
            throw CinemaBackupError.invalidJSON(error.localizedDescription)
        }
    }

    public static func decode(jsonString: String) throws -> CinemaStoreDocument {
        let trimmed = jsonString
            .replacingOccurrences(of: "\u{FEFF}", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = trimmed.data(using: .utf8), !trimmed.isEmpty else {
            throw CinemaBackupError.emptyPayload
        }
        return try decode(data: data)
    }

    /// Encodes a `CinemaStoreDocument` as pretty-printed JSON 100% readable by desktop `映胶 · KINO FILM`.
    public static func encode(_ document: CinemaStoreDocument) throws -> Data {
        var copy = document
        if copy.format == nil {
            copy.format = "kino-film-backup-v1"
        }
        copy.exportedAt = Date().timeIntervalSince1970 * 1000
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(copy)
    }

    /// Deterministic conflict-free merge between `local` and `incoming` documents.
    /// - History: union by `id`, newer `updatedAt` wins (sorted descending, capped at 250).
    /// - Favorites: union by `id`, newer `addedAt` wins (sorted descending).
    /// - Subscriptions: union by `id` (or normalized URL), preserves newer `lastUpdatedAt` & local `runtimeUrl` if remote lacks one.
    /// - Show memories: union by `showId`, newer `updatedAt` wins.
    /// - Danmu servers & blockWords: deduplicated union.
    public static func merge(
        local: CinemaStoreDocument,
        incoming: CinemaStoreDocument,
        preferIncomingScalarSettings: Bool = true
    ) -> CinemaStoreDocument {
        // 0. Merge deletion tombstones so deletions on iPhone don't resurrect when syncing with iPad
        let mergedDeleted = (local.deletedRecords ?? DeletedRecordsSnapshot()).merged(with: incoming.deletedRecords)

        // 1. Merge subscriptions
        var subByID: [String: SubscriptionItem] = [:]
        var subOrder: [String] = []
        for sub in local.subscriptions {
            subByID[sub.id] = sub
            subOrder.append(sub.id)
        }
        for inc in incoming.subscriptions {
            if let existing = subByID[inc.id] {
                let incTs = inc.lastUpdatedAt ?? 0
                let locTs = existing.lastUpdatedAt ?? 0
                var chosen = incTs >= locTs ? inc : existing
                // Preserve non-empty, non-loopback runtimeUrl across setups
                let chosenRT = chosen.runtimeUrl?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let existingRT = existing.runtimeUrl?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let incRT = inc.runtimeUrl?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let chosenIsLoopback = chosenRT.isEmpty || chosenRT.contains("127.0.0.1") || chosenRT.lowercased().contains("localhost")
                let existingIsValidLAN = !existingRT.isEmpty && !existingRT.contains("127.0.0.1") && !existingRT.lowercased().contains("localhost")
                if chosen.type == .catvod && chosenIsLoopback && existingIsValidLAN {
                    chosen.runtimeUrl = existingRT
                } else if chosenRT.isEmpty {
                    chosen.runtimeUrl = existingRT.isEmpty ? (incRT.isEmpty ? nil : incRT) : existingRT
                }
                if (chosen.configPagePath ?? "").isEmpty {
                    chosen.configPagePath = existing.configPagePath ?? inc.configPagePath
                }
                subByID[inc.id] = chosen
            } else {
                subByID[inc.id] = inc
                subOrder.append(inc.id)
            }
        }
        let mergedSubs = subOrder.compactMap { subId -> SubscriptionItem? in
            guard let sub = subByID[subId] else { return nil }
            if let deletedAt = mergedDeleted.subscriptions[subId], deletedAt > (sub.lastUpdatedAt ?? 0) {
                return nil
            }
            return sub
        }
        let survivingSubIds = Set(mergedSubs.map(\.id))

        // 2. Merge cachedSites (drop sites belonging to tombstoned subscriptions)
        var mergedCachedSites = local.cachedSites
        for (subId, sites) in incoming.cachedSites where !sites.isEmpty {
            mergedCachedSites[subId] = sites
        }
        for subId in Array(mergedCachedSites.keys) {
            if !survivingSubIds.contains(subId), mergedDeleted.subscriptions[subId] != nil {
                mergedCachedSites.removeValue(forKey: subId)
            }
        }

        // 3. Merge sitePreferences
        var mergedSitePrefs = local.sitePreferences
        for (k, v) in incoming.sitePreferences {
            mergedSitePrefs[k] = v
        }

        // 4. Merge history (newer `updatedAt` wins, respecting tombstones)
        var historyMap: [String: WatchHistoryItem] = [:]
        for item in local.history {
            historyMap[item.id] = item
        }
        for item in incoming.history {
            if let existing = historyMap[item.id] {
                if item.updatedAt >= existing.updatedAt {
                    historyMap[item.id] = item
                }
            } else {
                historyMap[item.id] = item
            }
        }
        let mergedHistory = historyMap.values
            .filter { item in
                if let deletedAt = mergedDeleted.history[item.id], deletedAt > item.updatedAt {
                    return false
                }
                return true
            }
            .sorted { $0.updatedAt > $1.updatedAt }
            .prefix(250)
            .map { $0 }

        // 5. Merge favorites (newer `addedAt` wins, respecting tombstones)
        var favMap: [String: FavoriteItem] = [:]
        for item in local.favorites {
            favMap[item.id] = item
        }
        for item in incoming.favorites {
            if let existing = favMap[item.id] {
                if item.addedAt >= existing.addedAt {
                    favMap[item.id] = item
                }
            } else {
                favMap[item.id] = item
            }
        }
        let mergedFavorites = favMap.values
            .filter { item in
                if let deletedAt = mergedDeleted.favorites[item.id], deletedAt > item.addedAt {
                    return false
                }
                return true
            }
            .sorted { $0.addedAt > $1.addedAt }

        // 6. Merge show memories (newer `updatedAt` wins)
        var memoryMap = local.showMemories
        for (showId, mem) in incoming.showMemories {
            if let existing = memoryMap[showId] {
                if mem.updatedAt >= existing.updatedAt {
                    memoryMap[showId] = mem
                }
            } else {
                memoryMap[showId] = mem
            }
        }

        // 7. Merge live sources & Angel Live sources (respecting tombstones)
        var liveSrcMap: [String: LiveSourceItem] = [:]
        var liveSrcOrder: [String] = []
        for s in local.liveSources {
            liveSrcMap[s.id] = s
            liveSrcOrder.append(s.id)
        }
        for s in incoming.liveSources {
            if liveSrcMap[s.id] == nil { liveSrcOrder.append(s.id) }
            liveSrcMap[s.id] = s
        }
        let mergedLiveSources = liveSrcOrder.compactMap { id -> LiveSourceItem? in
            guard let item = liveSrcMap[id] else { return nil }
            if let deletedAt = mergedDeleted.liveSources[id], deletedAt > (item.lastUpdatedAt ?? 0) {
                return nil
            }
            if let subId = item.subscriptionId, !survivingSubIds.contains(subId), mergedDeleted.subscriptions[subId] != nil {
                return nil
            }
            return item
        }

        var liveFavMap: [String: LiveFavoriteItem] = [:]
        for f in local.liveFavorites { liveFavMap[f.id] = f }
        for f in incoming.liveFavorites {
            if let existing = liveFavMap[f.id], existing.addedAt > f.addedAt { continue }
            liveFavMap[f.id] = f
        }
        let mergedLiveFavs = liveFavMap.values.sorted { $0.addedAt > $1.addedAt }

        var angelSrcMap: [String: AngelLiveSourceItem] = [:]
        var angelSrcOrder: [String] = []
        for s in local.angelLiveSources {
            angelSrcMap[s.id] = s
            angelSrcOrder.append(s.id)
        }
        for s in incoming.angelLiveSources {
            if angelSrcMap[s.id] == nil { angelSrcOrder.append(s.id) }
            angelSrcMap[s.id] = s
        }
        let mergedAngelSources = angelSrcOrder.compactMap { id -> AngelLiveSourceItem? in
            guard let item = angelSrcMap[id] else { return nil }
            if let deletedAt = mergedDeleted.angelLiveSources[id], deletedAt > (item.lastUpdatedAt ?? 0) {
                return nil
            }
            return item
        }

        var mergedAngelCookies = local.angelLiveCookies
        for (k, v) in incoming.angelLiveCookies where !v.isEmpty {
            mergedAngelCookies[k] = v
        }

        // 8. Merge settings & Danmu servers/blockWords
        let mergedSettings = mergeSettings(
            local: local.settings,
            incoming: incoming.settings,
            preferIncoming: preferIncomingScalarSettings
        )

        // 9. Merge recentSiteIds & searchPrefs
        var recentSites: [String] = []
        for id in incoming.recentSiteIds + local.recentSiteIds where !recentSites.contains(id) {
            recentSites.append(id)
        }

        var recentSearches: [String] = []
        for q in incoming.searchPrefs.recentSearches + local.searchPrefs.recentSearches where !recentSearches.contains(q) {
            recentSearches.append(q)
        }
        let excludedSites = Array(Set(local.searchPrefs.excludedSiteIds).union(incoming.searchPrefs.excludedSiteIds)).sorted()

        let resolvedLastSiteId: String? = {
            let candidate = incoming.lastSiteId ?? local.lastSiteId
            if let candidate, let prefix = candidate.components(separatedBy: "::").first,
               mergedDeleted.subscriptions[prefix] != nil, !survivingSubIds.contains(prefix) {
                return nil
            }
            return candidate
        }()

        let mergedCloudDrive = mergeCloudDriveConfig(
            local: local.cloudDriveConfig,
            incoming: incoming.cloudDriveConfig,
            deletedMountedDrives: mergedDeleted.mountedDrives
        )

        var followedMap: [String: FollowedLiveStreamer] = [:]
        for item in local.followedLiveStreamers { followedMap[item.id] = item }
        for item in incoming.followedLiveStreamers {
            if let existing = followedMap[item.id], existing.followedAt > item.followedAt {
                continue
            }
            followedMap[item.id] = item
        }
        let mergedFollowedStreamers = followedMap.values
            .filter { item in
                if let deletedAt = mergedDeleted.followedLiveStreamers[item.id], deletedAt > item.followedAt {
                    return false
                }
                return true
            }
            .sorted { $0.followedAt > $1.followedAt }

        var mergedBiliSearches: [String] = []
        for term in (local.bilibiliSearchHistory ?? []) + (incoming.bilibiliSearchHistory ?? []) {
            let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty && !mergedBiliSearches.contains(trimmed) {
                mergedBiliSearches.append(trimmed)
            }
        }

        let saved = Dictionary((local.discoverWatchlist + incoming.discoverWatchlist).map { ($0.id, $0) },
                               uniquingKeysWith: { $0.addedAt >= $1.addedAt ? $0 : $1 })
        let watchlist = saved.values.filter { (mergedDeleted.watchlist[$0.id] ?? -1) < $0.addedAt }
            .sorted { $0.addedAt == $1.addedAt ? $0.id < $1.id : $0.addedAt > $1.addedAt }
        return CinemaStoreDocument(
            format: "kino-film-backup-v1",
            exportedAt: Date().timeIntervalSince1970 * 1000,
            settings: mergedSettings,
            subscriptions: mergedSubs,
            sitePreferences: mergedSitePrefs,
            cachedSites: mergedCachedSites,
            history: mergedHistory,
            favorites: mergedFavorites,
            lastSiteId: resolvedLastSiteId,
            recentSiteIds: Array(recentSites.prefix(8)),
            liveSources: mergedLiveSources,
            liveFavorites: mergedLiveFavs,
            lastLiveSourceId: incoming.lastLiveSourceId ?? local.lastLiveSourceId,
            lastLiveChannelId: incoming.lastLiveChannelId ?? local.lastLiveChannelId,
            livePrefs: incoming.livePrefs ?? local.livePrefs,
            angelLiveSources: mergedAngelSources,
            angelLiveCookies: mergedAngelCookies,
            searchPrefs: SearchPreferences(
                recentSearches: Array(recentSearches.prefix(20)),
                excludedSiteIds: excludedSites
            ),
            windowBounds: incoming.windowBounds ?? local.windowBounds,
            showMemories: memoryMap,
            deletedRecords: mergedDeleted.isEmpty ? nil : mergedDeleted,
            cloudDriveConfig: mergedCloudDrive,
            followedLiveStreamers: mergedFollowedStreamers,
            bilibiliSearchHistory: mergedBiliSearches.isEmpty ? nil : Array(mergedBiliSearches.prefix(20)),
            discoverWatchlist: watchlist
        )
    }

    private static func mergeCloudDriveConfig(
        local: CloudDriveMountConfig?,
        incoming: CloudDriveMountConfig?,
        deletedMountedDrives: [String: Double]
    ) -> CloudDriveMountConfig? {
        guard local != nil || incoming != nil else { return nil }
        let loc = local ?? CloudDriveMountConfig()
        let inc = incoming ?? CloudDriveMountConfig()

        // 1. Merge per-provider credentials (newer updatedAt wins; non-empty secret preserved when peer stripped secrets)
        var mergedCreds = loc.credentials
        for (key, incCred) in inc.credentials {
            if let locCred = mergedCreds[key] {
                let incHasSecret = !incCred.cookieOrToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || !incCred.password.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                let locHasSecret = !locCred.cookieOrToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || !locCred.password.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

                if incCred.updatedAt >= locCred.updatedAt {
                    var chosen = incCred
                    if !incHasSecret && locHasSecret {
                        chosen.cookieOrToken = locCred.cookieOrToken
                        chosen.password = locCred.password
                    }
                    mergedCreds[key] = chosen
                } else if !locHasSecret && incHasSecret {
                    mergedCreds[key] = incCred
                }
            } else {
                mergedCreds[key] = incCred
            }
        }

        // 2. Merge mounted Alist/WebDAV drives (newer updatedAt wins, respecting deletion tombstones)
        var driveMap: [String: MountedDriveSource] = [:]
        var driveOrder: [String] = []
        for d in loc.mountedDrives {
            driveMap[d.id] = d
            driveOrder.append(d.id)
        }
        for d in inc.mountedDrives {
            if let existing = driveMap[d.id] {
                if d.updatedAt >= existing.updatedAt {
                    var chosen = d
                    if chosen.password.isEmpty && !existing.password.isEmpty {
                        chosen.password = existing.password
                    }
                    if chosen.token.isEmpty && !existing.token.isEmpty {
                        chosen.token = existing.token
                    }
                    driveMap[d.id] = chosen
                }
            } else {
                driveMap[d.id] = d
                driveOrder.append(d.id)
            }
        }
        let survivingDrives = driveOrder.compactMap { id -> MountedDriveSource? in
            guard let drive = driveMap[id] else { return nil }
            if let deletedAt = deletedMountedDrives[id], deletedAt > drive.updatedAt {
                return nil
            }
            return drive
        }

        let useIncomingMeta = inc.updatedAt >= loc.updatedAt
        return CloudDriveMountConfig(
            credentials: mergedCreds,
            mountedDrives: survivingDrives,
            preferredPlayOrder: useIncomingMeta ? inc.preferredPlayOrder : loc.preferredPlayOrder,
            syncConfigAcrossDevices: loc.syncConfigAcrossDevices,
            updatedAt: max(loc.updatedAt, inc.updatedAt)
        )
    }

    private static func mergeSettings(
        local: DesktopAppSettingsSnapshot?,
        incoming: DesktopAppSettingsSnapshot?,
        preferIncoming: Bool
    ) -> DesktopAppSettingsSnapshot? {
        guard let incoming else { return local }
        guard let local else { return incoming }

        var mergedExtra = local.extra
        for (k, v) in incoming.extra {
            mergedExtra[k] = v
        }

        let mergedDanmu: DanmuSettings?
        if let locD = local.danmu, let incD = incoming.danmu {
            var serversByURL: [String: DanmuServerConfig] = [:]
            var serverOrder: [String] = []
            for s in locD.servers {
                let norm = s.url.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
                serversByURL[norm] = s
                serverOrder.append(norm)
            }
            for s in incD.servers {
                let norm = s.url.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
                if serversByURL[norm] == nil {
                    serverOrder.append(norm)
                }
                serversByURL[norm] = preferIncoming ? s : (serversByURL[norm] ?? s)
            }
            var mergedWords: [String] = []
            for w in locD.blockWords + incD.blockWords where !mergedWords.contains(w) {
                mergedWords.append(w)
            }
            let base = preferIncoming ? incD : locD
            mergedDanmu = DanmuSettings(
                enabled: base.enabled,
                fontSize: base.fontSize,
                opacity: base.opacity,
                speed: base.speed,
                areaLimit: base.areaLimit,
                displayPosition: base.displayPosition,
                timeOffset: base.timeOffset,
                blockWords: mergedWords,
                servers: serverOrder.compactMap { serversByURL[$0] },
                lineSpacing: base.lineSpacing,
                density: base.density,
                fontWeightBold: base.fontWeightBold,
                strokeWidth: base.strokeWidth,
                allowScroll: base.allowScroll,
                allowTop: base.allowTop,
                allowBottom: base.allowBottom,
                allowColorful: base.allowColorful,
                antiOverlap: base.antiOverlap
            )
        } else {
            mergedDanmu = incoming.danmu ?? local.danmu
        }

        return DesktopAppSettingsSnapshot(
            defaultSpeed: preferIncoming ? (incoming.defaultSpeed ?? local.defaultSpeed) : (local.defaultSpeed ?? incoming.defaultSpeed),
            holdSpeed: preferIncoming ? (incoming.holdSpeed ?? local.holdSpeed) : (local.holdSpeed ?? incoming.holdSpeed),
            rememberSpeedAcrossEpisodes: preferIncoming
                ? (incoming.rememberSpeedAcrossEpisodes ?? local.rememberSpeedAcrossEpisodes)
                : (local.rememberSpeedAcrossEpisodes ?? incoming.rememberSpeedAcrossEpisodes),
            autoCropBlackBars: preferIncoming
                ? (incoming.autoCropBlackBars ?? local.autoCropBlackBars)
                : (local.autoCropBlackBars ?? incoming.autoCropBlackBars),
            videoScaleMode: preferIncoming
                ? (incoming.videoScaleMode ?? local.videoScaleMode)
                : (local.videoScaleMode ?? incoming.videoScaleMode),
            danmu: mergedDanmu,
            extra: mergedExtra
        )
    }
}
