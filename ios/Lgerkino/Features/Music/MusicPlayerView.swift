import SwiftUI

// MARK: - Paper Listening Room Full-Screen Player (Warm Paper Unified + 120Hz Silky Vinyl Carousel)

struct MusicPlayerView: View {
    @ObservedObject var coordinator: MusicPlayerCoordinator
    @ObservedObject private var store: MusicStore
    let palette: MusicCanvasPalette
    let onOpenDrawer: () -> Void
    let onOpenPlaylist: () -> Void
    let onOpenDiscover: () -> Void

    @State private var showingLyrics: Bool = false

    init(
        coordinator: MusicPlayerCoordinator,
        palette: MusicCanvasPalette,
        onOpenDrawer: @escaping () -> Void,
        onOpenPlaylist: @escaping () -> Void,
        onOpenDiscover: @escaping () -> Void
    ) {
        self.coordinator = coordinator
        self._store = ObservedObject(wrappedValue: coordinator.store)
        self.palette = palette
        self.onOpenDrawer = onOpenDrawer
        self.onOpenPlaylist = onOpenPlaylist
        self.onOpenDiscover = onOpenDiscover
    }

    var body: some View {
        GeometryReader { geo in
            let isWideLandscape = geo.size.width > geo.size.height && geo.size.width >= 680

            ZStack {
                PaperListeningCanvasBackground(palette: palette)

                if showingLyrics {
                    MusicLyricView(
                        coordinator: coordinator,
                        clock: coordinator.clock,
                        palette: palette,
                        onDismiss: {
                            withAnimation(.easeInOut(duration: 0.26)) {
                                showingLyrics = false
                            }
                        }
                    )
                    .transition(.opacity)
                } else if isWideLandscape {
                    iPadGalleryStage(size: geo.size)
                        .transition(.opacity)
                } else {
                    iPhoneGalleryStage(size: geo.size)
                        .transition(.opacity)
                }

                // Restrained transient status pill (only appears briefly on user actions)
                if let banner = coordinator.statusBanner {
                    VStack {
                        Text(banner)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(palette.textPrimary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(palette.surface, in: Capsule())
                            .overlay(Capsule().stroke(palette.hairline, lineWidth: 0.6))
                            .shadow(color: palette.warmShadow.opacity(0.6), radius: 8, x: 0, y: 4)
                            .padding(.top, 54)
                        Spacer()
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                    .allowsHitTesting(false)
                }
            }
            .animation(.easeInOut(duration: 0.20), value: coordinator.statusBanner)
        }
    }

    // MARK: - Top Swiss Folio Bar (ECM Stillness + Josef Müller-Brockmann Grid Balance)

    private var topFolioBar: some View {
        HStack(alignment: .center) {
            // Left: quiet monospaced catalog index (tap or pull down for Tool Drawer)
            Button {
                KinoHaptics.shared.selection()
                onOpenDrawer()
            } label: {
                HStack(spacing: 5) {
                    if coordinator.isPrivateFM {
                        Circle()
                            .fill(palette.vermilion)
                            .frame(width: 5, height: 5)
                        Text("FM")
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .kerning(1.2)
                            .foregroundStyle(palette.vermilion)
                    } else if !coordinator.queue.isEmpty {
                        Text(String(format: "%02d / %02d", coordinator.currentIndex + 1, coordinator.queue.count))
                            .font(.system(size: 10.5, weight: .regular, design: .monospaced))
                            .kerning(0.8)
                            .foregroundStyle(palette.textTertiary)
                    } else {
                        Text("00 / 00")
                            .font(.system(size: 10.5, weight: .regular, design: .monospaced))
                            .foregroundStyle(palette.textTertiary)
                    }
                }
                .frame(minWidth: 64, alignment: .leading)
                .padding(.vertical, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("打开工具抽屉")

            Spacer()

            // Center: hand-drawn radio tuner (Standard <-> Private FM)
            HandDrawnRadioButton(
                isActiveFM: coordinator.isPrivateFM,
                palette: palette
            ) {
                coordinator.togglePrivateFM()
            }

            Spacer()

            // Right: quiet architectural 4-dot grid icon (tap to open Discover space)
            Button {
                KinoHaptics.shared.selection()
                onOpenDiscover()
            } label: {
                HStack {
                    Spacer()
                    DiscoverGridDotMark(palette: palette)
                }
                .frame(minWidth: 64, alignment: .trailing)
                .padding(.vertical, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("打开音乐发现页")
        }
        .padding(.horizontal, 26)
        .padding(.top, 8)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 22)
                .onEnded { val in
                    if val.translation.height > 36 && abs(val.translation.height) > abs(val.translation.width) {
                        KinoHaptics.shared.selection()
                        onOpenDrawer()
                    }
                }
        )
    }

    // MARK: - iPhone Portrait Gallery Stage (Grounded Lower Console + Elevated Centerpiece)

    private func iPhoneGalleryStage(size: CGSize) -> some View {
        let sleeveSide = min(size.width * 0.65, size.height * 0.37, 286)
        let horizontalPad: CGFloat = 28

        return VStack(spacing: 0) {
            topFolioBar

            // Upper breathing gallery space (flexes gently on tall phones so artwork commands the upper-center)
            Spacer(minLength: 10)

            // Isolated 120Hz silky physical vinyl carousel (never re-rendered on 4Hz playback ticks)
            VinylAlbumCarousel(
                prevTrack: coordinator.previousPreviewTrack,
                currentTrack: coordinator.currentTrack,
                nextTrack: coordinator.nextPreviewTrack,
                isPlaying: coordinator.isPlaying,
                sleeveSide: sleeveSide,
                containerWidth: size.width,
                palette: palette,
                isWideLandscape: false,
                onTapCover: {
                    KinoHaptics.shared.selection()
                    withAnimation(.easeInOut(duration: 0.26)) {
                        showingLyrics = true
                    }
                },
                onLongPressCover: {
                    KinoHaptics.shared.tap()
                    onOpenDrawer()
                },
                onNext: {
                    coordinator.nextTrack(userInitiated: true)
                },
                onPrevious: {
                    coordinator.previousTrack()
                },
                onSwipeUp: {
                    KinoHaptics.shared.selection()
                    onOpenPlaylist()
                },
                onSwipeDown: {
                    KinoHaptics.shared.selection()
                    onOpenDrawer()
                }
            )
            .frame(height: sleeveSide + 34)

            // Flexible gallery whitespace between the exhibition object and the grounded bottom console
            Spacer(minLength: 18)

            // Grounded Lower Control Console (tight, ergonomic thumb-zone anchor — never floats into middle)
            VStack(spacing: 0) {
                // Editorial colophon: left-aligned title + artist, right-aligned Hanko vermilion heart
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(coordinator.currentTrack?.title ?? "轻点播放开始听歌")
                            .font(.system(size: 22, weight: .semibold))
                            .tracking(-0.3)
                            .foregroundStyle(palette.textPrimary)
                            .lineLimit(1)
                        Text(artistSubtitle)
                            .font(.system(size: 13.5, weight: .regular))
                            .foregroundStyle(palette.textSecondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    HandDrawnHeartButton(
                        isLiked: coordinator.currentTrack.map { store.isFavorite($0) } ?? false,
                        palette: palette
                    ) {
                        coordinator.toggleLikeCurrentTrack()
                    }
                }
                .padding(.horizontal, horizontalPad)

                // Whispered single-line active lyric (isolated 4Hz clock observer; quiet breathing room when empty)
                FloatingLyricWhisperView(
                    lyrics: coordinator.lyrics,
                    clock: coordinator.clock,
                    palette: palette
                ) {
                    KinoHaptics.shared.selection()
                    withAnimation(.easeInOut(duration: 0.26)) {
                        showingLyrics = true
                    }
                }
                .padding(.horizontal, horizontalPad)
                .padding(.top, 10)

                // Braun Vernier precision scrubber (isolated 4Hz clock observer)
                VernierProgressBarView(
                    clock: coordinator.clock,
                    palette: palette,
                    onSeek: { coordinator.seek(to: $0) }
                )
                .padding(.horizontal, horizontalPad)
                .padding(.top, 12)

                // Primary Mechanical Play/Pause Anchor — grounded comfortably in the lower thumb zone
                ZStack {
                    if coordinator.isPrivateFM {
                        HStack {
                            Button {
                                coordinator.dislikeCurrentFMTrack()
                            } label: {
                                Image(systemName: "hand.thumbsdown")
                                    .font(.system(size: 16, weight: .light))
                                    .foregroundStyle(palette.textSecondary)
                                    .frame(width: 44, height: 44)
                                    .contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .offset(x: -76)
                        }
                    }

                    BraunTactilePlayButton(
                        isPlaying: coordinator.isPlaying,
                        isBuffering: coordinator.isBuffering,
                        palette: palette,
                        size: 64
                    ) {
                        coordinator.togglePlayPause()
                    }
                }
                .padding(.top, 14)

                // Subtle bottom hand-drawn upward arc (tap or swipe up -> Vinyl Crate Playlist Space)
                Button {
                    KinoHaptics.shared.selection()
                    onOpenPlaylist()
                } label: {
                    HandDrawnUpwardArc(palette: palette)
                        .padding(.vertical, 10)
                        .padding(.horizontal, 48)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.top, 10)
                .padding(.bottom, 4)
            }
        }
    }

    // MARK: - iPad Landscape Fluid 3D Gallery Stage

    private func iPadGalleryStage(size: CGSize) -> some View {
        let sleeveSide = min(size.height * 0.44, size.width * 0.28, 300)

        return VStack(spacing: 0) {
            topFolioBar

            Spacer(minLength: 14)

            VinylAlbumCarousel(
                prevTrack: coordinator.previousPreviewTrack,
                currentTrack: coordinator.currentTrack,
                nextTrack: coordinator.nextPreviewTrack,
                isPlaying: coordinator.isPlaying,
                sleeveSide: sleeveSide,
                containerWidth: size.width,
                palette: palette,
                isWideLandscape: true,
                onTapCover: {
                    KinoHaptics.shared.selection()
                    withAnimation(.easeInOut(duration: 0.26)) {
                        showingLyrics = true
                    }
                },
                onLongPressCover: {
                    KinoHaptics.shared.tap()
                    onOpenDrawer()
                },
                onNext: {
                    coordinator.nextTrack(userInitiated: true)
                },
                onPrevious: {
                    coordinator.previousTrack()
                },
                onSwipeUp: {
                    KinoHaptics.shared.selection()
                    onOpenPlaylist()
                },
                onSwipeDown: {
                    KinoHaptics.shared.selection()
                    onOpenDrawer()
                }
            )
            .frame(height: sleeveSide + 34)

            Spacer(minLength: 16)

            // Grounded editorial console on wide canvas
            VStack(spacing: 0) {
                FloatingLyricWhisperView(
                    lyrics: coordinator.lyrics,
                    clock: coordinator.clock,
                    palette: palette,
                    alignment: .center
                ) {
                    KinoHaptics.shared.selection()
                    withAnimation(.easeInOut(duration: 0.26)) {
                        showingLyrics = true
                    }
                }
                .padding(.bottom, 10)

                HStack(alignment: .center, spacing: 14) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(coordinator.currentTrack?.title ?? "轻点播放开始听歌")
                            .font(.system(size: 22, weight: .semibold))
                            .tracking(-0.3)
                            .foregroundStyle(palette.textPrimary)
                            .lineLimit(1)
                        Text(coordinator.currentTrack?.artistDisplay ?? "")
                            .font(.system(size: 14.5, weight: .regular))
                            .foregroundStyle(palette.textSecondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 14)
                    HandDrawnHeartButton(
                        isLiked: coordinator.currentTrack.map { store.isFavorite($0) } ?? false,
                        palette: palette
                    ) {
                        coordinator.toggleLikeCurrentTrack()
                    }
                }

                VernierProgressBarView(
                    clock: coordinator.clock,
                    palette: palette,
                    onSeek: { coordinator.seek(to: $0) }
                )
                .padding(.top, 10)

                BraunTactilePlayButton(
                    isPlaying: coordinator.isPlaying,
                    isBuffering: coordinator.isBuffering,
                    palette: palette,
                    size: 60
                ) {
                    coordinator.togglePlayPause()
                }
                .padding(.top, 12)

                Button {
                    KinoHaptics.shared.selection()
                    onOpenPlaylist()
                } label: {
                    HandDrawnUpwardArc(palette: palette)
                        .padding(.vertical, 8)
                        .padding(.horizontal, 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.top, 8)
                .padding(.bottom, 6)
            }
            .frame(maxWidth: min(size.width * 0.48, 460))
        }
    }

    private var artistSubtitle: String {
        guard let track = coordinator.currentTrack else {
            return "左右轻滑唱片切歌"
        }
        if !track.album.isEmpty && track.album != track.title {
            return "\(track.artistDisplay) · \(track.album)"
        }
        return track.artistDisplay
    }
}

// MARK: - Quiet Architectural 4-Dot Discover Glyph (Swiss Grid Symmetry)

private struct DiscoverGridDotMark: View {
    let palette: MusicCanvasPalette

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 4) {
                Circle().fill(palette.textSecondary).frame(width: 3.2, height: 3.2)
                Circle().fill(palette.textTertiary).frame(width: 3.2, height: 3.2)
            }
            HStack(spacing: 4) {
                Circle().fill(palette.textTertiary).frame(width: 3.2, height: 3.2)
                Circle().fill(palette.textSecondary).frame(width: 3.2, height: 3.2)
            }
        }
        .padding(4)
    }
}

// MARK: - Isolated 4Hz Whispered Active Lyric Row

private struct FloatingLyricWhisperView: View {
    let lyrics: MusicLyricDocument
    @ObservedObject var clock: MusicPlaybackClock
    let palette: MusicCanvasPalette
    var alignment: HorizontalAlignment = .leading
    let onTap: () -> Void

    private var activeLineText: String? {
        guard let idx = lyrics.activeLineIndex(at: clock.currentTime),
              lyrics.lines.indices.contains(idx) else {
            return nil
        }
        return lyrics.lines[idx].text
    }

    var body: some View {
        HStack {
            if alignment == .center { Spacer(minLength: 0) }
            if let text = activeLineText, !text.isEmpty {
                Text(text)
                    .font(.system(size: 12.5, weight: .regular))
                    .foregroundStyle(palette.textTertiary)
                    .lineLimit(1)
                    .id(text)
                    .transition(.opacity)
            } else {
                Text(" ")
                    .font(.system(size: 12.5))
                    .opacity(0)
            }
            if alignment == .leading || alignment == .center { Spacer(minLength: 0) }
        }
        .frame(height: 18)
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
        .animation(.easeInOut(duration: 0.25), value: activeLineText)
    }
}

// MARK: - Locked 120Hz Continuous Interactive Vinyl Carousel (Zero Clock Re-renders, Zero Snap Flash)

private struct VinylAlbumCarousel: View {
    let prevTrack: MusicTrack?
    let currentTrack: MusicTrack?
    let nextTrack: MusicTrack?
    let isPlaying: Bool
    let sleeveSide: CGFloat
    let containerWidth: CGFloat
    let palette: MusicCanvasPalette
    let isWideLandscape: Bool
    let onTapCover: () -> Void
    let onLongPressCover: () -> Void
    let onNext: () -> Void
    let onPrevious: () -> Void
    let onSwipeUp: () -> Void
    let onSwipeDown: () -> Void

    private enum DragAxis {
        case none, horizontal, vertical
    }

    @State private var dragOffset: CGFloat = 0
    @State private var axisLock: DragAxis = .none
    @State private var isCommitting: Bool = false

    private var pageSpan: CGFloat {
        isWideLandscape ? (sleeveSide * 1.42) : (containerWidth * 0.86)
    }

    var body: some View {
        let span = max(1, pageSpan)
        let progress = max(-1.15, min(1.15, dragOffset / span))
        let absP = abs(progress)

        // Smooth continuous interpolation for Prev / Center / Next sleeves
        let centerScale = 1.0 - absP * 0.12
        let centerOpacity = 1.0 - absP * 0.42
        let centerTilt = Double(progress) * (isWideLandscape ? 3.0 : 4.2)

        let nextFocus = max(0, -progress) // 0 at rest -> 1 when swiped fully left
        let nextScale = 0.88 + nextFocus * 0.12
        let nextOpacity = (isWideLandscape ? 0.48 : 0.56) + nextFocus * (isWideLandscape ? 0.52 : 0.44)
        let nextTilt = (1.0 - nextFocus) * (isWideLandscape ? 0.0 : 3.2)

        let prevFocus = max(0, progress) // 0 at rest -> 1 when swiped fully right
        let prevScale = 0.88 + prevFocus * 0.12
        let prevOpacity = (isWideLandscape ? 0.48 : 0.56) + prevFocus * (isWideLandscape ? 0.52 : 0.44)
        let prevTilt = -(1.0 - prevFocus) * (isWideLandscape ? 0.0 : 3.2)

        ZStack {
            // Previous physical sleeve
            if let prev = prevTrack {
                PhysicalVinylSleeveView(
                    artworkURL: prev.artworkURL,
                    sleeveSize: sleeveSide,
                    isPlaying: false,
                    palette: palette,
                    discPeekingRatio: 0.16,
                    showTangentialStylus: false,
                    allowDiscSpin: false
                )
                .scaleEffect(prevScale)
                .opacity(prevOpacity)
                .rotationEffect(.degrees(prevTilt))
                .rotation3DEffect(
                    .degrees(isWideLandscape ? Double(1.0 - prevFocus) * 18.0 : 0),
                    axis: (x: 0, y: 1, z: 0)
                )
                .offset(x: -span + dragOffset)
                .zIndex(prevFocus > 0.5 ? 2 : 1)
                .onTapGesture {
                    if isWideLandscape { commitSwitch(direction: 1) }
                }
            }

            // Next physical sleeve
            if let next = nextTrack {
                PhysicalVinylSleeveView(
                    artworkURL: next.artworkURL,
                    sleeveSize: sleeveSide,
                    isPlaying: false,
                    palette: palette,
                    discPeekingRatio: 0.16,
                    showTangentialStylus: false,
                    allowDiscSpin: false
                )
                .scaleEffect(nextScale)
                .opacity(nextOpacity)
                .rotationEffect(.degrees(nextTilt))
                .rotation3DEffect(
                    .degrees(isWideLandscape ? -Double(1.0 - nextFocus) * 18.0 : 0),
                    axis: (x: 0, y: 1, z: 0)
                )
                .offset(x: span + dragOffset)
                .zIndex(nextFocus > 0.5 ? 2 : 1)
                .onTapGesture {
                    if isWideLandscape { commitSwitch(direction: -1) }
                }
            }

            // Center hero physical vinyl sleeve + GPU-rotated LP platter + Beogram tangential cue
            PhysicalVinylSleeveView(
                artworkURL: currentTrack?.artworkURL,
                sleeveSize: sleeveSide,
                isPlaying: isPlaying && !isCommitting,
                palette: palette,
                discPeekingRatio: 0.30,
                showTangentialStylus: true,
                allowDiscSpin: true
            )
            .scaleEffect(centerScale)
            .opacity(centerOpacity)
            .rotationEffect(.degrees(centerTilt))
            .offset(x: dragOffset)
            .zIndex(absP > 0.5 ? 1 : 2)
            .onTapGesture {
                guard !isCommitting && abs(dragOffset) < 4 else { return }
                onTapCover()
            }
            .onLongPressGesture(minimumDuration: 0.35) {
                guard !isCommitting && abs(dragOffset) < 4 else { return }
                onLongPressCover()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .gesture(carouselGesture)
    }

    private var carouselGesture: some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { value in
                guard !isCommitting else { return }
                let dx = value.translation.width
                let dy = value.translation.height

                if axisLock == .none {
                    if abs(dx) >= abs(dy) * 1.15 && abs(dx) > 8 {
                        axisLock = .horizontal
                    } else if abs(dy) > abs(dx) * 1.15 && abs(dy) > 10 {
                        axisLock = .vertical
                    }
                }

                guard axisLock == .horizontal else { return }

                // Gentle rubber-band resistance if there is no neighbor in that direction
                let hasTarget = (dx < 0 && nextTrack != nil) || (dx > 0 && prevTrack != nil)
                dragOffset = hasTarget ? dx : dx * 0.26
            }
            .onEnded { value in
                defer { axisLock = .none }
                guard !isCommitting else { return }

                let dx = value.translation.width
                let dy = value.translation.height
                let predictedX = value.predictedEndTranslation.width

                if axisLock == .vertical {
                    if dy < -52 {
                        onSwipeUp()
                    } else if dy > 52 {
                        onSwipeDown()
                    }
                    return
                }

                let distanceThreshold = pageSpan * 0.24
                let velocityThreshold = pageSpan * 0.42

                if (dx < -distanceThreshold || predictedX < -velocityThreshold) && nextTrack != nil {
                    commitSwitch(direction: -1)
                } else if (dx > distanceThreshold || predictedX > velocityThreshold) && prevTrack != nil {
                    commitSwitch(direction: 1)
                } else {
                    withAnimation(.interactiveSpring(response: 0.34, dampingFraction: 0.82)) {
                        dragOffset = 0
                    }
                }
            }
    }

    /// Slides incoming sleeve cleanly to exact center, then atomically swaps index & resets offset in a single animation-free frame.
    private func commitSwitch(direction: CGFloat) {
        guard !isCommitting else { return }
        isCommitting = true
        let target = direction * pageSpan

        withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
            dragOffset = target
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.24) {
            var tx = Transaction()
            tx.disablesAnimations = true
            withTransaction(tx) {
                dragOffset = 0
                if direction < 0 {
                    onNext()
                } else {
                    onPrevious()
                }
            }
            isCommitting = false
        }
    }
}

// MARK: - Warm-Paper Full-Screen Word-by-Word Lyrics View (Tap Cover to Enter)

struct MusicLyricView: View {
    @ObservedObject var coordinator: MusicPlayerCoordinator
    @ObservedObject var clock: MusicPlaybackClock
    let palette: MusicCanvasPalette
    let onDismiss: () -> Void

    @State private var showTranslation: Bool = true
    @State private var isUserScrolling: Bool = false
    @State private var resumeAutoScrollTask: Task<Void, Never>?

    var body: some View {
        let activeIdx = coordinator.lyrics.activeLineIndex(at: clock.currentTime)

        ZStack(alignment: .bottomTrailing) {
            PaperListeningCanvasBackground(palette: palette)

            VStack(alignment: .leading, spacing: 0) {
                // Editorial compact album colophon header (tap header or chevron to return to vinyl)
                HStack(spacing: 12) {
                    MusicArtworkImage(
                        urlString: coordinator.currentTrack?.artworkURL,
                        maxPixelSize: 160,
                        isDarkCanvas: palette.isDark
                    )
                    .frame(width: 42, height: 42)
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .stroke(palette.hairline, lineWidth: 0.6)
                    )

                    VStack(alignment: .leading, spacing: 2) {
                        Text(coordinator.currentTrack?.title ?? "")
                            .font(.system(size: 15.5, weight: .semibold))
                            .foregroundStyle(palette.textPrimary)
                            .lineLimit(1)
                        Text(coordinator.currentTrack?.artistDisplay ?? "")
                            .font(.system(size: 12.5))
                            .foregroundStyle(palette.textSecondary)
                            .lineLimit(1)
                    }
                    Spacer()

                    Button {
                        KinoHaptics.shared.selection()
                        onDismiss()
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(palette.textSecondary)
                            .frame(width: 34, height: 34)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("返回唱片封面")
                }
                .padding(.horizontal, 26)
                .padding(.top, 14)
                .padding(.bottom, 12)
                .contentShape(Rectangle())
                .onTapGesture { onDismiss() }

                HandDrawnInkDivider(palette: palette)
                    .padding(.horizontal, 26)

                if coordinator.lyrics.lines.isEmpty {
                    VStack(spacing: 10) {
                        Spacer()
                        Text("纯音乐或暂无歌词")
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(palette.textSecondary)
                        Text("轻点纸面返回实体唱片")
                            .font(.system(size: 12.5))
                            .foregroundStyle(palette.textTertiary)
                        Spacer()
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .onTapGesture { onDismiss() }
                } else {
                    ScrollViewReader { proxy in
                        ScrollView(.vertical, showsIndicators: false) {
                            VStack(alignment: .leading, spacing: 24) {
                                Color.clear.frame(height: 54)

                                ForEach(Array(coordinator.lyrics.lines.enumerated()), id: \.offset) { idx, line in
                                    let isActive = idx == activeIdx
                                    Button {
                                        KinoHaptics.shared.selection()
                                        isUserScrolling = false
                                        resumeAutoScrollTask?.cancel()
                                        coordinator.seek(to: line.startTime)
                                        withAnimation(.easeInOut(duration: 0.35)) {
                                            proxy.scrollTo(idx, anchor: .center)
                                        }
                                    } label: {
                                        VStack(alignment: .leading, spacing: 6) {
                                            lyricLineView(line: line, isActive: isActive)
                                            if showTranslation, let trans = line.translation, !trans.isEmpty {
                                                Text(trans)
                                                    .font(.system(size: isActive ? 15.5 : 13.5, weight: .regular))
                                                    .foregroundStyle(isActive ? palette.textSecondary : palette.textTertiary)
                                            }
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .id(idx)
                                    .animation(.easeOut(duration: 0.22), value: isActive)
                                }

                                Color.clear.frame(height: 180)
                            }
                            .padding(.horizontal, 28)
                        }
                        .simultaneousGesture(
                            DragGesture(minimumDistance: 6)
                                .onChanged { _ in
                                    isUserScrolling = true
                                    resumeAutoScrollTask?.cancel()
                                }
                                .onEnded { _ in
                                    resumeAutoScrollTask?.cancel()
                                    resumeAutoScrollTask = Task {
                                        try? await Task.sleep(nanoseconds: 3_500_000_000)
                                        if !Task.isCancelled {
                                            await MainActor.run {
                                                isUserScrolling = false
                                            }
                                        }
                                    }
                                }
                        )
                        .onAppear {
                            if let idx = activeIdx, coordinator.lyrics.lines.indices.contains(idx) {
                                DispatchQueue.main.async {
                                    proxy.scrollTo(idx, anchor: .center)
                                }
                            }
                        }
                        .onChange(of: coordinator.lyrics) { _ in
                            guard !isUserScrolling,
                                  let idx = coordinator.lyrics.activeLineIndex(at: clock.currentTime),
                                  coordinator.lyrics.lines.indices.contains(idx) else { return }
                            DispatchQueue.main.async {
                                withAnimation(.easeInOut(duration: 0.38)) {
                                    proxy.scrollTo(idx, anchor: .center)
                                }
                            }
                        }
                        .onChange(of: activeIdx) { newIdx in
                            guard !isUserScrolling,
                                  let newIdx,
                                  coordinator.lyrics.lines.indices.contains(newIdx) else { return }
                            withAnimation(.easeInOut(duration: 0.42)) {
                                proxy.scrollTo(newIdx, anchor: .center)
                            }
                        }
                    }
                }
            }
            .onDisappear {
                resumeAutoScrollTask?.cancel()
            }

            if coordinator.lyrics.hasTranslation {
                Button {
                    KinoHaptics.shared.selection()
                    showTranslation.toggle()
                } label: {
                    Text("译")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(showTranslation ? palette.vermilion : palette.textTertiary)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 7)
                        .background(palette.surface, in: Capsule())
                        .overlay(Capsule().stroke(showTranslation ? palette.vermilion.opacity(0.42) : palette.hairline, lineWidth: 0.8))
                        .shadow(color: palette.warmShadow.opacity(0.5), radius: 6, x: 0, y: 3)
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
            let composed = line.words.reduce(Text("")) { acc, word in
                let prog = word.progress(at: clock.currentTime)
                let color: Color = prog >= 0.45 ? palette.textPrimary : palette.textTertiary
                return acc + Text(word.text).foregroundColor(color)
            }
            composed
                .font(.system(size: 25, weight: .bold))
                .lineSpacing(6)
        } else {
            Text(line.text)
                .font(.system(size: isActive ? 25 : 20, weight: isActive ? .bold : .medium))
                .foregroundStyle(isActive ? palette.textPrimary : palette.textTertiary)
                .lineSpacing(6)
        }
    }
}
