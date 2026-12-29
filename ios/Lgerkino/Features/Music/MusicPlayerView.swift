import AVFoundation
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Paper & Obsidian Listening Room Player
// Pure gesture choreography: Swipe Down -> Tools · Swipe Up -> Playlists · Swipe Left -> Discover · Swipe Right -> Return

struct MusicPlayerView: View {
    @ObservedObject var coordinator: MusicPlayerCoordinator
    @ObservedObject private var store: MusicStore
    @ObservedObject private var typography = MusicTypographyRegistry.shared
    let palette: MusicCanvasPalette
    var bottomDockClearance: CGFloat = 0
    let onOpenDrawer: () -> Void
    let onOpenPlaylist: () -> Void
    let onPlaylistDrag: (CGFloat, CGFloat?) -> Void
    @GestureState private var trackingCover = false
    @State private var beganUpward = false
    @State private var coverAxis: MusicPanelGesture.Axis?
    let onOpenDiscover: () -> Void

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(MusicDynamicMotionIntensity.storageKey) private var dynamicMotionIntensityRaw: String = MusicDynamicMotionIntensity.standard.rawValue
    @State private var showingLyrics: Bool = false
    @State private var ambientWashTint: MusicAmbientWashTint = .warmParchmentFallback
    @State private var fluidMeshColors: FluidMeshColorQuad = .obsidianCinemaFallback
    @Environment(\.kinoArtworkCapability) private var artworkCapability
    @Environment(\.kinoArtworkMotion) private var artworkMotion
    // Only the two drawing surfaces subscribe to device motion.
    @State private var gyroObserver = FluidCoverGyroObserver()
    private var motionActive: Bool {
        isFullScreenDynamicMode && artworkMotion && !showingLyrics && (coordinator.isPlaying || coordinator.isBuffering)
    }
    @GestureState(resetTransaction: Transaction(animation: KinoTheme.Motion.glide)) private var dynamicSwipeOffset: CGFloat = 0
    #if canImport(UIKit)
    @State private var dynamicArtworkImage: UIImage?
    @State private var dynamicArtworkURL: String = ""
    #endif

    private var dynamicMotionIntensity: MusicDynamicMotionIntensity {
        MusicDynamicMotionIntensity(rawValue: dynamicMotionIntensityRaw) ?? .standard
    }

    init(
        coordinator: MusicPlayerCoordinator,
        palette: MusicCanvasPalette,
        bottomDockClearance: CGFloat = 0,
        onOpenDrawer: @escaping () -> Void,
        onOpenPlaylist: @escaping () -> Void,
        onPlaylistDrag: @escaping (CGFloat, CGFloat?) -> Void,
        onOpenDiscover: @escaping () -> Void
    ) {
        self.coordinator = coordinator
        self._store = ObservedObject(wrappedValue: coordinator.store)
        self.palette = palette
        self.bottomDockClearance = bottomDockClearance
        self.onOpenDrawer = onOpenDrawer
        self.onOpenPlaylist = onOpenPlaylist
        self.onPlaylistDrag = onPlaylistDrag
        self.onOpenDiscover = onOpenDiscover
    }

    private var coverTint: Color {
        let rgb = fluidMeshColors.c1
        return Color(red: rgb.r, green: rgb.g, blue: rgb.b)
    }

