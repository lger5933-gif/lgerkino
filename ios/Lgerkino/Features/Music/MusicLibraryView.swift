import SwiftUI

// MARK: - V2 Redesigned Swipe-Up Playlist Space (Tactile Vinyl Gallery + Hand-Drawn Editorial Catalog)
// Local & Cloud Drive music has been moved out of here into "更多" per V2 design.

struct MusicLibraryView: View {
    @ObservedObject var coordinator: MusicPlayerCoordinator
    let palette: MusicCanvasPalette
    let onDismissToPlayer: () -> Void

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

    private var allPlaylists: [MusicPlaylist] {
        let neteaseNonLiked = coordinator.netease.userPlaylists.filter { !$0.isLikedCollection }
        return coordinator.store.playlists + neteaseNonLiked
    }

    private var likedPlaylist: MusicPlaylist {
        if let ncmLiked = coordinator.netease.userPlaylists.first(where: { $0.isLikedCollection }) {
            return ncmLiked
        }
        let localFavs = coordinator.store.favoriteTracks
        return MusicPlaylist(
            id: "local_liked_collection",
            title: "我喜欢的音乐",
            subtitle: "\(localFavs.count) 首 · 本地收藏",
            sourceKind: .localFile,
            trackCount: localFavs.count,
            tracks: localFavs,
            isLikedCollection: true
        )
    }

