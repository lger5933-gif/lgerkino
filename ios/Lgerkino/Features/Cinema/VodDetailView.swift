import SwiftUI

/// Typed navigation payload for pushing `VodDetailView` inside a `NavigationStack(path:)`.
public struct VodDetailRoute: Hashable, Sendable {
    public let item: VodItem
    public let initialAlternatives: [VodItem]
    public let initialEpisodeIndex: Int?
    let autoplay: Bool
    var posterSource: String? = nil

    public init(
        item: VodItem,
        initialAlternatives: [VodItem] = [],
        initialEpisodeIndex: Int? = nil,
        autoplay: Bool = false
    ) {
        self.item = item
        self.initialAlternatives = initialAlternatives
        self.initialEpisodeIndex = initialEpisodeIndex
        self.autoplay = autoplay
    }
}

/// Cinema Detail & Series-Tracking view with live cross-source switching across all available 4K/VOD sites.
struct VodDetailView: View {
    @EnvironmentObject private var container: AppContainer
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.kinoGlassTheme) private var glassTheme

    let item: VodItem
    let initialAlternatives: [VodItem]
    let initialEpisodeIndex: Int?
    let autoplay: Bool

    @State private var currentItem: VodItem
    @State private var matchedSources: [VodItem]
    @State private var isDiscoveringSources: Bool = false

    @State private var detail: VodDetail?
    @State private var isLoadingDetail: Bool = true
    @State private var detailError: String?

    @State private var selectedRouteIndex: Int = 0
    @State private var isAscendingOrder: Bool = true
    @State private var selectedRangeIndex: Int = 0
    @State private var isSynopsisExpanded: Bool = false
    @State private var tmdbMetadata: DiscoverDetailMetadata?
    @State private var tmdbEpisodes: [DiscoverEpisodeInfo] = []
    @State private var showsTMDBStills: Bool = true

    @State private var consumedIntent = false
    @State private var resolutionTask: Task<Void, Never>?
    @State private var resolutionID = UUID()
    @State private var failedEpisode: EpisodeItem?
    @Environment(\.kinoIsTabActive) private var tabActive
    @State private var isResolvingPlayURL: Bool = false
    @State private var playError: String?
    @State private var pickingDownload = false
    @State private var resolvingDownload = false
    @State private var cacheMessage: String?
    @State private var missingCloudProvider: CloudDriveProvider?
    @State private var showingMemorySheet: Bool = false
    @State private var showingConfigCenter: Bool = false
    @State private var catPawWebsiteURL: IdentifiedURL?
    @Environment(\.accessibilityReduceMotion) private var reduceFavoriteMotion
    @State private var favoritePop: Bool = false
    @State private var tmdbTask: Task<Void, Never>?
    @State private var discoverTask: Task<Void, Never>?
    @Namespace private var routeNamespace

    init(
        item: VodItem,
        initialAlternatives: [VodItem] = [],
        initialEpisodeIndex: Int? = nil,
        autoplay: Bool = false
    ) {
        self.item = item
        self.initialAlternatives = initialAlternatives
        self.initialEpisodeIndex = initialEpisodeIndex
        self.autoplay = autoplay
        _currentItem = State(initialValue: item)

        var initial: [VodItem] = [item]
        for alt in initialAlternatives where !initial.contains(where: { $0.siteId == alt.siteId }) {
            initial.append(alt)
        }
        _matchedSources = State(initialValue: initial)
    }

    private struct IdentifiedURL: Identifiable {
        let id = UUID()
        let url: URL
    }

    private let rangeChunkSize = 50

    private var showId: String { currentItem.id }

    private var activeSite: SiteConfig? {
        container.store.site(for: currentItem.siteId) ?? container.activeSite
    }

    private var watchHistory: WatchHistoryItem? {
        guard let hist = container.store.historyItem(for: showId),
              !PlaybackSelection.finished(hist.position, hist.duration) else { return nil }
        return hist
    }

    private var isFavorited: Bool {
        container.store.isFavorited(showId: showId)
    }

    private var showMemory: ShowPlaybackMemory {
        container.store.showMemory(for: showId)
    }

    private var routes: [PlayRoute] {
        detail?.routes ?? []
    }

    private var currentRoute: PlayRoute? {
        guard routes.indices.contains(selectedRouteIndex) else { return routes.first }
        return routes[selectedRouteIndex]
    }

    private var episodeColumns: [GridItem] {
        if horizontalSizeClass == .regular {
            return [GridItem(.adaptive(minimum: 102, maximum: 148), spacing: 9)]
        }
        return Array(repeating: GridItem(.flexible(), spacing: 9), count: 4)
    }

    private var tmdbStillGridColumns: [GridItem] {
        [GridItem(.adaptive(minimum: 236, maximum: 268), spacing: 14)]
    }

    var body: some View {
        ZStack {
            ObsidianBackdrop(accentIntensity: 0.85)

            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: KinoTheme.Spacing.lg) {
                    heroHeader

                    VStack(alignment: .leading, spacing: KinoTheme.Spacing.lg) {
                        if horizontalSizeClass == .regular {
                            HStack(alignment: .top, spacing: 24) {
                                VStack(alignment: .leading, spacing: KinoTheme.Spacing.lg) {
                                    multiSourceSwitcherSection
                                    routesAndEpisodesSection
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)

                                VStack(alignment: .leading, spacing: KinoTheme.Spacing.md) {
                                    synopsisCard
                                    if let metadata = tmdbMetadata {
                                        KinoStudioCardsSection(
                                            networks: metadata.networks,
                                            productionCompanies: metadata.productionCompanies
                                        )
                                        KinoGenreChipsSection(genres: metadata.genres)
                                    }
                                }
                                .frame(width: 316, alignment: .leading)
                            }

                            if let people = tmdbMetadata?.cast, !people.isEmpty {
                                KinoPeopleCarouselSection(title: "演员", people: people)
                            }
                        } else {
                            primaryActionRow
                            multiSourceSwitcherSection
                            routesAndEpisodesSection
                            if let people = tmdbMetadata?.cast, !people.isEmpty {
                                KinoPeopleCarouselSection(title: "演员", people: people)
                            }
                            if let metadata = tmdbMetadata {
                                KinoStudioCardsSection(
                                    networks: metadata.networks,
                                    productionCompanies: metadata.productionCompanies
                                )
                                KinoGenreChipsSection(genres: metadata.genres)
                            }
                            synopsisCard
                        }
                    }
                    .frame(maxWidth: 1160, alignment: .leading)
                    .padding(.horizontal, horizontalSizeClass == .regular ? 28 : 16)
                    .padding(.bottom, 48)
                    .frame(maxWidth: .infinity)
                }
            }
            .ignoresSafeArea(edges: .top)
            .kinoSoftScrollEdge(edges: .top)

            if isResolvingPlayURL {
                resolvingOverlay
            }
        }
        .navigationTitle(detail?.vodName ?? currentItem.vodName)
        .navigationBarTitleDisplayMode(.inline)
        .kinoRestoreNavigationPop()
        .sheet(isPresented: $showingMemorySheet) {
            ShowMemoryEditorSheet(showId: showId, showTitle: detail?.vodName ?? currentItem.vodName)
                .environmentObject(container)
                .environment(\.kinoGlassTheme, container.glassTheme)
        }
        .sheet(isPresented: $showingConfigCenter) {
            ConfigCenterSheet(
                initialTab: .cloudDrives,
                initialProvider: missingCloudProvider
            )
            .environmentObject(container)
            .environment(\.kinoGlassTheme, container.glassTheme)
        }
        #if canImport(WebKit) && canImport(UIKit)
        .sheet(item: $catPawWebsiteURL) { wrapper in
            CatPawConfigWebSheet(
                title: detail?.vodName ?? currentItem.vodName,
                bundleURL: activeSite.flatMap { $0.baseUrl.flatMap(URL.init(string:)) },
                initialDirectURL: wrapper.url
            )
        }
        #endif
        .alert("离线缓存", isPresented: Binding(get: { cacheMessage != nil }, set: { if !$0 { cacheMessage = nil } })) {
            Button("知道了", role: .cancel) {}
        } message: { Text(cacheMessage ?? "") }
        .alert(missingCloudProvider != nil ? "请先挂载网盘" : (resolvingDownload ? "无法缓存" : "无法起播"), isPresented: Binding(
            get: { playError != nil },
            set: { if !$0 { playError = nil } }
        )) {
            if let alternate = alternateEpisode {
                Button("换到 " + routes[alternate.route].name) {
                    selectedRouteIndex = alternate.route
                    startPlayback(routeIndex: alternate.route, episodeIndex: alternate.episode, download: resolvingDownload)
                }
            }
            if missingCloudProvider != nil {
                Button("前往配置") {
                    playError = nil
                    showingConfigCenter = true
                }
            }
            Button("好的", role: .cancel) {
                playError = nil
                missingCloudProvider = nil
            }
        } message: {
            Text(playError ?? "")
        }
        .task(id: currentItem.id) {
            if detail == nil { await loadDetail(forceRefresh: false) }
        }
        .task(id: "discover::\(item.id)") {
            startDiscoverAlternativeSources(forceRefresh: false)
        }
        .onChange(of: tabActive) { active in
            if !active { cancelResolution() }
        }
        .onDisappear {
            cancelResolution()
            tmdbTask?.cancel()
            tmdbTask = nil
            discoverTask?.cancel()
            discoverTask = nil
            isDiscoveringSources = false
        }
    }

    private var hasCustomMemory: Bool {
        showMemory.introSkipSeconds > 0 || showMemory.outroSkipSeconds > 0 || abs(showMemory.preferredSpeed - 1.0) > 0.05
    }

    // MARK: - Full-Bleed Immersive Cinema Backdrop Header (Zero Scroll-Blur Jank)

    private var heroHeader: some View {
        let activePic = (detail?.vodPic.isEmpty == false ? detail?.vodPic : nil) ?? (currentItem.vodPic.isEmpty ? item.vodPic : currentItem.vodPic)
        let activeName = (detail?.vodName.isEmpty == false ? detail?.vodName : nil) ?? currentItem.vodName
        let activeRemarks = detail?.vodRemarks ?? currentItem.vodRemarks
        let activeYear = detail?.vodYear ?? currentItem.vodYear ?? item.vodYear
        let activeArea = detail?.vodArea ?? currentItem.vodArea ?? item.vodArea
        let activeType = detail?.typeName ?? currentItem.typeName ?? item.typeName
        let hPad: CGFloat = horizontalSizeClass == .regular ? 28 : 16

        return ZStack(alignment: .bottomLeading) {
            // Pre-downsampled GPU-rasterized atmospheric poster backdrop seamlessly melting into canvas
            KinoAmbientArtwork(urlString: activePic, blurRadius: 22, opacity: 0.65)
                .frame(maxWidth: .infinity)
                .frame(height: horizontalSizeClass == .regular ? 364 : 306)

            LinearGradient(
                stops: [
                    .init(color: Color(hex: 0x050608).opacity(0.45), location: 0.0),
                    .init(color: Color(hex: 0x050608).opacity(0.28), location: 0.32),
                    .init(color: Color(hex: 0x050608).opacity(0.84), location: 0.78),
                    .init(color: Color(hex: 0x050608), location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .allowsHitTesting(false)

            HStack(alignment: .bottom, spacing: horizontalSizeClass == .regular ? 24 : 16) {
                KinoPosterImage(urlString: activePic, cornerRadius: 12, maxPixelSize: 520)
                    .frame(
                        width: horizontalSizeClass == .regular ? 148 : 106,
                        height: horizontalSizeClass == .regular ? 218 : 156
                    )

                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        KinoTelemetryBadge(currentItem.siteName, tone: .amber)
                        if let remarks = activeRemarks, !remarks.isEmpty {
                            KinoTelemetryBadge(remarks, tone: .online)
                        }
                    }

                    if let logoURL = tmdbMetadata?.logoURL, !logoURL.isEmpty {
                        KinoClearLogo(
                            urlString: logoURL,
                            fallbackTitle: activeName,
                            maxWidth: horizontalSizeClass == .regular ? 280 : 210,
                            maxHeight: horizontalSizeClass == .regular ? 64 : 48,
                            fallbackSize: horizontalSizeClass == .regular ? 28 : 21,
                            ink: KinoTheme.Palette.onMediaPrimary
                        )
                    } else {
                        Text(activeName)
                            .font(KinoTheme.Typography.editorialTitle(size: horizontalSizeClass == .regular ? 28 : 21, weight: .bold))
                            .tracking(0.2)
                            .foregroundStyle(KinoTheme.Palette.onMediaPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if let ratings = tmdbMetadata?.ratings {
                        let badges = DiscoverRatingValue.compact(from: ratings)
                        if !badges.isEmpty {
                            KinoRatingBadgeRow(values: badges, size: 11, onPicture: true)
                        }
                    }

                    let tags = [activeYear, activeArea, activeType].compactMap { $0 }.filter { !$0.isEmpty }
                    if !tags.isEmpty {
                        Text(tags.joined(separator: " · "))
                            .font(KinoTheme.Typography.metaMedium)
                            .foregroundStyle(KinoTheme.Palette.onMediaSecondary)
                    }

                    if let director = detail?.vodDirector, !director.isEmpty {
                        Text("导演 · \(director)")
                            .font(KinoTheme.Typography.meta)
                            .foregroundStyle(KinoTheme.Palette.onMediaSecondary)
                            .lineLimit(1)
                    }

                    if let actor = detail?.vodActor, !actor.isEmpty {
                        Text(actor)
                            .font(KinoTheme.Typography.meta)
                            .foregroundStyle(KinoTheme.Palette.onMediaTertiary)
                            .lineLimit(2)
                    }

                    if horizontalSizeClass == .regular {
                        primaryActionRow
                            .frame(maxWidth: 520, alignment: .leading)
                            .padding(.top, 6)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: 1160, alignment: .leading)
            .padding(.horizontal, hPad)
            .padding(.bottom, 12)
            .frame(maxWidth: .infinity)
        }
        .frame(height: horizontalSizeClass == .regular ? 364 : 306, alignment: .bottom)
    }

    // MARK: - Primary Action Bar

    private var primaryActionRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Button {
                    playPrimaryAction()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 13.5, weight: .semibold))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(primaryPlayTitle)
                                .font(.system(size: 14, weight: .semibold))
                                .lineLimit(1)
                            if let sub = primaryPlaySubtitle {
                                Text(sub)
                                    .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                                    .opacity(0.78)
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(Color(hex: 0x0B0C10))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 11)
                    .frame(maxWidth: .infinity)
                    .background {
                        ZStack(alignment: .bottomLeading) {
                            RoundedRectangle(cornerRadius: KinoTheme.Radius.medium, style: .continuous)
                                .fill(KinoTheme.Palette.amberButtonGradient)
                            if let hist = watchHistory, hist.progressFraction > 0.02 {
                                GeometryReader { g in
                                    ZStack(alignment: .leading) {
                                        Rectangle()
                                            .fill(Color.black.opacity(0.18))
                                        Rectangle()
                                            .fill(Color.black.opacity(0.45))
                                            .frame(width: g.size.width * hist.progressFraction)
                                    }
                                }
                                .frame(height: 3)
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: KinoTheme.Radius.medium, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: KinoTheme.Radius.medium, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.32), lineWidth: 0.6)
                        }
                    }
                }
                .buttonStyle(KinoPressButtonStyle())
                .disabled(routes.isEmpty)
                .opacity(routes.isEmpty ? 0.55 : 1.0)

                Button {
                    KinoHaptics.shared.tap()
                    let target = detail?.asVodItem ?? currentItem
                    let nowFav = container.store.toggleFavorite(from: target)
                    if nowFav && !reduceFavoriteMotion {
                        withAnimation(KinoTheme.Motion.bouncy) { favoritePop = true }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) {
                            withAnimation(KinoTheme.Motion.snappy) { favoritePop = false }
                        }
                    }
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: isFavorited ? "star.fill" : "star")
                            .font(.system(size: 15.5, weight: .semibold))
                            .foregroundStyle(isFavorited ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textPrimary)
                            .scaleEffect(favoritePop && isFavorited ? 1.16 : 1.0)
                        Text(isFavorited ? "已藏" : "收藏")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(isFavorited ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textSecondary)
                    }
                    .frame(width: 64, height: 48)
                    .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.72, highlighted: isFavorited)
                }
                .buttonStyle(KinoPressButtonStyle(scale: 0.94, triggerHaptic: false))

                Button {
                    KinoHaptics.shared.tap()
                    showingMemorySheet = true
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: "forward.end.alt")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(hasCustomMemory ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textPrimary)
                        Text("片头")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(hasCustomMemory ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textSecondary)
                    }
                    .frame(width: 64, height: 48)
                    .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.72, highlighted: hasCustomMemory)
                }
                .buttonStyle(KinoPressButtonStyle(scale: 0.95, triggerHaptic: false))
            }

            if hasCustomMemory {
                HStack(spacing: 8) {
                    if showMemory.introSkipSeconds > 0 {
                        KinoTelemetryBadge("片头 \(Int(showMemory.introSkipSeconds))s", tone: .amber)
                    }
                    if showMemory.outroSkipSeconds > 0 {
                        KinoTelemetryBadge("片尾 \(Int(showMemory.outroSkipSeconds))s", tone: .amber)
                    }
                    if abs(showMemory.preferredSpeed - 1.0) > 0.05 {
                        KinoTelemetryBadge(String(format: "%.2gx", showMemory.preferredSpeed), tone: .online)
                    }
                }
            }
        }
    }

    private var primaryPlayTitle: String {
        if let hist = watchHistory {
            return "继续播放 · \(KinoEpisodeTitle.clean(hist.episodeName))"
        }
        if let route = currentRoute, let firstEp = route.episodes.first {
            return "立即播放 · \(KinoEpisodeTitle.clean(PlaybackSelection.index(number: 1, in: route).map { route.episodes[$0].name } ?? firstEp.name))"
        }
        return isLoadingDetail ? "加载中..." : "暂无线路"
    }

    private var primaryPlaySubtitle: String? {
        guard let hist = watchHistory, hist.position > 2 else { return nil }
        return "\(PlayerTimeFormatter.format(hist.position)) / \(PlayerTimeFormatter.format(hist.duration)) · \(currentRoute?.name ?? hist.routeName)"
    }

    // MARK: - Multi-Source Switcher (Across All 4K / VOD Sites)

    @ViewBuilder
    private var multiSourceSwitcherSection: some View {
        if matchedSources.count > 1 || isDiscoveringSources {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text("片源")
                        .font(KinoTheme.Typography.sectionTitle)
                        .foregroundStyle(KinoTheme.Palette.textPrimary)

                    if isDiscoveringSources {
                        KinoIrisLoader()
                            .scaleEffect(0.68)
                            .tint(KinoTheme.Palette.amber)
                    } else if matchedSources.count > 1 {
                        KinoTelemetryBadge("\(matchedSources.count)", tone: .neutral)
                    }

                    Spacer()

                    if !isDiscoveringSources {
                        Button {
                            KinoHaptics.shared.tap()
                            startDiscoverAlternativeSources(forceRefresh: true)
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(KinoTheme.Palette.textSecondary)
                                .frame(width: 28, height: 28)
                                .kinoGlassCard(cornerRadius: 14, tintOpacity: 0.6)
                        }
                        .buttonStyle(KinoPressButtonStyle(scale: 0.985, triggerHaptic: false))
                    }
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(matchedSources) { source in
                            let isCurrent = source.siteId == currentItem.siteId
                            Button {
                                guard !isCurrent else { return }
                                KinoHaptics.shared.selection()
                                withAnimation(KinoTheme.Motion.standard) {
                                    cancelResolution()
                                    currentItem = source
                                    detail = nil
                                    selectedRouteIndex = 0
                                    selectedRangeIndex = 0
                                    detailError = nil
                                }
                            } label: {
                                HStack(spacing: 6) {
                                    Circle()
                                        .fill(isCurrent ? KinoTheme.Palette.onlineGreen : KinoTheme.Palette.textTertiary.opacity(0.6))
                                        .frame(width: 6, height: 6)
                                    Text(source.siteName)
                                        .font(.system(size: 13, weight: isCurrent ? .semibold : .medium))
                                        .lineLimit(1)
                                    if let rem = source.vodRemarks, !rem.isEmpty, rem.count <= 10 {
                                        Text(rem)
                                            .font(.system(size: 10.5, weight: .medium))
                                            .opacity(0.72)
                                            .lineLimit(1)
                                    }
                                }
                                .foregroundStyle(isCurrent ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textPrimary)
                                .padding(.horizontal, 13)
                                .padding(.vertical, 8)
                                .kinoGlassCard(
                                    cornerRadius: KinoTheme.Radius.pill,
                                    tintOpacity: isCurrent ? 0.80 : 0.60,
                                    highlighted: isCurrent
                                )
                            }
                            .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))
                        }
                    }
                }
            }
        }
    }

    // MARK: - Synopsis Card

    @ViewBuilder
    private var synopsisCard: some View {
        let synopsis = detail?.cleanSynopsis ?? currentItem.vodContent ?? ""
        if !synopsis.isEmpty && synopsis != "暂无剧情简介" {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("简介")
                        .font(KinoTheme.Typography.cardTitle)
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                    Spacer()
                    Button {
                        withAnimation(KinoTheme.Motion.standard) {
                            isSynopsisExpanded.toggle()
                        }
                    } label: {
                        Text(isSynopsisExpanded ? "收起" : "展开")
                            .font(KinoTheme.Typography.metaMedium)
                            .foregroundStyle(KinoTheme.Palette.amber)
                    }
                }

                Text(synopsis)
                    .font(KinoTheme.Typography.body)
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
                    .lineSpacing(4)
                    .lineLimit(isSynopsisExpanded ? nil : 3)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.65)
        }
    }

    // MARK: - Multi-Route Selector & Episode Grid

    private var routesAndEpisodesSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            if isLoadingDetail && detail == nil {
                HStack(spacing: 10) {
                    KinoIrisLoader()
                        .tint(KinoTheme.Palette.amber)
                    Text("正在加载线路...")
                        .font(KinoTheme.Typography.body)
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                }
                .padding(20)
                .frame(maxWidth: .infinity)
                .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.65)
            } else if let webURL = CatPawBundleHelper.extractLocalWebsiteURL(from: detail?.vodContent ?? currentItem.vodContent),
                      routes.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    KinoAmberButton("打开配置页面", icon: "globe") {
                        catPawWebsiteURL = IdentifiedURL(url: webURL)
                    }
                    .frame(maxWidth: .infinity)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.78, highlighted: true)
            } else if let detailError, routes.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("加载失败")
                        .font(KinoTheme.Typography.cardTitle)
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                    Text(detailError)
                        .font(KinoTheme.Typography.meta)
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 10) {
                        KinoAmberButton("重试", icon: "arrow.clockwise") {
                            Task { await loadDetail(forceRefresh: true) }
                        }
                        KinoGlassButton("配置", icon: "slider.horizontal.3") {
                            missingCloudProvider = nil
                            showingConfigCenter = true
                        }
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.70)
            } else if !routes.isEmpty {
                // Route selector bar
                VStack(alignment: .leading, spacing: 10) {
                    KinoSectionHeader("播放线路", badge: routes.count > 1 ? "\(routes.count)" : nil)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(KinoIndexed(routes), id: \.offset) { idx, route in
                                let selected = idx == selectedRouteIndex
                                let cloudProvider = route.episodes.first.flatMap { CloudDriveProvider.detect(fromURL: $0.url) }
                                    ?? CloudDriveProvider.detect(fromRouteName: route.name)
                                let cloudMounted = cloudProvider.map { container.store.cloudDriveConfig.isConfigured($0) }
                                Button {
                                    KinoHaptics.shared.selection()
                                    withAnimation(KinoTheme.Motion.pillGlide) {
                                        selectedRouteIndex = idx
                                        selectedRangeIndex = 0
                                    }
                                } label: {
                                    HStack(spacing: 5) {
                                        if let cloudMounted {
                                            Circle()
                                                .fill(selected ? Color(hex: 0x0A0B0E) : (cloudMounted ? KinoTheme.Palette.onlineGreen : KinoTheme.Palette.amber))
                                                .frame(width: 6, height: 6)
                                        }
                                        Text(route.name)
                                            .font(.system(size: 13, weight: selected ? .semibold : .medium))
                                        if route.episodes.count > 1 {
                                            Text("\(route.episodes.count)")
                                                .font(KinoTheme.Typography.micro)
                                                .opacity(selected ? 0.72 : 0.75)
                                        }
                                    }
                                    .foregroundStyle(selected ? Color(hex: 0x0A0B0E) : Color.white.opacity(glassTheme == .translucent ? 0.88 : 0.76))
                                    .padding(.horizontal, 13)
                                    .padding(.vertical, 8)
                                    .background {
                                        if selected {
                                            Capsule(style: .continuous)
                                                .fill(KinoTheme.Palette.amberButtonGradient)
                                                .matchedGeometryEffect(id: "detailRoutePill", in: routeNamespace)
                                        } else {
                                            Capsule(style: .continuous)
                                                .fill(glassTheme == .translucent ? Color.white.opacity(0.13) : Color(hex: 0x12151E).opacity(0.84))
                                                .overlay {
                                                    Capsule(style: .continuous)
                                                        .strokeBorder(Color.white.opacity(glassTheme == .translucent ? 0.18 : 0.08), lineWidth: 0.55)
                                                }
                                        }
                                    }
                                }
                                .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))
                            }
                        }
                    }
                }

                // Episode grid
                if let route = currentRoute {
                    episodesGrid(for: route)
                }
            }
        }
    }

    private func episodesGrid(for route: PlayRoute) -> some View {
        let ordered = isAscendingOrder ? route.episodes : Array(route.episodes.reversed())
        let totalChunks = max(1, Int(ceil(Double(ordered.count) / Double(rangeChunkSize))))
        let safeChunkIdx = min(selectedRangeIndex, totalChunks - 1)
        let startIdx = safeChunkIdx * rangeChunkSize
        let endIdx = min(ordered.count, startIdx + rangeChunkSize)
        let slice = Array(ordered[startIdx..<endIdx])

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                KinoSectionHeader(pickingDownload ? "选集缓存" : "选集", badge: route.episodes.count > 1 ? "\(route.episodes.count)" : nil)
                Spacer()
                Button {
                    KinoHaptics.shared.selection()
                    pickingDownload.toggle()
                } label: {
                    Label(pickingDownload ? "完成" : "缓存", systemImage: pickingDownload ? "checkmark.circle.fill" : "arrow.down.circle")
                        .font(KinoTheme.Typography.metaMedium)
                        .foregroundStyle(KinoTheme.Palette.amberBright)
                        .fixedSize()
                        .frame(minHeight: 36)
                }
                .buttonStyle(KinoPressButtonStyle(scale: 0.985, triggerHaptic: false))
                if !tmdbEpisodes.isEmpty, route.episodes.count > 1 {
                    Button {
                        KinoHaptics.shared.selection()
                        withAnimation(KinoTheme.Motion.snappy) {
                            showsTMDBStills.toggle()
                        }
                    } label: {
                        Image(systemName: showsTMDBStills ? "list.bullet" : "rectangle.grid.2x2")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(KinoTheme.Palette.textSecondary)
                            .padding(7)
                            .kinoGlassCard(cornerRadius: KinoTheme.Radius.pill, tintOpacity: 0.65)
                    }
                    .buttonStyle(KinoPressButtonStyle(scale: 0.985, triggerHaptic: false))
                }
                if route.episodes.count > 1 {
                    Button {
                        KinoHaptics.shared.selection()
                        withAnimation(KinoTheme.Motion.standard) {
                            isAscendingOrder.toggle()
                            selectedRangeIndex = 0
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: isAscendingOrder ? "arrow.up.arrow.down" : "arrow.down.arrow.up")
                                .font(.system(size: 11, weight: .semibold))
                            Text(isAscendingOrder ? "正序" : "倒序")
                                .font(KinoTheme.Typography.metaMedium)
                        }
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .kinoGlassCard(cornerRadius: KinoTheme.Radius.pill, tintOpacity: 0.65)
                    }
                    .buttonStyle(KinoPressButtonStyle(scale: 0.95, triggerHaptic: false))
                }
            }

            if totalChunks > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        ForEach(0..<totalChunks, id: \.self) { chunk in
                            let lo = chunk * rangeChunkSize + 1
                            let hi = min(ordered.count, (chunk + 1) * rangeChunkSize)
                            let isSel = chunk == safeChunkIdx
                            Button {
                                KinoHaptics.shared.selection()
                                selectedRangeIndex = chunk
                            } label: {
                                Text("\(lo)-\(hi)")
                                    .font(KinoTheme.Typography.telemetry)
                                    .foregroundStyle(isSel ? Color(hex: 0x0B0C10) : KinoTheme.Palette.textSecondary)
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 5)
                                    .background {
                                        Capsule(style: .continuous)
                                            .fill(
                                                isSel
                                                    ? AnyShapeStyle(KinoTheme.Palette.amberButtonGradient)
                                                    : AnyShapeStyle(KinoTheme.Palette.surfaceElevated)
                                            )
                                    }
                            }
                            .buttonStyle(KinoPressButtonStyle(scale: 0.95, triggerHaptic: false))
                        }
                    }
                }
            }

            if pickingDownload {
                Text("点选下方剧集加入离线缓存，可连续选择。任务可在「更多」的离线缓存中管理。")
                    .font(.footnote)
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !tmdbEpisodes.isEmpty && showsTMDBStills && route.episodes.count > 1 {
                if horizontalSizeClass == .regular {
                    LazyVGrid(columns: tmdbStillGridColumns, alignment: .leading, spacing: 14) {
                        ForEach(slice) { ep in
                            let info = episodeMetadata(for: ep)
                            KinoEpisodeStillCard(
                                index: ep.index,
                                title: info?.name ?? KinoEpisodeTitle.clean(ep.name),
                                overview: info?.overview ?? "",
                                stillURL: info?.stillURL,
                                fallbackURL: detail?.vodPic ?? currentItem.vodPic,
                                durationText: info?.runtimeMinutes.map { "\($0) 分钟" },
                                progress: episodeProgress(for: ep)
                            ) {
                                startPlayback(routeIndex: selectedRouteIndex, episodeIndex: ep.index, download: pickingDownload)
                            }
                        }
                    }
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 12) {
                            ForEach(slice) { ep in
                                let info = episodeMetadata(for: ep)
                                KinoEpisodeStillCard(
                                    index: ep.index,
                                    title: info?.name ?? KinoEpisodeTitle.clean(ep.name),
                                    overview: info?.overview ?? "",
                                    stillURL: info?.stillURL,
                                    fallbackURL: detail?.vodPic ?? currentItem.vodPic,
                                    durationText: info?.runtimeMinutes.map { "\($0) 分钟" },
                                    progress: episodeProgress(for: ep)
                                ) {
                                    startPlayback(routeIndex: selectedRouteIndex, episodeIndex: ep.index, download: pickingDownload)
                                }
                            }
                        }
                    }
                }
            } else {
                LazyVGrid(columns: episodeColumns, spacing: 9) {
                    ForEach(slice) { ep in
                        let isLastWatched = watchHistory?.routeName == currentRoute?.name
                            && watchHistory?.episodeIndex == ep.index
                        Button {
                            startPlayback(routeIndex: selectedRouteIndex, episodeIndex: ep.index, download: pickingDownload)
                        } label: {
                            HStack(spacing: 5) {
                                if isLastWatched {
                                    KinoPlayingWaveView(height: 10)
                                }
                                Text(KinoEpisodeTitle.compact(ep.name))
                                    .font(.system(size: 12.5, weight: isLastWatched ? .semibold : .medium))
                                    .foregroundStyle(isLastWatched ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textPrimary)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 10)
                            .background(
                                RoundedRectangle(cornerRadius: KinoTheme.Radius.small, style: .continuous)
                                    .fill(isLastWatched ? KinoTheme.Palette.amberGlow : KinoTheme.Palette.surface)
                            )
                            .overlay {
                                RoundedRectangle(cornerRadius: KinoTheme.Radius.small, style: .continuous)
                                    .strokeBorder(
                                        isLastWatched ? KinoTheme.Palette.amberStroke : KinoTheme.Palette.hairline,
                                        lineWidth: isLastWatched ? 0.8 : 0.55
                                    )
                            }
                        }
                        .buttonStyle(KinoPressButtonStyle(scale: 0.95))
                    }
                }
            }
        }
    }

    private func episodeMetadata(for episode: EpisodeItem) -> DiscoverEpisodeInfo? {
        let number = episode.index + 1
        return tmdbEpisodes.first(where: { $0.number == number })
            ?? tmdbEpisodes.first(where: { $0.number == episode.index })
    }

    private func episodeProgress(for episode: EpisodeItem) -> Double? {
        guard let history = watchHistory,
              history.routeName == currentRoute?.name,
              history.episodeIndex == episode.index else {
            return nil
        }
        return history.progressFraction
    }

    private var resolvingOverlay: some View {
        ZStack {
            Color.black.opacity(0.45).ignoresSafeArea()
            VStack(spacing: 12) {
                KinoIrisLoader()
                    .tint(KinoTheme.Palette.amber)
                    .scaleEffect(1.1)
                Text(resolvingDownload ? "正在获取缓存地址…" : "正在准备播放…")
                    .font(KinoTheme.Typography.cardTitle)
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                Button("取消") { cancelResolution() }
                    .buttonStyle(.bordered)
            }
            .padding(.horizontal, 26)
            .padding(.vertical, 20)
            .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.82, highlighted: true)
        }
    }

    // MARK: - Detail Loading, Cross-Source Discovery & Stream Resolution

    private func startDiscoverAlternativeSources(forceRefresh: Bool) {
        discoverTask?.cancel()
        discoverTask = Task {
            await discoverAlternativeSources(forceRefresh: forceRefresh)
        }
    }

    private func discoverAlternativeSources(forceRefresh: Bool) async {
        let allSites = container.store.mergedSites(includeHidden: false)
        guard !allSites.isEmpty else { return }
        isDiscoveringSources = true
        defer { isDiscoveringSources = false }
        let results = await container.vodSourceAggregator.discoverSources(
            for: item,
            initialAlternatives: initialAlternatives,
            allSites: allSites,
            excludedSourceIds: container.searchAggregator.excludedSourceIds.union(container.store.document.searchPrefs.excludedSiteIds),
            forceRefresh: forceRefresh,
            maxSites: 10,
            perSiteTimeoutSeconds: 3.5,
            totalBudgetSeconds: 5.5,
            earlyStopMatchCount: 6
        ) { partial in
            guard !Task.isCancelled else { return }
            withAnimation(KinoTheme.Motion.standard) {
                matchedSources = partial
            }
        }
        guard !Task.isCancelled else { return }
        matchedSources = results
    }

    private func loadDetail(forceRefresh: Bool) async {
        let targetItem = currentItem
        tmdbTask?.cancel()
        tmdbTask = nil
        guard let site = container.store.site(for: targetItem.siteId) ?? container.activeSite else {
            isLoadingDetail = false
            detailError = "未找到对应站点（\(targetItem.siteName)）"
            return
        }

        isLoadingDetail = true
        detailError = nil

        do {
            let fetched = try await container.tvboxClient.fetchDetail(
                site: site,
                vodId: targetItem.vodId,
                fallbackItem: targetItem,
                forceRefresh: forceRefresh
            )
            guard !Task.isCancelled, currentItem.id == targetItem.id else { return }
            detail = fetched
            isLoadingDetail = false

            let historyName = container.store.historyItem(for: targetItem.id)?.routeName
            selectedRouteIndex = fetched.routes.firstIndex { $0.name == historyName && !$0.episodes.isEmpty }
                ?? fetched.routes.firstIndex { !$0.episodes.isEmpty } ?? 0

            // Async non-blocking TMDB metadata & episode stills backfill (never delays detail render or playback).
            tmdbTask = Task {
                await loadTMDBMetadata(for: fetched, target: targetItem)
            }

            if !consumedIntent, targetItem.id == item.id, tabActive {
                consumedIntent = true
                if let initialEpisodeIndex {
                    let number = initialEpisodeIndex + 1
                    if let match = PlaybackSelection.find(number: number, routes: fetched.routes, preferred: selectedRouteIndex) {
                        selectedRouteIndex = match.route
                        startPlayback(routeIndex: match.route, episodeIndex: match.episode)
                    } else {
                        playError = "未能确认第 \(number) 集，请手动选集。"
                    }
                } else if autoplay {
                    playPrimaryAction()
                }
            }
        } catch {
            guard !Task.isCancelled, currentItem.id == targetItem.id else { return }
            isLoadingDetail = false
            detailError = error.localizedDescription
        }
    }

    private func loadTMDBMetadata(for fetched: VodDetail, target: VodItem) async {
        guard !Task.isCancelled else { return }
        guard !container.tmdbToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            tmdbMetadata = nil
            tmdbEpisodes = []
            return
        }
        let episodeCount = fetched.routes.map(\.episodes.count).max() ?? 0
        let inferredType: DiscoverMediaType = episodeCount > 1 ? .tv : .movie
        let year = Int(fetched.vodYear ?? target.vodYear ?? "")
        let discoverItem = DiscoverItem(
            id: "vod-metadata::\(target.id)",
            sourceKind: .tmdb,
            mediaType: inferredType,
            title: fetched.vodName.isEmpty ? target.vodName : fetched.vodName,
            year: year,
            overview: fetched.cleanSynopsis,
            posterURL: fetched.vodPic.isEmpty ? target.vodPic : fetched.vodPic,
            genres: (fetched.typeName ?? target.typeName)?
                .split(whereSeparator: { "/,，·".contains($0) })
                .map(String.init) ?? []
        )
        guard let metadata = await container.discoverService.fetchDetailMetadata(
            for: discoverItem,
            tmdbToken: container.tmdbToken,
            omdbKey: container.omdbApiKey,
            mdblistKey: container.mdblistApiKey,
            baseURL: container.tmdbCustomBaseURL,
            imageBaseURL: container.tmdbCustomImageBaseURL
        ) else {
            return
        }
        guard !Task.isCancelled, currentItem.id == target.id else { return }
        tmdbMetadata = metadata

        let parts = metadata.itemId.split(separator: ":")
        guard inferredType != .movie,
              parts.count >= 3,
              let tmdbId = Int(parts[2]) else {
            tmdbEpisodes = []
            return
        }
        let inferredSeason = SeasonTitles.parse(fetched.vodName.isEmpty ? target.vodName : fetched.vodName).season ?? 1
        let episodes = (try? await TMDBMetadataClient.fetchSeasonEpisodes(
            tmdbId: tmdbId,
            seasonNumber: inferredSeason,
            token: container.tmdbToken,
            baseURL: container.tmdbCustomBaseURL.isEmpty ? nil : container.tmdbCustomBaseURL,
            imageBaseURL: container.tmdbCustomImageBaseURL.isEmpty ? nil : container.tmdbCustomImageBaseURL
        )) ?? []
        guard !Task.isCancelled, currentItem.id == target.id else { return }
        tmdbEpisodes = episodes
    }

    private func cancelResolution() {
        resolutionID = UUID()
        resolutionTask?.cancel()
        resolutionTask = nil
        isResolvingPlayURL = false
        failedEpisode = nil
    }

    private var alternateEpisode: (route: Int, episode: Int)? {
        guard let failedEpisode else { return nil }
        for offset in 1..<max(1, routes.count) {
            let index = (selectedRouteIndex + offset) % routes.count
            if let ep = PlaybackSelection.index(named: failedEpisode.name, in: routes[index]) {
                return (index, ep)
            }
        }
        return nil
    }

    private func playPrimaryAction() {
        guard let route = currentRoute, !route.episodes.isEmpty else {
            playError = "暂无可播放线路，请选择其他片源。"
            return
        }
        if let hist = watchHistory {
            guard let index = PlaybackSelection.index(named: hist.episodeName, in: route) else {
                playError = "当前线路未找到上次观看的剧集，请手动选集。"
                return
            }
            startPlayback(routeIndex: selectedRouteIndex, episodeIndex: index)
        } else {
            let first = PlaybackSelection.index(number: 1, in: route) ?? 0
            startPlayback(routeIndex: selectedRouteIndex, episodeIndex: first)
        }
    }

    private func startPlayback(routeIndex: Int, episodeIndex: Int, download: Bool = false) {
        guard let site = activeSite,
              routes.indices.contains(routeIndex),
              routes[routeIndex].episodes.indices.contains(episodeIndex) else { return }

        let route = routes[routeIndex]
        let episode = route.episodes[episodeIndex]
        let needsLazyToken = site.subscriptionType == .catvod
            || site.apiType == 3
            || site.apiType == 4
            || site.apiType == 10
            || site.apiType == 11
            || site.apiType == 13
            || site.apiType == 14
            || !TVBoxClient.isDirectMediaURL(episode.url)
            || CloudPanPlayToken.parse(episode.url) != nil
            || CloudShareLink.parse(urlString: episode.url) != nil

        if download && resolvingDownload && isResolvingPlayURL && failedEpisode?.url == episode.url { return }
        cancelResolution()
        let token = resolutionID
        resolvingDownload = download
        failedEpisode = episode
        isResolvingPlayURL = true
        playError = nil
        missingCloudProvider = nil

        resolutionTask = Task { @MainActor in
            do {
                let resolved = try await container.tvboxClient.resolvePlayURL(
                    site: site,
                    flag: route.name,
                    rawEpisodeURL: episode.url
                )
                guard !Task.isCancelled, token == resolutionID, tabActive else { return }
                guard let finalURL = TVBoxClient.playableURL(from: resolved.url, site: site),
                      !resolved.url.isEmpty else {
                    throw TVBoxClientError.playURLNotFound
                }

                if download {
                    guard ["http", "https"].contains(finalURL.scheme?.lowercased() ?? ""),
                          finalURL.pathExtension.lowercased() != "mpd" else { throw OfflineIssue.unsupported }
                    let record = OfflineDownloadManager.shared.enqueue(
                        title: detail?.vodName ?? currentItem.vodName,
                        subtitle: "\(KinoEpisodeTitle.clean(episode.name)) · \(route.name)",
                        posterURL: detail?.vodPic ?? currentItem.vodPic,
                        url: finalURL, headers: resolved.headers ?? [:]
                    )
                    isResolvingPlayURL = false
                    failedEpisode = nil
                    cacheMessage = record.status == .completed ? "本集已缓存。" : "已在离线队列中 · \(record.subtitle)"
                    return
                }

                let playbackEpisodes: [PlaybackEpisode] = route.episodes.map { ep in
                    let epURL = TVBoxClient.playableURL(from: ep.url, site: site) ?? finalURL
                    return PlaybackEpisode(
                        id: "\(route.name)-\(ep.index)",
                        title: ep.name,
                        url: ep.index == episodeIndex ? finalURL : epURL,
                        headers: ep.index == episodeIndex ? (resolved.headers ?? [:]) : [:],
                        rawPlayToken: needsLazyToken ? ep.url : nil
                    )
                }

                var startTime: TimeInterval = 0
                if let hist = watchHistory,
                   PlaybackSelection.index(named: hist.episodeName, in: route) == episodeIndex,
                   hist.position > 5,
                   (hist.duration <= 0 || hist.position < hist.duration * 0.95) {
                    startTime = hist.position
                }

                let memory = container.store.showMemory(for: showId)
                let initialSpeed: Float
                if container.rememberSpeedAcrossEpisodes {
                    initialSpeed = Float(memory.preferredSpeed > 0.4 ? memory.preferredSpeed : (watchHistory?.speed ?? 1.0))
                } else {
                    initialSpeed = 1.0
                }

                let activeDetail = detail
                let vodName = (activeDetail?.vodName.isEmpty == false ? activeDetail?.vodName : nil) ?? currentItem.vodName
                let vodPic = (activeDetail?.vodPic.isEmpty == false ? activeDetail?.vodPic : nil) ?? currentItem.vodPic

                let ctx = VodPlaybackContext(
                    showId: showId,
                    siteId: site.id,
                    siteName: site.name,
                    vodId: currentItem.vodId,
                    vodName: vodName,
                    vodPic: vodPic,
                    vodRemarks: activeDetail?.vodRemarks ?? currentItem.vodRemarks,
                    routeName: route.name,
                    routeIndex: routeIndex,
                    danmuUrl: resolved.danmu ?? activeDetail?.danmuUrl
                )

                let request = PlaybackMediaRequest(
                    id: "\(showId)::\(routeIndex)::\(episodeIndex)",
                    title: vodName,
                    subtitle: "\(KinoEpisodeTitle.clean(episode.name)) · \(route.name)",
                    url: finalURL,
                    headers: resolved.headers ?? [:],
                    isLive: false,
                    startTime: startTime,
                    introSkipSeconds: memory.introSkipSeconds,
                    outroSkipSeconds: memory.outroSkipSeconds,
                    initialPlaybackRate: initialSpeed,
                    preferredEngine: .auto,
                    danmuKeyword: vodName,
                    episodes: playbackEpisodes,
                    currentEpisodeIndex: episodeIndex,
                    vodContext: ctx
                )

                guard !Task.isCancelled, token == resolutionID, tabActive else { return }
                isResolvingPlayURL = false
                failedEpisode = nil
                container.presentPlayer(request: request)
            } catch let cloudErr as CloudDriveError {
                guard !Task.isCancelled, token == resolutionID, tabActive else { return }
                isResolvingPlayURL = false
                missingCloudProvider = cloudErr.missingProvider
                playError = cloudErr.localizedDescription
            } catch {
                guard !Task.isCancelled, token == resolutionID, tabActive else { return }
                isResolvingPlayURL = false
                missingCloudProvider = nil
                playError = error.localizedDescription
            }
        }
    }
}