    private func artworkActions(_ ink: MusicCanvasPalette) -> some View {
        HStack(spacing: 0) {
            Button {
                KinoHaptics.shared.selection()
                store.toggleFullScreenDynamicCover()
            } label: {
                Image(systemName: isFullScreenDynamicMode ? "record.circle" : "sparkles.rectangle.stack")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(ink.iconPrimary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isFullScreenDynamicMode ? "切换到唱片封面" : "开启动态封面")
            HandDrawnHeartButton(
                isLiked: coordinator.currentTrack.map { store.isFavorite($0) } ?? false, palette: ink
            ) { coordinator.toggleLikeCurrentTrack() }
            .frame(width: 44, height: 44)
        }
        .kinoLiquidGlass(interactive: true, in: Capsule())
        // A rotated hosting controller can still supply the parent sheet's light scheme.
        // Match the material to its foreground in the same transaction as the transport.
        .environment(\.colorScheme, ink.isDark ? .dark : .light)
    }

    private var ambientWashColor: Color {
        ambientWashTint.ambientWashColor(isDark: palette.isDark)
    }

    private var normalizedCurrentArtworkURL: String {
        guard let track = coordinator.currentTrack else { return "" }
        if let url = MusicArtworkURLNormalizer.upgradeToHD(track.artworkURL), !url.isEmpty { return url }
        return "embedded:\(track.id)"
    }

    private var isFullScreenDynamicMode: Bool {
        store.config.isFullScreenDynamicCoverEnabled
    }

    var body: some View {
        GeometryReader { geo in
            let isLandscape = geo.size.width > geo.size.height
            let isWideLandscape = isLandscape && geo.size.width >= 680
            let isCompactLandscape = isLandscape && !isWideLandscape
            let isPadPortrait = !isLandscape && geo.size.width >= 600

            ZStack {
                if isFullScreenDynamicMode {
                    MusicFluidMeshBackdropView(
                        colors: fluidMeshColors,
                        motionEnabled: artworkCapability,
                        isPlaying: motionActive,
                        isSceneActive: scenePhase == .active && artworkMotion && !showingLyrics,
                        gyro: gyroObserver
                    )
                    .transition(.opacity)
                } else {
                    ZStack {
                        PaperListeningCanvasBackground(palette: palette, ambientColor: ambientWashColor)
                        musicAtmosphereImmersionLayer(size: geo.size)
                    }
                    .transition(.opacity)
                }

                Group {
                    if isFullScreenDynamicMode {
                        fullScreenDynamicStage(
                            size: geo.size,
                            isPadPortrait: isPadPortrait
                        )
                        .transition(.opacity)
                    } else if isWideLandscape {
                        iPadLandscapeGalleryStage(size: geo.size)
                    } else if isCompactLandscape {
                        compactLandscapeGalleryStage(size: geo.size)
                    } else if isPadPortrait {
                        iPadPortraitGalleryStage(size: geo.size)
                    } else {
                        iPhoneGalleryStage(size: geo.size)
                    }
                }
                .padding(.bottom, bottomDockClearance)

                // Restrained transient editorial status pill
                if let banner = coordinator.statusBanner {
                    let bannerPalette = isFullScreenDynamicMode ? MusicCanvasPalette(isDark: true) : palette
                    VStack {
                        Text(banner)
                            .font(.system(size: 12.5, weight: .medium, design: .serif))
                            .foregroundStyle(bannerPalette.textPrimary)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 7)
                            .kinoLiquidGlass(in: Capsule())
                            .padding(.top, 52)
                        Spacer()
                    }
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: -8)))
                    .allowsHitTesting(false)
                }
            }
            .animation(.easeInOut(duration: 0.28), value: isFullScreenDynamicMode)
            .animation(.easeInOut(duration: 0.20), value: coordinator.statusBanner)
            .onAppear {
                typography.ensureSystemCJKFontsAvailable()
                syncCachedAmbientWash()
                coordinator.syncLockScreenTheme(isDark: isFullScreenDynamicMode || palette.isDark)
                syncGyroLifecycle()
            }
            .onDisappear {
                gyroObserver.stop()
            }
            .onChange(of: motionActive) { _ in
                syncGyroLifecycle()
            }
            .onChange(of: isFullScreenDynamicMode) { enabled in
                coordinator.syncLockScreenTheme(isDark: enabled || palette.isDark)
                if !enabled {
                    dynamicArtworkImage = nil
                    dynamicArtworkURL = ""
                }
            }
            .onChange(of: normalizedCurrentArtworkURL) { _ in
                syncCachedAmbientWash()
            }
            .onChange(of: palette.isDark) { _ in
                coordinator.syncLockScreenTheme(isDark: isFullScreenDynamicMode || palette.isDark)
            }
            .fullScreenCover(isPresented: $showingLyrics) {
                let activePalette = isFullScreenDynamicMode ? MusicCanvasPalette(isDark: true) : palette
                MusicLyricView(
                    coordinator: coordinator,
                    clock: coordinator.clock,
                    palette: activePalette,
                    ambientColor: ambientWashColor,
                    onDismiss: { showingLyrics = false }
                )
            }
        }
    }

    private func syncGyroLifecycle() {
        if motionActive {
            gyroObserver.start()
        } else {
            gyroObserver.stop()
        }
    }

    private func syncCachedAmbientWash() {
        let key = normalizedCurrentArtworkURL
        guard !key.isEmpty else {
            if isFullScreenDynamicMode && dynamicArtworkImage != nil { return }
            withAnimation(.easeInOut(duration: 0.55)) {
                ambientWashTint = .warmParchmentFallback
                fluidMeshColors = .obsidianCinemaFallback
            }
            return
        }
        if let cached = MusicVinylTintExtractor.shared.cachedPalette(for: key) {
            withAnimation(.easeInOut(duration: 0.55)) {
                ambientWashTint = cached.ambientWash
                fluidMeshColors = cached.fluidMesh
            }
        }
    }

    private func handleExtractedPalette(_ extracted: MusicExtractedPalette) {
        if extracted.ambientWash != ambientWashTint || extracted.fluidMesh != fluidMeshColors {
            withAnimation(.easeInOut(duration: 0.55)) {
                ambientWashTint = extracted.ambientWash
                fluidMeshColors = extracted.fluidMesh
            }
        }
    }

    // MARK: - Silent Top Gesture Zone

    private func broadsheetTopTrim(height: CGFloat = 14) -> some View {
        Color.clear
            .frame(height: height)
            .contentShape(Rectangle())
            .gesture(playerAreaNavigationGesture)
    }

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

    // MARK: - Rich Cover-Tinted Atmosphere Immersion Layer

    private func musicAtmosphereImmersionLayer(size: CGSize) -> some View {
        let primaryPigment = Color(
            red: fluidMeshColors.c0.r,
            green: fluidMeshColors.c0.g,
            blue: fluidMeshColors.c0.b
        )
        let secondaryPigment = Color(
            red: fluidMeshColors.c1.r,
            green: fluidMeshColors.c1.g,
            blue: fluidMeshColors.c1.b
        )
        let radius = max(size.width, size.height) * 0.72

        return ZStack {
            RadialGradient(
                stops: [
                    .init(color: primaryPigment.opacity(palette.isDark ? 0.34 : 0.24), location: 0.0),
                    .init(color: ambientWashColor.opacity(palette.isDark ? 0.18 : 0.14), location: 0.48),
                    .init(color: Color.clear, location: 1.0)
                ],
                center: UnitPoint(x: 0.5, y: 0.26),
                startRadius: 20,
                endRadius: radius
            )

            RadialGradient(
                stops: [
                    .init(color: secondaryPigment.opacity(palette.isDark ? 0.22 : 0.15), location: 0.0),
                    .init(color: Color.clear, location: 1.0)
                ],
                center: UnitPoint(x: 0.82, y: 0.44),
                startRadius: 10,
                endRadius: radius * 0.68
            )

            LinearGradient(
                stops: [
                    .init(color: Color.clear, location: 0.0),
                    .init(color: Color.clear, location: 0.52),
                    .init(color: palette.canvas.opacity(palette.isDark ? 0.72 : 0.64), location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .animation(.easeInOut(duration: 0.65), value: fluidMeshColors)
        .animation(.easeInOut(duration: 0.65), value: ambientWashTint)
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    // MARK: - iPhone Portrait Listening Room Stage

    private func iPhoneGalleryStage(size: CGSize) -> some View {
        let usableHeight = max(0, size.height - bottomDockClearance)
        let compact = usableHeight < 620
        let sleeveSide = max(0, min(size.width - 56, usableHeight - (compact ? 332 : 372), 326))
        let horizontalPad: CGFloat = size.width < 360 ? 16 : 26
        let lyricStageHeight = compact ? 56 : min(92, max(70, usableHeight * 0.115))
        let titleText = coordinator.currentTrack?.title ?? "轻点播放开始听歌"
        let subtitleText = artistSubtitle

        return VStack(spacing: 0) {
            broadsheetTopTrim(height: 10)

            Spacer(minLength: 8)

            VinylAlbumCarousel(
                prevTrack: coordinator.previousPreviewTrack,
                currentTrack: coordinator.currentTrack,
                nextTrack: coordinator.nextPreviewTrack,
                sleeveSide: sleeveSide,
                containerWidth: size.width,
                palette: palette,
                isWideLandscape: false,
                onTintExtracted: handleExtractedPalette,
                onTapCover: {
                    KinoHaptics.shared.selection()
                    showingLyrics = true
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
            .frame(height: sleeveSide + 24)

            Spacer(minLength: 14)

            VStack(spacing: 0) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 5) {
                        KinoMarqueeText(
                            text: titleText,
                            font: typography.font(for: .songTitle, size: compact ? 21 : 23.5),
                            color: palette.titleInk
                        )
                        Text(subtitleText)
                            .font(typography.font(for: .subtitle, size: 13))
                            .tracking(MusicTypographyRegistry.tracking(for: .subtitle, size: 13, text: subtitleText))
                            .foregroundStyle(palette.subtitleInk)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    artworkActions(palette)
                }
                .padding(.horizontal, horizontalPad)

                FloatingLyricWhisperView(
                    lyrics: coordinator.lyrics,
                    lyricOffset: coordinator.lyricTimeOffset,
                    clock: coordinator.clock,
                    palette: palette,
                    alignment: .leading,
                    maxLinesCount: 3,
                    stageHeight: lyricStageHeight,
                    activeFontSize: 15.0,
                    secondaryFontSize: 14.0
                ) {
                    KinoHaptics.shared.selection()
                    showingLyrics = true
                }
                .padding(.horizontal, horizontalPad)
                .padding(.top, 12)

                VernierProgressBarView(
                    clock: coordinator.clock,
                    palette: palette,
                    waveformSeed: coordinator.currentTrack?.id ?? "",
                    onSeek: { coordinator.seek(to: $0) }
                )
                .padding(.horizontal, horizontalPad)
                .padding(.top, 10)

                MusicGlassTransport(
                    playbackMode: coordinator.playbackMode,
                    isPlaying: coordinator.isPlaying,
                    isBuffering: coordinator.isBuffering,
                    palette: palette,
                    playSize: compact ? 54 : 62,
                    onCycleMode: { coordinator.cyclePlaybackMode() },
                    onPrevious: { coordinator.previousTrack() },
                    onTogglePlayPause: { coordinator.togglePlayPause() },
                    onNext: { coordinator.nextTrack(userInitiated: true) },
                    onQueue: onOpenPlaylist
                )
                .padding(.horizontal, horizontalPad - 4)
                .padding(.top, 10)

                Capsule()
                    .fill(palette.hairline.opacity(1.2))
                    .frame(width: 34, height: 2.5)
                    .padding(.top, 12)
                    .padding(.bottom, 8)
            }
            .contentShape(Rectangle())
            .gesture(playerAreaNavigationGesture)
        }
    }

    // MARK: - iPad Portrait Listening Room Stage

    private func iPadPortraitGalleryStage(size: CGSize) -> some View {
        let usableHeight = max(600, size.height - bottomDockClearance)
        let sleeveSide = min(size.width * 0.48, usableHeight * 0.37, 360)
        let consoleWidth = min(size.width - 80, 520)
        let lyricStageHeight = min(118, max(88, usableHeight * 0.12))
        let customSpan = min(size.width * 0.66, sleeveSide * 1.46)
        let titleText = coordinator.currentTrack?.title ?? "轻点播放开始听歌"
        let subtitleText = artistSubtitle

        return VStack(spacing: 0) {
            broadsheetTopTrim(height: 14)

            Spacer(minLength: 14)

            VinylAlbumCarousel(
                prevTrack: coordinator.previousPreviewTrack,
                currentTrack: coordinator.currentTrack,
                nextTrack: coordinator.nextPreviewTrack,
                sleeveSide: sleeveSide,
                containerWidth: size.width,
                palette: palette,
                isWideLandscape: false,
                customPageSpan: customSpan,
                onTintExtracted: handleExtractedPalette,
                onTapCover: {
                    KinoHaptics.shared.selection()
                    showingLyrics = true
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
            .frame(height: sleeveSide + 34)

            Spacer(minLength: 20)

            VStack(spacing: 0) {
                HStack(alignment: .top, spacing: 14) {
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
                    artworkActions(palette)
                }

                FloatingLyricWhisperView(
                    lyrics: coordinator.lyrics,
                    lyricOffset: coordinator.lyricTimeOffset,
                    clock: coordinator.clock,
                    palette: palette,
                    alignment: .leading,
                    maxLinesCount: 4,
                    stageHeight: lyricStageHeight,
                    activeFontSize: 16.0,
                    secondaryFontSize: 15.0
                ) {
                    KinoHaptics.shared.selection()
                    showingLyrics = true
                }
                .padding(.top, 14)

                VernierProgressBarView(
                    clock: coordinator.clock,
                    palette: palette,
                    waveformSeed: coordinator.currentTrack?.id ?? "",
                    onSeek: { coordinator.seek(to: $0) }
                )
                .padding(.top, 12)

                MusicGlassTransport(
                    playbackMode: coordinator.playbackMode,
                    isPlaying: coordinator.isPlaying,
                    isBuffering: coordinator.isBuffering,
                    palette: palette,
                    playSize: 66,
                    onCycleMode: { coordinator.cyclePlaybackMode() },
                    onPrevious: { coordinator.previousTrack() },
                    onTogglePlayPause: { coordinator.togglePlayPause() },
                    onNext: { coordinator.nextTrack(userInitiated: true) },
                    onQueue: onOpenPlaylist
                )
                .padding(.top, 14)

                Capsule()
                    .fill(palette.hairline.opacity(1.2))
                    .frame(width: 38, height: 2.5)
                    .padding(.top, 18)
                    .padding(.bottom, 10)
            }
            .frame(maxWidth: consoleWidth)
            .contentShape(Rectangle())
            .gesture(playerAreaNavigationGesture)
        }
    }

    // MARK: - iPad Landscape Two-Column Concert Listening Room Stage

    private func iPadLandscapeGalleryStage(size: CGSize) -> some View {
        let spreadWidth = min(size.width - 56, 1140)
        let colGap: CGFloat = spreadWidth >= 900 ? 40 : 24
        let leftWidth = min(max(300, spreadWidth * 0.49), 560)
        let rightWidth = min(max(280, spreadWidth - leftWidth - colGap), 460)
        let sleeveSide = min(size.height * 0.52, leftWidth * 0.74, 360)
        let lyricStageHeight = min(188, max(116, size.height * 0.23))
        let titleText = coordinator.currentTrack?.title ?? "轻点播放开始听歌"
        let subtitleText = artistSubtitle

        return VStack(spacing: 0) {
            broadsheetTopTrim(height: 16)

            Spacer(minLength: 8)

            HStack(alignment: .center, spacing: colGap) {
                VinylAlbumCarousel(
                    prevTrack: coordinator.previousPreviewTrack,
                    currentTrack: coordinator.currentTrack,
                    nextTrack: coordinator.nextPreviewTrack,
                    sleeveSide: sleeveSide,
                    containerWidth: leftWidth,
                    palette: palette,
                    isWideLandscape: true,
                    customPageSpan: sleeveSide * 1.24,
                    onTintExtracted: handleExtractedPalette,
                    onTapCover: {
                        KinoHaptics.shared.selection()
                        showingLyrics = true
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

                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .top, spacing: 14) {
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
                        artworkActions(palette)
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
                        showingLyrics = true
                    }
                    .padding(.top, 16)

                    VernierProgressBarView(
                        clock: coordinator.clock,
                        palette: palette,
                        waveformSeed: coordinator.currentTrack?.id ?? "",
                        onSeek: { coordinator.seek(to: $0) }
                    )
                    .padding(.top, 12)

                    MusicGlassTransport(
                        playbackMode: coordinator.playbackMode,
                        isPlaying: coordinator.isPlaying,
                        isBuffering: coordinator.isBuffering,
                        palette: palette,
                        playSize: 62,
                        onCycleMode: { coordinator.cyclePlaybackMode() },
                        onPrevious: { coordinator.previousTrack() },
                        onTogglePlayPause: { coordinator.togglePlayPause() },
                        onNext: { coordinator.nextTrack(userInitiated: true) },
                        onQueue: onOpenPlaylist
                    )
                    .padding(.top, 12)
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
                .padding(.bottom, 10)
                .contentShape(Rectangle())
                .gesture(playerAreaNavigationGesture)
        }
    }

    // MARK: - Compact Landscape Stage

    private func compactLandscapeGalleryStage(size: CGSize) -> some View {
        let leftWidth = size.width * 0.44
        let sleeveSide = min(size.height * 0.62, leftWidth * 0.76, 210)
        let lyricStageHeight = min(74, max(52, size.height * 0.20))
        let titleText = coordinator.currentTrack?.title ?? "轻点播放开始听歌"
        let subtitleText = artistSubtitle

        return HStack(alignment: .center, spacing: 18) {
            VinylAlbumCarousel(
                prevTrack: coordinator.previousPreviewTrack,
                currentTrack: coordinator.currentTrack,
                nextTrack: coordinator.nextPreviewTrack,
                sleeveSide: sleeveSide,
                containerWidth: leftWidth,
                palette: palette,
                isWideLandscape: true,
                customPageSpan: sleeveSide * 1.24,
                onTintExtracted: handleExtractedPalette,
                onTapCover: {
                    KinoHaptics.shared.selection()
                    showingLyrics = true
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
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(titleText)
                            .font(typography.font(for: .songTitle, size: 19.5))
                            .tracking(MusicTypographyRegistry.tracking(for: .songTitle, size: 19.5, text: titleText))
                            .foregroundStyle(palette.titleInk)
                            .lineLimit(1)
                        Text(subtitleText)
                            .font(typography.font(for: .subtitle, size: 12))
                            .tracking(MusicTypographyRegistry.tracking(for: .subtitle, size: 12, text: subtitleText))
                            .foregroundStyle(palette.subtitleInk)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 6)
                    artworkActions(palette)
                }

                FloatingLyricWhisperView(
                    lyrics: coordinator.lyrics,
                    lyricOffset: coordinator.lyricTimeOffset,
                    clock: coordinator.clock,
                    palette: palette,
                    alignment: .leading,
                    maxLinesCount: 2,
                    stageHeight: lyricStageHeight,
                    activeFontSize: 14.5,
                    secondaryFontSize: 13.5
                ) {
                    KinoHaptics.shared.selection()
                    showingLyrics = true
                }
                .padding(.top, 8)

                VernierProgressBarView(
                    clock: coordinator.clock,
                    palette: palette,
                    waveformSeed: coordinator.currentTrack?.id ?? "",
                    onSeek: { coordinator.seek(to: $0) }
                )
                .padding(.top, 6)

                MusicGlassTransport(
                    playbackMode: coordinator.playbackMode,
                    isPlaying: coordinator.isPlaying,
                    isBuffering: coordinator.isBuffering,
                    palette: palette,
                    playSize: 50,
                    onCycleMode: { coordinator.cyclePlaybackMode() },
                    onPrevious: { coordinator.previousTrack() },
                    onTogglePlayPause: { coordinator.togglePlayPause() },
                    onNext: { coordinator.nextTrack(userInitiated: true) },
                    onQueue: onOpenPlaylist
                )
                .padding(.top, 6)
            }
            .frame(maxWidth: .infinity)
            .padding(.trailing, 22)
            .contentShape(Rectangle())
            .gesture(playerAreaNavigationGesture)
        }
        .padding(.leading, 12)
    }

    // MARK: - Fluid Mesh Cinema · Dark Luminous Dynamic Cover Stage (iPhone & iPad)

    private func fullScreenDynamicStage(
        size: CGSize,
        isPadPortrait: Bool
    ) -> some View {
        let luminousPalette = MusicCanvasPalette(isDark: true)
        let layout = MusicCoverLayout(size: size)
        let landscape = layout.landscape
        let spacious = landscape && size.height >= 550
        let short = size.height < 480
        let compact = size.height < 650 && !landscape
        let titleText = coordinator.currentTrack?.title ?? "轻点播放开始听歌"
        let subtitleText = artistSubtitle
        let titleSize: CGFloat = spacious ? 30 : (isPadPortrait ? 27 : (short || compact ? 21 : 24))
        let subtitleSize: CGFloat = spacious ? 16 : (short ? 12 : 14)
        let lyricLines = short || compact ? 2 : (spacious ? 5 : (isPadPortrait ? 4 : 3))
        let lyricHeight: CGFloat = short || compact ? 54 : (spacious ? 184 : (isPadPortrait ? 144 : 102))
        let playSize: CGFloat = short || compact ? 52 : (isPadPortrait ? 66 : 62)
        let gap: CGFloat = short ? 5 : (compact ? 8 : 14)
        let key = normalizedCurrentArtworkURL
        // Keep the displayed image, its aspect ratio and its blur cache key together.
        // A new request alone must never recreate the visible cover.
        // A cold presentation can draw before SwiftUI starts the artwork task.
        // Use the resident cover on that first frame without hitting disk or the network.
        let image = dynamicArtworkImage ?? residentArtwork(key)
        let displayKey = dynamicArtworkImage == nil ? key : dynamicArtworkURL
        let fullBleed = layout.fullBleed(for: image?.size)
        let cover = ZStack {
            FluidCinemaCoverStageView(
                artworkImage: image, artworkURL: displayKey, fluidColors: fluidMeshColors,
                isPlaying: motionActive, gyro: gyroObserver, fullBleed: fullBleed,
                dragOffsetX: dynamicSwipeOffset, motionIntensity: dynamicMotionIntensity
            )
            .id(displayKey)
            .transition(.opacity)
        }
        .accessibilityHidden(true)

        // Follow one bounded drag. The gesture resets even if the system cancels it.
        let coverSwipeGesture = DragGesture(minimumDistance: 14)
            .updating($trackingCover) { _, active, _ in active = true }
            .onChanged { value in
                let delta = value.translation
                if coverAxis == nil {
                    coverAxis = MusicPanelGesture.axis(delta.width, delta.height)
                    beganUpward = delta.height < 0
                }
                if coverAxis == .vertical && beganUpward {
                    onPlaylistDrag(max(0, -delta.height), nil)
                }
            }
            .updating($dynamicSwipeOffset) { value, offset, _ in
                let dx = value.translation.width
                guard !reduceMotion, coverAxis == .horizontal else { return }
                let limit = max(1, size.width * 0.35)
                offset = dx / (1 + abs(dx) / limit)
            }
            .onEnded { value in
                let dx = value.translation.width
                let dy = value.translation.height
                let predictedX = value.predictedEndTranslation.width
                defer { coverAxis = nil }
                if coverAxis == .horizontal {
                    guard abs(dx) > abs(dy), abs(dx) > 54 || (dx * predictedX > 0 && abs(predictedX) > 150) else { return }
                    if dx < 0 { coordinator.nextTrack(userInitiated: true) }
                    else { coordinator.previousTrack() }
                } else if coverAxis == .vertical {
                    if beganUpward {
                        onPlaylistDrag(-dy, -value.predictedEndTranslation.height)
                    } else if dy > 42 {
                        onOpenDrawer()
                    }
                }
            }

        let coverInteractiveStage = ZStack {
            Color.clear
            if !fullBleed { cover }
        }
        .overlay(alignment: .bottom) {
            if abs(dynamicSwipeOffset) > 16,
               let target = dynamicSwipeOffset < 0 ? coordinator.nextPreviewTrack : coordinator.previousPreviewTrack {
                Label(target.title, systemImage: dynamicSwipeOffset < 0 ? "forward.fill" : "backward.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .kinoLiquidGlass(tint: coverTint.opacity(0.3), in: Capsule())
                    .padding(.horizontal, 24)
                    .padding(.bottom, 12)
                    .allowsHitTesting(false)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            KinoHaptics.shared.selection()
            showingLyrics = true
        }
        .onLongPressGesture(minimumDuration: 0.42) {
            KinoHaptics.shared.tap()
            onOpenDrawer()
        }
        .gesture(coverSwipeGesture)
        .onChange(of: trackingCover) { tracking in
            if !tracking && coverAxis != nil {
                if coverAxis == .vertical && beganUpward { onPlaylistDrag(0, 0) }
                coverAxis = nil
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("查看歌词")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { showingLyrics = true }
        .accessibilityAction(named: "打开工具") { onOpenDrawer() }
        .accessibilityAction(named: "上一首") { coordinator.previousTrack() }
        .accessibilityAction(named: "下一首") { coordinator.nextTrack(userInitiated: true) }
        .accessibilityAction(named: "播放队列") { onOpenPlaylist() }

        let consoleBlock = VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    if spacious || short || compact || !artworkMotion {
                        Text(titleText)
                            .font(typography.font(for: .songTitle, size: titleSize))
                            .tracking(MusicTypographyRegistry.tracking(for: .songTitle, size: titleSize, text: titleText))
                            .foregroundStyle(Color(hex: 0xFAF8F4))
                            .lineLimit(2)
                            .minimumScaleFactor(0.86)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        KinoMarqueeText(
                            text: titleText,
                            font: typography.font(for: .songTitle, size: titleSize),
                            color: Color(hex: 0xFAF8F4),
                            alignment: .leading
                        )
                        .frame(height: titleSize * 1.38)
                    }
                    Text(subtitleText)
                        .font(typography.font(for: .subtitle, size: subtitleSize))
                        .tracking(MusicTypographyRegistry.tracking(for: .subtitle, size: subtitleSize, text: subtitleText))
                        .foregroundStyle(Color.white.opacity(0.76))
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                artworkActions(luminousPalette)
            }

            FloatingLyricWhisperView(
                lyrics: coordinator.lyrics,
                lyricOffset: coordinator.lyricTimeOffset,
                clock: coordinator.clock,
                palette: luminousPalette,
                alignment: .leading,
                maxLinesCount: lyricLines,
                stageHeight: lyricHeight,
                activeFontSize: spacious ? 22 : (isPadPortrait ? 19 : 16),
                secondaryFontSize: spacious ? 17 : (isPadPortrait ? 16 : 14)
            ) {
                KinoHaptics.shared.selection()
                showingLyrics = true
            }
            .padding(.top, spacious ? 26 : gap)

            LuminousVibrancyProgressBar(
                clock: coordinator.clock,
                onSeek: { coordinator.seek(to: $0) }
            )
            .padding(.top, gap)

            MusicGlassTransport(
                playbackMode: coordinator.playbackMode,
                isPlaying: coordinator.isPlaying,
                isBuffering: coordinator.isBuffering,
                palette: luminousPalette,
                tint: coverTint,
                playSize: playSize,
                onCycleMode: { coordinator.cyclePlaybackMode() },
                onPrevious: { coordinator.previousTrack() },
                onTogglePlayPause: { coordinator.togglePlayPause() },
                onNext: { coordinator.nextTrack(userInitiated: true) },
                onQueue: onOpenPlaylist
            )
            .padding(.top, gap)

            if !landscape {
                Capsule()
                    .fill(Color.white.opacity(0.32))
                    .frame(width: 36, height: 3)
                    .padding(.top, gap)
                    .padding(.bottom, 8)
            }
        }
        .frame(width: layout.consoleWidth)

        return ZStack {
            if fullBleed { cover }

            // A continuous falloff across the entire canvas keeps the type readable
            // on bright artwork without drawing any surface behind individual lines.
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0.16),
                    .init(color: Color.black.opacity(fullBleed ? 0.52 : 0.16), location: 0.56),
                    .init(color: Color.black.opacity(fullBleed ? 0.74 : 0.30), location: 1)
                ],
                startPoint: landscape ? .leading : .top,
                endPoint: landscape ? .trailing : .bottom
            )
            .ignoresSafeArea()
            .allowsHitTesting(false)

            if landscape {
                HStack(spacing: layout.gap) {
                    coverInteractiveStage
                    consoleBlock
                }
                .padding(.horizontal, layout.inset)
            } else {
                VStack(spacing: 0) {
                    broadsheetTopTrim(height: compact ? 4 : 12)
                    coverInteractiveStage
                    consoleBlock
                }
            }
        }
        .environment(\.colorScheme, .dark)
        .preferredColorScheme(.dark)
        .task(id: key) {
            // Bound how long an old cover can remain on slow or artwork-less tracks.
            guard dynamicArtworkURL != key, dynamicArtworkImage != nil else { return }
            do { try await Task.sleep(nanoseconds: 1_500_000_000) }
            catch { return }
            guard !Task.isCancelled, normalizedCurrentArtworkURL == key, dynamicArtworkURL != key else { return }
            withAnimation(.easeOut(duration: 0.2)) {
                dynamicArtworkImage = nil
                dynamicArtworkURL = ""
            }
            handleExtractedPalette(.fallback)
        }
        .task(id: "\(key)|\(coordinator.artworkRevision)") {
            await resolveArtwork(key)
        }
    }

    private func residentArtwork(_ key: String) -> UIImage? {
        if let current = coordinator.currentArtworkImage { return current }
        guard !key.isEmpty, !key.hasPrefix("embedded:") else { return nil }
        return MusicArtworkImageLoader.memoryCached(
            for: key, rawURL: coordinator.currentTrack?.artworkURL, maxPixelSize: 1024
        )
    }

    @MainActor
    private func resolveArtwork(_ key: String) async {
        guard !key.isEmpty, !Task.isCancelled, normalizedCurrentArtworkURL == key else { return }
        // Embedded ID3 covers have no network URL. The coordinator publishes their revision
        // when the local metadata arrives. Network images share its in-flight cache request.
        var image = residentArtwork(key)
        if image == nil && !key.hasPrefix("embedded:") {
            image = await KinoImageCache.shared.loadImage(from: key, maxPixelSize: 1024)
        }
        guard !Task.isCancelled, normalizedCurrentArtworkURL == key else { return }
        guard let image else {
            handleExtractedPalette(.fallback)
            return
        }
        withAnimation(.easeInOut(duration: reduceMotion ? 0.12 : 0.38)) {
            dynamicArtworkURL = key
            dynamicArtworkImage = image
        }
        let palette = await MusicVinylTintExtractor.shared.extractPalette(for: key, image: image)
        guard !Task.isCancelled, normalizedCurrentArtworkURL == key else { return }
        handleExtractedPalette(palette)
    }

    private var artistSubtitle: String {
        guard let track = coordinator.currentTrack else {
            return "左右轻滑唱片切歌"
        }
        if !track.album.isEmpty && MusicTrack.normalizeToken(track.album) != MusicTrack.normalizeToken(track.title) {
            return "\(track.artistDisplay) · \(track.album)"
        }
        return track.artistDisplay
    }
}

// MARK: - Audio Decoding Signal Chain Bottom Sheet

private struct MusicSignalChainSheet: View {
    @ObservedObject var coordinator: MusicPlayerCoordinator
    let palette: MusicCanvasPalette

    private var sourceValue: String {
        let active = coordinator.activeSourceLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        if !active.isEmpty { return active }
        return coordinator.currentTrack?.sourceLabel ?? "未知来源"
    }

    private var formatValue: String {
        let active = coordinator.activeQualityLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        let tag = (coordinator.currentTrack?.qualityTag ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !active.isEmpty && !tag.isEmpty && active != tag {
            return "\(active) (\(tag))"
        }
        if !active.isEmpty { return active }
        if !tag.isEmpty { return tag }
        return coordinator.store.config.preferredQuality.displayName
    }

    private var outputSampleValue: String {
        let session = AVAudioSession.sharedInstance()
        let rateKHz = session.sampleRate > 0 ? session.sampleRate / 1000.0 : 48.0
        let channels = max(1, session.outputNumberOfChannels)
        let channelLabel = channels == 2 ? "Stereo" : "\(channels)CH"
        let formattedRate: String = rateKHz.truncatingRemainder(dividingBy: 1) == 0
            ? String(format: "%.0f kHz", rateKHz)
            : String(format: "%.1f kHz", rateKHz)
        return "PCM · \(formattedRate) · \(channelLabel)"
    }

    private var hardwareRouteValue: String {
        let route = AVAudioSession.sharedInstance().currentRoute
        if let first = route.outputs.first, !first.portName.isEmpty {
            return first.portName
        }
        return "系统音频输出"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("音频解码信号链路")
                        .font(MusicTypographyRegistry.shared.font(for: .songTitle, size: 17))
                        .foregroundStyle(palette.titleInk)
                    Text("SIGNAL CHAIN TELEMETRY")
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .tracking(1.1)
                        .foregroundStyle(palette.textTertiary)
                }
                Spacer()
                #if canImport(UIKit)
                MusicAirPlayRoutePicker(
                    tint: palette.isDark
                        ? UIColor(red: 0.957, green: 0.941, blue: 0.910, alpha: 0.85)
                        : UIColor(red: 0.122, green: 0.110, blue: 0.098, alpha: 0.72)
                )
                .frame(width: 30, height: 30)
                #endif
            }
            .padding(.horizontal, 24)
            .padding(.top, 22)
            .padding(.bottom, 18)

            VStack(spacing: 0) {
                chainRow(index: "01", label: "源头", value: sourceValue, isLast: false)
                chainRow(index: "02", label: "格式 / 码率", value: formatValue, isLast: false)
                chainRow(index: "03", label: "输出采样", value: outputSampleValue, isLast: false)
                chainRow(index: "04", label: "硬件输出", value: hardwareRouteValue, isLast: true)
            }
            .padding(.horizontal, 24)

            Spacer(minLength: 14)

            Text("采样率与输出路径实时读取自 AVAudioSession 硬件总线。")
                .font(.system(size: 11, weight: .regular, design: .serif))
                .foregroundStyle(palette.textTertiary)
                .padding(.horizontal, 24)
                .padding(.bottom, 18)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .modifier(MusicSheetSurface(palette: palette))
    }

    private func chainRow(index: String, label: String, value: String, isLast: Bool) -> some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(spacing: 0) {
                Circle()
                    .fill(isLast ? palette.vermilion : palette.iconPrimary.opacity(0.65))
                    .frame(width: 7, height: 7)
                    .padding(.top, 6)
                if !isLast {
                    Rectangle()
                        .fill(palette.hairline.opacity(1.3))
                        .frame(width: 0.8, height: 34)
                        .padding(.vertical, 3)
                }
            }
            .frame(width: 12)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(index)
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced).monospacedDigit())
                        .foregroundStyle(palette.vermilion.opacity(0.85))
                    Text(label)
                        .font(.system(size: 11.5, weight: .regular, design: .serif))
                        .foregroundStyle(palette.textSecondary)
                }
                Text(value)
                    .font(.system(size: 13.5, weight: .medium, design: .monospaced).monospacedDigit())
                    .foregroundStyle(palette.titleInk)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)
        }
    }
}

