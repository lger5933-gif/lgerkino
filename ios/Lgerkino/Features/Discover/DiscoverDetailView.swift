import SwiftUI
#if canImport(CoreMotion) && os(iOS)
import CoreMotion
#endif

/// Full-bleed cover-painted Discover Detail page with multi-platform rating badges,
/// season selector, cast carousel, and background silent cross-source aggregation.
struct DiscoverDetailView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.kinoGlassTheme) private var rawGlassTheme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @EnvironmentObject private var container: AppContainer
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.kinoAccentPalette) private var accentPalette

    private var glassTheme: KinoGlassTheme { rawGlassTheme.resolved(for: colorScheme) }

    let item: DiscoverItem

    private enum Route: Hashable {
        case vodDetail(VodDetailRoute)
        case biliDetail(BiliDetailTarget)
    }

    @State private var metadata: DiscoverDetailMetadata?
    @State private var isLoadingMetadata: Bool = true
    @Environment(\.kinoIsTabActive) private var tabActive
    @State private var selectedSeason: Int
    @State private var episodeRetry = 0
    @State private var episodeLoadFailed = false
    @State private var sourceID = UUID()
    @State private var rankingSources = false
    @State private var pendingEpisode: Int?
    @State private var episodeNotice = false

    init(item: DiscoverItem) {
        self.item = item
        _selectedSeason = State(initialValue: SeasonTitles.parse(item.title).season ?? 1)
    }
    @State private var seasonEpisodes: [DiscoverEpisodeInfo] = []
    @State private var isLoadingEpisodes: Bool = false
    @State private var selectedEpisodeNumber: Int?
    @State private var showsEpisodeStills: Bool = true

    @State private var heroPaint: KinoCoverPaint?
    @State private var heroScrollBox = KinoHeroScrollBox()
    @State private var gyroMotion = EditorialGyroMotionModel()
    @State private var viewportSize: CGSize = CGSize(width: 393, height: 852)
    @State private var showCompactNavTitle: Bool = false
    @State private var isSynopsisExpanded: Bool = false
    @State private var watchlistBurstCount: Int = 0
    @State private var selectedPerson: DiscoverPerson?
    @State private var selectedSimilarItem: DiscoverItem?

    // Silent background cross-source discovery
    @State private var matchedVodSources: [VodItem] = []
    @State private var matchedBiliTargets: [(label: String, subtitle: String, cover: String, target: BiliDetailTarget)] = []
    @State private var isDiscoveringSources: Bool = false
    @State private var hasCompletedSourceDiscovery: Bool = false
    @State private var sourceTask: Task<Void, Never>?

    @State private var selectedVodRoute: VodDetailRoute?
    @State private var selectedBiliTarget: BiliDetailTarget?

    private var profile: DiscoverLayoutProfile {
        DiscoverLayoutProfile.resolve(
            width: viewportSize.width,
            height: viewportSize.height,
            isRegular: horizontalSizeClass == .regular
        )
    }

    private var viewportWidth: CGFloat { profile.viewportWidth }

    private var heroHeight: CGFloat {
        profile.detailHeroHeight
    }

    private var isInWatchlist: Bool {
        container.store.isInDiscoverWatchlist(id: item.id)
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

    private var effectiveTitle: String {
        if let t = metadata?.title, !t.isEmpty { return t }
        return item.title
    }

    private var effectiveOriginalTitle: String? {
        metadata?.originalTitle ?? item.originalTitle
    }

    private var effectiveOverview: String {
        if let o = metadata?.overview, !o.isEmpty { return o }
        return item.overview
    }

    private var effectiveArtworkURL: String {
        if let backdrop = metadata?.backdropURL, !backdrop.isEmpty { return backdrop }
        if let poster = metadata?.posterURL, !poster.isEmpty { return poster }
        return item.heroArtworkURL
    }

    private var effectivePosterURL: String {
        let metaPoster = metadata?.posterURL?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !metaPoster.isEmpty { return KinoHeroArtwork.highResPoster(metaPoster) }
        let itemPoster = item.posterURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !itemPoster.isEmpty { return KinoHeroArtwork.highResPoster(itemPoster) }
        return effectiveArtworkURL
    }

    private var mergedRatings: DiscoverExternalRatings? {
        switch (item.ratings, metadata?.ratings) {
        case (let lhs?, let rhs?): return rhs.merged(with: lhs)
        case (let lhs?, nil): return lhs
        case (nil, let rhs?): return rhs
        case (nil, nil): return nil
        }
    }

    private var allRatings: [DiscoverRatingValue] {
        DiscoverRatingValue.all(from: mergedRatings)
    }

    private var seasons: [DiscoverSeasonSummary] {
        metadata?.seasons ?? []
    }

    var body: some View {
        ZStack {
            canvasColor
                .ignoresSafeArea()
                .animation(reduceMotion ? nil : KinoTheme.Motion.ambient, value: heroPaint?.red)

            if profile.usesTwoColumnDetail {
                twoColumnTabletBody
            } else {
                singleColumnBody
            }
        }
        .readViewportSize($viewportSize)
        .navigationTitle(showCompactNavTitle ? effectiveTitle : "")
        .navigationBarTitleDisplayMode(.inline)
        .kinoRestoreNavigationPop()
        .navigationDestination(isPresented: Binding(
            get: { selectedVodRoute != nil },
            set: { if !$0 { selectedVodRoute = nil } }
        )) {
            if let route = selectedVodRoute {
                VodDetailView(
                    item: route.item,
                    initialAlternatives: route.initialAlternatives,
                    initialEpisodeIndex: route.initialEpisodeIndex,
                    autoplay: route.autoplay
                )
            }
        }
        .navigationDestination(isPresented: Binding(
            get: { selectedBiliTarget != nil },
            set: { if !$0 { selectedBiliTarget = nil } }
        )) {
            if let target = selectedBiliTarget {
                BilibiliDetailView(target: target)
            }
        }
        .navigationDestination(isPresented: Binding(
            get: { selectedSimilarItem != nil },
            set: { if !$0 { selectedSimilarItem = nil } }
        )) {
            if let similar = selectedSimilarItem {
                DiscoverDetailView(item: similar)
            }
        }
        .sheet(item: $selectedPerson) { person in
            PersonFilmographySheet(person: person) { pickedWork in
                selectedSimilarItem = pickedWork
            }
            .environmentObject(container)
            .environment(\.kinoGlassTheme, container.glassTheme)
            .environment(\.kinoAccentPalette, container.accentPalette)
        }
        .task(id: item.id) {
            // Start cross-source matching immediately using the Discover item title/year
            // instead of blocking behind potentially slow TMDB/Douban/OMDb metadata requests.
            if !hasCompletedSourceDiscovery && !isDiscoveringSources { startSourceDiscovery() }
            if metadata == nil { await loadMetadata() }
            // If metadata resolved a canonical/original title we didn't have yet and nothing matched, retry once.
            if !Task.isCancelled && matchedVodSources.isEmpty && !isDiscoveringSources {
                let metaTitle = metadata?.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let metaOrig = metadata?.originalTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let itemOrig = item.originalTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let hasRefinedTitle = (!metaTitle.isEmpty && metaTitle != item.title)
                    || (!metaOrig.isEmpty && metaOrig != itemOrig)
                if hasRefinedTitle {
                    startSourceDiscovery()
                }
            }
        }
        .alert("未找到对应正片", isPresented: $episodeNotice) {
            Button("好的", role: .cancel) {}
        } message: {
            Text("请换一个片源或在相关视频中手动选择。")
        }
        .task(id: "\(item.id)-s\(selectedSeason)-\(metadata?.itemId ?? "")-\(episodeRetry)") {
            guard metadata != nil, seasonEpisodes.isEmpty else { return }
            await loadSeasonEpisodesIfNeeded()
        }
        .onChange(of: container.activePlaybackRequest != nil) { _ in syncActivity() }
        .onChange(of: scenePhase) { _ in syncActivity() }
        .onChange(of: reduceMotion) { _ in syncActivity() }
        .onChange(of: tabActive) { _ in syncActivity() }
        .onChange(of: container.searchAggregator.excludedSourceIds) { _ in
            matchedVodSources = []
            hasCompletedSourceDiscovery = false
            stopSourceDiscovery()
            syncActivity()
        }
        .onAppear { syncActivity() }
        .onDisappear {
            gyroMotion.stop()
            stopSourceDiscovery()
            pendingEpisode = nil
        }
    }

    private func syncActivity() {
        guard tabActive, scenePhase == .active, container.activePlaybackRequest == nil,
              selectedVodRoute == nil, selectedBiliTarget == nil else {
            gyroMotion.stop()
            stopSourceDiscovery()
            pendingEpisode = nil
            return
        }
        if reduceMotion { gyroMotion.stop(animated: false) } else { gyroMotion.start() }
        if !hasCompletedSourceDiscovery && !isDiscoveringSources {
            startSourceDiscovery()
        }
    }

    // MARK: - Single-Column (Phone / Tablet Portrait) & Two-Column (iPad Wide) Bodies

    private var singleColumnBody: some View {
        ScrollView(showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: 0) {
                heroHeader
                    .kinoLegacyScrollOffsetProbe(coordinateSpace: "discoverDetailScroll")

                VStack(alignment: .leading, spacing: 24) {
                    matchedSourcesSection

                    if !effectiveOverview.isEmpty {
                        synopsisSection
                    }

                    if !seasons.isEmpty {
                        seasonsAndEpisodesSection
                    }

                    if let trailers = metadata?.trailers, !trailers.isEmpty {
                        trailersSection(trailers)
                    }

                    if let cast = metadata?.cast, !cast.isEmpty {
                        castCarouselSection(cast)
                    }

                    if let recs = metadata?.recommendations, !recs.isEmpty {
                        recommendationsSection(recs)
                    }

                    if let metadata {
                        KinoStudioCardsSection(
                            networks: metadata.networks,
                            productionCompanies: metadata.productionCompanies
                        )
                        KinoGenreChipsSection(genres: metadata.genres)
                    }
                }
                .frame(maxWidth: profile.maxContentWidth, alignment: .leading)
                .padding(.horizontal, profile.horizontalPadding)
                .padding(.top, 12)
                .padding(.bottom, 56)
                .frame(maxWidth: .infinity)
            }
        }
        .kinoTrackScrollOffset(coordinateSpace: "discoverDetailScroll") { val in
            heroScrollBox.model.updateDetailOffset(val, heroHeight: heroHeight)
            let shouldShow = val < -(heroHeight * 0.50)
            if showCompactNavTitle != shouldShow {
                showCompactNavTitle = shouldShow
            }
        }
        .ignoresSafeArea(edges: .top)
        .kinoSoftScrollEdge(edges: .top)
    }

    private var twoColumnTabletBody: some View {
        let leftWidth = min(410, max(320, viewportWidth * 0.36))
        return HStack(alignment: .top, spacing: 28) {
            // Left sticky column (38%): Poster, Logo, Ratings, Action CTAs, Sources
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    EditorialGyroPosterCard(
                        urlString: effectivePosterURL,
                        motion: gyroMotion,
                        theme: glassTheme,
                        width: leftWidth - 16,
                        height: (leftWidth - 16) * 1.42,
                        cornerRadius: 18,
                        placeholderIcon: item.mediaType == .anime ? "sparkles.tv" : "film"
                    )

                    KinoClearLogo(
                        urlString: metadata?.logoURL ?? item.logoURL,
                        fallbackTitle: effectiveTitle,
                        maxWidth: leftWidth - 20,
                        maxHeight: 68,
                        fallbackSize: 28,
                        ink: primaryInk
                    )

                    metadataFactsLine

                    if !allRatings.isEmpty {
                        KinoRatingBadgeRow(values: allRatings, size: 12, onPicture: isDarkCanvas)
                    }

                    matchedSourcesSection
                }
                .padding(.bottom, 48)
            }
            .frame(width: leftWidth)

            // Right independent scroll column (62%): Backdrop, Synopsis, Seasons, Trailers, Cast, Recommendations
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 24) {
                    if !effectiveArtworkURL.isEmpty {
                        KinoPosterImage(
                            urlString: effectiveArtworkURL,
                            cornerRadius: 18,
                            placeholderIcon: "film",
                            maxPixelSize: 1024,
                            fallbackTitle: effectiveTitle
                        )
                        .aspectRatio(16 / 9, contentMode: .fit)
                        .task(id: effectiveArtworkURL) {
                            heroPaint = await KinoCoverPainter.shared.paint(for: effectiveArtworkURL)
                        }
                    }

                    if !effectiveOverview.isEmpty {
                        synopsisSection
                    }

                    if !seasons.isEmpty {
                        seasonsAndEpisodesSection
                    }

                    if let trailers = metadata?.trailers, !trailers.isEmpty {
                        trailersSection(trailers)
                    }

                    if let cast = metadata?.cast, !cast.isEmpty {
                        castCarouselSection(cast)
                    }

                    if let recs = metadata?.recommendations, !recs.isEmpty {
                        recommendationsSection(recs)
                    }

                    if let metadata {
                        KinoStudioCardsSection(
                            networks: metadata.networks,
                            productionCompanies: metadata.productionCompanies
                        )
                        KinoGenreChipsSection(genres: metadata.genres)
                    }
                }
                .padding(.bottom, 56)
            }
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: profile.maxContentWidth)
        .padding(.horizontal, profile.horizontalPadding)
        .padding(.top, 12)
        .frame(maxWidth: .infinity)
    }

    // MARK: - Hero Header

    private var heroHeader: some View {
        let hPad = KinoLayoutMetrics.horizontalPadding(forWidth: viewportWidth, isRegular: horizontalSizeClass == .regular)
        let isRegular = horizontalSizeClass == .regular
        let posterWidth: CGFloat = isRegular ? 132 : 96
        let posterHeight: CGFloat = posterWidth * 1.50

        return ZStack(alignment: .bottomLeading) {
            DiscoverDetailBackdropWrapper(
                scrollModel: heroScrollBox.model,
                urlString: effectiveArtworkURL,
                height: heroHeight,
                onPaintResolved: { paint in
                    heroPaint = paint
                }
            )

            HStack(alignment: .bottom, spacing: isRegular ? 20 : 14) {
                // Framed poster print with CoreMotion gyroscope-driven foil/specular sheen (isolated 30Hz updates).
                EditorialGyroPosterCard(
                    urlString: effectivePosterURL,
                    motion: gyroMotion,
                    theme: glassTheme,
                    width: posterWidth,
                    height: posterHeight,
                    cornerRadius: 14,
                    placeholderIcon: item.mediaType == .anime ? "sparkles.tv" : "film"
                )

                VStack(alignment: .leading, spacing: 9) {
                    KinoClearLogo(
                        urlString: metadata?.logoURL ?? item.logoURL,
                        fallbackTitle: effectiveTitle,
                        maxWidth: isRegular ? 260 : 210,
                        maxHeight: isRegular ? 72 : 58,
                        fallbackSize: isRegular ? 32 : 24,
                        ink: primaryInk
                    )
                    .frame(maxWidth: isRegular ? 260 : 210, alignment: .leading)

                    if let orig = effectiveOriginalTitle, !orig.isEmpty, orig != effectiveTitle {
                        Text(orig)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(secondaryInk)
                            .lineLimit(1)
                    }

                    metadataFactsLine

                    if !allRatings.isEmpty {
                        KinoRatingBadgeRow(values: allRatings, size: 12, onPicture: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, hPad)
            .padding(.bottom, 22)
        }
        .frame(height: heroHeight)
    }

    private var metadataFactsLine: some View {
        var facts: [String] = [item.mediaType.displayName]
        if let year = metadata?.year ?? item.year {
            facts.append(String(year))
        }
        if let countries = metadata?.countries, !countries.isEmpty {
            facts.append(countries.prefix(2).joined(separator: "/"))
        }
        let genres = metadata?.genres ?? item.genres
        if !genres.isEmpty {
            facts.append(genres.prefix(3).joined(separator: " · "))
        }
        if let eps = metadata?.episodeCount, eps > 0 {
            facts.append("全 \(eps) 集")
        } else if let mins = metadata?.runtimeMinutes, mins > 0 {
            facts.append("\(mins) 分钟")
        }

        return Text(facts.joined(separator: " · "))
            .font(.system(size: 12.5, weight: .medium, design: .rounded))
            .foregroundStyle(secondaryInk)
            .lineLimit(2)
    }

    // MARK: - Cross-Source Playable Matches Section

    private func actionTitle(for item: VodItem) -> String {
        if let history = container.store.historyItem(for: item.id),
           !PlaybackSelection.finished(history.position, history.duration) {
            return "继续播放"
        }
        return "立即播放"
    }

    private var matchedSourcesSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                if !rankingSources, let primaryVod = matchedVodSources.first {
                    KinoCapsulePlayButton(
                        title: actionTitle(for: primaryVod),
                        systemImage: "play.fill",
                        accentColor: accentPalette.deep
                    ) {
                        stopSourceDiscovery()
                        selectedVodRoute = VodDetailRoute(item: primaryVod, initialAlternatives: matchedVodSources, autoplay: true)
                    }
                } else if !isDiscoveringSources, let primaryBili = matchedBiliTargets.first {
                    KinoCapsulePlayButton(
                        title: primaryBili.label == "B站番剧" ? "查看 B 站番剧" : "查看相关视频",
                        systemImage: "play.tv.fill",
                        accentColor: accentPalette.deep
                    ) {
                        stopSourceDiscovery()
                        selectedBiliTarget = primaryBili.target
                    }
                } else if isDiscoveringSources {
                    HStack(spacing: 10) {
                        KinoBreathingDotsView(color: primaryInk)
                        Text("查找片源中…")
                            .font(.system(size: 14, weight: .semibold, design: .rounded))
                            .foregroundStyle(primaryInk)
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .background(KinoTheme.Palette.surfaceElevated, in: Capsule())
                } else {
                    Button {
                        KinoHaptics.shared.tap()
                        startSourceDiscovery()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(primaryInk)
                            Text("重新查找")
                                .font(.system(size: 14, weight: .semibold, design: .rounded))
                                .foregroundStyle(primaryInk)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .kinoLiquidGlass(interactive: true, in: Capsule(style: .continuous))
                    }
                    .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))
                }

                Spacer(minLength: 4)

                // Independent Watchlist toggle button with celebration burst
                Button {
                    let added = container.store.toggleDiscoverWatchlist(item)
                    if added && !reduceMotion {
                        watchlistBurstCount &+= 1
                        KinoHaptics.shared.success()
                    } else {
                        KinoHaptics.shared.selection()
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: isInWatchlist ? "bookmark.fill" : "bookmark")
                            .font(.system(size: 12.5, weight: .bold))
                        if viewportWidth >= 350 {
                            Text(isInWatchlist && viewportWidth >= 390 ? "已想看" : "想看")
                                .lineLimit(1)
                        }
                    }
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(isInWatchlist ? Color(hex: 0xFAF6EE) : primaryInk)
                    .padding(.horizontal, viewportWidth >= 350 ? 10 : 0)
                    .frame(minWidth: viewportWidth >= 390 ? 92 : 44, minHeight: 44)
                    .background {
                        if isInWatchlist {
                            Capsule().fill(accentPalette.actionGradient)
                        } else {
                            Capsule().fill(primaryInk.opacity(0.09))
                        }
                    }
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: isInWatchlist)
                    .overlay {
                        KinoCelebrateBurstOverlay(trigger: watchlistBurstCount, color: accentPalette.primary)
                    }
                }
                .buttonStyle(KinoPressButtonStyle(scale: 0.95, triggerHaptic: false))
                .accessibilityLabel(isInWatchlist ? "移出想看" : "加入想看")

                Button {
                    KinoHaptics.shared.tap()
                    stopSourceDiscovery()
                    container.triggerVodSearch(keyword: SeasonTitles.query(for: effectiveTitle))
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(primaryInk)
                        .frame(width: 44, height: 44)
                        .kinoLiquidGlass(interactive: true, in: Circle())
                }
                .buttonStyle(KinoPressButtonStyle(scale: 0.94, triggerHaptic: false))
                .accessibilityLabel("全网搜索")
            }

            if !isDiscoveringSources && matchedVodSources.isEmpty {
                Text(matchedBiliTargets.isEmpty ? "暂未找到正片，可尝试全网搜索。" : "暂未找到正片，下方为 B 站相关内容。")
                    .font(.subheadline)
                    .foregroundStyle(secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !matchedVodSources.isEmpty || !matchedBiliTargets.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(matchedVodSources.isEmpty ? "相关内容" : "可选片源")
                            .font(KinoTheme.Typography.sectionTitle)
                            .foregroundStyle(primaryInk)
                        Text("\(matchedVodSources.isEmpty ? matchedBiliTargets.count : matchedVodSources.count)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(secondaryInk)
                        if isDiscoveringSources {
                            KinoIrisLoader()
                                .scaleEffect(0.75)
                                .tint(primaryInk)
                        }
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: 10) {
                            ForEach(matchedVodSources) { source in
                                Button {
                                    KinoHaptics.shared.tap()
                                    selectedVodRoute = VodDetailRoute(item: source, initialAlternatives: matchedVodSources)
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: VodSourceAggregator.is4KSiteName(source.siteName) ? "4k.tv.fill" : "play.rectangle.fill")
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundStyle(accentPalette.bright)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(source.siteName)
                                                .font(.system(size: 13, weight: .semibold))
                                                .foregroundStyle(primaryInk)
                                            Text(source.vodRemarks?.isEmpty == false ? source.vodRemarks! : source.vodName)
                                                .font(.system(size: 10.5))
                                                .foregroundStyle(secondaryInk)
                                                .lineLimit(1)
                                        }
                                    }
                                    .padding(.horizontal, 13)
                                    .padding(.vertical, 10)
                                    .background(
                                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                                            .fill(isDarkCanvas ? Color(hex: EditorialPalette.darkCardHex).opacity(0.88) : Color(hex: EditorialPalette.lightCardHex))
                                    )
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                                            .strokeBorder(primaryInk.opacity(0.12), lineWidth: 0.5)
                                    }
                                }
                                .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))
                            }

                            if !matchedVodSources.isEmpty && !matchedBiliTargets.isEmpty {
                                Divider().frame(height: 30).padding(.horizontal, 4)
                            }
                            ForEach(KinoIndexed(matchedBiliTargets), id: \.offset) { _, biliEntry in
                                Button {
                                    KinoHaptics.shared.tap()
                                    selectedBiliTarget = biliEntry.target
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: "play.tv.fill")
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundStyle(KinoTheme.Palette.bilibiliPink)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(biliEntry.label)
                                                .font(.system(size: 13, weight: .semibold))
                                                .foregroundStyle(primaryInk)
                                            Text(biliEntry.subtitle)
                                                .font(.system(size: 10.5))
                                                .foregroundStyle(secondaryInk)
                                                .lineLimit(1)
                                        }
                                    }
                                    .padding(.horizontal, 13)
                                    .padding(.vertical, 10)
                                    .background(
                                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                                            .fill(isDarkCanvas ? Color(hex: EditorialPalette.darkCardHex).opacity(0.88) : Color(hex: EditorialPalette.lightCardHex))
                                    )
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                                            .strokeBorder(primaryInk.opacity(0.12), lineWidth: 0.5)
                                    }
                                }
                                .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Synopsis

    private var synopsisSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let tagline = metadata?.tagline, !tagline.isEmpty {
                Text("“\(tagline)”")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(primaryInk.opacity(0.88))
            }

            Text(effectiveOverview)
                .font(.system(size: 14))
                .lineSpacing(4)
                .foregroundStyle(secondaryInk)
                .lineLimit(isSynopsisExpanded ? nil : 4)
                .onTapGesture {
                    withAnimation(reduceMotion ? nil : KinoTheme.Motion.snappy) {
                        isSynopsisExpanded.toggle()
                    }
                }

            if effectiveOverview.count > 100 {
                Button(isSynopsisExpanded ? "收起简介" : "展开全部") {
                    withAnimation(reduceMotion ? nil : KinoTheme.Motion.snappy) {
                        isSynopsisExpanded.toggle()
                    }
                }
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(accentPalette.primary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(isDarkCanvas ? Color(hex: EditorialPalette.darkCardHex).opacity(0.86) : Color(hex: EditorialPalette.lightCardHex))
        )
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(primaryInk.opacity(0.08), lineWidth: 0.5)
        }
    }

    // MARK: - Seasons & Episodes

    private var seasonsAndEpisodesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("选集")
                    .font(KinoTheme.Typography.sectionTitle)
                    .foregroundStyle(primaryInk)
                Spacer()
                HStack(spacing: 7) {
                    Button {
                        withAnimation(reduceMotion ? nil : KinoTheme.Motion.snappy) {
                            showsEpisodeStills.toggle()
                        }
                    } label: {
                        Image(systemName: showsEpisodeStills ? "list.bullet" : "rectangle.grid.2x2")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(primaryInk)
                            .frame(width: 40, height: 36)
                            .kinoLiquidGlass(interactive: true, in: Capsule(style: .continuous))
                    }
                    .buttonStyle(KinoPressButtonStyle(scale: 0.985, triggerHaptic: false))
                    .accessibilityLabel(showsEpisodeStills ? "切换到数字选集" : "切换到剧照选集")

                    if !seasons.isEmpty {
                        Menu {
                            ForEach(seasons) { s in
                                Button {
                                    guard selectedSeason != s.number else { return }
                                    seasonEpisodes = []
                                    episodeLoadFailed = false
                                    pendingEpisode = nil
                                    matchedVodSources = []
                                    matchedBiliTargets = []
                                    selectedSeason = s.number
                                    selectedEpisodeNumber = nil
                                    startSourceDiscovery()
                                } label: {
                                    if selectedSeason == s.number {
                                        Label(s.name, systemImage: "checkmark")
                                    } else {
                                        Text(s.name)
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text("第 \(selectedSeason) 季")
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 10, weight: .bold))
                            }
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                            .foregroundStyle(primaryInk)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .kinoLiquidGlass(interactive: true, in: Capsule(style: .continuous))
                        }
                    }
                }
            }

            if !seasonEpisodes.isEmpty {
                if showsEpisodeStills {
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 12) {
                            ForEach(seasonEpisodes) { ep in
                                KinoEpisodeStillCard(
                                    index: ep.number - 1,
                                    title: ep.name,
                                    overview: ep.overview,
                                    stillURL: ep.stillURL,
                                    fallbackURL: effectiveArtworkURL,
                                    durationText: ep.runtimeMinutes.map { "\($0) 分钟" },
                                    isSelected: selectedEpisodeNumber == ep.number
                                ) {
                                    selectEpisode(ep.number)
                                }
                            }
                        }
                    }
                } else {
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 54), spacing: 8)],
                        spacing: 8
                    ) {
                        ForEach(seasonEpisodes) { ep in
                            Button {
                                selectEpisode(ep.number)
                            } label: {
                                Text("\(ep.number)")
                                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                                    .foregroundStyle(selectedEpisodeNumber == ep.number ? Color(hex: 0xFAF6EE) : primaryInk)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 38)
                                    .background(
                                        Capsule(style: .continuous)
                                            .fill(selectedEpisodeNumber == ep.number
                                                ? accentPalette.primary
                                                : primaryInk.opacity(0.08))
                                    )
                            }
                            .buttonStyle(KinoPressButtonStyle(scale: 0.985, triggerHaptic: false))
                        }
                    }
                }
            } else if isLoadingEpisodes {
                KinoIrisLoader().tint(primaryInk)
            } else if episodeLoadFailed {
                Button("分集加载失败，点此重试") { episodeRetry += 1 }
            }
        }
    }

    // MARK: - Trailers, Cast (with Filmography Drill-Down) & Similar Recommendations

    private func trailersSection(_ trailers: [DiscoverVideoClip]) -> some View {
        let cardW = profile.trailerCardWidth
        let cardH = (cardW * 9.0 / 16.0).rounded()
        return VStack(alignment: .leading, spacing: 12) {
            KinoSectionHeader("预告与片花", subtitle: "\(trailers.count) 支")
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(trailers) { clip in
                        Button {
                            KinoHaptics.shared.tap()
                            if let url = clip.watchURL {
                                openURL(url)
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                ZStack {
                                    KinoPosterImage(
                                        urlString: clip.thumbnailURL ?? effectiveArtworkURL,
                                        cornerRadius: 12,
                                        placeholderIcon: "play.rectangle",
                                        maxPixelSize: 480
                                    )
                                    .frame(width: cardW, height: cardH)

                                    Circle()
                                        .fill(Color.black.opacity(0.56))
                                        .frame(width: 42, height: 42)
                                        .overlay {
                                            Image(systemName: "play.fill")
                                                .font(.system(size: 15, weight: .semibold))
                                                .foregroundStyle(Color(hex: 0xFAF6EE))
                                                .offset(x: 1.5)
                                        }
                                }
                                Text(clip.name)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(primaryInk)
                                    .lineLimit(1)
                                    .frame(width: cardW, alignment: .leading)
                            }
                        }
                        .buttonStyle(KinoPressButtonStyle(scale: 0.97, triggerHaptic: false))
                    }
                }
            }
        }
    }

    private func castCarouselSection(_ cast: [DiscoverPerson]) -> some View {
        KinoPeopleCarouselSection(
            title: "演员",
            people: cast,
            avatarSize: profile.castCardWidth - 22,
            onSelectPerson: { person in
                selectedPerson = person
            }
        )
    }

    private func recommendationsSection(_ recs: [DiscoverItem]) -> some View {
        let cardW = min(136, max(108, profile.posterCardWidth))
        return VStack(alignment: .leading, spacing: 12) {
            KinoSectionHeader("相似佳作推荐", subtitle: "探索更多")
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(recs) { rec in
                        Button {
                            KinoHaptics.shared.tap()
                            selectedSimilarItem = rec
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                KinoPosterImage(
                                    urlString: rec.posterURL,
                                    cornerRadius: 11,
                                    placeholderIcon: "film",
                                    maxPixelSize: 360,
                                    fallbackTitle: rec.title
                                )
                                .frame(width: cardW, height: cardW * 1.48)
                                Text(rec.title)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(primaryInk)
                                    .lineLimit(2)
                                    .frame(width: cardW, alignment: .leading)
                            }
                        }
                        .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))
                    }
                }
            }
        }
    }

    private func selectEpisode(_ number: Int) {
        if selectedEpisodeNumber != number { KinoHaptics.shared.tap() }
        selectedEpisodeNumber = number
        if !rankingSources, let vod = matchedVodSources.first {
            pendingEpisode = nil
            stopSourceDiscovery()
            selectedVodRoute = VodDetailRoute(
                item: vod,
                initialAlternatives: matchedVodSources,
                initialEpisodeIndex: number - 1
            )
        } else if isDiscoveringSources || !hasCompletedSourceDiscovery {
            pendingEpisode = number
            if !isDiscoveringSources { startSourceDiscovery() }
        } else {
            episodeNotice = true
        }
    }

    // MARK: - Async Tasks

    private func loadMetadata() async {
        isLoadingMetadata = true
        defer { isLoadingMetadata = false }
        if let fetched = await container.discoverService.fetchDetailMetadata(
            for: item,
            tmdbToken: container.tmdbToken,
            omdbKey: container.omdbApiKey,
            mdblistKey: container.mdblistApiKey,
            baseURL: container.tmdbCustomBaseURL,
            imageBaseURL: container.tmdbCustomImageBaseURL
        ) {
            guard !Task.isCancelled else { return }
            metadata = fetched
            if let firstSeason = fetched.seasons.first?.number, selectedSeason <= 0 {
                selectedSeason = firstSeason
            }
        }
    }

    private func loadSeasonEpisodesIfNeeded() async {
        let tmdbId = item.tmdbId ?? metadata.flatMap { detail -> Int? in
            let parts = detail.itemId.split(separator: ":")
            guard parts.count >= 3, parts[0] == "tmdb" else { return nil }
            return Int(parts[2])
        }
        guard let tmdbId,
              item.mediaType != .movie,
              !container.tmdbToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return
        }
        let season = selectedSeason
        episodeLoadFailed = false
        isLoadingEpisodes = true
        defer { if !Task.isCancelled && selectedSeason == season { isLoadingEpisodes = false } }
        if let eps = try? await TMDBMetadataClient.fetchSeasonEpisodes(
            tmdbId: tmdbId,
            seasonNumber: selectedSeason,
            token: container.tmdbToken,
            baseURL: container.tmdbCustomBaseURL.isEmpty ? nil : container.tmdbCustomBaseURL,
            imageBaseURL: container.tmdbCustomImageBaseURL.isEmpty ? nil : container.tmdbCustomImageBaseURL
        ) {
            guard !Task.isCancelled, season == selectedSeason else { return }
            seasonEpisodes = eps
        } else if !Task.isCancelled && season == selectedSeason {
            episodeLoadFailed = true
        }
    }

    private func startSourceDiscovery() {
        stopSourceDiscovery()
        guard tabActive, scenePhase == .active, container.activePlaybackRequest == nil else { return }
        rankingSources = true
        let token = sourceID
        isDiscoveringSources = true
        hasCompletedSourceDiscovery = false

        let allSites = container.store.mergedSites(includeHidden: false)
        let excluded = Set(container.store.document.searchPrefs.excludedSiteIds)
            .union(container.searchAggregator.excludedSourceIds)
        let title = effectiveTitle
        let orig = effectiveOriginalTitle
        let year = metadata?.year ?? item.year
        let season = (item.mediaType == .movie) ? nil : selectedSeason
        let isAnime = (item.mediaType == .anime)

        sourceTask = Task {
            async let vodTask: [VodItem] = container.vodSourceAggregator.discoverSourcesForTitle(
                title: title,
                originalTitle: orig,
                year: year,
                season: season,
                allSites: allSites,
                excludedSourceIds: excluded
            ) { partial in
                guard sourceID == token else { return }
                // Keep partial matches available for manual source selection.
                self.matchedVodSources = partial
            }

            async let biliTask: [(label: String, subtitle: String, cover: String, target: BiliDetailTarget)] = {
                var results: [(String, String, String, BiliDetailTarget)] = []
                let query = SeasonTitles.query(for: title)
                if isAnime, let bangumi = try? await container.bilibiliClient.searchBangumi(keyword: query, page: 1) {
                    for b in bangumi.prefix(2) where VodSourceAggregator.normalizeTitle(b.title).contains(VodSourceAggregator.normalizeTitle(query)) {
                        results.append((
                            "B站番剧",
                            b.title,
                            b.cover,
                            .bangumi(seasonId: b.seasonId, epId: b.epId, title: b.title, cover: b.cover)
                        ))
                    }
                }
                if let videos = try? await container.bilibiliClient.searchVideos(keyword: query, page: 1) {
                    let normQuery = VodSourceAggregator.normalizeTitle(query)
                    for v in videos.prefix(4) where VodSourceAggregator.normalizeTitle(v.title).contains(normQuery) {
                        results.append((
                            "B站视频",
                            v.title,
                            v.cover,
                            .video(bvid: v.bvid, initialCard: v)
                        ))
                        if results.count >= 3 { break }
                    }
                }
                if !Task.isCancelled && token == sourceID && !results.isEmpty {
                    matchedBiliTargets = results
                }
                return results
            }()

            let finalVod = await vodTask
            guard !Task.isCancelled, token == sourceID else { return }
            rankingSources = false
            let matches = Set(finalVod.map { $0.id })
            let last = container.store.history.first { matches.contains($0.id) }
            if let last, let previous = finalVod.first(where: { $0.id == last.id }) {
                matchedVodSources = [previous] + finalVod.filter { $0.id != last.id }
            } else {
                matchedVodSources = finalVod
            }
            if let number = pendingEpisode, !matchedVodSources.isEmpty {
                pendingEpisode = nil
                selectEpisode(number)
                return
            }
            let finalBili = await biliTask
            if !Task.isCancelled && token == sourceID {
                if pendingEpisode != nil {
                    pendingEpisode = nil
                    episodeNotice = true
                }
                matchedBiliTargets = finalBili
                isDiscoveringSources = false
                hasCompletedSourceDiscovery = true
            }
        }
    }

    private func stopSourceDiscovery() {
        rankingSources = false
        sourceID = UUID()
        sourceTask?.cancel()
        sourceTask = nil
        isDiscoveringSources = false
    }
}