// MARK: - Per-Show Playback Memory Editor (Intro/Outro Skip & Speed)

private struct ShowMemoryEditorSheet: View {
    @EnvironmentObject private var container: AppContainer
    @Environment(\.dismiss) private var dismiss

    let showId: String
    let showTitle: String

    @State private var introSkip: Double = 0
    @State private var outroSkip: Double = 0
    @State private var preferredSpeed: Double = 1.0

    private let skipPresets: [Double] = [0, 30, 60, 90, 120, 150]
    private let speedPresets: [Double] = [0.75, 1.0, 1.25, 1.5, 2.0]

    var body: some View {
        NavigationStack {
            ZStack {
                ObsidianBackdrop(accentIntensity: 0.7)

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 18) {
                        Text(showTitle)
                            .font(KinoTheme.Typography.sectionTitle)
                            .foregroundStyle(KinoTheme.Palette.textPrimary)

                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("跳过片头")
                                    .font(KinoTheme.Typography.cardTitle)
                                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                                Spacer()
                                Text(introSkip > 0 ? "\(Int(introSkip)) 秒" : "关闭")
                                    .font(KinoTheme.Typography.telemetry)
                                    .foregroundStyle(KinoTheme.Palette.amberBright)
                            }
                            Slider(value: $introSkip, in: 0...240, step: 5)
                                .tint(KinoTheme.Palette.amber)
                            presetChips(values: skipPresets, selected: introSkip, suffix: "s") { introSkip = $0 }
                        }
                        .padding(15)
                        .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.70)

                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("跳过片尾")
                                    .font(KinoTheme.Typography.cardTitle)
                                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                                Spacer()
                                Text(outroSkip > 0 ? "\(Int(outroSkip)) 秒" : "关闭")
                                    .font(KinoTheme.Typography.telemetry)
                                    .foregroundStyle(KinoTheme.Palette.amberBright)
                            }
                            Slider(value: $outroSkip, in: 0...240, step: 5)
                                .tint(KinoTheme.Palette.amber)
                            presetChips(values: skipPresets, selected: outroSkip, suffix: "s") { outroSkip = $0 }
                        }
                        .padding(15)
                        .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.70)

                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("默认倍速")
                                    .font(KinoTheme.Typography.cardTitle)
                                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                                Spacer()
                                Text(String(format: "%.2gx", preferredSpeed))
                                    .font(KinoTheme.Typography.telemetry)
                                    .foregroundStyle(KinoTheme.Palette.amberBright)
                            }
                            HStack(spacing: 8) {
                                ForEach(speedPresets, id: \.self) { sp in
                                    let isSel = abs(preferredSpeed - sp) < 0.01
                                    Button {
                                        KinoHaptics.shared.selection()
                                        preferredSpeed = sp
                                    } label: {
                                        Text(String(format: "%.2gx", sp))
                                            .font(KinoTheme.Typography.telemetry)
                                            .foregroundStyle(isSel ? Color(hex: 0x0B0C10) : KinoTheme.Palette.textSecondary)
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 8)
                                            .background {
                                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                    .fill(isSel ? AnyShapeStyle(KinoTheme.Palette.amberButtonGradient) : AnyShapeStyle(KinoTheme.Palette.surfaceElevated))
                                            }
                                    }
                                    .buttonStyle(KinoPressButtonStyle(scale: 0.985, triggerHaptic: false))
                                }
                            }
                        }
                        .padding(15)
                        .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.70)
                    }
                    .padding(18)
                }
            }
            .navigationTitle("片头片尾与倍速")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        let mem = ShowPlaybackMemory(
                            showId: showId,
                            preferredSpeed: preferredSpeed,
                            introSkipSeconds: introSkip,
                            outroSkipSeconds: outroSkip
                        )
                        container.store.updateShowMemory(mem)
                        KinoHaptics.shared.success()
                        dismiss()
                    }
                    .foregroundStyle(KinoTheme.Palette.amberBright)
                }
            }
            .onAppear {
                let current = container.store.showMemory(for: showId)
                introSkip = current.introSkipSeconds
                outroSkip = current.outroSkipSeconds
                preferredSpeed = current.preferredSpeed
            }
        }
        .kinoThemedColorScheme()
    }

    private func presetChips(values: [Double], selected: Double, suffix: String, onSelect: @escaping (Double) -> Void) -> some View {
        HStack(spacing: 6) {
            ForEach(values, id: \.self) { val in
                let active = abs(selected - val) < 0.5
                Button {
                    KinoHaptics.shared.selection()
                    onSelect(val)
                } label: {
                    Text(val == 0 ? "关" : "\(Int(val))\(suffix)")
                        .font(KinoTheme.Typography.micro)
                        .foregroundStyle(active ? Color(hex: 0x0B0C10) : KinoTheme.Palette.textSecondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background {
                            Capsule(style: .continuous)
                                .fill(active ? AnyShapeStyle(KinoTheme.Palette.amberButtonGradient) : AnyShapeStyle(KinoTheme.Palette.surfaceElevated))
                        }
                }
                .buttonStyle(KinoPressButtonStyle(scale: 0.985, triggerHaptic: false))
            }
        }
    }
}
