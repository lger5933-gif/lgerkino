import SwiftUI

/// Editorial Quiet Luxury Discover Gallery (Paper & Obsidian):
/// - Clean warm-paper `#F5F1E8` (light) / obsidian `#0F0E0D` (dark) safe-area header with serif title `发现`,
///   compact circular search/filter buttons, and inline channel switcher (`全部 / 电影 / 番剧 / 直播`).
/// - Inset Editorial Hero Card (16pt horizontal margins, 20pt continuous corner radius) with soft bottom scrim
///   and monochrome frosted mono rating micro-badge (e.g. `TMDB 6.6` — zero fluorescent green).
/// - 2.35-column horizontal gallery shelves for anti-truncation Chinese titles; `即将播出` moves below the title
///   as a micro-dot caption (`● 即将播出 · 6.8`) so poster logos are never occluded.
/// - Film-counter / reel-arc pull-to-refresh feedback with rigid lock haptic on threshold crossing.
struct DiscoverView: View {
    @Environment(\.kinoGlassTheme) private var rawGlassTheme
    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var container: AppContainer
    @EnvironmentObject private var discover: DiscoverCatalogService
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.kinoAccentPalette) private var accentPalette
    @Environment(\.kinoIsTabActive) private var isTabActive

    var popToRootTrigger: Int = 0

    private var glassTheme: KinoGlassTheme { rawGlassTheme.resolved(for: colorScheme) }

    private enum Route: Hashable {
        case detail(DiscoverItem)
        case calendar(DiscoverCalendarView.CalendarMode)
        case seeAll(DiscoverShelfKind)
    }

    private enum ChannelItem: String, CaseIterable, Identifiable {
        case all
        case movie
        case anime
        case live

        var id: String { rawValue }

        var title: String {
            switch self {
            case .all: return "精选"
            case .movie: return "电影"
            case .anime: return "番剧"
            case .live: return "直播"
            }
        }
    }

    @State private var navPath: [Route] = []
    @State private var viewportWidth: CGFloat = 393
    @State private var selectedHeroIndex: Int = 0
    @Namespace private var channelPillNS

    @State private var activeMediaFilter: DiscoverMediaType? = nil
    @State private var showingFilterSheet: Bool = false
    @State private var showingSearchSheet: Bool = false
    @State private var showingLayoutEditor: Bool = false
    @State private var showingTokenConfig: Bool = false

    private var isRegularLayout: Bool {
        horizontalSizeClass == .regular && viewportWidth >= 680
    }

    private var heroCardHeight: CGFloat {
        if isRegularLayout {
            return 440
        }
        let w = max(260, viewportWidth * 0.855)
        return min(480, max(360, w * 1.25))
    }

    private var selectedChannel: ChannelItem {
        switch activeMediaFilter {
        case .movie: return .movie
        case .anime: return .anime
        default: return .all
        }
    }

    private var heroCandidates: [DiscoverItem] {
        let base = discover.heroItems
        if let filter = activeMediaFilter {
            let filtered = base.filter { $0.mediaType == filter }
            return filtered.isEmpty ? base : filtered
        }
        return base
    }

    private var primaryInk: Color { EditorialPalette.primaryInk(for: glassTheme) }
    private var secondaryInk: Color { EditorialPalette.secondaryInk(for: glassTheme) }
    private var tertiaryInk: Color { EditorialPalette.tertiaryInk(for: glassTheme) }
    private var accentColor: Color { EditorialPalette.accent(for: glassTheme) }
    private var cardSurface: Color { EditorialPalette.cardSurface(for: glassTheme) }
    private var cardStroke: Color { EditorialPalette.hairline(for: glassTheme) }

    private var visibleShelves: [DiscoverShelfKind] {
        let hasTMDB = !container.tmdbToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return container.discoverLayout.visibleShelves.filter { shelf in
            if let filter = activeMediaFilter, !shelf.matches(filter: filter) {
                return false
            }
            if shelf.requiresTMDB && !hasTMDB {
                return !(discover.shelfItems[shelf] ?? []).isEmpty
            }
            return true
        }
    }

    var body: some View {
        NavigationStack(path: $navPath) {
            let hPad = KinoLayoutMetrics.horizontalPadding(
                forWidth: viewportWidth,
                isRegular: horizontalSizeClass == .regular
            )
            let activeShelves = visibleShelves.compactMap { shelf -> (DiscoverShelfKind, [DiscoverItem])? in
                let items = itemsForShelf(shelf)
                return items.isEmpty ? nil : (shelf, items)
            }

            ZStack(alignment: .top) {
                // Dual-realm editorial canvas — fills edge-to-edge cleanly behind status bar with ZERO harsh cut.
                EditorialPalette.canvas(for: glassTheme)
                    .ignoresSafeArea()

                if glassTheme != .daylight {
                    // Subtle warm obsidian ambient glow near upper edge of darkroom gallery.
                    RadialGradient(
                        colors: [
                            EditorialPalette.darkElevatedHexColor.opacity(0.65),
                            Color.clear
                        ],
                        center: UnitPoint(x: 0.5, y: 0.0),
                        startRadius: 20,
                        endRadius: 360
                    )
                    .frame(height: 300)
                    .ignoresSafeArea(edges: .top)
                    .allowsHitTesting(false)
                }

                VStack(spacing: 0) {
                    // Safe-area-respecting editorial header with solid warm-charcoal channel micro-pills.
                    editorialHeader(hPad: hPad)

                    ScrollView(showsIndicators: false) {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            // Full 16pt top breathing room guarantees Hero rounded corners are NEVER clipped flat.
                            insetHeroSection(hPad: hPad)
                                .padding(.top, 16)
                                .padding(.bottom, 28)

                            if discover.isLoading && discover.shelfItems.isEmpty {
                                loadingPlaceholderSection
                                    .padding(.bottom, 20)
                            } else if let err = discover.lastError, discover.shelfItems.isEmpty {
                                errorPlaceholderSection(err)
                                    .padding(.bottom, 20)
                            }

                            ForEach(Array(activeShelves.enumerated()), id: \.element.0.id) { shelfIdx, entry in
                                shelfRow(shelf: entry.0, items: entry.1, hPad: hPad)
                                    .padding(.bottom, 30)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .onAppear {
                                        prefetchUpcomingShelves(after: shelfIdx, in: activeShelves)
                                    }
                            }

                            footerControlsSection
                                .padding(.horizontal, hPad)
                                .kinoDockClearance(sidebar: 36, extra: 8)
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .refreshable {
                        // Run in an unstructured Task so SwiftUI state changes don't cancel in-flight requests (URLError -999).
                        await Task { @MainActor in
                            await discover.loadAll(
                                tmdbToken: container.tmdbToken,
                                forceRefresh: true,
                                omdbApiKey: container.omdbApiKey,
                                mdblistApiKey: container.mdblistApiKey,
                                baseURL: container.tmdbCustomBaseURL,
                                imageBaseURL: container.tmdbCustomImageBaseURL
                            )
                        }.value
                    }
                }
            }
            .kinoPageEntrance(offsetY: 8)
            .readViewportWidth($viewportWidth)
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .detail(let item):
                    DiscoverDetailView(item: item)
                case .calendar(let mode):
                    DiscoverCalendarView(initialMode: mode)
                case .seeAll(let shelf):
                    DiscoverShelfSeeAllView(
                        shelf: shelf,
                        items: itemsForShelf(shelf),
                        onSelect: { item in navPath.append(.detail(item)) }
                    )
                }
            }
            .sheet(isPresented: $showingSearchSheet) {
                DiscoverCatalogSearchSheet { picked in
                    showingSearchSheet = false
                    navPath.append(.detail(picked))
                }
                .environmentObject(container)
                .environment(\.kinoGlassTheme, container.glassTheme)
                .environment(\.kinoAccentPalette, container.accentPalette)
            }
            .sheet(isPresented: $showingFilterSheet) {
                DiscoverFilterAndTokenSheet(
                    activeFilter: $activeMediaFilter,
                    onOpenLayoutEditor: {
                        showingFilterSheet = false
                        showingLayoutEditor = true
                    },
                    onOpenConfigCenter: {
                        showingFilterSheet = false
                        showingTokenConfig = true
                    }
                )
                .environmentObject(container)
                .environment(\.kinoGlassTheme, container.glassTheme)
                .environment(\.kinoAccentPalette, container.accentPalette)
            }
            .sheet(isPresented: $showingLayoutEditor) {
                DiscoverLayoutEditorSheet()
                    .environmentObject(container)
                    .environment(\.kinoGlassTheme, container.glassTheme)
                    .environment(\.kinoAccentPalette, container.accentPalette)
            }
            .sheet(isPresented: $showingTokenConfig) {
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
            .onChange(of: activeMediaFilter) { _ in
                selectedHeroIndex = 0
            }
            .task(id: "\(container.tmdbToken)|\(container.tmdbCustomBaseURL)|\(container.tmdbCustomImageBaseURL)") {
                await discover.loadAll(
                    tmdbToken: container.tmdbToken,
                    forceRefresh: false,
                    omdbApiKey: container.omdbApiKey,
                    mdblistApiKey: container.mdblistApiKey,
                    baseURL: container.tmdbCustomBaseURL,
                    imageBaseURL: container.tmdbCustomImageBaseURL
                )
            }
            .onChange(of: isTabActive) { active in
                if active && discover.shelfItems.isEmpty && !discover.isLoading {
                    Task { @MainActor in
                        await discover.loadAll(
                            tmdbToken: container.tmdbToken,
                            forceRefresh: true,
                            omdbApiKey: container.omdbApiKey,
                            mdblistApiKey: container.mdblistApiKey,
                            baseURL: container.tmdbCustomBaseURL,
                            imageBaseURL: container.tmdbCustomImageBaseURL
                        )
                    }
                }
            }
        }
    }

    // MARK: - Editorial Header (Status-Bar Safe)

    private func editorialHeader(hPad: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                Text("发现")
                    .font(EditorialTypography.serifTitle(size: isRegularLayout ? 34 : 30, weight: .bold))
                    .foregroundStyle(primaryInk)
                    .tracking(0.4)

                if let filter = activeMediaFilter, filter == .tv {
                    Button {
                        KinoHaptics.shared.selection()
                        withAnimation(KinoTheme.Motion.snappy) {
                            activeMediaFilter = nil
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(filter.displayName)
                            Image(systemName: "xmark")
                                .font(.system(size: 8.5, weight: .bold))
                        }
                        .font(EditorialTypography.monoMeta(size: 11, weight: .semibold))
                        .foregroundStyle(Color(hex: 0xFAF8F4))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(accentColor, in: Capsule(style: .continuous))
                    }
                    .buttonStyle(KinoPressButtonStyle(scale: 0.95, triggerHaptic: false))
                }

                Spacer()

                HStack(spacing: 8) {
                    editorialIconButton(
                        systemName: "magnifyingglass",
                        accessibilityLabel: "搜索片库"
                    ) {
                        showingSearchSheet = true
                    }

                    editorialIconButton(
                        systemName: "line.3.horizontal.decrease",
                        showsActiveDot: activeMediaFilter != nil,
                        accessibilityLabel: "筛选与发现设置"
                    ) {
                        showingFilterSheet = true
                    }
                }
            }

            // Solid warm-charcoal micro-capsule channel switcher (`精选 / 电影 / 番剧 / 直播`)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(ChannelItem.allCases) { channel in
                        let isSelected = channel != .live && selectedChannel == channel
                        let activeFill = glassTheme == .daylight ? Color(hex: 0x1F1C19) : Color(hex: 0xF4F0E8)
                        let activeInk = glassTheme == .daylight ? Color(hex: 0xFAF8F4) : Color(hex: 0x1A1816)

                        Button {
                            KinoHaptics.shared.selection()
                            handleChannelTap(channel)
                        } label: {
                            HStack(spacing: 5) {
                                Text(channel.title)
                                    .font(.system(size: 13.5, weight: isSelected ? .semibold : .medium))
                                    .foregroundStyle(isSelected ? activeInk : secondaryInk)
                                if channel == .live {
                                    Circle()
                                        .fill(accentColor)
                                        .frame(width: 5, height: 5)
                                }
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6.5)
                            .background {
                                if isSelected {
                                    Capsule(style: .continuous)
                                        .fill(activeFill)
                                        .matchedGeometryEffect(id: "discoverChannelPill", in: channelPillNS)
                                } else {
                                    Capsule(style: .continuous)
                                        .fill(cardSurface.opacity(glassTheme == .daylight ? 0.72 : 0.56))
                                        .overlay {
                                            Capsule(style: .continuous)
                                                .strokeBorder(cardStroke, lineWidth: 0.5)
                                        }
                                }
                            }
                            .contentShape(Capsule(style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(.horizontal, hPad)
        .padding(.top, isRegularLayout ? 12 : 6)
        .padding(.bottom, 10)
        .background(EditorialPalette.canvas(for: glassTheme))
    }

    private func editorialIconButton(
        systemName: String,
        showsActiveDot: Bool = false,
        accessibilityLabel: String,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            KinoHaptics.shared.tap()
            action()
        } label: {
            ZStack(alignment: .topTrailing) {
                Image(systemName: systemName)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(primaryInk)
                    .frame(width: 36, height: 36)
                    .background(cardSurface, in: Circle())
                    .overlay {
                        Circle()
                            .strokeBorder(EditorialPalette.hairline(for: glassTheme), lineWidth: 0.5)
                    }

                if showsActiveDot {
                    Circle()
                        .fill(accentColor)
                        .frame(width: 6.5, height: 6.5)
                        .overlay {
                            Circle().stroke(EditorialPalette.canvas(for: glassTheme), lineWidth: 1.2)
                        }
                        .offset(x: -1, y: 1)
                }
            }
        }
        .buttonStyle(KinoPressButtonStyle(scale: 0.94, triggerHaptic: false))
        .accessibilityLabel(accessibilityLabel)
    }

    private func handleChannelTap(_ channel: ChannelItem) {
        switch channel {
        case .all:
            withAnimation(KinoTheme.Motion.snappy) {
                activeMediaFilter = nil
            }
        case .movie:
            withAnimation(KinoTheme.Motion.snappy) {
                activeMediaFilter = activeMediaFilter == .movie ? nil : .movie
            }
        case .anime:
            withAnimation(KinoTheme.Motion.snappy) {
                activeMediaFilter = activeMediaFilter == .anime ? nil : .anime
            }
        case .live:
            container.selectTab(.live)
        }
    }

    // MARK: - 4:5 Cinema Poster Gallery Carousel (86% Width + 5% Edge Peek + Official ClearLogo)

    private func insetHeroSection(hPad: CGFloat) -> some View {
        let cardHeight = heroCardHeight
        let cornerRadius: CGFloat = 24

        return Group {
            if !heroCandidates.isEmpty {
                DiscoverCinemaHeroCarousel(
                    items: heroCandidates,
                    selectedIndex: $selectedHeroIndex,
                    viewportWidth: viewportWidth,
                    isRegularLayout: isRegularLayout,
                    glassTheme: glassTheme,
                    accentColor: accentColor,
                    onSelect: { item in
                        navPath.append(.detail(item))
                    }
                )
            } else if discover.isLoading {
                ZStack {
                    EditorialGrainPlaceholder(
                        theme: glassTheme,
                        icon: "film",
                        caption: "CURATING GALLERY",
                        cornerRadius: cornerRadius
                    )
                    VStack(spacing: 10) {
                        Spacer()
                        KinoBreathingDotsView(color: secondaryInk)
                        Text("正在策展片单…")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(secondaryInk)
                    }
                    .padding(.bottom, 28)
                }
                .frame(height: cardHeight)
                .padding(.horizontal, hPad)
            } else {
                ZStack {
                    EditorialGrainPlaceholder(
                        theme: glassTheme,
                        icon: "wifi.exclamationmark",
                        cornerRadius: cornerRadius
                    )
                    VStack(spacing: 12) {
                        Image(systemName: "wifi.exclamationmark")
                            .font(.system(size: 24, weight: .light))
                            .foregroundStyle(secondaryInk)
                        Text(discover.lastError ?? "片单暂未加载")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(primaryInk)
                            .multilineTextAlignment(.center)
                        Button {
                            KinoHaptics.shared.tap()
                            Task { @MainActor in
                                await discover.loadAll(
                                    tmdbToken: container.tmdbToken,
                                    forceRefresh: true,
                                    omdbApiKey: container.omdbApiKey,
                                    mdblistApiKey: container.mdblistApiKey,
                                    baseURL: container.tmdbCustomBaseURL,
                                    imageBaseURL: container.tmdbCustomImageBaseURL
                                )
                            }
                        } label: {
                            Label("重新加载", systemImage: "arrow.clockwise")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Color(hex: 0xFAF8F4))
                                .padding(.horizontal, 16)
                                .padding(.vertical, 8.5)
                                .background(accentColor, in: Capsule(style: .continuous))
                        }
                        .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))
                    }
                    .padding(.horizontal, 24)
                }
                .frame(height: cardHeight)
                .padding(.horizontal, hPad)
            }
        }
    }

    // MARK: - 120Hz Magazine Gallery Shelves (Anime Timeline + Serif Ranked Trending + 2-Line Posters)

    private func itemsForShelf(_ shelf: DiscoverShelfKind) -> [DiscoverItem] {
        discover.shelfItems[shelf] ?? []
    }

    private func prefetchUpcomingShelves(after index: Int, in shelves: [(DiscoverShelfKind, [DiscoverItem])]) {
        #if canImport(UIKit)
        // Prefetch ~1.5 screens ahead (next 2 shelves) with bounded ImageIO background downsampling.
        for offset in 1...2 {
            let nextIdx = index + offset
            guard shelves.indices.contains(nextIdx) else { continue }
            let (shelf, items) = shelves[nextIdx]
            let urls: [String]
            let pixelSize: Int
            if shelf == .todayAnime || shelf.cardStyle == .wideBackdrop {
                urls = items.prefix(8).map(\.heroArtworkURL)
                pixelSize = 520
            } else {
                urls = items.prefix(8).map(\.posterURL)
                pixelSize = 440
            }
            KinoImageCache.shared.prefetch(urls: urls, maxPixelSize: pixelSize)
        }
        #endif
    }

    private func shelfRow(shelf: DiscoverShelfKind, items: [DiscoverItem], hPad: CGFloat) -> some View {
        let shelfSpacing: CGFloat = 12
        let visibleAfterLeftPad = max(280, viewportWidth - hPad)
        let posterCardWidth: CGFloat = isRegularLayout
            ? max(148, min(186, (visibleAfterLeftPad - hPad - shelfSpacing * 3.35) / 4.35))
            : max(136, (visibleAfterLeftPad - shelfSpacing * 2.35) / 2.35)
        let timelineWidth: CGFloat = isRegularLayout ? 274 : min(244, max(214, viewportWidth * 0.62))
        let wideWidth: CGFloat = isRegularLayout ? 276 : min(256, max(228, viewportWidth * 0.65))
        let style = shelf.cardStyle
        let isRanked = style == .rankedPoster || shelf == .tmdbTrending

        return VStack(alignment: .leading, spacing: 12) {
            Button {
                KinoHaptics.shared.tap()
                switch shelf {
                case .todayAnime:
                    navPath.append(.calendar(.anime))
                case .todaySeries:
                    navPath.append(.calendar(.series))
                default:
                    navPath.append(.seeAll(shelf))
                }
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(shelf.title)
                        .font(EditorialTypography.serifTitle(size: 20, weight: .bold))
                        .foregroundStyle(primaryInk)
                    Spacer()
                    HStack(spacing: 3) {
                        Text(shelf == .todayAnime || shelf == .todaySeries ? "放送表" : "全部")
                            .font(.system(size: 12, weight: .medium))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .foregroundStyle(secondaryInk)
                }
                .padding(.horizontal, hPad)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: (shelf == .todayAnime || style == .wideBackdrop) ? 14 : shelfSpacing) {
                    ForEach(Array(items.prefix(20).enumerated()), id: \.element.id) { idx, item in
                        Button {
                            KinoHaptics.shared.tap()
                            navPath.append(.detail(item))
                        } label: {
                            if shelf == .todayAnime {
                                DiscoverAnimeTimelineCard(
                                    item: item,
                                    width: timelineWidth,
                                    glassTheme: glassTheme
                                )
                                .equatable()
                            } else if style == .wideBackdrop {
                                DiscoverGalleryWideCard(
                                    item: item,
                                    width: wideWidth,
                                    glassTheme: glassTheme
                                )
                                .equatable()
                            } else {
                                DiscoverGalleryPosterCard(
                                    item: item,
                                    width: posterCardWidth,
                                    rank: isRanked ? (idx + 1) : nil,
                                    glassTheme: glassTheme
                                )
                                .equatable()
                            }
                        }
                        .buttonStyle(KinoPressButtonStyle(scale: 0.97, triggerHaptic: false))
                    }
                }
                .padding(.horizontal, hPad)
            }
        }
    }

    // MARK: - Footer & Loading States

    private var footerControlsSection: some View {
        HStack(spacing: 10) {
            Button {
                KinoHaptics.shared.tap()
                showingLayoutEditor = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "slider.horizontal.3")
                    Text("编辑发现页布局")
                }
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(primaryInk)
                .padding(.horizontal, 15)
                .padding(.vertical, 9.5)
                .background(cardSurface, in: Capsule(style: .continuous))
                .overlay {
                    Capsule(style: .continuous).strokeBorder(cardStroke, lineWidth: 0.6)
                }
            }
            .buttonStyle(KinoPressButtonStyle(scale: 0.97, triggerHaptic: false))

            if container.tmdbToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button {
                    KinoHaptics.shared.tap()
                    showingFilterSheet = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "key.fill")
                        Text("配置 TMDB")
                    }
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(accentColor)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9.5)
                    .background(cardSurface, in: Capsule(style: .continuous))
                    .overlay {
                        Capsule(style: .continuous).strokeBorder(cardStroke, lineWidth: 0.6)
                    }
                }
                .buttonStyle(KinoPressButtonStyle(scale: 0.97, triggerHaptic: false))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 4)
    }

    private var loadingPlaceholderSection: some View {
        HStack(spacing: 10) {
            KinoBreathingDotsView(color: primaryInk)
            Text("正在加载豆瓣榜单与 Bangumi 每日放送…")
                .font(KinoTheme.Typography.meta)
                .foregroundStyle(secondaryInk)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
    }

    private func errorPlaceholderSection(_ message: String) -> some View {
        VStack(spacing: 10) {
            Text(message)
                .font(KinoTheme.Typography.meta)
                .foregroundStyle(secondaryInk)
            Button("重新加载") {
                Task {
                    await discover.loadAll(
                        tmdbToken: container.tmdbToken,
                        forceRefresh: true,
                        omdbApiKey: container.omdbApiKey,
                        mdblistApiKey: container.mdblistApiKey,
                        baseURL: container.tmdbCustomBaseURL,
                        imageBaseURL: container.tmdbCustomImageBaseURL
                    )
                }
            }
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(accentColor)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
    }
}

private extension EditorialPalette {
    static let darkElevatedHexColor = Color(hex: 0x23201D)
}

// MARK: - See All Grid View

private struct DiscoverShelfSeeAllView: View {
    @Environment(\.kinoGlassTheme) private var glassTheme
    @EnvironmentObject private var container: AppContainer
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    let shelf: DiscoverShelfKind
    let items: [DiscoverItem]
    let onSelect: (DiscoverItem) -> Void

    @State private var viewportWidth: CGFloat = 393
    @State private var heroPaint: KinoCoverPaint?
    @State private var didTrackPush: Bool = false

    private var gridColumns: [GridItem] {
        let hPad = KinoLayoutMetrics.horizontalPadding(forWidth: viewportWidth, isRegular: horizontalSizeClass == .regular)
        let count = KinoLayoutMetrics.posterColumnCount(forWidth: max(280, viewportWidth - hPad * 2))
        return KinoLayoutMetrics.gridColumns(count: count, spacing: 12)
    }

    var body: some View {
        let primaryInk = KinoPaintStyle.primaryInk(heroPaint, glassTheme)
        let secondaryInk = KinoPaintStyle.secondaryInk(heroPaint, glassTheme)

        ZStack {
            (KinoPaintStyle.canvas(heroPaint, glassTheme))
                .ignoresSafeArea()

            ScrollView(showsIndicators: false) {
                LazyVGrid(columns: gridColumns, spacing: 16) {
                    ForEach(items) { item in
                        Button {
                            KinoHaptics.shared.tap()
                            onSelect(item)
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                KinoPosterImage(
                                    urlString: item.posterURL,
                                    cornerRadius: 12,
                                    placeholderIcon: "film",
                                    maxPixelSize: 400
                                )
                                .aspectRatio(2 / 3, contentMode: .fit)

                                Text(item.title)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(primaryInk)
                                    .lineLimit(1)

                                KinoCardFactsLine(
                                    facts: item.compactFacts,
                                    values: DiscoverRatingValue.compact(from: item.ratings),
                                    size: 10.5,
                                    factsColor: secondaryInk,
                                    badgeColor: primaryInk.opacity(0.84)
                                )
                            }
                        }
                        .buttonStyle(KinoPressButtonStyle(scale: 0.97, triggerHaptic: false))
                    }
                }
                .frame(maxWidth: 1080)
                .padding(.horizontal, KinoLayoutMetrics.horizontalPadding(forWidth: viewportWidth, isRegular: horizontalSizeClass == .regular))
                .padding(.top, 12)
                .padding(.bottom, 48)
                .frame(maxWidth: .infinity)
            }
            .readViewportWidth($viewportWidth)
        }
        .navigationTitle(shelf.title)
        .navigationBarTitleDisplayMode(.inline)
        .kinoRestoreNavigationPop()
        .task(id: items.first?.posterURL ?? "") {
            if let url = items.first?.posterURL, !url.isEmpty {
                heroPaint = await KinoCoverPainter.shared.paint(for: url)
            }
        }
        .onAppear {
            if !didTrackPush {
                didTrackPush = true
                container.pushDetailView()
            }
        }
        .onDisappear {
            if didTrackPush {
                didTrackPush = false
                container.popDetailView()
            }
        }
    }
}