private struct DiscoverDetailBackdropWrapper: View {
    @ObservedObject var scrollModel: KinoHeroScrollModel
    let urlString: String
    let height: CGFloat
    let onPaintResolved: (KinoCoverPaint?) -> Void

    var body: some View {
        KinoFullBleedBackdrop(
            urlString: urlString,
            height: height,
            scrollOffset: scrollModel.clampedOffset,
            onPaintResolved: onPaintResolved
        )
    }
}

// MARK: - Module 7: CoreMotion Gyroscope Poster Foil / Specular Sheen

/// Non-isolated CoreMotion bridge so `stop()` is 100% safe to invoke from `deinit`
/// under Swift 5.10 strict concurrency.
private final class EditorialGyroPump: @unchecked Sendable {
    #if canImport(CoreMotion) && os(iOS)
    private let manager = CMMotionManager()
    private let queue: OperationQueue = {
        let q = OperationQueue()
        q.name = "com.lgerkino.editorial.gyro"
        q.maxConcurrentOperationCount = 1
        q.qualityOfService = .userInteractive
        return q
    }()
    private let lock = NSLock()
    private var isRunning: Bool = false

    func start(onSample: @escaping @Sendable (Double, Double) -> Void) {
        lock.lock()
        guard !isRunning else {
            lock.unlock()
            return
        }
        guard manager.isDeviceMotionAvailable else {
            lock.unlock()
            return
        }
        isRunning = true
        manager.deviceMotionUpdateInterval = 1.0 / 30.0
        lock.unlock()

        manager.startDeviceMotionUpdates(to: queue) { motion, _ in
            guard let attitude = motion?.attitude else { return }
            onSample(attitude.pitch, attitude.roll)
        }
    }

