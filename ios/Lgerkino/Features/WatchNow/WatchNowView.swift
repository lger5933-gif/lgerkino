import SwiftUI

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

    public var progressFraction: Double {
        guard duration > 0 else { return 0 }
        return min(max(position / duration, 0), 1)
    }

    public var progressPercentText: String {
        "\(Int((progressFraction * 100).rounded()))%"
    }

    public var resumeTimeText: String {
        guard position > 0 else { return "从头开始" }
        let total = Int(position.rounded())
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "从 %d:%02d:%02d 继续播放", h, m, s)
        }
        return String(format: "从 %02d:%02d 继续播放", m, s)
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
            if item.duration > 0 && item.progressFraction >= 0.96 {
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
            entries.append(
                WatchNowEntry(
                    id: "bili:\(card.bvid)",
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

// MARK: - Watch Now Home View (Screenshot 3 Yingxia Reconstruction)

struct WatchNowView: View {
    @Environment(\.kinoGlassTheme) private var glassTheme
    @EnvironmentObject private var container: AppContainer
    @EnvironmentObject private var bili: BilibiliClient
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.kinoAccentPalette) private var accentPalette

    var popToRootTrigger: Int = 0

    private enum Route: Hashable {
        case vodDetail(VodDetailRoute)
        case biliDetail(BiliDetailTarget)
        case cinema
        case bilibili
        case offlineDownloads
        case cloudFiles
    }

    @State private var navPath: [Route] = []
    @State private var viewportWidth: CGFloat = 393
    @State private var scrollOffset: CGFloat = 0
    @State private var selectedHeroIndex: Int = 0
    @State private var heroPaint: KinoCoverPaint?
    @State private var heroRestOffset: CGFloat?
    @State private var heroRestDeadline = Date().addingTimeInterval(1.2)
    @State private var biliRecentHistory: [BiliVideoCard] = []
    @State private var showingConfigCenter: Bool = false

    private var upNextEntries: [WatchNowEntry] {
        WatchNowAggregator.mergeUpNext(
            vodHistory: container.store.history,
            biliHistory: biliRecentHistory,
            limit: 5
        )
    }

    private var activeHeroEntry: WatchNowEntry? {
        guard !upNextEntries.isEmpty else { return nil }
        let safeIdx = min(max(0, selectedHeroIndex), upNextEntries.count - 1)
        return upNextEntries[safeIdx]
    }

    private var canvasColor: Color {
        KinoPaintStyle.canvas(heroPaint, glassTheme)
    }

    private var primaryInk: Color {
        KinoPaintStyle.primaryInk(heroPaint, glassTheme)
    }

    private var secondaryInk: Color {
        KinoPaintStyle.secondaryInk(heroPaint, glassTheme)
    }

    private var heroHeight: CGFloat {
        horizontalSizeClass == .regular ? 540 : 500
    }

    var body: some View {
        NavigationStack(path: $navPath) {
            ZStack {
                canvasColor
                    .ignoresSafeArea()
                    .animation(.easeInOut(duration: 0.38), value: heroPaint?.red)

                if !upNextEntries.isEmpty {
                    KinoHeroBackdropStage(
                        urls: upNextEntries.map { KinoHeroArtwork.highResPoster($0.posterURL) },
                        index: safeHeroIndex,
                        height: heroStageHeight,
                        scrollDelta: heroScrollDelta,
                        mistStart: 0.46,
                        onPaintResolved: { paint in
                            heroPaint = paint
                            KinoAmbientLight.shared.update(from: paint)
                        }
                    )
                }

                ScrollView(showsIndicators: false) {
                    VStack(spacing: 0) {
                        heroSection
                            .background(
                                GeometryReader { geo in
                                    Color.clear.preference(
                                        key: WatchNowScrollOffsetKey.self,
                                        value: geo.frame(in: .named("watchNowScroll")).minY
                                    )
                                }
                            )

                        LazyVStack(alignment: .leading, spacing: 26) {
                            if !container.store.history.isEmpty {
                                continueWatchingShelf
                            }

                            if !container.store.favorites.isEmpty || !container.store.liveFavorites.isEmpty {
                                favoritesShelf
                            }

                            pinnedSourcesAndShortcutsShelf
                        }
                        .padding(.top, 10)
                        .kinoDockClearance(sidebar: 44, extra: 18)
                    }
                }
                .coordinateSpace(name: "watchNowScroll")
                .onPreferenceChange(WatchNowScrollOffsetKey.self) { value in
                    if heroRestOffset == nil || Date() < heroRestDeadline {
                        heroRestOffset = value
                    }
                    let floor = (heroRestOffset ?? 0) - heroStageHeight - 120
                    let clamped = max(value, floor)
                    if abs(clamped - scrollOffset) > 0.5 {
                        scrollOffset = clamped
                    }
                }
                .refreshable {
                    await Task { @MainActor in
                        await refreshWatchNow()
                    }.value
                }
                .ignoresSafeArea(edges: .top)
                .kinoSoftScrollEdge()
            }
            .readViewportWidth($viewportWidth)
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .vodDetail(let payload):
                    VodDetailView(item: payload.item, initialAlternatives: payload.initialAlternatives)
                case .biliDetail(let target):
                    BilibiliDetailView(target: target)
                case .cinema:
                    CinemaView(isEmbedded: true) { payload in
                        navPath.append(.vodDetail(payload))
                    }
                case .bilibili:
                    BilibiliView(isEmbedded: true) { target in
                        navPath.append(.biliDetail(target))
                    }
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
            .task(id: bili.isAuthenticated) {
                if bili.isAuthenticated {
                    if let res = try? await bili.fetchCloudHistory() {
                        biliRecentHistory = Array(res.items.prefix(5))
                    }
                } else {
                    biliRecentHistory = []
                }
            }
        }
    }

    /// Pull-to-refresh: re-sync Bilibili cloud history (local history / favorites are already live).
    private func refreshWatchNow() async {
        guard bili.isAuthenticated else {
            biliRecentHistory = []
            return
        }
        if let res = try? await bili.fetchCloudHistory() {
            biliRecentHistory = Array(res.items.prefix(5))
        }
    }

    // MARK: - Full-Bleed Up Next Hero Carousel

    private var heroStageHeight: CGFloat {
        if horizontalSizeClass == .regular { return 560 }
        return min(max(viewportWidth * 1.42, 500), 640)
    }

    private var safeHeroIndex: Int {
        guard !upNextEntries.isEmpty else { return 0 }
        return min(max(0, selectedHeroIndex), upNextEntries.count - 1)
    }

    private var heroScrollDelta: CGFloat {
        scrollOffset - (heroRestOffset ?? scrollOffset)
    }

    private var heroSection: some View {
        let hPad = KinoLayoutMetrics.horizontalPadding(forWidth: viewportWidth, isRegular: horizontalSizeClass == .regular)
        let contentStartsBelowSafeArea = (heroRestOffset ?? 0) > 1
        return VStack(spacing: 0) {
            topBarOverlay
                .padding(.top, contentStartsBelowSafeArea ? 6 : (horizontalSizeClass == .regular ? 20 : 54))
                .padding(.horizontal, hPad)

            Spacer(minLength: 20)

            if upNextEntries.isEmpty {
                emptyHeroContent
            } else {
                TabView(selection: $selectedHeroIndex) {
                    ForEach(Array(upNextEntries.enumerated()), id: \.element.id) { index, entry in
                        heroEntryContent(entry)
                            .tag(index)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .frame(height: 262)

                if upNextEntries.count > 1 {
                    heroPageDots
                        .padding(.top, 4)
                }
            }
        }
        .padding(.bottom, 20)
        .frame(height: max(340, heroStageHeight - (heroRestOffset ?? 0)))
    }

    private var topBarOverlay: some View {
        HStack {
            Text("现在观看")
                .font(.system(size: 17, weight: .semibold, design: .rounded))
                .foregroundStyle(KinoTheme.Palette.textPrimary)
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .kinoLiquidGlass(interactive: false, in: Capsule(style: .continuous))

            Spacer()

            Menu {
                if let active = activeHeroEntry, let vodHist = active.vodHistoryItem {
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
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                    .frame(width: 40, height: 40)
                    .kinoLiquidGlass(interactive: true, in: Circle())
            }
        }
    }

    private func heroEntryContent(_ entry: WatchNowEntry) -> some View {
        VStack(spacing: 9) {
            Text(entry.kind == .bilibili ? "继续观看 · 哔哩哔哩" : "继续观看 · \(entry.sourceName)")
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .tracking(0.6)
                .foregroundStyle(secondaryInk)
                .lineLimit(1)
                .padding(.horizontal, 32)

            Text(entry.title)
                .font(KinoTheme.Typography.heroDisplay)
                .foregroundStyle(primaryInk)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, 24)

            let episode = KinoEpisodeTitle.clean(entry.episodeLabel)
            if !episode.isEmpty {
                Text(episode)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(secondaryInk)
                    .lineLimit(1)
                    .padding(.horizontal, 32)
            }

            KinoCapsulePlayButton(
                title: "继续播放",
                systemImage: "play.fill",
                accentColor: accentPalette.primary
            ) {
                openWatchNowEntry(entry)
            }
            .padding(.top, 4)

            if entry.duration > 0 {
                HStack(spacing: 8) {
                    GeometryReader { barGeo in
                        ZStack(alignment: .leading) {
                            Capsule(style: .continuous)
                                .fill(primaryInk.opacity(0.20))
                            Capsule(style: .continuous)
                                .fill(primaryInk.opacity(0.88))
                                .frame(width: max(4, barGeo.size.width * entry.progressFraction))
                        }
                    }
                    .frame(width: 120, height: 3.5)

                    Text(entry.resumeTimeText)
                        .font(.system(size: 11.5, weight: .medium, design: .rounded).monospacedDigit())
                        .foregroundStyle(secondaryInk)
                        .lineLimit(1)
                }
                .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var emptyHeroContent: some View {
        VStack(spacing: 14) {
            Image(systemName: "play.tv.fill")
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(accentPalette.bright)

            Text("开启你的私人影院")
                .font(.system(size: 28, weight: .bold))
                .foregroundStyle(KinoTheme.Palette.textPrimary)

            Text("观看 VOD 剧集、Bilibili 4K 或网盘原盘后，进度会自动汇入待播清单")
                .font(KinoTheme.Typography.body)
                .foregroundStyle(KinoTheme.Palette.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 36)

            HStack(spacing: 12) {
                KinoCapsulePlayButton(
                    title: "浏览片源",
                    systemImage: "film.stack",
                    accentColor: accentPalette.primary
                ) {
                    navPath.append(.cinema)
                }

                Button {
                    KinoHaptics.shared.tap()
                    navPath.append(.bilibili)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "play.tv")
                        Text("Bilibili")
                    }
                    .font(.system(size: 14.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 13)
                    .kinoLiquidGlass(interactive: true, in: Capsule(style: .continuous))
                }
                .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))
            }
            .padding(.top, 6)
        }
        .padding(.bottom, 20)
    }

    private var heroPageDots: some View {
        HStack(spacing: 6) {
            ForEach(0..<upNextEntries.count, id: \.self) { idx in
                Capsule(style: .continuous)
                    .fill(idx == safeHeroIndex ? primaryInk : primaryInk.opacity(0.30))
                    .frame(width: idx == safeHeroIndex ? 16 : 6, height: 6)
                    .animation(KinoTheme.Motion.snappy, value: selectedHeroIndex)
            }
        }
    }

    // MARK: - Continue Watching Shelf (TV-app style 16:9 cards with inline progress)

    private var continueWatchingShelf: some View {
        let hPad = KinoLayoutMetrics.horizontalPadding(forWidth: viewportWidth, isRegular: horizontalSizeClass == .regular)
        let cardWidth: CGFloat = horizontalSizeClass == .regular ? 280 : 236
        let cardHeight: CGFloat = cardWidth * 9 / 16

        return VStack(alignment: .leading, spacing: 12) {
            shelfHeader(title: "继续观看") {
                container.selectTab(.library)
            }
            .padding(.horizontal, hPad)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(container.store.history.prefix(16)) { hist in
                        let isFav = container.store.isFavorited(showId: hist.id)
                        Button {
                            KinoHaptics.shared.tap()
                            navPath.append(.vodDetail(VodDetailRoute(item: hist.asVodItem)))
                        } label: {
                            VStack(alignment: .leading, spacing: 7) {
                                ZStack(alignment: .bottomLeading) {
                                    KinoPosterImage(
                                        urlString: hist.vodPic,
                                        cornerRadius: 16,
                                        maxPixelSize: 480,
                                        showBorder: true
                                    )
                                    .frame(width: cardWidth, height: cardHeight)

                                    LinearGradient(
                                        colors: [Color.clear, Color.black.opacity(0.66)],
                                        startPoint: UnitPoint(x: 0.5, y: 0.45),
                                        endPoint: .bottom
                                    )
                                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                    .allowsHitTesting(false)

                                    VStack(alignment: .leading, spacing: 6) {
                                        HStack(spacing: 5) {
                                            if isFav {
                                                Image(systemName: "heart.fill")
                                                    .font(.system(size: 9.5, weight: .bold))
                                                    .foregroundStyle(accentPalette.bright)
                                            }
                                            Text(KinoEpisodeTitle.clean(hist.episodeName))
                                                .font(.system(size: 11.5, weight: .semibold))
                                                .foregroundStyle(Color.white.opacity(0.94))
                                                .lineLimit(1)
                                            Spacer(minLength: 4)
                                            Text("\(Int((hist.progressFraction * 100).rounded()))%")
                                                .font(KinoTheme.Typography.progressMetric)
                                                .foregroundStyle(Color.white.opacity(0.84))
                                        }
                                        GeometryReader { bar in
                                            ZStack(alignment: .leading) {
                                                Capsule(style: .continuous)
                                                    .fill(Color.white.opacity(0.28))
                                                Capsule(style: .continuous)
                                                    .fill(Color.white)
                                                    .frame(width: max(4, bar.size.width * hist.progressFraction))
                                            }
                                        }
                                        .frame(height: 3.5)
                                    }
                                    .padding(.horizontal, 11)
                                    .padding(.bottom, 10)
                                }
                                .frame(width: cardWidth, height: cardHeight)

                                Text(hist.vodName)
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(primaryInk)
                                    .lineLimit(1)

                                Text(hist.siteName)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(secondaryInk)
                                    .lineLimit(1)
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

    private var favoritesShelf: some View {
        let hPad = KinoLayoutMetrics.horizontalPadding(forWidth: viewportWidth, isRegular: horizontalSizeClass == .regular)
        let cardWidth: CGFloat = horizontalSizeClass == .regular ? 142 : 122
        let cardHeight: CGFloat = cardWidth * 1.44

        return VStack(alignment: .leading, spacing: 12) {
            shelfHeader(title: "我的收藏") {
                container.selectTab(.library)
            }
            .padding(.horizontal, hPad)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(container.store.favorites.prefix(16)) { fav in
                        VStack(alignment: .leading, spacing: 6) {
                            KinoPosterImage(
                                urlString: fav.vodPic,
                                cornerRadius: 12,
                                maxPixelSize: 360,
                                showBorder: true
                            )
                            .frame(width: cardWidth, height: cardHeight)

                            Text(fav.vodName)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(primaryInk)
                                .lineLimit(1)

                            Text(fav.siteName)
                                .font(.system(size: 11))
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
                            ZStack {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(Color.black.opacity(0.28))
                                KinoPosterImage(
                                    urlString: liveFav.logo ?? "",
                                    cornerRadius: 12,
                                    placeholderIcon: "dot.radiowaves.left.and.right",
                                    maxPixelSize: 320,
                                    showBorder: true
                                )
                            }
                            .frame(width: cardWidth, height: cardHeight)

                            Text(liveFav.channelName)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(primaryInk)
                                .lineLimit(1)

                            Text("直播 · \(liveFav.sourceName)")
                                .font(.system(size: 11))
                                .foregroundStyle(secondaryInk)
                                .lineLimit(1)
                        }
                        .frame(width: cardWidth, alignment: .leading)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            KinoHaptics.shared.tap()
                            container.selectTab(.live)
                        }
                    }
                }
                .padding(.horizontal, hPad)
            }
        }
    }

    // MARK: - Pinned Sources & Quick Entry Shelf

    private var pinnedSourcesAndShortcutsShelf: some View {
        let hPad = KinoLayoutMetrics.horizontalPadding(forWidth: viewportWidth, isRegular: horizontalSizeClass == .regular)
        let sites = container.store.mergedSites(includeHidden: false).filter { !$0.isUtilityStub }

        return VStack(alignment: .leading, spacing: 12) {
            shelfHeader(title: "常看片源") {
                navPath.append(.cinema)
            }
            .padding(.horizontal, hPad)

            if !sites.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(sites.prefix(12)) { site in
                            Button {
                                KinoHaptics.shared.selection()
                                container.isCinemaAggregatedMode = false
                                container.selectSite(site)
                                navPath.append(.cinema)
                            } label: {
                                HStack(spacing: 6) {
                                    Circle()
                                        .fill(accentPalette.primary)
                                        .frame(width: 6, height: 6)
                                    Text(site.name)
                                        .font(.system(size: 12.5, weight: .medium))
                                        .foregroundStyle(primaryInk)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .kinoGlassCard(cornerRadius: 16, tintOpacity: 0.62)
                            }
                            .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))
                        }
                    }
                    .padding(.horizontal, hPad)
                }
            }
        }
    }

    private func shortcutEntryCard(
        icon: String,
        title: String,
        subtitle: String,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            KinoHaptics.shared.tap()
            action()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 40, height: 40)
                    .background(tint.opacity(0.18), in: RoundedRectangle(cornerRadius: 11, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(primaryInk)
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(secondaryInk)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .kinoLiquidGlass(interactive: true, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(KinoPressButtonStyle(scale: 0.97, triggerHaptic: false))
    }

    private func shelfHeader(title: String, action: @escaping () -> Void) -> some View {
        Button {
            KinoHaptics.shared.tap()
            action()
        } label: {
            HStack(spacing: 4) {
                Text(title)
                    .font(.system(size: 21, weight: .bold))
                    .foregroundStyle(primaryInk)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(secondaryInk)
                Spacer()
            }
        }
        .buttonStyle(.plain)
    }

    private func openWatchNowEntry(_ entry: WatchNowEntry) {
        switch entry.kind {
        case .vod, .cloudDrive:
            if let item = entry.vodHistoryItem?.asVodItem {
                navPath.append(.vodDetail(VodDetailRoute(item: item)))
            }
        case .bilibili:
            if let card = entry.biliCard {
                navPath.append(.biliDetail(.video(bvid: card.bvid, initialCard: card)))
            }
        case .live:
            container.selectTab(.live)
        }
    }
}

// MARK: - Helpers

private struct CircularProgressGlyph: View {
    let progress: Double
    let tint: Color

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.white.opacity(0.24), lineWidth: 2)
            Circle()
                .trim(from: 0, to: min(max(progress, 0.04), 1))
                .stroke(tint, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: 11, height: 11)
    }
}

private struct WatchNowScrollOffsetKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}
