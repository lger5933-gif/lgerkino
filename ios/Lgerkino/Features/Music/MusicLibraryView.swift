import SwiftUI

// MARK: - V2 Redesigned Swipe-Up Playlist Space (Tactile Vinyl Gallery + Hand-Drawn Editorial Catalog)
// Local & Cloud Drive music has been moved out of here into "更多" per V2 design.

struct MusicLibraryView: View {
    @ObservedObject var coordinator: MusicPlayerCoordinator
    @ObservedObject private var store: MusicStore
    @State private var removingDownload: MusicTrack?
    @ObservedObject private var netease: NeteaseMusicClient
    let palette: MusicCanvasPalette
    let onDismissToPlayer: () -> Void

    init(
        coordinator: MusicPlayerCoordinator,
        palette: MusicCanvasPalette,
        onDismissToPlayer: @escaping () -> Void
    ) {
        self.coordinator = coordinator
        self._store = ObservedObject(wrappedValue: coordinator.store)
        self._netease = ObservedObject(wrappedValue: coordinator.netease)
        self.palette = palette
        self.onDismissToPlayer = onDismissToPlayer
    }

    private enum LibrarySegment: String, CaseIterable, Identifiable {
        case playlists = "歌单"
        case downloads = "已下载"
        case history = "历史"
        var id: String { rawValue }
    }

    @State private var segment: LibrarySegment = .playlists
    @State private var showingAddMenu: Bool = false
    @State private var showingImportSheet: Bool = false
    @State private var showingCreateSheet: Bool = false
    @State private var newPlaylistTitle: String = ""
    @State private var importLinkInput: String = ""
    @State private var importError: String?
    @State private var isImporting: Bool = false
    @State private var navPath: [MusicPlaylist] = []

    /// Keeps ALL NetEase playlists (including NetEase's own liked playlist, labeled clearly) intact on the shelf.
    private var allPlaylists: [MusicPlaylist] {
        let neteaseLists = netease.userPlaylists.map { pl -> MusicPlaylist in
            guard pl.isLikedCollection else { return pl }
            var copy = pl
            copy.title = "网易云 · 我喜欢的音乐"
            return copy
        }
        return store.playlists + neteaseLists
    }

    /// Unified local red-heart playlist across ALL sources (independent of NetEase cloud likes).
    private var likedPlaylist: MusicPlaylist {
        let localFavs = store.favoriteTracks
        return MusicPlaylist(
            id: Self.unifiedFavoritesPlaylistID,
            title: "我喜欢的音乐",
            subtitle: "\(localFavs.count) 首 · 统一红心歌单",
            coverURL: localFavs.first?.artworkURL,
            sourceKind: .localFile,
            trackCount: localFavs.count,
            tracks: localFavs,
            isLikedCollection: true
        )
    }

    static let unifiedFavoritesPlaylistID = "local_liked_collection"