// MARK: - Discover Catalog Search Sheet

private struct DiscoverCatalogSearchSheet: View {
    @EnvironmentObject private var container: AppContainer
    @Environment(\.dismiss) private var dismiss
    @Environment(\.kinoAccentPalette) private var accentPalette

    let onSelectItem: (DiscoverItem) -> Void

    @State private var query: String = ""
    @State private var results: [DiscoverItem] = []
    @State private var isSearching: Bool = false

    var body: some View {
        NavigationStack {
            ZStack {
                ObsidianBackdrop(accentIntensity: 0.72)

                VStack(spacing: 12) {
                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(accentPalette.bright)
                        TextField("搜电影、剧集、豆瓣片名、番剧…", text: $query)
                            .submitLabel(.search)
                            .onSubmit { performSearch() }
                        if !query.isEmpty {
                            Button {
                                query = ""
                                results = []
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(KinoTheme.Palette.textTertiary)
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .kinoGlassCard(cornerRadius: 14, tintOpacity: 0.72)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)

                    if isSearching {
                        ProgressView("正在搜索片库…")
                            .tint(accentPalette.primary)
                            .padding(.top, 40)
                        Spacer()
                    } else if results.isEmpty {
                        VStack(spacing: 12) {
                            Image(systemName: "sparkles.tv")
                                .font(.system(size: 34, weight: .light))
                                .foregroundStyle(KinoTheme.Palette.textTertiary)
                            Text(query.isEmpty ? "支持豆瓣片库、Bangumi 番剧与 TMDB 联合检索" : "未找到相关影片，可尝试直接全网片源搜索")
                                .font(KinoTheme.Typography.meta)
                                .foregroundStyle(KinoTheme.Palette.textSecondary)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 28)
                            if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                Button("转到全网并发搜索「\(query)」") {
                                    let q = query
                                    dismiss()
                                    container.triggerVodSearch(keyword: q)
                                }
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(accentPalette.bright)
                            }
                        }
                        .padding(.top, 48)
                        Spacer()
                    } else {
                        ScrollView(showsIndicators: false) {
                            LazyVStack(spacing: 12) {
                                ForEach(results) { item in
                                    Button {
                                        onSelectItem(item)
                                    } label: {
                                        HStack(spacing: 12) {
                                            KinoPosterImage(urlString: item.posterURL, cornerRadius: 10, maxPixelSize: 240)
                                                .frame(width: 62, height: 92)

                                            VStack(alignment: .leading, spacing: 5) {
                                                Text(item.title)
                                                    .font(.system(size: 15, weight: .semibold))
                                                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                                                    .lineLimit(2)

                                                Text("\(item.mediaType.displayName)\(item.year.map { " · \($0)" } ?? "")")
                                                    .font(KinoTheme.Typography.meta)
                                                    .foregroundStyle(KinoTheme.Palette.textSecondary)

                                                let badges = DiscoverRatingValue.compact(from: item.ratings)
                                                if !badges.isEmpty {
                                                    KinoRatingBadgeRow(values: badges, size: 11.5)
                                                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                                                }
                                            }
                                            Spacer()
                                            Image(systemName: "chevron.right")
                                                .font(.system(size: 12, weight: .semibold))
                                                .foregroundStyle(KinoTheme.Palette.textTertiary)
                                        }
                                        .padding(12)
                                        .kinoGlassCard(cornerRadius: 14, tintOpacity: 0.65)
                                    }
                                    .buttonStyle(KinoPressButtonStyle(scale: 0.98, triggerHaptic: false))
                                }
                            }
                            .padding(16)
                        }
                    }
                }
            }
            .navigationTitle("片库搜索")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }

