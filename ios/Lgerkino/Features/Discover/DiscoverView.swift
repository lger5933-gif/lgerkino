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
    @State private var heroScrollBox = KinoHeroScrollBox()
    @State private var pullTracker = EditorialPullRefreshTracker(threshold: 68)
    @Namespace private var channelUnderlineNS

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
            return 456
        }
        return min(432, max(372, viewportWidth * 1.06))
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

    private var safeHeroIndex: Int {
        guard !heroCandidates.isEmpty else { return 0 }
        return min(max(0, selectedHeroIndex), heroCandidates.count - 1)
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
                    // Safe-area-respecting editorial header (never collides with status bar).
                    editorialHeader(hPad: hPad)

                    ScrollView(showsIndicators: false) {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            Color.clear
                                .frame(height: 0)
                                .kinoLegacyScrollOffsetProbe(coordinateSpace: "discoverScroll")

                            insetHeroSection(hPad: hPad)
                                .padding(.top, 12)
                                .padding(.bottom, 26)

                            if discover.isLoading && discover.shelfItems.isEmpty {
                                loadingPlaceholderSection
                                    .padding(.bottom, 20)
                            } else if let err = discover.lastError, discover.shelfItems.isEmpty {
                                errorPlaceholderSection(err)
                                    .padding(.bottom, 20)
                            }

                            ForEach(activeShelves, id: \.0.id) { shelf, items in
                                shelfRow(shelf: shelf, items: items, hPad: hPad)
                                    .padding(.bottom, 28)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }

                            footerControlsSection
                                .padding(.horizontal, hPad)
                                .kinoDockClearance(sidebar: 36, extra: 8)
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .overlay(alignment: .top) {
                        EditorialFilmReelPullIndicator(tracker: pullTracker, theme: glassTheme)
                            .padding(.top, 6)
                    }
                    .kinoTrackScrollOffset(coordinateSpace: "discoverScroll") { minY in
                        pullTracker.update(pullOffset: minY)
                        heroScrollBox.model.updateFromScroll(rawOffset: minY, stageHeight: heroCardHeight)
                    }
                    .refreshable {
                        pullTracker.beginRefreshing()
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
                        pullTracker.endRefreshing()
                    }
                    .kinoSoftScrollEdge()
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

            // Inline editorial channel switcher (`精选 / 电影 / 番剧 / 直播`)
            HStack(spacing: 20) {
                ForEach(ChannelItem.allCases) { channel in
                    let isSelected = channel != .live && selectedChannel == channel
                    Button {
                        KinoHaptics.shared.selection()
                        handleChannelTap(channel)
                    } label: {
                        VStack(spacing: 5) {
                            HStack(spacing: 4) {
                                Text(channel.title)
                                    .font(.system(size: 14.5, weight: isSelected ? .semibold : .regular))
                                    .foregroundStyle(isSelected ? primaryInk : secondaryInk)
                                if channel == .live {
                                    Circle()
                                        .fill(accentColor.opacity(0.85))
                                        .frame(width: 4.5, height: 4.5)
                                }
                            }

                            ZStack {
                                Color.clear.frame(height: 1.5)
                                if isSelected {
                                    Capsule(style: .continuous)
                                        .fill(accentColor)
                                        .frame(width: 18, height: 1.5)
                                        .matchedGeometryEffect(id: "discoverChannelUnderline", in: channelUnderlineNS)
                                }
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }

                Spacer()
            }
        }
        .padding(.horizontal, hPad)
        .padding(.top, isRegularLayout ? 12 : 6)
        .padding(.bottom, 6)
        .background(EditorialPalette.canvas(for: glassTheme))
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(EditorialPalette.hairline(for: glassTheme))
                .frame(height: 0.5)
        }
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
                            .strokeBorder(EditorialPalette.hairline(for: glassTheme), lineWidth: 0.6)
                    }
                    .shadow(
                        color: EditorialPalette.ambientShadow(for: glassTheme),
                        radius: 6,
                        x: 0,
                        y: 2
                    )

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

    // MARK: - Inset Editorial Hero Card (16pt Margins, 20pt Continuous Radius)

    private func insetHeroSection(hPad: CGFloat) -> some View {
        let cardHeight = heroCardHeight
        let cornerRadius: CGFloat = 20
        let frameShape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        return Group {
            if !heroCandidates.isEmpty {
                TabView(selection: $selectedHeroIndex) {
                    ForEach(Array(heroCandidates.enumerated()), id: \.element.id) { index, item in
                        insetHeroCard(
                            item: item,
                            index: index,
                            totalCount: heroCandidates.count,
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
                .shadow(
                    color: EditorialPalette.ambientShadow(for: glassTheme),
                    radius: 4,
                    x: 0,
                    y: 2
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
                .shadow(color: EditorialPalette.ambientShadow(for: glassTheme), radius: 10, x: 0, y: 4)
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
            }
        }
        .padding(.horizontal, hPad)
    }

    private func insetHeroCard(
        item: DiscoverItem,
        index: Int,
        totalCount: Int,
        cardHeight: CGFloat,
        cornerRadius: CGFloat
    ) -> some View {
        let artworkURL: String = {
            let backdrop = item.backdropURL?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let poster = KinoHeroArtwork.highResPoster(item.posterURL)
            if isRegularLayout {
                return backdrop.isEmpty ? poster : backdrop
            }
            return poster.isEmpty ? backdrop : poster
        }()
        let primaryRating = DiscoverRatingValue.compact(from: item.ratings).first
        let summary = item.overview.isEmpty ? item.subtitle : item.overview

        return Button {
            KinoHaptics.shared.tap()
            navPath.append(.detail(item))
        } label: {
            ZStack(alignment: .bottomLeading) {
                // Framed artwork layer
                if !artworkURL.isEmpty {
                    KinoPosterImage(
                        urlString: artworkURL,
                        cornerRadius: cornerRadius,
                        placeholderIcon: item.mediaType == .anime ? "sparkles.tv" : "film",
                        maxPixelSize: 960,
                        showBorder: false
                    )
                    .frame(maxWidth: .infinity)
                    .frame(height: cardHeight)
                } else {
                    EditorialGrainPlaceholder(
                        theme: .obsidian,
                        icon: item.mediaType == .anime ? "sparkles.tv" : "film",
                        cornerRadius: cornerRadius,
                        showBorder: false
                    )
                    .frame(maxWidth: .infinity)
                    .frame(height: cardHeight)
                }

                // Soft dark editorial bottom gradient veil (leaves center/top artwork completely clear)
                LinearGradient(
                    stops: [
                        .init(color: Color.clear, location: 0.0),
                        .init(color: Color.clear, location: 0.36),
                        .init(color: Color(hex: 0x0F0E0D, opacity: 0.42), location: 0.62),
                        .init(color: Color(hex: 0x0F0E0D, opacity: 0.84), location: 0.84),
                        .init(color: Color(hex: 0x0F0E0D, opacity: 0.94), location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .allowsHitTesting(false)

                // Editorial typography + monochrome frosted mono rating micro-badge
                VStack(alignment: .leading, spacing: 9) {
                    HStack(alignment: .center, spacing: 8) {
                        Text(item.mediaType.displayName)
                            .font(EditorialTypography.monoMeta(size: 10, weight: .semibold))
                            .foregroundStyle(Color(hex: 0xF4F0E8))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.white.opacity(0.16), in: Capsule(style: .continuous))
                            .overlay {
                                Capsule(style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.5)
                            }

                        Text(heroMetaLine(for: item))
                            .font(EditorialTypography.monoMeta(size: 10.5, weight: .medium))
                            .foregroundStyle(Color(hex: 0xE6DFD3).opacity(0.86))
                            .lineLimit(1)

                        Spacer(minLength: 4)

                        if let rating = primaryRating {
                            EditorialMonochromeRatingBadge(
                                value: rating,
                                theme: glassTheme,
                                onPicture: true,
                                fontSize: 10.5
                            )
                        }
                    }

                    Text(item.title)
                        .font(EditorialTypography.serifTitle(size: isRegularLayout ? 32 : 25, weight: .bold))
                        .foregroundStyle(Color(hex: 0xFAF8F4))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .shadow(color: Color.black.opacity(0.35), radius: 8, x: 0, y: 2)

                    if !summary.isEmpty {
                        Text(summary)
                            .font(.system(size: 13, weight: .regular))
                            .foregroundStyle(Color(hex: 0xEAE4D7).opacity(0.86))
                            .lineLimit(2)
                            .lineSpacing(2.5)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: isRegularLayout ? 520 : .infinity, alignment: .leading)
                    }

                    HStack(alignment: .center, spacing: 12) {
                        HStack(spacing: 6) {
                            Image(systemName: "play.fill")
                                .font(.system(size: 10.5, weight: .bold))
                            Text("查看详情")
                                .font(.system(size: 13, weight: .semibold))
                        }
                        .foregroundStyle(Color(hex: 0x1F1C19))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8.5)
                        .background(Color(hex: 0xFBF9F4), in: Capsule(style: .continuous))
                        .shadow(color: Color.black.opacity(0.20), radius: 6, x: 0, y: 3)

                        Spacer()

                        if totalCount > 1 {
                            HStack(spacing: 4.5) {
                                ForEach(0..<min(totalCount, 10), id: \.self) { idx in
                                    Capsule(style: .continuous)
                                        .fill(idx == safeHeroIndex ? Color(hex: 0xFAF8F4) : Color.white.opacity(0.34))
                                        .frame(width: idx == safeHeroIndex ? 16 : 5, height: 4.5)
                                        .animation(KinoTheme.Motion.snappy, value: safeHeroIndex)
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

    // MARK: - 2.35-Column Horizontal Gallery Shelf Rows

    private func itemsForShelf(_ shelf: DiscoverShelfKind) -> [DiscoverItem] {
        discover.shelfItems[shelf] ?? []
    }

    private func shelfRow(shelf: DiscoverShelfKind, items: [DiscoverItem], hPad: CGFloat) -> some View {
        let shelfSpacing: CGFloat = 11
        let visibleAfterLeftPad = max(280, viewportWidth - hPad)
        // 2.35-column gallery rhythm on compact iPhone so 2 full cards + ~0.35 edge of 3rd card peek cleanly,
        // giving ~146-160pt width for 11-13 Chinese characters without truncation.
        let posterCardWidth: CGFloat = isRegularLayout
            ? max(148, min(186, (visibleAfterLeftPad - hPad - shelfSpacing * 3.35) / 4.35))
            : max(134, (visibleAfterLeftPad - shelfSpacing * 2.35) / 2.35)
        let wideWidth: CGFloat = isRegularLayout ? 276 : min(252, max(226, viewportWidth * 0.64))
        let style = shelf.cardStyle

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
                        .font(EditorialTypography.serifTitle(size: 19.5, weight: .bold))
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
                LazyHStack(alignment: .top, spacing: style == .wideBackdrop ? 13 : shelfSpacing) {
                    ForEach(Array(items.prefix(20).enumerated()), id: \.element.id) { idx, item in
                        Button {
                            KinoHaptics.shared.tap()
                            navPath.append(.detail(item))
                        } label: {
                            switch style {
                            case .wideBackdrop:
                                shelfWideBackdropCard(item: item, width: wideWidth)
                            case .rankedPoster:
                                shelfPosterCard(item: item, width: posterCardWidth, isTodayAnime: false, rank: idx + 1)
                            case .poster:
                                shelfPosterCard(item: item, width: posterCardWidth, isTodayAnime: shelf == .todayAnime, rank: nil)
                            }
                        }
                        .buttonStyle(KinoPressButtonStyle(scale: 0.97, triggerHaptic: false))
                    }
                }
                .padding(.horizontal, hPad)
            }
        }
    }

    private func shelfPosterCard(item: DiscoverItem, width: CGFloat, isTodayAnime: Bool, rank: Int? = nil) -> some View {
        let primaryRating = DiscoverRatingValue.compact(from: item.ratings).first
        let posterHeight = width * 1.48

        return VStack(alignment: .leading, spacing: 7) {
            ZStack(alignment: .topLeading) {
                if !item.posterURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    KinoPosterImage(
                        urlString: item.posterURL,
                        cornerRadius: 12,
                        placeholderIcon: item.mediaType == .anime ? "sparkles.tv" : "film",
                        maxPixelSize: 440,
                        showBorder: false
                    )
                    .frame(width: width, height: posterHeight)
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(EditorialPalette.innerStroke(for: glassTheme), lineWidth: 0.5)
                            .allowsHitTesting(false)
                    }
                } else {
                    EditorialGrainPlaceholder(
                        theme: glassTheme,
                        icon: item.mediaType == .anime ? "sparkles.tv" : "film",
                        cornerRadius: 12
                    )
                    .frame(width: width, height: posterHeight)
                }

                // Zero occlusion for anime airing badges — `即将播出` lives neatly below the title.
                if let rank {
                    Text(String(format: "%02d", rank))
                        .font(EditorialTypography.monoMeta(size: 10.5, weight: .bold))
                        .foregroundStyle(Color(hex: 0xFAF8F4))
                        .padding(.horizontal, 6.5)
                        .padding(.vertical, 3)
                        .background(
                            rank == 1 ? accentColor.opacity(0.92) : Color(hex: 0x141210, opacity: 0.68),
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5)
                        }
                        .padding(7)
                }
            }
            .shadow(
                color: EditorialPalette.ambientShadow(for: glassTheme),
                radius: glassTheme == .daylight ? 8 : 10,
                x: 0,
                y: 4
            )

            Text(item.title)
                .font(.system(size: 13, weight: .medium))
                .tracking(-0.15)
                .foregroundStyle(primaryInk)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)

            // Refined micro-dot airing caption or quiet monochrome rating line
            if isTodayAnime && item.isAiringSoon {
                HStack(spacing: 4.5) {
                    Circle()
                        .fill(accentColor)
                        .frame(width: 5, height: 5)
                    Text("即将播出")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(accentColor)
                    if let rating = primaryRating {
                        Text("·")
                            .font(.system(size: 10.5))
                            .foregroundStyle(tertiaryInk)
                        Text(rating.score)
                            .font(EditorialTypography.monoMeta(size: 11, weight: .semibold))
                            .foregroundStyle(secondaryInk)
                    } else if let airTime = item.airTimeLabel, !airTime.isEmpty {
                        Text("·")
                            .font(.system(size: 10.5))
                            .foregroundStyle(tertiaryInk)
                        Text(airTime)
                            .font(EditorialTypography.monoMeta(size: 10.5, weight: .medium))
                            .foregroundStyle(secondaryInk)
                    }
                }
                .lineLimit(1)
            } else {
                HStack(spacing: 4.5) {
                    let fact = item.airTimeLabel?.isEmpty == false
                        ? item.airTimeLabel!
                        : (item.year.map(String.init) ?? item.genres.first ?? "")
                    if !fact.isEmpty {
                        Text(fact)
                            .font(EditorialTypography.monoMeta(size: 10.5, weight: .medium))
                            .foregroundStyle(secondaryInk)
                            .lineLimit(1)
                    }
                    if let rating = primaryRating {
                        if !fact.isEmpty {
                            Text("·")
                                .font(.system(size: 10.5))
                                .foregroundStyle(tertiaryInk)
                        }
                        Text("\(EditorialMonochromeRatingBadge.shortLabel(for: rating.site)) \(rating.score)")
                            .font(EditorialTypography.monoMeta(size: 10.5, weight: .semibold))
                            .foregroundStyle(primaryInk.opacity(0.76))
                            .lineLimit(1)
                    }
                }
            }
        }
        .frame(width: width, alignment: .leading)
    }

    private func shelfWideBackdropCard(item: DiscoverItem, width: CGFloat) -> some View {
        let height = width * 9.0 / 16.0
        let primaryRating = DiscoverRatingValue.compact(from: item.ratings).first

        return VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .bottomLeading) {
                if !item.heroArtworkURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    KinoPosterImage(
                        urlString: item.heroArtworkURL,
                        cornerRadius: 14,
                        placeholderIcon: "film",
                        maxPixelSize: 560,
                        showBorder: false
                    )
                    .frame(width: width, height: height)
                } else {
                    EditorialGrainPlaceholder(
                        theme: glassTheme,
                        icon: "film",
                        cornerRadius: 14,
                        showBorder: false
                    )
                    .frame(width: width, height: height)
                }

                LinearGradient(
                    stops: [
                        .init(color: Color.clear, location: 0.32),
                        .init(color: Color(hex: 0x0F0E0D, opacity: 0.80), location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .allowsHitTesting(false)

                HStack(alignment: .bottom, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(Color(hex: 0xFAF8F4))
                            .lineLimit(1)

                        let meta = item.compactFacts.joined(separator: " · ")
                        if !meta.isEmpty {
                            Text(meta)
                                .font(EditorialTypography.monoMeta(size: 10, weight: .medium))
                                .foregroundStyle(Color.white.opacity(0.76))
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 4)

                    if let rating = primaryRating {
                        EditorialMonochromeRatingBadge(
                            value: rating,
                            theme: glassTheme,
                            onPicture: true,
                            fontSize: 9.5
                        )
                    }
                }
                .padding(.horizontal, 11)
                .padding(.bottom, 9)
            }
            .frame(width: width, height: height)
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(EditorialPalette.innerStroke(for: glassTheme), lineWidth: 0.5)
                    .allowsHitTesting(false)
            }
            .shadow(
                color: EditorialPalette.ambientShadow(for: glassTheme),
                radius: glassTheme == .daylight ? 8 : 10,
                x: 0,
                y: 4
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