    func stop() {
        lock.lock()
        let wasRunning = isRunning
        isRunning = false
        lock.unlock()
        if wasRunning {
            manager.stopDeviceMotionUpdates()
        }
    }
    #else
    func start(onSample: @escaping @Sendable (Double, Double) -> Void) {}
    func stop() {}
    #endif

    deinit {
        stop()
    }
}

/// Lifecycle-safe, simulator-safe low-pass filtered gyroscope observable.
/// Held in `@State` by `DiscoverDetailView` and observed ONLY by `EditorialGyroPosterCard`
/// so 30Hz motion samples never re-render the rest of the detail scroll tree.
@MainActor
final class EditorialGyroMotionModel: ObservableObject {
    @Published private(set) var tiltX: Double = 0
    @Published private(set) var tiltY: Double = 0

    private let pump = EditorialGyroPump()
    private var baselinePitch: Double?
    private var baselineRoll: Double?
    private var smoothedX: Double = 0
    private var smoothedY: Double = 0
    private var active: Bool = false

    func start() {
        guard !active else { return }
        active = true
        baselinePitch = nil
        baselineRoll = nil
        pump.start { [weak self] pitch, roll in
            Task { @MainActor in
                self?.consume(pitch: pitch, roll: roll)
            }
        }
    }

    func stop(animated: Bool = true) {
        guard active else { return }
        active = false
        pump.stop()
        baselinePitch = nil
        baselineRoll = nil
        smoothedX = 0
        smoothedY = 0
        if tiltX != 0 || tiltY != 0 {
            withAnimation(animated ? .easeOut(duration: 0.32) : nil) {
                tiltX = 0
                tiltY = 0
            }
        }
    }

