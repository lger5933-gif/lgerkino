import SwiftUI

// MARK: - Deterministic Editorial Metadata Hygiene

/// Cleans messy cloud-drive filenames, splits pipe-delimited source/quality tags,
/// and classifies UGC/Bilibili entries so 16:9 covers are never stretched into heroes.
public enum EditorialMetadataHygiene {
    public struct CleanedTitle: Hashable, Sendable {
        public let title: String
        public let episodeBadge: String?

        public init(title: String, episodeBadge: String? = nil) {
            self.title = title
            self.episodeBadge = episodeBadge
        }
    }

    private static func compile(_ pattern: String) -> NSRegularExpression? {
        try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }

    // Matches leading episode + video extension like `"01 mp4 中头奖还是要上班】"` or `"05.mkv_剧名"`.
    private static let leadingEpisodeExt = compile(#"^\s*(?:ep?\s*)?(\d{1,3})[\s._-]*(?:mp4|mkv|mov|m4v|ts|flv|avi|webm|rmvb|wmv|iso|m2ts)(?=$|[\s._\-:：【\[])[\s._\-:：【\[]*"#)
    // Matches `"S02E01"` or `"S02 E01"`.
    private static let seasonEpisode = compile(#"S(\d{1,2})[\s._-]?E(\d{1,3})"#)
    // Matches `"第01集"` / `"第12话"`.
    private static let chineseEpisode = compile(#"第\s*(\d{1,4})\s*[集话話期]"#)
    // Matches standalone `"EP01"` / `"E01"` token.
    private static let epToken = compile(#"(?:^|[\s._\-\[【])EP?[\s._-]?(\d{1,3})(?![0-9])"#)
    // Matches pure numeric episode string.
    private static let pureDigits = compile(#"^\d{1,4}$"#)
    // Matches bracketed metadata tags like `[2.0GB]`, `【4K】`.
    private static let bracketedTag = compile(#"\[[^\]]*\]|【[^】]*】"#)
    // Matches trailing file extensions.
    private static let trailingExt = compile(#"[\s._-]*\.(mp4|mkv|mov|m4v|ts|flv|avi|webm|rmvb|wmv|iso|m2ts)$"#)
    // Matches trailing release specs like `2160p`, `4K`, `HDR10`, `WEB-DL`, `HEVC`, etc.
    private static let releaseTail = compile(#"[\s._-]+((19|20)\d{2}|2160p|1080p|720p|480p|4k|uhd|hdr10\+?|hdr|dv|dolby[\s._-]*vision|web-?dl|webrip|bluray|blu-ray|bdrip|hdtv|x26[45]|h\.?26[45]|hevc|avc|aac|flac|ddp?5\.1)([\s._-].*)?$"#)
    private static let multiSep = compile(#"[._\s]+"#)
    private static let tagSplitChars = CharacterSet(charactersIn: "|｜/·•,，+;")

    /// Example: `"01 mp4 中头奖还是要上班】"` -> `CleanedTitle(title: "中头奖还是要上班", episodeBadge: "EP 01")`.
    public static func cleanCloudTitle(_ raw: String, episodeHint: String? = nil) -> CleanedTitle {
        var working = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !working.isEmpty else {
            return CleanedTitle(title: raw, episodeBadge: normalizeEpisodeBadge(from: episodeHint))
        }

        var badge: String?

        // 1. Extract leading episode + extension prefix first (before stripping stray brackets).
        if let groups = firstMatch(leadingEpisodeExt, in: working), groups.count >= 2,
           let epNum = Int(groups[1]) {
            badge = String(format: "EP %02d", epNum)
            if let wholeRange = firstMatchRange(leadingEpisodeExt, in: working) {
                working = (working as NSString).replacingCharacters(in: wholeRange, with: "")
            }
        }

        // 2. Capture SxxExx or 第xx集 tokens if still no badge.
        if badge == nil, let groups = firstMatch(seasonEpisode, in: working), groups.count >= 3,
           let s = Int(groups[1]), let e = Int(groups[2]) {
            badge = String(format: "S%02dE%02d", s, e)
        } else if badge == nil, let groups = firstMatch(chineseEpisode, in: working), groups.count >= 2,
                  let e = Int(groups[1]) {
            badge = String(format: "EP %02d", e)
        }

        let looksNoisy = badge != nil
            || working.contains("】")
            || working.contains("【")
            || working.contains("]")
            || working.contains("[")
            || firstMatch(trailingExt, in: working) != nil
            || working.filter({ $0 == "." }).count >= 2
            || working.contains("_")

        if looksNoisy {
            working = replace(bracketedTag, in: working, with: " ")
            working = replace(trailingExt, in: working, with: "")
            working = replace(releaseTail, in: working, with: "")
            working = replace(multiSep, in: working, with: " ")
            working = working
                .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "】【][-_·•")))
        }

        // 3. Fallback badge extraction from episodeHint if title didn't carry one.
        if badge == nil {
            badge = normalizeEpisodeBadge(from: episodeHint)
        }

        let finalTitle = working.isEmpty ? raw.trimmingCharacters(in: CharacterSet(charactersIn: "】【][ ")) : working
        return CleanedTitle(
            title: finalTitle.isEmpty ? raw : finalTitle,
            episodeBadge: badge
        )
    }

    public static func normalizeEpisodeBadge(from hint: String?) -> String? {
        guard let hint else { return nil }
        let s = hint.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }

        if let groups = firstMatch(seasonEpisode, in: s), groups.count >= 3,
           let season = Int(groups[1]), let ep = Int(groups[2]) {
            return String(format: "S%02dE%02d", season, ep)
        }
        if let groups = firstMatch(chineseEpisode, in: s), groups.count >= 2,
           let ep = Int(groups[1]) {
            return String(format: "EP %02d", ep)
        }
        if firstMatch(pureDigits, in: s) != nil, let ep = Int(s) {
            return String(format: "EP %02d", ep)
        }
        if let groups = firstMatch(epToken, in: s), groups.count >= 2,
           let ep = Int(groups[1]) {
            return String(format: "EP %02d", ep)
        }
        if let groups = firstMatch(leadingEpisodeExt, in: s), groups.count >= 2,
           let ep = Int(groups[1]) {
            return String(format: "EP %02d", ep)
        }
        let cleaned = KinoEpisodeTitle.clean(s)
        if cleaned.count <= 10 && !cleaned.isEmpty {
            return cleaned
        }
        return nil
    }

    /// Splits source/quality strings like `"虎斑|4K"` or `"虎斑|4K|HDR10"` into separated micro-tags.
    public static func splitSourceTags(_ raw: String, limit: Int = 4) -> [String] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        let parts = trimmed
            .components(separatedBy: tagSplitChars)
            .map { normalizeTag($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            .filter { !$0.isEmpty }

        var seen: Set<String> = []
        var out: [String] = []
        for tag in parts {
            let key = tag.lowercased()
            if seen.insert(key).inserted {
                out.append(tag)
            }
            if out.count >= limit { break }
        }
        return out
    }

    private static func normalizeTag(_ raw: String) -> String {
        let lower = raw.lowercased()
        switch lower {
        case "2160p", "uhd", "4k uhd":
            return "4K"
        case "hdr10", "hdr10+", "hdr":
            return "HDR"
        case "dv", "dolby vision", "dovi":
            return "DV"
        case "1080p", "fhd":
            return "1080P"
        default:
            return raw
        }
    }

    public static func isUGC(sourceKind: WatchNowSourceKind, sourceName: String) -> Bool {
        if sourceKind == .bilibili { return true }
        let lower = sourceName.lowercased()
        return lower.contains("bilibili") || lower.contains("哔哩") || lower.contains("b站") || lower.contains("ugc")
    }

    public static func formatResumeMono(position: Double) -> String {
        guard position > 0 else { return "立即观看" }
        let total = Int(position.rounded())
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "续播 %d:%02d:%02d", h, m, s)
        }
        return String(format: "续播 %02d:%02d", m, s)
    }

    private static func firstMatch(_ re: NSRegularExpression?, in s: String) -> [String]? {
        guard let re else { return nil }
        let ns = s as NSString
        guard let m = re.firstMatch(in: s, options: [], range: NSRange(location: 0, length: ns.length)) else {
            return nil
        }
        return (0..<m.numberOfRanges).map { idx in
            let r = m.range(at: idx)
            return r.location == NSNotFound ? "" : ns.substring(with: r)
        }
    }

    private static func firstMatchRange(_ re: NSRegularExpression?, in s: String) -> NSRange? {
        guard let re else { return nil }
        let ns = s as NSString
        guard let m = re.firstMatch(in: s, options: [], range: NSRange(location: 0, length: ns.length)) else {
            return nil
        }
        return m.range
    }

    private static func replace(_ re: NSRegularExpression?, in s: String, with template: String) -> String {
        guard let re else { return s }
        let ns = s as NSString
        return re.stringByReplacingMatches(in: s, options: [], range: NSRange(location: 0, length: ns.length), withTemplate: template)
    }
}

// MARK: - Unified Cross-Source Watch Now Models & Aggregator

public enum WatchNowSourceKind: String, Codable, Hashable, Sendable {
    case vod
    case bilibili
    case cloudDrive
    case live
}

public struct WatchNowEntry: Identifiable, Hashable, Sendable {
    public let id: String
    public let kind: WatchNowSourceKind
    public let title: String
    public let episodeLabel: String
    public let sourceName: String
    public let posterURL: String
    public let position: Double
    public let duration: Double
    public let updatedAt: Double
    public let vodHistoryItem: WatchHistoryItem?
    public let biliCard: BiliVideoCard?

    public var isUGC: Bool {
        EditorialMetadataHygiene.isUGC(sourceKind: kind, sourceName: sourceName)
    }

    public var progressFraction: Double {
        guard duration > 0 else { return 0 }
        return min(max(position / duration, 0), 1)
    }

    public var progressPercentText: String {
        "\(Int((progressFraction * 100).rounded()))%"
    }

    public var resumeTimeText: String {
        EditorialMetadataHygiene.formatResumeMono(position: position)
    }
}

public enum WatchNowAggregator {
    /// Merges VOD, Cloud Drive, and Bilibili watch history into a unified Up-Next list sorted by `updatedAt` descending.
    public static func mergeUpNext(
        vodHistory: [WatchHistoryItem],
        biliHistory: [BiliVideoCard],
        limit: Int = 5
    ) -> [WatchNowEntry] {
        var entries: [WatchNowEntry] = []

        for item in vodHistory {
            // Skip nearly-finished items unless duration is unknown
            if PlaybackSelection.finished(item.position, item.duration) {
                continue
            }
            let isCloud = item.siteId.hasPrefix("cloud:") || item.siteName.contains("网盘") || item.siteName.contains("WebDAV")
            entries.append(
                WatchNowEntry(
                    id: "vod:\(item.id)",
                    kind: isCloud ? .cloudDrive : .vod,
                    title: item.vodName,
                    episodeLabel: item.episodeName,
                    sourceName: item.siteName.isEmpty ? "点播片源" : item.siteName,
                    posterURL: item.vodPic,
                    position: item.position,
                    duration: item.duration,
                    updatedAt: item.updatedAt,
                    vodHistoryItem: item,
                    biliCard: nil
                )
            )
        }

        for card in biliHistory {
            let viewAtMs = card.pubDate > 1_000_000_000_000 ? card.pubDate : card.pubDate * 1000
            let dur = Double(max(0, card.durationSeconds))
            let pos = Double(max(0, card.progressSeconds ?? 0))
            if card.progressSeconds == -1 || PlaybackSelection.finished(pos, dur) { continue }
            entries.append(
                WatchNowEntry(
                    id: "bili:\(card.id)",
                    kind: .bilibili,
                    title: card.title,
                    episodeLabel: card.authorName.isEmpty ? "Bilibili" : card.authorName,
                    sourceName: "哔哩哔哩",
                    posterURL: card.cover,
                    position: pos,
                    duration: dur,
                    updatedAt: viewAtMs > 0 ? viewAtMs : 1,
                    vodHistoryItem: nil,
                    biliCard: card
                )
            )
        }

        let sorted = entries.sorted { $0.updatedAt > $1.updatedAt }
        if limit > 0 {
            return Array(sorted.prefix(limit))
        }
        return sorted
    }
}

// MARK: - Watch Now Home View (Paper & Obsidian Editorial Framing)

struct WatchNowView: View {
    @Namespace private var posters
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.kinoGlassTheme) private var rawGlassTheme
    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var container: AppContainer
    @EnvironmentObject private var bili: BilibiliClient
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.kinoAccentPalette) private var accentPalette

    var popToRootTrigger: Int = 0

    private var glassTheme: KinoGlassTheme { rawGlassTheme.resolved(for: colorScheme) }

    private enum Route: Hashable {
        case vodDetail(VodDetailRoute)
        case biliDetail(BiliDetailTarget)
        case resumeBili(BiliDetailTarget, Double)
        case discoverDetail(DiscoverItem)
        case biliSearch
        case cinema
        case bilibili
        case offlineDownloads
        case cloudFiles

        var hidesRootDock: Bool {
            switch self {
            case .vodDetail, .biliDetail, .resumeBili, .discoverDetail, .biliSearch:
                return true
            case .cinema, .bilibili, .offlineDownloads, .cloudFiles:
                return false
            }
        }
    }

    @State private var navPath: [Route] = []
    @State private var viewportWidth: CGFloat = 393
    @State private var pullTracker = EditorialPullRefreshTracker(threshold: 68)
    @Environment(\.kinoIsTabActive) private var isTabActive
    @State private var historyRequest = UUID()
    @State private var historyOwner: Int64?
    @State private var historyFailed = false
    @State private var biliRecentHistory: [BiliVideoCard] = []
    @State private var showingWatchlist = false
    @State private var showingHistory = false
    @State private var confirmingClearHistory = false
    @State private var showingConfigCenter: Bool = false
    @StateObject private var embeddedBiliSearchSession = BilibiliSearchSession()

    private var isRegularLayout: Bool {
        horizontalSizeClass == .regular && viewportWidth >= 680
    }

    private func upNextEntries(history: [WatchHistoryItem]) -> [WatchNowEntry] {
        WatchNowAggregator.mergeUpNext(
            vodHistory: history,
            biliHistory: bili.isAuthenticated && historyOwner == bili.profile?.mid ? biliRecentHistory : [],
            limit: 24
        )
    }

    private var primaryInk: Color { EditorialPalette.primaryInk(for: glassTheme) }
    private var secondaryInk: Color { EditorialPalette.secondaryInk(for: glassTheme) }
    private var tertiaryInk: Color { EditorialPalette.tertiaryInk(for: glassTheme) }
    private var accentColor: Color { EditorialPalette.accent(for: glassTheme, palette: accentPalette) }
    private var cardSurface: Color { EditorialPalette.cardSurface(for: glassTheme) }
    private var cardStroke: Color { EditorialPalette.hairline(for: glassTheme) }

    var body: some View {
        NavigationStack(path: $navPath) {
            let history = container.store.history
            // LocalStore already orders newest first. Older entries cannot
            // survive the merged shelf's 24-item limit.
            let unfinished = Array(history.lazy.filter {
                !PlaybackSelection.finished($0.position, $0.duration)
            }.prefix(24))
            let entries = upNextEntries(history: unfinished)
            let cinemaEntries = entries.filter { !$0.isUGC }
            let ugcEntries = entries.filter { $0.isUGC }
            let hPad = KinoLayoutMetrics.horizontalPadding(
                forWidth: viewportWidth,
                isRegular: horizontalSizeClass == .regular
            )

            ZStack(alignment: .top) {
                EditorialPalette.canvas(for: glassTheme)
                    .ignoresSafeArea()

                VStack(spacing: 0) {
                    // Clean warm-paper / obsidian header (`在看`), status-bar safe.
                    editorialHeader(hPad: hPad, activeEntry: cinemaEntries.first ?? entries.first)

                    ScrollView(showsIndicators: false) {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            Color.clear
                                .frame(height: 0)
                                .kinoLegacyScrollOffsetProbe(coordinateSpace: "watchNowScroll", pullOnly: true)

                            if let lead = cinemaEntries.first {
                                resumeSection(lead, others: Array(cinemaEntries.dropFirst()), hPad: hPad)
                                    .padding(.vertical, 18)
                            } else if ugcEntries.isEmpty {
                                emptyState(hPad: hPad)
                            }

                            if !ugcEntries.isEmpty {
                                videoShelf(ugcEntries, hPad: hPad)
                                    .padding(.top, 10)
                                    .padding(.bottom, 22)
                            }

                            if historyFailed && bili.isAuthenticated {
                                Button {
                                    Task { await refreshWatchNow() }
                                } label: {
                                    Label("哔哩哔哩历史同步失败，点此重试", systemImage: "arrow.clockwise")
                                        .font(.footnote)
                                        .foregroundStyle(secondaryInk)
                                        .frame(minHeight: 44)
                                }
                                .padding(.horizontal, hPad)
                            }

                            quickAccessStrip(hPad: hPad)
                                .padding(.bottom, 28)

                            if !container.store.discoverWatchlist.isEmpty {
                                watchlistShelf(hPad: hPad)
                                    .padding(.bottom, 26)
                            }

                            if !container.store.favorites.isEmpty || !container.store.liveFavorites.isEmpty {
                                favoritesShelf(hPad: hPad)
                                    .padding(.bottom, 26)
                            }

                            pinnedSourcesShelf(hPad: hPad)
                                .kinoDockClearance(sidebar: 36, extra: 8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .overlay(alignment: .top) {
                        EditorialFilmReelPullIndicator(tracker: pullTracker, theme: glassTheme)
                            .padding(.top, 6)
                    }
                    .kinoTrackScrollOffset(coordinateSpace: "watchNowScroll", pullOnly: true) { minY in
                        pullTracker.update(pullOffset: minY)
                    }
                    .refreshable {
                        pullTracker.beginRefreshing()
                        await Task { @MainActor in
                            await refreshWatchNow()
                        }.value
                        pullTracker.endRefreshing()
                    }
                    .kinoSoftScrollEdge()
                }
            }
            .kinoPageEntrance(offsetY: 8)
            .readViewportWidth($viewportWidth)
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .vodDetail(let payload):
                    VodDetailView(item: payload.item, initialAlternatives: payload.initialAlternatives, autoplay: payload.autoplay)
                        .kinoPosterDestination(payload.posterSource, in: posters, reduced: reduceMotion)
                case .resumeBili(let target, let position):
                    BilibiliDetailView(target: target, resumePosition: position)
                case .biliDetail(let target):
                    BilibiliDetailView(target: target)
                case .discoverDetail(let item):
                    DiscoverDetailView(item: item)
                case .biliSearch:
                    BilibiliSearchView(session: embeddedBiliSearchSession) { target in
                        navPath.append(.biliDetail(target))
                    }
                case .cinema:
                    CinemaView(isEmbedded: true, onOpenDetail: { payload in
                        navPath.append(.vodDetail(payload))
                    }, parentPosters: posters)
                case .bilibili:
                    BilibiliView(
                        isEmbedded: true,
                        onOpenDetail: { target in
                            navPath.append(.biliDetail(target))
                        },
                        onOpenSearch: {
                            navPath.append(.biliSearch)
                        }
                    )
                case .offlineDownloads:
                    OfflineDownloadsView()
                case .cloudFiles:
                    CloudFilesBrowserView()
                }
            }
            .sheet(isPresented: $showingHistory) {
                WatchHistorySheet()
                    .environmentObject(container)
                    .environment(\.kinoGlassTheme, container.glassTheme)
                    .environment(\.kinoAccentPalette, container.accentPalette)
            }
            .alert("确认清空所有观影历史？", isPresented: $confirmingClearHistory) {
                Button("清空", role: .destructive) {
                    container.store.clearHistory()
                    KinoHaptics.shared.warning()
                }
                Button("取消", role: .cancel) {}
            }
            .sheet(isPresented: $showingWatchlist) {
                DiscoverWatchlistSheet(store: container.store) { item in
                    showingWatchlist = false
                    navPath.append(.discoverDetail(item))
                }
            }
            .sheet(isPresented: $showingConfigCenter) {
                ConfigCenterSheet(initialTab: .cloudDrives)
                    .environmentObject(container)
                    .environment(\.kinoGlassTheme, container.glassTheme)
                    .environment(\.kinoAccentPalette, container.accentPalette)
            }
            .onChange(of: popToRootTrigger) { _ in
                if !navPath.isEmpty {
                    navPath.removeAll()
                }
            }
            .onAppear {
                container.setTabNavigationDepth(navPath.filter(\.hidesRootDock).count, for: .watchNow)
            }
            .onChange(of: navPath) { newPath in
                container.setTabNavigationDepth(newPath.filter(\.hidesRootDock).count, for: .watchNow)
            }
            .task(id: "\(bili.profile?.mid ?? 0)-\(bili.isAuthenticated)-\(isTabActive)-\(container.activePlaybackRequest == nil)-\(navPath.isEmpty)") {
                guard isTabActive, container.activePlaybackRequest == nil, navPath.isEmpty else { return }
                await refreshWatchNow()
            }
        }
    }

    private func refreshWatchNow() async {
        let request = UUID()
        historyRequest = request
        historyFailed = false
        let owner = bili.profile?.mid
        if historyOwner != owner || !bili.isAuthenticated { biliRecentHistory = [] }
        historyOwner = owner
        guard bili.isAuthenticated else { return }
        let result = try? await bili.fetchCloudHistory()
        guard request == historyRequest, !Task.isCancelled, bili.isAuthenticated, owner == bili.profile?.mid else { return }
        if let result {
            biliRecentHistory = Array(result.items.prefix(6))
        } else {
            historyFailed = true
        }
    }

    // MARK: - Editorial Header (`在看`, Status-Bar Safe)

    private func editorialHeader(hPad: CGFloat, activeEntry: WatchNowEntry?) -> some View {
        HStack(alignment: .center, spacing: 4) {
            Text("在看")
                .font(EditorialTypography.serifTitle(size: isRegularLayout ? 34 : 30, weight: .bold))
                .foregroundStyle(primaryInk)
                .tracking(0.4)

            Spacer()

            WatchlistShortcut(count: container.store.discoverWatchlist.count) { showingWatchlist = true }

            Button { showingHistory = true } label: {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(primaryInk)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(KinoPressButtonStyle())
            .accessibilityLabel("观看历史")

            Menu {
                if let active = activeEntry, let vodHist = active.vodHistoryItem {
                    Button(role: .destructive) {
                        KinoHaptics.shared.tap()
                        container.store.removeHistory(id: vodHist.id)
                    } label: {
                        Label("从待播清单移除", systemImage: "trash")
                    }
                }
                if !container.store.history.isEmpty {
                    Button(role: .destructive) {
                        KinoHaptics.shared.tap()
                        confirmingClearHistory = true
                    } label: {
                        Label("清空观影历史", systemImage: "xmark.bin")
                    }
                }
                Button {
                    KinoHaptics.shared.tap()
                    navPath.append(.cinema)
                } label: {
                    Label("打开全部片源", systemImage: "film.stack")
                }
                Button {
                    KinoHaptics.shared.tap()
                    navPath.append(.bilibili)
                } label: {
                    Label("进入 Bilibili 专区", systemImage: "play.tv")
                }
                Button {
                    KinoHaptics.shared.tap()
                    showingConfigCenter = true
                } label: {
                    Label("配置中心", systemImage: "slider.horizontal.3")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(primaryInk)
                    .frame(width: 36, height: 36)
                    .kinoLiquidGlass(interactive: true, in: Circle())
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("更多操作")
        }
        .padding(.horizontal, hPad)
        .padding(.top, isRegularLayout ? 12 : 6)
        .padding(.bottom, 10)
        .background(EditorialPalette.canvas(for: glassTheme))
    }

    // MARK: - Resume spread

    private func resumeSection(_ lead: WatchNowEntry, others: [WatchNowEntry], hPad: CGFloat) -> some View {
        let split = isRegularLayout && viewportWidth >= 860 && !others.isEmpty
        let width = max(0, viewportWidth - 2 * hPad)
        return VStack(alignment: .leading, spacing: 26) {
            HStack(alignment: .center, spacing: 28) {
                leadStory(lead)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if split {
                    Rectangle().fill(cardStroke).frame(width: 1, height: 238)
                    VStack(spacing: 14) {
                        ForEach(others.prefix(3)) { item in
                            compactResume(item)
                        }
                    }
                    .frame(width: width * 0.36)
                }
            }
            .padding(.horizontal, hPad)

            let remaining = Array(others.dropFirst(split ? 3 : 0))
            if !remaining.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    shelfHeader(title: "接着看", trailingText: "全部历史") { showingHistory = true }
                        .padding(.horizontal, hPad)
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 14) {
                            ForEach(remaining) { item in
                                resumePoster(item, width: shelfWidth(hPad))
                            }
                        }
                        .padding(.horizontal, hPad)
                    }
                }
            }
        }
    }

    private func shelfWidth(_ inset: CGFloat) -> CGFloat {
        let available = max(260, viewportWidth - inset)
        let columns: CGFloat = isRegularLayout ? max(4, (available / 158).rounded(.down)) : 2.65
        return min(174, (available - 14 * (columns - 1)) / columns)
    }

    private func artwork(_ item: WatchNowEntry, width: CGFloat, landscape: Bool = false) -> some View {
        let icon = landscape ? "play.tv" : (item.kind == .cloudDrive ? "externaldrive" : "film")
        let radius: CGFloat = width < 80 ? 6 : 11
        return Group {
            if item.posterURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                EditorialGrainPlaceholder(theme: glassTheme, icon: icon, cornerRadius: radius, showBorder: false)
            } else {
                KinoPosterImage(
                    urlString: landscape ? item.posterURL : KinoHeroArtwork.highResPoster(item.posterURL),
                    cornerRadius: radius, placeholderIcon: icon,
                    maxPixelSize: width > 155 ? 780 : 480, showBorder: false, fallbackTitle: item.title
                )
            }
        }
        .frame(width: width, height: width * (landscape ? 0.5625 : 1.48))
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }

