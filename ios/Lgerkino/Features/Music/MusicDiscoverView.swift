import SwiftUI

// MARK: - Space 3: Discover & Cross-Source Search (Pure Monochrome Editorial Feed)

struct MusicDiscoverView: View {
    @ObservedObject var coordinator: MusicPlayerCoordinator
    let palette: MusicCanvasPalette
    let onDismissToPlayer: () -> Void

    @State private var searchText: String = ""
    @State private var isSearching: Bool = false
    @State private var searchResults: [MusicTrack] = []
    @State private var searchScope: SearchScope = .all

    @State private var dailyTracks: [MusicTrack] = []
    @State private var appleTopSongs: [MusicTrack] = []
    @State private var appleNewAlbums: [AppleMusicAlbumCard] = []
    @State private var neteaseChartTracks: [MusicTrack] = []
    @State private var isLoadingFeed: Bool = false
    @State private var showingLayoutEditor: Bool = false

    private enum SearchScope: String, CaseIterable, Identifiable {
        case all = "全部"
        case netease = "网易云"
        case apple = "Apple"
        case plugins = "脚本源"
        var id: String { rawValue }
    }

    private var filteredSearchResults: [MusicTrack] {
        switch searchScope {
        case .all: return searchResults
        case .netease: return searchResults.filter { $0.sourceKind == .netease }
        case .apple: return searchResults.filter { $0.sourceKind == .appleMusic }
        case .plugins: return searchResults.filter { $0.sourceKind == .plugin }
        }
    }

