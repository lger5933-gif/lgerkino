import SwiftUI

/// Yingxia-inspired Discover Metadata Hub (Screenshot 2):
/// - Full-bleed cover-painted hero carousel with dynamic dominant canvas color & adaptive ink
/// - Top-right floating Liquid Glass dual-capsule [Filter | Search]
/// - Bangumi Today Anime + Airing Series + Douban Hot Charts + optional TMDB Trending shelves
/// - Vector multi-platform rating badges & customizable shelf layout
struct DiscoverView: View {
    @Environment(\.kinoGlassTheme) private var rawGlassTheme
    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var container: AppContainer
    @EnvironmentObject private var discover: DiscoverCatalogService
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.kinoAccentPalette) private var accentPalette

    var popToRootTrigger: Int = 0

    private var glassTheme: KinoGlassTheme { rawGlassTheme.resolved(for: colorScheme) }

    private enum Route: Hashable {
        case detail(DiscoverItem)
        case calendar(DiscoverCalendarView.CalendarMode)
        case seeAll(DiscoverShelfKind)
    }

    @State private var navPath: [Route] = []
    @State private var viewportWidth: CGFloat = 393
    @State private var selectedHeroIndex: Int = 0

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

    private var safeHeroIndex: Int {
        guard !heroCandidates.isEmpty else { return 0 }
        return min(max(0, selectedHeroIndex), heroCandidates.count - 1)
    }

    private var primaryInk: Color { KinoTheme.Palette.textPrimary }
    private var secondaryInk: Color { KinoTheme.Palette.textSecondary }
    private var tertiaryInk: Color { KinoTheme.Palette.textTertiary }

    private var cardSurface: Color {
        switch glassTheme {
        case .daylight: return Color(hex: 0xFCFBF7)
        case .translucent: return Color.white.opacity(0.12)
        case .obsidian: return Color(hex: 0x1E1C19)
        }
    }

    private var cardStroke: Color {
        switch glassTheme {
        case .daylight: return Color(hex: 0x3A2E22).opacity(0.10)
        case .translucent: return Color.white.opacity(0.22)
        case .obsidian: return Color(hex: 0xF5EFE6).opacity(0.10)
        }
    }

    private var cardShadow: Color {
        glassTheme == .daylight
            ? Color(hex: 0x2B2118).opacity(0.08)
            : Color.black.opacity(0.32)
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
            ZStack {
                ObsidianBackdrop(accentIntensity: 0.75)

                ScrollView(showsIndicators: false) {
                    let hPad = KinoLayoutMetrics.horizontalPadding(
                        forWidth: viewportWidth,
                        isRegular: horizontalSizeClass == .regular
                    )

                    LazyVStack(alignment: .leading, spacing: 26) {
                        editorialTopBar
                            .padding(.horizontal, hPad)
                            .padding(.top, horizontalSizeClass == .regular ? 18 : 10)

                        heroCarouselSection(hPad: hPad)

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
                            .padding(.horizontal, hPad)
                    }
                    .kinoDockClearance(sidebar: 52, extra: 36)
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
                .kinoSoftScrollEdge()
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

    // MARK: - Warm Paper Editorial Header

    private var editorialTopBar: some View {
        HStack(alignment: .bottom, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text("DISCOVER · CURATED")
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                    .tracking(1.3)
                    .foregroundStyle(tertiaryInk)

                Text("发现")
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(primaryInk)
            }

            Spacer()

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
                        .padding(.horizontal, 11)
                        .padding(.vertical, 7.5)
                        .background(accentPalette.primary, in: Capsule(style: .continuous))
                    }
                    .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))
                }

                HStack(spacing: 2) {
                    Button {
                        KinoHaptics.shared.tap()
                        showingFilterSheet = true
                    } label: {
                        Image(systemName: activeMediaFilter == nil ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(activeMediaFilter == nil ? primaryInk : accentPalette.primary)
                            .frame(width: 36, height: 32)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(KinoPressButtonStyle(scale: 0.94, triggerHaptic: false))
                    .accessibilityLabel("筛选与发现设置")

                    Rectangle()
                        .fill(cardStroke)
                        .frame(width: 0.7, height: 16)

                    Button {
                        KinoHaptics.shared.tap()
                        showingSearchSheet = true
                    } label: {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(primaryInk)
                            .frame(width: 36, height: 32)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(KinoPressButtonStyle(scale: 0.94, triggerHaptic: false))
                    .accessibilityLabel("搜索片库")
                }
                .padding(3)
                .background(cardSurface, in: Capsule(style: .continuous))
                .overlay {
                    Capsule(style: .continuous)
                        .strokeBorder(cardStroke, lineWidth: 0.7)
                }
                .shadow(color: cardShadow, radius: 8, x: 0, y: 3)
            }
        }
    }

    // MARK: - Editorial Cinema Hero Carousel (Warm Paper Framed, Zero Duplicate Title)

    private func heroCarouselSection(hPad: CGFloat) -> some View {
        let isRegular = horizontalSizeClass == .regular
        let pagerHeight: CGFloat = isRegular ? 384 : 338

        return VStack(alignment: .leading, spacing: 10) {
            if !heroCandidates.isEmpty {
                TabView(selection: $selectedHeroIndex) {
                    ForEach(Array(heroCandidates.enumerated()), id: \.element.id) { index, item in
                        heroEditorialCard(item: item, isRegular: isRegular)
                            .padding(.horizontal, hPad)
                            .padding(.vertical, 4)
                            .tag(index)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .frame(height: pagerHeight)

                if heroCandidates.count > 1 {
                    HStack(spacing: 6) {
                        Spacer()
                        ForEach(0..<heroCandidates.count, id: \.self) { idx in
                            Capsule(style: .continuous)
                                .fill(idx == safeHeroIndex ? accentPalette.primary : tertiaryInk.opacity(0.32))
                                .frame(width: idx == safeHeroIndex ? 18 : 5.5, height: 5.5)
                                .animation(KinoTheme.Motion.snappy, value: safeHeroIndex)
                        }
                        Spacer()
                    }
                }
            } else {
                HStack(spacing: 10) {
                    KinoBreathingDotsView(color: accentPalette.primary)
                    Text("正在汇聚高清影视榜单…")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(secondaryInk)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 180)
                .background(cardSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(cardStroke, lineWidth: 0.7)
                }
                .padding(.horizontal, hPad)
            }
        }
    }

    @ViewBuilder
    private func heroEditorialCard(item: DiscoverItem, isRegular: Bool) -> some View {
        let cleanBackdrop = item.backdropURL?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let badges = DiscoverRatingValue.all(from: item.ratings)
        let summary = item.overview.isEmpty ? item.subtitle : item.overview

        Button {
            KinoHaptics.shared.tap()
            navPath.append(.detail(item))
        } label: {
            if !cleanBackdrop.isEmpty {
                // Clean textless film still: artwork above, single clean editorial title & caption below (zero overlap/duplication)
                let stillHeight: CGFloat = isRegular ? 236 : 196
                VStack(alignment: .leading, spacing: 0) {
                    ZStack(alignment: .topLeading) {
                        KinoPosterImage(
                            urlString: cleanBackdrop,
                            cornerRadius: 0,
                            placeholderIcon: item.mediaType == .anime ? "sparkles.tv" : "film",
                            maxPixelSize: 1024,
                            showBorder: false
                        )
                        .frame(maxWidth: .infinity)
                        .frame(height: stillHeight)
                        .clipped()

                        LinearGradient(
                            colors: [Color(hex: 0x1A1510).opacity(0.38), Color.clear],
                            startPoint: .top,
                            endPoint: UnitPoint(x: 0.5, y: 0.42)
                        )
                        .frame(height: stillHeight)
                        .allowsHitTesting(false)

                        HStack {
                            Text(item.mediaType.displayName)
                                .font(.system(size: 11, weight: .semibold, design: .rounded))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4.5)
                                .background(Color(hex: 0x1C1814).opacity(0.64), in: Capsule(style: .continuous))

                            Spacer()

                            if !badges.isEmpty {
                                KinoRatingBadgeRow(values: Array(badges.prefix(2)), size: 11, onPicture: true)
                            }
                        }
                        .padding(12)
                    }
                    .frame(height: stillHeight)

                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(item.title)
                                .font(.system(size: isRegular ? 21 : 18.5, weight: .bold))
                                .foregroundStyle(primaryInk)
                                .lineLimit(1)

                            Spacer(minLength: 4)

                            Text(heroMetaLine(for: item))
                                .font(.system(size: 11.5, weight: .medium, design: .rounded))
                                .foregroundStyle(tertiaryInk)
                                .lineLimit(1)
                        }

                        if !summary.isEmpty {
                            Text(summary)
                                .font(.system(size: 12.5))
                                .foregroundStyle(secondaryInk)
                                .lineLimit(2)
                                .lineSpacing(2.5)
                                .multilineTextAlignment(.leading)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
                .background(cardSurface)
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(cardStroke, lineWidth: 0.7)
                }
                .shadow(color: cardShadow, radius: 14, x: 0, y: 6)
            } else {
                // Poster-only item (poster already contains theatrical artwork): split editorial magazine card, zero overlapping text
                HStack(alignment: .center, spacing: 16) {
                    KinoPosterImage(
                        urlString: KinoHeroArtwork.highResPoster(item.posterURL),
                        cornerRadius: 14,
                        placeholderIcon: item.mediaType == .anime ? "sparkles.tv" : "film",
                        maxPixelSize: 640,
                        showBorder: true
                    )
                    .frame(width: isRegular ? 168 : 138, height: isRegular ? 252 : 208)
                    .shadow(color: cardShadow, radius: 10, x: 0, y: 4)

                    VStack(alignment: .leading, spacing: 8) {
                        Text(item.mediaType.displayName)
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .foregroundStyle(accentPalette.bright)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 3.5)
                            .background(accentPalette.primary.opacity(0.12), in: Capsule(style: .continuous))

                        Text(item.title)
                            .font(.system(size: isRegular ? 22 : 19, weight: .bold))
                            .foregroundStyle(primaryInk)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)

                        Text(heroMetaLine(for: item))
                            .font(.system(size: 12, weight: .medium, design: .rounded))
                            .foregroundStyle(tertiaryInk)
                            .lineLimit(2)

                        if !badges.isEmpty {
                            KinoRatingBadgeRow(values: Array(badges.prefix(2)), size: 11.5, onPicture: false)
                        }

                        if !summary.isEmpty {
                            Text(summary)
                                .font(.system(size: 12.5))
                                .foregroundStyle(secondaryInk)
                                .lineLimit(3)
                                .lineSpacing(2)
                                .multilineTextAlignment(.leading)
                        }

                        Spacer(minLength: 0)

                        HStack(spacing: 4) {
                            Text("查看详情")
                                .font(.system(size: 12, weight: .semibold))
                            Image(systemName: "arrow.right")
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                        .foregroundStyle(accentPalette.bright)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(cardSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(cardStroke, lineWidth: 0.7)
                }
                .shadow(color: cardShadow, radius: 14, x: 0, y: 6)
            }
        }
        .buttonStyle(KinoPressButtonStyle(scale: 0.985, triggerHaptic: false))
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

    // MARK: - Horizontal Shelf Rows

    private func itemsForShelf(_ shelf: DiscoverShelfKind) -> [DiscoverItem] {
        discover.shelfItems[shelf] ?? []
    }

    private func shelfRow(shelf: DiscoverShelfKind, items: [DiscoverItem]) -> some View {
        let hPad = KinoLayoutMetrics.horizontalPadding(forWidth: viewportWidth, isRegular: horizontalSizeClass == .regular)
        let cardWidth: CGFloat = horizontalSizeClass == .regular ? 136 : 114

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
                        .font(.system(size: 18.5, weight: .bold))
                        .foregroundStyle(primaryInk)
                    Spacer()
                    HStack(spacing: 3) {
                        Text(shelf == .todayAnime || shelf == .todaySeries ? "放送表" : "全部")
                            .font(.system(size: 12.5, weight: .medium))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(secondaryInk)
                }
                .padding(.horizontal, hPad)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 13) {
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
                    maxPixelSize: 380,
                    showBorder: true
                )
                .frame(width: width, height: width * 1.48)
                .shadow(color: cardShadow.opacity(0.75), radius: 7, x: 0, y: 3)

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
        HStack(spacing: 10) {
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
                .background(cardSurface, in: Capsule(style: .continuous))
                .overlay {
                    Capsule(style: .continuous).strokeBorder(cardStroke, lineWidth: 0.7)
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
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(accentPalette.bright)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(cardSurface, in: Capsule(style: .continuous))
                    .overlay {
                        Capsule(style: .continuous).strokeBorder(cardStroke, lineWidth: 0.7)
                    }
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
