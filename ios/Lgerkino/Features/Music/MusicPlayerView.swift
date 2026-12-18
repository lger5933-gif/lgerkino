import SwiftUI

// MARK: - Vintage Broadsheet Paper Listening Room Player
// Pure gesture choreography: Swipe Down -> Tools · Swipe Up -> Playlists · Swipe Left -> Discover · Swipe Right -> Return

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
                            withAnimation(.easeInOut(duration: 0.24)) {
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

                // Restrained transient editorial status pill (only appears briefly on user actions)
                if let banner = coordinator.statusBanner {
                    VStack {
                        Text(banner)
                            .font(.system(size: 12.5, weight: .medium, design: .serif))
                            .foregroundStyle(palette.textPrimary)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 7)
                            .background(palette.surface, in: Capsule())
                            .overlay(Capsule().stroke(palette.hairline, lineWidth: 0.7))
                            .shadow(color: palette.warmShadow.opacity(0.6), radius: 8, x: 0, y: 4)
                            .padding(.top, 52)
                        Spacer()
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                    .allowsHitTesting(false)
                }
            }
            .animation(.easeInOut(duration: 0.20), value: coordinator.statusBanner)
        }
    }

    // MARK: - Silent Broadsheet Top Rule (Zero "FM" or Small Cluttered Text; Swipe Down -> Tools, Swipe Left -> Discover)

    private func broadsheetTopTrim(horizontalPad: CGFloat) -> some View {
        VStack(spacing: 0) {
            BroadsheetDoubleRule(palette: palette, heavyFirst: true)
                .padding(.horizontal, horizontalPad)
        }
        .padding(.top, 14)
        .padding(.bottom, 12)
        .contentShape(Rectangle())
        .gesture(playerAreaNavigationGesture)
    }

    /// Unified non-carousel navigation gesture: Swipe Down -> Drawer, Swipe Up -> Playlist, Swipe Left -> Discover.
    private var playerAreaNavigationGesture: some Gesture {
        DragGesture(minimumDistance: 20)
            .onEnded { val in
                let dx = val.translation.width
                let dy = val.translation.height
                if abs(dy) > abs(dx) * 1.15 {
                    if dy > 42 {
                        KinoHaptics.shared.selection()
                        onOpenDrawer()
                    } else if dy < -42 {
                        KinoHaptics.shared.selection()
                        onOpenPlaylist()
                    }
                } else if dx < -46 && abs(dx) > abs(dy) * 1.2 {
                    KinoHaptics.shared.selection()
                    onOpenDiscover()
                }
            }
    }

    // MARK: - iPhone Portrait Broadsheet Stage

    private func iPhoneGalleryStage(size: CGSize) -> some View {
        let sleeveSide = min(size.width * 0.64, size.height * 0.36, 282)
        let horizontalPad: CGFloat = 26

        return VStack(spacing: 0) {
            broadsheetTopTrim(horizontalPad: horizontalPad)

            Spacer(minLength: 8)

            // Isolated 120Hz silky physical vinyl carousel (deterministic track matching, zero clock re-renders)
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
                    withAnimation(.easeInOut(duration: 0.24)) {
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

            // Grounded Vintage Broadsheet Lower Control Console
            VStack(spacing: 0) {
                // Editorial serif headline + Hanko vermilion seal heart
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(coordinator.currentTrack?.title ?? "轻点播放开始听歌")
                            .font(.system(size: 24, weight: .bold, design: .serif))
                            .tracking(-0.2)
                            .foregroundStyle(palette.textPrimary)
                            .lineLimit(1)
                        Text(artistSubtitle)
                            .font(.system(size: 13.5, weight: .regular, design: .serif))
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

                // Whispered active lyric in editorial serif italic (isolated 16Hz clock observer)
                FloatingLyricWhisperView(
                    lyrics: coordinator.lyrics,
                    lyricOffset: coordinator.lyricTimeOffset,
                    clock: coordinator.clock,
                    palette: palette
                ) {
                    KinoHaptics.shared.selection()
                    withAnimation(.easeInOut(duration: 0.24)) {
                        showingLyrics = true
                    }
                }
                .padding(.horizontal, horizontalPad)
                .padding(.top, 10)

                BroadsheetDoubleRule(palette: palette, heavyFirst: false)
                    .padding(.horizontal, horizontalPad)
                    .padding(.top, 12)

                // Braun Vernier precision scrubber (isolated 16Hz clock observer)
                VernierProgressBarView(
                    clock: coordinator.clock,
                    palette: palette,
                    onSeek: { coordinator.seek(to: $0) }
                )
                .padding(.horizontal, horizontalPad)
                .padding(.top, 10)

                // Primary Mechanical Play/Pause Anchor
                BraunTactilePlayButton(
                    isPlaying: coordinator.isPlaying,
                    isBuffering: coordinator.isBuffering,
                    palette: palette,
                    size: 64
                ) {
                    coordinator.togglePlayPause()
                }
                .padding(.top, 14)

                // Quiet vintage paper crease at bottom edge (zero clutter; swipe up -> Playlist)
                Capsule()
                    .fill(palette.hairline.opacity(1.2))
                    .frame(width: 34, height: 2.5)
                    .padding(.top, 18)
                    .padding(.bottom, 10)
            }
            .contentShape(Rectangle())
            .gesture(playerAreaNavigationGesture)
        }
    }

    // MARK: - iPad Landscape Vintage Broadsheet Stage

    private func iPadGalleryStage(size: CGSize) -> some View {
        let sleeveSide = min(size.height * 0.44, size.width * 0.27, 304)
        let framePad = max(36, size.width * 0.05)

        return VStack(spacing: 0) {
            broadsheetTopTrim(horizontalPad: framePad)

            Spacer(minLength: 12)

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
                    withAnimation(.easeInOut(duration: 0.24)) {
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

            Spacer(minLength: 14)

            // Grounded broadsheet console centered gracefully on wide iPad canvas
            VStack(spacing: 0) {
                FloatingLyricWhisperView(
                    lyrics: coordinator.lyrics,
                    lyricOffset: coordinator.lyricTimeOffset,
                    clock: coordinator.clock,
                    palette: palette,
                    alignment: .center
                ) {
                    KinoHaptics.shared.selection()
                    withAnimation(.easeInOut(duration: 0.24)) {
                        showingLyrics = true
                    }
                }
                .padding(.bottom, 10)

                HStack(alignment: .center, spacing: 14) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(coordinator.currentTrack?.title ?? "轻点播放开始听歌")
                            .font(.system(size: 24, weight: .bold, design: .serif))
                            .tracking(-0.2)
                            .foregroundStyle(palette.textPrimary)
                            .lineLimit(1)
                        Text(coordinator.currentTrack?.artistDisplay ?? "")
                            .font(.system(size: 14.5, weight: .regular, design: .serif))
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

                BroadsheetDoubleRule(palette: palette, heavyFirst: false)
                    .padding(.top, 10)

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

                Capsule()
                    .fill(palette.hairline.opacity(1.2))
                    .frame(width: 38, height: 2.5)
                    .padding(.top, 14)
                    .padding(.bottom, 10)
            }
            .frame(maxWidth: min(size.width * 0.50, 480))
            .contentShape(Rectangle())
            .gesture(playerAreaNavigationGesture)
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

// MARK: - Isolated 16Hz Whispered Active Lyric Row (Editorial Serif Italic)

private struct FloatingLyricWhisperView: View {
    let lyrics: MusicLyricDocument
    let lyricOffset: TimeInterval
    @ObservedObject var clock: MusicPlaybackClock
    let palette: MusicCanvasPalette
    var alignment: HorizontalAlignment = .leading
    let onTap: () -> Void

    private var activeLineText: String? {
        let effectiveTime = clock.currentTime + lyricOffset
        guard let idx = lyrics.activeLineIndex(at: effectiveTime),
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
                    .font(.system(size: 13.5, weight: .regular, design: .serif).italic())
                    .foregroundStyle(palette.textSecondary.opacity(0.86))
                    .lineLimit(1)
                    .id(text)
                    .transition(.opacity.combined(with: .offset(y: 4)))
            } else {
                Text(" ")
                    .font(.system(size: 13.5, design: .serif))
                    .opacity(0)
            }
            if alignment == .leading || alignment == .center { Spacer(minLength: 0) }
        }
        .frame(height: 20)
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
        .animation(.easeOut(duration: 0.24), value: activeLineText)
    }
}

// MARK: - Locked 120Hz Interactive Vinyl Carousel (Keyed Sleeves + Clean Commit + Zero Mismatch)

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
        isWideLandscape ? (sleeveSide * 1.44) : (containerWidth * 0.86)
    }

    var body: some View {
        let span = max(1, pageSpan)
        let progress = max(-1.15, min(1.15, dragOffset / span))
        let absP = abs(progress)

        let centerScale = 1.0 - absP * 0.12
        let centerOpacity = 1.0 - absP * 0.42
        let centerTilt = Double(progress) * (isWideLandscape ? 2.6 : 4.0)

        let nextFocus = max(0, -progress) // 0 at rest -> 1 when swiped fully left
        let nextScale = 0.88 + nextFocus * 0.12
        let nextOpacity = (isWideLandscape ? 0.52 : 0.56) + nextFocus * (isWideLandscape ? 0.48 : 0.44)
        let nextTilt = (1.0 - nextFocus) * (isWideLandscape ? 0.0 : 3.2)

        let prevFocus = max(0, progress) // 0 at rest -> 1 when swiped fully right
        let prevScale = 0.88 + prevFocus * 0.12
        let prevOpacity = (isWideLandscape ? 0.52 : 0.56) + prevFocus * (isWideLandscape ? 0.48 : 0.44)
        let prevTilt = -(1.0 - prevFocus) * (isWideLandscape ? 0.0 : 3.2)

        ZStack {
            // Previous physical sleeve (explicitly keyed to track ID so artwork never stales or mismatches)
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
                .id("prev_\(prev.id)_\(prev.artworkURL ?? "")")
                .scaleEffect(prevScale)
                .opacity(prevOpacity)
                .rotationEffect(.degrees(prevTilt))
                .rotation3DEffect(
                    .degrees(isWideLandscape ? Double(1.0 - prevFocus) * 16.0 : 0),
                    axis: (x: 0, y: 1, z: 0)
                )
                .offset(x: -span + dragOffset)
                .zIndex(prevFocus > 0.5 ? 2 : 1)
                .onTapGesture {
                    guard isWideLandscape, !isCommitting, abs(dragOffset) < 4 else { return }
                    commitSwitch(direction: 1)
                }
            }

            // Next physical sleeve (explicitly keyed to exact upcomingNextIndex track ID)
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
                .id("next_\(next.id)_\(next.artworkURL ?? "")")
                .scaleEffect(nextScale)
                .opacity(nextOpacity)
                .rotationEffect(.degrees(nextTilt))
                .rotation3DEffect(
                    .degrees(isWideLandscape ? -Double(1.0 - nextFocus) * 16.0 : 0),
                    axis: (x: 0, y: 1, z: 0)
                )
                .offset(x: span + dragOffset)
                .zIndex(nextFocus > 0.5 ? 2 : 1)
                .onTapGesture {
                    guard isWideLandscape, !isCommitting, abs(dragOffset) < 4 else { return }
                    commitSwitch(direction: -1)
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
            .id("cur_\(currentTrack?.id ?? "empty")_\(currentTrack?.artworkURL ?? "")")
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
                    if dy < -50 {
                        onSwipeUp()
                    } else if dy > 50 {
                        onSwipeDown()
                    }
                    return
                }

                let distanceThreshold = pageSpan * 0.22
                let velocityThreshold = pageSpan * 0.38

                if (dx < -distanceThreshold || predictedX < -velocityThreshold) && nextTrack != nil {
                    commitSwitch(direction: -1)
                } else if (dx > distanceThreshold || predictedX > velocityThreshold) && prevTrack != nil {
                    commitSwitch(direction: 1)
                } else {
                    withAnimation(.interactiveSpring(response: 0.30, dampingFraction: 0.84)) {
                        dragOffset = 0
                    }
                }
            }
    }

    /// Slides incoming sleeve cleanly to exact center using deterministic timing, then atomically commits track & resets offset in a single animation-free frame.
    private func commitSwitch(direction: CGFloat) {
        guard !isCommitting else { return }
        isCommitting = true
        let target = direction * pageSpan

        withAnimation(.easeOut(duration: 0.21)) {
            dragOffset = target
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
            var tx = Transaction()
            tx.disablesAnimations = true
            withTransaction(tx) {
                if direction < 0 {
                    onNext()
                } else {
                    onPrevious()
                }
                dragOffset = 0
            }
            isCommitting = false
        }
    }
}