    private func consume(pitch: Double, roll: Double) {
        guard active else { return }
        if baselinePitch == nil || baselineRoll == nil {
            baselinePitch = pitch
            baselineRoll = roll
            return
        }
        let maxTilt = 0.34 // ~19.5 degrees for full sheen travel
        let rawX = max(-1.0, min(1.0, (roll - (baselineRoll ?? 0)) / maxTilt))
        let rawY = max(-1.0, min(1.0, (pitch - (baselinePitch ?? 0)) / maxTilt))

        // Gentle exponential smoothing for archival, jitter-free foil shimmer.
        let alpha = 0.14
        smoothedX += (rawX - smoothedX) * alpha
        smoothedY += (rawY - smoothedY) * alpha

        if abs(smoothedX - tiltX) > 0.012 || abs(smoothedY - tiltY) > 0.012 {
            tiltX = smoothedX
            tiltY = smoothedY
        }
    }

    deinit {
        pump.stop()
    }
}

/// Subtle angled foil / specular sheen overlay driven by `EditorialGyroMotionModel`.
/// Calm champagne-pearl highlight (zero neon rainbow) that mimics laminated collector print stock.
struct EditorialGyroPosterSheen: View {
    let tiltX: Double
    let tiltY: Double
    var cornerRadius: CGFloat = 14

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let magnitude = min(1.0, sqrt(tiltX * tiltX + tiltY * tiltY))
        let startX = 0.18 + tiltX * 0.38
        let startY = 0.08 + tiltY * 0.32
        let endX = 0.86 + tiltX * 0.34
        let endY = 0.92 + tiltY * 0.28

