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
    @State private var showingLayoutEditor: Bool = false

    private var dailyTracks: [MusicTrack] { coordinator.discoverDailyTracks }
    private var appleTopSongs: [MusicTrack] { coordinator.discoverAppleTopSongs }
    private var appleNewAlbums: [AppleMusicAlbumCard] { coordinator.discoverAppleNewAlbums }
    private var neteaseChartTracks: [MusicTrack] { coordinator.discoverNeteaseCharts }
    private var isLoadingFeed: Bool { coordinator.isLoadingDiscoverFeed }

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
            PaperListeningCanvasBackground(palette: palette)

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
        .musicSwipeRightToReturn(isEnabled: true, edgeOnly: true, onDismiss: onDismissToPlayer)
        .task {
            await coordinator.loadDiscoverFeedIfNeeded(force: false)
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
                                    MusicArtworkImage(urlString: MusicArtworkURLNormalizer.upgradeToHD(track.artworkURL), maxPixelSize: 240, isDarkCanvas: palette.isDark)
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
                    VStack(alignment: .leading, spacing: 20) {
                        ForEach(0..<2, id: \.self) { _ in
                            VStack(alignment: .leading, spacing: 12) {
                                KinoSkeletonBlock(cornerRadius: 4).frame(width: 120, height: 16).padding(.horizontal, 24)
                                HStack(spacing: 16) {
                                    ForEach(0..<3, id: \.self) { _ in
                                        VStack(alignment: .leading, spacing: 8) {
                                            KinoSkeletonBlock(cornerRadius: 8).frame(width: 114, height: 114)
                                            KinoSkeletonBlock(cornerRadius: 4).frame(width: 96, height: 12)
                                        }
                                    }
                                }
                                .padding(.horizontal, 24)
                            }
                        }
                    }
                    .padding(.top, 16)
                }
                Color.clear.frame(height: 44)
            }
            .padding(.top, 8)
        }
        .refreshable {
            await Task { @MainActor in
                await coordinator.loadDiscoverFeedIfNeeded(force: true)
            }.value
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
                            .buttonStyle(KinoPressButtonStyle(scale: 0.96))
                            .kinoStaggeredReveal(index: idx)
                        }
                    }
                    .padding(.horizontal, 24)
                }

            case .compactList:
                VStack(spacing: 0) {
                    ForEach(Array(tracks.prefix(8).enumerated()), id: \.element.id) { idx, track in
                        let isCurrent = coordinator.currentTrack?.id == track.id
                        Button {
                            coordinator.play(tracks: tracks, startingAt: idx)
                            onDismissToPlayer()
                        } label: {
                            HStack(spacing: 12) {
                                if isCurrent {
                                    KinoPlayingWaveView(color: palette.vermilion, height: 12)
                                        .frame(width: 22, alignment: .leading)
                                } else {
                                    Text(String(format: "%02d", idx + 1))
                                        .font(.system(size: 12, design: .monospaced))
                                        .foregroundStyle(idx < 3 ? palette.textPrimary : palette.textTertiary)
                                        .frame(width: 22, alignment: .leading)
                                }
                                MusicArtworkImage(urlString: MusicArtworkURLNormalizer.upgradeToHD(track.artworkURL), maxPixelSize: 240, isDarkCanvas: palette.isDark)
                                    .frame(width: 40, height: 40)
                                    .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(track.title)
                                        .font(.system(size: 14.5, weight: isCurrent ? .semibold : .medium))
                                        .foregroundStyle(isCurrent ? palette.vermilion : palette.textPrimary)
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
                            .background(isCurrent ? palette.vermilion.opacity(0.08) : Color.clear)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .kinoStaggeredReveal(index: idx)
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
                                    artworkURL: MusicArtworkURLNormalizer.upgradeToHD(album.artworkURL),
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

    private func performSearch() {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        isSearching = true
        let routingPlan = MusicSourceFilter.selectRoutingPlan(from: coordinator.store.plugins)
        let activePlugins = routingPlan.allActiveSearchPlugins
        let losslessPrimaryIDs = Set(routingPlan.losslessPrimary.map(\.id))
        let storefront = coordinator.store.config.appleStorefront
        Task {
            defer { isSearching = false }
            async let ncmTask = try? coordinator.netease.searchTracks(keyword: query, limit: 12)
            async let appleTask = try? coordinator.appleCatalog.searchTracks(keyword: query, country: storefront, limit: 12)

            // Search only lossless-primary + 1–2 reliable fallback sources (useless/noisy sources are blocked).
            let pluginTracks: [MusicTrack] = await withTaskGroup(of: (Int, [MusicTrack]).self) { group in
                for (idx, plugin) in activePlugins.enumerated() {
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
            // Lossless primary sources first -> NetEase -> Apple Music -> reliable fallback sources
            let primaryPlugins = pluginTracks.filter { $0.pluginID.map { losslessPrimaryIDs.contains($0) } ?? false }
            let fallbackPlugins = pluginTracks.filter { !($0.pluginID.map { losslessPrimaryIDs.contains($0) } ?? false) }

            combined.append(contentsOf: primaryPlugins)
            if let ncm = await ncmTask { combined.append(contentsOf: ncm) }
            if let ap = await appleTask { combined.append(contentsOf: ap) }
            combined.append(contentsOf: fallbackPlugins)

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