    private func performSearch() {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        isSearching = true
        Task {
            let hits = await container.discoverService.searchCatalog(
                query: q,
                tmdbToken: container.tmdbToken,
                baseURL: container.tmdbCustomBaseURL,
                imageBaseURL: container.tmdbCustomImageBaseURL
            )
            results = hits
            isSearching = false
        }
    }
}

// MARK: - Filter & TMDB/OMDb Token Quick Sheet

private struct DiscoverFilterAndTokenSheet: View {
    @EnvironmentObject private var container: AppContainer
    @Environment(\.dismiss) private var dismiss
    @Environment(\.kinoAccentPalette) private var accentPalette

    @Binding var activeFilter: DiscoverMediaType?
    let onOpenLayoutEditor: () -> Void
    let onOpenConfigCenter: () -> Void

    @State private var tmdbInput: String = ""
    @State private var omdbInput: String = ""
    @State private var savedBanner: String?

    var body: some View {
        NavigationStack {
            ZStack {
                ObsidianBackdrop(accentIntensity: 0.72)

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 18) {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("内容类型筛选")
                                .font(KinoTheme.Typography.sectionTitle)
                                .foregroundStyle(KinoTheme.Palette.textPrimary)

                            HStack(spacing: 8) {
                                filterChip(title: "全部", isSelected: activeFilter == nil) {
                                    activeFilter = nil
                                }
                                ForEach(DiscoverMediaType.allCases, id: \.self) { type in
                                    filterChip(title: type.displayName, isSelected: activeFilter == type) {
                                        activeFilter = type
                                    }
                                }
                            }
                        }

                        VStack(alignment: .leading, spacing: 10) {
                            Text("多维评分与 TMDB 元数据增强（可选）")
                                .font(KinoTheme.Typography.sectionTitle)
                                .foregroundStyle(KinoTheme.Palette.textPrimary)

                            Text("不填写时默认使用「豆瓣 + Bangumi」双擎高清片库；填入 TMDB Read Token / API Key 与 OMDb Key 后可解锁「本周趋势」、TMDB 剧照 Logo、分集简介及 IMDb / 烂番茄 / Metacritic 评分条。")
                                .font(KinoTheme.Typography.meta)
                                .foregroundStyle(KinoTheme.Palette.textSecondary)

                            VStack(spacing: 10) {
                                TextField("TMDB Read Token (eyJ...) 或 API Key", text: $tmdbInput)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    .padding(12)
                                    .kinoGlassCard(cornerRadius: 12, tintOpacity: 0.65)

                                TextField("OMDb API Key（可选，用于 IMDb / 烂番茄）", text: $omdbInput)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    .padding(12)
                                    .kinoGlassCard(cornerRadius: 12, tintOpacity: 0.65)

                                HStack {
                                    Button("保存并刷新发现页") {
                                        container.tmdbToken = tmdbInput
                                        container.omdbApiKey = omdbInput
                                        savedBanner = "已保存至 Keychain"
                                        Task {
                                            await container.discoverService.loadAll(
                                                tmdbToken: container.tmdbToken,
                                                forceRefresh: true,
                                                omdbApiKey: container.omdbApiKey,
                                                mdblistApiKey: container.mdblistApiKey,
                                                baseURL: container.tmdbCustomBaseURL,
                                                imageBaseURL: container.tmdbCustomImageBaseURL
                                            )
                                        }
                                    }
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 10)
                                    .background(accentPalette.primary, in: Capsule(style: .continuous))

                                    if let savedBanner {
                                        Text(savedBanner)
                                            .font(KinoTheme.Typography.meta)
                                            .foregroundStyle(KinoTheme.Palette.onlineGreen)
                                    }
                                }
                            }
                        }

                        VStack(spacing: 10) {
                            Button {
                                onOpenLayoutEditor()
                            } label: {
                                HStack {
                                    Label("自定义发现页栏目顺序", systemImage: "slider.horizontal.3")
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                }
                                .foregroundStyle(KinoTheme.Palette.textPrimary)
                                .padding(14)
                                .kinoGlassCard(cornerRadius: 14, tintOpacity: 0.68)
                            }

                            Button {
                                onOpenConfigCenter()
                            } label: {
                                HStack {
                                    Label("前往配置中心（网盘 / 订阅）", systemImage: "externaldrive.connected.to.line.below")
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                }
                                .foregroundStyle(KinoTheme.Palette.textPrimary)
                                .padding(14)
                                .kinoGlassCard(cornerRadius: 14, tintOpacity: 0.68)
                            }
                        }
                    }
                    .padding(18)
                }
            }
            .navigationTitle("发现筛选与增强")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .onAppear {
                tmdbInput = container.tmdbToken
                omdbInput = container.omdbApiKey
            }
        }
    }

    private func filterChip(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            KinoHaptics.shared.selection()
            action()
        } label: {
            Text(title)
                .font(.system(size: 13, weight: isSelected ? .semibold : .medium, design: .rounded))
                .foregroundStyle(isSelected ? .white : KinoTheme.Palette.textPrimary)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(
                    Capsule(style: .continuous)
                        .fill(isSelected ? accentPalette.primary : Color.white.opacity(0.08))
                )
        }
        .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))
    }
}

