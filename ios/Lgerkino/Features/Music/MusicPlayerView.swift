import SwiftUI

// MARK: - Vintage Broadsheet Paper Listening Room Player
// Pure gesture choreography: Swipe Down -> Tools · Swipe Up -> Playlists · Swipe Left -> Discover · Swipe Right -> Return

struct MusicPlayerView: View {
    @ObservedObject var coordinator: MusicPlayerCoordinator
    @ObservedObject private var store: MusicStore
    @ObservedObject private var typography = MusicTypographyRegistry.shared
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
            let isLandscape = geo.size.width > geo.size.height
            let isWideLandscape = isLandscape && geo.size.width >= 680
            let isCompactLandscape = isLandscape && !isWideLandscape
            let isPadPortrait = !isLandscape && geo.size.width >= 600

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
                    iPadLandscapeGalleryStage(size: geo.size)
                        .transition(.opacity)
                } else if isCompactLandscape {
                    compactLandscapeGalleryStage(size: geo.size)
                        .transition(.opacity)
                } else if isPadPortrait {
                    iPadPortraitGalleryStage(size: geo.size)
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
            .onAppear {
                typography.ensureSystemCJKFontsAvailable()
            }
        }
    }

    // MARK: - Silent Top Gesture Zone (Clean Uncluttered Canvas; Swipe Down -> Tools, Swipe Left -> Discover)

    private func broadsheetTopTrim(height: CGFloat = 16) -> some View {
        Color.clear
            .frame(height: height)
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

    // MARK: - iPhone Portrait Listening Room Stage

    private func iPhoneGalleryStage(size: CGSize) -> some View {
        // Square sleeve ~56%-58% of screen width, naturally shifted left by composite disc + curved tonearm width
        let sleeveSide = min(size.width * 0.57, size.height * 0.32, 248)
        let horizontalPad: CGFloat = 26
        let lyricStageHeight = min(146, max(116, size.height * 0.175))
        let titleText = coordinator.currentTrack?.title ?? "轻点播放开始听歌"
        let subtitleText = artistSubtitle

        return VStack(spacing: 0) {
            broadsheetTopTrim(height: 14)

            Spacer(minLength: 6)

            // Isolated 120Hz silky physical vinyl carousel (translucent smoky colored vinyl + curved tonearm)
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
            .frame(height: sleeveSide + 32)

            Spacer(minLength: 10)

            // Grounded Editorial Lower Control Console (warm rice-paper rhythm; Songti title/subtitle + Kaiti lyrics)
            VStack(spacing: 0) {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(titleText)
                            .font(typography.font(for: .songTitle, size: 24))
                            .tracking(MusicTypographyRegistry.tracking(for: .songTitle, size: 24, text: titleText))
                            .foregroundStyle(palette.titleInk)
                            .lineLimit(1)
                        Text(subtitleText)
                            .font(typography.font(for: .subtitle, size: 13))
                            .tracking(MusicTypographyRegistry.tracking(for: .subtitle, size: 13, text: subtitleText))
                            .foregroundStyle(palette.subtitleInk)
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

                // Expanded multi-line editorial Kaiti / Italic Serif lyrics stage (isolated clock observer)
                FloatingLyricWhisperView(
                    lyrics: coordinator.lyrics,
                    lyricOffset: coordinator.lyricTimeOffset,
                    clock: coordinator.clock,
                    palette: palette,
                    alignment: .leading,
                    maxLinesCount: 4,
                    stageHeight: lyricStageHeight,
                    activeFontSize: 15.0,
                    secondaryFontSize: 14.5
                ) {
                    KinoHaptics.shared.selection()
                    withAnimation(.easeInOut(duration: 0.24)) {
                        showingLyrics = true
                    }
                }
                .padding(.horizontal, horizontalPad)
                .padding(.top, 16)

                // Braun Vernier precision scrubber (thin line + vermilion #C0583A indicator)
                VernierProgressBarView(
                    clock: coordinator.clock,
                    palette: palette,
                    onSeek: { coordinator.seek(to: $0) }
                )
                .padding(.horizontal, horizontalPad)
                .padding(.top, 8)

                // Primary Mechanical Double-Ring Play/Pause Anchor
                BraunTactilePlayButton(
                    isPlaying: coordinator.isPlaying,
                    isBuffering: coordinator.isBuffering,
                    palette: palette,
                    size: 64
                ) {
                    coordinator.togglePlayPause()
                }
                .padding(.top, 12)

                // Quiet vintage paper crease at bottom edge (zero clutter; swipe up -> Playlist)
                Capsule()
                    .fill(palette.hairline.opacity(1.2))
                    .frame(width: 34, height: 2.5)
                    .padding(.top, 16)
                    .padding(.bottom, 10)
            }
            .contentShape(Rectangle())
            .gesture(playerAreaNavigationGesture)
        }
    }

    // MARK: - iPad Portrait Listening Room Stage (Balanced Archival Proportions)

    private func iPadPortraitGalleryStage(size: CGSize) -> some View {
        let sleeveSide = min(size.width * 0.42, size.height * 0.32, 320)
        let consoleWidth = min(size.width - 80, 520)
        let lyricStageHeight = min(192, max(136, size.height * 0.165))
        let customSpan = min(size.width * 0.64, sleeveSide * 1.68)
        let titleText = coordinator.currentTrack?.title ?? "轻点播放开始听歌"
        let subtitleText = artistSubtitle

        return VStack(spacing: 0) {
            broadsheetTopTrim(height: 18)

            Spacer(minLength: 14)

            VinylAlbumCarousel(
                prevTrack: coordinator.previousPreviewTrack,
                currentTrack: coordinator.currentTrack,
                nextTrack: coordinator.nextPreviewTrack,
                isPlaying: coordinator.isPlaying,
                sleeveSide: sleeveSide,
                containerWidth: size.width,
                palette: palette,
                isWideLandscape: false,
                customPageSpan: customSpan,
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
            .frame(height: sleeveSide + 40)

            Spacer(minLength: 20)

            VStack(spacing: 0) {
                HStack(alignment: .center, spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(titleText)
                            .font(typography.font(for: .songTitle, size: 26))
                            .tracking(MusicTypographyRegistry.tracking(for: .songTitle, size: 26, text: titleText))
                            .foregroundStyle(palette.titleInk)
                            .lineLimit(1)
                        Text(subtitleText)
                            .font(typography.font(for: .subtitle, size: 13.5))
                            .tracking(MusicTypographyRegistry.tracking(for: .subtitle, size: 13.5, text: subtitleText))
                            .foregroundStyle(palette.subtitleInk)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 12)
                    HandDrawnHeartButton(
                        isLiked: coordinator.currentTrack.map { store.isFavorite($0) } ?? false,
                        palette: palette
                    ) {
                        coordinator.toggleLikeCurrentTrack()
                    }
                }

                FloatingLyricWhisperView(
                    lyrics: coordinator.lyrics,
                    lyricOffset: coordinator.lyricTimeOffset,
                    clock: coordinator.clock,
                    palette: palette,
                    alignment: .leading,
                    maxLinesCount: 5,
                    stageHeight: lyricStageHeight,
                    activeFontSize: 16.0,
                    secondaryFontSize: 15.0
                ) {
                    KinoHaptics.shared.selection()
                    withAnimation(.easeInOut(duration: 0.24)) {
                        showingLyrics = true
                    }
                }
                .padding(.top, 18)

                VernierProgressBarView(
                    clock: coordinator.clock,
                    palette: palette,
                    onSeek: { coordinator.seek(to: $0) }
                )
                .padding(.top, 12)

                BraunTactilePlayButton(
                    isPlaying: coordinator.isPlaying,
                    isBuffering: coordinator.isBuffering,
                    palette: palette,
                    size: 66
                ) {
                    coordinator.togglePlayPause()
                }
                .padding(.top, 16)

                Capsule()
                    .fill(palette.hairline.opacity(1.2))
                    .frame(width: 38, height: 2.5)
                    .padding(.top, 20)
                    .padding(.bottom, 12)
            }
            .frame(maxWidth: consoleWidth)
            .contentShape(Rectangle())
            .gesture(playerAreaNavigationGesture)
        }
    }

    // MARK: - iPad Landscape Two-Column Concert Listening Room Stage

    private func iPadLandscapeGalleryStage(size: CGSize) -> some View {
        let spreadWidth = min(size.width - 56, 1140)
        let colGap: CGFloat = spreadWidth >= 900 ? 36 : 22
        let leftWidth = min(max(290, spreadWidth * 0.49), 560)
        let rightWidth = min(max(270, spreadWidth - leftWidth - colGap), 460)
        let sleeveSide = min(size.height * 0.46, leftWidth * 0.56, 320)
        let lyricStageHeight = min(220, max(136, size.height * 0.28))
        let titleText = coordinator.currentTrack?.title ?? "轻点播放开始听歌"
        let subtitleText = artistSubtitle

        return VStack(spacing: 0) {
            broadsheetTopTrim(height: 16)

            Spacer(minLength: 8)

            HStack(alignment: .center, spacing: colGap) {
                // Left Archival Vinyl Gallery (clipped with soft horizontal mist fade so adjacent sleeves never cross into right console)
                VinylAlbumCarousel(
                    prevTrack: coordinator.previousPreviewTrack,
                    currentTrack: coordinator.currentTrack,
                    nextTrack: coordinator.nextPreviewTrack,
                    isPlaying: coordinator.isPlaying,
                    sleeveSide: sleeveSide,
                    containerWidth: leftWidth,
                    palette: palette,
                    isWideLandscape: true,
                    customPageSpan: sleeveSide * 1.48,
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
                .frame(width: leftWidth, height: sleeveSide + 44)
                .clipped()
                .mask(
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0.0),
                            .init(color: .black, location: 0.08),
                            .init(color: .black, location: 0.92),
                            .init(color: .clear, location: 1.0)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )

                // Right Serene Editorial Console (Title + Expanded Multi-Line Lyrics + Scrubber + Play Anchor)
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .center, spacing: 14) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(titleText)
                                .font(typography.font(for: .songTitle, size: 26))
                                .tracking(MusicTypographyRegistry.tracking(for: .songTitle, size: 26, text: titleText))
                                .foregroundStyle(palette.titleInk)
                                .lineLimit(2)
                            Text(subtitleText)
                                .font(typography.font(for: .subtitle, size: 13.5))
                                .tracking(MusicTypographyRegistry.tracking(for: .subtitle, size: 13.5, text: subtitleText))
                                .foregroundStyle(palette.subtitleInk)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 10)
                        HandDrawnHeartButton(
                            isLiked: coordinator.currentTrack.map { store.isFavorite($0) } ?? false,
                            palette: palette
                        ) {
                            coordinator.toggleLikeCurrentTrack()
                        }
                    }

                    FloatingLyricWhisperView(
                        lyrics: coordinator.lyrics,
                        lyricOffset: coordinator.lyricTimeOffset,
                        clock: coordinator.clock,
                        palette: palette,
                        alignment: .leading,
                        maxLinesCount: 5,
                        stageHeight: lyricStageHeight,
                        activeFontSize: 16.0,
                        secondaryFontSize: 15.0
                    ) {
                        KinoHaptics.shared.selection()
                        withAnimation(.easeInOut(duration: 0.24)) {
                            showingLyrics = true
                        }
                    }
                    .padding(.top, 18)

                    VernierProgressBarView(
                        clock: coordinator.clock,
                        palette: palette,
                        onSeek: { coordinator.seek(to: $0) }
                    )
                    .padding(.top, 14)

                    HStack {
                        Spacer()
                        BraunTactilePlayButton(
                            isPlaying: coordinator.isPlaying,
                            isBuffering: coordinator.isBuffering,
                            palette: palette,
                            size: 62
                        ) {
                            coordinator.togglePlayPause()
                        }
                        Spacer()
                    }
                    .padding(.top, 14)
                }
                .frame(width: rightWidth)
                .contentShape(Rectangle())
                .gesture(playerAreaNavigationGesture)
            }
            .frame(maxWidth: spreadWidth)

            Spacer(minLength: 8)

            Capsule()
                .fill(palette.hairline.opacity(1.2))
                .frame(width: 38, height: 2.5)
                .padding(.bottom, 12)
                .contentShape(Rectangle())
                .gesture(playerAreaNavigationGesture)
        }
    }

    // MARK: - Compact Landscape Stage (iPhone Landscape / Narrow iPad Split View)

    private func compactLandscapeGalleryStage(size: CGSize) -> some View {
        let leftWidth = size.width * 0.44
        let sleeveSide = min(size.height * 0.54, leftWidth * 0.58, 192)
        let lyricStageHeight = min(104, max(72, size.height * 0.27))
        let titleText = coordinator.currentTrack?.title ?? "轻点播放开始听歌"
        let subtitleText = artistSubtitle

        return HStack(alignment: .center, spacing: 18) {
            VinylAlbumCarousel(
                prevTrack: coordinator.previousPreviewTrack,
                currentTrack: coordinator.currentTrack,
                nextTrack: coordinator.nextPreviewTrack,
                isPlaying: coordinator.isPlaying,
                sleeveSide: sleeveSide,
                containerWidth: leftWidth,
                palette: palette,
                isWideLandscape: true,
                customPageSpan: sleeveSide * 1.46,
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
                onNext: { coordinator.nextTrack(userInitiated: true) },
                onPrevious: { coordinator.previousTrack() },
                onSwipeUp: {
                    KinoHaptics.shared.selection()
                    onOpenPlaylist()
                },
                onSwipeDown: {
                    KinoHaptics.shared.selection()
                    onOpenDrawer()
                }
            )
            .frame(width: leftWidth, height: sleeveSide + 24)
            .clipped()

            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(titleText)
                            .font(typography.font(for: .songTitle, size: 20))
                            .tracking(MusicTypographyRegistry.tracking(for: .songTitle, size: 20, text: titleText))
                            .foregroundStyle(palette.titleInk)
                            .lineLimit(1)
                        Text(subtitleText)
                            .font(typography.font(for: .subtitle, size: 12.5))
                            .tracking(MusicTypographyRegistry.tracking(for: .subtitle, size: 12.5, text: subtitleText))
                            .foregroundStyle(palette.subtitleInk)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 6)
                    HandDrawnHeartButton(
                        isLiked: coordinator.currentTrack.map { store.isFavorite($0) } ?? false,
                        palette: palette
                    ) {
                        coordinator.toggleLikeCurrentTrack()
                    }
                }

                FloatingLyricWhisperView(
                    lyrics: coordinator.lyrics,
                    lyricOffset: coordinator.lyricTimeOffset,
                    clock: coordinator.clock,
                    palette: palette,
                    alignment: .leading,
                    maxLinesCount: 3,
                    stageHeight: lyricStageHeight,
                    activeFontSize: 14.5,
                    secondaryFontSize: 14.0
                ) {
                    KinoHaptics.shared.selection()
                    withAnimation(.easeInOut(duration: 0.24)) {
                        showingLyrics = true
                    }
                }
                .padding(.top, 10)

                VernierProgressBarView(
                    clock: coordinator.clock,
                    palette: palette,
                    onSeek: { coordinator.seek(to: $0) }
                )
                .padding(.top, 6)

                HStack {
                    Spacer()
                    BraunTactilePlayButton(
                        isPlaying: coordinator.isPlaying,
                        isBuffering: coordinator.isBuffering,
                        palette: palette,
                        size: 52
                    ) {
                        coordinator.togglePlayPause()
                    }
                    Spacer()
                }
                .padding(.top, 6)
            }
            .frame(maxWidth: .infinity)
            .padding(.trailing, 22)
            .contentShape(Rectangle())
            .gesture(playerAreaNavigationGesture)
        }
        .padding(.leading, 12)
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

