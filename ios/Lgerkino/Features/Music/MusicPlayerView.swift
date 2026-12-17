import SwiftUI

// MARK: - V2 Unified Full-Screen Player (Standard & Private FM Share One Canvas)

struct MusicPlayerView: View {
    @ObservedObject var coordinator: MusicPlayerCoordinator
    let palette: MusicCanvasPalette
    let onOpenDrawer: () -> Void
    let onOpenPlaylist: () -> Void
    let onOpenDiscover: () -> Void

    @State private var showingLyrics: Bool = false
    @State private var albumDragOffset: CGFloat = 0
    @State private var isAlbumSwiping: Bool = false

    var body: some View {
        GeometryReader { geo in
            let isWideLandscape = geo.size.width > geo.size.height && geo.size.width >= 680

            ZStack {
                palette.canvas.ignoresSafeArea()

                if showingLyrics {
                    MusicLyricView(
                        coordinator: coordinator,
                        palette: palette,
                        onDismiss: {
                            withAnimation(.easeInOut(duration: 0.28)) {
                                showingLyrics = false
                            }
                        }
                    )
                    .transition(.opacity)
                } else if isWideLandscape {
                    iPadFluidVinylStage(size: geo.size)
                        .transition(.opacity)
                } else {
                    iPhoneUnifiedStage(size: geo.size)
                        .transition(.opacity)
                }

                // Subtle transient status pill (only when an action feedback occurs)
                if let banner = coordinator.statusBanner {
                    VStack {
                        Text(banner)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(palette.textPrimary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(palette.surface, in: Capsule())
                            .overlay(Capsule().stroke(palette.hairline, lineWidth: 0.6))
                            .padding(.top, 56)
                        Spacer()
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                    .allowsHitTesting(false)
                }
            }
            .animation(.easeInOut(duration: 0.22), value: coordinator.statusBanner)
        }
    }

    // MARK: - iPhone Unified Full-Screen Layout (Zero Boxes, Single Pause Button, Physical Swipe)

    private func iPhoneUnifiedStage(size: CGSize) -> some View {
        let sleeveSide = min(size.width * 0.64, size.height * 0.34, 276)
        let horizontalPad: CGFloat = 30

        return VStack(spacing: 0) {
            // Top bar: centered hand-drawn FM radio icon (pull down for tool drawer)
            HStack {
                Spacer()
                HandDrawnRadioButton(
                    isActiveFM: coordinator.isPrivateFM,
                    palette: palette
                ) {
                    coordinator.togglePrivateFM()
                }
                Spacer()
            }
            .padding(.top, 12)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 24)
                    .onEnded { val in
                        if val.translation.height > 40 {
                            onOpenDrawer()
                        }
                    }
            )

            Spacer(minLength: 18)

            // Fluid horizontal physical vinyl sleeve stage (swipe directly to switch albums)
            physicalSwipeAlbumStage(sleeveSide: sleeveSide, containerWidth: size.width)
                .frame(height: sleeveSide + 28)

            Spacer(minLength: 26)

            // Unboxed editorial title / artist + hand-drawn red heart
            HStack(alignment: .center, spacing: 14) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(coordinator.currentTrack?.title ?? "轻点播放开始听歌")
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundStyle(palette.textPrimary)
                        .lineLimit(1)
                    Text(coordinator.currentTrack?.artistDisplay ?? "左右滑动切换实体唱片")
                        .font(.system(size: 14, weight: .regular))
                        .foregroundStyle(palette.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                HandDrawnHeartButton(
                    isLiked: coordinator.isCurrentTrackLiked,
                    palette: palette
                ) {
                    coordinator.toggleLikeCurrentTrack()
                }
            }
            .padding(.horizontal, horizontalPad)

            Spacer(minLength: 16)

            // Delicate hand-drawn ink progress stroke (zero numbers at rest)
            HandDrawnInkProgressBar(
                progress: coordinator.progress,
                currentTime: coordinator.currentTime,
                duration: coordinator.duration,
                palette: palette,
                onSeek: { coordinator.seek(to: $0) }
            )
            .padding(.horizontal, horizontalPad)

            Spacer(minLength: 20)

            // ONLY ONE SINGLE hand-drawn Pause/Play button (NO next / previous buttons!)
            HandDrawnSinglePauseButton(
                isPlaying: coordinator.isPlaying,
                isBuffering: coordinator.isBuffering,
                palette: palette,
                size: 62
            ) {
                coordinator.togglePlayPause()
            }

            Spacer(minLength: 22)

            // Subtle bottom hand-drawn upward arc (tap or swipe up -> V2 Playlist space)
            Button {
                KinoHaptics.shared.selection()
                onOpenPlaylist()
            } label: {
                VStack(spacing: 4) {
                    HandDrawnUpwardArc(palette: palette)
                }
                .padding(.vertical, 10)
                .padding(.horizontal, 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.bottom, 6)
        }
    }

    // MARK: - iPad Landscape Fluid 3D Physical Album Stage (NO Left/Right Split!)

    private func iPadFluidVinylStage(size: CGSize) -> some View {
        let sleeveSide = min(size.height * 0.44, size.width * 0.28, 300)
        let activeLyricText = currentFloatingLyricText

        return VStack(spacing: 0) {
            // Top subtle hand-drawn radio icon
            HStack {
                Spacer()
                HandDrawnRadioButton(
                    isActiveFM: coordinator.isPrivateFM,
                    palette: palette
                ) {
                    coordinator.togglePrivateFM()
                }
                Spacer()
            }
            .padding(.top, 18)

            Spacer(minLength: 16)

            // Full-width 3D perspective physical vinyl album carousel (swipe smoothly across wide stage)
            ZStack {
                // Previous physical sleeve receding cleanly on left
                if let prev = coordinator.previousPreviewTrack {
                    PhysicalVinylSleeveView(
                        artworkURL: prev.artworkURL,
                        sleeveSize: sleeveSide * 0.82,
                        isPlaying: false,
                        palette: palette,
                        discPeekingRatio: 0.14
                    )
                    .opacity(0.46)
                    .rotation3DEffect(.degrees(22), axis: (x: 0, y: 1, z: 0))
                    .offset(x: -sleeveSide * 1.18 + albumDragOffset * 0.65)
                    .onTapGesture { coordinator.previousTrack() }
                }

                // Next physical sleeve receding cleanly on right
                if let next = coordinator.nextPreviewTrack {
                    PhysicalVinylSleeveView(
                        artworkURL: next.artworkURL,
                        sleeveSize: sleeveSide * 0.82,
                        isPlaying: false,
                        palette: palette,
                        discPeekingRatio: 0.14
                    )
                    .opacity(0.46)
                    .rotation3DEffect(.degrees(-22), axis: (x: 0, y: 1, z: 0))
                    .offset(x: sleeveSide * 1.24 + albumDragOffset * 0.65)
                    .onTapGesture { coordinator.nextTrack(userInitiated: true) }
                }

                // Hero physical vinyl sleeve + grooved LP disc in crisp foreground
                PhysicalVinylSleeveView(
                    artworkURL: coordinator.currentTrack?.artworkURL,
                    sleeveSize: sleeveSide,
                    isPlaying: coordinator.isPlaying,
                    palette: palette,
                    discPeekingRatio: 0.34
                )
                .offset(x: albumDragOffset)
                .rotationEffect(.degrees(Double(albumDragOffset) * 0.015))
                .onTapGesture {
                    KinoHaptics.shared.selection()
                    withAnimation(.easeInOut(duration: 0.28)) {
                        showingLyrics = true
                    }
                }
                .onLongPressGesture(minimumDuration: 0.35) {
                    KinoHaptics.shared.tap()
                    onOpenDrawer()
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: sleeveSide + 28)
            .contentShape(Rectangle())
            .gesture(albumSwipeGesture)

            Spacer(minLength: 20)

            // Open breathing editorial lower stage (NO boxes, NO vertical divider)
            VStack(spacing: 14) {
                if let lyric = activeLyricText {
                    Text(lyric)
                        .font(.system(size: 16, weight: .regular))
                        .foregroundStyle(palette.textSecondary)
                        .lineLimit(1)
                        .transition(.opacity)
                }

                HStack(alignment: .center, spacing: 16) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(coordinator.currentTrack?.title ?? "轻点播放开始听歌")
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(palette.textPrimary)
                        Text(coordinator.currentTrack?.artistDisplay ?? "")
                            .font(.system(size: 15, weight: .regular))
                            .foregroundStyle(palette.textSecondary)
                    }
                    Spacer(minLength: 16)
                    HandDrawnHeartButton(
                        isLiked: coordinator.isCurrentTrackLiked,
                        palette: palette
                    ) {
                        coordinator.toggleLikeCurrentTrack()
                    }
                }

                HandDrawnInkProgressBar(
                    progress: coordinator.progress,
                    currentTime: coordinator.currentTime,
                    duration: coordinator.duration,
                    palette: palette,
                    onSeek: { coordinator.seek(to: $0) }
                )

                HandDrawnSinglePauseButton(
                    isPlaying: coordinator.isPlaying,
                    isBuffering: coordinator.isBuffering,
                    palette: palette,
                    size: 58
                ) {
                    coordinator.togglePlayPause()
                }
                .padding(.top, 4)
            }
            .frame(maxWidth: min(size.width * 0.48, 460))

            Spacer(minLength: 12)

            HStack(spacing: 36) {
                Button {
                    KinoHaptics.shared.selection()
                    onOpenPlaylist()
                } label: {
                    HandDrawnUpwardArc(palette: palette)
                        .padding(.vertical, 8)
                        .padding(.horizontal, 20)
                }
                .buttonStyle(.plain)
            }
            .padding(.bottom, 8)
        }
    }