    private func progress(_ entry: WatchNowEntry) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(primaryInk.opacity(0.13))
                Capsule().fill(accentColor)
                    .frame(width: geo.size.width * CGFloat(entry.progressFraction))
            }
        }
        .frame(height: 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("观看进度")
        .accessibilityValue(entry.progressPercentText)
    }

    private func leadStory(_ item: WatchNowEntry) -> some View {
        let clean = EditorialMetadataHygiene.cleanCloudTitle(item.title, episodeHint: item.episodeLabel)
        let posterWidth: CGFloat = isRegularLayout ? min(226, viewportWidth * 0.19) : min(154, viewportWidth * 0.35)
        let source = EditorialMetadataHygiene.splitSourceTags(item.sourceName).first ?? item.sourceName
        return Button {
            KinoHaptics.shared.tap()
            openWatchNowEntry(item)
        } label: {
            HStack(spacing: isRegularLayout ? 26 : 16) {
                artwork(item, width: posterWidth)
                    .shadow(color: Color.black.opacity(glassTheme == .daylight ? 0.14 : 0.32), radius: 10, y: 6)
                VStack(alignment: .leading, spacing: isRegularLayout ? 15 : 9) {
                    HStack(spacing: 6) {
                        Text("上次观看")
                            .tracking(0.8)
                        Spacer(minLength: 0)
                        if item.duration > 0 {
                            Text(item.progressPercentText).monospacedDigit()
                        }
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(accentColor)
                    Text(clean.title)
                        .font(EditorialTypography.serifTitle(size: isRegularLayout ? 31 : 22, weight: .bold))
                        .foregroundStyle(primaryInk)
                        .lineLimit(2)
                        .minimumScaleFactor(0.84)
                    let facts = [clean.episodeBadge, source].compactMap { $0 }.filter { !$0.isEmpty }
                    if !facts.isEmpty {
                        Text(facts.joined(separator: " · "))
                            .font(.subheadline)
                            .foregroundStyle(secondaryInk)
                            .lineLimit(1)
                    }
                    if item.duration > 0 { progress(item).padding(.top, 4) }
                    HStack(spacing: 8) {
                        Image(systemName: "play.circle.fill")
                            .font(.system(size: isRegularLayout ? 38 : 32))
                            .foregroundStyle(accentColor)
                        Text(item.resumeTimeText)
                            .font(.system(size: isRegularLayout ? 16 : 14, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(primaryInk)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }.padding(.top, 4)
                }
                .frame(maxWidth: isRegularLayout ? 394 : .infinity, alignment: .leading)
            }
            .multilineTextAlignment(.leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(KinoPressButtonStyle(scale: 0.985, triggerHaptic: false))
        .contextMenu { historyActions(item) }
    }

    private func compactResume(_ item: WatchNowEntry) -> some View {
        let clean = EditorialMetadataHygiene.cleanCloudTitle(item.title, episodeHint: item.episodeLabel)
        return Button { openWatchNowEntry(item) } label: {
            HStack(spacing: 14) {
                artwork(item, width: 52)
                VStack(alignment: .leading, spacing: 7) {
                    Text(clean.title).font(.headline).foregroundStyle(primaryInk).lineLimit(1)
                    Text([clean.episodeBadge, item.resumeTimeText].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption).monospacedDigit().foregroundStyle(secondaryInk).lineLimit(1)
                    if item.duration > 0 { progress(item) }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.contentShape(Rectangle())
        }
        .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
        .contextMenu { historyActions(item) }
    }

    private func resumePoster(_ item: WatchNowEntry, width: CGFloat) -> some View {
        let clean = EditorialMetadataHygiene.cleanCloudTitle(item.title, episodeHint: item.episodeLabel)
        return Button { openWatchNowEntry(item) } label: {
            VStack(alignment: .leading, spacing: 7) {
                artwork(item, width: width)
                progress(item).opacity(item.duration > 0 ? 1 : 0)
                KinoPosterTitle(title: clean.title, ink: primaryInk)
                Text([clean.episodeBadge, item.resumeTimeText].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).monospacedDigit().foregroundStyle(secondaryInk).lineLimit(1)
            }
            .frame(width: width, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(KinoPressButtonStyle(scale: 0.97, triggerHaptic: false))
        .contextMenu { historyActions(item) }
    }

    @ViewBuilder private func historyActions(_ item: WatchNowEntry) -> some View {
        if let history = item.vodHistoryItem {
            let favorite = container.store.isFavorited(showId: history.id)
            Button { _ = container.store.toggleFavorite(from: history.asVodItem) } label: {
                Label(favorite ? "取消收藏" : "收藏", systemImage: favorite ? "heart.slash" : "heart")
            }
            Button(role: .destructive) { container.store.removeHistory(id: history.id) } label: {
                Label("从继续观看移除", systemImage: "trash")
            }
        }
    }

    private func videoShelf(_ videos: [WatchNowEntry], hPad: CGFloat) -> some View {
        let width: CGFloat = isRegularLayout ? 246 : min(232, viewportWidth * 0.59)
        return VStack(alignment: .leading, spacing: 12) {
            shelfHeader(title: "B 站续播", trailingText: "专区") { navPath.append(.bilibili) }
                .padding(.horizontal, hPad)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(videos) { video in
                        Button { openWatchNowEntry(video) } label: {
                            VStack(alignment: .leading, spacing: 7) {
                                artwork(video, width: width, landscape: true)
                                progress(video).opacity(video.duration > 0 ? 1 : 0)
                                KinoPosterTitle(title: video.title, ink: primaryInk)
                                Text(video.episodeLabel + "  ·  " + video.resumeTimeText)
                                    .font(.caption).monospacedDigit().foregroundStyle(secondaryInk).lineLimit(1)
                            }
                            .multilineTextAlignment(.leading)
                            .frame(width: width, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(KinoPressButtonStyle(scale: 0.98, triggerHaptic: false))
                    }
                }.padding(.horizontal, hPad)
            }
        }
    }

    private func emptyState(hPad: CGFloat) -> some View {
        Button { container.selectTab(.discover) } label: {
            HStack(spacing: 16) {
                Image(systemName: "film.stack").font(.largeTitle).foregroundStyle(accentColor)
                VStack(alignment: .leading, spacing: 6) {
                    Text("去发现一部好片").font(.headline).foregroundStyle(primaryInk)
                    Text("看过的影片会在这里保留进度").font(.subheadline).foregroundStyle(secondaryInk)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(secondaryInk)
            }
            .multilineTextAlignment(.leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
        .padding(.horizontal, hPad)
        .padding(.vertical, 32)
    }

    // MARK: - Editorial Quick Access Strip

    private func quickAccessStrip(hPad: CGFloat) -> some View {
        HStack(spacing: isRegularLayout ? 12 : 8) {
            quickAccessChip(icon: "film.stack", title: "片源") { navPath.append(.cinema) }
            quickAccessChip(icon: "play.tv", title: "B 站") { navPath.append(.bilibili) }
            quickAccessChip(icon: "externaldrive", title: "网盘") { navPath.append(.cloudFiles) }
            quickAccessChip(icon: "arrow.down.circle", title: "离线") { navPath.append(.offlineDownloads) }
        }
        .padding(.vertical, 7)
        .overlay(alignment: .top) { Rectangle().fill(cardStroke).frame(height: 0.5) }
        .overlay(alignment: .bottom) { Rectangle().fill(cardStroke).frame(height: 0.5) }
        .padding(.horizontal, hPad)
    }

    private func quickAccessChip(
        icon: String,
        title: String,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            KinoHaptics.shared.tap()
            action()
        } label: {
            let layout = isRegularLayout ? AnyLayout(HStackLayout(spacing: 9)) : AnyLayout(VStackLayout(spacing: 6))
            layout {
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(accentColor)
                    .frame(height: 21)
                Text(title)
                    .font(.system(size: isRegularLayout ? 14 : 12, weight: .medium))
                    .foregroundStyle(primaryInk)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity, minHeight: isRegularLayout ? 50 : 62)
            .contentShape(Rectangle())
        }
        .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))
    }

    // MARK: - Favorites Shelf (VOD + Live Unified)

    private func favoritesShelf(hPad: CGFloat) -> some View {
        let shelfSpacing: CGFloat = 14
        let cardWidth = shelfWidth(hPad)
        let cardHeight: CGFloat = cardWidth * 1.48

        return VStack(alignment: .leading, spacing: 12) {
            shelfHeader(title: "我的收藏", trailingText: "全部") {
                container.selectTab(.library)
            }
            .padding(.horizontal, hPad)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: shelfSpacing) {
                    ForEach(container.store.favorites.prefix(16)) { fav in
                        let cleaned = EditorialMetadataHygiene.cleanCloudTitle(fav.vodName)
                        let tags = EditorialMetadataHygiene.splitSourceTags(fav.siteName, limit: 2)

                        VStack(alignment: .leading, spacing: 6) {
                            Group {
                                if !fav.vodPic.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                    KinoPosterImage(
                                        urlString: fav.vodPic,
                                        cornerRadius: 12,
                                        maxPixelSize: 400,
                                        showBorder: false
                                    )
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .strokeBorder(EditorialPalette.innerStroke(for: glassTheme), lineWidth: 0.5)
                                    }
                                } else {
                                    EditorialGrainPlaceholder(
                                        theme: glassTheme,
                                        icon: "film",
                                        cornerRadius: 12
                                    )
                                }
                            }
                            .frame(width: cardWidth, height: cardHeight)

                            Text(cleaned.title)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(primaryInk)
                                .lineLimit(1)

                            Text(tags.joined(separator: " · "))
                                .font(EditorialTypography.monoMeta(size: 10.5, weight: .medium))
                                .foregroundStyle(secondaryInk)
                                .lineLimit(1)
                        }
                        .frame(width: cardWidth, alignment: .leading)
                        .contentShape(Rectangle())
                        .kinoPosterSource("favorite|" + fav.asVodItem.id, in: posters, reduced: reduceMotion)
                        .onTapGesture {
                            KinoHaptics.shared.tap()
                            var route = VodDetailRoute(item: fav.asVodItem)
                            route.posterSource = "favorite|" + route.item.id
                            navPath.append(.vodDetail(route))
                        }
                    }

                    ForEach(container.store.liveFavorites.prefix(8)) { liveFav in
                        VStack(alignment: .leading, spacing: 6) {
                            Group {
                                if let logo = liveFav.logo, !logo.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                    ZStack {
                                        EditorialGrainPlaceholder(
                                            theme: glassTheme,
                                            icon: "dot.radiowaves.left.and.right",
                                            cornerRadius: 12,
                                            showBorder: false
                                        )
                                        KinoPosterImage(
                                            urlString: logo,
                                            cornerRadius: 12,
                                            placeholderIcon: "dot.radiowaves.left.and.right",
                                            maxPixelSize: 320,
                                            showBorder: false
                                        )
                                    }
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .strokeBorder(EditorialPalette.innerStroke(for: glassTheme), lineWidth: 0.5)
                                    }
                                } else {
                                    EditorialGrainPlaceholder(
                                        theme: glassTheme,
                                        icon: "dot.radiowaves.left.and.right",
                                        caption: "LIVE",
                                        cornerRadius: 12
                                    )
                                }
                            }
                            .frame(width: cardWidth, height: cardHeight)

                            Text(liveFav.channelName)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(primaryInk)
                                .lineLimit(1)

                            Text("直播 · \(liveFav.sourceName)")
                                .font(EditorialTypography.monoMeta(size: 10.5, weight: .medium))
                                .foregroundStyle(secondaryInk)
                                .lineLimit(1)
                        }
                        .frame(width: cardWidth, alignment: .leading)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            KinoHaptics.shared.tap()
                            if let line = liveFav.lines.first, let streamURL = URL(string: line.url) {
                                let req = PlaybackMediaRequest(
                                    id: "live-fav::\(liveFav.id)",
                                    title: liveFav.channelName,
                                    subtitle: liveFav.sourceName,
                                    url: streamURL,
                                    headers: line.headers ?? [:],
                                    isLive: true,
                                    preferredEngine: line.url.lowercased().contains(".flv") ? .ffmpeg : .auto,
                                    liveContext: .iptv(
                                        sourceId: liveFav.sourceId,
                                        sourceName: liveFav.sourceName,
                                        channelId: liveFav.id,
                                        channelName: liveFav.channelName,
                                        group: liveFav.group,
                                        lines: liveFav.lines,
                                        activeLineIndex: 0,
                                        epgNowTitle: nil
                                    )
                                )
                                container.presentPlayer(request: req)
                            } else {
                                container.selectTab(.live)
                            }
                        }
                    }
                }
                .padding(.horizontal, hPad)
            }
        }
    }

    // MARK: - Independent Discover Watchlist Shelf ("我的想看")

    private func watchlistShelf(hPad: CGFloat) -> some View {
        let shelfSpacing: CGFloat = 14
        let cardWidth = shelfWidth(hPad)
        let cardHeight: CGFloat = cardWidth * 1.48

        return VStack(alignment: .leading, spacing: 12) {
            shelfHeader(title: "我的想看", trailingText: "\(container.store.discoverWatchlist.count) 部") {
                showingWatchlist = true
            }
            .padding(.horizontal, hPad)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: shelfSpacing) {
                    ForEach(container.store.discoverWatchlist.prefix(20)) { item in
                        Button {
                            KinoHaptics.shared.tap()
                            navPath.append(.discoverDetail(item.toDiscoverItem()))
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                KinoPosterImage(urlString: item.posterURL ?? "", cornerRadius: 12,
                                                placeholderIcon: item.mediaType == .anime ? "sparkles.tv" : "film",
                                                maxPixelSize: 400, showBorder: false, fallbackTitle: item.title)
                                    .frame(width: cardWidth, height: cardHeight)
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .strokeBorder(EditorialPalette.innerStroke(for: glassTheme), lineWidth: 0.5)
                                    }
                                KinoPosterTitle(title: item.title, ink: primaryInk)
                                HStack(spacing: 6) {
                                    if let rating = item.rating, rating > 0 && rating <= 10 {
                                        Text(String(format: "%.1f", rating))
                                            .fontWeight(.semibold)
                                            .foregroundStyle(accentColor)
                                    }
                                    Text(item.year.map(String.init) ?? item.mediaType.displayName)
                                        .foregroundStyle(secondaryInk)
                                        .lineLimit(1)
                                }
                                .font(.caption.monospacedDigit())
                            }
                            .frame(width: cardWidth, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(KinoPressButtonStyle(scale: 0.98, triggerHaptic: false))
                        .contextMenu {
                            Button(role: .destructive) {
                                container.store.removeFromDiscoverWatchlist(id: item.id)
                            } label: {
                                Label("移出想看", systemImage: "bookmark.slash")
                            }
                        }
                    }
                }
                .padding(.horizontal, hPad)
            }
        }
    }

    // MARK: - Frequent Sources Shelf

    private func pinnedSourcesShelf(hPad: CGFloat) -> some View {
        let sites = container.store.mergedSites(includeHidden: false).filter { !$0.isUtilityStub }

        return VStack(alignment: .leading, spacing: 12) {
            if !sites.isEmpty {
                shelfHeader(title: "常看片源", trailingText: "全部") {
                    navPath.append(.cinema)
                }
                .padding(.horizontal, hPad)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(sites.prefix(12)) { site in
                            let tags = EditorialMetadataHygiene.splitSourceTags(site.name, limit: 2)
                            Button {
                                KinoHaptics.shared.selection()
                                container.isCinemaAggregatedMode = false
                                container.selectSite(site)
                                navPath.append(.cinema)
                            } label: {
                                HStack(spacing: 6) {
                                    Circle()
                                        .fill(accentColor)
                                        .frame(width: 5, height: 5)
                                    Text(tags.first ?? site.name)
                                        .font(.system(size: 12.5, weight: .medium))
                                        .foregroundStyle(primaryInk)
                                    if tags.count > 1 {
                                        Text(tags[1])
                                            .font(EditorialTypography.monoMeta(size: 9.5, weight: .semibold))
                                            .foregroundStyle(secondaryInk)
                                    }
                                }
                                .padding(.horizontal, 13)
                                .padding(.vertical, 8.5)
                                .kinoLiquidGlass(interactive: true, in: Capsule())
                            }
                            .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))
                        }
                    }
                    .padding(.horizontal, hPad)
                }
            }
        }
    }

    private func shelfHeader(title: String, trailingText: String? = nil, action: @escaping () -> Void) -> some View {
        Button {
            KinoHaptics.shared.tap()
            action()
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(title)
                    .font(EditorialTypography.serifTitle(size: 19.5, weight: .bold))
                    .foregroundStyle(primaryInk)
                Spacer()
                HStack(spacing: 3) {
                    if let trailingText {
                        Text(trailingText)
                            .font(.system(size: 12, weight: .medium))
                    }
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10.5, weight: .semibold))
                }
                .foregroundStyle(secondaryInk)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(KinoPressButtonStyle(scale: 0.99, triggerHaptic: false))
    }

    private func openWatchNowEntry(_ entry: WatchNowEntry) {
        switch entry.kind {
        case .vod, .cloudDrive:
            if let item = entry.vodHistoryItem?.asVodItem {
                navPath.append(.vodDetail(VodDetailRoute(item: item, autoplay: true)))
            }
        case .bilibili:
            if let card = entry.biliCard {
                let target: BiliDetailTarget = card.isBangumi
                    ? .bangumi(seasonId: card.seasonId, epId: card.epId, title: card.title, cover: card.cover)
                    : .video(bvid: card.bvid, initialCard: card)
                navPath.append(.resumeBili(target, entry.position))
            }
        case .live:
            container.selectTab(.live)
        }
    }
}