// MARK: - Isolated 16Hz Multi-Line Editorial Lyric Stage (Kaiti / Italic Serif + Distance Ink Fade)

private struct FloatingLyricWhisperView: View {
    let lyrics: MusicLyricDocument
    let lyricOffset: TimeInterval
    @ObservedObject var clock: MusicPlaybackClock
    @ObservedObject private var typography = MusicTypographyRegistry.shared
    let palette: MusicCanvasPalette
    var alignment: HorizontalAlignment = .leading
    var maxLinesCount: Int = 4
    var stageHeight: CGFloat = 128
    var activeFontSize: CGFloat = 15.0
    var secondaryFontSize: CGFloat = 14.5
    let onTap: () -> Void

    private var activeIndex: Int? {
        let effectiveTime = max(0, clock.effectiveTime + lyricOffset)
        return lyrics.activeLineIndex(at: effectiveTime)
    }

    private var visibleIndices: [Int] {
        let total = lyrics.lines.count
        guard total > 0 else { return [] }
        let count = max(1, min(maxLinesCount, total))
        guard let active = activeIndex else {
            return Array(0..<count)
        }
        // Keep the active line leading cleanly at the top, followed by upcoming lines fading by distance
        let maxStart = max(0, total - count)
        let start = min(active, maxStart)
        let end = min(total, start + count)
        return Array(start..<end)
    }