// MARK: - Isolated Multi-Line Editorial Lyric Preview Stage (Upright Roman Mixed Formatter)

struct FloatingLyricWhisperView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let lyrics: MusicLyricDocument
    let lyricOffset: TimeInterval
    @ObservedObject var clock: MusicPlaybackClock
    @ObservedObject private var typography = MusicTypographyRegistry.shared
    let palette: MusicCanvasPalette
    var alignment: HorizontalAlignment = .leading
    var maxLinesCount: Int = 3
    var stageHeight: CGFloat = 88
    var activeFontSize: CGFloat = 15.0
    var secondaryFontSize: CGFloat = 14.0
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
        let maxStart = max(0, total - count)
        let start = min(max(0, active - (count >= 4 ? 1 : 0)), maxStart)
        let end = min(total, start + count)
        return Array(start..<end)
    }

    var body: some View {
        let indices = visibleIndices
        let currentActive = activeIndex
        // The transport already reports buffering. Only lyrics belong in this
        // slot, and a track change must remove the previous text immediately.
        Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: stageHeight)
            .overlay(alignment: alignment == .center ? .top : .topLeading) {
                if !indices.isEmpty {
                    ViewThatFits(in: .vertical) {
                        lyricRows(indices, active: currentActive)
                        if indices.count > 2 {
                            lyricRows(nearestLines(indices, active: currentActive), active: currentActive)
                        }
                        lyricRows([currentActive ?? indices[0]], active: currentActive)
                    }
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: currentActive)
                    .transition(.identity)
                }
            }
            .clipped()
            .contentShape(Rectangle())
            .onTapGesture(perform: onTap)
            .accessibilityLabel(indices.isEmpty ? "查看歌词" : indices.map { lyrics.lines[$0].text }.joined(separator: " "))
            .accessibilityAddTraits(.isButton)
    }

    private func nearestLines(_ indices: [Int], active: Int?) -> [Int] {
        let focus = active ?? indices[0]
        let count = stageHeight >= 140 ? 3 : 2
        let start = max(0, min((indices.firstIndex(of: focus) ?? 0) - (count / 2), indices.count - count))
        return Array(indices.dropFirst(start).prefix(count))
    }

    private func lyricRows(_ indices: [Int], active currentActive: Int?) -> some View {
        let textAlignment: TextAlignment = alignment == .center ? .center : .leading
        let frameAlignment: Alignment = alignment == .center ? .center : .leading
        return VStack(alignment: alignment, spacing: stageHeight >= 140 ? 10 : 7) {
            ForEach(indices, id: \.self) { lineIdx in
                let line = lyrics.lines[lineIdx]
                let isActive = (currentActive == lineIdx)
                let fontSize = isActive ? activeFontSize : secondaryFontSize
                let role: MusicTypographyRole = isActive ? .lyricActive : .lyricSecondary
                let color = rowColor(lineIdx: lineIdx, activeIdx: currentActive)

                VStack(alignment: alignment, spacing: 2.5) {
                    MusicTypographyRegistry.formattedMixedLyric(
                        line.text,
                        role: role,
                        size: fontSize,
                        color: color
                    )
                    .lineSpacing(fontSize * 0.36)
                    .multilineTextAlignment(textAlignment)
                    .lineLimit(isActive ? 2 : 1)
                    .fixedSize(horizontal: false, vertical: true)

                    if isActive, let trans = line.translation, !trans.isEmpty, maxLinesCount >= 3 {
                        let transSize = max(11.5, secondaryFontSize - 2.0)
                        Text(trans)
                            .font(typography.font(for: .lyricTranslation, size: transSize))
                            .tracking(MusicTypographyRegistry.tracking(for: .lyricTranslation, size: transSize, text: trans))
                            .foregroundStyle(palette.lyricFade1Ink)
                            .multilineTextAlignment(textAlignment)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: frameAlignment)
                .transition(.identity)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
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

// MARK: - Gallery Full-Bleed Album Cover Card (No Half-Vinyl Collage · Cover-Tinted Aura)

private struct GalleryAlbumCoverCard: View {
    let artworkURL: String?
    let side: CGFloat
    let isFocused: Bool
    let palette: MusicCanvasPalette
    var onTintExtracted: ((MusicExtractedPalette) -> Void)? = nil

    @State private var ambientWashTint: MusicAmbientWashTint = .warmParchmentFallback
    @State private var meshColors: FluidMeshColorQuad = .obsidianCinemaFallback

    private var normalizedArtworkURL: String {
        MusicArtworkURLNormalizer.upgradeToHD(artworkURL) ?? ""
    }

    var body: some View {
        let isHeroScale = side >= 180
        let cornerRadius: CGFloat = isHeroScale ? 16 : 10
        let auraColor = Color(red: meshColors.c0.r, green: meshColors.c0.g, blue: meshColors.c0.b)

        ZStack {
            if isFocused && isHeroScale {
                RoundedRectangle(cornerRadius: cornerRadius + 10, style: .continuous)
                    .fill(
                        RadialGradient(
                            stops: [
                                .init(color: auraColor.opacity(palette.isDark ? 0.42 : 0.24), location: 0.0),
                                .init(color: ambientWashTint.ambientWashColor(isDark: palette.isDark).opacity(palette.isDark ? 0.16 : 0.10), location: 0.62),
                                .init(color: Color.clear, location: 1.0)
                            ],
                            center: .center,
                            startRadius: side * 0.12,
                            endRadius: side * 0.68
                        )
                    )
                    .frame(width: side * 1.18, height: side * 1.18)
                    .blur(radius: 26)
                    .allowsHitTesting(false)
            }

            MusicArtworkImage(
                urlString: artworkURL,
                maxPixelSize: isHeroScale ? 960 : 480,
                isDarkCanvas: palette.isDark
            )
            .frame(width: side, height: side)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(palette.isDark ? 0.24 : 0.52),
                                palette.paperInnerBorder,
                                Color.black.opacity(palette.isDark ? 0.22 : 0.08)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.7
                    )
                    .allowsHitTesting(false)
            }
            .shadow(
                color: Color.black.opacity(palette.isDark ? 0.44 : 0.14),
                radius: isHeroScale ? 6 : 3,
                x: 0,
                y: isHeroScale ? 4 : 2
            )
            .shadow(
                color: ambientWashTint.jacketAmbientShadowColor(isDark: palette.isDark),
                radius: isHeroScale ? 26 : 12,
                x: 0,
                y: isHeroScale ? 16 : 7
            )
        }
        .animation(.easeInOut(duration: 0.55), value: ambientWashTint)
        .onAppear {
            guard isFocused else { return }
            if let cached = MusicVinylTintExtractor.shared.cachedPalette(for: normalizedArtworkURL) {
                ambientWashTint = cached.ambientWash
                meshColors = cached.fluidMesh
                onTintExtracted?(cached)
            }
        }
        .task(id: normalizedArtworkURL) {
            guard isFocused else { return }
            let key = normalizedArtworkURL
            guard !key.isEmpty else {
                withAnimation(.easeInOut(duration: 0.50)) {
                    ambientWashTint = .warmParchmentFallback
                    meshColors = .obsidianCinemaFallback
                }
                onTintExtracted?(.fallback)
                return
            }
            if let cached = MusicVinylTintExtractor.shared.cachedPalette(for: key) {
                withAnimation(.easeInOut(duration: 0.50)) {
                    ambientWashTint = cached.ambientWash
                    meshColors = cached.fluidMesh
                }
                onTintExtracted?(cached)
                return
            }
            #if canImport(UIKit)
            let pixelSize = isHeroScale ? 960 : 480
            let image = await MusicArtworkImageLoader.load(for: key, rawURL: artworkURL, maxPixelSize: pixelSize)
            guard !Task.isCancelled else { return }
            if let image {
                let extracted = await MusicVinylTintExtractor.shared.extractPalette(for: key, image: image)
                if !Task.isCancelled {
                    withAnimation(.easeInOut(duration: 0.50)) {
                        ambientWashTint = extracted.ambientWash
                        meshColors = extracted.fluidMesh
                    }
                    onTintExtracted?(extracted)
                }
            } else {
                withAnimation(.easeInOut(duration: 0.50)) {
                    ambientWashTint = .warmParchmentFallback
                    meshColors = .obsidianCinemaFallback
                }
                onTintExtracted?(.fallback)
            }
            #endif
        }
    }
}

// MARK: - Locked 120Hz Interactive Album Cover Carousel

private struct VinylAlbumCarousel: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let prevTrack: MusicTrack?
    let currentTrack: MusicTrack?
    let nextTrack: MusicTrack?
    let sleeveSide: CGFloat
    let containerWidth: CGFloat
    let palette: MusicCanvasPalette
    let isWideLandscape: Bool
    var customPageSpan: CGFloat? = nil
    var onTintExtracted: ((MusicExtractedPalette) -> Void)? = nil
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
    @GestureState private var dragging = false
    @State private var pendingDirection: CGFloat?
    private var isCommitting: Bool { pendingDirection != nil }

    private var pageSpan: CGFloat {
        if let customPageSpan, customPageSpan > 0 {
            return customPageSpan
        }
        return isWideLandscape ? (sleeveSide * 1.24) : (containerWidth * 0.92)
    }

    var body: some View {
        let span = max(1, pageSpan)
        let progress = max(-1, min(1, dragOffset / span))
        let absP = abs(progress)

        let centerScale = 1.0 - absP * 0.10
        let centerOpacity = 1.0 - absP * 0.36
        let centerTilt = Double(progress) * (isWideLandscape ? 2.2 : 3.2)

        let nextFocus = max(0, -progress)
        let nextScale = 0.88 + nextFocus * 0.12
        let nextOpacity = (isWideLandscape ? 0.48 : 0.50) + nextFocus * (isWideLandscape ? 0.52 : 0.50)
        let nextTilt = (1.0 - nextFocus) * (isWideLandscape ? 0.0 : 2.6)

        let prevFocus = max(0, progress)
        let prevScale = 0.88 + prevFocus * 0.12
        let prevOpacity = (isWideLandscape ? 0.48 : 0.50) + prevFocus * (isWideLandscape ? 0.52 : 0.50)
        let prevTilt = -(1.0 - prevFocus) * (isWideLandscape ? 0.0 : 2.6)

        ZStack {
            if let prev = prevTrack {
                GalleryAlbumCoverCard(
                    artworkURL: prev.artworkURL,
                    side: sleeveSide,
                    isFocused: false,
                    palette: palette
                )
                .id("prev_\(prev.id)_\(prev.artworkURL ?? "")")
                .scaleEffect(prevScale)
                .opacity(prevOpacity)
                .rotationEffect(.degrees(prevTilt))
                .rotation3DEffect(
                    .degrees(isWideLandscape ? Double(1.0 - prevFocus) * 14.0 : 0),
                    axis: (x: 0, y: 1, z: 0)
                )
                .offset(x: -span + dragOffset)
                .zIndex(prevFocus > 0.5 ? 2 : 1)
                .onTapGesture {
                    guard isWideLandscape, !isCommitting, abs(dragOffset) < 4 else { return }
                    commitSwitch(direction: 1)
                }
            }

            if let next = nextTrack {
                GalleryAlbumCoverCard(
                    artworkURL: next.artworkURL,
                    side: sleeveSide,
                    isFocused: false,
                    palette: palette
                )
                .id("next_\(next.id)_\(next.artworkURL ?? "")")
                .scaleEffect(nextScale)
                .opacity(nextOpacity)
                .rotationEffect(.degrees(nextTilt))
                .rotation3DEffect(
                    .degrees(isWideLandscape ? -Double(1.0 - nextFocus) * 14.0 : 0),
                    axis: (x: 0, y: 1, z: 0)
                )
                .offset(x: span + dragOffset)
                .zIndex(nextFocus > 0.5 ? 2 : 1)
                .onTapGesture {
                    guard isWideLandscape, !isCommitting, abs(dragOffset) < 4 else { return }
                    commitSwitch(direction: -1)
                }
            }

            GalleryAlbumCoverCard(
                artworkURL: currentTrack?.artworkURL,
                side: sleeveSide,
                isFocused: true,
                palette: palette,
                onTintExtracted: onTintExtracted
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
        .onChange(of: dragging) { active in
            if !active && !isCommitting {
                axisLock = .none
                withAnimation(reduceMotion ? nil : KinoTheme.Motion.control) { dragOffset = 0 }
            }
        }
        .onChange(of: currentTrack?.id) { _ in resetCarousel() }
        .onDisappear { resetCarousel() }
        .task(id: pendingDirection) {
            guard let direction = pendingDirection else { return }
            do { try await Task.sleep(nanoseconds: 200_000_000) } catch { return }
            guard !Task.isCancelled, pendingDirection == direction else { return }
            finishSwitch(direction)
        }
    }

    private var carouselGesture: some Gesture {
        DragGesture(minimumDistance: 8)
            .updating($dragging) { _, active, _ in active = true }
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
                if !reduceMotion { dragOffset = hasTarget ? max(-pageSpan, min(pageSpan, dx)) : dx * 0.18 }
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

                guard axisLock == .horizontal else { return }
                let distanceThreshold = pageSpan * 0.22
                let velocityThreshold = pageSpan * 0.38

                if (dx < -distanceThreshold || predictedX < -velocityThreshold) && nextTrack != nil {
                    commitSwitch(direction: -1)
                } else if (dx > distanceThreshold || predictedX > velocityThreshold) && prevTrack != nil {
                    commitSwitch(direction: 1)
                } else {
                    withAnimation(reduceMotion ? nil : KinoTheme.Motion.glide) {
                        dragOffset = 0
                    }
                }
            }
    }

    private func commitSwitch(direction: CGFloat) {
        guard !isCommitting else { return }
        if reduceMotion {
            finishSwitch(direction)
            return
        }
        pendingDirection = direction
        withAnimation(.easeOut(duration: 0.20)) { dragOffset = direction * pageSpan }
    }

    private func finishSwitch(_ direction: CGFloat) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            if direction < 0 { onNext() } else { onPrevious() }
            resetCarousel()
        }
    }

    private func resetCarousel() {
        pendingDirection = nil
        axisLock = .none
        dragOffset = 0
    }
}