    var body: some View {
        NavigationStack(path: $navPath) {
            ZStack {
                PaperListeningCanvasBackground(palette: palette)

                VStack(spacing: 0) {
                    // Top minimal editorial navigation (NO "本地与网盘"!; pull down to return to player)
                    topEditorialBar
                        .padding(.horizontal, 24)
                        .padding(.top, 14)
                        .padding(.bottom, 16)
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 16)
                                .onEnded { val in
                                    if val.translation.height > 44 && abs(val.translation.height) > abs(val.translation.width) {
                                        KinoHaptics.shared.selection()
                                        onDismissToPlayer()
                                    }
                                }
                        )

                    ScrollView(showsIndicators: false) {
                        switch segment {
                        case .playlists:
                            vinylGalleryPlaylistsContent
                        case .downloads:
                            trackListSection(
                                title: "离线已下载",
                                tracks: coordinator.store.downloadedTracks,
                                emptyHint: "长按播放页封面，在播放工具中选择下载"
                            )
                        case .history:
                            trackListSection(
                                title: "最近听过",
                                tracks: coordinator.store.historyTracks,
                                emptyHint: "播放过的曲目会按时间记录在这里",
                                trailingActionTitle: coordinator.store.historyTracks.isEmpty ? nil : "清空",
                                trailingAction: { coordinator.store.clearHistory() }
                            )
                        }
                    }
                }
            }
            .navigationDestination(for: MusicPlaylist.self) { playlist in
                MusicPlaylistDetailView(
                    playlist: playlist,
                    coordinator: coordinator,
                    palette: palette,
                    onPlayAndReturn: {
                        navPath.removeAll()
                        onDismissToPlayer()
                    }
                )
            }
            .confirmationDialog("删除这首歌的离线文件？", isPresented: Binding(
                get: { removingDownload != nil }, set: { if !$0 { removingDownload = nil } }
            ), titleVisibility: .visible, presenting: removingDownload) { track in
                Button("删除下载", role: .destructive) { store.deleteDownload(trackID: track.id) }
                Button("取消", role: .cancel) {}
            } message: { track in Text(track.title + " · " + track.artistDisplay) }
            .confirmationDialog("添加歌单", isPresented: $showingAddMenu, titleVisibility: .hidden) {
                Button("导入网易云歌单链接 / ID") { showingImportSheet = true }
                Button("新建本地歌单") { showingCreateSheet = true }
                Button("取消", role: .cancel) {}
            }
            .sheet(isPresented: $showingImportSheet) {
                importNeteasePlaylistSheet
            }
            .alert("新建本地歌单", isPresented: $showingCreateSheet) {
                TextField("歌单名称", text: $newPlaylistTitle)
                Button("创建") {
                    _ = coordinator.store.createLocalPlaylist(title: newPlaylistTitle)
                    newPlaylistTitle = ""
                }
                Button("取消", role: .cancel) { newPlaylistTitle = "" }
            }
            .onAppear {
                coordinator.prewarmTopUserPlaylists()
            }
        }
        .musicSwipeRightToReturn(isEnabled: navPath.isEmpty, edgeOnly: true, onDismiss: onDismissToPlayer)
    }

    private var topEditorialBar: some View {
        KinoGlassGroup(spacing: 6) {
        HStack(spacing: 8) {
            KinoGlassSegments(items: LibrarySegment.allCases, selected: segment, tint: palette.vermilion, select: { segment = $0 }) { item, selected in
                Text(item.rawValue)
                    .font(.system(size: 14, weight: selected ? .semibold : .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .foregroundStyle(selected ? palette.textPrimary : palette.textSecondary)
            }
            HStack(spacing: 8) {
                Button {
                    KinoHaptics.shared.tap()
                    showingAddMenu = true
                } label: {
                    Image(systemName: "plus").frame(width: 44, height: 44)
                        .kinoLiquidGlass(interactive: true, in: Circle())
                }
                .accessibilityLabel("添加歌单")
                Button {
                    KinoHaptics.shared.selection()
                    onDismissToPlayer()
                } label: {
                    Image(systemName: "chevron.down").frame(width: 44, height: 44)
                        .kinoLiquidGlass(interactive: true, in: Circle())
                }
                .accessibilityLabel("返回播放页")
            }
            .foregroundStyle(palette.iconPrimary)
            .buttonStyle(KinoPressButtonStyle(scale: 0.985, triggerHaptic: false))
        }
        }
        .environment(\.colorScheme, palette.preferredColorScheme)
    }

    // MARK: - V2 Tactile Vinyl Gallery Playlist Space (Zero Stacked Boxes)

    private var vinylGalleryPlaylistsContent: some View {
        let shelfLists = Array(allPlaylists.prefix(5))
        let indexLists = allPlaylists.count > 5 ? Array(allPlaylists.dropFirst(5)) : []

        return VStack(alignment: .leading, spacing: 30) {
            // 1. Unboxed Collector's Vinyl Hero ("我喜欢的音乐")
            Button {
                navPath.append(likedPlaylist)
            } label: {
                HStack(alignment: .center, spacing: 22) {
                    PhysicalVinylSleeveView(
                        artworkURL: likedPlaylist.coverURL,
                        sleeveSize: 124,
                        isPlaying: false,
                        palette: palette,
                        discPeekingRatio: 0.34,
                        showHandDrawnHeartOverlay: true,
                        allowDiscSpin: false
                    )
                    .rotationEffect(.degrees(-2.2))

                    VStack(alignment: .leading, spacing: 8) {
                        Text("我喜欢的音乐")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(palette.textPrimary)
                        Text(likedPlaylist.subtitle.isEmpty ? "\(likedPlaylist.displayCount) 首" : likedPlaylist.subtitle)
                            .font(.system(size: 13))
                            .foregroundStyle(palette.textSecondary)
                        HandDrawnPlayTriangleButton(palette: palette) {
                            playLikedCollection()
                        }
                        .padding(.top, 4)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 24)
                .padding(.top, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))

            // 2. Horizontal Flip-Through Physical Vinyl Crate ("我的唱片架")
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    Text("我的唱片架")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(palette.textSecondary)
                    HandDrawnInkDivider(palette: palette)
                }
                .padding(.horizontal, 24)

                if shelfLists.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("唱片架还是空的")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(palette.textSecondary)
                        Text("点右上角「+」粘贴网易云歌单链接导入，或在设置中扫码登录网易云同步全部歌单。")
                            .font(.system(size: 13))
                            .foregroundStyle(palette.textTertiary)
                            .lineSpacing(4)
                    }
                    .padding(.horizontal, 24)
                    .padding(.vertical, 12)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 24) {
                            ForEach(KinoIndexed(shelfLists), id: \.element.id) { idx, pl in
                                Button {
                                    navPath.append(pl)
                                } label: {
                                    VStack(alignment: .leading, spacing: 12) {
                                        PhysicalVinylSleeveView(
                                            artworkURL: pl.coverURL,
                                            sleeveSize: 108,
                                            isPlaying: false,
                                            palette: palette,
                                            discPeekingRatio: 0.26,
                                            allowDiscSpin: false
                                        )
                                        .rotationEffect(.degrees(idx.isMultiple(of: 2) ? -2.0 : 1.6))

                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(String(format: "%02d", idx + 1))
                                                .font(.system(size: 11.5, weight: .regular, design: .monospaced))
                                                .foregroundStyle(palette.textTertiary)
                                            Text(pl.title)
                                                .font(.system(size: 14, weight: .medium))
                                                .foregroundStyle(palette.textPrimary)
                                                .lineLimit(1)
                                        }
                                        .frame(width: 116, alignment: .leading)
                                    }
                                    .padding(.top, 4)
                                }
                                .buttonStyle(KinoPressButtonStyle(scale: 0.96))
                                .kinoStaggeredReveal(index: idx)
                            }
                        }
                        .padding(.horizontal, 24)
                    }
                }
            }

            // 3. Lower Unboxed Hand-Drawn Editorial Sketch Index
            if !indexLists.isEmpty {
                VStack(alignment: .leading, spacing: 14) {
                    HandDrawnInkDivider(palette: palette)
                        .padding(.horizontal, 24)

                    ForEach(KinoIndexed(indexLists), id: \.element.id) { offset, pl in
                        let displayNum = offset + 6
                        Button {
                            navPath.append(pl)
                        } label: {
                            HStack(spacing: 14) {
                                Text(String(format: "%02d", displayNum))
                                    .font(.system(size: 12.5, design: .monospaced))
                                    .foregroundStyle(palette.textTertiary)
                                    .frame(width: 24, alignment: .leading)

                                MusicArtworkImage(urlString: MusicArtworkURLNormalizer.upgradeToHD(pl.coverURL), maxPixelSize: 240, isDarkCanvas: palette.isDark)
                                    .frame(width: 40, height: 40)
                                    .padding(3)
                                    .background(palette.paperSleeve, in: RoundedRectangle(cornerRadius: 2))
                                    .rotationEffect(.degrees(offset.isMultiple(of: 2) ? -2.5 : 2.0))

                                Text(pl.title)
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(palette.textPrimary)
                                    .lineLimit(1)

                                Spacer()

                                Text("\(pl.displayCount) 首")
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(palette.textTertiary)
                            }
                            .padding(.horizontal, 24)
                            .padding(.vertical, 6)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
                    }
                }
            }

            Color.clear.frame(height: 44)
        }
    }

    // MARK: - Downloads & History Editorial Track Lists

    private func trackListSection(
        title: String,
        tracks: [MusicTrack],
        emptyHint: String,
        trailingActionTitle: String? = nil,
        trailingAction: (() -> Void)? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("\(title) · \(tracks.count)")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(palette.textSecondary)
                Spacer()
                if let trailingActionTitle, let trailingAction {
                    Button(trailingActionTitle, action: trailingAction)
                        .font(.system(size: 13))
                        .foregroundStyle(palette.textTertiary)
                }
            }
            .padding(.horizontal, 24)

            HandDrawnInkDivider(palette: palette)
                .padding(.horizontal, 24)

            if tracks.isEmpty {
                Text(emptyHint)
                    .font(.system(size: 14))
                    .foregroundStyle(palette.textTertiary)
                    .padding(.horizontal, 24)
                    .padding(.top, 28)
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(KinoIndexed(tracks), id: \.element.id) { idx, track in
                        Button {
                            coordinator.play(tracks: tracks, startingAt: idx)
                            onDismissToPlayer()
                        } label: {
                            HStack(spacing: 14) {
                                Text(String(format: "%02d", idx + 1))
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .foregroundStyle(palette.textTertiary)
                                    .frame(width: 24, alignment: .leading)

                                MusicArtworkImage(urlString: MusicArtworkURLNormalizer.upgradeToHD(track.artworkURL), maxPixelSize: 240, isDarkCanvas: palette.isDark)
                                    .frame(width: 42, height: 42)
                                    .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))

                                VStack(alignment: .leading, spacing: 3) {
                                    Text(track.title)
                                        .font(.system(size: 15, weight: .medium))
                                        .foregroundStyle(palette.textPrimary)
                                        .lineLimit(1)
                                    Text(track.artistDisplay)
                                        .font(.system(size: 12.5))
                                        .foregroundStyle(palette.textSecondary)
                                        .lineLimit(1)
                                }

                                Spacer()

                            }
                            .padding(.leading, 24)
                            .padding(.trailing, segment == .downloads ? 68 : 24)
                            .padding(.vertical, 10)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
                        .overlay(alignment: .trailing) {
                            if segment == .downloads {
                                Button { removingDownload = track } label: {
                                    Image(systemName: "trash")
                                        .font(.system(size: 15))
                                        .foregroundStyle(palette.textSecondary)
                                        .frame(width: 44, height: 44)
                                }
                                .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
                                .accessibilityLabel("删除下载")
                                .padding(.trailing, 14)
                            }
                        }
                    }
                }
            }
            Color.clear.frame(height: 44)
        }
    }

    // MARK: - Import NetEase Playlist Sheet

    private var importNeteasePlaylistSheet: some View {
        NavigationStack {
            ZStack {
                palette.canvas.ignoresSafeArea()
                VStack(alignment: .leading, spacing: 18) {
                    Text("粘贴网易云歌单分享链接或歌单 ID，一键解析导入到你的唱片架。")
                        .font(.system(size: 14))
                        .foregroundStyle(palette.textSecondary)

                    TextField("例如 https://music.163.com/playlist?id=3778678", text: $importLinkInput)
                        .textFieldStyle(.plain)
                        .padding(14)
                        .kinoGlassCard(cornerRadius: 14)
                        .foregroundStyle(palette.textPrimary)

                    if let importError {
                        Text(importError)
                            .font(.system(size: 13))
                            .foregroundStyle(palette.vermilion)
                    }

                    Button {
                        performPlaylistImport()
                    } label: {
                        HStack {
                            if isImporting { ProgressView().tint(palette.iconPrimary) }
                            Text(isImporting ? "正在解析歌单…" : "立即导入")
                                .font(.system(size: 15, weight: .semibold))
                        }
                        .foregroundStyle(palette.textPrimary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .kinoLiquidGlass(tint: palette.vermilion.opacity(0.20), interactive: true, in: Capsule())
                    }
                    .disabled(isImporting)

                    Spacer()
                }
                .padding(24)
            }
            .navigationTitle("导入网易云歌单")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { showingImportSheet = false }
                }
            }
        }
        .preferredColorScheme(palette.preferredColorScheme)
    }

    private func performPlaylistImport() {
        guard let pid = NeteaseMusicClient.parsePlaylistID(from: importLinkInput) else {
            importError = "未识别到有效的网易云歌单 ID，请检查链接。"
            return
        }
        importError = nil
        isImporting = true
        Task {
            defer { isImporting = false }
            do {
                let imported = try await coordinator.netease.fetchPlaylistDetail(playlistID: pid)
                coordinator.store.upsertPlaylist(imported)
                importLinkInput = ""
                showingImportSheet = false
            } catch {
                importError = "解析失败：\(error.localizedDescription)"
            }
        }
    }

    private func playLikedCollection() {
        let favs = store.favoriteTracks
        if !favs.isEmpty {
            coordinator.play(tracks: favs, startingAt: 0)
            onDismissToPlayer()
        }
    }
}

