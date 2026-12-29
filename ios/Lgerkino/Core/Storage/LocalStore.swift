import Combine
import Foundation

/// Atomic JSON-backed local persistence store mirroring desktop `cinema-store.json` with `.bak` crash recovery.
/// Manages VOD subscriptions, merged sites, watch history, favorites, per-show playback memory, and danmu settings.
@MainActor
public final class LocalStore: ObservableObject {
    @Published public private(set) var document: CinemaStoreDocument {
        didSet {
            sortedHistory = nil
            // History, favorites and position checkpoints leave the site catalog unchanged.
            if document.subscriptions != oldValue.subscriptions ||
                document.cachedSites != oldValue.cachedSites ||
                document.sitePreferences != oldValue.sitePreferences ||
                document.cloudDriveConfig?.mountedDrives != oldValue.cloudDriveConfig?.mountedDrives {
                visibleSites = nil
                allSites = nil
                // @Published emits before assignment. Only reconcile after the new
                // subscription data and cache invalidation are both visible.
                sitesDidChange.send()
            }
        }
    }
    @Published private(set) var saveFailed = false
    @Published private(set) var syncSettingsSaveFailed = false
    private var sortedHistory: [WatchHistoryItem]?
    private var visibleSites: [SiteConfig]?
    private var allSites: [SiteConfig]?
    let sitesDidChange = PassthroughSubject<Void, Never>()
    @Published public var iCloudSyncConfig: ICloudSyncConfig {
        didSet { persistICloudSyncConfig() }
    }

    public let storageDirectory: URL
    private let storeFileURL: URL
    private let backupFileURL: URL
    private let iCloudSyncConfigURL: URL
    private nonisolated static let sharedIOQueue = DispatchQueue(label: "com.lgerkino.localstore.io", qos: .utility)
    private let ioQueue = LocalStore.sharedIOQueue
    private var flushWorkItem: DispatchWorkItem?

    struct LaunchData: Sendable {
        let directory: URL
        let document: CinemaStoreDocument
        let syncConfig: ICloudSyncConfig
        let scrubbed: Bool
    }