    var body: some View {
        ZStack {
            palette.canvas.ignoresSafeArea()

            VStack(spacing: 0) {
                // Top persistent cross-source search bar + layout editor button
                HStack(spacing: 12) {
                    Button {
                        KinoHaptics.shared.selection()
                        onDismissToPlayer()
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 16, weight: .light))
                            .foregroundStyle(palette.inkStroke)
                            .padding(6)
                    }
                    .buttonStyle(.plain)

                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 13))
                            .foregroundStyle(palette.textTertiary)
                        TextField("跨源搜索歌曲、歌手", text: $searchText)
                            .textFieldStyle(.plain)
                            .font(.system(size: 14))
                            .foregroundStyle(palette.textPrimary)
                            .submitLabel(.search)
                            .onSubmit { performSearch() }
                        if !searchText.isEmpty {
                            Button {
                                searchText = ""
                                searchResults = []
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 13))
                                    .foregroundStyle(palette.textTertiary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(palette.surface, in: Capsule())
                    .overlay(Capsule().stroke(palette.hairline, lineWidth: 0.6))

                    Button {
                        KinoHaptics.shared.selection()
                        showingLayoutEditor = true
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 16, weight: .light))
                            .foregroundStyle(palette.inkStroke)
                            .padding(6)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, 12)

                if !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    searchResultsView
                } else {
                    modularFeedView
                }
            }
        }
        .task {
            await loadFeedIfNeeded()
        }
        .sheet(isPresented: $showingLayoutEditor) {
            discoverLayoutEditorSheet
        }
    }

    // MARK: - Cross-Source Search Results

    private var searchResultsView: some View {
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                ForEach(SearchScope.allCases) { sc in
                    let active = searchScope == sc
                    Button {
                        searchScope = sc
                    } label: {
                        Text(sc.rawValue)
                            .font(.system(size: 13, weight: active ? .semibold : .regular))
                            .foregroundStyle(active ? palette.textPrimary : palette.textSecondary)
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                Button("搜索") { performSearch() }
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(palette.inkStroke)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 10)

            HandDrawnInkDivider(palette: palette).padding(.horizontal, 24)

            if isSearching {
                Spacer()
                ProgressView().tint(palette.textSecondary)
                Spacer()
            } else if filteredSearchResults.isEmpty {
                Spacer()
                Text("输入关键词后按回车搜索全源曲目")
                    .font(.system(size: 14))
                    .foregroundStyle(palette.textTertiary)
                Spacer()
            } else {
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(filteredSearchResults.enumerated()), id: \.element.id) { idx, track in
                            Button {
                                coordinator.play(tracks: filteredSearchResults, startingAt: idx)
                                onDismissToPlayer()
                            } label: {
                                HStack(spacing: 12) {
                                    MusicArtworkImage(urlString: track.artworkURL, maxPixelSize: 160, isDarkCanvas: palette.isDark)
                                        .frame(width: 44, height: 44)
                                        .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(track.title)
                                            .font(.system(size: 15, weight: .medium))
                                            .foregroundStyle(palette.textPrimary)
                                            .lineLimit(1)
                                        Text("\(track.artistDisplay) · \(track.sourceLabel)")
                                            .font(.system(size: 12))
                                            .foregroundStyle(palette.textSecondary)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                }
                                .padding(.horizontal, 24)
                                .padding(.vertical, 10)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.bottom, 40)
                }
            }
        }
    }

    // MARK: - Customizable Modular Editorial Feed

    private var modularFeedView: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 28) {
                let visibleSections = coordinator.store.config.discoverSections.filter(\.isVisible)
                ForEach(visibleSections) { section in
                    renderSection(section)
                }
                if isLoadingFeed && appleTopSongs.isEmpty && neteaseChartTracks.isEmpty {
                    HStack {
                        Spacer()
                        ProgressView().tint(palette.textSecondary)
                        Spacer()
                    }
                    .padding(.top, 40)
                }
                Color.clear.frame(height: 44)
            }
            .padding(.top, 8)
        }
        .refreshable {
            await loadFeedIfNeeded(force: true)
        }
    }

    @ViewBuilder
    private func renderSection(_ section: MusicDiscoverSectionConfig) -> some View {
        switch section.kind {
        case .neteaseDaily:
            if !dailyTracks.isEmpty {
                trackModule(title: section.kind.defaultTitle, tracks: dailyTracks, style: section.style)
            }
        case .appleTopSongs:
            if !appleTopSongs.isEmpty {
                trackModule(title: section.kind.defaultTitle, tracks: appleTopSongs, style: section.style)
            }
        case .appleNewAlbums:
            if !appleNewAlbums.isEmpty {
                albumShelfModule(title: section.kind.defaultTitle, albums: appleNewAlbums)
            }
        case .neteaseCharts:
            if !neteaseChartTracks.isEmpty {
                trackModule(title: section.kind.defaultTitle, tracks: neteaseChartTracks, style: section.style)
            }
        }
    }

    private func trackModule(title: String, tracks: [MusicTrack], style: MusicDiscoverCardStyle) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Text(title)
                    .font(.system(size: 15.5, weight: .semibold))
                    .foregroundStyle(palette.textPrimary)
                HandDrawnInkDivider(palette: palette)
            }
            .padding(.horizontal, 24)

            switch style {
            case .horizontalShelf, .largeCard:
                let cardSize: CGFloat = style == .largeCard ? 154 : 114
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 18) {
                        ForEach(Array(tracks.prefix(16).enumerated()), id: \.element.id) { idx, track in
                            Button {
                                coordinator.play(tracks: tracks, startingAt: idx)
                                onDismissToPlayer()
                            } label: {
                                VStack(alignment: .leading, spacing: 8) {
                                    PhysicalVinylSleeveView(
                                        artworkURL: track.artworkURL,
                                        sleeveSize: cardSize,
                                        isPlaying: false,
                                        palette: palette,
                                        discPeekingRatio: 0.20,
                                        allowDiscSpin: false
                                    )
                                    Text(track.title)
                                        .font(.system(size: 13.5, weight: .medium))
                                        .foregroundStyle(palette.textPrimary)
                                        .lineLimit(1)
                                    Text(track.artistDisplay)
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(palette.textSecondary)
                                        .lineLimit(1)
                                }
                                .frame(width: cardSize + 14, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 24)
                }

            case .compactList:
                VStack(spacing: 0) {
                    ForEach(Array(tracks.prefix(8).enumerated()), id: \.element.id) { idx, track in
                        Button {
                            coordinator.play(tracks: tracks, startingAt: idx)
                            onDismissToPlayer()
                        } label: {
                            HStack(spacing: 12) {
                                Text(String(format: "%02d", idx + 1))
                                    .font(.system(size: 12, design: .monospaced))
                                    .foregroundStyle(idx < 3 ? palette.textPrimary : palette.textTertiary)
                                    .frame(width: 22, alignment: .leading)
                                MusicArtworkImage(urlString: track.artworkURL, maxPixelSize: 160, isDarkCanvas: palette.isDark)
                                    .frame(width: 40, height: 40)
                                    .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(track.title)
                                        .font(.system(size: 14.5, weight: .medium))
                                        .foregroundStyle(palette.textPrimary)
                                        .lineLimit(1)
                                    Text(track.artistDisplay)
                                        .font(.system(size: 12))
                                        .foregroundStyle(palette.textSecondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                            }
                            .padding(.horizontal, 24)
                            .padding(.vertical, 8)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func albumShelfModule(title: String, albums: [AppleMusicAlbumCard]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Text(title)
                    .font(.system(size: 15.5, weight: .semibold))
                    .foregroundStyle(palette.textPrimary)
                HandDrawnInkDivider(palette: palette)
            }
            .padding(.horizontal, 24)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 18) {
                    ForEach(albums.prefix(15)) { album in
                        Button {
                            openAlbumAndPlay(album)
                        } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                PhysicalVinylSleeveView(
                                    artworkURL: album.artworkURL,
                                    sleeveSize: 118,
                                    isPlaying: false,
                                    palette: palette,
                                    discPeekingRatio: 0.22,
                                    allowDiscSpin: false
                                )
                                Text(album.title)
                                    .font(.system(size: 13.5, weight: .medium))
                                    .foregroundStyle(palette.textPrimary)
                                    .lineLimit(1)
                                Text(album.artist)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(palette.textSecondary)
                                    .lineLimit(1)
                            }
                            .frame(width: 134, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 24)
            }
        }
    }

    // MARK: - Discover Layout Customizer Sheet

    private var discoverLayoutEditorSheet: some View {
        NavigationStack {
            List {
                ForEach(coordinator.store.config.discoverSections) { sec in
                    HStack {
                        Toggle(isOn: Binding(
                            get: { sec.isVisible },
                            set: { val in
                                coordinator.store.updateConfig { cfg in
                                    if let idx = cfg.discoverSections.firstIndex(where: { $0.kind == sec.kind }) {
                                        cfg.discoverSections[idx].isVisible = val
                                    }
                                }
                            }
                        )) {
                            Text(sec.kind.defaultTitle)
                                .font(.system(size: 14.5))
                        }

                        Picker("", selection: Binding(
                            get: { sec.style },
                            set: { newStyle in
                                coordinator.store.updateConfig { cfg in
                                    if let idx = cfg.discoverSections.firstIndex(where: { $0.kind == sec.kind }) {
                                        cfg.discoverSections[idx].style = newStyle
                                    }
                                }
                            }
                        )) {
                            ForEach(MusicDiscoverCardStyle.allCases) { st in
                                Text(st.displayName).tag(st)
                            }
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                    }
                }
                .onMove { from, to in
                    coordinator.store.updateConfig { cfg in
                        cfg.discoverSections.move(fromOffsets: from, toOffset: to)
                    }
                }
            }
            .navigationTitle("定制发现页模块")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) { EditButton() }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { showingLayoutEditor = false }
                }
            }
        }
        .preferredColorScheme(palette.preferredColorScheme)
    }

    // MARK: - Data Actions

    private func loadFeedIfNeeded(force: Bool = false) async {
        if !force && !appleTopSongs.isEmpty { return }
        isLoadingFeed = true
        let sf = coordinator.store.config.appleStorefront

        async let appleSongsTask = try? coordinator.appleCatalog.fetchTopSongs(storefront: sf, limit: 25)
        async let appleAlbumsTask = try? coordinator.appleCatalog.fetchNewAlbums(storefront: sf, limit: 18)
        async let ncmChartsTask = try? coordinator.netease.fetchOfficialChartTracks(limit: 20)
        async let dailyTask: [MusicTrack]? = coordinator.netease.isAuthenticated
            ? (try? await coordinator.netease.fetchDailyRecommendations())
            : nil

        if let s = await appleSongsTask { appleTopSongs = s }
        if let a = await appleAlbumsTask { appleNewAlbums = a }
        if let c = await ncmChartsTask { neteaseChartTracks = c }
        if let d = await dailyTask { dailyTracks = d }
        isLoadingFeed = false
    }

    private func performSearch() {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        isSearching = true
        let enabledPlugins = coordinator.store.plugins.filter { $0.isEnabled && !$0.isLXFormat }
        let storefront = coordinator.store.config.appleStorefront
        Task {
            defer { isSearching = false }
            async let ncmTask = try? coordinator.netease.searchTracks(keyword: query, limit: 12)
            async let appleTask = try? coordinator.appleCatalog.searchTracks(keyword: query, country: storefront, limit: 12)

            // Search enabled plugins concurrently (prioritizing JOOX lossless & user scripts, keeping Bilibili secondary)
            let pluginTracks: [MusicTrack] = await withTaskGroup(of: (Int, [MusicTrack]).self) { group in
                for (idx, plugin) in enabledPlugins.enumerated() {
                    // Avoid redundant GD NetEase search in Discover since native NetEase already searches
                    if plugin.builtinKind == .gdNetease { continue }
                    group.addTask {
                        let res = await coordinator.pluginRuntime.search(keyword: query, plugin: plugin)
                        return (idx, Array(res.prefix(10)))
                    }
                }
                var collected: [(Int, [MusicTrack])] = []
                for await pair in group {
                    collected.append(pair)
                }
                return collected.sorted { $0.0 < $1.0 }.flatMap(\.1)
            }

            let queryAnchor = MusicTrack(sourceKind: .appleMusic, sourceID: "query", title: query, artists: [])
            var combined: [MusicTrack] = []
            // Put JOOX & custom music plugin tracks first (directly playable full studio audio including Jay Chou)
            let primaryPlugins = pluginTracks.filter { $0.pluginID != BuiltinMusicSourceKind.bilibiliAudio.pluginID }
            let bilibiliPlugins = pluginTracks.filter { $0.pluginID == BuiltinMusicSourceKind.bilibiliAudio.pluginID }

            combined.append(contentsOf: primaryPlugins)
            if let ap = await appleTask { combined.append(contentsOf: ap) }
            if let ncm = await ncmTask { combined.append(contentsOf: ncm) }
            combined.append(contentsOf: bilibiliPlugins)

            // Filter out unwanted piano/cover/karaoke/DJ/tutorial clutter unless the user explicitly searched for them
            let filtered = combined.filter { !MusicSourceRouter.isUnwantedDerivative(candidate: $0, for: queryAnchor) }
            searchResults = filtered.isEmpty ? combined : filtered
        }
    }

    private func openAlbumAndPlay(_ album: AppleMusicAlbumCard) {
        Task {
            if let tracks = try? await coordinator.appleCatalog.fetchAlbumTracks(collectionID: album.id, country: coordinator.store.config.appleStorefront),
               !tracks.isEmpty {
                coordinator.play(tracks: tracks, startingAt: 0)
                onDismissToPlayer()
            }
        }
    }
}
