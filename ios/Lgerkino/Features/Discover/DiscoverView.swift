import SwiftUI

/// Yingxia-inspired Discover Metadata Hub (Screenshot 2):
/// - Full-bleed cover-painted hero carousel with dynamic dominant canvas color & adaptive ink
/// - Top-right floating Liquid Glass dual-capsule [Filter | Search]
/// - Bangumi Today Anime + Airing Series + Douban Hot Charts + optional TMDB Trending shelves
/// - Vector multi-platform rating badges & customizable shelf layout
struct DiscoverView: View {
    @Environment(\.kinoGlassTheme) private var glassTheme
    @EnvironmentObject private var container: AppContainer
    @EnvironmentObject private var discover: DiscoverCatalogService
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.kinoAccentPalette) private var accentPalette

    var popToRootTrigger: Int = 0

    private enum Route: Hashable {
        case detail(DiscoverItem)
        case calendar(DiscoverCalendarView.CalendarMode)
        case seeAll(DiscoverShelfKind)
    }

    @State private var navPath: [Route] = []
    @State private var viewportWidth: CGFloat = 393
    /// Non-observed reference box: keeps `DiscoverView.body` completely isolated from scroll ticks.
    @State private var heroScrollBox = KinoHeroScrollBox()
    @State private var selectedHeroIndex: Int = 0
    @State private var heroPaint: KinoCoverPaint?

    @State private var activeMediaFilter: DiscoverMediaType? = nil
    @State private var showingFilterSheet: Bool = false
    @State private var showingSearchSheet: Bool = false
    @State private var showingLayoutEditor: Bool = false
    @State private var showingTokenConfig: Bool = false

    private var heroCandidates: [DiscoverItem] {
        let base = discover.heroItems
        if let filter = activeMediaFilter {
            let filtered = base.filter { $0.mediaType == filter }
            return filtered.isEmpty ? base : filtered
        }
        return base
    }

    private var activeHeroItem: DiscoverItem? {
        guard !heroCandidates.isEmpty else { return nil }
        let safeIdx = min(max(0, selectedHeroIndex), heroCandidates.count - 1)
        return heroCandidates[safeIdx]
    }

    private var heroHeight: CGFloat {
        horizontalSizeClass == .regular ? 540 : 500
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

    private var isDarkCanvas: Bool {
        KinoPaintStyle.isDarkCanvas(heroPaint, glassTheme)
    }

    private var visibleShelves: [DiscoverShelfKind] {
        container.discoverLayout.visibleShelves.filter { shelf in
            if let filter = activeMediaFilter {
                switch filter {
                case .anime:
                    return shelf == .todayAnime || shelf == .tmdbTrending
                case .movie:
                    return shelf == .doubanHotMovies || shelf == .doubanShowing || shelf == .tmdbTrending
                case .tv:
                    return shelf == .todaySeries || shelf == .doubanHotSeries || shelf == .doubanHotVariety || shelf == .doubanGlobalBest || shelf == .tmdbTrending
                }
            }
            if shelf == .tmdbTrending && container.tmdbToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return !(discover.shelfItems[.tmdbTrending] ?? []).isEmpty
            }
            return true
        }
    }

    var body: some View {
        NavigationStack(path: $navPath) {
            ZStack(alignment: .topTrailing) {
                canvasColor
                    .ignoresSafeArea()
                    .animation(.easeInOut(duration: 0.38), value: heroPaint?.red)

                if !heroCandidates.isEmpty {
                    KinoHeroBackdropStage(
                        scrollModel: heroScrollBox.model,
                        urls: heroCandidates.map { heroArtwork(for: $0) },
                        index: safeHeroIndex,
                        height: heroStageHeight,
                        mistStart: horizontalSizeClass == .regular ? 0.36 : 0.42,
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
                                        key: DiscoverScrollOffsetKey.self,
                                        value: geo.frame(in: .named("discoverScroll")).minY
                                    )
                                }
                            )

                        LazyVStack(alignment: .leading, spacing: 26) {
                            if discover.isLoading && discover.shelfItems.isEmpty {
                                loadingPlaceholderSection
                            } else if let err = discover.lastError, discover.shelfItems.isEmpty {
                                errorPlaceholderSection(err)
                            }

                            ForEach(visibleShelves) { shelf in
                                let items = itemsForShelf(shelf)
                                if !items.isEmpty {
                                    shelfRow(shelf: shelf, items: items)
                                }
                            }

                            footerControlsSection
                        }
                        .padding(.top, 18)
                        .background(
                            RoundedRectangle(cornerRadius: 24, style: .continuous)
                                .fill(canvasColor)
                                .ignoresSafeArea(edges: .bottom)
                        )
                        .kinoDockClearance(sidebar: 52, extra: 36)
                    }
                }
                .coordinateSpace(name: "discoverScroll")
                .onPreferenceChange(DiscoverScrollOffsetKey.self) { val in
                    heroScrollBox.model.updateFromScroll(
                        rawOffset: val,
                        stageHeight: heroStageHeight
                    )
                }
                .refreshable {
                    // Run in an unstructured Task: SwiftUI cancels the refresh gesture's own task as soon as a state change
                    // re-renders the ScrollView, which aborted the requests (URLError -999) and made pull-to-refresh look dead.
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
                .ignoresSafeArea(edges: .top)
                .kinoSoftScrollEdge()

                floatingTopControls
                    .padding(.top, horizontalSizeClass == .regular ? 14 : 6)
                    .padding(.trailing, KinoLayoutMetrics.horizontalPadding(forWidth: viewportWidth, isRegular: horizontalSizeClass == .regular))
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
        }
    }

    // MARK: - Top-Right Floating Liquid Glass Dual Capsule [Filter | Search]

    private var floatingTopControls: some View {
        KinoGlassGroup(spacing: 8) {
            HStack(spacing: 8) {
                if let activeMediaFilter {
                    Button {
                        KinoHaptics.shared.selection()
                        withAnimation(KinoTheme.Motion.snappy) {
                            self.activeMediaFilter = nil
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(activeMediaFilter.displayName)
                            Image(systemName: "xmark")
                                .font(.system(size: 10, weight: .bold))
                        }
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .kinoLiquidGlass(tint: accentPalette.primary, interactive: true, in: Capsule(style: .continuous))
                    }
                    .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))
                }

                HStack(spacing: 2) {
                    Button {
                        KinoHaptics.shared.tap()
                        showingFilterSheet = true
                    } label: {
                        Image(systemName: activeMediaFilter == nil ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill")
                            .font(.system(size: 15.5, weight: .semibold))
                            .foregroundStyle(glassTheme == .daylight ? Color(hex: 0x15181F) : Color.white)
                            .frame(width: 38, height: 34)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(KinoPressButtonStyle(scale: 0.94, triggerHaptic: false))
                    .accessibilityLabel("筛选与发现设置")

                    Rectangle()
                        .fill(glassTheme == .daylight ? Color.black.opacity(0.14) : Color.white.opacity(0.22))
                        .frame(width: 0.6, height: 18)

                    Button {
                        KinoHaptics.shared.tap()
                        showingSearchSheet = true
                    } label: {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 15.5, weight: .semibold))
                            .foregroundStyle(glassTheme == .daylight ? Color(hex: 0x15181F) : Color.white)
                            .frame(width: 38, height: 34)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(KinoPressButtonStyle(scale: 0.94, triggerHaptic: false))
                    .accessibilityLabel("搜索片库")
                }
                .padding(3)
                .background {
                    Capsule(style: .continuous)
                        .fill(glassTheme == .daylight ? Color.white.opacity(0.90) : Color(hex: 0x111520).opacity(0.72))
                        .overlay {
                            Capsule(style: .continuous)
                                .strokeBorder(
                                    glassTheme == .daylight ? Color.black.opacity(0.08) : Color.white.opacity(0.18),
                                    lineWidth: 0.6
                                )
                        }
                }
                .shadow(color: Color.black.opacity(glassTheme == .daylight ? 0.16 : 0.34), radius: 10, x: 0, y: 4)
            }
        }
    }

    // MARK: - Full-Bleed Hero Carousel

    private var heroStageHeight: CGFloat {
        if horizontalSizeClass == .regular { return 560 }
        // Portrait key art (2:3) on iPhone: show nearly the whole poster instead of a centre crop of a 16:9 still.
        return min(max(viewportWidth * 1.42, 500), 640)
    }

    private var safeHeroIndex: Int {
        guard !heroCandidates.isEmpty else { return 0 }
        return min(max(0, selectedHeroIndex), heroCandidates.count - 1)
    }

    private func heroArtwork(for item: DiscoverItem) -> String {
        if horizontalSizeClass != .regular, !item.posterURL.isEmpty {
            return KinoHeroArtwork.highResPoster(item.posterURL)
        }
        return item.heroArtworkURL
    }

    private var heroSection: some View {
        ZStack(alignment: .bottom) {
            Color.clear

            if !heroCandidates.isEmpty {
                VStack(spacing: 10) {
                    TabView(selection: $selectedHeroIndex) {
                        ForEach(Array(heroCandidates.enumerated()), id: \.element.id) { index, item in
                            heroSlideContent(item)
                                .tag(index)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))
                    .frame(height: 244)

                    if heroCandidates.count > 1 {
                        heroPageDots
                    }
                }
                .padding(.bottom, 22)
            } else {
                VStack(spacing: 10) {
                    KinoBreathingDotsView(color: accentPalette.primary)
                    Text("正在汇聚高清影视榜单…")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                }
                .padding(.bottom, 64)
            }
        }
        // Fixed stable stage height prevents PreferenceKey layout feedback loops on cold launch.
        .frame(height: heroStageHeight)
    }

    private func heroSlideContent(_ item: DiscoverItem) -> some View {
        Button {
            KinoHaptics.shared.tap()
            navPath.append(.detail(item))
        } label: {
            VStack(spacing: 8) {
                Spacer(minLength: 0)

                KinoClearLogo(
                    urlString: item.logoURL,
                    fallbackTitle: item.title,
                    maxWidth: horizontalSizeClass == .regular ? 320 : 280,
                    maxHeight: horizontalSizeClass == .regular ? 96 : 86,
                    fallbackSize: horizontalSizeClass == .regular ? 34 : 29,
                    ink: .white
                )
                .shadow(color: Color.black.opacity(0.45), radius: 8, x: 0, y: 2)
                .padding(.horizontal, 20)

                Text(heroMetaLine(for: item))
                    .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.white.opacity(0.92))
                    .shadow(color: Color.black.opacity(0.45), radius: 4, x: 0, y: 1)
                    .lineLimit(1)
                    .padding(.horizontal, 24)

                let summary = item.overview.isEmpty ? item.subtitle : item.overview
                if !summary.isEmpty {
                    Text(summary)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.86))
                        .shadow(color: Color.black.opacity(0.45), radius: 4, x: 0, y: 1)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .lineSpacing(2)
                        .padding(.horizontal, 30)
                }

                let badges = DiscoverRatingValue.all(from: item.ratings)
                if !badges.isEmpty {
                    KinoRatingBadgeRow(values: badges, size: 12, onPicture: true)
                        .padding(.top, 2)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func heroMetaLine(for item: DiscoverItem) -> String {
        var parts: [String] = []
        if !item.genres.isEmpty {
            parts.append(item.genres.prefix(2).joined(separator: " / "))
        }
        if let date = item.releaseDate, !date.isEmpty {
            parts.append(date)
        } else if let year = item.year {
            parts.append(String(year))
        }
        if parts.isEmpty {
            parts.append(item.mediaType.displayName)
        }
        return parts.joined(separator: " · ")
    }

    private var heroPageDots: some View {
        HStack(spacing: 6) {
            ForEach(0..<heroCandidates.count, id: \.self) { idx in
                Capsule(style: .continuous)
                    .fill(idx == selectedHeroIndex ? Color.white : Color.white.opacity(0.42))
                    .frame(width: idx == selectedHeroIndex ? 18 : 6, height: 6)
                    .shadow(color: Color.black.opacity(0.32), radius: 3, x: 0, y: 1)
                    .animation(KinoTheme.Motion.snappy, value: selectedHeroIndex)
            }
        }
    }

    // MARK: - Horizontal Shelf Rows

    private func itemsForShelf(_ shelf: DiscoverShelfKind) -> [DiscoverItem] {
        discover.shelfItems[shelf] ?? []
    }

    private func shelfRow(shelf: DiscoverShelfKind, items: [DiscoverItem]) -> some View {
        let hPad = KinoLayoutMetrics.horizontalPadding(forWidth: viewportWidth, isRegular: horizontalSizeClass == .regular)
        let cardWidth: CGFloat = horizontalSizeClass == .regular ? 136 : 116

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
                HStack(spacing: 6) {
                    Text(shelf.title)
                        .font(.system(size: 19, weight: .bold))
                        .foregroundStyle(primaryInk)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(secondaryInk)
                    Spacer()
                }
                .padding(.horizontal, hPad)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(items.prefix(20)) { item in
                        Button {
                            KinoHaptics.shared.tap()
                            navPath.append(.detail(item))
                        } label: {
                            shelfPosterCard(item: item, width: cardWidth, isTodayAnime: shelf == .todayAnime)
                        }
                        .buttonStyle(KinoPressButtonStyle(scale: 0.97, triggerHaptic: false))
                    }
                }
                .padding(.horizontal, hPad)
            }
        }
    }

    private func shelfPosterCard(item: DiscoverItem, width: CGFloat, isTodayAnime: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topLeading) {
                KinoPosterImage(
                    urlString: item.posterURL,
                    cornerRadius: 12,
                    placeholderIcon: item.mediaType == .anime ? "sparkles.tv" : "film",
                    maxPixelSize: 380
                )
                .frame(width: width, height: width * 1.5)

                if isTodayAnime && item.isAiringSoon {
                    Text("即将播出")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(accentPalette.primary.opacity(0.92), in: Capsule(style: .continuous))
                        .padding(7)
                }
            }

            Text(item.title)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(primaryInk)
                .lineLimit(1)

            KinoCardFactsLine(
                facts: item.compactFacts,
                values: DiscoverRatingValue.compact(from: item.ratings),
                size: 11,
                factsColor: (isTodayAnime && item.isAiringSoon) ? accentPalette.bright : secondaryInk,
                badgeColor: primaryInk.opacity(0.84)
            )
        }
        .frame(width: width, alignment: .leading)
    }

    // MARK: - Footer & Loading States

    private var footerControlsSection: some View {
        HStack(spacing: 12) {
            Button {
                KinoHaptics.shared.tap()
                showingLayoutEditor = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "slider.horizontal.3")
                    Text("编辑发现页布局")
                }
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundStyle(primaryInk)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .kinoLiquidGlass(interactive: true, in: Capsule(style: .continuous))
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
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(accentPalette.bright)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .kinoLiquidGlass(interactive: true, in: Capsule(style: .continuous))
                }
                .buttonStyle(KinoPressButtonStyle(scale: 0.97, triggerHaptic: false))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 6)
    }

    private var loadingPlaceholderSection: some View {
        HStack(spacing: 10) {
            KinoBreathingDotsView(color: primaryInk)
            Text("正在加载豆瓣榜单与 Bangumi 每日放送…")
                .font(KinoTheme.Typography.meta)
                .foregroundStyle(secondaryInk)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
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
            .foregroundStyle(accentPalette.primary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
    }
}

private struct DiscoverScrollOffsetKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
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