    nonisolated static func readLaunchData(storageDirectory: URL? = nil) -> LaunchData {
        let baseDir: URL
        if let storageDirectory {
            baseDir = storageDirectory
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            baseDir = appSupport.appendingPathComponent("Lgerkino", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: baseDir, withIntermediateDirectories: true)

        let storeFileURL = baseDir.appendingPathComponent("cinema-store.json")
        let backupFileURL = baseDir.appendingPathComponent("cinema-store.json.bak")
        let iCloudSyncConfigURL = baseDir.appendingPathComponent("icloud-sync-config.json")

        // Drain any queued async snapshot writes before loading from disk so rapid reloads remain deterministic
        Self.sharedIOQueue.sync {}
        var loadedDoc = Self.loadDocument(primary: storeFileURL, backup: backupFileURL)
        var scrubbedAny = false
        let catPawSubIds = Set(
            loadedDoc.subscriptions
                .filter { CatPawBundleHelper.isCatPawSubscriptionURL($0.url) }
                .map(\.id)
        )
        for (subId, sites) in loadedDoc.cachedSites {
            let isCatPawSub = catPawSubIds.contains(subId)
            let clean = sites.filter { site in
                if isCatPawSub && site.apiType != 14 {
                    return false
                }
                let badName = site.name.count > 120
                    || site.name.contains("Object.defineProperty")
                    || site.name.contains("thread-stream")
                    || site.name.hasPrefix("const ")
                    || site.name.contains("return{")
                    || site.name.contains("escapeHtml(")
                    || site.name.contains("function(")
                    || site.name.contains("duration||")
                let badApi = site.api.contains("git+http") || site.api.count > 1000
                return !badName && !badApi
            }
            if clean.count != sites.count {
                loadedDoc.cachedSites[subId] = clean
                if let subIdx = loadedDoc.subscriptions.firstIndex(where: { $0.id == subId }) {
                    loadedDoc.subscriptions[subIdx].siteCount = clean.count
                    if isCatPawSub && clean.isEmpty {
                        loadedDoc.subscriptions[subIdx].lastError = nil
                    }
                }
                scrubbedAny = true
            }
        }
        if scrubbedAny, let lastId = loadedDoc.lastSiteId {
            let allIds = Set(loadedDoc.cachedSites.values.flatMap { $0.map(\.id) })
            if !allIds.contains(lastId) {
                loadedDoc.lastSiteId = nil
            }
        }

        return LaunchData(directory: baseDir, document: loadedDoc,
                          syncConfig: loadICloudSyncConfig(url: iCloudSyncConfigURL), scrubbed: scrubbedAny)
    }

    public convenience init(storageDirectory: URL? = nil) {
        self.init(launch: Self.readLaunchData(storageDirectory: storageDirectory))
    }

    init(launch: LaunchData) {
        let baseDir = launch.directory
        self.storageDirectory = baseDir
        self.storeFileURL = baseDir.appendingPathComponent("cinema-store.json")
        self.backupFileURL = baseDir.appendingPathComponent("cinema-store.json.bak")
        self.iCloudSyncConfigURL = baseDir.appendingPathComponent("icloud-sync-config.json")

        self.document = launch.document
        self.iCloudSyncConfig = launch.syncConfig
        if launch.scrubbed {
            persist(immediate: true)
        }
    }

    // MARK: - Computed Views

    public var subscriptions: [SubscriptionItem] {
        document.subscriptions
    }

    public var history: [WatchHistoryItem] {
        if let sortedHistory { return sortedHistory }
        let ordered = document.history.sorted { $0.updatedAt > $1.updatedAt }
        sortedHistory = ordered
        return ordered
    }

    public var favorites: [FavoriteItem] {
        document.favorites.sorted { $0.addedAt > $1.addedAt }
    }

    public var discoverWatchlist: [DiscoverWatchlistItem] {
        document.discoverWatchlist.sorted { $0.addedAt > $1.addedAt }
    }

    public func isInDiscoverWatchlist(id: String) -> Bool {
        document.discoverWatchlist.contains { $0.id == id }
    }

    @discardableResult
    public func toggleDiscoverWatchlist(_ item: DiscoverItem) -> Bool {
        var next = document
        if let idx = next.discoverWatchlist.firstIndex(where: { $0.id == item.id }) {
            removeFromDiscoverWatchlist(id: next.discoverWatchlist[idx].id)
            return false
        } else {
            next.deletedRecords?.watchlist.removeValue(forKey: item.id)
            next.discoverWatchlist.insert(DiscoverWatchlistItem(from: item), at: 0)
            document = next
            persist(immediate: true)
            return true
        }
    }

    public func removeFromDiscoverWatchlist(id: String) {
        var next = document
        let before = next.discoverWatchlist.count
        next.discoverWatchlist.removeAll { $0.id == id }
        guard next.discoverWatchlist.count != before else { return }
        var deleted = next.deletedRecords ?? DeletedRecordsSnapshot()
        deleted.watchlist[id] = Date().timeIntervalSince1970 * 1000
        next.deletedRecords = deleted
        document = next
        persist(immediate: true)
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

    public var followedLiveStreamers: [FollowedLiveStreamer] {
        document.followedLiveStreamers.sorted { $0.followedAt > $1.followedAt }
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

    /// Unified local Cloud Drive Mount & Config Center configuration (synced with iPad).
    public var cloudDriveConfig: CloudDriveMountConfig {
        document.cloudDriveConfig ?? CloudDriveMountConfig()
    }

    /// Document snapshot prepared for external sync / backup (respects `syncConfigAcrossDevices`).
    public var documentForExternalSync: CinemaStoreDocument {
        externalSnapshot(document)
    }

    func externalSnapshot(_ snapshot: CinemaStoreDocument) -> CinemaStoreDocument {
        var copy = snapshot
        if !cloudDriveConfig.syncConfigAcrossDevices || snapshot.cloudDriveConfig?.syncConfigAcrossDevices == false {
            copy.cloudDriveConfig = nil
            copy.deletedRecords?.mountedDrives = [:]
        }
        return copy
    }

    /// Returns true if the URL string is empty, points to a desktop loopback address (`127.0.0.1` / `localhost`),
    /// or carries a malformed / half-typed IPv4 host such as `http://192.168.1.` (which iOS reports as
    /// "未能找到使用指定主机名的服务器").
    nonisolated public static func isLoopbackAddress(_ raw: String?) -> Bool {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !trimmed.isEmpty else {
            return true
        }
        if isMalformedIPv4Host(trimmed) { return true }
        return trimmed.contains("127.0.0.1")
            || trimmed.contains("localhost")
            || trimmed.contains("0.0.0.0")
            || trimmed.contains("[::1]")
    }

    /// True when the host part consists only of digits and dots yet is not a complete valid IPv4 address.
    nonisolated public static func isMalformedIPv4Host(_ raw: String) -> Bool {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let range = s.range(of: "://") { s = String(s[range.upperBound...]) }
        if let slash = s.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) { s = String(s[..<slash]) }
        if let colon = s.lastIndex(of: ":") { s = String(s[..<colon]) }
        guard !s.isEmpty, s.contains("."),
              s.allSatisfy({ $0.isNumber || $0 == "." }) else {
            return false
        }
        let octets = s.split(separator: ".", omittingEmptySubsequences: false)
        guard octets.count == 4 else { return true }
        return !octets.allSatisfy { part in
            if let v = Int(part), (0...255).contains(v) { return true }
            return false
        }
    }

    /// Normalizes a user-supplied LAN IP / host / URL into a clean CatVod runtime base URL.
    nonisolated public static func normalizeCatVodRuntimeURL(_ raw: String) -> String {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return "" }
        if !cleaned.lowercased().hasPrefix("http://") && !cleaned.lowercased().hasPrefix("https://") {
            cleaned = "http://\(cleaned)"
        }
        while cleaned.hasSuffix("/") {
            cleaned.removeLast()
        }
        if cleaned.lowercased().hasSuffix("/config") {
            cleaned = String(cleaned.dropLast("/config".count))
        }
        if let comps = URLComponents(string: cleaned),
           let host = comps.host,
           comps.port == nil,
           comps.path.isEmpty {
            let octets = host.split(separator: ".")
            if octets.count == 4 && octets.allSatisfy({ Int($0) != nil }) {
                cleaned += ":19988"
            }
        }
        return cleaned
    }

    /// Returns true when a site is not bound to an unreachable desktop loopback address.
    nonisolated public static func isSiteLikelyReachable(_ site: SiteConfig) -> Bool {
        if site.subscriptionType == .catvod {
            let apiLower = site.api.lowercased()
            if apiLower.hasPrefix("http://") || apiLower.hasPrefix("https://") {
                return !isLoopbackAddress(site.api)
            }
            return !isLoopbackAddress(site.baseUrl)
        }
        return !isLoopbackAddress(site.api)
    }

    /// Enabled CatVod subscriptions that still point to desktop loopback (`127.0.0.1` / `localhost`) or have no host.
    public var localLoopbackCatVodSubscriptions: [SubscriptionItem] {
        document.subscriptions.filter { sub in
            guard sub.enabled, sub.type == .catvod else { return false }
            let eff = (sub.runtimeUrl?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                ? sub.runtimeUrl
                : sub.url
            return Self.isLoopbackAddress(eff)
        }
    }

    /// Returns all sites across enabled subscriptions + locally mounted Alist/WebDAV drives with user `sitePreferences` applied.
    public func mergedSites(includeHidden: Bool = false) -> [SiteConfig] {
        if let cached = includeHidden ? allSites : visibleSites { return cached }
        var all: [SiteConfig] = []

        // 1. Locally mounted Alist / OpenList / WebDAV cloud drives from Config Center (appear at top of Cinema)
        let mounted = cloudDriveConfig.mountedDrives.filter { $0.isConfigured && (includeHidden || $0.enabled) }
        for (idx, drive) in mounted.enumerated() {
            var site = drive.toSiteConfig(order: -100 + idx)
            if let pref = document.sitePreferences[site.id] {
                site.hidden = pref.hidden || !drive.enabled
                site.order = pref.order
            }
            if includeHidden || !site.hidden {
                all.append(site)
            }
        }

        // 2. Subscription-sourced sites
        for sub in document.subscriptions where sub.enabled {
            let sites = document.cachedSites[sub.id] ?? []
            let subRuntime = sub.runtimeUrl?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            for site in sites {
                var resolved = site
                if let pref = document.sitePreferences[site.id] {
                    resolved.hidden = pref.hidden
                    resolved.order = pref.order
                }
                if sub.type == .catvod, !subRuntime.isEmpty {
                    resolved.baseUrl = subRuntime
                } else if (resolved.baseUrl ?? "").isEmpty, !subRuntime.isEmpty {
                    resolved.baseUrl = subRuntime
                }
                if includeHidden || !resolved.hidden {
                    all.append(resolved)
                }
            }
        }

        all.sort { lhs, rhs in
            if lhs.order != rhs.order { return lhs.order < rhs.order }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
        if includeHidden { allSites = all } else { visibleSites = all }
        return all
    }

    public func site(for siteId: String) -> SiteConfig? {
        if siteId.hasPrefix("mount::") {
            let mountId = String(siteId.dropFirst("mount::".count))
            if let idx = cloudDriveConfig.mountedDrives.firstIndex(where: { $0.id == mountId }) {
                var site = cloudDriveConfig.mountedDrives[idx].toSiteConfig(order: -100 + idx)
                if let pref = document.sitePreferences[site.id] {
                    site.hidden = pref.hidden
                    site.order = pref.order
                }
                return site
            }
        }
        for sub in document.subscriptions {
            if var matched = (document.cachedSites[sub.id] ?? []).first(where: { $0.id == siteId }) {
                if let pref = document.sitePreferences[matched.id] {
                    matched.hidden = pref.hidden
                    matched.order = pref.order
                }
                let subRuntime = sub.runtimeUrl?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if sub.type == .catvod, !subRuntime.isEmpty {
                    matched.baseUrl = subRuntime
                } else if (matched.baseUrl ?? "").isEmpty, !subRuntime.isEmpty {
                    matched.baseUrl = subRuntime
                }
                return matched
            }
        }
        return nil
    }

    public func preferredActiveSite() -> SiteConfig? {
        preferredActiveSite(in: mergedSites(includeHidden: false))
    }

    func preferredActiveSite(in visible: [SiteConfig]) -> SiteConfig? {
        let reachable = visible.lazy.filter { Self.isSiteLikelyReachable($0) }
        if let lastId = document.lastSiteId,
           let matched = visible.first(where: { $0.id == lastId }) {
            if Self.isSiteLikelyReachable(matched) || reachable.isEmpty {
                return matched
            }
        }
        // Prefer reachable non-utility real VOD sites first (skipping unreachable desktop 127.0.0.1 CatVod sites when alternatives exist)
        if let bestReachable = reachable.first(where: { !$0.isUtilityStub }) ?? reachable.first {
            return bestReachable
        }
        return visible.first(where: { !$0.isUtilityStub }) ?? visible.first
    }

    /// Updates matching CatVod subscription(s) and rewrites `baseUrl` on all their cached sites immediately.
    @discardableResult
    public func updateCatVodRuntimeHost(subscriptionId: String? = nil, newRuntimeURL: String) -> Int {
        let normalized = Self.normalizeCatVodRuntimeURL(newRuntimeURL)
        guard !normalized.isEmpty else { return 0 }

        var next = document
        var updatedCount = 0

        for idx in next.subscriptions.indices {
            let sub = next.subscriptions[idx]
            guard sub.type == .catvod else { continue }
            let shouldUpdate: Bool
            if let subscriptionId {
                shouldUpdate = sub.id == subscriptionId
            } else {
                let eff = (sub.runtimeUrl?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                    ? sub.runtimeUrl
                    : sub.url
                shouldUpdate = Self.isLoopbackAddress(eff)
            }
            guard shouldUpdate else { continue }

            next.subscriptions[idx].runtimeUrl = normalized
            next.subscriptions[idx].lastError = nil
            if Self.isLoopbackAddress(next.subscriptions[idx].url) {
                next.subscriptions[idx].url = normalized
            }
            if var sites = next.cachedSites[sub.id] {
                for sIdx in sites.indices {
                    sites[sIdx].baseUrl = normalized
                }
                next.cachedSites[sub.id] = sites
            }
            updatedCount += 1
        }

        if updatedCount > 0 {
            document = next
            persist(immediate: true)
        }
        return updatedCount
    }

    /// Removes all unreachable desktop `127.0.0.1` / `localhost` CatVod subscriptions and records deletion tombstones
    /// so they stay removed across iPhone ↔ iPad WebDAV/Gist/LAN sync.
    @discardableResult
    public func removeAllLoopbackCatVodSubscriptions() -> Int {
        let targets = localLoopbackCatVodSubscriptions.map(\.id)
        guard !targets.isEmpty else { return 0 }
        let nowMs = Date().timeIntervalSince1970 * 1000
        var next = document
        var deleted = next.deletedRecords ?? DeletedRecordsSnapshot()
        for id in targets {
            next.subscriptions.removeAll { $0.id == id }
            next.cachedSites.removeValue(forKey: id)
            next.liveSources.removeAll { $0.origin == .tvbox && $0.subscriptionId == id }
            if let lastId = next.lastSiteId, lastId.hasPrefix("\(id)::") {
                next.lastSiteId = nil
            }
            next.recentSiteIds.removeAll { $0.hasPrefix("\(id)::") }
            deleted.subscriptions[id] = nowMs
        }
        next.deletedRecords = deleted
        document = next
        persist(immediate: true)
        return targets.count
    }

    // MARK: - Subscriptions & Sites Mutations

    public func upsertSubscription(_ sub: SubscriptionItem) {
        var next = document
        if let idx = next.subscriptions.firstIndex(where: { $0.id == sub.id }) {
            next.subscriptions[idx] = sub
        } else {
            next.subscriptions.append(sub)
        }
        next.deletedRecords?.subscriptions.removeValue(forKey: sub.id)
        document = next
        persist(immediate: true)
    }

    public func removeSubscription(id: String) {
        let nowMs = Date().timeIntervalSince1970 * 1000
        var next = document
        next.subscriptions.removeAll { $0.id == id }
        next.cachedSites.removeValue(forKey: id)
        next.liveSources.removeAll { $0.origin == .tvbox && $0.subscriptionId == id }
        if let lastId = next.lastSiteId, lastId.hasPrefix("\(id)::") {
            next.lastSiteId = nil
        }
        next.recentSiteIds.removeAll { $0.hasPrefix("\(id)::") }
        var deleted = next.deletedRecords ?? DeletedRecordsSnapshot()
        deleted.subscriptions[id] = nowMs
        next.deletedRecords = deleted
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
        next.deletedRecords?.history.removeValue(forKey: item.id)
        document = next
        persist(immediate: immediate)
    }

    public func removeHistory(id: String) {
        let nowMs = Date().timeIntervalSince1970 * 1000
        var next = document
        PlaybackResumeStore.shared.removeHistory(showID: id)
        next.history.removeAll { $0.id == id }
        var deleted = next.deletedRecords ?? DeletedRecordsSnapshot()
        deleted.history[id] = nowMs
        next.deletedRecords = deleted
        document = next
        persist(immediate: true)
    }

    public func clearHistory() {
        PlaybackResumeStore.shared.removeHistory()
        let nowMs = Date().timeIntervalSince1970 * 1000
        var next = document
        var deleted = next.deletedRecords ?? DeletedRecordsSnapshot()
        for item in next.history {
            deleted.history[item.id] = nowMs
        }
        next.history = []
        next.deletedRecords = deleted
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
            let nowMs = Date().timeIntervalSince1970 * 1000
            next.favorites.removeAll { $0.id == favId }
            var deleted = next.deletedRecords ?? DeletedRecordsSnapshot()
            deleted.favorites[favId] = nowMs
            next.deletedRecords = deleted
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
            next.deletedRecords?.favorites.removeValue(forKey: favId)
            document = next
            persist(immediate: true)
            return true
        }
    }

    public func removeFavorite(id: String) {
        let nowMs = Date().timeIntervalSince1970 * 1000
        var next = document
        next.favorites.removeAll { $0.id == id }
        var deleted = next.deletedRecords ?? DeletedRecordsSnapshot()
        deleted.favorites[id] = nowMs
        next.deletedRecords = deleted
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
        persist(immediate: false)
    }

    // MARK: - IPTV Live Sources & Channel Favorites

    public func upsertLiveSource(_ source: LiveSourceItem) {
        var next = document
        if let idx = next.liveSources.firstIndex(where: { $0.id == source.id }) {
            next.liveSources[idx] = source
        } else {
            next.liveSources.append(source)
        }
        next.deletedRecords?.liveSources.removeValue(forKey: source.id)
        document = next
        persist(immediate: true)
    }

    public func removeLiveSource(id: String) {
        let nowMs = Date().timeIntervalSince1970 * 1000
        var next = document
        next.liveSources.removeAll { $0.id == id }
        if next.lastLiveSourceId == id {
            next.lastLiveSourceId = next.liveSources.first(where: \.enabled)?.id
            next.lastLiveChannelId = nil
        }
        var deleted = next.deletedRecords ?? DeletedRecordsSnapshot()
        deleted.liveSources[id] = nowMs
        next.deletedRecords = deleted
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
        next.deletedRecords?.angelLiveSources.removeValue(forKey: source.id)
        document = next
        persist(immediate: true)
    }

    public func removeAngelLiveSource(id: String) {
        let nowMs = Date().timeIntervalSince1970 * 1000
        var next = document
        next.angelLiveSources.removeAll { $0.id == id }
        var deleted = next.deletedRecords ?? DeletedRecordsSnapshot()
        deleted.angelLiveSources[id] = nowMs
        next.deletedRecords = deleted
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

    // MARK: - Followed Live Streamers (Cross-Platform)

    public func isLiveStreamerFollowed(platform: String, roomId: String) -> Bool {
        let targetId = FollowedLiveStreamer.makeID(platform: platform, roomId: roomId)
        return document.followedLiveStreamers.contains { $0.id == targetId }
    }

    @discardableResult
    public func toggleFollowLiveStreamer(_ room: AngelLiveRoom) -> Bool {
        let targetId = FollowedLiveStreamer.makeID(platform: room.platform, roomId: room.roomId)
        var next = document
        if next.followedLiveStreamers.contains(where: { $0.id == targetId }) {
            let nowMs = Date().timeIntervalSince1970 * 1000
            next.followedLiveStreamers.removeAll { $0.id == targetId }
            var deleted = next.deletedRecords ?? DeletedRecordsSnapshot()
            deleted.followedLiveStreamers[targetId] = nowMs
            next.deletedRecords = deleted
            document = next
            persist(immediate: true)
            return false
        } else {
            let entry = FollowedLiveStreamer(from: room)
            next.followedLiveStreamers.insert(entry, at: 0)
            next.deletedRecords?.followedLiveStreamers.removeValue(forKey: targetId)
            document = next
            persist(immediate: true)
            return true
        }
    }

    public func toggleFollowLiveStreamer(
        pluginKey: String,
        platform: String,
        platformName: String,
        roomId: String,
        userId: String?,
        userName: String,
        roomTitle: String,
        roomCover: String = "",
        userHeadImg: String = ""
    ) -> Bool {
        let room = AngelLiveRoom(
            pluginKey: pluginKey,
            platform: platform,
            platformName: platformName,
            roomId: roomId,
            userId: userId,
            userName: userName,
            roomTitle: roomTitle,
            roomCover: roomCover,
            userHeadImg: userHeadImg
        )
        return toggleFollowLiveStreamer(room)
    }

    public func updateFollowedStreamerSnapshot(from room: AngelLiveRoom) {
        let targetId = FollowedLiveStreamer.makeID(platform: room.platform, roomId: room.roomId)
        guard let idx = document.followedLiveStreamers.firstIndex(where: { $0.id == targetId }) else { return }
        var next = document
        var existing = next.followedLiveStreamers[idx]
        existing.pluginKey = room.pluginKey
        if !room.userName.isEmpty { existing.userName = room.userName }
        if !room.roomTitle.isEmpty { existing.roomTitle = room.roomTitle }
        if !room.roomCover.isEmpty { existing.roomCover = room.roomCover }
        if !room.userHeadImg.isEmpty { existing.userHeadImg = room.userHeadImg }
        if let uid = room.userId, !uid.isEmpty { existing.userId = uid }
        next.followedLiveStreamers[idx] = existing
        document = next
        persist(immediate: false)
    }

    public func removeFollowedLiveStreamer(id: String) {
        let nowMs = Date().timeIntervalSince1970 * 1000
        var next = document
        next.followedLiveStreamers.removeAll { $0.id == id }
        var deleted = next.deletedRecords ?? DeletedRecordsSnapshot()
        deleted.followedLiveStreamers[id] = nowMs
        next.deletedRecords = deleted
        document = next
        persist(immediate: true)
    }

    // MARK: - Local Cloud Drive Mount & Config Center (Synced Between iPhone & iPad)

    public func updateCloudDriveCredential(_ credential: CloudDriveCredential) {
        var copy = credential
        copy.updatedAt = Date().timeIntervalSince1970 * 1000
        var next = document
        var cfg = next.cloudDriveConfig ?? CloudDriveMountConfig()
        cfg.credentials[copy.provider.rawValue] = copy
        cfg.updatedAt = copy.updatedAt
        next.cloudDriveConfig = cfg
        document = next
        persist(immediate: true)
    }

    public func clearCloudDriveCredential(for provider: CloudDriveProvider) {
        let nowMs = Date().timeIntervalSince1970 * 1000
        var next = document
        var cfg = next.cloudDriveConfig ?? CloudDriveMountConfig()
        cfg.credentials[provider.rawValue] = CloudDriveCredential(
            provider: provider,
            enabled: false,
            cookieOrToken: "",
            account: "",
            password: "",
            updatedAt: nowMs
        )
        cfg.updatedAt = nowMs
        next.cloudDriveConfig = cfg
        document = next
        persist(immediate: true)
    }

    public func upsertMountedDrive(_ drive: MountedDriveSource) {
        var copy = drive
        copy.updatedAt = Date().timeIntervalSince1970 * 1000
        var next = document
        var cfg = next.cloudDriveConfig ?? CloudDriveMountConfig()
        if let idx = cfg.mountedDrives.firstIndex(where: { $0.id == copy.id }) {
            cfg.mountedDrives[idx] = copy
        } else {
            cfg.mountedDrives.append(copy)
        }
        cfg.updatedAt = copy.updatedAt
        next.cloudDriveConfig = cfg
        next.deletedRecords?.mountedDrives.removeValue(forKey: copy.id)
        document = next
        persist(immediate: true)
    }

    public func removeMountedDrive(id: String) {
        let nowMs = Date().timeIntervalSince1970 * 1000
        var next = document
        var cfg = next.cloudDriveConfig ?? CloudDriveMountConfig()
        cfg.mountedDrives.removeAll { $0.id == id }
        cfg.updatedAt = nowMs
        next.cloudDriveConfig = cfg
        let siteId = "mount::\(id)"
        if next.lastSiteId == siteId { next.lastSiteId = nil }
        next.recentSiteIds.removeAll { $0 == siteId }
        var deleted = next.deletedRecords ?? DeletedRecordsSnapshot()
        deleted.mountedDrives[id] = nowMs
        next.deletedRecords = deleted
        document = next
        persist(immediate: true)
    }

    public func setSyncCloudDriveConfigAcrossDevices(_ enabled: Bool) {
        var next = document
        var cfg = next.cloudDriveConfig ?? CloudDriveMountConfig()
        cfg.syncConfigAcrossDevices = enabled
        cfg.updatedAt = Date().timeIntervalSince1970 * 1000
        next.cloudDriveConfig = cfg
        document = next
        persist(immediate: true)
    }

    @discardableResult
    public func importCatVodConfigCenterJSON(_ rawText: String) throws -> Int {
        var next = document
        var cfg = next.cloudDriveConfig ?? CloudDriveMountConfig()
        let count = try cfg.importCatVodConfigJSON(rawText)
        if count > 0 {
            next.cloudDriveConfig = cfg
            document = next
            persist(immediate: true)
        }
        return count
    }

    // MARK: - Desktop Backup Import / Export & Merge

    public func exportBackupData() throws -> Data {
        try CinemaBackupCodec.encode(documentForExternalSync)
    }

    @discardableResult
    public func importBackupData(_ data: Data, mergeWithExisting: Bool = true) throws -> BackupImportSummary {
        let incoming: CinemaStoreDocument
        if let convertedTVBox = Self.tryConvertRawTVBoxConfig(data: data) {
            incoming = convertedTVBox
        } else {
            incoming = try CinemaBackupCodec.decode(data: data)
        }

        if mergeWithExisting {
            document = CinemaBackupCodec.merge(local: document, incoming: incoming, preferIncomingScalarSettings: true)
        } else {
            document = incoming
        }

        // Sync CatVod cachedSites baseUrl with subscription runtimeUrl when runtimeUrl is a valid non-loopback LAN host
        var synced = document
        var didRewriteSiteBase = false
        for sub in synced.subscriptions where sub.type == .catvod {
            let rt = sub.runtimeUrl?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !Self.isLoopbackAddress(rt), var sites = synced.cachedSites[sub.id] {
                for idx in sites.indices where sites[idx].baseUrl != rt {
                    sites[idx].baseUrl = rt
                    didRewriteSiteBase = true
                }
                synced.cachedSites[sub.id] = sites
            }
        }
        if didRewriteSiteBase {
            document = synced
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

    /// Imports inline pasted text (TVBox JSON, MoonTV `api_site` JSON, JSON array, encrypted config, or `名称,URL` batch lines)
    /// directly as a standalone mobile VOD subscription without needing a remote server.
    @discardableResult
    public func importInlineSubscription(name: String, rawText: String) throws -> SubscriptionRefreshResult {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let subId = "sub-inline-\(Int(Date().timeIntervalSince1970 * 1000))"
        var sub = SubscriptionItem(
            id: subId,
            name: trimmedName.isEmpty ? "自定义直连片源" : trimmedName,
            url: "local://inline-\(subId)",
            type: .tvbox,
            enabled: true,
            lastUpdatedAt: Date().timeIntervalSince1970 * 1000
        )
        let parsed = try TVBoxClient.parseTVBoxSubscriptionJSON(rawText: rawText, subscription: sub)
        guard !parsed.sites.isEmpty || !parsed.liveSources.isEmpty else {
            throw TVBoxClientError.decodeFailed(parsed.warning ?? "未解析到可用的直连点播或直播源")
        }
        sub.siteCount = parsed.sites.count
        sub.lastError = parsed.warning
        upsertSubscription(sub)
        setCachedSites(for: sub.id, sites: parsed.sites, tvBoxLiveSources: parsed.liveSources)
        return parsed
    }

    /// Detects raw TVBox / MoonTV / batch-text / encrypted config payloads pasted or imported via Backup/File sheet
    /// and converts them into a ready-to-use `CinemaStoreDocument`.
    private static func tryConvertRawTVBoxConfig(data: Data) -> CinemaStoreDocument? {
        guard !data.isEmpty,
              let decodedText = TVBoxConfigDecoder.decodeRawConfig(data: data) else {
            return nil
        }

        let cleaned = VodRouteParser.stripJSONComments(decodedText).trimmingCharacters(in: .whitespacesAndNewlines)
        var isCatVodVideoSites = false

        if let cleanData = cleaned.data(using: .utf8),
           let jsonObj = try? JSONSerialization.jsonObject(with: cleanData) as? [String: Any] {
            // If it already contains cinema-store backup keys, decode through CinemaBackupCodec normally
            let backupKeys = ["format", "subscriptions", "cachedSites", "history", "favorites", "liveSources", "angelLiveSources"]
            if backupKeys.contains(where: { jsonObj[$0] != nil }) {
                return nil
            }
            let hasDirectSites = (jsonObj["sites"] as? [[String: Any]]) != nil
            let hasApiSite = (jsonObj["api_site"] as? [String: Any]) != nil
            let hasCatVodVideoSites = ((jsonObj["video"] as? [String: Any])?["sites"] as? [[String: Any]]) != nil
            let hasLives = (jsonObj["lives"] as? [[String: Any]]) != nil
            guard hasDirectSites || hasApiSite || hasCatVodVideoSites || hasLives else {
                return nil
            }
            isCatVodVideoSites = hasCatVodVideoSites && !hasDirectSites && !hasApiSite
        } else if cleaned.hasPrefix("[") {
            guard let cleanData = cleaned.data(using: .utf8),
                  (try? JSONSerialization.jsonObject(with: cleanData) as? [[String: Any]]) != nil else {
                return nil
            }
        } else if !TVBoxConfigDecoder.looksLikeBatchTextSources(decodedText) {
            return nil
        }

        let subId = "sub-import-\(Int(Date().timeIntervalSince1970 * 1000))"
        let subType: SubscriptionType = isCatVodVideoSites ? .catvod : .tvbox
        var sub = SubscriptionItem(
            id: subId,
            name: isCatVodVideoSites ? "导入的 CatVod 配置" : "导入的点播订阅",
            url: isCatVodVideoSites ? "http://127.0.0.1:19988" : "local://imported-tvbox.json",
            type: subType,
            enabled: true,
            lastUpdatedAt: Date().timeIntervalSince1970 * 1000,
            runtimeUrl: isCatVodVideoSites ? "http://127.0.0.1:19988" : nil
        )

        guard let parsed = try? TVBoxClient.parseTVBoxSubscriptionJSON(rawText: decodedText, subscription: sub),
              (!parsed.sites.isEmpty || !parsed.liveSources.isEmpty) else {
            return nil
        }
        sub.siteCount = parsed.sites.count
        sub.lastError = parsed.warning

        return CinemaStoreDocument(
            subscriptions: [sub],
            cachedSites: parsed.sites.isEmpty ? [:] : [sub.id: parsed.sites],
            liveSources: parsed.liveSources
        )
    }

    public func replaceDocumentAfterSync(_ merged: CinemaStoreDocument) {
        var safe = merged
        if !cloudDriveConfig.syncConfigAcrossDevices || merged.cloudDriveConfig == nil {
            safe.cloudDriveConfig = document.cloudDriveConfig
            if let deleted = document.deletedRecords, !deleted.mountedDrives.isEmpty {
                if safe.deletedRecords == nil { safe.deletedRecords = DeletedRecordsSnapshot() }
                safe.deletedRecords?.mountedDrives = deleted.mountedDrives
            } else {
                safe.deletedRecords?.mountedDrives = [:]
            }
        }
        document = safe
        persist(immediate: true)
    }

    // MARK: - Bilibili Search History (Synced via iCloud)

    public var bilibiliSearchHistory: [String] {
        document.bilibiliSearchHistory ?? []
    }

    public func addBilibiliSearchHistory(_ query: String, maxCount: Int = 20) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var list = document.bilibiliSearchHistory ?? []
        list.removeAll { $0.caseInsensitiveCompare(trimmed) == .orderedSame }
        list.insert(trimmed, at: 0)
        if list.count > maxCount {
            list = Array(list.prefix(maxCount))
        }
        document.bilibiliSearchHistory = list
        persist(immediate: false)
    }

    public func removeBilibiliSearchHistory(_ query: String) {
        guard var list = document.bilibiliSearchHistory else { return }
        list.removeAll { $0 == query }
        document.bilibiliSearchHistory = list.isEmpty ? nil : list
        persist(immediate: false)
    }

    public func clearBilibiliSearchHistory() {
        guard !(document.bilibiliSearchHistory?.isEmpty ?? true) else { return }
        document.bilibiliSearchHistory = nil
        persist(immediate: false)
    }

    // MARK: - Atomic Disk Persistence

    public func persist(immediate: Bool) {
        flushWorkItem?.cancel()
        flushWorkItem = nil
        let snapshot = document
        let primaryURL = storeFileURL
        let backupURL = backupFileURL

        let queue = ioQueue
        let work = DispatchWorkItem { [weak self] in
            queue.async { [weak self] in
                let failed = !Self.writeSnapshotToDisk(snapshot, primaryURL: primaryURL, backupURL: backupURL)
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.saveFailed != failed else { return }
                    self.saveFailed = failed
                }
            }
        }
        if immediate {
            work.perform()
            return
        }
        flushWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    private nonisolated static func writeSnapshotToDisk(
        _ snapshot: CinemaStoreDocument,
        primaryURL: URL,
        backupURL: URL
    ) -> Bool {
        do {
            let data = try CinemaBackupCodec.encode(snapshot)
            let fm = FileManager.default
            if fm.fileExists(atPath: primaryURL.path) {
                try? fm.removeItem(at: backupURL)
                try? fm.copyItem(at: primaryURL, to: backupURL)
            }
            try data.write(to: primaryURL, options: .atomic)
        } catch {
            return false
        }
        return true
    }

    private nonisolated static func loadDocument(primary: URL, backup: URL) -> CinemaStoreDocument {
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

    func retryPendingWrites() {
        if saveFailed { persist(immediate: true) }
        if syncSettingsSaveFailed { persistICloudSyncConfig() }
    }

    private func persistICloudSyncConfig() {
        let cfg = iCloudSyncConfig
        let url = iCloudSyncConfigURL
        ioQueue.async { [weak self] in
            let failed: Bool
            do {
                try JSONEncoder().encode(cfg).write(to: url, options: .atomic)
                failed = false
            } catch { failed = true }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.syncSettingsSaveFailed != failed else { return }
                self.syncSettingsSaveFailed = failed
            }
        }
    }

    private nonisolated static func loadICloudSyncConfig(url: URL) -> ICloudSyncConfig {
        guard let data = try? Data(contentsOf: url),
              let cfg = try? JSONDecoder().decode(ICloudSyncConfig.self, from: data) else {
            return ICloudSyncConfig()
        }
        return cfg
    }
}