    var body: some View {
        let indices = visibleIndices
        let currentActive = activeIndex
        let textAlignment: TextAlignment = (alignment == .center) ? .center : .leading
        let frameAlignment: Alignment = (alignment == .center) ? .center : .leading

        VStack(alignment: alignment, spacing: 10.5) {
            if indices.isEmpty {
                Color.clear
            } else {
                ForEach(indices, id: \.self) { lineIdx in
                    let line = lyrics.lines[lineIdx]
                    let isActive = (currentActive == lineIdx)
                    let fontSize = isActive ? activeFontSize : secondaryFontSize
                    let role: MusicTypographyRole = isActive ? .lyricActive : .lyricSecondary

                    VStack(alignment: alignment, spacing: 3) {
                        Text(line.text)
                            .font(typography.font(for: role, size: fontSize))
                            .tracking(MusicTypographyRegistry.tracking(for: role, size: fontSize, text: line.text))
                            .lineSpacing(fontSize * 0.65)
                            .foregroundStyle(rowColor(lineIdx: lineIdx, activeIdx: currentActive))
                            .multilineTextAlignment(textAlignment)
                            .lineLimit(isActive ? 2 : 1)
                            .fixedSize(horizontal: false, vertical: true)

                        if isActive, let trans = line.translation, !trans.isEmpty, maxLinesCount >= 4 {
                            let transSize = max(12.0, secondaryFontSize - 2.0)
                            Text(trans)
                                .font(typography.font(for: .lyricTranslation, size: transSize))
                                .tracking(MusicTypographyRegistry.tracking(for: .lyricTranslation, size: transSize, text: trans))
                                .foregroundStyle(palette.subtitleInk.opacity(0.76))
                                .multilineTextAlignment(textAlignment)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: frameAlignment)
                    .transition(.opacity.combined(with: .offset(y: 4)))
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: stageHeight, maxHeight: stageHeight, alignment: .top)
        .clipped()
        .mask(
            LinearGradient(
                stops: [
                    .init(color: .black, location: 0.0),
                    .init(color: .black, location: 0.88),
                    .init(color: .black.opacity(0.65), location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        )
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
        .animation(.easeInOut(duration: 0.28), value: currentActive)
    }

    private func rowColor(lineIdx: Int, activeIdx: Int?) -> Color {
        if let active = activeIdx {
            let distance = abs(lineIdx - active)
            switch distance {
            case 0: return palette.lyricActiveInk
            case 1: return palette.lyricFade1Ink
            case 2: return palette.lyricFade2Ink
            default: return palette.lyricFade3Ink
            }
        }
        switch lineIdx {
        case 0: return palette.lyricIntroInk
        case 1: return palette.lyricFade1Ink
        case 2: return palette.lyricFade2Ink
        default: return palette.lyricFade3Ink
        }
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
    var customPageSpan: CGFloat? = nil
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
        if let customPageSpan, customPageSpan > 0 {
            return customPageSpan
        }
        return isWideLandscape ? (sleeveSide * 1.48) : (containerWidth * 0.90)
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

            // Center hero physical vinyl sleeve + GPU-rotated translucent smoky LP platter + curved tonearm
            // Deliberately omits `.id(...)` so vinyl color smoothly interpolates across track switches without resetting spin.
            PhysicalVinylSleeveView(
                artworkURL: currentTrack?.artworkURL,
                sleeveSize: sleeveSide,
                isPlaying: isPlaying && !isCommitting,
                palette: palette,
                discPeekingRatio: 0.31,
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
    @ObservedObject private var typography = MusicTypographyRegistry.shared
    let palette: MusicCanvasPalette
    let onDismiss: () -> Void

    @State private var showTranslation: Bool = true
    @State private var isUserScrolling: Bool = false
    @State private var resumeAutoScrollTask: Task<Void, Never>?

    private var effectiveTime: TimeInterval {
        max(0, clock.effectiveTime + coordinator.lyricTimeOffset)
    }

    var body: some View {
        let activeIdx = coordinator.lyrics.activeLineIndex(at: effectiveTime)

        GeometryReader { geo in
            let isTwoColumnSpread = geo.size.width >= 880 || (geo.size.width >= 740 && geo.size.width > geo.size.height)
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
                        discPeekingRatio: 0.28,
                        showTangentialStylus: false,
                        allowDiscSpin: true
                    )
                    .onTapGesture {
                        KinoHaptics.shared.selection()
                        onDismiss()
                    }

                    VStack(spacing: 6) {
                        let titleText = coordinator.currentTrack?.title ?? ""
                        Text(titleText)
                            .font(typography.font(for: .songTitle, size: 24))
                            .tracking(MusicTypographyRegistry.tracking(for: .songTitle, size: 24, text: titleText))
                            .foregroundStyle(palette.titleInk)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)

                        Text(artistAlbumLine)
                            .font(typography.font(for: .subtitle, size: 13))
                            .tracking(MusicTypographyRegistry.tracking(for: .subtitle, size: 13, text: artistAlbumLine))
                            .foregroundStyle(palette.subtitleInk)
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
                        let titleText = coordinator.currentTrack?.title ?? ""
                        Text(titleText)
                            .font(typography.font(for: .songTitle, size: 16.5))
                            .tracking(MusicTypographyRegistry.tracking(for: .songTitle, size: 16.5, text: titleText))
                            .foregroundStyle(palette.titleInk)
                            .lineLimit(1)
                        Text(artistAlbumLine)
                            .font(typography.font(for: .subtitle, size: 12.5))
                            .tracking(MusicTypographyRegistry.tracking(for: .subtitle, size: 12.5, text: artistAlbumLine))
                            .foregroundStyle(palette.subtitleInk)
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
                .onChange(of: clock.seekRevision) { _ in
                    isUserScrolling = false
                    resumeAutoScrollTask?.cancel()
                    let targetIdx = coordinator.lyrics.activeLineIndex(at: effectiveTime)
                    if let targetIdx, coordinator.lyrics.lines.indices.contains(targetIdx) {
                        withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) {
                            proxy.scrollTo(targetIdx, anchor: .center)
                        }
                    } else if !coordinator.lyrics.lines.isEmpty {
                        withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) {
                            proxy.scrollTo(0, anchor: .top)
                        }
                    }
                }
                .onChange(of: activeIdx) { newIdx in
                    guard !isUserScrolling else { return }
                    if let newIdx, coordinator.lyrics.lines.indices.contains(newIdx) {
                        withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) {
                            proxy.scrollTo(newIdx, anchor: .center)
                        }
                    } else if newIdx == nil, !coordinator.lyrics.lines.isEmpty {
                        withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) {
                            proxy.scrollTo(0, anchor: .top)
                        }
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
        let rowInkColor: Color = {
            if isActive { return palette.lyricActiveInk }
            switch distance {
            case 1: return palette.lyricFade1Ink
            case 2: return palette.lyricFade2Ink
            default: return palette.lyricFade3Ink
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
                    inkColor: rowInkColor,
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
                    let transSize: CGFloat = isActive ? 15.0 : 13.5
                    Text(trans)
                        .font(typography.font(for: .lyricTranslation, size: transSize))
                        .tracking(MusicTypographyRegistry.tracking(for: .lyricTranslation, size: transSize, text: trans))
                        .foregroundStyle(isActive ? palette.subtitleInk : rowInkColor)
                        .multilineTextAlignment(centeredAlignment ? .center : .leading)
                }
            }
            .frame(maxWidth: .infinity, alignment: centeredAlignment ? .center : .leading)
        }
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
        inkColor: Color,
        fontSizeActive: CGFloat,
        fontSizeInactive: CGFloat
    ) -> some View {
        let size = isActive ? fontSizeActive : fontSizeInactive
        let role: MusicTypographyRole = isActive ? .lyricActive : .lyricSecondary
        let track = MusicTypographyRegistry.tracking(for: role, size: size, text: line.text)

        if isActive && !line.words.isEmpty {
            // Smooth continuous word-by-word ink press illumination (no abrupt jump!)
            let composed = line.words.reduce(Text("")) { acc, word in
                let prog = word.progress(at: effectiveTime)
                let color: Color
                if prog >= 0.85 {
                    color = palette.lyricActiveInk
                } else if prog > 0.05 {
                    color = palette.lyricActiveInk.opacity(0.42 + prog * 0.58)
                } else {
                    color = palette.lyricFade1Ink
                }
                return acc + Text(word.text).foregroundColor(color)
            }
            composed
                .font(typography.font(for: role, size: fontSizeActive))
                .tracking(track)
                .lineSpacing(fontSizeActive * 0.45)
        } else {
            Text(line.text)
                .font(typography.font(for: role, size: size))
                .tracking(track)
                .foregroundStyle(inkColor)
                .lineSpacing(size * 0.45)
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
