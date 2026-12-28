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
    var popToRootTrigger: Int = 0

    var body: some View {
        // Read the post-sidebar proposal on the first frame, including mode restoration.
        GeometryReader { viewport in
            DiscoverContent(popToRootTrigger: popToRootTrigger, viewportSize: viewport.size)
                .frame(width: viewport.size.width, height: viewport.size.height)
        }
    }
}

private struct DiscoverContent: View {
    @Environment(\.kinoGlassTheme) private var rawGlassTheme
    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var container: AppContainer
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
    let viewportSize: CGSize
    @State private var selectedHeroIndex: Int = 0
    @State private var heroVisible = true
    @State private var heroAmbientPaint: KinoCoverPaint?
    @Environment(\.scenePhase) private var scenePhase
    @State private var filterRequestID = UUID()
    @State private var displayedFilter: DiscoverCatalogFilter?

    private var focusedHero: DiscoverItem? {
        guard heroVisible, scenePhase == .active, isTabActive, navPath.isEmpty, catalogFilter.isDefault,
              !showingWatchlist, !showingSearchSheet, !showingFilterSheet, !showingLayoutEditor, !showingTokenConfig,
              container.activePlaybackRequest == nil else { return nil }
        let candidates = heroCandidates
        return candidates.indices.contains(selectedHeroIndex) ? candidates[selectedHeroIndex] : nil
    }
    @Namespace private var channelPillNS

    @State private var selectedChannel: DiscoverChannelTab = .featured
    @State private var showCatalogFilterMatrix: Bool = false
    @State private var catalogFilter: DiscoverCatalogFilter = DiscoverCatalogFilter()
    @State private var filteredCatalogItems: [DiscoverItem] = []
    @State private var filteredCatalogPage: Int = 1
    @State private var isLoadingFilteredCatalog: Bool = false
    @State private var hasMoreFilteredCatalog: Bool = true

    @State private var showingFilterSheet: Bool = false
    @State private var showingWatchlist = false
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
        if let filter = selectedChannel.filterMediaType {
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

    private static let issueDateFormatter: DateFormatter = {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "zh_CN")
        fmt.dateFormat = "M月d日 · EEEE"
        return fmt
    }()

    private var issueDateLabel: String { Self.issueDateFormatter.string(from: Date()) }

