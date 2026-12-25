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
        case hub(StreamingBrandHub)
        case collection(EditorialCuratedCollection)
    }

    @State private var navPath: [Route] = []
    @State private var viewportSize: CGSize = CGSize(width: 393, height: 852)
    @State private var selectedHeroIndex: Int = 0
    @State private var heroAmbientPaint: KinoCoverPaint?
    @State private var heroPresearchTask: Task<Void, Never>?
    @Namespace private var channelPillNS

    @State private var selectedChannel: DiscoverChannelTab = .featured
    @State private var activeMediaFilter: DiscoverMediaType? = nil
    @State private var showCatalogFilterMatrix: Bool = false
    @State private var catalogFilter: DiscoverCatalogFilter = DiscoverCatalogFilter()
    @State private var filteredCatalogItems: [DiscoverItem] = []
    @State private var filteredCatalogPage: Int = 1
    @State private var isLoadingFilteredCatalog: Bool = false
    @State private var hasMoreFilteredCatalog: Bool = true

    @State private var showingFilterSheet: Bool = false
    @State private var showingSearchSheet: Bool = false
    @State private var showingLayoutEditor: Bool = false
    @State private var showingTokenConfig: Bool = false

    private var profile: DiscoverLayoutProfile {
        DiscoverLayoutProfile.resolve(
            width: viewportSize.width,
            height: viewportSize.height,
            isRegular: horizontalSizeClass == .regular
        )
    }

    private var viewportWidth: CGFloat { profile.viewportWidth }
    private var isRegularLayout: Bool { profile.tier == .tablet || profile.tier == .tabletWide }
    private var heroCardHeight: CGFloat { profile.heroHeight }

    private var heroCandidates: [DiscoverItem] {
        let base = discover.heroItems
        if let filter = selectedChannel.filterMediaType ?? activeMediaFilter {
            let filtered = base.filter { $0.mediaType == filter }
            return filtered.isEmpty ? base : filtered
        }
        return base
    }

    private var primaryInk: Color { EditorialPalette.primaryInk(for: glassTheme) }
    private var secondaryInk: Color { EditorialPalette.secondaryInk(for: glassTheme) }
    private var tertiaryInk: Color { EditorialPalette.tertiaryInk(for: glassTheme) }
    private var accentColor: Color { EditorialPalette.accent(for: glassTheme, palette: accentPalette) }
    private var cardSurface: Color { EditorialPalette.cardSurface(for: glassTheme) }
    private var cardStroke: Color { EditorialPalette.hairline(for: glassTheme) }

    private var issueDateLabel: String {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "zh_CN")
        fmt.dateFormat = "M月d日 · EEEE"
        return fmt.string(from: Date())
    }

    private var visibleShelves: [DiscoverShelfKind] {
        let hasTMDB = !container.tmdbToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return container.discoverLayout.visibleShelves.filter { shelf in
            if !shelf.matches(channel: selectedChannel) {
                return false
            }
            if let filter = activeMediaFilter, selectedChannel == .featured, !shelf.matches(filter: filter) {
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
            let hPad = profile.horizontalPadding
            let activeShelves = visibleShelves.compactMap { shelf -> (DiscoverShelfKind, [DiscoverItem])? in
                let items = itemsForShelf(shelf)
                return items.isEmpty ? nil : (shelf, items)
            }

            ZStack(alignment: .top) {
                // Dual-realm editorial canvas — fills edge-to-edge cleanly behind status bar.
                EditorialPalette.canvas(for: glassTheme)
                    .ignoresSafeArea()

                // Ambient top glow tinted subtly by the focused Hero poster's dominant color
                RadialGradient(
                    colors: [
                        (heroAmbientPaint?.color ?? (glassTheme == .daylight ? accentColor : EditorialPalette.darkElevatedHexColor))
                            .opacity(glassTheme == .daylight ? 0.14 : 0.32),
                        Color.clear
                    ],
                    center: UnitPoint(x: 0.5, y: 0.0),
                    startRadius: 16,
                    endRadius: 380
                )
                .frame(height: 320)
                .ignoresSafeArea(edges: .top)
                .allowsHitTesting(false)
                .animation(KinoTheme.Motion.ambient, value: heroAmbientPaint?.red)

                ScrollView(showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                        // Masthead scrolls away naturally (hidden in compact phone landscape for max content room)
                        if profile.tier != .phoneLandscape {
                            editorialMasthead(hPad: hPad)
                        }

                        Section {
                            // Expandable multi-dimensional live catalog filter matrix (Movie / Series / Anime)
                            if selectedChannel.supportsCatalogFilter && showCatalogFilterMatrix {
                                DiscoverCatalogFilterMatrix(
                                    mediaType: selectedChannel.filterMediaType ?? .movie,
                                    filter: $catalogFilter,
                                    glassTheme: glassTheme,
                                    accentColor: accentColor,
                                    horizontalPadding: hPad
                                )
                                .padding(.top, 10)
                                .padding(.bottom, 16)
                                .transition(.opacity.combined(with: .move(edge: .top)))
                            }

                            if selectedChannel.supportsCatalogFilter && !catalogFilter.isDefault {
                                filteredCatalogResultsSection(hPad: hPad)
                                    .padding(.bottom, 28)
                            } else {
                                // Hero showcase (TabletWide 21:9 Cinema Banner + Up-Next vs Carousel)
                                insetHeroSection(hPad: hPad)
                                    .padding(.top, 12)
                                    .padding(.bottom, KinoTheme.Spacing.sectionGap)

                                // 9 Streaming Brand Hubs on Featured & Rankings
                                if selectedChannel == .featured || selectedChannel == .rankings {
                                    DiscoverStreamingHubStrip(
                                        profile: profile,
                                        glassTheme: glassTheme,
                                        accentColor: accentColor
                                    ) { hub in
                                        navPath.append(.hub(hub))
                                    }
                                    .padding(.bottom, KinoTheme.Spacing.sectionGap)
                                }

                                if discover.isLoading && discover.shelfItems.isEmpty {
                                    loadingPlaceholderSection
                                        .padding(.bottom, 20)
                                } else if let err = discover.lastError, discover.shelfItems.isEmpty {
                                    errorPlaceholderSection(err)
                                        .padding(.bottom, 20)
                                }

                                ForEach(Array(activeShelves.enumerated()), id: \.element.0.id) { shelfIdx, entry in
                                    shelfRow(shelf: entry.0, items: entry.1, hPad: hPad)
                                        .padding(.bottom, KinoTheme.Spacing.sectionGap)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .onAppear {
                                            prefetchUpcomingShelves(after: shelfIdx, in: activeShelves)
                                        }

                                    // Inject Editorial Curated Collections after the 2nd shelf in Featured/Rankings
                                    if (selectedChannel == .featured || selectedChannel == .rankings) && shelfIdx == min(1, activeShelves.count - 1) {
                                        DiscoverCuratedCollectionsSection(
                                            profile: profile,
                                            glassTheme: glassTheme
                                        ) { col in
                                            navPath.append(.collection(col))
                                        }
                                        .padding(.bottom, KinoTheme.Spacing.sectionGap)
                                    }
                                }
                            }

                            footerControlsSection
                                .padding(.horizontal, hPad)
                                .kinoDockClearance(sidebar: 36, extra: 8)
                                .frame(maxWidth: .infinity)
                        } header: {
                            stickyChannelBar(hPad: hPad)
                        }
                    }
                    .frame(maxWidth: profile.maxContentWidth, alignment: .leading)
                    .frame(maxWidth: .infinity)
                }
                .refreshable {
                    await Task { @MainActor in
                        KinoHaptics.shared.soft()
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
            .kinoPageEntrance(offsetY: 8)
            .readViewportSize($viewportSize)
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .detail(let item):
                    DiscoverDetailView(item: item)
                case .calendar(let mode):
                    DiscoverCalendarView(initialMode: mode)
                case .seeAll(let shelf):
                    DiscoverShelfSeeAllView(
                        shelf: shelf,
                        initialItems: itemsForShelf(shelf),
                        onSelect: { item in navPath.append(.detail(item)) }
                    )
                case .hub(let hub):
                    DiscoverHubOrCollectionView(mode: .hub(hub)) { item in
                        navPath.append(.detail(item))
                    }
                case .collection(let col):
                    DiscoverHubOrCollectionView(mode: .collection(col)) { item in
                        navPath.append(.detail(item))
                    }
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
            .onChange(of: selectedChannel) { newChannel in
                selectedHeroIndex = 0
                catalogFilter = DiscoverCatalogFilter()
                filteredCatalogItems = []
                if !newChannel.supportsCatalogFilter {
                    showCatalogFilterMatrix = false
                }
            }
            .onChange(of: catalogFilter) { _ in
                if selectedChannel.supportsCatalogFilter && !catalogFilter.isDefault {
                    Task { await loadFilteredCatalog(reset: true) }
                } else {
                    filteredCatalogItems = []
                }
            }
            .onChange(of: activeMediaFilter) { _ in
                selectedHeroIndex = 0
            }
            .task(id: "\(selectedHeroIndex)-\(heroCandidates.first?.id ?? "")-\(isTabActive)") {
                guard isTabActive, heroCandidates.indices.contains(selectedHeroIndex) else { return }
                let focused = heroCandidates[selectedHeroIndex]
                // 1. Update ambient top glow from focused hero artwork
                if !focused.heroArtworkURL.isEmpty {
                    if let paint = await KinoCoverPainter.shared.paint(for: focused.heroArtworkURL), !Task.isCancelled {
                        heroAmbientPaint = paint
                    }
                }
                // 2. Silent 0.6s-dwell background pre-search of top 4 VOD sources for instant detail playback
                heroPresearchTask?.cancel()
                heroPresearchTask = Task {
                    try? await Task.sleep(nanoseconds: 600_000_000)
                    guard !Task.isCancelled else { return }
                    let sites = Array(container.store.mergedSites(includeHidden: false).prefix(8))
                    guard !sites.isEmpty else { return }
                    let excluded = Set(container.store.document.searchPrefs.excludedSiteIds)
                        .union(container.searchAggregator.excludedSourceIds)
                    _ = await container.vodSourceAggregator.discoverSourcesForTitle(
                        title: focused.title,
                        originalTitle: focused.originalTitle,
                        year: focused.year,
                        season: nil,
                        allSites: sites,
                        excludedSourceIds: excluded,
                        totalBudgetSeconds: 3.2,
                        perSiteTimeoutSeconds: 2.5,
                        earlyStopMatchCount: 4,
                        onUpdate: { _ in }
                    )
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
            .onChange(of: isTabActive) { active in
                if !active {
                    heroPresearchTask?.cancel()
                } else if discover.shelfItems.isEmpty && !discover.isLoading {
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

    // MARK: - Editorial Masthead (Scrollable) + Pinned 6-Channel Bar

    private func editorialMasthead(hPad: CGFloat) -> some View {
        HStack(alignment: .bottom, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(issueDateLabel)
                    .font(EditorialTypography.monoMeta(size: 10.5, weight: .semibold))
                    .foregroundStyle(secondaryInk)
                Text("发现")
                    .font(EditorialTypography.serifTitle(size: profile.headerTitleSize, weight: .bold))
                    .foregroundStyle(primaryInk)
                    .tracking(0.4)
            }

            Spacer()

            HStack(spacing: 8) {
                if selectedChannel.supportsCatalogFilter {
                    editorialIconButton(
                        systemName: "slider.horizontal.3",
                        showsActiveDot: !catalogFilter.isDefault || showCatalogFilterMatrix,
                        accessibilityLabel: "展开片库筛选"
                    ) {
                        withAnimation(KinoTheme.Motion.reveal) {
                            showCatalogFilterMatrix.toggle()
                        }
                    }
                }

                editorialIconButton(
                    systemName: "magnifyingglass",
                    accessibilityLabel: "搜索片库"
                ) {
                    showingSearchSheet = true
                }

                editorialIconButton(
                    systemName: "line.3.horizontal.decrease",
                    showsActiveDot: activeMediaFilter != nil,
                    accessibilityLabel: "发现与 TMDB 设置"
                ) {
                    showingFilterSheet = true
                }
            }
        }
        .padding(.horizontal, hPad)
        .padding(.top, isRegularLayout ? 14 : 6)
        .padding(.bottom, 8)
    }

    private func stickyChannelBar(hPad: CGFloat) -> some View {
        HStack(spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(DiscoverChannelTab.allCases) { channel in
                        let isSelected = selectedChannel == channel
                        let activeFill = glassTheme == .daylight ? Color(hex: 0x1F1C19) : Color(hex: 0xF4F0E8)
                        let activeInk = glassTheme == .daylight ? Color(hex: 0xFAF8F4) : Color(hex: 0x1A1816)

                        Button {
                            KinoHaptics.shared.selection()
                            withAnimation(KinoTheme.Motion.glide) {
                                selectedChannel = channel
                            }
                        } label: {
                            Text(channel.title)
                                .font(.system(size: 13.5, weight: isSelected ? .semibold : .medium))
                                .foregroundStyle(isSelected ? activeInk : secondaryInk)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 6.5)
                                .background {
                                    if isSelected {
                                        Capsule(style: .continuous)
                                            .fill(activeFill)
                                            .matchedGeometryEffect(id: "discoverChannelPill", in: channelPillNS)
                                    } else {
                                        Capsule(style: .continuous)
                                            .fill(cardSurface.opacity(glassTheme == .daylight ? 0.78 : 0.56))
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
                .padding(.horizontal, hPad)
            }
        }
        .padding(.vertical, 8)
        .background(EditorialPalette.canvas(for: glassTheme).opacity(0.92))
        .overlay(alignment: .bottom) {
            Rectangle().fill(cardStroke.opacity(0.6)).frame(height: 0.5)
        }
    }

    private func filteredCatalogResultsSection(hPad: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("片库筛选结果")
                    .font(EditorialTypography.serifTitle(size: profile.shelfTitleSize, weight: .bold))
                    .foregroundStyle(primaryInk)
                if !filteredCatalogItems.isEmpty {
                    Text("\(filteredCatalogItems.count) 部")
                        .font(EditorialTypography.monoMeta(size: 11, weight: .semibold))
                        .foregroundStyle(secondaryInk)
                }
                Spacer()
            }
            .padding(.horizontal, hPad)

            if isLoadingFilteredCatalog && filteredCatalogItems.isEmpty {
                LazyVGrid(columns: KinoLayoutMetrics.gridColumns(count: profile.seeAllGridColumns, spacing: 12), spacing: 16) {
                    ForEach(0..<9, id: \.self) { _ in
                        KinoPosterSkeletonCard(width: profile.posterCardWidth)
                    }
                }
                .padding(.horizontal, hPad)
            } else if filteredCatalogItems.isEmpty {
                KinoEmptyState(
                    systemImage: "film",
                    title: "没有符合该组合的影片",
                    subtitle: "尝试放宽地区或年代筛选条件",
                    actionTitle: "重置筛选"
                ) {
                    withAnimation(KinoTheme.Motion.control) {
                        catalogFilter = DiscoverCatalogFilter()
                    }
                }
            } else {
                LazyVGrid(columns: KinoLayoutMetrics.gridColumns(count: profile.seeAllGridColumns, spacing: 12), spacing: 16) {
                    ForEach(Array(filteredCatalogItems.enumerated()), id: \.element.id) { idx, item in
                        Button {
                            KinoHaptics.shared.tap()
                            navPath.append(.detail(item))
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                KinoPosterImage(
                                    urlString: item.posterURL,
                                    cornerRadius: 12,
                                    placeholderIcon: "film",
                                    maxPixelSize: 400,
                                    fallbackTitle: item.title
                                )
                                .aspectRatio(2 / 3, contentMode: .fit)
                                Text(item.title)
                                    .font(.system(size: profile.posterTitleSize, weight: .medium))
                                    .foregroundStyle(primaryInk)
                                    .lineLimit(2)
                                    .frame(minHeight: 34, alignment: .topLeading)
                                KinoCardFactsLine(
                                    facts: item.compactFacts,
                                    values: DiscoverRatingValue.compact(from: item.ratings),
                                    size: 10.5,
                                    factsColor: secondaryInk,
                                    badgeColor: accentColor
                                )
                            }
                        }
                        .buttonStyle(KinoPressButtonStyle(scale: 0.97, triggerHaptic: false))
                        .onAppear {
                            if idx >= filteredCatalogItems.count - 4 && hasMoreFilteredCatalog && !isLoadingFilteredCatalog {
                                Task { await loadFilteredCatalog(reset: false) }
                            }
                        }
                    }
                }
                .padding(.horizontal, hPad)

                if isLoadingFilteredCatalog {
                    HStack { Spacer(); KinoIrisLoader(size: 18); Spacer() }.padding(.vertical, 12)
                }
            }
        }
    }

    private func loadFilteredCatalog(reset: Bool) async {
        guard !isLoadingFilteredCatalog else { return }
        isLoadingFilteredCatalog = true
        defer { isLoadingFilteredCatalog = false }
        let targetPage = reset ? 1 : filteredCatalogPage
        let media = selectedChannel.filterMediaType ?? .movie
        let fetched = await discover.exploreCatalog(
            mediaType: media,
            filter: catalogFilter,
            page: targetPage,
            tmdbToken: container.tmdbToken,
            baseURL: container.tmdbCustomBaseURL,
            imageBaseURL: container.tmdbCustomImageBaseURL
        )
        if reset {
            filteredCatalogItems = fetched
            hasMoreFilteredCatalog = fetched.count >= 10
            filteredCatalogPage = 2
        } else {
            let existing = Set(filteredCatalogItems.map(\.id))
            let fresh = fetched.filter { !existing.contains($0.id) }
            filteredCatalogItems.append(contentsOf: fresh)
            if fresh.isEmpty || fetched.count < 10 {
                hasMoreFilteredCatalog = false
            } else {
                filteredCatalogPage = targetPage + 1
            }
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

    // MARK: - Responsive Cinema Hero Stage (TabletWide 21:9 Banner vs Phone/Tablet Carousel)

    private func insetHeroSection(hPad: CGFloat) -> some View {
        let cardHeight = heroCardHeight
        let cornerRadius: CGFloat = 24

        return Group {
            if !heroCandidates.isEmpty {
                if profile.isCinematicBannerHero {
                    DiscoverTabletHeroBannerStage(
                        items: heroCandidates,
                        selectedIndex: $selectedHeroIndex,
                        profile: profile,
                        glassTheme: glassTheme,
                        accentColor: accentColor,
                        isWatchlisted: { container.store.isInDiscoverWatchlist(id: $0.id) },
                        onSelect: { item in navPath.append(.detail(item)) },
                        onToggleWatchlist: { item in _ = container.store.toggleDiscoverWatchlist(item) }
                    )
                } else {
                    DiscoverCinemaHeroCarousel(
                        items: heroCandidates,
                        selectedIndex: $selectedHeroIndex,
                        viewportWidth: viewportWidth,
                        isRegularLayout: isRegularLayout,
                        glassTheme: glassTheme,
                        accentColor: accentColor,
                        profile: profile,
                        isWatchlisted: { container.store.isInDiscoverWatchlist(id: $0.id) },
                        onToggleWatchlist: { item in _ = container.store.toggleDiscoverWatchlist(item) },
                        onSelect: { item in
                            navPath.append(.detail(item))
                        }
                    )
                }
            } else if discover.isLoading {
                KinoSkeletonBlock(cornerRadius: cornerRadius)
                    .frame(height: cardHeight)
                    .padding(.horizontal, hPad)
            } else {
                KinoEmptyState(
                    systemImage: "wifi.exclamationmark",
                    title: discover.lastError ?? "片单暂未加载",
                    subtitle: "检查网络连接后点击下方按钮重新策展",
                    actionTitle: "重新加载"
                ) {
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

    @ViewBuilder
    private func shelfRow(shelf: DiscoverShelfKind, items: [DiscoverItem], hPad: CGFloat) -> some View {
        let style = shelf.cardStyle
        let isRanked = style == .rankedPoster || shelf == .tmdbTrending

        if isRanked && profile.usesRankedMatrix && items.count >= 6 {
            DiscoverRankedMatrixShelf(
                shelf: shelf,
                items: items,
                profile: profile,
                glassTheme: glassTheme,
                accentColor: accentColor,
                onSelect: { item in navPath.append(.detail(item)) },
                onSeeAll: {
                    KinoHaptics.shared.tap()
                    navPath.append(.seeAll(shelf))
                }
            )
        } else {
            let shelfSpacing = profile.shelfSpacing
            let posterCardWidth = profile.posterCardWidth
            let timelineWidth = profile.animeCardWidth
            let wideWidth = profile.wideCardWidth

            VStack(alignment: .leading, spacing: KinoTheme.Spacing.shelfHeaderToContent) {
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
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(shelf.title)
                            .font(EditorialTypography.serifTitle(size: profile.shelfTitleSize, weight: .bold))
                            .foregroundStyle(primaryInk)
                        Text("\(items.count)")
                            .font(EditorialTypography.monoMeta(size: 10.5, weight: .medium))
                            .foregroundStyle(tertiaryInk)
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
                    LazyHStack(alignment: .top, spacing: (shelf == .todayAnime || style == .wideBackdrop) ? max(12, shelfSpacing) : shelfSpacing) {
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
                            .kinoStaggeredReveal(index: idx)
                        }
                    }
                    .padding(.horizontal, hPad)
                }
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

// MARK: - Infinite-Scroll See All Grid View (Top 250 & All Shelves Full Pagination)

private struct DiscoverShelfSeeAllView: View {
    @Environment(\.kinoGlassTheme) private var rawGlassTheme
    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var container: AppContainer
    @EnvironmentObject private var discover: DiscoverCatalogService
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.kinoAccentPalette) private var accentPalette

    let shelf: DiscoverShelfKind
    let initialItems: [DiscoverItem]
    let onSelect: (DiscoverItem) -> Void

    @State private var items: [DiscoverItem] = []
    @State private var nextPage: Int = 2
    @State private var isLoadingMore: Bool = false
    @State private var hasMorePages: Bool = true
    @State private var viewportSize: CGSize = CGSize(width: 393, height: 852)
    @State private var heroPaint: KinoCoverPaint?
    @State private var didTrackPush: Bool = false

    private var glassTheme: KinoGlassTheme { rawGlassTheme.resolved(for: colorScheme) }
    private var profile: DiscoverLayoutProfile {
        DiscoverLayoutProfile.resolve(width: viewportSize.width, height: viewportSize.height, isRegular: horizontalSizeClass == .regular)
    }

    private var gridColumns: [GridItem] {
        KinoLayoutMetrics.gridColumns(count: profile.seeAllGridColumns, spacing: 12)
    }

    var body: some View {
        let primaryInk = KinoPaintStyle.primaryInk(heroPaint, glassTheme)
        let secondaryInk = KinoPaintStyle.secondaryInk(heroPaint, glassTheme)
        let displayItems = items.isEmpty ? initialItems : items

        ZStack {
            (KinoPaintStyle.canvas(heroPaint, glassTheme))
                .ignoresSafeArea()

            ScrollView(showsIndicators: false) {
                VStack(spacing: 16) {
                    LazyVGrid(columns: gridColumns, spacing: 16) {
                        ForEach(Array(displayItems.enumerated()), id: \.element.id) { idx, item in
                            Button {
                                KinoHaptics.shared.tap()
                                onSelect(item)
                            } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    ZStack(alignment: .topLeading) {
                                        KinoPosterImage(
                                            urlString: item.posterURL,
                                            cornerRadius: 12,
                                            placeholderIcon: "film",
                                            maxPixelSize: 400,
                                            fallbackTitle: item.title
                                        )
                                        .aspectRatio(2 / 3, contentMode: .fit)

                                        if shelf == .doubanTop250 || shelf.cardStyle == .rankedPoster {
                                            Text("#\(idx + 1)")
                                                .font(EditorialTypography.monoMeta(size: 10, weight: .bold))
                                                .foregroundStyle(Color(hex: 0xFAF6EE))
                                                .padding(.horizontal, 6.5)
                                                .padding(.vertical, 2.5)
                                                .background(
                                                    (idx < 3 ? accentPalette.primary : Color.black.opacity(0.65)),
                                                    in: Capsule()
                                                )
                                                .padding(6)
                                        }
                                    }

                                    Text(item.title)
                                        .font(.system(size: profile.posterTitleSize, weight: .medium))
                                        .foregroundStyle(primaryInk)
                                        .lineLimit(2)
                                        .frame(minHeight: 34, alignment: .topLeading)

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
                            .onAppear {
                                if idx >= displayItems.count - 5 && hasMorePages && !isLoadingMore {
                                    Task { await loadNextPage() }
                                }
                            }
                        }
                    }

                    if isLoadingMore {
                        HStack(spacing: 8) {
                            KinoIrisLoader(size: 18)
                            Text("正在加载更多…")
                                .font(KinoTheme.Typography.meta)
                                .foregroundStyle(secondaryInk)
                        }
                        .padding(.vertical, 12)
                    } else if !hasMorePages && displayItems.count > 20 {
                        Text("已全部呈现 · 共 \(displayItems.count) 部")
                            .font(EditorialTypography.monoMeta(size: 11))
                            .foregroundStyle(secondaryInk)
                            .padding(.vertical, 10)
                    }
                }
                .frame(maxWidth: profile.maxContentWidth)
                .padding(.horizontal, profile.horizontalPadding)
                .padding(.top, 12)
                .padding(.bottom, 48)
                .frame(maxWidth: .infinity)
            }
            .readViewportSize($viewportSize)
        }
        .navigationTitle(shelf.title)
        .navigationBarTitleDisplayMode(.inline)
        .kinoRestoreNavigationPop()
        .task(id: initialItems.first?.posterURL ?? "") {
            if items.isEmpty {
                items = initialItems
            }
            if let url = initialItems.first?.posterURL, !url.isEmpty {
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

    private func loadNextPage() async {
        guard !isLoadingMore, hasMorePages else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        let fetched = await discover.fetchCatalogPage(
            shelf: shelf,
            page: nextPage,
            tmdbToken: container.tmdbToken,
            baseURL: container.tmdbCustomBaseURL,
            imageBaseURL: container.tmdbCustomImageBaseURL
        )
        let current = items.isEmpty ? initialItems : items
        let existing = Set(current.map(\.id))
        let fresh = fetched.filter { !existing.contains($0.id) }
        if fresh.isEmpty {
            hasMorePages = false
        } else {
            items = current + fresh
            nextPage += 1
            if nextPage > 14 { hasMorePages = false } // Cap at ~280 items (covers full Top 250)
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
