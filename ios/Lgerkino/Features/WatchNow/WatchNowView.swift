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
    @State private var selectedHeroIndex: Int = 0
    @State private var heroScrollBox = KinoHeroScrollBox()
    @State private var pullTracker = EditorialPullRefreshTracker(threshold: 68)
    @Environment(\.kinoIsTabActive) private var isTabActive
    @State private var biliRecentHistory: [BiliVideoCard] = []
    @State private var showingConfigCenter: Bool = false
    @StateObject private var embeddedBiliSearchSession = BilibiliSearchSession()

    private var isRegularLayout: Bool {
        horizontalSizeClass == .regular && viewportWidth >= 680
    }

    private var heroCardHeight: CGFloat {
        isRegularLayout ? 404 : min(364, max(308, viewportWidth * 0.88))
    }

    private func upNextEntries(history: [WatchHistoryItem]) -> [WatchNowEntry] {
        WatchNowAggregator.mergeUpNext(
            vodHistory: history,
            biliHistory: biliRecentHistory,
            limit: 8
        )
    }

    private func safeHeroIndex(count: Int) -> Int {
        guard count > 0 else { return 0 }
        return min(max(0, selectedHeroIndex), count - 1)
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
            let unfinished = history.filter { !PlaybackSelection.finished($0.position, $0.duration) }
            let entries = upNextEntries(history: unfinished)
            // Strict UGC downgrade isolation: 16:9 text-heavy Bilibili/UGC thumbnails NEVER become full-bleed heroes.
            let cinemaEntries = entries.filter { !$0.isUGC }
            let ugcEntries = entries.filter { $0.isUGC }
            let currentHeroIdx = safeHeroIndex(count: cinemaEntries.count)
            let activeCinemaEntry: WatchNowEntry? = cinemaEntries.indices.contains(currentHeroIdx) ? cinemaEntries[currentHeroIdx] : nil
            let hPad = KinoLayoutMetrics.horizontalPadding(
                forWidth: viewportWidth,
                isRegular: horizontalSizeClass == .regular
            )

            ZStack(alignment: .top) {
                EditorialPalette.canvas(for: glassTheme)
                    .ignoresSafeArea()

                VStack(spacing: 0) {
                    // Clean warm-paper / obsidian header (`在看`), status-bar safe.
                    editorialHeader(hPad: hPad, activeEntry: activeCinemaEntry ?? entries.first)

                    ScrollView(showsIndicators: false) {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            Color.clear
                                .frame(height: 0)
                                .kinoLegacyScrollOffsetProbe(coordinateSpace: "watchNowScroll")

                            if !cinemaEntries.isEmpty {
                                insetCinemaHeroSection(
                                    entries: cinemaEntries,
                                    safeIdx: currentHeroIdx,
                                    hPad: hPad
                                )
                                .padding(.top, 6)
                                .padding(.bottom, 22)
                            } else if ugcEntries.isEmpty {
                                emptyEditorialHeroCard(hPad: hPad)
                                    .padding(.top, 14)
                                    .padding(.bottom, 22)
                            }

                            // Isolated horizontal Continue Watching lead cards for Bilibili / UGC entries.
                            if !ugcEntries.isEmpty {
                                ugcLeadSection(entries: ugcEntries, hPad: hPad)
                                    .padding(.top, cinemaEntries.isEmpty ? 14 : 0)
                                    .padding(.bottom, 24)
                            }

                            quickAccessStrip(hPad: hPad)
                                .padding(.bottom, 26)

                            if !unfinished.isEmpty {
                                continueWatchingShelf(history: unfinished, hPad: hPad)
                                    .padding(.bottom, 26)
                            }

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
                    .kinoTrackScrollOffset(coordinateSpace: "watchNowScroll") { minY in
                        pullTracker.update(pullOffset: minY)
                        heroScrollBox.model.updateFromScroll(rawOffset: minY, stageHeight: heroCardHeight)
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
                    CinemaView(isEmbedded: true) { payload in
                        navPath.append(.vodDetail(payload))
                    }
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
            .task(id: "\(bili.isAuthenticated)-\(isTabActive)-\(container.activePlaybackRequest == nil)-\(navPath.isEmpty)") {
                guard isTabActive, container.activePlaybackRequest == nil, navPath.isEmpty else { return }
                await refreshWatchNow()
            }
        }
    }

    private func refreshWatchNow() async {
        guard bili.isAuthenticated else {
            biliRecentHistory = []
            return
        }
        if let res = try? await bili.fetchCloudHistory(), !Task.isCancelled, bili.isAuthenticated {
            biliRecentHistory = Array(res.items.prefix(6))
        }
    }

    // MARK: - Editorial Header (`在看`, Status-Bar Safe)

    private func editorialHeader(hPad: CGFloat, activeEntry: WatchNowEntry?) -> some View {
        HStack(alignment: .center) {
            Text("在看")
                .font(EditorialTypography.serifTitle(size: isRegularLayout ? 34 : 30, weight: .bold))
                .foregroundStyle(primaryInk)
                .tracking(0.4)

            Spacer()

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
                        container.store.clearHistory()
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
                    .background(cardSurface, in: Circle())
                    .overlay {
                        Circle().strokeBorder(cardStroke, lineWidth: 0.6)
                    }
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

    // MARK: - Inset Framed Cinema Hero (VOD / Cloud Drive Posters ONLY)

    private func insetCinemaHeroSection(
        entries: [WatchNowEntry],
        safeIdx: Int,
        hPad: CGFloat
    ) -> some View {
        let cardHeight = heroCardHeight
        let cornerRadius: CGFloat = 20
        let frameShape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        return TabView(selection: $selectedHeroIndex) {
            ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                insetCinemaHeroSlide(
                    entry: entry,
                    totalCount: entries.count,
                    safeIdx: safeIdx,
                    cardHeight: cardHeight,
                    cornerRadius: cornerRadius
                )
                .tag(index)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .frame(height: cardHeight)
        .clipShape(frameShape)
        .overlay {
            frameShape
                .strokeBorder(EditorialPalette.innerStroke(for: glassTheme), lineWidth: 0.6)
                .allowsHitTesting(false)
        }
        .shadow(
            color: EditorialPalette.contactShadow(for: glassTheme),
            radius: glassTheme == .daylight ? 16 : 22,
            x: 0,
            y: glassTheme == .daylight ? 9 : 12
        )
        .shadow(color: EditorialPalette.ambientShadow(for: glassTheme), radius: 4, x: 0, y: 2)
        .padding(.horizontal, hPad)
    }

    private func insetCinemaHeroSlide(
        entry: WatchNowEntry,
        totalCount: Int,
        safeIdx: Int,
        cardHeight: CGFloat,
        cornerRadius: CGFloat
    ) -> some View {
        let cleaned = EditorialMetadataHygiene.cleanCloudTitle(entry.title, episodeHint: entry.episodeLabel)
        let sourceTags = EditorialMetadataHygiene.splitSourceTags(entry.sourceName)
        let posterURL = KinoHeroArtwork.highResPoster(entry.posterURL)

        return Button {
            KinoHaptics.shared.tap()
            openWatchNowEntry(entry)
        } label: {
            ZStack(alignment: .bottomLeading) {
                if !posterURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    KinoPosterImage(
                        urlString: posterURL,
                        cornerRadius: cornerRadius,
                        placeholderIcon: "film",
                        maxPixelSize: 880,
                        showBorder: false
                    )
                    .frame(maxWidth: .infinity)
                    .frame(height: cardHeight)
                } else {
                    EditorialGrainPlaceholder(
                        theme: .obsidian,
                        icon: entry.kind == .cloudDrive ? "externaldrive" : "film",
                        caption: sourceTags.first,
                        cornerRadius: cornerRadius,
                        showBorder: false
                    )
                    .frame(maxWidth: .infinity)
                    .frame(height: cardHeight)
                }

                LinearGradient(
                    stops: [
                        .init(color: Color.clear, location: 0.0),
                        .init(color: Color.clear, location: 0.34),
                        .init(color: Color(hex: 0x0F0E0D, opacity: 0.48), location: 0.60),
                        .init(color: Color(hex: 0x0F0E0D, opacity: 0.88), location: 0.85),
                        .init(color: Color(hex: 0x0F0E0D, opacity: 0.96), location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .allowsHitTesting(false)

                VStack(alignment: .leading, spacing: 9) {
                    // Separated micro-outlined source/quality pills + episode badge
                    HStack(spacing: 6) {
                        ForEach(sourceTags.prefix(2), id: \.self) { tag in
                            Text(tag)
                                .font(EditorialTypography.monoMeta(size: 10, weight: .semibold))
                                .foregroundStyle(Color(hex: 0xF4F0E8))
                                .padding(.horizontal, 7.5)
                                .padding(.vertical, 3)
                                .background(Color.white.opacity(0.14), in: Capsule(style: .continuous))
                                .overlay {
                                    Capsule(style: .continuous)
                                        .strokeBorder(Color.white.opacity(0.24), lineWidth: 0.5)
                                }
                        }

                        if let ep = cleaned.episodeBadge {
                            Text(ep)
                                .font(EditorialTypography.monoMeta(size: 10, weight: .semibold))
                                .foregroundStyle(Color(hex: 0xE8E0D4))
                                .lineLimit(1)
                        }

                        Spacer(minLength: 4)

                        if entry.duration > 0 {
                            Text(entry.progressPercentText)
                                .font(EditorialTypography.monoMeta(size: 10.5, weight: .bold))
                                .foregroundStyle(Color(hex: 0xFAF8F4))
                        }
                    }

                    Text(cleaned.title)
                        .font(EditorialTypography.serifTitle(size: isRegularLayout ? 30 : 24, weight: .bold))
                        .foregroundStyle(Color(hex: 0xFAF8F4))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    // Thin cinnabar progress rail + resume mono readout
                    if entry.duration > 0 {
                        ZStack(alignment: .leading) {
                            Capsule(style: .continuous)
                                .fill(Color.white.opacity(0.24))
                            Capsule(style: .continuous)
                                .fill(accentPalette.primary)
                                .scaleEffect(x: max(0.03, entry.progressFraction), y: 1, anchor: .leading)
                        }
                        .frame(height: 3)
                        .frame(maxWidth: isRegularLayout ? 380 : .infinity)
                    }

                    HStack(alignment: .center, spacing: 10) {
                        HStack(spacing: 6) {
                            Image(systemName: "play.fill")
                                .font(.system(size: 10.5, weight: .bold))
                            Text(entry.resumeTimeText)
                                .font(EditorialTypography.monoMeta(size: 12, weight: .semibold))
                        }
                        .foregroundStyle(Color(hex: 0x1F1C19))
                        .padding(.horizontal, 16)
                        .frame(minHeight: 40)
                        .background(Color(hex: 0xFBF9F4), in: Capsule(style: .continuous))

                        Spacer()

                        if totalCount > 1 {
                            HStack(spacing: 4.5) {
                                ForEach(0..<totalCount, id: \.self) { idx in
                                    Capsule(style: .continuous)
                                        .fill(idx == safeIdx ? Color(hex: 0xFAF8F4) : Color.white.opacity(0.32))
                                        .frame(width: idx == safeIdx ? 16 : 5, height: 4.5)
                                        .animation(KinoTheme.Motion.snappy, value: safeIdx)
                                }
                            }
                        }
                    }
                    .padding(.top, 2)
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 18)
            }
            .frame(maxWidth: .infinity)
            .frame(height: cardHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Isolated Bilibili / UGC Horizontal Continue Watching Lead Cards

    private func ugcLeadSection(entries: [WatchNowEntry], hPad: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            shelfHeader(title: "B站续播", trailingText: "专区") {
                navPath.append(.bilibili)
            }
            .padding(.horizontal, hPad)

            VStack(spacing: 11) {
                ForEach(entries.prefix(3)) { entry in
                    ugcContinueWatchingCard(entry: entry)
                }
            }
            .padding(.horizontal, hPad)
        }
    }

    /// Strictly uncropped 16:9 thumbnail paired with warm-paper ivory/obsidian info panel.
    private func ugcContinueWatchingCard(entry: WatchNowEntry) -> some View {
        let thumbWidth: CGFloat = isRegularLayout ? 204 : 148
        let thumbHeight: CGFloat = thumbWidth * 9.0 / 16.0
        let creator = entry.biliCard?.authorName.trimmingCharacters(in: .whitespacesAndNewlines) ?? entry.episodeLabel

        return Button {
            KinoHaptics.shared.tap()
            openWatchNowEntry(entry)
        } label: {
            HStack(alignment: .center, spacing: 12) {
                // Left: full uncropped 16:9 thumbnail with 0.5pt inner stroke
                Group {
                    if !entry.posterURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        KinoPosterImage(
                            urlString: entry.posterURL,
                            cornerRadius: 10,
                            placeholderIcon: "play.tv",
                            maxPixelSize: 420,
                            showBorder: false
                        )
                    } else {
                        EditorialGrainPlaceholder(
                            theme: glassTheme,
                            icon: "play.tv",
                            cornerRadius: 10,
                            showBorder: false
                        )
                    }
                }
                .frame(width: thumbWidth, height: thumbHeight)
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(EditorialPalette.innerStroke(for: glassTheme), lineWidth: 0.5)
                        .allowsHitTesting(false)
                }

                // Right: warm-paper ivory / obsidian metadata panel
                VStack(alignment: .leading, spacing: 6) {
                    Text(creator.isEmpty ? "BILIBILI" : creator)
                        .font(EditorialTypography.monoMeta(size: 10, weight: .medium))
                        .foregroundStyle(secondaryInk)
                        .lineLimit(1)

                    Text(entry.title)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(primaryInk)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    Spacer(minLength: 2)

                    if entry.duration > 0 {
                        ZStack(alignment: .leading) {
                            Capsule(style: .continuous)
                                .fill(EditorialPalette.hairline(for: glassTheme))
                            Capsule(style: .continuous)
                                .fill(accentColor)
                                .scaleEffect(x: max(0.04, entry.progressFraction), y: 1, anchor: .leading)
                        }
                        .frame(height: 2.5)
                    }

                    HStack(spacing: 8) {
                        HStack(spacing: 4) {
                            Image(systemName: "play.fill")
                                .font(.system(size: 8.5, weight: .bold))
                            Text(entry.resumeTimeText)
                                .font(EditorialTypography.monoMeta(size: 10.5, weight: .semibold))
                        }
                        .foregroundStyle(accentColor)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(accentColor.opacity(0.09), in: Capsule(style: .continuous))
                        .overlay {
                            Capsule(style: .continuous)
                                .strokeBorder(accentColor.opacity(0.28), lineWidth: 0.5)
                        }

                        if entry.duration > 0 {
                            Text(entry.progressPercentText)
                                .font(EditorialTypography.monoMeta(size: 10, weight: .medium))
                                .foregroundStyle(tertiaryInk)
                        }

                        Spacer(minLength: 0)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: thumbHeight, alignment: .leading)
            }
            .padding(11)
            .background(cardSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(cardStroke, lineWidth: 0.55)
            }
            .shadow(
                color: EditorialPalette.ambientShadow(for: glassTheme),
                radius: glassTheme == .daylight ? 8 : 10,
                x: 0,
                y: 3
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(KinoPressButtonStyle(scale: 0.98, triggerHaptic: false))
    }

    // MARK: - Framed Empty Editorial Card

    private func emptyEditorialHeroCard(hPad: CGFloat) -> some View {
        let cornerRadius: CGFloat = 20
        let cardHeight: CGFloat = isRegularLayout ? 290 : 256

        return ZStack(alignment: .bottomLeading) {
            EditorialGrainPlaceholder(
                theme: glassTheme,
                icon: "film.stack",
                cornerRadius: cornerRadius,
                showBorder: false
            )
            .opacity(glassTheme == .daylight ? 0.68 : 0.9)

            VStack(alignment: .leading, spacing: 11) {
                Text("PRIVATE CINEMA")
                    .font(EditorialTypography.monoMeta(size: 10.5, weight: .semibold))
                    .tracking(1.6)
                    .foregroundStyle(accentColor)

                Text("静候开映")
                    .font(EditorialTypography.serifTitle(size: isRegularLayout ? 32 : 27, weight: .bold))
                    .foregroundStyle(primaryInk)

                Text("点播、Bilibili 与网盘的观影进度，将自动汇聚于此")
                    .font(.system(size: 13))
                    .foregroundStyle(secondaryInk)
                    .lineSpacing(3)

                HStack(spacing: 10) {
                    Button {
                        KinoHaptics.shared.tap()
                        navPath.append(.cinema)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "film.stack")
                                .font(.system(size: 12, weight: .semibold))
                            Text("浏览片源")
                                .font(.system(size: 13.5, weight: .semibold))
                        }
                        .foregroundStyle(Color(hex: 0xFAF8F4))
                        .padding(.horizontal, 18)
                        .padding(.vertical, 9.5)
                        .background(accentColor, in: Capsule(style: .continuous))
                    }
                    .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))

                    Button {
                        KinoHaptics.shared.tap()
                        navPath.append(.bilibili)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "play.tv")
                                .font(.system(size: 12, weight: .medium))
                            Text("Bilibili")
                                .font(.system(size: 13.5, weight: .medium))
                        }
                        .foregroundStyle(primaryInk)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9.5)
                        .background(EditorialPalette.elevatedSurface(for: glassTheme), in: Capsule(style: .continuous))
                        .overlay {
                            Capsule(style: .continuous).strokeBorder(cardStroke, lineWidth: 0.6)
                        }
                    }
                    .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))
                }
                .padding(.top, 2)
            }
            .padding(22)
        }
        .frame(maxWidth: .infinity, alignment: .bottomLeading)
        .frame(height: cardHeight)
        .background(cardSurface, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(cardStroke, lineWidth: 0.6)
        }
        .shadow(color: EditorialPalette.ambientShadow(for: glassTheme), radius: 10, x: 0, y: 4)
        .padding(.horizontal, hPad)
    }

    // MARK: - Editorial Quick Access Strip

    private func quickAccessStrip(hPad: CGFloat) -> some View {
        HStack(spacing: isRegularLayout ? 12 : 8) {
            quickAccessChip(icon: "film.stack", title: "片源") { navPath.append(.cinema) }
            quickAccessChip(icon: "play.tv", title: "B 站") { navPath.append(.bilibili) }
            quickAccessChip(icon: "externaldrive", title: "网盘") { navPath.append(.cloudFiles) }
            quickAccessChip(icon: "arrow.down.circle", title: "离线缓存") { navPath.append(.offlineDownloads) }
        }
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
            .frame(maxWidth: .infinity, minHeight: isRegularLayout ? 54 : 68)
            .background(cardSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(cardStroke, lineWidth: 0.6)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))
    }

    // MARK: - Continue Watching Shelf (With Metadata Hygiene & Separated Pill Tags)

    private func continueWatchingShelf(history: [WatchHistoryItem], hPad: CGFloat) -> some View {
        let cardWidth: CGFloat = horizontalSizeClass == .regular ? 264 : 228
        let cardHeight: CGFloat = cardWidth * 9 / 16

        return VStack(alignment: .leading, spacing: 12) {
            shelfHeader(title: "继续观看", trailingText: "足迹") {
                container.selectTab(.library)
            }
            .padding(.horizontal, hPad)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 13) {
                    ForEach(history.prefix(16)) { hist in
                        let isFav = container.store.isFavorited(showId: hist.id)
                        let cleaned = EditorialMetadataHygiene.cleanCloudTitle(hist.vodName, episodeHint: hist.episodeName)
                        let sourceTags = EditorialMetadataHygiene.splitSourceTags(hist.siteName, limit: 2)
                        let remarkTags = EditorialMetadataHygiene.splitSourceTags(hist.vodRemarks ?? "", limit: 2)
                        let combinedTags: [String] = {
                            var out: [String] = []
                            for t in (sourceTags + remarkTags) where !out.contains(t) && t.count <= 8 {
                                out.append(t)
                                if out.count >= 3 { break }
                            }
                            return out
                        }()

                        Button {
                            KinoHaptics.shared.tap()
                            navPath.append(.vodDetail(VodDetailRoute(item: hist.asVodItem, autoplay: true)))
                        } label: {
                            VStack(alignment: .leading, spacing: 7) {
                                ZStack(alignment: .bottomLeading) {
                                    if !hist.vodPic.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                        KinoPosterImage(
                                            urlString: hist.vodPic,
                                            cornerRadius: 13,
                                            maxPixelSize: 480,
                                            showBorder: false
                                        )
                                        .frame(width: cardWidth, height: cardHeight)
                                    } else {
                                        EditorialGrainPlaceholder(
                                            theme: glassTheme,
                                            icon: "film",
                                            caption: cleaned.episodeBadge,
                                            cornerRadius: 13,
                                            showBorder: false
                                        )
                                        .frame(width: cardWidth, height: cardHeight)
                                    }

                                    LinearGradient(
                                        colors: [Color.clear, Color(hex: 0x0F0E0D).opacity(0.76)],
                                        startPoint: UnitPoint(x: 0.5, y: 0.44),
                                        endPoint: .bottom
                                    )
                                    .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                                    .allowsHitTesting(false)

                                    VStack(alignment: .leading, spacing: 5) {
                                        HStack(spacing: 5) {
                                            if isFav {
                                                Image(systemName: "heart.fill")
                                                    .font(.system(size: 9, weight: .bold))
                                                    .foregroundStyle(Color(hex: EditorialPalette.darkAccentHex))
                                            }
                                            Text(cleaned.episodeBadge ?? KinoEpisodeTitle.clean(hist.episodeName))
                                                .font(EditorialTypography.monoMeta(size: 10.5, weight: .semibold))
                                                .foregroundStyle(Color(hex: 0xFAF8F4))
                                                .lineLimit(1)
                                            Spacer(minLength: 4)
                                            Text("\(Int((hist.progressFraction * 100).rounded()))%")
                                                .font(EditorialTypography.monoMeta(size: 10, weight: .semibold))
                                                .foregroundStyle(Color.white.opacity(0.84))
                                        }
                                        ZStack(alignment: .leading) {
                                            Capsule(style: .continuous)
                                                .fill(Color.white.opacity(0.26))
                                            Capsule(style: .continuous)
                                                .fill(Color(hex: EditorialPalette.darkAccentHex))
                                                .scaleEffect(x: max(0.03, hist.progressFraction), y: 1, anchor: .leading)
                                        }
                                        .frame(height: 2.5)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.bottom, 9)
                                }
                                .frame(width: cardWidth, height: cardHeight)
                                .overlay {
                                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                                        .strokeBorder(EditorialPalette.innerStroke(for: glassTheme), lineWidth: 0.5)
                                        .allowsHitTesting(false)
                                }

                                Text(cleaned.title)
                                    .font(.system(size: 13.5, weight: .medium))
                                    .foregroundStyle(primaryInk)
                                    .lineLimit(1)

                                // Separated micro-outlined source/quality pill tags (e.g. `虎斑`, `4K`, `HDR`).
                                if !combinedTags.isEmpty {
                                    HStack(spacing: 4.5) {
                                        ForEach(combinedTags, id: \.self) { tag in
                                            Text(tag)
                                                .font(EditorialTypography.monoMeta(size: 9.5, weight: .medium))
                                                .foregroundStyle(secondaryInk)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .overlay {
                                                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                                                        .strokeBorder(cardStroke, lineWidth: 0.6)
                                                }
                                        }
                                    }
                                }
                            }
                            .frame(width: cardWidth, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(KinoPressButtonStyle(scale: 0.97, triggerHaptic: false))
                        .contextMenu {
                            Button {
                                _ = container.store.toggleFavorite(from: hist.asVodItem)
                            } label: {
                                Label(isFav ? "取消收藏" : "收藏", systemImage: isFav ? "heart.slash" : "heart")
                            }
                            Button(role: .destructive) {
                                container.store.removeHistory(id: hist.id)
                            } label: {
                                Label("从继续观看移除", systemImage: "trash")
                            }
                        }
                    }
                }
                .padding(.horizontal, hPad)
            }
        }
    }

    // MARK: - Favorites Shelf (VOD + Live Unified)

    private func favoritesShelf(hPad: CGFloat) -> some View {
        let shelfSpacing: CGFloat = 11
        let visibleAfterLeftPad = max(280, viewportWidth - hPad)
        let cardWidth: CGFloat = isRegularLayout
            ? max(142, min(172, (visibleAfterLeftPad - hPad - shelfSpacing * 3.35) / 4.35))
            : max(128, (visibleAfterLeftPad - shelfSpacing * 2.35) / 2.35)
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
                        .onTapGesture {
                            KinoHaptics.shared.tap()
                            navPath.append(.vodDetail(VodDetailRoute(item: fav.asVodItem)))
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
        let shelfSpacing: CGFloat = 11
        let visibleAfterLeftPad = max(280, viewportWidth - hPad)
        let cardWidth: CGFloat = isRegularLayout
            ? max(142, min(172, (visibleAfterLeftPad - hPad - shelfSpacing * 3.35) / 4.35))
            : max(124, (visibleAfterLeftPad - shelfSpacing * 2.55) / 2.55)
        let cardHeight: CGFloat = cardWidth * 1.48

        return VStack(alignment: .leading, spacing: 12) {
            shelfHeader(title: "我的想看", trailingText: "\(container.store.discoverWatchlist.count) 部") {
                container.selectTab(.discover)
            }
            .padding(.horizontal, hPad)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: shelfSpacing) {
                    ForEach(container.store.discoverWatchlist.prefix(20)) { item in
                        VStack(alignment: .leading, spacing: 6) {
                            KinoPosterImage(
                                urlString: item.posterURL ?? "",
                                cornerRadius: 12,
                                placeholderIcon: item.mediaType == .anime ? "sparkles.tv" : "film",
                                maxPixelSize: 400,
                                showBorder: false,
                                fallbackTitle: item.title
                            )
                            .frame(width: cardWidth, height: cardHeight)
                            .overlay {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(EditorialPalette.innerStroke(for: glassTheme), lineWidth: 0.5)
                            }

                            Text(item.title)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(primaryInk)
                                .lineLimit(1)

                            HStack(spacing: 5) {
                                if let r = item.rating, r > 0 {
                                    Text(String(format: "%.1f", r))
                                        .font(EditorialTypography.monoMeta(size: 10.5, weight: .bold))
                                        .foregroundStyle(EditorialPalette.accent(for: glassTheme, palette: accentPalette))
                                }
                                Text(item.year.map(String.init) ?? item.mediaType.displayName)
                                    .font(EditorialTypography.monoMeta(size: 10.5))
                                    .foregroundStyle(secondaryInk)
                                    .lineLimit(1)
                            }
                        }
                        .frame(width: cardWidth, alignment: .leading)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            KinoHaptics.shared.tap()
                            navPath.append(.discoverDetail(item.toDiscoverItem()))
                        }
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
            shelfHeader(title: "常看片源", trailingText: "全部") {
                navPath.append(.cinema)
            }
            .padding(.horizontal, hPad)

            if !sites.isEmpty {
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
                                .background(cardSurface, in: Capsule(style: .continuous))
                                .overlay {
                                    Capsule(style: .continuous).strokeBorder(cardStroke, lineWidth: 0.6)
                                }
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
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
