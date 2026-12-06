import Combine
import Foundation

/// Atomic JSON-backed local persistence store mirroring desktop `cinema-store.json` with `.bak` crash recovery.
/// Manages VOD subscriptions, merged sites, watch history, favorites, per-show playback memory, and danmu settings.
@MainActor
public final class LocalStore: ObservableObject {
    @Published public private(set) var document: CinemaStoreDocument
    @Published public var webdavConfig: WebDAVConfig {
        didSet { persistWebDAVConfig() }
    }

    public let storageDirectory: URL
    private let storeFileURL: URL
    private let backupFileURL: URL
    private let webdavConfigURL: URL
    private var flushWorkItem: DispatchWorkItem?

    public init(storageDirectory: URL? = nil) {
        let baseDir: URL
        if let storageDirectory {
            baseDir = storageDirectory
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            baseDir = appSupport.appendingPathComponent("Lgerkino", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: baseDir, withIntermediateDirectories: true)

        self.storageDirectory = baseDir
        self.storeFileURL = baseDir.appendingPathComponent("cinema-store.json")
        self.backupFileURL = baseDir.appendingPathComponent("cinema-store.json.bak")
        self.webdavConfigURL = baseDir.appendingPathComponent("webdav-config.json")

        self.document = Self.loadDocument(primary: storeFileURL, backup: backupFileURL)
        self.webdavConfig = Self.loadWebDAVConfig(url: webdavConfigURL)
    }

    // MARK: - Computed Views

    public var subscriptions: [SubscriptionItem] {
        document.subscriptions
    }

    public var history: [WatchHistoryItem] {
        document.history.sorted { $0.updatedAt > $1.updatedAt }
    }

    public var favorites: [FavoriteItem] {
        document.favorites.sorted { $0.addedAt > $1.addedAt }
    }

    public var danmuSettings: DanmuSettings {
        document.settings?.danmu ?? .default
    }

    public var lastSiteId: String? {
        document.lastSiteId
    }

    public var recentSiteIds: [String] {
        document.recentSiteIds
    }

    public var liveSources: [LiveSourceItem] {
        document.liveSources
    }

    public var liveFavorites: [LiveFavoriteItem] {
        document.liveFavorites.sorted { $0.addedAt > $1.addedAt }
    }

    public var lastLiveSourceId: String? {
        document.lastLiveSourceId
    }

    public var lastLiveChannelId: String? {
        document.lastLiveChannelId
    }

    public var angelLiveSources: [AngelLiveSourceItem] {
        document.angelLiveSources
    }

    public var angelLiveCookies: [String: String] {
        document.angelLiveCookies
    }

    /// Returns all installed/discovered Angel Live plugins across enabled sources.
    public var enabledAngelLivePlugins: [AngelLivePluginMeta] {
        document.angelLiveSources
            .filter(\.enabled)
            .flatMap { $0.plugins ?? [] }
    }

    /// Returns all sites across enabled subscriptions with user `sitePreferences` (hidden/order) applied.
    public func mergedSites(includeHidden: Bool = false) -> [SiteConfig] {
        let enabledSubIds = Set(document.subscriptions.filter(\.enabled).map(\.id))
        var all: [SiteConfig] = []

        for sub in document.subscriptions where enabledSubIds.contains(sub.id) {
            let sites = document.cachedSites[sub.id] ?? []
            for site in sites {
                var resolved = site
                if let pref = document.sitePreferences[site.id] {
                    resolved.hidden = pref.hidden
                    resolved.order = pref.order
                }
                if (resolved.baseUrl ?? "").isEmpty, let rt = sub.runtimeUrl, !rt.isEmpty {
                    resolved.baseUrl = rt
                }
                if includeHidden || !resolved.hidden {
                    all.append(resolved)
                }
            }
        }

        return all.sorted { lhs, rhs in
            if lhs.order != rhs.order { return lhs.order < rhs.order }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    public func site(for siteId: String) -> SiteConfig? {
        for sub in document.subscriptions {
            if var matched = (document.cachedSites[sub.id] ?? []).first(where: { $0.id == siteId }) {
                if let pref = document.sitePreferences[matched.id] {
                    matched.hidden = pref.hidden
                    matched.order = pref.order
                }
                if (matched.baseUrl ?? "").isEmpty, let rt = sub.runtimeUrl, !rt.isEmpty {
                    matched.baseUrl = rt
                }
                return matched
            }
        }
        return nil
    }

    public func preferredActiveSite() -> SiteConfig? {
        let visible = mergedSites(includeHidden: false)
        if let lastId = document.lastSiteId,
           let matched = visible.first(where: { $0.id == lastId }) {
            return matched
        }
        // Prefer non-utility real VOD sites first
        return visible.first(where: { !$0.isUtilityStub }) ?? visible.first
    }

    // MARK: - Subscriptions & Sites Mutations

    public func upsertSubscription(_ sub: SubscriptionItem) {
        var next = document
        if let idx = next.subscriptions.firstIndex(where: { $0.id == sub.id }) {
            next.subscriptions[idx] = sub
        } else {
            next.subscriptions.append(sub)
        }
        document = next
        persist(immediate: true)
    }

    public func removeSubscription(id: String) {
        var next = document
        next.subscriptions.removeAll { $0.id == id }
        next.cachedSites.removeValue(forKey: id)
        next.liveSources.removeAll { $0.origin == .tvbox && $0.subscriptionId == id }
        if let lastId = next.lastSiteId, lastId.hasPrefix("\(id)::") {
            next.lastSiteId = nil
        }
        document = next
        persist(immediate: true)
    }

    public func setCachedSites(for subscriptionId: String, sites: [SiteConfig], tvBoxLiveSources: [LiveSourceItem] = []) {
        var next = document
        next.cachedSites[subscriptionId] = sites
        if let idx = next.subscriptions.firstIndex(where: { $0.id == subscriptionId }) {
            next.subscriptions[idx].siteCount = sites.count
            next.subscriptions[idx].lastUpdatedAt = Date().timeIntervalSince1970 * 1000
            next.subscriptions[idx].lastError = nil
        }
        if !tvBoxLiveSources.isEmpty {
            let discoveredIds = Set(tvBoxLiveSources.map(\.id))
            next.liveSources.removeAll {
                $0.origin == .tvbox && $0.subscriptionId == subscriptionId && !discoveredIds.contains($0.id)
            }
            for live in tvBoxLiveSources {
                if let idx = next.liveSources.firstIndex(where: { $0.id == live.id }) {
                    next.liveSources[idx] = live
                } else {
                    next.liveSources.append(live)
                }
            }
        }
        document = next
        persist(immediate: true)
    }

    public func recordSubscriptionError(id: String, error: String) {
        var next = document
        if let idx = next.subscriptions.firstIndex(where: { $0.id == id }) {
            next.subscriptions[idx].lastError = error
        }
        document = next
        persist(immediate: false)
    }

    public func setSiteHidden(siteId: String, hidden: Bool) {
        var next = document
        let existing = next.sitePreferences[siteId] ?? SitePreference(hidden: false, order: 999)
        next.sitePreferences[siteId] = SitePreference(hidden: hidden, order: existing.order)
        document = next
        persist(immediate: true)
    }

    public func setSiteOrder(orderedSiteIds: [String]) {
        var next = document
        for (idx, siteId) in orderedSiteIds.enumerated() {
            let existing = next.sitePreferences[siteId] ?? SitePreference(hidden: false, order: idx)
            next.sitePreferences[siteId] = SitePreference(hidden: existing.hidden, order: idx)
        }
        document = next
        persist(immediate: true)
    }

    public func selectActiveSite(_ siteId: String) {
        var next = document
        next.lastSiteId = siteId
        var recent = next.recentSiteIds.filter { $0 != siteId }
        recent.insert(siteId, at: 0)
        next.recentSiteIds = Array(recent.prefix(8))
        document = next
        persist(immediate: false)
    }

    // MARK: - Watch History & Favorites

    public func historyItem(for showId: String) -> WatchHistoryItem? {
        document.history.first { $0.id == showId }
    }

    public func upsertHistory(_ item: WatchHistoryItem, immediate: Bool = false) {
        var next = document
        next.history.removeAll { $0.id == item.id }
        next.history.insert(item, at: 0)
        if next.history.count > 250 {
            next.history = Array(next.history.prefix(250))
        }
        document = next
        persist(immediate: immediate)
    }

    public func removeHistory(id: String) {
        var next = document
        next.history.removeAll { $0.id == id }
        document = next
        persist(immediate: true)
    }

    public func clearHistory() {
        var next = document
        next.history = []
        document = next
        persist(immediate: true)
    }

    public func isFavorited(showId: String) -> Bool {
        document.favorites.contains { $0.id == showId }
    }

    @discardableResult
    public func toggleFavorite(from item: VodItem) -> Bool {
        let favId = item.id
        var next = document
        if next.favorites.contains(where: { $0.id == favId }) {
            next.favorites.removeAll { $0.id == favId }
            document = next
            persist(immediate: true)
            return false
        } else {
            let fav = FavoriteItem(
                id: favId,
                siteId: item.siteId,
                siteName: item.siteName,
                vodId: item.vodId,
                vodName: item.vodName,
                vodPic: item.vodPic,
                vodRemarks: item.vodRemarks,
                vodYear: item.vodYear,
                addedAt: Date().timeIntervalSince1970 * 1000
            )
            next.favorites.insert(fav, at: 0)
            document = next
            persist(immediate: true)
            return true
        }
    }

    public func removeFavorite(id: String) {
        var next = document
        next.favorites.removeAll { $0.id == id }
        document = next
        persist(immediate: true)
    }

    // MARK: - Per-Show Playback Memory (Speed + Intro/Outro Skip)

    public func showMemory(for showId: String) -> ShowPlaybackMemory {
        document.showMemories[showId] ?? ShowPlaybackMemory(showId: showId)
    }

    public func updateShowMemory(_ memory: ShowPlaybackMemory) {
        var copy = memory
        copy.updatedAt = Date().timeIntervalSince1970 * 1000
        var next = document
        next.showMemories[copy.showId] = copy
        document = next
        persist(immediate: false)
    }

    // MARK: - Danmu Settings

    public func updateDanmuSettings(_ updated: DanmuSettings) {
        var next = document
        var settings = next.settings ?? DesktopAppSettingsSnapshot()
        settings.danmu = updated
        next.settings = settings
        document = next
        persist(immediate: true)
    }

    // MARK: - IPTV Live Sources & Channel Favorites

    public func upsertLiveSource(_ source: LiveSourceItem) {
        var next = document
        if let idx = next.liveSources.firstIndex(where: { $0.id == source.id }) {
            next.liveSources[idx] = source
        } else {
            next.liveSources.append(source)
        }
        document = next
        persist(immediate: true)
    }

    public func removeLiveSource(id: String) {
        var next = document
        next.liveSources.removeAll { $0.id == id }
        if next.lastLiveSourceId == id {
            next.lastLiveSourceId = next.liveSources.first(where: \.enabled)?.id
            next.lastLiveChannelId = nil
        }
        document = next
        persist(immediate: true)
    }

    public func toggleLiveSource(id: String, enabled: Bool) {
        var next = document
        if let idx = next.liveSources.firstIndex(where: { $0.id == id }) {
            next.liveSources[idx].enabled = enabled
            document = next
            persist(immediate: true)
        }
    }

    public func selectLastLiveSource(_ sourceId: String?) {
        var next = document
        next.lastLiveSourceId = sourceId
        document = next
        persist(immediate: false)
    }

    public func selectLastLiveChannel(_ channelId: String?) {
        var next = document
        next.lastLiveChannelId = channelId
        document = next
        persist(immediate: false)
    }

    public func isLiveFavorited(sourceId: String, channelName: String) -> Bool {
        let targetId = Self.liveFavoriteKey(sourceId: sourceId, channelName: channelName)
        return document.liveFavorites.contains { $0.id == targetId || ($0.sourceId == sourceId && $0.channelName == channelName) }
    }

    @discardableResult
    public func toggleLiveFavorite(channel: LiveChannel, sourceId: String, sourceName: String) -> Bool {
        let favId = Self.liveFavoriteKey(sourceId: sourceId, channelName: channel.name)
        var next = document
        if next.liveFavorites.contains(where: { $0.id == favId || ($0.sourceId == sourceId && $0.channelName == channel.name) }) {
            next.liveFavorites.removeAll { $0.id == favId || ($0.sourceId == sourceId && $0.channelName == channel.name) }
            document = next
            persist(immediate: true)
            return false
        } else {
            let item = LiveFavoriteItem(
                id: favId,
                sourceId: sourceId,
                sourceName: sourceName,
                channelName: channel.name,
                group: channel.group,
                logo: channel.logo,
                lines: channel.lines,
                addedAt: Date().timeIntervalSince1970 * 1000
            )
            next.liveFavorites.insert(item, at: 0)
            document = next
            persist(immediate: true)
            return true
        }
    }

    public func removeLiveFavorite(id: String) {
        var next = document
        next.liveFavorites.removeAll { $0.id == id }
        document = next
        persist(immediate: true)
    }

    private static func liveFavoriteKey(sourceId: String, channelName: String) -> String {
        "\(sourceId)::\(channelName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())"
    }

    // MARK: - Angel Live Plugin Sources & Platform Cookies

    public func upsertAngelLiveSource(_ source: AngelLiveSourceItem) {
        var next = document
        if let idx = next.angelLiveSources.firstIndex(where: { $0.id == source.id }) {
            next.angelLiveSources[idx] = source
        } else {
            next.angelLiveSources.append(source)
        }
        document = next
        persist(immediate: true)
    }

    public func removeAngelLiveSource(id: String) {
        var next = document
        next.angelLiveSources.removeAll { $0.id == id }
        document = next
        persist(immediate: true)
    }

    public func toggleAngelLiveSource(id: String, enabled: Bool) {
        var next = document
        if let idx = next.angelLiveSources.firstIndex(where: { $0.id == id }) {
            next.angelLiveSources[idx].enabled = enabled
            document = next
            persist(immediate: true)
        }
    }

    public func setAngelLiveCookie(_ cookie: String, for platformId: String) {
        let key = platformId.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !key.isEmpty else { return }
        let trimmed = cookie.trimmingCharacters(in: .whitespacesAndNewlines)
        var next = document
        if trimmed.isEmpty {
            next.angelLiveCookies.removeValue(forKey: key)
        } else {
            next.angelLiveCookies[key] = trimmed
        }
        document = next
        persist(immediate: true)
    }

    // MARK: - Desktop Backup Import / Export & Merge

    public func exportBackupData() throws -> Data {
        try CinemaBackupCodec.encode(document)
    }

    @discardableResult
    public func importBackupData(_ data: Data, mergeWithExisting: Bool = true) throws -> BackupImportSummary {
        let incoming = try CinemaBackupCodec.decode(data: data)
        if mergeWithExisting {
            document = CinemaBackupCodec.merge(local: document, incoming: incoming, preferIncomingScalarSettings: true)
        } else {
            document = incoming
        }
        persist(immediate: true)

        let totalSites = document.cachedSites.values.reduce(0) { $0 + $1.count }
        return BackupImportSummary(
            subscriptionsCount: document.subscriptions.count,
            cachedSitesCount: totalSites,
            historyCount: document.history.count,
            favoritesCount: document.favorites.count,
            liveSourcesCount: document.liveSources.count,
            angelLiveSourcesCount: document.angelLiveSources.count,
            danmuServersCount: document.settings?.danmu?.servers.count ?? 0
        )
    }

    public func replaceDocumentAfterSync(_ merged: CinemaStoreDocument) {
        document = merged
        persist(immediate: true)
    }

    // MARK: - Atomic Disk Persistence

    public func persist(immediate: Bool) {
        flushWorkItem?.cancel()
        if immediate {
            writeSnapshotToDisk(document)
            return
        }
        let snapshot = document
        let work = DispatchWorkItem { [weak self] in
            self?.writeSnapshotToDisk(snapshot)
        }
        flushWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    private func writeSnapshotToDisk(_ snapshot: CinemaStoreDocument) {
        do {
            let data = try CinemaBackupCodec.encode(snapshot)
            let fm = FileManager.default
            if fm.fileExists(atPath: storeFileURL.path) {
                try? fm.removeItem(at: backupFileURL)
                try? fm.copyItem(at: storeFileURL, to: backupFileURL)
            }
            try data.write(to: storeFileURL, options: .atomic)
        } catch {
            // Non-fatal persistence error; keep in-memory state intact
        }
    }

    private static func loadDocument(primary: URL, backup: URL) -> CinemaStoreDocument {
        if let data = try? Data(contentsOf: primary),
           let doc = try? CinemaBackupCodec.decode(data: data) {
            return doc
        }
        if let data = try? Data(contentsOf: backup),
           let doc = try? CinemaBackupCodec.decode(data: data) {
            return doc
        }
        return CinemaStoreDocument(
            settings: DesktopAppSettingsSnapshot(danmu: .default)
        )
    }

    private func persistWebDAVConfig() {
        if let data = try? JSONEncoder().encode(webdavConfig) {
            try? data.write(to: webdavConfigURL, options: .atomic)
        }
    }

    private static func loadWebDAVConfig(url: URL) -> WebDAVConfig {
        guard let data = try? Data(contentsOf: url),
              let cfg = try? JSONDecoder().decode(WebDAVConfig.self, from: data) else {
            return WebDAVConfig()
        }
        return cfg
    }
}
