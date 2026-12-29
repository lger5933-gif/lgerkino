import Foundation

/// A single unified movie/series entry merged from multiple VOD sites (e.g. multiple 4K sources).
public struct AggregatedVodItem: Identifiable, Hashable, Sendable {
    public let id: String
    public let normalizedTitle: String
    public let primary: VodItem
    public let sources: [VodItem]

    public var sourceCount: Int { sources.count }

    public init(normalizedTitle: String, primary: VodItem, sources: [VodItem]) {
        self.id = normalizedTitle.isEmpty ? primary.id : "agg::\(normalizedTitle)"
        self.normalizedTitle = normalizedTitle
        self.primary = primary
        self.sources = sources
    }
}

/// Concurrent multi-source VOD aggregator & title-matcher with in-memory TTL caching.
/// Powers:
/// 1. Cinema "聚合" feed merging top 4K / VOD sites into one deduplicated catalog.
/// 2. VodDetailView instant cross-source switcher so any film/series can be played from any available source.
@MainActor
public final class VodSourceAggregator: ObservableObject {
    private struct CachedMatches {
        let items: [VodItem]
        let expiresAt: Date
    }

    private let tvboxClient: TVBoxClient
    private var matchCache: [String: CachedMatches] = [:]
    private let cacheTTL: TimeInterval = 600 // 10 minutes

    public init(tvboxClient: TVBoxClient) {
        self.tvboxClient = tvboxClient
    }

    // MARK: - Title Normalization & Matching

    // Compile once. A home refresh can contain 400 entries, many repeated across sites.
    private nonisolated static let titleFilters: [NSRegularExpression] = [
        #"\[[^\]]*\]"#, #"【[^】]*】"#, #"\([^\)]*\)"#, #"（[^）]*）"#,
        #"(?i)\b(4k|2160p|1080p|720p|hdr|dv|dolby|remux|bluray|bd|hd|uhd|web-dl|webrip)\b"#,
        #"(国语|粤语|中字|双语|原画|蓝光|超清|高清|臻彩|高码|修复版|导演剪辑版|未删减版)"#
    ].map { try! NSRegularExpression(pattern: $0) }

    nonisolated public static func normalizeTitle(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return "" }