        ZStack {
            // Diagonal laminated specular band
            LinearGradient(
                stops: [
                    .init(color: Color.white.opacity(0.0), location: 0.0),
                    .init(color: Color(hex: 0xFAF6EE).opacity(0.07 + magnitude * 0.11), location: 0.42),
                    .init(color: Color(hex: 0xFFFFFF).opacity(0.11 + magnitude * 0.14), location: 0.50),
                    .init(color: Color(hex: 0xEDE2CF).opacity(0.05 + magnitude * 0.08), location: 0.58),
                    .init(color: Color.white.opacity(0.0), location: 1.0)
                ],
                startPoint: UnitPoint(x: startX, y: startY),
                endPoint: UnitPoint(x: endX, y: endY)
            )
            .blendMode(.screen)

            // Whisper-soft localized radial catchlight near upper edge
            RadialGradient(
                colors: [
                    Color(hex: 0xFFFDF8).opacity(0.09 + magnitude * 0.09),
                    Color.clear
                ],
                center: UnitPoint(x: 0.5 + tiltX * 0.36, y: 0.28 + tiltY * 0.28),
                startRadius: 4,
                endRadius: 96
            )
            .blendMode(.softLight)
        }
        .clipShape(shape)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Isolated framed poster card observing gyroscope tilt at 30Hz without invalidating the parent view.
private struct EditorialGyroPosterCard: View {
    let urlString: String
    @ObservedObject var motion: EditorialGyroMotionModel
    let theme: KinoGlassTheme
    let width: CGFloat
    let height: CGFloat
    var cornerRadius: CGFloat = 14
    var placeholderIcon: String = "film"

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let rotX = -motion.tiltY * 2.8
        let rotY = motion.tiltX * 2.8