// MARK: - Unboxed Tactile Playlist Detail View

struct MusicPlaylistDetailView: View {
    let playlist: MusicPlaylist
    @ObservedObject var coordinator: MusicPlayerCoordinator
    @ObservedObject private var store: MusicStore
    let palette: MusicCanvasPalette
    let onPlayAndReturn: () -> Void

    @State private var remoteTracks: [MusicTrack] = []
    @State private var loadAttempt = 0
    @State private var failedToLoad = false
    @State private var isLoading: Bool = false

    init(
        playlist: MusicPlaylist,
        coordinator: MusicPlayerCoordinator,
        palette: MusicCanvasPalette,
        onPlayAndReturn: @escaping () -> Void
    ) {
        self.playlist = playlist
        self.coordinator = coordinator
        self._store = ObservedObject(wrappedValue: coordinator.store)
        self.palette = palette
        self.onPlayAndReturn = onPlayAndReturn
        let initialTracks: [MusicTrack]
        if !playlist.tracks.isEmpty {
            initialTracks = playlist.tracks
        } else if let rid = playlist.remoteID, let cached = coordinator.cachedPlaylistTracks(playlistID: rid) {
            initialTracks = cached
        } else {
            initialTracks = []
        }
        self._remoteTracks = State(initialValue: initialTracks)
        self._isLoading = State(initialValue: initialTracks.isEmpty && playlist.remoteID != nil &&
                                playlist.id != MusicLibraryView.unifiedFavoritesPlaylistID)
    }