// MARK: - Discover Layout Editor Sheet

private struct DiscoverLayoutEditorSheet: View {
    @EnvironmentObject private var container: AppContainer
    @Environment(\.dismiss) private var dismiss
    @Environment(\.kinoAccentPalette) private var accentPalette

    @State private var layout: DiscoverLayoutConfig = .default

    var body: some View {
        NavigationStack {
            List {
                ForEach(layout.orderedShelves) { shelf in
                    let isVisible = !layout.hiddenShelves.contains(shelf)
                    HStack(spacing: 12) {
                        Button {
                            if isVisible {
                                layout.hiddenShelves.insert(shelf)
                            } else {
                                layout.hiddenShelves.remove(shelf)
                            }
                        } label: {
                            Image(systemName: isVisible ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 20))
                                .foregroundStyle(isVisible ? accentPalette.primary : KinoTheme.Palette.textTertiary)
                        }
                        .buttonStyle(.plain)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(shelf.title)
                                .font(.system(size: 15, weight: .semibold))
                            Text(shelf.subtitle)
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }
                .onMove { from, to in
                    layout.orderedShelves.move(fromOffsets: from, toOffset: to)
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("编辑发现页布局")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("恢复默认") {
                        layout = .default
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        container.discoverLayout = layout
                        dismiss()
                    }
                }
            }
            .onAppear {
                layout = container.discoverLayout
            }
        }
    }
}
