import SwiftUI

// MARK: - Space 3: Discover & Cross-Source Search (Pure Monochrome Editorial Feed)

struct MusicDiscoverView: View {
    @ObservedObject var coordinator: MusicPlayerCoordinator
    let palette: MusicCanvasPalette
    let onDismissToPlayer: () -> Void

    @State private var searchText: String = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var searchFocused: Bool
    @State private var snapshot: MusicSearchStream.Snapshot?
    @State private var runningQuery: String?
    private var isSearching: Bool { searchTask != nil }
    private var searchResults: [MusicTrack] { snapshot?.tracks ?? [] }
    private var mergedResults: MusicResults { snapshot?.merged ?? MusicResults() }
    @State private var showRelated = false
    @State private var searchTask: Task<Void, Never>?
    private var searchFailed: Bool { snapshot?.neteaseFailed == true }
    @State private var albumTask: Task<Void, Never>?
    @State private var openingAlbum: String?
    @State private var failedAlbum: AppleMusicAlbumCard?
    @State private var selectedList: MusicPlaylist?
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
        case .all: return mergedResults.visible(expanded: showRelated)
        case .netease: return searchResults.filter { $0.sourceKind == .netease }
        case .apple: return searchResults.filter { $0.sourceKind == .appleMusic }
        case .plugins: return searchResults.filter { $0.sourceKind == .plugin }
        }
    }

    var body: some View {
        ZStack {
            PaperListeningCanvasBackground(palette: palette)

            VStack(spacing: 0) {
                KinoGlassGroup(spacing: 8) {
                HStack(spacing: 12) {
                    Button {
                        KinoHaptics.shared.selection()
                        onDismissToPlayer()
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 16, weight: .light))
                            .foregroundStyle(palette.inkStroke)
                            .frame(width: 44, height: 44)
                            .kinoLiquidGlass(interactive: true, in: Circle())
                    }
                    .buttonStyle(KinoPressButtonStyle(scale: 0.985, triggerHaptic: false))

                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 13))
                            .foregroundStyle(palette.textTertiary)
                        TextField("跨源搜索歌曲、歌手", text: $searchText)
                            .textFieldStyle(.plain)
                            .font(.system(size: 14))
                            .foregroundStyle(palette.textPrimary)
                            .submitLabel(.search)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .focused($searchFocused)
                            .onSubmit { searchFocused = false; performSearch() }
                        if !searchText.isEmpty {
                            Button {
                                searchText = ""
                                searchFocused = true
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 16))
                                    .foregroundStyle(palette.textSecondary)
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .accessibilityLabel("清空搜索")
                            .buttonStyle(KinoPressButtonStyle(scale: 0.985, triggerHaptic: false))
                        }
                    }
                    .padding(.leading, 14)
                    .padding(.trailing, searchText.isEmpty ? 14 : 0)
                    .frame(minHeight: 44)
                    .kinoLiquidGlass(in: Capsule())

                    Button {
                        KinoHaptics.shared.selection()
                        showingLayoutEditor = true
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 16, weight: .light))
                            .foregroundStyle(palette.inkStroke)
                            .frame(width: 44, height: 44)
                            .kinoLiquidGlass(interactive: true, in: Circle())
                    }
                    .buttonStyle(KinoPressButtonStyle(scale: 0.985, triggerHaptic: false))
                }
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
        .onChange(of: searchText.trimmingCharacters(in: .whitespacesAndNewlines)) { query in
            albumTask?.cancel()
            openingAlbum = nil
            guard runningQuery != query else { return }
            searchTask?.cancel()
            searchTask = nil
            runningQuery = nil
            snapshot = nil
            showRelated = false
            performSearch(debounce: true)
        }
        .onDisappear {
            searchTask?.cancel()
            searchTask = nil
            runningQuery = nil
            albumTask?.cancel()
            openingAlbum = nil
        }
        .alert("专辑加载失败", isPresented: Binding(get: { failedAlbum != nil }, set: { if !$0 { failedAlbum = nil } }),
               presenting: failedAlbum) { album in
            Button("重试") { openAlbumAndPlay(album) }
            Button("取消", role: .cancel) {}
        } message: { album in Text("未能获取《\(album.title)》的曲目，请检查网络或切换音乐地区。") }
        .sheet(item: $selectedList) { list in
            RecommendedListView(coordinator: coordinator, list: list) {
                selectedList = nil
                onDismissToPlayer()
            }
        }
        .sheet(isPresented: $showingLayoutEditor) {
            discoverLayoutEditorSheet
        }
    }

    // MARK: - Cross-Source Search Results

    private var scopePicker: some View {
        HStack(spacing: 8) {
            KinoGlassSegments(items: SearchScope.allCases, selected: searchScope, tint: palette.inkStroke, select: { scope in
                searchFocused = false
                searchScope = scope
            }) { scope, active in
                Text(scope.rawValue)
                    .font(.subheadline.weight(active ? .semibold : .regular))
                    .lineLimit(1)
                    .minimumScaleFactor(0.78)
                    .foregroundStyle(active ? palette.textPrimary : palette.textSecondary)
            }

            Button {
                searchFocused = false
                performSearch()
            } label: {
                ZStack {
                    if runningQuery != nil {
                        ProgressView().tint(palette.textSecondary)
                    } else {
                        Image(systemName: "arrow.clockwise").font(.body.weight(.medium))
                    }
                }
                .foregroundStyle(palette.inkStroke)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
            }
            .disabled(runningQuery != nil)
            .accessibilityLabel(runningQuery == nil ? "立即搜索" : "正在搜索")
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 8)
    }

    private var searchResultsView: some View {
        let visible = filteredSearchResults
        return VStack(spacing: 0) {
            scopePicker
            if isSearching && visible.isEmpty {
                Spacer()
                Text("正在查找歌曲…").font(.subheadline).foregroundStyle(palette.textSecondary)
                Spacer()
            } else if visible.isEmpty {
                Spacer()
                VStack(spacing: 14) {
                    Image(systemName: "music.note.list").font(.title)
                    Text(searchFailed && (searchScope == .all || searchScope == .netease)
                         ? "网易云暂时不可用" : "没有匹配的歌曲，试试其他关键词或音源")
                    Button("重新搜索") { performSearch() }.buttonStyle(.bordered)
                }
                .font(.subheadline)
                .foregroundStyle(palette.textSecondary)
                Spacer()
            } else {
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 0) {
                        ForEach(KinoIndexed(visible), id: \.element.id) { idx, track in
                            Button {
                                // Play the row's own snapshot even if a faster provider inserts above it.
                                coordinator.play(tracks: visible, startingAt: idx)
                                onDismissToPlayer()
                            } label: {
                                resultRow(track, featured: searchScope == .all && mergedResults.top?.id == track.id)
                            }
                            .buttonStyle(KinoPressButtonStyle(scale: 0.98, triggerHaptic: false))
                        }
                        if searchScope == .all && mergedResults.top != nil && mergedResults.tracks.count > 1 {
                            Button {
                                withAnimation(reduceMotion ? nil : KinoTheme.Motion.control) { showRelated.toggle() }
                            } label: {
                                Label(showRelated ? "收起相关歌曲" : "查看其他 \(mergedResults.tracks.count - 1) 首相关歌曲",
                                      systemImage: showRelated ? "chevron.up" : "chevron.down")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(palette.textPrimary)
                                    .frame(minHeight: 44)
                            }
                        }
                        if !isSearching, let offset = snapshot?.nextOffset,
                           searchScope == .netease || (searchScope == .all && (showRelated || mergedResults.tracks.count <= 1)) {
                            Button(searchFailed ? "重新加载网易云" : "加载更多网易云歌曲") {
                                performSearch(offset: offset)
                            }.padding()
                        }
                    }
                    .padding(.bottom, 40)
                }
                .scrollDismissesKeyboard(.interactively)
                .id(searchScope)
            }
        }
    }

    private func resultRow(_ track: MusicTrack, featured: Bool) -> some View {
        let playing = coordinator.currentTrack?.id == track.id && coordinator.isPlaying
        let side: CGFloat = featured ? 68 : 48
        return HStack(spacing: 13) {
            MusicArtworkImage(urlString: track.artworkURL, maxPixelSize: 240, isDarkCanvas: palette.isDark)
                .frame(width: side, height: side)
                .clipShape(RoundedRectangle(cornerRadius: featured ? 11 : 7, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text(track.title)
                    .font(featured ? .headline : .body.weight(.medium))
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)
                Text("\(track.artistDisplay) · \(track.sourceLabel)")
                    .font(.footnote)
                    .foregroundStyle(palette.textSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if playing || featured {
                Image(systemName: playing ? "waveform" : "play.fill")
                    .foregroundStyle(palette.inkStroke)
                    .accessibilityLabel(playing ? "正在播放" : "播放")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, featured ? 13 : 9)
        .background {
            if featured {
                RoundedRectangle(cornerRadius: 19, style: .continuous)
                    .fill(palette.inkStroke.opacity(palette.isDark ? 0.10 : 0.055))
            }
        }
        .contentShape(Rectangle())
        .padding(.horizontal, 16)
        .padding(.vertical, featured ? 6 : 0)
    }

    // MARK: - Customizable Modular Editorial Feed

    private var modularFeedView: some View {
        ScrollView(showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: 28) {
                let visibleSections = coordinator.store.config.discoverSections.filter(\.isVisible)
                if !visibleSections.contains(where: { $0.kind == .neteaseDaily }) { playlistShelf }
                ForEach(visibleSections) { section in
                    renderSection(section)
                    if section.kind == .neteaseDaily { playlistShelf }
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
                    LazyHStack(alignment: .top, spacing: 18) {
                        ForEach(KinoIndexed(tracks), id: \.element.id) { idx, track in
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
                    ForEach(KinoIndexed(tracks), id: \.element.id) { idx, track in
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
                        .buttonStyle(KinoPressButtonStyle(scale: 0.985, triggerHaptic: false))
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
                LazyHStack(alignment: .top, spacing: 18) {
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
                                .overlay {
                                    if openingAlbum == album.id {
                                        ProgressView().tint(.white).padding(12).background(.black.opacity(0.65), in: Circle())
                                    }
                                }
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
                        .buttonStyle(KinoPressButtonStyle(scale: 0.985, triggerHaptic: false))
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

    @ViewBuilder private var playlistShelf: some View {
        if !coordinator.recommendedLists.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                Text("推荐歌单").font(.headline).foregroundStyle(palette.textPrimary).padding(.horizontal, 24)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 16) {
                        ForEach(coordinator.recommendedLists) { list in
                            Button { selectedList = list } label: {
                                VStack(alignment: .leading, spacing: 8) {
                                    MusicArtworkImage(urlString: list.coverURL, maxPixelSize: 420, isDarkCanvas: palette.isDark)
                                        .frame(width: 132, height: 132)
                                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    Text(list.title).font(.subheadline).foregroundStyle(palette.textPrimary)
                                        .multilineTextAlignment(.leading).lineLimit(2)
                                }.frame(width: 132)
                            }.buttonStyle(KinoPressButtonStyle(scale: 0.985, triggerHaptic: false))
                        }
                    }.padding(.horizontal, 24)
                }
            }
        }
    }

    private func performSearch(offset: Int = 0, debounce: Bool = false) {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, query != runningQuery else { return }
        searchTask?.cancel()
        if offset == 0 { showRelated = false }
        searchTask = Task { @MainActor in
            if debounce {
                do { try await Task.sleep(nanoseconds: 220_000_000) } catch { return }
            }
            guard !Task.isCancelled else { return }
            runningQuery = query
            let pageSize = 30
            let netease = coordinator.netease
            var providers: [MusicSearchStream.Provider] = [{
                try await netease.searchTracks(keyword: query, limit: pageSize, offset: offset)
            }]
            if offset == 0 {
                let runtime = coordinator.pluginRuntime
                let apple = coordinator.appleCatalog
                let storefront = coordinator.store.config.appleStorefront
                let plan = MusicSourceFilter.selectRoutingPlan(from: coordinator.store.plugins)
                for plugin in plan.allActiveSearchPlugins {
                    providers.append { await runtime.search(keyword: query, plugin: plugin) }
                }
                providers.append { try await apple.searchTracks(keyword: query, country: storefront, limit: 50) }
            }
            let stream = MusicSearchStream(query: query, offset: offset, pageSize: pageSize,
                                           existing: offset == 0 ? [] : searchResults, providers: providers)
            await stream.run { page in
                guard !Task.isCancelled, query == runningQuery else { return }
                if !page.tracks.isEmpty || page.remaining == 0 { snapshot = page }
            }
            guard !Task.isCancelled else { return }
            runningQuery = nil
            searchTask = nil
        }
    }

    private func openAlbumAndPlay(_ album: AppleMusicAlbumCard) {
        albumTask?.cancel()
        openingAlbum = album.id
        albumTask = Task { @MainActor in
            let tracks = try? await coordinator.appleCatalog.fetchAlbumTracks(
                collectionID: album.id, country: coordinator.store.config.appleStorefront)
            guard !Task.isCancelled, openingAlbum == album.id else { return }
            openingAlbum = nil
            guard let tracks, !tracks.isEmpty else { failedAlbum = album; return }
            coordinator.play(tracks: tracks, startingAt: 0)
            onDismissToPlayer()
        }
    }
}

private struct RecommendedListView: View {
    @ObservedObject var coordinator: MusicPlayerCoordinator
    let list: MusicPlaylist
    let onPlay: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var tracks: [MusicTrack]?
    @State private var retry = 0

    var body: some View {
        NavigationStack {
            Group {
                if let tracks {
                    if tracks.isEmpty {
                        Button("未能加载歌单，轻点重试") { retry += 1 }
                    } else {
                        List {
                            Button("播放全部 · \(tracks.count) 首") {
                                coordinator.play(tracks: tracks)
                                onPlay()
                            }
                            ForEach(KinoIndexed(tracks), id: \.offset) { index, track in
                                Button {
                                    coordinator.play(tracks: tracks, startingAt: index)
                                    onPlay()
                                } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(track.title).foregroundStyle(.primary)
                                        Text(track.artistDisplay).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                } else { ProgressView() }
            }
            .navigationTitle(list.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("关闭") { dismiss() } }
            .task(id: retry) {
                tracks = nil
                tracks = await coordinator.fetchPlaylistTracksSWR(playlistID: list.remoteID ?? "") ?? []
            }
        }
    }
}