// MARK: - Full-Screen Poetry Lyrics View (Optical Depth Focus + Progressive Blur + Borderless Floating Header)

struct MusicLyricView: View {
    @ObservedObject var coordinator: MusicPlayerCoordinator
    @ObservedObject var clock: MusicPlaybackClock
    @ObservedObject private var typography = MusicTypographyRegistry.shared
    let palette: MusicCanvasPalette
    var ambientColor: Color? = nil
    let onDismiss: () -> Void

    @State private var showTranslation: Bool = true
    @State private var showingSyncSheet: Bool = false
    @GestureState private var trackingLyrics = false
    @State private var isUserScrolling: Bool = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    private var shouldBreathe: Bool { coordinator.isPlaying && !reduceMotion && scenePhase == .active }
    @State private var dotBreathing: Bool = false
    @State private var resumeAutoScrollTask: Task<Void, Never>?

    private static let lyricSpring = Animation.spring(response: 0.45, dampingFraction: 0.82)

    private var effectiveTime: TimeInterval {
        max(0, clock.effectiveTime + coordinator.lyricTimeOffset)
    }

    var body: some View {
        let activeIdx = coordinator.lyrics.activeLineIndex(at: effectiveTime)

        GeometryReader { geo in
            let isTwoColumnSpread = geo.size.width >= 880 || (geo.size.width >= 740 && geo.size.width > geo.size.height)
            let isCenteredWideSingle = geo.size.width >= 560 && !isTwoColumnSpread

            ZStack {
                PaperListeningCanvasBackground(palette: palette, ambientColor: ambientColor)

                if isTwoColumnSpread {
                    iPadPoetrySpread(size: geo.size, activeIdx: activeIdx)
                } else {
                    compactPoetryLyrics(
                        size: geo.size,
                        activeIdx: activeIdx,
                        maxColumnWidth: isCenteredWideSingle ? 560 : nil
                    )
                }
            }
            .musicSwipeRightToReturn(isEnabled: true, edgeOnly: false, onDismiss: onDismiss)
            .onAppear {
                dotBreathing = shouldBreathe
            }
            .onChange(of: shouldBreathe) { enabled in
                dotBreathing = enabled
            }
            .onDisappear {
                resumeAutoScrollTask?.cancel()
            }
            .sheet(isPresented: $showingSyncSheet) {
                MusicLyricSyncSheet(
                    coordinator: coordinator,
                    palette: palette,
                    showTranslation: $showTranslation
                )
                .presentationDetents([.height(280)])
                .presentationDragIndicator(.visible)
            }
        }
    }