// MARK: - Vintage Broadsheet Lyrics View (Centered Two-Column iPad Spread + Letterpress Ink Animations + Right-Swipe Back)

struct MusicLyricView: View {
    @ObservedObject var coordinator: MusicPlayerCoordinator
    @ObservedObject var clock: MusicPlaybackClock
    let palette: MusicCanvasPalette
    let onDismiss: () -> Void

    @State private var showTranslation: Bool = true
    @State private var isUserScrolling: Bool = false
    @State private var resumeAutoScrollTask: Task<Void, Never>?

    private var effectiveTime: TimeInterval {
        max(0, clock.currentTime + coordinator.lyricTimeOffset)
    }

    var body: some View {
        let activeIdx = coordinator.lyrics.activeLineIndex(at: effectiveTime)

        GeometryReader { geo in
            let isTwoColumnSpread = geo.size.width >= 720
            let isCenteredWideSingle = geo.size.width >= 560 && !isTwoColumnSpread

            ZStack {
                PaperListeningCanvasBackground(palette: palette)

                if isTwoColumnSpread {
                    iPadBroadsheetSpread(size: geo.size, activeIdx: activeIdx)
                } else {
                    compactBroadsheetLyrics(
                        size: geo.size,
                        activeIdx: activeIdx,
                        maxColumnWidth: isCenteredWideSingle ? 540 : nil
                    )
                }
            }
            .overlay(alignment: .bottomTrailing) {
                floatingEditorialTools
                    .padding(.trailing, isTwoColumnSpread ? 34 : 22)
                    .padding(.bottom, isTwoColumnSpread ? 28 : 24)
            }
            .musicSwipeRightToReturn(isEnabled: true, edgeOnly: false, onDismiss: onDismiss)
            .onDisappear {
                resumeAutoScrollTask?.cancel()
            }
        }
    }