        for filter in titleFilters {
            s = filter.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "")
        }

        // Remove whitespace & punctuation
        let cleaned = s.unicodeScalars.filter { scalar in
            !CharacterSet.whitespacesAndNewlines.contains(scalar)
                && !CharacterSet.punctuationCharacters.contains(scalar)
                && !CharacterSet.symbols.contains(scalar)
        }
        return String(String.UnicodeScalarView(cleaned)).lowercased()
    }

    /// Returns a clean search keyword suitable for querying TVBox / CatVod search endpoints.
    nonisolated public static func cleanSearchKeyword(from title: String) -> String {
        var s = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let patterns = [#"\[[^\]]*\]"#, #"【[^】]*】"#, #"\(\d{4}\)"#, #"（\d{4}）"#]
        for pattern in patterns {
            s = s.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        }
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? title.trimmingCharacters(in: .whitespacesAndNewlines) : s
    }

    /// Scores how well a candidate VOD item matches a target title/year (0 = not a match, 100 = exact match).
    nonisolated public static func matchScore(candidate: VodItem, targetTitle: String, targetYear: String?) -> Int {
        let targetNorm = normalizeTitle(targetTitle)
        let candNorm = normalizeTitle(candidate.vodName)
        guard !targetNorm.isEmpty, !candNorm.isEmpty else { return 0 }

        var score = 0
        if candNorm == targetNorm {
            score = 100
        } else if targetNorm.count >= 2 && candNorm.count >= 2 {
            let shorter = min(targetNorm.count, candNorm.count)
            let longer = max(targetNorm.count, candNorm.count)
            if (candNorm.contains(targetNorm) || targetNorm.contains(candNorm)),
               Double(shorter) / Double(longer) >= 0.62 {
                score = 78
            }
        }

        guard score > 0 else { return 0 }

        // Bonus for matching year, slight penalty for clear year mismatch (e.g. remakes)
        if let ty = extractYear(targetYear), let cy = extractYear(candidate.vodYear) {
            if ty == cy {
                score += 10
            } else if abs(ty - cy) >= 2 {
                score -= 20
            }
        }

        if is4KSiteName(candidate.siteName) {
            score += 4
        }
        return max(0, score)
    }

    nonisolated public static func is4KSiteName(_ name: String) -> Bool {
        let upper = name.uppercased()
        return upper.contains("4K") || upper.contains("原画") || upper.contains("臻彩") || upper.contains("蓝光") || upper.contains("盘")
    }

    nonisolated private static func extractYear(_ raw: String?) -> Int? {
        guard let raw, !raw.isEmpty else { return nil }
        let digits = raw.filter(\.isNumber)
        guard digits.count >= 4, let y = Int(digits.prefix(4)), (1920...2035).contains(y) else {
            return nil
        }
        return y
    }

    /// Selects and prioritizes reachable non-utility VOD sites for aggregation (4K sites first, preserving user order).
    nonisolated public static func prioritizedAggregationSites(from sites: [SiteConfig], limit: Int = 12) -> [SiteConfig] {
        let eligible = sites.filter { site in
            !site.isUtilityStub
                && !CatPawBundleHelper.isConfigCenterSite(site)
                && LocalStore.isSiteLikelyReachable(site)
                && site.apiType != 10
                && site.apiType != 11
        }
        let sorted = eligible.sorted { lhs, rhs in
            let l4k = is4KSiteName(lhs.name)
            let r4k = is4KSiteName(rhs.name)
            if l4k != r4k { return l4k }
            if lhs.order != rhs.order { return lhs.order < rhs.order }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
        return Array(sorted.prefix(max(1, limit)))
    }

    /// Selects prioritized searchable VOD sites, applying `searchable` and exclusion filters BEFORE
    /// enforcing `limit` so non-searchable or excluded sites never crowd out valid searchable sources.
    nonisolated public static func prioritizedSearchableSites(
        from sites: [SiteConfig],
        excludedSourceIds: Set<String> = [],
        excludingSiteIds: Set<String> = [],
        limit: Int = 20
    ) -> [SiteConfig] {
        let filtered = sites.filter { site in
            site.searchable
                && !excludingSiteIds.contains(site.id)
                && !excludedSourceIds.contains("vod::\(site.id)")
                && !excludedSourceIds.contains(site.id)
        }
        return prioritizedAggregationSites(from: filtered, limit: limit)
    }

    /// Merges VOD items from multiple sites into deduplicated `AggregatedVodItem` entries.
    nonisolated public static func mergeItems(_ items: [VodItem]) -> [AggregatedVodItem] {
        mergeRows(indexed(items))
    }

    struct HomeRow: Sendable {
        let key: String
        let item: VodItem
    }

    nonisolated static func indexed(_ items: [VodItem]) -> [HomeRow] {
        items.map { item in
            let name = normalizeTitle(item.vodName)
            return HomeRow(key: name.isEmpty ? item.id : name, item: item)
        }
    }

    nonisolated static func mergeRows(_ rows: [HomeRow]) -> [AggregatedVodItem] {
        var order: [String] = []
        var grouped: [String: [VodItem]] = [:]

        for row in rows {
            let item = row.item
            let key = row.key
            if grouped[key] == nil {
                order.append(key)
                grouped[key] = [item]
            } else if grouped[key]?.contains(where: { $0.siteId == item.siteId }) == false {
                grouped[key]?.append(item)
            }
        }

        return order.compactMap { key -> AggregatedVodItem? in
            guard let group = grouped[key], !group.isEmpty else { return nil }
            let primary = group.first(where: { !$0.vodPic.isEmpty && is4KSiteName($0.siteName) })
                ?? group.first(where: { !$0.vodPic.isEmpty })
                ?? group[0]
            return AggregatedVodItem(normalizedTitle: key, primary: primary, sources: group)
        }
    }

    // MARK: - Cached / Streaming Aggregated Home Feed

    /// Instant cached home merge from SWR disk/memory caches across prioritized sites.
    public func cachedAggregatedHome(sites: [SiteConfig]) async -> [AggregatedVodItem] {
        let targets = Self.prioritizedAggregationSites(from: sites, limit: 10)
        var collected: [VodItem] = []
        for site in targets {
            if let cached = await tvboxClient.cachedHome(for: site.id) {
                collected.append(contentsOf: cached.list.prefix(36))
            }
        }
        return await Task.detached(priority: .userInitiated) { [collected] in
            Self.mergeItems(collected)
        }.value
    }

    /// Concurrently fetches home feeds across top reachable 4K/VOD sites with bounded concurrency and streams merged updates.
    public func fetchAggregatedHome(
        sites: [SiteConfig],
        forceRefresh: Bool,
        onPartialUpdate: @escaping @MainActor ([AggregatedVodItem]) -> Void
    ) async -> [AggregatedVodItem] {
        let targets = Self.prioritizedAggregationSites(from: sites, limit: 10)
        guard !targets.isEmpty else { return [] }

        return await Self.streamHome(client: tvboxClient, targets: targets, force: forceRefresh, publish: onPartialUpdate)
    }

    // The main actor only receives ready-to-display batches. Keep site priority independent of arrival order.
    private nonisolated static func streamHome(
        client: TVBoxClient, targets: [SiteConfig], force: Bool,
        publish: @escaping @MainActor ([AggregatedVodItem]) -> Void
    ) async -> [AggregatedVodItem] {
        var results: [String: [HomeRow]] = [:]
        var merged: [AggregatedVodItem] = []
        var lastCommit = Date.distantPast
        var dirty = false
        await withTaskGroup(of: (String, [HomeRow]).self) { group in
            var next = 0
            @Sendable func fetch(_ site: SiteConfig) async -> (String, [HomeRow]) {
                let (id, items) = await fetchSingleSiteHome(client: client, site: site, forceRefresh: force)
                return (id, indexed(items))
            }
            while next < min(4, targets.count) {
                let site = targets[next]
                next += 1
                group.addTask { await fetch(site) }
            }
            while let (id, rows) = await group.next() {
                guard !Task.isCancelled else { group.cancelAll(); break }
                if next < targets.count {
                    let site = targets[next]
                    next += 1
                    group.addTask { await fetch(site) }
                }
                guard !rows.isEmpty else { continue }
                results[id] = rows
                dirty = true
                guard Date().timeIntervalSince(lastCommit) >= 0.09 else { continue }
                merged = mergeRows(targets.flatMap { results[$0.id] ?? [] })
                dirty = false
                lastCommit = Date()
                await publish(merged)
            }
        }
        if dirty && !Task.isCancelled { merged = mergeRows(targets.flatMap { results[$0.id] ?? [] }) }
        return merged
    }

    // MARK: - Cross-Source Discovery for VodDetailView

    private func cachedMatches(key: String) -> [VodItem]? {
        guard let entry = matchCache[key], entry.expiresAt > Date() else { return nil }
        return entry.items
    }

    /// Concurrently searches prioritized searchable VOD sites within a strict time & site budget,
    /// streaming updates to `onUpdate` as fast sites respond and exiting early once enough sources are found.
    public func discoverSources(
        for item: VodItem,
        initialAlternatives: [VodItem] = [],
        allSites: [SiteConfig],
        excludedSourceIds: Set<String> = [],
        forceRefresh: Bool = false,
        maxSites: Int = 10,
        perSiteTimeoutSeconds: TimeInterval = 3.5,
        totalBudgetSeconds: TimeInterval = 5.5,
        earlyStopMatchCount: Int = 6,
        onUpdate: @escaping @MainActor ([VodItem]) -> Void
    ) async -> [VodItem] {
        let available = allSites.filter { site in
            !site.hidden && !excludedSourceIds.contains(site.id) && !excludedSourceIds.contains("vod::\(site.id)")
        }
        let allowed = Set(available.map { $0.id })
        let normKey = "detail:\(item.id)|\(item.vodName)|\(item.vodYear ?? "")|\(available.hashValue)"
        let keyword = Self.cleanSearchKeyword(from: item.vodName)

        var bySiteId: [String: VodItem] = [item.siteId: item]
        var order: [String] = [item.siteId]

        func appendIfNew(_ candidate: VodItem) {
            if bySiteId[candidate.siteId] == nil {
                bySiteId[candidate.siteId] = candidate
                order.append(candidate.siteId)
            }
        }

        for alt in initialAlternatives where allowed.contains(alt.siteId) {
            appendIfNew(alt)
        }

        if !forceRefresh, let cached = cachedMatches(key: normKey) {
            for c in cached {
                appendIfNew(c)
            }
            let combined = order.compactMap { bySiteId[$0] }
            onUpdate(combined)
            return combined
        }

        onUpdate(order.compactMap { bySiteId[$0] })

        guard !keyword.isEmpty, !Task.isCancelled else {
            return order.compactMap { bySiteId[$0] }
        }

        let searchableSites = Self.prioritizedSearchableSites(
            from: available,
            excludedSourceIds: excludedSourceIds,
            excludingSiteIds: Set(bySiteId.keys),
            limit: max(1, maxSites)
        )

        guard !searchableSites.isEmpty else {
            let final = order.compactMap { bySiteId[$0] }
            if !normKey.isEmpty {
                matchCache[normKey] = CachedMatches(items: final, expiresAt: Date().addingTimeInterval(cacheTTL))
            }
            return final
        }

        let client = self.tvboxClient
        let targetTitle = item.vodName
        let targetYear = item.vodYear
        let siteTimeout = max(1.0, perSiteTimeoutSeconds)
        let budget = max(1.5, totalBudgetSeconds)
        let targetMatchCap = max(2, earlyStopMatchCount)
        let deadline = Date().addingTimeInterval(budget)

        enum DiscoverEvent: Sendable {
            case siteResult(VodItem?)
            case budgetExpired
        }

        await withTaskGroup(of: DiscoverEvent.self) { group in
            let maxConcurrency = 4
            var nextIdx = 0
            var activeSiteTasks = 0

            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(budget * 1_000_000_000))
                return .budgetExpired
            }

            while nextIdx < min(maxConcurrency, searchableSites.count) {
                let site = searchableSites[nextIdx]
                nextIdx += 1
                activeSiteTasks += 1
                group.addTask {
                    let hit = await Self.searchSingleSiteMatch(
                        client: client,
                        site: site,
                        keyword: keyword,
                        targetTitle: targetTitle,
                        targetYear: targetYear,
                        timeoutSeconds: siteTimeout
                    )
                    return .siteResult(hit)
                }
            }

            while let event = await group.next() {
                if Task.isCancelled {
                    group.cancelAll()
                    break
                }
                switch event {
                case .budgetExpired:
                    group.cancelAll()
                    return
                case .siteResult(let matched):
                    activeSiteTasks -= 1
                    if let matched {
                        appendIfNew(matched)
                        onUpdate(order.compactMap { bySiteId[$0] })
                        if order.count >= targetMatchCap {
                            group.cancelAll()
                            return
                        }
                    }
                    if nextIdx < searchableSites.count && Date() < deadline {
                        let site = searchableSites[nextIdx]
                        nextIdx += 1
                        activeSiteTasks += 1
                        group.addTask {
                            let hit = await Self.searchSingleSiteMatch(
                                client: client,
                                site: site,
                                keyword: keyword,
                                targetTitle: targetTitle,
                                targetYear: targetYear,
                                timeoutSeconds: siteTimeout
                            )
                            return .siteResult(hit)
                        }
                    } else if activeSiteTasks <= 0 {
                        group.cancelAll()
                        return
                    }
                }
            }
        }

        let final = order.compactMap { bySiteId[$0] }
        if !Task.isCancelled && !normKey.isEmpty {
            matchCache[normKey] = CachedMatches(items: final, expiresAt: Date().addingTimeInterval(cacheTTL))
        }
        return final
    }

    nonisolated private static func fetchSingleSiteHome(
        client: TVBoxClient,
        site: SiteConfig,
        forceRefresh: Bool
    ) async -> (String, [VodItem]) {
        do {
            let res = try await SearchQueryHelpers.withTimeout(seconds: 5.5) {
                try await client.fetchHome(site: site, forceRefresh: forceRefresh)
            }
            if !res.list.isEmpty {
                return (site.id, Array(res.list.prefix(40)))
            }
            if let firstCat = res.categories.first {
                let catRes = try await SearchQueryHelpers.withTimeout(seconds: 4.5) {
                    try await client.fetchCategory(site: site, typeId: firstCat.typeId, page: 1)
                }
                return (site.id, Array(catRes.list.prefix(36)))
            }
            return (site.id, [])
        } catch {
            return (site.id, [])
        }
    }

    nonisolated private static func searchSingleSiteMatch(
        client: TVBoxClient,
        site: SiteConfig,
        keyword: String,
        targetTitle: String,
        targetYear: String?,
        timeoutSeconds: TimeInterval = 3.5
    ) async -> VodItem? {
        if Task.isCancelled { return nil }
        do {
            let hits = try await SearchQueryHelpers.withTimeout(seconds: timeoutSeconds) {
                try await client.search(site: site, keyword: keyword, page: 1)
            }
            let scored = hits.compactMap { cand -> (VodItem, Int)? in
                let season = SeasonTitles.parse(targetTitle).season ?? 1
                guard (SeasonTitles.parse(cand.vodName).season ?? 1) == season else { return nil }
                let sc = Self.matchScore(candidate: cand, targetTitle: targetTitle, targetYear: targetYear)
                return sc >= 65 ? (cand, sc) : nil
            }
            return scored.max(by: { $0.1 < $1.1 })?.0
        } catch {
            return nil
        }
    }

    public func clearCache() {
        matchCache.removeAll()
    }

    // MARK: - Discover Catalog Cross-Source Aggregation (with SeasonTitles Normalization)

    /// Concurrently searches all reachable searchable VOD sites for a Discover title (Douban / Bangumi / TMDB),
    /// matching against primary title, season-stripped core title, and original title.
    public func discoverSourcesForTitle(
        title: String,
        originalTitle: String? = nil,
        year: Int? = nil,
        season: Int? = nil,
        allSites: [SiteConfig],
        excludedSourceIds: Set<String> = [],
        totalBudgetSeconds: TimeInterval = 6.0,
        perSiteTimeoutSeconds: TimeInterval = 3.5,
        earlyStopMatchCount: Int = 8,
        onUpdate: @escaping @MainActor ([VodItem]) -> Void
    ) async -> [VodItem] {
        let candidates = SeasonTitles.searchCandidates(title: title, originalTitle: originalTitle, season: season)
        guard let primaryKeyword = candidates.first, !primaryKeyword.isEmpty else {
            return []
        }

        let searchableSites = Self.prioritizedSearchableSites(
            from: allSites,
            excludedSourceIds: excludedSourceIds,
            limit: 20
        )
        guard !searchableSites.isEmpty, !Task.isCancelled else { return [] }
        let configuration = searchableSites.hashValue
        let normKey = "discover:\(title)|\(originalTitle ?? "")|\(year ?? 0)|\(season ?? 0)|\(configuration)"
        if let cached = matchCache[normKey], cached.expiresAt > Date() {
            onUpdate(cached.items)
            return cached.items
        }

        let client = self.tvboxClient
        let yearStr = year.map(String.init)
        var bySiteId: [String: VodItem] = [:]
        var order: [String] = []
        let deadline = Date().addingTimeInterval(max(1.5, totalBudgetSeconds))

        await withTaskGroup(of: VodItem?.self) { group in
            let maxConcurrency = 5
            var nextIdx = 0

            while nextIdx < min(maxConcurrency, searchableSites.count) {
                let site = searchableSites[nextIdx]
                nextIdx += 1
                group.addTask {
                    await Self.searchDiscoverCandidates(
                        client: client,
                        site: site,
                        keywords: candidates,
                        targetTitle: title,
                        originalTitle: originalTitle,
                        targetYear: yearStr,
                        targetSeason: season,
                        perSiteTimeoutSeconds: perSiteTimeoutSeconds
                    )
                }
            }

            while let matched = await group.next() {
                if Task.isCancelled || Date() >= deadline {
                    group.cancelAll()
                    break
                }
                if let matched, bySiteId[matched.siteId] == nil {
                    bySiteId[matched.siteId] = matched
                    order.append(matched.siteId)
                    onUpdate(order.compactMap { bySiteId[$0] })
                    if order.count >= max(1, earlyStopMatchCount) {
                        group.cancelAll()
                        break
                    }
                }
                if nextIdx < searchableSites.count && Date() < deadline {
                    let site = searchableSites[nextIdx]
                    nextIdx += 1
                    group.addTask {
                        await Self.searchDiscoverCandidates(
                            client: client,
                            site: site,
                            keywords: candidates,
                            targetTitle: title,
                            originalTitle: originalTitle,
                            targetYear: yearStr,
                            targetSeason: season,
                            perSiteTimeoutSeconds: perSiteTimeoutSeconds
                        )
                    }
                }
            }
        }

        guard !Task.isCancelled else { return [] }
        let final = searchableSites.compactMap { bySiteId[$0.id] }
        if !normKey.isEmpty && !final.isEmpty {
            if matchCache.count >= 96 {
                let now = Date()
                matchCache = matchCache.filter { $0.value.expiresAt > now }
                if matchCache.count >= 96, let dropKey = matchCache.keys.first {
                    matchCache.removeValue(forKey: dropKey)
                }
            }
            matchCache[normKey] = CachedMatches(items: final, expiresAt: Date().addingTimeInterval(cacheTTL))
        }
        return final
    }

    nonisolated private static func searchDiscoverCandidates(
        client: TVBoxClient,
        site: SiteConfig,
        keywords: [String],
        targetTitle: String,
        originalTitle: String?,
        targetYear: String?,
        targetSeason: Int?,
        perSiteTimeoutSeconds: TimeInterval = 3.5
    ) async -> VodItem? {
        for kw in keywords.prefix(2) {
            if Task.isCancelled { return nil }
            do {
                let hits = try await SearchQueryHelpers.withTimeout(seconds: perSiteTimeoutSeconds) {
                    try await client.search(site: site, keyword: kw, page: 1)
                }
                let scored = hits.compactMap { cand -> (VodItem, Int)? in
                    let parsedCand = SeasonTitles.parse(cand.vodName)
                    let baseScorePrimary = Self.matchScore(candidate: cand, targetTitle: targetTitle, targetYear: targetYear)
                    let baseScoreCore = Self.matchScore(
                        candidate: VodItem(
                            siteId: cand.siteId,
                            siteName: cand.siteName,
                            vodId: cand.vodId,
                            vodName: parsedCand.core,
                            vodPic: cand.vodPic,
                            vodYear: cand.vodYear
                        ),
                        targetTitle: SeasonTitles.query(for: targetTitle),
                        targetYear: targetYear
                    )
                    var best = max(baseScorePrimary, baseScoreCore)
                    if best == 0, let originalTitle, !originalTitle.isEmpty {
                        best = Self.matchScore(candidate: cand, targetTitle: originalTitle, targetYear: targetYear)
                    }
                    guard best >= 65 else { return nil }
                    if let targetSeason, let foundSeason = parsedCand.season, foundSeason != targetSeason {
                        return nil
                    }
                    if let targetSeason, targetSeason > 1 {
                        if parsedCand.season == targetSeason {
                            best += 15
                        } else {
                            return nil
                        }
                    }
                    return best >= 65 ? (cand, best) : nil
                }
                if let top = scored.max(by: { $0.1 < $1.1 })?.0 {
                    return top
                }
            } catch {
                continue
            }
        }
        return nil
    }
}