    // MARK: - Borderless Floating Header (Micro-Cover + Title + Back-to-Vinyl + Metronome Sync Trigger)

    private var floatingHeader: some View {
        HStack(spacing: 12) {
            Button {
                KinoHaptics.shared.selection()
                onDismiss()
            } label: {
                HStack(spacing: 11) {
                    MusicArtworkImage(
                        urlString: coordinator.currentTrack?.artworkURL,
                        maxPixelSize: 160,
                        isDarkCanvas: palette.isDark
                    )
                    .frame(width: 36, height: 36)
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .strokeBorder(palette.paperInnerBorder, lineWidth: 0.5)
                    )

                    VStack(alignment: .leading, spacing: 2) {
                        let titleText = coordinator.currentTrack?.title ?? ""
                        Text(titleText)
                            .font(typography.font(for: .songTitle, size: 15.5))
                            .tracking(MusicTypographyRegistry.tracking(for: .songTitle, size: 15.5, text: titleText))
                            .foregroundStyle(palette.titleInk)
                            .lineLimit(1)
                        Text(artistAlbumLine)
                            .font(typography.font(for: .subtitle, size: 12))
                            .tracking(MusicTypographyRegistry.tracking(for: .subtitle, size: 12, text: artistAlbumLine))
                            .foregroundStyle(palette.subtitleInk)
                            .lineLimit(1)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Spacer(minLength: 8)

            // Subtle top-right metronome sync trigger (hides offset controls inside a precision tick-wheel sheet)
            Button {
                KinoHaptics.shared.selection()
                showingSyncSheet = true
            } label: {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: "metronome")
                        .font(.system(size: 14.5, weight: .regular))
                        .foregroundStyle(abs(coordinator.lyricTimeOffset) >= 0.05 ? palette.vermilion : palette.iconPrimary.opacity(0.55))
                        .frame(width: 44, height: 44)
                        .kinoLiquidGlass(interactive: true, in: Circle())
                        .contentShape(Circle())
                    if abs(coordinator.lyricTimeOffset) >= 0.05 {
                        Circle()
                            .fill(palette.vermilion)
                            .frame(width: 4.5, height: 4.5)
                            .offset(x: -5, y: 6)
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("歌词同步微调")

            // Subtle back-to-vinyl icon
            Button {
                KinoHaptics.shared.selection()
                onDismiss()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(palette.iconPrimary.opacity(0.55))
                    .frame(width: 44, height: 44)
                    .kinoLiquidGlass(interactive: true, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("返回唱片封面")
        }
    }

    // MARK: - iPad Two-Column Poetry Spread

    private func iPadPoetrySpread(size: CGSize, activeIdx: Int?) -> some View {
        let spreadWidth = min(size.width - 64, 1120)
        let leftColWidth = min(max(280, spreadWidth * 0.37), 380)
        let sleeveSide = min(leftColWidth - 48, size.height * 0.36, 250)

        return VStack(spacing: 0) {
            floatingHeader
                .frame(maxWidth: spreadWidth)
                .padding(.top, 14)
                .padding(.bottom, 8)

            HStack(alignment: .center, spacing: 0) {
                VStack(spacing: 0) {
                    Spacer(minLength: 12)

                    GalleryAlbumCoverCard(
                        artworkURL: coordinator.currentTrack?.artworkURL,
                        side: sleeveSide,
                        isFocused: true,
                        palette: palette
                    )
                    .onTapGesture {
                        KinoHaptics.shared.selection()
                        onDismiss()
                    }

                    VernierProgressBarView(
                        clock: clock,
                        palette: palette,
                        waveformSeed: coordinator.currentTrack?.id ?? "",
                        onSeek: { coordinator.seek(to: $0) }
                    )
                    .padding(.horizontal, 16)
                    .padding(.top, 30)

                    MusicGlassTransport(
                        playbackMode: coordinator.playbackMode,
                        isPlaying: coordinator.isPlaying,
                        isBuffering: coordinator.isBuffering,
                        palette: palette,
                        playSize: 54,
                        dismissesLyrics: true,
                        onCycleMode: { coordinator.cyclePlaybackMode() },
                        onPrevious: { coordinator.previousTrack() },
                        onTogglePlayPause: { coordinator.togglePlayPause() },
                        onNext: { coordinator.nextTrack(userInitiated: true) },
                        onQueue: onDismiss
                    )
                    .padding(.horizontal, 6)
                    .padding(.top, 12)

                    Spacer(minLength: 12)
                }
                .frame(width: leftColWidth)

                Spacer(minLength: 28)

                lyricScrollColumn(
                    activeIdx: activeIdx,
                    horizontalPadding: 20,
                    fontSizeActive: 25,
                    fontSizeInactive: 21,
                    centeredAlignment: false
                )
                .frame(maxWidth: 580, maxHeight: .infinity)
                .frame(maxWidth: .infinity)
            }
            .frame(maxWidth: spreadWidth, maxHeight: .infinity)
        }
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - iPhone & Portrait iPad Borderless Poetry Lyrics

    private func compactPoetryLyrics(size: CGSize, activeIdx: Int?, maxColumnWidth: CGFloat?) -> some View {
        VStack(spacing: 0) {
            floatingHeader
                .padding(.horizontal, 22)
                .padding(.top, 12)
                .padding(.bottom, 8)
                .frame(maxWidth: maxColumnWidth ?? .infinity)

            lyricScrollColumn(
                activeIdx: activeIdx,
                horizontalPadding: 24,
                fontSizeActive: 22.5,
                fontSizeInactive: 19.5,
                centeredAlignment: maxColumnWidth != nil
            )
            .frame(maxWidth: maxColumnWidth ?? .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Core Scrolling Poetry Column (Optical Depth Focus + 0.45 / 0.82 Spring)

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
                    .font(typography.font(for: .songTitle, size: 19))
                    .foregroundStyle(palette.textSecondary)
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .onTapGesture { onDismiss() }
        } else {
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: centeredAlignment ? .center : .leading, spacing: 28) {
                        Color.clear.frame(height: 110)

                        ForEach(Array(coordinator.lyrics.lines.enumerated()), id: \.offset) { idx, line in
                            let isActive = idx == activeIdx
                            let distance = activeIdx.map { abs(idx - $0) } ?? (idx == 0 ? 0 : min(3, idx))

                            Button {
                                KinoHaptics.shared.selection()
                                isUserScrolling = false
                                resumeAutoScrollTask?.cancel()
                                coordinator.seek(to: max(0, line.startTime - coordinator.lyricTimeOffset))
                                withAnimation(reduceMotion ? nil : Self.lyricSpring) {
                                    proxy.scrollTo(idx, anchor: .center)
                                }
                            } label: {
                                poetryLyricRow(
                                    line: line,
                                    isActive: isActive,
                                    distance: distance,
                                    fontSizeActive: fontSizeActive,
                                    fontSizeInactive: fontSizeInactive,
                                    centeredAlignment: centeredAlignment
                                )
                            }
                            .buttonStyle(.plain)
                            .id(idx)
                        }

                        Color.clear.frame(height: 240)
                    }
                    .padding(.horizontal, horizontalPadding)
                }
                .mask(
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0.0),
                            .init(color: .black, location: 0.12),
                            .init(color: .black, location: 0.84),
                            .init(color: .clear, location: 1.0)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .simultaneousGesture(
                    DragGesture(minimumDistance: 6)
                        .updating($trackingLyrics) { value, tracking, _ in
                            if abs(value.translation.height) > abs(value.translation.width) { tracking = true }
                        }
                )
                .onChange(of: trackingLyrics) { tracking in
                    resumeAutoScrollTask?.cancel()
                    if tracking {
                        isUserScrolling = true
                    } else {
                        resumeAutoScrollTask = Task { @MainActor in
                            do { try await Task.sleep(nanoseconds: 3_000_000_000) }
                            catch { return }
                            guard !Task.isCancelled, !trackingLyrics else { return }
                            isUserScrolling = false
                        }
                    }
                }
                .onChange(of: clock.playbackGeneration) { _ in
                    resumeAutoScrollTask?.cancel()
                    isUserScrolling = trackingLyrics
                }
                .onAppear {
                    if let idx = activeIdx, coordinator.lyrics.lines.indices.contains(idx) {
                        DispatchQueue.main.async {
                            guard !isUserScrolling else { return }
                            proxy.scrollTo(idx, anchor: .center)
                        }
                    }
                }
                .onChange(of: coordinator.lyrics) { _ in
                    guard !isUserScrolling,
                          let idx = coordinator.lyrics.activeLineIndex(at: effectiveTime),
                          coordinator.lyrics.lines.indices.contains(idx) else { return }
                    DispatchQueue.main.async {
                        guard !isUserScrolling else { return }
                        withAnimation(reduceMotion ? nil : Self.lyricSpring) {
                            proxy.scrollTo(idx, anchor: .center)
                        }
                    }
                }
                .onChange(of: clock.seekRevision) { _ in
                    guard !isUserScrolling else { return }
                    resumeAutoScrollTask?.cancel()
                    let targetIdx = coordinator.lyrics.activeLineIndex(at: effectiveTime)
                    if let targetIdx, coordinator.lyrics.lines.indices.contains(targetIdx) {
                        withAnimation(reduceMotion ? nil : Self.lyricSpring) {
                            proxy.scrollTo(targetIdx, anchor: .center)
                        }
                    } else if !coordinator.lyrics.lines.isEmpty {
                        withAnimation(reduceMotion ? nil : Self.lyricSpring) {
                            proxy.scrollTo(0, anchor: .top)
                        }
                    }
                }
                .onChange(of: isUserScrolling) { browsing in
                    guard !browsing, let idx = coordinator.lyrics.activeLineIndex(at: effectiveTime),
                          coordinator.lyrics.lines.indices.contains(idx) else { return }
                    withAnimation(reduceMotion ? nil : Self.lyricSpring) {
                        proxy.scrollTo(idx, anchor: .center)
                    }
                }
                .onChange(of: activeIdx) { newIdx in
                    guard !isUserScrolling else { return }
                    if let newIdx, coordinator.lyrics.lines.indices.contains(newIdx) {
                        withAnimation(reduceMotion ? nil : Self.lyricSpring) {
                            proxy.scrollTo(newIdx, anchor: .center)
                        }
                    } else if newIdx == nil, !coordinator.lyrics.lines.isEmpty {
                        withAnimation(reduceMotion ? nil : Self.lyricSpring) {
                            proxy.scrollTo(0, anchor: .top)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Optical Depth Lyric Row (1.12x Active Scale + 4pt Breathing Dot)

    private func poetryLyricRow(
        line: MusicLyricLine,
        isActive: Bool,
        distance: Int,
        fontSizeActive: CGFloat,
        fontSizeInactive: CGFloat,
        centeredAlignment: Bool
    ) -> some View {
        let waveDelay = Double(min(distance, 4)) * 0.025

        return HStack(alignment: .firstTextBaseline, spacing: centeredAlignment ? 0 : 10) {
            // Only a tiny breathing 4pt cinnabar dot on the left of the active line
            if !centeredAlignment {
                Circle()
                    .fill(isActive ? palette.vermilion : Color.clear)
                    .frame(width: 4, height: 4)
                    .scaleEffect(isActive && dotBreathing ? 1.32 : 0.92)
                    .opacity(isActive ? (dotBreathing ? 0.95 : 0.55) : 0)
                    .animation(
                        isActive && shouldBreathe
                            ? .easeInOut(duration: 1.5).repeatForever(autoreverses: true)
                            : .easeOut(duration: 0.25),
                        value: dotBreathing
                    )
                    .padding(.bottom, 2)
            }

            VStack(alignment: centeredAlignment ? .center : .leading, spacing: 6) {
                lyricTextBody(
                    line: line,
                    isActive: isActive,
                    fontSizeActive: fontSizeActive,
                    fontSizeInactive: fontSizeInactive
                )
                .multilineTextAlignment(centeredAlignment ? .center : .leading)

                if showTranslation, let trans = line.translation, !trans.isEmpty {
                    let transSize: CGFloat = isActive ? 14.0 : 13.0
                    Text(trans)
                        .font(typography.font(for: .lyricTranslation, size: transSize))
                        .tracking(MusicTypographyRegistry.tracking(for: .lyricTranslation, size: transSize, text: trans))
                        .foregroundStyle(isActive ? palette.lyricFade1Ink : palette.lyricFade2Ink)
                        .multilineTextAlignment(centeredAlignment ? .center : .leading)
                }
            }
            // Reserve trailing headroom so 1.12x active scale never clips the right end of long lines
            .padding(.trailing, centeredAlignment ? 0 : 28)
            .frame(maxWidth: .infinity, alignment: centeredAlignment ? .center : .leading)
        }
        .scaleEffect(isActive && !reduceMotion ? 1.12 : 1.0, anchor: centeredAlignment ? .center : .leading)
        .animation(reduceMotion ? nil : Self.lyricSpring.delay(waveDelay), value: isActive)
        .animation(reduceMotion ? nil : KinoTheme.Motion.control.delay(waveDelay), value: distance)
        .animation(KinoTheme.Motion.control, value: isUserScrolling)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private func lyricTextBody(
        line: MusicLyricLine,
        isActive: Bool,
        fontSizeActive: CGFloat,
        fontSizeInactive: CGFloat
    ) -> some View {
        let size = isActive ? fontSizeActive : fontSizeInactive
        let role: MusicTypographyRole = isActive ? .lyricActive : .lyricSecondary
        let lineIsMixed = MusicTypographyRegistry.containsCJK(line.text) && MusicTypographyRegistry.containsLatin(line.text)

        if isActive && !line.words.isEmpty {
            // Word-by-word ink fill: unsung 40% opacity -> sung 100% solid warm black
            MusicTypographyRegistry.formattedMixedLyricWords(
                words: line.words,
                effectiveTime: effectiveTime,
                role: role,
                size: fontSizeActive,
                sungColor: palette.lyricFocusInk,
                unsungColor: palette.lyricFocusInk.opacity(0.76),
                lineIsMixed: lineIsMixed
            )
            .lineSpacing(fontSizeActive * 0.42)
        } else {
            MusicTypographyRegistry.formattedMixedLyric(
                line.text,
                role: role,
                size: size,
                color: isActive ? palette.lyricFocusInk : palette.lyricFade2Ink
            )
            .lineSpacing(size * 0.42)
        }
    }

    private var artistAlbumLine: String {
        guard let track = coordinator.currentTrack else { return "" }
        if !track.album.isEmpty && MusicTrack.normalizeToken(track.album) != MusicTrack.normalizeToken(track.title) {
            return "\(track.artistDisplay) · \(track.album)"
        }
        return track.artistDisplay
    }
}

// MARK: - Precision Tick-Wheel Lyric Sync Bottom Sheet (0.1s Ticks)

private struct MusicLyricSyncSheet: View {
    @ObservedObject var coordinator: MusicPlayerCoordinator
    let palette: MusicCanvasPalette
    @Binding var showTranslation: Bool

    @State private var dragBaseOffset: TimeInterval = 0
    @State private var lastTickIndex: Int = 0
    @State private var isDraggingWheel: Bool = false

    private let minOffset: Double = -5.0
    private let maxOffset: Double = 5.0
    private let tickStep: Double = 0.1
    private let pixelsPerTick: CGFloat = 12.0

    var body: some View {
        let clampedOffset = min(max(coordinator.lyricTimeOffset, minOffset), maxOffset)
        let formatted = abs(clampedOffset) < 0.05 ? "0.0s" : String(format: "%+.1fs", clampedOffset)

        VStack(spacing: 18) {
            // Title & live mono offset readout
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("歌词同步校准")
                        .font(MusicTypographyRegistry.shared.font(for: .songTitle, size: 16.5))
                        .foregroundStyle(palette.titleInk)
                    Text("拖动刻度轮微调时间轴（每格 0.1s）")
                        .font(.system(size: 11.5, design: .serif))
                        .foregroundStyle(palette.textTertiary)
                }
                Spacer()
                Text(formatted)
                    .font(.system(size: 18, weight: .semibold, design: .monospaced).monospacedDigit())
                    .foregroundStyle(abs(clampedOffset) < 0.05 ? palette.textSecondary : palette.vermilion)
            }
            .padding(.horizontal, 24)
            .padding(.top, 22)

            // Precision Tick-Wheel Scrubber
            GeometryReader { geo in
                let centerX = geo.size.width * 0.5
                let totalTicks = Int(((maxOffset - minOffset) / tickStep).rounded())
                let currentTick = clampedOffset / tickStep

                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(palette.canvasRecessed)
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(palette.hairline, lineWidth: 0.5)
                        )

                    Canvas { ctx, size in
                        let midY = size.height * 0.5
                        for i in 0...totalTicks {
                            let val = minOffset + Double(i) * tickStep
                            let tickIndex = val / tickStep
                            let x = centerX + CGFloat(tickIndex - currentTick) * pixelsPerTick
                            guard x >= -4 && x <= size.width + 4 else { continue }

                            let isWholeSecond = (i % 10 == 0)
                            let isHalfSecond = (i % 5 == 0)
                            let h: CGFloat = isWholeSecond ? 24 : (isHalfSecond ? 16 : 10)
                            let strokeColor = isWholeSecond
                                ? palette.iconPrimary.opacity(0.70)
                                : palette.iconPrimary.opacity(isHalfSecond ? 0.38 : 0.22)

                            var p = Path()
                            p.move(to: CGPoint(x: x, y: midY - h * 0.5))
                            p.addLine(to: CGPoint(x: x, y: midY + h * 0.5))
                            ctx.stroke(p, with: .color(strokeColor), style: StrokeStyle(lineWidth: isWholeSecond ? 1.4 : 0.9, lineCap: .round))
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                    // Fixed center cinnabar reading needle
                    Capsule()
                        .fill(palette.vermilion)
                        .frame(width: 2.2, height: 34)
                        .position(x: centerX, y: geo.size.height * 0.5)
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            if !isDraggingWheel {
                                isDraggingWheel = true
                                dragBaseOffset = clampedOffset
                                lastTickIndex = Int((clampedOffset / tickStep).rounded())
                            }
                            let deltaTicks = Double(-value.translation.width / pixelsPerTick)
                            let rawTarget = dragBaseOffset + deltaTicks * tickStep
                            let snapped = (rawTarget / tickStep).rounded() * tickStep
                            let bounded = min(max(snapped, minOffset), maxOffset)
                            let tickIdx = Int((bounded / tickStep).rounded())
                            if tickIdx != lastTickIndex {
                                lastTickIndex = tickIdx
                                let delta = bounded - coordinator.lyricTimeOffset
                                coordinator.adjustLyricOffset(by: delta)
                            }
                        }
                        .onEnded { _ in
                            isDraggingWheel = false
                        }
                )
            }
            .frame(height: 54)
            .padding(.horizontal, 24)

            // Fine step controls + Translation toggle
            HStack(spacing: 10) {
                stepperButton(label: "−0.1s") {
                    coordinator.adjustLyricOffset(by: -0.1)
                }
                stepperButton(label: "归零") {
                    coordinator.resetLyricOffset()
                }
                stepperButton(label: "+0.1s") {
                    coordinator.adjustLyricOffset(by: 0.1)
                }

                if coordinator.lyrics.hasTranslation {
                    Spacer(minLength: 8)
                    Button {
                        KinoHaptics.shared.selection()
                        showTranslation.toggle()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "character.book.closed")
                                .font(.system(size: 12))
                            Text(showTranslation ? "译文开" : "译文关")
                                .font(.system(size: 12, weight: .medium, design: .serif))
                        }
                        .foregroundStyle(showTranslation ? palette.vermilion : palette.textSecondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .kinoLiquidGlass(interactive: true, in: Capsule())
                        .overlay(
                            Capsule().strokeBorder(showTranslation ? palette.vermilion.opacity(0.42) : palette.hairline, lineWidth: 0.5)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 24)

            Spacer(minLength: 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .modifier(MusicSheetSurface(palette: palette))
    }

    private func stepperButton(label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 12, weight: .medium, design: .monospaced).monospacedDigit())
                .foregroundStyle(palette.titleInk)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .kinoLiquidGlass(interactive: true, in: Capsule())
                .overlay(Capsule().strokeBorder(palette.hairline, lineWidth: 0.5))
        }
        .buttonStyle(.plain)
    }
}