    // MARK: - iPad Two-Column Vintage Broadsheet Spread (Left Archival Plate + Right Centered Editorial Column)

    private func iPadBroadsheetSpread(size: CGSize, activeIdx: Int?) -> some View {
        let spreadWidth = min(size.width - 64, 1120)
        let leftColWidth = min(max(280, spreadWidth * 0.37), 380)
        let sleeveSide = min(leftColWidth - 48, size.height * 0.36, 250)

        return VStack(spacing: 0) {
            BroadsheetDoubleRule(palette: palette, heavyFirst: true)
                .frame(maxWidth: spreadWidth)
                .padding(.top, 16)
                .padding(.bottom, 10)

            HStack(alignment: .center, spacing: 0) {
                // Left Broadsheet Folio Column: Archival Album Plate + Serif Headline + Quiet Transport
                VStack(spacing: 0) {
                    Spacer(minLength: 12)

                    PhysicalVinylSleeveView(
                        artworkURL: coordinator.currentTrack?.artworkURL,
                        sleeveSize: sleeveSide,
                        isPlaying: coordinator.isPlaying,
                        palette: palette,
                        discPeekingRatio: 0.24,
                        showTangentialStylus: false,
                        allowDiscSpin: true
                    )
                    .id("lyric_plate_\(coordinator.currentTrack?.id ?? "")")
                    .onTapGesture {
                        KinoHaptics.shared.selection()
                        onDismiss()
                    }

                    VStack(spacing: 6) {
                        Text(coordinator.currentTrack?.title ?? "")
                            .font(.system(size: 24, weight: .bold, design: .serif))
                            .foregroundStyle(palette.textPrimary)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)

                        Text(artistAlbumLine)
                            .font(.system(size: 13.5, weight: .regular, design: .serif))
                            .foregroundStyle(palette.textSecondary)
                            .multilineTextAlignment(.center)
                            .lineLimit(1)
                    }
                    .padding(.top, 24)
                    .padding(.horizontal, 16)

                    BroadsheetDoubleRule(palette: palette, heavyFirst: false)
                        .padding(.horizontal, 20)
                        .padding(.top, 16)

                    VernierProgressBarView(
                        clock: clock,
                        palette: palette,
                        onSeek: { coordinator.seek(to: $0) }
                    )
                    .padding(.horizontal, 16)
                    .padding(.top, 14)

                    HStack(spacing: 24) {
                        Button {
                            coordinator.previousTrack()
                        } label: {
                            Image(systemName: "backward.end.fill")
                                .font(.system(size: 15))
                                .foregroundStyle(palette.textSecondary)
                                .frame(width: 40, height: 40)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)

                        BraunTactilePlayButton(
                            isPlaying: coordinator.isPlaying,
                            isBuffering: coordinator.isBuffering,
                            palette: palette,
                            size: 54
                        ) {
                            coordinator.togglePlayPause()
                        }

                        Button {
                            coordinator.nextTrack(userInitiated: true)
                        } label: {
                            Image(systemName: "forward.end.fill")
                                .font(.system(size: 15))
                                .foregroundStyle(palette.textSecondary)
                                .frame(width: 40, height: 40)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.top, 10)

                    Spacer(minLength: 12)
                }
                .frame(width: leftColWidth)

                // Classic Newspaper Vertical Column Rule
                Rectangle()
                    .fill(palette.hairline)
                    .frame(width: 0.75)
                    .padding(.vertical, 28)
                    .padding(.horizontal, 24)

                // Right Broadsheet Lyrics Column (Generously centered & balanced — NEVER stuck on far left!)
                lyricScrollColumn(
                    activeIdx: activeIdx,
                    horizontalPadding: 18,
                    fontSizeActive: 27,
                    fontSizeInactive: 20.5,
                    centeredAlignment: false
                )
                .frame(maxWidth: 560, maxHeight: .infinity)
                .frame(maxWidth: .infinity)
            }
            .frame(maxWidth: spreadWidth, maxHeight: .infinity)

            BroadsheetDoubleRule(palette: palette, heavyFirst: false)
                .frame(maxWidth: spreadWidth)
                .padding(.bottom, 14)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - iPhone & Portrait iPad Centered Broadsheet Lyrics

    private func compactBroadsheetLyrics(size: CGSize, activeIdx: Int?, maxColumnWidth: CGFloat?) -> some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                BroadsheetDoubleRule(palette: palette, heavyFirst: true)
                    .padding(.top, 12)

                HStack(spacing: 12) {
                    MusicArtworkImage(
                        urlString: coordinator.currentTrack?.artworkURL,
                        maxPixelSize: 160,
                        isDarkCanvas: palette.isDark
                    )
                    .frame(width: 42, height: 42)
                    .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .stroke(palette.hairline, lineWidth: 0.7)
                    )

                    VStack(alignment: .leading, spacing: 2.5) {
                        Text(coordinator.currentTrack?.title ?? "")
                            .font(.system(size: 16.5, weight: .bold, design: .serif))
                            .foregroundStyle(palette.textPrimary)
                            .lineLimit(1)
                        Text(artistAlbumLine)
                            .font(.system(size: 12.5, weight: .regular, design: .serif))
                            .foregroundStyle(palette.textSecondary)
                            .lineLimit(1)
                    }
                    Spacer()

                    Button {
                        KinoHaptics.shared.selection()
                        onDismiss()
                    } label: {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(palette.textSecondary)
                            .frame(width: 34, height: 34)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("返回唱片封面")
                }
                .padding(.vertical, 11)
                .contentShape(Rectangle())
                .onTapGesture { onDismiss() }

                BroadsheetDoubleRule(palette: palette, heavyFirst: false)
            }
            .padding(.horizontal, 24)
            .frame(maxWidth: maxColumnWidth ?? .infinity)

            lyricScrollColumn(
                activeIdx: activeIdx,
                horizontalPadding: 26,
                fontSizeActive: 25,
                fontSizeInactive: 19.5,
                centeredAlignment: maxColumnWidth != nil
            )
            .frame(maxWidth: maxColumnWidth ?? .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Core Broadsheet Scrolling Lyrics with Letterpress Ink-Press Animation

    @ViewBuilder
    private func lyricScrollColumn(
        activeIdx: Int?,
        horizontalPadding: CGFloat,
        fontSizeActive: CGFloat,
        fontSizeInactive: CGFloat,
        centeredAlignment: Bool
    ) -> some View {
        if coordinator.lyrics.lines.isEmpty {
            VStack(spacing: 12) {
                Spacer()
                Text("纯音乐或暂无歌词")
                    .font(.system(size: 19, weight: .semibold, design: .serif))
                    .foregroundStyle(palette.textSecondary)
                Text("右滑或轻点纸面返回唱片")
                    .font(.system(size: 13, design: .serif))
                    .foregroundStyle(palette.textTertiary)
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .onTapGesture { onDismiss() }
        } else {
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: centeredAlignment ? .center : .leading, spacing: 26) {
                        Color.clear.frame(height: 86)

                        ForEach(Array(coordinator.lyrics.lines.enumerated()), id: \.offset) { idx, line in
                            let isActive = idx == activeIdx
                            let distance = activeIdx.map { abs(idx - $0) } ?? 2
                            let lineProg = isActive ? coordinator.lyrics.lineProgress(at: idx, time: effectiveTime) : (idx < (activeIdx ?? -1) ? 1.0 : 0.0)

                            Button {
                                KinoHaptics.shared.selection()
                                isUserScrolling = false
                                resumeAutoScrollTask?.cancel()
                                coordinator.seek(to: max(0, line.startTime - coordinator.lyricTimeOffset))
                                withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) {
                                    proxy.scrollTo(idx, anchor: .center)
                                }
                            } label: {
                                broadsheetLyricRow(
                                    line: line,
                                    isActive: isActive,
                                    distance: distance,
                                    lineProgress: lineProg,
                                    fontSizeActive: fontSizeActive,
                                    fontSizeInactive: fontSizeInactive,
                                    centeredAlignment: centeredAlignment
                                )
                            }
                            .buttonStyle(.plain)
                            .id(idx)
                        }

                        Color.clear.frame(height: 220)
                    }
                    .padding(.horizontal, horizontalPadding)
                }
                .mask(
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0.0),
                            .init(color: .black, location: 0.10),
                            .init(color: .black, location: 0.86),
                            .init(color: .clear, location: 1.0)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .simultaneousGesture(
                    DragGesture(minimumDistance: 6)
                        .onChanged { val in
                            if abs(val.translation.height) > abs(val.translation.width) {
                                isUserScrolling = true
                                resumeAutoScrollTask?.cancel()
                            }
                        }
                        .onEnded { _ in
                            resumeAutoScrollTask?.cancel()
                            resumeAutoScrollTask = Task {
                                try? await Task.sleep(nanoseconds: 3_000_000_000)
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
                          let idx = coordinator.lyrics.activeLineIndex(at: effectiveTime),
                          coordinator.lyrics.lines.indices.contains(idx) else { return }
                    DispatchQueue.main.async {
                        withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) {
                            proxy.scrollTo(idx, anchor: .center)
                        }
                    }
                }
                .onChange(of: activeIdx) { newIdx in
                    guard !isUserScrolling,
                          let newIdx,
                          coordinator.lyrics.lines.indices.contains(newIdx) else { return }
                    withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) {
                        proxy.scrollTo(newIdx, anchor: .center)
                    }
                }
            }
        }
    }

    // MARK: - Vintage Newspaper Letterpress Lyric Row

    private func broadsheetLyricRow(
        line: MusicLyricLine,
        isActive: Bool,
        distance: Int,
        lineProgress: Double,
        fontSizeActive: CGFloat,
        fontSizeInactive: CGFloat,
        centeredAlignment: Bool
    ) -> some View {
        let inkOpacity: Double = {
            if isActive { return 1.0 }
            switch distance {
            case 1: return 0.50
            case 2: return 0.34
            default: return 0.22
            }
        }()

        return HStack(alignment: .top, spacing: centeredAlignment ? 0 : 12) {
            // Left archival vermilion marginalia ink bar (illuminates smoothly on active verse)
            if !centeredAlignment {
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(isActive ? palette.vermilion : Color.clear)
                    .frame(width: 2.5, height: isActive ? 26 : 6)
                    .padding(.top, 5)
                    .animation(.spring(response: 0.34, dampingFraction: 0.82), value: isActive)
            }

            VStack(alignment: centeredAlignment ? .center : .leading, spacing: 7) {
                lyricTextBody(
                    line: line,
                    isActive: isActive,
                    fontSizeActive: fontSizeActive,
                    fontSizeInactive: fontSizeInactive
                )
                .multilineTextAlignment(centeredAlignment ? .center : .leading)

                // Vintage newsprint letterpress ink-sweep underline gliding across active verse
                if isActive {
                    GeometryReader { lineGeo in
                        let w = max(24, lineGeo.size.width * 0.72)
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(palette.hairline)
                                .frame(width: w, height: 1.2)
                            Capsule()
                                .fill(
                                    LinearGradient(
                                        colors: [palette.vermilion.opacity(0.85), palette.inkStroke.opacity(0.65)],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                                .frame(width: max(6, w * CGFloat(lineProgress)), height: 1.8)
                        }
                        .frame(maxWidth: .infinity, alignment: centeredAlignment ? .center : .leading)
                    }
                    .frame(height: 3)
                    .transition(.opacity)
                }

                if showTranslation, let trans = line.translation, !trans.isEmpty {
                    Text(trans)
                        .font(.system(size: isActive ? 15.5 : 13.5, weight: .regular, design: .serif))
                        .foregroundStyle(isActive ? palette.textSecondary : palette.textTertiary)
                        .multilineTextAlignment(centeredAlignment ? .center : .leading)
                }
            }
            .frame(maxWidth: .infinity, alignment: centeredAlignment ? .center : .leading)
        }
        .opacity(inkOpacity)
        .scaleEffect(isActive ? 1.02 : 0.96, anchor: centeredAlignment ? .center : .leading)
        .offset(y: isActive ? -1.5 : 0)
        .animation(.spring(response: 0.34, dampingFraction: 0.82), value: isActive)
        .animation(.easeOut(duration: 0.24), value: distance)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private func lyricTextBody(
        line: MusicLyricLine,
        isActive: Bool,
        fontSizeActive: CGFloat,
        fontSizeInactive: CGFloat
    ) -> some View {
        if isActive && !line.words.isEmpty {
            // Smooth continuous word-by-word ink press illumination (no abrupt jump!)
            let composed = line.words.reduce(Text("")) { acc, word in
                let prog = word.progress(at: effectiveTime)
                let color: Color
                if prog >= 0.85 {
                    color = palette.textPrimary
                } else if prog > 0.05 {
                    color = palette.textPrimary.opacity(0.42 + prog * 0.58)
                } else {
                    color = palette.textTertiary
                }
                return acc + Text(word.text).foregroundColor(color)
            }
            composed
                .font(.system(size: fontSizeActive, weight: .bold, design: .serif))
                .lineSpacing(7)
        } else {
            Text(line.text)
                .font(.system(size: isActive ? fontSizeActive : fontSizeInactive, weight: isActive ? .bold : .regular, design: .serif))
                .foregroundStyle(isActive ? palette.textPrimary : palette.textSecondary)
                .lineSpacing(7)
        }
    }

    // MARK: - Discreet Editorial Tools (Translation + ±0.5s Lyric Sync Micro-Adjuster)

    private var floatingEditorialTools: some View {
        HStack(spacing: 8) {
            if !coordinator.lyrics.lines.isEmpty {
                HStack(spacing: 2) {
                    Button {
                        coordinator.adjustLyricOffset(by: -0.5)
                    } label: {
                        Text("−")
                            .font(.system(size: 13, weight: .semibold, design: .monospaced))
                            .foregroundStyle(palette.textSecondary)
                            .frame(width: 26, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Button {
                        coordinator.resetLyricOffset()
                    } label: {
                        Text(abs(coordinator.lyricTimeOffset) < 0.05
                             ? "同步"
                             : String(format: "%+.1fs", coordinator.lyricTimeOffset))
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundStyle(abs(coordinator.lyricTimeOffset) < 0.05 ? palette.textTertiary : palette.vermilion)
                            .padding(.horizontal, 4)
                    }
                    .buttonStyle(.plain)

                    Button {
                        coordinator.adjustLyricOffset(by: 0.5)
                    } label: {
                        Text("+")
                            .font(.system(size: 13, weight: .semibold, design: .monospaced))
                            .foregroundStyle(palette.textSecondary)
                            .frame(width: 26, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 6)
                .background(palette.surface.opacity(0.92), in: Capsule())
                .overlay(Capsule().stroke(palette.hairline, lineWidth: 0.7))
                .shadow(color: palette.warmShadow.opacity(0.4), radius: 6, x: 0, y: 3)
            }

            if coordinator.lyrics.hasTranslation {
                Button {
                    KinoHaptics.shared.selection()
                    showTranslation.toggle()
                } label: {
                    Text("译")
                        .font(.system(size: 13, weight: .semibold, design: .serif))
                        .foregroundStyle(showTranslation ? palette.vermilion : palette.textTertiary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(palette.surface.opacity(0.92), in: Capsule())
                        .overlay(Capsule().stroke(showTranslation ? palette.vermilion.opacity(0.42) : palette.hairline, lineWidth: 0.75))
                        .shadow(color: palette.warmShadow.opacity(0.4), radius: 6, x: 0, y: 3)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var artistAlbumLine: String {
        guard let track = coordinator.currentTrack else { return "" }
        if !track.album.isEmpty && track.album != track.title {
            return "\(track.artistDisplay) · \(track.album)"
        }
        return track.artistDisplay
    }
}