    // MARK: - Silky-Smooth Physical Album Swipe Stage (iPhone)

    private func physicalSwipeAlbumStage(sleeveSide: CGFloat, containerWidth: CGFloat) -> some View {
        let peekDistance = containerWidth * 0.78

        return ZStack {
            if let prev = coordinator.previousPreviewTrack {
                PhysicalVinylSleeveView(
                    artworkURL: prev.artworkURL,
                    sleeveSize: sleeveSide * 0.90,
                    isPlaying: false,
                    palette: palette,
                    discPeekingRatio: 0.14
                )
                .opacity(0.62)
                .offset(x: -peekDistance + albumDragOffset * 0.85)
                .rotationEffect(.degrees(-2.5 + Double(albumDragOffset) * 0.015))
            }

            if let next = coordinator.nextPreviewTrack {
                PhysicalVinylSleeveView(
                    artworkURL: next.artworkURL,
                    sleeveSize: sleeveSide * 0.90,
                    isPlaying: false,
                    palette: palette,
                    discPeekingRatio: 0.14
                )
                .opacity(0.62)
                .offset(x: peekDistance + albumDragOffset * 0.85)
                .rotationEffect(.degrees(2.5 + Double(albumDragOffset) * 0.015))
            }

            PhysicalVinylSleeveView(
                artworkURL: coordinator.currentTrack?.artworkURL,
                sleeveSize: sleeveSide,
                isPlaying: coordinator.isPlaying,
                palette: palette,
                discPeekingRatio: 0.30
            )
            .offset(x: albumDragOffset)
            .rotationEffect(.degrees(Double(albumDragOffset) * 0.024))
            .scaleEffect(isAlbumSwiping ? 0.97 : 1.0)
            .onTapGesture {
                KinoHaptics.shared.selection()
                withAnimation(.easeInOut(duration: 0.28)) {
                    showingLyrics = true
                }
            }
            .onLongPressGesture(minimumDuration: 0.35) {
                KinoHaptics.shared.tap()
                onOpenDrawer()
            }
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .gesture(albumSwipeGesture)
    }

    private var albumSwipeGesture: some Gesture {
        DragGesture(minimumDistance: 16)
            .onChanged { value in
                let dx = value.translation.width
                let dy = value.translation.height
                guard abs(dx) > abs(dy) * 1.1 else { return }
                isAlbumSwiping = true
                albumDragOffset = dx
            }
            .onEnded { value in
                let dx = value.translation.width
                let dy = value.translation.height
                isAlbumSwiping = false

                // Vertical swipe up -> Playlist; down -> Tool Drawer
                if abs(dy) > abs(dx) * 1.3 {
                    withAnimation(.spring(response: 0.38, dampingFraction: 0.82)) {
                        albumDragOffset = 0
                    }
                    if dy < -56 {
                        KinoHaptics.shared.selection()
                        onOpenPlaylist()
                    } else if dy > 56 {
                        KinoHaptics.shared.selection()
                        onOpenDrawer()
                    }
                    return
                }

                // Horizontal swipe on physical album -> silky switch to next/previous track
                let threshold: CGFloat = 68
                if dx < -threshold {
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
                        albumDragOffset = -280
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                        coordinator.nextTrack(userInitiated: true)
                        albumDragOffset = 180
                        withAnimation(.spring(response: 0.44, dampingFraction: 0.82)) {
                            albumDragOffset = 0
                        }
                    }
                } else if dx > threshold {
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
                        albumDragOffset = 280
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                        coordinator.previousTrack()
                        albumDragOffset = -180
                        withAnimation(.spring(response: 0.44, dampingFraction: 0.82)) {
                            albumDragOffset = 0
                        }
                    }
                } else {
                    withAnimation(.spring(response: 0.40, dampingFraction: 0.78)) {
                        albumDragOffset = 0
                    }
                }
            }
    }

    private var currentFloatingLyricText: String? {
        guard let idx = coordinator.lyrics.activeLineIndex(at: coordinator.currentTime),
              coordinator.lyrics.lines.indices.contains(idx) else {
            return nil
        }
        return coordinator.lyrics.lines[idx].text
    }
}