    private var visibleShelves: [DiscoverShelfKind] {
        let hasTMDB = !container.tmdbToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return container.discoverLayout.visibleShelves.filter { shelf in
            if !shelf.matches(channel: selectedChannel) {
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
                .animation(reduceMotion ? nil : KinoTheme.Motion.ambient, value: heroAmbientPaint?.red)

                ScrollView(showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if profile.tier == .phoneLandscape && viewportWidth >= 540 {
                            HStack(spacing: 14) {
                                channelSegmentRail(hPad: 0)
                                mastheadActions
                            }
                            .padding(.horizontal, hPad)
                            .padding(.vertical, 8)
                        } else {
                            editorialMasthead(hPad: hPad)
                            channelSegmentRail(hPad: hPad)
                        }

                        // Expandable multi-dimensional live catalog filter matrix (Movie / Series / Anime)
                        if selectedChannel.supportsCatalogFilter && showCatalogFilterMatrix {
                            DiscoverCatalogFilterMatrix(
                                mediaType: selectedChannel.filterMediaType ?? .movie,
                                filter: $catalogFilter,
                                glassTheme: glassTheme,
                                accentColor: accentColor,
                                horizontalPadding: hPad
                            )
                            .padding(.top, 4)
                            .padding(.bottom, 16)
                            .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: -8)))
                        }

                        if selectedChannel.supportsCatalogFilter && !catalogFilter.isDefault {
                            filteredCatalogResultsSection(hPad: hPad)
                                .padding(.bottom, 28)
                        } else {
                            // Symmetrical Cinema Hero Stage (TabletWide 21:9 Banner vs Full-Inset Poster Frame)
                            insetHeroSection(hPad: hPad)
                                .modifier(KinoArtworkMotionPolicy(visible: focusedHero != nil))
                                .background {
                                    GeometryReader { proxy in
                                        let frame = proxy.frame(in: .named("discoverViewport"))
                                        let visible = frame.maxY > 64 && frame.minY < viewportSize.height - 64
                                        Color.clear
                                            .onAppear { heroVisible = visible }
                                            .onChange(of: visible) { heroVisible = $0 }
                                    }
                                }
                                .padding(.top, 6)
                                .padding(.bottom, KinoTheme.Spacing.sectionGap)

                            // 9 Streaming Brand Hubs in a symmetrical 3x3 architectural plaque matrix
                            if selectedChannel == .featured {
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
                            } else if activeShelves.isEmpty && !discover.isLoading {
                                errorPlaceholderSection(discover.lastError ?? "当前频道暂无片单，请刷新或调整发现页布局")
                                    .padding(.bottom, 20)
                            }

                            ForEach(Array(activeShelves.enumerated()), id: \.element.0.id) { shelfIdx, entry in
                                shelfRow(shelf: entry.0, items: entry.1, hPad: hPad)
                                    .padding(.bottom, KinoTheme.Spacing.sectionGap)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .onAppear {
                                        prefetchUpcomingShelves(after: shelfIdx, in: activeShelves)
                                    }

                                // Inject Symmetrical Editorial Curated Folios after the 2nd shelf in Featured
                                if selectedChannel == .featured && shelfIdx == min(1, activeShelves.count - 1) {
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
                    }
                    .frame(maxWidth: profile.maxContentWidth, alignment: .leading)
                    .frame(maxWidth: .infinity)
                }
                .coordinateSpace(name: "discoverViewport")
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

                // Seamless zero-line status-bar veil so scrolled posters dissolve smoothly beneath clock & Dynamic Island
                GeometryReader { proxy in
                    let safeTop = proxy.safeAreaInsets.top
                    if safeTop > 0 {
                        LinearGradient(
                            stops: [
                                .init(color: EditorialPalette.canvas(for: glassTheme), location: 0.0),
                                .init(color: EditorialPalette.canvas(for: glassTheme).opacity(0.95), location: 0.72),
                                .init(color: EditorialPalette.canvas(for: glassTheme).opacity(0.0), location: 1.0)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(height: safeTop + 16)
                        .offset(y: -safeTop)
                    }
                }
                .allowsHitTesting(false)
                .zIndex(10)
            }
            .toolbar(.hidden, for: .navigationBar)
            .kinoPageEntrance(offsetY: 8)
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
            .sheet(isPresented: $showingWatchlist) {
                DiscoverWatchlistSheet(store: container.store) { item in
                    showingWatchlist = false
                    navPath.append(.detail(item))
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
            .onAppear {
                container.setTabNavigationDepth(navPath.count, for: .discover)
            }
            .onChange(of: navPath) { newPath in
                container.setTabNavigationDepth(newPath.count, for: .discover)
            }
            .onChange(of: selectedChannel) { newChannel in
                selectedHeroIndex = 0
                catalogFilter = DiscoverCatalogFilter()
                filteredCatalogItems = []
                if !newChannel.supportsCatalogFilter {
                    showCatalogFilterMatrix = false
                }
            }
            .task(id: catalogFilter) {
                guard displayedFilter != catalogFilter || filteredCatalogItems.isEmpty else { return }
                filterRequestID = UUID()
                filteredCatalogItems = []
                isLoadingFilteredCatalog = false
                guard selectedChannel.supportsCatalogFilter, !catalogFilter.isDefault else { return }
                await loadFilteredCatalog(reset: true)
            }
            .task(id: focusedHero.map { "\($0.id)|\(heroURL($0))" }) {
                guard let focused = focusedHero else { return }
                await prepareHero(focused)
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

    // MARK: - Editorial Masthead + Symmetrical 5-Channel Rail (Non-Sticky, Zero Duplicates, Zero Hairline)

    private func heroURL(_ item: DiscoverItem) -> String {
        DiscoverHeroPresentation.artwork(item, wide: isRegularLayout || profile.tier == .phoneLandscape)
    }

    private func prepareHero(_ item: DiscoverItem) async {
        // A quick swipe should not trigger a network search for every poster.
        try? await Task.sleep(nanoseconds: 160_000_000)
        guard !Task.isCancelled else { return }
        let url = heroURL(item)
        let paint: KinoCoverPaint? = url.isEmpty ? nil : await KinoCoverPainter.shared.paint(for: url)
        guard !Task.isCancelled else { return }
        heroAmbientPaint = paint
        guard !Task.isCancelled, !ProcessInfo.processInfo.isLowPowerModeEnabled,
              ProcessInfo.processInfo.thermalState == .nominal else { return }
        try? await Task.sleep(nanoseconds: 650_000_000)
        guard !Task.isCancelled, focusedHero?.id == item.id else { return }
        let sites = container.store.mergedSites(includeHidden: false)
        // Larger libraries use a different search pool. Avoid warming an unusable partial cache.
        guard !sites.isEmpty, sites.count <= 8 else { return }
        let excluded = Set(container.store.document.searchPrefs.excludedSiteIds)
            .union(container.searchAggregator.excludedSourceIds)
        _ = await container.vodSourceAggregator.discoverSourcesForTitle(
            title: item.title, originalTitle: item.originalTitle, year: item.year,
            season: item.mediaType == .movie ? nil : (SeasonTitles.parse(item.title).season ?? 1),
            allSites: sites, excludedSourceIds: excluded, totalBudgetSeconds: 3.2,
            perSiteTimeoutSeconds: 2.5, earlyStopMatchCount: 8, onUpdate: { _ in }
        )
    }

    private func editorialMasthead(hPad: CGFloat) -> some View {
        HStack(alignment: .center, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("发现")
                    .font(EditorialTypography.serifTitle(size: profile.headerTitleSize, weight: .bold))
                    .foregroundStyle(primaryInk)
                    .tracking(0.4)
                    .fixedSize()
                if viewportWidth >= 450 {
                    Text(issueDateLabel)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(secondaryInk)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
            }

            Spacer(minLength: 0)

            mastheadActions
        }
        .padding(.horizontal, hPad)
        .padding(.top, isRegularLayout ? 14 : 6)
        .padding(.bottom, 10)
    }

    private var mastheadActions: some View {
        HStack(spacing: viewportWidth < 360 ? 0 : 4) {
            WatchlistShortcut(count: container.store.discoverWatchlist.count) { showingWatchlist = true }
            if selectedChannel.supportsCatalogFilter {
                editorialIconButton(
                    systemName: "slider.horizontal.3",
                    showsActiveDot: !catalogFilter.isDefault || showCatalogFilterMatrix,
                    accessibilityLabel: showCatalogFilterMatrix ? "收起片库筛选" : "展开片库筛选"
                ) {
                    withAnimation(reduceMotion ? nil : KinoTheme.Motion.reveal) {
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
                systemName: "ellipsis",
                accessibilityLabel: "发现设置与数据源"
            ) {
                showingFilterSheet = true
            }
        }
    }

    private func channelSegmentRail(hPad: CGFloat) -> some View {
        let activeFill = glassTheme == .daylight ? Color(hex: 0x1F1C19) : Color(hex: 0xF4F0E8)
        let activeInk = glassTheme == .daylight ? Color(hex: 0xFAF8F4) : Color(hex: 0x1A1816)

        return HStack(spacing: 3) {
            ForEach(DiscoverChannelTab.allCases) { channel in
                let isSelected = selectedChannel == channel

                Button {
                    KinoHaptics.shared.selection()
                    withAnimation(reduceMotion ? nil : KinoTheme.Motion.glide) {
                        selectedChannel = channel
                    }
                } label: {
                    Text(channel.title)
                        .font(.system(size: 13.5, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? activeInk : secondaryInk)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background {
                            if isSelected {
                                Capsule(style: .continuous)
                                    .fill(activeFill)
                                    .matchedGeometryEffect(id: "discoverChannelPill", in: channelPillNS)
                            }
                        }
                        .contentShape(Capsule(style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(3)
        .kinoLiquidGlass(in: Capsule(style: .continuous))
        .frame(maxWidth: isRegularLayout ? 460 : .infinity)
        .padding(.horizontal, hPad)
        .padding(.bottom, profile.tier == .phoneLandscape ? 0 : 12)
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
                    title: "当前片单没有匹配结果",
                    subtitle: "部分片源缺少地区或类型信息，可放宽筛选或重新加载",
                    actionTitle: "重置筛选"
                ) {
                    withAnimation(reduceMotion ? nil : KinoTheme.Motion.control) {
                        catalogFilter = DiscoverCatalogFilter()
                    }
                }
                Button(hasMoreFilteredCatalog ? "继续查找" : "重新加载") { Task { await loadFilteredCatalog(reset: !hasMoreFilteredCatalog) } }
                    .frame(maxWidth: .infinity)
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
                } else if hasMoreFilteredCatalog {
                    Button("加载更多") { Task { await loadFilteredCatalog(reset: false) } }.frame(maxWidth: .infinity)
                }
            }
        }
    }

    private func loadFilteredCatalog(reset: Bool) async {
        guard !isLoadingFilteredCatalog else { return }
        let token = filterRequestID
        let filter = catalogFilter
        let channel = selectedChannel
        isLoadingFilteredCatalog = true
        defer { if token == filterRequestID { isLoadingFilteredCatalog = false } }
        if reset { try? await Task.sleep(nanoseconds: 220_000_000) }
        guard !Task.isCancelled, token == filterRequestID, channel == selectedChannel, filter == catalogFilter else { return }
        let targetPage = reset ? 1 : filteredCatalogPage
        let media = selectedChannel.filterMediaType ?? .movie
        let (fetched, nextPage) = await discover.exploreCatalog(
            mediaType: media,
            filter: catalogFilter,
            page: targetPage,
            tmdbToken: container.tmdbToken,
            baseURL: container.tmdbCustomBaseURL,
            imageBaseURL: container.tmdbCustomImageBaseURL
        )
        guard !Task.isCancelled, token == filterRequestID, channel == selectedChannel, filter == catalogFilter else { return }
        if reset {
            displayedFilter = filter
            var seen = Set<String>()
            filteredCatalogItems = fetched.filter { seen.insert($0.id).inserted }
        } else {
            var existing = Set(filteredCatalogItems.map(\.id))
            filteredCatalogItems.append(contentsOf: fetched.filter { existing.insert($0.id).inserted })
        }
        hasMoreFilteredCatalog = nextPage != nil
        filteredCatalogPage = nextPage ?? targetPage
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
                    .frame(width: 38, height: 38)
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
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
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
        guard isTabActive, scenePhase == .active, navPath.isEmpty, container.activePlaybackRequest == nil,
              !ProcessInfo.processInfo.isLowPowerModeEnabled, ProcessInfo.processInfo.thermalState == .nominal else { return }
        for offset in 1...(isRegularLayout ? 2 : 1) {
            let nextIdx = index + offset
            guard shelves.indices.contains(nextIdx) else { continue }
            let (shelf, items) = shelves[nextIdx]
            let urls: [String]
            let pixelSize: Int
            if shelf == .todayAnime || shelf.cardStyle == .wideBackdrop {
                urls = items.prefix(isRegularLayout ? 8 : 4).map(\.heroArtworkURL)
                pixelSize = 520
            } else {
                urls = items.prefix(isRegularLayout ? 8 : 4).map(\.posterURL)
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

        if shelf == .todayAnime {
            DiscoverAnimeBroadcastBoard(
                items: items,
                profile: profile,
                glassTheme: glassTheme,
                accentColor: accentColor,
                onSelect: { item in navPath.append(.detail(item)) },
                onOpenCalendar: {
                    KinoHaptics.shared.tap()
                    navPath.append(.calendar(.anime))
                }
            )
        } else if isRanked && profile.usesRankedMatrix && items.count >= 6 {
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
        } else if isRanked && items.count >= 4 {
            DiscoverRankedSpotlightShelf(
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
        } else if style == .wideBackdrop {
            let wideCols: Int = {
                switch profile.tier {
                case .tabletWide: return 4
                case .tablet, .phoneLandscape: return 3
                default: return 2
                }
            }()
            let wideLimit = profile.tier == .tabletWide ? 4 : (wideCols == 3 ? 6 : 4)

            VStack(alignment: .leading, spacing: KinoTheme.Spacing.shelfHeaderToContent) {
                shelfHeaderButton(shelf: shelf, count: items.count, hPad: hPad)

                LazyVGrid(
                    columns: KinoLayoutMetrics.gridColumns(count: wideCols, spacing: 10),
                    spacing: 10
                ) {
                    ForEach(Array(items.prefix(wideLimit).enumerated()), id: \.element.id) { idx, item in
                        Button {
                            KinoHaptics.shared.tap()
                            navPath.append(.detail(item))
                        } label: {
                            DiscoverGalleryWideCard(
                                item: item,
                                width: nil,
                                glassTheme: glassTheme
                            )
                            .equatable()
                        }
                        .buttonStyle(KinoPressButtonStyle(scale: 0.97, triggerHaptic: false))
                        .kinoStaggeredReveal(index: idx)
                    }
                }
                .padding(.horizontal, hPad)
            }
        } else {
            let posterCols: Int = {
                switch profile.tier {
                case .tabletWide: return 6
                case .tablet, .phoneLandscape: return 5
                default: return 3
                }
            }()
            let posterLimit = posterCols == 3 ? 6 : posterCols

            VStack(alignment: .leading, spacing: KinoTheme.Spacing.shelfHeaderToContent) {
                shelfHeaderButton(shelf: shelf, count: items.count, hPad: hPad)

                LazyVGrid(
                    columns: KinoLayoutMetrics.gridColumns(count: posterCols, spacing: 11),
                    spacing: 14
                ) {
                    ForEach(Array(items.prefix(posterLimit).enumerated()), id: \.element.id) { idx, item in
                        Button {
                            KinoHaptics.shared.tap()
                            navPath.append(.detail(item))
                        } label: {
                            DiscoverGalleryPosterCard(
                                item: item,
                                width: nil,
                                rank: isRanked ? (idx + 1) : nil,
                                glassTheme: glassTheme
                            )
                            .equatable()
                        }
                        .buttonStyle(KinoPressButtonStyle(scale: 0.97, triggerHaptic: false))
                        .kinoStaggeredReveal(index: idx)
                    }
                }
                .padding(.horizontal, hPad)
            }
        }
    }

    private func shelfHeaderButton(shelf: DiscoverShelfKind, count: Int, hPad: CGFloat) -> some View {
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
                Text("\(count)")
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
    @State private var searchTask: Task<Void, Never>?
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
            .onChange(of: query) { _ in
                searchTask?.cancel()
                results = []
                isSearching = false
            }
            .onDisappear { searchTask?.cancel() }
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
        searchTask?.cancel()
        isSearching = true
        searchTask = Task {
            let hits = await container.discoverService.searchCatalog(
                query: q,
                tmdbToken: container.tmdbToken,
                baseURL: container.tmdbCustomBaseURL,
                imageBaseURL: container.tmdbCustomImageBaseURL
            )
            guard !Task.isCancelled, q == query.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
            results = hits
            isSearching = false
        }
    }
}

// MARK: - Discover Settings & TMDB/OMDb Token Quick Sheet (No Duplicate Channel Filter)

private struct DiscoverFilterAndTokenSheet: View {
    @EnvironmentObject private var container: AppContainer
    @Environment(\.dismiss) private var dismiss
    @Environment(\.kinoAccentPalette) private var accentPalette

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
            .navigationTitle("发现设置与数据源")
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


struct WatchlistShortcut: View {
    @Environment(\.kinoAccentPalette) private var accent
    let count: Int
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: count > 0 ? "bookmark.fill" : "bookmark")
                    .font(.system(size: 13, weight: .semibold))
                Text("想看").font(.system(size: 14, weight: .semibold))
            }
            .foregroundStyle(accent.bright)
            .padding(.horizontal, 10)
            .frame(height: 36)
            .background(accent.glow, in: Capsule())
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            .fixedSize()
        }
        .buttonStyle(KinoPressButtonStyle())
        .accessibilityLabel("我的想看")
        .accessibilityValue("\(count) 部")
    }
}

struct DiscoverWatchlistSheet: View {
    @ObservedObject var store: LocalStore
    let onPick: (DiscoverItem) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.kinoGlassTheme) private var theme
    @Environment(\.kinoAccentPalette) private var accent
    @State private var query = ""

    var body: some View {
        let saved = store.discoverWatchlist
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = saved.filter {
            term.isEmpty || $0.title.localizedCaseInsensitiveContains(term)
                || ($0.originalTitle?.localizedCaseInsensitiveContains(term) ?? false)
        }
        NavigationStack {
            List {
                if matches.isEmpty {
                    KinoEmptyState(
                        systemImage: saved.isEmpty ? "bookmark" : "magnifyingglass",
                        title: saved.isEmpty ? "还没有想看的影片" : "没有找到匹配的影片",
                        subtitle: saved.isEmpty ? "在发现页或影片详情轻点「想看」，就能把影片留在这里。" : "试试片名或原名中的几个字。",
                        actionTitle: saved.isEmpty ? nil : "清空搜索",
                        action: { query = "" }
                    )
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                }
                ForEach(matches) { item in
                    Button { onPick(item.toDiscoverItem()) } label: {
                        WatchlistRow(item: item)
                    }
                    .buttonStyle(KinoPressButtonStyle(scale: 0.985))
                    .listRowInsets(EdgeInsets(top: 12, leading: 20, bottom: 12, trailing: 16))
                    .listRowBackground(Color.clear)
                    .listRowSeparatorTint(EditorialPalette.hairline(for: theme))
                    .swipeActions(allowsFullSwipe: false) {
                        Button("移出想看", role: .destructive) { store.removeFromDiscoverWatchlist(id: item.id) }
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(EditorialPalette.canvas(for: theme).ignoresSafeArea())
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(term.isEmpty ? "我的想看 · \(saved.count)" : "搜索结果 · \(matches.count)")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "搜索片名或原名")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
        }
        .tint(accent.bright)
        .kinoThemedColorScheme()
    }
}

struct WatchlistRow: View {
    let item: DiscoverWatchlistItem
    @Environment(\.kinoGlassTheme) private var theme
    @Environment(\.kinoAccentPalette) private var accent
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: 14) {
            KinoPosterImage(urlString: item.posterURL ?? "", cornerRadius: 9,
                            maxPixelSize: 240, fallbackTitle: item.title)
                .frame(width: 64, height: 94)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(item.title)
                    .font(.headline)
                    .foregroundStyle(EditorialPalette.primaryInk(for: theme))
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                if let original = item.originalTitle, !original.isEmpty, original != item.title {
                    Text(original).font(.caption).lineLimit(1)
                }
                HStack(spacing: 8) {
                    Text([item.mediaType.displayName, item.year.map(String.init)]
                        .compactMap { $0 }.joined(separator: " · "))
                    if let rating = item.rating, rating > 0, rating <= 10, !typeSize.isAccessibilitySize {
                        Label(String(format: "%.1f", rating), systemImage: "star.fill")
                            .foregroundStyle(accent.bright)
                            .fixedSize()
                    }
                }
                .font(.caption.weight(.medium)).monospacedDigit()
            }
            .foregroundStyle(EditorialPalette.secondaryInk(for: theme))
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(EditorialPalette.tertiaryInk(for: theme))
                .accessibilityHidden(true)
        }
        .multilineTextAlignment(.leading)
        .contentShape(Rectangle())
    }
}