    private var isUnifiedFavorites: Bool {
        playlist.id == MusicLibraryView.unifiedFavoritesPlaylistID
    }

    private var displayedTracks: [MusicTrack] {
        if isUnifiedFavorites {
            return store.favoriteTracks
        }
        return remoteTracks
    }

    var body: some View {
        let tracks = displayedTracks
        ZStack {
            PaperListeningCanvasBackground(palette: palette)

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 22) {
                    HStack(alignment: .center, spacing: 14) {
                        PhysicalVinylSleeveView(
                            artworkURL: isUnifiedFavorites ? tracks.first?.artworkURL : (playlist.coverURL ?? tracks.first?.artworkURL),
                            sleeveSize: 96,
                            isPlaying: false,
                            palette: palette,
                            discPeekingRatio: 0.30,
                            showHandDrawnHeartOverlay: playlist.isLikedCollection,
                            allowDiscSpin: false
                        )
                        VStack(alignment: .leading, spacing: 8) {
                            Text(playlist.title)
                                .font(.system(size: 20, weight: .semibold))
                                .foregroundStyle(palette.textPrimary)
                                .lineLimit(2)
                            Text(isUnifiedFavorites ? "\(tracks.count) 首 · 统一红心歌单" : "\(max(playlist.displayCount, tracks.count)) 首")
                                .font(.system(size: 13))
                                .foregroundStyle(palette.textSecondary)
                            KinoGlassGroup(spacing: 6) {
                                HStack(spacing: 8) {
                                    Button {
                                        coordinator.play(tracks: tracks, startingAt: 0)
                                        onPlayAndReturn()
                                    } label: {
                                        ViewThatFits(in: .horizontal) {
                                            Text("全部播放").fixedSize().padding(.horizontal, 12)
                                            Image(systemName: "play.fill")
                                        }
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(palette.textPrimary)
                                        .frame(minWidth: 44, minHeight: 44)
                                        .kinoLiquidGlass(tint: palette.vermilion.opacity(0.20), interactive: true, in: Capsule())
                                    }
                                    .buttonStyle(KinoPressButtonStyle(scale: 0.96))
                                    .accessibilityLabel("全部播放")

                                    Button {
                                        coordinator.play(tracks: tracks.shuffled(), startingAt: 0)
                                        onPlayAndReturn()
                                    } label: {
                                        Image(systemName: "shuffle")
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(palette.textPrimary)
                                            .frame(width: 44, height: 44)
                                            .kinoLiquidGlass(interactive: true, in: Circle())
                                    }
                                    .buttonStyle(KinoPressButtonStyle(scale: 0.96))
                                    .accessibilityLabel("随机播放")
                                }
                            }
                            .disabled(tracks.isEmpty)
                            .opacity(tracks.isEmpty ? 0.52 : 1)
                            .padding(.top, 2)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, 10)

                    HandDrawnInkDivider(palette: palette)
                        .padding(.horizontal, 24)

                    if isLoading && tracks.isEmpty {
                        VStack(spacing: 14) {
                            ForEach(0..<6, id: \.self) { _ in
                                HStack(spacing: 12) {
                                    KinoSkeletonBlock(cornerRadius: 6).frame(width: 42, height: 42)
                                    VStack(alignment: .leading, spacing: 6) {
                                        KinoSkeletonBlock(cornerRadius: 4).frame(width: 170, height: 13)
                                        KinoSkeletonBlock(cornerRadius: 4).frame(width: 110, height: 10)
                                    }
                                    Spacer()
                                }
                                .padding(.horizontal, 24)
                            }
                        }
                        .padding(.top, 20)
                    } else if failedToLoad && tracks.isEmpty {
                        VStack(spacing: 12) {
                            Text("暂时没有读到歌单曲目")
                                .font(.subheadline)
                                .foregroundStyle(palette.textSecondary)
                            Button {
                                loadAttempt += 1
                            } label: {
                                Label("重新加载", systemImage: "arrow.clockwise")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(palette.textPrimary)
                                    .padding(.horizontal, 16)
                                    .frame(minHeight: 44)
                                    .kinoLiquidGlass(interactive: true, in: Capsule())
                            }
                            .buttonStyle(KinoPressButtonStyle())
                        }
                        .frame(maxWidth: .infinity)
                    } else if tracks.isEmpty {
                        Text(isUnifiedFavorites ? "长按播放页歌名，选择「喜欢」即可收藏。这里的收藏不影响网易云歌单。" : "歌单暂无曲目")
                            .font(.system(size: 14))
                            .foregroundStyle(palette.textTertiary)
                            .padding(.horizontal, 24)
                    } else {
                        LazyVStack(spacing: 0) {
                            ForEach(KinoIndexed(tracks), id: \.element.id) { idx, track in
                                HStack(spacing: 12) {
                                    Button {
                                        coordinator.play(tracks: tracks, startingAt: idx)
                                        onPlayAndReturn()
                                    } label: {
                                        HStack(spacing: 14) {
                                            Text(String(format: "%02d", idx + 1))
                                                .font(.system(size: 11.5, design: .monospaced))
                                                .foregroundStyle(palette.textTertiary)
                                                .frame(width: 24, alignment: .leading)
                                            VStack(alignment: .leading, spacing: 3) {
                                                Text(track.title)
                                                    .font(.system(size: 15, weight: .medium))
                                                    .foregroundStyle(palette.textPrimary)
                                                    .lineLimit(1)
                                                Text("\(track.artistDisplay) · \(track.sourceLabel)")
                                                    .font(.system(size: 12.5))
                                                    .foregroundStyle(palette.textSecondary)
                                                    .lineLimit(1)
                                            }
                                            Spacer()
                                        }
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))

                                    if isUnifiedFavorites {
                                        Button {
                                            KinoHaptics.shared.tap()
                                            _ = store.toggleFavorite(track)
                                            coordinator.objectWillChange.send()
                                        } label: {
                                            Image(systemName: "trash")
                                                .font(.system(size: 13.5))
                                                .foregroundStyle(palette.textTertiary)
                                                .frame(width: 44, height: 44)
                                                .contentShape(Rectangle())
                                        }
                                        .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
                                        .accessibilityLabel("移出红心歌单")
                                    }
                                }
                                .padding(.horizontal, 24)
                                .padding(.vertical, 10)
                                .contextMenu {
                                    Button("下一首播放") { coordinator.enqueueNext(track) }
                                    Button(store.isFavorite(track) ? "从红心歌单移除" : "加入红心歌单") {
                                        _ = store.toggleFavorite(track)
                                        coordinator.objectWillChange.send()
                                    }
                                }
                            }
                        }
                    }
                    Color.clear.frame(height: 44)
                }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .kinoRestoreNavigationPop()
        .task(id: loadAttempt) {
            guard !Task.isCancelled, !isUnifiedFavorites else { return }
            failedToLoad = false
            if !playlist.tracks.isEmpty {
                remoteTracks = playlist.tracks
                return
            }
            guard let rid = playlist.remoteID else { return }
            isLoading = remoteTracks.isEmpty
            if remoteTracks.isEmpty {
                let cached = await coordinator.loadCachedPlaylistTracks(playlistID: rid)
                guard !Task.isCancelled else { return }
                if let cached, !cached.isEmpty {
                    remoteTracks = cached
                    isLoading = false
                }
            }
            let fetched = await coordinator.fetchPlaylistTracksSWR(playlistID: rid, forceRefresh: loadAttempt > 0)
            guard !Task.isCancelled else { return }
            if let fetched, !fetched.isEmpty {
                remoteTracks = fetched
            } else {
                failedToLoad = remoteTracks.isEmpty
            }
            isLoading = false
        }
    }
}
