import SwiftUI

/// Full-bleed cover-painted Discover Detail page with multi-platform rating badges,
/// season selector, cast carousel, and background silent cross-source aggregation.
struct DiscoverDetailView: View {
    @EnvironmentObject private var container: AppContainer
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.kinoAccentPalette) private var accentPalette

    let item: DiscoverItem

    private enum Route: Hashable {
        case vodDetail(VodDetailRoute)
        case biliDetail(BiliDetailTarget)
    }

    @State private var metadata: DiscoverDetailMetadata?
    @State private var isLoadingMetadata: Bool = true
    @State private var selectedSeason: Int = 1
    @State private var seasonEpisodes: [DiscoverEpisodeInfo] = []
    @State private var isLoadingEpisodes: Bool = false

    @State private var heroPaint: KinoCoverPaint?
    @State private var scrollOffset: CGFloat = 0
    @State private var viewportWidth: CGFloat = 393
    @State private var isSynopsisExpanded: Bool = false
    @State private var didTrackDetailPush: Bool = false

    // Silent background cross-source discovery
    @State private var matchedVodSources: [VodItem] = []
    @State private var matchedBiliTargets: [(label: String, subtitle: String, cover: String, target: BiliDetailTarget)] = []
    @State private var isDiscoveringSources: Bool = false
    @State private var sourceTask: Task<Void, Never>?

    @State private var selectedVodRoute: VodDetailRoute?
    @State private var selectedBiliTarget: BiliDetailTarget?

    private var heroHeight: CGFloat {
        horizontalSizeClass == .regular ? 520 : 460
    }

    private var canvasColor: Color {
        heroPaint?.color ?? KinoTheme.Palette.canvas
    }

    private var primaryInk: Color {
        heroPaint?.primaryInk ?? KinoTheme.Palette.textPrimary
    }

    private var secondaryInk: Color {
        heroPaint?.secondaryInk ?? KinoTheme.Palette.textSecondary
    }

    private var isDarkCanvas: Bool {
        heroPaint?.isDark ?? true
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
                .animation(.easeInOut(duration: 0.35), value: heroPaint?.red)

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    heroHeader
                        .background(
                            GeometryReader { geo in
                                Color.clear.preference(
                                    key: DiscoverDetailScrollKey.self,
                                    value: geo.frame(in: .named("discoverDetailScroll")).minY
                                )
                            }
                        )

                    VStack(alignment: .leading, spacing: 22) {
                        matchedSourcesSection

                        if !effectiveOverview.isEmpty {
                            synopsisSection
                        }

                        if !seasons.isEmpty {
                            seasonsAndEpisodesSection
                        }

                        if let cast = metadata?.cast, !cast.isEmpty {
                            castCarouselSection(cast)
                        }
                    }
                    .frame(maxWidth: 1080, alignment: .leading)
                    .padding(.horizontal, KinoLayoutMetrics.horizontalPadding(forWidth: viewportWidth, isRegular: horizontalSizeClass == .regular))
                    .padding(.top, 12)
                    .padding(.bottom, 52)
                    .frame(maxWidth: .infinity)
                }
            }
            .coordinateSpace(name: "discoverDetailScroll")
            .onPreferenceChange(DiscoverDetailScrollKey.self) { val in
                scrollOffset = min(val, heroHeight)
            }
            .ignoresSafeArea(edges: .top)
        }
        .readViewportWidth($viewportWidth)
        .navigationTitle(effectiveTitle)
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(isPresented: Binding(
            get: { selectedVodRoute != nil },
            set: { if !$0 { selectedVodRoute = nil } }
        )) {
            if let route = selectedVodRoute {
                VodDetailView(item: route.item, initialAlternatives: route.initialAlternatives)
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
        .task(id: item.id) {
            selectedSeason = SeasonTitles.parse(item.title).season ?? 1
            await loadMetadata()
            startSourceDiscovery()
        }
        .task(id: "\(item.id)-s\(selectedSeason)") {
            await loadSeasonEpisodesIfNeeded()
        }
        .onChange(of: container.activePlaybackRequest != nil) { isPlaying in
            // Thermal guard: pause background source discovery while fullscreen player is active
            if isPlaying {
                stopSourceDiscovery()
            } else if matchedVodSources.isEmpty && !isDiscoveringSources {
                startSourceDiscovery()
            }
        }
        .onAppear {
            if !didTrackDetailPush {
                didTrackDetailPush = true
                container.pushDetailView()
            }
        }
        .onDisappear {
            stopSourceDiscovery()
            if didTrackDetailPush {
                didTrackDetailPush = false
                container.popDetailView()
            }
        }
    }

    // MARK: - Hero Header

    private var heroHeader: some View {
        let hPad = KinoLayoutMetrics.horizontalPadding(forWidth: viewportWidth, isRegular: horizontalSizeClass == .regular)
        return ZStack(alignment: .bottomLeading) {
            KinoFullBleedBackdrop(
                urlString: effectiveArtworkURL,
                height: heroHeight,
                scrollOffset: scrollOffset,
                onPaintResolved: { paint in
                    heroPaint = paint
                }
            )

            VStack(alignment: .leading, spacing: 10) {
                if let logoURL = metadata?.logoURL, !logoURL.isEmpty {
                    KinoPosterImage(
                        urlString: logoURL,
                        cornerRadius: 0,
                        placeholderIcon: "film",
                        maxPixelSize: 480,
                        showBorder: false
                    )
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: 240, maxHeight: 72, alignment: .leading)
                } else {
                    Text(effectiveTitle)
                        .font(.system(size: horizontalSizeClass == .regular ? 34 : 28, weight: .bold))
                        .foregroundStyle(primaryInk)
                        .lineLimit(2)
                }

                if let orig = effectiveOriginalTitle, !orig.isEmpty, orig != effectiveTitle {
                    Text(orig)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(secondaryInk)
                        .lineLimit(1)
                }

                metadataFactsLine

                if !allRatings.isEmpty {
                    KinoRatingBadgeRow(values: allRatings, size: 12.5, onPicture: true)
                }
            }
            .padding(.horizontal, hPad)
            .padding(.bottom, 20)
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

    private var matchedSourcesSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                if let primaryVod = matchedVodSources.first {
                    KinoCapsulePlayButton(
                        title: "立即播放 · \(primaryVod.siteName)",
                        systemImage: "play.fill",
                        accentColor: accentPalette.primary
                    ) {
                        selectedVodRoute = VodDetailRoute(item: primaryVod, initialAlternatives: matchedVodSources)
                    }
                } else if let primaryBili = matchedBiliTargets.first {
                    KinoCapsulePlayButton(
                        title: "B站播放 · \(primaryBili.label)",
                        systemImage: "play.tv.fill",
                        accentColor: accentPalette.primary
                    ) {
                        selectedBiliTarget = primaryBili.target
                    }
                } else {
                    HStack(spacing: 10) {
                        if isDiscoveringSources {
                            KinoBreathingDotsView(color: primaryInk)
                        } else {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(primaryInk)
                        }
                        Text(isDiscoveringSources ? "正在并发匹配全站片源…" : "暂无自动匹配结果")
                            .font(.system(size: 14, weight: .semibold, design: .rounded))
                            .foregroundStyle(primaryInk)
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    .kinoLiquidGlass(interactive: false, in: Capsule(style: .continuous))
                }

                Spacer()

                Button {
                    KinoHaptics.shared.tap()
                    container.triggerVodSearch(keyword: SeasonTitles.query(for: effectiveTitle))
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                        Text("全网搜")
                    }
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(primaryInk)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .kinoLiquidGlass(interactive: true, in: Capsule(style: .continuous))
                }
                .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))
            }

            if !matchedVodSources.isEmpty || !matchedBiliTargets.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("已匹配片源 (\(matchedVodSources.count + matchedBiliTargets.count))")
                            .font(KinoTheme.Typography.sectionTitle)
                            .foregroundStyle(primaryInk)
                        if isDiscoveringSources {
                            ProgressView()
                                .scaleEffect(0.75)
                                .tint(primaryInk)
                        }
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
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
                                            .fill(isDarkCanvas ? Color.white.opacity(0.08) : Color.black.opacity(0.06))
                                    )
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                                            .strokeBorder(primaryInk.opacity(0.14), lineWidth: 0.6)
                                    }
                                }
                                .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))
                            }

                            ForEach(Array(matchedBiliTargets.enumerated()), id: \.offset) { _, biliEntry in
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
                                            .fill(isDarkCanvas ? Color.white.opacity(0.08) : Color.black.opacity(0.06))
                                    )
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                                            .strokeBorder(primaryInk.opacity(0.14), lineWidth: 0.6)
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
                    withAnimation(KinoTheme.Motion.snappy) {
                        isSynopsisExpanded.toggle()
                    }
                }

            if effectiveOverview.count > 100 {
                Button(isSynopsisExpanded ? "收起简介" : "展开全部") {
                    withAnimation(KinoTheme.Motion.snappy) {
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
                .fill(isDarkCanvas ? Color.white.opacity(0.07) : Color.black.opacity(0.05))
        )
    }

    // MARK: - Seasons & Episodes

    private var seasonsAndEpisodesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("分季与剧集")
                    .font(KinoTheme.Typography.sectionTitle)
                    .foregroundStyle(primaryInk)
                Spacer()
                Menu {
                    ForEach(seasons) { s in
                        Button {
                            selectedSeason = s.number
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

            if !seasonEpisodes.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(seasonEpisodes.prefix(24)) { ep in
                            VStack(alignment: .leading, spacing: 6) {
                                KinoPosterImage(
                                    urlString: ep.stillURL ?? effectiveArtworkURL,
                                    cornerRadius: 12,
                                    placeholderIcon: "tv",
                                    maxPixelSize: 360
                                )
                                .frame(width: 190, height: 107)

                                Text("\(ep.number). \(ep.name)")
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(primaryInk)
                                    .lineLimit(1)

                                if !ep.overview.isEmpty {
                                    Text(ep.overview)
                                        .font(.system(size: 11))
                                        .foregroundStyle(secondaryInk)
                                        .lineLimit(2)
                                }
                            }
                            .frame(width: 190, alignment: .leading)
                        }
                    }
                }
            } else if isLoadingEpisodes {
                ProgressView().tint(primaryInk)
            }
        }
    }

    // MARK: - Cast Carousel

    private func castCarouselSection(_ cast: [DiscoverPerson]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("演职员")
                .font(KinoTheme.Typography.sectionTitle)
                .foregroundStyle(primaryInk)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(cast) { person in
                        VStack(spacing: 6) {
                            KinoPosterImage(
                                urlString: person.avatarURL ?? "",
                                cornerRadius: 34,
                                placeholderIcon: "person.fill",
                                maxPixelSize: 180
                            )
                            .frame(width: 68, height: 68)

                            Text(person.name)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(primaryInk)
                                .lineLimit(1)

                            if let role = person.role, !role.isEmpty {
                                Text(role)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(secondaryInk)
                                    .lineLimit(1)
                            }
                        }
                        .frame(width: 76)
                    }
                }
            }
        }
    }

    // MARK: - Async Tasks

    private func loadMetadata() async {
        isLoadingMetadata = true
        defer { isLoadingMetadata = false }
        if let fetched = await container.discoverService.fetchDetailMetadata(
            for: item,
            tmdbToken: container.tmdbToken,
            omdbKey: container.omdbApiKey
        ) {
            metadata = fetched
            if let firstSeason = fetched.seasons.first?.number, selectedSeason <= 0 {
                selectedSeason = firstSeason
            }
        }
    }

    private func loadSeasonEpisodesIfNeeded() async {
        guard let tmdbId = item.tmdbId,
              item.mediaType != .movie,
              !container.tmdbToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return
        }
        isLoadingEpisodes = true
        defer { isLoadingEpisodes = false }
        if let eps = try? await TMDBMetadataClient.fetchSeasonEpisodes(
            tmdbId: tmdbId,
            seasonNumber: selectedSeason,
            token: container.tmdbToken
        ) {
            seasonEpisodes = eps
        }
    }

    private func startSourceDiscovery() {
        stopSourceDiscovery()
        isDiscoveringSources = true

        let allSites = container.store.mergedSites(includeHidden: false)
        let excluded = Set(container.store.document.searchPrefs.excludedSiteIds)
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
                self.matchedVodSources = partial
            }

            async let biliTask: [(label: String, subtitle: String, cover: String, target: BiliDetailTarget)] = {
                var results: [(String, String, String, BiliDetailTarget)] = []
                let query = SeasonTitles.query(for: title)
                if isAnime, let bangumi = try? await container.bilibiliClient.searchBangumi(keyword: query, page: 1) {
                    for b in bangumi.prefix(2) {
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
                    for v in videos.prefix(4) where VodSourceAggregator.normalizeTitle(v.title).contains(normQuery) || results.isEmpty {
                        results.append((
                            "B站视频",
                            v.title,
                            v.cover,
                            .video(bvid: v.bvid, initialCard: v)
                        ))
                        if results.count >= 3 { break }
                    }
                }
                return results
            }()

            let finalVod = await vodTask
            let finalBili = await biliTask
            if !Task.isCancelled {
                matchedVodSources = finalVod
                matchedBiliTargets = finalBili
                isDiscoveringSources = false
            }
        }
    }

    private func stopSourceDiscovery() {
        sourceTask?.cancel()
        sourceTask = nil
        isDiscoveringSources = false
    }
}

private struct DiscoverDetailScrollKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}