    var body: some View {
        NavigationStack(path: $navPath) {
            ZStack {
                palette.canvas.ignoresSafeArea()

                VStack(spacing: 0) {
                    // Top minimal editorial navigation (NO "本地与网盘"!)
                    topEditorialBar
                        .padding(.horizontal, 24)
                        .padding(.top, 14)
                        .padding(.bottom, 16)

                    ScrollView(showsIndicators: false) {
                        switch segment {
                        case .playlists:
                            vinylGalleryPlaylistsContent
                        case .downloads:
                            trackListSection(
                                title: "离线已下载",
                                tracks: coordinator.store.downloadedTracks,
                                emptyHint: "长按播放页实体封面即可将曲目离线下载到本机"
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
        }
    }

    // MARK: - Top Minimal Hand-Drawn Header

    private var topEditorialBar: some View {
        HStack(spacing: 22) {
            ForEach(LibrarySegment.allCases) { item in
                let isSelected = segment == item
                Button {
                    KinoHaptics.shared.selection()
                    withAnimation(.easeInOut(duration: 0.22)) {
                        segment = item
                    }
                } label: {
                    VStack(spacing: 4) {
                        Text(item.rawValue)
                            .font(.system(size: isSelected ? 17 : 15, weight: isSelected ? .semibold : .regular))
                            .foregroundStyle(isSelected ? palette.textPrimary : palette.textSecondary)
                        if isSelected {
                            HandDrawnBrushUnderline(palette: palette, width: 28)
                                .transition(.opacity)
                        } else {
                            Color.clear.frame(height: 6)
                        }
                    }
                }
                .buttonStyle(.plain)
            }

            Spacer()

            // Delicate hand-drawn "+" icon
            Button {
                KinoHaptics.shared.tap()
                showingAddMenu = true
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 18, weight: .light))
                    .foregroundStyle(palette.inkStroke)
                    .padding(6)
            }
            .buttonStyle(.plain)

            // Subtle return-to-player chevron
            Button {
                KinoHaptics.shared.selection()
                onDismissToPlayer()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 14, weight: .light))
                    .foregroundStyle(palette.textSecondary)
                    .padding(6)
            }
            .buttonStyle(.plain)
        }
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
            .buttonStyle(.plain)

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
                            ForEach(Array(shelfLists.enumerated()), id: \.element.id) { idx, pl in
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
                                .buttonStyle(.plain)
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

                    ForEach(Array(indexLists.enumerated()), id: \.element.id) { offset, pl in
                        let displayNum = offset + 6
                        Button {
                            navPath.append(pl)
                        } label: {
                            HStack(spacing: 14) {
                                Text(String(format: "%02d", displayNum))
                                    .font(.system(size: 12.5, design: .monospaced))
                                    .foregroundStyle(palette.textTertiary)
                                    .frame(width: 24, alignment: .leading)

                                MusicArtworkImage(urlString: pl.coverURL, maxPixelSize: 160, isDarkCanvas: palette.isDark)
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
                        .buttonStyle(.plain)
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
                    ForEach(Array(tracks.enumerated()), id: \.element.id) { idx, track in
                        Button {
                            coordinator.play(tracks: tracks, startingAt: idx)
                            onDismissToPlayer()
                        } label: {
                            HStack(spacing: 14) {
                                Text(String(format: "%02d", idx + 1))
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .foregroundStyle(palette.textTertiary)
                                    .frame(width: 24, alignment: .leading)

                                MusicArtworkImage(urlString: track.artworkURL, maxPixelSize: 160, isDarkCanvas: palette.isDark)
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

                                if segment == .downloads {
                                    Button {
                                        coordinator.store.deleteDownload(trackID: track.id)
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.system(size: 13))
                                            .foregroundStyle(palette.textTertiary)
                                            .padding(6)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 24)
                            .padding(.vertical, 10)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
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
                        .background(palette.surface, in: RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(palette.hairline, lineWidth: 0.7))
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
                            if isImporting { ProgressView().tint(palette.canvas) }
                            Text(isImporting ? "正在解析歌单…" : "立即导入")
                                .font(.system(size: 15, weight: .semibold))
                        }
                        .foregroundStyle(palette.canvas)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(palette.inkStroke, in: Capsule())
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
        if !likedPlaylist.tracks.isEmpty {
            coordinator.play(tracks: likedPlaylist.tracks, startingAt: 0)
            onDismissToPlayer()
            return
        }
        if let rid = likedPlaylist.remoteID {
            Task {
                if let loaded = try? await coordinator.netease.fetchPlaylistDetail(playlistID: rid), !loaded.tracks.isEmpty {
                    coordinator.play(tracks: loaded.tracks, startingAt: 0)
                    onDismissToPlayer()
                }
            }
        }
    }
}

// MARK: - Unboxed Tactile Playlist Detail View

struct MusicPlaylistDetailView: View {
    let playlist: MusicPlaylist
    @ObservedObject var coordinator: MusicPlayerCoordinator
    let palette: MusicCanvasPalette
    let onPlayAndReturn: () -> Void

    @State private var tracks: [MusicTrack] = []
    @State private var isLoading: Bool = false

    var body: some View {
        ZStack {
            palette.canvas.ignoresSafeArea()

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 22) {
                    HStack(alignment: .center, spacing: 20) {
                        PhysicalVinylSleeveView(
                            artworkURL: playlist.coverURL ?? tracks.first?.artworkURL,
                            sleeveSize: 112,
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
                            Text("\(max(playlist.displayCount, tracks.count)) 首")
                                .font(.system(size: 13))
                                .foregroundStyle(palette.textSecondary)
                            Button {
                                guard !tracks.isEmpty else { return }
                                coordinator.play(tracks: tracks, startingAt: 0)
                                onPlayAndReturn()
                            } label: {
                                Text("全部播放")
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .foregroundStyle(palette.canvas)
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 8)
                                    .background(palette.inkStroke, in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .padding(.top, 2)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, 10)

                    HandDrawnInkDivider(palette: palette)
                        .padding(.horizontal, 24)

                    if isLoading && tracks.isEmpty {
                        HStack {
                            Spacer()
                            ProgressView().tint(palette.textSecondary)
                            Spacer()
                        }
                        .padding(.top, 40)
                    } else if tracks.isEmpty {
                        Text("歌单暂无曲目")
                            .font(.system(size: 14))
                            .foregroundStyle(palette.textTertiary)
                            .padding(.horizontal, 24)
                    } else {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(tracks.enumerated()), id: \.element.id) { idx, track in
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
                                            Text(track.artistDisplay)
                                                .font(.system(size: 12.5))
                                                .foregroundStyle(palette.textSecondary)
                                                .lineLimit(1)
                                        }
                                        Spacer()
                                    }
                                    .padding(.horizontal, 24)
                                    .padding(.vertical, 11)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button("下一首播放") { coordinator.enqueueNext(track) }
                                    Button("喜欢 / 取消喜欢") { _ = coordinator.store.toggleFavorite(track) }
                                }
                            }
                        }
                    }
                    Color.clear.frame(height: 44)
                }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if !playlist.tracks.isEmpty {
                tracks = playlist.tracks
                return
            }
            guard let rid = playlist.remoteID else { return }
            isLoading = true
            if let fetched = try? await coordinator.netease.fetchPlaylistDetail(playlistID: rid) {
                tracks = fetched.tracks
            }
            isLoading = false
        }
    }
}