        Group {
            if !urlString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                KinoPosterImage(
                    urlString: urlString,
                    cornerRadius: cornerRadius,
                    placeholderIcon: placeholderIcon,
                    maxPixelSize: 480,
                    showBorder: false
                )
            } else {
                EditorialGrainPlaceholder(
                    theme: theme,
                    icon: placeholderIcon,
                    cornerRadius: cornerRadius,
                    showBorder: false
                )
            }
        }
        .frame(width: width, height: height)
        .overlay {
            EditorialGyroPosterSheen(
                tiltX: motion.tiltX,
                tiltY: motion.tiltY,
                cornerRadius: cornerRadius
            )
        }
        .overlay {
            shape
                .strokeBorder(EditorialPalette.innerStroke(for: theme), lineWidth: 0.6)
                .allowsHitTesting(false)
        }
        .shadow(
            color: EditorialPalette.contactShadow(for: theme),
            radius: 12,
            x: CGFloat(motion.tiltX * -3.5),
            y: CGFloat(7.0 + motion.tiltY * -2.0)
        )
        .shadow(
            color: EditorialPalette.ambientShadow(for: theme),
            radius: 3,
            x: 0,
            y: 2
        )
        .rotation3DEffect(.degrees(rotX), axis: (x: 1, y: 0, z: 0), perspective: 0.55)
        .rotation3DEffect(.degrees(rotY), axis: (x: 0, y: 1, z: 0), perspective: 0.55)
    }
}