// MARK: - Pure Monochrome Full-Screen Word-by-Word Lyrics View (Tap Cover to Enter)

struct MusicLyricView: View {
    @ObservedObject var coordinator: MusicPlayerCoordinator
    let palette: MusicCanvasPalette
    let onDismiss: () -> Void

    @State private var showTranslation: Bool = true

    var body: some View {
        let activeIdx = coordinator.lyrics.activeLineIndex(at: coordinator.currentTime)

        ZStack(alignment: .bottomTrailing) {
            palette.canvas.ignoresSafeArea()

            VStack(alignment: .leading, spacing: 0) {
                // Minimal compact header
                HStack(spacing: 12) {
                    MusicArtworkImage(urlString: coordinator.currentTrack?.artworkURL, maxPixelSize: 160)
                        .frame(width: 40, height: 40)
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(coordinator.currentTrack?.title ?? "")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(palette.textPrimary)
                            .lineLimit(1)
                        Text(coordinator.currentTrack?.artistDisplay ?? "")
                            .font(.system(size: 12.5))
                            .foregroundStyle(palette.textSecondary)
                            .lineLimit(1)
                    }
                    Spacer()
                }
                .padding(.horizontal, 24)
                .padding(.top, 14)
                .padding(.bottom, 12)
                .contentShape(Rectangle())
                .onTapGesture { onDismiss() }

                if coordinator.lyrics.lines.isEmpty {
                    Spacer()
                    HStack {
                        Spacer()
                        VStack(spacing: 10) {
                            Text("纯音乐或暂无歌词")
                                .font(.system(size: 17, weight: .medium))
                                .foregroundStyle(palette.textSecondary)
                            Text("轻点屏幕返回实体唱片")
                                .font(.system(size: 12.5))
                                .foregroundStyle(palette.textTertiary)
                        }
                        Spacer()
                    }
                    Spacer()
                } else {
                    ScrollViewReader { proxy in
                        ScrollView(showsIndicators: false) {
                            LazyVStack(alignment: .leading, spacing: 24) {
                                Color.clear.frame(height: 60)

                                ForEach(Array(coordinator.lyrics.lines.enumerated()), id: \.element.id) { idx, line in
                                    let isActive = idx == activeIdx
                                    VStack(alignment: .leading, spacing: 6) {
                                        lyricLineView(line: line, isActive: isActive)
                                        if showTranslation, let trans = line.translation, !trans.isEmpty {
                                            Text(trans)
                                                .font(.system(size: isActive ? 16 : 14, weight: .regular))
                                                .foregroundStyle(isActive ? palette.textSecondary : palette.textTertiary)
                                        }
                                    }
                                    .id(line.id)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        KinoHaptics.shared.selection()
                                        coordinator.seek(to: line.startTime)
                                    }
                                    .animation(.easeOut(duration: 0.25), value: isActive)
                                }

                                Color.clear.frame(height: 160)
                            }
                            .padding(.horizontal, 26)
                        }
                        .onChange(of: activeIdx) { newIdx in
                            guard let newIdx, coordinator.lyrics.lines.indices.contains(newIdx) else { return }
                            withAnimation(.easeInOut(duration: 0.42)) {
                                proxy.scrollTo(coordinator.lyrics.lines[newIdx].id, anchor: .center)
                            }
                        }
                    }
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { onDismiss() }

            // Minimal floating translation toggle ("译")
            if coordinator.lyrics.hasTranslation {
                Button {
                    KinoHaptics.shared.selection()
                    showTranslation.toggle()
                } label: {
                    Text("译")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(showTranslation ? palette.textPrimary : palette.textTertiary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(palette.surface, in: Capsule())
                        .overlay(Capsule().stroke(palette.hairline, lineWidth: 0.6))
                }
                .buttonStyle(.plain)
                .padding(.trailing, 24)
                .padding(.bottom, 26)
            }
        }
    }

    @ViewBuilder
    private func lyricLineView(line: MusicLyricLine, isActive: Bool) -> some View {
        if isActive && !line.words.isEmpty {
            // Word-by-word progressive YRC highlight
            let composed = line.words.reduce(Text("")) { acc, word in
                let prog = word.progress(at: coordinator.currentTime)
                let opacity = prog >= 0.45 ? 0.98 : 0.42
                return acc + Text(word.text)
                    .foregroundColor(palette.isDark ? Color.white.opacity(opacity) : Color.black.opacity(opacity))
            }
            composed
                .font(.system(size: 26, weight: .bold))
                .lineSpacing(6)
        } else {
            Text(line.text)
                .font(.system(size: isActive ? 26 : 21, weight: isActive ? .bold : .semibold))
                .foregroundStyle(isActive ? palette.textPrimary : palette.textTertiary)
                .lineSpacing(6)
        }
    }
}
